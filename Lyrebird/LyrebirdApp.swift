import SwiftUI

@main
struct LyrebirdApp: App {
    @State private var model = AppModel()
    @AppStorage("movingSleeve") private var movingSleeve = true

    var body: some Scene {
        Window("Lyrebird", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 480)
                .task { await model.launch() }
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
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
