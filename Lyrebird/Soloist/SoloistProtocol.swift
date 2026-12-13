import Foundation

nonisolated struct Cover: Sendable, Hashable {
    var url: URL
    var size: String
}

nonisolated struct NamedRef: Sendable, Hashable {
    var uri: String?
    var name: String
}

nonisolated struct PlayableItem: Decodable, Sendable, Hashable {
    var uri: String
    var kind: String
    var name: String
    var covers: [Cover]
    var parent: NamedRef?
    var creators: [NamedRef]
    var durationMs: Int?
    var isExplicit: Bool

    var isEmpty: Bool { uri.isEmpty }

    var artistLine: String {
        creators.map(\.name).joined(separator: ", ")
    }

    func cover(preferring sizes: [String] = ["xlarge", "large", "default", "small"]) -> URL? {
        for size in sizes {
            if let match = covers.first(where: { $0.size == size }) { return match.url }
        }
        return covers.first?.url
    }

    init(from decoder: any Decoder) throws {
        let raw = try RawEntity(from: decoder)
        let decorations = raw.decorations
        uri = raw.uri ?? ""
        kind = raw.entityType ?? ""
        name = decorations?.identity?.name ?? ""
        covers = (decorations?.visualIdentity?.cover ?? []).compactMap { image in
            guard let text = image.url, let url = URL(string: text) else { return nil }
            return Cover(url: url, size: image.size ?? "")
        }
        parent = decorations?.parent?.entity.flatMap(Self.reference)
        creators = (decorations?.creators ?? []).compactMap { $0.entity.flatMap(Self.reference) }
        durationMs = decorations?.playback?.durationMs
        isExplicit = decorations?.playback?.contentRatings?.contains("explicit") ?? false
    }

    private static func reference(_ related: RawRelated) -> NamedRef? {
        guard let name = related.decorations?.identity?.name, !name.isEmpty else { return nil }
        return NamedRef(uri: related.uri, name: name)
    }

    private struct RawEntity: Decodable {
        var uri: String?
        var entityType: String?
        var decorations: RawDecorations?
    }

    private struct RawDecorations: Decodable {
        var identity: RawIdentity?
        var visualIdentity: RawVisual?
        var parent: RawLink?
        var creators: [RawLink]?
        var playback: RawPlayback?
    }

    private struct RawIdentity: Decodable {
        var name: String?
    }

    private struct RawVisual: Decodable {
        var cover: [RawCover]?
    }

    private struct RawCover: Decodable {
        var url: String?
        var size: String?
    }

    private struct RawLink: Decodable {
        var entity: RawRelated?
    }

    private struct RawRelated: Decodable {
        var uri: String?
        var decorations: RawRelatedDecorations?
    }

    private struct RawRelatedDecorations: Decodable {
        var identity: RawIdentity?
    }

    private struct RawPlayback: Decodable {
        var durationMs: Int?
        var contentRatings: [String]?
    }
}

nonisolated enum PlaybackStatus: String, Decodable, Sendable {
    case idle, playing, paused, buffering
}

nonisolated enum RepeatMode: String, Decodable, Sendable, CaseIterable {
    case off, context, track

    var next: RepeatMode {
        switch self {
        case .off: .context
        case .context: .track
        case .track: .off
        }
    }
}

nonisolated struct PositionAnchor: Decodable, Sendable, Equatable {
    var positionMs: Double
    var timestampMs: Double
    var speed: Double

    func position(at date: Date, durationMs: Int?) -> Double {
        let elapsed = date.timeIntervalSince1970 * 1000 - timestampMs
        let value = positionMs + max(0, elapsed) * speed
        guard let durationMs else { return max(0, value) }
        return min(max(0, value), Double(durationMs))
    }
}

nonisolated struct PlaybackOptions: Decodable, Sendable, Equatable {
    var shuffle = false
    var repeatMode = RepeatMode.off

    private enum CodingKeys: String, CodingKey {
        case shuffle
        case repeatMode = "repeat"
    }

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        shuffle = try values.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false
        repeatMode = try values.decodeIfPresent(RepeatMode.self, forKey: .repeatMode) ?? .off
    }
}

nonisolated struct PlaybackSnapshot: Decodable, Sendable {
    var status: PlaybackStatus
    var item: PlayableItem?
    var context: PlayableItem?
    var position: PositionAnchor?
    var volume: Int?
    var isActive: Bool?
    var options: PlaybackOptions?
    var availableActions: [String: ActionParameters]?

    struct ActionParameters: Decodable, Sendable {
        var stepMs: Int?
    }
}

nonisolated struct QueueEntry: Decodable, Sendable, Hashable, Identifiable {
    var uid: String
    var source: String
    var item: PlayableItem

    var id: String { uid }

    static func unique(_ entries: [QueueEntry]) -> [QueueEntry] {
        var seen: [String: Int] = [:]
        return entries.map { entry in
            let occurrence = seen[entry.uid, default: 0]
            seen[entry.uid] = occurrence + 1
            guard occurrence > 0 else { return entry }
            var renamed = entry
            renamed.uid = "\(entry.uid)#\(occurrence)"
            return renamed
        }
    }
}

