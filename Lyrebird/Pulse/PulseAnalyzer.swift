import Accelerate
import Foundation

nonisolated struct PulseReading: Sendable, Equatable {
    var time: Double = 0
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var lastOnset: Double = -.infinity
    var onsetStrength: Float = 0
    var period: Double?
    var phase: Double = 0
    var confidence: Float = 0
    var locked = false
    var hasSignal = false

    var bpm: Double? { period.map { 60 / $0 } }

    func beat(atOrBefore time: Double) -> Double? {
        guard let period, confidence >= PulseAnalyzer.trustedConfidence else { return nil }
        return phase + floor((time - phase) / period) * period
    }

    func levels(at time: Double) -> PulseLevels {
        guard hasSignal else { return .rest }
        var pulse: Float = 0
        var age = PulseLevels.rest.age
        if let beat = beat(atOrBefore: time) {
            pulse = Self.envelope(time - beat) * min(1, 0.35 + confidence)
            age = Float(time - beat)
        } else if time - lastOnset >= 0, time - lastOnset < 2 {
            pulse = Self.envelope(time - lastOnset) * onsetStrength * 0.8
            age = Float(time - lastOnset)
        }
        var flow: Float = 1
        if let bpm, confidence >= PulseAnalyzer.trustedConfidence {
            flow = Float(min(1.45, max(0.75, bpm / 110)))
        }
        return PulseLevels(
            pulse: min(1, pulse),
            bass: bass,
            treble: treble,
            age: age,
            flow: flow * (0.8 + 0.45 * (bass + mid) * 0.5)
        )
    }

    static func envelope(_ elapsed: Double) -> Float {
        guard elapsed >= 0 else { return 0 }
        let attack = min(1, elapsed / 0.025)
        return Float(attack * exp(-elapsed / 0.16))
    }
}

nonisolated struct PulseLevels: Sendable, Equatable {
    var pulse: Float = 0
    var bass: Float = 0
    var treble: Float = 0
    var age: Float = 10
    var flow: Float = 1

    static let rest = PulseLevels()
}

nonisolated struct PulseGrid: Sendable, Equatable {
    var period: Double
    var phase: Double
}

