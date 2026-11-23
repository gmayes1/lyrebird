import Foundation

nonisolated struct Artwork: Codable, Sendable, Hashable {
    var url: URL
    var width: Int?
    var height: Int?
}

nonisolated struct Artist: Codable, Sendable, Hashable {
    var name: String
    var uri: String?
}

nonisolated struct AlbumRef: Codable, Sendable, Hashable {
    var id: String?
    var name: String
    var uri: String?
    var images: [Artwork]?
}

nonisolated struct Track: Codable, Sendable, Hashable, Identifiable {
    var uri: String
    var name: String
    var durationMs: Int
    var explicit: Bool?
    var artists: [Artist]
    var album: AlbumRef?
    var isLocal: Bool?
    var isPlayable: Bool?

    var id: String { uri }
    var artistLine: String { artists.map(\.name).joined(separator: ", ") }
    var canPlay: Bool { isLocal != true && isPlayable != false }
}

nonisolated struct Album: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var uri: String
    var images: [Artwork]?
    var artists: [Artist]?
    var releaseDate: String?
    var totalTracks: Int?
    var tracks: Page<Track>?

    var artistLine: String { (artists ?? []).map(\.name).joined(separator: ", ") }
    var year: String? { releaseDate.map { String($0.prefix(4)) } }
    var reference: AlbumRef { AlbumRef(id: id, name: name, uri: uri, images: images) }
}

nonisolated struct Playlist: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var uri: String
    var description: String?
    var images: [Artwork]?
    var owner: Owner?
    var items: Count?
    var snapshotId: String?
    var collaborative: Bool?

    struct Owner: Codable, Sendable, Hashable {
        var id: String?
        var displayName: String?
    }

    struct Count: Codable, Sendable, Hashable {
        var total: Int?
    }
}

nonisolated struct Lenient<Value: Codable & Sendable & Hashable>: Codable, Sendable, Hashable {
    var value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        try value.encode(to: encoder)
    }
}

nonisolated struct Page<Element: Codable & Sendable & Hashable>: Codable, Sendable, Hashable {
    var items: [Element]
    var total: Int?
    var next: String?

    private enum CodingKeys: String, CodingKey {
        case items, total, next
    }

    init(items: [Element], total: Int? = nil, next: String? = nil) {
        self.items = items
        self.total = total
        self.next = next
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        items = try values.decodeIfPresent([Lenient<Element>].self, forKey: .items)?.compactMap(\.value) ?? []
        total = try values.decodeIfPresent(Int.self, forKey: .total)
        next = try values.decodeIfPresent(String.self, forKey: .next)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(items, forKey: .items)
        try values.encodeIfPresent(total, forKey: .total)
        try values.encodeIfPresent(next, forKey: .next)
    }
}

nonisolated struct PlaylistEntry: Codable, Sendable, Hashable {
    var item: Track
}

nonisolated struct SavedTrack: Codable, Sendable, Hashable {
    var addedAt: String?
    var track: Track
}

nonisolated struct SavedAlbum: Codable, Sendable, Hashable {
    var addedAt: String?
    var album: Album
}

nonisolated struct SearchResults: Codable, Sendable, Hashable {
    var tracks: Page<Track>?
    var albums: Page<Album>?
    var playlists: Page<Playlist>?

    var isEmpty: Bool {
        (tracks?.items.isEmpty ?? true) && (albums?.items.isEmpty ?? true) && (playlists?.items.isEmpty ?? true)
    }
}

nonisolated struct ConnectDevice: Decodable, Sendable, Hashable {
    var id: String?
    var name: String
    var isActive: Bool?
}

nonisolated struct DeviceList: Decodable, Sendable {
    var devices: [ConnectDevice]
}

nonisolated struct TrackEntry: Sendable, Hashable, Identifiable {
    var id: String
    var number: Int
    var track: Track

    static func entries(for tracks: [Track]) -> [TrackEntry] {
        var seen: [String: Int] = [:]
        return tracks.enumerated().map { index, track in
            let occurrence = seen[track.uri, default: 0]
            seen[track.uri] = occurrence + 1
            let id = occurrence == 0 ? track.uri : "\(track.uri)#\(occurrence)"
            return TrackEntry(id: id, number: index + 1, track: track)
        }
    }
}

nonisolated enum ArtworkCache {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            directory: URL.cachesDirectory.appending(path: "Lyrebird/Artwork")
        )
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    static func request(_ url: URL) -> URLRequest {
        URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
    }
}

nonisolated extension Sequence<Artwork> {
    func best(for points: CGFloat) -> URL? {
        let wanted = Int(points * 2)
        let sorted = self.sorted { ($0.width ?? 0) < ($1.width ?? 0) }
        return (sorted.first { ($0.width ?? 0) >= wanted } ?? sorted.last)?.url
    }
}

nonisolated struct Profile: Codable, Sendable, Hashable {
    var id: String
    var displayName: String?
}
