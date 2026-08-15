import AppKit
import SwiftUI

import KodaCore
import KodaUI

// NOTE: this target must contain no top-level statements anywhere, in any file, or
// @main stops working in a plain SPM executableTarget.

@main
struct KodaApp: App {
    @NSApplicationDelegateAdaptor(KodaLaunchDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var menu = MenuState()

    var body: some Scene {
        // The window id is what SwiftUI derives its frame-autosave name from
        // ("main-AppWindow-1"), and SwiftUI restores the frame itself. Setting
        // setFrameAutosaveName() by hand is overridden and does nothing.
        WindowGroup(id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 960, minHeight: 620)
                // Content has to reach under the hidden title bar or there is a
                // ~28pt dead strip along the top of the window.
                .ignoresSafeArea(.container, edges: .top)
                .preferredColorScheme(.dark)
                .background(WindowConfigurator(configure: KodaLaunchDelegate.configure))
                .task {
                    menu.follow(model)
                    PlaybackKeyMonitor.shared.install(model: model)
                    await model.bootstrap()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 840)
        .commands { KodaCommands(model: model, menu: menu) }

        // A Settings scene is what puts "Settings…" and ⌘, in the app menu. The same
        // model instance, so a change here reaches the engine at once.
        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}

// MARK: - Menus

struct KodaCommands: Commands {
    /// Held without `@ObservedObject` on purpose: the menu titles read `menu`, which
    /// publishes only when the transport changes. Observing the model itself would rebuild
    /// the main menu on every playhead tick.
    let model: AppModel
    @ObservedObject var menu: MenuState

    var body: some Commands {
        CommandGroup(replacing: .newItem) { }

        CommandGroup(after: .newItem) {
            Button("Add Music Folder…") {
                Task { await model.chooseFolder() }
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Rescan Library") {
                Task { await model.rescan() }
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!menu.hasLibrary)
        }

        CommandGroup(after: .textEditing) {
            Button("Find") {
                NotificationCenter.default.post(name: .kodaFocusSearch, object: nil)
            }
            .keyboardShortcut("f", modifiers: .command)
        }

        CommandMenu("Playback") {
            // The space bar itself is handled by PlaybackKeyMonitor, which swallows the
            // key before AppKit reaches the menu. The shortcut stays here so the menu
            // shows it.
            Button(menu.playbackState == .playing ? "Pause" : "Play") {
                model.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])

            Button("Next") { model.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)

            Button("Previous") { model.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)

            Divider()

            Toggle("Shuffle", isOn: Binding(get: { menu.shuffleEnabled },
                                            set: { _ in model.toggleShuffle() }))
                .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("Repeat: \(menu.repeatMode.menuLabel)") { model.cycleRepeat() }
                .keyboardShortcut("l", modifiers: .command)
        }
    }
}

private extension RepeatMode {
    var menuLabel: String {
        switch self {
        case .off: return "Off"
        case .all: return "All"
        case .one: return "One"
        }
    }
}
