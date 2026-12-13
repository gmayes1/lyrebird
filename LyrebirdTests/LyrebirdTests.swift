import AVFAudio
import AVFoundation
import Accelerate
import Foundation
import Metal
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import Lyrebird

@Suite struct SoloistProtocolTests {
    @Test func `auth state decodes`() throws {
        let json = #"{"type":"auth_state","logged_in":true,"is_active":false,"device_name":"Kitchen speaker"}"#
        guard case .auth(let state) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected auth_state")
            return
        }
        #expect(state == AuthState(loggedIn: true, isActive: false, deviceName: "Kitchen speaker"))
    }

    @Test func `playback snapshot decodes the documented example`() throws {
        let json = """
            {"type":"playback_state","status":"playing",
             "item":{"uri":"spotify:track:2JRo0gjbX4GrCqBYdRohoo","entity_type":"track","decorations":{
               "identity":{"name":"My Song"},
               "visual_identity":{"cover":[{"url":"https://i.scdn.co/image/abc","size":"large"},{"url":"https://i.scdn.co/image/def","size":"small"}]},
               "parent":{"entity":{"uri":"spotify:album:4aawyAB9vmqN3uQ7FjRGTy","entity_type":"album","decorations":{"identity":{"name":"Album Name"}}}},
               "creators":[{"entity":{"uri":"spotify:artist:1","entity_type":"artist","decorations":{"identity":{"name":"Artist Name"}}}}],
               "playback":{"duration_ms":210000,"content_ratings":["explicit"]}}},
             "context":{"uri":"spotify:playlist:37i9dQZF1DXcBWIGoYBM5M","entity_type":"playlist","decorations":{"identity":{"name":"Today's Top Hits"}}},
             "position":{"position_ms":45000,"timestamp_ms":1747654321000,"speed":1.0},
             "volume":65,"is_active":true,
             "options":{"shuffle":true,"repeat":"context","playback_speed":1.0,"modes":{}},
             "available_actions":{"pause":{},"seek":{},"seek_forward":{"step_ms":15000}}}
            """
        guard case .snapshot(let snapshot) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected playback_state")
            return
        }
        let item = try #require(snapshot.item)
        #expect(snapshot.status == .playing)
        #expect(item.name == "My Song")
        #expect(item.artistLine == "Artist Name")
        #expect(item.parent == NamedRef(uri: "spotify:album:4aawyAB9vmqN3uQ7FjRGTy", name: "Album Name"))
        #expect(item.durationMs == 210_000)
        #expect(item.isExplicit)
        #expect(item.cover()?.absoluteString == "https://i.scdn.co/image/abc")
        #expect(item.cover(preferring: ["small"])?.absoluteString == "https://i.scdn.co/image/def")
        #expect(snapshot.context?.name == "Today's Top Hits")
        #expect(snapshot.volume == 65)
        #expect(snapshot.options?.shuffle == true)
        #expect(snapshot.options?.repeatMode == .context)
        #expect(snapshot.availableActions?.count == 3)
    }

    @Test func `granular events decode`() throws {
        let cases: [(String, (SoloistEvent) -> Bool)] = [
            (
                #"{"type":"playback_changed","status":"paused"}"#,
                { if case .status(.paused) = $0 { true } else { false } }
            ),
            (#"{"type":"volume_changed","volume":42}"#, { if case .volume(42) = $0 { true } else { false } }),
            (
                #"{"type":"device_changed","is_active":true,"device_name":"K"}"#,
                { if case .device(true, "K") = $0 { true } else { false } }
            ),
            (
                #"{"type":"command_result","command":"pause"}"#,
                { if case .accepted("pause") = $0 { true } else { false } }
            ),
            (
                #"{"type":"error","message":"command requires authentication"}"#,
                { if case .failure("command requires authentication") = $0 { true } else { false } }
            ),
            (#"{"type":"something_new","x":1}"#, { if case .unknown("something_new") = $0 { true } else { false } }),
        ]
        for (json, matches) in cases {
            #expect(matches(try SoloistEvent.decode(Data(json.utf8))), "\(json)")
        }
    }

    @Test func `queue decodes entries with sparse items`() throws {
        let json = """
            {"type":"queue_changed","previous":[{"uid":"a","source":"context","item":{"uri":"spotify:track:previous","entity_type":"track","decorations":{}}}],
             "upcoming":[{"uid":"b","source":"queue","item":{"uri":"spotify:track:upcoming","entity_type":"track","decorations":{"identity":{"name":"Next Song"}}}}]}
            """
        guard case .queue(let previous, let upcoming) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected queue_changed")
            return
        }
        #expect(previous.first?.item.name == "")
        #expect(upcoming.first?.item.name == "Next Song")
        #expect(upcoming.first?.source == "queue")
    }

    @Test func `repeated queue entries get unique ids`() throws {
        let json =
            #"{"type":"queue_changed","previous":[],"upcoming":[{"uid":"x","source":"queue","item":{"uri":"spotify:track:x","entity_type":"track","decorations":{}}},{"uid":"x","source":"queue","item":{"uri":"spotify:track:x","entity_type":"track","decorations":{}}}]}"#
        guard case .queue(_, let upcoming) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected queue_changed")
            return
        }
        #expect(QueueEntry.unique(upcoming).map(\.id) == ["x", "x#1"])
    }

    @Test func `commands encode as documented`() throws {
        #expect(try SoloistCommand.state.encoded() == #"{"command":"get_state","type":"command"}"#)
        #expect(
            try SoloistCommand.seek(to: 30000).encoded() == #"{"command":"seek","position_ms":30000,"type":"command"}"#)
        #expect(try SoloistCommand.volume(150).encoded() == #"{"command":"set_volume","type":"command","volume":100}"#)
        #expect(
            try SoloistCommand.shuffle(true).encoded() == #"{"command":"set_shuffle","enabled":true,"type":"command"}"#)
        #expect(
            try SoloistCommand.queue(limit: 10).encoded() == #"{"command":"get_queue","limit":10,"type":"command"}"#)
        #expect(try SoloistCommand.play("spotify:album:1").encoded().contains(#""uri":"spotify:album:1""#))
    }

    @Test func `repeat modes send the two commands in the documented order`() {
        #expect(SoloistCommand.repeating(.off).map(\.command) == ["set_repeat_track", "set_repeat_context"])
        #expect(SoloistCommand.repeating(.off).map(\.enabled) == [false, false])
        #expect(SoloistCommand.repeating(.context).map(\.enabled) == [false, true])
        #expect(SoloistCommand.repeating(.track).map(\.command) == ["set_repeat_context", "set_repeat_track"])
        #expect(SoloistCommand.repeating(.track).map(\.enabled) == [false, true])
    }

    @Test func `position interpolates from its anchor and clamps to the track`() {
        let anchor = PositionAnchor(positionMs: 45000, timestampMs: 1_000_000, speed: 1)
        let later = Date(timeIntervalSince1970: 1010)
        #expect(anchor.position(at: later, durationMs: 210_000) == 55000)
        #expect(anchor.position(at: later, durationMs: 50000) == 50000)
        let paused = PositionAnchor(positionMs: 45000, timestampMs: 1_000_000, speed: 0)
        #expect(paused.position(at: later, durationMs: nil) == 45000)
        #expect(anchor.position(at: Date(timeIntervalSince1970: 990), durationMs: nil) == 45000)
    }

    @Test func `build version line parses and expires after ninety days`() throws {
        let build = try #require(
            SoloistBuild.parse(version: "soloist 1.4.0.3 build 1795197722 (20261120) (gcedbef4d51) (macos/aarch64)\n"))
        #expect(build.version == "1.4.0.3")
        #expect(build.built == Date(timeIntervalSince1970: 1_795_197_722))
        let built = try #require(build.built)
        #expect(build.isUsable(at: built.addingTimeInterval(89 * 86400)))
        #expect(!build.isUsable(at: built.addingTimeInterval(91 * 86400)))
        #expect(SoloistBuild.parse(version: "soloist 2.0")?.built == nil)
        #expect(SoloistBuild.parse(version: "usage: tar") == nil)
    }
}

