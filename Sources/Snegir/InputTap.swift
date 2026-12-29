// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import os

/// What the input thread needs to know. Everything else stays on the main thread.
struct Gate {
    struct Rules: Equatable {
        var pad = false, windows = false, dragAnywhere = false, dragSnap = false
        var doubleCommand = false, copyScreenshots = false
        var trigger = Trigger.rightCommand
        init() {}
        init(_ s: Settings) {
            pad = s.pad; windows = s.windows; dragAnywhere = s.windows && s.dragAnywhere
            dragSnap = s.windows && s.dragSnap
            doubleCommand = s.clipboard && s.doubleCommand; trigger = s.trigger
            copyScreenshots = s.clipboard && s.copyScreenshots
        }
    }
    enum Touch { case none, middle, control }
    var rules = Rules() {
        didSet {
            // Once the trigger has changed we will never see the matching release.
            if !rules.pad || rules.trigger != oldValue.trigger {
                held = false; touch = .none; drawing = false; used = false
                controlLift = 0; swallowUp = false
            }
            if !rules.dragAnywhere { grabbing = false }
        }
    }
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
    var installed: Bool { keys != nil || hold != nil }
    var running: Bool {
        guard let keys, let hold else { return false }
        return CFMachPortIsValid(keys) && CFMachPortIsValid(hold)
    }
    // The hold tap is intentionally disabled until a modifier is down.
    var listening: Bool { running && keys.map { CGEvent.tapIsEnabled(tap: $0) } == true }

    // Used on the input thread only
    private var commandDown = 0.0, commandClean = false, lastTap = 0.0
    private var previousModifiers: CGEventFlags = []
    private var previousFlags: UInt64 = 0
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
        if installed { return running }
        guard Access.shared.accessibility else { return false }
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

    func configure(_ settings: Settings) {
        let rules = Gate.Rules(settings)
        let old = gate.withLock { g in
            let previous = g.rules
            g.rules = rules
            return previous
        }
        if old.pad && (!rules.pad || old.trigger != rules.trigger) { pad.cancel() }
        if old.windows && (!rules.windows || old.dragAnywhere && !rules.dragAnywhere || old.dragSnap && !rules.dragSnap) {
            dragPoint.withLock { $0 = nil }
            drag.cancel()
        }
        if gate.withLock({ $0.armed && !$0.busy }) { disarm() }
    }

    func stop() {
        gate.withLock { $0.rules = Gate.Rules(); $0.armed = false }
        pad.cancel()
        dragPoint.withLock { $0 = nil }
        drag.cancel()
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
                if g.busy || !g.armed || Self.needsKeys(g.rules, flags) { return false }
                g.armed = false
                return true
            }
            if off, let hold = self?.hold { CGEvent.tapEnable(tap: hold, enable: false) }
        }
    }

    private static let plain: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    private static func isGrab(_ f: CGEventFlags) -> Bool { f.intersection(plain) == [.maskAlternate, .maskControl] }
    private static func needsKeys(_ rules: Gate.Rules, _ f: CGEventFlags) -> Bool {
        (rules.dragAnywhere && isGrab(f)) || (rules.copyScreenshots && f.intersection(plain) == [.maskCommand, .maskShift])
    }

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
            previousFlags = e.flags.rawValue
            if g.rules.doubleCommand { watchCommand(e) }
            if Self.needsKeys(g.rules, e.flags) { arm() } else if g.armed, !g.held { disarm() }
        case .leftMouseDown:
            guard g.rules.dragSnap, !g.held else { return }
            let p = e.location
            onMain { [drag] in if gate.withLock({ $0.rules.dragSnap }) { drag.down(p, right: false, grab: false) } }
        case .leftMouseDragged: if g.rules.dragSnap, !g.held { move(e.location) }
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
            if g.rules.copyScreenshots, ScreenshotCopy.matches(e) {
                let time = Date()
                onMain { Run.screenshot(time) }
            }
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
        // Releasing Shift or Option after a shortcut is not a fresh trigger press.
        if down, previousFlags & t.bit == 0, others.isEmpty, !g.held {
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
            onMain { [drag] in if gate.withLock({ $0.rules.dragAnywhere }) { drag.down(p, right: type == .rightMouseDown, grab: true) } }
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
        defer { previousModifiers = mods }
        if mods == .maskCommand, previousModifiers.isEmpty {
            commandDown = now
            commandClean = true
            // A gesture can leave this set until the next press of the trigger.
            // A fresh tap on the other command key starts its own gesture.
            gate.withLock { $0.used = false }
        } else if mods.isEmpty, commandClean, now - commandDown < 0.25, !gate.withLock({ $0.used }), quiet() > now - commandDown {
            commandClean = false
            if now - lastTap < 0.40, quiet() > now - lastTap {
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
