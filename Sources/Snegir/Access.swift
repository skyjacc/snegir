// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Security

final class Access: ObservableObject {
    static let shared = Access()
    @Published var accessibility = AXIsProcessTrusted()

    /// The first look at the permission already puts Snegir on the list in System Settings.
    /// Asking macOS to prompt as well leaves a dialog behind that window, one more for each press.
    func ask() {
        openPane("com.apple.preference.security?Privacy_Accessibility")
    }

    func openPane(_ id: String) {
        if let u = URL(string: "x-apple.systempreferences:" + id) { NSWorkspace.shared.open(u) }
    }

    // MARK: After an update

    /// macOS ties the permission to one build. After an update the switch still looks on, but does nothing.
    @Published private(set) var outdated = false
    private static let last = "accessBuild", seen = "seenBuild", asking = "askForAccess"

    /// The build that had the permission is known, it is not this one, and this one has none.
    static func outdated(trusted: Bool, build: String, last: String?) -> Bool { !trusted && last != nil && last != build }

    /// Changes with every build.
    static let build: String = {
        var me: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, [], &info) == errSecSuccess, let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return "" }
        return hash.map { String(format: "%02x", $0) }.joined()
    }()

    func remember() {
        let d = UserDefaults.standard
        // Version 1.0 did not write down which build it was.
        if d.bool(forKey: "launchedBefore"), d.string(forKey: Self.seen) == nil { d.set("1.0", forKey: Self.last) }
        d.set(Self.build, forKey: Self.seen)
        outdated = Self.outdated(trusted: accessibility, build: Self.build, last: d.string(forKey: Self.last))
    }

    func granted() {
        if outdated { outdated = false }
        if UserDefaults.standard.string(forKey: Self.last) != Self.build { UserDefaults.standard.set(Self.build, forKey: Self.last) }
    }

    /// What the button beside the permission does.
    func fix() { if outdated { repair() } else { ask() } }

    /// Waits until Snegir has quit, removes its own entries and starts it again.
    static let repairing = """
    pid=$1; id=$2; app=$3; shift 3
    while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
    for s in "$@"; do /usr/bin/tccutil reset "$s" "$id"; done >/dev/null 2>&1
    exec /usr/bin/open "$app"
    """

    /// Removes our own dead entries and starts again, which puts a fresh one on the list. Turning it on is up to the person.
    func repair(all: Bool = false) {
        guard let id = Bundle.main.bundleIdentifier, Bundle.main.bundlePath.hasSuffix(".app") else { return ask() }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", Self.repairing, "sh", "\(ProcessInfo.processInfo.processIdentifier)", id, Bundle.main.bundlePath] + (all ? ["Accessibility", "AppleEvents", "Calendar"] : ["Accessibility"])
        guard (try? p.run()) != nil else { return ask() }
        UserDefaults.standard.removeObject(forKey: Self.last)
        UserDefaults.standard.set(true, forKey: Self.asking)
        NSApp.terminate(nil)
    }

    /// The second half of a repair, after the new start.
    func goOn() {
        guard UserDefaults.standard.bool(forKey: Self.asking) else { return }
        UserDefaults.standard.removeObject(forKey: Self.asking)
        if !accessibility { ask() }
    }

    /// macOS 15.4 and later may ask each time a program reads the clipboard.
    var clipboardNeedsAllowing: Bool {
        if #available(macOS 15.4, *) { return NSPasteboard.general.accessBehavior != .alwaysAllow && NSPasteboard.general.accessBehavior != .default }
        return false
    }
}
