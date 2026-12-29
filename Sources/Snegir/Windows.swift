// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI

enum Snap: String, Codable, CaseIterable {
    case left, right, top, bottom
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, middleThird, lastThird, firstTwoThirds, lastTwoThirds
    case full, center, nextDisplay, restore

    var title: String {
        switch self {
        case .left: tr("Левая половина")
        case .right: tr("Правая половина")
        case .top: tr("Верхняя половина")
        case .bottom: tr("Нижняя половина")
        case .topLeft: tr("Левый верхний угол")
        case .topRight: tr("Правый верхний угол")
        case .bottomLeft: tr("Левый нижний угол")
        case .bottomRight: tr("Правый нижний угол")
        case .firstThird: tr("Первая треть")
        case .middleThird: tr("Средняя треть")
        case .lastThird: tr("Последняя треть")
        case .firstTwoThirds: tr("Первые две трети")
        case .lastTwoThirds: tr("Последние две трети")
        case .full: tr("На весь экран")
        case .center: tr("По центру")
        case .nextDisplay: tr("На другой экран")
        case .restore: tr("Вернуть размер")
        }
    }

    var icon: String {
        switch self {
        case .left: "rectangle.lefthalf.filled"
        case .right: "rectangle.righthalf.filled"
        case .top: "rectangle.tophalf.filled"
        case .bottom: "rectangle.bottomhalf.filled"
        case .topLeft: "rectangle.inset.topleft.filled"
        case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"
        case .bottomRight: "rectangle.inset.bottomright.filled"
        case .firstThird, .firstTwoThirds: "rectangle.leadingthird.inset.filled"
        case .middleThird: "rectangle.center.inset.filled"
        case .lastThird, .lastTwoThirds: "rectangle.trailingthird.inset.filled"
        case .full: "rectangle.fill"
        case .center: "rectangle.center.inset.filled"
        case .nextDisplay: "rectangle.on.rectangle"
        case .restore: "arrow.counterclockwise"
        }
    }

    static let defaultHotkeys: [Snap: KeyCombo] = {
        func k(_ key: Int) -> KeyCombo { KeyCombo(key: key, option: true, control: true) }
        return [
            .left: k(kVK_LeftArrow), .right: k(kVK_RightArrow), .top: k(kVK_UpArrow), .bottom: k(kVK_DownArrow),
            .topLeft: k(kVK_ANSI_U), .topRight: k(kVK_ANSI_I), .bottomLeft: k(kVK_ANSI_J), .bottomRight: k(kVK_ANSI_K),
            .firstThird: k(kVK_ANSI_D), .middleThird: k(kVK_ANSI_F), .lastThird: k(kVK_ANSI_G),
            .firstTwoThirds: k(kVK_ANSI_E), .lastTwoThirds: k(kVK_ANSI_T),
            .full: k(kVK_Return), .center: k(kVK_ANSI_C), .restore: k(kVK_Delete),
            .nextDisplay: KeyCombo(key: kVK_RightArrow, command: true, option: true, control: true),
        ]
    }()

