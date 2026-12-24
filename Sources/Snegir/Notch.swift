// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

enum NotchTab: String, CaseIterable {
    case home, notices, timer, shelf, notes, clips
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
    struct Flash: Equatable { var icon: String; var level: Double?; var text: String? }

    @Published var open = false
    @Published var tab: NotchTab = .home
    @Published var flash: Flash?
    @Published var size = CGSize(width: 190, height: 32)
    @Published var hasNotch = false
    @Published var dropping = false
    /// The files being dragged are over the AirDrop half.
    @Published var overAirDrop = false
    static let airDropWidth: CGFloat = 190
    /// In the open notch, counted from its top left corner.
    static func isAirDrop(_ p: CGPoint) -> Bool { p.x > NotchView.openSize.width - 18 - airDropWidth - 5 }
    /// Open just enough to read one notification.
    @Published var peek = false
    /// Being drawn as a picture, which can't hold a place to drop files.
    var still = false
    private var clear: DispatchWorkItem?
    var close: () -> Void = {}
    var takeKeys: () -> Void = {}

    /// Room beside the notch for the line about a notification.
    static let noticeWings: (left: CGFloat, right: CGFloat) = (42, 184)
    var bar: CGFloat { max(34, size.height + 2) }
    /// How far the closed notch comes down for the notification it shows; nil when a line is enough.
    var drop: CGSize? { Notices.shared.fresh.flatMap { NoticeDrop.size($0, notch: size) } }
    var openSize: CGSize {
        guard peek, let n = Notices.shared.fresh else { return NotchView.openSize }
        return CGSize(width: NoticeCard.width, height: NoticeCard.height(n, bar: bar))
    }

