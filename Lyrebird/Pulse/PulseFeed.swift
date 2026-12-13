import AVFAudio
import CoreMedia
import Foundation
import MusicUnderstanding
import Synchronization
import os

nonisolated final class PulseFeed: Sendable {
    private let state = Mutex(PulseReading())
    private let latency = Mutex(0.0)

    var outputLatency: Double {
        get { latency.withLock { $0 } }
        set { latency.withLock { $0 = newValue } }
    }

    func publish(_ reading: PulseReading) {
        state.withLock { $0 = reading }
    }

    func clear() {
        state.withLock { $0 = PulseReading() }
    }

    func reading() -> PulseReading {
        state.withLock { $0 }
    }

    func levels(heardAt presentation: Double) -> PulseLevels {
        let reading = reading()
        guard reading.hasSignal, presentation - reading.time < 1.5 else { return .rest }
        return reading.levels(at: presentation - outputLatency)
    }
}

nonisolated enum TempoCheck {
    private static let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "pulse")

    static func grid(for samples: [Float], sampleRate: Double, startTime: Double) async -> PulseGrid? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return nil }
        let chunk = 8192
        var buffers: [AVReadOnlyAudioPCMBuffer] = []
        var start = 0
        while start < samples.count {
            let length = min(chunk, samples.count - start)
            let slice = samples[start..<start + length]
            guard
                let buffer = try? AVReadOnlyAudioPCMBuffer(
                    format: format, frameCapacity: length,
                    initializingWith: { list in
                        let audio = UnsafeMutableAudioBufferListPointer(list)
                        slice.withUnsafeBufferPointer { source in
                            audio[0].mData?.copyMemory(
                                from: source.baseAddress!, byteCount: length * MemoryLayout<Float>.size)
                        }
                        audio[0].mDataByteSize = UInt32(length * MemoryLayout<Float>.size)
                    })
            else { return nil }
            buffers.append(buffer)
            start += length
        }
        let stream = AsyncStream<AVReadOnlyAudioPCMBuffer> { continuation in
            for buffer in buffers { continuation.yield(buffer) }
            continuation.finish()
        }
        let session = MusicUnderstandingSession(audioProvider: stream)
        do {
            let result = try await session.analyze(for: [.rhythm])
            guard let rhythm = result.rhythm, let bpm = rhythm.beatsPerMinute, bpm > 30,
                let last = rhythm.beats.last
            else { return nil }
            let period = 60 / Double(bpm)
            let phase = startTime + CMTimeGetSeconds(last)
            log.notice(
                "MusicUnderstanding tempo \(bpm, format: .fixed(precision: 1), privacy: .public) BPM, \(rhythm.beats.count, privacy: .public) beats"
            )
            return PulseGrid(period: period, phase: phase)
        } catch {
            log.error("MusicUnderstanding failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
