// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit

/// Reads the banners macOS shows, and moves them off the screen because the notch shows them instead.
/// The banner itself stays alive out there, and the notification stays in the Notification Centre.
final class NoticeWatcher {
    private var thread: Thread?
    private var loop: CFRunLoop?
    // Everything below belongs to the watching thread.
    private var pid: pid_t = 0
    private var app: AXUIElement?
    private var observer: AXObserver?
    private var live: [String: AXUIElement] = [:]
    private var told: [String: Notice] = [:]
    private var held: String?
    var gone: (Set<String>) -> Void = { ids in DispatchQueue.main.async { Notices.shared.left(ids) } }
    var found: (Notice) -> Void = { n in DispatchQueue.main.async { Notices.shared.add(n) } }

    var running: Bool { thread != nil }

    /// Called on every change of the settings and every two seconds: the Notification Centre may have been restarted.
    private var center: NSRunningApplication?

    func check(_ on: Bool) {
        guard on, Access.shared.control.allows("com.apple.notificationcenterui") else { stop(); return }
        // Asking for it again every time can block; this one says itself when it has quit.
        if center?.isTerminated != false { center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first }
        guard let now = center?.processIdentifier else { return }
        if thread == nil {
            let ready = DispatchSemaphore(value: 0)
            let t = Thread { [weak self] in
                self?.loop = CFRunLoopGetCurrent()
                // Keeps the loop alive while there is no observer.
                let port = NSMachPort()
                RunLoop.current.add(port, forMode: .default)
                ready.signal()
                CFRunLoopRun()
            }
            t.name = "Snegir notices"
            t.qualityOfService = .userInteractive
            thread = t
            t.start()
            ready.wait()
        }
        perform { $0.attach(now) }
    }

    func stop() {
        guard thread != nil else { return }
        // Quitting waits for it: a banner left opened outside the screen would hold up all the others.
        let done = DispatchSemaphore(value: 0)
        perform { $0.letGo(); $0.detach(); done.signal(); CFRunLoopStop(CFRunLoopGetCurrent()) }
        _ = done.wait(timeout: .now() + 1)
        thread = nil
        loop = nil
    }

