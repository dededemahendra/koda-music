// Draws Koda's app icon. Run: swift tools/make-icon.swift Resources/AppIcon-1024.png
//
// Code rather than a design file because there are no design tools on this machine and
// the app has no artwork pipeline. The mark is a level meter: five bars, the app's own
// accent on the app's own canvas.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let side = 1024
let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "Resources/AppIcon-1024.png")

guard let context = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("could not make a bitmap context") }

context.setAllowsAntialiasing(true)
context.interpolationQuality = .high

// macOS icons sit inside their canvas rather than filling it.
let inset: CGFloat = 92
let body = CGRect(x: inset, y: inset,
                  width: CGFloat(side) - inset * 2, height: CGFloat(side) - inset * 2)
let squircle = CGPath(roundedRect: body, cornerWidth: 196, cornerHeight: 196,
                      transform: nil)

// #0A0A0A, the same canvas as the window, over a hair of lift at the top so the shape
// reads on a dark Dock as well as a light one.
context.saveGState()
context.addPath(squircle)
context.clip()
let ground = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    colors: [CGColor(srgbRed: 0.086, green: 0.086, blue: 0.094, alpha: 1),
             CGColor(srgbRed: 0.020, green: 0.020, blue: 0.024, alpha: 1)] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(ground,
                           start: CGPoint(x: 0, y: body.maxY),
                           end: CGPoint(x: 0, y: body.minY),
                           options: [])
context.restoreGState()

context.addPath(squircle)
context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09))
context.setLineWidth(3)
context.strokePath()

// Five bars, accent #59DEFA. Heights chosen to read as a meter rather than a chart:
// a rise, a peak, a fall.
let accent = CGColor(srgbRed: 0.35, green: 0.87, blue: 0.98, alpha: 1)
let heights: [CGFloat] = [0.34, 0.62, 1.00, 0.72, 0.44]
let barWidth: CGFloat = 62
let gap: CGFloat = 42
let tallest: CGFloat = 430
let totalWidth = barWidth * CGFloat(heights.count) + gap * CGFloat(heights.count - 1)
var x = body.midX - totalWidth / 2

context.setFillColor(accent)
for fraction in heights {
    let height = tallest * fraction
    let rect = CGRect(x: x, y: body.midY - height / 2, width: barWidth, height: height)
    context.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2,
                           cornerHeight: barWidth / 2, transform: nil))
    context.fillPath()
    x += barWidth + gap
}

guard let image = context.makeImage() else { fatalError("could not render") }
try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
guard let destination = CGImageDestinationCreateWithURL(
    output as CFURL, UTType.png.identifier as CFString, 1, nil
) else { fatalError("could not open \(output.path)") }
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("could not write PNG") }
print("wrote \(output.path)")
