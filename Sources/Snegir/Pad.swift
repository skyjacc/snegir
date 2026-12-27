// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import CSystem
import SwiftUI
import os

struct Finger { var id: Int32; var p: CGPoint }

enum Zone: Equatable {
    case left, right, bottom, button(Int), middle
}

enum PadShape {
    static let edge = 0.10
    static let top = 0.24
    static let bottom = 0.14
    /// Width to height of a MacBook trackpad.
    static let aspect = 1.6

    /// `p` is 0...1 with the origin at the bottom left.
    static func zone(at p: CGPoint, layout: Layout) -> Zone {
        if layout.left != .none, p.x < edge { return .left }
        if layout.right != .none, p.x > 1 - edge { return .right }
        if !layout.buttons.isEmpty, p.y > 1 - top {
            let (from, to) = inner(layout)
            let i = Int((p.x - from) / (to - from) * Double(layout.buttons.count))
            return .button(max(0, min(layout.buttons.count - 1, i)))
        }
        if layout.bottom != .none, p.y < bottom { return .bottom }
        return .middle
    }

    static func inner(_ layout: Layout) -> (Double, Double) {
        (layout.left != .none ? edge : 0, layout.right != .none ? 1 - edge : 1)
    }
}

/// What the picture shows. Nothing is redrawn until `commit()`.
final class PadState: ObservableObject {
    /// The part that moves with the finger. It has its own small view, so the rest stays still.
    final class Trace { var finger: CGPoint?; var trail: [CGPoint] = []; let moved = PassthroughSubject<Void, Never>() }
    private struct Face: Equatable { var layout = Layout.standard; var zone: Zone?; var icon: String?; var text: String?; var levels: [Slider: Float] = [:]; var drawing = false }

    var layout: Layout = .standard
    var finger: CGPoint?
    var zone: Zone?
    var trail: [CGPoint] = []
    var message: (icon: String, text: String)?
    var levels: [Slider: Float] = [:]
    let trace = Trace()
    private var shown = Face()

    func commit() {
        let face = Face(layout: layout, zone: zone, icon: message?.icon, text: message?.text, levels: levels, drawing: trail.count > 1)
        if face != shown { objectWillChange.send(); shown = face }
        if trace.finger != finger || trace.trail.count != trail.count {
            trace.finger = finger; trace.trail = trail
            trace.moved.send()
        }
    }
}

/// Sound and brightness are set away from the main thread, newest value only: the system can take its time.
enum Levels {
    private static let queue = DispatchQueue(label: "app.snegir.levels", qos: .userInteractive)
    private static let waiting = OSAllocatedUnfairLock(initialState: [Slider: Float]())

    /// Tests put themselves here, so that they leave the real volume alone.
    static var intercept: ((Slider, Float) -> Void)?

    static func set(_ s: Slider, _ v: Float) {
        if let intercept { intercept(s, v); return }
        let idle = waiting.withLock { w -> Bool in defer { w[s] = v }; return w.isEmpty }
        guard idle else { return }
        queue.async {
            let newest = waiting.withLock { w -> [Slider: Float] in defer { w = [:] }; return w }
            Journal.time("level.set") {
                for (s, v) in newest { if s == .volume { Audio.volume = v } else { Screen.brightness = v } }
            }
        }
    }

    /// Sound off or on again. Answers with the level to show.
    static func mute(_ done: @escaping (Float) -> Void) {
        queue.async {
            Audio.muted.toggle()
            let v = Audio.muted ? 0 : Audio.volume ?? 0
            DispatchQueue.main.async { done(v) }
        }
    }

    static func read(_ done: @escaping ([Slider: Float]) -> Void) {
        queue.async {
            let l: [Slider: Float] = Journal.time("level.read") { [.volume: Audio.volume ?? 0, .brightness: Screen.brightness ?? 0] }
            DispatchQueue.main.async { done(l) }
        }
    }
}

/// The pointer is frozen and put back on a thread of its own: each call waits for the window server.
enum Cursor {
    private static let queue = DispatchQueue(label: "app.snegir.cursor", qos: .userInteractive)
    private static let waiting = OSAllocatedUnfairLock(initialState: false)

    static func freeze(_ on: Bool) {
        guard TemporaryProfile.current == nil else { return }
        queue.async { CGAssociateMouseAndMouseCursorPosition(on ? 0 : 1) }
    }

    static func putBack(_ p: CGPoint) {
        guard TemporaryProfile.current == nil else { return }
        guard !waiting.withLock({ w -> Bool in defer { w = true }; return w }) else { return }
        queue.async {
            waiting.withLock { $0 = false }
            if gate.withLock({ $0.held }) { CGWarpMouseCursorPosition(p) }
        }
    }
}

