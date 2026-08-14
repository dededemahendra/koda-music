import AppKit

import KodaUI

/// Owns the bare space bar.
///
/// A menu item carrying `.keyboardShortcut(.space, modifiers: [])` is not enough on its
/// own. AppKit runs the main menu's key-equivalent pass *before* the responder chain, so
/// the menu item fires even while the user is typing in the search field: the space never
/// reaches the text and playback toggles instead. A local event monitor runs earlier
/// still, and is the only place the two cases can be told apart.
///
/// The menu item keeps its shortcut so the Playback menu still shows what the space bar
/// does; the monitor consumes every space before AppKit gets to look at the menu, so the
/// item's key equivalent is display only and can never double-fire.
@MainActor
final class PlaybackKeyMonitor {
    static let shared = PlaybackKeyMonitor()

    private var monitor: Any?
    private weak var model: AppModel?

    private init() { }

    /// Idempotent — the view that calls this is rebuilt whenever the scene is.
    func install(model: AppModel) {
        self.model = model
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let carried = Carried(event)
            let handled = MainActor.assumeIsolated {
                PlaybackKeyMonitor.shared.handle(carried.event)
            }
            return handled ? nil : event
        }
    }

    /// AppKit delivers local monitors on the main thread, so the hop below is a formality
    /// the compiler still wants proof of. NSEvent is not Sendable; this carries one across
    /// the annotation and nothing else.
    private struct Carried: @unchecked Sendable {
        let event: NSEvent
        init(_ event: NSEvent) { self.event = event }
    }

    /// True if the event was consumed and AppKit should hear no more about it.
    private func handle(_ event: NSEvent) -> Bool {
        // kVK_Space. Holding the bar down must not machine-gun the transport.
        guard event.keyCode == 49, !event.isARepeat else { return false }

        // ⌘Space and friends belong to the system and to other shortcuts.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return false }

        guard let window = event.window ?? NSApp.keyWindow, window.attachedSheet == nil else {
            return false
        }

        // Typing a space has to stay typing a space. Handing the event straight to the
        // window skips the menu's key-equivalent pass, which is the thing that would
        // otherwise eat it out from under the field editor.
        if isEditingText(in: window) {
            window.sendEvent(event)
            return true
        }

        model?.togglePlayPause()
        return true
    }

    /// True while a text field has the keyboard. SwiftUI's `TextField` puts the window's
    /// shared field editor — an editable `NSTextView` — on the responder chain, so that
    /// is what is actually first responder while the search box is being typed into.
    private func isEditingText(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        if let text = responder as? NSText { return text.isEditable }
        return responder is NSTextField
    }
}
