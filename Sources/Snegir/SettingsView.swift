// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import ServiceManagement
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home, access, pad, notch, windows, clipboard, health
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: tr("Обзор")
        case .access: tr("Разрешения")
        case .pad: tr("Трекпад")
        case .notch: tr("Чёлка")
        case .windows: tr("Окна")
        case .clipboard: tr("Буфер")
        case .health: tr("Диагностика")
        }
    }
    var icon: String {
        switch self {
        case .home: "house"
        case .access: "checkmark.shield"
        case .pad: "hand.draw"
        case .notch: "macbook"
        case .windows: "rectangle.split.2x1"
        case .clipboard: "list.clipboard"
        case .health: "waveform.path.ecg"
        }
    }
}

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

final class Router: ObservableObject {
    static let shared = Router()
    @Published var page: Page = .home { didSet { Journal.step("page \(page.rawValue)") } }
}

struct SettingsView: View {
    @ObservedObject var router = Router.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var access = Access.shared
    @Environment(\.accessibilityReduceTransparency) private var solid
    static let least = CGSize(width: 860, height: 640)

    /// The window knows its smallest size, so the whole page is not measured once more for it.
    static func host() -> NSView {
        let v = NSHostingView(rootView: SettingsView())
        v.sizingOptions = []
        return v
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Page.allCases) { p in
                    Button { router.page = p } label: {
                        HStack(spacing: 10) {
                            Image(systemName: p.icon).frame(width: 22)
                            Text(p.title)
                            Spacer()
                            if p == .access, !access.accessibility { Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel(tr("Нужно разрешение")) }
                        }
                        .font(.system(size: 14, weight: router.page == p ? .semibold : .regular))
                        .padding(.horizontal, 10).frame(height: 34)
                        .foregroundStyle(router.page == p ? Look.onAccent : .primary)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(router.page == p ? Look.accent : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(12).padding(.top, 34).frame(width: 190).background(.primary.opacity(0.035))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(router.page.title).font(.system(size: 28, weight: .bold))
                    switch router.page {
                    case .home: HomePage()
                    case .access: AccessPage()
                    case .pad: PadPage()
                    case .notch: NotchPage()
                    case .windows: WindowsPage()
                    case .clipboard: ClipboardPage()
                    case .health: HealthPage()
                    }
                }
                .padding(28).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .id(store.s.language)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if store.s.glass, !solid { WindowGlass() } else { Color(nsColor: .windowBackgroundColor) } }
        .tint(Look.tint)
        .ignoresSafeArea()
    }
}

struct Card<V: View>: View {
    var title: String?
    @ViewBuilder var content: V
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.system(size: 15, weight: .semibold)) }
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        }
    }
}

struct Row<V: View>: View {
    var title: String
    var note: String?
    @ViewBuilder var control: V
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

private func toggle(_ title: String, _ note: String? = nil, _ value: Binding<Bool>) -> some View {
    Row(title: title, note: note) { Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch) }
}

private struct AccessBanner: View {
    @ObservedObject var access = Access.shared
    var body: some View {
        if !access.accessibility {
            HStack(spacing: 14) {
                Image(systemName: "hand.raised.fill").font(.system(size: 24))
                VStack(alignment: .leading, spacing: 3) {
                    Text(access.outdated ? tr("После обновления доступ нужно включить заново") : tr("Включи «Универсальный доступ»")).font(.system(size: 14, weight: .semibold))
                    Text(access.outdated ? tr("Переключатель может выглядеть включённым, но он от прошлой версии. Снегирь уберёт старую запись и перезапустится, останется включить новую.") : tr("Без него Снегирь не видит клавишу трекпада, не двигает окна и не нажимает ⌘V за тебя.")).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(access.outdated ? tr("Починить") : tr("Открыть настройки")) { access.fix() }.buttonStyle(.plain).padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(Look.onAccent)).foregroundStyle(Look.accent).font(.system(size: 13, weight: .semibold))
            }
            .padding(16).foregroundStyle(Look.onAccent)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Look.accent))
        }
    }
}

