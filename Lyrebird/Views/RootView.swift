import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var shelf: Shelf? = .liked
    @State private var showsSleeve = true

    private var needsSetup: Bool {
        switch model.engine.phase {
        case .idle: false
        case .needsKey, .needsPlayer, .installing, .expired: true
        case .starting, .pairing, .ready, .failed: !model.account.isSignedIn
        }
    }

    var body: some View {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["LYREBIRD_SLEEVE_PREVIEW"] {
            LacquerView(artwork: URL(filePath: path), isPlaying: ProcessInfo.processInfo.environment["LYREBIRD_SLEEVE_PAUSED"] == nil)
                .ignoresSafeArea()
        } else {
            content
        }
        #else
        content
        #endif
    }

    @ViewBuilder private var content: some View {
        if model.engine.phase == .idle {
            Color.clear
        } else if needsSetup {
            ScrollView {
                SetupView()
                    .frame(maxWidth: 520)
                    .padding(40)
                    .frame(maxWidth: .infinity)
            }
        } else {
            browser
        }
    }

    private var browser: some View {
        @Bindable var model = model
        return NavigationSplitView {
            Sidebar(shelf: $shelf)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } detail: {
            NavigationStack {
                ShelfView(shelf: shelf ?? .liked)
                    .navigationDestination(for: Album.self) { album in
                        CollectionView(source: .album(album))
                    }
                    .navigationDestination(for: Playlist.self) { playlist in
                        CollectionView(source: .shelf(.playlist(playlist)))
                    }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TransportBar()
            }
        }
        .onKeyPress(.space) {
            model.player.toggle()
            return .handled
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: "Search Spotify")
        .onChange(of: model.query) { _, text in
            if !text.isEmpty { shelf = .search }
        }
        .task(id: model.query) { await model.search() }
        .inspector(isPresented: $showsSleeve) {
            SleeveView()
                .inspectorColumnWidth(min: 260, ideal: 320, max: 420)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Toggle("Now Playing", systemImage: "sidebar.trailing", isOn: $showsSleeve)
                            .help("Show or hide the now-playing sleeve")
                    }
                    .visibilityPriority(.high)
                }
        }
        .asyncImageURLSession(ArtworkCache.session)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var shelf: Shelf?

    var body: some View {
        List(selection: $shelf) {
            Section("Library") {
                Label("Liked Songs", systemImage: "heart").tag(Shelf.liked)
                Label("Albums", systemImage: "square.stack").tag(Shelf.albums)
                if !model.query.isEmpty {
                    Label("Search", systemImage: "magnifyingglass").tag(Shelf.search)
                }
            }
            Section("Playlists") {
                ForEach(model.playlists) { playlist in
                    Text(playlist.name.isEmpty ? "Untitled" : playlist.name)
                        .lineLimit(1)
                        .tag(Shelf.playlist(playlist))
                }
            }
        }
        .overlay(alignment: .bottom) {
            if model.isLoadingLibrary {
                ProgressView().controlSize(.small).padding(8)
            }
        }
    }
}

struct ShelfView: View {
    @Environment(AppModel.self) private var model
    var shelf: Shelf

    var body: some View {
        switch shelf {
        case .liked, .playlist:
            CollectionView(source: .shelf(shelf))
                .id(shelf)
        case .albums:
            AlbumGrid(albums: model.albums)
                .navigationTitle("Albums")
        case .search:
            SearchView()
                .navigationTitle("Search")
        }
    }
}
