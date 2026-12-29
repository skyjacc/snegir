// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

enum NotchTab: String, CaseIterable {
    case home, notices, timer, shelf, notes, clips

    static func visible(_ settings: Settings) -> [NotchTab] {
        allCases.filter { ($0 != .clips || settings.clipboard) && ($0 != .notices || settings.notices) }
    }

    static func clamped(_ tab: Self, for settings: Settings) -> Self {
        visible(settings).contains(tab) ? tab : .home
    }

    var icon: String {
        switch self {
        case .home: "music.note"
        case .notices: "bell.fill"
        case .timer: "timer"
        case .shelf: "tray.full.fill"
        case .notes: "note.text"
        case .clips: "list.clipboard.fill"
        }
    }
    var title: String {
        switch self {
        case .home: tr("Сейчас")
        case .notices: tr("Уведомления")
        case .timer: tr("Таймер")
        case .shelf: tr("Полка")
        case .notes: tr("Заметки")
        case .clips: tr("Буфер")
        }
    }
}

final class NotchState: ObservableObject {
    static let shared = NotchState()
    struct Flash: Equatable {
        var icon: String
        var level: Double?
        var text: String?
        var yieldsToNotice: Bool
    }

    @Published var open = false
    @Published var pinned = false
    var canAutoClose: Bool { !pinned && (!peek || !Answer.shared.busy) }
    var canDismissOnClick: Bool {
        !pinned && (!peek || !Answer.shared.busy || (Answer.shared.words.isEmpty && !Answer.shared.sending))
    }
    @Published var tab: NotchTab = .home
    @Published var flash: Flash?
    @Published var size = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    @Published var dropping = false
    /// The files being dragged are over the AirDrop half.
    @Published var overAirDrop = false
    static let airDropWidth: CGFloat = 190
    /// In the open notch, counted from its top left corner.
    static func isAirDrop(_ p: CGPoint, bar: CGFloat = 34) -> Bool {
        let size = NotchView.openSize
        return CGRect(x: size.width - 18 - airDropWidth, y: bar + 8,
                      width: airDropWidth, height: max(0, size.height - bar - 26)).contains(p)
    }

    static func shelf(adding new: [String], to old: [String]) -> [String] {
        var seen = Set<String>()
        return Array((new + old).filter { seen.insert($0).inserted }.prefix(30))
    }
    /// Open just enough to read one notification.
    @Published var peek = false
    /// Being drawn as a picture, which can't hold a place to drop files.
    var still = false
    private var clear: DispatchWorkItem?
    var close: () -> Void = {}
    var takeKeys: () -> Void = {}

    enum Live: Equatable { case none, flash, notice, timer, meeting, music, awake }
    var live: Live {
        let settings = Store.shared.s
        let notice = settings.notices && Notices.shared.fresh != nil
        if settings.notchLive, let flash, !notice || !flash.yieldsToNotice { return .flash }
        if notice { return .notice }
        guard settings.notchLive else { return .none }
        if Countdown.shared.active { return .timer }
        if settings.calendar, Agenda.shared.soon != nil { return .meeting }
        if NowPlaying.shared.track?.playing == true { return .music }
        return Awake.shared.on ? .awake : .none
    }
    static func wings(for live: Live) -> (left: CGFloat, right: CGFloat) {
        switch live {
        case .none: (0, 0)
        case .flash, .timer, .meeting: (86, 86)
        case .notice: NotchState.noticeWings
        case .music, .awake: (42, 42)
        }
    }

    /// Room beside the notch for the line about a notification.
    static let noticeWings: (left: CGFloat, right: CGFloat) = (42, 184)
    var bar: CGFloat { max(34, size.height + 2) }
    /// How far the closed notch comes down for the notification it shows; nil when a line is enough.
    var drop: CGSize? {
        guard Store.shared.s.noticeText, let notice = Notices.shared.fresh else { return nil }
        if let cached, cached.version == Notices.shared.version, cached.size == size { return cached.drop }
        let result = NoticeDrop.size(notice, notch: size)
        cached = (Notices.shared.version, size, result)
        return result
    }
    private var cached: (version: Int, size: CGSize, drop: CGSize?)?

