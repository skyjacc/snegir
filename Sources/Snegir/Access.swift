// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Security
import CSystem

/// With per-app authorization, AXIsProcessTrusted() alone can be true for
/// a single allowed application. Never use it alone to authorize global input.
struct ControlAccess: Equatable {
    enum Scope: String { case unconfirmed, selected, system }
    let scope: Scope
    let canPaste: Bool

    init(system: Bool, any: Bool, posts: Bool) {
        scope = system ? .system : any ? .selected : .unconfirmed
        canPaste = system && posts
    }

    // Cache the SDK keys only. Authorization is advisory and may change at any time.
    private static let targets: (key: String, all: String)? = {
        guard Access.appControls,
              let key = SNTargetBundleKey() as String?, let all = SNAllApplications() as String? else { return nil }
        return (key, all)
    }()
    static var targetCheckingAvailable: Bool { targets != nil }

    private static func trusted(_ id: String, key: String) -> Bool {
        AXIsProcessTrustedWithOptions([key: id, kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
    }

    static var current: Self {
        if !Access.appControls {
            let allowed = AXIsProcessTrusted()
            return Self(system: allowed, any: allowed, posts: allowed)
        }
        let system = targets.map { trusted($0.all, key: $0.key) } ?? false
        return Self(system: system, any: system || AXIsProcessTrusted(), posts: system && CGPreflightPostEventAccess())
    }

    func allows(_ id: String) -> Bool {
        if scope == .system { return true }
        guard scope == .selected, let targets = Self.targets else { return false }
        return Self.trusted(id, key: targets.key)
    }

    func allowsWindow(_ id: String?) -> Bool {
        if scope == .system { return true }
        guard let id, !id.isEmpty else { return false }
        return allows(id)
    }

    func canMonitor(_ settings: Settings) -> Bool {
        scope == .system && settings.needsInput
    }

    var description: String {
        switch scope {
        case .unconfirmed: return Access.appControls ? tr("общий доступ не подтверждён") : tr("нет")
        case .selected: return tr("только выбранные приложения")
        case .system: return canPaste ? tr("есть") : tr("есть, автоматическая вставка недоступна")
        }
    }
}

/// Registered Carbon shortcuts work independently of the global input listener.
struct InputStatus: Equatable {
    enum State: String {
        case off, paused, limited, unavailable, ready
        var title: String {
            switch self {
            case .off: tr("Выключено")
            case .paused: tr("На паузе")
            case .limited: tr("Нужен доступ")
            case .unavailable: tr("Недоступно")
            case .ready: tr("Включено")
            }
        }
    }
    let listener, doubleCommand, screenshots, history: State

    init(_ s: Settings, control: ControlAccess, listening: Bool, paused: Bool, shortcut: Bool) {
        let input: State = control.scope != .system ? .limited : listening ? .ready : .unavailable
        listener = s.needsInput ? input : .off
        doubleCommand = s.clipboard && s.doubleCommand ? input : .off
        screenshots = s.clipboard && s.copyScreenshots ? (paused ? .paused : input) : .off
        history = s.clipboard ? (shortcut ? .ready : .unavailable) : .off
    }

    var diagnostics: String {
        "global input=\(listener.rawValue), ⌘×2=\(doubleCommand.rawValue), ⌘⇧3=\(screenshots.rawValue), ⌃⌘V=\(history.rawValue)"
    }
}

final class Access: ObservableObject {
    static let shared = Access()
    @Published var control = ControlAccess.current
    var accessibility: Bool { control.scope == .system }
    @Published var listening = false
    @Published private(set) var previousGrant = false
    var reviewBuild: Bool { Self.appControls && control.scope == .unconfirmed && previousGrant }
    var listenerUnavailable: Bool { control.canMonitor(Store.shared.s) && !listening }

    func input(_ settings: Settings, paused: Bool, shortcut: Bool) -> InputStatus {
        InputStatus(settings, control: control, listening: listening, paused: paused, shortcut: shortcut)
    }

    /// This is evidence of a previous grant only. It cannot establish current authorization.
    static func differentBuild(current: String, last: String?) -> Bool {
        guard !current.isEmpty, let last, last.count == 40 || last.count == 64,
              last.allSatisfy(\.isHexDigit) else { return false }
        return current != last
    }

    var diagnostics: String {
        let check = Self.appControls ? (ControlAccess.targetCheckingAvailable ? "all apps" : "unavailable") : "legacy"
        let prior = previousGrant ? "yes" : "none known"
        return "control query=\(check), scope=\(control.scope.rawValue), auto-paste=\(control.canPaste ? "available" : "unavailable"), prior grant on another build=\(prior), clipboard=\(pasteboard.rawValue)"
    }

    static func hasAppControls(_ os: OperatingSystemVersion) -> Bool {
        os.majorVersion > 27 || (os.majorVersion == 27 && os.minorVersion >= 3)
    }
    static let appControls = hasAppControls(ProcessInfo.processInfo.operatingSystemVersion)
    static var controlTitle: String {
        appControls ? tr("Обход защиты системы и приложений") : tr("Универсальный доступ")
    }
    static var review: String {
        tr("Нажми ⓘ рядом со Снегирём и проверь выбранные приложения. Если записи нет, добавь Снегирь кнопкой «+».")
    }
    static var limited: String {
        tr("Двойное ⌘ и копирование после ⌘⇧3 требуют управления всем Mac. Историю можно открыть из меню и вставить выбранное через ⌘V.")
    }

    /// Open the panel only on demand. The person chooses the scope in System Settings.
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

    func compareGrant(_ hash: String?) {
        previousGrant = Self.differentBuild(current: Self.build, last: hash)
    }

    func remember() {
        guard TemporaryProfile.current == nil else { return }
        let d = UserDefaults.standard
        if Self.appControls {
            compareGrant(d.string(forKey: Self.last))
            if accessibility { granted() }
            return
        }
        // Version 1.0 did not write down which build it was.
        if d.bool(forKey: "launchedBefore"), d.string(forKey: Self.seen) == nil { d.set("1.0", forKey: Self.last) }
        d.set(Self.build, forKey: Self.seen)
        outdated = Self.outdated(trusted: accessibility, build: Self.build, last: d.string(forKey: Self.last))
    }

    func granted() {
        guard accessibility, TemporaryProfile.current == nil, !Self.build.isEmpty else { return }
        if previousGrant { previousGrant = false }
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
        guard !Self.appControls, let id = Bundle.main.bundleIdentifier, Bundle.main.bundlePath.hasSuffix(".app") else { return ask() }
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
        if !Self.appControls, !accessibility { ask() }
    }

    @Published private(set) var pasteboard = PasteboardAccess.current

    func refreshPasteboard() {
        let current = PasteboardAccess.current
        if current != pasteboard { pasteboard = current }
    }
}

/// Reading the access policy does not read the contents of the pasteboard.
enum PasteboardAccess: String {
    case pending, prompt, allowed, denied

    @available(macOS 15.4, *)
    init(_ behavior: NSPasteboard.AccessBehavior) {
        switch behavior {
        case .default: self = .pending
        case .ask: self = .prompt
        case .alwaysAllow: self = .allowed
        case .alwaysDeny: self = .denied
        @unknown default: self = .pending
        }
    }

    static var current: Self {
        if TemporaryProfile.current != nil { return .allowed }
        if #available(macOS 15.4, *) { return Self(NSPasteboard.general.accessBehavior) }
        return .allowed
    }

    var grant: Grant {
        switch self {
        case .allowed: .on
        case .pending: .ask
        case .prompt, .denied: .off
        }
    }

    var note: String {
        switch self {
        case .allowed: tr("Снегирь может сохранять историю буфера на этом Mac.")
        case .pending: tr("После первого копирования macOS может спросить разрешение. Скопируй обычный текст, когда история включена.")
        case .prompt: tr("macOS спрашивает о каждом чтении буфера. Выбери «Разрешить» в настройках вставки.")
        case .denied: tr("macOS запретила чтение буфера. Разреши вставку из других приложений в настройках конфиденциальности.")
        }
    }
}
