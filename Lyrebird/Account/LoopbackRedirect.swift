import Foundation
import Network

nonisolated enum LoopbackRedirect {
    struct Callback: Sendable, Equatable {
        var code: String?
        var state: String?
        var error: String?
    }

    enum Failure: LocalizedError {
        case timedOut
        case portBusy(UInt16)

        var errorDescription: String? {
            switch self {
            case .timedOut: "Sign-in was not finished in the browser."
            case .portBusy(let port): "Port \(port) is in use, so Lyrebird could not listen for the sign-in answer."
            }
        }
    }

    static func parse(request: String) -> Callback? {
        guard let line = request.split(separator: "\r\n", maxSplits: 1).first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
            let components = URLComponents(string: "http://127.0.0.1\(parts[1])"),
            components.path == "/callback"
        else { return nil }
        let items = components.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        return Callback(code: value("code"), state: value("state"), error: value("error"))
    }

    static func response(for callback: Callback?) -> Data {
        let (status, message) =
            switch callback {
            case .none: ("404 Not Found", "Nothing here.")
            case .some(let callback) where callback.code != nil:
                ("200 OK", "Signed in. You can close this tab and return to Lyrebird.")
            case .some: ("200 OK", "Sign-in was cancelled. You can close this tab.")
            }
        let body =
            "<!doctype html><meta charset=utf-8><title>Lyrebird</title><body style=\"font:16px -apple-system;margin:3em\">\(message)</body>"
        let head =
            "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        return Data((head + body).utf8)
    }

    static func listen(port: UInt16, onReady: @escaping @Sendable () -> Void) async throws -> Callback {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener = try NetworkListener(using: .parameters(initialParameters: parameters) { TCP() })
        let (callbacks, continuation) = AsyncStream.makeStream(of: Callback.self)
        listener.onStateUpdate { _, state in
            switch state {
            case .ready: onReady()
            case .failed, .waiting: continuation.finish()
            default: break
            }
        }
        return try await withThrowingTaskGroup(of: Void.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                defer { continuation.finish() }
                try await listener.run { connection in
                    let request = try await connection.receive(atLeast: 1, atMost: 16384)
                    let callback = parse(request: String(decoding: request.content, as: UTF8.self))
                    try await connection.send(response(for: callback))
                    if let callback { continuation.yield(callback) }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(300))
                continuation.finish()
            }
            let started = ContinuousClock.now
            for await callback in callbacks {
                return callback
            }
            try Task.checkCancellation()
            throw ContinuousClock.now - started < .seconds(290) ? Failure.portBusy(port) : Failure.timedOut
        }
    }
}