    func flash(icon: String, level: Double? = nil, text: String? = nil, seconds: Double = 1.4) {
        guard Store.shared.s.notch, Store.shared.s.notchLive else { return }
        flash = Flash(icon: icon, level: level, text: text)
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

final class NotchController {
    static let area = CGSize(width: 680, height: 260)
    private let state = NotchState.shared
    private var panel: KeyPanel?
    private var monitors: [Any] = []
    private var closing: DispatchWorkItem?
    private var opening: DispatchWorkItem?
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var screen: NSScreen?
    /// The notification that came down right over the mouse. It stays out of the way until the mouse has left it.
    private var inWay: String?
    private var met: String?
    private(set) var running = false

    func start() {
        guard !running else { return }
        running = true
        state.close = { [weak self] in self?.hide() }
        state.takeKeys = { [weak self] in self?.panel?.makeKey() }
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
        NowPlaying.shared.start()
        Battery.shared.start()
    }

    func stop() {
        guard running else { return }
        running = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.close()
        panel = nil
        state.open = false
        NowPlaying.shared.stop()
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
        panel.setFrame(CGRect(x: s.frame.midX - Self.area.width / 2, y: s.frame.maxY - Self.area.height, width: Self.area.width, height: Self.area.height), display: true)
    }

    private func track(_ e: NSEvent) {
        guard let s = screen else { return }
        let p = NSEvent.mouseLocation
        let wings = Notices.shared.fresh == nil ? (left: CGFloat(0), right: CGFloat(0)) : NotchState.noticeWings
        var small = CGRect(x: s.frame.midX - state.size.width / 2 - wings.left, y: s.frame.maxY - state.size.height, width: state.size.width + wings.left + wings.right, height: state.size.height + 2)
        let fresh = Notices.shared.fresh.map { $0.id + $0.title + $0.body }
        if !state.open, let d = state.drop {
            let under = CGRect(x: s.frame.midX - d.width / 2, y: s.frame.maxY - d.height, width: d.width, height: d.height + 2)
            if met != fresh { inWay = under.contains(p) && !small.contains(p) ? fresh : nil } else if !under.contains(p) { inWay = nil }
            if inWay == nil { small = under }
        }
        met = fresh
        if state.open {
            let o = state.openSize
            if state.dropping {
                let over = NotchState.isAirDrop(CGPoint(x: p.x - (s.frame.midX - o.width / 2), y: s.frame.maxY - p.y))
                if state.overAirDrop != over { state.overAirDrop = over }
            }
            // A card is narrower than the line it grew from, so the ends of that line still count.
            let w = state.peek ? max(o.width, state.size.width + 2 * NotchState.noticeWings.right) : o.width
            let big = CGRect(x: s.frame.midX - w / 2, y: s.frame.maxY - o.height, width: w, height: o.height + 2).insetBy(dx: -14, dy: -14)
            if big.contains(p) { closing?.cancel(); closing = nil } else if state.peek, Answer.shared.busy {
                // Someone is writing: the mouse may go anywhere, and only a click elsewhere with nothing written closes it.
                if e.type == .leftMouseDown, Answer.shared.words.isEmpty, !Answer.shared.sending { hide() }
            } else if closing == nil { closeSoon() }
            return
        }
        guard small.contains(p) else { opening?.cancel(); opening = nil; return }
        switch e.type {
        case .leftMouseDragged:
            let board = NSPasteboard(name: .drag)
            guard board.changeCount != dragCount, board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return }
            state.tab = .shelf
            show(whole: true)
        case .leftMouseDown: show()
        case .mouseMoved:
            guard Store.shared.s.notchHover, opening == nil else { return }
            let work = DispatchWorkItem { [weak self] in self?.show() }
            opening = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
        default: break
        }
    }

    func show(whole: Bool = false) {
        opening = nil
        closing?.cancel(); closing = nil
        guard running, !state.open else { return }
        Journal.step("the notch opens")
        panel?.ignoresMouseEvents = false
        state.peek = !whole && Notices.shared.fresh != nil
        Agenda.shared.check(Store.shared.s.calendar)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { state.open = true }
    }

    private func closeSoon() {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    func hide() {
        closing = nil
        Answer.shared.reset()
        state.overAirDrop = false
        dragCount = NSPasteboard(name: .drag).changeCount
        panel?.ignoresMouseEvents = true
        panel?.makeFirstResponder(nil)
        if panel?.isKeyWindow == true { panel?.orderOut(nil); panel?.orderFrontRegardless() }
        let read = state.open && state.peek
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { state.open = false; if read { Notices.shared.dismiss() } else { Notices.shared.resume() } }
    }
}

/// Flares out at the top like the real notch, round at the bottom.
struct NotchShape: InsettableShape {
    var flare: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }
    func inset(by amount: CGFloat) -> NotchShape { self }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let l = r.minX + flare, t = r.maxX - flare
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: l, y: r.minY + flare), control: CGPoint(x: l, y: r.minY))
        p.addLine(to: CGPoint(x: l, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: l + radius, y: r.maxY), control: CGPoint(x: l, y: r.maxY))
        p.addLine(to: CGPoint(x: t - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: t, y: r.maxY - radius), control: CGPoint(x: t, y: r.maxY))
        p.addLine(to: CGPoint(x: t, y: r.minY + flare))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    static let openSize = CGSize(width: 620, height: 212)
    @ObservedObject var state = NotchState.shared
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var timer = Countdown.shared
    @ObservedObject var awake = Awake.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var notices = Notices.shared
    @ObservedObject var agenda = Agenda.shared
    @Environment(\.accessibilityReduceTransparency) private var solid

    private enum Live: Equatable { case none, flash, notice, timer, meeting, music, awake }
    private var live: Live {
        if state.flash != nil { return .flash }
        if notices.fresh != nil { return .notice }
        guard store.s.notchLive else { return .none }
        if timer.active { return .timer }
        if agenda.soon != nil { return .meeting }
        if music.track?.playing == true { return .music }
        return awake.on ? .awake : .none
    }
    private var wing: (left: CGFloat, right: CGFloat) {
        switch live {
        case .none: (0, 0)
        case .flash, .timer, .meeting: (86, 86)
        case .notice: NotchState.noticeWings
        case .music, .awake: (42, 42)
        }
    }

    var body: some View {
        let wing = wing, drop = !state.open && live == .notice ? state.drop : nil
        let big = state.open ? state.openSize : drop
        let width = big?.width ?? state.size.width + wing.left + wing.right
        let height = big?.height ?? state.size.height
        let radius: CGFloat = state.open ? 26 : drop != nil ? 20 : 10
        // Without a real notch there is nothing to draw until something is live.
        let visible = state.open || state.hasNotch || live != .none
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if state.open {
                    if state.peek, let n = notices.fresh { NoticeCard(notice: n, bar: state.bar).transition(.opacity) } else { OpenNotch().id(store.s.language).transition(.opacity) }
                } else if drop != nil, let n = notices.fresh {
                    NoticeDrop(notice: n, notch: state.size).id(n.id + n.body).transition(.opacity)
                } else { wings.transition(.opacity) }
            }
            .frame(width: width, height: height, alignment: .top)
            .clipShape(NotchShape(flare: 0, radius: radius))
            .background { back(big != nil, radius).padding(.horizontal, big != nil ? -12 : -6) }
            .opacity(visible ? 1 : 0)
            // The line may be longer on one side; the notch itself stays where it is.
            .offset(x: big != nil ? 0 : (wing.right - wing.left) / 2)
            Spacer(minLength: 0)
        }
        .frame(width: NotchController.area.width, height: NotchController.area.height, alignment: .top)
        .animation(.spring(response: 0.32, dampingFraction: 0.84), value: live)
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: drop)
        .environment(\.colorScheme, .dark)
    }

    /// Black at the top, where it continues the real notch, and glass further down.
    private func back(_ big: Bool, _ radius: CGFloat) -> some View {
        let shape = NotchShape(flare: big ? 12 : 6, radius: radius)
        let clear = big && store.s.glass && !solid
        return shape
            .fill(LinearGradient(stops: [.init(color: .black, location: 0.2), .init(color: .black.opacity(clear ? (state.open ? 0.34 : 0.62) : 1), location: 1)], startPoint: .top, endPoint: .bottom))
            .background {
                if clear {
                    if #available(macOS 26, *) { Color.clear.glassEffect(.regular.tint(.black.opacity(0.3)), in: shape) } else { shape.fill(.ultraThinMaterial) }
                }
            }
    }

    @ViewBuilder private var wings: some View {
        HStack(spacing: 0) {
            Group {
                switch live {
                case .flash: Image(systemName: state.flash?.icon ?? "").foregroundStyle(.white)
                case .timer: Image(systemName: timer.paused == nil ? "timer" : "pause.fill").foregroundStyle(Look.pearl)
                case .meeting: Image(systemName: "calendar").foregroundStyle(Look.pearl)
                case .music:
                    if let i = music.art { Image(nsImage: i).resizable().scaledToFill().frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)) } else if let i = music.icon { Image(nsImage: i).resizable().frame(width: 20, height: 20) } else { Image(systemName: "music.note") }
                case .notice: if let n = notices.fresh { NoticeIcon(app: n.app, size: 20) }
                case .awake: Image(systemName: "cup.and.saucer.fill").foregroundStyle(Look.pearl)
                case .none: EmptyView()
                }
            }
            .frame(width: wing.left)
            Spacer(minLength: 0)
            Group {
                switch live {
                case .flash:
                    if let v = state.flash?.level {
                        Capsule().fill(Look.slate).frame(width: 60, height: 6)
                            .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: 60 * v, height: 6) }
                    } else {
                        Text(state.flash?.text ?? "").lineLimit(1).minimumScaleFactor(0.7).padding(.trailing, 8)
                    }
                case .timer:
                    TimelineView(.periodic(from: .now, by: 1)) { c in
                        Text(Countdown.text(timer.remaining(c.date))).monospacedDigit()
                    }
                case .meeting:
                    if let m = agenda.soon { TimelineView(.periodic(from: m.start.addingTimeInterval(-Agenda.notice), by: 60)) { c in Text(tr("\(Agenda.minutes(to: m, now: c.date)) мин")).monospacedDigit() } }
                case .music: Bars()
                case .notice:
                    if let n = notices.fresh {
                        (Text(n.title.isEmpty ? n.app : n.title).fontWeight(.semibold) + Text("  " + n.line).fontWeight(.regular).foregroundColor(Look.fog))
                            .font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6).padding(.trailing, 12)
                            .id(n.id + n.body).transition(.opacity)
                    }
                default: EmptyView()
                }
            }
            .frame(width: wing.right)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .frame(height: state.size.height)
    }
}