// MARK: - Pages

private struct HomePage: View {
    @ObservedObject var store = Store.shared
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        AccessBanner()
        Card {
            module(.pad, tr("Держи клавишу «\(store.s.trigger.title)», и трекпад станет пультом"), $store.s.pad)
            Divider()
            module(.notch, tr("Наведи курсор на чёлку: музыка, таймер, полка, заметки"), $store.s.notch)
            Divider()
            module(.windows, tr("⌃⌥ и стрелки расставляют окна, перетаскивание к краю тоже"), $store.s.windows)
            Divider()
            module(.clipboard, tr("Дважды нажми ⌘ или нажми ⌃⌘V, чтобы открыть историю"), $store.s.clipboard)
        }
        Card {
            toggle(tr("Стекло"), tr("Полупрозрачные чёлка, трекпад, буфер и это окно. Выключи, если Mac тормозит."), $store.s.glass)
            Divider()
            toggle(tr("Своя шкала для клавиш"), tr("Кнопки громкости и яркости показывают шкалу Снегиря вместо системной."), $store.s.levelKeys)
            Divider()
            toggle(tr("Запускать при входе"), loginNote, Binding(get: { login == .enabled || login == .requiresApproval }, set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    loginError = nil
                } catch { loginError = tr("Не получилось: \(error.localizedDescription)") }
                login = SMAppService.mainApp.status
                // macOS lets the person turn it down, and then only they can turn it back on.
                if login == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }))
            Divider()
            Row(title: tr("Язык"), note: nil) {
                Picker(tr("Язык"), selection: $store.s.language) {
                    Text(tr("Как в системе")).tag("auto")
                    Divider()
                    ForEach(Language.all, id: \.self) { Text(Language.name($0)).tag($0) }
                }.labelsHidden().frame(width: 200)
            }
        }
    }

    private var loginNote: String {
        if let loginError { return loginError }
        if login == .requiresApproval { return tr("macOS ждёт разрешения: включи Снегирь в «Объектах входа».") }
        let home = Bundle.main.bundlePath
        return home.hasPrefix("/Applications/") || home.hasPrefix(NSHomeDirectory() + "/Applications/") ? tr("Включится само, когда войдёшь в Mac.") : tr("Сначала перенеси Снегирь в «Программы», иначе macOS может его потерять.")
    }

    private func module(_ p: Page, _ note: String, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 14) {
            Button { Router.shared.page = p } label: {
                HStack(spacing: 14) {
                    Image(systemName: p.icon).font(.system(size: 18, weight: .semibold)).foregroundStyle(on.wrappedValue ? Look.onAccent : .secondary).frame(width: 42, height: 42)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(on.wrappedValue ? Look.accent : .primary.opacity(0.08)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.system(size: 15, weight: .semibold))
                        Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle(p.title, isOn: on).labelsHidden().toggleStyle(.switch)
        }
    }
}

