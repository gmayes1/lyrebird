import SwiftUI

struct TransportBar: View {
    var body: some View {
        GlassEffectContainer(spacing: 22) {
            HStack(spacing: 12) {
                NowPlayingPill()
                    .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)
                TransportControls()
                    .frame(maxWidth: 560)
                    .layoutPriority(1)
                VolumePill()
                    .frame(minWidth: 90, maxWidth: .infinity, alignment: .trailing)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Gutter.content)
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            ElsewhereBanner()
                .offset(y: -40)
        }
    }
}

struct NowPlayingPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let item = model.player.item
        HStack(spacing: 10) {
            SwapArtwork(url: item?.cover(preferring: ["default", "small", "large"]), side: 40)
            ZStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item?.name ?? String(localized: "Nothing playing"))
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    PlayerStatusLine(artistLine: item?.artistLine)
                }
                .id(item?.uri)
                .transition(Motion.riseTransition(reduce: reduce))
            }
            .frame(minWidth: 90, alignment: .leading)
            .layoutPriority(1)
            .animation(Motion.swap, value: item?.uri)
            if let item {
                LikeButton(track: item.track, liked: model.isLiked(item.uri))
            }
        }
        .padding(6)
        .padding(.trailing, 10)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct PlayerStatusLine: View {
    @Environment(AppModel.self) private var model
    var artistLine: String?

    var body: some View {
        let problem = self.problem
        Text(problem ?? artistLine ?? statusLine)
            .help(problem ?? "")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var problem: String? {
        if case let .failed(message) = model.engine.phase { return message }
        return model.player.lastFailure ?? model.lastFailure
    }

    private var statusLine: String {
        switch model.engine.phase {
        case .idle: ""
        case .ready: model.player.isActive ? "" : String(localized: "Ready")
        case .pairing: String(localized: "Not paired yet")
        case .starting: String(localized: "Starting the player")
        case let .failed(message): message
        case .expired: String(localized: "The player build expired")
        case .needsKey, .needsPlayer, .installing: String(localized: "Player not set up")
        }
    }
}

struct TransportControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accent) private var accent
    @State private var nextTaps = 0
    @State private var backTaps = 0

    var body: some View {
        let player = model.player
        VStack(spacing: 4) {
            HStack(spacing: 18) {
                Button("Shuffle", systemImage: "shuffle") { player.toggleShuffle() }
                    .foregroundStyle(player.options.shuffle ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .symbolEffect(.bounce, options: .speed(1.4), value: reduce ? false : player.options.shuffle)
                    .animation(Motion.hover, value: player.options.shuffle)
                Button("Previous", systemImage: "backward.fill") {
                    backTaps += 1
                    player.back()
                }
                .symbolEffect(.bounce.byLayer, options: .speed(1.6), value: reduce ? 0 : backTaps)
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    player.toggle()
                }
                .font(.title3)
                .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                Button("Next", systemImage: "forward.fill") {
                    nextTaps += 1
                    player.next()
                }
                .symbolEffect(.bounce.byLayer, options: .speed(1.6), value: reduce ? 0 : nextTaps)
                Button("Repeat", systemImage: player.options.repeatMode == .track ? "repeat.1" : "repeat") {
                    player.cycleRepeat()
                }
                .foregroundStyle(player.options.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .contentTransition(.symbolEffect(.replace))
                .animation(Motion.hover, value: player.options.repeatMode)
            }
            .buttonStyle(PressStyle())
            .labelStyle(.iconOnly)
            .disabled(!player.isLoggedIn)

            Scrubber()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular.tint(accent?.opacity(0.22)).interactive(), in: .rect(cornerRadius: 24))
    }
}

