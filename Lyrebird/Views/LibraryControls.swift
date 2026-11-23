import SwiftUI

struct LikeButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    var track: Track

    var body: some View {
        let liked = model.isLiked(track.uri)
        Button(liked ? "Remove from Liked Songs" : "Add to Liked Songs", systemImage: liked ? "heart.fill" : "heart") {
            Task { await model.setLiked(!liked, track) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(PressStyle())
        .foregroundStyle(liked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .contentTransition(.symbolEffect(.replace))
        .symbolEffect(.bounce, value: reduce ? false : liked)
        .help(liked ? "Remove from Liked Songs" : "Add to Liked Songs")
    }
}

struct TrackMenu: View {
    @Environment(AppModel.self) private var model
    var tracks: [Track]

    var body: some View {
        let unliked = tracks.filter { !model.isLiked($0.uri) }
        if unliked.isEmpty {
            Button(tracks.count == 1 ? "Remove from Liked Songs" : "Remove \(tracks.count) from Liked Songs") {
                Task { for track in tracks { await model.setLiked(false, track) } }
            }
        } else {
            Button(unliked.count == 1 ? "Add to Liked Songs" : "Add \(unliked.count) to Liked Songs") {
                Task { for track in unliked { await model.setLiked(true, track) } }
            }
        }
        if tracks.count == 1, let track = tracks.first {
            if track.album?.uri != nil {
                Button("Go to Album") { model.goToAlbum(of: track) }
            }
            let artists = track.artistLinks
            if artists.count == 1, let artist = artists.first {
                Button("Go to Artist") { model.go(to: artist) }
            } else if artists.count > 1 {
                Menu("Go to Artist") {
                    ForEach(artists) { artist in
                        Button(artist.name) { model.go(to: artist) }
                    }
                }
            }
            Divider()
        }
        Menu("Add to Playlist") {
            Button("New Playlist…") { model.prompt = .create(tracks) }
            if !model.editablePlaylists.isEmpty { Divider() }
            ForEach(model.editablePlaylists) { playlist in
                Button(playlist.name.isEmpty ? "Untitled" : playlist.name) {
                    Task { await model.add(tracks, to: playlist) }
                }
            }
        }
    }
}

enum PlaylistPrompt: Identifiable {
    case create([Track])
    case rename(Playlist)

    var id: String {
        switch self {
        case let .create(tracks): "create-\(tracks.map(\.uri).joined())"
        case let .rename(playlist): "rename-\(playlist.id)"
        }
    }
}

struct PlaylistPrompts: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .alert(title(for: model.prompt), item: $model.prompt) { prompt in
                TextField("Name", text: $name)
                Button(isCreate(prompt) ? "Create" : "Rename") {
                    let chosen = name
                    Task {
                        switch prompt {
                        case let .create(tracks): await model.createPlaylist(named: chosen, adding: tracks)
                        case let .rename(playlist): await model.rename(playlist, to: chosen)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                if case let .create(tracks) = prompt, !tracks.isEmpty {
                    Text(tracks.count == 1 ? "“\(tracks[0].name)” will be added to it." : "\(tracks.count) songs will be added to it.")
                }
            }
            .onChange(of: model.prompt?.id) {
                if case let .rename(playlist) = model.prompt { name = playlist.name } else { name = "" }
            }
            .confirmationDialog("Remove this playlist?", item: $model.deleting, titleVisibility: .visible) { playlist in
                Button(model.canEdit(playlist) ? "Delete “\(playlist.name)”" : "Remove “\(playlist.name)”", role: .destructive) {
                    Task { await model.delete(playlist) }
                }
            } message: { playlist in
                Text(model.canEdit(playlist)
                    ? "It leaves your library. Spotify can restore playlists you made from your account page."
                    : "It leaves your library. You can follow it again from search.")
            }
    }

    private func title(for prompt: PlaylistPrompt?) -> String {
        if case .rename = prompt { return "Rename Playlist" }
        return "New Playlist"
    }

    private func isCreate(_ prompt: PlaylistPrompt) -> Bool {
        if case .create = prompt { return true }
        return false
    }
}

struct ReconnectCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.account.missingScopes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Let Lyrebird edit playlists and follow artists")
                    .font(.callout.weight(.semibold))
                Text("Spotify needs you to approve the new permissions once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(model.account.isSigningIn ? "Waiting for Spotify…" : "Approve in Browser") {
                    Task { await model.account.signIn() }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                .disabled(model.account.isSigningIn)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(.accentColor.opacity(0.15)), in: .rect(cornerRadius: 16))
            .padding(10)
        }
    }
}
