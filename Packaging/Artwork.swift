// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit

// Usage: swift Packaging/Artwork.swift <background.tiff> [preview.png]
// Finder draws the real icons and their localized names. The preview is illustrative.
struct Layout: Decodable {
    let width, height, iconSize, inset, centerY, labelSize: CGFloat
}

guard (2...3).contains(CommandLine.arguments.count) else { exit(2) }
let json = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Installer.json")
let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: json))
let size = NSSize(width: layout.width, height: layout.height)
let center = NSPoint(x: size.width / 2, y: size.height - layout.centerY)
let ink = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1)

func label(_ string: String, _ x: CGFloat, _ y: CGFloat, font: NSFont, color: NSColor) {
    let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
    text.draw(at: NSPoint(x: x - text.size().width / 2, y: y - text.size().height / 2))
}

func render(_ scale: Int, preview: Bool = false) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale,
                                  pixelsHigh: Int(size.height) * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    context.imageInterpolation = .high
    // Finder fills the rest of a resized image-backed window with white.
    NSColor.white.setFill()
    NSRect(origin: .zero, size: size).fill()
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: center.x - 33, y: center.y))
    arrow.line(to: NSPoint(x: center.x + 33, y: center.y))
    arrow.move(to: NSPoint(x: center.x + 20, y: center.y + 13))
    arrow.line(to: NSPoint(x: center.x + 33, y: center.y))
    arrow.line(to: NSPoint(x: center.x + 20, y: center.y - 13))
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 3
    ink.setStroke()
    arrow.stroke()
    label("Перетяни  ·  Drag", center.x, center.y - 34, font: .systemFont(ofSize: 13, weight: .medium),
          color: ink.withAlphaComponent(0.7))
    if preview {
        let app = NSImage(contentsOfFile: "AppIcon.icns") ?? NSImage()
        let folder = NSWorkspace.shared.icon(forFile: "/Applications")
        for (x, icon, name) in [(layout.inset, app, "Snegir"), (size.width - layout.inset, folder, "Applications")] {
            let half = layout.iconSize / 2
            icon.draw(in: NSRect(x: x - half, y: center.y - half, width: layout.iconSize, height: layout.iconSize))
            label(name, x, center.y - half - 16, font: .systemFont(ofSize: layout.labelSize), color: .black)
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = size
    return bitmap
}

let tiff = NSBitmapImageRep.representationOfImageReps(in: [render(1), render(2)], using: .tiff,
                                                     properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
try tiff.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
if CommandLine.arguments.count == 3 {
    let png = render(2, preview: true).representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