/// Four dancing bars. The system animates them by itself, so they cost this program nothing.
private struct Bars: View {
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View { Dance(still: still).frame(width: 18, height: 14) }

    private struct Dance: NSViewRepresentable {
        var still: Bool
        func makeNSView(context: Context) -> BarsView { BarsView(still: still) }
        func updateNSView(_ v: BarsView, context: Context) {}
    }

    private final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private let still: Bool

        init(still: Bool) {
            self.still = still
            super.init(frame: CGRect(x: 0, y: 0, width: 18, height: 14))
            wantsLayer = true
            for (i, b) in bars.enumerated() {
                b.backgroundColor = NSColor(Look.pearl).cgColor
                b.cornerRadius = 1.5
                b.bounds = CGRect(x: 0, y: 0, width: 3, height: 9)
                b.position = CGPoint(x: 1.5 + Double(i) * 5, y: 7)
                layer?.addSublayer(b)
            }
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !still else { return }
            for (i, b) in bars.enumerated() {
                let a = CABasicAnimation(keyPath: "bounds.size.height")
                a.fromValue = 4; a.toValue = 14
                a.duration = [0.42, 0.31, 0.37, 0.48][i]
                a.timeOffset = Double(i) * 0.17
                a.autoreverses = true
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
                b.add(a, forKey: "dance")
            }
        }
    }
}

