#!/usr/bin/env swift
// Draws the DualPane app icon (two file panes on a blue tile) into the asset catalog.
// Usage: scripts/make-icon.swift   (from the repository root)
import AppKit

let output = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
        green: CGFloat(hex >> 8 & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func fill(_ rect: NSRect, radius: CGFloat, _ paint: NSColor) {
    paint.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}

/// All coordinates are on a 1024-point canvas with the origin at the bottom left.
func drawIcon() {
    // Apple's macOS icon grid: an 824-point tile centred on the canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x0A4FB8), ending: color(0x4BA3FF))?.draw(in: tile, angle: 90)

    let window = NSRect(x: 186, y: 236, width: 652, height: 552)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x000000, 0.3)
    shadow.shadowBlurRadius = 36
    shadow.shadowOffset = NSSize(width: 0, height: -16)
    shadow.set()
    fill(window, radius: 44, color(0xF5F7FA))
    NSGraphicsContext.restoreGraphicsState()

    for (index, dot) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        color(dot).setFill()
        NSBezierPath(ovalIn: NSRect(x: 222 + CGFloat(index) * 52, y: 724, width: 32, height: 32)).fill()
    }

    for (pane, x) in [CGFloat(214), CGFloat(524)].enumerated() {
        fill(NSRect(x: x, y: 264, width: 286, height: 432), radius: 24, color(0xFFFFFF))
        for row in 0 ..< 5 {
            let y = 620 - CGFloat(row) * 76
            let selected = pane == 0 && row == 1
            if selected {
                fill(NSRect(x: x + 14, y: y - 14, width: 258, height: 66), radius: 16, color(0x1673E6))
            }
            fill(NSRect(x: x + 32, y: y, width: 46, height: 38), radius: 9, color(selected ? 0xFFFFFF : 0x5AA9F7))
            let length: CGFloat = [150, 118, 164, 96, 134][(row + pane * 2) % 5]
            fill(
                NSRect(x: x + 98, y: y + 9, width: length, height: 20),
                radius: 10,
                color(selected ? 0xFFFFFF : 0xB8C2CF)
            )
        }
    }
}

func png(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)@\(scale)x.png"
        try png(pixels: points * scale).write(to: output.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}

let info: [String: Any] = ["author": "xcode", "version": 1]
let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: options)
    .write(to: output.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info], options: options)
    .write(to: output.deletingLastPathComponent().appendingPathComponent("Contents.json"))
print("Wrote \(images.count) images to \(output.path)")