struct ActPicker: View {
    @Binding var act: Act
    var body: some View {
        HStack(spacing: 8) {
            ActMenu(act: act, choose: { act = $0 }, pick: pick).frame(width: 230, height: 24)

            switch act {
            case .link(let v): TextField("example.com", text: Binding(get: { v }, set: { act = .link($0) })).frame(minWidth: 120)
            case .text(let v): TextField(tr("Текст"), text: Binding(get: { v }, set: { act = .text($0) })).frame(minWidth: 120)
            case .shortcut(let v): TextField(tr("Имя команды"), text: Binding(get: { v }, set: { act = .shortcut($0) })).frame(minWidth: 120)
            case .keys(let k): KeyRecorder(combo: k, needsModifier: false) { act = .keys($0) }
            default: EmptyView()
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func pick() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        if p.runModal() == .OK, let u = p.url { act = .open(u.path) }
    }
}

/// The menu is filled when it opens: a page with ten ready-made menus took a third of a second to appear.
private struct ActMenu: NSViewRepresentable {
    var act: Act
    var choose: (Act) -> Void
    var pick: () -> Void

    func makeCoordinator() -> Filler { Filler(self) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let b = NSPopUpButton(frame: .zero, pullsDown: true)
        b.setContentHuggingPriority(.defaultLow, for: .horizontal)
        b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        b.autoenablesItems = false
        b.addItem(withTitle: "")
        b.menu?.delegate = context.coordinator
        return b
    }
    /// Asking the button for its size again and again is what made the page slow.
    func sizeThatFits(_ p: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? { CGSize(width: 230, height: 24) }
    func updateNSView(_ b: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        guard let i = b.menu?.items.first, i.title != act.title || i.image == nil else { return }
        i.title = act.title
        i.image = NSImage(systemSymbolName: act.icon, accessibilityDescription: nil)
        b.synchronizeTitleAndSelectedItem()
    }

    final class Filler: NSObject, NSMenuDelegate {
        var parent: ActMenu
        init(_ p: ActMenu) { parent = p }
        private final class Box { let run: () -> Void; init(_ r: @escaping () -> Void) { run = r } }

        func menuNeedsUpdate(_ m: NSMenu) {
            while m.numberOfItems > 1 { m.removeItem(at: 1) }
            let p = parent
            func add(_ to: NSMenu, _ title: String, _ icon: String? = nil, _ run: @escaping () -> Void) {
                let i = NSMenuItem(title: title, action: #selector(fire(_:)), keyEquivalent: "")
                i.target = self
                i.representedObject = Box(run)
                if let icon { i.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
                to.addItem(i)
            }
            func sub(_ title: String) -> NSMenu {
                let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(title: title)
                i.submenu = s
                m.addItem(i)
                return s
            }
            add(m, tr("Ничего")) { p.choose(.none) }
            for g in Sys.groups { let s = sub(tr(name: g.0)); for x in g.1 { add(s, x.title, x.icon) { p.choose(.sys(x)) } } }
            let w = sub(tr("Расставить окно"))
            for x in Snap.allCases { add(w, x.title, x.icon) { p.choose(.snap(x)) } }
            m.addItem(.separator())
            add(m, tr("Открыть программу, файл или папку…")) { p.pick() }
            add(m, tr("Открыть ссылку")) { p.choose(.link("")) }
            add(m, tr("Нажать сочетание клавиш")) { p.choose(.keys(KeyCombo(key: 49, command: true))) }
            add(m, tr("Напечатать текст")) { p.choose(.text("")) }
            add(m, tr("Запустить быструю команду")) { p.choose(.shortcut("")) }
        }
        @objc private func fire(_ i: NSMenuItem) { (i.representedObject as? Box)?.run() }
    }
}

struct KeyRecorder: View {
    var combo: KeyCombo?
    var needsModifier = true
    var done: (KeyCombo) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button { monitor == nil ? begin() : end() } label: {
            Text(monitor != nil ? tr("Нажми клавиши…") : combo?.label ?? tr("Задать")).monospacedDigit().frame(minWidth: 92)
        }
        .onDisappear(perform: end)
    }

    private func begin() {
        Hotkeys.shared.set([]) // so that a shortcut in use can be recorded
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let m = e.modifierFlags
            if e.keyCode == 53, m.intersection([.command, .option, .control, .shift]).isEmpty { end(); return nil }
            let k = KeyCombo(key: Int(e.keyCode), command: m.contains(.command), option: m.contains(.option), control: m.contains(.control), shift: m.contains(.shift))
            guard !needsModifier || k.command || k.option || k.control else { NSSound.beep(); return nil }
            done(k)
            end()
            return nil
        }
    }

    private func end() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        AppDelegate.shared?.apply()
    }
}

private struct PadPage: View {
    @ObservedObject var store = Store.shared
    @State private var preview = PadState() // not observed here: only the picture follows the finger
    @State private var chosen = Store.shared.s.layouts.first?.id
    @State private var zone: Zone = .button(1)
    @State private var teaching = false

    private var index: Int { store.s.layouts.firstIndex { $0.id == chosen } ?? 0 }
    private var layout: Binding<Layout> { Binding(get: { store.s.layouts[index] }, set: { store.s.layouts[index] = $0 }) }

    var body: some View {
        AccessBanner()
        Card {
            Row(title: tr("Клавиша"), note: tr("Держи её, и трекпад станет пультом. Отпусти, и он снова обычный.")) {
                Picker(tr("Клавиша"), selection: $store.s.trigger) { ForEach(Trigger.allCases, id: \.self) { Text($0.title).tag($0) } }.labelsHidden().frame(width: 200)
            }
            Divider()
            toggle(tr("Показывать трекпад на экране"), nil, $store.s.showPad)
            Divider()
            toggle(tr("Вибрация"), tr("Лёгкие толчки под пальцем: каждые 5 %, у края шкалы и когда сработало действие."), $store.s.haptics)
            Divider()
            ProbeRow()
        }

        HStack {
            Picker(tr("Раскладка"), selection: Binding(get: { store.s.layouts[index].id }, set: { chosen = $0 })) {
                ForEach(store.s.layouts) { Text(tr(name: $0.name)).tag($0.id) }
            }.fixedSize()
            Button(tr("Добавить для программы…"), action: addApp)
            if layout.wrappedValue.bundleID != nil { Button(tr("Удалить"), role: .destructive) { let i = index; chosen = store.s.layouts[0].id; store.s.layouts.remove(at: i) } }
        }

        HStack(alignment: .top, spacing: 24) {
            PadView(state: preview, glass: false).frame(width: 380, height: 237).overlay(alignment: .topLeading) { hits }
            VStack(alignment: .leading, spacing: 14) { editor }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: sync)
        .onChange(of: layout.wrappedValue) { sync() }
        .onChange(of: zone) { sync() }
        .onReceive(Probe.shared.finger) { preview.finger = $0; preview.commit() }

        Card(title: tr("Фигуры")) {
            LazyVStack(alignment: .leading, spacing: 12) { ForEach(store.allShapes) { s in
                HStack(spacing: 14) {
                    ShapePicture(points: s.samples.first ?? []).frame(width: 34, height: 34)
                    Text(tr(name: s.name))
                    Spacer()
                    ActPicker(act: Binding(get: { layout.wrappedValue.shapes[s.id] ?? .none }, set: { layout.wrappedValue.shapes[s.id] = $0 }))
                    if store.s.shapes.contains(where: { $0.id == s.id }) {
                        Button { remove(s) } label: { Image(systemName: "trash") }.accessibilityLabel(tr("Удалить фигуру"))
                    }
                }
                Divider()
            } }
            Button(tr("Научить новой фигуре…")) { teaching = true }
        }
        .sheet(isPresented: $teaching) { TeachSheet() }
    }

    private var hits: some View {
        let l = layout.wrappedValue, w = 380.0, h = 237.0, side = w * PadShape.edge
        return ZStack(alignment: .topLeading) {
            hit(.left, 0, 0, side, h)
            hit(.right, w - side, 0, side, h)
            ForEach(l.buttons.indices, id: \.self) { i in
                let (a, b) = PadShape.inner(l), each = w * (b - a) / Double(l.buttons.count)
                hit(.button(i), w * a + each * Double(i), 0, each, h * PadShape.top)
            }
            hit(.bottom, side, h * (1 - PadShape.bottom), w - 2 * side, h * PadShape.bottom)
        }
    }

    private func hit(_ z: Zone, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> some View {
        Color.clear.contentShape(Rectangle()).frame(width: w, height: h).offset(x: x, y: y).onTapGesture { zone = z }
    }

    @ViewBuilder private var editor: some View {
        switch zone {
        case .left: sliderPicker(tr("Левый край"), layout.left)
        case .right: sliderPicker(tr("Правый край"), layout.right)
        case .bottom, .middle: sliderPicker(tr("Нижний край"), layout.bottom)
        case .button(let i):
            if layout.wrappedValue.buttons.indices.contains(i) {
                Text(tr("Кнопка \(i + 1)")).font(.system(size: 15, weight: .semibold))
                ActPicker(act: Binding(get: { layout.wrappedValue.buttons.indices.contains(i) ? layout.wrappedValue.buttons[i] : .none },
                                       set: { if layout.wrappedValue.buttons.indices.contains(i) { layout.wrappedValue.buttons[i] = $0 } }))
            }
        }
        Stepper(tr("Кнопок сверху: \(layout.wrappedValue.buttons.count)"), value: Binding(get: { layout.wrappedValue.buttons.count }, set: { n in
            var b = layout.wrappedValue.buttons
            while b.count < n { b.append(.none) }
            layout.wrappedValue.buttons = Array(b.prefix(n))
            if case .button(let i) = zone, i >= n { zone = n > 0 ? .button(n - 1) : .left }
        }), in: 0...8)
        Button(tr("Настроить нижний край")) { zone = .bottom }
        Text(tr("Нажми на часть трекпада, чтобы её изменить. Жесты двумя пальцами работают как обычно.")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func sliderPicker(_ title: String, _ value: Binding<Slider>) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold))
        Picker(title, selection: value) { ForEach(Slider.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) } }.labelsHidden().frame(width: 230, alignment: .leading)
    }

    private func sync() {
        preview.layout = layout.wrappedValue
        preview.zone = zone
        preview.levels = [.volume: 0.6, .brightness: 0.75]
        preview.commit()
    }

    private func addApp() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        guard p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier else { return }
        if let old = store.s.layouts.first(where: { $0.bundleID == id }) { chosen = old.id; return }
        var l = store.s.layouts[0]
        l.id = UUID(); l.bundleID = id
        l.name = FileManager.default.displayName(atPath: u.path)
        store.s.layouts.append(l)
        chosen = l.id
    }

