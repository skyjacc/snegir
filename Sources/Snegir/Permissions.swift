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
    @Published private(set) var busy = false
    /// Pictures and tests show made-up states.
    var live = true

    private let queue = DispatchQueue(label: "app.snegir.permissions", qos: .userInitiated)
    private static let known = "playerGrants"

    /// How many of the parts that are switched on still lack something. A player that was turned down is the person's choice.
    static func missing(_ s: Settings, access: Bool, calendar: Grant, clipboard: Grant, players: [Player]) -> Int {
        (access ? 0 : 1) + (s.notch && s.calendar && calendar == .ask ? 1 : 0) + (s.clipboard && clipboard != .on ? 1 : 0)
            + (s.notch ? players.filter { $0.grant == .ask || $0.grant == .closed }.count : 0)
    }

    // MARK: Looking

    func refresh() {
        guard live, !busy else { return }
        let c = Grant(EKEventStore.authorizationStatus(for: .event)), b: Grant = Access.shared.clipboardNeedsAllowing ? .off : .on
        if calendar != c { calendar = c }
        if clipboard != b { clipboard = b }
        let direct = NowPlaying.shared.able // then no player has to be asked by name
        queue.async {
            let all = direct ? [] : Self.look()
            DispatchQueue.main.async { if self.live, self.players != all { self.players = all } }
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
        guard !busy else { return }
        busy = true
        queue.async {
            Self.question(p.id)
            self.done()
        }
    }

    /// One question after another. System Settings comes last, because it covers everything else.
    func askAll() {
        guard !busy else { return }
        let s = Store.shared.s, ids = s.notch ? players.filter { $0.grant == .ask || $0.grant == .closed }.map(\.id) : [], board = s.clipboard && clipboard == .off
        busy = true
        let rest = {
            self.queue.async {
                for id in ids { Self.question(id) }
                self.done { if !Access.shared.accessibility { Access.shared.fix() } else if board { Access.shared.openPane("com.apple.preference.security?Privacy_Pasteboard") } }
            }
        }
        if s.notch, s.calendar, calendar == .ask { Agenda.shared.ask(then: rest) } else { rest() }
    }

    private func done(_ then: @escaping () -> Void = {}) {
        DispatchQueue.main.async { self.busy = false; self.refresh(); then() }
    }

    /// macOS can only ask about a program that runs. One that is closed is started behind the other windows and closed again afterwards.
    private static func question(_ id: String) {
        var mine: NSRunningApplication?
        if Grant(automation(id, ask: false)) == .closed {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
            let c = NSWorkspace.OpenConfiguration(), started = DispatchSemaphore(value: 0)
            c.activates = false
            c.hides = true
            c.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: c) { a, _ in mine = a; started.signal() }
            _ = started.wait(timeout: .now() + 15)
            for _ in 0..<75 where Grant(automation(id, ask: false)) == .closed { Thread.sleep(forTimeInterval: 0.2) }
        }
        _ = automation(id, ask: true)
        remember(id)
        if let mine, !mine.isActive { mine.terminate() } // unless the person has begun to use it
    }

    func open() {
        NotchState.shared.close()
        Router.shared.page = .access
        AppDelegate.shared?.openSettings()
    }
}

// MARK: - The page

struct AccessPage: View {
    @ObservedObject var access = Access.shared
    @ObservedObject var all = Permissions.shared
    @ObservedObject var store = Store.shared
    @State private var sure = false
    private let clock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var missing: Int { Permissions.missing(store.s, access: access.accessibility, calendar: all.calendar, clipboard: all.clipboard, players: all.players) }

    var body: some View {
        summary
        Card(title: tr("Без этого не работает")) {
            row("accessibility", tr("Универсальный доступ"),
                access.outdated ? tr("Переключатель может выглядеть включённым, но он от прошлой версии. Снегирь уберёт старую запись и перезапустится, останется включить новую.") : tr("Клавиша трекпада, окна, кнопки плеера, уведомления в чёлке и вставка из буфера."),
                access.accessibility ? .on : .off, access.outdated ? tr("Починить") : tr("Открыть настройки")) { access.fix() }
        }
        Card(title: tr("По желанию")) {
            ForEach(all.players) { p in
                row(nil, p.name, p.grant == .closed ? tr("Кнопки в чёлке, когда последней играла другая программа. Сейчас закрыта: Снегирь запустит её на время вопроса и закроет.") : tr("Кнопки в чёлке, когда последней играла другая программа."),
                    p.grant, p.grant == .off ? tr("Открыть настройки") : tr("Разрешить"), app: p.id) { all.ask(p) }
                Divider()
            }
            row("calendar", tr("Календарь"), tr("Ближайшие встречи в чёлке. Снегирь только читает календарь."), all.calendar, all.calendar == .off ? tr("Открыть настройки") : tr("Разрешить")) {
                Agenda.shared.ask { all.refresh() }
            }
            Divider()
            row("list.clipboard", tr("Буфер обмена"), tr("История буфера. Выбери «Разрешить», чтобы macOS не спрашивала при каждом копировании."), all.clipboard, tr("Открыть настройки")) {
                access.openPane("com.apple.preference.security?Privacy_Pasteboard")
            }
        }
        Card {
            Row(title: tr("Включено, но не работает?"), note: tr("macOS привязывает разрешения к одной сборке, и после обновления они могут застрять. Снегирь удалит свои старые записи и перезапустится, а ты выдашь их заново.")) {
                Button(tr("Сбросить…")) { sure = true }
            }
        }
        .confirmationDialog(tr("Сбросить все разрешения Снегиря?"), isPresented: $sure) {
            Button(tr("Сбросить и перезапустить")) { access.repair(all: true) }
            Button(tr("Отмена"), role: .cancel) {}
        } message: { Text(tr("Настройки, заметки и история останутся. Другие программы это не затронет.")) }
        Text(tr("Больше ничего не нужно: ни записи экрана, ни камеры, ни микрофона.")).font(.system(size: 12)).foregroundStyle(.secondary)
            .onAppear { all.refresh() }
            .onReceive(clock) { _ in all.refresh() }
    }

    private var summary: some View {
        let ready = missing == 0
        return HStack(spacing: 14) {
            Image(systemName: ready ? "checkmark.shield.fill" : "hand.raised.fill").font(.system(size: 24))
            VStack(alignment: .leading, spacing: 3) {
                Text(ready ? tr("Всё готово") : tr("Осталось разрешить: \(missing)")).font(.system(size: 14, weight: .semibold))
                Text(ready ? tr("У включённых разделов есть всё, что им нужно.") : tr("Снегирь спросит по очереди. Универсальный доступ включаешь ты сам в Системных настройках.")).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !ready {
                Button(all.busy ? tr("Жду ответа…") : tr("Выдать по очереди")) { all.askAll() }.buttonStyle(.plain).disabled(all.busy)
                    .padding(.horizontal, 14).frame(height: 32).background(Capsule().fill(Look.onAccent)).foregroundStyle(Look.accent).font(.system(size: 13, weight: .semibold))
            }
        }
        .padding(16).foregroundStyle(ready ? Color.primary : Look.onAccent)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ready ? Color.primary.opacity(0.06) : Look.accent))
    }

    private func row(_ icon: String?, _ title: String, _ note: String, _ g: Grant, _ button: String, app: String? = nil, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Group {
                if let app, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable() }
                else { Image(systemName: icon ?? "app").font(.system(size: 17, weight: .medium)) }
            }
            .frame(width: 30, height: 30)
            Row(title: title, note: note) {
                if g == .on {
                    Label(tr("Есть"), systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    Button(button, action: act).disabled(all.busy)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
