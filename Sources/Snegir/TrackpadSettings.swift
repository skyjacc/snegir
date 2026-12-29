// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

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
    @ViewState private var monitor: Any?
    @ViewState private var owner = UUID()
    @ObservedObject private var hotkeys = Hotkeys.shared

    var body: some View {
        Button { monitor == nil ? begin() : end() } label: {
            Text(monitor != nil ? tr("Нажми клавиши…") : combo?.label ?? tr("Задать")).monospacedDigit().frame(minWidth: 92)
        }
        .onDisappear(perform: end)
        .onChange(of: hotkeys.recording) { if hotkeys.recording != owner { end() } }
    }

    private func begin() {
        hotkeys.beginRecording(owner)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard hotkeys.recording == owner else { return e }
            let m = e.modifierFlags
            if e.keyCode == 53, m.intersection([.command, .option, .control, .shift]).isEmpty { end(); return nil }
            let k = KeyCombo(key: Int(e.keyCode), command: m.contains(.command), option: m.contains(.option), control: m.contains(.control), shift: m.contains(.shift))
            guard !needsModifier || k.command || k.option || k.control else { NSSound.beep(); return nil }
            done(k)
            AppDelegate.shared?.applyShortcuts()
            end()
            return nil
        }
        if monitor == nil { hotkeys.endRecording(owner) }
    }

    private func end() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        hotkeys.endRecording(owner)
    }
}

struct PadPage: View {
    @ObservedObject var store = Store.shared
    @ViewState private var preview = PadState() // not observed here: only the picture follows the finger
    @ViewState private var chosen = Store.shared.s.layouts.first?.id
    @ViewState private var zone: Zone = .button(1)
    @ViewState private var teaching = false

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
    @ThemePalette private var palette
    var points: [CGPoint]
    var body: some View {
        GeometryReader { g in
            let xs = points.map(\.x), ys = points.map(\.y)
            let x0 = xs.min() ?? 0, y0 = ys.min() ?? 0, w = (xs.max() ?? 1) - x0, h = (ys.max() ?? 1) - y0
            let k = min(g.size.width, g.size.height) * 0.72 / max(w, h, 0.001)
            let q = points.map { CGPoint(x: g.size.width / 2 + ($0.x - x0 - w / 2) * k, y: g.size.height / 2 - ($0.y - y0 - h / 2) * k) }
            Path { $0.addLines(q) }.stroke(palette[.navigation].mark, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let f = q.first { Circle().fill(.primary).frame(width: 6, height: 6).position(f) }
        }
    }
}

private struct TeachSheet: View {
    @ThemePalette private var palette
    @Environment(\.dismiss) private var dismiss
    @ViewState private var name = ""
    @ViewState private var samples: [[CGPoint]] = []
    @ViewState private var stroke: [CGPoint] = []
    @ViewState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Новая фигура")).font(.system(size: 20, weight: .bold))
            Text(samples.count < 3 ? tr("Нарисуй её одной линией, осталось раз: \(3 - samples.count)") : tr("Готово. Дай ей имя и сохрани.")).foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Look.night)
                .overlay {
                    ForEach(Array(samples.enumerated()), id: \.offset) { _, s in Path { $0.addLines(s.map { CGPoint(x: $0.x, y: -$0.y) }) }.stroke(Look.fog.opacity(0.35), lineWidth: 5) }
                    Path { $0.addLines(stroke) }.stroke(palette[.trackpad].mark, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 440, height: 275).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .gesture(DragGesture(minimumDistance: 0).onChanged { stroke.append($0.location) }.onEnded { _ in add() })
            if let problem { Text(problem).font(.system(size: 13)).foregroundStyle(palette[.navigation].mark) }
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
        .padding(24).frame(width: 488).tint(palette.mode == .mono ? Look.tint : palette[.navigation].mark)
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
    @ThemePalette private var palette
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
        if !access.accessibility { return Access.appControls ? tr("Для глобальных жестов нужен общий доступ к управлению Mac.") : tr("Сначала включи «Универсальный доступ».") }
        if probe.otherSide { return tr("Это клавиша с другой стороны. Нужна: \(store.s.trigger.title).") }
        if probe.down, probe.touching { return tr("Всё работает: рисуй, веди по краю, нажимай кнопки.") }
        return probe.down ? tr("Клавиша видна. Теперь коснись трекпада одним пальцем.") : tr("Зажми клавишу «\(store.s.trigger.title)» и коснись трекпада.")
    }
    private func light(_ t: String, _ on: Bool) -> some View {
        HStack(spacing: 6) { Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? palette[.navigation].mark : .secondary); Text(t) }
    }
}
