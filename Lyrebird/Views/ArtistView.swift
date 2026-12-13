import SwiftUI

struct ArtistView: View {
    @Environment(AppModel.self) private var model
    var link: ArtistLink
    @State private var isLoading = true
    @State private var revealed = false
    @State private var fetched = false

    private var page: ArtistPage? {
        model.artistPages[link.id]
    }

    var body: some View {
        Group {
            if let page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ArtistHeader(page: page, link: link)
                            .reveal(0, shown: revealed || !fetched)
                        if !page.popular.isEmpty {
                            ArtistSection(title: "Popular") {
                                PopularList(artist: page.artist.name, tracks: page.popular)
                            }
                            .reveal(1, shown: revealed || !fetched)
                        }
                        if !page.albums.isEmpty {
                            ArtistSection(title: "Albums") { AlbumShelf(albums: page.albums) }
                                .reveal(2, shown: revealed || !fetched)
                        }
                        if !page.singles.isEmpty {
                            ArtistSection(title: "Singles and EPs") { AlbumShelf(albums: page.singles) }
                                .reveal(3, shown: revealed || !fetched)
                        }
                    }
                    .padding(.horizontal, Gutter.content)
                    .padding(.vertical, 16)
                }
                .scrollContentBackground(.hidden)
                .swipeActionsContainer()
                .task { revealed = true }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(link.name)
        .task(id: link) {
            guard page == nil else {
                isLoading = false
                return
            }
            isLoading = true
            fetched = true
            _ = await model.artistPage(link)
            isLoading = false
        }
    }
}

struct ArtistHeader: View {
    @Environment(AppModel.self) private var model
    var page: ArtistPage
    var link: ArtistLink

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            AsyncImage(
                request: page.artist.images?.best(for: 140).map(ArtworkCache.request),
                transaction: Transaction(animation: Motion.enter)
            ) { phase in
                if let image = phase.image {
                    image.resizable().aspectRatio(contentMode: .fill).transition(.opacity)
                } else {
                    Circle().fill(.white.opacity(0.08))
                        .overlay { Image(systemName: "music.mic").font(.system(size: 40)).foregroundStyle(.tint) }
                }
            }
            .frame(width: 140, height: 140)
            .clipShape(.circle)
            .shadow(color: .black.opacity(0.4), radius: 18, y: 10)

            VStack(alignment: .leading, spacing: 6) {
                Text("ARTIST")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(page.artist.name)
                    .font(.system(size: 40, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                ArtistFacts(artist: page.artist)
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button("Play", systemImage: "play.fill") { model.player.play(uri: page.artist.uri) }
                            .buttonStyle(.glassProminent)
                        Button(
                            page.following ? "Following" : "Follow", systemImage: page.following ? "checkmark" : "plus"
                        ) {
                            Task { await model.setFollowing(!page.following, link) }
                        }
                        .buttonStyle(.glass)
                        .contentTransition(.symbolEffect(.replace))
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

struct ArtistFacts: View {
    var artist: ArtistDetail

    var body: some View {
        HStack(spacing: 4) {
            if let total = artist.followers?.total, total > 0 {
                Text("\(total, format: .number.notation(.compactName)) followers")
            }
            if let total = artist.followers?.total, total > 0, let genres = artist.genres, !genres.isEmpty {
                Text(verbatim: "·")
            }
            if let genres = artist.genres, !genres.isEmpty {
                Text(genres.prefix(3), format: .list(type: .and, width: .narrow))
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

struct ArtistSection<Content: View>: View {
    var title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
            content
        }
    }
}

struct PopularList: View {
    @Environment(AppModel.self) private var model
    var artist: String
    var tracks: [Track]

    var body: some View {
        let playing = model.player.item?.uri
        let isPlaying = model.player.isPlaying
        let liked = model.likedURIs
        VStack(spacing: 0) {
            ForEach(tracks.enumerated(), id: \.element.id) { index, track in
                Button {
                    model.play(
                        track, in: Collection(title: artist, subtitle: "", uri: nil, artwork: nil, tracks: tracks))
                } label: {
                    TrackRow(
                        number: index + 1,
                        track: track,
                        isCurrent: track.uri == playing,
                        isPlaying: track.uri == playing && isPlaying,
                        isLiked: liked.contains(track.uri)
                    )
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu { TrackMenu(tracks: [track]) }
                .draggable(track)
                .swipeActions(edge: .leading) {
                    TrackSwipeLike(track: track, liked: liked.contains(track.uri))
                }
                .swipeActions(edge: .trailing) {
                    TrackSwipeQueue(track: track)
                }
            }
        }
    }
}

struct AlbumShelf: View {
    @Environment(AppModel.self) private var model
    var albums: [Album]

    var body: some View {
        let saved = model.savedAlbumIDs
        ScrollView(.horizontal) {
            LazyHStack(spacing: 6) {
                ForEach(albums) { album in
                    Button {
                        model.go(to: album)
                    } label: {
                        AlbumCard(album: album)
                    }
                    .buttonStyle(.pressCard)
                    .contextMenu { AlbumMenu(album: album, saved: saved.contains(album.id)) }
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, -Gutter.card)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
    }
}
