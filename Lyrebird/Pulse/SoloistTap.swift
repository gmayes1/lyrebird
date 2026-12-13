import AVFAudio
import Accelerate
import CoreAudio
import Foundation
import QuartzCore
import os

nonisolated final class PulseListener: @unchecked Sendable {
    let feed: PulseFeed
    private let queue: DispatchQueue
    private var analyzer: PulseAnalyzer?
    private var mono: [Float] = []
    private var checking: Task<Void, Never>?
    private var silentSince: Double?
    private var warned = false
    private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "pulse")

    init(feed: PulseFeed, queue: DispatchQueue) {
        self.feed = feed
        self.queue = queue
    }

    func reset() {
        queue.async { [self] in
            checking?.cancel()
            checking = nil
            analyzer?.reset()
            feed.clear()
        }
    }

    func receive(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat, hostTime: Double) {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list),
            let channels = buffer.floatChannelData
        else { return }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return }
        if mono.count < frames { mono = [Float](repeating: 0, count: frames) }
        let count = Int(format.channelCount)
        let stride = buffer.stride
        mono.withUnsafeMutableBufferPointer { target in
            let output = target.baseAddress!
            vDSP_vclr(output, 1, vDSP_Length(frames))
            for channel in 0..<max(1, count) {
                vDSP_vadd(
                    output, 1, channels[format.isInterleaved ? 0 : channel] + (format.isInterleaved ? channel : 0),
                    stride, output, 1, vDSP_Length(frames))
            }
            var scale = 1 / Float(max(1, count))
            vDSP_vsmul(output, 1, &scale, output, 1, vDSP_Length(frames))
        }
        feedAnalyzer(sampleRate: format.sampleRate, frames: frames, hostTime: hostTime)
    }

    func receive(mono samples: UnsafeBufferPointer<Float>, sampleRate: Double, hostTime: Double) {
        if mono.count < samples.count { mono = [Float](repeating: 0, count: samples.count) }
        mono.withUnsafeMutableBufferPointer { target in
            target.baseAddress!.update(from: samples.baseAddress!, count: samples.count)
        }
        feedAnalyzer(sampleRate: sampleRate, frames: samples.count, hostTime: hostTime)
    }

    private func feedAnalyzer(sampleRate: Double, frames: Int, hostTime: Double) {
        if analyzer?.sampleRate != sampleRate {
            let made = PulseAnalyzer(sampleRate: sampleRate)
            made.onSegment = { [weak self] samples, start in self?.check(samples, sampleRate: sampleRate, start: start)
            }
            analyzer = made
        }
        guard let analyzer else { return }
        mono.withUnsafeBufferPointer { samples in
            analyzer.consume(UnsafeBufferPointer(rebasing: samples[0..<frames]), hostTime: hostTime)
        }
        let reading = analyzer.reading
        feed.publish(reading)
        if reading.hasSignal {
            silentSince = nil
        } else if silentSince == nil {
            silentSince = hostTime
        } else if let since = silentSince, hostTime - since > 6, !warned {
            warned = true
            log.notice("Pulse hears only silence; system audio recording may not be allowed for Lyrebird")
        }
    }

    private func check(_ samples: [Float], sampleRate: Double, start: Double) {
        checking = Task.detached(priority: .utility) { [weak self] in
            guard let grid = await TempoCheck.grid(for: samples, sampleRate: sampleRate, startTime: start),
                !Task.isCancelled
            else { return }
            self?.queue.async { self?.analyzer?.adopt(grid) }
        }
    }
}

nonisolated final class SoloistTap: @unchecked Sendable {
    enum Failure: Error {
        case noAudioProcess
        case tapRefused
        case deviceRefused(OSStatus)
    }

    let listener: PulseListener
    private let queue = DispatchQueue(label: "com.maderastudios.lyrebird.pulse", qos: .userInteractive)
    private let control = DispatchQueue(label: "com.maderastudios.lyrebird.pulse.control", qos: .userInitiated)
    private var tap: AudioHardwareTap?
    private var aggregate: AudioHardwareAggregateDevice?
    private var procID: AudioDeviceIOProcID?
    private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "pulse")

    init(feed: PulseFeed) {
        listener = PulseListener(feed: feed, queue: queue)
    }

    func start(pid: pid_t) {
        control.async { [self] in
            teardown()
            do {
                try build(pid: pid)
            } catch {
                log.error("Pulse tap unavailable: \(String(describing: error), privacy: .public)")
                teardown()
            }
        }
    }

    func stop() {
        control.async { [self] in teardown() }
    }

    private func build(pid: pid_t) throws {
        let system = AudioHardwareSystem.shared
        guard let process = try system.process(for: pid) else { throw Failure.noAudioProcess }

        let description = CATapDescription(stereoMixdownOfProcesses: [process.id])
        description.name = "Lyrebird Pulse"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard let tap = try system.makeProcessTap(description: description) else { throw Failure.tapRefused }
        self.tap = tap

        var composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Lyrebird Pulse",
            kAudioAggregateDeviceUIDKey: "com.maderastudios.lyrebird.pulse.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: try tap.uid, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        let output = try system.defaultOutputDevice
        if let output, let uid = try? output.uid {
            composition[kAudioAggregateDeviceMainSubDeviceKey] = uid
            composition[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
            listener.feed.outputLatency = Self.latency(of: output)
        }
        guard let aggregate = try system.makeAggregateDevice(description: composition) else { throw Failure.tapRefused }
        self.aggregate = aggregate

        var format = try tap.format
        guard let audioFormat = AVAudioFormat(streamDescription: &format) else { throw Failure.tapRefused }
        let listener = listener
        var created: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&created, aggregate.id, queue) { _, input, inputTime, _, _ in
            let host =
                inputTime.pointee.mFlags.contains(.hostTimeValid)
                ? Double(AudioConvertHostTimeToNanos(inputTime.pointee.mHostTime)) / 1e9
                : CACurrentMediaTime()
            listener.receive(input, format: audioFormat, hostTime: host)
        }
        guard status == noErr, let created else { throw Failure.deviceRefused(status) }
        procID = created
        try aggregate.start(IOProcID: created)
        log.notice(
            "Pulse tap started on pid \(pid, privacy: .public), \(audioFormat.sampleRate, privacy: .public) Hz, output latency \(self.listener.feed.outputLatency * 1000, format: .fixed(precision: 0), privacy: .public) ms"
        )
    }

    private func teardown() {
        if let aggregate, let procID {
            try? aggregate.stop(IOProcID: procID)
            AudioDeviceDestroyIOProcID(aggregate.id, procID)
        }
        procID = nil
        if let aggregate { try? AudioHardwareSystem.shared.destroyAggregateDevice(aggregate) }
        aggregate = nil
        if let tap { try? AudioHardwareSystem.shared.destroyProcessTap(tap) }
        tap = nil
        listener.reset()
    }

    private static func latency(of device: AudioHardwareDevice) -> Double {
        let rate = (try? device.nominalSampleRate) ?? 48000
        let stream = ((try? device.streams) ?? []).first { (try? $0.direction) == .output }
        let frames =
            ((try? device.outputLatency) ?? 0)
            + ((try? device.outputSafetyOffset) ?? 0)
            + ((try? device.bufferFrameSize) ?? 0)
            + ((try? stream?.latency) ?? 0)
        return Double(frames) / max(1, rate)
    }
}
