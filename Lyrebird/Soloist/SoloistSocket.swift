import Foundation

nonisolated struct SoloistSocket: Sendable {
    private let task: URLSessionWebSocketTask

    init(port: Int) {
        task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)")!)
        task.maximumMessageSize = 4 * 1024 * 1024
        task.resume()
    }

    func send(_ command: SoloistCommand) async throws {
        try await task.send(.string(command.encoded()))
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
    }

    var events: AsyncThrowingStream<SoloistEvent, any Error> {
        AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    while !Task.isCancelled {
                        let data: Data =
                            switch try await task.receive() {
                            case .string(let text): Data(text.utf8)
                            case .data(let data): data
                            @unknown default: Data()
                            }
                        if let event = try? SoloistEvent.decode(data) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
        }
    }
}