/// Turns the trackpad into a control pad while the trigger key is held.
final class PadEngine {
    static weak var shared: PadEngine?
    let state = PadState()
    private(set) var held = false

    // The stroke in progress
    private var zone: Zone?
    private var points: [CGPoint] = []
    private var spoiled = false
    private var carry = 0.0
    private var last = CGPoint.zero
    private lazy var hud = PadHUD(state: state)
    let side = SideBar()
    private var pictureWanted = true
    /// Counts the holds; levels read for an earlier one are out of date.
    private var hold = 0
    private(set) var levelsKnown = false
    private var hudWork: DispatchWorkItem?
    private var watchdog: Timer?
    /// Whether the trigger key is really down.
    var keyIsDown: () -> Bool = {
        let mask = Store.shared.s.trigger.mask
        return CGEventSource.flagsState(.hidSystemState).contains(mask) || CGEventSource.flagsState(.combinedSessionState).contains(mask)
    }
    /// Called after every release, so that the input thread can step aside.
    var ended: () -> Void = {}
    private static let inbox = OSAllocatedUnfairLock(initialState: [[Finger]]())

    init() { PadEngine.shared = self }

    func startTouches() -> Int {
        Int(SNTouchStart { touches, count in
            // Most touches are ordinary scrolling and pointing: leave at once.
            guard gate.withLock({ $0.held || $0.probing }) else { return }
            var list: [Finger] = []
            if let touches {
                for i in 0..<Int(count) where (3...4).contains(touches[i].state) {
                    let q = touches[i].normalized.position
                    list.append(Finger(id: touches[i].identifier, p: CGPoint(x: Double(q.x), y: Double(q.y))))
                }
            }
            let now = list
            let first = PadEngine.inbox.withLock { b -> Bool in b.append(now); return b.count == 1 }
            guard first else { return } // the main thread will take the whole batch
            DispatchQueue.main.async {
                let all = PadEngine.inbox.withLock { b -> [[Finger]] in defer { b = [] }; return b }
                PadEngine.shared?.receive(all)
            }
        })
    }

    func stopTouches() { SNTouchStop() }

    // MARK: Trigger key

