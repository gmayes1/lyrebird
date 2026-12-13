import SwiftUI

struct CollectionView: View {
    enum Source: Hashable {
        case shelf(Shelf)
        case album(Album)
    }

    @Environment(AppModel.self) private var model
    var source: Source
    @State private var isLoading = true
    @State private var selection: Set<TrackEntry.ID> = []
    @State private var revealed = false
    @State private var fetched = false

    private var key: String? {
        switch source {
        case .shelf(let shelf): AppModel.key(for: shelf)
        case .album(let album): album.uri
        }
    }

    private var collection: Collection? {
        key.map { model.slot(for: $0).collection } ?? nil
    }

    private var playlist: Playlist? {
        guard case .shelf(.playlist(let playlist)) = source else { return nil }
        return model.playlists.first { $0.id == playlist.id } ?? playlist
    }

    var body: some View {
        Group {
            if let collection {
                let playing = model.player.item?.uri
                let isPlaying = model.player.isPlaying
                let liked = model.likedURIs
                let editable = playlist.flatMap { model.canEdit($0) ? $0 : nil }
                List(selection: $selection) {
                    CollectionHeader(
                        collection: collection, symbol: source == .shelf(.liked) ? "heart.fill" : "music.note"
                    )
                    .listRowSeparator(.hidden)
                    .reveal(0, shown: revealed || !fetched)
                    if !collection.isListable {
                        Text(
                            "Spotify only lets personal apps list the songs of playlists you made or collaborate on. Play still works and the queue fills in as it plays."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .listRowSeparator(.hidden)
                    }
                    if let playlist, model.canReorder(playlist) {
                        ForEach(collection.entries) { entry in
                            row(
                                entry, in: collection, editable: editable, playing: playing, isPlaying: isPlaying,
                                liked: liked)
                        }
                        .reorderable()
                    } else {
                        ForEach(collection.entries) { entry in
                            row(
                                entry, in: collection, editable: editable, playing: playing, isPlaying: isPlaying,
                                liked: liked
                            )
                            .draggable(containerItemID: entry.id)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 24)
                .reorderContainer(for: TrackEntry.self) { difference in
                    guard let playlist else { return }
                    let target: TrackEntry.ID? =
                        switch difference.destination.position {
                        case .before(let id): id
                        case .end: nil
                        }
                    Task { await model.move(difference.sources, before: target, in: playlist) }
                }
                .dragContainer(for: TrackEntry.self) { ids in
                    let chosen = Set(ids)
                    return collection.entries.filter { chosen.contains($0.id) }
                }
                .task { revealed = true }
                .contextMenu(forSelectionType: TrackEntry.ID.self) { ids in
                    let chosen = Self.tracks(ids, in: collection)
                    if let first = chosen.first {
                        Button("Play") { model.play(first, in: collection) }
                        Button("Add ^[\(chosen.count) song](inflect: true) to Queue") {
                            for track in chosen { model.player.enqueue(uri: track.uri) }
                        }
                        Divider()
                        TrackMenu(tracks: chosen)
                        if let playlist, model.canEdit(playlist) {
                            Divider()
                            Button(
                                "Remove ^[\(chosen.count) song](inflect: true) from This Playlist", role: .destructive
                            ) {
                                let entries = collection.entries.filter { ids.contains($0.id) }
                                Task { await model.remove(entries, from: playlist) }
                            }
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
                    .transition(.opacity)
            } else {
                ContentUnavailableView(
                    "Couldn't Load",
                    systemImage: "exclamationmark.triangle",
                    description: Text(model.lastFailure ?? "Spotify did not answer.")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(collection?.title ?? "")
        .task(id: source) {
            guard collection == nil else {
                isLoading = false
                return
            }
            isLoading = true
            fetched = true
            switch source {
            case .shelf(let shelf): _ = await model.collection(for: shelf)
            case .album(let album): _ = await model.collection(for: album)
            }
            isLoading = false
        }
    }

    private func row(
        _ entry: TrackEntry, in collection: Collection, editable: Playlist?, playing: String?, isPlaying: Bool,
        liked: Set<String>
    ) -> some View {
        let isCurrent = entry.track.uri == playing
        return TrackRow(
            number: entry.number,
            track: entry.track,
            showsAlbum: !collection.isAlbum,
            isCurrent: isCurrent,
            isPlaying: isCurrent && isPlaying,
            isLiked: liked.contains(entry.track.uri)
        )
        .listRowSeparator(.hidden)
        .reveal(entry.number, shown: revealed || !fetched)
        .swipeActions(edge: .leading) {
            TrackSwipeLike(track: entry.track, liked: liked.contains(entry.track.uri))
        }
        .swipeActions(edge: .trailing) {
            if let editable {
                Button("Remove", systemImage: "minus.circle", role: .destructive) {
                    Task { await model.remove([entry], from: editable) }
                }
            }
            TrackSwipeQueue(track: entry.track)
        }
    }

    static func tracks(_ ids: Set<TrackEntry.ID>, in collection: Collection) -> [Track] {
        collection.entries.filter { ids.contains($0.id) }.map(\.track)
    }

}

struct CollectionHeader: View {
    @Environment(AppModel.self) private var model
    var collection: Collection
    var symbol: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            ArtworkView(url: collection.artwork, side: 96, symbol: symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(collection.title)
                    .font(.system(.title, design: .serif, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if !collection.subtitle.isEmpty {
                        Text(collection.subtitle)
                    }
                    if collection.isListable {
                        Text(
                            "^[\(collection.tracks.count) track](inflect: true) · \(Duration.milliseconds(collection.totalMs), format: .units(allowed: [.hours, .minutes], width: .abbreviated))"
                        )
                        .foregroundStyle(.tertiary)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Button("Play", systemImage: "play.fill") { model.play(collection) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
                    .disabled(collection.tracks.isEmpty && collection.uri == nil)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

struct TrackRow: View {
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.accessibilityReduceMotion) private var reduce
    var number: Int
    var track: Track
    var showsAlbum = true
    var isCurrent: Bool
    var isPlaying: Bool
    var isLiked: Bool
    @State private var hovering = false

    private var highlight: AnyShapeStyle {
        isCurrent && prominence != .increased ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
    }

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .trailing) {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .symbolEffect(.variableColor.iterative, isActive: isPlaying && !reduce)
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(highlight)
                        .transition(reduce ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                } else {
                    Text(number, format: .number)
                        .foregroundStyle(.tertiary)
                        .transition(.opacity)
                }
            }
            .font(.caption.monospacedDigit())
            .frame(width: 28, alignment: .trailing)

            Text(track.name)
                .foregroundStyle(highlight)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(track.artistLine)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 240, alignment: .leading)
            if showsAlbum {
                Text(track.album?.name ?? "")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            LikeButton(track: track, liked: isLiked)
                .opacity(isLiked || hovering ? 1 : 0)
            Text(Duration.milliseconds(track.durationMs), format: .time(pattern: .minuteSecond))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .onHover { hovering = $0 }
        .font(.callout)
        .lineLimit(1)
        .opacity(track.canPlay ? 1 : 0.4)
        .animation(Motion.enter, value: isCurrent)
        .listRowBackground(isCurrent ? PlayingRowGlass() : nil)
    }
}

struct ArtworkView: View {
    var url: URL?
    var side: CGFloat
    var symbol = "music.note"

    var body: some View {
        AsyncImage(request: url.map(ArtworkCache.request), transaction: Transaction(animation: Motion.enter)) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Rectangle()
                    .fill(.white.opacity(0.08))
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: side * 0.3))
                            .foregroundStyle(.tint)
                    }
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 176), spacing: 6)], spacing: 6) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        AlbumCard(album: album)
                    }
                    .buttonStyle(.pressCard)
                    .swipeActions(edge: .trailing) {
                        AlbumSwipeSave(album: album, saved: true)
                    }
                    .contextMenu { AlbumMenu(album: album, saved: true) }
                }
            }
            .padding(.vertical, Gutter.content)
            .padding(.horizontal, Gutter.content - Gutter.card)
        }
        .swipeActionsContainer()
        .overlay {
            if albums.isEmpty {
                ContentUnavailableView("No Saved Albums", systemImage: "square.stack")
            }
        }
    }
}

struct TrackSwipeLike: View {
    @Environment(AppModel.self) private var model
    var track: Track
    var liked: Bool

