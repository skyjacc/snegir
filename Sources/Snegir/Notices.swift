// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

/// A notification of any program. Kept in memory only, never written to disk.
struct Notice: Identifiable, Equatable {
    var id: String
    var app: String
    var title: String
    var subtitle = ""
    var body = ""
    var date = Date()
    /// Alerts stay on the screen with buttons of their own, so macOS keeps showing them.
    var alert = false
    /// The banner has a field for an answer.
    var reply = false
    /// What the program calls "Mark as read", when it offers that.
    var read: String?

    var line: String { [subtitle, body].filter { !$0.isEmpty }.joined(separator: ", ").replacingOccurrences(of: "\n", with: " ") }
    func same(as o: Notice) -> Bool { app == o.app && title == o.title && subtitle == o.subtitle && body == o.body }

    /// macOS gives one description, "program, title, subtitle, text"; the program's name is what stands before the title.
    static func app(in description: String, title: String) -> String {
        if !title.isEmpty, let r = description.range(of: ", " + title), r.lowerBound > description.startIndex { return String(description[..<r.lowerBound]) }
        return description.components(separatedBy: ", ").first ?? ""
    }
}

final class Notices: ObservableObject {
    static let shared = Notices()
    static let limit = 30
    @Published private(set) var items: [Notice] = []
    private(set) var version = 0
    /// The one the notch is showing right now.
    @Published private(set) var fresh: Notice? {
        didSet {
            version &+= 1
            if oldValue != nil, oldValue?.id != fresh?.id { watcher.release() }
        }
    }
    @Published private(set) var unread = 0
    let watcher = NoticeWatcher()
    private var expiry: DispatchWorkItem?
    private var icons: [String: NSImage] = [:]

    /// Long enough to read it without hurry.
    static func seconds(for n: Notice) -> Double { min(9, 5 + Double(n.title.count + n.line.count) / 40) }

    func add(_ n: Notice, seconds: Double? = nil) {
        // A banner that joins a stack comes a second time under another name.
        if let o = items.first, o.same(as: n), n.date.timeIntervalSince(o.date) < 6 {
            if o.id != n.id, let previous = items.firstIndex(where: { $0.id == n.id }) { forget(at: previous) }
            items[0].id = n.id
            // A stack can be reissued with an identical title and body. A draft
            // belongs to the original banner, even if it is no longer available.
            if !Answer.shared.busy, fresh?.same(as: n) == true { fresh?.id = n.id }
            return
        }
        // Notification Centre can update a banner in place. SwiftUI needs one row
        // per identifier, and replacing an unread row must not count it twice.
        if let previous = items.firstIndex(where: { $0.id == n.id }) { forget(at: previous) }
        items = Array(([n] + items).prefix(Self.limit))
        unread = min(unread + 1, items.count)
        // Nor from under the hands of someone who is writing an answer.
        // Its size only, never what it says.
        Journal.step("a notification of \(n.line.count) characters\(n.reply ? " with an answer field" : "")\(NotchState.shared.open ? ", the notch is open" : "")")
        Journal.took("notice.new", max(0, Date().timeIntervalSince(n.date)), slow: 0.5)
        guard !n.alert, !Answer.shared.busy else { return }
        fresh = n
        expire(after: seconds ?? Self.seconds(for: n))
    }

    /// macOS has taken the banner away, and the answer field with it.
    func left(_ ids: Set<String>) {
        if let n = fresh, n.reply, ids.contains(n.id), !Answer.shared.busy { fresh?.reply = false }
    }

    private func expire(after s: Double) {
        expiry?.cancel()
        let w = DispatchWorkItem { [weak self] in
            // Not from under the mouse, and not unseen behind the open notch.
            if NotchState.shared.open { self?.expire(after: 1.5) } else { self?.fresh = nil }
        }
        expiry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    func seen() { if unread != 0 { unread = 0 } }
    /// The notch has closed: one that came meanwhile and has not been looked at gets its time now.
    func resume() {
        guard let n = fresh else { return }
        if unread == 0 { dismiss() } else { expire(after: Self.seconds(for: n)) }
    }
    func dismiss() { expiry?.cancel(); if fresh != nil { fresh = nil } }
    private func forget(at index: Int) {
        if index < unread { unread -= 1 }
        items.remove(at: index)
    }
    func remove(_ n: Notice) {
        guard let index = items.firstIndex(where: { $0.id == n.id && $0.date == n.date }) else { return }
        forget(at: index)
        if fresh?.id == n.id { Answer.shared.reset(); dismiss() }
    }
    func clear() {
        if fresh != nil { Answer.shared.reset() }
        items = []; unread = 0; dismiss()
    }

    /// While the banner is alive a click does what the banner does: opens the very chat or letter. Later it opens the program.
    func open(_ n: Notice) {
        dismiss()
        watcher.press(n.id) { done in
            if !done, let u = Self.url(of: n.app) { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
        }
    }

    static func url(of app: String) -> URL? {
        guard !app.isEmpty, !app.contains("/") else { return nil }
        if let u = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == app })?.bundleURL { return u }
        return ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent(app + ".app") }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func icon(_ app: String) -> NSImage? {
        if let i = icons[app] { return i }
        guard let u = Self.url(of: app) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: u.path)
        icons[app] = i
        return i
    }
}