@Suite @MainActor struct PlayerModelTests {
    @Test func `events update the model and commands reach the transport`() throws {
        let player = PlayerModel()
        var sent: [SoloistCommand] = []
        player.transport = { sent.append($0) }

        player.apply(.auth(AuthState(loggedIn: true, isActive: true, deviceName: "Lyrebird")))
        player.apply(.status(.playing))
        player.apply(.options(try options(shuffle: false, repeatMode: "off")))
        #expect(player.isLoggedIn)
        #expect(player.isPlaying)

        player.toggle()
        player.toggleShuffle()
        player.cycleRepeat()
        player.setVolume(140)
        #expect(
            sent.map(\.command) == ["pause", "set_shuffle", "set_repeat_track", "set_repeat_context", "set_volume"])
        #expect(sent[1].enabled == true)
        #expect(sent[3].enabled == true)
        #expect(player.volume == 100)

        player.apply(.auth(AuthState(loggedIn: false, isActive: false, deviceName: "Lyrebird")))
        #expect(player.status == .idle)
        #expect(player.item == nil)
    }

    private func options(shuffle: Bool, repeatMode: String) throws -> PlaybackOptions {
        let json = #"{"shuffle":\#(shuffle),"repeat":"\#(repeatMode)"}"#
        return try JSONDecoder().decode(PlaybackOptions.self, from: Data(json.utf8))
    }
}

@Suite struct AccountTests {
    @Test func `PKCE challenge matches the RFC 7636 example`() {
        let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(PKCE().verifier.count >= 43)
    }

    @Test func `authorize URL carries the registered loopback redirect`() throws {
        let url = Authorization.url(
            clientID: "abc", redirect: Authorization.registeredRedirect, challenge: "ch", state: "st")
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let value = { (name: String) in items.first { $0.name == name }?.value }
        #expect(url.host() == "accounts.spotify.com")
        #expect(value("redirect_uri") == "http://127.0.0.1:43917/callback")
        #expect(value("code_challenge_method") == "S256")
        #expect(value("response_type") == "code")
        #expect(value("scope")?.contains("user-modify-playback-state") == true)
    }

    @Test func `only a 32 character hex string passes as a client ID`() {
        #expect(Authorization.isClientID("0123456789abcdef0123456789abcdef"))
        #expect(!Authorization.isClientID("http://127.0.0.1:43917/callback"))
        #expect(!Authorization.isClientID("0123456789abcdef0123456789abcde"))
        #expect(!Authorization.isClientID(""))
    }

    @Test(.timeLimit(.minutes(1))) func `cancelling a sign-in frees the port at once`() async throws {
        let listening = Task { try await LoopbackRedirect.listen(port: 43919) {} }
        try await Task.sleep(for: .milliseconds(300))
        listening.cancel()
        await #expect(throws: CancellationError.self) { try await listening.value }
        let (ready, continuation) = AsyncStream.makeStream(of: Void.self)
        let again = Task { try await LoopbackRedirect.listen(port: 43919) { continuation.yield() } }
        for await _ in ready { break }
        again.cancel()
    }