    func reset() {
        clear?.cancel(); clear = nil
        cached = nil
        open = false; pinned = false; peek = false; dropping = false; overAirDrop = false; flash = nil
        close = {}; takeKeys = {}
    }
    var openSize: CGSize {
        guard peek, let n = Notices.shared.fresh else { return NotchView.openSize }
        return CGSize(width: NoticeCard.width, height: NoticeCard.height(n, bar: bar))
    }

    /// A copy never displaces an alert or reveals the contents of the clipboard.
    func copied() {
        guard !open, flash == nil, Notices.shared.fresh == nil else { return }
        flash(icon: "doc.on.clipboard", text: tr("Скопировано"), yieldsToNotice: true)
    }

    func flash(icon: String, level: Double? = nil, text: String? = nil, seconds: Double = 1.4, yieldsToNotice: Bool = false) {
        guard Store.shared.s.notch, Store.shared.s.notchLive else { return }
        flash = Flash(icon: icon, level: level, text: text, yieldsToNotice: yieldsToNotice)
        clear?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flash = nil }
        clear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// A banner appearing underneath a resting pointer must not open on its own.
/// Entering from outside the tracking area, even in one movement, is deliberate.
struct NoticeHover {
    private var previous: CGPoint?
    private var last: String?
    private var blocked = false

    mutating func outside(_ point: CGPoint) {
        previous = point
        last = nil
        blocked = false
    }

    mutating func accepts(_ point: CGPoint, bar: CGRect, banner: CGRect, id: String) -> Bool {
        let inside = banner.contains(point)
        if last != id {
            blocked = inside && !bar.contains(point) && (previous.map { banner.contains($0) } ?? true)
        }
        if !inside { blocked = false }
        last = id
        previous = point
        return bar.contains(point) || (inside && !blocked)
    }
}

final class NotchController {
    static let area = CGSize(width: 680, height: 260)
    private let state = NotchState.shared
    private var panel: KeyPanel?
    private var monitors: [Any] = []
    private var closing: DispatchWorkItem?
    private var opening: DispatchWorkItem?
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var screen: NSScreen?
    private var trackingBounds = CGRect.zero

    static func hoverDelay(_ milliseconds: Int) -> TimeInterval {
        Double(min(800, max(50, milliseconds))) / 1000
    }
    private var hover = NoticeHover()
    private(set) var running = false

    func start() {
        guard !running else { return }
        running = true
        state.close = { [weak self] in self?.hide() }
        state.takeKeys = { [weak self] in
            AppDelegate.shared?.ensureEditMenu()
            self?.panel?.makeKey()
        }
        let p = KeyPanel(contentRect: CGRect(origin: .zero, size: Self.area), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView: NotchView())
        panel = p
        place()
        p.orderFrontRegardless()

        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp, .leftMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.track($0) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in self?.track($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self, self.state.open, self.panel?.isKeyWindow == true,
                  event.keyCode == 53, !self.state.peek else { return event }
            self.hide()
            return nil
        }) { monitors.append(m) }
        NowPlaying.shared.start()
        Battery.shared.start()
    }

    func stop() {
        guard running else { return }
        running = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        cancelDelays()
        Answer.shared.reset()
        Notices.shared.dismiss()
        state.reset()
        panel?.close()
        panel = nil
        screen = nil
        hover = NoticeHover()
        NowPlaying.shared.stop()
        Battery.shared.stop()
    }