private struct OpenNotch: View {
    @ObservedObject var state = NotchState.shared
    @ObservedObject var battery = Battery.shared
    @ObservedObject var awake = Awake.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var notices = Notices.shared

    private var tabs: [NotchTab] { NotchTab.allCases.filter { ($0 != .clips || store.s.clipboard) && ($0 != .notices || store.s.notices) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(tabs, id: \.self) { t in
                    Button { state.tab = t } label: { Image(systemName: t.icon) }
                        .buttonStyle(SquareButton(on: state.tab == t, size: 28))
                        .overlay(alignment: .topTrailing) { if t == .notices, notices.unread > 0 { Circle().fill(Look.pearl).frame(width: 7, height: 7).offset(x: 1, y: -1) } }
                        .help(t.title).accessibilityLabel(t == .notices && notices.unread > 0 ? tr("\(t.title), новых: \(notices.unread)") : t.title)
                }
                Spacer()
                if let p = battery.percent {
                    HStack(spacing: 4) { Text("\(p) %").monospacedDigit(); Image(systemName: battery.icon) }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Look.fog)
                        .fixedSize()
                }
                Button { awake.toggle() } label: { Image(systemName: "cup.and.saucer.fill") }
                    .buttonStyle(SquareButton(on: awake.on, size: 28)).help(tr("Не давать Mac уснуть")).accessibilityLabel(tr("Не давать Mac уснуть"))
                Button { AppDelegate.shared?.openSettings() } label: { Image(systemName: "gearshape.fill") }
                    .buttonStyle(SquareButton(size: 28)).help(tr("Настройки")).accessibilityLabel(tr("Настройки"))
            }
            .padding(.horizontal, 14)
            .frame(height: max(34, state.size.height + 2))

            Group {
                switch tabs.contains(state.tab) ? state.tab : .home {
                case .home: HomeTab()
                case .notices: NoticesTab()
                case .timer: TimerTab()
                case .shelf: ShelfTab()
                case .notes: NotesTab()
                case .clips: ClipsTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(EdgeInsets(top: 8, leading: 18, bottom: 18, trailing: 18))
        }
        .foregroundStyle(Look.snow)
        .frame(width: NotchView.openSize.width, height: NotchView.openSize.height)
        .modifier(Dropping(on: !state.still) { urls, place in
            let paths = urls.filter(\.isFileURL).map(\.path)
            guard !paths.isEmpty else { return false }
            if NotchState.isAirDrop(place) { AirDrop.send(paths); return true }
            store.s.shelf = (paths + store.s.shelf.filter { !paths.contains($0) }).prefix(30).map { $0 }
            state.tab = .shelf
            return true
        })
    }
}

private struct Dropping: ViewModifier {
    var on: Bool
    var take: ([URL], CGPoint) -> Bool
    init(on: Bool, take: @escaping ([URL], CGPoint) -> Bool) { self.on = on; self.take = take }
    func body(content: Content) -> some View {
        if on { content.dropDestination(for: URL.self) { urls, place in take(urls, place) } isTargeted: { NotchState.shared.dropping = $0 } } else { content }
    }
}

final class AirDrop: NSObject, NSSharingServiceDelegate {
    private static let shared = AirDrop()
    private var service: NSSharingService?
    private var hidden: NSWindow?
    private var before: NSRunningApplication?

    /// Opens the system's own window with the people nearby.
    static func send(_ paths: [String]) {
        let files = paths.filter(FileManager.default.fileExists).map { URL(fileURLWithPath: $0) }
        NotchState.shared.close()
        guard let s = NSSharingService(named: .sendViaAirDrop), !files.isEmpty, s.canPerform(withItems: files) else {
            NotchState.shared.flash(icon: "exclamationmark.triangle.fill", text: tr("Не вышло"), seconds: 3)
            return
        }
        shared.finish()
        shared.start(s, AppDelegate.shared?.window)
        s.perform(withItems: files)
    }

