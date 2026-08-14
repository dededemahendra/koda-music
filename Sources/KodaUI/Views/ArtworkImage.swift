import SwiftUI
import CoreGraphics
import AppKit
import KodaCore

/// Async artwork thumbnail.
///
/// Every grid cell, table row and transport bar uses this, so it has two jobs beyond
/// drawing: never decode on the main thread, and never decode twice for the same
/// key. The first is the cache's contract (`thumbnail(for:maxPixel:)` decodes off
/// main); the second is why the requested pixel size is quantised into buckets and
/// why `.task(id:)` keys on the bucket rather than the raw layout width — a window
/// resize of a few points must not invalidate every cached image.
struct ArtworkImage: View {
    let key: String?
    let side: CGFloat
    var corner: CGFloat = Theme.cornerSmall
    /// Ask the cache for the full-size image rather than a thumbnail. Only the
    /// now-playing view needs this.
    var wantsFull: Bool = false
    var symbol: String = "music.note"

    @EnvironmentObject private var model: AppModel
    @Environment(\.displayScale) private var displayScale

    @State private var image: CGImageRef?
    /// The key `image` actually belongs to, so a recycled cell never shows the
    /// previous album's cover while the new one loads.
    @State private var loadedKey: String?

    private struct LoadRequest: Equatable {
        let key: String?
        let bucket: Int
        let full: Bool
    }

    /// Requested pixel size, rounded up to the next 32px step with a 64px floor. The
    /// step keeps a few points of window resize from invalidating every cached image;
    /// rounding *up* means a thumbnail is never asked to stretch past its own pixels.
    private var bucket: Int {
        let raw = Double(side * max(displayScale, 1))
        return max(64, Int((raw / 32).rounded(.up)) * 32)
    }

    private var shown: CGImageRef? { loadedKey == key ? image : nil }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Theme.elevated)

            if let shown {
                Image(decorative: shown, scale: displayScale, orientation: .up)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: max(11, side * 0.24), weight: .light))
                    .foregroundStyle(Theme.textTertiary.opacity(0.5))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        )
        .animation(.easeOut(duration: 0.16), value: loadedKey)
        // Cancelled automatically when the cell leaves the lazy stack.
        .task(id: LoadRequest(key: key, bucket: bucket, full: wantsFull)) {
            await load()
        }
    }

    private func load() async {
        guard let key else {
            image = nil
            loadedKey = nil
            return
        }
        let loaded = wantsFull
            ? await model.artwork.full(for: key)
            : await model.artwork.thumbnail(for: key, maxPixel: bucket)
        guard !Task.isCancelled else { return }
        image = loaded
        loadedKey = key
    }
}

// MARK: - Average colour

/// Average colour of an image, computed by letting CoreGraphics downsample it to a
/// single pixel. Cheap enough to run on a 64px thumbnail off the main thread.
func kodaAverageColour(of image: CGImageRef) -> Color? {
    var pixel: [UInt8] = [0, 0, 0, 0]
    let info = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info
    ) else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))

    let alpha = Double(pixel[3]) / 255
    guard alpha > 0.01 else { return nil }
    // Undo the premultiplication so a cover with transparent edges is not darkened.
    let r = min(Double(pixel[0]) / 255 / alpha, 1)
    let g = min(Double(pixel[1]) / 255 / alpha, 1)
    let b = min(Double(pixel[2]) / 255 / alpha, 1)

    // Push the sample towards a usable ambient tint: keep the hue, guarantee enough
    // saturation to read as a colour, and cap brightness so it stays behind the art.
    let ns = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
    ns.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
    return Color(hue: Double(h),
                 saturation: Double(min(max(s, 0.28), 0.72)),
                 brightness: Double(min(max(v, 0.22), 0.44)))
}

public extension ArtworkCaching {
    /// Ambient tint for the now-playing background. Contract note: `ArtworkCaching`
    /// does not declare this, so it is derived here from the cached thumbnail.
    func averageColour(for key: String) async -> Color? {
        guard let image = await thumbnail(for: key, maxPixel: 64) else { return nil }
        return kodaAverageColour(of: image)
    }
}

/// Memoises average colours for the session. Recomputing on every now-playing open
/// would decode the same cover repeatedly for a value that never changes.
@MainActor
final class AmbientColourCache {
    static let shared = AmbientColourCache()
    private var colours: [String: Color] = [:]

    func cached(_ key: String) -> Color? { colours[key] }

    func colour(for key: String, from artwork: ArtworkCaching) async -> Color? {
        if let hit = colours[key] { return hit }
        guard let colour = await artwork.averageColour(for: key) else { return nil }
        colours[key] = colour
        return colour
    }
}

/// Soft, blurred wash of a cover's dominant colour. Used behind the now-playing
/// screen and at the top of an album page.
struct AmbientBackdrop: View {
    let key: String?
    var intensity: Double = 1

    @EnvironmentObject private var model: AppModel
    @State private var tint: Color?

    var body: some View {
        ZStack {
            Theme.canvas
            if let tint {
                LinearGradient(
                    colors: [tint.opacity(0.55 * intensity), tint.opacity(0.10 * intensity), .clear],
                    startPoint: .top, endPoint: .bottom
                )
                RadialGradient(
                    colors: [tint.opacity(0.45 * intensity), .clear],
                    center: .init(x: 0.18, y: 0.12), startRadius: 0, endRadius: 520
                )
            }
        }
        .blur(radius: 40)
        .animation(.easeInOut(duration: 0.5), value: tint)
        .task(id: key) {
            guard let key else { tint = nil; return }
            if let hit = AmbientColourCache.shared.cached(key) {
                tint = hit
                return
            }
            let colour = await AmbientColourCache.shared.colour(for: key, from: model.artwork)
            guard !Task.isCancelled else { return }
            tint = colour
        }
    }
}