    @Test func `form bodies escape reserved characters`() {
        let body = String(
            decoding: Authorization.form(["redirect_uri": "http://127.0.0.1:1/callback", "code": "a+b c"]),
            as: UTF8.self)
        #expect(body == "code=a%2Bb%20c&redirect_uri=http://127.0.0.1:1/callback")
    }

    @Test func `callback requests parse and other paths are ignored`() {
        let request = "GET /callback?code=xyz&state=s1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        #expect(LoopbackRedirect.parse(request: request) == .init(code: "xyz", state: "s1", error: nil))
        #expect(
            LoopbackRedirect.parse(request: "GET /callback?error=access_denied&state=s HTTP/1.1\r\n\r\n")?.error
                == "access_denied")
        #expect(LoopbackRedirect.parse(request: "GET /favicon.ico HTTP/1.1\r\n\r\n") == nil)
        #expect(String(decoding: LoopbackRedirect.response(for: nil), as: UTF8.self).hasPrefix("HTTP/1.1 404"))
    }

    @Test(.timeLimit(.minutes(1))) func `the loopback listener answers the browser and returns the code`() async throws
    {
        let port: UInt16 = 43918
        let (ready, continuation) = AsyncStream.makeStream(of: Void.self)
        async let callback = LoopbackRedirect.listen(port: port) { continuation.yield() }
        for await _ in ready { break }
        let (ignored, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/favicon.ico")!)
        #expect(String(decoding: ignored, as: UTF8.self).contains("Nothing here"))
        let (page, response) = try await URLSession.shared.data(
            from: URL(string: "http://127.0.0.1:\(port)/callback?code=xyz&state=s1")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: page, as: UTF8.self).contains("Signed in"))
        #expect(try await callback == .init(code: "xyz", state: "s1", error: nil))
    }

    @Test func `a refresh without a new refresh token keeps the old one`() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(
            TokenResponse.self, from: Data(#"{"access_token":"A","expires_in":3600,"token_type":"Bearer"}"#.utf8))
        let now = Date(timeIntervalSince1970: 1000)
        #expect(
            response.tokens(keeping: "R", now: now)
                == Tokens(access: "A", refresh: "R", expires: Date(timeIntervalSince1970: 4600)))
        #expect(response.tokens(keeping: nil) == nil)
    }
}

@Suite struct CatalogTests {
    @Test func `playlist items read the track from item and skip unusable rows`() throws {
        let json = """
            {"items":[
              {"added_at":"2026-01-01T00:00:00Z","item":{"uri":"spotify:track:1","name":"One","duration_ms":1000,"artists":[{"name":"A"}],"album":{"name":"Al","images":[{"url":"https://i.scdn.co/image/x","width":64,"height":64}]}}},
              {"added_at":"2026-01-01T00:00:00Z","item":null},
              {"added_at":"2026-01-01T00:00:00Z","item":{"uri":"spotify:local:x","name":"Local","duration_ms":5,"artists":[],"is_local":true}}
            ],"total":3,"next":null}
            """
        let page = try WebAPI.decode(Page<PlaylistEntry>.self, from: Data(json.utf8))
        #expect(page.items.map(\.item.name) == ["One", "Local"])
        #expect(page.items[0].item.canPlay)
        #expect(!page.items[1].item.canPlay)
        #expect(page.next == nil)
    }

    @Test func `a track listed twice keeps a distinct, stable row identity`() {
        let track = { (uri: String) in Track(uri: uri, name: uri, durationMs: 1, artists: []) }
        let tracks = [track("spotify:track:a"), track("spotify:track:b"), track("spotify:track:a")]
        let entries = TrackEntry.entries(for: tracks)
        #expect(entries.map(\.id) == ["spotify:track:a", "spotify:track:b", "spotify:track:a#1"])
        #expect(entries.map(\.number) == [1, 2, 3])
        #expect(TrackEntry.entries(for: tracks) == entries)
    }

    @Test func `artwork picks the smallest image that covers the size`() {
        let images = [640, 300, 64].map { (side: Int) in
            Artwork(url: URL(string: "https://i.scdn.co/\(side)")!, width: side, height: side)
        }
        #expect(images.best(for: 40)?.lastPathComponent == "300")
        #expect(images.best(for: 20)?.lastPathComponent == "64")
        #expect(images.best(for: 900)?.lastPathComponent == "640")
    }

    @Test func `requests carry the token and sorted query`() {
        let request = WebAPI.request("GET", "search", query: ["q": "wren", "limit": "10"], token: "T")
        #expect(request.url?.absoluteString == "https://api.spotify.com/v1/search?limit=10&q=wren")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer T")
    }

    @Test func `error bodies surface Spotify's message`() {
        let body = Data(#"{"error":{"status":404,"message":"Device not found"}}"#.utf8)
        #expect(WebAPI.message(in: body) == "Device not found")
        #expect(WebAPI.message(in: Data()) == "")
    }
}

@Suite(.serialized) @MainActor struct MosaicTests {
    private static func swatch(_ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> Swatch {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(Swatch.side * Swatch.side * 4)
        for y in 0..<Swatch.side {
            for x in 0..<Swatch.side {
                let (r, g, b) = pixel(x, y)
                pixels += [r, g, b, 255]
            }
        }
        return Swatch(pixels: pixels)
    }

    private static func target(_ renderer: MosaicRenderer, _ output: MosaicOutput) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: output.pixelFormat, width: 96, height: 64, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        return try #require(renderer.device.makeTexture(descriptor: descriptor))
    }

