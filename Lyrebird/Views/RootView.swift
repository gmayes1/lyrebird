import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var shelf: Shelf? = .liked
    @State private var showsSleeve = true
    @State private var accent: Accent?
    @AppStorage("movingSleeve") private var movingSleeve = true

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
                .frame(minWidth: 760, minHeight: 560)
        } else if needsSetup {
            ScrollView {
                SetupView()
                    .frame(maxWidth: 520)
                    .padding(40)
                    .frame(maxWidth: .infinity)
            }
            .frame(minWidth: 760, minHeight: 560)
        } else {
            browser
        }
    }

    private var browser: some View {
        @Bindable var model = model
        let cover = model.player.item?.cover(preferring: ["default", "large", "small"])
        return NavigationSplitView {
            Sidebar(shelf: $shelf, accent: accent?.color)
                .scrollContentBackground(.hidden)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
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
            .safeAreaBar(edge: .bottom, spacing: 0) {
                TransportBar()
            }
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .navigationSplitViewColumnWidth(min: 500, ideal: 720)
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
        .frame(minWidth: showsSleeve ? 1060 : 760, minHeight: 560)
        .background {
            LacquerView(artwork: cover, isPlaying: model.player.isPlaying && movingSleeve)
                .ignoresSafeArea()
        }
        .containerBackground(.clear, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .tint(accent?.color)
        .animation(.easeInOut(duration: 1.2), value: accent)
        .task(id: cover) {
            guard let cover else { return }
            let swatch = await Swatch.load(cover)
            guard !Task.isCancelled else { return }
            accent = swatch.flatMap(Accent.init)
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var shelf: Shelf?
    var accent: Color?

    var body: some View {
        List(selection: $shelf) {
            Section("Library") {
                entry("Liked Songs", symbol: "heart").tag(Shelf.liked)
                entry("Albums", symbol: "square.stack").tag(Shelf.albums)
                if !model.query.isEmpty {
                    entry("Search", symbol: "magnifyingglass").tag(Shelf.search)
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

    private func entry(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(accent.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tint))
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
