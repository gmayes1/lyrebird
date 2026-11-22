import Foundation
import Metal
import Testing
@testable import Lyrebird

@Suite struct SoloistProtocolTests {
    @Test func `auth state decodes`() throws {
        let json = #"{"type":"auth_state","logged_in":true,"is_active":false,"device_name":"Kitchen speaker"}"#
        guard case let .auth(state) = try SoloistEvent.decode(Data(json.utf8)) else {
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
        guard case let .snapshot(snapshot) = try SoloistEvent.decode(Data(json.utf8)) else {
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
            (#"{"type":"playback_changed","status":"paused"}"#, { if case .status(.paused) = $0 { true } else { false } }),
            (#"{"type":"volume_changed","volume":42}"#, { if case .volume(42) = $0 { true } else { false } }),
            (#"{"type":"device_changed","is_active":true,"device_name":"K"}"#, { if case .device(true, "K") = $0 { true } else { false } }),
            (#"{"type":"command_result","command":"pause"}"#, { if case .accepted("pause") = $0 { true } else { false } }),
            (#"{"type":"error","message":"command requires authentication"}"#, { if case .failure("command requires authentication") = $0 { true } else { false } }),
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
        guard case let .queue(previous, upcoming) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected queue_changed")
            return
        }
        #expect(previous.first?.item.name == "")
        #expect(upcoming.first?.item.name == "Next Song")
        #expect(upcoming.first?.source == "queue")
    }

    @Test func `repeated queue entries get unique ids`() throws {
        let json = #"{"type":"queue_changed","previous":[],"upcoming":[{"uid":"x","source":"queue","item":{"uri":"spotify:track:x","entity_type":"track","decorations":{}}},{"uid":"x","source":"queue","item":{"uri":"spotify:track:x","entity_type":"track","decorations":{}}}]}"#
        guard case let .queue(_, upcoming) = try SoloistEvent.decode(Data(json.utf8)) else {
            Issue.record("expected queue_changed")
            return
        }
        #expect(QueueEntry.unique(upcoming).map(\.id) == ["x", "x#1"])
    }

    @Test func `commands encode as documented`() throws {
        #expect(try SoloistCommand.state.encoded() == #"{"command":"get_state","type":"command"}"#)
        #expect(try SoloistCommand.seek(to: 30000).encoded() == #"{"command":"seek","position_ms":30000,"type":"command"}"#)
        #expect(try SoloistCommand.volume(150).encoded() == #"{"command":"set_volume","type":"command","volume":100}"#)
        #expect(try SoloistCommand.shuffle(true).encoded() == #"{"command":"set_shuffle","enabled":true,"type":"command"}"#)
        #expect(try SoloistCommand.queue(limit: 10).encoded() == #"{"command":"get_queue","limit":10,"type":"command"}"#)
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
        let build = try #require(SoloistBuild.parse(version: "soloist 1.4.0.3 build 1795197722 (20261120) (gcedbef4d51) (macos/aarch64)\n"))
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
        #expect(sent.map(\.command) == ["pause", "set_shuffle", "set_repeat_track", "set_repeat_context", "set_volume"])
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
        let url = Authorization.url(clientID: "abc", redirect: Authorization.registeredRedirect, challenge: "ch", state: "st")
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
        let body = String(decoding: Authorization.form(["redirect_uri": "http://127.0.0.1:1/callback", "code": "a+b c"]), as: UTF8.self)
        #expect(body == "code=a%2Bb%20c&redirect_uri=http://127.0.0.1:1/callback")
    }

    @Test func `callback requests parse and other paths are ignored`() {
        let request = "GET /callback?code=xyz&state=s1 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        #expect(LoopbackRedirect.parse(request: request) == .init(code: "xyz", state: "s1", error: nil))
        #expect(LoopbackRedirect.parse(request: "GET /callback?error=access_denied&state=s HTTP/1.1\r\n\r\n")?.error == "access_denied")
        #expect(LoopbackRedirect.parse(request: "GET /favicon.ico HTTP/1.1\r\n\r\n") == nil)
        #expect(String(decoding: LoopbackRedirect.response(for: nil), as: UTF8.self).hasPrefix("HTTP/1.1 404"))
    }

    @Test(.timeLimit(.minutes(1))) func `the loopback listener answers the browser and returns the code`() async throws {
        let port: UInt16 = 43918
        let (ready, continuation) = AsyncStream.makeStream(of: Void.self)
        async let callback = LoopbackRedirect.listen(port: port) { continuation.yield() }
        for await _ in ready { break }
        let (ignored, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/favicon.ico")!)
        #expect(String(decoding: ignored, as: UTF8.self).contains("Nothing here"))
        let (page, response) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/callback?code=xyz&state=s1")!)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: page, as: UTF8.self).contains("Signed in"))
        #expect(try await callback == .init(code: "xyz", state: "s1", error: nil))
    }

    @Test func `a refresh without a new refresh token keeps the old one`() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(TokenResponse.self, from: Data(#"{"access_token":"A","expires_in":3600,"token_type":"Bearer"}"#.utf8))
        let now = Date(timeIntervalSince1970: 1000)
        #expect(response.tokens(keeping: "R", now: now) == Tokens(access: "A", refresh: "R", expires: Date(timeIntervalSince1970: 4600)))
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
        let images = [640, 300, 64].map { (side: Int) in Artwork(url: URL(string: "https://i.scdn.co/\(side)")!, width: side, height: side) }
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

@Suite(.serialized) @MainActor struct LacquerTests {
    private static func swatch(_ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> Swatch {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(Swatch.side * Swatch.side * 4)
        for y in 0 ..< Swatch.side {
            for x in 0 ..< Swatch.side {
                let (r, g, b) = pixel(x, y)
                pixels += [r, g, b, 255]
            }
        }
        return Swatch(pixels: pixels)
    }

    private static func target(_ renderer: LacquerRenderer, _ output: LacquerOutput) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: output.pixelFormat, width: 96, height: 64, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        return try #require(renderer.device.makeTexture(descriptor: descriptor))
    }

    private static func meanRGB(_ texture: any MTLTexture, _ output: LacquerOutput) -> SIMD3<Double> {
        let count = texture.width * texture.height
        let region = MTLRegionMake2D(0, 0, texture.width, texture.height)
        var sum = SIMD3<Double>.zero
        switch output {
        case .standard:
            var bytes = [UInt8](repeating: 0, count: count * 4)
            texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: region, mipmapLevel: 0)
            for i in 0 ..< count {
                sum += SIMD3(Double(bytes[i * 4 + 2]), Double(bytes[i * 4 + 1]), Double(bytes[i * 4])) / 255
            }
        case .extended:
            var halves = [Float16](repeating: 0, count: count * 4)
            texture.getBytes(&halves, bytesPerRow: texture.width * 8, from: region, mipmapLevel: 0)
            for i in 0 ..< count {
                sum += SIMD3(Double(halves[i * 4]), Double(halves[i * 4 + 1]), Double(halves[i * 4 + 2]))
            }
        }
        return sum / Double(count)
    }

    private static func temporaryDirectory() -> URL {
        URL.temporaryDirectory.appending(path: "lacquer-tests-\(UUID().uuidString)")
    }

    @Test(arguments: LacquerQuality.allCases, LacquerOutput.allCases)
    func `the cover's colour comes through every specialised pipeline`(quality: LacquerQuality, output: LacquerOutput) throws {
        let renderer = try #require(LacquerRenderer(archiveDirectory: nil))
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
        let renderer = try #require(LacquerRenderer(archiveDirectory: nil))
        renderer.show(Self.swatch { x, y in (UInt8(x * 4), UInt8(y * 4), 60) })
        renderer.advance(by: 2, flowing: false)
        var means: [SIMD3<Double>] = []
        for quality in LacquerQuality.allCases {
            renderer.quality = quality
            let texture = try Self.target(renderer, .standard)
            #expect(renderer.render(into: texture))
            means.append(Self.meanRGB(texture, .standard))
        }
        #expect(means[0] != means[1])
    }

    @Test func `an uploaded cover replaces the previous one after the cross-fade`() throws {
        let renderer = try #require(LacquerRenderer(archiveDirectory: nil))
        renderer.show(Self.swatch { _, _ in (220, 40, 30) })
        renderer.advance(by: 2, flowing: false)
        let texture = try Self.target(renderer, .standard)
        #expect(renderer.render(into: texture))
        renderer.show(Self.swatch { _, _ in (30, 60, 220) })
        renderer.advance(by: 2, flowing: false)
        for _ in 0 ..< 4 {
            #expect(renderer.render(into: texture))
        }
        let mean = Self.meanRGB(texture, .standard)
        #expect(mean.z > mean.x * 2, "mean \(mean)")
    }

    @Test func `pipelines are written to an archive once and read back from it next time`() throws {
        let directory = Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try #require(LacquerRenderer(archiveDirectory: directory))
        #expect(first.pipelines.archiveStatus == .written)
        let archives = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(archives.count == 1)
        #expect(archives.first?.hasSuffix(".mtl4archive") == true)
        let second = try #require(LacquerRenderer(archiveDirectory: directory))
        #expect(second.pipelines.archiveStatus == .loaded)
    }
}

@Suite struct AccentTests {
    private func swatch(_ pixel: (UInt8, UInt8, UInt8)) -> Swatch {
        Swatch(pixels: Array(repeating: [pixel.0, pixel.1, pixel.2, 255], count: Swatch.side * Swatch.side).flatMap(\.self))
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
