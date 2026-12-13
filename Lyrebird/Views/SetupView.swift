import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""

    var body: some View {
        @Bindable var account = model.account
        let engine = model.engine
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Lyrebird")
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                Text(
                    "A small native player for your Spotify account. Spotify's own headless player, Soloist, makes the sound; Lyrebird is the window."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            step(1, "Player key", done: engine.hasKey && engine.build != nil && engine.phase != .expired) {
                Text(
                    "Create a Soloist key with your Premium account, paste it here, then let Lyrebird download the player from Spotify (about 10 MB)."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Link(
                    "Open Spotify's Soloist key page",
                    destination: URL(string: "https://developer.spotify.com/dashboard/soloist")!)
                HStack {
                    SecureField(engine.hasKey ? "Key saved in your keychain" : "Soloist API key", text: $key)
                        .textFieldStyle(.roundedBorder)
                    Button(engine.phase == .installing ? "Downloading…" : installTitle) {
                        engine.store(key: key)
                        key = ""
                        Task { await engine.install() }
                    }
                    .disabled(engine.phase == .installing || (key.isEmpty && !engine.hasKey))
                }
                if let build = engine.build {
                    Text(buildLine(build))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if case .failed(let message) = engine.phase {
                    HStack {
                        Text(message).font(.callout).foregroundStyle(.red)
                        Button("Try Again") { Task { await engine.restart() } }
                    }
                }
            }

            step(2, "Pair once", done: engine.phase == .ready) {
                Text(
                    "With the player running, open Spotify on your phone (same network) or on this Mac, open its devices list and choose Lyrebird. It stays paired after that."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Text(pairingLine)
                    .font(.callout)
            }

            step(3, "Your library", done: account.isSignedIn) {
                Text(
                    "Create an app in Spotify's developer dashboard, choose Web API, and add this redirect URI. Then open the app's page there and paste its Client ID below."
                )
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(Authorization.registeredRedirect)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                    Link("Open the dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                }
                HStack {
                    TextField("Client ID", text: $account.clientID)
                        .textFieldStyle(.roundedBorder)
                        .disabled(account.isSignedIn)
                    if account.isSignedIn {
                        Button("Sign Out") { model.signOut() }
                    } else if account.isSigningIn {
                        Button("Cancel") { account.cancelSignIn() }
                    } else {
                        Button("Connect") {
                            Task {
                                await account.signIn()
                                if account.isSignedIn { await model.signedIn() }
                            }
                        }
                        .disabled(!Authorization.isClientID(account.clientID))
                    }
                }
                if account.isSigningIn {
                    Text("Waiting for you to approve in the browser.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if !account.clientID.isEmpty, !Authorization.isClientID(account.clientID), !account.isSignedIn {
                    Text(
                        "That isn't a client ID. It is 32 letters and digits, shown as Client ID on the app's page in the dashboard."
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let failure = account.lastFailure {
                    Text(failure).font(.callout).foregroundStyle(.red)
                }
            }
        }
    }

    private var installTitle: String {
        model.engine.build == nil ? "Save and Download" : "Download Again"
    }

    private var pairingLine: String {
        switch model.engine.phase {
        case .ready: "Paired."
        case .pairing: "Waiting for you to choose Lyrebird in a Spotify app."
        case .starting: "Starting the player…"
        case .idle: ""
        default: "The player is not running yet."
        }
    }

    private func buildLine(_ build: SoloistBuild) -> String {
        guard let expires = build.expires else { return "Soloist \(build.version)" }
        return "Soloist \(build.version), good until \(expires.formatted(date: .abbreviated, time: .omitted))"
    }

    private func step(_ number: Int, _ title: String, done: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            StepMark(number: number, done: done)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                content()
            }
        }
    }
}

struct StepMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    var number: Int
    var done: Bool
    @State private var completions = 0

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
            .font(.title2)
            .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: completions)
            .animation(Motion.enter, value: done)
            .onChange(of: done) { _, done in
                if done && !reduce { completions += 1 }
            }
    }
}
