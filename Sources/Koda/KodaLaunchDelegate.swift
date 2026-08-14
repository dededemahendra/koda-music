import AppKit

/// Everything AppKit needs told at launch. Every method that touches AppKit is
/// @MainActor, which the whole class carries.
@MainActor
final class KodaLaunchDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Koda is a dark app regardless of the system setting.
        NSApp.appearance = NSAppearance(named: .darkAqua)

        // Unnecessary once bundled — a bundled app already launches .regular — but it
        // is the difference between a usable and an unusable `swift run` dev loop: an
        // unbundled binary gets activationPolicy .prohibited, so its window renders
        // but can never become key and never takes keyboard input.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Closing the window leaves the app running so playback and the media keys keep
    /// working. Quit is ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                return false
            }
        }
        return true
    }

    /// Applied to the main window as soon as SwiftUI has one. Idempotent: it is called
    /// again on every view update.
    static func configure(_ window: NSWindow) {
        window.minSize = NSSize(width: 960, height: 620)
        window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.043, blue: 0.055, alpha: 1)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // OFF on purpose. With it on, AppKit starts a window drag on mouseDown over any
        // non-opaque view, before SwiftUI's DragGesture can recognise: a 200pt drag on the
        // scrubber moved the window 200pt and never seeked. Drag is opt-in through
        // KodaUI's WindowDragArea, which covers only the empty title strip.
        window.isMovableByWindowBackground = false
        window.tabbingMode = .disallowed
        if window.title != "Koda Music" { window.title = "Koda Music" }
    }
}
