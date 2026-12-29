// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import EventKit
import CryptoKit
import SwiftUI

/// Test and preview commands run in a separate process with a private, disposable profile.
enum TemporaryProfile {
    private(set) static var current: URL?

    static func run(_ body: () -> Bool) -> Bool {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("snegir-selftest-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            print("FAIL could not create temporary profile: \(error)")
            return false
        }
        current = folder
        defer { try? FileManager.default.removeItem(at: folder) }
        guard Store.folder == folder else { print("FAIL storage is not isolated"); return false }
        defer {
            ClipStore.shared.finish()
            if ClipStore.shared.board.name != .general { ClipStore.shared.board.releaseGlobally() }
            Journal.shared.stop()
        }
        return body()
    }
}

enum SelfTest {

    /// Synthetic releases only. This command never reads a signing key,
    /// talks to GitHub, mounts a disk image or replaces an installed app.
    private static func updateTests(_ check: (Bool, String) -> Void) throws {
        let one = ReleaseVersion("1.2.9")!, next = ReleaseVersion("1.2.10")!
        check(next > one && next < ReleaseVersion("1.10.0")! && next < ReleaseVersion("2.0.0")!, "numeric release ordering")
        check(["", "1", "1.2", "1..2", "1.2.3.4", "1.2.3-beta", "01.2.3", "1.2.3\n", "1.2.３", "1.-2.3", "1.2.3/other", "1.2.1000000000"].allSatisfy { ReleaseVersion($0) == nil }, "only stable version numbers")
        let now = Date(timeIntervalSince1970: 1_789_000_000)
        func delay(_ age: TimeInterval) -> Double { UpdateSchedule.remaining(from: now.addingTimeInterval(-age), now: now) }
        check(delay(0) == 86400 && delay(86399) == 1 && delay(86400) == 0 && delay(90300) == 0, "24 hours between background checks")
        check(delay(-300) == 0 && UpdateSchedule.remaining(from: nil, now: now) == 0, "first launch and clock changes")
        let legacy = Store.decode(Data(#"{"notes":"keep\nthis","shelf":["/tmp/test"],"copyScreenshots":false,"historyLimit":100}"#.utf8))
        check(legacy?.automaticUpdates == true, "update setting migrates")
        check(legacy?.notes == "keep\nthis" && legacy?.shelf == ["/tmp/test"] && legacy?.copyScreenshots == false &&
              legacy?.historyLimit == 100, "update setting keeps older notes, shelf and clipboard preferences")
        var settings = Settings()
        settings.automaticUpdates = false
        check(Store.decode(try JSONEncoder().encode(settings))?.automaticUpdates == false, "update opt-out survives restart")
        check(Access.hasAppControls(.init(majorVersion: 27, minorVersion: 3, patchVersion: 1))
              && Access.hasAppControls(.init(majorVersion: 28, minorVersion: 0, patchVersion: 0))
              && !Access.hasAppControls(.init(majorVersion: 27, minorVersion: 2, patchVersion: 9))
              && !Access.hasAppControls(.init(majorVersion: 26, minorVersion: 6, patchVersion: 0)), "app controls begin at 27.3")
        let noAccess = ControlAccess(system: false, any: false, posts: false)
        let selectedOnly = ControlAccess(system: false, any: true, posts: true)
        let systemOnly = ControlAccess(system: true, any: true, posts: false)
        let systemAndPaste = ControlAccess(system: true, any: true, posts: true)
        check(noAccess.scope == .unconfirmed && !noAccess.canPaste, "no trust does not imply global control")
        check(selectedOnly.scope == .selected && !selectedOnly.canPaste, "per-app trust cannot enable global shortcuts or paste")
        check(systemOnly.scope == .system && !systemOnly.canPaste, "paste needs event posting access")
        check(systemAndPaste.canPaste && systemAndPaste.allows("com.apple.notificationcenterui"), "global access and event posting")
        let health = Health()
        health.record(.init(fps: 59, missed: 1, cpu: 13, memory: 45, delay: 2, load: 215), delay: 4)
        check(health.worstCPU == 13 && health.missed == 1 && health.worstDelay == 4 && health.seconds == 1 && health.work == [13], "first diagnostics sample counts")
        for _ in 0..<68 { health.record(.init(fps: 60, cpu: 2), delay: nil) }
        check(health.worstCPU == 13 && health.frames.count == 60 && health.work.count == 60, "peaks outlive the graph")
        check(AppLocation.needsSetup(URL(fileURLWithPath: "/Volumes/Snegir/Snegir.app"))
              && AppLocation.needsSetup(URL(fileURLWithPath: "/private/var/tmp/AppTranslocation/id/d/Snegir.app"))
              && !AppLocation.needsSetup(URL(fileURLWithPath: "/tmp/project/Snegir.app")), "mounted and translocated apps enter setup")
        check(!AppLocation.installed(URL(fileURLWithPath: "/tmp/Applications/Snegir.app")) &&
              !AppLocation.installed(URL(fileURLWithPath: "/Applications/Other.app")), "no automatic replacement of other paths")
        check(UpdateTransfer.allowed(UpdateFeed.latest) && UpdateTransfer.allowed(URL(string: "https://release-assets.githubusercontent.com/test")), "GitHub release redirects")
        let bad = ["file:///Applications", "http://github.com/", "https://github.com:8081/", "https://user@github.com/",
                   "https://github.com.example.com/", "https://attacker.invalid/", "https://github.com/#path"]
        check(bad.allSatisfy { !UpdateTransfer.allowed(URL(string: $0)) }, "reject untrusted redirect hosts and schemes")

        let signer = P256.Signing.PrivateKey()
        let publicKey = signer.publicKey.x963Representation
        let bytes = Data("test image".utf8)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        func envelope(_ overrides: [String: Any] = [:], corrupt: Bool = false) throws -> Data {
            var fields: [String: Any] = ["format": 1, "bundle": "app.snegir.mac", "version": next.description,
                                         "bytes": bytes.count, "sha256": digest]
            fields.merge(overrides) { $1 }
            var data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            let signature = try signer.signature(for: data).derRepresentation
            if corrupt { data.append(32) }
            return try JSONSerialization.data(withJSONObject: ["signature": signature.base64EncodedString(), "payload": data.base64EncodedString()])
        }
        let raw = try envelope()
        let files = ReleaseFiles(version: next, imageBytes: bytes.count, manifestBytes: raw.count)
        func release(_ tag: String = "v1.2.10", image: String? = nil, draft: Bool = false, beta: Bool = false,
                     count: Int? = nil, missing: Bool = false, duplicate: Bool = false) throws -> Data {
            let app: [String: Any] = ["name": "Snegir.dmg", "size": count ?? bytes.count, "browser_download_url": image ?? files.imageURL.absoluteString]
            let metadata: [String: Any] = ["name": "Snegir.update.json", "size": raw.count, "browser_download_url": files.manifestURL.absoluteString]
            let assets = missing ? [app] : duplicate ? [app, metadata, app] : [app, metadata]
            return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "draft": draft, "prerelease": beta, "assets": assets])
        }
        let good = try release()
        check(try UpdateFeed.newer(good, than: one)?.version == next, "recognize a newer release")
        check(try UpdateFeed.newer(good, than: next) == nil && UpdateFeed.newer(release("v1.2.3", missing: true), than: one) == nil, "old releases need no manifest")
        for input in try [release(draft: true), release(beta: true), release(image: "https://example.org/update"),
                          release(count: 0), release(count: UpdateFeed.imageLimit + 1), release(missing: true),
                          release(duplicate: true), release("1.2.10"), release("v1.2.10-beta"), Data()] {
            do { _ = try UpdateFeed.newer(input, than: one); check(false, "unsafe release") }
            catch { check(true, "invalid release rejected") }
        }
        let offer = try UpdateFeed.verify(raw, files: files, current: one, key: publicKey)
        try offer.verify(bytes)
        let cache = try JSONEncoder().encode(SavedOffer(offer))
        let saved = try JSONDecoder().decode(SavedOffer.self, from: cache)
        check(try saved.restore(current: one, key: publicKey).files.version == next, "restore only verified offers")
        check((try? saved.restore(current: next, key: publicKey)) == nil, "no replay once installed")
        check((try? saved.restore(current: one, key: P256.Signing.PrivateKey().publicKey.x963Representation)) == nil, "reject an unknown signing key")
        check((try? offer.verify(Data("test imagE".utf8))) == nil && (try? offer.verify(Data())) == nil, "changed or truncated image rejected before mount")
        for data in try [envelope(["bundle": "app.other"]), envelope(["version": "2.0.0"]), envelope(["format": 2]),
                         envelope(["bytes": 1]), envelope(["sha256": String(repeating: "x", count: 64)]),
                         envelope(corrupt: true), Data("{}".utf8)] {
            let f = ReleaseFiles(version: next, imageBytes: bytes.count, manifestBytes: data.count)
            check((try? UpdateFeed.verify(data, files: f, current: one, key: publicKey)) == nil, "reject mismatched or forged metadata")
        }
    }

