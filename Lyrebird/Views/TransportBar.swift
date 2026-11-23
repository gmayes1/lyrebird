import SwiftUI

struct TransportBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accent) private var accent
    @State private var nextTaps = 0
    @State private var backTaps = 0

    var body: some View {
        let player = model.player
        GlassEffectContainer(spacing: 22) {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                SwapArtwork(url: player.item?.cover(preferring: ["default", "small", "large"]), side: 40)
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.item?.name ?? "Nothing playing")
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Text(problem ?? player.item?.artistLine ?? statusLine)
                            .help(problem ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .id(player.item?.uri)
                    .transition(Motion.riseTransition(reduce: reduce))
                }
                .frame(minWidth: 90, alignment: .leading)
                .layoutPriority(1)
                .animation(Motion.swap, value: player.item?.uri)
                if let item = player.item {
                    LikeButton(track: item.track)
                }
            }
            .padding(6)
            .padding(.trailing, 10)
            .glassEffect(.regular.interactive(), in: .capsule)
            .frame(minWidth: 190, maxWidth: .infinity, alignment: .leading)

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
            .frame(maxWidth: 560)
            .glassEffect(.regular.tint(accent?.opacity(0.22)).interactive(), in: .rect(cornerRadius: 24))
            .layoutPriority(1)

            HStack(spacing: 10) {
                DevicePicker()
                Image(systemName: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill",
                      variableValue: Double(player.volume) / 100)
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(player.volume) },
                        set: { player.setVolume(Int($0)) }
                    ),
                    in: 0 ... 100
                )
                .controlSize(.small)
                .frame(minWidth: 60, maxWidth: 110)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .glassEffect(.regular.interactive(), in: .capsule)
            .frame(minWidth: 90, maxWidth: .infinity, alignment: .trailing)
        }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            ElsewhereBanner()
                .offset(y: -40)
        }
        .animation(Motion.swap, value: model.playingElsewhere?.name)
    }

    private var problem: String? {
        if case let .failed(message) = model.engine.phase { return message }
        return model.player.lastFailure ?? model.lastFailure
    }

    private var statusLine: String {
        switch model.engine.phase {
        case .idle: ""
        case .ready: model.player.isActive ? "" : "Ready"
        case .pairing: "Not paired yet"
        case .starting: "Starting the player"
        case let .failed(message): message
        case .expired: "The player build expired"
        case .needsKey, .needsPlayer, .installing: "Player not set up"
        }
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
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accent) private var accent

    var body: some View {
        let player = model.player
        let upcoming = player.upcoming.filter { !$0.item.name.isEmpty }
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SwapArtwork(url: player.item?.cover(), side: 244)
                    .scaleEffect(player.isPlaying || reduce ? 1 : 0.92)
                    .shadow(color: .black.opacity(player.isPlaying ? 0.5 : 0.25), radius: player.isPlaying ? 24 : 12, y: player.isPlaying ? 14 : 6)
                    .animation(.spring(duration: 0.6, bounce: 0.25), value: player.isPlaying)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                if model.engine.phase == .pairing {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Pair the player")
                            .font(.system(.title3, design: .serif, weight: .semibold))
                        Text("Open Spotify on your phone or on this Mac, open its devices list and choose Lyrebird. You only do this once.")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular.tint(accent?.opacity(0.25)), in: .rect(cornerRadius: 14))
                    .transition(Motion.riseTransition(reduce: reduce))
                }
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.item?.name ?? "Nothing playing")
                            .font(.system(.title3, design: .serif, weight: .semibold))
                        if let item = player.item {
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
                    .id(player.item?.uri)
                    .transition(Motion.riseTransition(reduce: reduce))
                }
                .animation(Motion.swap, value: player.item?.uri)
                if !upcoming.isEmpty {
                    Text("Up Next")
                        .font(.caption2.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 6)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(upcoming.prefix(30)) { entry in
                        HStack(spacing: 8) {
                            ArtworkView(url: entry.item.cover(preferring: ["small", "default"]), side: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(entry.item.name).font(.callout).lineLimit(1)
                                Text(entry.item.artistLine)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.6))
                                    .lineLimit(1)
                            }
                        }
                        .transition(Motion.riseTransition(reduce: reduce))
                    }
                }
                .animation(reduce ? .default : Motion.move, value: upcoming.prefix(30).map(\.id))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.enter, value: model.engine.phase == .pairing)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
    }
}