    /// Target frame inside `area`, y pointing down. `size` is the window's current size.
    /// Pressing the same half again gives two thirds, then one third.
    func frame(in area: CGRect, size: CGSize, turn: Int = 0, gap: Double = 0) -> CGRect? {
        let part = [0.5, 2.0 / 3, 1.0 / 3][turn % 3]
        let unit: CGRect
        switch self {
        case .left: unit = CGRect(x: 0, y: 0, width: part, height: 1)
        case .right: unit = CGRect(x: 1 - part, y: 0, width: part, height: 1)
        case .top: unit = CGRect(x: 0, y: 0, width: 1, height: part)
        case .bottom: unit = CGRect(x: 0, y: 1 - part, width: 1, height: part)
        case .topLeft: unit = CGRect(x: 0, y: 0, width: part, height: 0.5)
        case .topRight: unit = CGRect(x: 1 - part, y: 0, width: part, height: 0.5)
        case .bottomLeft: unit = CGRect(x: 0, y: 0.5, width: part, height: 0.5)
        case .bottomRight: unit = CGRect(x: 1 - part, y: 0.5, width: part, height: 0.5)
        case .firstThird: unit = CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1)
        case .middleThird: unit = CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .lastThird: unit = CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .firstTwoThirds: unit = CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1)
        case .lastTwoThirds: unit = CGRect(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)
        case .full: unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center:
            let w = min(size.width, area.width), h = min(size.height, area.height)
            return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        case .nextDisplay, .restore: return nil
        }
        // The gap is the same at the screen's edges and between two windows.
        let left = area.minX + unit.minX * area.width + (unit.minX < 0.001 ? gap : gap / 2)
        let right = area.minX + unit.maxX * area.width - (unit.maxX > 0.999 ? gap : gap / 2)
        let top = area.minY + unit.minY * area.height + (unit.minY < 0.001 ? gap : gap / 2)
        let bottom = area.minY + unit.maxY * area.height - (unit.maxY > 0.999 ? gap : gap / 2)
        return CGRect(x: left.rounded(), y: top.rounded(), width: (right - left).rounded(), height: (bottom - top).rounded())
    }

    /// Which snap a window dragged to `point` should take, y pointing down.
    static func zone(at p: CGPoint, screen: CGRect) -> Snap? {
        let edge = 6.0, corner = 140.0
        let l = p.x <= screen.minX + edge, r = p.x >= screen.maxX - edge - 1
        let t = p.y <= screen.minY + edge, b = p.y >= screen.maxY - edge - 1
        guard l || r || t || b else { return nil }
        let nearTop = p.y < screen.minY + corner, nearBottom = p.y > screen.maxY - corner
        let nearLeft = p.x < screen.minX + corner, nearRight = p.x > screen.maxX - corner
        if (l && nearTop) || (t && nearLeft) { return .topLeft }
        if (r && nearTop) || (t && nearRight) { return .topRight }
        if (l && nearBottom) || (b && nearLeft) { return .bottomLeft }
        if (r && nearBottom) || (b && nearRight) { return .bottomRight }
        if l { return .left }
        if r { return .right }
        return t ? .full : .bottom
    }
}

/// A window of any program, through the Accessibility API. Coordinates have y pointing down.
struct AXWindow {
    let element: AXUIElement

    static func front() -> AXWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              ControlAccess.current.allowsWindow(app.bundleIdentifier) else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &v) == .success, let v else { return nil }
        return AXWindow(element: v as! AXUIElement)
    }

    static func at(_ p: CGPoint) -> AXWindow? {
        guard ControlAccess.current.scope == .system else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &hit) == .success, let hit else { return nil }
        AXUIElementSetMessagingTimeout(hit, 0.25)
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role)
        if role as? String == kAXWindowRole { return AXWindow(element: hit) }
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(hit, kAXWindowAttribute as CFString, &w) == .success, let w else { return nil }
        return AXWindow(element: w as! AXUIElement)
    }

    private func value<T: BitwiseCopyable>(_ name: String, _ type: AXValueType, _ initial: T) -> T? {
        var v: CFTypeRef?, out = initial
        guard AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, type, &out) else { return nil }
        return out
    }

    var frame: CGRect? {
        guard let p = value(kAXPositionAttribute, .cgPoint, CGPoint.zero),
              let s = value(kAXSizeAttribute, .cgSize, CGSize.zero) else { return nil }
        return CGRect(origin: p, size: s)
    }

    func move(to p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, v) }
    }

    func resize(to s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, v) }
    }

    func set(_ r: CGRect) {
        // Some programs animate or refuse a move while this attribute is on.
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let app = AXUIElementCreateApplication(pid), key = "AXEnhancedUserInterface" as CFString
        var enhanced: CFTypeRef?
        AXUIElementCopyAttributeValue(app, key, &enhanced)
        let wasOn = enhanced as? Bool == true
        if wasOn { AXUIElementSetAttributeValue(app, key, kCFBooleanFalse) }
        // Size first so that the window fits, and again after the move to another screen.
        resize(to: r.size)
        move(to: r.origin)
        resize(to: r.size)
        if wasOn { AXUIElementSetAttributeValue(app, key, kCFBooleanTrue) }
    }

    var isFullScreen: Bool {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &v)
        return v as? Bool == true
    }
}

extension NSScreen {
    /// Converts between AppKit's y-up space and the y-down space of events and Accessibility.
    static func flip(_ r: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    static func holding(_ p: CGPoint) -> NSScreen? {
        screens.first { flip($0.frame).insetBy(dx: -1, dy: -1).contains(p) }
    }

    static func holding(_ r: CGRect) -> NSScreen? {
        func overlap(_ s: NSScreen) -> CGFloat {
            let i = flip(s.frame).intersection(r)
            return i.isNull ? 0 : i.width * i.height
        }
        return screens.max { overlap($0) < overlap($1) } ?? main
    }
}

enum WindowMover {
    private static var original: [(window: AXUIElement, frame: CGRect)] = []
    private static var last: (window: AXUIElement, snap: Snap, turn: Int, frame: CGRect)?

