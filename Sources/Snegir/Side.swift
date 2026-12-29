// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import SwiftUI

/// The level as a thin upright stick with a live picture under it: the speaker gets louder, the sun gets bigger.
/// Drawn with plain layers: following the finger moves a few of them and nothing else.
final class LevelView: NSView {
    /// Wider than what is drawn, and reaching the edge of the screen, so that the mouse finds it easily.
    static let size = CGSize(width: 56, height: 196)
    static let stick = CGRect(x: 24, y: 32, width: 8, height: 140)
    static let thick = stick.insetBy(dx: -3, dy: 0)
    /// The pictures are drawn on a square of 40 and shown smaller, close to the width of the stick.
    private static let sheet = CGRect(x: 0, y: 0, width: 40, height: 40)
    private static let small = 0.66

    private var observation: AnyCancellable?
    private(set) var color: TintRGB?
    private let track = CALayer(), fill = CALayer(), under = CALayer(), label = CATextLayer()
    private var slider = Slider.volume, level: Float = 0, rest = 0.0
    private(set) var hot = false
    private(set) var pulling = false
    /// The mouse came or went.
    var hovered: (Bool) -> Void = { _ in }
    /// The mouse chose a level.
    var turned: (Slider, Float) -> Void = { _, _ in }
    private let sun = CALayer(), core = CALayer(), rays = (0..<8).map { _ in CALayer() }
    private let speaker = CALayer(), horn = CALayer(), slash = CALayer(), waves = (0..<3).map { _ in CAShapeLayer() }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let ink = NSColor(Look.pearl).cgColor

        track.masksToBounds = true
        track.borderWidth = 0.5
        track.borderColor = NSColor(white: 1, alpha: 0.22).cgColor
        dress()
        fill.backgroundColor = ink
        track.addSublayer(fill)
        Self.outline(under, 1.6, 0.5)
        layer?.addSublayer(under)
        layer?.addSublayer(track)
        shape()

