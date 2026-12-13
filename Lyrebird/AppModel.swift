import Foundation
import Observation
import SwiftUI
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
    var totalMs: Int

    init(title: String, subtitle: String, uri: String?, artwork: URL?, tracks: [Track], isListable: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.uri = uri
        self.artwork = artwork
        self.tracks = tracks
        self.entries = TrackEntry.entries(for: tracks)
        self.isListable = isListable
        self.totalMs = tracks.reduce(0) { $0 + $1.durationMs }
    }

    var isAlbum: Bool { uri?.hasPrefix("spotify:album:") == true }
}

@Observable
final class CollectionSlot {
    var collection: Collection?

    init(_ collection: Collection?) {
        self.collection = collection
    }
}

@Observable
final class AppModel {
    let engine = SoloistEngine()
    let account = SpotifyAccount()

    private(set) var playlists: [Playlist] = []
    private(set) var albums: [Album] = [] {
        didSet {
            let ids = Set(albums.map(\.id))
            if ids != savedAlbumIDs { savedAlbumIDs = ids }
        }
    }
    private(set) var savedAlbumIDs: Set<String> = []
    private(set) var results = SearchResults()
    private(set) var lastFailure: String?
    private(set) var isLoadingLibrary = false

    var query = ""

    @ObservationIgnored private(set) var collections: [String: Collection] = [:] {
        didSet { publish(from: oldValue) }
    }
    @ObservationIgnored private var slots: [String: CollectionSlot] = [:]
    private(set) var likedURIs: Set<String> = []
    private(set) var profile: Profile?
    private(set) var editing: Set<String> = []
    var prompt: PlaylistPrompt?
    var deleting: Playlist?
    var path = NavigationPath()
    private(set) var artistPages: [String: ArtistPage] = [:]
    private(set) var devices: [ConnectDevice] = []
    private(set) var isLoadingDevices = false
    private(set) var playingElsewhere: ConnectDevice?
    @ObservationIgnored private var snapshot = LibrarySnapshot()
    @ObservationIgnored private var saving: Task<Void, Never>?
    static let libraryFreshness: TimeInterval = 15 * 60

    func slot(for key: String) -> CollectionSlot {
        if let existing = slots[key] { return existing }
        let made = CollectionSlot(collections[key])
        slots[key] = made
        return made
    }

    private func publish(from old: [String: Collection]) {
        Self.publish(old: old, new: collections, to: slots)
    }

    static func publish(old: [String: Collection], new: [String: Collection], to slots: [String: CollectionSlot]) {
        for (key, slot) in slots where old[key] != new[key] {
            slot.collection = new[key]
        }
    }

    var editablePlaylists: [Playlist] {
        playlists.filter(canEdit)
    }

    func canEdit(_ playlist: Playlist) -> Bool {
        guard let me = profile?.id else { return false }
        return playlist.owner?.id == me || playlist.collaborative == true
    }

    func isLiked(_ uri: String) -> Bool {
        likedURIs.contains(uri)
    }

