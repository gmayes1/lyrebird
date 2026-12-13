import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    @State private var shelf: Shelf? = .liked
    @State private var showsSleeve = true
    @State private var showsSidebar = true
    @State private var layout = LayoutMetrics()

    private static let sidebarWidth: CGFloat = 220
    private static let gap: CGFloat = 10
    private static let sleeveWidth = SleeveView.width
    private static let mainMinWidth: CGFloat = 600

    private var searchOffset: CGFloat {
        ((showsSidebar ? Self.sidebarWidth + Self.gap : 0) - (showsSleeve ? Self.sleeveWidth + Self.gap : 0)) / 2
    }

    private var minimumWidth: CGFloat {
        Self.mainMinWidth + Self.gap * 2 + (showsSidebar ? Self.sidebarWidth + Self.gap : 0)
            + (showsSleeve ? Self.sleeveWidth + Self.gap : 0)
    }
    #if DEBUG
        @State private var filePulse: FilePulse?
    #endif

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
                MosaicView(
                    artwork: URL(filePath: path),
                    isPlaying: ProcessInfo.processInfo.environment["LYREBIRD_SLEEVE_PAUSED"] == nil, pulse: model.pulse
                )
                .ignoresSafeArea()
                .task {
                    guard let file = ProcessInfo.processInfo.environment["LYREBIRD_PULSE_FILE"] else { return }
                    filePulse = try? FilePulse(url: URL(filePath: file), feed: model.pulse)
                    try? filePulse?.start()
                }
            } else {
                content
            }
        #else
            content
        #endif
    }

    @ViewBuilder private var content: some View {
        if phase == .background {
            Color.clear
                .frame(minWidth: minimumWidth, minHeight: 560)
        } else if model.engine.phase == .idle {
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
        return GlassEffectContainer(spacing: 0) {
            HStack(spacing: Self.gap) {
                if showsSidebar {
                    Sidebar(shelf: $shelf)
                        .padding(.vertical, 8)
                        .frame(width: Self.sidebarWidth)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26))
                        .glassEffectTransition(.materialize)
                        .transition(Motion.panelTransition(edge: .leading, reduce: reduce))
                }
                NavigationStack(path: $model.path) {
                    ShelfView(shelf: shelf ?? .liked)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .navigationDestination(for: Album.self) { album in
                            CollectionView(source: .album(album))
                        }
                        .navigationDestination(for: Playlist.self) { playlist in
                            CollectionView(source: .shelf(.playlist(playlist)))
                        }
                        .navigationDestination(for: ArtistLink.self) { artist in
                            ArtistView(link: artist)
                        }
                }
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    TransportBar()
                }
                .scrollEdgeEffectStyle(.soft, for: .all)
                .frame(minWidth: Self.mainMinWidth, maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { layout.mainWidth = $0 }
                if showsSleeve {
                    SleeveView()
                        .frame(width: Self.sleeveWidth)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26))
                        .glassEffectTransition(.materialize)
                        .transition(Motion.panelTransition(edge: .trailing, reduce: reduce))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding([.horizontal, .bottom], Self.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduce ? Motion.exit : Motion.drawer, value: showsSidebar)
        .animation(reduce ? Motion.exit : Motion.drawer, value: showsSleeve)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Toggle("Sidebar", systemImage: "sidebar.leading", isOn: $showsSidebar)
                    .help("Show or hide the sidebar")
            }
            ToolbarItem(placement: .principal) {
                SearchField(shelf: $shelf, layout: layout)
                    .offset(x: searchOffset)
                    .animation(reduce ? nil : Motion.drawer, value: searchOffset)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .primaryAction) {
                Toggle("Now Playing", systemImage: "sidebar.trailing", isOn: $showsSleeve)
                    .help("Show or hide the now-playing sleeve")
            }
            .visibilityPriority(.high)
        }
        .toolbar(removing: .title)
        .onKeyPress(.space) {
            model.player.toggle()
            return .handled
        }
        .onChange(of: shelf) { model.path = NavigationPath() }
        .modifier(SearchSync(shelf: $shelf))
        .asyncImageURLSession(ArtworkCache.session)
        .modifier(PlaylistPrompts())
        .frame(minWidth: minimumWidth, minHeight: 560)
        .modifier(CoverStyle())
        .containerBackground(.clear, for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .preferredColorScheme(.dark)
        .modifier(PulseSync())
    }
}

enum Gutter {
    static let content: CGFloat = 16
    static let card: CGFloat = 8
}

