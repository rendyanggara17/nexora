import AppKit
import Foundation

// Renders Nexora's app icon in every size required by macOS.
//
// Usage:
//   swift Scripts/render-app-icon.swift <output-directory>
//
// The design uses the app's accent blue with a node-and-link "N", matching the
// "Connect your digital world" positioning. Everything is drawn as vectors at
// each target size, so 16 px and 32 px stay crisp.

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: render-app-icon.swift <output-directory>\n".utf8))
    exit(2)
}

let outputDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

/// One entry per file in an .iconset / AppIcon.appiconset.
let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(pixels: Int) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    bitmap.size = NSSize(width: pixels, height: pixels)

    guard let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics

    let context = graphics.cgContext
    let design: CGFloat = 1024
    let scale = CGFloat(pixels) / design
    context.scaleBy(x: scale, y: scale)

    // Apple's macOS icon grid: an 824 pt rounded square centred on a 1024 pt
    // canvas, leaving room for the shadow and small-size clarity.
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let iconPath = roundedRect(iconRect, radius: 186)

    // Soft drop shadow, cast by a temporary fill. The gradient is drawn after
    // the shadow so the shadow does not tint the artwork.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 42,
        color: color(0.04, 0.08, 0.22, 0.38)
    )
    context.addPath(iconPath)
    context.setFillColor(color(0.10, 0.18, 0.55))
    context.fillPath()
    context.restoreGState()

    // Main gradient: accent blue at the top-left into deep indigo.
    let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            color(0.42, 0.65, 1.00),
            color(0.29, 0.56, 0.96),
            color(0.16, 0.24, 0.72)
        ] as CFArray,
        locations: [0.0, 0.46, 1.0]
    )!

    context.saveGState()
    context.addPath(iconPath)
    context.clip()
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: 190, y: 890),
        end: CGPoint(x: 860, y: 150),
        options: []
    )

    // Top-left sheen.
    let sheen = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            color(1, 1, 1, 0.22),
            color(1, 1, 1, 0.00)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    context.drawRadialGradient(
        sheen,
        startCenter: CGPoint(x: 300, y: 840),
        startRadius: 0,
        endCenter: CGPoint(x: 300, y: 840),
        endRadius: 620,
        options: []
    )

    // Faint orbit, a nod to connected devices.
    context.setStrokeColor(color(1, 1, 1, 0.10))
    context.setLineWidth(3)
    context.strokeEllipse(in: CGRect(x: 512 - 356, y: 512 - 356, width: 712, height: 712))

    context.restoreGState()

    // Inner rim keeps the tile defined on light backgrounds.
    context.saveGState()
    context.addPath(roundedRect(iconRect.insetBy(dx: 3, dy: 3), radius: 183))
    context.setStrokeColor(color(1, 1, 1, 0.22))
    context.setLineWidth(3)
    context.strokePath()
    context.restoreGState()

    // The "N" is drawn as a network path: four nodes joined by three strokes.
    // Draw the caps as circles so the glyph reads at 16 px as well.
    let stroke: CGFloat = 82
    let leftX: CGFloat = 366
    let rightX: CGFloat = 658
    let topY: CGFloat = 686
    let bottomY: CGFloat = 338

    let glyph = CGMutablePath()
    glyph.move(to: CGPoint(x: leftX, y: bottomY))
    glyph.addLine(to: CGPoint(x: leftX, y: topY))
    glyph.addLine(to: CGPoint(x: rightX, y: bottomY))
    glyph.addLine(to: CGPoint(x: rightX, y: topY))

    context.saveGState()
    context.setLineCap(.round)
    context.setLineJoin(.round)

    // Glow.
    context.addPath(glyph)
    context.setStrokeColor(color(1, 1, 1, 0.12))
    context.setLineWidth(stroke + 52)
    context.strokePath()

    // Main stroke.
    context.addPath(glyph)
    context.setStrokeColor(color(1, 1, 1, 0.98))
    context.setLineWidth(stroke)
    context.strokePath()

    // Nodes.
    let nodeRadius: CGFloat = 53
    let nodes = [
        CGPoint(x: leftX, y: topY),
        CGPoint(x: leftX, y: bottomY),
        CGPoint(x: rightX, y: topY),
        CGPoint(x: rightX, y: bottomY)
    ]
    context.setFillColor(color(1, 1, 1, 0.98))
    for node in nodes {
        context.fillEllipse(in: CGRect(
            x: node.x - nodeRadius,
            y: node.y - nodeRadius,
            width: nodeRadius * 2,
            height: nodeRadius * 2
        ))
    }

    // A small blue centre in each node gives the glyph a "port" read.
    let coreRadius: CGFloat = 17
    context.setFillColor(color(0.22, 0.38, 0.86, 0.95))
    for node in nodes {
        context.fillEllipse(in: CGRect(
            x: node.x - coreRadius,
            y: node.y - coreRadius,
            width: coreRadius * 2,
            height: coreRadius * 2
        ))
    }
    context.restoreGState()

    return bitmap.representation(using: .png, properties: [:])
}

for variant in variants {
    guard let data = drawIcon(pixels: variant.pixels) else {
        FileHandle.standardError.write(Data("failed to render \(variant.name)\n".utf8))
        exit(1)
    }
    try data.write(to: outputDirectory.appendingPathComponent(variant.name))
}

print("Rendered \(variants.count) icon sizes into \(outputDirectory.path)")