    private static func meanRGB(_ texture: any MTLTexture, _ output: MosaicOutput) -> SIMD3<Double> {
        let count = texture.width * texture.height
        let region = MTLRegionMake2D(0, 0, texture.width, texture.height)
        var sum = SIMD3<Double>.zero
        switch output {
        case .standard:
            var bytes = [UInt8](repeating: 0, count: count * 4)
            texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: region, mipmapLevel: 0)
            for i in 0..<count {
                sum += SIMD3(Double(bytes[i * 4 + 2]), Double(bytes[i * 4 + 1]), Double(bytes[i * 4])) / 255
            }
        case .extended:
            var halves = [Float16](repeating: 0, count: count * 4)
            texture.getBytes(&halves, bytesPerRow: texture.width * 8, from: region, mipmapLevel: 0)
            for i in 0..<count {
                sum += SIMD3(Double(halves[i * 4]), Double(halves[i * 4 + 1]), Double(halves[i * 4 + 2]))
            }
        }
        return sum / Double(count)
    }

    private static func temporaryDirectory() -> URL {
        URL.temporaryDirectory.appending(path: "mosaic-tests-\(UUID().uuidString)")
    }

    @Test(arguments: MosaicQuality.allCases, MosaicOutput.allCases)
    func `the cover's colour comes through every specialised pipeline`(quality: MosaicQuality, output: MosaicOutput)
        throws
    {
        let renderer = try #require(MosaicRenderer(archiveDirectory: nil))
        renderer.quality = quality
        renderer.show(Self.swatch { _, _ in (220, 40, 30) })
        renderer.advance(by: 2, flowing: false)
        let texture = try Self.target(renderer, output)
        #expect(renderer.render(into: texture, headroom: 1))
        let mean = Self.meanRGB(texture, output)
        #expect(mean.x > mean.y * 2 && mean.x > mean.z * 2, "mean \(mean)")
        #expect(mean.x > 0.1)
    }

    @Test func `the full and light shaders really are different programs`() throws {
        let renderer = try #require(MosaicRenderer(archiveDirectory: nil))
        renderer.show(Self.swatch { x, y in (UInt8(x * 2), UInt8(y * 2), 60) })
        renderer.advance(by: 2, flowing: false)
        var means: [SIMD3<Double>] = []
        for quality in MosaicQuality.allCases {
            renderer.quality = quality
            let texture = try Self.target(renderer, .standard)
            #expect(renderer.render(into: texture))
            means.append(Self.meanRGB(texture, .standard))
        }
        #expect(means[0] != means[1])
    }

    @Test func `an uploaded cover replaces the previous one after the cross-fade`() throws {
        let renderer = try #require(MosaicRenderer(archiveDirectory: nil))
        renderer.show(Self.swatch { _, _ in (220, 40, 30) })
        renderer.advance(by: 2, flowing: false)
        let texture = try Self.target(renderer, .standard)
        #expect(renderer.render(into: texture))
        renderer.show(Self.swatch { _, _ in (30, 60, 220) })
        renderer.advance(by: 2, flowing: false)
        for _ in 0..<4 {
            #expect(renderer.render(into: texture))
        }
        let mean = Self.meanRGB(texture, .standard)
        #expect(mean.z > mean.x * 2, "mean \(mean)")
    }

    @Test func `a beat sends a bright ring outward and silence leaves the mosaic as it was`() throws {
        let renderer = try #require(MosaicRenderer(archiveDirectory: nil))
        renderer.show(Self.swatch { x, y in (UInt8(80 + x / 2), UInt8(40 + y / 2), 120) })
        renderer.advance(by: 2, flowing: false)
        let texture = try Self.target(renderer, .standard)
        #expect(renderer.render(into: texture))
        let rest = Self.meanRGB(texture, .standard).sum()
        renderer.levels = PulseLevels(pulse: 1, bass: 0, treble: 0, age: 0.02, flow: 1)
        #expect(renderer.render(into: texture))
        let early = Self.meanRGB(texture, .standard).sum()
        renderer.levels = PulseLevels(pulse: 1, bass: 0, treble: 0, age: 2.8, flow: 1)
        #expect(renderer.render(into: texture))
        let late = Self.meanRGB(texture, .standard).sum()
        renderer.levels = .rest
        #expect(renderer.render(into: texture))
        let after = Self.meanRGB(texture, .standard).sum()
        #expect(early > rest * 1.03, "rest \(rest) early \(early)")
        #expect(late < early, "early \(early) late \(late)")
        #expect(abs(after - rest) < 0.005, "rest \(rest) after \(after)")
    }

    @Test func `pipelines are written to an archive once and read back from it next time`() throws {
        let directory = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(MosaicRenderer(archiveDirectory: directory))
        #expect(first.pipelines.archiveStatus == .written)
        let archives = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(archives.count == 1)
        #expect(archives.first?.hasSuffix(".mtl4archive") == true)
        let second = try #require(MosaicRenderer(archiveDirectory: directory))
        #expect(second.pipelines.archiveStatus == .loaded)
    }
}

@Suite struct AccentTests {
    private func swatch(_ pixel: (UInt8, UInt8, UInt8)) -> Swatch {
        Swatch(
            pixels: Array(repeating: [pixel.0, pixel.1, pixel.2, 255], count: Swatch.side * Swatch.side).flatMap(\.self)
        )
    }

    @Test func `grey artwork keeps the system accent`() {
        #expect(Accent(swatch((120, 120, 120))) == nil)
    }

