// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

#if DEBUG
import AppKit
import SwiftUI

/// Draws the video and the pictures for the README out of the app's own views, with invented music, clips and notifications.
///   swift build && SNEGIR_HOME=$(mktemp -d) .build/debug/Snegir --promo <folder> [first second] [last second] [frames per second]
/// Tools/promo.sh joins the frames.
@MainActor enum Promo {
    static let size = CGSize(width: 1920, height: 1080)
    static let length = 26.25

    static func run(_ a: [String]) {
        let folder = URL(fileURLWithPath: a.first ?? "promo")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        prepare()
        if a.count < 2 { pictures(folder); return }
        let from = Double(a[1]) ?? 0, to = a.count > 2 ? Double(a[2]) ?? length : length, fps = a.count > 3 ? Double(a[3]) ?? 30 : 30
        for i in Int((from * fps).rounded())..<Int((min(to, length) * fps).rounded()) {
            autoreleasepool {
                if let c = image(PromoFrame(t: Double(i) / fps).frame(width: size.width, height: size.height), 1) {
                    save(c, folder.appendingPathComponent(String(format: "f%05d.jpg", i)), .jpeg)
                }
            }
        }
    }

    // MARK: Sample content

    static let note = Notice(id: "promo", app: "Mum", title: "Mum", body: "Are you coming tomorrow? We start around seven. Bring something sweet and don't forget your charger.", date: Calendar.current.date(bySettingHour: 19, minute: 24, second: 0, of: Date())!, reply: true, read: "Mark as read")
    static let answer = "Yes! I'll bring a cake."
    static let pad = PadState()
    static let bar = LevelView()
    static var text: CGImage?, card: CGImage?, blank: CGImage?, written: CGImage?, both: CGImage?, home: CGImage?, shelf: CGImage?, air: CGImage?, file: CGImage?, found: CGImage?, clips: [CGImage] = [], bird: CGImage?
    static var textSize = CGSize.zero, cardSize = CGSize.zero

