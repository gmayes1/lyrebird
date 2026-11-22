import SwiftUI

struct CollectionView: View {
    enum Source: Hashable {
        case shelf(Shelf)
        case album(Album)
    }

    @Environment(AppModel.self) private var model
    var source: Source
    @State private var collection: Collection?
    @State private var isLoading = true
    @State private var selection: Set<TrackEntry.ID> = []

    var body: some View {
        Group {
            if let collection {
                List(selection: $selection) {
                    header(collection)
                        .listRowSeparator(.hidden)
                    if !collection.isListable {
                        Text("Spotify only lets personal apps list the songs of playlists you made or collaborate on. Play still works and the queue fills in as it plays.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .listRowSeparator(.hidden)
                    }
                    ForEach(collection.entries) { entry in
                        TrackRow(number: entry.number, track: entry.track, showsAlbum: collection.uri?.contains(":album:") != true)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: TrackEntry.ID.self) { ids in
                    let chosen = Self.tracks(ids, in: collection)
                    if let first = chosen.first {
                        Button("Play") { model.play(first, in: collection) }
                        Button(chosen.count == 1 ? "Add to Queue" : "Add \(chosen.count) to Queue") {
                            chosen.forEach { model.player.enqueue(uri: $0.uri) }
                        }
                    }
                } primaryAction: { ids in
                    if let first = Self.tracks(ids, in: collection).first {
                        model.play(first, in: collection)
                    }
                }
            } else if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Couldn't Load",
                    systemImage: "exclamationmark.triangle",
                    description: Text(model.lastFailure ?? "Spotify did not answer.")
                )
            }
        }
        .navigationTitle(collection?.title ?? "")
        .task(id: source) {
            isLoading = true
            collection = switch source {
            case let .shelf(shelf): await model.collection(for: shelf)
            case let .album(album): await model.collection(for: album)
            }
            isLoading = false
        }
    }

    private func header(_ collection: Collection) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            ArtworkView(url: collection.artwork, side: 132, symbol: source == .shelf(.liked) ? "heart.fill" : "music.note")
            VStack(alignment: .leading, spacing: 6) {
                Text(collection.title)
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    .lineLimit(2)
                if !collection.subtitle.isEmpty {
                    Text(collection.subtitle)
                        .foregroundStyle(.secondary)
                }
                if collection.isListable {
                    Text("\(collection.tracks.count) tracks · \(Self.length(of: collection.tracks))")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
                Button("Play", systemImage: "play.fill") { model.play(collection) }
                    .buttonStyle(.glassProminent)
                    .padding(.top, 6)
                    .disabled(collection.tracks.isEmpty && collection.uri == nil)
            }
        }
        .padding(.vertical, 12)
    }

    static func tracks(_ ids: Set<TrackEntry.ID>, in collection: Collection) -> [Track] {
        collection.entries.filter { ids.contains($0.id) }.map(\.track)
    }

    static func length(of tracks: [Track]) -> String {
        let seconds = tracks.reduce(0) { $0 + $1.durationMs } / 1000
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

struct TrackRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.backgroundProminence) private var prominence
    var number: Int
    var track: Track
    var showsAlbum = true

    private var isCurrent: Bool {
        model.player.item?.uri == track.uri
    }

    private var highlight: AnyShapeStyle {
        isCurrent && prominence != .increased ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isCurrent {
                    Image(systemName: model.player.isPlaying ? "waveform" : "pause.fill")
                        .symbolEffect(.variableColor.iterative, isActive: model.player.isPlaying)
                        .foregroundStyle(highlight)
                } else {
                    Text(number, format: .number)
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.callout.monospacedDigit())
            .frame(width: 30, alignment: .trailing)

            VStack(alignment: .leading, spacing: 1) {
                Text(track.name)
                    .foregroundStyle(highlight)
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if showsAlbum, let album = track.album?.name {
                Text(album)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
            }
            Text(Duration.milliseconds(track.durationMs), format: .time(pattern: .minuteSecond))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .opacity(track.canPlay ? 1 : 0.4)
    }
}

struct ArtworkView: View {
    var url: URL?
    var side: CGFloat
    var symbol = "music.note"

    var body: some View {
        AsyncImage(request: url.map(ArtworkCache.request)) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Rectangle()
                .fill(.white.opacity(0.08))
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: side * 0.3))
                        .foregroundStyle(.tint)
                }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: max(3, side * 0.05)))
    }
}

struct AlbumGrid: View {
    var albums: [Album]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 18)], spacing: 22) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 6) {
                            ArtworkView(url: album.images?.best(for: 180), side: 150)
                            Text(album.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(album.artistLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(width: 150, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .overlay {
            if albums.isEmpty {
                ContentUnavailableView("No Saved Albums", systemImage: "square.stack")
            }
        }
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<Track.ID> = []

    var body: some View {
        let results = model.results
        let tracks = results.tracks?.items ?? []
        List(selection: $selection) {
            if !tracks.isEmpty {
                Section("Songs") {
                    ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                        TrackRow(number: index + 1, track: track)
                    }
                }
            }
            if let albums = results.albums?.items, !albums.isEmpty {
                Section("Albums") {
                    ForEach(albums) { album in
                        NavigationLink(value: album) {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(album.name).lineLimit(1)
                                    Text(album.artistLine).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } icon: {
                                ArtworkView(url: album.images?.best(for: 36), side: 36)
                            }
                        }
                    }
                }
            }
            if let playlists = results.playlists?.items, !playlists.isEmpty {
                Section("Playlists") {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: playlist) {
                            Label {
                                Text(playlist.name).lineLimit(1)
                            } icon: {
                                ArtworkView(url: playlist.images?.best(for: 36), side: 36)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            let chosen = tracks.filter { ids.contains($0.id) }
            if let first = chosen.first {
                Button("Play") { model.play(first, in: nil) }
                Button(chosen.count == 1 ? "Add to Queue" : "Add \(chosen.count) to Queue") {
                    chosen.forEach { model.player.enqueue(uri: $0.uri) }
                }
            }
        } primaryAction: { ids in
            if let first = tracks.first(where: { ids.contains($0.id) }) {
                model.play(first, in: nil)
            }
        }
        .overlay {
            if results.isEmpty {
                ContentUnavailableView.search(text: model.query)
            }
        }
    }
}