    func press(_ id: String, _ done: @escaping (Bool) -> Void) {
        guard loop != nil else { done(false); return }
        perform { me in
            let ok = me.live[id].map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } ?? false
            DispatchQueue.main.async { done(ok) }
        }
    }

    // MARK: Answering

    /// Opens the banner's own answer field, out there beside the screen. That keeps the banner alive, but macOS also hands the
    /// keyboard to it: only ever after the person has asked to answer, or their typing would end up in there.
    func hold(_ n: Notice, _ done: @escaping (Bool) -> Void) {
        guard loop != nil else { done(false); return }
        let mark = Journal.began("notice.field")
        perform { me in
            let ok = me.field(n) != nil
            mark(ok)
            DispatchQueue.main.async { done(ok) }
        }
    }

    func release() { perform { $0.letGo() } }

    /// Puts the words into that field and presses the button after it. True once the banner has taken them.
    func answer(_ n: Notice, _ words: String, _ done: @escaping (Bool) -> Void) {
        guard loop != nil else { done(false); return }
        let mark = Journal.began("notice.answer")
        perform { me in
            var ok = false
            if let f = me.field(n), AXUIElementSetAttributeValue(f, kAXValueAttribute as CFString, words as CFString) == .success, Self.wait(1, { Self.text(f, kAXValueAttribute) == words }),
               let b = me.banner(n), let send = Self.button(after: f, in: b) {
                // The answer to this call is not to be trusted, so look whether the field has gone.
                AXUIElementPerformAction(send, kAXPressAction as CFString)
                ok = Self.wait(3) { me.banner(n).flatMap(Self.area) == nil }
            }
            if ok { me.held = nil }
            mark(ok)
            DispatchQueue.main.async { done(ok) }
        }
    }

    func markRead(_ n: Notice, _ done: @escaping (Bool) -> Void) {
        guard loop != nil else { done(false); return }
        let mark = Journal.began("notice.read")
        perform { me in
            var ok = false
            if let b = me.banner(n), let a = Self.actions(b).first(where: { Self.isRead($0.title) }) {
                AXUIElementPerformAction(b, a.name as CFString)
                ok = Self.wait(3) { me.banner(n) == nil }
            }
            if ok { me.held = nil }
            mark(ok)
            DispatchQueue.main.async { done(ok) }
        }
    }

    /// The very banner this notification came from. A stack may show another chat by now, and that one must not get the answer.
    private func banner(_ n: Notice) -> AXUIElement? {
        for w in windows { for b in Self.banners(w) ?? [] where Self.text(b, kAXIdentifierAttribute) == n.id { return Self.read(b)?.same(as: n) == true ? b : nil } }
        return nil
    }

    private func field(_ n: Notice) -> AXUIElement? {
        guard let b = banner(n) else { return nil }
        if let f = Self.area(b) { held = n.id; return f }
        guard let a = Self.actions(b).first(where: { Self.isReply($0.title) }) else { return nil }
        AXUIElementPerformAction(b, a.name as CFString)
        held = n.id
        var f: AXUIElement?
        _ = Self.wait(1.5) { f = self.banner(n).flatMap(Self.area); return f != nil }
        return f
    }

    private func letGo() {
        guard let id = held else { return }
        held = nil
        for w in windows { for b in Self.banners(w) ?? [] where Self.text(b, kAXIdentifierAttribute) == id { Self.fold(b) } }
    }

    /// Folded again it leaves by itself, and stays in the Notification Centre.
    private static func fold(_ b: AXUIElement) {
        guard area(b) != nil else { return }
        if let c = children(b).first(where: { text($0, kAXIdentifierAttribute).hasPrefix("chevron") }) { AXUIElementPerformAction(c, kAXPressAction as CFString) } else if let a = actions(b).first { AXUIElementPerformAction(b, a.name as CFString) }
    }

    private static func wait(_ s: Double, _ ready: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while !ready() { if Date() > end { return false }; Thread.sleep(forTimeInterval: 0.03) }
        return true
    }

    private static func area(_ e: AXUIElement) -> AXUIElement? {
        if [kAXTextAreaRole, kAXTextFieldRole].contains(text(e, kAXRoleAttribute)) { return e }
        for c in children(e) { if let f = area(c) { return f } }
        return nil
    }
    private static func button(after f: AXUIElement, in b: AXUIElement) -> AXUIElement? {
        let all = children(b)
        guard let i = all.firstIndex(where: { area($0).map { CFEqual($0, f) } ?? false }) else { return nil }
        return all[(i + 1)...].first { text($0, kAXRoleAttribute) == kAXButtonRole }
    }

    /// The buttons of a banner. Their full names carry more lines than the title.
    private static func actions(_ e: AXUIElement) -> [(title: String, name: String)] {
        var a: CFArray?
        guard AXUIElementCopyActionNames(e, &a) == .success, let all = a as? [String] else { return [] }
        return all.compactMap { n in title(of: n).map { ($0, n) } }
    }
    static func title(of action: String) -> String? {
        guard action.hasPrefix("Name:") else { return nil }
        return action.dropFirst(5).components(separatedBy: "\n").first
    }

    /// macOS does not say which button has a field, so the usual names have to do. Without a match there is only no field in the notch.
    static func isReply(_ t: String) -> Bool {
        let t = t.lowercased()
        return ["reply", "respond", "ответ", "відпов", "адказ", "antwort", "répon", "rispo", "odpow", "odpov", "antwoord", "beantwoord", "svar", "vasta", "yanıt", "cevap", "răspun", "válasz", "απάντ", "返信", "回复", "回覆", "答复", "답장", "trả lời", "balas", "ตอบ"].contains { t.hasPrefix($0) } // not shown
    }
    static func isRead(_ t: String) -> Bool {
        let t = t.lowercased()
        return ["mark as read", "mark read", "прочит", "прачыт", "gelesen", "comme lu", "leíd", "lido", "letto", "przeczyt", "gelezen", "okundu", "citit", "既読", "已读", "已讀", "읽음"].contains { t.contains($0) } // not shown
    }

    private func perform(_ f: @escaping (NoticeWatcher) -> Void) {
        guard let loop else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { f(self) }
        CFRunLoopWakeUp(loop)
    }

    private func attach(_ now: pid_t) {
        guard now != pid else { return }
        detach()
        let a = AXUIElementCreateApplication(now)
        AXUIElementSetMessagingTimeout(a, 0.5)
        var o: AXObserver?
        guard AXObserverCreate(now, { _, _, _, me in
            Unmanaged<NoticeWatcher>.fromOpaque(me!).takeUnretainedValue().look()
        }, &o) == .success, let o else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXLayoutChangedNotification] {
            guard AXObserverAddNotification(o, a, n as CFString, me) == .success else { return } // tried again in two seconds
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(o), .defaultMode)
        pid = now; app = a; observer = o
        // Left behind by a Snegir that was killed.
        for w in windows where (position(w)?.x ?? 0) > 0 { Self.banners(w)?.forEach(Self.fold) }
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        for w in windows where (position(w)?.x ?? 0) > 0 { move(w, .zero) }
        observer = nil; app = nil; pid = 0; live = [:]; told = [:]
    }

    private var windows: [AXUIElement] { app.flatMap { Self.get($0, kAXWindowsAttribute) as? [AXUIElement] } ?? [] }

    private func look() { Journal.time("notice.look") { gaze() } }
    private func gaze() {
        var now: [String: AXUIElement] = [:], fresh: [Notice] = []
        for w in windows {
            guard let banners = Self.banners(w), !banners.isEmpty else { continue }
            let alert = banners.contains { !Self.isBanner($0) }
            // First out of sight, then the reading, so that nothing flashes at the side.
            let x = position(w)?.x ?? 0
            if !alert, x == 0 { move(w, Self.away()) } else if alert, x > 0 { move(w, .zero) }
            for b in banners {
                guard let n = Self.read(b) else { continue }
                now[n.id] = b
                if told[n.id]?.same(as: n) != true { fresh.append(n) }
                told[n.id] = n
            }
        }
        let left = Set(live.keys).subtracting(now.keys)
        live = now
        if !left.isEmpty { gone(left) }
        told = told.filter { now[$0.key] != nil }
        fresh.reversed().forEach(found)
    }

    // MARK: Reading the screen

    private static func get(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    private static func text(_ e: AXUIElement, _ k: String) -> String { get(e, k) as? String ?? "" }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func isBanner(_ e: AXUIElement) -> Bool { text(e, kAXSubroleAttribute).hasPrefix("AXNotificationCenterBanner") }

    /// The notifications in a window; nil when it is the opened Notification Centre, which is not to be touched.
    private static func banners(_ e: AXUIElement, _ depth: Int = 0) -> [AXUIElement]? {
        var out: [AXUIElement] = []
        for c in children(e) {
            if text(c, kAXSubroleAttribute).hasPrefix("AXNotificationCenter") { out.append(c); continue }
            if text(c, kAXIdentifierAttribute) == "AXNotificationListItems" { return nil }
            if depth < 4 { guard let more = banners(c, depth + 1) else { return nil }; out += more }
        }
        return out
    }

    private static func read(_ e: AXUIElement) -> Notice? {
        var parts: [String: String] = [:]
        for c in children(e) { let id = text(c, kAXIdentifierAttribute); if !id.isEmpty { parts[id] = text(c, kAXValueAttribute) } }
        let id = text(e, kAXIdentifierAttribute), title = parts["title"] ?? "", body = parts["body"] ?? ""
        guard !id.isEmpty, !title.isEmpty || !body.isEmpty else { return nil }
        let buttons = actions(e).map(\.title)
        return Notice(id: id, app: Notice.app(in: text(e, kAXDescriptionAttribute), title: title), title: title, subtitle: parts["subtitle"] ?? "", body: body, alert: !isBanner(e),
                      reply: buttons.contains(where: isReply), read: buttons.first(where: isRead))
    }

    private func position(_ w: AXUIElement) -> CGPoint? {
        var p = CGPoint.zero
        guard let v = Self.get(w, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, .cgPoint, &p) else { return nil }
        return p
    }
    private func move(_ w: AXUIElement, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) }
    }
    /// To the right of every screen.
    private static func away() -> CGPoint {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        return CGPoint(x: ids.prefix(Int(n)).map { CGDisplayBounds($0).maxX }.max() ?? 10000, y: 0)
    }
}