    static func prepare() {
        Language.use("en")
        Store.shared.s.glass = false
        let n = NotchState.shared
        n.hasNotch = true
        n.still = true
        n.size = CGSize(width: 185, height: 32)
        NowPlaying.shared.track = Track(app: nil, title: "First Snow", artist: "The Winter Birds", duration: 215, elapsed: 80, stamp: Date().timeIntervalSince1970, playing: true)
        NowPlaying.shared.art = image(Cover().frame(width: 320, height: 320), 1).map { NSImage(cgImage: $0, size: CGSize(width: 320, height: 320)) }
        Notices.shared.add(note, seconds: 3600)

        let area = NotchController.area
        textSize = n.drop ?? n.size
        text = image(NotchView(), 4)
        n.open = true
        n.peek = true
        cardSize = n.openSize
        card = image(NotchView(), 4)
        Answer.shared.ready = true
        Answer.shared.words = " "
        blank = window(NotchView(), area, 2)
        Answer.shared.words = answer
        written = window(NotchView(), area, 2)
        Answer.shared.reset()
        n.peek = false
        let agenda = Agenda.shared, day = Calendar.current.startOfDay(for: Date())
        agenda.allowed = true
        agenda.meetings = [Meeting(id: "1", title: "Call with the team", start: Date().addingTimeInterval(24.5 * 60), end: Date().addingTimeInterval(54.5 * 60), color: .systemOrange),
                           Meeting(id: "2", title: "Feed the birds", start: day.addingTimeInterval(33 * 3600), end: day.addingTimeInterval(34 * 3600), color: .systemTeal)]
        // A film in the browser and a song at the same time, then the film is paused
        let song = NowPlaying.shared.track!, art = image(Night().frame(width: 320, height: 320), 1).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        var film = Track(app: nil, title: "How birds spend the winter", artist: "Forest Channel", duration: 900, elapsed: 520, stamp: Date().timeIntervalSince1970, playing: true, id: 2, main: true)
        NowPlaying.shared.feed(Data("{\"able\":true}\n".utf8))
        NowPlaying.shared.set([song, film])
        NowPlaying.shared.feed(Data("{\"id\":2,\"title\":\"\(film.title!)\",\"art\":\"\(art?.base64EncodedString() ?? "")\"}\n".utf8))
        both = window(NotchView(), area, 2)
        film.playing = false
        NowPlaying.shared.set([song, film])
        home = window(NotchView(), area, 2)
        n.tab = .shelf
        n.dropping = true
        shelf = image(NotchView(), 3)
        n.overAirDrop = true
        air = image(NotchView(), 3)
        n.dropping = false; n.overAirDrop = false; n.tab = .home
        file = image(Photo().frame(width: 180, height: 220), 2)

        let store = ClipStore.shared
        let days = (1...40).map { "Day \($0). " + ["Fresh snow, the feeder is empty by noon.", "Two bullfinches on the rowan tree.", "Clear and cold, long walk to the lake.", "Thaw. Clean the feeder, buy seeds."][$0 % 4] }
        for c in [Clip(kind: .text, text: "Buy rowan berries for the birds", app: "Notes"),
                  Clip(kind: .color, text: "#F1EFEC", app: "Preview"),
                  Clip(kind: .code, text: "func hello() {\n    print(\"Snow!\")\n}", app: "Xcode"),
                  Clip(kind: .text, text: "Winter diary\n\n" + days.joined(separator: "\n"), app: "Notes"),
                  Clip(kind: .link, text: "https://example.com/winter?id=4", app: "Safari"),
                  Clip(kind: .text, text: "The meeting moved to Thursday, 10:30", app: "Mail")] { store.add(c) }
        for i in 0..<3 {
            let st = ClipPanelState()
            if let c = window(ClipPanelView(state: st, choose: {}), CGSize(width: 760, height: 480), ready: { st.index = i }) { clips.append(c) }
        }
        // A picture among the copies, found by a word that is written in it
        let name = "ticket.png"
        if let c = image(Ticket().frame(width: 620, height: 400), 2) { save(c, Store.folder.appendingPathComponent("clips/" + name), .png) }
        store.add(Clip(kind: .image, image: name, size: "1240 × 800", words: "Night train to Lapland\nPlatform 4, 21:35\nSeat 12A, window", app: "Preview"))
        let search = ClipPanelState()
        search.query = "platform"
        found = window(ClipPanelView(state: search, choose: {}), CGSize(width: 760, height: 480))
        pad.levels = [.volume: 0.3, .brightness: 0.8]
        bar.dress()
        bird = NSImage(contentsOfFile: "AppIcon.icns").flatMap { i in
            var r = CGRect(x: 0, y: 0, width: 1024, height: 1024)
            return i.cgImage(forProposedRect: &r, context: nil, hints: nil)
        }
    }

    // MARK: Pictures for the README

    static func pictures(_ folder: URL) {
        func put<V: View>(_ name: String, _ w: CGFloat, _ h: CGFloat, @ViewBuilder _ v: () -> V) {
            let framed = v().frame(width: w, height: h).background(Desk()).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let c = image(framed, 2) { save(c, folder.appendingPathComponent(name + ".png"), .png) }
        }
        let area = NotchController.area
        put("notch", 720, 300) { still(both, area).frame(maxHeight: .infinity, alignment: .top) }
        put("notice", 514, 300) { still(written, area).frame(maxHeight: .infinity, alignment: .top) }
        pad.trail = circle(1); pad.finger = pad.trail.last; pad.levels = [.volume: 0.45, .brightness: 0.8]
        put("pad", 514, 350) { PadPicture(pad: pad).frame(width: 440, height: 275) }
        put("clips", 720, 350) { still(clips.first, CGSize(width: 760, height: 480)).scaleEffect(0.68).frame(width: 517, height: 326) }
    }

    // MARK: Drawing

    static func still(_ c: CGImage?, _ s: CGSize) -> some View {
        Group { if let c { Image(decorative: c, scale: 1).resizable().interpolation(.high) } }.frame(width: s.width, height: s.height)
    }

    static func image<V: View>(_ v: V, _ scale: CGFloat) -> CGImage? {
        let r = ImageRenderer(content: v)
        r.scale = scale
        return r.cgImage
    }

