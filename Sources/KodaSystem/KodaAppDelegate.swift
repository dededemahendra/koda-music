import AppKit
import Foundation

import KodaCore

/// The application delegate the app target adopts, wired to the pieces of this module.
///
/// Use it directly with `@NSApplicationDelegateAdaptor(KodaAppDelegate.self)` and
/// configure it through `onLaunch`, or subclass it and override the hooks.
///
/// Deliberate choices, all measured:
/// - `applicationShouldTerminateAfterLastWindowClosed` returns false, so closing the
///   window leaves the player running in the menu bar instead of stopping mid-track.
/// - No `LSUIElement` in the Info.plist: a status item and a Dock icon coexist.
/// - The session is saved by a periodic autosave as well as on terminate, because
///   the terminate hook does not fire for SIGTERM or SIGKILL.
@MainActor
open class KodaAppDelegate: NSObject, NSApplicationDelegate {

    public let system = SystemIntegration()
    public let persistence = PlaybackPersistence()

    /// Called from `applicationDidFinishLaunching`, after the autosave has started.
    /// Wire the controller here: `system.activate(handler:)`, the menus, and the
    /// persistence providers.
    public var onLaunch: ((KodaAppDelegate) -> Void)?

    /// Called from `applicationWillTerminate`, after the final save.
    public var onTerminate: (() -> Void)?

    /// Seconds between autosaves. Set before launch.
    public var autosaveInterval: TimeInterval = 8

    /// Handle SIGTERM and SIGINT as a clean quit. Set before launch.
    public var handlesTerminationSignals = true

    public override init() {
        super.init()
    }

    // MARK: - Lifecycle

    open func applicationDidFinishLaunching(_ notification: Notification) {
        persistence.startAutosave(interval: autosaveInterval)
        if handlesTerminationSignals {
            persistence.installTerminationSignalHandlers()
        }
        onLaunch?(self)
    }

    open func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        system.dockMenu()
    }

    open func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Fires before applicationWillTerminate, so the position is safe even if
        // something later in the quit sequence goes wrong.
        persistence.save(reason: "applicationShouldTerminate")
        return .terminateNow
    }

    open func applicationWillTerminate(_ notification: Notification) {
        persistence.stopAutosave()
        persistence.flush(reason: "applicationWillTerminate")
        system.deactivate()
        onTerminate?()
    }

    /// Closing the window must not quit the player: it lives on in the menu bar.
    open func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Clicking the Dock icon with no visible window brings the main window back.
    open func applicationShouldHandleReopen(_ sender: NSApplication,
                                            hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where !window.isVisible {
                window.makeKeyAndOrderFront(nil)
                break
            }
        }
        return true
    }
}
