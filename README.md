# Lyrebird

A native SwiftUI Spotify client for macOS 27. Playback runs through Spotify's Soloist headless player, and the library, search and playlists use the public Spotify Web API. The now-playing view draws a Metal 4 mosaic built from the album cover that moves with the music.

## What you need

- A Mac with Apple silicon and a Spotify Premium account.
- A Spotify app of your own from the [developer dashboard](https://developer.spotify.com/dashboard), with the redirect URI `http://127.0.0.1:43917/callback`. Lyrebird asks for its client ID on first launch.
- A Soloist API key from [Spotify's Soloist page](https://developer.spotify.com/dashboard/soloist). Lyrebird stores it in your keychain.

Lyrebird downloads Soloist from Spotify on first launch and checks Spotify's Developer ID signature before running it. Soloist is not included in this repository and may not be redistributed.

Beat sync listens to Soloist's audio through a Core Audio process tap, so macOS asks for audio capture permission the first time.

## Build

Requires Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    xcodegen generate
    open Lyrebird.xcodeproj

Set your own team in `project.yml` (`DEVELOPMENT_TEAM`) before signing.

## Tests

    xcodebuild test -project Lyrebird.xcodeproj -scheme Lyrebird -destination 'platform=macOS'

Two tempo tests run only when `LYREBIRD_AUDIO_DIR` points to a folder containing `cascade.wav` and `cascade.clock.wav`.

## License

MIT. Spotify and Soloist are trademarks of Spotify AB; this project is not affiliated with Spotify.
