import CoreTransferable
import Foundation
import UniformTypeIdentifiers

nonisolated extension UTType {
    static let lyrebirdTrack = UTType(exportedAs: "com.maderastudios.lyrebird.track")
}

nonisolated extension Track: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .lyrebirdTrack)
        ProxyRepresentation(exporting: \.webURL)
    }

    var webURL: URL {
        let parts = uri.split(separator: ":")
        guard parts.count == 3, parts[0] == "spotify" else { return URL(string: "https://open.spotify.com")! }
        return URL(string: "https://open.spotify.com/\(parts[1])/\(parts[2])") ?? URL(
            string: "https://open.spotify.com")!
    }
}

nonisolated extension TrackEntry: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: \.track)
    }
}
