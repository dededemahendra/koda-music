import SwiftUI
import AppKit

/// Forces the dark palette regardless of the system setting, and paints the window
/// itself #0A0A0A so no lighter frame shows through during a live resize.
///
/// `preferredColorScheme` alone is not enough: it dresses the SwiftUI hierarchy but
/// leaves AppKit-owned surfaces (the window background, menus, the open panel) on the
/// system appearance, so the app flashes light chrome on a light Mac.
public struct KodaDarkAppearance: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        content
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
            .background(Theme.canvas)
            .background(AppearanceEnforcer())
    }
}

public extension View {
    /// Apply once, at the app's root scene.
    func kodaDarkAppearance() -> some View {
        modifier(KodaDarkAppearance())
    }
}

/// Sets `NSApp.appearance` and the host window's background colour. Idempotent, so
/// it is safe for SwiftUI to re-run it on every update.
private struct AppearanceEnforcer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        apply(from: view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        apply(from: view)
    }

    private func apply(from view: NSView) {
        if NSApp?.appearance?.name != .darkAqua {
            NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
        let canvas = NSColor(Theme.canvas)
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            if window.backgroundColor != canvas {
                window.backgroundColor = canvas
            }
            window.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