struct VolumePill: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var player = model.player
        HStack(spacing: 10) {
            DevicePicker()
            Image(systemName: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                  variableValue: Double(player.volume) / 100)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.secondary)
                .frame(width: 22, alignment: .leading)
            Slider(value: $player.volumeLevel, in: 0 ... 100)
                .controlSize(.small)
                .frame(minWidth: 60, maxWidth: 110)
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct Scrubber: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var dragged: Double?

    var body: some View {
        let player = model.player
        TimelineView(.animation(minimumInterval: 0.5, paused: !player.isPlaying || dragged != nil)) { timeline in
            let duration = Double(player.durationMs ?? 0)
            let position = dragged ?? player.position(at: timeline.date)
            let seconds = Int(position / 1000)
            HStack(spacing: 8) {
                Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond))
                    .contentTransition(.numericText(value: Double(seconds)))
                    .animation(reduce || dragged != nil ? nil : .snappy(duration: 0.3), value: seconds)
                Slider(
                    value: Binding(get: { position }, set: { dragged = $0 }),
                    in: 0 ... max(duration, 1)
                ) { editing in
                    if !editing, let target = dragged {
                        player.seek(toMs: target)
                        dragged = nil
                    }
                }
                .controlSize(.mini)
                .disabled(duration == 0)
                Text(Duration.milliseconds(Int(duration)), format: .time(pattern: .minuteSecond))
                    .contentTransition(.numericText())
                    .animation(Motion.swap, value: Int(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

struct SleeveView: View {
    static let width: CGFloat = 288
    static let inset: CGFloat = 18
    static let artworkSide = width - inset * 2

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SleeveArtwork()
                PairingCard()
                SleeveTitle()
                UpNextList()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Self.inset)
            .padding(.bottom, Self.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
    }
}

struct SleeveArtwork: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let playing = model.player.isPlaying
        SwapArtwork(url: model.player.item?.cover(), side: SleeveView.artworkSide)
            .scaleEffect(playing || reduce ? 1 : 0.92)
            .shadow(color: .black.opacity(playing ? 0.5 : 0.25), radius: playing ? 24 : 12, y: playing ? 14 : 6)
            .animation(.spring(duration: 0.6, bounce: 0.25), value: playing)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }
}

struct PairingCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accent) private var accent

    var body: some View {
        let pairing = model.engine.phase == .pairing
        VStack(alignment: .leading, spacing: 6) {
            if pairing {
                Text("Pair the player")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                Text("Open Spotify on your phone or on this Mac, open its devices list and choose Lyrebird. You only do this once.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(pairing ? 12 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(pairing ? .regular.tint(accent?.opacity(0.25)) : .identity, in: .rect(cornerRadius: 14))
        .animation(Motion.enter, value: pairing)
    }
}

struct SleeveTitle: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let item = model.player.item
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item?.name ?? String(localized: "Nothing playing"))
                    .font(.system(.title3, design: .serif, weight: .semibold))
                if let item {
                    let track = item.track
                    Button {
                        if let artist = track.artistLinks.first { model.go(to: artist) }
                    } label: {
                        Text(item.artistLine)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .help("Go to Artist")
                    if let album = item.parent?.name {
                        Button { model.goToAlbum(of: track) } label: {
                            Text(album)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .help("Go to Album")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(item?.uri)
            .transition(Motion.riseTransition(reduce: reduce))
        }
        .animation(Motion.swap, value: item?.uri)
    }
}

struct UpNextList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let upNext = model.player.upNext
        VStack(alignment: .leading, spacing: 6) {
            if !upNext.isEmpty {
                Text("UP NEXT")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 6)
            }
            ForEach(upNext) { entry in
                UpNextRow(item: entry.item)
                    .draggable(entry.item.track)
                    .transition(Motion.riseTransition(reduce: reduce))
            }
        }
        .animation(reduce ? .default : Motion.move, value: upNext)
    }
}

struct UpNextRow: View {
    var item: PlayableItem

    var body: some View {
        HStack(spacing: 8) {
            ArtworkView(url: item.cover(preferring: ["small", "default"]), side: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).font(.callout).lineLimit(1)
                Text(item.artistLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
    }
}
