import Foundation
import Observation
import os

enum Shelf: Hashable {
    case liked
    case albums
    case search
    case playlist(Playlist)
}

struct Collection: Hashable {
    var title: String
    var subtitle: String
    var uri: String?
    var artwork: URL?
    var tracks: [Track]
    var entries: [TrackEntry]
    var isListable: Bool

    init(title: String, subtitle: String, uri: String?, artwork: URL?, tracks: [Track], isListable: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.uri = uri
        self.artwork = artwork
        self.tracks = tracks
        self.entries = TrackEntry.entries(for: tracks)
        self.isListable = isListable
    }
}

@Observable
final class AppModel {
    let engine = SoloistEngine()
    let account = SpotifyAccount()

    private(set) var playlists: [Playlist] = []
    private(set) var albums: [Album] = []
    private(set) var results = SearchResults()
    private(set) var lastFailure: String?
    private(set) var isLoadingLibrary = false

    var query = ""

    @ObservationIgnored private var collections: [String: Collection] = [:]
    @ObservationIgnored private var snapshot = LibrarySnapshot()
    @ObservationIgnored private var saving: Task<Void, Never>?
    static let libraryFreshness: TimeInterval = 15 * 60
    @ObservationIgnored private var deviceID: String?
    @ObservationIgnored private lazy var bridge = NowPlayingBridge(player: engine.player)
    @ObservationIgnored private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "app")
    @ObservationIgnored let pulse = PulseFeed()
    @ObservationIgnored private lazy var tap = SoloistTap(feed: pulse)
    @ObservationIgnored private var tappedPID: pid_t?

    var player: PlayerModel { engine.player }

    func listen(_ wanted: Bool) {
        guard wanted, let pid = engine.playerPID else {
            if tappedPID != nil { tap.stop() }
            tappedPID = nil
            pulse.clear()
            return
        }
        guard tappedPID != pid else { return }
        tappedPID = pid
        tap.start(pid: pid)
    }

    func restartPulse() {
        guard tappedPID != nil else { return }
        tap.listener.reset()
    }

    var api: WebAPI {
        WebAPI { [account] in try await account.token() }
    }

    static var isHostingTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func launch() async {
        guard !Self.isHostingTests else { return }
        if account.isSignedIn, let cached = LibraryStore.load() {
            restore(cached)
        }
        bridge.install()
        async let started: Void = engine.start()
        async let loaded: Void = loadLibrary()
        _ = await (started, loaded)
        #if DEBUG
        await debugAutoplay()
        #endif
    }

    #if DEBUG
    private func debugAutoplay() async {
        let environment = ProcessInfo.processInfo.environment
        guard let wanted = environment["LYREBIRD_DEBUG_PLAYLIST"] else { return }
        let index = environment["LYREBIRD_DEBUG_TRACK"].flatMap(Int.init) ?? 2
        for _ in 0 ..< 40 where engine.phase != .ready {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if engine.phase == .ready,
           let playlist = playlists.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }),
           let whole = await collection(for: .playlist(playlist)), !whole.isListable {
            log.notice("DEBUG autoplay: \(playlist.name, privacy: .public) is play-only, playing it whole")
            if let volume = environment["LYREBIRD_DEBUG_VOLUME"].flatMap(Int.init) { player.setVolume(volume) }
            play(whole)
            await debugReport()
            return
        }
        guard engine.phase == .ready,
              let playlist = playlists.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }),
              let collection = await collection(for: .playlist(playlist)),
              collection.tracks.indices.contains(index)
        else {
            let match = playlists.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) })
            log.notice("DEBUG autoplay: nothing to play (phase \(String(describing: self.engine.phase), privacy: .public), \(self.playlists.count) playlists, match \(match?.name ?? "none", privacy: .public), failure \(self.lastFailure ?? "none", privacy: .public))")
            return
        }
        let track = collection.tracks[index]
        log.notice("DEBUG autoplay: \(track.name, privacy: .public) at \(index) in \(playlist.name, privacy: .public)")
        if let volume = environment["LYREBIRD_DEBUG_VOLUME"].flatMap(Int.init) {
            player.setVolume(volume)
        }
        play(track, in: collection)
        await debugReport()
    }

    private func debugReport() async {
        for second in [3, 8, 14] {
            try? await Task.sleep(for: .seconds(second == 3 ? 3 : second == 8 ? 5 : 6))
            log.notice("DEBUG autoplay +\(second)s: status \(self.player.status.rawValue, privacy: .public), item \(self.player.item?.name ?? "-", privacy: .public), context \(self.player.context?.uri ?? "-", privacy: .public), position \(Int(self.player.position()), privacy: .public) ms, next \(self.player.upcoming.first?.item.name ?? "-", privacy: .public)")
        }
    }
    #endif

    func loadLibrary(force: Bool = false) async {
        guard account.isSignedIn, !isLoadingLibrary else { return }
        if !force, !snapshot.playlists.isEmpty, snapshot.saved.timeIntervalSinceNow > -Self.libraryFreshness { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            let lists = try await api.playlists()
            let present = Set(lists.map(\.id))
            for playlist in lists {
                if let cached = snapshot.playlistTracks[playlist.id], cached.snapshot != playlist.snapshotId {
                    snapshot.playlistTracks[playlist.id] = nil
                    collections[playlist.uri] = nil
                }
            }
            for id in snapshot.playlistTracks.keys where !present.contains(id) {
                snapshot.playlistTracks[id] = nil
            }
            playlists = lists
            snapshot.playlists = lists

            let albumsMark = try await api.albumsHead()
            if albumsMark != snapshot.albumsMark || snapshot.albums.isEmpty {
                albums = try await api.savedAlbums()
                snapshot.albums = albums
                snapshot.albumsMark = albumsMark
            }

            let likedMark = try await api.likedHead()
            if likedMark != snapshot.likedMark {
                snapshot.liked = nil
                snapshot.likedMark = likedMark
                collections["liked"] = nil
            }
            snapshot.saved = .now
            persist()
            lastFailure = nil
            log.notice("Library refreshed: \(lists.count) playlists, \(self.albums.count) albums, liked \(likedMark.total)")
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    private func restore(_ cached: LibrarySnapshot) {
        snapshot = cached
        playlists = cached.playlists
        albums = cached.albums
        if let liked = cached.liked {
            collections["liked"] = Self.likedCollection(liked)
        }
        for playlist in cached.playlists {
            if let tracks = cached.playlistTracks[playlist.id] {
                collections[playlist.uri] = Self.collection(playlist, tracks: tracks.tracks, listable: tracks.listable)
            }
        }
        log.notice("Library restored from cache saved \(cached.saved.formatted(.relative(presentation: .named)), privacy: .public)")
    }

    private func persist() {
        let copy = snapshot
        saving?.cancel()
        saving = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            LibraryStore.save(copy)
        }
    }

    static func likedCollection(_ tracks: [Track]) -> Collection {
        Collection(title: "Liked Songs", subtitle: "", uri: nil, artwork: nil, tracks: tracks)
    }

    static func collection(_ playlist: Playlist, tracks: [Track], listable: Bool) -> Collection {
        Collection(
            title: playlist.name,
            subtitle: playlist.owner?.displayName ?? "",
            uri: playlist.uri,
            artwork: playlist.images?.best(for: 160),
            tracks: tracks,
            isListable: listable
        )
    }

    func collection(for shelf: Shelf) async -> Collection? {
        let key: String
        switch shelf {
        case .liked: key = "liked"
        case let .playlist(playlist): key = playlist.uri
        case .albums, .search: return nil
        }
        if let cached = collections[key] { return cached }
        do {
            let loaded: Collection
            switch shelf {
            case .liked:
                let tracks = try await api.likedTracks()
                snapshot.liked = tracks
                loaded = Self.likedCollection(tracks)
            case let .playlist(playlist):
                let tracks = try await api.tracks(inPlaylist: playlist.id)
                snapshot.playlistTracks[playlist.id] = CachedTracks(snapshot: playlist.snapshotId, tracks: tracks, listable: true)
                loaded = Self.collection(playlist, tracks: tracks, listable: true)
            case .albums, .search:
                return nil
            }
            collections[key] = loaded
            persist()
            lastFailure = nil
            return loaded
        } catch WebAPI.Failure.status(403, _) {
            guard case let .playlist(playlist) = shelf else { return nil }
            snapshot.playlistTracks[playlist.id] = CachedTracks(snapshot: playlist.snapshotId, tracks: [], listable: false)
            let playable = Self.collection(playlist, tracks: [], listable: false)
            collections[key] = playable
            persist()
            return playable
        } catch {
            lastFailure = error.localizedDescription
            return nil
        }
    }

    func collection(for album: Album) async -> Collection? {
        if let cached = collections[album.uri] { return cached }
        do {
            let full = album.tracks == nil ? try await api.album(id: album.id) : album
            let tracks = (full.tracks?.items ?? []).map { track in
                var filled = track
                filled.album = full.reference
                return filled
            }
            let loaded = Collection(
                title: full.name,
                subtitle: [full.artistLine, full.year ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
                uri: full.uri,
                artwork: full.images?.best(for: 160),
                tracks: tracks
            )
            collections[album.uri] = loaded
            return loaded
        } catch {
            lastFailure = error.localizedDescription
            return nil
        }
    }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = SearchResults()
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(250))
            results = try await api.search(text)
            lastFailure = nil
        } catch is CancellationError {
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    func play(_ track: Track, in collection: Collection?) {
        guard track.canPlay else { return }
        Task {
            do {
                let device = try await soloistDevice()
                var request = WebAPI.PlayRequest()
                if let uri = collection?.uri {
                    request.contextUri = uri
                    request.offset = .init(uri: track.uri)
                } else if let tracks = collection?.tracks, let index = tracks.firstIndex(of: track) {
                    request.uris = tracks[index...].prefix(200).filter(\.canPlay).map(\.uri)
                } else {
                    request.uris = [track.uri]
                }
                try await api.play(request, on: device)
                lastFailure = nil
                log.notice("Played through the Web API, \(request.contextUri == nil ? "as a track list" : "inside its context", privacy: .public)")
            } catch {
                log.notice("Web API play failed, asking the player directly: \(error.localizedDescription, privacy: .public)")
                lastFailure = "Playing the track alone: \(error.localizedDescription)"
                deviceID = nil
                player.play(uri: track.uri)
            }
        }
    }

    func play(_ collection: Collection) {
        if let uri = collection.uri {
            player.play(uri: uri)
        } else if let first = collection.tracks.first(where: \.canPlay) {
            play(first, in: collection)
        }
    }

    private func soloistDevice() async throws -> String {
        if let deviceID { return deviceID }
        let devices = try await api.devices()
        guard let id = devices.first(where: { $0.name == SoloistEngine.deviceName })?.id else {
            throw WebAPI.Failure.status(404, "Lyrebird's player is not in your device list yet")
        }
        deviceID = id
        return id
    }

    func signedIn() async {
        collections = [:]
        snapshot = LibrarySnapshot()
        LibraryStore.clear()
        await loadLibrary(force: true)
    }

    func signOut() {
        account.signOut()
        playlists = []
        albums = []
        collections = [:]
        snapshot = LibrarySnapshot()
        LibraryStore.clear()
        results = SearchResults()
    }
}
