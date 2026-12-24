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
    /// Open just enough to read one notification.
    @Published var peek = false
    /// Being drawn as a picture, which can't hold a place to drop files.
    var still = false
    private var clear: DispatchWorkItem?
    var close: () -> Void = {}

    /// Room beside the notch for the line about a notification.
    static let noticeWings: (left: CGFloat, right: CGFloat) = (42, 184)
    var bar: CGFloat { max(34, size.height + 2) }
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
    private(set) var running = false

    func start() {
        guard !running else { return }
        running = true
        state.close = { [weak self] in self?.hide() }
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
        let small = CGRect(x: s.frame.midX - state.size.width / 2 - wings.left, y: s.frame.maxY - state.size.height, width: state.size.width + wings.left + wings.right, height: state.size.height + 2)
        if state.open {
            let o = state.openSize
            // A card is narrower than the line it grew from, so the ends of that line still count.
            let w = state.peek ? max(o.width, state.size.width + 2 * NotchState.noticeWings.right) : o.width
            let big = CGRect(x: s.frame.midX - w / 2, y: s.frame.maxY - o.height, width: w, height: o.height + 2).insetBy(dx: -14, dy: -14)
            if big.contains(p) { closing?.cancel(); closing = nil } else if closing == nil { closeSoon() }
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
        panel?.ignoresMouseEvents = false
        state.peek = !whole && Notices.shared.fresh != nil
        withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { state.open = true }
    }

    private func closeSoon() {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    func hide() {
        closing = nil
        dragCount = NSPasteboard(name: .drag).changeCount
        panel?.ignoresMouseEvents = true
        panel?.makeFirstResponder(nil)
        if panel?.isKeyWindow == true { panel?.orderOut(nil); panel?.orderFrontRegardless() }
        let read = state.open && state.peek
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { state.open = false; if read { Notices.shared.dismiss() } }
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
    @Environment(\.accessibilityReduceTransparency) private var solid

    private enum Live: Equatable { case none, flash, notice, timer, music, awake }
    private var live: Live {
        if state.flash != nil { return .flash }
        if notices.fresh != nil { return .notice }
        guard store.s.notchLive else { return .none }
        if timer.active { return .timer }
        if music.track?.playing == true { return .music }
        return awake.on ? .awake : .none
    }
    private var wing: (left: CGFloat, right: CGFloat) {
        switch live {
        case .none: (0, 0)
        case .flash, .timer: (86, 86)
        case .notice: NotchState.noticeWings
        case .music, .awake: (42, 42)
        }
    }

    var body: some View {
        let big = state.openSize, wing = wing
        let width = state.open ? big.width : state.size.width + wing.left + wing.right
        let height = state.open ? big.height : state.size.height
        // Without a real notch there is nothing to draw until something is live.
        let visible = state.open || state.hasNotch || live != .none
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if state.open {
                    if state.peek, let n = notices.fresh { NoticeCard(notice: n, bar: state.bar).transition(.opacity) } else { OpenNotch().id(store.s.language).transition(.opacity) }
                } else { wings.transition(.opacity) }
            }
            .frame(width: width, height: height, alignment: .top)
            .clipShape(NotchShape(flare: 0, radius: state.open ? 26 : 10))
            .background { back.padding(.horizontal, state.open ? -12 : -6) }
            .opacity(visible ? 1 : 0)
            // The line may be longer on one side; the notch itself stays where it is.
            .offset(x: state.open ? 0 : (wing.right - wing.left) / 2)
            Spacer(minLength: 0)
        }
        .frame(width: NotchController.area.width, height: NotchController.area.height, alignment: .top)
        .animation(.spring(response: 0.32, dampingFraction: 0.84), value: live)
        .environment(\.colorScheme, .dark)
    }

    /// Black at the top, where it continues the real notch, and glass further down.
    private var back: some View {
        let shape = NotchShape(flare: state.open ? 12 : 6, radius: state.open ? 26 : 10)
        let clear = state.open && store.s.glass && !solid
        return shape
            .fill(LinearGradient(stops: [.init(color: .black, location: 0.2), .init(color: .black.opacity(clear ? 0.34 : 1), location: 1)], startPoint: .top, endPoint: .bottom))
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
        .modifier(Dropping(on: !state.still) { urls in
            let paths = urls.filter(\.isFileURL).map(\.path)
            guard !paths.isEmpty else { return false }
            store.s.shelf = (paths + store.s.shelf.filter { !paths.contains($0) }).prefix(30).map { $0 }
            state.tab = .shelf
            return true
        })
    }
}

