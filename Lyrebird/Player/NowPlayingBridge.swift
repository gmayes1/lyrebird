import MediaPlayer
import Observation

final class NowPlayingBridge {
    private let player: PlayerModel
    private var installed = false

    init(player: PlayerModel) {
        self.player = player
    }

    func install() {
        guard !installed else { return }
        installed = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [player] _ in
            Task { @MainActor in if !player.isPlaying { player.toggle() } }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [player] _ in
            Task { @MainActor in if player.isPlaying { player.toggle() } }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [player] _ in
            Task { @MainActor in player.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { @Sendable [player] _ in
            Task { @MainActor in player.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { @Sendable [player] _ in
            Task { @MainActor in player.back() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [player] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime * 1000
            Task { @MainActor in player.seek(toMs: target) }
            return .success
        }
        observe()
    }

    private func observe() {
        withObservationTracking {
            publish()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let item = player.item else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.name,
            MPMediaItemPropertyArtist: item.artistLine,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position() / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if let album = item.parent?.name {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if let duration = item.durationMs {
            info[MPMediaItemPropertyPlaybackDuration] = Double(duration) / 1000
        }
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused
    }
}
