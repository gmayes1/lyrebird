import Foundation
import os

nonisolated struct LibraryMark: Codable, Sendable, Equatable {
    var total: Int
    var newest: String?
}

nonisolated struct CachedTracks: Codable, Sendable, Equatable {
    var snapshot: String?
    var tracks: [Track]
    var listable: Bool
}

nonisolated struct LibrarySnapshot: Codable, Sendable, Equatable {
    var saved = Date.distantPast
    var playlists: [Playlist] = []
    var albums: [Album] = []
    var albumsMark: LibraryMark?
    var liked: [Track]?
    var likedMark: LibraryMark?
    var playlistTracks: [String: CachedTracks] = [:]
    var profile: Profile?
}

nonisolated enum LibraryStore {
    static var defaultURL: URL {
        URL.cachesDirectory.appending(path: "Lyrebird/Library/library.json")
    }

    private static let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "library")

    static func load(from url: URL = defaultURL) -> LibrarySnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(LibrarySnapshot.self, from: data)
        } catch {
            log.error("Library cache unreadable, starting fresh: \(error.localizedDescription, privacy: .public)")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    static func save(_ snapshot: LibrarySnapshot, to url: URL = defaultURL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        } catch {
            log.error("Library cache not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func clear(at url: URL = defaultURL) {
        try? FileManager.default.removeItem(at: url)
    }
}
