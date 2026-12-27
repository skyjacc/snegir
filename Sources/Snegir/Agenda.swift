// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import EventKit

struct Meeting: Identifiable, Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var color: NSColor?
}

/// The next meetings from the Mac's own calendar. Nothing runs between two changes: one timer waits for the next one.
final class Agenda: ObservableObject {
    static let shared = Agenda()
    /// How long before a meeting the notch starts to count down.
    static let notice = 600.0

    @Published var meetings: [Meeting] = []
    @Published var allowed = false
    /// About to begin.
    @Published private(set) var soon: Meeting?

    private var store: EKEventStore?
    private var watch: NSObjectProtocol?
    private var timer: Timer?
    private var on = false
    private let queue = DispatchQueue(label: "app.snegir.calendar", qos: .utility)

    /// Called with every change of the settings and whenever the notch opens. The permission may have changed meanwhile.
    func check(_ wanted: Bool) {
        let ok = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if allowed != ok { allowed = ok }
        if wanted, ok { start() } else { stop() }
    }

    private func start() {
        guard !on else { return }
        on = true
        let s = EKEventStore()
        store = s
        watch = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: s, queue: .main) { [weak self] _ in self?.load() }
        load()
    }

    private func stop() {
        guard on else { return }
        on = false
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil; store = nil
        timer?.invalidate(); timer = nil
        meetings = []; soon = nil
    }

    /// Asks macOS the first time. After a refusal only the person can change it, in System Settings.
    func ask(then: @escaping () -> Void = {}) {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else {
            Access.shared.openPane("com.apple.preference.security?Privacy_Calendars")
            then()
            return
        }
        let s = EKEventStore()
        s.requestFullAccessToEvents { _, _ in
            DispatchQueue.main.async { _ = s; Agenda.shared.check(Store.shared.s.notch && Store.shared.s.calendar); then() }
        }
    }

    /// Today and tomorrow.
    private func load() {
        guard let store else { return }
        queue.async { [weak self] in
            let c = Calendar.current, today = c.startOfDay(for: Date())
            guard let end = c.date(byAdding: .day, value: 2, to: today) else { return }
            let found = store.events(matching: store.predicateForEvents(withStart: today, end: end, calendars: nil)).compactMap { e -> Meeting? in
                guard e.status != .canceled, e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined else { return nil }
                return Meeting(id: "\(e.calendarItemIdentifier) \(e.startDate.timeIntervalSince1970)", title: e.title ?? "", start: e.startDate, end: e.endDate, allDay: e.isAllDay, color: e.calendar?.color)
            }
            DispatchQueue.main.async {
                guard let self, self.on, self.store === store else { return }
                if self.meetings != found { self.meetings = found }
                self.update()
            }
        }
    }

    private func update() {
        let now = Date(), s = Self.soon(meetings, now: now)
        if soon != s { soon = s }
        timer?.invalidate()
        let c = Calendar.current, midnight = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let next = min(Self.change(meetings, after: now) ?? midnight, midnight)
        // The next day the list itself is out of date.
        let t = Timer(timeInterval: max(1, next.timeIntervalSince(now) + 0.5), repeats: false) { [weak self] _ in self?.load() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: What to show

    /// Meetings that are not over yet, the nearest first.
    static func upcoming(_ all: [Meeting], now: Date) -> [Meeting] {
        all.filter { !$0.allDay && $0.end > now }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    static func soon(_ all: [Meeting], now: Date) -> Meeting? {
        upcoming(all, now: now).first { $0.start > now && $0.start.timeIntervalSince(now) <= notice }
    }

    /// When the picture has to change next.
    static func change(_ all: [Meeting], after now: Date) -> Date? {
        all.filter { !$0.allDay }.flatMap { [$0.start.addingTimeInterval(-notice), $0.start, $0.end] }.filter { $0 > now }.min()
    }

    static func minutes(to m: Meeting, now: Date) -> Int { max(1, Int((m.start.timeIntervalSince(now) / 60).rounded(.up))) }

    static func when(_ m: Meeting, now: Date) -> String {
        if m.start <= now { return tr("до \(clock(m.end))") }
        let left = minutes(to: m, now: now)
        if left < 60 { return tr("через \(left) мин") }
        return Calendar.current.isDate(m.start, inSameDayAs: now) ? clock(m.start) : tr("завтра, \(clock(m.start))")
    }

    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent // 12 or 24 hours, as the person has chosen
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()
    static func clock(_ d: Date) -> String { format.string(from: d) }

    static func openCalendar() {
        guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: u, configuration: .init())
    }
}
