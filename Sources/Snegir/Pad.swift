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

    static func freeze(_ on: Bool) { queue.async { CGAssociateMouseAndMouseCursorPosition(on ? 0 : 1) } }

    static func putBack(_ p: CGPoint) {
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

/// What the input thread needs to know. Everything else stays on the main thread.
struct Gate {
    struct Rules {
        var pad = false, windows = false, dragAnywhere = false, doubleCommand = false
        var trigger = Trigger.rightCommand
        init() {}
        init(_ s: Settings) {
            pad = s.pad; windows = s.windows; dragAnywhere = s.windows && s.dragAnywhere
            doubleCommand = s.clipboard && s.doubleCommand; trigger = s.trigger
        }
    }
    enum Touch { case none, middle, control }
    var rules = Rules()
    var held = false
    var probing = false         // Settings shows what the trackpad does
    var pointer = CGPoint.zero
    var touch = Touch.none
    var drawing = false         // the finger in the middle has moved
    var controlLift = 0.0       // when a finger last left an edge or a button
    var used = false
    var swallowUp = false       // a press was hidden, hide its release too
    var grabbing = false        // a window is being dragged with ⌃⌥
    var armed = false           // the active tap is on
    var busy: Bool { held || swallowUp || grabbing }
}

let gate = OSAllocatedUnfairLock(initialState: Gate())

/// Watches the keyboard's modifier keys and window drags without standing in their way, and holds
/// events back only while the trackpad is a control pad or ⌃⌥ is down. An active tap delays every
/// event it sees, on a busy Mac by seconds, so the rest of the time there is none.
final class InputTap {
    private var keys: CFMachPort?       // modifier keys
    private var mouse: CFMachPort?      // window drags, listen only
    private var hold: CFMachPort?       // the active one, off by default
    private var media: CFMachPort?      // the volume and brightness keys, and nothing else
    private var loop: CFRunLoop?
    let pad: PadEngine
    private(set) lazy var levelKeys = LevelKeys(side: pad.side)
    let drag = WindowDrag()
    var running: Bool { keys != nil }

    // Used on the input thread only
    private var commandDown = 0.0, commandClean = false, lastTap = 0.0
    private let dragPoint = OSAllocatedUnfairLock<CGPoint?>(initialState: nil)

    /// Seconds since the last key, click or scroll.
    var quiet: () -> Double = {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }

    init(pad: PadEngine) {
        self.pad = pad
        pad.ended = { [weak self] in self?.disarm() }
    }

    private static let looking: CGEventTapCallBack = { _, type, event, me in
        let me = Unmanaged<InputTap>.fromOpaque(me!).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout { Journal.note("input", "macOS switched the listener off for being slow, on again") }
            for t in [me.keys, me.mouse].compactMap({ $0 }) where !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
        } else if event.getIntegerValueField(.eventSourceUserData) != ownEventTag {
            Health.saw(event)
            me.watch(type, event)
        }
        return Unmanaged.passUnretained(event)
    }

    private static let holding: CGEventTapCallBack = { _, type, event, me in
        let me = Unmanaged<InputTap>.fromOpaque(me!).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByTimeout { me.letGo(cancel: true); Journal.note("input", "macOS switched the trackpad key off for being slow") }
            if let t = me.hold, gate.withLock({ $0.armed }), !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        Health.saw(event)
        if event.getIntegerValueField(.eventSourceUserData) != ownEventTag, me.handle(type, event) { return nil }
        return Unmanaged.passUnretained(event)
    }

    private static let levels: CGEventTapCallBack = { _, type, event, me in
        let me = Unmanaged<InputTap>.fromOpaque(me!).takeUnretainedValue()
        if type == .tapDisabledByTimeout {
            if let t = me.media { CGEvent.tapEnable(tap: t, enable: true) }
            Journal.note("input", "macOS switched the volume keys off for being slow, on again")
        } else if event.getIntegerValueField(.eventSourceUserData) != ownEventTag, me.levelKeys.take(event) {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }

    func takeLevelKeys(_ on: Bool) {
        if let media, CGEvent.tapIsEnabled(tap: media) != on { CGEvent.tapEnable(tap: media, enable: on) }
    }

    private func make(_ types: [CGEventType], _ options: CGEventTapOptions, _ callback: @escaping CGEventTapCallBack) -> CFMachPort? {
        CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: options,
                          eventsOfInterest: types.reduce(0) { $0 | (1 << $1.rawValue) },
                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
    }

    func start() -> Bool {
        if keys != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        mouse = make([.leftMouseDown, .leftMouseDragged, .leftMouseUp], .listenOnly, Self.looking)
        keys = make([.flagsChanged], CGPreflightListenEventAccess() ? .listenOnly : .defaultTap, Self.looking)
        // Made last, so it sees events first.
        hold = make([.keyDown, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                     .rightMouseDown, .rightMouseUp, .rightMouseDragged, .scrollWheel], .defaultTap, Self.holding)
        _ = levelKeys // made here, on the main thread
        media = CGEventType(rawValue: 14).flatMap { make([$0], .defaultTap, Self.levels) }
        guard let keys, let hold else { stop(); return false }
        CGEvent.tapEnable(tap: hold, enable: false)
        let sources = [keys, mouse, hold, media].compactMap { $0 }.compactMap { CFMachPortCreateRunLoopSource(nil, $0, 0) }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            self?.loop = CFRunLoopGetCurrent()
            sources.forEach { CFRunLoopAddSource(CFRunLoopGetCurrent(), $0, .commonModes) }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Snegir input"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return true
    }

    func stop() {
        gate.withLock { $0.held = false; $0.swallowUp = false; $0.grabbing = false; $0.armed = false }
        pad.cancel()
        for t in [keys, mouse, hold, media].compactMap({ $0 }) { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let loop { CFRunLoopStop(loop) }
        keys = nil; mouse = nil; hold = nil; media = nil; loop = nil
    }

    private func onMain(_ f: @escaping () -> Void) { DispatchQueue.main.async(execute: f) }

    private func arm() {
        guard !gate.withLock({ g -> Bool in defer { g.armed = true }; return g.armed }) else { return }
        if let hold { CGEvent.tapEnable(tap: hold, enable: true) }
    }

    /// Waits a moment: tap to click arrives after the finger, and the key, have gone.
    private func disarm() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            let flags = CGEventSource.flagsState(.hidSystemState)
            let off = gate.withLock { g -> Bool in
                if g.busy || !g.armed || (g.rules.dragAnywhere && Self.isGrab(flags)) { return false }
                g.armed = false
                return true
            }
            if off, let hold = self?.hold { CGEvent.tapEnable(tap: hold, enable: false) }
        }
    }

    private static let plain: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    private static func isGrab(_ f: CGEventFlags) -> Bool { f.intersection(plain) == [.maskAlternate, .maskControl] }

    private func letGo(cancel: Bool) {
        let was = gate.withLock { g -> Bool in defer { g.held = false }; return g.held }
        guard was else { return }
        Cursor.freeze(false)
        disarm()
        onMain { [pad] in cancel ? pad.cancel() : pad.release() }
    }

    /// Events that are only looked at.
    func watch(_ type: CGEventType, _ e: CGEvent) {
        let g = gate.withLock { $0 }
        switch type {
        case .flagsChanged:
            if g.rules.pad { watchTrigger(e, g) }
            if g.rules.doubleCommand { watchCommand(e) }
            if g.rules.dragAnywhere { if Self.isGrab(e.flags) { arm() } else if g.armed, !g.held { disarm() } }
        case .leftMouseDown:
            guard g.rules.windows, !g.held else { return }
            let p = e.location
            onMain { [drag] in drag.down(p, right: false, grab: false) }
        case .leftMouseDragged: if g.rules.windows, !g.held { move(e.location) }
        case .leftMouseUp: if g.rules.windows { onMain { [drag] in drag.up() } }
        default: break
        }
    }

    /// Only the newest point matters when the main thread is behind.
    private func move(_ p: CGPoint) {
        guard !dragPoint.withLock({ q -> Bool in defer { q = p }; return q != nil }) else { return }
        onMain { [drag, dragPoint] in if let q = dragPoint.withLock({ q -> CGPoint? in defer { q = nil }; return q }) { drag.dragged(to: q) } }
    }

    /// Events of the active tap. Returns true when other programs should not see the event.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        let g = gate.withLock { $0 }
        switch type {
        case .keyDown:
            letGo(cancel: true)
            return false
        case .scrollWheel:
            if g.held { e.flags.remove(g.rules.trigger.mask) }
            return false
        case .mouseMoved:
            guard g.held else { return false }
            keep(e, g)
            return true
        default: return button(type, e, g)
        }
    }

    private func keep(_ e: CGEvent, _ g: Gate) {
        let p = e.location
        if abs(p.x - g.pointer.x) > 0.5 || abs(p.y - g.pointer.y) > 0.5 { Cursor.putBack(g.pointer) }
    }

    private func watchTrigger(_ e: CGEvent, _ g: Gate) {
        let t = g.rules.trigger
        let down = e.flags.rawValue & t.bit != 0
        let others = e.flags.intersection(Self.plain).subtracting(t.mask)
        let otherSide = !down && e.flags.contains(t.mask)
        if g.probing { onMain { Probe.shared.key(down: down, otherSide: otherSide) } }
        if down, others.isEmpty, !g.held {
            let p = e.location
            gate.withLock { $0.held = true; $0.pointer = p; $0.used = false; $0.touch = .none; $0.controlLift = 0 }
            arm()
            onMain { [pad] in if gate.withLock({ $0.held }) { pad.press(at: p) } }
        } else if !down {
            letGo(cancel: false)
        } else if !others.isEmpty {
            letGo(cancel: true)
        }
    }

    private func button(_ type: CGEventType, _ e: CGEvent, _ g: Gate) -> Bool {
        let p = e.location
        if type == .leftMouseUp, g.swallowUp { gate.withLock { $0.swallowUp = false }; disarm(); return true }
        // Tap to click arrives a moment after the finger lifts, sometimes after the key does.
        let onControl = g.touch == .control || ProcessInfo.processInfo.systemUptime - g.controlLift < 0.35
        if type == .leftMouseDown, onControl || (g.held && g.drawing) { gate.withLock { $0.swallowUp = true }; return true }
        if g.held {
            e.flags.remove(g.rules.trigger.mask)
            if type == .leftMouseDragged { keep(e, g); return true }
            return false
        }
        switch type {
        case .leftMouseDown, .rightMouseDown:
            guard g.rules.dragAnywhere, Self.isGrab(e.flags) else { return false }
            gate.withLock { $0.grabbing = true }
            onMain { [drag] in drag.down(p, right: type == .rightMouseDown, grab: true) }
            return true
        case .leftMouseDragged, .rightMouseDragged:
            if g.grabbing { move(p) }
            return g.grabbing
        case .leftMouseUp, .rightMouseUp:
            guard g.grabbing else { return false }
            gate.withLock { $0.grabbing = false }
            onMain { [drag] in drag.up() }
            disarm()
            return true
        default: return false
        }
    }

    /// Two quick taps of ⌘ with nothing in between.
    private func watchCommand(_ e: CGEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        let mods = e.flags.intersection(Self.plain)
        if mods == .maskCommand {
            commandDown = now
            commandClean = true
        } else if mods.isEmpty, commandClean, now - commandDown < 0.25, !gate.withLock({ $0.used }), quiet() > now - commandDown {
            commandClean = false
            if now - lastTap < 0.40 {
                lastTap = 0
                onMain { Run.openClipboard() }
            } else {
                lastTap = now
            }
        } else {
            commandClean = false
            lastTap = 0
        }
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

// MARK: - Picture of the trackpad

struct PadView: View {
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
                            .foregroundStyle(on ? Look.ink : Look.snow)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: h * 0.05, style: .continuous).fill(on ? Look.pearl : Look.slate))
                            .padding(h * 0.018)
                    }
                }
                .frame(width: w * (to - from), height: h * PadShape.top)
                .offset(x: w * from, y: h * 0.012)

                if l.bottom != .none {
                    Image(systemName: l.bottom.icon)
                        .font(.system(size: h * 0.06, weight: .semibold))
                        .foregroundStyle(state.zone == .bottom ? Look.ink : Look.fog)
                        .frame(width: w * (to - from) - h * 0.04, height: h * PadShape.bottom - h * 0.04)
                        .background(Capsule().fill(state.zone == .bottom ? Look.pearl : Look.slate))
                        .offset(x: w * from + h * 0.02, y: h * (1 - PadShape.bottom) + h * 0.01)
                }

                if layers { PadTrail(trace: state.trace) } else { Color.clear }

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
            let level = s.hasLevel ? CGFloat(state.levels[s] ?? 0) : 0
            ZStack(alignment: .bottom) {
                Rectangle().fill(on && !s.hasLevel ? Look.pearl : Look.slate)
                Rectangle().fill(on ? Look.pearl : Look.pearl.opacity(0.38)).frame(height: g.size.height * level)
                Image(systemName: s.icon)
                    .font(.system(size: g.size.width * 0.36, weight: .semibold))
                    .foregroundStyle(on && (level > 0.12 || !s.hasLevel) ? Look.ink : Look.snow)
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
    func makeNSView(context: Context) -> TrailView { TrailView(trace) }
    func updateNSView(_ v: TrailView, context: Context) {}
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
        line.strokeColor = NSColor(Look.pearl).cgColor
        line.lineCap = .round
        line.lineJoin = .round
        dot.backgroundColor = .white
        layer?.addSublayer(line)
        layer?.addSublayer(dot)
        watch = t.moved.sink { [weak self] in self?.draw() }
    }
    required init?(coder: NSCoder) { fatalError() }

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
