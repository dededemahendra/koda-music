import AppKit
import SwiftUI

/// The only part of the window that drags it.
///
/// `isMovableByWindowBackground` is deliberately off (see KodaLaunchDelegate): with it on,
/// AppKit begins a window drag on mouseDown before any SwiftUI gesture has recognised, so
/// dragging the scrubber moved the window instead of seeking. Drag is opt-in instead, and
/// this is the opt-in.
///
/// `performDrag(with:)` rather than an override of `mouseDownCanMoveWindow`: it starts the
/// drag explicitly from an event this view already received, so it does not depend on how
/// SwiftUI lays its backing views out.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) { }

    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
        /// Empty chrome, so it must never take focus away from a control.
        override var acceptsFirstResponder: Bool { false }
    }
}