    private func remove(_ s: Shape) {
        store.s.shapes.removeAll { $0.id == s.id }
        for i in store.s.layouts.indices { store.s.layouts[i].shapes[s.id] = nil }
    }
}

struct ShapePicture: View {
    var points: [CGPoint]
    var body: some View {
        GeometryReader { g in
            let xs = points.map(\.x), ys = points.map(\.y)
            let x0 = xs.min() ?? 0, y0 = ys.min() ?? 0, w = (xs.max() ?? 1) - x0, h = (ys.max() ?? 1) - y0
            let k = min(g.size.width, g.size.height) * 0.72 / max(w, h, 0.001)
            let q = points.map { CGPoint(x: g.size.width / 2 + ($0.x - x0 - w / 2) * k, y: g.size.height / 2 - ($0.y - y0 - h / 2) * k) }
            Path { $0.addLines(q) }.stroke(Look.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let f = q.first { Circle().fill(.primary).frame(width: 6, height: 6).position(f) }
        }
    }
}

private struct TeachSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var samples: [[CGPoint]] = []
    @State private var stroke: [CGPoint] = []
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Новая фигура")).font(.system(size: 20, weight: .bold))
            Text(samples.count < 3 ? tr("Нарисуй её одной линией, осталось раз: \(3 - samples.count)") : tr("Готово. Дай ей имя и сохрани.")).foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Look.night)
                .overlay {
                    ForEach(Array(samples.enumerated()), id: \.offset) { _, s in Path { $0.addLines(s.map { CGPoint(x: $0.x, y: -$0.y) }) }.stroke(Look.fog.opacity(0.35), lineWidth: 5) }
                    Path { $0.addLines(stroke) }.stroke(Look.pearl, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 440, height: 275).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .gesture(DragGesture(minimumDistance: 0).onChanged { stroke.append($0.location) }.onEnded { _ in add() })
            if let problem { Text(problem).font(.system(size: 13)).foregroundStyle(Look.accent) }
            HStack {
                TextField(tr("Имя"), text: $name).textFieldStyle(.roundedBorder).frame(width: 180)
                Spacer()
                Button(tr("Заново")) { samples = []; problem = nil }.disabled(samples.isEmpty)
                Button(tr("Отменить")) { dismiss() }
                Button(tr("Сохранить")) {
                    Store.shared.s.shapes.append(Shape(id: UUID().uuidString, name: name.isEmpty ? tr("Моя фигура") : name, samples: samples))
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(samples.count < 3)
            }
        }
        .padding(24).frame(width: 488).tint(Look.tint)
    }

    private func add() {
        defer { stroke = [] }
        guard samples.count < 3 else { return }
        let s = stroke.map { CGPoint(x: $0.x, y: -$0.y) } // y points up, as on the trackpad
        guard Recognizer.length(s) > 60, let v = Recognizer.vector(s) else { problem = tr("Слишком коротко, нарисуй крупнее."); return }
        if let first = samples.first.flatMap(Recognizer.vector), Recognizer.similarity(first, v) < 0.85 { problem = tr("Не похоже на прошлый раз. Повтори так же, с того же конца."); return }
        if samples.isEmpty, let twin = Recognizer.match(s, in: Store.shared.allShapes) { problem = tr("Это почти «\(tr(name: twin.shape.name))». Нарисуй что-то другое."); return }
        problem = nil
        samples.append(s)
    }
}

