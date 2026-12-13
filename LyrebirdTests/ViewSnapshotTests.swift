import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import Lyrebird

@MainActor
@Suite(.snapshots(record: .missing))
struct ViewSnapshotTests {
    static let track = Track(
        uri: "spotify:track:fixture",
        name: "Morning Chorus",
        durationMs: 214_000,
        explicit: false,
        artists: [Artist(name: "The Lyrebirds", uri: "spotify:artist:fixture")],
        album: AlbumRef(
            id: "fixture", name: "Dawn Recordings", uri: "spotify:album:fixture", images: nil),
        isLocal: false,
        isPlayable: true
    )

    static let album = Album(
        id: "fixture",
        name: "Dawn Recordings",
        uri: "spotify:album:fixture",
        images: nil,
        artists: [Artist(name: "The Lyrebirds", uri: nil)],
        releaseDate: "2026-05-01",
        totalTracks: 11,
        tracks: nil,
        albumType: "album"
    )

    func render(_ view: some View, width: CGFloat, height: CGFloat) -> NSView {
        let hosting = NSHostingView(
            rootView:
                view
                .environment(AppModel())
                .environment(\.locale, Locale(identifier: "en_US"))
                .tint(.orange)
                .padding(12)
                .frame(width: width, height: height)
                .background(Color(white: 0.11))
        )
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.frame = CGRect(x: 0, y: 0, width: width, height: height)
        hosting.layoutSubtreeIfNeeded()
        return hosting
    }

    @Test(arguments: [
        ("idle", false, false, false),
        ("playing", true, true, true),
        ("paused", true, false, false),
    ])
    func trackRow(name: String, isCurrent: Bool, isPlaying: Bool, isLiked: Bool) {
        let row = TrackRow(
            number: 3, track: Self.track, isCurrent: isCurrent, isPlaying: isPlaying, isLiked: isLiked)
        assertSnapshot(
            of: render(row, width: 760, height: 44), as: .image(perceptualPrecision: 0.98), named: name)
    }

    @Test func albumCard() {
        assertSnapshot(
            of: render(AlbumCard(album: Self.album), width: 180, height: 200),
            as: .image(perceptualPrecision: 0.98))
    }

    @Test func artistFacts() {
        let artist = ArtistDetail(
            id: "fixture",
            name: "The Lyrebirds",
            uri: "spotify:artist:fixture",
            images: nil,
            genres: ["indie folk", "chamber pop", "dream pop", "ambient"],
            followers: ArtistDetail.Followers(total: 1_284_000)
        )
        assertSnapshot(
            of: render(ArtistFacts(artist: artist), width: 420, height: 40),
            as: .image(perceptualPrecision: 0.98))
    }

    @Test func artworkPlaceholder() {
        assertSnapshot(
            of: render(ArtworkView(url: nil, side: 96), width: 120, height: 120),
            as: .image(perceptualPrecision: 0.98))
    }
}
