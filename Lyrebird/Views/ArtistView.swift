import SwiftUI

struct ArtistView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    var link: ArtistLink
    @State private var isLoading = true
    @State private var revealed = false

    private var page: ArtistPage? {
        model.artistPages[link.id]
    }

    var body: some View {
        Group {
            if let page {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(page)
                            .reveal(0, shown: revealed)
                        if !page.popular.isEmpty {
                            section("Popular", index: 1) {
                                VStack(spacing: 0) {
                                    ForEach(page.popular.enumerated(), id: \.element.id) { index, track in
                                        Button {
                                            model.play(track, in: Collection(title: page.artist.name, subtitle: "", uri: nil, artwork: nil, tracks: page.popular))
                                        } label: {
                                            TrackRow(number: index + 1, track: track)
                                                .padding(.horizontal, 10)
                                                .frame(height: 30)
                                                .contentShape(.rect)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu { TrackMenu(tracks: [track]) }
                                    }
                                }
                            }
                        }
                        if !page.albums.isEmpty {
                            section("Albums", index: 2) { shelf(page.albums) }
                        }
                        if !page.singles.isEmpty {
                            section("Singles and EPs", index: 3) { shelf(page.singles) }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 16)
                }
                .scrollContentBackground(.hidden)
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
            _ = await model.artistPage(link)
            isLoading = false
        }
    }

    private func header(_ page: ArtistPage) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            AsyncImage(request: page.artist.images?.best(for: 140).map(ArtworkCache.request), transaction: Transaction(animation: Motion.enter)) { phase in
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
                Text("Artist")
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(page.artist.name)
                    .font(.system(size: 40, weight: .semibold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let line = subtitle(page.artist) {
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button("Play", systemImage: "play.fill") { model.player.play(uri: page.artist.uri) }
                            .buttonStyle(.glassProminent)
                        Button(page.following ? "Following" : "Follow", systemImage: page.following ? "checkmark" : "plus") {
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

    private func subtitle(_ artist: ArtistDetail) -> String? {
        var parts: [String] = []
        if let total = artist.followers?.total, total > 0 {
            parts.append("\(total.formatted(.number.notation(.compactName))) followers")
        }
        if let genres = artist.genres, !genres.isEmpty {
            parts.append(genres.prefix(3).joined(separator: ", "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func section(_ title: String, index: Int, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
            content()
        }
        .reveal(index, shown: revealed)
    }

    private func shelf(_ albums: [Album]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 6) {
                ForEach(albums) { album in
                    Button { model.go(to: album) } label: {
                        AlbumCard(album: album)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
    }
}