nonisolated final class PulseAnalyzer {
    static let frameLength = 1024
    static let hopLength = 512
    static let trustedConfidence: Float = 0.3
    static let segmentSeconds = 20.0

    let sampleRate: Double
    private(set) var reading = PulseReading()
    var onSegment: (([Float], Double) -> Void)?

    private let fft: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private let bins = frameLength / 2
    private let bassBins: Range<Int>
    private let midBins: Range<Int>
    private let trebleBins: Range<Int>
    private let fluxBins: Range<Int>
    private let hopRate: Double
    private let historyCount: Int

    private var fifo: [Float] = []
    private var fifoStart: Double?
    private var frame: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var logMagnitude: [Float]
    private var previousLog: [Float]
    private var envelope: [Float] = []
    private var envelopeTimes: [Double] = []
    private var bandPeak: [Float] = [1e-6, 1e-6, 1e-6]
    private var bandLevel: [Float] = [0, 0, 0]
    private var fluxPeak: Float = 1e-6
    private var silentHops = 0
    private var hopsSinceTempo = 0
    private var lock: PulseGrid?
    private var disagreements = 0
    private var jumps = 0
    private var pending: (period: Double, count: Int)?
    private var segment: [Float] = []
    private var segmentStart: Double?
    private var segmentSent = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        fft = vDSP.FFT(
            log2n: vDSP_Length(log2(Double(Self.frameLength))), radix: .radix2, ofType: DSPSplitComplex.self)!
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.frameLength, isHalfWindow: false)
        let binHz = sampleRate / Double(Self.frameLength)
        func bin(_ hz: Double) -> Int { min(Self.frameLength / 2, max(1, Int((hz / binHz).rounded()))) }
        bassBins = bin(35)..<bin(160)
        midBins = bin(160)..<bin(2000)
        trebleBins = bin(2000)..<bin(11000)
        fluxBins = 1..<bin(12000)
        hopRate = sampleRate / Double(Self.hopLength)
        historyCount = Int(hopRate * 6)
        frame = [Float](repeating: 0, count: Self.frameLength)
        windowed = frame
        real = [Float](repeating: 0, count: Self.frameLength / 2)
        imag = real
        power = real
        logMagnitude = real
        previousLog = real
        fifo.reserveCapacity(Self.frameLength * 8)
    }

    func reset() {
        fifo.removeAll(keepingCapacity: true)
        fifoStart = nil
        envelope.removeAll(keepingCapacity: true)
        envelopeTimes.removeAll(keepingCapacity: true)
        vDSP.fill(&previousLog, with: 0)
        bandLevel = [0, 0, 0]
        fluxPeak = 1e-6
        silentHops = 0
        hopsSinceTempo = 0
        lock = nil
        disagreements = 0
        jumps = 0
        pending = nil
        segment.removeAll(keepingCapacity: true)
        segmentStart = nil
        segmentSent = false
        reading = PulseReading()
    }

    func consume(_ samples: UnsafeBufferPointer<Float>, hostTime: Double) {
        guard !samples.isEmpty else { return }
        if let start = fifoStart {
            let expected = start + Double(fifo.count) / sampleRate
            if abs(hostTime - expected) > 0.08 {
                fifo.removeAll(keepingCapacity: true)
                fifoStart = hostTime
                vDSP.fill(&previousLog, with: 0)
            }
        } else {
            fifoStart = hostTime
        }
        fifo.append(contentsOf: samples)
        collect(samples, hostTime: hostTime)
        while fifo.count >= Self.frameLength {
            analyzeFrame(at: fifoStart! + Double(Self.frameLength / 2) / sampleRate)
            fifo.removeFirst(Self.hopLength)
            fifoStart! += Double(Self.hopLength) / sampleRate
        }
    }

    func adopt(_ grid: PulseGrid) {
        guard let period = reading.period else { return }
        let ratio = grid.period / period
        let agrees = [0.5, 1, 2].contains { abs(ratio / $0 - 1) < 0.04 }
        guard agrees else { return }
        lock = grid
        disagreements = 0
        reading.period = grid.period
        reading.phase = grid.phase
        reading.locked = true
        reading.confidence = max(reading.confidence, 0.6)
    }

    private func collect(_ samples: UnsafeBufferPointer<Float>, hostTime: Double) {
        guard !segmentSent, reading.hasSignal || segmentStart != nil else { return }
        if segmentStart == nil { segmentStart = hostTime }
        segment.append(contentsOf: samples)
        if Double(segment.count) / sampleRate >= Self.segmentSeconds, let start = segmentStart {
            segmentSent = true
            onSegment?(segment, start)
            segment.removeAll()
        }
    }

    private func analyzeFrame(at time: Double) {
        frame.withUnsafeMutableBufferPointer { target in
            fifo.withUnsafeBufferPointer { source in
                target.baseAddress!.update(from: source.baseAddress!, count: Self.frameLength)
            }
        }
        let rms = vDSP.rootMeanSquare(frame)
        silentHops = rms < 1e-4 ? silentHops + 1 : 0
        let hasSignal = Double(silentHops) < hopRate * 1.5

        vDSP.multiply(frame, window, result: &windowed)
        real.withUnsafeMutableBufferPointer { realPointer in
            imag.withUnsafeMutableBufferPointer { imagPointer in
                var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imagPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: bins) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(bins))
                    }
                }
                fft.forward(input: split, output: &split)
                imagPointer[0] = 0
                vDSP.squareMagnitudes(split, result: &power)
            }
        }

        vForce.sqrt(power, result: &logMagnitude)
        vDSP.multiply(Float(1000) / Float(Self.frameLength), logMagnitude, result: &logMagnitude)
        vForce.log1p(logMagnitude, result: &logMagnitude)
        let rise = vDSP.subtract(logMagnitude[fluxBins], previousLog[fluxBins])
        let flux = vDSP.sum(vDSP.clip(rise, to: 0 ... .greatestFiniteMagnitude)) / Float(fluxBins.count)
        swap(&logMagnitude, &previousLog)

        let bands = [bassBins, midBins, trebleBins].map { vDSP.sum(power[$0]) }
        for index in 0..<3 {
            bandPeak[index] = max(bands[index], bandPeak[index] * 0.9993)
            let target = hasSignal ? (bands[index] / bandPeak[index]).squareRoot() : 0
            let rate: Float = target > bandLevel[index] ? 0.55 : 0.12
            bandLevel[index] += (target - bandLevel[index]) * rate
        }

        envelope.append(hasSignal ? flux : 0)
        envelopeTimes.append(time)
        if envelope.count > historyCount {
            envelope.removeFirst(envelope.count - historyCount)
            envelopeTimes.removeFirst(envelopeTimes.count - historyCount)
        }
        fluxPeak = max(flux, fluxPeak * 0.9995)

        reading.time = time
        reading.bass = bandLevel[0]
        reading.mid = bandLevel[1]
        reading.treble = bandLevel[2]
        reading.hasSignal = hasSignal
        if !hasSignal {
            reading.confidence = 0
        }
        pickOnset()

        hopsSinceTempo += 1
        if hopsSinceTempo >= Int(hopRate / 2), Double(envelope.count) >= hopRate * 3 {
            hopsSinceTempo = 0
            estimateTempo()
        }
    }

    private func pickOnset() {
        let lookahead = 3
        let count = envelope.count
        guard count > 12 else { return }
        let center = count - 1 - lookahead
        let value = envelope[center]
        let neighbours = envelope[(center - 3)...(center + lookahead)]
        guard value > 0, value >= neighbours.max() ?? 0 else { return }
        let recent = envelope[max(0, count - Int(hopRate * 0.5))..<count]
        let mean = vDSP.mean(recent)
        guard value > mean * 1.5 + fluxPeak * 0.06 else { return }
        let time = envelopeTimes[center]
        guard time - reading.lastOnset > 0.18 else { return }
        reading.lastOnset = time
        reading.onsetStrength = min(1, value / fluxPeak)
    }

    private func estimateTempo() {
        let count = envelope.count
        let mean = vDSP.mean(envelope)
        let centered = vDSP.add(-mean, envelope)
        let energy = vDSP.dot(centered, centered)
        guard energy > 1e-9 else {
            reading.confidence = 0
            return
        }
        let shortest = Int((hopRate * 60 / 190).rounded(.down))
        let longest = min(count / 2, Int((hopRate * 60 / 55).rounded(.up)))
        guard longest > shortest + 2 else { return }

        var correlation = [Float](repeating: 0, count: longest * 2 + 2)
        centered.withUnsafeBufferPointer { values in
            for lag in 1..<min(correlation.count, count) {
                var sum: Float = 0
                vDSP_dotpr(values.baseAddress!, 1, values.baseAddress! + lag, 1, &sum, vDSP_Length(count - lag))
                correlation[lag] = sum / Float(count - lag) * Float(count)
            }
        }

        func score(_ lag: Int) -> Float {
            let bpm = hopRate * 60 / Double(lag)
            let octaves = log2(bpm / 118)
            let prior = Float(exp(-0.5 * octaves * octaves / (0.85 * 0.85)))
            let harmonic = lag * 2 < correlation.count ? correlation[lag * 2] * 0.5 : 0
            return (correlation[lag] + harmonic) * prior
        }
        var bestLag = 0
        var bestScore: Float = -.greatestFiniteMagnitude
        for lag in shortest...longest {
            let score = score(lag)
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }
        guard bestLag > shortest, bestLag < longest else {
            reading.confidence = 0
            return
        }
        let left = correlation[bestLag - 1]
        let middle = correlation[bestLag]
        let right = correlation[bestLag + 1]
        let curvature = left - 2 * middle + right
        let offset = curvature < 0 ? Double(0.5 * (left - right) / curvature) : 0
        let lags = Double(bestLag) + max(-0.5, min(0.5, offset))
        let period = lags / hopRate
        let confidence = max(0, min(1, middle / energy * 1.6))

        let aligned = alignPhase(lagHops: lags, current: reading.period == nil ? nil : reading.phase)
        let phase = aligned?.time

        if let lock {
            let ratio = period / lock.period
            let agrees = [0.5, 1, 2].contains { abs(ratio / $0 - 1) < 0.06 }
            disagreements = agrees ? 0 : disagreements + 1
            if disagreements < 8 {
                let drift = phase.map { Self.wrap($0 - lock.phase, period: lock.period) } ?? 0
                self.lock = PulseGrid(period: lock.period, phase: lock.phase + drift * 0.15)
                reading.period = lock.period
                reading.phase = self.lock!.phase
                reading.confidence = max(confidence, 0.6)
                reading.locked = true
                return
            }
            self.lock = nil
        }

        if let previous = reading.period, abs(period / previous - 1) < 0.05 {
            pending = nil
            let smoothed = previous * 0.75 + period * 0.25
            reading.period = smoothed
            nudge(toward: aligned, period: smoothed)
            reading.confidence = confidence
        } else if let previous = reading.period, reading.confidence >= Self.trustedConfidence {
            let heldLag = Int((previous * hopRate).rounded())
            let heldScore = (shortest...longest).contains(heldLag) ? score(heldLag) : 0
            if bestScore < heldScore * 1.2 {
                pending = nil
            } else if let candidate = pending, abs(period / candidate.period - 1) < 0.05 {
                pending = (period, candidate.count + 1)
            } else {
                pending = (period, 1)
            }
            if let candidate = pending, candidate.count >= 8 {
                pending = nil
                reading.period = period
                if let phase { reading.phase = phase }
                reading.confidence = confidence
                jumps = 0
            } else {
                nudge(toward: alignPhase(lagHops: previous * hopRate, current: reading.phase), period: previous)
                let held = (shortest...longest).contains(heldLag) ? correlation[heldLag] : 0
                reading.confidence = max(0, min(1, held / energy * 1.6))
            }
        } else {
            pending = nil
            reading.period = period
            if let phase { reading.phase = phase }
            reading.confidence = confidence
            jumps = 0
        }
        reading.locked = false
    }

    private func nudge(toward aligned: (time: Double, score: Float, currentScore: Float)?, period: Double) {
        guard let aligned else { return }
        let shift = Self.wrap(aligned.time - reading.phase, period: period)
        if abs(shift) < period * 0.18 {
            reading.phase += shift * 0.35
            jumps = 0
        } else if aligned.score > aligned.currentScore * 1.3 {
            jumps += 1
            if jumps >= 6 {
                reading.phase = aligned.time
                jumps = 0
            }
        } else {
            jumps = 0
        }
    }

    private func alignPhase(lagHops: Double, current: Double?) -> (time: Double, score: Float, currentScore: Float)? {
        let count = envelope.count
        let candidates = Int(lagHops.rounded(.up))
        let beats = Int(Double(count) / lagHops) - 1
        guard candidates > 1, beats >= 2 else { return nil }
        func score(_ offset: Int) -> Float {
            var total: Float = 0
            for beat in 0..<beats {
                let position = Double(count - 1 - offset) - Double(beat) * lagHops
                total += envelope[max(0, Int(position.rounded()))]
            }
            return total
        }
        var bestOffset = 0
        var bestScore: Float = -1
        for offset in 0..<candidates {
            let value = score(offset)
            if value > bestScore {
                bestScore = value
                bestOffset = offset
            }
        }
        var currentScore: Float = 0
        if let current {
            let period = lagHops / hopRate
            let now = envelopeTimes[count - 1]
            let behind = (now - current).truncatingRemainder(dividingBy: period)
            let offset = Int(((behind < 0 ? behind + period : behind) * hopRate).rounded())
            currentScore = score(min(candidates - 1, max(0, offset)))
        }
        return (envelopeTimes[count - 1 - bestOffset], bestScore, currentScore)
    }

    private static func wrap(_ value: Double, period: Double) -> Double {
        var wrapped = value.truncatingRemainder(dividingBy: period)
        if wrapped > period / 2 { wrapped -= period }
        if wrapped < -period / 2 { wrapped += period }
        return wrapped
    }
}
