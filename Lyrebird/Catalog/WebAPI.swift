import Foundation

nonisolated struct WebAPI: Sendable {
    enum Failure: LocalizedError {
        case status(Int, String)
        case rateLimited(Date)

        var errorDescription: String? {
            switch self {
            case .status(let code, let message): message.isEmpty ? "Spotify answered \(code)." : "\(message) (\(code))"
            case .rateLimited(let until):
                "Spotify asked Lyrebird to wait until \(until.formatted(date: .omitted, time: .shortened)) before asking again."
            }
        }
    }

    static let patience: TimeInterval = 20

    struct PlayRequest: Encodable, Sendable, Equatable {
        var contextUri: String?
        var uris: [String]?
        var offset: Offset?

        struct Offset: Encodable, Sendable, Equatable {
            var uri: String
        }
    }

    static let base = URL(string: "https://api.spotify.com/v1")!

    var token: @Sendable () async throws -> String

    static func request(_ method: String, _ path: String, query: [String: String] = [:], token: String) -> URLRequest {
        var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    @concurrent
    private func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil) async throws
        -> Data
    {
        for attempt in 0..<3 {
            let wait = await RateGate.shared.delay()
            if wait > 0 {
                guard wait <= Self.patience else { throw Failure.rateLimited(.now + wait) }
                try await Task.sleep(for: .seconds(wait))
            }
            var request = try await Self.request(method, path, query: query, token: token())
            if let body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 429 {
                let retry = Self.retryAfter(http?.value(forHTTPHeaderField: "Retry-After"))
                await RateGate.shared.hold(until: .now + retry)
                if retry <= Self.patience, attempt < 2 { continue }
                throw Failure.rateLimited(.now + retry)
            }
            guard (200..<300).contains(status) else {
                throw Failure.status(status, Self.message(in: data))
            }
            return data
        }
        throw Failure.rateLimited(.now + Self.patience)
    }

    static func retryAfter(_ header: String?) -> TimeInterval {
        header.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }.map { max(1, $0) } ?? 5
    }

    static func message(in data: Data) -> String {
        struct Envelope: Decodable {
            var error: Detail
            struct Detail: Decodable { var message: String? }
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error.message ?? ""
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }

    private func get<Value: Decodable & Sendable>(_ type: Value.Type, _ path: String, query: [String: String] = [:])
        async throws -> Value
    {
        try Self.decode(type, from: await send("GET", path, query: query))
    }

    private func all<Element>(_ path: String, query: [String: String] = [:], limit: Int = 2000) async throws
        -> [Element]
    where Element: Codable & Sendable & Hashable {
        let page = { @Sendable (offset: Int) async throws -> Page<Element> in
            var paged = query
            paged["limit"] = "50"
            paged["offset"] = String(offset)
            return try await get(Page<Element>.self, path, query: paged)
        }
        let head = try await page(0)
        guard head.next != nil, let total = head.total, total > 50 else { return head.items }
        let offsets = Array(stride(from: 50, to: min(total, limit), by: 50))
        var pages: [Int: [Element]] = [:]
        try await withThrowingTaskGroup(of: (Int, [Element]).self) { group in
            var waiting = offsets.makeIterator()
            for _ in 0..<2 {
                guard let offset = waiting.next() else { break }
                group.addTask { (offset, try await page(offset).items) }
            }
            for try await (offset, items) in group {
                pages[offset] = items
                if let next = waiting.next() {
                    group.addTask { (next, try await page(next).items) }
                }
            }
        }
        return head.items + offsets.flatMap { pages[$0] ?? [] }
    }

    func head<Element: Codable & Sendable & Hashable>(_ type: Element.Type, _ path: String) async throws -> Page<
        Element
    > {
        try await get(Page<Element>.self, path, query: ["limit": "1", "offset": "0"])
    }

    func playlists() async throws -> [Playlist] {
        try await all("me/playlists")
    }

    func tracks(inPlaylist id: String) async throws -> [Track] {
        let entries: [PlaylistEntry] = try await all("playlists/\(id)/items", query: ["additional_types": "track"])
        return entries.map(\.item)
    }

    func likedTracks() async throws -> [Track] {
        let saved: [SavedTrack] = try await all("me/tracks")
        return saved.map(\.track)
    }

    func likedHead() async throws -> LibraryMark {
        let page = try await head(SavedTrack.self, "me/tracks")
        return LibraryMark(
            total: page.total ?? 0, newest: page.items.first.map { "\($0.track.uri)@\($0.addedAt ?? "")" })
    }

    func savedAlbums() async throws -> [Album] {
        let saved: [SavedAlbum] = try await all("me/albums", limit: 500)
        return saved.map(\.album)
    }

    func albumsHead() async throws -> LibraryMark {
        let page = try await head(SavedAlbum.self, "me/albums")
        return LibraryMark(
            total: page.total ?? 0, newest: page.items.first.map { "\($0.album.uri)@\($0.addedAt ?? "")" })
    }

    func album(id: String) async throws -> Album {
        try await get(Album.self, "albums/\(id)")
    }

    func artist(id: String) async throws -> ArtistDetail {
        try await get(ArtistDetail.self, "artists/\(id)")
    }

    func albums(ofArtist id: String) async throws -> [Album] {
        try await all("artists/\(id)/albums", query: ["include_groups": "album,single"], limit: 200)
    }

    func popularTracks(of artist: ArtistLink) async throws -> [Track] {
        let results = try await get(
            SearchResults.self, "search", query: ["q": "artist:\"\(artist.name)\"", "type": "track", "limit": "10"])
        return (results.tracks?.items ?? []).filter { $0.artists.contains { $0.uri == artist.uri } }
    }

    func search(_ text: String) async throws -> SearchResults {
        try await get(SearchResults.self, "search", query: ["q": text, "type": "track,album,playlist", "limit": "10"])
    }

    func devices() async throws -> [ConnectDevice] {
        try await get(DeviceList.self, "me/player/devices").devices
    }

    func transfer(to device: String, play: Bool) async throws {
        struct Body: Encodable {
            var deviceIds: [String]
            var play: Bool
        }
        _ = try await send("PUT", "me/player", body: Self.json(Body(deviceIds: [device], play: play)))
    }

    func play(_ request: PlayRequest, on device: String) async throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        _ = try await send("PUT", "me/player/play", query: ["device_id": device], body: encoder.encode(request))
    }

    private static func json(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(value)
    }

    private struct Snapshot: Decodable { var snapshotId: String }

    func me() async throws -> Profile {
        try await get(Profile.self, "me")
    }

    func addItems(_ uris: [String], to playlist: String) async throws -> String {
        struct Body: Encodable { var uris: [String] }
        var snapshot = ""
        for chunk in stride(from: 0, to: uris.count, by: 100) {
            let data = try await send(
                "POST", "playlists/\(playlist)/items",
                body: Self.json(Body(uris: Array(uris[chunk..<min(uris.count, chunk + 100)]))))
            snapshot = try Self.decode(Snapshot.self, from: data).snapshotId
        }
        return snapshot
    }

    func removeItems(_ uris: [String], from playlist: String, snapshot: String?) async throws -> String {
        struct Item: Encodable { var uri: String }
        struct Body: Encodable {
            var items: [Item]
            var snapshotId: String?
        }
        let data = try await send(
            "DELETE", "playlists/\(playlist)/items",
            body: Self.json(Body(items: uris.map(Item.init), snapshotId: snapshot)))
        return try Self.decode(Snapshot.self, from: data).snapshotId
    }

    func moveItems(in playlist: String, from start: Int, count: Int, before insert: Int, snapshot: String?) async throws
        -> String
    {
        struct Body: Encodable {
            var rangeStart: Int
            var insertBefore: Int
            var rangeLength: Int
            var snapshotId: String?
        }
        let data = try await send(
            "PUT", "playlists/\(playlist)/items",
            body: Self.json(Body(rangeStart: start, insertBefore: insert, rangeLength: count, snapshotId: snapshot)))
        return try Self.decode(Snapshot.self, from: data).snapshotId
    }

    func createPlaylist(named name: String) async throws -> Playlist {
        struct Body: Encodable {
            var name: String
            var `public`: Bool
            var description: String
        }
        let data = try await send(
            "POST", "me/playlists", body: Self.json(Body(name: name, public: false, description: "")))
        return try Self.decode(Playlist.self, from: data)
    }

    func rename(_ playlist: String, to name: String) async throws {
        struct Body: Encodable { var name: String }
        _ = try await send("PUT", "playlists/\(playlist)", body: Self.json(Body(name: name)))
    }

    func removeFromLibrary(_ uri: String) async throws {
        _ = try await send("DELETE", "me/library", query: ["uris": uri])
    }

    func contains(uris: [String]) async throws -> [Bool] {
        guard !uris.isEmpty else { return [] }
        return try await get(
            [Bool].self, "me/library/contains", query: ["uris": uris.prefix(40).joined(separator: ",")])
    }

    func setSaved(_ saved: Bool, uri: String) async throws {
        _ = try await send(saved ? "PUT" : "DELETE", "me/library", query: ["uris": uri])
    }
}

actor RateGate {
    static let shared = RateGate(defaults: .standard)
    static let key = "spotifyRateLimitedUntil"

    private var until: Date
    private let defaults: UserDefaults?

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        until = (defaults?.object(forKey: Self.key) as? Date) ?? .distantPast
    }

    func delay() -> TimeInterval {
        max(0, until.timeIntervalSinceNow)
    }

    func hold(until date: Date) {
        guard date > until else { return }
        until = date
        defaults?.set(date, forKey: Self.key)
    }

    func reset() {
        until = .distantPast
        defaults?.removeObject(forKey: Self.key)
    }
}
