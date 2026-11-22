import Foundation

nonisolated struct WebAPI: Sendable {
    enum Failure: LocalizedError {
        case status(Int, String)

        var errorDescription: String? {
            switch self {
            case let .status(code, message): message.isEmpty ? "Spotify answered \(code)." : "\(message) (\(code))"
            }
        }
    }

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
    private func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        var request = try await Self.request(method, path, query: query, token: token())
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200 ..< 300).contains(status) else {
            throw Failure.status(status, Self.message(in: data))
        }
        return data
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

    private func get<Value: Decodable & Sendable>(_ type: Value.Type, _ path: String, query: [String: String] = [:]) async throws -> Value {
        try Self.decode(type, from: await send("GET", path, query: query))
    }

    private func all<Element>(_ path: String, query: [String: String] = [:], limit: Int = 2000) async throws -> [Element]
        where Element: Decodable & Sendable & Hashable {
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
            for _ in 0 ..< 4 {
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

    func savedAlbums() async throws -> [Album] {
        let saved: [SavedAlbum] = try await all("me/albums", limit: 500)
        return saved.map(\.album)
    }

    func album(id: String) async throws -> Album {
        try await get(Album.self, "albums/\(id)")
    }

    func search(_ text: String) async throws -> SearchResults {
        try await get(SearchResults.self, "search", query: ["q": text, "type": "track,album,playlist", "limit": "10"])
    }

    func devices() async throws -> [ConnectDevice] {
        try await get(DeviceList.self, "me/player/devices").devices
    }

    func play(_ request: PlayRequest, on device: String) async throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        _ = try await send("PUT", "me/player/play", query: ["device_id": device], body: encoder.encode(request))
    }

    func contains(uris: [String]) async throws -> [Bool] {
        guard !uris.isEmpty else { return [] }
        return try await get([Bool].self, "me/library/contains", query: ["uris": uris.prefix(40).joined(separator: ",")])
    }

    func setSaved(_ saved: Bool, uri: String) async throws {
        _ = try await send(saved ? "PUT" : "DELETE", "me/library", query: ["uris": uri])
    }
}
