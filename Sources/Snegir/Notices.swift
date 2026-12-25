// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

/// A notification of any program. Kept in memory only, never written to disk.
struct Notice: Identifiable, Equatable {
    var id: String
    var app: String
    var title: String
    var subtitle = ""
    var body = ""
    var date = Date()
    /// Alerts stay on the screen with buttons of their own, so macOS keeps showing them.
    var alert = false
    /// The banner has a field for an answer.
    var reply = false
    /// What the program calls "Mark as read", when it offers that.
    var read: String?

    var line: String { [subtitle, body].filter { !$0.isEmpty }.joined(separator: ", ").replacingOccurrences(of: "\n", with: " ") }
    func same(as o: Notice) -> Bool { app == o.app && title == o.title && subtitle == o.subtitle && body == o.body }

    /// macOS gives one description, "program, title, subtitle, text"; the program's name is what stands before the title.
    static func app(in description: String, title: String) -> String {
        if !title.isEmpty, let r = description.range(of: ", " + title), r.lowerBound > description.startIndex { return String(description[..<r.lowerBound]) }
        return description.components(separatedBy: ", ").first ?? ""
    }
}

final class Notices: ObservableObject {
    static let shared = Notices()
    static let limit = 30
    @Published private(set) var items: [Notice] = []
    /// The one the notch is showing right now.
    @Published private(set) var fresh: Notice? { didSet { if oldValue != nil, oldValue?.id != fresh?.id { watcher.release() } } }
    @Published private(set) var unread = 0
    let watcher = NoticeWatcher()
    private var expiry: DispatchWorkItem?
    private var icons: [String: NSImage] = [:]

    /// Long enough to read it without hurry.
    static func seconds(for n: Notice) -> Double { min(9, 5 + Double(n.title.count + n.line.count) / 40) }

    func add(_ n: Notice, seconds: Double? = nil) {
        // A banner that joins a stack comes a second time under another name.
        if let o = items.first, o.same(as: n), n.date.timeIntervalSince(o.date) < 6 { items[0].id = n.id; if fresh?.same(as: n) == true { fresh?.id = n.id }; return }
        items = Array(([n] + items).prefix(Self.limit))
        unread = min(unread + 1, items.count)
        // Nor from under the hands of someone who is writing an answer.
        // Its size only, never what it says.
        Journal.step("a notification of \(n.line.count) characters\(n.reply ? " with an answer field" : "")\(NotchState.shared.open ? ", the notch is open" : "")")
        Journal.took("notice.new", max(0, Date().timeIntervalSince(n.date)), slow: 0.5)
        guard !n.alert, !Answer.shared.busy else { return }
        fresh = n
        expire(after: seconds ?? Self.seconds(for: n))
    }

    /// macOS has taken the banner away, and the answer field with it.
    func left(_ ids: Set<String>) {
        if let n = fresh, n.reply, ids.contains(n.id), !Answer.shared.busy { fresh?.reply = false }
    }

    private func expire(after s: Double) {
        expiry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            // Not from under the mouse, and not unseen behind the open notch.
            if NotchState.shared.open { self?.expire(after: 1.5) } else { self?.fresh = nil }
        }
        expiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    func seen() { if unread != 0 { unread = 0 } }
    /// The notch has closed: one that came meanwhile and has not been looked at gets its time now.
    func resume() {
        guard let n = fresh else { return }
        if unread == 0 { dismiss() } else { expire(after: Self.seconds(for: n)) }
    }
    func dismiss() { expiry?.cancel(); if fresh != nil { fresh = nil } }
    func remove(_ n: Notice) { items.removeAll { $0.id == n.id && $0.date == n.date }; unread = min(unread, items.count) }
    func clear() { items = []; unread = 0; dismiss() }

    /// While the banner is alive a click does what the banner does: opens the very chat or letter. Later it opens the program.
    func open(_ n: Notice) {
        dismiss()
        watcher.press(n.id) { done in
            if !done, let u = Self.url(of: n.app) { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
        }
    }

    static func url(of app: String) -> URL? {
        guard !app.isEmpty, !app.contains("/") else { return nil }
        if let u = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == app })?.bundleURL { return u }
        return ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent(app + ".app") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func icon(_ app: String) -> NSImage? {
        if let i = icons[app] { return i }
        guard let u = Self.url(of: app) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: u.path)
        icons[app] = i
        return i
    }
}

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
        guard on, AXIsProcessTrusted() else { stop(); return }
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

// MARK: In the notch

