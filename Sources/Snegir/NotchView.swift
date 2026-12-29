// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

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
    @ThemePalette private var palette
    static let openSize = CGSize(width: 620, height: 212)
    @ObservedObject var state = NotchState.shared
    @ObservedObject var music = NowPlaying.shared
    @ObservedObject var timer = Countdown.shared
    @ObservedObject var awake = Awake.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var notices = Notices.shared
    @ObservedObject var agenda = Agenda.shared
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var live: NotchState.Live { state.live }
    private var wing: (left: CGFloat, right: CGFloat) { NotchState.wings(for: live) }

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
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: live)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: drop)
        .environment(\.colorScheme, .dark)
    }

    /// Black at the top, where it continues the real notch, and glass further down.
    private func back(_ big: Bool, _ radius: CGFloat) -> some View {
        let shape = NotchShape(flare: big ? 12 : 6, radius: radius)
        let clear = big && store.s.glass && !solid
        return shape
            .fill(LinearGradient(stops: [.init(color: .black, location: 0.2), .init(color: (big ? Look.night : .black).opacity(clear ? (state.open ? 0.50 : 0.75) : 1), location: 1)], startPoint: .top, endPoint: .bottom))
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
                case .timer: Image(systemName: timer.paused == nil ? "timer" : "pause.fill").foregroundStyle(palette[.playback].mark)
                case .meeting: Image(systemName: "calendar").foregroundStyle(palette[.island].mark)
                case .music:
                    if let i = music.art { Image(nsImage: i).resizable().scaledToFill().frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous)) } else if let i = music.icon { Image(nsImage: i).resizable().frame(width: 20, height: 20) } else { Image(systemName: "music.note") }
                case .notice: if let n = notices.fresh { NoticeIcon(app: n.app, size: 20) }
                case .awake: Image(systemName: "cup.and.saucer.fill").foregroundStyle(palette[.island].mark)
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
                    if let paused = timer.paused {
                        Text(Countdown.text(paused)).foregroundStyle(palette[.playback].mark).monospacedDigit()
                    } else {
                        TimelineView(.periodic(from: .now, by: 1)) { c in
                            Text(Countdown.text(timer.remaining(c.date))).monospacedDigit()
                        }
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
    @ThemePalette private var palette
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View { Dance(still: still, color: palette[.playback].visible).frame(width: 18, height: 14) }

    private struct Dance: NSViewRepresentable {
        var still: Bool
        var color: TintRGB
        func makeNSView(context: Context) -> BarsView { BarsView(still: still) }
        func updateNSView(_ v: BarsView, context: Context) { v.still = still; v.tint(color) }
    }

    private final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        var still: Bool { didSet { if still != oldValue { refresh() } } }

        init(still: Bool) {
            self.still = still
            super.init(frame: CGRect(x: 0, y: 0, width: 18, height: 14))
            wantsLayer = true
            for (i, b) in bars.enumerated() {
                b.cornerRadius = 1.5
                b.bounds = CGRect(x: 0, y: 0, width: 3, height: 9)
                b.position = CGPoint(x: 1.5 + Double(i) * 5, y: 7)
                layer?.addSublayer(b)
            }
        }
        required init?(coder: NSCoder) { fatalError() }

        private var last: TintRGB?
        func tint(_ color: TintRGB) {
            guard last != color else { return }
            last = color
            let ink = NSColor(color.color)
            for (i, bar) in bars.enumerated() {
                bar.backgroundColor = ink.withAlphaComponent(i % 2 == 0 ? 1 : 0.91).cgColor
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            refresh()
        }

        private func refresh() {
            bars.forEach { $0.removeAnimation(forKey: "dance") }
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
    @ThemePalette private var palette
    @ObservedObject var state = NotchState.shared
    @ObservedObject var battery = Battery.shared
    @ObservedObject var awake = Awake.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var notices = Notices.shared

    private var tabs: [NotchTab] { NotchTab.visible(store.s) }
    private var selected: NotchTab { NotchTab.clamped(state.tab, for: store.s) }
    // Reserve the physical camera cutout, including wider future displays.
    private var buttonSize: CGFloat {
        let available = (NotchView.openSize.width - state.size.width) / 2 - 18
        return min(28, max(21, floor((available - 15) / 6)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(tabs, id: \.self) { t in
                    Button { state.tab = t } label: { Image(systemName: t.icon) }
                        .buttonStyle(SquareButton(on: selected == t, size: buttonSize))
                        .accessibilityAddTraits(selected == t ? .isSelected : [])
                        .overlay(alignment: .topTrailing) { if t == .notices, notices.unread > 0 { Circle().fill(palette[.island].mark).frame(width: 7, height: 7).offset(x: 1, y: -1) } }
                        .help(t.title).accessibilityLabel(t == .notices && notices.unread > 0 ? tr("\(t.title), новых: \(notices.unread)") : t.title)
                }
                Spacer()
                if let p = battery.percent, state.size.width <= 260 {
                    HStack(spacing: 4) { Text("\(p) %").monospacedDigit(); Image(systemName: battery.icon) }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Look.fog)
                        .fixedSize()
                }
                Button { state.pinned.toggle() } label: {
                    Image(systemName: state.pinned ? "pin.fill" : "pin")
                }.buttonStyle(SquareButton(on: state.pinned, size: buttonSize))
                    .help(state.pinned ? tr("Открепить остров") : tr("Закрепить остров"))
                    .accessibilityLabel(state.pinned ? tr("Открепить остров") : tr("Закрепить остров"))
                    .accessibilityAddTraits(state.pinned ? .isSelected : [])
                Button { awake.toggle() } label: { Image(systemName: "cup.and.saucer.fill") }
                    .buttonStyle(SquareButton(on: awake.on, size: buttonSize)).help(tr("Не давать Mac уснуть")).accessibilityLabel(tr("Не давать Mac уснуть"))
                Button { state.close(); Router.shared.page = .notch; AppDelegate.shared?.openSettings() } label: {
                    Image(systemName: "gearshape.fill")
                }.buttonStyle(SquareButton(size: buttonSize)).help(tr("Настройки")).accessibilityLabel(tr("Настройки"))
                Button { state.close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(SquareButton(size: buttonSize)).help(tr("Свернуть остров")).accessibilityLabel(tr("Свернуть остров"))
            }
            .padding(.horizontal, 14)
            .frame(height: max(34, state.size.height + 2))

            Group {
                switch selected {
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
            if state.tab == .shelf, NotchState.isAirDrop(place, bar: state.bar) { AirDrop.send(paths); return true }
            store.s.shelf = NotchState.shelf(adding: paths, to: store.s.shelf)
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
        if on {
            content.dropDestination(for: URL.self) { urls, place in
                take(urls, place)
            } isTargeted: { over in
                let state = NotchState.shared
                state.dropping = over
                if over { state.tab = .shelf } else { state.overAirDrop = false }
            }
        } else { content }
    }
}