// MARK: In the notch

struct NoticeIcon: View {
    var app: String
    var size: CGFloat
    var body: some View {
        if let i = Notices.shared.icon(app) { Image(nsImage: i).resizable().frame(width: size, height: size) } else {
            Image(systemName: "bell.fill").font(.system(size: size * 0.6)).foregroundStyle(Look.pearl).frame(width: size, height: size)
        }
    }
}

/// The notch come down a little by itself, so that the text can be read without the mouse.
struct NoticeDrop: View {
    static let wing: CGFloat = 92, side: CGFloat = 16, lines = 3
    var notice: Notice
    var notch: CGSize

    /// nil when the line beside the notch already says everything.
    static func size(_ n: Notice, notch: CGSize) -> CGSize? {
        guard Store.shared.s.noticeText, !n.line.isEmpty else { return nil }
        func width(_ t: String, _ w: NSFont.Weight) -> CGFloat { (t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: w)]).width }
        if width(n.title.isEmpty ? n.app : n.title, .semibold) + width("  " + n.line, .regular) <= NotchState.noticeWings.right - 20 { return nil }
        let size = CGSize(width: notch.width + 2 * wing, height: 0)
        var text: CGFloat = 17
        if !n.subtitle.isEmpty { text += 18 }
        if !n.body.isEmpty {
            let r = (n.body as NSString).boundingRect(with: CGSize(width: size.width - 2 * side, height: 2000), options: [.usesLineFragmentOrigin], attributes: [.font: NSFont.systemFont(ofSize: 13)])
            text += min(CGFloat(lines) * 16, ceil(r.height)) + 2
        }
        return CGSize(width: size.width, height: notch.height + 4 + text + 14)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                NoticeIcon(app: notice.app, size: 20)
                Spacer(minLength: notch.width)
                Text(notice.app).font(.system(size: 11, weight: .medium)).foregroundStyle(Look.fog).lineLimit(1).frame(maxWidth: Self.wing - Self.side - 6, alignment: .trailing)
            }
            .frame(height: notch.height)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title.isEmpty ? notice.app : notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if !notice.subtitle.isEmpty { Text(notice.subtitle).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                if !notice.body.isEmpty { Text(notice.body).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(Self.lines).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.side)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Look.snow)
        .accessibilityElement(children: .combine)
    }
}

/// What it grows into under the mouse.
struct NoticeCard: View {
    static let width: CGFloat = 420
    var notice: Notice
    var bar: CGFloat
    @ViewState private var over = false

