import Foundation
import Observation

@Observable
final class PlayerModel {
    private(set) var status = PlaybackStatus.idle
    private(set) var item: PlayableItem?
    private(set) var context: PlayableItem?
    private(set) var anchor: PositionAnchor?
    private(set) var volume = 50
    private(set) var isActive = false
    private(set) var isLoggedIn = false
    private(set) var options = PlaybackOptions()
    private(set) var actions: Set<String> = []
    private(set) var previous: [QueueEntry] = []
    private(set) var upcoming: [QueueEntry] = []
    private(set) var upNext: [QueueEntry] = []
    private(set) var lastFailure: String?
    private(set) var seeks = 0

    @ObservationIgnored var transport: ((SoloistCommand) -> Void)?

    var isPlaying: Bool { status == .playing || status == .buffering }
    var hasItem: Bool { item.map { !$0.isEmpty } ?? false }
    var durationMs: Int? { item?.durationMs }

    func position(at date: Date = .now) -> Double {
        anchor?.position(at: date, durationMs: durationMs) ?? 0
    }

    func can(_ action: String) -> Bool {
        actions.isEmpty || actions.contains(action)
    }

    func apply(_ event: SoloistEvent) {
        switch event {
        case .auth(let state):
            isLoggedIn = state.loggedIn
            isActive = state.isActive
            if !state.loggedIn { clearPlayback() }
        case .snapshot(let snapshot):
            status = snapshot.status
            item = snapshot.item.flatMap { $0.isEmpty ? nil : $0 }
            context = snapshot.context.flatMap { $0.isEmpty ? nil : $0 }
            anchor = snapshot.position
            volume = snapshot.volume ?? volume
            isActive = snapshot.isActive ?? isActive
            options = snapshot.options ?? options
            actions = Set((snapshot.availableActions ?? [:]).keys)
        case .track(let next):
            item = next.isEmpty ? nil : next
        case .status(let next):
            status = next
        case .volume(let next):
            volume = next
        case .device(let active, _):
            isActive = active
        case .context(let next):
            context = next.isEmpty ? nil : next
        case .options(let next):
            options = next
        case .position(let next):
            anchor = next
        case .queue(let before, let after):
            previous = QueueEntry.unique(before)
            upcoming = QueueEntry.unique(after)
            upNext = Array(upcoming.filter { !$0.item.name.isEmpty }.prefix(30))
        case .accepted:
            lastFailure = nil
        case .failure(let message):
            lastFailure = message
        case .unknown:
            break
        }
    }

    func reset() {
        isLoggedIn = false
        isActive = false
        clearPlayback()
    }

    private func clearPlayback() {
        status = .idle
        item = nil
        context = nil
        anchor = nil
        previous = []
        upcoming = []
        upNext = []
        actions = []
    }

    func toggle() {
        transport?(isPlaying ? .pause : .resume)
    }

    func play(uri: String) {
        transport?(.play(uri))
    }

    func enqueue(uri: String) {
        transport?(.enqueue(uri))
    }

    func next() {
        transport?(.next)
    }

    func back() {
        transport?(.previous)
    }

    func seek(toMs milliseconds: Double) {
        let target = Int(milliseconds.rounded())
        anchor = PositionAnchor(
            positionMs: Double(target),
            timestampMs: Date.now.timeIntervalSince1970 * 1000,
            speed: isPlaying ? 1 : 0
        )
        seeks += 1
        transport?(.seek(to: target))
    }

    var volumeLevel: Double {
        get { Double(volume) }
        set { setVolume(Int(newValue.rounded())) }
    }

    func setVolume(_ percent: Int) {
        volume = min(100, max(0, percent))
        transport?(.volume(volume))
    }

    func toggleShuffle() {
        transport?(.shuffle(!options.shuffle))
    }

    func cycleRepeat() {
        for command in SoloistCommand.repeating(options.repeatMode.next) {
            transport?(command)
        }
    }

    func activate() {
        transport?(.activate)
    }
}
