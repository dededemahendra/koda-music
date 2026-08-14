import SwiftUI

/// Seek control, drawn from primitives.
///
/// The stock `Slider` always renders an AppKit knob and track and cannot be made to
/// look like this. Behaviour: click anywhere to jump, drag to scrub, and the knob
/// appears only under the pointer so the resting state is a clean hairline.
///
/// `onScrub` fires continuously so the caller can move its own time labels without
/// asking the audio engine to seek on every pixel; `onCommit` fires once, on release.
struct Scrubber: View {
    /// 0...1.
    let fraction: Double
    var height: CGFloat = 3
    var knob: CGFloat = 11
    var enabled: Bool = true
    var onScrub: (Double) -> Void = { _ in }
    var onCommit: (Double) -> Void = { _ in }

    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let pct = min(max(fraction, 0), 1)
            let lit = (hovering || dragging) && enabled

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: height)
                Capsule()
                    .fill(lit ? Theme.accent : Color.white.opacity(enabled ? 0.85 : 0.35))
                    .frame(width: width * pct, height: height)
                Circle()
                    .fill(.white)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .offset(x: width * pct - knob / 2)
                    .opacity(lit ? 1 : 0)
            }
            .frame(height: max(knob, height))
            // The hit area is taller than the track so it is easy to grab.
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        dragging = true
                        onScrub(Scrubber.fraction(atX: value.location.x, width: width))
                    }
                    .onEnded { value in
                        guard enabled else { return }
                        dragging = false
                        onCommit(Scrubber.fraction(atX: value.location.x, width: width))
                    }
            )
            .onHover { hovering = $0 }
            .animation(Theme.hoverFade, value: hovering)
            .animation(Theme.hoverFade, value: dragging)
        }
        .frame(height: max(knob, height))
    }

    /// Hit maths, kept separate so it can be checked without a window.
    static func fraction(atX x: CGFloat, width: CGFloat) -> Double {
        Double(min(max(x / max(width, 1), 0), 1))
    }
}
