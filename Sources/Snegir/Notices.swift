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
    @Published private(set) var fresh: Notice?
    @Published private(set) var unread = 0
    let watcher = NoticeWatcher()
    private var expiry: DispatchWorkItem?
    private var icons: [String: NSImage] = [:]

    func add(_ n: Notice, seconds: Double = 5) {
        // A banner that joins a stack comes a second time under another name.
        if let o = items.first, o.same(as: n), n.date.timeIntervalSince(o.date) < 6 { items[0].id = n.id; if fresh?.same(as: n) == true { fresh?.id = n.id }; return }
        items = Array(([n] + items).prefix(Self.limit))
        unread = min(unread + 1, items.count)
        guard !n.alert else { return }
        fresh = n
        expire(after: seconds)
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
    var found: (Notice) -> Void = { n in DispatchQueue.main.async { Notices.shared.add(n) } }

    var running: Bool { thread != nil }

    /// Called on every change of the settings and every two seconds: the Notification Centre may have been restarted.
    func check(_ on: Bool) {
        guard on, AXIsProcessTrusted() else { stop(); return }
        guard let now = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier else { return }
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
        perform { $0.detach(); CFRunLoopStop(CFRunLoopGetCurrent()) }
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
    }

    private func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        for w in windows where (position(w)?.x ?? 0) > 0 { move(w, .zero) }
        observer = nil; app = nil; pid = 0; live = [:]; told = [:]
    }

    private var windows: [AXUIElement] { app.flatMap { Self.get($0, kAXWindowsAttribute) as? [AXUIElement] } ?? [] }

    private func look() {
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
        live = now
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
        return Notice(id: id, app: Notice.app(in: text(e, kAXDescriptionAttribute), title: title), title: title, subtitle: parts["subtitle"] ?? "", body: body, alert: !isBanner(e))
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

/// What the small line grows into under the mouse.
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
        return bar + 6 + max(42, text) + 18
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
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .foregroundStyle(Look.snow)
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
