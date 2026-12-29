// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import EventKit
import SwiftUI

enum Grant: Equatable {
    case on
    /// macOS has not asked yet.
    case ask
    /// Turned down. Only the person can change it, in System Settings.
    case off
    /// macOS tells nothing about a program that is not running.
    case closed

    init(_ s: OSStatus) {
        switch Int(s) {
        case 0: self = .on
        case -1744: self = .ask // errAEEventWouldRequireUserConsent
        case procNotFound: self = .closed
        default: self = .off
        }
    }
    init(_ s: EKAuthorizationStatus) {
        switch s {
        case .fullAccess: self = .on
        case .notDetermined: self = .ask
        default: self = .off
        }
    }
}

/// Everything macOS has to allow, in one place. Nothing is asked for before the person presses a button.
final class Permissions: ObservableObject {
    static let shared = Permissions()

    struct Player: Identifiable, Equatable {
        var id: String
        var name: String
        var grant: Grant
    }

    @Published var players: [Player] = []
    @Published var calendar = Grant.ask
    @Published var clipboard = Grant.on
    @Published private(set) var waitingFor: String?
    @Published private(set) var timedOut = false
    var busy: Bool { waitingFor != nil }
    /// Pictures and tests show made-up states.
    var live = true

    private let queue = DispatchQueue(label: "app.snegir.permissions", qos: .userInitiated)
    private static let known = "playerGrants"
    private var looking = false
    private var question: DispatchWorkItem?
    private var timeout: DispatchWorkItem?
    private let limit: TimeInterval
    private let calendarPrompt: (@escaping () -> Void) -> Void

    init(limit: TimeInterval = 45, calendarPrompt: @escaping (@escaping () -> Void) -> Void = { Agenda.shared.ask(then: $0) }) {
        self.limit = limit
        self.calendarPrompt = calendarPrompt
    }

    /// How many of the parts that are switched on still lack something. A player that was turned down is the person's choice.
    static func missing(_ s: Settings, access: Bool, calendar: Grant, clipboard: Grant, players: [Player]) -> Int {
        (access ? 0 : 1) + (s.notch && s.calendar && calendar == .ask ? 1 : 0) + (s.clipboard && clipboard != .on ? 1 : 0)
            + (s.notch ? players.filter { $0.grant == .ask || $0.grant == .closed }.count : 0)
    }

    // MARK: Looking

    func refresh() {
        guard live else { return }
        Access.shared.refreshPasteboard()
        let c = Grant(EKEventStore.authorizationStatus(for: .event))
        let b = Access.shared.pasteboard.grant
        if calendar != c { calendar = c }
        if clipboard != b { clipboard = b }
        guard !busy, !looking else { return }
        looking = true
        let direct = NowPlaying.shared.able // then no player has to be asked by name
        queue.async {
            let all = direct ? [] : Self.look()
            DispatchQueue.main.async {
                self.looking = false
                if self.live, !self.busy, NowPlaying.shared.able == direct, self.players != all { self.players = all }
            }
        }
    }

    private static func look() -> [Player] {
        Track.scriptable.sorted().reversed().compactMap { id -> Player? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            var g = Grant(automation(id, ask: false))
            if g == .closed { g = remembered(id) } else { remember(id, g) }
            // Every Mac has the TV app and few people use it.
            if id == "com.apple.TV", g == .closed { return nil }
            return Player(id: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), grant: g)
        }
    }

    /// The last answer this build got about a program that is closed now.
    private static func remembered(_ id: String) -> Grant {
        switch (UserDefaults.standard.dictionary(forKey: known) as? [String: String])?[id] {
        case "+" + Access.build: .on
        case "-" + Access.build: .off
        default: .closed
        }
    }
    private static func remember(_ id: String, _ g: Grant? = nil) {
        let g = g ?? Grant(automation(id, ask: false))
        var all = UserDefaults.standard.dictionary(forKey: known) as? [String: String] ?? [:]
        let new: String? = g == .on ? "+" + Access.build : g == .off ? "-" + Access.build : nil
        if all[id] != new { all[id] = new; UserDefaults.standard.set(all, forKey: known) }
    }

    /// With `ask` this waits for the person's answer, so never on the main thread.
    static func automation(_ id: String, ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        guard let desc = target.aeDesc else { return OSStatus(procNotFound) }
        return withExtendedLifetime(target) { AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, ask) }
    }

    // MARK: Asking

    func ask(_ p: Player) {
        guard p.grant != .off else { Access.shared.openPane("com.apple.preference.security?Privacy_Automation"); return }
        ask(calendar: false, players: [p])
    }

    func askCalendar() {
        ask(calendar: true, players: [])
    }

    /// One question after another. System Settings comes last, because it covers everything else.
    func askAll() {
        let s = Store.shared.s
        let questions = s.notch ? players.filter { $0.grant == .ask || $0.grant == .closed } : []
        ask(calendar: s.notch && s.calendar && calendar == .ask, players: questions) { [weak self] in
            guard let self, self.live else { return }
            // Resetting permission and restarting requires the explicit Fix button.
            if !Access.shared.accessibility { Access.shared.ask() }
            else if Store.shared.s.clipboard, self.clipboard == .ask { Router.shared.page = .clipboard }
            else if Store.shared.s.clipboard, self.clipboard == .off {
                Access.shared.openPane("com.apple.preference.security?Privacy_Pasteboard")
            }
        }
    }

    /// The OS can keep its dialog open. An old answer must never continue a cancelled sequence.
    func stopWaiting() {
        question?.cancel(); question = nil
        timeout?.cancel(); timeout = nil
        waitingFor = nil
        timedOut = false
    }

    private func ask(calendar: Bool, players: [Player], then: @escaping () -> Void = {}) {
        guard !busy else { return }
        timedOut = false
        guard calendar || !players.isEmpty else { refresh(); then(); return }
        let deadline = DispatchWorkItem { [weak self] in
            self?.stopWaiting()
            self?.timedOut = true
            self?.refresh()
        }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: deadline)
        let done = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.timeout === deadline, !deadline.isCancelled else { return }
                self.stopWaiting()
                let remaining = calendar ? players : Array(players.dropFirst())
                self.ask(calendar: false, players: remaining, then: then)
            }
        }
        if calendar {
            waitingFor = tr("Календарь")
            calendarPrompt(done)
        } else if let player = players.first {
            waitingFor = player.name
            let work = DispatchWorkItem {
                Self.question(player.id, until: deadline)
                done()
            }
            question = work
            queue.async(execute: work)
        }
    }

    /// macOS can only ask about a program that runs. One that is closed is started behind the other windows and closed again afterwards.
    private static func question(_ id: String, until deadline: DispatchWorkItem) {
        guard !deadline.isCancelled else { return }
        var mine: NSRunningApplication?
        if Grant(automation(id, ask: false)) == .closed, !deadline.isCancelled {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
            let c = NSWorkspace.OpenConfiguration(), started = DispatchSemaphore(value: 0)
            c.activates = false
            c.hides = true
            c.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: c) { a, _ in mine = a; started.signal() }
            guard started.wait(timeout: .now() + 15) == .success else { return }
            for _ in 0..<75 {
                guard !deadline.isCancelled, Grant(automation(id, ask: false)) == .closed else { break }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        if !deadline.isCancelled {
            _ = automation(id, ask: true)
            remember(id)
        }
        if let mine, !mine.isActive { mine.terminate() } // unless the person has begun to use it
    }

    func open() {
        NotchState.shared.close()
        Router.shared.page = .access
        AppDelegate.shared?.openSettings()
    }
}
