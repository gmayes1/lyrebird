import CryptoKit
import Foundation

nonisolated struct PKCE: Sendable, Equatable {
    var verifier: String

    init() {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        verifier = Self.base64URL(Data(bytes))
    }

    init(verifier: String) {
        self.verifier = verifier
    }

    var challenge: String {
        Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
    }
}

nonisolated enum Authorization {
    static let scopes = [
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-library-read",
        "user-library-modify",
        "playlist-modify-public",
        "playlist-modify-private",
        "user-follow-read",
        "user-follow-modify",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
    ]

    static func isClientID(_ text: String) -> Bool {
        text.count == 32 && text.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    static let redirectPort: UInt16 = 43917
    static let registeredRedirect = "http://127.0.0.1:\(redirectPort)/callback"

    static func url(clientID: String, redirect: String, challenge: String, state: String) -> URL {
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
        ]
        return components.url!
    }

    static func form(_ fields: [String: String]) -> Data {
        var components = URLComponents()
        components.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        let encoded = (components.percentEncodedQuery ?? "").replacing("+", with: "%2B")
        return Data(encoded.utf8)
    }
}
