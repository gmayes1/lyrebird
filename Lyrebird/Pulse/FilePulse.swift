#if DEBUG
    import AVFAudio
    import Foundation
    import QuartzCore

    nonisolated final class FilePulse: @unchecked Sendable {
        private let engine = AVAudioEngine()
        private let player = AVAudioPlayerNode()
        private let file: AVAudioFile
        private let listener: PulseListener

        init(url: URL, feed: PulseFeed) throws {
            file = try AVAudioFile(forReading: url)
            listener = PulseListener(feed: feed, queue: DispatchQueue(label: "com.maderastudios.lyrebird.pulse.file"))
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
            if let volume = ProcessInfo.processInfo.environment["LYREBIRD_PULSE_VOLUME"].flatMap(Float.init) {
                engine.mainMixerNode.outputVolume = volume
            }
            feed.outputLatency = engine.outputNode.presentationLatency
        }

        func start() throws {
            let format = file.processingFormat
            let listener = listener
            player.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, time in
                let host = time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : CACurrentMediaTime()
                listener.receive(buffer.audioBufferList, format: format, hostTime: host)
            }
            let start = ProcessInfo.processInfo.environment["LYREBIRD_PULSE_START"].flatMap(Double.init) ?? 0
            let first = AVAudioFramePosition(start * format.sampleRate)
            player.scheduleSegment(
                file, startingFrame: first, frameCount: AVAudioFrameCount(max(0, file.length - first)), at: nil)
            try engine.start()
            player.play()
        }
    }
#endif