struct NoticeIcon: View {
    var app: String
    var size: CGFloat
    var body: some View {
        if let i = Notices.shared.icon(app) { Image(nsImage: i).resizable().frame(width: size, height: size) } else {
            Image(systemName: "bell.fill").font(.system(size: size * 0.6)).foregroundStyle(Look.pearl).frame(width: size, height: size)
        }
    }
}

/// The notch come down a little by itself, so that the text can be read without the mouse.
struct NoticeDrop: View {
    static let wing: CGFloat = 92, side: CGFloat = 16, lines = 3
    var notice: Notice
    var notch: CGSize

    /// nil when the line beside the notch already says everything.
    static func size(_ n: Notice, notch: CGSize) -> CGSize? {
        guard Store.shared.s.noticeText, !n.line.isEmpty else { return nil }
        func width(_ t: String, _ w: NSFont.Weight) -> CGFloat { (t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: w)]).width }
        if width(n.title.isEmpty ? n.app : n.title, .semibold) + width("  " + n.line, .regular) <= NotchState.noticeWings.right - 20 { return nil }
        let size = CGSize(width: notch.width + 2 * wing, height: 0)
        var text: CGFloat = 17
        if !n.subtitle.isEmpty { text += 18 }
        if !n.body.isEmpty {
            let r = (n.body as NSString).boundingRect(with: CGSize(width: size.width - 2 * side, height: 2000), options: [.usesLineFragmentOrigin], attributes: [.font: NSFont.systemFont(ofSize: 13)])
            text += min(CGFloat(lines) * 16, ceil(r.height)) + 2
        }
        return CGSize(width: size.width, height: notch.height + 4 + text + 14)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                NoticeIcon(app: notice.app, size: 20)
                Spacer(minLength: notch.width)
                Text(notice.app).font(.system(size: 11, weight: .medium)).foregroundStyle(Look.fog).lineLimit(1).frame(maxWidth: Self.wing - Self.side - 6, alignment: .trailing)
            }
            .frame(height: notch.height)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title.isEmpty ? notice.app : notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !notice.subtitle.isEmpty { Text(notice.subtitle).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                if !notice.body.isEmpty { Text(notice.body).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(Self.lines).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.side)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Look.snow)
        .accessibilityElement(children: .combine)
    }
}

/// What it grows into under the mouse.
struct NoticeCard: View {
    static let width: CGFloat = 420
    var notice: Notice
    var bar: CGFloat
    @State private var over = false