nonisolated struct AuthState: Decodable, Sendable, Equatable {
    var loggedIn: Bool
    var isActive: Bool
    var deviceName: String
}

nonisolated enum SoloistEvent: Decodable, Sendable {
    case auth(AuthState)
    case snapshot(PlaybackSnapshot)
    case track(PlayableItem)
    case status(PlaybackStatus)
    case volume(Int)
    case device(isActive: Bool, name: String)
    case context(PlayableItem)
    case options(PlaybackOptions)
    case position(PositionAnchor)
    case queue(previous: [QueueEntry], upcoming: [QueueEntry])
    case accepted(String)
    case failure(String)
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case type, item, status, volume, isActive, deviceName, context, options, position
        case previous, upcoming, command, message
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let type = try values.decode(String.self, forKey: .type)
        switch type {
        case "auth_state":
            self = try .auth(AuthState(from: decoder))
        case "playback_state":
            self = try .snapshot(PlaybackSnapshot(from: decoder))
        case "track_changed":
            self = try .track(values.decode(PlayableItem.self, forKey: .item))
        case "playback_changed":
            self = try .status(values.decode(PlaybackStatus.self, forKey: .status))
        case "volume_changed":
            self = try .volume(values.decode(Int.self, forKey: .volume))
        case "device_changed":
            self = try .device(
                isActive: values.decode(Bool.self, forKey: .isActive),
                name: values.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
            )
        case "context_changed":
            self = try .context(values.decode(PlayableItem.self, forKey: .context))
        case "options_changed":
            self = try .options(values.decode(PlaybackOptions.self, forKey: .options))
        case "position_sync":
            self = try .position(values.decode(PositionAnchor.self, forKey: .position))
        case "queue_changed":
            self = try .queue(
                previous: values.decodeIfPresent([QueueEntry].self, forKey: .previous) ?? [],
                upcoming: values.decodeIfPresent([QueueEntry].self, forKey: .upcoming) ?? []
            )
        case "command_result":
            self = try .accepted(values.decodeIfPresent(String.self, forKey: .command) ?? "")
        case "error":
            self = try .failure(values.decodeIfPresent(String.self, forKey: .message) ?? "")
        default:
            self = .unknown(type)
        }
    }

    static func decode(_ data: Data) throws -> SoloistEvent {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(SoloistEvent.self, from: data)
    }
}

nonisolated struct SoloistCommand: Encodable, Sendable, Equatable {
    var type = "command"
    var command: String
    var uri: String?
    var positionMs: Int?
    var volume: Int?
    var enabled: Bool?
    var limit: Int?

    static let authState = SoloistCommand(command: "get_auth_state")
    static let state = SoloistCommand(command: "get_state")
    static let pause = SoloistCommand(command: "pause")
    static let resume = SoloistCommand(command: "play")
    static let next = SoloistCommand(command: "skip_next")
    static let previous = SoloistCommand(command: "skip_prev")
    static let activate = SoloistCommand(command: "activate")

    static func queue(limit: Int) -> SoloistCommand {
        SoloistCommand(command: "get_queue", limit: limit)
    }

    static func play(_ uri: String) -> SoloistCommand {
        SoloistCommand(command: "play", uri: uri)
    }

    static func enqueue(_ uri: String) -> SoloistCommand {
        SoloistCommand(command: "add_to_queue", uri: uri)
    }

    static func seek(to milliseconds: Int) -> SoloistCommand {
        SoloistCommand(command: "seek", positionMs: milliseconds)
    }

    static func volume(_ percent: Int) -> SoloistCommand {
        SoloistCommand(command: "set_volume", volume: min(100, max(0, percent)))
    }

    static func shuffle(_ enabled: Bool) -> SoloistCommand {
        SoloistCommand(command: "set_shuffle", enabled: enabled)
    }

    static func repeating(_ mode: RepeatMode) -> [SoloistCommand] {
        let context = { SoloistCommand(command: "set_repeat_context", enabled: $0) }
        let track = { SoloistCommand(command: "set_repeat_track", enabled: $0) }
        return switch mode {
        case .off: [track(false), context(false)]
        case .context: [track(false), context(true)]
        case .track: [context(false), track(true)]
        }
    }

    func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

nonisolated extension PlayableItem {
    var track: Track {
        let albumID = parent?.uri?.split(separator: ":").last.map(String.init)
        return Track(
            uri: uri,
            name: name,
            durationMs: durationMs ?? 0,
            explicit: isExplicit,
            artists: creators.map { Artist(name: $0.name, uri: $0.uri) },
            album: parent.map {
                AlbumRef(
                    id: albumID, name: $0.name, uri: $0.uri,
                    images: covers.map { Artwork(url: $0.url, width: nil, height: nil) })
            },
            isLocal: false,
            isPlayable: true
        )
    }
}