    static func snapFront(_ snap: Snap) {
        guard let w = AXWindow.front() else {
            NotchState.shared.flash(icon: "macwindow", text: tr("Нет окна"))
            return
        }
        apply(snap, to: w)
    }

    static func apply(_ snap: Snap, to w: AXWindow, on target: NSScreen? = nil, before: CGRect? = nil) {
        guard let now = w.frame, !w.isFullScreen, let screen = target ?? NSScreen.holding(now) else { return }

        if snap == .restore {
            if let i = original.firstIndex(where: { CFEqual($0.window, w.element) }) {
                w.set(original[i].frame)
                original.remove(at: i)
            }
            last = nil
            return
        }

        if !original.contains(where: { CFEqual($0.window, w.element) }) {
            original.append((w.element, before ?? now))
            if original.count > 60 { original.removeFirst() }
        }

        if snap == .nextDisplay {
            let all = NSScreen.screens
            guard all.count > 1, let i = all.firstIndex(of: screen) else { return }
            let from = NSScreen.flip(screen.visibleFrame), to = NSScreen.flip(all[(i + 1) % all.count].visibleFrame)
            w.set(CGRect(x: to.minX + (now.minX - from.minX) / from.width * to.width,
                         y: to.minY + (now.minY - from.minY) / from.height * to.height,
                         width: now.width / from.width * to.width, height: now.height / from.height * to.height))
            return
        }

        var turn = 0
        if target == nil, let last, CFEqual(last.window, w.element), last.snap == snap,
           abs(last.frame.minX - now.minX) < 4, abs(last.frame.minY - now.minY) < 4 { turn = (last.turn + 1) % 3 }
        guard let frame = snap.frame(in: NSScreen.flip(screen.visibleFrame), size: now.size, turn: turn, gap: Store.shared.s.gap) else { return }
        w.set(frame)
        last = (w.element, snap, turn, w.frame ?? frame)
    }
}

/// Dragging windows to screen edges, and moving or resizing them from anywhere with ⌃⌥.
final class WindowDrag {
    private enum Mode { case watch, move, resize(left: Bool, top: Bool) }
    private var mode: Mode?
    private var start = CGPoint.zero
    private var window: AXWindow?
    private var startFrame = CGRect.zero
    private var looked = false, moving = false
    private var lastCheck = 0.0
    private var target: (snap: Snap, screen: NSScreen)?
    private let preview = SnapPreview()

    func down(_ p: CGPoint, right: Bool, grab: Bool) {
        cancel()
        if SideBar.underMouse { return }
        start = p
        if grab {
            guard let w = Journal.time("window.find", { AXWindow.at(p) }), let f = w.frame, !w.isFullScreen else { return }
            window = w; startFrame = f; looked = true; moving = true
            mode = right ? .resize(left: p.x < f.midX, top: p.y < f.midY) : .move
        } else if !right, Store.shared.s.dragSnap {
            mode = .watch
        }
    }

    func dragged(to p: CGPoint) {
        guard let mode else { return }
        let dx = p.x - start.x, dy = p.y - start.y
        let now = ProcessInfo.processInfo.systemUptime
        switch mode {
        case .watch:
            guard hypot(dx, dy) > 8, now - lastCheck > 0.03 else { return }
            lastCheck = now
            Journal.time("window.drag") { watch(from: start, to: p) }
        case .move:
            Journal.time("window.drag") { window?.move(to: CGPoint(x: startFrame.minX + dx, y: startFrame.minY + dy)) }
            if Store.shared.s.dragSnap { showTarget(p) }
        case .resize(let left, let top):
            var r = startFrame
            r.size.width = max(160, r.width + (left ? -dx : dx))
            r.size.height = max(100, r.height + (top ? -dy : dy))
            if left { r.origin.x = startFrame.maxX - r.width }
            if top { r.origin.y = startFrame.maxY - r.height }
            window?.resize(to: r.size)
            if left || top { window?.move(to: r.origin) }
        }
    }

    func up() {
        guard mode != nil else { return }
        if let target, let window {
            let before = startFrame
            // Let the program finish its own drag first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                guard Store.shared.s.windows, Store.shared.s.dragSnap else { return }
                Journal.time("window.snap") { WindowMover.apply(target.snap, to: window, on: target.screen, before: before) }
            }
        }
        cancel()
    }

    private func watch(from origin: CGPoint, to p: CGPoint) {
        guard case .watch = mode, start == origin else { return }
        if !looked {
            looked = true
            window = Journal.time("window.find") { AXWindow.at(p) }
            startFrame = window?.frame ?? .zero
        }
        guard let window, startFrame != .zero else { return }
        if !moving {
            guard let f = window.frame else { return }
            // A resize changes the size; only a move keeps it.
            moving = f.origin != startFrame.origin && f.size == startFrame.size
        }
        if moving { showTarget(p) }
    }

