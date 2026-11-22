import SwiftUI

struct TransportBar: View {
    @Environment(AppModel.self) private var model
    @Binding var showsSleeve: Bool

    var body: some View {
        let player = model.player
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                ArtworkView(url: player.item?.cover(preferring: ["default", "small", "large"]), side: 40)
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
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 4) {
                HStack(spacing: 18) {
                    Button("Shuffle", systemImage: "shuffle") { player.toggleShuffle() }
                        .foregroundStyle(player.options.shuffle ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Button("Previous", systemImage: "backward.fill") { player.back() }
                    Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                        player.toggle()
                    }
                    .font(.title2)
                    .contentTransition(.symbolEffect(.replace))
                    Button("Next", systemImage: "forward.fill") { player.next() }
                    Button("Repeat", systemImage: player.options.repeatMode == .track ? "repeat.1" : "repeat") {
                        player.cycleRepeat()
                    }
                    .foregroundStyle(player.options.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                }
                .buttonStyle(.plain)
                .labelStyle(.iconOnly)
                .disabled(!player.isLoggedIn)

                Scrubber()
            }
            .frame(maxWidth: 520)
            .layoutPriority(1)

            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2")
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(player.volume) },
                        set: { player.setVolume(Int($0)) }
                    ),
                    in: 0 ... 100
                )
                .controlSize(.small)
                .frame(width: 90)
                Toggle("Sleeve", systemImage: "sidebar.trailing", isOn: $showsSleeve)
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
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
    @State private var dragged: Double?

    var body: some View {
        let player = model.player
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let duration = Double(player.durationMs ?? 0)
            let position = dragged ?? player.position(at: player.isPlaying ? timeline.date : .now)
            HStack(spacing: 8) {
                Text(Duration.milliseconds(Int(position)), format: .time(pattern: .minuteSecond))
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
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

struct SleeveView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("movingSleeve") private var movingSleeve = true

    var body: some View {
        let player = model.player
        ZStack {
            LacquerView(artwork: player.item?.cover(preferring: ["default", "large", "small"]), isPlaying: player.isPlaying && movingSleeve)
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ArtworkView(url: player.item?.cover(), side: 232)
                        .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 22)
                    if model.engine.phase == .pairing {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Pair the player")
                                .font(.system(.title3, design: .serif, weight: .semibold))
                            Text("Open Spotify on your phone or on this Mac, open its devices list and choose Lyrebird. You only do this once.")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.75))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.item?.name ?? "Nothing playing")
                            .font(.system(.title2, design: .serif, weight: .semibold))
                        Text(player.item?.artistLine ?? "")
                            .foregroundStyle(.white.opacity(0.75))
                        if let album = player.item?.parent?.name {
                            Text(album)
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    let upcoming = player.upcoming.filter { !$0.item.name.isEmpty }
                    if !upcoming.isEmpty {
                        Text("Up Next")
                            .font(.caption.weight(.semibold))
                            .textCase(.uppercase)
                            .foregroundStyle(.white.opacity(0.55))
                            .padding(.top, 10)
                        ForEach(Array(upcoming.prefix(12).enumerated()), id: \.offset) { _, entry in
                            HStack(spacing: 10) {
                                ArtworkView(url: entry.item.cover(preferring: ["small", "default"]), side: 30)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(entry.item.name).font(.callout).lineLimit(1)
                                    Text(entry.item.artistLine)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.6))
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .environment(\.colorScheme, .dark)
    }
}