private struct ProbeRow: View {
    @ObservedObject var probe = Probe.shared
    @ObservedObject var store = Store.shared
    @ObservedObject var access = Access.shared
    var body: some View {
        Row(title: tr("Проверка"), note: hint) {
            HStack(spacing: 14) {
                light(tr("Клавиша"), probe.down)
                light(tr("Палец"), probe.touching)
            }
        }
        .onAppear { probe.watching = true }
        .onDisappear { probe.touch(nil); probe.watching = false }
    }
    private var hint: String {
        if !access.accessibility { return tr("Сначала включи «Универсальный доступ».") }
        if probe.otherSide { return tr("Это клавиша с другой стороны. Нужна: \(store.s.trigger.title).") }
        if probe.down, probe.touching { return tr("Всё работает: рисуй, веди по краю, нажимай кнопки.") }
        return probe.down ? tr("Клавиша видна. Теперь коснись трекпада одним пальцем.") : tr("Зажми клавишу «\(store.s.trigger.title)» и коснись трекпада.")
    }
    private func light(_ t: String, _ on: Bool) -> some View {
        HStack(spacing: 6) { Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Look.accent : .secondary); Text(t) }
    }
}

private struct NotchPage: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), tr("На экране без чёлки её место в середине строки меню."), $store.s.notch)
            Divider()
            toggle(tr("Открывать наведением"), tr("Иначе открывается щелчком."), $store.s.notchHover)
            Divider()
            toggle(tr("Показывать события по бокам"), tr("Музыка, таймер, зарядка, громкость с трекпада."), $store.s.notchLive)
            Divider()
            toggle(tr("Уведомления в чёлке"), tr("Вместо баннера в углу. Под мышкой открывается карточка. В Центре уведомлений всё остаётся. Предупреждения с кнопками по-прежнему показывает macOS."), $store.s.notices)
            if store.s.notices {
                Divider()
                toggle(tr("Сразу показывать текст"), tr("Чёлка сама чуть опускается, и текст видно без мышки. Иначе приходит только строчка."), $store.s.noticeText)
            }
        }
        CalendarCard()
        Card(title: tr("Внутри")) {
            ForEach(NotchTab.allCases, id: \.self) { t in
                HStack(spacing: 12) {
                    Image(systemName: t.icon).foregroundStyle(Look.accent).frame(width: 24)
                    Text(t.title)
                    Spacer()
                    Text(note(t)).foregroundStyle(.secondary).font(.system(size: 13))
                }
            }
        }
    }
    private func note(_ t: NotchTab) -> String {
        switch t {
        case .home: tr("Трек из любой программы, дата и встречи")
        case .notices: tr("Последние 30, на диск не пишутся")
        case .timer: tr("От 1 минуты до 3 часов, со звуком")
        case .shelf: tr("Поднеси файлы к чёлке: на полку или сразу в AirDrop")
        case .notes: tr("Сохраняются сами")
        case .clips: tr("Последние копии, щелчок копирует снова")
        }
    }
}