    /// For views with a text field or a scroll view, which only draw inside a window. `scale` is on top of the screen's own.
    static func window<V: View>(_ v: V, _ points: CGSize, _ scale: CGFloat = 1, ready: () -> Void = {}) -> CGImage? {
        let size = CGSize(width: points.width * scale, height: points.height * scale)
        let host = NSHostingView(rootView: v.frame(width: points.width, height: points.height).scaleEffect(scale, anchor: .topLeading).frame(width: size.width, height: size.height, alignment: .topLeading))
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.contentView = host
        w.orderFrontRegardless()
        defer { w.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        w.makeFirstResponder(nil) // a field that has just got the focus shows its words selected
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        ready() // the search field starts the list anew when it gets the focus
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.cgImage
    }

    static func level(_ v: Float) -> CGImage? {
        bar.set(.volume, v)
        let s = LevelView.size, k = 5.0
        guard let layer = bar.layer, let c = CGContext(data: nil, width: Int(s.width * k), height: Int(s.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: k, y: k)
        layer.render(in: c)
        return c.makeImage()
    }

    /// A circle drawn by hand, `k` of the way round. The y axis points up.
    static func circle(_ k: Double) -> [CGPoint] {
        let n = Int(64 * k)
        guard n > 1 else { return [] }
        return (0...n).map { i in
            let a = Double(i) / 64 * 2 * .pi * 1.02 + .pi / 2, r = 1 + 0.035 * sin(a * 2 + 0.6)
            return CGPoint(x: 0.5 + cos(a) * 0.145 * r, y: 0.44 + sin(a) * 0.145 * 1.6 * r)
        }
    }

    static func save(_ c: CGImage, _ u: URL, _ type: NSBitmapImageRep.FileType) {
        try? NSBitmapImageRep(cgImage: c).representation(using: type, properties: [.compressionFactor: 0.96])?.write(to: u)
    }
}

// MARK: - Timing

/// 0 before `a`, 1 after `b`, quick at first and soft at the end.
private func out(_ t: Double, _ a: Double, _ b: Double) -> Double { let k = min(1, max(0, (t - a) / (b - a))); return 1 - pow(1 - k, 4) }
/// Soft at both ends.
private func ease(_ t: Double, _ a: Double, _ b: Double) -> Double { let k = min(1, max(0, (t - a) / (b - a))); return k * k * (3 - 2 * k) }
/// Slow at first, then away.
private func into(_ t: Double, _ a: Double, _ b: Double) -> Double { let k = min(1, max(0, (t - a) / (b - a))); return k * k * k }
/// Goes a little too far and comes back.
private func spring(_ t: Double, _ a: Double, _ time: Double = 0.55) -> Double {
    guard t > a else { return 0 }
    let x = (t - a) / time
    return 1 - exp(-6.5 * x) * cos(7.5 * x)
}
/// When `ease` gets to `k`, from 0 to 1.
private func rise(_ k: Double) -> Double { 0.5 - sin(asin(1 - 2 * k) / 3) }
private func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }

// MARK: - Pieces

private let pearl = Look.pearl

/// A pale winter desktop.
private struct Desk: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.90), Color(white: 0.74), Color(white: 0.60)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.white.opacity(0.9), .clear], center: UnitPoint(x: 0.25, y: 0.1), startRadius: 0, endRadius: 900)
        }
    }
}

/// The cover of a record nobody has made.
private struct Cover: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.86), Color(white: 0.42)], startPoint: .top, endPoint: .bottom)
            Circle().fill(.white.opacity(0.9)).frame(width: 110).offset(x: 46, y: -62)
            Hill(lift: 0.62).fill(Color(white: 0.24))
            Hill(lift: 0.78).fill(Color(white: 0.95))
            Snow(t: 3, count: 26, strength: 0.9)
        }.clipped()
    }
    private struct Hill: SwiftUI.Shape {
        var lift: CGFloat
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: 0, y: r.height * (lift + 0.1)))
                p.addQuadCurve(to: CGPoint(x: r.width, y: r.height * lift), control: CGPoint(x: r.width * 0.55, y: r.height * (lift - 0.3)))
                p.addLine(to: CGPoint(x: r.width, y: r.height)); p.addLine(to: CGPoint(x: 0, y: r.height)); p.closeSubpath()
            }
        }
    }
}