    @Test func `saturated artwork gives a bright accent of the same hue`() throws {
        let accent = try #require(Accent(swatch((150, 30, 20))))
        #expect(accent.red > accent.green && accent.red > accent.blue)
        #expect(accent.red >= 0.8)
    }

    @Test func `the most vivid colour wins over a dull majority`() throws {
        var pixels = swatch((90, 85, 80)).pixels
        for index in stride(from: 0, to: pixels.count / 8, by: 4) {
            pixels[index] = 20
            pixels[index + 1] = 60
            pixels[index + 2] = 230
        }
        let accent = try #require(Accent(Swatch(pixels: pixels)))
        #expect(accent.blue > accent.red && accent.blue > accent.green)
    }
}

@Suite struct PulseTests {
    nonisolated static let audio = ProcessInfo.processInfo.environment["LYREBIRD_AUDIO_DIR"] ?? "syrinx/out"

    nonisolated static func audioPath(_ name: String) -> String { "\(audio)/\(name)" }

    static let rate = 48000.0

    static func clicks(bpm: Double, seconds: Double, offset: Double = 0.25, noise: Float = 0.002) -> [Float] {
        let count = Int(seconds * rate)
        var generator = SystemRandomNumberGenerator()
        var samples = (0..<count).map { _ in Float.random(in: -noise...noise, using: &generator) }
        let period = 60 / bpm
        var beat = offset
        while beat < seconds {
            let start = Int(beat * rate)
            for n in 0..<Int(0.09 * rate) where start + n < count {
                let t = Double(n) / rate
                let body = sin(2 * .pi * 70 * t) * exp(-t / 0.035)
                let click = Double.random(in: -1...1, using: &generator) * exp(-t / 0.004)
                samples[start + n] += Float(0.8 * body + 0.4 * click)
            }
            beat += period
        }
        return samples
    }

    static func analyze(_ samples: [Float], sampleRate: Double = rate, start: Double = 1000) -> PulseAnalyzer {
        let analyzer = PulseAnalyzer(sampleRate: sampleRate)
        samples.withUnsafeBufferPointer { all in
            var index = 0
            while index < all.count {
                let length = min(480, all.count - index)
                analyzer.consume(
                    UnsafeBufferPointer(rebasing: all[index..<index + length]),
                    hostTime: start + Double(index) / sampleRate)
                index += length
            }
        }
        return analyzer
    }

    static func phaseError(_ reading: PulseReading, period: Double, offset: Double, start: Double = 1000) -> Double? {
        guard let beat = reading.beat(atOrBefore: reading.time) else { return nil }
        let local = (beat - start - offset).truncatingRemainder(dividingBy: period)
        let wrapped = local < 0 ? local + period : local
        return min(wrapped, period - wrapped)
    }

    static func monoSamples(of url: URL, from start: Double, seconds: Double) throws -> (samples: [Float], rate: Double)
    {
        let file = try AVAudioFile(forReading: url)
        file.framePosition = AVAudioFramePosition(start * file.processingFormat.sampleRate)
        let frames = AVAudioFrameCount(
            min(Double(file.length - file.framePosition), seconds * file.processingFormat.sampleRate))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        try file.read(into: buffer, frameCount: frames)
        let channels = try #require(buffer.floatChannelData)
        var mono = [Float](repeating: 0, count: Int(buffer.frameLength))
        for channel in 0..<Int(file.processingFormat.channelCount) {
            vDSP.add(mono, UnsafeBufferPointer(start: channels[channel], count: mono.count), result: &mono)
        }
        vDSP.multiply(1 / Float(file.processingFormat.channelCount), mono, result: &mono)
        return (mono, file.processingFormat.sampleRate)
    }

    @Test(arguments: [92.0, 120.0, 140.0])
    func `a click track gives its tempo and lands on its beats`(bpm: Double) throws {
        let analyzer = Self.analyze(Self.clicks(bpm: bpm, seconds: 16))
        let reading = analyzer.reading
        let found = try #require(reading.bpm)
        #expect(abs(found - bpm) < 2, "found \(found) BPM")
        #expect(reading.confidence >= PulseAnalyzer.trustedConfidence, "confidence \(reading.confidence)")
        let error = try #require(Self.phaseError(reading, period: 60 / bpm, offset: 0.25))
        #expect(error < 0.05, "phase off by \(Int(error * 1000)) ms")
    }

    @Test func `the pulse peaks just after a beat and fades before the next`() throws {
        let analyzer = Self.analyze(Self.clicks(bpm: 120, seconds: 12))
        let reading = analyzer.reading
        let beat = try #require(reading.beat(atOrBefore: reading.time))
        let peak = reading.levels(at: beat + 0.03).pulse
        let later = reading.levels(at: beat + 0.4).pulse
        #expect(peak > 0.6, "peak \(peak)")
        #expect(later < peak * 0.25, "later \(later)")
    }

    @Test func `silence means no signal and the mosaic rests`() {
        let analyzer = Self.analyze([Float](repeating: 0, count: Int(Self.rate * 8)))
        #expect(!analyzer.reading.hasSignal)
        #expect(analyzer.reading.levels(at: analyzer.reading.time) == .rest)
    }

