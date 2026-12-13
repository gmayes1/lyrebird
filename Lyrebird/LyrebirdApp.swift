import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopen: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { reopen?() }
        return true
    }
}

struct ReopenHook: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    var delegate: AppDelegate

    func body(content: Content) -> some View {
        content.onAppear {
            delegate.reopen = { [openWindow] in openWindow(id: "main") }
        }
    }
}

@main
struct LyrebirdApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    @AppStorage("movingSleeve") private var movingSleeve = true
    @AppStorage("beatSync") private var beatSync = true

    init() {
        #if DEBUG
            NetworkConsole.start()
        #endif
    }

    var body: some Scene {
        Window("Lyrebird", id: "main") {
            RootView()
                .environment(model)
                .modifier(ReopenHook(delegate: delegate))
                .task { await model.launch() }
        }
        .defaultSize(width: 1240, height: 780)
        .defaultLaunchBehavior(.presented)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Library") {
                Button("Refresh Library") { Task { await model.loadLibrary(force: true) } }
                    .keyboardShortcut("r")
            }
            CommandMenu("Playback") {
                Button(model.player.isPlaying ? "Pause" : "Play") { model.player.toggle() }
                Button("Next") { model.player.next() }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Previous") { model.player.back() }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                Divider()
                Button("Shuffle") { model.player.toggleShuffle() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Repeat") { model.player.cycleRepeat() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Toggle("Moving Sleeve", isOn: $movingSleeve)
                Toggle("Move to the Beat", isOn: $beatSync)
                    .disabled(!movingSleeve)
            }
        }

        Settings {
            SetupView()
                .environment(model)
                .frame(width: 520)
                .padding(24)
        }
    }
}