/// A still from a film nobody has made.
private struct Night: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.10), Color(white: 0.34)], startPoint: .top, endPoint: .bottom)
            Snow(t: 1, count: 40, strength: 0.9)
            Path { p in p.move(to: CGPoint(x: 0, y: 236)); p.addQuadCurve(to: CGPoint(x: 320, y: 206), control: CGPoint(x: 170, y: 250)) }.stroke(Color(white: 0.92), lineWidth: 9)
            ForEach(0..<3, id: \.self) { i in Image(systemName: "bird.fill").font(.system(size: 62)).foregroundStyle(Color(white: 0.95 - 0.12 * Double(i))).position(x: 72 + 88 * Double(i), y: 200 - 3 * Double(i)) }
        }.clipped()
    }
}

/// The mouse.
private struct Pointer: View {
    var body: some View {
        let shape = Path { p in
            p.addLines([CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 17), CGPoint(x: 4, y: 13.4), CGPoint(x: 6.8, y: 19.8), CGPoint(x: 9.4, y: 18.7), CGPoint(x: 6.7, y: 12.4), CGPoint(x: 12, y: 12)])
            p.closeSubpath()
        }
        shape.stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round)).overlay(shape.fill(.black)).compositingGroup().shadow(color: .black.opacity(0.4), radius: 2, y: 1)
    }
}

/// A copied picture with words in it.
private struct Ticket: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("Night train to Lapland").font(.system(size: 46, weight: .bold))
            Rectangle().fill(.black.opacity(0.15)).frame(height: 3)
            Text("Platform 4, 21:35").font(.system(size: 40, weight: .semibold))
            Text("Seat 12A, window").font(.system(size: 34)).foregroundStyle(.black.opacity(0.6))
        }
        .padding(44).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(Look.ink).background(Color(white: 0.96))
    }
}

/// A file on its way to somebody.
private struct Photo: View {
    var body: some View {
        VStack(spacing: 12) {
            Cover().frame(width: 320, height: 320).scaleEffect(0.5).frame(width: 160, height: 160).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white, lineWidth: 5))
            Text("winter.jpg").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 32).background(Capsule().fill(Look.ink))
        }
    }
}

private struct Snow: View {
    var t: Double
    var count = 90
    var strength = 0.5
    var body: some View {
        Canvas { c, s in
            for i in 0..<count {
                func rnd(_ k: Double) -> Double { let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453; return v - v.rounded(.down) }
                let near = rnd(1), r = s.height * mix(0.0012, 0.0058, near * near)
                let y = (rnd(2) + t * mix(0.035, 0.11, near)).truncatingRemainder(dividingBy: 1.1) - 0.05
                let x = rnd(3) + sin(t * mix(0.3, 0.8, rnd(4)) + rnd(5) * 6) * 0.012
                c.fill(Path(ellipseIn: CGRect(x: x * s.width - r, y: y * s.height - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(strength * mix(0.35, 1, rnd(6)))))
            }
        }
    }
}

/// Words that rise one after the other out of a blur, and leave together.
private struct Words: View {
    var text: String
    var t: Double
    var from: Double
    var to = 1000.0
    var size = 120.0
    var color = pearl
    var step = 0.09
    var body: some View {
        let away = into(t, to - 0.22, to)
        HStack(spacing: size * 0.24) {
            ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { i, w in
                let k = out(t, from + Double(i) * step, from + Double(i) * step + 0.5)
                Text(w).offset(y: size * 0.55 * (1 - k)).blur(radius: 18 * (1 - k)).opacity(min(1, k * 1.4))
            }
        }
        .font(.system(size: size, weight: .semibold)).fontWidth(.expanded).tracking(-size * 0.02)
        .foregroundStyle(color)
        .fixedSize()
        .blur(radius: 26 * away).opacity(1 - away).scaleEffect(1 + 0.12 * away)
    }
}

private struct PadPicture: View {
    @ObservedObject var pad: PadState
    var body: some View {
        PadView(state: pad, glass: false, layers: false).overlay {
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                if pad.trail.count > 1, pad.zone == nil {
                    Path { p in p.addLines(pad.trail.map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }) }
                        .stroke(pearl, style: StrokeStyle(lineWidth: h * 0.024, lineCap: .round, lineJoin: .round))
                }
                if let f = pad.finger { Circle().fill(.white).frame(width: h * 0.08, height: h * 0.08).compositingGroup().shadow(color: .black.opacity(0.55), radius: h * 0.02).position(x: f.x * w, y: (1 - f.y) * h) }
            }
        }
    }
}

