// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import CoreAudio
import os

/// The volume and brightness keys of the keyboard. We change the level ourselves and show our own bar,
/// so macOS never sees the key and has nothing to show.
final class LevelKeys {
    enum Key: Equatable { case turn(Slider, up: Bool, fine: Bool), mute }

    /// What can be changed right now. The input thread asks this, so it must not wait for the sound system.
    static let able = OSAllocatedUnfairLock(initialState: Set<Slider>())
    private static let queue = DispatchQueue(label: "app.snegir.able")

    private let side: SideBar
    var read = Levels.read
    private var known: [Slider: Float] = [:]
    private var last = 0.0
    private var waiting: [Slider: [Key]] = [:]

    init(side: SideBar, observeDevices: Bool = true) {
        self.side = side
        side.turned = { [weak self] s, v in
            self?.known[s] = v
            self?.last = ProcessInfo.processInfo.systemUptime
            Levels.set(s, v)
        }
        guard observeDevices else { return }
        Self.check()
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, Self.queue) { _, _ in Self.check() }
    }

    static func check() {
        queue.async {
            var can = Set<Slider>()
            if Audio.adjustable { can.insert(.volume) }
            if Screen.brightness != nil { can.insert(.brightness) }
            able.withLock { [can] in $0 = can }
        }
    }

    /// Reads a key out of the event. nil: not ours, leave it to macOS.
    static func key(_ e: CGEvent) -> (key: Key, down: Bool)? {
        // Fields 99 and 149 hold the subtype and the data of a system event.
        guard e.type.rawValue == 14, e.getIntegerValueField(CGEventField(rawValue: 99)!) == 8 else { return nil }
        let data = e.getIntegerValueField(CGEventField(rawValue: 149)!)
        let mods = e.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        // ⌥ alone opens System Settings, ⌘ and ⌃ have meanings of their own; ⌥⇧ makes small steps.
        guard mods.isEmpty || mods == .maskShift || mods == [.maskAlternate, .maskShift] else { return nil }
        let fine = mods.contains(.maskAlternate), down = (data >> 8) & 0xFF == 0x0A
        switch (data >> 16) & 0xFFFF {
        case 0: return (.turn(.volume, up: true, fine: fine), down)
        case 1: return (.turn(.volume, up: false, fine: fine), down)
        case 2: return (.turn(.brightness, up: true, fine: fine), down)
        case 3: return (.turn(.brightness, up: false, fine: fine), down)
        case 7: return (.mute, down)
        default: return nil
        }
    }

    /// Called on the input thread. True: macOS must not see the event.
    func take(_ e: CGEvent) -> Bool {
        guard let (key, down) = Self.key(e) else { return false }
        let s: Slider = if case .turn(let s, _, _) = key { s } else { .volume }
        guard Self.able.withLock({ $0.contains(s) }) else { Self.check(); return false }
        if down {
            let done = Journal.began("level.key", slow: 0.1) // until the main thread gets to it
            DispatchQueue.main.async { self.press(key); done(true) }
        }
        return true
    }

    /// The next of the 16 steps macOS has, or of the 64 small ones.
    static func next(_ v: Float, up: Bool, fine: Bool) -> Float {
        let n: Float = fine ? 64 : 16
        return max(0, min(1, (up ? floor(v * n + 0.05) + 1 : ceil(v * n - 0.05) - 1) / n))
    }

    func press(_ key: Key) {
        guard case .turn(let s, let up, let fine) = key else {
            known[.volume] = nil
            Levels.mute { [weak self] v in self?.show(.volume, v) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = now }
        // While the key is held down our own number is the newest one.
        if now - last < 0.8, let v = known[s] { return turn(s, v, up, fine) }
        let first = waiting[s] == nil
        waiting[s, default: []].append(key)
        guard first else { return }
        read { [weak self] l in
            guard let self else { return }
            let keys = self.waiting.removeValue(forKey: s) ?? []
            guard var v = l[s] else { return }
            for case .turn(_, let up, let fine) in keys { self.turn(s, v, up, fine); v = self.known[s] ?? v }
        }
    }

    private func turn(_ s: Slider, _ old: Float, _ up: Bool, _ fine: Bool) {
        let v = Self.next(old, up: up, fine: fine)
        known[s] = v
        Levels.set(s, v)
        show(s, v)
    }

    /// On the side where the trackpad has the same level.
    private func show(_ s: Slider, _ v: Float) {
        let l = Store.shared.layout(for: nil)
        side.show(s, v, left: l.left == s || (l.right != s && s == .brightness), smooth: true, hands: true)
        side.leave(after: 1.2)
    }
}
