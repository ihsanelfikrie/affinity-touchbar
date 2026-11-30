import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let bounds = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let cardRect = bounds.insetBy(dx: inset, dy: inset)
    let corner = s * 0.22
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: corner, yRadius: corner)

    // Deep slate gradient background
    let bgGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.10, green: 0.11, blue: 0.18, alpha: 1.0),
        NSColor(srgbRed: 0.05, green: 0.05, blue: 0.09, alpha: 1.0)
    ])!
    bgGrad.draw(in: cardPath, angle: -90)

    NSColor.white.withAlphaComponent(0.14).setStroke()
    cardPath.lineWidth = max(1.0, s * 0.014)
    cardPath.stroke()

    // Upper geometric prism (creative studio motif)
    let tri = NSBezierPath()
    tri.move(to: NSPoint(x: s * 0.50, y: s * 0.78))
    tri.line(to: NSPoint(x: s * 0.72, y: s * 0.44))
    tri.line(to: NSPoint(x: s * 0.28, y: s * 0.44))
    tri.close()

    let prismGrad = NSGradient(colors: [
        NSColor(srgbRed: 0.22, green: 0.56, blue: 1.0, alpha: 1.0),
        NSColor(srgbRed: 0.54, green: 0.30, blue: 0.96, alpha: 1.0)
    ])!
    prismGrad.draw(in: tri, angle: -45)

    // Lower Touch Bar strip
    let barRect = NSRect(x: s * 0.18, y: s * 0.23, width: s * 0.64, height: s * 0.13)
    let barPath = NSBezierPath(roundedRect: barRect, xRadius: s * 0.045, yRadius: s * 0.045)
    NSColor(srgbRed: 0.14, green: 0.15, blue: 0.21, alpha: 1.0).setFill()
    barPath.fill()
    NSColor.white.withAlphaComponent(0.16).setStroke()
    barPath.lineWidth = max(0.8, s * 0.008)
    barPath.stroke()

    // Touch Bar mini colored pills inside strip
    let pillColors: [NSColor] = [
        NSColor(srgbRed: 0.15, green: 0.48, blue: 1.0, alpha: 1.0),
        NSColor(srgbRed: 0.52, green: 0.28, blue: 0.96, alpha: 1.0),
        NSColor(srgbRed: 0.90, green: 0.98, blue: 0.37, alpha: 1.0)
    ]
    let pillW = s * 0.15
    let pillH = s * 0.072
    let pillY = s * 0.259
    for (idx, color) in pillColors.enumerated() {
        let px = s * 0.215 + CGFloat(idx) * (pillW + s * 0.04)
        let p = NSBezierPath(roundedRect: NSRect(x: px, y: pillY, width: pillW, height: pillH), xRadius: s * 0.025, yRadius: s * 0.025)
        color.setFill()
        p.fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    if let data = renderIcon(size: px) {
        try data.write(to: iconsetURL.appendingPathComponent(name))
    }
}