private struct CalendarCard: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var agenda = Agenda.shared
    var body: some View {
        Card {
            toggle(tr("Встречи из календаря"), tr("Ближайшие две рядом с датой. За 10 минут до начала чёлка показывает, сколько осталось."), $store.s.calendar)
            if store.s.calendar, !agenda.allowed {
                Divider()
                Row(title: tr("Нужен доступ к календарю"), note: tr("Снегирь только читает его и никуда не отправляет.")) { Button(tr("Разрешить")) { agenda.ask() } }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in agenda.check(store.s.notch && store.s.calendar) }
    }
}

private struct WindowsPage: View {
    @ObservedObject var store = Store.shared
    private var systemTiling: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "EnableTilingByEdgeDrag") as? Bool ?? true
    }
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), nil, $store.s.windows)
            Divider()
            toggle(tr("Перетаскивать к краям"), tr("Верхний край разворачивает, бока делят пополам, углы дают четверть."), $store.s.dragSnap)
            if store.s.dragSnap, systemTiling, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 {
                HStack {
                    Text(tr("В macOS тоже включена раскладка у краёв. Две сразу мешают друг другу: выключи системную в разделе «Рабочий стол и Dock».")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(tr("Открыть")) { Access.shared.openPane("com.apple.Desktop-Settings.extension") }
                }
            }
            Divider()
            toggle(tr("Двигать за любое место с ⌃⌥"), tr("Левая кнопка двигает, правая меняет размер."), $store.s.dragAnywhere)
            Divider()
            Row(title: tr("Отступ между окнами"), note: nil) {
                HStack { SwiftUI.Slider(value: $store.s.gap, in: 0...24, step: 2).frame(width: 160); Text("\(Int(store.s.gap))").monospacedDigit().frame(width: 24) }
            }
        }
        Card(title: tr("Сочетания")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible())], spacing: 10) {
                ForEach(Snap.allCases, id: \.self) { s in
                    HStack {
                        Image(systemName: s.icon).foregroundStyle(Look.accent).frame(width: 24)
                        Text(s.title).lineLimit(1)
                        Spacer()
                        KeyRecorder(combo: store.s.hotkeys[s]) { k in
                            for (other, used) in store.s.hotkeys where used == k { store.s.hotkeys[other] = nil }
                            store.s.hotkeys[s] = k
                        }
                    }
                }
            }
            if !Hotkeys.shared.failed.isEmpty {
                Text(tr("Заняты другой программой: ") + Hotkeys.shared.failed.map(\.label).joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Look.accent)
            }
            Divider()
            HStack {
                Text(tr("Нажми половину ещё раз, и окно займёт две трети, затем треть.")).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Вернуть как было")) { store.s.hotkeys = Snap.defaultHotkeys }
            }
        }
    }
}

