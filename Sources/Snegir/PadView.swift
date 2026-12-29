// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import SwiftUI

// MARK: - Picture of the trackpad

struct PadView: View {
    @ThemePalette private var palette
    @ObservedObject var state: PadState
    /// Glass needs something behind it, so the copy in Settings is solid.
    var glass = true
    /// Still pictures can't hold plain layers.
    var layers = true

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let l = state.layout
            let (from, to) = PadShape.inner(l)
            let outline = RoundedRectangle(cornerRadius: h * 0.085, style: .continuous)
            ZStack(alignment: .topLeading) {
                if l.left != .none { slider(l.left, on: state.zone == .left).frame(width: w * PadShape.edge, height: h) }
                if l.right != .none {
                    slider(l.right, on: state.zone == .right).frame(width: w * PadShape.edge, height: h).offset(x: w * (1 - PadShape.edge))
                }
                HStack(spacing: 0) {
                    ForEach(Array(l.buttons.enumerated()), id: \.offset) { i, act in
                        let on = state.zone == .button(i)
                        Image(systemName: act.icon)
                            .font(.system(size: h * 0.075, weight: .semibold))
                            .foregroundStyle(on ? palette[.trackpad].text : Look.snow)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: h * 0.05, style: .continuous).fill(on ? palette[.trackpad].fill : Look.slate))
                            .padding(h * 0.018)
                    }
                }
                .frame(width: w * (to - from), height: h * PadShape.top)
                .offset(x: w * from, y: h * 0.012)

                if l.bottom != .none {
                    Image(systemName: l.bottom.icon)
                        .font(.system(size: h * 0.06, weight: .semibold))
                        .foregroundStyle(state.zone == .bottom ? palette[.trackpad].text : Look.fog)
                        .frame(width: w * (to - from) - h * 0.04, height: h * PadShape.bottom - h * 0.04)
                        .background(Capsule().fill(state.zone == .bottom ? palette[.trackpad].fill : Look.slate))
                        .offset(x: w * from + h * 0.02, y: h * (1 - PadShape.bottom) + h * 0.01)
                }

                if layers { PadTrail(trace: state.trace, color: palette[.trackpad].visible) } else { Color.clear }

                if let m = state.message {
                    VStack(spacing: h * 0.03) {
                        Image(systemName: m.icon).font(.system(size: h * 0.13, weight: .semibold))
                        Text(m.text).font(.system(size: h * 0.062, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(Look.snow)
                    .frame(width: w * 0.76)
                    .position(x: w / 2, y: h * 0.6)
                } else if state.trail.count < 2 {
                    Text(tr("Нарисуй фигуру"))
                        .font(.system(size: h * 0.055))
                        .foregroundStyle(Look.fog)
                        .position(x: w / 2, y: h * 0.6)
                }
            }
            .clipShape(outline)
            .modifier(GlassBack(shape: outline, allowed: glass))
        }
        .environment(\.colorScheme, .dark)
    }

    private func slider(_ s: Slider, on: Bool) -> some View {
        GeometryReader { g in
            let tone = palette[s == .volume ? .volume : s == .brightness ? .brightness : .trackpad]
            let level = s.hasLevel ? CGFloat(state.levels[s] ?? 0) : 0
            ZStack(alignment: .bottom) {
                Rectangle().fill(on && !s.hasLevel ? tone.mark : Look.slate)
                Rectangle().fill(on ? tone.mark : tone.mark.opacity(0.44)).frame(height: g.size.height * level)
                Image(systemName: s.icon)
                    .font(.system(size: g.size.width * 0.36, weight: .semibold))
                    .foregroundStyle(on && (level > 0.12 || !s.hasLevel) ? tone.markText : Look.snow)
                    .padding(.bottom, g.size.width * 0.35)
            }
            .clipShape(RoundedRectangle(cornerRadius: g.size.width * 0.3, style: .continuous))
            .padding(g.size.width * 0.12)
        }
    }
}

/// The finger and its line. They change with every movement, so they are two plain layers that SwiftUI never touches.
private struct PadTrail: NSViewRepresentable {
    let trace: PadState.Trace
    let color: TintRGB
    func makeNSView(context: Context) -> TrailView { TrailView(trace) }
    func updateNSView(_ v: TrailView, context: Context) { v.tint(color) }
}

private final class TrailView: NSView {
    private let trace: PadState.Trace
    private let line = CAShapeLayer(), dot = CALayer()
    private var watch: AnyCancellable?

    init(_ t: PadState.Trace) {
        trace = t
        super.init(frame: .zero)
        wantsLayer = true
        line.fillColor = nil
        line.lineCap = .round
        line.lineJoin = .round
        dot.backgroundColor = .white
        layer?.addSublayer(line)
        layer?.addSublayer(dot)
        watch = t.moved.sink { [weak self] in self?.draw() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var last: TintRGB?
    func tint(_ color: TintRGB) {
        guard last != color else { return }
        last = color
        line.strokeColor = NSColor(color.color).cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); draw() }

    private func draw() {
        let size = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.frame = bounds
        line.lineWidth = size.height * 0.024
        if trace.trail.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: trace.trail.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            line.path = path
        } else { line.path = nil }
        dot.isHidden = trace.finger == nil
        if let f = trace.finger {
            let r = size.height * 0.04
            dot.cornerRadius = r
            dot.frame = CGRect(x: f.x * size.width - r, y: f.y * size.height - r, width: 2 * r, height: 2 * r)
        }
        CATransaction.commit()
    }
}

final class PadHUD {
    private let panel: NSPanel
    private var hiding: DispatchWorkItem?

    init(state: PadState) {
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 250), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // it would be worked out again for every frame
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: PadView(state: state).frame(width: 400, height: 250))
    }

    func show() {
        hiding?.cancel()
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let v = screen?.visibleFrame { panel.setFrameOrigin(CGPoint(x: v.midX - 200, y: v.minY + 56)) }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide(after delay: Double) {
        hiding?.cancel()
        let work = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}