    static func height(_ n: Notice, bar: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 13)
        let r = (n.body as NSString).boundingRect(with: CGSize(width: width - 36 - 54, height: 2000), options: [.usesLineFragmentOrigin], attributes: [.font: font])
        var text: CGFloat = 19
        if !n.subtitle.isEmpty { text += 19 }
        if !n.body.isEmpty { text += min(80, ceil(r.height)) + 3 }
        return bar + 6 + max(42, text) + 18 + (n.reply ? AnswerField.height + 10 : 0)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(notice.app).lineLimit(1).frame(maxWidth: 90, alignment: .leading)
                Spacer()
                Text(notice.date, format: .dateTime.hour().minute()).monospacedDigit()
                Button { withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { NotchState.shared.tab = .notices; NotchState.shared.peek = false } } label: { Image(systemName: "list.bullet") }
                    .buttonStyle(SquareButton(size: 24)).help(tr("Все уведомления")).accessibilityLabel(tr("Все уведомления"))
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Look.fog)
            .frame(height: bar)
            Button { Notices.shared.open(notice); NotchState.shared.close() } label: {
                HStack(alignment: .top, spacing: 12) {
                    NoticeIcon(app: notice.app, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(notice.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        if !notice.subtitle.isEmpty { Text(notice.subtitle).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                        if !notice.body.isEmpty { Text(notice.body).font(.system(size: 13)).foregroundStyle(over ? Look.snow : Look.fog).lineLimit(5).multilineTextAlignment(.leading) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.help(tr("Открыть"))
            if notice.reply { AnswerField(notice: notice).padding(.top, 4) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .foregroundStyle(Look.snow)
    }
}

/// What is being written. Kept apart from the notch, so that a letter does not redraw all of it.
final class Answer: ObservableObject {
    static let shared = Answer()
    @Published var words = ""
    @Published var writing = false
    @Published private(set) var sending = false
    /// The banner's field is being opened, and is open.
    @Published private(set) var opening = false
    @Published var ready = false
    @Published private(set) var failed = false
    private var session = 0
    /// The notch must not close or change now.
    var busy: Bool { opening || writing || sending || !words.isEmpty }

    func start(_ n: Notice) {
        guard !opening, !ready, !sending else { return }
        let current = session
        opening = true; failed = false
        Notices.shared.watcher.hold(n) { ok in
            guard self.session == current else { return }
            guard ok else { self.failed = self.opening; self.opening = false; return }
            // The banner takes the keyboard, lets it go and takes it once more. Whoever asks for it before that loses it without being told.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                guard self.session == current, self.opening else { return }
                self.opening = false
                NotchState.shared.takeKeys()
                self.ready = true
            }
        }
    }

    func send(_ n: Notice) {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !sending else { return }
        let current = session
        sending = true; failed = false
        Notices.shared.watcher.answer(n, t) { self.done(current, $0, "paperplane.fill", tr("Отправлено")) }
    }
    func markRead(_ n: Notice) {
        guard !sending else { return }
        let current = session
        sending = true; failed = false
        Notices.shared.watcher.markRead(n) { self.done(current, $0, "checkmark", tr("Прочитано")) }
    }
    private func done(_ current: Int, _ ok: Bool, _ icon: String, _ text: String) {
        guard session == current else { return }
        sending = false
        guard ok else { failed = true; return }
        reset()
        NotchState.shared.close()
        NotchState.shared.flash(icon: icon, text: text)
    }
    func reset() {
        session &+= 1
        words = ""; writing = false; failed = false; opening = false; ready = false; sending = false
    }
}

private struct AnswerField: View {
    static let height: CGFloat = 32
    var notice: Notice
    @ObservedObject var answer = Answer.shared
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if answer.ready {
                    TextField(answer.failed ? tr("Не получилось") : tr("Ответить"), text: $answer.words)
                        .textFieldStyle(.plain).focused($focus).disabled(answer.sending)
                        .onSubmit { answer.send(notice) }
                        .onExitCommand { NotchState.shared.close() }
                        .onAppear { DispatchQueue.main.async { focus = true } } // the field is not in the window yet
                } else {
                    Button { answer.start(notice) } label: {
                        Text(answer.failed ? tr("Не получилось") : tr("Ответить")).foregroundStyle(Look.fog).opacity(answer.opening ? 0.5 : 1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
                .font(.system(size: 13))
                .padding(.horizontal, 12).frame(height: Self.height)
                .background(Capsule().fill(Look.slate))
                .overlay { if answer.failed { Capsule().strokeBorder(.orange, lineWidth: 1) } }
                .help(answer.failed ? tr("Не получилось. Нажми на сообщение, чтобы открыть программу.") : tr("Enter отправит, Esc закроет"))
            if !answer.words.isEmpty {
                Button { answer.send(notice) } label: { Image(systemName: answer.sending ? "ellipsis" : "arrow.up") }
                    .buttonStyle(SquareButton(on: true, size: Self.height)).disabled(answer.sending).help(tr("Отправить")).accessibilityLabel(tr("Отправить"))
            } else if let r = notice.read {
                Button { answer.markRead(notice) } label: { Image(systemName: "checkmark") }
                    .buttonStyle(SquareButton(size: Self.height)).disabled(answer.sending).help(r).accessibilityLabel(r)
            }
        }
        .onChange(of: focus) { answer.writing = focus }
    }
}

struct NoticesTab: View {
    @ObservedObject var notices = Notices.shared
    var body: some View {
        Group {
            if notices.items.isEmpty {
                Text(tr("Новые уведомления появятся здесь")).font(.system(size: 15)).foregroundStyle(Look.fog).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 4) { ForEach(notices.items) { NoticeRow(notice: $0) } }
                    }
                    Button { notices.clear() } label: { Image(systemName: "trash") }.buttonStyle(SquareButton(size: 36))
                        .help(tr("Очистить этот список, в Центре уведомлений всё останется")).accessibilityLabel(tr("Очистить список"))
                }
            }
        }
        .onAppear { notices.seen() }
        .onChange(of: notices.unread) { notices.seen() }
    }
}

private struct NoticeRow: View {
    var notice: Notice
    @ViewState private var over = false
    var body: some View {
        Button { Notices.shared.open(notice); NotchState.shared.close() } label: {
            HStack(spacing: 10) {
                NoticeIcon(app: notice.app, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(notice.title.isEmpty ? notice.app : notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !notice.line.isEmpty { Text(notice.line).font(.system(size: 12)).foregroundStyle(Look.fog).lineLimit(over ? 4 : 1).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 8)
                Text(notice.date, format: .dateTime.hour().minute()).font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(over ? Look.slate : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .contextMenu { Button(tr("Убрать")) { Notices.shared.remove(notice) } }
    }
}
