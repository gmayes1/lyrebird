#if DEBUG
    import Foundation
    import Pulse
    import PulseProxy

    enum NetworkConsole {
        static let hosts: Set<String> = ["api.spotify.com", "accounts.spotify.com"]

        static func start() {
            var configuration = NetworkLogger.Configuration()
            configuration.label = "Spotify"
            configuration.includedHosts = hosts
            configuration.sensitiveHeaders = ["Authorization"]
            configuration.sensitiveQueryItems = ["code", "code_verifier", "refresh_token"]
            configuration.sensitiveDataFields = ["access_token", "refresh_token"]
            configuration.willHandleEvent = redactingTokenRequests
            NetworkLogger.shared = NetworkLogger(configuration: configuration)
            NetworkLogger.enableProxy()
        }

        nonisolated static func redactingTokenRequests(_ event: LoggerStore.Event) -> LoggerStore.Event? {
            guard case .networkTaskCompleted(var task) = event,
                task.originalRequest.url?.host() == "accounts.spotify.com"
            else { return event }
            task.requestBody = task.requestBody.map { _ in Data("<redacted>".utf8) }
            return .networkTaskCompleted(task)
        }
    }
#endif