    @Test func `steady noise has no confident beat`() {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<Int(Self.rate * 12)).map { _ in Float.random(in: -0.3...0.3, using: &generator) }
        let reading = Self.analyze(noise).reading
        #expect(reading.hasSignal)
        #expect(
            reading.confidence < PulseAnalyzer.trustedConfidence,
            "confidence \(reading.confidence) at \(reading.bpm ?? 0) BPM")
    }

    @Test func `a grid from MusicUnderstanding is only adopted when it agrees`() {
        let analyzer = Self.analyze(Self.clicks(bpm: 120, seconds: 10))
        analyzer.adopt(PulseGrid(period: 60 / 97, phase: 1000))
        #expect(!analyzer.reading.locked)
        analyzer.adopt(PulseGrid(period: 0.25, phase: 1000.25))
        #expect(analyzer.reading.locked)
        #expect(analyzer.reading.period == 0.25)
    }

    static let cascadeBeat = 60.0 / 94
    static let cascadeAccent = 3 * 60.0 / 94 / 4

    static func cascadeGrid(for bpm: Double) -> Double? {
        [cascadeBeat, cascadeAccent, cascadeBeat * 2].first { abs(60 / $0 - bpm) / bpm < 0.025 }
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: PulseTests.audioPath("cascade.clock.wav"))))
    func `the cascade clock locks to its beat or its dotted-eighth accent`() throws {
        let (samples, rate) = try Self.monoSamples(
            of: URL(filePath: Self.audioPath("cascade.clock.wav")), from: 120, seconds: 60)
        let reading = Self.analyze(samples, sampleRate: rate, start: 1120).reading
        let found = try #require(reading.bpm)
        let period = try #require(Self.cascadeGrid(for: found), "found \(found) BPM")
        let error = try #require(Self.phaseError(reading, period: period, offset: 0, start: 1000))
        #expect(error < 0.06, "\(found) BPM, phase off by \(Int(error * 1000)) ms")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: PulseTests.audioPath("cascade.wav"))))
    func `the full cascade mix locks to its beat or its dotted-eighth accent`() throws {
        let (samples, rate) = try Self.monoSamples(
            of: URL(filePath: Self.audioPath("cascade.wav")), from: 120, seconds: 60)
        let reading = Self.analyze(samples, sampleRate: rate, start: 1120).reading
        let found = try #require(reading.bpm)
        let period = try #require(Self.cascadeGrid(for: found), "found \(found) BPM")
        let error = try #require(Self.phaseError(reading, period: period, offset: 0, start: 1000))
        #expect(error < 0.06, "\(found) BPM, phase off by \(Int(error * 1000)) ms")
    }

    @Test func `MusicUnderstanding finds the tempo of a click track`() async throws {
        let samples = Self.clicks(bpm: 120, seconds: 20)
        let grid = try #require(await TempoCheck.grid(for: samples, sampleRate: Self.rate, startTime: 1000))
        let bpm = 60 / grid.period
        #expect([60.0, 120, 240].contains { abs(bpm - $0) / $0 < 0.03 }, "MusicUnderstanding said \(bpm) BPM")
    }
}

@Suite(.serialized) @MainActor struct PulseDemo {
    nonisolated static let output = ProcessInfo.processInfo.environment["LYREBIRD_PULSE_DEMO"]