    func press(at p: CGPoint) {
        guard !held else { return }
        held = true
        zone = nil; points = []; spoiled = false
        hold += 1; levelsKnown = false; pictureWanted = true
        freeze(true)
        state.layout = Store.shared.layout(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        state.trail = []; state.message = nil; state.zone = nil; state.finger = nil
        readLevels()
        state.commit()
        guard Store.shared.s.showPad else { return }
        // A quick tap of the key should not flash the picture.
        let work = DispatchWorkItem { [weak self] in if let self, self.held, self.pictureWanted { self.hud.show() } }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    func release() {
        guard held else { return }
        if zone != nil { finish() }
        zone = nil
        held = false
        freeze(false)
        publish()
        hudWork?.cancel()
        hud.hide(after: state.message == nil ? 0 : 0.45)
        side.leave()
        state.commit()
        ended()
    }

    /// The trigger turned out to be part of an ordinary shortcut.
    func cancel() {
        guard held else { return }
        spoiled = true
        zone = nil
        held = false
        freeze(false)
        publish()
        hudWork?.cancel()
        hud.hide(after: 0)
        side.leave()
        state.commit()
        ended()
    }

    /// The pointer must never stay frozen: password fields and system screens can hide the key's release from us.
    private func freeze(_ on: Bool) {
        Cursor.freeze(on)
        watchdog?.invalidate()
        watchdog = nil
        guard on else { return }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, !self.keyIsDown() else { return }
            gate.withLock { $0.held = false }
            self.release()
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private func readLevels() {
        let now = hold
        Levels.read { [weak self] l in
            guard let self, self.hold == now else { return }
            // Never fight a finger that is already moving a level.
            if self.levelsKnown, let z = self.zone, z != .middle { return }
            self.state.levels = l
            self.levelsKnown = true
            if let (s, left) = self.edge(self.zone), let v = l[s] { self.side.show(s, v, left: left) }
            self.state.commit()
        }
    }

    // MARK: Touches

    func touches(_ list: [Finger]) { receive([list]) }

    func receive(_ batch: [[Finger]]) {
        Probe.shared.touch(batch.last?.first?.p)
        guard held else { return }
        for list in batch { step(list) }
        if edge(zone) == nil { side.leave() }
        publish()
        state.commit()
    }

    private func step(_ list: [Finger]) {
        if list.count >= 2 { // scrolling, pinching and swipes stay with macOS
            spoiled = true
            zone = nil
            state.trail = []; state.finger = nil; state.zone = nil
            return
        }
        guard let f = list.first else {
            if zone != nil, !spoiled { finish() }
            zone = nil; points = []; spoiled = false
            state.finger = nil; state.zone = nil
            return
        }
        guard !spoiled else { return }
        gate.withLock { $0.used = true }
        if zone == nil { begin(f.p) } else { move(f.p) }
        state.finger = f.p
    }

    /// Tells the input thread where the finger is.
    private func publish() {
        let touch: Gate.Touch = zone == nil ? .none : zone == .middle ? .middle : .control
        let drawing = zone == .middle && points.first.map { a in points.last.map { hypot($0.x - a.x, $0.y - a.y) > 0.04 } ?? false } ?? false
        gate.withLock { $0.touch = touch; $0.drawing = drawing }
    }

    private func begin(_ p: CGPoint) {
        let z = PadShape.zone(at: p, layout: state.layout)
        zone = z
        points = [p]; last = p; carry = 0
        state.zone = z
        state.message = nil
        state.trail = z == .middle ? [p] : []
        if let (s, left) = edge(z) {
            // The bar at the side of the screen takes the place of the picture.
            pictureWanted = false
            hud.hide(after: 0)
            if levelsKnown, let v = state.levels[s] { side.show(s, v, left: left) }
        } else if !pictureWanted {
            pictureWanted = true
            if Store.shared.s.showPad { hud.show() }
        }
    }

    /// A side edge that changes a level, and whether it is the left one.
    private func edge(_ z: Zone?) -> (Slider, Bool)? {
        switch z {
        case .left where state.layout.left.hasLevel: (state.layout.left, true)
        case .right where state.layout.right.hasLevel: (state.layout.right, false)
        default: nil
        }
    }

    private func move(_ p: CGPoint) {
        points.append(p)
        switch zone {
        case .left: slide(state.layout.left, p.y - last.y)
        case .right: slide(state.layout.right, p.y - last.y)
        case .bottom: slide(state.layout.bottom, (p.x - last.x) * 0.7)
        case .middle: state.trail = points
        default: break
        }
        last = p
    }

    private func slide(_ s: Slider, _ d: Double) {
        if s.hasLevel {
            guard levelsKnown, let old = state.levels[s] else { return }
            let v = max(0, min(1, old + Float(d * 1.25)))
            state.levels[s] = v
            guard v != old else { return }
            if let k = Haptic.mark(from: old, to: v) { Haptic.tick(k) }
            Levels.set(s, v)
            if edge(zone) != nil { side.set(s, v) } else if !Store.shared.s.showPad { NotchState.shared.flash(icon: s.icon, level: Double(v)) }
        } else {
            carry += d
            let step = s == .scroll ? 0.02 : 0.11
            while abs(carry) >= step {
                Run.step(s, up: carry > 0)
                if s != .scroll { Haptic.tick(.step) }
                carry -= carry > 0 ? step : -step
            }
        }
    }

    private func finish() {
        defer {
            if zone != .middle { gate.withLock { $0.controlLift = ProcessInfo.processInfo.systemUptime } }
            zone = nil; points = []
        }
        guard let first = points.first, let end = points.last else { return }
        switch zone {
        case .button(let i):
            guard hypot(end.x - first.x, end.y - first.y) < 0.10, state.layout.buttons.indices.contains(i) else { return }
            fire(state.layout.buttons[i])
        case .middle:
            let stroke = points.map { CGPoint(x: $0.x * PadShape.aspect, y: $0.y) }
            guard Recognizer.length(stroke) > 0.22 else { state.trail = []; return }
            let wanted = state.layout.shapes
            let known = Store.shared.allShapes.filter { wanted[$0.id] != nil && wanted[$0.id] != Act.none }
            if let hit = Recognizer.match(stroke, in: known), let act = wanted[hit.shape.id] {
                fire(act)
            } else {
                state.message = ("questionmark", tr("Такой фигуры нет"))
            }
        default: break
        }
    }

    private func fire(_ act: Act) {
        guard act != .none else { return }
        state.message = (act.icon, act.title)
        Haptic.tick(.end)
        Journal.time("pad.action") { Run.act(act) }
        readLevels()
    }
}

/// Shows in Settings what the trackpad and the key are doing right now.
final class Probe: ObservableObject {
    static let shared = Probe()
    @Published private(set) var down = false
    @Published private(set) var otherSide = false
    @Published private(set) var touching = false
    /// Every movement. Not published: only the small picture listens to it.
    let finger = PassthroughSubject<CGPoint?, Never>()
    var watching = false { didSet { let w = watching; gate.withLock { $0.probing = w } } }

    func key(down d: Bool, otherSide o: Bool) {
        if down != d { down = d }
        if otherSide != o { otherSide = o }
    }
    func touch(_ p: CGPoint?) {
        guard watching else { return }
        if touching != (p != nil) { touching = p != nil }
        finger.send(p)
    }
}