    private func showTarget(_ p: CGPoint) {
        guard let screen = NSScreen.holding(p), let snap = Snap.zone(at: p, screen: NSScreen.flip(screen.frame)),
              let r = snap.frame(in: NSScreen.flip(screen.visibleFrame), size: startFrame.size, gap: Store.shared.s.gap) else {
            target = nil
            preview.hide()
            return
        }
        if target?.snap != snap || target?.screen != screen { preview.show(NSScreen.flip(r)) }
        target = (snap, screen)
    }

    func cancel() {
        guard mode != nil || target != nil else { return }
        mode = nil; window = nil; startFrame = .zero; looked = false; moving = false; target = nil
        preview.hide()
    }
}

private struct SnapOutline: View {
    @ThemePalette private var palette
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        shape.fill(palette[.window].fill.opacity(0.24))
            .overlay(shape.strokeBorder(palette[.window].mark.opacity(0.95), lineWidth: 2))
            .padding(4)
    }
}

final class SnapPreview {
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        p.contentView = NSHostingView(rootView: SnapOutline())
        return p
    }()
    private var visible = false

    func show(_ r: CGRect) {
        panel.setFrame(r, display: true)
        visible = true
        panel.orderFrontRegardless()
    }

    func hide() {
        guard visible else { return }
        visible = false
        panel.orderOut(nil)
    }
}

/// Global shortcuts. These work without the Accessibility permission.
final class Hotkeys: ObservableObject {
    static let shared = Hotkeys()
    typealias Reserve = (KeyCombo, UInt32) -> (() -> Void)?
    private let reserve: Reserve
    init(reserve: @escaping Reserve = Hotkeys.system) { self.reserve = reserve }

    private static func system(_ combo: KeyCombo, _ number: UInt32) -> (() -> Void)? {
        guard let code = CGKeyCode(exactly: combo.key), handler else { return nil }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x534E_4547, id: number)
        guard RegisterEventHotKey(UInt32(code), combo.carbon, id, GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return nil }
        return { UnregisterEventHotKey(ref) }
    }

    private static let handler: Bool = {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x534E_4547 else { return OSStatus(eventNotHandledErr) }
            Hotkeys.shared.trigger(id.id)
            return noErr
        }, 1, &spec, nil, nil) == noErr
    }()

    private struct Binding {
        var combo: KeyCombo
        var run: () -> Void
        var id: UInt32 = 0
        var release: (() -> Void)?
    }
    private var bindings: [Binding] = []
    private var serial: UInt32 = 0
    @Published private(set) var failed: [KeyCombo] = []
    @Published private(set) var historyUnavailable = false
    var historyRegistered: Bool {
        recording == nil && bindings.first?.combo == .history && bindings.first?.release != nil
    }
    @Published private(set) var recording: UUID?

    func set(_ list: [(KeyCombo, () -> Void)]) {
        if bindings.map(\.combo) == list.map(\.0) {
            for i in list.indices { bindings[i].run = list[i].1 }
        } else {
            releaseAll()
            bindings = list.map { Binding(combo: $0.0, run: $0.1) }
        }
        retry()
    }

    /// Another app may have quit since our first attempt. A note autosave or a
    /// retry must never unregister shortcuts that already work.
    func retry() {
        guard recording == nil else { return }
        for i in bindings.indices where bindings[i].release == nil {
            serial &+= 1
            bindings[i].id = serial
            let release = reserve(bindings[i].combo, serial)
            bindings[i].release = release
        }
        let conflicts = bindings.filter { $0.release == nil }.map(\.combo)
        if failed != conflicts { failed = conflicts }
        // The history binding always precedes the user-defined window bindings.
        let unavailable = bindings.first?.combo == .history && bindings.first?.release == nil
        if historyUnavailable != unavailable { historyUnavailable = unavailable }
    }

    func trigger(_ id: UInt32) {
        // Do not dispatch an old Carbon event to a new action in the same position.
        bindings.first(where: { $0.id == id && $0.release != nil })?.run()
    }

    private func releaseAll() {
        for i in bindings.indices {
            bindings[i].release?()
            bindings[i].release = nil
        }
    }

    func beginRecording(_ owner: UUID) {
        if recording == nil { releaseAll() }
        recording = owner
    }

    func endRecording(_ owner: UUID? = nil) {
        guard let current = recording, owner == nil || owner == current else { return }
        recording = nil
        retry()
    }
}
