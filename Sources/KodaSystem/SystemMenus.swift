import AppKit
import Foundation

import KodaCore

/// One row of a Dock or status bar menu: what it says and what it sends.
struct MenuEntry {
    var label: String
    var command: RemoteCommand
}

/// Carries the command on the menu item itself, so one action selector serves
/// every row and `.seek(_:)` survives the round trip (a tag could not hold it).
private final class CommandBox: NSObject {
    let command: RemoteCommand
    init(_ command: RemoteCommand) { self.command = command }
}

extension SystemIntegration: NSMenuDelegate {

    // MARK: - Dock menu

    /// Install the rows offered when the user right-clicks the Dock icon.
    /// The app delegate must forward `applicationDockMenu(_:)` to `dockMenu()`.
    public func installDockMenu(items: [(String, RemoteCommand)]) {
        let entries = items.map { MenuEntry(label: $0.0, command: $0.1) }
        onMain { [self] in dockEntries = entries }
    }

    /// Built fresh on every request so the play/pause row reads current state.
    /// Returns nil until `installDockMenu(items:)` has been called.
    @MainActor
    public func dockMenu() -> NSMenu? {
        guard let dockEntries else { return nil }
        return makeMenu(entries: dockEntries, includesQuit: false)
    }

    // MARK: - Status item

    /// Show the current track in the menu bar. This does not require `LSUIElement`:
    /// a status item and a Dock icon coexist happily, which is what we want.
    ///
    /// - Parameters:
    ///   - items: menu rows. Pass nil for the standard play/pause, next, previous set,
    ///     whose play/pause row follows the current state.
    ///   - includesQuitItem: append a separator and Quit.
    ///   - maxTitleCharacters: the button title is truncated to this length so the
    ///     menu bar does not shuffle every time the track changes.
    public func installStatusItem(items: [(String, RemoteCommand)]? = nil,
                                  includesQuitItem: Bool = true,
                                  maxTitleCharacters: Int = 28) {
        let entries = items.map { $0.map { MenuEntry(label: $0.0, command: $0.1) } }
        onMain { [self] in
            statusEntries = entries
            statusIncludesQuit = includesQuitItem
            statusTitleLimit = max(6, maxTitleCharacters)

            if statusItem == nil {
                // A status item must be held strongly or it disappears immediately.
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.delegate = self
                item.menu = menu
                statusItem = item
            }
            refreshStatusItemTitle()
        }
    }

    /// The menu bar item once installed, so the app can customise the button.
    @MainActor
    public var menuBarItem: NSStatusItem? { statusItem }

    /// Take the item out of the menu bar. Safe to call when none is installed.
    @MainActor
    public func removeStatusItem() {
        guard let statusItem else { return }
        statusItem.menu?.delegate = nil
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    /// Redraw the button from `lastInfo`. Called for you on every `update(_:)`.
    @MainActor
    func refreshStatusItemTitle() {
        guard let button = statusItem?.button else { return }

        guard let info = lastInfo else {
            let symbol = NSImage(systemSymbolName: "music.note",
                                 accessibilityDescription: "Koda Music")
            button.image = symbol
            // Never leave the button with neither image nor title: it would be a
            // zero-width item the user cannot click.
            button.attributedTitle = NSAttributedString(string: symbol == nil ? "Koda" : "")
            button.toolTip = "Koda Music"
            return
        }

        button.image = nil
        let symbol = info.isPlaying ? "\u{25B6}" : "\u{2016}"  // ▶ / ‖
        let name = [info.title, info.artist]
            .filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        let text = "\(symbol) \(kodaTruncated(name.isEmpty ? "Koda Music" : name, to: statusTitleLimit))"

        // Monospaced digits stop the item resizing as numbers in a title change.
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        button.attributedTitle = NSAttributedString(string: text, attributes: [.font: font])
        button.toolTip = name.isEmpty ? "Koda Music" : name
    }

    // MARK: - NSMenuDelegate

    /// The status item's menu is rebuilt each time it opens so its labels and the
    /// track header match what is playing right now.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            guard menu === statusItem?.menu else { return }
            menu.removeAllItems()
            for item in menuItems(entries: statusEntries ?? defaultEntries(),
                                  includesQuit: statusIncludesQuit) {
                menu.addItem(item)
            }
        }
    }

    // MARK: - Building

    @MainActor
    private func makeMenu(entries: [MenuEntry], includesQuit: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in menuItems(entries: entries, includesQuit: includesQuit) {
            menu.addItem(item)
        }
        return menu
    }

    @MainActor
    private func menuItems(entries: [MenuEntry], includesQuit: Bool) -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        let heading = NSMenuItem(title: headerTitle(), action: nil, keyEquivalent: "")
        heading.isEnabled = false
        items.append(heading)
        if let subtitle = headerSubtitle() {
            let row = NSMenuItem(title: subtitle, action: nil, keyEquivalent: "")
            row.isEnabled = false
            items.append(row)
        }
        items.append(.separator())

        for entry in entries.isEmpty ? defaultEntries() : entries {
            let item = NSMenuItem(title: entry.label,
                                  action: #selector(menuItemFired(_:)),
                                  keyEquivalent: "")
            // The Dock does not use the responder chain, so the target is explicit.
            item.target = self
            item.representedObject = CommandBox(entry.command)
            item.isEnabled = true
            items.append(item)
        }

        if includesQuit {
            items.append(.separator())
            let quit = NSMenuItem(title: "Quit Koda Music",
                                  action: #selector(NSApplication.terminate(_:)),
                                  keyEquivalent: "q")
            quit.target = NSApp
            quit.isEnabled = true
            items.append(quit)
        }
        return items
    }

    /// Play/pause follows the current state; the other two are fixed.
    @MainActor
    private func defaultEntries() -> [MenuEntry] {
        let playing = lastInfo?.isPlaying ?? false
        return [
            MenuEntry(label: playing ? "Pause" : "Play", command: .togglePlayPause),
            MenuEntry(label: "Next Track", command: .next),
            MenuEntry(label: "Previous Track", command: .previous),
        ]
    }

    @MainActor
    private func headerTitle() -> String {
        guard let info = lastInfo, !info.title.isEmpty else { return "Nothing playing" }
        return kodaTruncated(info.title, to: 44)
    }

    @MainActor
    private func headerSubtitle() -> String? {
        guard let info = lastInfo else { return nil }
        let parts = [info.artist, info.album].filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return kodaTruncated(parts.joined(separator: " \u{00B7} "), to: 44)
    }

    @objc
    private func menuItemFired(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? CommandBox else { return }
        dispatch(box.command)
    }
}

/// Collapse runs of whitespace and clip to `limit` characters with an ellipsis.
func kodaTruncated(_ text: String, to limit: Int) -> String {
    let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard limit > 1, collapsed.count > limit else { return collapsed }
    let head = collapsed.prefix(limit - 1)
    return head.trimmingCharacters(in: .whitespaces) + "\u{2026}"
}
