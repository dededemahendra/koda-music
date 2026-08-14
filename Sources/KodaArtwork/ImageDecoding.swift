import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Pure decoding helpers. Nothing here touches cache state, so every function is safe to
// call from any thread — the cache only ever calls them from a detached task.

/// What one decode produced, and how much it cost. The cache turns this into counters
/// without needing a lock of its own.
struct DecodeOutcome {
    var image: CGImage?
    /// True when the bytes came from a previously written thumbnail rather than the original.
    var servedFromDiskThumbnail: Bool = false
    var nanoseconds: UInt64 = 0
}

/// Decode straight to the size we need. `CGImageSourceCreateThumbnailAtIndex` with
/// `kCGImageSourceThumbnailMaxPixelSize` never materialises the full bitmap: the metadata
/// probe measured a 2000x2000 cover at 7.4 ms full versus 1.8 ms at max=64, so this is
/// roughly a 4x saving per cover and a much larger one in peak memory.
func downsampledImage(at url: URL, maxPixel: Int) -> CGImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
        return nil
    }
    return downsampledImage(from: source, maxPixel: maxPixel)
}

func downsampledImage(from data: Data, maxPixel: Int) -> CGImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
        return nil
    }
    return downsampledImage(from: source, maxPixel: maxPixel)
}

private func downsampledImage(from source: CGImageSource, maxPixel: Int) -> CGImage? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        // Force the decode to happen here, on this background thread, rather than lazily
        // on the main thread the first time the image is drawn.
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixel)
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

/// Full-size decode. Only the now-playing view asks for this.
func fullImage(at url: URL) -> CGImage? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary),
          CGImageSourceGetCount(source) > 0 else { return nil }
    let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
    return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
}

/// Write a decoded thumbnail so the next launch reads it back instead of decoding the
/// original again. Failures are silent: a missing thumbnail only costs a redecode.
@discardableResult
func writePNG(_ image: CGImage, to url: URL) -> Bool {
    let type = UTType.png.identifier as CFString
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

// MARK: - Average colour

/// Average an image down to one colour for the now-playing background.
///
/// Sampled at 8x8 — a cover's dominant tone survives that, and the decode is trivial.
/// Near-black and near-white pixels are weighted down: a sleeve that is 80% black border
/// averages to black, which is useless as a tint, and a scanned white sleeve averages to
/// paper. Saturated pixels are weighted up for the same reason.
func dominantColour(at url: URL) -> (r: Double, g: Double, b: Double)? {
    guard let image = downsampledImage(at: url, maxPixel: 16) else { return nil }
    return dominantColour(of: image)
}

func dominantColour(of image: CGImage) -> (r: Double, g: Double, b: Double)? {
    let side = 8
    let bytesPerRow = side * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * side)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

    let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard let base = buffer.baseAddress,
              let context = CGContext(
                data: base, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return false }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return true
    }
    guard drawn else { return nil }

    var weighted = (r: 0.0, g: 0.0, b: 0.0, w: 0.0)
    var plain = (r: 0.0, g: 0.0, b: 0.0, n: 0.0)

    for index in stride(from: 0, to: pixels.count, by: 4) {
        let alpha = Double(pixels[index + 3]) / 255
        guard alpha > 0.01 else { continue }
        // Un-premultiply so a transparent sleeve edge does not drag the average to black.
        let r = min(1, Double(pixels[index]) / 255 / alpha)
        let g = min(1, Double(pixels[index + 1]) / 255 / alpha)
        let b = min(1, Double(pixels[index + 2]) / 255 / alpha)

        plain.r += r; plain.g += g; plain.b += b; plain.n += 1

        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let highest = max(r, max(g, b))
        let lowest = min(r, min(g, b))
        let saturation = highest > 0 ? (highest - lowest) / highest : 0

        // Taper to zero over the last 15% at each end rather than cutting hard, so a
        // dark-but-not-black sleeve still contributes.
        let lowEnd = min(1, max(0, (luma - 0.05) / 0.15))
        let highEnd = min(1, max(0, (0.95 - luma) / 0.15))
        let weight = lowEnd * highEnd * (0.25 + saturation)
        guard weight > 0 else { continue }

        weighted.r += r * weight
        weighted.g += g * weight
        weighted.b += b * weight
        weighted.w += weight
    }

    var colour: (r: Double, g: Double, b: Double)
    if weighted.w > 0.001 {
        colour = (weighted.r / weighted.w, weighted.g / weighted.w, weighted.b / weighted.w)
    } else if plain.n > 0 {
        // Monochrome extremes only: fall back to the flat mean so we return something.
        colour = (plain.r / plain.n, plain.g / plain.n, plain.b / plain.n)
    } else {
        return nil
    }

    return clampedForBackground(colour)
}

/// Keep the result inside a band that reads as a tint rather than as black or paper.
private func clampedForBackground(_ colour: (r: Double, g: Double, b: Double))
    -> (r: Double, g: Double, b: Double) {
    let luma = 0.2126 * colour.r + 0.7152 * colour.g + 0.0722 * colour.b
    let floorLuma = 0.10
    let ceilingLuma = 0.72

    if luma < floorLuma {
        guard luma > 0.001 else { return (floorLuma, floorLuma, floorLuma) }
        // Lift towards the floor, then top up with grey rather than clipping a channel,
        // which would swing the hue.
        let scale = floorLuma / luma
        var lifted = (r: colour.r * scale, g: colour.g * scale, b: colour.b * scale)
        let overflow = max(lifted.r, max(lifted.g, lifted.b)) - 1
        if overflow > 0 {
            let t = min(1, overflow)
            lifted = (min(1, lifted.r) * (1 - t) + floorLuma * t,
                      min(1, lifted.g) * (1 - t) + floorLuma * t,
                      min(1, lifted.b) * (1 - t) + floorLuma * t)
        }
        return lifted
    }

    if luma > ceilingLuma {
        let scale = ceilingLuma / luma
        return (colour.r * scale, colour.g * scale, colour.b * scale)
    }

    return colour
}