    /// AirDrop brings Snegir to the front, and settings left open in the background would come along.
    func start(_ s: NSSharingService, _ settings: NSWindow?) {
        s.delegate = self
        service = s // it has to stay while its window is open
        guard !NSApp.isActive else { return }
        before = NSWorkspace.shared.frontmostApplication
        if let settings, settings.isVisible { hidden = settings; settings.orderOut(nil) }
    }

    func finish() {
        if let hidden, !hidden.isVisible { hidden.orderBack(nil) } // it may have been opened again meanwhile
        if NSApp.isActive { before?.activate() }
        hidden = nil; before = nil; service = nil
    }

    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { finish() }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) { finish() } // also when cancelled
}

/// The date, and under it what comes next.
private struct TodayColumn: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var agenda = Agenda.shared
    var body: some View {
        TimelineView(.everyMinute) { c in
            if store.s.calendar, agenda.allowed { list(c.date).frame(width: 196) } else { date(c.date).frame(width: 128) }
        }
        .environment(\.locale, Language.locale)
    }

    private func date(_ d: Date) -> some View {
        VStack(spacing: 0) {
            Text(d, format: .dateTime.weekday(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
            Text(d, format: .dateTime.day()).font(.system(size: 52, weight: .bold)).foregroundStyle(Look.pearl)
            Text(d, format: .dateTime.month(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
            if store.s.calendar {
                Button { agenda.ask() } label: {
                    Text(tr("Показать встречи")).font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Look.slate)).contentShape(Capsule())
                }.buttonStyle(.plain).padding(.top, 8)
            }
        }
    }

    private func list(_ d: Date) -> some View {
        let next = Agenda.upcoming(agenda.meetings, now: d).prefix(2)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text(d, format: .dateTime.day()).font(.system(size: 38, weight: .bold)).foregroundStyle(Look.pearl)
                VStack(alignment: .leading, spacing: 0) {
                    Text(d, format: .dateTime.weekday(.wide))
                    Text(d, format: .dateTime.month(.wide))
                }.font(.system(size: 12)).foregroundStyle(Look.fog)
            }
            if next.isEmpty { Text(tr("Сегодня и завтра встреч больше нет")).font(.system(size: 12)).foregroundStyle(Look.fog).fixedSize(horizontal: false, vertical: true) }
            ForEach(next) { m in
                Button { NotchState.shared.close(); Agenda.openCalendar() } label: {
                    HStack(spacing: 8) {
                        Capsule().fill(m.color.map(Color.init(nsColor:)) ?? Look.pearl).frame(width: 3, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title.isEmpty ? tr("Без названия") : m.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(Agenda.when(m, now: d)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeTab: View {
    @ObservedObject var music = NowPlaying.shared
    var body: some View {
        HStack(spacing: 18) {
            if music.players.count > 1 {
                ScrollView(showsIndicators: false) { VStack(spacing: 8) { ForEach(music.players, id: \.key) { PlayerRow(track: $0) } } }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: CGFloat(min(3, music.players.count)) * (PlayerRow.height + 8) - 8)
                    .frame(maxWidth: .infinity)
            } else { single }
            TodayColumn()
        }
    }

    @ViewBuilder private var single: some View {
        PlayerCover(track: music.track, size: 104)
        VStack(alignment: .leading, spacing: 5) {
            Text(music.track?.title ?? tr("Ничего не играет")).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Text(music.track.map { $0.artist ?? "" } ?? tr("Включи музыку или видео")).font(.system(size: 13)).foregroundStyle(Look.fog).lineLimit(1)
            if let t = music.track, let d = t.duration, d > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    HStack(spacing: 8) {
                        Text(Countdown.text(t.elapsed(at: c.date)))
                        Progress(part: t.elapsed(at: c.date) / d).frame(height: 5)
                        Text(Countdown.text(d))
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
                }
            }
            PlayerButtons(track: music.track, size: 34).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Progress: View {
    var part: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Look.slate).overlay(alignment: .leading) { Capsule().fill(Look.pearl).frame(width: g.size.width * min(1, max(0, part))) }
        }
    }
}

/// The cover with the program's icon in its corner.
private struct PlayerCover: View {
    @ObservedObject var music = NowPlaying.shared
    var track: Track?
    var size: CGFloat
    var body: some View {
        Group {
            if let t = track, let i = music.art(t) {
                Color.clear.overlay(Image(nsImage: i).resizable().scaledToFill())
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.155, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let app = music.icon(t) { Image(nsImage: app).resizable().frame(width: size < 60 ? 20 : 30, height: size < 60 ? 20 : 30).offset(x: size < 60 ? 5 : 7, y: size < 60 ? 3 : 7) }
                    }
            } else if let t = track, let i = music.icon(t) { Image(nsImage: i).resizable() } else {
                RoundedRectangle(cornerRadius: size * 0.19, style: .continuous).fill(Look.slate)
                    .overlay(Image(systemName: "music.note").font(.system(size: size / 3)).foregroundStyle(Look.fog))
            }
        }
        .frame(width: size, height: size)
    }
}

private struct PlayerButtons: View {
    var track: Track?
    var size: CGFloat
    var body: some View {
        HStack(spacing: size > 30 ? 8 : 5) {
            if let t = track, !NowPlaying.shared.obeys(t) {
                Button { NowPlaying.shared.show(t) } label: { Image(systemName: "arrow.up.forward.app") }
                    .help(tr("macOS даёт управлять этой программой, только когда она играла последней. Кнопка откроет её.")).accessibilityLabel(tr("Открыть программу"))
            } else {
                button("backward.fill", .previous, track?.previous).accessibilityLabel(tr("Предыдущий трек"))
                button(track?.playing == true ? "pause.fill" : "play.fill", .toggle, true).accessibilityLabel(tr("Играть или пауза"))
                button("forward.fill", .next, track?.next).accessibilityLabel(tr("Следующий трек"))
            }
        }
        .buttonStyle(SquareButton(size: size))
    }
    private func button(_ icon: String, _ o: Order, _ can: Bool?) -> some View {
        Button { if let track { NowPlaying.shared.order(o, track) } else { Run.act(.sys(o.key)) } } label: { Image(systemName: icon).opacity(can == false ? 0.3 : 1) }.disabled(can == false)
    }
}

/// One of several programs that play something.
private struct PlayerRow: View {
    static let height: CGFloat = 44
    var track: Track
    var body: some View {
        HStack(spacing: 14) {
            Button { NowPlaying.shared.show(track) } label: { PlayerCover(track: track, size: 40) }.buttonStyle(.plain).help(tr("Открыть программу")).accessibilityLabel(tr("Открыть программу"))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let a = track.artist, !a.isEmpty { Text(a).font(.system(size: 11)).foregroundStyle(Look.fog).lineLimit(1) }
                if let d = track.duration, d > 0 {
                    TimelineView(.periodic(from: .now, by: track.playing ? 1 : 3600)) { c in Progress(part: track.elapsed(at: c.date) / d) }.frame(height: 3).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayerButtons(track: track, size: 30)
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .contain).accessibilityLabel(track.title ?? "")
    }
}

private struct TimerTab: View {
    @ObservedObject var timer = Countdown.shared
    var body: some View {
        if timer.active {
            HStack(spacing: 26) {
                TimelineView(.periodic(from: .now, by: 0.5)) { c in
                    let left = timer.remaining(c.date)
                    HStack(spacing: 26) {
                        Circle().stroke(Look.slate, lineWidth: 10)
                            .overlay(Circle().trim(from: 0, to: timer.total > 0 ? left / timer.total : 0)
                                .stroke(Look.pearl, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90)))
                            .frame(width: 96, height: 96)
                        Text(Countdown.text(left)).font(.system(size: 54, weight: .bold)).monospacedDigit().frame(minWidth: 170, alignment: .leading)
                    }
                }
                Button { timer.togglePause() } label: { Image(systemName: timer.paused == nil ? "pause.fill" : "play.fill") }
                    .buttonStyle(SquareButton(on: true, size: 46)).accessibilityLabel(timer.paused == nil ? tr("Пауза") : tr("Продолжить"))
                Button { timer.cancel() } label: { Image(systemName: "xmark") }.buttonStyle(SquareButton(size: 46)).accessibilityLabel(tr("Сбросить"))
            }
        } else {
            VStack(spacing: 14) {
                HStack(spacing: 16) {
                    Button { timer.minutes = max(1, timer.minutes - (timer.minutes > 10 ? 5 : 1)) } label: { Image(systemName: "minus") }.buttonStyle(SquareButton(size: 40)).accessibilityLabel(tr("Меньше"))
                    Text(tr("\(timer.minutes) мин")).font(.system(size: 40, weight: .bold)).monospacedDigit().frame(width: 190)
                    Button { timer.minutes = min(180, timer.minutes + (timer.minutes >= 10 ? 5 : 1)) } label: { Image(systemName: "plus") }.buttonStyle(SquareButton(size: 40)).accessibilityLabel(tr("Больше"))
                    Button { timer.start(timer.minutes) } label: { Image(systemName: "play.fill") }.buttonStyle(SquareButton(on: true, size: 46)).accessibilityLabel(tr("Запустить"))
                }
                HStack(spacing: 8) {
                    ForEach([3, 5, 10, 15, 25, 45], id: \.self) { m in
                        Button { timer.start(m) } label: {
                            Text("\(m)").font(.system(size: 14, weight: .semibold)).frame(width: 54, height: 30).background(Capsule().fill(Look.slate)).contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityLabel(tr("\(m) минут"))
                    }
                }
            }
        }
    }
}

private struct ShelfTab: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var state = NotchState.shared
    var body: some View {
        if store.s.shelf.isEmpty || state.dropping {
            HStack(spacing: 10) {
                place("tray.and.arrow.down.fill", state.dropping ? tr("На полку") : tr("Перетащи файлы сюда"), state.dropping && !state.overAirDrop)
                if state.dropping { place("dot.radiowaves.left.and.right", "AirDrop", state.overAirDrop).frame(width: NotchState.airDropWidth) }
            }
        } else {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.s.shelf, id: \.self) { path in
                            let url = URL(fileURLWithPath: path)
                            VStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 58, height: 58)
                                Text(url.lastPathComponent).font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 92, height: 116)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
                            .overlay(alignment: .topTrailing) {
                                Button { store.s.shelf.removeAll { $0 == path } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)) }
                                    .buttonStyle(.plain).foregroundStyle(Look.fog).padding(5).accessibilityLabel(tr("Убрать с полки"))
                            }
                            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
                            .contextMenu { Button(tr("Отправить по AirDrop")) { AirDrop.send([path]) } }
                        }
                    }
                }
                VStack(spacing: 10) {
                Button { AirDrop.send(store.s.shelf) } label: { Image(systemName: "dot.radiowaves.left.and.right") }.buttonStyle(SquareButton(size: 36)).help(tr("Отправить всё по AirDrop")).accessibilityLabel(tr("Отправить всё по AirDrop"))
                Button { store.s.shelf = [] } label: { Image(systemName: "trash") }.buttonStyle(SquareButton(size: 36)).help(tr("Очистить полку, файлы останутся на месте")).accessibilityLabel(tr("Очистить полку"))
                }
            }
        }
    }

    private func place(_ icon: String, _ text: String, _ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(on ? Look.pearl : Look.slate, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
            .overlay(VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 28)).foregroundStyle(on ? Look.pearl : Look.fog)
                Text(text).font(.system(size: 15, weight: .medium))
            })
    }
}

private struct NotesTab: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        TextEditor(text: $store.s.notes)
            .font(.system(size: 14)).scrollContentBackground(.hidden).padding(8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
            .overlay(alignment: .topLeading) {
                if store.s.notes.isEmpty { Text(tr("Запиши мысль…")).font(.system(size: 14)).foregroundStyle(Look.fog).padding(EdgeInsets(top: 8, leading: 13, bottom: 0, trailing: 0)).allowsHitTesting(false) }
            }
    }
}

private struct ClipsTab: View {
    @ObservedObject var clips = ClipStore.shared
    @State private var copied: UUID?
    var body: some View {
        if clips.items.isEmpty {
            Text(tr("Скопируй что-нибудь, и оно появится здесь")).font(.system(size: 15)).foregroundStyle(Look.fog)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(clips.items.prefix(12)) { c in
                        Button {
                            clips.copy(c)
                            copied = c.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if copied == c.id { copied = nil } }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ClipPreview(clip: c, lines: 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                Text(copied == c.id ? tr("Скопировано") : c.app).font(.system(size: 11)).foregroundStyle(copied == c.id ? Look.pearl : Look.fog).lineLimit(1)
                            }
                            .padding(10).frame(width: 150, height: 124)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
