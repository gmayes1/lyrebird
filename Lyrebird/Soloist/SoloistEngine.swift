import AppKit
import Foundation
import Observation
import Synchronization
import os

@Observable
final class SoloistEngine {
    enum Phase: Equatable {
        case idle
        case needsKey
        case needsPlayer
        case installing
        case starting
        case pairing
        case ready
        case expired
        case failed(String)
    }

    static let deviceName = "Lyrebird"
    static let keyAccount = "soloist-key"

    private(set) var phase = Phase.idle
    private(set) var build: SoloistBuild?
    let player = PlayerModel()

    @ObservationIgnored private var process: Process?

    var playerPID: pid_t? {
        guard phase == .ready, let process, process.isRunning else { return nil }
        return process.processIdentifier
    }
    @ObservationIgnored private var socket: SoloistSocket?
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var complaints: Pipe?
    @ObservationIgnored private let log = Logger(subsystem: "com.maderastudios.lyrebird", category: "soloist")

    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "Lyrebird/Soloist")
    }

    private static var data: URL { root.appending(path: "data") }

    private static var cache: URL {
        URL.cachesDirectory.appending(path: "Lyrebird/Soloist")
    }

    var hasKey: Bool {
        Keychain.read(Self.keyAccount) != nil
    }

    init() {
        player.transport = { [weak self] command in self?.send(command) }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.process?.terminate() }
        }
    }

    func store(key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Keychain.write(trimmed, account: Self.keyAccount)
    }

    func start() async {
        guard process == nil, phase != .installing else { return }
        guard let key = Keychain.read(Self.keyAccount) else {
            phase = .needsKey
            return
        }
        guard let build = SoloistInstaller.current(in: Self.root) else {
            phase = .needsPlayer
            return
        }
        self.build = build
        guard build.isUsable(at: .now) else {
            phase = .expired
            return
        }
        let executable = SoloistInstaller.executable(of: build, in: Self.root)
        guard await SoloistInstaller.isSignedBySpotify(executable) else {
            SoloistInstaller.forget(in: Self.root)
            phase = .needsPlayer
            return
        }
        phase = .starting
        do {
            try await launch(executable, key: key)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func install() async {
        guard phase != .installing else { return }
        await stop()
        phase = .installing
        do {
            build = try await SoloistInstaller.install(into: Self.root)
            phase = .starting
            await start()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func stop() async {
        session?.cancel()
        session = nil
        socket?.close()
        socket = nil
        guard let process else { return }
        self.process = nil
        complaints?.fileHandleForReading.readabilityHandler = nil
        complaints = nil
        process.terminationHandler = nil
        process.terminate()
        for _ in 0..<20 where process.isRunning {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    func restart() async {
        await stop()
        await start()
    }

    private func launch(_ executable: URL, key: String) async throws {
        let files = FileManager.default
        try files.createDirectory(at: Self.data, withIntermediateDirectories: true)
        try files.createDirectory(at: Self.cache, withIntermediateDirectories: true)
        await stopLeftover(executable: executable)
        try? files.removeItem(at: Self.data.appending(path: "ws.port"))

        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "--device-name", Self.deviceName,
            "--api-key", key,
            "--data-dir", Self.data.path,
            "--cache-dir", Self.cache.path,
            "--cache-size", "1024",
            "--ws", "127.0.0.1:0",
        ]
        let complaints = Pipe()
        let tail = OutputTail()
        complaints.fileHandleForReading.readabilityHandler = { handle in
            tail.append(handle.availableData)
        }
        self.complaints = complaints
        process.standardOutput = FileHandle.nullDevice
        process.standardError = complaints
        process.terminationHandler = { [weak self] ended in
            let (pid, status) = (ended.processIdentifier, ended.terminationStatus)
            let reason = tail.lastLine
            Task { @MainActor in self?.ended(pid: pid, status: status, reason: reason) }
        }
        try process.run()
        self.process = process
        log.notice("Soloist started, pid \(process.processIdentifier)")

        session = Task { [weak self] in
            await self?.converse()
        }
    }

    private func ended(pid: Int32, status: Int32, reason: String) {
        guard process?.processIdentifier == pid else { return }
        log.notice("Soloist exited with status \(status): \(reason, privacy: .public)")
        process = nil
        complaints?.fileHandleForReading.readabilityHandler = nil
        complaints = nil
        session?.cancel()
        session = nil
        socket = nil
        player.reset()
        let detail = reason.isEmpty ? "exit \(status)" : reason
        phase = status == 10 ? .expired : .failed("The player stopped: \(detail)")
    }

    private func stopLeftover(executable: URL) async {
        let record = Self.data.appending(path: "soloist.pid")
        guard let text = try? String(contentsOf: record, encoding: .utf8),
            let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else { return }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return }
        let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard URL(filePath: path).lastPathComponent == executable.lastPathComponent,
            path.hasPrefix(Self.root.path)
        else { return }
        log.notice("Stopping leftover Soloist, pid \(pid)")
        kill(pid, SIGTERM)
        for _ in 0..<20 where kill(pid, 0) == 0 {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func converse() async {
        while !Task.isCancelled, process != nil {
            guard let port = await discoverPort() else {
                if process != nil { phase = .failed("The player did not open its control port.") }
                return
            }
            let socket = SoloistSocket(port: port)
            self.socket = socket
            do {
                for try await event in socket.events {
                    apply(event)
                }
            } catch {
                log.error("Soloist socket closed: \(error.localizedDescription)")
            }
            self.socket = nil
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func discoverPort() async -> Int? {
        let file = Self.data.appending(path: "ws.port")
        for _ in 0..<100 where process != nil && !Task.isCancelled {
            if let text = try? String(contentsOf: file, encoding: .utf8),
                let port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0
            {
                return port
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    private func apply(_ event: SoloistEvent) {
        if case .auth(let state) = event {
            phase = state.loggedIn ? .ready : .pairing
            if state.loggedIn {
                send(.state)
                send(.queue(limit: 40))
            }
        }
        player.apply(event)
    }

    private func send(_ command: SoloistCommand) {
        guard let socket else { return }
        Task {
            do {
                try await socket.send(command)
            } catch {
                log.error("Command \(command.command) failed: \(error.localizedDescription)")
            }
        }
    }
}

nonisolated final class OutputTail: Sendable {
    private let text = Mutex("")

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        text.withLock { stored in
            stored = String((stored + String(decoding: data, as: UTF8.self)).suffix(2000))
        }
    }

    var lastLine: String {
        text.withLock { stored in
            let line = stored.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return String(line.suffix(200))
        }
    }
}
