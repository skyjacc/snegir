// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import AudioToolbox
import CoreAudio
import CSystem
import IOKit.pwr_mgt

/// Marks events made by Snegir so that its own event tap leaves them alone.
let ownEventTag: Int64 = 0x534E4547

enum Audio {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var device: AudioObjectID? {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        let ok = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr
        return ok && id != 0 ? id : nil
    }

    static var volume: Float? {
        get {
            guard let device else { return nil }
            var v = Float32(0), size = UInt32(4)
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr ? v : nil
        }
        set {
            guard let device, let newValue else { return }
            var v = Float32(max(0, min(1, newValue)))
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
            if v > 0, muted { muted = false }
        }
    }

    /// False for screens and amplifiers that only their own remote can turn up.
    static var adjustable: Bool {
        guard let device else { return false }
        var can = DarwinBoolean(false)
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        return AudioObjectIsPropertySettable(device, &a, &can) == noErr && can.boolValue
    }

    static var muted: Bool {
        get {
            guard let device else { return false }
            var v = UInt32(0), size = UInt32(4)
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr && v == 1
        }
        set {
            guard let device else { return }
            var v = UInt32(newValue ? 1 : 0)
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
        }
    }
}

enum Screen {
    static var brightness: Float? {
        get { var v: Float = 0; return SNGetBrightness(&v) ? v : nil }
        set { if let newValue { _ = SNSetBrightness(max(0, min(1, newValue))) } }
    }
}

final class Awake: ObservableObject {
    static let shared = Awake()
    @Published private(set) var on = false
    private var assertion = IOPMAssertionID(0)

    func toggle() {
        if on {
            IOPMAssertionRelease(assertion)
            on = false
        } else {
            on = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                             IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             tr("Снегирь: не давать уснуть") as CFString, &assertion) == kIOReturnSuccess
        }
    }
}

enum Keys {
    static func press(_ key: Int, _ flags: CGEventFlags = []) {
        guard let code = CGKeyCode(exactly: key) else { return }
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            var f = flags
            // Arrow keys carry these flags on a real keyboard; system shortcuts check them.
            if [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(key) { f.insert([.maskSecondaryFn, .maskNumericPad]) }
            e.flags = f
            e.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
            e.post(tap: .cghidEventTap)
        }
    }

    static func type(_ text: String) {
        let source = CGEventSource(stateID: .privateState)
        // One event carries at most 20 UTF-16 units; keep characters whole.
        var chunk: [UniChar] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
                e.post(tap: .cghidEventTap)
            }
            chunk = []
        }
        for ch in text {
            let units = Array(String(ch).utf16)
            if chunk.count + units.count > 20 { flush() }
            chunk += units
        }
        flush()
    }

    /// Media keys: play, next, previous, keyboard light.
    static func media(_ code: Int) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (code << 16) | (state << 8), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

enum Run {
    static var openClipboard: () -> Void = {}
    static var screenshot: (Date) -> Void = { _ in }
    /// Self-tests listen here instead of acting on the Mac.
    static var intercept: ((String) -> Void)?

    static func act(_ act: Act) {
        if let intercept { intercept(act.title); return }
        switch act {
        case .none: break
        case .sys(let s): sys(s)
        case .snap(let s): WindowMover.snapFront(s)
        case .open(let path):
            guard !path.isEmpty else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .link(let text):
            let full = text.contains("://") ? text : "https://" + text
            if let url = URL(string: full) { NSWorkspace.shared.open(url) }
        case .keys(let k): Keys.press(k.key, k.flags)
        case .text(let t): Keys.type(t)
        case .shortcut(let name):
            guard !name.isEmpty else { return }
            tool("/usr/bin/shortcuts", ["run", name])
        }
    }

    static func tool(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }

    private static func sys(_ s: Sys) {
        switch s {
        case .playPause: Keys.media(16)
        case .next: Keys.media(17)
        case .previous: Keys.media(18)
        case .volumeUp: Audio.volume = (Audio.volume ?? 0) + 0.0625
        case .volumeDown: Audio.volume = (Audio.volume ?? 0) - 0.0625
        case .mute: Audio.muted.toggle()
        case .brightnessUp: Screen.brightness = (Screen.brightness ?? 0) + 0.0625
        case .brightnessDown: Screen.brightness = (Screen.brightness ?? 0) - 0.0625
        case .sleepDisplay: tool("/usr/bin/pmset", ["displaysleepnow"])
        case .lock: Keys.press(kVK_ANSI_Q, [.maskCommand, .maskControl])
        case .shotArea: Keys.press(kVK_ANSI_4, [.maskCommand, .maskShift])
        case .shotScreen:
            screenshot(Date())
            Keys.press(kVK_ANSI_3, [.maskCommand, .maskShift])
        case .missionControl: _ = SNDockNotify("com.apple.expose.awake" as CFString)
        case .appWindows: _ = SNDockNotify("com.apple.expose.front.awake" as CFString)
        case .showDesktop: _ = SNDockNotify("com.apple.showdesktop.awake" as CFString)
        case .spotlight: Keys.press(kVK_Space, .maskCommand)
        case .copy: Keys.press(kVK_ANSI_C, .maskCommand)
        case .paste: Keys.press(kVK_ANSI_V, .maskCommand)
        case .cut: Keys.press(kVK_ANSI_X, .maskCommand)
        case .undo: Keys.press(kVK_ANSI_Z, .maskCommand)
        case .redo: Keys.press(kVK_ANSI_Z, [.maskCommand, .maskShift])
        case .selectAll: Keys.press(kVK_ANSI_A, .maskCommand)
        case .newTab: Keys.press(kVK_ANSI_T, .maskCommand)
        case .closeTab: Keys.press(kVK_ANSI_W, .maskCommand)
        case .nextTab: Keys.press(kVK_Tab, .maskControl)
        case .previousTab: Keys.press(kVK_Tab, [.maskControl, .maskShift])
        case .minimize: Keys.press(kVK_ANSI_M, .maskCommand)
        case .fullscreen: Keys.press(kVK_ANSI_F, [.maskCommand, .maskControl])
        case .clipboard: openClipboard()
        case .keepAwake: Awake.shared.toggle()
        }
    }

    /// One step of a slider that has no level.
    static func step(_ slider: Slider, up: Bool) {
        if let intercept { intercept(slider.rawValue + (up ? "+" : "-")); return }
        switch slider {
        case .scroll:
            let e = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .privateState), units: .line, wheelCount: 1, wheel1: up ? 2 : -2, wheel2: 0, wheel3: 0)
            e?.flags = []
            e?.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
            e?.post(tap: .cghidEventTap)
        case .zoom: Keys.press(up ? kVK_ANSI_Equal : kVK_ANSI_Minus, .maskCommand)
        case .tabs: sys(up ? .nextTab : .previousTab)
        case .desktops: Keys.press(up ? kVK_RightArrow : kVK_LeftArrow, .maskControl)
        case .undo: sys(up ? .redo : .undo)
        case .keyboardLight: Keys.media(up ? 21 : 22)
        case .none, .volume, .brightness: break
        }
    }
}