    static func key(for shelf: Shelf) -> String? {
        switch shelf {
        case .liked: "liked"
        case .playlist(let playlist): playlist.uri
        case .albums, .search: nil
        }
    }
    @ObservationIgnored private var deviceID: String?
    @ObservationIgnored private lazy var bridge = NowPlayingBridge(player: engine.player)
    @ObservationIgnored private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "app")
    @ObservationIgnored let pulse = PulseFeed()
    @ObservationIgnored private lazy var tap = SoloistTap(feed: pulse)
    @ObservationIgnored private var tappedPID: pid_t?
    @ObservationIgnored private var launched = false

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
        guard !Self.isHostingTests, !launched else { return }
        launched = true
        if account.isSignedIn, let cached = LibraryStore.load() {
            restore(cached)
        }
        bridge.install()
        async let started: Void = engine.start()
        async let loaded: Void = loadLibrary()
        _ = await (started, loaded)
        #if DEBUG
            await debugAutoplay()
            await debugArtistPreview()
        #endif
    }

    #if DEBUG
        private func debugAutoplay() async {
            let environment = ProcessInfo.processInfo.environment
            guard let wanted = environment["LYREBIRD_DEBUG_PLAYLIST"] else { return }
            let index = environment["LYREBIRD_DEBUG_TRACK"].flatMap(Int.init) ?? 2
            for _ in 0..<40 where engine.phase != .ready {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if engine.phase == .ready,
                let playlist = playlists.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }),
                let whole = await collection(for: .playlist(playlist)), !whole.isListable
            {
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
                log.notice(
                    "DEBUG autoplay: nothing to play (phase \(String(describing: self.engine.phase), privacy: .public), \(self.playlists.count) playlists, match \(match?.name ?? "none", privacy: .public), failure \(self.lastFailure ?? "none", privacy: .public))"
                )
                return
            }
            let track = collection.tracks[index]
            log.notice(
                "DEBUG autoplay: \(track.name, privacy: .public) at \(index) in \(playlist.name, privacy: .public)")
            if let volume = environment["LYREBIRD_DEBUG_VOLUME"].flatMap(Int.init) {
                player.setVolume(volume)
            }
            play(track, in: collection)
            await debugReport()
        }

        private func debugArtistPreview() async {
            guard ProcessInfo.processInfo.environment["LYREBIRD_DEBUG_ARTIST"] != nil else { return }
            for _ in 0..<80 where player.item == nil || player.upcoming.filter({ !$0.item.name.isEmpty }).count < 6 {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let item = player.item, let artist = item.track.artistLinks.first else { return }
            let upcoming = player.upcoming.filter { !$0.item.name.isEmpty }.map(\.item.track)
            var seen = Set<String>()
            let releases = upcoming.compactMap { Album(reference: $0.album) }.filter { seen.insert($0.uri).inserted }
            artistPages[artist.id] = ArtistPage(
                artist: ArtistDetail(
                    id: artist.id, name: artist.name, uri: artist.uri,
                    images: item.covers.map { Artwork(url: $0.url, width: 640, height: 640) }, genres: ["preview"],
                    followers: .init(total: 1_234_567)),
                popular: Array(([item.track] + upcoming).prefix(6)),
                albums: Array(releases.prefix(6)),
                singles: Array(releases.dropFirst(6)),
                following: false
            )
            go(to: artist)
            log.notice("DEBUG artist preview: \(artist.name, privacy: .public)")
        }

        private func debugReport() async {
            for second in [3, 8, 14] {
                try? await Task.sleep(for: .seconds(second == 3 ? 3 : second == 8 ? 5 : 6))
                log.notice(
                    "DEBUG autoplay +\(second)s: status \(self.player.status.rawValue, privacy: .public), item \(self.player.item?.name ?? "-", privacy: .public), context \(self.player.context?.uri ?? "-", privacy: .public), position \(Int(self.player.position()), privacy: .public) ms, next \(self.player.upcoming.first?.item.name ?? "-", privacy: .public)"
                )
            }
        }
    #endif

    func loadLibrary(force: Bool = false) async {
        guard account.isSignedIn, !isLoadingLibrary else { return }
        if !force, !snapshot.playlists.isEmpty, snapshot.saved.timeIntervalSinceNow > -Self.libraryFreshness { return }
        isLoadingLibrary = true
        defer { isLoadingLibrary = false }
        do {
            if profile == nil {
                let me = try await api.me()
                profile = me
                snapshot.profile = me
            }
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
            if collections["liked"] == nil {
                _ = await collection(for: .liked)
            }
            lastFailure = nil
            log.notice(
                "Library refreshed: \(lists.count) playlists, \(self.albums.count) albums, liked \(likedMark.total)")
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
            likedURIs = Set(liked.map(\.uri))
        }
        profile = cached.profile
        for playlist in cached.playlists {
            if let tracks = cached.playlistTracks[playlist.id] {
                collections[playlist.uri] = Self.collection(playlist, tracks: tracks.tracks, listable: tracks.listable)
            }
        }
        log.notice(
            "Library restored from cache saved \(cached.saved.formatted(.relative(presentation: .named)), privacy: .public)"
        )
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
        case .playlist(let playlist): key = playlist.uri
        case .albums, .search: return nil
        }
        if let cached = collections[key] { return cached }
        do {
            let loaded: Collection
            switch shelf {
            case .liked:
                let tracks = try await api.likedTracks()
                snapshot.liked = tracks
                likedURIs = Set(tracks.map(\.uri))
                loaded = Self.likedCollection(tracks)
            case .playlist(let playlist):
                let tracks = try await api.tracks(inPlaylist: playlist.id)
                snapshot.playlistTracks[playlist.id] = CachedTracks(
                    snapshot: playlist.snapshotId, tracks: tracks, listable: true)
                loaded = Self.collection(playlist, tracks: tracks, listable: true)
            case .albums, .search:
                return nil
            }
            collections[key] = loaded
            persist()
            lastFailure = nil
            return loaded
        } catch WebAPI.Failure.status(403, _) {
            guard case .playlist(let playlist) = shelf else { return nil }
            snapshot.playlistTracks[playlist.id] = CachedTracks(
                snapshot: playlist.snapshotId, tracks: [], listable: false)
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
                log.notice(
                    "Played through the Web API, \(request.contextUri == nil ? "as a track list" : "inside its context", privacy: .public)"
                )
            } catch {
                log.notice(
                    "Web API play failed, asking the player directly: \(error.localizedDescription, privacy: .public)")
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
        guard let id = devices.first(where: { $0.name == SoloistEngine.deviceName })?.deviceID else {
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
        likedURIs = []
        profile = nil
        snapshot = LibrarySnapshot()
        LibraryStore.clear()
        results = SearchResults()
    }

    func setLiked(_ liked: Bool, _ track: Track) async {
        guard liked != isLiked(track.uri) else { return }
        let before = collections["liked"]
        apply(liked: liked, track)
        do {
            try await api.setSaved(liked, uri: track.uri)
            snapshot.likedMark = try? await api.likedHead()
            persist()
            lastFailure = nil
        } catch {
            collections["liked"] = before
            snapshot.liked = before?.tracks
            if liked { likedURIs.remove(track.uri) } else { likedURIs.insert(track.uri) }
            lastFailure = error.localizedDescription
        }
    }

    private func apply(liked: Bool, _ track: Track) {
        var tracks = collections["liked"]?.tracks ?? snapshot.liked ?? []
        if liked {
            likedURIs.insert(track.uri)
            tracks.insert(track, at: 0)
        } else {
            likedURIs.remove(track.uri)
            tracks.removeAll { $0.uri == track.uri }
        }
        if collections["liked"] != nil || snapshot.liked != nil {
            snapshot.liked = tracks
            collections["liked"] = Self.likedCollection(tracks)
        }
    }

    func isSaved(_ album: Album) -> Bool {
        savedAlbumIDs.contains(album.id)
    }

    func setSaved(_ saved: Bool, _ album: Album) async {
        guard saved != isSaved(album) else { return }
        let before = albums
        if saved { albums.insert(album, at: 0) } else { albums.removeAll { $0.id == album.id } }
        do {
            try await api.setSaved(saved, uri: album.uri)
            snapshot.albums = albums
            snapshot.albumsMark = try? await api.albumsHead()
            persist()
            lastFailure = nil
        } catch {
            albums = before
            lastFailure = error.localizedDescription
        }
    }

    func add(_ tracks: [Track], to playlist: Playlist) async {
        guard !tracks.isEmpty else { return }
        editing.insert(playlist.id)
        defer { editing.remove(playlist.id) }
        do {
            let revision = try await api.addItems(tracks.map(\.uri), to: playlist.id)
            update(playlist.id) { cached in
                cached.tracks += tracks
                cached.snapshot = revision
            }
            lastFailure = nil
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    func remove(_ entries: [TrackEntry], from playlist: Playlist) async {
        guard !entries.isEmpty, let current = collections[playlist.uri] else { return }
        let uris = Array(Set(entries.map(\.track.uri)))
        editing.insert(playlist.id)
        defer { editing.remove(playlist.id) }
        update(playlist.id) { cached in cached.tracks.removeAll { uris.contains($0.uri) } }
        do {
            let revision = try await api.removeItems(uris, from: playlist.id, snapshot: snapshotID(of: playlist))
            update(playlist.id) { $0.snapshot = revision }
            lastFailure = nil
        } catch {
            collections[playlist.uri] = current
            update(playlist.id) { $0.tracks = current.tracks }
            lastFailure = error.localizedDescription
        }
    }

    func canReorder(_ playlist: Playlist) -> Bool {
        guard canEdit(playlist), let cached = collections[playlist.uri] else { return false }
        return playlist.items?.total == cached.tracks.count
    }

    func move(_ ids: [TrackEntry.ID], before target: TrackEntry.ID?, in playlist: Playlist) async {
        guard let current = collections[playlist.uri], canReorder(playlist) else { return }
        var entries = current.entries
        let plan = Self.moves(of: ids, before: target, in: entries.map(\.id))
        guard !plan.isEmpty else { return }
        for step in plan {
            let moving = entries.remove(at: step.from)
            entries.insert(moving, at: step.from < step.before ? step.before - 1 : step.before)
        }
        editing.insert(playlist.id)
        defer { editing.remove(playlist.id) }
        update(playlist.id) { $0.tracks = entries.map(\.track) }
        do {
            var revision = snapshotID(of: playlist)
            for step in plan {
                revision = try await api.moveItems(
                    in: playlist.id, from: step.from, count: 1, before: step.before, snapshot: revision)
            }
            update(playlist.id) { $0.snapshot = revision }
            lastFailure = nil
        } catch {
            collections[playlist.uri] = current
            update(playlist.id) { $0.tracks = current.tracks }
            lastFailure = error.localizedDescription
        }
    }

    nonisolated struct Move: Equatable {
        var from: Int
        var before: Int
    }

    nonisolated static func moves(of ids: [String], before target: String?, in order: [String]) -> [Move] {
        var order = order
        let moving = order.filter { ids.contains($0) }
        guard !moving.isEmpty else { return [] }
        var plan: [Move] = []
        var anchor: String? = target
        for id in moving.reversed() {
            guard let from = order.firstIndex(of: id) else { continue }
            let before = anchor.flatMap { order.firstIndex(of: $0) } ?? order.count
            if before != from, before != from + 1 {
                plan.append(Move(from: from, before: before))
                order.remove(at: from)
                order.insert(id, at: from < before ? before - 1 : before)
            }
            anchor = id
        }
        return plan
    }

    func createPlaylist(named name: String, adding tracks: [Track] = []) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            var made = try await api.createPlaylist(named: trimmed)
            if made.owner?.id == nil { made.owner = Playlist.Owner(id: profile?.id, displayName: profile?.displayName) }
            playlists.insert(made, at: 0)
            snapshot.playlists = playlists
            collections[made.uri] = Self.collection(made, tracks: [], listable: true)
            snapshot.playlistTracks[made.id] = CachedTracks(snapshot: made.snapshotId, tracks: [], listable: true)
            persist()
            if !tracks.isEmpty { await add(tracks, to: made) }
            lastFailure = nil
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    func rename(_ playlist: Playlist, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != playlist.name,
            let index = playlists.firstIndex(where: { $0.id == playlist.id })
        else { return }
        let before = playlists
        playlists[index].name = trimmed
        snapshot.playlists = playlists
        if var cached = collections[playlist.uri] {
            cached.title = trimmed
            collections[playlist.uri] = cached
        }
        do {
            try await api.rename(playlist.id, to: trimmed)
            persist()
            lastFailure = nil
        } catch {
            playlists = before
            snapshot.playlists = before
            lastFailure = error.localizedDescription
        }
    }

    func delete(_ playlist: Playlist) async {
        let before = playlists
        playlists.removeAll { $0.id == playlist.id }
        snapshot.playlists = playlists
        do {
            try await api.removeFromLibrary(playlist.uri)
            collections[playlist.uri] = nil
            snapshot.playlistTracks[playlist.id] = nil
            persist()
            lastFailure = nil
        } catch {
            playlists = before
            snapshot.playlists = before
            lastFailure = error.localizedDescription
        }
    }

    private func snapshotID(of playlist: Playlist) -> String? {
        snapshot.playlistTracks[playlist.id]?.snapshot ?? playlists.first { $0.id == playlist.id }?.snapshotId
    }

    private func update(_ playlistID: String, _ change: (inout CachedTracks) -> Void) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let playlist = playlists[index]
        var cached =
            snapshot.playlistTracks[playlistID]
            ?? CachedTracks(
                snapshot: playlist.snapshotId, tracks: collections[playlist.uri]?.tracks ?? [], listable: true)
        change(&cached)
        snapshot.playlistTracks[playlistID] = cached
        if let revision = cached.snapshot {
            playlists[index].snapshotId = revision
            snapshot.playlists = playlists
        }
        playlists[index].items = Playlist.Count(total: cached.tracks.count)
        collections[playlist.uri] = Self.collection(playlists[index], tracks: cached.tracks, listable: cached.listable)
        persist()
    }

    func go(to album: Album) {
        path.append(album)
    }

    func go(to artist: ArtistLink) {
        path.append(artist)
    }

    func goToAlbum(of track: Track) {
        if let album = Album(reference: track.album) { go(to: album) }
    }

    func artistPage(_ link: ArtistLink) async -> ArtistPage? {
        if let cached = artistPages[link.id] { return cached }
        do {
            async let detail = api.artist(id: link.id)
            async let releases = api.albums(ofArtist: link.id)
            async let popular = api.popularTracks(of: link)
            async let following = api.contains(uris: [link.uri])
            let all = try await releases
            let page = ArtistPage(
                artist: try await detail,
                popular: (try? await popular) ?? [],
                albums: all.filter { $0.albumType != "single" },
                singles: all.filter { $0.albumType == "single" },
                following: (try? await following)?.first ?? false
            )
            artistPages[link.id] = page
            lastFailure = nil
            return page
        } catch {
            lastFailure = error.localizedDescription
            return nil
        }
    }

    func setFollowing(_ following: Bool, _ link: ArtistLink) async {
        guard var page = artistPages[link.id], page.following != following else { return }
        page.following = following
        artistPages[link.id] = page
        do {
            try await api.setSaved(following, uri: link.uri)
            lastFailure = nil
        } catch {
            page.following = !following
            artistPages[link.id] = page
            lastFailure = error.localizedDescription
        }
    }

    func loadDevices() async {
        isLoadingDevices = true
        defer { isLoadingDevices = false }
        do {
            let found = try await api.devices()
            devices = found.sorted { lhs, rhs in
                if (lhs.name == SoloistEngine.deviceName) != (rhs.name == SoloistEngine.deviceName) {
                    return lhs.name == SoloistEngine.deviceName
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            if let id = found.first(where: { $0.name == SoloistEngine.deviceName })?.deviceID { deviceID = id }
            playingElsewhere = found.first { $0.isActive == true && $0.name != SoloistEngine.deviceName }
            lastFailure = nil
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    func transfer(to device: ConnectDevice) async {
        guard let id = device.deviceID else { return }
        do {
            try await api.transfer(to: id, play: player.isPlaying || playingElsewhere != nil)
            playingElsewhere = device.name == SoloistEngine.deviceName ? nil : device
            for index in devices.indices { devices[index].isActive = devices[index].deviceID == id }
            lastFailure = nil
        } catch {
            lastFailure = error.localizedDescription
        }
    }

    func playHere() async {
        do {
            let id = try await soloistDevice()
            try await api.transfer(to: id, play: true)
            playingElsewhere = nil
            lastFailure = nil
        } catch {
            lastFailure = error.localizedDescription
        }
    }
}