    var body: some View {
        Button(liked ? "Unlike" : "Like", systemImage: liked ? "heart.slash.fill" : "heart.fill") {
            Task { await model.setLiked(!liked, track) }
        }
        .tint(.pink)
    }
}

struct TrackSwipeQueue: View {
    @Environment(AppModel.self) private var model
    var track: Track

    var body: some View {
        Button("Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
            model.player.enqueue(uri: track.uri)
        }
        .tint(.indigo)
    }
}

struct AlbumSwipeSave: View {
    @Environment(AppModel.self) private var model
    var album: Album
    var saved: Bool

    var body: some View {
        Button(
            saved ? "Remove" : "Save", systemImage: saved ? "minus.circle" : "plus.circle",
            role: saved ? .destructive : nil
        ) {
            Task { await model.setSaved(!saved, album) }
        }
        .tint(saved ? nil : .green)
    }
}

struct AlbumMenu: View {
    @Environment(AppModel.self) private var model
    var album: Album
    var saved: Bool

    var body: some View {
        Button("Play") { model.player.play(uri: album.uri) }
        if saved {
            Button("Remove from Library", role: .destructive) { Task { await model.setSaved(false, album) } }
        } else {
            Button("Save to Library") { Task { await model.setSaved(true, album) } }
        }
    }
}

struct AlbumCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var album: Album
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkView(url: album.images?.best(for: 160), side: 128)
                .scaleEffect(hovering && !reduce ? 1.03 : 1)
                .shadow(color: .black.opacity(hovering ? 0.45 : 0), radius: 14, y: 8)
            Text(album.name)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Text(album.artistLine)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 128, alignment: .leading)
        .padding(Gutter.card)
        .glassEffect(hovering ? .regular.interactive() : .identity, in: .rect(cornerRadius: 18))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<Track.ID> = []

    var body: some View {
        let results = model.results
        let tracks = results.tracks?.items ?? []
        let playing = model.player.item?.uri
        let isPlaying = model.player.isPlaying
        let liked = model.likedURIs
        List(selection: $selection) {
            if !tracks.isEmpty {
                Section("Songs") {
                    ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                        TrackRow(
                            number: index + 1,
                            track: track,
                            isCurrent: track.uri == playing,
                            isPlaying: track.uri == playing && isPlaying,
                            isLiked: liked.contains(track.uri)
                        )
                        .listRowSeparator(.hidden)
                        .listSectionSeparator(.hidden)
                        .draggable(containerItemID: track.id)
                        .swipeActions(edge: .leading) {
                            TrackSwipeLike(track: track, liked: liked.contains(track.uri))
                        }
                        .swipeActions(edge: .trailing) {
                            TrackSwipeQueue(track: track)
                        }
                    }
                }
            }
            if let albums = results.albums?.items, !albums.isEmpty {
                Section("Albums") {
                    ForEach(albums) { album in
                        NavigationLink(value: album) {
                            HStack(spacing: 10) {
                                ArtworkView(url: album.images?.best(for: 64), side: 28)
                                Text(album.name)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(album.artistLine)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: 240, alignment: .leading)
                            }
                            .font(.callout)
                            .lineLimit(1)
                        }
                        .listRowSeparator(.hidden)
                        .listSectionSeparator(.hidden)
                    }
                }
            }
            if let playlists = results.playlists?.items, !playlists.isEmpty {
                Section("Playlists") {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: playlist) {
                            HStack(spacing: 10) {
                                ArtworkView(url: playlist.images?.best(for: 64), side: 28)
                                Text(playlist.name)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.callout)
                            .lineLimit(1)
                        }
                        .listRowSeparator(.hidden)
                        .listSectionSeparator(.hidden)
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 24)
        .dragContainer(for: Track.self) { ids in
            let chosen = Set(ids)
            return tracks.filter { chosen.contains($0.id) }
        }
        .contextMenu(forSelectionType: Track.ID.self) { ids in
            let chosen = tracks.filter { ids.contains($0.id) }
            if let first = chosen.first {
                Button("Play") { model.play(first, in: nil) }
                Button("Add ^[\(chosen.count) song](inflect: true) to Queue") {
                    for track in chosen { model.player.enqueue(uri: track.uri) }
                }
                Divider()
                TrackMenu(tracks: chosen)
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