    /// Finds the notch, or the middle of the menu bar on a screen without one.
    func place() {
        guard let panel, let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        screen = s
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            state.hasNotch = true
            state.size = CGSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top)
        } else {
            state.hasNotch = false
            state.size = CGSize(width: 180, height: max(24, s.frame.maxY - s.visibleFrame.maxY))
        }
        let area = CGRect(x: s.frame.midX - Self.area.width / 2, y: s.frame.maxY - Self.area.height, width: Self.area.width, height: Self.area.height)
        trackingBounds = area.insetBy(dx: -14, dy: -14)
        panel.setFrame(area, display: true)
    }

    private func track(_ e: NSEvent) {
        guard running, let s = screen else { return }
        let p = NSEvent.mouseLocation
        // Ignore movement elsewhere on the display before reading any live data.
        if !state.open, !trackingBounds.contains(p) {
            if opening != nil { cancelDelays() }
            hover.outside(p)
            return
        }
        if state.open {
            let o = state.openSize
            if state.dropping {
                let over = NotchState.isAirDrop(CGPoint(x: p.x - (s.frame.midX - o.width / 2), y: s.frame.maxY - p.y), bar: state.bar)
                if state.overAirDrop != over { state.overAirDrop = over }
            }
            // A card is narrower than the line it grew from, so the ends of that line still count.
            let w = state.peek ? max(o.width, state.size.width + 2 * NotchState.noticeWings.right) : o.width
            let big = CGRect(x: s.frame.midX - w / 2, y: s.frame.maxY - o.height, width: w, height: o.height + 2).insetBy(dx: -14, dy: -14)
            // The transparent frame of a pinned panel must not block clicks in the app below it.
            let island = CGRect(x: s.frame.midX - o.width / 2, y: s.frame.maxY - o.height, width: o.width, height: o.height + 2)
            let ignore = !island.contains(p) && !state.dropping
            if panel?.ignoresMouseEvents != ignore { panel?.ignoresMouseEvents = ignore }
            if big.contains(p) || state.pinned { closing?.cancel(); closing = nil }
            else if e.type == .leftMouseDown && state.canDismissOnClick { hide() }
            else if state.canAutoClose && closing == nil { closeSoon() }
            return
        }
        let live = state.live
        let wings = NotchState.wings(for: live)
        let bar = CGRect(x: s.frame.midX - state.size.width / 2 - wings.left, y: s.frame.maxY - state.size.height,
                         width: state.size.width + wings.left + wings.right, height: state.size.height + 2)
        let inside: Bool
        if live == .notice, let fresh = Notices.shared.fresh?.id, let d = state.drop {
            let banner = CGRect(x: s.frame.midX - d.width / 2, y: s.frame.maxY - d.height,
                                width: d.width, height: d.height + 2)
            inside = hover.accepts(p, bar: bar, banner: banner, id: fresh)
        } else {
            hover.outside(p)
            inside = bar.contains(p)
        }
        guard inside else { opening?.cancel(); opening = nil; return }
        switch e.type {
        case .leftMouseDragged:
            let board = NSPasteboard(name: .drag)
            guard board.changeCount != dragCount, board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
            state.tab = .shelf
            show(whole: true)
        case .leftMouseDown: show()
        case .mouseMoved:
            guard Store.shared.s.notchHover, opening == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                self?.opening = nil
                if Store.shared.s.notchHover { self?.show() }
            }
            opening = work
            let delay = Self.hoverDelay(Store.shared.s.notchHoverMilliseconds)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        default: break
        }
    }

    private func cancelDelays() {
        opening?.cancel(); opening = nil
        closing?.cancel(); closing = nil
    }

    /// A menu command must leave the panel open while the pointer travels to it.
    func present(_ tab: NotchTab) {
        guard Store.shared.s.notch, !Answer.shared.busy else { return }
        if !running { start() }
        cancelDelays()
        state.tab = NotchTab.clamped(tab, for: Store.shared.s)
        if state.peek { state.peek = false; Notices.shared.resume() }
        state.pinned = true
        show(whole: true)
    }

    private func animate(_ changes: () -> Void) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { changes() }
        else { withAnimation(.spring(response: 0.32, dampingFraction: 0.88), changes) }
    }

    func show(whole: Bool = false) {
        cancelDelays()
        guard running, !state.open else { return }
        Journal.step("the notch opens")
        panel?.ignoresMouseEvents = false
        state.peek = !whole && state.live == .notice
        state.tab = NotchTab.clamped(state.tab, for: Store.shared.s)
        Agenda.shared.check(Store.shared.s.calendar)
        animate { state.open = true }
    }

    private func closeSoon() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.closing = nil
            if self.state.canAutoClose { self.hide() }
        }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    func hide() {
        cancelDelays()
        guard state.open else { return }
        Answer.shared.reset()
        state.dropping = false
        state.overAirDrop = false
        dragCount = NSPasteboard(name: .drag).changeCount
        panel?.ignoresMouseEvents = true
        panel?.makeFirstResponder(nil)
        if panel?.isKeyWindow == true { panel?.orderOut(nil); panel?.orderFrontRegardless() }
        let read = state.open && state.peek
        animate {
            state.open = false
            state.pinned = false
            state.peek = false
            if read { Notices.shared.dismiss() } else { Notices.shared.resume() }
        }
    }
}