private struct Dropping: ViewModifier {
    var on: Bool
    var take: ([URL]) -> Bool
    init(on: Bool, take: @escaping ([URL]) -> Bool) { self.on = on; self.take = take }
    func body(content: Content) -> some View {
        if on { content.dropDestination(for: URL.self) { urls, _ in take(urls) } isTargeted: { NotchState.shared.dropping = $0 } } else { content }
    }
}

private struct HomeTab: View {
    @ObservedObject var music = NowPlaying.shared
    var body: some View {
        HStack(spacing: 18) {
            Group {
                if let i = music.art {
                    Color.clear.overlay(Image(nsImage: i).resizable().scaledToFill())
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            if let app = music.icon { Image(nsImage: app).resizable().frame(width: 30, height: 30).offset(x: 7, y: 7) }
                        }
                } else if let i = music.icon { Image(nsImage: i).resizable() } else {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.slate)
                        .overlay(Image(systemName: "music.note").font(.system(size: 34)).foregroundStyle(Look.fog))
                }
            }
            .frame(width: 104, height: 104)

            VStack(alignment: .leading, spacing: 5) {
                Text(music.track?.title ?? tr("Ничего не играет")).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text(music.track.map { $0.artist ?? "" } ?? tr("Включи музыку или видео")).font(.system(size: 13)).foregroundStyle(Look.fog).lineLimit(1)
                if let d = music.track?.duration, d > 0 {
                    TimelineView(.periodic(from: .now, by: 1)) { c in
                        let e = music.elapsed(at: c.date)
                        HStack(spacing: 8) {
                            Text(Countdown.text(e))
                            GeometryReader { g in
                                Capsule().fill(Look.slate).overlay(alignment: .leading) { Capsule().fill(Look.pearl).frame(width: g.size.width * min(1, e / d)) }
                            }.frame(height: 5)
                            Text(Countdown.text(d))
                        }
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
                    }
                }
                HStack(spacing: 8) {
                    Button { Run.act(.sys(.previous)) } label: { Image(systemName: "backward.fill") }.accessibilityLabel(tr("Предыдущий трек"))
                    Button { Run.act(.sys(.playPause)) } label: { Image(systemName: music.track?.playing == true ? "pause.fill" : "play.fill") }.accessibilityLabel(tr("Играть или пауза"))
                    Button { Run.act(.sys(.next)) } label: { Image(systemName: "forward.fill") }.accessibilityLabel(tr("Следующий трек"))
                }
                .buttonStyle(SquareButton(size: 34)).padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            TimelineView(.everyMinute) { c in
                VStack(spacing: 0) {
                    Text(c.date, format: .dateTime.weekday(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
                    Text(c.date, format: .dateTime.day()).font(.system(size: 52, weight: .bold)).foregroundStyle(Look.pearl)
                    Text(c.date, format: .dateTime.month(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
                }
                .environment(\.locale, Language.locale)
            }
            .frame(width: 110)
        }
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
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(state.dropping ? Look.pearl : Look.slate, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                .overlay(VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 28)).foregroundStyle(state.dropping ? Look.pearl : Look.fog)
                    Text(tr("Перетащи файлы сюда")).font(.system(size: 15, weight: .medium))
                })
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
                        }
                    }
                }
                Button { store.s.shelf = [] } label: { Image(systemName: "trash") }.buttonStyle(SquareButton(size: 36)).help(tr("Очистить полку, файлы останутся на месте")).accessibilityLabel(tr("Очистить полку"))
            }
        }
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