@Observable
final class LayoutMetrics {
    var mainWidth: CGFloat = 700

    var searchWidth: CGFloat {
        min(560, max(260, mainWidth - 48))
    }
}

struct CoverStyle: ViewModifier {
    @Environment(AppModel.self) private var model
    @AppStorage("movingSleeve") private var movingSleeve = true
    @AppStorage("beatSync") private var beatSync = true
    @State private var accent: Accent?

    func body(content: Content) -> some View {
        let cover = model.player.item?.cover(preferring: ["default", "large", "small"])
        content
            .environment(\.accent, accent?.color)
            .tint(accent?.color)
            .animation(.easeInOut(duration: 1.2), value: accent)
            .background {
                MosaicView(
                    artwork: cover, isPlaying: model.player.isPlaying && movingSleeve,
                    pulse: beatSync ? model.pulse : nil
                )
                .ignoresSafeArea()
            }
            .task(id: cover) {
                guard let cover else { return }
                let swatch = await Swatch.load(cover)
                guard !Task.isCancelled else { return }
                accent = swatch.flatMap(Accent.init)
            }
    }
}

struct PulseSync: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("movingSleeve") private var movingSleeve = true
    @AppStorage("beatSync") private var beatSync = true

    func body(content: Content) -> some View {
        let wanted = beatSync && movingSleeve && !reduceMotion && model.player.isPlaying && model.engine.phase == .ready
        content
            .onChange(of: wanted, initial: true) { _, wanted in model.listen(wanted) }
            .onDisappear { model.listen(false) }
            .onChange(of: model.player.item?.uri) { model.restartPulse() }
            .onChange(of: model.player.seeks) { model.restartPulse() }
    }
}

struct SearchSync: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var shelf: Shelf?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.query) { _, text in
                if !text.isEmpty { shelf = .search }
            }
            .task(id: model.query) { await model.search() }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Binding var shelf: Shelf?

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $shelf) {
                Section("Library") {
                    entry("Liked Songs", symbol: "heart.fill").tag(Shelf.liked)
                        .dropDestination(for: Track.self) { tracks, _ in
                            Task { for track in tracks { await model.setLiked(true, track) } }
                        }
                    entry("Albums", symbol: "square.stack.fill").tag(Shelf.albums)
                    if !model.query.isEmpty {
                        entry("Search", symbol: "magnifyingglass").tag(Shelf.search)
                    }
                }
                Section {
                    ForEach(model.playlists) { playlist in
                        Label {
                            Text(playlist.name.isEmpty ? "Untitled" : playlist.name)
                                .lineLimit(1)
                        } icon: {
                            ArtworkView(url: playlist.images?.best(for: 40), side: 18)
                        }
                        .tag(Shelf.playlist(playlist))
                        .dropDestination(for: Track.self, isEnabled: model.canEdit(playlist)) { tracks, _ in
                            Task { await model.add(tracks, to: playlist) }
                        }
                        .contextMenu {
                            if model.canEdit(playlist) {
                                Button("Rename…") { model.prompt = .rename(playlist) }
                                Button("Delete Playlist…", role: .destructive) { model.deleting = playlist }
                            } else {
                                Button("Remove from Library", role: .destructive) { model.deleting = playlist }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Playlists")
                        Spacer()
                        Button("New Playlist", systemImage: "plus") { model.prompt = .create([]) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.press)
                            .help("New Playlist")
                            .padding(.trailing, 6)
                            .dropDestination(for: Track.self) { tracks, _ in
                                model.prompt = .create(tracks)
                            }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .environment(\.sidebarRowSize, .small)
            .animation(Motion.enter, value: model.playlists.count)
            .animation(Motion.enter, value: model.query.isEmpty)
            .overlay(alignment: .bottom) {
                if model.isLoadingLibrary {
                    ProgressView().controlSize(.small).padding(8)
                }
            }
            ReconnectCard()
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

struct SearchField: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Binding var shelf: Shelf?
    var layout: LayoutMetrics
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search songs, albums and playlists", text: $model.query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { shelf = .search }
            if !model.query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.horizontal, 14)
        .frame(width: layout.searchWidth, height: 34)
        .glassEffect(.regular.tint(focused ? accent?.opacity(0.25) : nil).interactive(), in: .capsule)
        .overlay {
            Capsule().strokeBorder(.tint.opacity(focused ? 0.6 : 0), lineWidth: 1)
        }
        .animation(Motion.hover, value: focused)
        .animation(Motion.enter, value: model.query.isEmpty)
        .background {
            Button("Find") { focused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }
}