    static func height(_ n: Notice, bar: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        let r = (n.body as NSString).boundingRect(with: CGSize(width: width - 36 - 54, height: 2000), options: [.usesLineFragmentOrigin], attributes: [.font: font])
        var text: CGFloat = 19
        if !n.subtitle.isEmpty { text += 19 }
        if !n.body.isEmpty { text += min(80, ceil(r.height)) + 3 }
        return bar + 6 + max(42, text) + 18 + (n.reply ? AnswerField.height + 10 : 0)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(notice.app).lineLimit(1).frame(maxWidth: 90, alignment: .leading)
                Spacer()
                Text(notice.date, format: .dateTime.hour().minute()).monospacedDigit()
                Button { withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { NotchState.shared.tab = .notices; NotchState.shared.peek = false } } label: { Image(systemName: "list.bullet") }
                    .buttonStyle(SquareButton(size: 24)).help(tr("Все уведомления")).accessibilityLabel(tr("Все уведомления"))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Look.fog)
            .frame(height: bar)
            Button { Notices.shared.open(notice); NotchState.shared.close() } label: {
                HStack(alignment: .top, spacing: 12) {
                    NoticeIcon(app: notice.app, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(notice.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if !notice.subtitle.isEmpty { Text(notice.subtitle).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                        if !notice.body.isEmpty { Text(notice.body).font(.system(size: 13)).foregroundStyle(over ? Look.snow : Look.fog).lineLimit(5).multilineTextAlignment(.leading) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.help(tr("Открыть"))
            if notice.reply { AnswerField(notice: notice).padding(.top, 4) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .foregroundStyle(Look.snow)
    }
}

/// What is being written. Kept apart from the notch, so that a letter does not redraw all of it.
final class Answer: ObservableObject {
    static let shared = Answer()
    @Published var words = ""
    @Published var writing = false
    @Published private(set) var sending = false
    /// The banner's field is being opened, and is open.
    @Published private(set) var opening = false
    @Published var ready = false
    @Published private(set) var failed = false
    /// The notch must not close or change now.
    var busy: Bool { opening || writing || sending || !words.isEmpty }

    func start(_ n: Notice) {
        guard !opening, !ready, !sending else { return }
        opening = true; failed = false
        Notices.shared.watcher.hold(n) { ok in
            guard ok else { self.failed = self.opening; self.opening = false; return }
            // The banner takes the keyboard, lets it go and takes it once more. Whoever asks for it before that loses it without being told.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard self.opening else { return } // closed meanwhile
                self.opening = false
                NotchState.shared.takeKeys()
                self.ready = true
            }
        }
    }

    func send(_ n: Notice) {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        sending = true; failed = false
        Notices.shared.watcher.answer(n, t) { self.done($0, "paperplane.fill", tr("Отправлено")) }
    }
    func markRead(_ n: Notice) {
        guard !sending else { return }
        sending = true; failed = false
        Notices.shared.watcher.markRead(n) { self.done($0, "checkmark", tr("Прочитано")) }
    }
    private func done(_ ok: Bool, _ icon: String, _ text: String) {
        sending = false
        guard ok else { failed = true; return }
        reset()
        NotchState.shared.close()
        NotchState.shared.flash(icon: icon, text: text)
    }
    func reset() { words = ""; writing = false; failed = false; opening = false; ready = false }
}

private struct AnswerField: View {
    static let height: CGFloat = 32
    var notice: Notice
    @ObservedObject var answer = Answer.shared
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if answer.ready {
                    TextField(answer.failed ? tr("Не получилось") : tr("Ответить"), text: $answer.words)
                        .textFieldStyle(.plain).focused($focus).disabled(answer.sending)
                        .onSubmit { answer.send(notice) }
                        .onExitCommand { NotchState.shared.close() }
                        .onAppear { DispatchQueue.main.async { focus = true } } // the field is not in the window yet
                } else {
                    Button { answer.start(notice) } label: {
                        Text(answer.failed ? tr("Не получилось") : tr("Ответить")).foregroundStyle(Look.fog).opacity(answer.opening ? 0.5 : 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
                .font(.system(size: 13))
                .padding(.horizontal, 12).frame(height: Self.height)
                .background(Capsule().fill(Look.slate))
                .overlay { if answer.failed { Capsule().strokeBorder(.orange, lineWidth: 1) } }
                .help(answer.failed ? tr("Не получилось. Нажми на сообщение, чтобы открыть программу.") : tr("Enter отправит, Esc закроет"))
            if !answer.words.isEmpty {
                Button { answer.send(notice) } label: { Image(systemName: answer.sending ? "ellipsis" : "arrow.up") }
                    .buttonStyle(SquareButton(on: true, size: Self.height)).disabled(answer.sending).help(tr("Отправить")).accessibilityLabel(tr("Отправить"))
            } else if let r = notice.read {
                Button { answer.markRead(notice) } label: { Image(systemName: "checkmark") }
                    .buttonStyle(SquareButton(size: Self.height)).disabled(answer.sending).help(r).accessibilityLabel(r)
            }
        }
        .onChange(of: focus) { answer.writing = focus }
    }
}

struct NoticesTab: View {
    @ObservedObject var notices = Notices.shared
    var body: some View {
        Group {
            if notices.items.isEmpty {
                Text(tr("Новые уведомления появятся здесь")).font(.system(size: 15)).foregroundStyle(Look.fog).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) { ForEach(notices.items) { NoticeRow(notice: $0) } }
                    }
                    Button { notices.clear() } label: { Image(systemName: "trash") }.buttonStyle(SquareButton(size: 36))
                        .help(tr("Очистить этот список, в Центре уведомлений всё останется")).accessibilityLabel(tr("Очистить список"))
                }
            }
        }
        .onAppear { notices.seen() }
        .onChange(of: notices.unread) { notices.seen() }
    }
}

private struct NoticeRow: View {
    var notice: Notice
    @State private var over = false
    var body: some View {
        Button { Notices.shared.open(notice); NotchState.shared.close() } label: {
            HStack(spacing: 10) {
                NoticeIcon(app: notice.app, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(notice.title.isEmpty ? notice.app : notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !notice.line.isEmpty { Text(notice.line).font(.system(size: 12)).foregroundStyle(Look.fog).lineLimit(over ? 4 : 1).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 8)
                Text(notice.date, format: .dateTime.hour().minute()).font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(over ? Look.slate : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .contextMenu { Button(tr("Убрать")) { Notices.shared.remove(notice) } }
    }
}