private struct Pane: View {
    var dark = false
    var body: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(dark ? Color(white: 0.11) : Color(white: 0.97))
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 10) { ForEach(0..<3, id: \.self) { _ in Circle().fill(dark ? Color(white: 0.32) : Color(white: 0.78)).frame(width: 15, height: 15) } }.padding(.bottom, 8)
                    ForEach([0.62, 0.82, 0.74, 0.4], id: \.self) { k in
                        GeometryReader { g in Capsule().fill(dark ? Color(white: 0.22) : Color(white: 0.86)).frame(width: g.size.width * k, height: 14) }.frame(height: 14)
                    }
                }.padding(26)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .compositingGroup().shadow(color: .black.opacity(0.32), radius: 34, y: 18)
    }
}

private struct Key: View {
    var press: Double
    var body: some View {
        RoundedRectangle(cornerRadius: 46, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: mix(0.2, 0.92, press)), Color(white: mix(0.12, 0.8, press))], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 46, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 2))
            .overlay(Text("⌘").font(.system(size: 130, weight: .medium)).foregroundStyle(press > 0.5 ? Look.ink : pearl))
            .frame(width: 260, height: 260)
            .scaleEffect(1 - 0.07 * press)
            .shadow(color: .white.opacity(0.35 * press), radius: 90)
    }
}

// MARK: - The film

private struct PromoFrame: View {
    var t: Double
    /// Beginnings of the scenes.
    private let notch = 3.0, pad = 11.55, windows = 15.35, clips = 17.65, end = 23.05

    var body: some View {
        ZStack {
            Color(white: 0.035)
            RadialGradient(colors: [.white.opacity(0.13), .clear], center: UnitPoint(x: 0.5 + 0.18 * sin(t * 0.5), y: 0.35 + 0.1 * cos(t * 0.4)), startRadius: 0, endRadius: 1050)
            if t < notch { opening }
            if t >= notch - 0.1, t < pad { notchScene }
            if t >= pad, t < windows { padScene }
            if t >= windows, t < clips { windowScene }
            if t >= clips, t < end { clipScene }
            if t >= end { ending }
        }
        .environment(\.colorScheme, .dark)
        .clipped()
    }

    /// Every scene comes towards the camera, and the camera flies through it.
    private func pass<V: View>(_ v: V, _ a: Double, _ b: Double) -> some View {
        let come = out(t, a, a + 0.55), go = into(t, b - 0.26, b)
        return v.scaleEffect(mix(0.86, 1, come) * mix(1, 1.5, go)).blur(radius: 30 * (1 - come) + 34 * go).opacity(min(1, come * 1.6) * (1 - go))
    }

    private var opening: some View {
        let cut = out(t, 1.75, 2.05)
        return ZStack {
            Words(text: "Four apps.", t: t, from: 0.05, to: 0.95, size: 190)
            Words(text: "Four subscriptions.", t: t, from: 0.95, to: 2.3, size: 148)
                .overlay { Capsule().fill(pearl).frame(height: 14).scaleEffect(x: cut, anchor: .leading).padding(.horizontal, -30).opacity(1 - into(t, 2.08, 2.3)) }
            Words(text: "Or one bird.", t: t, from: 2.25, to: notch + 0.02, size: 190)
        }
    }