    @Test(.enabled(if: output != nil))
    func `render the mosaic moving to the cascade mix`() throws {
        let source = URL(filePath: PulseTests.audioPath("cascade.wav"))
        let cover = URL(filePath: ProcessInfo.processInfo.environment["LYREBIRD_PULSE_COVER"] ?? "")
        let from = 140.0
        let seconds = 20.0
        let fps = 60.0
        let (samples, rate) = try PulseTests.monoSamples(of: source, from: from, seconds: seconds)
        let renderer = try #require(MosaicRenderer(archiveDirectory: nil))
        renderer.show(try #require(Swatch.decode(try Data(contentsOf: cover))))
        renderer.advance(by: 2, flowing: false)
        renderer.tile = 26
        let second = ProcessInfo.processInfo.environment["LYREBIRD_PULSE_COVER2"].flatMap {
            try? Data(contentsOf: URL(filePath: $0))
        }.flatMap(Swatch.decode)

        let width = 1280
        let height = 800
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = try #require(renderer.device.makeTexture(descriptor: descriptor))

        let url = URL(filePath: try #require(Self.output))
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let analyzer = PulseAnalyzer(sampleRate: rate)
        var fed = 0
        var pulses: [(time: Double, pulse: Float, period: Double?)] = []
        var phaseErrors: [Double] = []
        for index in 0..<Int(seconds * fps) {
            let time = Double(index) / fps
            if index == Int(9 * fps), let second { renderer.show(second) }
            let target = min(samples.count, Int(time * rate))
            samples.withUnsafeBufferPointer { all in
                while fed < target {
                    let length = min(480, target - fed)
                    analyzer.consume(
                        UnsafeBufferPointer(rebasing: all[fed..<fed + length]),
                        hostTime: 1000 + from + Double(fed) / rate)
                    fed += length
                }
            }
            let levels = analyzer.reading.levels(at: 1000 + from + time)
            pulses.append(
                (from + time, levels.pulse, analyzer.reading.period.flatMap { PulseTests.cascadeGrid(for: 60 / $0) }))
            if time > 6, let beat = analyzer.reading.beat(atOrBefore: 1000 + from + time) {
                let period =
                    PulseTests.cascadeGrid(for: 60 / (analyzer.reading.period ?? 1)) ?? PulseTests.cascadeAccent
                var local = (beat - 1000).truncatingRemainder(dividingBy: period)
                if local > period / 2 { local -= period }
                phaseErrors.append(local)
            }
            renderer.levels = levels
            renderer.advance(by: 1 / fps, flowing: true)
            #expect(renderer.render(into: texture))

            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            var pixels: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &pixels)
            let buffer = try #require(pixels)
            CVPixelBufferLockBaseAddress(buffer, [])
            texture.getBytes(
                CVPixelBufferGetBaseAddress(buffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let finishing = writer
        finishing.finishWriting { done.signal() }
        done.wait()
        #expect(writer.status == .completed)

        var onBeat: [Float] = []
        var between: [Float] = []
        for (time, pulse, grid) in pulses where time > from + 6 {
            let period = try #require(grid)
            let phase = time.truncatingRemainder(dividingBy: period)
            if phase > 0.02, phase < 0.07 { onBeat.append(pulse) }
            if phase > period * 0.55, phase < period * 0.85 { between.append(pulse) }
        }
        let onMean = onBeat.reduce(0, +) / Float(max(1, onBeat.count))
        let offMean = between.reduce(0, +) / Float(max(1, between.count))
        print(
            "pulse demo: \(analyzer.reading.bpm ?? 0) BPM, locked \(analyzer.reading.locked), grid error signed mean \(Int(phaseErrors.reduce(0, +) / Double(max(1, phaseErrors.count)) * 1000)) ms, abs mean \(Int(phaseErrors.map(abs).reduce(0, +) / Double(max(1, phaseErrors.count)) * 1000)) ms, max \(Int((phaseErrors.map(abs).max() ?? 0) * 1000)) ms, pulse on beat \(onMean), between beats \(offMean)"
        )
        let maxError = phaseErrors.map(abs).max() ?? 1
        #expect(maxError < 0.06, "worst grid error \(Int(maxError * 1000)) ms")
        #expect(onMean > 0.5 && offMean < onMean * 0.35)
    }
}

@Suite struct LibraryCacheTests {
    static func track(_ name: String) -> Track {
        Track(
            uri: "spotify:track:\(name)", name: name, durationMs: 1000, explicit: false,
            artists: [Artist(name: "A", uri: "spotify:artist:a")],
            album: AlbumRef(id: "x", name: "X", uri: "spotify:album:x", images: nil), isLocal: false, isPlayable: true)
    }

    @Test func `a library snapshot survives a round trip through disk`() throws {
        let url = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var snapshot = LibrarySnapshot()
        snapshot.saved = Date(timeIntervalSince1970: 1_800_000_000)
        snapshot.playlists = [
            Playlist(
                id: "p", name: "Mix", uri: "spotify:playlist:p", description: nil, images: nil,
                owner: .init(id: "me", displayName: "Me"), items: .init(total: 2), snapshotId: "abc",
                collaborative: false)
        ]
        snapshot.liked = [Self.track("one"), Self.track("two")]
        snapshot.likedMark = LibraryMark(total: 2, newest: "spotify:track:one@2026-11-22")
        snapshot.playlistTracks = [
            "37i9dQZF1DXcBWIGoYBM5M": CachedTracks(snapshot: "abc", tracks: [Self.track("three")], listable: true)
        ]
        LibraryStore.save(snapshot, to: url)
        #expect(LibraryStore.load(from: url) == snapshot)
        var untouched = LibrarySnapshot()
        untouched.liked = [Self.track("four")]
        LibraryStore.save(untouched, to: url)
        #expect(LibraryStore.load(from: url) == untouched)
    }

    @Test func `an unreadable cache is discarded instead of crashing`() throws {
        let url = URL.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        try Data("not json".utf8).write(to: url)
        #expect(LibraryStore.load(from: url) == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func `retry after is read in seconds with a sane default`() {
        #expect(WebAPI.retryAfter("30") == 30)
        #expect(WebAPI.retryAfter(" 4 ") == 4)
        #expect(WebAPI.retryAfter("0") == 1)
        #expect(WebAPI.retryAfter(nil) == 5)
        #expect(WebAPI.retryAfter("soon") == 5)
    }

    @Test func `the rate gate holds until the latest deadline`() async {
        let gate = RateGate()
        await gate.hold(until: .now + 10)
        await gate.hold(until: .now + 2)
        #expect(await gate.delay() > 8)
        await gate.reset()
        #expect(await gate.delay() == 0)
    }
}

@Suite struct EditingTests {
    static func apply(_ plan: [AppModel.Move], to order: [String]) -> [String] {
        var order = order
        for step in plan {
            let item = order.remove(at: step.from)
            order.insert(item, at: step.from < step.before ? step.before - 1 : step.before)
        }
        return order
    }

    @Test(
        arguments: [
            (["b"], "e", ["a", "c", "d", "b", "e"]),
            (["d"], "b", ["a", "d", "b", "c", "e"]),
            (["b", "d"], "e", ["a", "c", "b", "d", "e"]),
            (["a", "e"], "c", ["b", "a", "e", "c", "d"]),
            (["b"], nil, ["a", "c", "d", "e", "b"]),
            (["c"], "d", ["a", "b", "c", "d", "e"]),
        ] as [([String], String?, [String])])
    func `reorder plans match what Spotify will do with each range move`(
        moving: [String], before: String?, expected: [String]
    ) {
        let order = ["a", "b", "c", "d", "e"]
        let plan = AppModel.moves(of: moving, before: before, in: order)
        #expect(Self.apply(plan, to: order) == expected)
        if order == expected { #expect(plan.isEmpty) }
    }

    @Test func `the granted scope survives a refresh that omits it`() {
        let first = TokenResponse(
            accessToken: "a", refreshToken: "r", expiresIn: 3600, scope: "playlist-modify-private user-library-read")
        let refreshed = TokenResponse(accessToken: "b", refreshToken: nil, expiresIn: 3600, scope: nil)
        let tokens = refreshed.tokens(keeping: "r", scope: first.tokens(keeping: nil)?.scope)
        #expect(tokens?.scope == "playlist-modify-private user-library-read")
        #expect(tokens?.refresh == "r")
    }

    @Test func `the playing item becomes a likeable track`() throws {
        let json = """
            {"uri":"spotify:track:t","entity_type":"track","decorations":{"identity":{"name":"Song"},"parent":{"entity":{"uri":"spotify:album:al","decorations":{"identity":{"name":"Album"}}}},"creators":[{"entity":{"uri":"spotify:artist:ar","decorations":{"identity":{"name":"Artist"}}}}],"playback":{"duration_ms":1234}}}
            """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let item = try decoder.decode(PlayableItem.self, from: Data(json.utf8))
        let track = item.track
        #expect(track.uri == "spotify:track:t")
        #expect(track.album?.id == "al")
        #expect(track.artists.first?.uri == "spotify:artist:ar")
        #expect(track.durationMs == 1234)
    }
}

@Suite struct ArtistTests {
    @Test func `artist links come only from artist URIs`() {
        #expect(ArtistLink(name: "A", uri: "spotify:artist:abc")?.id == "abc")
        #expect(ArtistLink(name: "A", uri: "spotify:user:abc") == nil)
        #expect(ArtistLink(name: "A", uri: nil) == nil)
    }

    @Test func `an album reference opens as an album page`() throws {
        let album = try #require(Album(reference: AlbumRef(id: nil, name: "X", uri: "spotify:album:xyz", images: nil)))
        #expect(album.id == "xyz")
        #expect(album.tracks == nil)
        #expect(Album(reference: AlbumRef(id: "1", name: "X", uri: nil, images: nil)) == nil)
    }

    @Test func `artist releases decode their album type`() throws {
        let json =
            #"{"items":[{"id":"a","name":"LP","uri":"spotify:album:a","album_type":"album"},{"id":"s","name":"7in","uri":"spotify:album:s","album_type":"single"}],"total":2}"#
        let page = try WebAPI.decode(Page<Album>.self, from: Data(json.utf8))
        #expect(page.items.map(\.albumType) == ["album", "single"])
    }
}

@Suite struct DeviceTests {
    @Test func `devices decode their type and get a matching symbol`() throws {
        let json =
            #"{"devices":[{"id":"1","name":"Kitchen","is_active":true,"type":"Speaker"},{"id":"2","name":"Pixel","is_active":false,"type":"Smartphone"},{"id":null,"name":"Mystery","type":"Hologram","is_restricted":true}]}"#
        let devices = try WebAPI.decode(DeviceList.self, from: Data(json.utf8)).devices
        #expect(devices.map(\.symbol) == ["hifispeaker", "iphone", "speaker.wave.2"])
        #expect(devices[0].isActive == true)
        #expect(devices[2].deviceID == nil && devices[2].isRestricted == true)
        #expect(Set(devices.map(\.id)).count == 3)
    }
}

@Suite struct DragTests {
    @Test func `a dragged song links to its Spotify page`() {
        #expect(LibraryCacheTests.track("abc").webURL.absoluteString == "https://open.spotify.com/track/abc")
        var local = LibraryCacheTests.track("x")
        local.uri = "spotify:local:Artist:Album:Song:180"
        #expect(local.webURL.absoluteString == "https://open.spotify.com")
    }

    @Test func `a dragged playlist row arrives as the whole song`() async throws {
        let track = LibraryCacheTests.track("abc")
        let entry = TrackEntry.entries(for: [track, track])[1]
        let data = try await entry.exported(as: .lyrebirdTrack)
        let dropped = try await Track(importing: data, contentType: .lyrebirdTrack)
        #expect(dropped == track)
        #expect(entry.exportedContentTypes().contains(.url))
    }
}

@Suite @MainActor struct CollectionSlotTests {
    nonisolated final class Flag: Sendable {
        private let state = Mutex(false)
        var fired: Bool { state.withLock { $0 } }
        func fire() { state.withLock { $0 = true } }
    }

    static func collection(_ title: String, _ count: Int) -> Collection {
        Collection(
            title: title, subtitle: "", uri: nil, artwork: nil,
            tracks: (0..<count).map { LibraryCacheTests.track("\(title)\($0)") })
    }

    @Test func `a change to one collection does not notify views watching another`() {
        let old = ["liked": Self.collection("liked", 3), "spotify:playlist:p": Self.collection("p", 2)]
        let slots = [
            "liked": CollectionSlot(old["liked"]), "spotify:playlist:p": CollectionSlot(old["spotify:playlist:p"]),
        ]
        let playlistWatcher = Flag()
        let likedWatcher = Flag()
        withObservationTracking {
            _ = slots["spotify:playlist:p"]?.collection
        } onChange: {
            playlistWatcher.fire()
        }
        withObservationTracking {
            _ = slots["liked"]?.collection
        } onChange: {
            likedWatcher.fire()
        }

        var new = old
        new["liked"] = Self.collection("liked", 4)
        AppModel.publish(old: old, new: new, to: slots)

        #expect(likedWatcher.fired)
        #expect(!playlistWatcher.fired)
        #expect(slots["liked"]?.collection?.tracks.count == 4)
    }

    @Test func `rewriting an identical collection notifies nobody`() {
        let old = ["liked": Self.collection("liked", 3)]
        let slots = ["liked": CollectionSlot(old["liked"])]
        let watcher = Flag()
        withObservationTracking {
            _ = slots["liked"]?.collection
        } onChange: {
            watcher.fire()
        }
        AppModel.publish(old: old, new: old, to: slots)
        #expect(!watcher.fired)
    }
}
