#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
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
    let cornerRadius = cardRect.width * 0.22

    // Background macOS squircle gradient (deep slate blue -> indigo)
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)
    let bgGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.11, green: 0.18, blue: 0.34, alpha: 1.0),
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.18, alpha: 1.0)
    ])!
    bgGradient.draw(in: bgPath, angle: -55)

    // Subtle top border highlight
    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(1, s * 0.012)
    bgPath.stroke()

    // Outer optical disc body
    let center = NSPoint(x: s * 0.5, y: s * 0.5)
    let outerRadius = s * 0.33
    let discRect = NSRect(
        x: center.x - outerRadius,
        y: center.y - outerRadius,
        width: outerRadius * 2,
        height: outerRadius * 2
    )
    let discPath = NSBezierPath(ovalIn: discRect)
    let discGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.90, green: 0.94, blue: 1.00, alpha: 1.0),
        NSColor(calibratedRed: 0.68, green: 0.78, blue: 0.95, alpha: 1.0),
        NSColor(calibratedRed: 0.85, green: 0.88, blue: 0.96, alpha: 1.0)
    ])!
    discGradient.draw(in: discPath, angle: 35)

    // Iridescent optical reflection wedges
    let cyanWedge = NSBezierPath()
    cyanWedge.move(to: center)
    cyanWedge.appendArc(withCenter: center, radius: outerRadius * 0.96, startAngle: 20, endAngle: 68)
    cyanWedge.close()
    NSColor(calibratedRed: 0.25, green: 0.82, blue: 0.98, alpha: 0.38).setFill()
    cyanWedge.fill()

    let violetWedge = NSBezierPath()
    violetWedge.move(to: center)
    violetWedge.appendArc(withCenter: center, radius: outerRadius * 0.96, startAngle: 200, endAngle: 248)
    violetWedge.close()
    NSColor(calibratedRed: 0.58, green: 0.42, blue: 0.98, alpha: 0.35).setFill()
    violetWedge.fill()

    // Multi-session ring grooves
    for factor in [0.78, 0.58] as [CGFloat] {
        let r = outerRadius * factor
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.48, alpha: 0.24).setStroke()
        ring.lineWidth = max(1, s * 0.008)
        ring.stroke()
    }

    // Inner hub ring
    let hubRadius = outerRadius * 0.36
    let hubRect = NSRect(x: center.x - hubRadius, y: center.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
    NSColor(calibratedRed: 0.22, green: 0.34, blue: 0.58, alpha: 0.35).setFill()
    NSBezierPath(ovalIn: hubRect).fill()

    // Center spindle hole
    let holeRadius = outerRadius * 0.17
    let holeRect = NSRect(x: center.x - holeRadius, y: center.y - holeRadius, width: holeRadius * 2, height: holeRadius * 2)
    NSColor(calibratedRed: 0.08, green: 0.12, blue: 0.23, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: holeRect).fill()
    NSColor.white.withAlphaComponent(0.45).setStroke()
    let holePath = NSBezierPath(ovalIn: holeRect)
    holePath.lineWidth = max(1, s * 0.01)
    holePath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(String, Int)] = [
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

for (filename, px) in entries {
    let data = renderIcon(size: px)
    try data.write(to: iconsetURL.appendingPathComponent(filename))
}