private struct HealthPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var health = Health.shared
    @State private var copied = false
    var body: some View {
        let n = health.now, f = Health.number
        VStack(alignment: .leading, spacing: 20) {
            Card(title: tr("Снегирь")) {
                row(tr("Кадры в секунду"), health.missed == 0 ? tr("Ни одного пропуска") : tr("Пропущено за всё время: \(health.missed)"), "\(Int(n.fps.rounded()))", health.frames, 60)
                Divider()
                row(tr("Процессор"), tr("Больше всего: \(f(health.worstCPU)) %"), "\(f(n.cpu)) %", health.work, 100)
                Divider()
                row(tr("Задержка клавиш и мыши"), n.delay == nil ? tr("Щёлкни мышкой или нажми ⌘, чтобы измерить.") : tr("Худшая: \(f(health.worstDelay)) мс"), n.delay.map { tr("\(f($0)) мс") } ?? tr("нет"))
                Divider()
                row(tr("Память"), nil, tr("\(Int(n.memory)) МБ"))
            }
            Card(title: tr("Весь Mac")) {
                row(tr("Задач в очереди"), n.load > Double(health.cores) ? tr("Больше, чем ядер (\(health.cores)): тормозить может сам Mac.") : tr("Ядер \(health.cores), запас есть."), f(n.load))
                Divider()
                row(tr("Нагрев"), nil, health.heat)
            }
            Card(title: tr("Журнал разработчика")) {
                Row(title: tr("Вести журнал"), note: tr("Целый день пишет в файл нагрузку, время работы функций и место каждого зависания. Без текстов и названий программ, хранит неделю, никуда не отправляет.")) {
                    Toggle(tr("Вести журнал"), isOn: $store.s.journal).labelsHidden().toggleStyle(.switch)
                }
                if Journal.running {
                    let j = Journal.now, own = j.freezes.filter(\.ours).count
                    Divider()
                    row(tr("Зависания"), j.freezes.last.map { tr("Последнее в \($0.date.formatted(date: .omitted, time: .standard)). Из-за Снегиря: \(own)") } ?? tr("Пока ни одного"), "\(j.freezes.count)")
                    if let slow = j.counts.max(by: { $0.value.worst < $1.value.worst }), slow.value.worst > 0 {
                        Divider()
                        row(tr("Самая долгая функция"), slow.key, tr("\(f(slow.value.worst * 1000)) мс"))
                    }
                    Divider()
                    Row(title: tr("Файл журнала"), note: nil) { Button(tr("Показать")) { NSWorkspace.shared.activateFileViewerSelecting([Journal.today]) } }
                }
            }
            HStack(spacing: 14) {
                Button(copied ? tr("Скопировано") : tr("Скопировать отчёт")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(health.report, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                Text(store.s.journal ? tr("Отчёт включает и журнал.") : tr("Замеры идут, только пока открыта эта страница.")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .onAppear { health.start() }
        .onDisappear { health.stop() }
    }

    private func row(_ title: String, _ note: String?, _ value: String, _ line: [Double]? = nil, _ top: Double = 1) -> some View {
        Row(title: title, note: note) {
            if let line { Spark(values: line, top: top) }
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit().frame(minWidth: 62, alignment: .trailing)
        }
    }
}

private struct ClipboardPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var clips = ClipStore.shared
    @State private var sure = false
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), nil, $store.s.clipboard)
            Divider()
            toggle(tr("Открывать двойным ⌘"), tr("⌃⌘V работает всегда."), $store.s.doubleCommand)
            Divider()
            Row(title: tr("Хранить копий"), note: tr("Закреплённые не считаются.")) {
                Picker(tr("Хранить копий"), selection: $store.s.historyLimit) { ForEach([50, 100, 200, 500], id: \.self) { Text("\($0)").tag($0) } }.labelsHidden().frame(width: 90)
            }
            Divider()
            toggle(tr("Искать текст на картинках"), tr("Mac читает его сам, без интернета. ⇧↩ вставляет только текст."), $store.s.readImages)
            Divider()
            toggle(tr("Пауза"), tr("Пока включена, ничего не запоминается."), $clips.paused)
        }
        if Access.shared.clipboardNeedsAllowing {
            Card {
                Row(title: tr("macOS спрашивает о каждом чтении буфера"), note: tr("Разреши Снегирю «Вставку из других программ» в разделе «Конфиденциальность».")) {
                    Button(tr("Открыть")) { Access.shared.openPane("com.apple.preference.security?Privacy_Pasteboard") }
                }
            }
        }
        Card(title: tr("Личное")) {
            Text(tr("История лежит только на этом Mac, в папке, открытой лишь твоей учётной записи. Она не зашифрована. Пароли из менеджеров паролей и номера карт не сохраняются.")).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            Button(tr("Очистить историю…"), role: .destructive) { sure = true }.disabled(clips.items.isEmpty)
                .confirmationDialog(tr("Удалить всю историю, кроме закреплённого?"), isPresented: $sure) { Button(tr("Удалить"), role: .destructive) { clips.clear() } }
        }
    }
}
