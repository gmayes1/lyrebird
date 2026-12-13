import AppKit
import Foundation
import Observation

nonisolated struct Tokens: Codable, Sendable, Equatable {
    var access: String
    var refresh: String
    var expires: Date
    var scope: String?

    var isFresh: Bool { expires.timeIntervalSinceNow > 60 }
}

nonisolated struct TokenResponse: Decodable, Sendable {
    var accessToken: String
    var refreshToken: String?
    var expiresIn: Double
    var scope: String?

    func tokens(keeping previous: String?, scope previousScope: String? = nil, now: Date = .now) -> Tokens? {
        guard let refresh = refreshToken ?? previous else { return nil }
        return Tokens(
            access: accessToken, refresh: refresh, expires: now.addingTimeInterval(expiresIn),
            scope: scope ?? previousScope)
    }
}

@Observable
final class SpotifyAccount {
    enum Failure: LocalizedError {
        case noClientID
        case signedOut
        case denied(String)
        case stateMismatch
        case token(Int)

        var errorDescription: String? {
            switch self {
            case .noClientID: "Enter your Spotify app's client ID first: 32 letters and digits from the app's page."
            case .signedOut: "Sign in to your Spotify library first."
            case .denied(let reason): "Spotify refused the sign-in (\(reason))."
            case .stateMismatch: "The sign-in answer did not match the request."
            case .token(let status): "Spotify answered \(status) when asked for a token."
            }
        }
    }

    nonisolated static let tokenAccount = "web-api-tokens"
    nonisolated static let tokenEndpoint = URL(string: "https://accounts.spotify.com/api/token")!

    var clientID: String {
        didSet {
            let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != clientID {
                clientID = trimmed
            } else {
                UserDefaults.standard.set(clientID, forKey: "clientID")
            }
        }
    }

    private(set) var isSignedIn: Bool
    private(set) var isSigningIn = false
    private(set) var lastFailure: String?
    private(set) var grantedScopes: Set<String> = []

    var missingScopes: [String] {
        guard isSignedIn else { return [] }
        return Authorization.scopes.filter { !grantedScopes.contains($0) }
    }

    @ObservationIgnored private var tokens: Tokens?
    @ObservationIgnored private var refreshing: Task<Tokens, any Error>?
    @ObservationIgnored private var signingIn: Task<Void, Never>?

    init() {
        clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""
        if let stored = Keychain.read(Self.tokenAccount),
            let decoded = try? JSONDecoder().decode(Tokens.self, from: Data(stored.utf8))
        {
            tokens = decoded
            grantedScopes = Set((decoded.scope ?? "").split(separator: " ").map(String.init))
        }
        isSignedIn = tokens != nil
    }

    func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        lastFailure = nil
        let attempt = Task {
            do {
                try await authorize()
            } catch is CancellationError {
            } catch {
                lastFailure = error.localizedDescription
            }
        }
        signingIn = attempt
        await attempt.value
        signingIn = nil
        isSigningIn = false
    }

    func cancelSignIn() {
        signingIn?.cancel()
    }

    func signOut() {
        tokens = nil
        refreshing?.cancel()
        refreshing = nil
        Keychain.delete(Self.tokenAccount)
        grantedScopes = []
        isSignedIn = false
    }

    func token() async throws -> String {
        guard let tokens else { throw Failure.signedOut }
        if tokens.isFresh { return tokens.access }
        if let refreshing { return try await refreshing.value.access }
        let client = clientID
        let task = Task {
            try await Self.exchange(
                [
                    "grant_type": "refresh_token",
                    "refresh_token": tokens.refresh,
                    "client_id": client,
                ], keeping: tokens.refresh, scope: tokens.scope)
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            let renewed = try await task.value
            store(renewed)
            return renewed.access
        } catch Failure.token(let status) where status == 400 || status == 401 {
            signOut()
            throw Failure.signedOut
        }
    }

    private func authorize() async throws {
        let client = clientID
        guard Authorization.isClientID(client) else { throw Failure.noClientID }
        let pkce = PKCE()
        let state = UUID().uuidString
        let redirect = Authorization.registeredRedirect
        let url = Authorization.url(clientID: client, redirect: redirect, challenge: pkce.challenge, state: state)
        let callback = try await LoopbackRedirect.listen(port: Authorization.redirectPort) {
            Task { @MainActor in NSWorkspace.shared.open(url) }
        }
        if let error = callback.error { throw Failure.denied(error) }
        guard callback.state == state, let code = callback.code else {
            throw Failure.stateMismatch
        }
        let granted = try await Self.exchange(
            [
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": redirect,
                "client_id": client,
                "code_verifier": pkce.verifier,
            ], keeping: nil)
        store(granted)
    }

    private func store(_ tokens: Tokens) {
        self.tokens = tokens
        grantedScopes = Set((tokens.scope ?? "").split(separator: " ").map(String.init))
        if let data = try? JSONEncoder().encode(tokens) {
            Keychain.write(String(decoding: data, as: UTF8.self), account: Self.tokenAccount)
        }
        isSignedIn = true
    }

    @concurrent
    private static func exchange(
        _ fields: [String: String], keeping previous: String?, scope previousScope: String? = nil
    ) async throws -> Tokens {
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Authorization.form(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.token(status) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard
            let tokens = try decoder.decode(TokenResponse.self, from: data).tokens(
                keeping: previous, scope: previousScope)
        else {
            throw Failure.token(status)
        }
        return tokens
    }
}