        label.frame = CGRect(x: 0, y: Self.stick.maxY + 4, width: Self.size.width, height: 15)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        label.fontSize = 11
        label.alignmentMode = .center
        label.foregroundColor = ink
        label.contentsScale = 3
        label.opacity = 0
        Self.outline(label, 1.5, 1)
        layer?.addSublayer(label)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))

        for l in [sun, speaker] {
            l.bounds = Self.sheet
            l.position = CGPoint(x: Self.stick.midX, y: 14)
            l.setAffineTransform(CGAffineTransform(scaleX: Self.small, y: Self.small))
            Self.outline(l, 1.5, 1)
            layer?.addSublayer(l)
        }
        let middle = CGPoint(x: Self.sheet.midX, y: Self.sheet.midY)

        core.backgroundColor = ink
        core.position = middle
        sun.addSublayer(core)
        for r in rays {
            r.backgroundColor = ink
            r.cornerRadius = 1.2
            r.anchorPoint = CGPoint(x: 0.5, y: 0)
            r.position = middle
            sun.addSublayer(r)
        }

        let look = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold).applying(.init(paletteColors: [NSColor(Look.pearl)]))
        if let i = NSImage(systemSymbolName: "speaker.fill", accessibilityDescription: nil)?.withSymbolConfiguration(look) {
            let silhouette = CALayer()
            silhouette.contentsScale = 3
            silhouette.contents = i.layerContents(forContentsScale: 3)
            horn.bounds = CGRect(origin: .zero, size: i.size)
            silhouette.frame = horn.bounds
            horn.mask = silhouette
        }
        horn.position = middle
        speaker.addSublayer(horn)
        for (n, w) in waves.enumerated() {
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: 4 + CGFloat(n) * 3.6, startAngle: -0.8, endAngle: 0.8, clockwise: false)
            w.path = path
            w.fillColor = nil
            w.strokeColor = ink
            w.lineWidth = 2.2
            w.lineCap = .round
            w.contentsScale = 3
            speaker.addSublayer(w)
        }
        slash.backgroundColor = ink
        slash.cornerRadius = 1.1
        slash.bounds = CGRect(x: 0, y: 0, width: 2.2, height: 21)
        slash.position = middle
        slash.setAffineTransform(CGAffineTransform(rotationAngle: .pi / 4))
        speaker.addSublayer(slash)
        observation = Colors.shared.$pair.sink { [weak self] pair in
            self?.tint(pair.dark)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func tint(_ palette: Palette) {
        let next = palette[slider == .volume ? .volume : .brightness].visible
        guard color != next else { return }
        color = next
        let ink = NSColor(next.color).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.backgroundColor = ink
        core.backgroundColor = ink
        for ray in rays { ray.backgroundColor = ink }
        for wave in waves { wave.strokeColor = ink }
        slash.backgroundColor = ink
        horn.backgroundColor = ink
        CATransaction.commit()
    }

    /// Nothing lies behind the bar, so a tight shadow keeps it readable on white.
    private static func outline(_ l: CALayer, _ radius: CGFloat, _ strength: Float) {
        l.shadowColor = .black
        l.shadowOpacity = strength
        l.shadowRadius = radius
        l.shadowOffset = .zero
    }

    /// Plain see-through black. The system's glass works itself out again for every small change on top of it,
    /// which took a whole processor core here, and on a stick this thin nobody could see the difference.
    func dress() {
        let clear = Store.shared.s.glass && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        track.backgroundColor = clear ? NSColor(white: 0, alpha: 0.12).cgColor : NSColor(Look.night).cgColor
    }

    // MARK: Mouse

    private func shape() {
        let r = hot ? Self.thick : Self.stick
        track.frame = r
        track.cornerRadius = r.width / 2
        under.frame = r
        under.shadowPath = CGPath(roundedRect: under.bounds, cornerWidth: r.width / 2, cornerHeight: r.width / 2, transform: nil)
        fill.frame = CGRect(x: 0, y: 0, width: r.width, height: r.height * CGFloat(level))
    }

    /// Under the mouse the stick is thicker and shows its number.
    func heat(_ on: Bool) {
        if !on { pulling = false }
        guard on != hot else { return }
        hot = on
        rest = 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        shape()
        label.string = "\(Int((level * 100).rounded())) %"
        label.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    /// Whole percents.
    static func level(at y: CGFloat) -> Float { Float((max(0, min(1, (y - stick.minY) / stick.height)) * 100).rounded() / 100) }

    private func turn(to v: Float) {
        guard v != level else { return }
        set(slider, v)
        turned(slider, v)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { hovered(true) }
    override func mouseExited(with e: NSEvent) { hovered(false) }

    override func mouseDown(with e: NSEvent) {
        let y = convert(e.locationInWindow, from: nil).y
        guard y > Self.stick.minY - 6 else { return } // the picture is not part of the scale
        pulling = true
        turn(to: Self.level(at: y))
    }
    override func mouseDragged(with e: NSEvent) { if pulling { turn(to: Self.level(at: convert(e.locationInWindow, from: nil).y)) } }
    override func mouseUp(with e: NSEvent) {
        pulling = false
        if !bounds.contains(convert(e.locationInWindow, from: nil)) { hovered(false) }
    }

    /// One percent for a notch of the wheel, or for a few points on the trackpad. Up is always more.
    override func scrollWheel(with e: NSEvent) {
        guard e.momentumPhase.isEmpty else { return }
        scroll(e.scrollingDeltaY * (e.isDirectionInvertedFromDevice ? -1 : 1), precise: e.hasPreciseScrollingDeltas)
    }
    func scroll(_ d: Double, precise: Bool) {
        rest += precise ? d / 4 : d == 0 ? 0 : d > 0 ? max(1, d) : min(-1, d)
        let steps = rest.rounded(.towardZero)
        guard steps != 0 else { return }
        rest -= steps
        turn(to: max(0, min(1, ((level * 100).rounded() + Float(steps)) / 100)))
    }

    /// How far each of the three sound waves has come out, 0 to 1.
    static func loudness(_ v: Float) -> [CGFloat] { (0..<3).map { min(1, max(0, CGFloat(v) * 3 - CGFloat($0))) } }
    /// The sun: radius of the disc and length of the rays.
    static func shine(_ v: Float) -> (disc: CGFloat, ray: CGFloat) { (3 + 3.2 * CGFloat(v), 1.5 + 3.7 * CGFloat(v)) }

    func set(_ s: Slider, _ v: Float, smooth: Bool = false) {
        if s != slider {
            slider = s
            tint(Colors.shared.pair.dark)
        }
        level = v
        CATransaction.begin()
        CATransaction.setDisableActions(!smooth)
        CATransaction.setAnimationDuration(0.12)
        fill.frame = CGRect(x: 0, y: 0, width: track.bounds.width, height: track.bounds.height * CGFloat(v))
        if hot { label.string = "\(Int((v * 100).rounded())) %" }
        sun.isHidden = s == .volume
        speaker.isHidden = s != .volume
        if s == .volume {
            let out = Self.loudness(v), size = 0.86 + 0.14 * CGFloat(v)
            // The horn makes room for its waves, so the whole stays in the middle.
            let x = Self.sheet.midX - 1.7 * out.reduce(0, +)
            horn.position.x = x
            horn.setAffineTransform(CGAffineTransform(scaleX: size, y: size))
            for (n, w) in waves.enumerated() {
                w.position = CGPoint(x: x + 4.5, y: Self.sheet.midY)
                w.opacity = Float(out[n])
                let k = 0.7 + 0.3 * out[n]
                w.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            }
            slash.isHidden = v > 0
        } else {
            let (disc, ray) = Self.shine(v)
            core.bounds = CGRect(x: 0, y: 0, width: 2 * disc, height: 2 * disc)
            core.cornerRadius = disc
            for (n, r) in rays.enumerated() {
                r.bounds = CGRect(x: 0, y: 0, width: 2.4, height: ray)
                let turn = CGFloat(n) * .pi / 4 + CGFloat(v) * .pi / 4
                r.setAffineTransform(CGAffineTransform(rotationAngle: turn).translatedBy(x: 0, y: disc + 2.4))
            }
        }
        CATransaction.commit()
    }
}

/// Slides the bar in from the edge of the screen on the same side as the finger.
final class SideBar {
    /// Tests drive the view with synthetic events, never over the user's pointer.
    var presentsWindow = true
    /// The mouse is on the bar: a drag there is not the drag of a window.
    private(set) static var underMouse = false
    var turned: (Slider, Float) -> Void = { _, _ in }

    private(set) lazy var view: LevelView = {
        let v = LevelView()
        v.hovered = { [weak self] in self?.hover($0) }
        v.turned = { [weak self] in self?.turned($0, $1) }
        return v
    }()
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: LevelView.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = view
        return p
    }()
    private(set) var visible = false
    private var leaving: DispatchWorkItem?
    private var left = false

    static func place(left: Bool, in v: CGRect) -> CGRect {
        CGRect(x: left ? v.minX : v.maxX - LevelView.size.width, y: v.midY - 89, width: LevelView.size.width, height: LevelView.size.height)
    }

    private func hover(_ on: Bool) {
        guard on != Self.underMouse, visible || !on, on || !view.pulling else { return }
        Self.underMouse = on
        view.heat(on)
        if on { leaving?.cancel(); leaving = nil; watch() } else { leave(after: 0.7) }
    }

    /// The news that the mouse has gone can get lost, and the bar must not stay for ever.
    private func watch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, Self.underMouse else { return }
            if self.view.pulling || self.panel.frame.contains(NSEvent.mouseLocation) { self.watch() } else { self.hover(false) }
        }
    }

    /// smooth: a key moves the level by a whole step, so the bar glides there.
    /// hands: the mouse may take hold of the bar.
    func show(_ s: Slider, _ v: Float, left l: Bool, smooth: Bool = false, hands: Bool = false) {
        leaving?.cancel(); leaving = nil
        panel.ignoresMouseEvents = !hands
        if !hands { Self.underMouse = false; view.heat(false) }
        view.set(s, v, smooth: smooth && visible)
        guard !visible || l != left else { return }
        view.dress()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let to = Self.place(left: l, in: screen.frame)
        if !visible || l != left {
            panel.alphaValue = 0
            panel.setFrame(to.offsetBy(dx: hidden(l), dy: 0), display: false)
        }
        visible = true
        left = l
        guard presentsWindow else { panel.setFrame(to, display: false); return }
        panel.orderFrontRegardless()
        view.set(s, v)
        move(to, alpha: 1, seconds: 0.2)
    }

    func set(_ s: Slider, _ v: Float) { view.set(s, v) }

    /// Stays a moment after the finger has gone.
    func leave(after seconds: Double = 0.7) {
        guard visible, leaving == nil, !Self.underMouse else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.visible = false
            self.leaving = nil
            self.panel.ignoresMouseEvents = true
            guard self.presentsWindow else { return }
            self.move(self.panel.frame.offsetBy(dx: self.hidden(self.left), dy: 0), alpha: 0, seconds: 0.22) { [weak self] in
                if let self, !self.visible { self.panel.orderOut(nil) }
            }
        }
        leaving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func hidden(_ l: Bool) -> CGFloat { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : l ? -26 : 26 }

    private func move(_ r: CGRect, alpha: CGFloat, seconds: Double, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = seconds
            c.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : .easeIn)
            panel.animator().setFrame(r, display: true)
            panel.animator().alphaValue = alpha
        }, completionHandler: then)
    }
}
