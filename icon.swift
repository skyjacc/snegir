// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
// Draws the app icon: a bullfinch on a snowy branch. Usage: swift icon.swift <iconset folder>
func rgb(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
func path(_ f: (NSBezierPath) -> Void) -> NSBezierPath { let p = NSBezierPath(); f(p); return p }
func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

func draw() { // 1024 canvas, y up
    let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    tile.addClip()
    NSGradient(starting: rgb(0xDEDCD8), ending: rgb(0x8C8A87))!.draw(in: tile, angle: -90)
    rgb(0xFFFFFF).withAlphaComponent(0.85).setFill()
    for (x, y, r) in [(200, 800, 15), (330, 690, 9), (250, 560, 12), (800, 830, 13), (860, 640, 10), (690, 760, 8), (180, 400, 9), (850, 440, 14), (520, 860, 10)] as [(Double, Double, Double)] {
        NSBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
    // Tail and back
    rgb(0x1B1B1B).setFill()
    path { $0.move(to: P(690, 400)); $0.line(to: P(850, 205)); $0.line(to: P(760, 190)); $0.line(to: P(600, 330)); $0.close() }.fill()
    rgb(0x6E6D6B).setFill()
    path { $0.move(to: P(400, 700)); $0.line(to: P(470, 760)); $0.curve(to: P(775, 330), controlPoint1: P(700, 740), controlPoint2: P(800, 520)); $0.curve(to: P(480, 290), controlPoint1: P(700, 270), controlPoint2: P(560, 270)); $0.close() }.fill()
    // Breast
    let breast = path { $0.move(to: P(430, 700)); $0.curve(to: P(290, 430), controlPoint1: P(320, 600), controlPoint2: P(280, 520)); $0.curve(to: P(500, 255), controlPoint1: P(300, 320), controlPoint2: P(390, 255)); $0.curve(to: P(640, 440), controlPoint1: P(600, 255), controlPoint2: P(655, 340)); $0.curve(to: P(520, 660), controlPoint1: P(630, 540), controlPoint2: P(590, 620)); $0.line(to: P(520, 710)); $0.close() }
    NSGradient(starting: rgb(0xFAF4F1), ending: rgb(0xDCC9C3))!.draw(in: breast, angle: -70)
    // Wing
    rgb(0x1B1B1B).setFill()
    path { $0.move(to: P(590, 600)); $0.curve(to: P(765, 300), controlPoint1: P(700, 570), controlPoint2: P(760, 430)); $0.curve(to: P(585, 440), controlPoint1: P(680, 310), controlPoint2: P(600, 370)); $0.close() }.fill()
    rgb(0xF4F7FA).setFill()
    path { $0.move(to: P(588, 505)); $0.curve(to: P(728, 470), controlPoint1: P(640, 515), controlPoint2: P(690, 500)); $0.line(to: P(742, 432)); $0.curve(to: P(584, 462), controlPoint1: P(690, 465), controlPoint2: P(640, 475)); $0.close() }.fill()
    // Cap and beak
    rgb(0x1B1B1B).setFill()
    path { $0.move(to: P(335, 610)); $0.curve(to: P(455, 800), controlPoint1: P(300, 720), controlPoint2: P(360, 800)); $0.curve(to: P(590, 660), controlPoint1: P(540, 800), controlPoint2: P(600, 740)); $0.curve(to: P(430, 640), controlPoint1: P(540, 690), controlPoint2: P(480, 690)); $0.curve(to: P(335, 610), controlPoint1: P(410, 610), controlPoint2: P(370, 590)); $0.close() }.fill()
    rgb(0x3B3A39).setFill()
    path { $0.move(to: P(345, 700)); $0.curve(to: P(268, 640), controlPoint1: P(300, 695), controlPoint2: P(272, 670)); $0.curve(to: P(352, 625), controlPoint1: P(300, 622), controlPoint2: P(330, 618)); $0.close() }.fill()
    rgb(0xFFFFFF).setFill()
    NSBezierPath(ovalIn: CGRect(x: 408, y: 700, width: 30, height: 30)).fill()
    // Branch with snow
    let branch = path { $0.move(to: P(60, 215)); $0.curve(to: P(970, 265), controlPoint1: P(360, 285), controlPoint2: P(650, 185)) }
    branch.lineWidth = 40; rgb(0x3F3D3B).setStroke(); branch.stroke()
    let snow = path { $0.move(to: P(60, 240)); $0.curve(to: P(400, 258), controlPoint1: P(180, 268), controlPoint2: P(290, 268)); $0.move(to: P(640, 246)); $0.curve(to: P(970, 290), controlPoint1: P(760, 240), controlPoint2: P(870, 262)) }
    snow.lineWidth = 30; snow.lineCapStyle = .round; rgb(0xFFFFFF).setStroke(); snow.stroke()
    let feet = path { $0.move(to: P(470, 275)); $0.line(to: P(462, 236)); $0.move(to: P(545, 272)); $0.line(to: P(548, 232)) }
    feet.lineWidth = 16; feet.lineCapStyle = .round; rgb(0x3B3A39).setStroke(); feet.stroke()
}

let out = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
    }
}
