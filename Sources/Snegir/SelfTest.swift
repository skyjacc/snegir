// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import EventKit
import SwiftUI

/// `Snegir --selftest` checks the logic that needs no permissions or windows.
enum SelfTest {
    /// Holds up the main thread on purpose.
    private static var stalled = 0
    @inline(never) private static func stall(_ s: Double) { Thread.sleep(forTimeInterval: s); stalled += 1 }

    static func run() -> Bool {
        var failed = 0, passed = 0
        func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed += 1; print("FAIL", name) } }

        // Languages
        Language.use("ru")
        check(Language.pick("auto", system: ["de-DE", "en-GB"], from: ["en", "ru"]) == "en" && Language.pick("auto", system: ["ru-RU"], from: ["en", "ru"]) == "ru" && Language.pick("auto", system: ["pt-BR"], from: ["en", "pt-BR", "ru"]) == "pt-BR" && Language.pick("ru", system: ["en"], from: ["en", "ru"]) == "ru" && Language.pick("xx", system: [], from: ["en", "ru"]) == "en", "the language is picked")
        check(tr("Кнопка \(3)") == "Кнопка 3" && tr("Обзор") == "Обзор", "Russian needs no file")
        check(Language.all.contains("en") && Store.decode(Data("{}".utf8))?.language == "ru" && Settings().language == "auto", "old settings stay Russian")
        for code in Language.all where code != "ru" {
            let w = Language.load(code)
            let wrong = w.filter { $0.key.components(separatedBy: "%@").count != $0.value.components(separatedBy: "%@").count || $0.value.isEmpty }.keys
            check(!w.isEmpty && wrong.isEmpty, "\(code): every value has its place: \(wrong)")
            Language.use(code)
            let names = Sys.allCases.map(\.title) + Snap.allCases.map(\.title) + Slider.allCases.map(\.title) + Trigger.allCases.map(\.title) + Transform.allCases.map(\.title) + ClipKind.allCases.map(\.title)
                + NotchTab.allCases.map(\.title) + Page.allCases.map(\.title) + Sys.groups.map { tr(name: $0.0) } + Shape.builtin.map { tr(name: $0.name) } + [tr(name: Layout.standard.name), Health.shared.report, KeyCombo.name(49)]
            let left = names.filter { $0.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil }
            check(left.isEmpty || code == "uk" || code == "be" || code == "bg", "\(code): nothing stays Russian: \(left)")
        }
        Language.use("en")
        check(tr("Это почти «\("Circle")». Нарисуй что-то другое.") == "That is almost “Circle”. Draw something else.", "values go into the translation")
        check(Health.number(1.5) == "1.5", "English numbers have a point")
        Language.use("ru")

        // Shapes, drawn by a shaky hand at different sizes and tilts
        var seed: UInt64 = 7
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) - 0.5 }
        func shaky(_ p: [CGPoint], _ scale: Double, _ tilt: Double) -> [CGPoint] {
            var out: [CGPoint] = []
            for (a, b) in zip(p, p.dropFirst()) {
                let n = max(2, Int(hypot(b.x - a.x, b.y - a.y) * 14))
                for i in 0..<n {
                    let t = Double(i) / Double(n), x = a.x + (b.x - a.x) * t + random() * 0.05, y = a.y + (b.y - a.y) * t + random() * 0.05
                    out.append(CGPoint(x: (x * cos(tilt) - y * sin(tilt)) * scale + 0.4, y: (x * sin(tilt) + y * cos(tilt)) * scale + 0.2))
                }
            }
            return out
        }
        var hits = 0, total = 0
        for s in Shape.builtin {
            for sample in s.samples.prefix(4) {
                for tilt in [-0.12, 0, 0.12] {
                    for scale in [0.2, 0.5] {
                        total += 1
                        let got = Recognizer.match(shaky(sample, scale, tilt), in: Shape.builtin)?.shape.id
                        if got == s.id { hits += 1 } else { print("  \(s.id) tilt \(tilt) read as \(got ?? "nothing")") }
                    }
                }
            }
        }
        check(hits == total, "shapes recognised \(hits) of \(total)")
        let scribble = [(0.0, 0.0), (1, 0.1), (0.1, 0.3), (0.9, 0.6), (0, 0.7), (1, 1), (0.2, 0.1), (0.6, 0.9)].map { CGPoint(x: $0.0, y: $0.1) }
        check(Recognizer.match(scribble, in: Shape.builtin) == nil, "scribble rejected")
        check(Recognizer.match([.zero], in: Shape.builtin) == nil, "single point rejected")

        // Zones
        let l = Layout.standard
        check(PadShape.zone(at: CGPoint(x: 0.03, y: 0.9), layout: l) == .left, "left edge")
        check(PadShape.zone(at: CGPoint(x: 0.97, y: 0.2), layout: l) == .right, "right edge")
        check(PadShape.zone(at: CGPoint(x: 0.5, y: 0.9), layout: l) == .button(1), "middle button")
        check(PadShape.zone(at: CGPoint(x: 0.88, y: 0.9), layout: l) == .button(2), "last button")
        check(PadShape.zone(at: CGPoint(x: 0.5, y: 0.05), layout: l) == .middle, "bottom edge is off by default")

        // Windows
        let a = CGRect(x: 0, y: 30, width: 1200, height: 800), sz = CGSize(width: 500, height: 400)
        check(Snap.left.frame(in: a, size: sz) == CGRect(x: 0, y: 30, width: 600, height: 800), "left half")
        check(Snap.right.frame(in: a, size: sz, turn: 1) == CGRect(x: 400, y: 30, width: 800, height: 800), "right two thirds")
        check(Snap.left.frame(in: a, size: sz, turn: 2)?.width == 400, "left third")
        check(Snap.bottomRight.frame(in: a, size: sz) == CGRect(x: 600, y: 430, width: 600, height: 400), "bottom right corner")
        check(Snap.center.frame(in: a, size: sz) == CGRect(x: 350, y: 230, width: 500, height: 400), "centre")
        let g1 = Snap.left.frame(in: a, size: sz, gap: 10)!, g2 = Snap.right.frame(in: a, size: sz, gap: 10)!
        check(g2.minX - g1.maxX == 10 && g1.minX == 10 && g2.maxX == 1190, "even gaps")
        let full = CGRect(x: 0, y: 0, width: 1200, height: 860)
        check(Snap.zone(at: CGPoint(x: 0, y: 400), screen: full) == .left, "drag left")
        check(Snap.zone(at: CGPoint(x: 600, y: 0), screen: full) == .full, "drag top")
        check(Snap.zone(at: CGPoint(x: 1199, y: 850), screen: full) == .bottomRight, "drag corner")
        check(Snap.zone(at: CGPoint(x: 600, y: 400), screen: full) == nil, "drag middle")
        check(Set(Snap.defaultHotkeys.values).count == Snap.allCases.count, "shortcuts are unique")

        // Clipboard
        check(ClipKind.guess("https://example.com/a?b=1") == .link, "link")
        check(ClipKind.guess("#E5443B") == .color, "colour")
        check(ClipKind.guess("func a() {\n  return 1;\n}") == .code, "code")
        check(ClipKind.guess("Купить молоко; хлеб") == .text, "text")
        check(ClipStore.looksLikeCard("4242 4242 4242 4242"), "card number skipped")
        check(!ClipStore.looksLikeCard("+49 30 1234567"), "phone kept")
        check(!ClipStore.looksLikeCard("1234 5678 9012 3456"), "other digits kept")
        check(Transform.cleanLink.apply("https://a.com/x?utm_source=q&id=5&fbclid=z") == "https://a.com/x?id=5", "tracking removed")
        check(Transform.cleanLink.apply("https://a.com/x?id=5") == nil, "clean link left alone")
        check(Transform.decode64.apply(Transform.encode64.apply("Привет")!) == "Привет", "base64")
        check(Transform.decodeURL.apply(Transform.encodeURL.apply("а б&в")!) == "а б&в", "url")
        check(Transform.uniqueLines.apply("a\nb\na") == "a\nb", "repeated lines")
        let c1 = Clip(kind: .text, text: "Привет мир", app: "Notes"), c2 = Clip(kind: .link, text: "https://a.com", app: "Safari", pinned: true)
        check(ClipStore.filter([c1, c2], query: "", kind: nil).first == c2, "pinned first")
        check(ClipStore.filter([c1, c2], query: "ПРИВЕТ", kind: nil) == [c1], "search ignores case")
        let c3 = Clip(kind: .image, image: "x.png", words: "Счёт за свет\nитого 420", app: "Preview")
        check(ClipStore.filter([c1, c3], query: "счёт 420", kind: nil) == [c3] && c3.readable.hasPrefix("Счёт"), "words in a picture are found")
        let oldClip = Data(#"[{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","kind":"image","text":"","paths":[],"image":"a.png","app":"","date":0,"pinned":false}]"#.utf8)
        check((try? JSONDecoder().decode([Clip].self, from: oldClip))?.first.map { $0.words == nil } == true, "history of version 1.0 is still read")
        check(Reading.clean(["Оплата", "4242 4242 4242 4242", "спасибо"]) == "Оплата\nспасибо", "card numbers in pictures are skipped")
        let sheet = FileManager.default.temporaryDirectory.appendingPathComponent("snegir-\(UUID().uuidString).png")
        let page = NSImage(size: CGSize(width: 600, height: 160), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            ("Снегирь ест рябину" as NSString).draw(at: CGPoint(x: 30, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            ("Meeting on Thursday" as NSString).draw(at: CGPoint(x: 30, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            return true
        }
        try? page.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])?.write(to: sheet)
        let found = Reading.words(in: sheet)
        try? FileManager.default.removeItem(at: sheet)
        check(found?.contains("рябину") == true && found?.contains("Thursday") == true, "text in a picture is read: \(found ?? "failed")")
        check(Reading.words(in: URL(fileURLWithPath: "/nowhere.png")) == nil, "a failure is not taken for a picture without words")

        // Permission after an update
        check(Access.outdated(trusted: false, build: "b", last: "a") && !Access.outdated(trusted: true, build: "b", last: "a"), "an old permission is noticed")
        check(!Access.outdated(trusted: false, build: "b", last: "b") && !Access.outdated(trusted: false, build: "b", last: nil), "switched off by hand or never given is something else")
        check(Access.build.count >= 40, "the build knows itself: \(Access.build)")

        // Meetings
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        func meet(_ id: String, _ from: Double, _ to: Double, allDay: Bool = false) -> Meeting { Meeting(id: id, title: id, start: noon.addingTimeInterval(from * 60), end: noon.addingTimeInterval(to * 60), allDay: allDay) }
        let day = [meet("later", 180, 240), meet("over", -90, -30), meet("now", -10, 20), meet("next", 25, 55), meet("holiday", -720, 720, allDay: true), meet("tomorrow", 22 * 60, 23 * 60)]
        check(Agenda.upcoming(day, now: noon).map(\.id) == ["now", "next", "later", "tomorrow"], "meetings in order, without the past and whole days")
        check(Agenda.soon(day, now: noon) == nil && Agenda.soon(day, now: noon.addingTimeInterval(15 * 60))?.id == "next" && Agenda.soon(day, now: noon.addingTimeInterval(25 * 60)) == nil, "the notch counts down the last ten minutes")
        check(Agenda.change(day, after: noon) == noon.addingTimeInterval(15 * 60) && Agenda.change([], after: noon) == nil, "the next change is known")
        check(Agenda.when(day[3], now: noon) == "через 25 мин" && Agenda.when(day[2], now: noon).hasPrefix("до ") && Agenda.when(day[5], now: noon).hasPrefix("завтра") && Agenda.when(day[0], now: noon) == Agenda.clock(day[0].start), "the time is said briefly")

        // Knocks of the trackpad
        check(Haptic.mark(from: 0.51, to: 0.52) == nil && Haptic.mark(from: 0.54, to: 0.56) == .step && Haptic.mark(from: 0.56, to: 0.54) == .step && Haptic.mark(from: 0.97, to: 1) == .end && Haptic.mark(from: 0.02, to: 0) == .end && Haptic.mark(from: 1, to: 1) == nil, "knocks every five percent and at the ends")
        check(!NotchState.isAirDrop(CGPoint(x: 200, y: 100)) && NotchState.isAirDrop(CGPoint(x: 520, y: 100)), "files go to the side they are dropped on")

        // Clipboard reading, on a private pasteboard
        let cs = ClipStore.shared
        cs.clear()
        cs.board = NSPasteboard.withUniqueName()
        func put(_ f: (NSPasteboard) -> Void) { cs.board.clearContents(); f(cs.board); cs.poll(wait: true) }
        cs.poll(wait: true)
        put { $0.setString("первая", forType: .string) }
        put { $0.setString("https://a.com", forType: .string) }
        check(cs.items.map(\.text) == ["https://a.com", "первая"], "copies are remembered, newest first")
        put { $0.setString("первая", forType: .string) }
        check(cs.items.count == 2 && cs.items[0].text == "первая", "a repeated copy moves up")
        put { $0.setString("пароль", forType: .string); $0.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        put { $0.setString("4242424242424242", forType: .string) }
        check(cs.items.count == 2, "passwords and cards are skipped")
        put { $0.writeObjects([NSURL(fileURLWithPath: "/etc/hosts")]) }
        check(cs.items[0].kind == .file && cs.items[0].paths == ["/etc/hosts"], "files")
        let dot = NSImage(size: CGSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        put { $0.setData(dot.tiffRepresentation!, forType: .tiff) }
        check(cs.items[0].kind == .image, "images")
        var painted: NSImage?
        cs.paint(cs.items[0], side: 360) { painted = $0 }
        let soon = Date().addingTimeInterval(5)
        while painted == nil, Date() < soon { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        check(painted != nil && max(painted!.size.width, painted!.size.height) <= 360, "a small picture is made aside")
        cs.copy(cs.items[2])
        cs.poll(wait: true)
        check(cs.board.string(forType: .string) == "первая" && cs.items.count == 4, "own copies are not recorded")
        cs.clear()
        cs.board.releaseGlobally()

        // Trackpad, with made-up fingers
        var did: [String] = []
        Run.intercept = { did.append($0) }
        var knocks: [Haptic.Kind] = []
        Haptic.intercept = { knocks.append($0) }
        Store.shared.s.showPad = false
        let pad = PadEngine()
        pad.keyIsDown = { true }
        func stroke(_ p: [CGPoint]) { for q in p { pad.touches([Finger(id: 1, p: q)]) }; pad.touches([]) }
        let circle = Shape.builtin[0].samples[6].map { CGPoint(x: 0.5 + $0.x * 0.12, y: 0.4 + $0.y * 0.19) }
        stroke(circle)
        check(did.isEmpty, "nothing happens without the key")
        pad.press(at: CGEvent(source: nil)?.location ?? .zero)
        stroke(circle)
        stroke([CGPoint(x: 0.5, y: 0.9), CGPoint(x: 0.5, y: 0.9)])
        stroke([CGPoint(x: 0.5, y: 0.4), CGPoint(x: 0.505, y: 0.4)])
        check(did == ["Mission Control", "Играть или пауза"], "circle and button, tap in the middle ignored: \(did)")
        did = []
        pad.touches([Finger(id: 1, p: circle[0])])
        pad.touches([Finger(id: 1, p: circle[1]), Finger(id: 2, p: .zero)])
        stroke(circle)
        check(did.isEmpty, "two fingers cancel the drawing")
        pad.state.layout.left = .tabs
        stroke([CGPoint(x: 0.03, y: 0.2), CGPoint(x: 0.03, y: 0.45)])
        check(did == ["tabs+", "tabs+"], "edge slider steps: \(did)")
        check(knocks == [.end, .end, .step, .step], "actions and steps are felt: \(knocks)")
        knocks = []; Store.shared.s.haptics = false
        stroke([CGPoint(x: 0.03, y: 0.2), CGPoint(x: 0.03, y: 0.45)])
        check(knocks.isEmpty, "and not when switched off")
        Store.shared.s.haptics = true
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.3))]); pad.touches([]) // finger already waiting
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // A busy Mac can take its time to tell the volume.
        let patience = Date().addingTimeInterval(8)
        while !pad.levelsKnown, Date() < patience { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(pad.held && pad.levelsKnown, "held for as long as the key is down, and the levels are known")
        var set: [(Slider, Float)] = []
        Levels.intercept = { set.append(($0, $1)) }
        pad.state.levels[.volume] = 0.5
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.3))])
        check(pad.side.visible, "the bar appears at the side")
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.5))])
        check(set.count == 1 && set[0].0 == .volume && abs(set[0].1 - 0.75) < 0.001, "volume follows the finger: \(set)")
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.99))])
        check(set.last?.1 == 1, "and stops at the top")
        pad.touches([]); RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        check(!pad.side.visible, "the bar leaves after the finger")
        let v = CGRect(x: 0, y: 0, width: 1000, height: 600)
        check(SideBar.place(left: true, in: v).minX == 0 && SideBar.place(left: false, in: v).maxX == 1000, "each side has its place")
        check(LevelView.loudness(0) == [0, 0, 0] && LevelView.loudness(0.5) == [1, 0.5, 0] && LevelView.loudness(1) == [1, 1, 1], "the speaker gets louder")
        let dim = LevelView.shine(0), bright = LevelView.shine(1)
        check(dim.disc < bright.disc && dim.ray < bright.ray && bright.disc + 2.4 + bright.ray < 20, "the sun grows and stays inside")
        pad.release()
        check(!pad.held, "released")
        // Volume changed by other means between two holds: the old value must not come back
        set = []; pad.state.levels[.volume] = 0.01
        pad.press(at: CGEvent(source: nil)?.location ?? .zero)
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.3))]); pad.touches([Finger(id: 1, p: CGPoint(x: 0.97, y: 0.35))])
        check(set.isEmpty, "nothing is set before the real level is known")
        pad.touches([]); pad.release()
        pad.press(at: CGEvent(source: nil)?.location ?? .zero)
        pad.keyIsDown = { false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        check(!pad.held, "the watchdog lets go when the release got lost")
        Levels.intercept = nil
        did = []
        stroke(circle)
        check(did.isEmpty, "ordinary trackpad after release")

        // Volume and brightness keys
        func media(_ code: Int, down: Bool = true, _ f: NSEvent.ModifierFlags = []) -> CGEvent {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: code << 16 | (down ? 0x0A : 0x0B) << 8, data2: -1)!.cgEvent!
        }
        check(LevelKeys.key(media(0))?.key == .turn(.volume, up: true, fine: false) && LevelKeys.key(media(0))?.down == true, "louder key")
        check(LevelKeys.key(media(3, down: false))?.key == .turn(.brightness, up: false, fine: false) && LevelKeys.key(media(3, down: false))?.down == false, "darker key let go")
        check(LevelKeys.key(media(1, [.option, .shift]))?.key == .turn(.volume, up: false, fine: true), "small steps with option and shift")
        check(LevelKeys.key(media(0, .option)) == nil && LevelKeys.key(media(2, .command)) == nil && LevelKeys.key(media(16)) == nil, "other keys stay with macOS")
        check(LevelKeys.next(0.5, up: true, fine: false) == 0.5625 && LevelKeys.next(0.53, up: false, fine: false) == 0.5 && LevelKeys.next(0.02, up: false, fine: false) == 0 && LevelKeys.next(1, up: true, fine: true) == 1, "steps like those of macOS")
        let bar = SideBar(), lk = LevelKeys(side: bar)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2)) // it has looked at the devices by now
        var moved: [Float] = []
        Levels.intercept = { moved.append($1) }
        lk.read = { done in DispatchQueue.main.async { done([.volume: 0.5, .brightness: 0.5]) } }
        LevelKeys.able.withLock { $0 = [.volume] }
        check(lk.take(media(0)) && lk.take(media(0)) && lk.take(media(0, down: false)), "macOS does not see the key")
        check(!lk.take(media(2)), "a level we cannot change stays with macOS")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(moved == [0.5625, 0.625] && bar.visible, "two presses, two steps, our bar: \(moved)")
        RunLoop.main.run(until: Date().addingTimeInterval(1.4))
        check(!bar.visible, "the bar leaves after the key")
        // The mouse on the bar
        moved = []
        lk.press(.turn(.volume, up: true, fine: false))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        bar.view.hovered(true)
        check(SideBar.underMouse && bar.view.hot, "the bar feels the mouse")
        func mouse(_ t: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: CGPoint(x: 28, y: y), modifierFlags: [], timestamp: 0, windowNumber: bar.view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        moved = []
        bar.view.mouseDown(with: mouse(.leftMouseDown, 32 + 140 * 0.43))
        bar.view.mouseDragged(with: mouse(.leftMouseDragged, 32 + 140 * 0.44))
        bar.view.hovered(false)
        check(moved == [0.43, 0.44] && SideBar.underMouse, "pulling sets whole percents and holds the bar: \(moved)")
        bar.view.mouseUp(with: mouse(.leftMouseUp, 100))
        bar.view.scroll(1, precise: false); bar.view.scroll(-4, precise: true); bar.view.scroll(-4, precise: true)
        check(moved == [0.43, 0.44, 0.45, 0.44, 0.43], "the wheel moves by one percent: \(moved)")
        bar.view.mouseDown(with: mouse(.leftMouseDown, 10)); bar.view.mouseUp(with: mouse(.leftMouseUp, 10))
        check(moved.count == 5, "a click on the picture changes nothing")
        let wd = WindowDrag(); wd.down(.zero, right: false, grab: true); wd.up()
        bar.view.hovered(false)
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        check(!bar.visible && !SideBar.underMouse && !bar.view.hot, "the bar leaves after the mouse")
        check(Health.skipped(1.0 / 60, frame: 1.0 / 60) == 0 && Health.skipped(3.0 / 60, frame: 1.0 / 60) == 2, "missed frames are counted")
        let e = CGEvent(source: nil)!
        Health.listen(true)
        check(Health.delay() == nil, "no events, no delay")
        e.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - 5_000_000; Health.saw(e)
        let late = Health.delay()
        check(late.map { $0.average >= 5 && $0.worst < 50 } ?? false && Health.delay() == nil, "the age of an event is measured: \(String(describing: late))")
        Health.listen(false)
        // Notifications
        check(Notice.app(in: "Почта, Анна, Привет, как дела", title: "Анна") == "Почта" && Notice.app(in: "Notes, Inc, Анна, Текст", title: "Анна") == "Notes, Inc" && Notice.app(in: "Почта, Текст", title: "") == "Почта", "the program's name is found")
        let ns = Notices.shared, state = NotchState.shared
        let hi = Notice(id: "1", app: "Почта", title: "Анна", subtitle: "Встреча", body: "Завтра\nв десять")
        check(hi.line == "Встреча, Завтра в десять", "a notification fits one line")
        ns.add(hi, seconds: 0.2)
        var again = hi; again.id = "2"
        ns.add(again, seconds: 0.2)
        check(ns.items.count == 1 && ns.fresh?.id == "2" && ns.unread == 1, "the same banner in a stack is not a second one")
        let whole = state.openSize
        state.peek = true
        let card = state.openSize
        check(whole == NotchView.openSize && card.width == NoticeCard.width && card.height < 160 && card.height <= NotchController.area.height, "a notification opens a small card: \(card)")
        var long = hi; long.body = String(repeating: "Длинный текст ", count: 200)
        check(NoticeCard.height(long, bar: 40) <= NotchController.area.height, "a long text still fits")
        let notch = CGSize(width: 190, height: 32)
        let brief = NoticeDrop.size(hi, notch: notch), tall = NoticeDrop.size(long, notch: notch)
        check(NoticeDrop.size(Notice(id: "s", app: "Почта", title: "Анна", body: "Привет"), notch: notch) == nil && NoticeDrop.size(Notice(id: "s", app: "Почта", title: "Анна"), notch: notch) == nil, "a short notification stays a line")
        check(brief.map { $0.height > 80 && $0.height < 120 && $0.width < NoticeCard.width } ?? false && tall.map { $0.height > brief!.height && $0.height < 140 } ?? false, "the notch comes down for the text, three lines at most: \(String(describing: brief)), \(String(describing: tall))")
        Store.shared.s.noticeText = false
        check(NoticeDrop.size(long, notch: notch) == nil, "coming down can be switched off")
        Store.shared.s.noticeText = true
        check(Notices.seconds(for: hi) < 6 && Notices.seconds(for: long) == 9, "a longer text stays longer")
        state.open = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(ns.fresh != nil, "it stays while the notch is open")
        check(NoticeWatcher.title(of: "Name:Reply\nTarget:0x0\nSelector:(null)") == "Reply" && NoticeWatcher.title(of: "AXPress") == nil, "the buttons of a banner have names")
        check(["Reply", "Ответить", "Antworten", "返信"].allSatisfy(NoticeWatcher.isReply) && !["Show Details", "Close", "Mark as read", "Закрыть"].contains(where: NoticeWatcher.isReply), "the reply button is recognised")
        check(["Mark as read", "Прочитано"].allSatisfy(NoticeWatcher.isRead) && !["Reply", "Close"].contains(where: NoticeWatcher.isRead), "and the one for read messages")
        var chat = long; chat.reply = true
        check(NoticeCard.height(chat, bar: 40) > NoticeCard.height(long, bar: 40) && NoticeCard.height(chat, bar: 40) <= NotchController.area.height, "there is room for an answer")
        let shown = Notices.shared.fresh
        Answer.shared.words = "пишу"
        Notices.shared.add(Notice(id: "later", app: "Почта", title: "Позже"))
        check(Notices.shared.fresh == shown && Notices.shared.items.first?.id == "later", "a new notification does not take an answer away")
        Answer.shared.reset(); Notices.shared.remove(Notices.shared.items[0])
        state.open = false; state.peek = false
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        check(ns.fresh == nil && ns.items.count == 1, "it leaves by itself and stays in the list")
        ns.add(Notice(id: "3", app: "Календарь", title: "Встреча", alert: true))
        check(ns.fresh == nil && ns.items.count == 2, "an alert is left to macOS")
        Notices.shared.add(Notice(id: "chat", app: "Почта", title: "Ответь", reply: true))
        Notices.shared.left(["other"])
        let has = Notices.shared.fresh?.reply == true
        Notices.shared.left(["chat"])
        check(has && Notices.shared.fresh?.reply == false, "the answer field goes together with the banner")
        Answer.shared.start(Notices.shared.fresh!)
        check(!Answer.shared.ready && !Answer.shared.opening && Answer.shared.failed, "without the banner nothing is opened")
        Answer.shared.reset(); Notices.shared.remove(Notices.shared.items[0])
        Notices.shared.dismiss()
        for i in 0..<40 { ns.add(Notice(id: "n\(i)", app: "Почта", title: "\(i)")) }
        check(ns.items.count == Notices.limit && ns.items.first?.title == "39" && ns.unread == Notices.limit, "the list is limited")
        ns.seen(); ns.clear()
        check(ns.items.isEmpty && ns.fresh == nil && ns.unread == 0 && Notices.url(of: "../x") == nil && Notices.url(of: "Finder") != nil, "the list is cleared")
        check(Health.memory() > 5 && Health.cpuSeconds() > 0 && Health.shared.report.contains("Кадры"), "the report has its figures")
        Levels.intercept = nil

        let early = ClipPanel()
        early.prepare(); early.prepare()
        check(early.ready && !early.visible, "the clipboard window is made in advance and stays hidden")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let many = Clip(kind: .text, text: (0..<120).map { "17:\($0) 🔥 → freeze \($0 * 7) ms: some words, строка" }.joined(separator: "\n"), app: "Terminal")
        let work = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        ClipStore.shared.add(many); RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let took = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - work) / 1e9
        check(took < 0.3, "a long copy does not hold up the app while the clipboard window is closed (\(Journal.ms(took)))")
        ClipStore.shared.delete(many)

        // A full history with one huge text in it, as after a week of work.
        func seconds(_ f: () -> Void) -> Double { let t = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID); f(); return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t) / 1e9 }
        let huge = String(repeating: "Снегирь ест рябину, some words 17. ", count: 4600)
        for i in 0..<200 { ClipStore.shared.add(Clip(kind: .text, text: i == 5 ? huge : "\(i) " + String(repeating: "строка из истории ", count: 60), app: "Notes")) }
        let find = early.state
        find.query = "нет такого"
        let search = seconds { for _ in 0..<8 { _ = find.list } }
        check(find.list.isEmpty && search < 0.12, "a search looks through the history once, not for every part of the window (\(Journal.ms(search)))")
        ClipStore.shared.finish()
        let history = Store.folder.appendingPathComponent("clips/clips.json")
        func kept() -> String? { (try? Data(contentsOf: history)).flatMap { try? JSONDecoder().decode([Clip].self, from: $0) }?.first?.text }
        ClipStore.shared.saver.suspend()
        ClipStore.shared.add(Clip(kind: .text, text: "ещё одна", app: "Notes"))
        let waiting = kept()
        ClipStore.shared.saver.resume(); ClipStore.shared.finish()
        check(waiting != "ещё одна" && kept() == "ещё одна", "a slow disk does not hold up the app, and the copy is still saved")
        check(find.list.isEmpty, "a new copy that does not match stays out")
        ClipStore.shared.add(Clip(kind: .text, text: "нет такого, а вот есть", app: "Notes"))
        check(find.list.count == 1, "a new copy that matches appears in the search")
        ClipStore.shared.delete(find.list[0])
        early.close()
        check(find.query.isEmpty && find.list.first?.text == "ещё одна", "a closed window keeps no search")
        ClipStore.shared.clear()

        // The journal
        try? FileManager.default.removeItem(at: Journal.folder)
        Journal.note("secret"); _ = Journal.time("nothing") { 1 }
        check(!Journal.running && !FileManager.default.fileExists(atPath: Journal.folder.path) && Journal.now.counts.isEmpty, "switched off, the journal writes nothing")
        try? FileManager.default.createDirectory(at: Journal.folder, withIntermediateDirectories: true)
        for d in 10...19 { try? Data("x".utf8).write(to: Journal.folder.appendingPathComponent("2020-01-\(d).txt")) }
        Journal.shared.check(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        // A busy Mac may really hold this up for a moment, but never that long and not in that function.
        let calm = Journal.now.freezes.filter { $0.seconds > 0.6 || $0.place.contains("stall") }.count
        Journal.step("a test")
        stall(0.9)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let caught = Journal.now.freezes.last { $0.place.contains("stall") }
        check(calm == 0 && caught.map { $0.ours && $0.seconds > 0.6 && $0.seconds < 3 && $0.place.contains("after: a test") && $0.place.contains("worked ") } ?? false, "a freeze is caught with its place: \(Journal.now.freezes)")
        Journal.took("test.fast", 0.001); Journal.took("test.fast", 0.003); Journal.took("test.bad", 0.02, ok: false)
        check(Journal.now.counts["test.fast"].map { $0.times == 2 && $0.worst == 0.003 } ?? false && Journal.now.counts["test.bad"]?.failed == 1, "functions are counted")
        check(Health.shared.report.contains("stall") && Health.shared.report.contains("test.fast: 2 times"), "the report has the journal's part")
        Journal.shared.check(false)
        let written = (try? String(contentsOf: Journal.today, encoding: .utf8)) ?? ""
        let rights = (try? FileManager.default.attributesOfItem(atPath: Journal.today.path))?[.posixPermissions] as? Int
        check(written.contains("freeze") && written.contains("failed   test.bad") && !written.contains("slow     test.fast") && written.hasSuffix("stop     \n") && rights == 0o600, "the journal is written: \(written)")
        check((try? FileManager.default.contentsOfDirectory(atPath: Journal.folder.path))?.count == Journal.days, "old days are thrown away")
        check(Journal.short("closure #1 () -> () in Snegir.ClipStore.poll(wait: Swift.Bool) -> ()") == "ClipStore.poll" && Journal.short("static Snegir.Main.main() -> ()") == "Main.main" && Journal.short("function signature specialization <Arg[0] = Dead> of static Snegir.SelfTest.stall(Swift.Double) -> ()") == "SelfTest.stall" && Journal.short("closure #1 () -> () in Snegir.ClipStore.(read in _A31172E41DCAFB98)(app: Swift.String) -> Snegir.Clip?") == "ClipStore.read" && Journal.short("-[NSView display]") == "-[NSView display]", "names are short")

        // Keys, as the event tap would see them
        let input = InputTap(pad: pad)
        gate.withLock { $0 = Gate(); $0.rules = Gate.Rules(Settings()) }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
        func flags(_ raw: UInt64) { let e = CGEvent(source: nil)!; e.type = .flagsChanged; e.flags = CGEventFlags(rawValue: raw); input.watch(.flagsChanged, e) }
        var typed = 0.0
        input.quiet = { ProcessInfo.processInfo.systemUptime - typed }
        func armed() -> Bool { gate.withLock { $0.armed } }
        check(!armed(), "nothing is held back while idle")
        func mouse(_ t: CGEventType) -> CGEvent { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGEvent(source: nil)!.location, mouseButton: .left)! }
        // The same bits a MacBook keyboard sends
        let right: UInt64 = 0x100110, left: UInt64 = 0x100108
        let key = CGEvent(keyboardEventSource: nil, virtualKey: 8, keyDown: true)!
        flags(left); settle(); check(!pad.held, "left command is not the trigger"); flags(0x100)
        flags(right); settle(); check(pad.held && armed(), "right command is the trigger")
        check(input.handle(.mouseMoved, mouse(.mouseMoved)), "pointer held still")
        did = []
        pad.touches([Finger(id: 1, p: CGPoint(x: 0.5, y: 0.9))])
        check(input.handle(.leftMouseDown, mouse(.leftMouseDown)) && input.handle(.leftMouseUp, mouse(.leftMouseUp)), "a press on a button is not a click")
        pad.touches([])
        check(did == ["Играть или пауза"], "button through the whole chain")
        check(input.handle(.leftMouseDown, mouse(.leftMouseDown)) && input.handle(.leftMouseUp, mouse(.leftMouseUp)), "nor is the tap that follows")
        check(!input.handle(.keyDown, key), "an ordinary shortcut passes")
        settle(); check(!pad.held, "and cancels the pad")
        flags(0x100); settle()
        check(!input.handle(.mouseMoved, mouse(.mouseMoved)), "pointer free again")
        flags(right); settle(); flags(0x100); settle(); check(!pad.held, "released with the key")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5)); check(!armed(), "and steps out of the way")
        flags(right); flags(0x100); RunLoop.main.run(until: Date().addingTimeInterval(0.5)); check(!armed() && !pad.held, "even after a very quick tap")
        flags(0xC0000); check(armed(), "control and option prepare a window drag"); flags(0x100); RunLoop.main.run(until: Date().addingTimeInterval(0.5)); check(!armed(), "and let go")
        gate.withLock { $0.controlLift = 0 }
        check(!input.handle(.leftMouseDown, mouse(.leftMouseDown)), "clicks pass"); _ = input.handle(.leftMouseUp, mouse(.leftMouseUp))
        var opened = 0
        Run.openClipboard = { opened += 1 }
        Thread.sleep(forTimeInterval: 0.45)
        flags(left); flags(0x100); settle(); check(opened == 0, "one tap of command does nothing")
        flags(left); flags(0x100); settle(); check(opened == 1, "two taps open the history")
        for _ in 0..<2 { flags(left); Thread.sleep(forTimeInterval: 0.01); typed = ProcessInfo.processInfo.systemUptime; Thread.sleep(forTimeInterval: 0.01); flags(0x100) }; settle()
        check(opened == 1, "copying twice does not")
        Run.openClipboard = {}

        // Input must stay quick while the main thread is stuck
        var worst = 0.0
        let done = DispatchSemaphore(value: 0)
        flags(right); settle() // held: the case that used to stall
        let probeEvent = mouse(.mouseMoved)
        probeEvent.location.x += 40
        Thread { for _ in 0..<2000 { let t = ProcessInfo.processInfo.systemUptime; _ = input.handle(.mouseMoved, probeEvent); worst = max(worst, ProcessInfo.processInfo.systemUptime - t) }; done.signal() }.start()
        let finished = done.wait(timeout: .now() + 2) == .success // the main thread waits here
        check(finished && worst < 0.02, "input thread never waits, worst \(Int(worst * 1e6)) us")
        print("  slowest answer to a mouse event: \(Int(worst * 1e6)) us")
        flags(0x100); settle(); gate.withLock { $0 = Gate() }

        // A picture is redrawn once per batch
        var redraws = 0
        let watcher = pad.state.objectWillChange.sink { redraws += 1 }
        pad.press(at: .zero); redraws = 0
        pad.receive((0..<60).map { [Finger(id: 1, p: CGPoint(x: 0.3 + Double($0) * 0.005, y: 0.4))] })
        check(redraws <= 1 && pad.state.trail.count == 60, "sixty movements, one redraw: \(redraws)")
        watcher.cancel(); pad.cancel()

        // Cover art
        let big = NSImage(size: CGSize(width: 900, height: 600), flipped: false) { NSColor.gray.setFill(); $0.fill(); return true }
        check((NowPlaying.small(big.tiffRepresentation!)?.size.width ?? 0) == 160, "covers are made small")
        check(NowPlaying.small(Data([1, 2, 3])) == nil, "a broken cover is ignored")

        // Several players at once
        let np = NowPlaying(), png = NSBitmapImageRep(data: big.tiffRepresentation!)!.representation(using: .png, properties: [:])!.base64EncodedString()
        let one = #"{"id":1,"app":"com.spotify.client","title":"Снег","playing":true,"main":true,"next":true,"previous":true,"duration":200,"elapsed":20}"#
        let two = #"{"id":2,"app":"com.google.Chrome","title":"Фильм","playing":true,"main":false,"next":false,"previous":false}"#
        func feed(_ t: String) { np.feed(Data((t + "\n").utf8)) }
        feed("[\(one)]"); feed("[\(two),\(one)]")
        check(np.players.map(\.key) == [2, 1] && np.track?.key == 1, "every player has a row, the active one is by the notch")
        feed("[\(one),\(two)]")
        check(np.players.map(\.key) == [2, 1], "rows keep their places")
        check(np.obeys(np.players[1]) && !np.obeys(np.players[0]), "without the helper's orders a browser in the background can only be opened")
        feed(#"{"able":true}"#)
        check(np.able && np.obeys(np.players[0]) && np.players.count == 2, "with them every player has its buttons")
        feed(#"{"id":1,"title":"Снег","art":"\#(png)"}"#)
        check(np.art != nil && np.art(np.players[0]) == nil, "a cover belongs to its player")
        feed("[\(one.replacingOccurrences(of: "Снег", with: "Лёд")),\(two)]")
        check(np.art == nil, "the cover of the last track is not shown with the next")
        feed("[\(one.replacingOccurrences(of: ":true,\"main\"", with: ":false,\"main\"")),\(two)]")
        check(np.track?.key == 2, "the one that plays comes before the paused one")
        feed(#"{"title":"Старый путь","playing":true,"elapsed":0}"#)
        check(np.players.count == 1 && np.track.map(np.obeys) == true, "the simple way still works")
        feed("[]")
        check(np.players.isEmpty && np.track == nil, "nothing plays")
        if NowPlaying.helper != nil {
            let live = NowPlaying.shared
            live.start()
            for _ in 0..<50 where live.heard + live.lost < 2 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            check(live.heard > 0 && live.lost == 0, "the real helper is understood: \(live.heard) lines, \(live.lost) lost, \(live.players.count) players, \(live.players.filter { live.art($0) != nil }.count) covers")
            print("  players right now: \(live.players.count), with covers: \(live.players.filter { live.art($0) != nil }.count), can be controlled: \(live.players.filter(live.obeys).count)")
            // A program that does not exist: the order goes there and back, nobody gets it.
            live.order(.toggle, Track(title: "nobody", playing: true, id: 999_999_999, main: false))
            let sent = live.waiting
            for _ in 0..<30 where live.waiting { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            check(live.able && sent && !live.waiting && live.lost == 0, "the helper takes orders and answers")
            live.stop()
        } else { print("the players' helper is only in the built app, its check is skipped") }

        // Permissions
        check(Grant(0 as OSStatus) == .on && Grant(-1744 as OSStatus) == .ask && Grant(-1743 as OSStatus) == .off && Grant(-600 as OSStatus) == .closed, "answers about other programs are understood")
        check(Grant(EKAuthorizationStatus.fullAccess) == .on && Grant(EKAuthorizationStatus.notDetermined) == .ask && Grant(EKAuthorizationStatus.writeOnly) == .off, "answers about the calendar are understood")
        var want = Settings()
        want.notch = true; want.calendar = true; want.clipboard = true
        let some = [Permissions.Player(id: "a", name: "A", grant: .ask), .init(id: "b", name: "B", grant: .closed), .init(id: "c", name: "C", grant: .on)]
        check(Permissions.missing(want, access: false, calendar: .ask, clipboard: .off, players: some) == 5, "everything missing is counted, a closed player too")
        check(Permissions.missing(want, access: true, calendar: .off, clipboard: .on, players: [.init(id: "a", name: "A", grant: .off)]) == 0, "what was turned down does not nag")
        want.notch = false; want.clipboard = false
        check(Permissions.missing(want, access: true, calendar: .ask, clipboard: .off, players: some) == 0, "parts that are switched off need nothing")
        check(Grant(Permissions.automation("app.snegir.nobody", ask: false)) == .closed, "a program that does not run cannot be asked about")

        // Moving a window of our own through Accessibility
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let win = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.alphaValue = 0.02
        win.orderFrontRegardless()
        settle()
        var list: CFTypeRef?
        let answer = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), kAXWindowsAttribute as CFString, &list)
        // The level bar may still be on its way out, and it is a window too.
        let ours = (list as? [AXUIElement])?.first { e in
            var kind: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &kind) == .success && kind as? String == kAXStandardWindowSubrole
        }
        if let el = ours, let screen = win.screen {
            let w = AXWindow(element: el), area = NSScreen.flip(screen.visibleFrame), was = w.frame
            func near(_ a: CGRect?, _ b: CGRect) -> Bool { a.map { abs($0.minX - b.minX) < 3 && abs($0.minY - b.minY) < 3 && abs($0.width - b.width) < 3 && abs($0.height - b.height) < 3 } ?? false }
            WindowMover.apply(.left, to: w)
            check(near(w.frame, Snap.left.frame(in: area, size: .zero)!), "window takes the left half")
            WindowMover.apply(.left, to: w)
            check(near(w.frame, Snap.left.frame(in: area, size: .zero, turn: 1)!), "again: two thirds")
            WindowMover.apply(.topRight, to: w)
            check(near(w.frame, Snap.topRight.frame(in: area, size: .zero)!), "window takes the corner")
            WindowMover.apply(.restore, to: w)
            check(was != nil && near(w.frame, was!), "window returns to its old place")
        } else { print("  window test skipped: trusted \(AXIsProcessTrusted()), AX answer \(answer.rawValue), windows \((list as? [AXUIElement])?.count ?? -1)") }
        win.close()
        Run.intercept = nil
        Store.shared.s.showPad = true

        // Sound and screen: write back what is already there
        if let v = Audio.volume { Audio.volume = v; check(abs((Audio.volume ?? -1) - v) < 0.02, "volume") } else { print("  volume not adjustable on this output") }
        if let b = Screen.brightness { Screen.brightness = b; check(abs((Screen.brightness ?? -1) - b) < 0.02, "brightness") }

        // Settings survive a round trip, and files from older versions still open
        var s = Settings()
        s.layouts[0].buttons = [.keys(KeyCombo(key: 1, command: true)), .text("x"), .open("/a"), .snap(.left)]
        let data = try! JSONEncoder().encode(s)
        check(Store.decode(data)?.layouts == s.layouts && Store.decode(data)?.hotkeys == s.hotkeys, "settings round trip")
        check(Store.decode(Data(#"{"gap":8}"#.utf8))?.gap == 8, "old settings")
        check(Countdown.text(3661) == "1:01:01" && Countdown.text(59.2) == "1:00", "timer text")

        print("\(passed) passed, \(failed) failed")
        return failed == 0
    }
}

/// `Snegir --shots <folder>` draws the main views to PNG files.
enum Shots {
    /// Glass exists only on a real screen: shows the panels for a moment over a picture of our own.
    static func glass(_ folder: String) {
        typealias Grab = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { print("no capture"); return }
        let grab = unsafeBitCast(f, to: Grab.self)
        func window(_ r: CGRect, _ v: some View, _ level: Int) -> NSWindow {
            let w = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.level = .init(rawValue: level); w.contentView = NSHostingView(rootView: v); w.orderFrontRegardless()
            return w
        }
        var bars: [NSWindow] = []
        let st = PadState(); st.levels = [.volume: 0.45, .brightness: 0.8]
        st.trail = Shape.builtin[0].samples[4].prefix(34).map { CGPoint(x: 0.5 + $0.x * 0.13, y: 0.38 + $0.y * 0.2) }; st.finger = st.trail.last; st.commit()
        let env = ProcessInfo.processInfo.environment
        NotchState.shared.tab = NotchTab(rawValue: env["SNEGIR_TAB"] ?? "") ?? .home
        NotchState.shared.open = env["SNEGIR_CLOSED"] == nil
        NotchState.shared.hasNotch = true
        NowPlaying.shared.track = Track(app: "com.apple.Music", title: "Песня", artist: "Исполнитель", duration: 215, elapsed: 80, stamp: Date().timeIntervalSince1970, playing: true)
        let board = CGRect(x: 80, y: 80, width: 860, height: 700)
        let back = window(board, LinearGradient(colors: [.orange, .white, .teal, .black], startPoint: .topLeading, endPoint: .bottomTrailing).overlay(Text("Текст под стеклом 123\nТекст под стеклом 456\nТекст под стеклом 789").font(.system(size: 60, weight: .bold)).foregroundStyle(.black)), 3)
        let a = window(CGRect(x: 120, y: 110, width: 400, height: 250), PadView(state: st), 4)
        let b = window(CGRect(x: 150, y: 480, width: 680, height: 260), NotchView(), 4)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        var u0 = rusage(), u1 = rusage()
        getrusage(RUSAGE_SELF, &u0); RunLoop.main.run(until: Date().addingTimeInterval(3)); getrusage(RUSAGE_SELF, &u1)
        func secs(_ u: rusage) -> Double { Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        print(String(format: "cpu while music plays: %.1f%%", (secs(u1) - secs(u0)) / 3 * 100))
        if env["SNEGIR_SCENES"] != nil {
            final class Counter: NSObject {
                var ticks = 0, skipped = 0, last = 0.0, longest = 0.0
                @objc func tick(_ l: CADisplayLink) {
                    ticks += 1
                    if last > 0 { skipped += Health.skipped(l.timestamp - last, frame: l.duration); longest = max(longest, l.timestamp - last) }
                    last = l.timestamp
                }
            }
            func scene(_ name: String, _ seconds: Double = 1, _ f: () -> Void) {
                let c = Counter(), l = NSScreen.main!.displayLink(target: c, selector: #selector(Counter.tick))
                l.add(to: .main, forMode: .common)
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                getrusage(RUSAGE_SELF, &u0); f()
                RunLoop.main.run(until: Date().addingTimeInterval(seconds)); getrusage(RUSAGE_SELF, &u1)
                l.invalidate()
                print(String(format: "%@: %.0f ms of cpu, missed %d, longest gap %.0f ms", name, (secs(u1) - secs(u0)) * 1000, c.skipped, c.longest * 1000))
            }
            let side = SideBar(), hud = PadHUD(state: st)
            for n in ["first", "again"] {
                scene("nothing, \(n)") {}
                scene("bar in, \(n)") { side.show(.volume, 0.4, left: false, smooth: true, hands: true) }
                scene("bar out, \(n)") { side.leave(after: 0) }
                scene("pad in, \(n)") { hud.show() }
                scene("pad out, \(n)") { hud.hide(after: 0) }
                scene("notch closes, \(n)") { NotchState.shared.open = false }
                scene("notch opens, \(n)") { NotchState.shared.open = true }
            }
            for i in 0..<80 {
                let t = String(repeating: "Строка номер \(i), a line of text. ", count: i % 9 == 0 ? 130 : 1 + i % 20)
                ClipStore.shared.add(i % 3 == 0 ? Clip(kind: .image, image: "none.png", size: "1200 × \(800 + i)", words: t, app: "Preview") : Clip(kind: i % 7 == 0 ? .link : .text, text: t, app: "Safari"))
            }
            let cs = ClipPanelState(), cw = window(CGRect(x: 100, y: 100, width: 760, height: 480), EmptyView(), 5)
            if env["SNEGIR_WARM"] != nil {
                print(String(format: "memory %.0f MB", Health.memory()))
                scene("clips prepared") { cw.contentView = NSHostingView(rootView: ClipPanelView(state: cs, choose: {})); ClipPanel.warm(cw) }
                print(String(format: "memory %.0f MB", Health.memory()))
                scene("clips open after that") { cs.opened += 1; cw.orderFrontRegardless() }
                print(String(format: "memory %.0f MB", Health.memory()))
                cw.orderOut(nil)
            }
            for n in ["first", "again"] {
                scene("clips open, \(n)") { cw.contentView = NSHostingView(rootView: ClipPanelView(state: cs, choose: {})); cw.orderFrontRegardless() }
                scene("clips next, \(n)") { cs.index += 1 }
                scene("clips shown again, \(n)") { cw.orderOut(nil); cs.index = 0; cs.opened += 1; cw.orderFrontRegardless() }
            }
            cw.orderOut(nil)
            let sw = window(CGRect(x: 100, y: 100, width: 920, height: 700), EmptyView(), 5)
            scene("settings open") { sw.contentView = SettingsView.host() }
            if let only = env["SNEGIR_FLIP"].flatMap(Page.init(rawValue:)) {
                print("flipping"); fflush(stdout)
                let end = Date().addingTimeInterval(7)
                while Date() < end { for p in [only, .home] { Router.shared.page = p; RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
                return
            }
            for p in Page.allCases + Page.allCases { scene("page \(p.rawValue)") { Router.shared.page = p } }
            sw.orderOut(nil)
        }
        Health.shared.start(); RunLoop.main.run(until: Date().addingTimeInterval(3.2)); print(Health.shared.report); Health.shared.stop()
        func drive(_ name: String, _ f: @escaping (Int) -> Void) {
            var n = 0
            let t = Timer(timeInterval: 1 / 90, repeats: true) { _ in n += 1; f(n) }
            RunLoop.main.add(t, forMode: .common)
            getrusage(RUSAGE_SELF, &u0); RunLoop.main.run(until: Date().addingTimeInterval(3)); getrusage(RUSAGE_SELF, &u1)
            t.invalidate()
            print(String(format: "\(name): cpu %.1f%%, %d updates", (secs(u1) - secs(u0)) / 3 * 100, n))
        }
        // Both pictures at several levels
        let samples: [(Slider, Float)] = [(.brightness, 0.15), (.brightness, 1), (.volume, 0.15), (.volume, 1), (.brightness, 0), (.brightness, 0.5), (.volume, 0), (.volume, 0.5)]
        let views = samples.map { _ in LevelView() }
        for (i, v) in views.enumerated() {
            let w = window(CGRect(origin: CGPoint(x: 555.0 + Double(i) * 46, y: 120), size: LevelView.size), EmptyView(), 4)
            w.contentView = v; bars.append(w)
            v.set(samples[i].0, samples[i].1)
        }
        bars.append(window(CGRect(x: 540, y: 105, width: 190, height: 205), Color.white, 3)) // the hardest background
        for round in ["warm-up", "drawing"] { drive(round) { n in
            let a = Double(n) * 0.05
            if n % 120 == 0 { st.trail = [] }
            st.finger = CGPoint(x: 0.5 + 0.15 * cos(a), y: 0.4 + 0.2 * sin(a)); st.trail.append(st.finger!); st.commit()
        } }
        drive("level in the picture") { n in st.zone = .right; st.levels[.volume] = Float(n % 90) / 90; st.commit() }
        drive("level at the side") { n in views[7].set(.volume, Float(n % 90) / 90) }
        drive("sun at the side") { n in views[3].set(.brightness, Float(n % 90) / 90) }
        if env["SNEGIR_PLACES"] != nil {
            drive("sun, over the dark corner") { n in views[7].set(.brightness, Float(n % 90) / 90) }
            drive("sound, over the middle") { n in views[3].set(.volume, Float(n % 90) / 90) }
            drive("nothing moves") { _ in }
        }
        views[3].set(.volume, 1); views[7].set(.volume, 0.5)
        for i in [1, 2, 5, 7] { views[i].heat(true) }
        st.zone = nil; st.commit()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let h = NSScreen.screens[0].frame.height
        var ids = (bars + [b, a, back]).map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let list = CFArrayCreate(nil, &ids, ids.count, nil)!
        if let i = grab(CGRect(x: board.minX, y: h - board.maxY, width: board.width, height: board.height), list, 0)?.takeRetainedValue() {
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/glass.png"))
            print("glass \(i.width)x\(i.height)")
            // The equaliser, a few moments apart
            for n in 0..<4 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.13))
                if let c = grab(CGRect(x: 505, y: h - 740, width: 130, height: 40), list, 0)?.takeRetainedValue() {
                    try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/bars\(n).png"))
                }
            }
        } else { print("no picture") }
    }

    static func run(to folder: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        func shot<V: View>(_ name: String, _ size: CGSize, _ view: V) {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = host
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
            }
            w.close()
        }
        if CommandLine.arguments.contains("--glass") { glass(folder); return }
        let rights = Permissions.shared
        rights.live = false
        rights.players = [.init(id: "com.spotify.client", name: "Spotify", grant: .ask), .init(id: "com.apple.Music", name: "Music", grant: .closed)]
        rights.clipboard = .on; rights.calendar = .off
        for p in Page.allCases {
            Router.shared.page = p
            if p == .health { Store.shared.s.journal = true; Journal.shared.check(true); Journal.took("window.find", 0.165); Journal.took("clip.read", 0.031) }
            shot("settings-" + p.rawValue, CGSize(width: 920, height: p == .home ? 700 : 1000), SettingsView())
        }
        Journal.shared.check(false)
        Access.shared.accessibility = true
        rights.players = [.init(id: "com.spotify.client", name: "Spotify", grant: .on), .init(id: "com.apple.Music", name: "Music", grant: .on)]; rights.calendar = .on
        Router.shared.page = .access
        shot("settings-access-ready", CGSize(width: 920, height: 1000), SettingsView())
        let st = PadState()
        st.levels = [.volume: 0.45, .brightness: 0.8]
        st.trail = Shape.builtin[0].samples[4].prefix(34).map { CGPoint(x: 0.5 + $0.x * 0.13, y: 0.38 + $0.y * 0.2) }
        st.finger = st.trail.last
        st.commit()
        shot("pad", CGSize(width: 400, height: 250), PadView(state: st))
        let store = ClipStore.shared
        store.add(Clip(kind: .code, text: "func hello() {\n  return 1;\n}", app: "Xcode"))
        store.add(Clip(kind: .color, text: "#E5443B", app: "Figma"))
        store.add(Clip(kind: .link, text: "https://example.com/page?utm_source=x&id=4", app: "Safari"))
        store.add(Clip(kind: .text, text: "Купить снегирю рябины", app: "Заметки"))
        shot("clips", CGSize(width: 760, height: 480), ClipPanelView(state: ClipPanelState(), choose: {}))
        let log = (0..<120).map { $0 % 9 == 4 ? "" : "17:\($0) строка журнала 🔥 freeze \($0 * 7) ms: some words that are long enough to need a second line here" }.joined(separator: "\n")
        store.add(Clip(kind: .text, text: log, app: "Terminal"))
        shot("clips-long", CGSize(width: 760, height: 480), ClipPanelView(state: ClipPanelState(), choose: {}))
        store.delete(store.items[0])
        if let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            NSGradient(starting: .systemRed, ending: .darkGray)?.draw(in: CGRect(x: 0, y: 0, width: 1200, height: 800), angle: 60)
            NSGraphicsContext.restoreGraphicsState()
            try? r.representation(using: .png, properties: [:])?.write(to: Store.folder.appendingPathComponent("clips/none.png"))
        }
        store.add(Clip(kind: .image, image: "none.png", size: "1200 × 800", words: "Счёт за электричество № 4821\nИтого 420", app: "Preview"))
        shot("clips-picture", CGSize(width: 760, height: 480), ClipPanelView(state: ClipPanelState(), choose: {}))
        store.delete(store.items[0])
        let ts = ClipPanelState()
        ts.source = store.items[1]
        shot("clips-change", CGSize(width: 760, height: 480), ClipPanelView(state: ts, choose: {}))
        let n = NotchState.shared
        n.hasNotch = true
        NowPlaying.shared.track = Track(app: "com.apple.Music", title: "Песня для примера", artist: "Исполнитель", duration: 215, elapsed: 80, stamp: Date().timeIntervalSince1970, playing: true)
        func cover(_ c: NSColor) -> NSImage { NSImage(size: CGSize(width: 160, height: 160), flipped: false) { NSGradient(starting: c, ending: .black)!.draw(in: $0, angle: 60); return true } }
        NowPlaying.shared.art = cover(.systemTeal)
        Battery.shared.start()
        shot("notch-closed", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        let ns = Notices.shared
        ns.add(Notice(id: "a", app: "Calendar", title: "Созвон с командой", body: "Через 10 минут", date: Date().addingTimeInterval(-2400)))
        ns.add(Notice(id: "b", app: "Mail", title: "Магазин у дома", subtitle: "Заказ собран", body: "Можно забрать сегодня до девяти вечера", date: Date().addingTimeInterval(-900)))
        ns.add(Notice(id: "c", app: "Messages", title: "Анна", body: "Привет! Ты завтра приедешь? Мы собираемся часов в семь, возьми, пожалуйста, что-нибудь к чаю и не забудь зарядку."), seconds: 60)
        shot("notice-drop", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        Store.shared.s.noticeText = false
        shot("notice-line", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        Store.shared.s.noticeText = true
        n.open = true; n.peek = true
        shot("notice-card", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        var asks = ns.items[0]; asks.reply = true; asks.read = "Mark as read"; asks.body = "Ты завтра приедешь?"
        ns.add(asks, seconds: 60)
        shot("notice-reply", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        Answer.shared.ready = true; Answer.shared.words = "Да, часов в семь буду"
        shot("notice-reply-written", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        Answer.shared.reset(); ns.remove(asks)
        n.peek = false
        n.tab = .home
        let ag = Agenda.shared, now = Date()
        ag.allowed = true
        shot("notch-free", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        ag.meetings = [Meeting(id: "1", title: "Созвон с командой", start: now.addingTimeInterval(24 * 60), end: now.addingTimeInterval(54 * 60), color: .systemOrange),
                       Meeting(id: "2", title: "Стоматолог на улице с длинным названием", start: now.addingTimeInterval(26 * 3600), end: now.addingTimeInterval(27 * 3600), color: .systemTeal)]
        shot("notch-meetings", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        ag.allowed = false; ag.meetings = []
        let song = NowPlaying.shared.track!
        NowPlaying.shared.feed(Data("{\"able\":true}\n".utf8))
        NowPlaying.shared.set([song, Track(app: "com.google.Chrome", title: "Длинный ролик о том, как птицы живут зимой", artist: "Канал о птицах", duration: 900, elapsed: 700, playing: false, id: 2, main: false, next: false, previous: false)])
        shot("notch-players", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        NowPlaying.shared.set(NowPlaying.shared.players + [Track(app: "com.spotify.client", title: "Радио без времени", artist: "", playing: true, id: 3, main: false, next: true, previous: false)])
        shot("notch-players-three", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        NowPlaying.shared.set([song])
        n.tab = .shelf; n.dropping = true; n.overAirDrop = true
        shot("notch-airdrop", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        n.dropping = false; n.overAirDrop = false
        Store.shared.s.shelf = ["/etc/hosts", "/Applications"]
        for t in NotchTab.allCases { n.tab = t; shot("notch-" + t.rawValue, CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75))) }
    }
}

/// `Snegir --noticecheck` sends one notification of its own and follows it through. Other notifications are never printed.
enum NoticeCheck {
    static func run() {
        guard AXIsProcessTrusted(), let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier else { print("no access"); return }
        let title = "Снегирь: проверка", notch = NotchController(), ns = Notices.shared, start = Date()
        func t() -> String { String(format: "%5.2f", Date().timeIntervalSince(start)) }
        /// Where the window with the banner is: nil when there is none.
        func banner() -> CGFloat? {
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).first { $0[kCGWindowOwnerPID as String] as? pid_t == nc && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
                .flatMap { ($0[kCGWindowBounds as String] as? [String: CGFloat])?["X"] }
        }
        notch.start()
        ns.watcher.check(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "display notification \"Строчка у чёлки, под мышкой карточка\" with title \"\(title)\""]
        try? p.run()
        var last: CGFloat? = -1, atHome = 0.0, before = Date(), told = false, gone = false
        while Date().timeIntervalSince(start) < 9 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            let x = banner(), now = Date()
            if x == 0 { atHome += now.timeIntervalSince(before) }
            before = now
            if x != last { print(t(), "banner window:", x.map { "x \(Int($0))" } ?? "none"); last = x }
            if !told, let f = ns.fresh, f.title == title { told = true; print(t(), "in the notch:", f.app, "|", f.title, "|", f.body, "| icon", ns.icon(f.app) != nil) }
            if told, !gone, ns.fresh == nil { gone = true; print(t(), "the line has left, in the list:", ns.items.contains { $0.title == title }) }
        }
        print(String(format: "banner in its usual place for %.0f ms", atHome * 1000))
        ns.watcher.stop(); notch.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }
}

#if DEBUG
/// Answers notifications with the title "Проба" and no others.
enum ReplyCheck {
    static func run() {
        let w = Notices.shared.watcher, start = Date(), notch = NotchController()
        notch.start()
        func t() -> String { String(format: "%5.2f", Date().timeIntervalSince(start)) }
        setbuf(stdout, nil)
        w.found = { n in
            guard n.title == "Проба" else { return }
            DispatchQueue.main.async {
                print(t(), n.body, "| reply", n.reply, "| read", n.read ?? "none")
                func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
                switch n.body.components(separatedBy: " ").first {
                // The whole way a person goes: the card, a click on the field, the words, Enter.
                case "клик":
                    // Key presses for this program only, never for whatever the person is writing in. Whether macOS would send real ones here
                    // is in its log: process == "WindowServer" AND eventMessage CONTAINS "keyboardFocus".
                    func press(_ t: String, _ code: CGKeyCode = 0) {
                        for down in [true, false] {
                            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                            if code == 0 { e?.keyboardSetUnicodeString(stringLength: t.utf16.count, unicodeString: Array(t.utf16)) }
                            if let e, let k = NSEvent(cgEvent: e) { NSApp.sendEvent(k) }
                        }
                    }
                    Notices.shared.add(n)
                    after(1) { notch.show() }
                    after(2) { Answer.shared.start(n) }
                    var typed = 0
                    let timer = Timer(timeInterval: 0.02, repeats: true) { timer in
                        guard Answer.shared.ready else { return }
                        timer.invalidate(); print(t(), "ready")
                        for (s, k) in [(0.15, "о"), (0.3, "к")] { after(s) { press(k); typed += 1; after(0.1) { print(t(), "typed \(typed), in the field:", Answer.shared.words, "| cursor there", Answer.shared.writing) } } }
                        after(0.6) { if Answer.shared.words == "ок" { press("", 36) } else { print(t(), "the keys went elsewhere"); notch.hide() } }
                        after(3) { print(t(), "open", NotchState.shared.open) }
                    }
                    RunLoop.main.add(timer, forMode: .common)
                case "тихо":
                    Notices.shared.add(n)
                    after(1) { notch.show(); print(t(), "card open") }
                    for s in [3.0, 5, 7, 9] { after(s) { print(t(), "field", Notices.shared.fresh?.reply == true) } }
                    after(10) { notch.hide() }
                case "сразу": w.answer(n, "ответ сразу 🎉") { print(t(), "sent", $0) }
                case "долго": after(3.5) { w.hold(n) { print(t(), "held", $0) } }; after(12) { w.answer(n, "ответ через двенадцать секунд") { print(t(), "sent", $0) } }
                case "бросить": after(1) { w.hold(n) { print(t(), "held", $0) } }; after(4) { w.release(); print(t(), "let go") }
                case "прочитать": after(1) { w.markRead(n) { print(t(), "read", $0) } }
                case "чужой": var o = n; o.title = "Другой чат"; w.answer(o, "не туда") { print(t(), "sent to another chat", $0) }
                case "выход": after(1) { w.hold(n) { print(t(), "held", $0); w.stop(); print(t(), "stopped"); exit(0) } }
                default: break
                }
            }
        }
        w.check(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(0) }
        NSApp.run() // key presses need it
    }
}
#endif
