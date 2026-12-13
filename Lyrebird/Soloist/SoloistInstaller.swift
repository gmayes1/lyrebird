import Foundation
import Security

nonisolated struct SoloistBuild: Codable, Sendable, Equatable {
    var version: String
    var built: Date?

    static let lifetime: TimeInterval = 90 * 86400

    var expires: Date? {
        built?.addingTimeInterval(Self.lifetime)
    }

    func isUsable(at now: Date) -> Bool {
        guard let expires else { return true }
        return now < expires
    }

    static func parse(version text: String) -> SoloistBuild? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1, words[0].lowercased().contains("soloist") else { return nil }
        var built: Date?
        if let index = words.firstIndex(of: "build"), words.indices.contains(index + 1),
            let seconds = TimeInterval(words[index + 1]), seconds > 1_500_000_000
        {
            built = Date(timeIntervalSince1970: seconds)
        }
        return SoloistBuild(version: String(words[1]), built: built)
    }
}

nonisolated enum SoloistInstaller {
    static let archive = URL(string: "https://soloist-builds.spotifycdn.com/soloist_release_osx_arm64.tar.gz")!
    static let downloads = URL(
        string: "https://developer.spotify.com/documentation/soloist/reference/downloads-and-updates")!

    static let requirement = """
        anchor apple generic and identifier "com.spotify.soloist" \
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
        and certificate leaf[subject.OU] = "2FNC3A47ZF"
        """

    enum Failure: LocalizedError {
        case download(Int)
        case unpack
        case signature
        case version
        case expired

        var errorDescription: String? {
            switch self {
            case .download(let status): "Spotify's server answered \(status) for the Soloist download."
            case .unpack: "The Soloist archive could not be unpacked."
            case .signature: "The downloaded player is not signed by Spotify, so it was not kept."
            case .version: "The downloaded player did not report a version."
            case .expired: "The downloaded player has already expired."
            }
        }
    }

    static func executable(of build: SoloistBuild, in root: URL) -> URL {
        root.appending(path: "builds/\(build.version)/soloist")
    }

    static func current(in root: URL) -> SoloistBuild? {
        guard let data = try? Data(contentsOf: record(in: root)) else { return nil }
        return try? JSONDecoder().decode(SoloistBuild.self, from: data)
    }

    static func forget(in root: URL) {
        try? FileManager.default.removeItem(at: record(in: root))
    }

    private static func record(in root: URL) -> URL {
        root.appending(path: "build.json")
    }

    static func install(into root: URL) async throws -> SoloistBuild {
        let (download, response) = try await URLSession.shared.download(from: archive)
        defer { try? FileManager.default.removeItem(at: download) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, response.url?.host() == archive.host() else {
            throw Failure.download(status)
        }

        let files = FileManager.default
        let builds = root.appending(path: "builds")
        let stage = builds.appending(path: "staging-\(UUID().uuidString)")
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: stage) }

        let unpacked = try await run(URL(filePath: "/usr/bin/tar"), ["-xzf", download.path, "-C", stage.path])
        guard unpacked.status == 0 else { throw Failure.unpack }

        let executable = stage.appending(path: "soloist")
        let type = try? files.attributesOfItem(atPath: executable.path)[.type] as? FileAttributeType
        guard type == .typeRegular, await isSignedBySpotify(executable) else {
            throw Failure.signature
        }

        let printed = try await run(executable, ["--version"])
        guard printed.status == 0, let build = SoloistBuild.parse(version: printed.output) else {
            throw Failure.version
        }
        guard build.isUsable(at: .now) else { throw Failure.expired }

        let destination = builds.appending(path: build.version)
        try? files.removeItem(at: destination)
        try files.moveItem(at: stage, to: destination)
        for name in (try? files.contentsOfDirectory(atPath: builds.path)) ?? [] where name != build.version {
            try? files.removeItem(at: builds.appending(path: name))
        }
        try JSONEncoder().encode(build).write(to: record(in: root), options: .atomic)
        return build
    }

    @concurrent
    static func isSignedBySpotify(_ executable: URL) async -> Bool {
        var code: SecStaticCode?
        var required: SecRequirement?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(requirement as CFString, [], &required) == errSecSuccess, let required
        else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, required) == errSecSuccess
    }

    static func run(_ executable: URL, _ arguments: [String]) async throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { process in
                let output = String(decoding: reader.readDataToEndOfFile(), as: UTF8.self)
                continuation.resume(returning: (process.terminationStatus, output))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