    /// Holds up the main thread on purpose.
    private static var stalled = 0
    @inline(never) private static func stall(_ s: Double) { Thread.sleep(forTimeInterval: s); stalled += 1 }

    static func run() -> Bool {
        TemporaryProfile.run(checkAll)
    }

    private static func checkAll() -> Bool {
        var failed = 0, passed = 0
        func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed += 1; print("FAIL", name) } }
        func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 4) {
            let deadline = Date().addingTimeInterval(timeout)
            while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
        }

        do { try updateTests(check) } catch { check(false, "update fixture: \(error)") }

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

        // Fake registrations let us test hotkey conflicts without taking a real shortcut.
        var conflict = true
        var attempts: [KeyCombo] = [], released: [KeyCombo] = [], eventIDs: [UInt32] = []
        let keys = Hotkeys { combo, id in
            eventIDs.append(id)
            attempts.append(combo)
            if combo == .history && conflict { return nil }
            return { released.append(combo) }
        }
        let snapKey = Snap.defaultHotkeys[.left]!
        let bindings: [(KeyCombo, () -> Void)] = [(.history, {}), (snapKey, {})]
        check(!keys.historyRegistered, "a shortcut is not advertised before registration")
        keys.set(bindings)
        check(!keys.historyRegistered && keys.historyUnavailable && keys.failed == [.history], "a busy history shortcut is reported")
        conflict = false
        keys.set(bindings)
        check(keys.historyRegistered && keys.failed.isEmpty && attempts == [.history, snapKey, .history] && released.isEmpty, "the history shortcut recovers without releasing active window bindings")
        keys.set(bindings)
        check(attempts.count == 3 && released.isEmpty, "unrelated preferences leave successful shortcuts alone")
        keys.set([])
        check(Set(released) == Set([.history, snapKey]) && released.count == 2, "the last two bindings release exactly once")

        var fired = 0
        let firstRecorder = UUID(), secondRecorder = UUID()
        keys.set([(.history, { fired += 1 })])
        let retired = eventIDs.last!
        keys.beginRecording(firstRecorder)
        keys.beginRecording(secondRecorder)
        keys.set([(.history, { fired += 2 })])
        keys.endRecording(firstRecorder)
        check(!keys.historyRegistered && keys.recording == secondRecorder && attempts.count == 4, "a previous recorder cannot restore bindings during a later recording")
        keys.endRecording()
        keys.trigger(retired)
        check(fired == 0 && keys.recording == nil && attempts.count == 5, "leaving settings restores the hotkey and ignores events from the retired binding")
        keys.trigger(eventIDs.last!)
        check(fired == 2 && keys.historyRegistered && !keys.historyUnavailable, "the new hotkey uses the current action")
        keys.set([])

        // Clipboard
        check(ClipKind.guess("https://") == .text, "a URL with no host is plain text")
        check(ClipKind.guess("https://example.com/a?b=1") == .link, "link")
        check(ClipKind.guess("#E5443B") == .color, "colour")
        check(ClipKind.guess("func a() {\n  return 1;\n}") == .code, "code")
        check(ClipKind.guess("Купить молоко; хлеб") == .text, "text")
        check(ClipStore.looksLikeCard("4242 4242 4242 4242"), "card number skipped")
        check(ClipStore.looksLikeCard("4242\u{00A0}4242\u{202F}4242 4242"), "cards with non-breaking spaces are skipped")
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
        let sheet = Store.folder.appendingPathComponent("sheet.png")
        let page = NSImage(size: CGSize(width: 600, height: 160), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            ("Снегирь ест рябину" as NSString).draw(at: CGPoint(x: 30, y: 90), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            ("Meeting on Thursday" as NSString).draw(at: CGPoint(x: 30, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            return true
        }
        try? page.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])?.write(to: sheet)
        var retries = Reading.Retries()
        let delayed = UUID(), deleted = UUID(), newer = UUID()
        check(retries.record(.timeout, for: delayed) && !retries.canRead(delayed) && retries.canRead(newer), "OCR timeout does not delay other images")
        check(retries.progress(delayed) == .waiting && retries.progress(newer) == .queued,
              "a timeout has a different preview from an image still waiting its turn")
        check(retries.resume(delayed) && retries.canRead(delayed) && !retries.resume(delayed), "one delayed retry after Vision timeout")
        check(!retries.record(.timeout, for: delayed) && !retries.canRead(delayed), "no endless OCR retries")
        _ = retries.record(.timeout, for: deleted)
        retries.remove(deleted)
        check(!retries.resume(deleted) && !retries.record(.failed, for: newer) && !retries.canRead(newer), "no OCR retries for missing or broken images")
        check(retries.progress(delayed) == .failed && retries.progress(newer) == .failed,
              "a final failure can be retried explicitly from the preview")
        let cancelled = Reading.Worker(UUID())
        cancelled.cancel()
        check(cancelled.attempt(in: sheet) == nil, "a cancelled request never starts recognition")
        let found = Reading.words(in: sheet)
        check(found?.contains("рябину") == true && found?.contains("Thursday") == true, "text in a picture is read: \(found ?? "failed")")
        check(Reading.words(in: URL(fileURLWithPath: "/nowhere.png")) == nil, "a failure is not taken for a picture without words")

        // Permission after an update
        check(Access.outdated(trusted: false, build: "b", last: "a") && !Access.outdated(trusted: true, build: "b", last: "a"), "an old permission is noticed")
        check(!Access.outdated(trusted: false, build: "b", last: "b") && !Access.outdated(trusted: false, build: "b", last: nil), "switched off by hand or never given is something else")
        if Access.appControls {
            let control = Access()
            control.control = ControlAccess(system: false, any: false, posts: false)
            control.compareGrant(String(repeating: "a", count: 40))
            check(control.reviewBuild && !control.accessibility && !control.outdated,
                  "a previous grant offers manual review without granting or resetting access")
            control.control = ControlAccess(system: false, any: true, posts: false)
            check(!control.reviewBuild && !control.accessibility, "a limited grant is never described as outdated")
            control.control = ControlAccess(system: true, any: true, posts: true)
            check(!control.reviewBuild && control.accessibility, "a current grant clears the review hint")
        }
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
        check(![CGPoint(x: 500, y: 8), CGPoint(x: 590, y: 210), CGPoint(x: 618, y: 110)].contains { NotchState.isAirDrop($0) }, "the toolbar and padding are not AirDrop targets")
        check(NotchState.shelf(adding: ["b", "b", "c"], to: ["a", "b"]) == ["b", "c", "a"], "shelf removes duplicates in the same drop and keeps the new order")
        check(NotchState.shelf(adding: (0...39).map(String.init), to: []).count == 30, "shelf holds at most thirty distinct paths")
        var reduced = Settings()
        reduced.notices = false; reduced.clipboard = false
        check(NotchTab.visible(reduced) == [.home, .timer, .shelf, .notes], "disabled tabs have no active button")
        reduced.pad = false; reduced.levelKeys = false; reduced.windows = false
        check(!reduced.needsInput, "idle settings do not keep starting the input tap")

        // Clipboard reading, on a private pasteboard
        let cs = ClipStore.shared
        check(cs.items.isEmpty, "the test clipboard starts with an empty history")
        check(cs.board.name != .general, "the scratch profile never uses the user's clipboard")
        // Exercise the real worker with a synthetic file in the disposable profile.
        let originalBoard = cs.board.changeCount
        let picture = Clip(kind: .image, image: "pending-test.png")
        cs.start()
        cs.add(picture)
        let pendingRead = cs.reading
        check(cs.progress(picture) == .reading, "OCR in progress is visible while the UI stays responsive")
        cs.paused = true
        check(cs.reading == nil && pendingRead?.cancelled == true && cs.progress(picture) == .paused,
              "pausing history cancels active recognition immediately")
        cs.paused = false
        let runningRead = cs.reading
        Store.shared.s.readImages = false
        cs.readPictures()
        check(cs.reading == nil && runningRead?.cancelled == true && cs.progress(picture) == .off,
              "switching off text recognition cancels the worker without stopping the clipboard")
        Store.shared.s.readImages = true
        cs.readPictures()
        waitFor({ cs.progress(picture) == .failed }, timeout: 8)
        check(cs.progress(picture) == .failed && cs.items.first?.words == nil,
              "a missing file does not masquerade as an image without text")
        try? FileManager.default.copyItem(at: sheet, to: Store.folder.appendingPathComponent("clips/pending-test.png"))
        cs.retryReading(picture)
        check(cs.progress(picture) == .reading, "manual OCR retry starts after a file becomes available")
        waitFor({ cs.items.first?.words != nil }, timeout: Double(Reading.limit) + 5)
        check(cs.items.first?.words == found && cs.items.first?.words != nil && cs.board.changeCount == originalBoard,
              "only the current OCR result reaches history and never changes the pasteboard")
        let toRemove = Clip(kind: .image, image: "remove-test.png")
        cs.add(toRemove)
        let removing = cs.reading
        cs.delete(toRemove)
        check(removing?.cancelled == true && cs.reading == nil, "deleting the active image cancels its worker")
        let activeImage = Clip(kind: .image, image: "active.png")
        let queuedImage = Clip(kind: .image, image: "queued.png")
        let newestImage = Clip(kind: .image, image: "newest.png")
        cs.add(activeImage)
        cs.add(queuedImage)
        cs.add(newestImage)
        cs.retryReading(queuedImage)
        check(cs.reading?.id == activeImage.id && cs.priority == queuedImage.id && cs.progress(queuedImage) == .queued,
              "an explicit priority waits for the current recognition job")
        cs.delete(activeImage)
        check(cs.reading?.id == queuedImage.id && cs.priority == nil, "the requested image goes before a newer one")
        cs.delete(queuedImage)
        check(cs.reading?.id == newestImage.id, "deleting the priority image resumes the queue")
        cs.clear()
        check(cs.reading == nil && cs.priority == nil, "clear leaves no pending recognition")
        check(cs.progress(Clip(kind: .image, words: "")) == .empty, "an empty result is distinct from a failure")
        cs.stop()
        workflowTests(check)
        func put(_ f: (NSPasteboard) -> Void) { cs.board.clearContents(); f(cs.board); cs.poll(wait: true) }
        cs.poll(wait: true)
        Store.shared.s.clipboard = false
        put { $0.setString("after switch off", forType: .string) }
        check(cs.items.isEmpty, "turning off clipboard history takes effect before the delayed settings save")
        Store.shared.s.clipboard = true
        cs.clear()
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
        check(NotchState.shared.flash?.text == tr("Скопировано"), "copy feedback never shows private contents")
        cs.poll(wait: true)
        check(cs.board.string(forType: .string) == "первая" && cs.items.count == 4, "own copies are not recorded")
        cs.copy(Clip(kind: .image, image: "unavailable.png"))
        check(cs.board.string(forType: .string) == "первая", "a missing picture cannot erase the pasteboard")
        cs.board.clearContents()
        cs.board.setString("pause race", forType: .string)
        cs.poll()
        cs.paused = true
        cs.paused = false
        cs.board.clearContents()
        cs.board.setString("stop race", forType: .string)
        cs.poll()
        cs.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        check(cs.items.count == 4, "pausing or stopping invalidates a pending read")
        for item in cs.items where item.text == "pause race" || item.text == "stop race" { cs.delete(item) }

        // Moving between categories and hovering must keep the preview and paste target together.
        let panel = ClipPanelState()
        let unchanged = cs.board.changeCount
        panel.hover(3)
        check(panel.index == 3 && panel.list.dropFirst(panel.index).first?.kind == .link && cs.board.changeCount == unchanged, "hover selects a row without writing to the pasteboard")
        panel.kind = .link
        check(panel.index == 0 && panel.list.map(\.text) == ["https://a.com"], "the links filter selects its first result")
        panel.kind = .text
        check(panel.list.map(\.text) == ["первая"] && panel.matches(.link).count == 1, "changing the filter changes the row at the same index")
        panel.kind = .color
        panel.hover(1)
        check(panel.list.isEmpty && panel.index == 0, "an empty filter cannot select a stale row")
        panel.kind = nil
        panel.query = "https"
        check(panel.matches(.text).isEmpty && panel.list.count == 1, "category counts follow the search")
        panel.reset()
        panel.hover(1); panel.move(1)
        check(panel.index == 2 && panel.list.dropFirst(panel.index).first?.kind == .text, "arrow keys continue from the hovered row")
        let toPin = panel.selected?.id
        panel.togglePin()
        check(panel.index == 0 && panel.selected?.id == toPin && panel.selected?.pinned == true, "pinning keeps the preview and paste target together")
        panel.togglePin()
        check(panel.index == 2 && panel.selected?.id == toPin && panel.selected?.pinned == false, "unpinning restores the position and selection")
        panel.presented = false
        panel.hover(0)
        check(panel.index == 2, "a hidden panel ignores the mouse")
        put { $0.setString("https://example.org/test", forType: .URL) }
        check(cs.items.first?.kind == .link && cs.items.first?.text == "https://example.org/test", "a URL without a plain text item is kept")
        cs.clear()
        // Clearing and then writing does not advance the pasteboard's count twice.
        cs.board.clearContents()
        let emptyChange = cs.board.changeCount
        cs.poll(wait: true)
        cs.board.setString("delayed value", forType: .string)
        cs.poll(wait: true)
        check(cs.board.changeCount == emptyChange && cs.items.first?.text == "delayed value", "a late writer can fill an empty pasteboard with the same change count")
        cs.clear()
        func fragments(_ values: [String], concealed: Bool = false) {
            let parts = values.map { value in
                let item = NSPasteboardItem()
                item.setString(value, forType: .string)
                return item
            }
            if concealed { parts.last?.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")) }
            put { $0.writeObjects(parts) }
        }
        let pieces = ["   первый 🐦  ", "line two\nline three", "last "]
        fragments(pieces)
        check(cs.items.count == 1 && cs.items.first?.text == pieces.joined(separator: "\n"), "multi-selection keeps all text fragments and spacing")
        cs.clear()
        fragments(["first", "private"], concealed: true)
        fragments(["first", "4242 4242 4242 4242"])
        check(cs.items.isEmpty, "a protected second fragment never saves a partial or sensitive selection")
        fragments(["4242", "4242", "4242", "4242"])
        check(cs.items.isEmpty, "a card copied as separate selection fragments stays out of the history")
        cs.clear()
        cs.board.clearContents()
        cs.board.setString("last before quit", forType: .string)
        cs.poll()
        cs.finish()
        let onDisk = try? Data(contentsOf: Store.folder.appendingPathComponent("clips/clips.json"))
        check(onDisk.flatMap { try? JSONDecoder().decode([Clip].self, from: $0) }?.first?.text == "last before quit", "quitting waits for classification as well as disk writes")
        cs.clear()
        cs.board.clearContents()
        cs.board.setString("discard in flight", forType: .string)
        cs.poll()
        cs.clear()
        cs.finish()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        check(cs.items.isEmpty, "clearing in-flight reads leaves no copy after the writer drains")
        cs.add(Clip(kind: .text, text: "selected"))
        cs.add(Clip(kind: .text, text: "above"))
        let browsing = ClipPanelState()
        browsing.hover(1)
        let watched = browsing.selected?.id
        cs.add(Clip(kind: .text, text: "arrived"))
        check(browsing.selected?.text == "selected" && browsing.index == 2, "a new copy keeps the preview on the explicitly chosen row")
        cs.add(Clip(kind: .text, text: "selected"))
        check(browsing.selected?.id == watched && browsing.index == 0, "recopying the selected text keeps its identity as it moves up")
        browsing.reset()
        cs.add(Clip(kind: .text, text: "newest"))
        check(browsing.selected?.text == "newest", "opening a fresh list follows the newest copy")
        cs.clear()
        let fullCopy = " \n" + String(repeating: "строка 🐦 123\n", count: 50_000) + "КОНЕЦ\n  "
        put { $0.setString(fullCopy, forType: .string) }
        cs.finish()
        let saved = try? Data(contentsOf: Store.folder.appendingPathComponent("clips/clips.json"))
        let restored = saved.flatMap { try? JSONDecoder().decode([Clip].self, from: $0) }?.first
        check(fullCopy.utf8.count > 1_000_000 && restored?.text == fullCopy, "a large copy survives saving and loading, including the end")
        cs.board.clearContents()
        if let restored { cs.copy(restored) }
        check(cs.board.string(forType: .string) == fullCopy, "a large copy pastes in full with its whitespace")
        let editing = ClipPanelState()
        editing.source = Clip(kind: .text, text: fullCopy)
        check(editing.transforms.isEmpty, "a long transformation returns to the UI before computing results")
        editing.reset()
        editing.source = Clip(kind: .text, text: "fresh value")
        waitFor { !editing.transforms.isEmpty }
        check(editing.transforms.first(where: { $0.0 == .upper })?.1 == "FRESH VALUE", "cancelling a long transform lets a new one start immediately")
        let longInput = String(repeating: "abc", count: 40_000)
        editing.source = Clip(kind: .text, text: longInput)
        waitFor { editing.transforms.contains(where: { $0.0 == .upper }) }
        check(editing.transforms.first(where: { $0.0 == .upper })?.1 == longInput.uppercased(), "a finished transform contains the whole copy and never a previous result")
        editing.reset()
        check(editing.transforms.isEmpty, "closing the panel discards transformations")
        let preview = ClipTextView(frame: .zero)
        let unbroken = String(repeating: "z", count: 4095) + "🐦" + String(repeating: "а", count: 9200) + "\nEND"
        preview.show(unbroken)
        func selectedText(_ r: NSRange) -> String? {
            preview.setSelectedRange(r)
            cs.board.clearContents()
            guard preview.writeSelection(to: cs.board, types: preview.writablePasteboardTypes) else { return nil }
            return cs.board.string(forType: .string)
        }
        check(preview.string.hasSuffix("\nEND") && selectedText(NSRange(location: 0, length: (preview.string as NSString).length)) == unbroken, "preview wraps never change the copied text")
        check(selectedText(NSRange(location: 4094, length: 5)) == "z🐦а", "a partial selection across a preview wrap preserves the emoji")
        preview.show("short\ntext")
        check(selectedText(NSRange(location: 0, length: 10)) == "short\ntext", "a different preview forgets the old wraps")
        cs.clear()
        put { $0.setString(String(repeating: "a", count: ClipStore.textLimit + 1), forType: .string) }
        check(cs.textTooLarge && cs.items.isEmpty, "a copy over the limit is flagged, never truncated")
        put { $0.setString("next", forType: .string) }
        check(!cs.textTooLarge && cs.items.first?.text == "next", "the next copy clears the size warning")
        let originalLimit = Store.shared.s.historyLimit
        Store.shared.s.historyLimit = 20
        if let first = cs.items.first { cs.pin(first) }
        for i in 1...21 { cs.add(Clip(kind: .text, text: "entry \(i)")) }
        check(cs.items.count == 21 && cs.items.last?.pinned == true && !cs.items.contains { $0.text == "entry 1" }, "pinned copies do not consume the ordinary history limit")
        if let pinned = cs.items.last { cs.pin(pinned) }
        Store.shared.s.historyLimit = originalLimit
        cs.clear()
        cs.finish()
        // Exercise a real filesystem notification and a private pasteboard. Never capture this Mac's screen.
        let shots = Store.folder.appendingPathComponent("Fake Desktop", isDirectory: true)
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let sample = (try? Data(contentsOf: sheet)) ?? Data()
        func writeShot(_ name: String, marked: Bool = true) -> URL {
            let url = shots.appendingPathComponent(name + ".png")
            try? sample.write(to: url)
            if marked {
                let marker = (try? PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)) ?? Data()
                _ = marker.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0) }
            }
            return url
        }
        let screenCopy = ScreenshotCopy.shared
        let beforeShot = cs.board.changeCount
        screenCopy.trigger(in: nil, at: Date())
        check(screenCopy.outcome == .destination, "a non-file screenshot destination has a visible explanation")
        screenCopy.begin(in: shots)
        check(screenCopy.outcome == .waiting, "the thumbnail wait has a status")
        _ = writeShot("ordinary", marked: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        check(cs.board.changeCount == beforeShot && cs.items.isEmpty, "ordinary images in the target folder are ignored")
        let image = writeShot("saved")
        waitFor { !cs.items.isEmpty }
        check(!sample.isEmpty && cs.board.data(forType: .png) == sample && (try? Data(contentsOf: image)) == sample, "a new screenshot goes to the pasteboard and the original file stays intact")
        cs.poll(wait: true)
        check(cs.items.count == 1 && cs.items.first?.kind == .image, "a copied screenshot is recorded once")
        check(screenCopy.outcome == .copied, "the screenshot status confirms a completed copy")
        check(ScreenshotCopy.picture(image, since: Date().addingTimeInterval(1)) == nil, "previous screenshots cannot be imported")
        let unmarked = writeShot("not-a-capture", marked: false)
        let flag = try! PropertyListSerialization.data(fromPropertyList: false, format: .binary, options: 0)
        _ = flag.withUnsafeBytes { setxattr(unmarked.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0) }
        check(ScreenshotCopy.picture(unmarked, since: .distantPast) == nil, "a false screenshot marker is not a capture")
        let link = shots.appendingPathComponent("link.png")
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        check(ScreenshotCopy.picture(link, since: .distantPast) == nil, "symbolic links are never loaded as screenshots")
        screenCopy.begin(in: shots)
        cs.board.clearContents(); cs.board.setString("later", forType: .string)
        _ = writeShot("late")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        check(cs.board.string(forType: .string) == "later" && cs.items.count == 1, "a delayed thumbnail never overwrites a newer copy")
        check(screenCopy.outcome == .superseded, "a newer copy explains why the screenshot was skipped")
        screenCopy.stop()
        screenCopy.begin(in: shots)
        cs.paused = true
        _ = writeShot("paused")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(cs.board.string(forType: .string) == "later", "pausing cancels a pending screenshot")
        cs.paused = false
        cs.clear()
        // With no floating thumbnail, the file can be ready before the app gets CPU time.
        let shortcut = Date()
        _ = writeShot("fast")
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        screenCopy.begin(in: shots, at: shortcut)
        waitFor { !cs.items.isEmpty }
        check(cs.board.data(forType: .png) == sample && cs.items.count == 1, "a screenshot saved before the main queue catches up is still copied")
        screenCopy.stop()
        cs.clear()
        let noHistory = Date()
        _ = writeShot("fast-on-live-volume")
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        screenCopy.begin(in: shots, at: noHistory, replay: false)
        waitFor { !cs.items.isEmpty }
        check(cs.items.count == 1 && cs.board.data(forType: .png) == sample && screenCopy.outcome == .copied,
              "a file saved before a live-only stream starts is recovered exactly once")
        cs.clear()
        let small = NSBitmapImageRep(data: dot.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        func metadata(_ name: String, _ value: Any, on url: URL) {
            let data = try! PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            _ = data.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:" + name, $0.baseAddress, $0.count, 0, 0) }
        }
        let region = writeShot("region")
        metadata("kMDItemScreenCaptureType", "selection", on: region)
        check(ScreenshotCopy.picture(region, since: .distantPast) == nil, "an area capture cannot fulfil a full-screen request")
        metadata("kMDItemScreenCaptureType", "window", on: region)
        check(ScreenshotCopy.picture(region, since: .distantPast) == nil, "a window capture cannot fulfil a full-screen request")
        metadata("kMDItemScreenCaptureType", "display", on: region)
        check(ScreenshotCopy.picture(region, since: .distantPast)?.png == sample, "a display capture is eligible")
        screenCopy.armNext(in: nil)
        check(screenCopy.outcome == .destination, "manual screenshot copy needs a file destination")
        screenCopy.armNext(in: shots)
        check(screenCopy.armed, "an explicit one-shot request needs no global keyboard listener")
        screenCopy.stop()
        _ = writeShot("cancelled-manual")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        check(cs.items.isEmpty && !screenCopy.armed, "cancelled one-shot requests do not copy later pictures")
        screenCopy.armNext(in: shots)
        cs.board.clearContents(); cs.board.setString("keep new copy", forType: .string)
        _ = writeShot("manual-superseded")
        waitFor { screenCopy.outcome == .superseded }
        check(cs.board.string(forType: .string) == "keep new copy" && cs.items.isEmpty && screenCopy.outcome == .superseded,
              "a manual request respects a newer copy")
        screenCopy.armNext(in: shots)
        screenCopy.trigger(in: shots, at: Date())
        _ = writeShot("manual-ignored", marked: false)
        let single = writeShot("manual-display")
        waitFor { screenCopy.outcome == .copied }
        _ = writeShot("manual-second")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        check(!screenCopy.armed && screenCopy.outcome == .copied && cs.items.count == 1
              && cs.board.data(forType: .png) == sample && (try? Data(contentsOf: single)) == sample,
              "manual copy consumes one full-screen file, leaves it on disk and never arms twice")
        cs.clear()
        cs.paused = true
        screenCopy.armNext(in: shots)
        check(!screenCopy.armed, "an explicit request cannot override a paused clipboard")
        cs.paused = false
        func writeSmall(_ name: String) -> URL {
            let url = shots.appendingPathComponent(name + ".png")
            try? small.write(to: url, options: .atomic)
            metadata("kMDItemIsScreenCapture", true, on: url)
            return url
        }
        func storedImages() -> [Data] {
            cs.items.compactMap { clip in
                guard let name = clip.image else { return nil }
                return try? Data(contentsOf: Store.folder.appendingPathComponent("clips").appendingPathComponent(name))
            }
        }
        // Two shortcuts before either thumbnail has disappeared.
        screenCopy.begin(in: shots)
        screenCopy.begin(in: shots)
        let firstFile = writeShot("burst1")
        waitFor { cs.items.count == 1 }
        metadata("kMDItemIsScreenCapture", true, on: firstFile)
        _ = writeSmall("burst2")
        waitFor({ cs.items.count == 2 }, timeout: 2)
        check(storedImages() == [small, sample] && cs.board.data(forType: .png) == small, "two overlapping full-screen shortcuts keep both images without duplicates")
        screenCopy.stop()
        cs.clear()
        // The first file is older, but its metadata arrives after the second copy.
        screenCopy.begin(in: shots)
        let earlier = writeShot("late-flag", marked: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        screenCopy.begin(in: shots)
        _ = writeSmall("newer")
        waitFor { cs.items.count == 1 }
        metadata("kMDItemIsScreenCapture", true, on: earlier)
        waitFor({ cs.items.count == 2 }, timeout: 2)
        check(storedImages() == [small, sample] && cs.board.data(forType: .png) == small, "late metadata backfills an earlier screenshot without replacing a newer one")
        screenCopy.stop()
        cs.clear()
        screenCopy.begin(in: shots)
        screenCopy.begin(in: shots)
        _ = writeShot("first-before-text")
        waitFor { cs.items.count == 1 }
        cs.board.clearContents()
        cs.board.setString("manual change", forType: .string)
        _ = writeSmall("after-text")
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        check(cs.items.count == 1 && cs.board.string(forType: .string) == "manual change", "a manual copy wins over the rest of a burst")
        screenCopy.stop()
        cs.clear()

        // Trackpad, with made-up fingers
        var did: [String] = []
        Run.intercept = { did.append($0) }
        var knocks: [Haptic.Kind] = []
        Haptic.intercept = { knocks.append($0) }
        Store.shared.s.showPad = false
        let pad = PadEngine()
        pad.side.presentsWindow = false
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
        let bar = SideBar(), lk = LevelKeys(side: bar, observeDevices: false)
        bar.presentsWindow = false
        var moved: [Float] = []
        Levels.intercept = { moved.append($1) }
        lk.read = { done in DispatchQueue.main.async { done([.volume: 0.5, .brightness: 0.5]) } }
        LevelKeys.able.withLock { $0 = [.volume] }
        check(lk.take(media(0)) && lk.take(media(0)) && lk.take(media(0, down: false)), "macOS does not see the key")
        check(!lk.take(media(2)), "a level we cannot change stays with macOS")
        waitFor { moved.count >= 2 && bar.visible }
        check(moved == [0.5625, 0.625] && bar.visible, "two presses, two steps, our bar: \(moved)")
        waitFor { !bar.visible }
        check(!bar.visible, "the bar leaves after the key")
        // The mouse on the bar
        moved = []
        lk.press(.turn(.volume, up: true, fine: false))
        waitFor { bar.visible }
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
        waitFor { !bar.visible }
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
        state.copied()
        ns.add(hi, seconds: 0.2)
        check(state.live == .notice, "an incoming banner takes priority over a copy confirmation")
        var again = hi; again.id = "2"
        ns.add(again, seconds: 0.2)
        check(ns.items.count == 1 && ns.fresh?.id == "2" && ns.unread == 1, "the same banner in a stack is not a second one")
        state.copied()
        check(state.live == .notice, "a clipboard confirmation never covers a notification")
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
        ns.add(hi)
        ns.seen()
        var update = hi
        update.id = "progress"; update.body = "50%"
        ns.add(update)
        update.body = "100%"
        ns.add(update)
        check(ns.items.count == 2 && ns.items.first?.body == "100%" && ns.unread == 1, "a banner update has one identity and one unread badge")
        ns.remove(update)
        check(ns.items.count == 1 && ns.unread == 0 && ns.fresh == nil, "removing the only unread banner keeps older read messages without a badge or a preview")
        ns.clear()
        ns.add(hi)
        Answer.shared.words = "draft"
        ns.add(again)
        check(ns.fresh?.id == hi.id && Answer.shared.words == "draft", "a duplicate banner with a new identifier cannot retarget a draft")
        Answer.shared.reset()
        ns.clear()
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
        ClipStore.shared.finish()

        // The journal
        var session = Journal.Sums()
        for i in 1...115 {
            session.record(Journal.Freeze(date: Date(), seconds: 0.3, ours: i <= 64, place: "event \(i)"))
        }
        check(session.freezeCount == 115 && session.ownFreezeCount == 64, "counts include freezes that left the recent history")
        check(session.freezes.count == 100 && session.freezes.first?.place == "event 16" && session.freezes.last?.place == "event 115", "only the last 100 freezes stay in memory")
        let summary = Health.journal(session)
        check(summary.contains("freezes: 115\n") && summary.contains("event 104\n") && !summary.contains("event 103\n") && summary.hasSuffix("event 115"), "the report totals the whole session and lists its last twelve freezes")
        Journal.note("secret"); _ = Journal.time("nothing") { 1 }
        check(!Journal.running && !FileManager.default.fileExists(atPath: Journal.folder.path) && Journal.now.counts.isEmpty, "switched off, the journal writes nothing")
        try? FileManager.default.createDirectory(at: Journal.folder, withIntermediateDirectories: true)
        for d in 10...19 { try? Data("x".utf8).write(to: Journal.folder.appendingPathComponent("2020-01-\(d).txt")) }
        Journal.shared.check(true)
        let lateOCR = Journal.began("clip.words", slow: 10)
        Journal.shared.check(false)
        Journal.shared.check(true)
        lateOCR(true)
        check(Journal.now.counts["clip.words"] == nil, "a background task cannot leak into a later journal session")
        check(Journal.now.freezeCount == 0 && Journal.now.ownFreezeCount == 0, "a new journal starts with zero freezes")
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        // A busy Mac may really hold this up for a moment, but never that long and not in that function.
        let calm = Journal.now.freezes.filter { $0.seconds > 0.6 || $0.place.contains("stall") }.count
        Journal.step("a test")
        stall(0.9)
        // Resolving symbols may take longer than the stall on a busy Mac.
        waitFor({ Journal.now.freezes.contains(where: { $0.place.contains("stall") }) }, timeout: 12)
        let caught = Journal.now.freezes.last { $0.place.contains("stall") }
        check(calm == 0 && caught.map { $0.ours && $0.seconds > 0.6 && $0.seconds < 3 && $0.place.contains("after: a test") && $0.place.contains("worked ") } ?? false, "a freeze is caught with its place: \(Journal.now.freezes)")
        for duration in [53.83, 0.28, 0.25] { Journal.took("clip.words", duration, slow: 10) }
        let report = Health.shared.report
        check(report.contains("clip.words: 3 times, average 18.12 s, worst 53.83 s, last 250 ms") && report.contains("background OCR"),
              "a cold OCR run shows its mean, maximum and last duration separately from UI freezes")
        check(report.contains("global input") && report.contains("⌘⇧3") && report.contains("⌃⌘V"),
              "the report separates keyboard monitoring from registered history shortcuts")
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
        func settle() {
            var drained = false
            DispatchQueue.main.async { drained = true }
            waitFor { drained }
        }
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
        for _ in 0..<2 {
            flags(left); flags(left | 0x20000)
            typed = ProcessInfo.processInfo.systemUptime
            Thread.sleep(forTimeInterval: 0.01)
            flags(left); flags(0x100)
        }
        settle()
        check(opened == 1, "releasing shift before command after screenshots is not a double tap")
        gate.withLock { $0.used = true }
        flags(left); flags(0x100); flags(left); flags(0x100); settle()
        check(opened == 2, "using the right-command trackpad does not disable left-command double taps")
        flags(left); flags(0x100)
        Thread.sleep(forTimeInterval: 0.01)
        typed = ProcessInfo.processInfo.systemUptime
        Thread.sleep(forTimeInterval: 0.01)
        flags(left); flags(0x100); settle()
        check(opened == 2, "a keystroke between command taps breaks the double tap")
        flags(right); flags(right | 0x20000)
        _ = input.handle(.keyDown, key)
        flags(right); settle()
        check(!pad.held && !gate.withLock { $0.held }, "releasing shift after a shortcut cannot restart the trackpad while command is still held")
        flags(0x100); settle()
        Run.openClipboard = {}
        var screenshots = 0
        Run.screenshot = { _ in screenshots += 1 }
        let shotKey = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_3), keyDown: true)!
        flags(left); flags(left | 0x20000)
        shotKey.flags = [.maskCommand, .maskShift]
        check(armed() && !input.handle(.keyDown, shotKey) && shotKey.flags == [.maskCommand, .maskShift], "the system receives the original screenshot chord")
        shotKey.flags.insert(.maskControl)
        check(!input.handle(.keyDown, shotKey), "control-shift-command-3 remains a native clipboard shortcut")
        flags(0x100); settle()
        check(screenshots == 1, "only the file-producing screenshot shortcut arms copying")
        gate.withLock { $0.rules.copyScreenshots = false }
        shotKey.flags.remove(.maskControl)
        _ = input.handle(.keyDown, shotKey); settle()
        check(screenshots == 1, "the screenshot switch disables automatic copies")
        Run.screenshot = { _ in }

        var active = Gate()
        var rules = Settings()
        active.rules = Gate.Rules(rules)
        active.held = true; active.drawing = true; active.touch = .control; active.used = true
        active.grabbing = true
        rules.language = "en"
        active.rules = Gate.Rules(rules)
        check(active.held && active.grabbing && active.drawing, "unrelated settings preserve active gestures")
        rules.trigger = .rightOption
        active.rules = Gate.Rules(rules)
        check(!active.held && !active.drawing && active.touch == .none && !active.used && active.grabbing, "a trigger change releases the old trackpad gesture only")
        active.held = true; active.swallowUp = true; active.controlLift = 1
        rules.windows = false; rules.pad = false
        active.rules = Gate.Rules(rules)
        check(!active.busy && active.controlLift == 0, "turning modules off cannot leave an input grab behind")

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
        np.set([Track(title: "old", playing: true, id: 7), Track(title: "new", playing: true, id: 7)])
        check(np.players.count == 1 && np.track?.title == "new", "two updates for one player give a single current row")
        np.stop()
        check(!np.able && !np.waiting && np.track == nil, "stopping music clears stale helper state")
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
        var prompts: [() -> Void] = []
        let flow = Permissions { prompts.append($0) }
        flow.live = false
        flow.askCalendar()
        flow.askCalendar()
        check(flow.busy && prompts.count == 1, "a second press cannot launch a second calendar request")
        flow.stopWaiting()
        flow.askCalendar()
        prompts.first?()
        settle()
        check(flow.busy && prompts.count == 2, "a cancelled response never clears a newer question")
        prompts.last?()
        settle()
        check(!flow.busy && !flow.timedOut, "answering unlocks the permissions page")
        let slow = Permissions(limit: 0.15) { prompts.append($0) }
        slow.live = false
        slow.askCalendar()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(!slow.busy && slow.timedOut, "an unanswered system dialog cannot lock the page")
        prompts.last?()
        settle()
        check(!slow.busy && slow.timedOut, "a late answer does not continue a timed-out sequence")

        // Moving a window of our own through Accessibility
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        MainActor.assumeIsolated {
            let owner = AppDelegate(), menu = NSMenu()
            let currentMenu = NSApp.mainMenu, currentLanguage = Language.current
            let control = Access.shared.control, clipboard = Store.shared.s.clipboard
            let listening = Access.shared.listening
            defer {
                NSApp.mainMenu = currentMenu
                Access.shared.control = control
                Access.shared.listening = listening
                Language.use(currentLanguage)
                Store.shared.s.clipboard = clipboard
            }
            Access.shared.control = ControlAccess(system: false, any: false, posts: false)
            Store.shared.s.clipboard = false
            owner.menuNeedsUpdate(menu)
            check(NSApp.mainMenu === currentMenu, "status menu does not load the edit menu")
            let rendered = menu.items
            owner.menuNeedsUpdate(menu)
            check(rendered.count == menu.items.count && zip(rendered, menu.items).allSatisfy { $0 === $1 },
                  "refreshing identical menu content preserves item identity and pointer selection")
            check(menu.item(withTitle: tr("История буфера"))?.isEnabled == false, "history menu disabled when history is off")
            check(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { item in
                guard let selector = item.action else { return false }
                return item.target === owner && owner.responds(to: selector)
            }, "all status menu actions have live targets")
            Store.shared.s.clipboard = true
            Access.shared.listening = false
            owner.menuNeedsUpdate(menu)
            let oneShot = tr("Скопировать следующий снимок (15 с)")
            check(menu.item(withTitle: oneShot)?.isEnabled == true, "the one-shot action is available without keyboard access")
            if let button = menu.item(withTitle: oneShot) {
                menu.performActionForItem(at: menu.index(of: button))
                owner.menuNeedsUpdate(menu)
                check(screenCopy.armed && menu.item(withTitle: tr("Отменить ожидание снимка")) != nil,
                      "arming in the menu changes the action to cancellation")
                if let cancel = menu.item(withTitle: tr("Отменить ожидание снимка")) {
                    menu.performActionForItem(at: menu.index(of: cancel))
                }
                check(!screenCopy.armed, "the menu cancels a pending shot without touching screen contents")
            }
            Access.shared.control = ControlAccess(system: true, any: true, posts: true)
            Access.shared.listening = true
            owner.menuNeedsUpdate(menu)
            check(menu.item(withTitle: oneShot) == nil, "a working global listener needs no extra screenshot action")
            for lang in ["en", "ru"] {
                Language.use(lang)
                owner.menuNeedsUpdate(menu)
                check(menu.item(withTitle: tr("История буфера"))?.isEnabled == true &&
                      menu.item(withTitle: tr("Проверить обновления…")) != nil, "history and update menu in \(lang)")
                check(menu.item(withTitle: tr("Пауза на 15 минут"))?.isEnabled == true &&
                      menu.item(withTitle: tr("Закрепить остров"))?.isEnabled == true,
                      "quick actions for history privacy and island are available")
                check(menu.items.filter { !$0.isSeparatorItem && $0.action != nil }.allSatisfy { $0.image != nil },
                      "every visible menu action has a valid SF Symbol")
                if let pause = menu.item(withTitle: tr("Пауза на 15 минут")) {
                    menu.performActionForItem(at: menu.index(of: pause))
                    let left = ClipStore.shared.historyPause?.until?.timeIntervalSinceNow ?? 0
                    check((890...901).contains(left), "status menu pauses clipboard capture for fifteen minutes")
                    owner.menuNeedsUpdate(menu)
                    if let resume = menu.item(withTitle: tr("Возобновить историю")) {
                        menu.performActionForItem(at: menu.index(of: resume))
                    }
                    check(!ClipStore.shared.paused, "status menu resumes clipboard capture, including after relocalization")
                }
                owner.ensureEditMenu()
                let first = NSApp.mainMenu
                owner.ensureEditMenu()
                check(first != nil && first === NSApp.mainMenu, "reuse localized edit menu in \(lang)")
                let edit = first?.items.first { $0.submenu?.title == tr("Правка") }?.submenu
                check(edit?.item(withTitle: tr("Вставить"))?.keyEquivalent == "v" &&
                      edit?.item(withTitle: tr("Скопировать"))?.keyEquivalent == "c", "copy and paste shortcuts in \(lang)")
            }
            check(!Updates.shared.enabled, "no updater in an isolated test profile")
        }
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

        // Reading is enough here. Writing the current volume would unmute a muted Mac.
        if let v = Audio.volume { check((0...1).contains(v), "volume in range") } else { print("  volume not adjustable on this output") }
        if let b = Screen.brightness { check((0...1).contains(b), "brightness in range") }

        // Settings survive a round trip, and files from older versions still open
        var s = Settings()
        s.layouts[0].buttons = [.keys(KeyCombo(key: 1, command: true)), .text("x"), .open("/a"), .snap(.left)]
        let data = try! JSONEncoder().encode(s)
        check(Store.decode(data)?.layouts == s.layouts && Store.decode(data)?.hotkeys == s.hotkeys, "settings round trip")
        check(Store.decode(Data(#"{"gap":8}"#.utf8))?.gap == 8, "old settings")
        check(Countdown.text(-0.9) == "0:00" && Countdown.text(-6) == "0:00", "media times never show negative seconds")
        check(Countdown.text(.infinity) == "0:00" && Countdown.text(.nan) == "0:00", "invalid media times are safe")
        check(Track(elapsed: -6, playing: false).elapsed(at: Date()) == 0, "a player's progress never goes below zero")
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
            let cs = ClipPanelState(), cw = window(CGRect(origin: CGPoint(x: 100, y: 100), size: ClipPanel.size), EmptyView(), 5)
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
        let env = ProcessInfo.processInfo.environment
        let names = Set((env["SNEGIR_SHOTS"] ?? "").split(separator: ",").map(String.init))
        let dark = env["SNEGIR_SHOT_THEME"] == "dark"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func shot<V: View>(_ name: String, _ size: CGSize, _ view: V) {
            guard names.isEmpty || names.contains(name) else { return }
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
        Store.shared.s.glass = env["SNEGIR_SHOT_GLASS"] == "1"
        let version = ReleaseVersion.current ?? ReleaseVersion("2.0.1")!
        let steps: [(String, SetupStep)] = [
            ("install", .ready(version, previous: nil)), ("update", .ready(version, previous: ReleaseVersion("2.0.0"))),
            ("installed", .installed), ("error", .failed(.recovery)), ("retry", .failed(.occupied)), ("busy", .copying)
        ]
        for (name, step) in steps {
            shot("setup-" + name, SetupCard.size, SetupCard(step: step, proceed: {}, close: {}))
        }
        let rights = Permissions.shared
        rights.live = false
        Access.shared.control = ControlAccess(system: false, any: false, posts: false)
        rights.players = [.init(id: "com.spotify.client", name: "Spotify", grant: .ask), .init(id: "com.apple.Music", name: "Music", grant: .closed)]
        rights.clipboard = .on; rights.calendar = .off
        for p in Page.allCases {
            Router.shared.page = p
            if p == .health { Store.shared.s.journal = true; Journal.shared.check(true); Journal.took("window.find", 0.165); Journal.took("clip.read", 0.031)
                for seconds in [53.83, 0.28, 0.25] { Journal.took(Journal.pictureText, seconds, slow: 10) }
            }
            shot("settings-" + p.rawValue, CGSize(width: SettingsView.standard.width, height: p == .home || p == .appearance ? SettingsView.standard.height : 1000), SettingsView())
        }
        Router.shared.page = .home
        shot("settings-small", SettingsView.least, SettingsView())
        var colors = ColorPreferences()
        colors.mode = .custom
        colors[.navigation] = TintRGB(0x7199ef)
        colors[.switches] = TintRGB(0x68c6a0)
        colors[.filters] = TintRGB(0x89b5ff)
        colors[.selection] = TintRGB(0x72dbc8)
        colors[.island] = TintRGB(0xb495ff)
        colors[.playback] = TintRGB(0xffb356)
        colors[.volume] = TintRGB(0x75baff)
        colors[.brightness] = TintRGB(0xffbb52)
        colors[.trackpad] = TintRGB(0xa4ecce)
        colors[.window] = TintRGB(0x678dee)
        func custom(_ draw: () -> Void) {
            let initial = Store.shared.s.colors
            Store.shared.s.colors = colors
            defer { Store.shared.s.colors = initial }
            draw()
        }
        custom {
            shot("settings-home-custom", SettingsView.standard, SettingsView())
            Router.shared.page = .appearance
            shot("appearance-custom", SettingsView.standard, SettingsView())
            shot("appearance-small", SettingsView.least, SettingsView())
            Store.shared.s.colors.mode = .system
            shot("appearance-system", SettingsView.standard, SettingsView())
            Router.shared.page = .home
        }
        Router.shared.query = "timer"
        shot("settings-search", SettingsView.standard, SettingsView())
        Router.shared.query = "blank-result"
        shot("settings-empty", SettingsView.least, SettingsView())
        Router.shared.query = ""
        Journal.shared.check(false)
        rights.players = [.init(id: "com.spotify.client", name: "Spotify", grant: .on), .init(id: "com.apple.Music", name: "Music", grant: .on)]; rights.calendar = .on
        Router.shared.page = .access
        if Access.appControls {
            let players = rights.players
            rights.players = []
            shot("settings-access-limited", SettingsView.least, SettingsView())
            Access.shared.compareGrant(String(repeating: "a", count: 40))
            shot("settings-access-update", SettingsView.standard, SettingsView())
            Access.shared.compareGrant(nil)
            rights.players = players
            Access.shared.control = ControlAccess(system: false, any: true, posts: false)
            shot("settings-access-selected", CGSize(width: 920, height: 700), SettingsView())
        }
        Access.shared.control = ControlAccess(system: true, any: true, posts: true)
        shot("settings-access-input", SettingsView.standard, SettingsView())
        Access.shared.listening = true
        shot("settings-access-ready", CGSize(width: 920, height: 1000), SettingsView())
        let st = PadState()
        st.levels = [.volume: 0.45, .brightness: 0.8]
        st.trail = Shape.builtin[0].samples[4].prefix(34).map { CGPoint(x: 0.5 + $0.x * 0.13, y: 0.38 + $0.y * 0.2) }
        st.finger = st.trail.last
        st.commit()
        shot("pad", CGSize(width: 400, height: 250), PadView(state: st))
        custom { shot("pad-custom", CGSize(width: 400, height: 250), PadView(state: st)) }
        let store = ClipStore.shared
        store.add(Clip(kind: .code, text: "func hello() {\n  return 1;\n}", app: "Xcode"))
        store.add(Clip(kind: .color, text: "#E5443B", app: "Figma"))
        store.add(Clip(kind: .link, text: "https://example.com/page?utm_source=x&id=4", app: "Safari"))
        store.add(Clip(kind: .text, text: "Купить снегирю рябины", app: "Заметки"))
        shot("clips", ClipPanel.size, ClipPanelView(state: ClipPanelState(), choose: {}))
        custom {
            shot("clips-custom", ClipPanel.size, ClipPanelView(state: ClipPanelState(), choose: {}))
            Store.shared.s.colors[.filters] = .black
            Store.shared.s.colors[.selection] = .black
            shot("clips-black", ClipPanel.size, ClipPanelView(state: ClipPanelState(), choose: {}))
        }
        let hover = ClipPanelState()
        hover.kind = .link
        shot("clips-links", ClipPanel.size, ClipPanelView(state: hover, choose: {}))
        hover.togglePin()
        hover.kind = nil
        hover.pinnedOnly = true
        hover.acceptsPaste = false
        store.pause(until: Date().addingTimeInterval(900))
        shot("clips-pinned", CGSize(width: 768, height: 485), ClipPanelView(state: hover, choose: {}))
        hover.togglePin()
        shot("clips-empty", ClipPanel.size, ClipPanelView(state: hover, choose: {}))
        store.paused = false
        let log = (0..<120).map { $0 % 9 == 4 ? "" : "17:\($0) строка журнала 🔥 freeze \($0 * 7) ms: some words that are long enough to need a second line here" }.joined(separator: "\n")
        store.add(Clip(kind: .text, text: log, app: "Terminal"))
        shot("clips-long", ClipPanel.size, ClipPanelView(state: ClipPanelState(), choose: {}))
        store.delete(store.items[0])
        if let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            NSColor(white: 0.95, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 1200, height: 800).fill()
            let title = Language.current == "ru" ? "Итоги встречи" : "Meeting notes"
            let date = Language.current == "ru" ? "Четверг, 13:45" : "Thursday, 13:45"
            (title as NSString).draw(at: CGPoint(x: 80, y: 560), withAttributes: [.font: NSFont.systemFont(ofSize: 75, weight: .bold), .foregroundColor: NSColor.black])
            (date as NSString).draw(at: CGPoint(x: 80, y: 465), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.darkGray])
            NSColor(white: 0.78, alpha: 1).setFill()
            for i in 0..<4 { NSRect(x: 80, y: 342 - i * 62, width: i == 3 ? 580 : 1040, height: 17).fill() }
            NSGraphicsContext.restoreGraphicsState()
            let data = r.representation(using: .png, properties: [:])
            for (name, words) in [("picture", Optional(title + "\n" + date)), ("queued", nil)] {
                let path = name + ".png"
                try? data?.write(to: Store.folder.appendingPathComponent("clips/" + path))
                store.add(Clip(kind: .image, image: path, size: "1200 × 800", words: words, app: "Preview"))
                shot("clips-" + name, ClipPanel.size, ClipPanelView(state: ClipPanelState(), choose: {}))
                store.delete(store.items[0])
            }
        }
        let ts = ClipPanelState()
        ts.source = store.items[1]
        shot("clips-change", ClipPanel.size, ClipPanelView(state: ts, choose: {}))
        let n = NotchState.shared
        n.hasNotch = true
        NowPlaying.shared.track = Track(app: "com.apple.Music", title: "Песня для примера", artist: "Исполнитель", duration: 215, elapsed: 80, stamp: Date().timeIntervalSince1970, playing: true)
        func cover(_ c: NSColor) -> NSImage { NSImage(size: CGSize(width: 160, height: 160), flipped: false) { NSGradient(starting: c, ending: .black)!.draw(in: $0, angle: 60); return true } }
        NowPlaying.shared.art = cover(.systemTeal)
        n.still = true
        Battery.shared.percent = 94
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
        n.tab = .timer
        n.pinned = true
        Countdown.shared.start(25)
        Countdown.shared.togglePause()
        shot("notch-paused", NotchController.area, NotchView().background(Color(white: 0.32)))
        custom { shot("timer-custom", NotchController.area, NotchView().background(Color(white: 0.32))) }
        Countdown.shared.cancel()
        n.pinned = false
        n.tab = .home
        let ag = Agenda.shared, now = Date()
        ag.allowed = true
        shot("notch-free", CGSize(width: 680, height: 260), NotchView().background(Color(white: 0.75)))
        custom { shot("notch-custom", NotchController.area, NotchView().background(Color(white: 0.32))) }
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