    private var notchScene: some View {
        // The text comes down, the card opens, the answer goes out, the notch closes and opens once more for the players.
        let look = notch + 1.9, click = notch + 2.55, type = notch + 2.75, send = notch + 3.8, open = notch + 4.3, pause = notch + 5.3
        let text = spring(t, notch + 0.35, 0.6), card = spring(t, look, 0.6), shut = out(t, send + 0.12, send + 0.45), home = spring(t, open, 0.6)
        let zoom = mix(mix(5.4, 3.3, ease(t, notch, notch + 0.75)), 2.75, ease(t, open - 0.2, open + 0.3))
        let base = NotchState.shared.size, area = NotchController.area
        let ts = Promo.textSize, cs = Promo.cardSize, hs = NotchView.openSize
        func grow(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat { mix(mix(mix(mix(a, b, text), c, card), a, shut), d, home) }
        let w = grow(base.width, ts.width, cs.width, hs.width), h = grow(base.height, ts.height, cs.height, hs.height)
        let wide = min(1, max(0, grow(0, 0.7, 1, 1)))
        // The file comes from below, passes the shelf and lands on AirDrop.
        let drop = notch + 6.4, way = ease(t, drop - 0.5, drop + 0.85), sent = out(t, drop + 0.95, drop + 1.6)
        let goal = CGPoint(x: Promo.size.width / 2 + (hs.width / 2 - 18 - NotchState.airDropWidth / 2) * zoom, y: 118 * zoom)
        let spot = CGPoint(x: mix(620, goal.x, way), y: mix(1250, goal.y, way) - 90 * sin(way * .pi))
        // The mouse, in points from the middle of the notch's upper edge.
        let field = CGPoint(x: -90, y: cs.height - 34), arrow = CGPoint(x: 176, y: cs.height - 34), stop = CGPoint(x: 33, y: 96), off = CGPoint(x: 250, y: 330)
        func move(_ a: CGPoint, _ b: CGPoint, _ from: Double, _ to: Double) -> CGPoint { let k = ease(t, from, to); return CGPoint(x: mix(a.x, b.x, k), y: mix(a.y, b.y, k)) }
        let mouse = t < look + 0.2 ? move(off, CGPoint(x: 60, y: 40), look - 0.55, look) : t < type + 0.5 ? move(CGPoint(x: 60, y: 40), field, look + 0.2, click - 0.08)
            : t < send + 0.2 ? move(field, arrow, type + 0.5, send - 0.08) : t < pause + 0.3 ? move(arrow, stop, open + 0.1, pause - 0.1) : move(stop, off, pause + 0.35, pause + 0.8)
        func tap(_ a: Double) -> Double { ease(t, a - 0.08, a) * (1 - ease(t, a + 0.04, a + 0.16)) }
        let press = max(tap(click), tap(send), tap(pause))
        let letters = Promo.answer.prefix(Int(Double(Promo.answer.count) * min(1, max(0, (t - type) / 0.8))))
        let written = (String(letters) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        let shown = ZStack(alignment: .top) {
            NotchShape(flare: mix(6, 12, wide), radius: mix(10, 26, wide)).fill(.black).frame(width: w + 2 * mix(6, 12, wide), height: h)
            ZStack(alignment: .top) {
                Promo.still(Promo.text, area).opacity(ease(t, notch + 0.45, notch + 0.7) * (1 - ease(t, look, look + 0.12)))
                ZStack(alignment: .top) {
                    Promo.still(letters.isEmpty ? Promo.card : Promo.blank, area)
                    if !letters.isEmpty {
                        // Everything but the letters is the same in both pictures, so the letters appear one by one.
                        Promo.still(Promo.written, area).mask(alignment: .topLeading) { Rectangle().frame(width: area.width / 2 - 180 + written + 0.5) }
                    }
                    if t > click, t < send, !letters.isEmpty || Int((t - click) * 4) % 2 == 0 {
                        Capsule().fill(pearl).frame(width: 1.5, height: 17).offset(x: -179 + written, y: field.y - 8.5)
                    }
                }.opacity(ease(t, look + 0.08, look + 0.3) * (1 - ease(t, send + 0.1, send + 0.24)))
                Promo.still(t < pause ? Promo.both : Promo.home, area).opacity(ease(t, open + 0.1, open + 0.35) * (1 - ease(t, drop, drop + 0.2)))
                Promo.still(Promo.shelf, area).opacity(ease(t, drop, drop + 0.2) * (1 - ease(t, drop + 0.36, drop + 0.48)))
                Promo.still(Promo.air, area).opacity(ease(t, drop + 0.36, drop + 0.48))
            }
            .frame(width: w, height: h, alignment: .top).clipShape(NotchShape(flare: 0, radius: mix(10, 26, wide)))
            if t > look - 0.55, t < pause + 0.8 {
                Pointer().frame(width: 15, height: 22).scaleEffect(1 - 0.16 * press, anchor: .topLeading).offset(x: mouse.x + 7.5, y: mouse.y)
                    .opacity(1 - ease(t, send + 0.15, send + 0.3) + ease(t, open, open + 0.15))
            }
        }
        .frame(width: Promo.size.width / zoom, height: Promo.size.height / zoom, alignment: .top)
        // Drawn at its final size, so the letters stay sharp.
        return pass(ZStack(alignment: .top) {
            Desk()
            shown.scaleEffect(zoom, anchor: .center).frame(width: Promo.size.width, height: Promo.size.height)
            Words(text: "Read it at a glance.", t: t, from: notch + 0.6, to: look + 0.05, size: 104, color: Look.ink).padding(.top, 790)
            Words(text: "Answer right there.", t: t, from: look + 0.1, to: open, size: 104, color: Look.ink).padding(.top, 790)
            Words(text: "Every player at hand.", t: t, from: open + 0.05, to: drop - 0.3, size: 104, color: Look.ink).padding(.top, 790)
            Words(text: "Drop it. AirDrop it.", t: t, from: drop + 0.1, to: pad, size: 104, color: Look.ink).padding(.top, 790)
            if t > drop - 0.5 {
                ForEach(0..<3, id: \.self) { i in
                    let k = out(t, drop + 0.95 + Double(i) * 0.14, drop + 1.85 + Double(i) * 0.14)
                    Circle().stroke(pearl.opacity(0.7 * (1 - k) * min(1, k * 8)), lineWidth: 5).frame(width: 120 + 520 * k, height: 120 + 520 * k).position(goal)
                }
                Promo.still(Promo.file, CGSize(width: 180, height: 220))
                    .shadow(color: .black.opacity(0.35), radius: 26, y: 14)
                    .rotationEffect(.degrees(mix(-9, 3, way)))
                    .scaleEffect(mix(1.15, 1, way) * (1 - sent)).opacity(1 - ease(t, drop + 1.05, drop + 1.35))
                    .position(spot)
            }
        }.frame(width: Promo.size.width, height: Promo.size.height), notch - 0.1, pad)
    }

    private var padScene: some View {
        let p = Promo.pad, draw = ease(t, pad + 0.45, pad + 1.35), slide = ease(t, pad + 2.15, pad + 3.2)
        let drawing = t < pad + 1.45, volume = Float(mix(0.18, 0.86, slide))
        p.message = nil; p.zone = nil; p.finger = nil; p.trail = []
        p.levels = [.volume: volume, .brightness: 0.8]
        if drawing { p.trail = Promo.circle(draw); p.finger = p.trail.last ?? CGPoint(x: 0.5, y: 0.672) } else if t < pad + 2.05 { p.message = (icon: "play.fill", text: "Play or Pause") } else {
            p.trail = [CGPoint(x: 0.95, y: 0.5), CGPoint(x: 0.95, y: 0.5)] // hides the hint
            p.zone = .right
            p.finger = CGPoint(x: 0.95, y: mix(0.18, 0.86, slide))
        }
        let come = spring(t, pad + 2.05, 0.5)
        return pass(ZStack {
            PadPicture(pad: p).frame(width: 1080, height: 675)
                .overlay {
                    // A ring for every knock, from the place where it was felt
                    ForEach(0..<7, id: \.self) { i in
                        let at = Double(i + 1) / 8, born = pad + 2.15 + 1.05 * rise(at), k = out(t, born, born + 0.55)
                        Circle().stroke(pearl.opacity(0.75 * (1 - k) * min(1, k * 8)), lineWidth: 4).frame(width: 50 + 170 * k, height: 50 + 170 * k)
                            .position(x: 0.95 * 1080, y: (1 - mix(0.18, 0.86, at)) * 675)
                    }
                }
                .shadow(color: .white.opacity(0.10), radius: 120)
                .rotation3DEffect(.degrees(mix(20, 9, out(t, pad, pad + 3))), axis: (x: 1, y: 0.35, z: 0), perspective: 0.45)
                .offset(y: 120)
            Words(text: "Draw a circle.", t: t, from: pad + 0.2, to: pad + 1.95, size: 112).offset(y: -395)
            Words(text: "Slide. Feel every step.", t: t, from: pad + 1.95, to: windows, size: 112).offset(y: -395)
            Promo.still(Promo.level(volume), LevelView.size).scaleEffect(3.4).offset(x: 850 + 160 * (1 - come), y: 90)
        }, pad, windows)
    }

    private var windowScene: some View {
        let area = CGRect(x: 120, y: 60, width: 1680, height: 780), gap = 20.0
        func place(_ from: CGRect, _ to: CGRect, _ at: Double) -> CGRect {
            let k = spring(t, windows + at, 0.5)
            return CGRect(x: mix(from.minX, to.minX, k), y: mix(from.minY, to.minY, k), width: mix(from.width, to.width, k), height: mix(from.height, to.height, k))
        }
        let half = (area.width - gap) / 2, quarter = (area.height - gap) / 2
        let a = place(CGRect(x: 640, y: 210, width: 620, height: 430), CGRect(x: area.minX, y: area.minY, width: half, height: area.height), 0.35)
        let b = place(CGRect(x: 1010, y: 330, width: 560, height: 390), CGRect(x: area.minX + half + gap, y: area.minY, width: half, height: quarter), 0.7)
        let c = place(CGRect(x: 420, y: 380, width: 540, height: 380), CGRect(x: area.minX + half + gap, y: area.minY + quarter + gap, width: half, height: quarter), 1.05)
        return pass(ZStack(alignment: .topLeading) {
            Desk()
            ForEach(Array([(a, false), (b, true), (c, false)].enumerated()), id: \.offset) { _, x in
                Pane(dark: x.1).frame(width: x.0.width, height: x.0.height).offset(x: x.0.minX, y: x.0.minY)
            }
            Words(text: "Windows find their place.", t: t, from: windows + 0.3, to: clips, size: 96, color: Look.ink).frame(width: Promo.size.width).offset(y: 895)
        }.frame(width: Promo.size.width, height: Promo.size.height), windows, clips)
    }

    private var clipScene: some View {
        func tap(_ a: Double) -> Double { ease(t, clips + a, clips + a + 0.07) * (1 - ease(t, clips + a + 0.12, clips + a + 0.24)) }
        let press = max(tap(0.2), tap(0.47)), open = spring(t, clips + 0.7, 0.55), gone = ease(t, clips + 0.68, clips + 0.85)
        let i = t < clips + 1.5 ? 0 : t < clips + 1.85 ? 1 : 2, turn = clips + 3.35
        return pass(ZStack {
            Key(press: press).scaleEffect(1.25 + 0.5 * gone).blur(radius: 30 * gone).opacity(1 - gone).offset(y: -20)
            if open > 0 {
                Promo.still(t > turn ? Promo.found : Promo.clips.indices.contains(i) ? Promo.clips[i] : nil, CGSize(width: 1216, height: 768))
                    .shadow(color: .white.opacity(0.12), radius: 110)
                    .scaleEffect(mix(0.7, 1, open)).opacity(ease(t, clips + 0.7, clips + 0.85)).offset(y: 110)
            }
            Words(text: "Everything you copied.", t: t, from: clips + 0.75, to: clips + 1.95, size: 100).offset(y: -400)
            Words(text: "Long texts, no waiting.", t: t, from: clips + 1.9, to: turn + 0.05, size: 100).offset(y: -400)
            Words(text: "Even words in pictures.", t: t, from: turn, to: end, size: 100).offset(y: -400)
        }, clips, end)
    }

    private var ending: some View {
        let land = spring(t, end + 1.15, 0.7)
        return ZStack {
            Snow(t: t).opacity(ease(t, end, end + 1.5))
            Words(text: "No account.", t: t, from: end, to: end + 0.55, size: 180)
            Words(text: "No tracking.", t: t, from: end + 0.45, to: end + 1.05, size: 180)
            if t > end + 1.05 {
                VStack(spacing: 26) {
                    Promo.still(Promo.bird, CGSize(width: 400, height: 400)).offset(y: -160 * (1 - land)).opacity(ease(t, end + 1.1, end + 1.3)).blur(radius: 14 * (1 - min(1, land)))
                    Words(text: "Snegir", t: t, from: end + 1.3, size: 170)
                    Words(text: "Free. Yours to change. Not for sale.", t: t, from: end + 1.6, size: 46, color: pearl.opacity(0.72), step: 0.05)
                }.offset(y: -10)
            }
        }
    }
}
#endif
