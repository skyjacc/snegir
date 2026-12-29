// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox

// MARK: - Actions

enum Sys: String, Codable, CaseIterable {
    case playPause, next, previous, volumeUp, volumeDown, mute
    case brightnessUp, brightnessDown, sleepDisplay, lock, shotArea, shotScreen
    case missionControl, appWindows, showDesktop, spotlight
    case copy, paste, cut, undo, redo, selectAll
    case newTab, closeTab, nextTab, previousTab, minimize, fullscreen
    case clipboard, keepAwake

    var title: String {
        switch self {
        case .playPause: tr("Играть или пауза")
        case .next: tr("Следующий трек")
        case .previous: tr("Предыдущий трек")
        case .volumeUp: tr("Громче")
        case .volumeDown: tr("Тише")
        case .mute: tr("Без звука")
        case .brightnessUp: tr("Ярче")
        case .brightnessDown: tr("Темнее")
        case .sleepDisplay: tr("Погасить экран")
        case .lock: tr("Заблокировать Mac")
        case .shotArea: tr("Снимок области")
        case .shotScreen: tr("Снимок экрана")
        case .missionControl: "Mission Control"
        case .appWindows: tr("Окна программы")
        case .showDesktop: tr("Показать рабочий стол")
        case .spotlight: "Spotlight"
        case .copy: tr("Скопировать")
        case .paste: tr("Вставить")
        case .cut: tr("Вырезать")
        case .undo: tr("Отменить")
        case .redo: tr("Повторить")
        case .selectAll: tr("Выделить всё")
        case .newTab: tr("Новая вкладка")
        case .closeTab: tr("Закрыть вкладку")
        case .nextTab: tr("Следующая вкладка")
        case .previousTab: tr("Предыдущая вкладка")
        case .minimize: tr("Свернуть окно")
        case .fullscreen: tr("Во весь экран")
        case .clipboard: tr("История буфера")
        case .keepAwake: tr("Не давать Mac уснуть")
        }
    }

    var icon: String {
        switch self {
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .previous: "backward.fill"
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .mute: "speaker.slash.fill"
        case .brightnessUp: "sun.max.fill"
        case .brightnessDown: "sun.min.fill"
        case .sleepDisplay: "moon.fill"
        case .lock: "lock.fill"
        case .shotArea: "crop"
        case .shotScreen: "camera.viewfinder"
        case .missionControl: "rectangle.3.group"
        case .appWindows: "macwindow.on.rectangle"
        case .showDesktop: "menubar.dock.rectangle"
        case .spotlight: "magnifyingglass"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .cut: "scissors"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .selectAll: "selection.pin.in.out"
        case .newTab: "plus.square"
        case .closeTab: "xmark.square"
        case .nextTab: "arrow.right.square"
        case .previousTab: "arrow.left.square"
        case .minimize: "minus.square"
        case .fullscreen: "arrow.up.left.and.arrow.down.right"
        case .clipboard: "list.clipboard"
        case .keepAwake: "cup.and.saucer.fill"
        }
    }

    static let groups: [(String, [Sys])] = [
        ("Музыка и звук", [.playPause, .next, .previous, .volumeUp, .volumeDown, .mute]),
        ("Экран", [.brightnessUp, .brightnessDown, .sleepDisplay, .lock, .shotArea, .shotScreen, .keepAwake]),
        ("Навигация", [.missionControl, .appWindows, .showDesktop, .spotlight, .clipboard]),
        ("Правка", [.copy, .paste, .cut, .undo, .redo, .selectAll]),
        ("Вкладки и окно", [.newTab, .closeTab, .nextTab, .previousTab, .minimize, .fullscreen]),
    ]
}

struct KeyCombo: Codable, Hashable {
    static let history = KeyCombo(key: kVK_ANSI_V, command: true, control: true)
    var key: Int
    var command = false, option = false, control = false, shift = false

    var flags: CGEventFlags {
        var f: CGEventFlags = []
        if command { f.insert(.maskCommand) }
        if option { f.insert(.maskAlternate) }
        if control { f.insert(.maskControl) }
        if shift { f.insert(.maskShift) }
        return f
    }

    var carbon: UInt32 {
        UInt32((command ? cmdKey : 0) | (option ? optionKey : 0) | (control ? controlKey : 0) | (shift ? shiftKey : 0))
    }

    var label: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + KeyCombo.name(key)
    }

    static func name(_ key: Int) -> String {
        let names: [Int: String] = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Return: "↩", kVK_Delete: "⌫", kVK_Space: tr("Пробел"), kVK_Tab: "⇥", kVK_Escape: "⎋",
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
            kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        return names[key] ?? "№\(key)"
    }
}

enum Act: Codable, Hashable {
    case none
    case sys(Sys)
    case snap(Snap)
    case open(String)       // path of an app, file or folder
    case link(String)
    case keys(KeyCombo)
    case text(String)
    case shortcut(String)   // name of a Shortcuts shortcut

    var title: String {
        switch self {
        case .none: tr("Ничего")
        case .sys(let s): s.title
        case .snap(let s): s.title
        case .open(let p): p.isEmpty ? tr("Открыть файл") : FileManager.default.displayName(atPath: p)
        case .link(let u): u.isEmpty ? tr("Открыть ссылку") : u
        case .keys(let k): k.label
        case .text(let t): t.isEmpty ? tr("Напечатать текст") : "«\(t.prefix(18))»"
        case .shortcut(let n): n.isEmpty ? tr("Быстрая команда") : n
        }
    }

    var icon: String {
        switch self {
        case .none: "circle.dashed"
        case .sys(let s): s.icon
        case .snap(let s): s.icon
        case .open: "arrow.up.forward.app"
        case .link: "link"
        case .keys: "command"
        case .text: "text.cursor"
        case .shortcut: "square.2.layers.3d"
        }
    }
}

enum Slider: String, Codable, CaseIterable {
    case none, volume, brightness, scroll, zoom, tabs, desktops, undo, keyboardLight

    var title: String {
        switch self {
        case .none: tr("Выключено")
        case .volume: tr("Громкость")
        case .brightness: tr("Яркость")
        case .scroll: tr("Прокрутка")
        case .zoom: tr("Масштаб")
        case .tabs: tr("Вкладки")
        case .desktops: tr("Рабочие столы")
        case .undo: tr("Отмена и повтор")
        case .keyboardLight: tr("Подсветка клавиш")
        }
    }

    var icon: String {
        switch self {
        case .none: "circle.dashed"
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        case .scroll: "arrow.up.and.down"
        case .zoom: "plus.magnifyingglass"
        case .tabs: "rectangle.stack"
        case .desktops: "rectangle.split.3x1"
        case .undo: "arrow.uturn.backward"
        case .keyboardLight: "light.max"
        }
    }

    /// Volume and brightness have a level to show; the rest move in steps.
    var hasLevel: Bool { self == .volume || self == .brightness }
}

// MARK: - Trackpad layouts

struct Layout: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var bundleID: String?
    var left: Slider = .brightness
    var right: Slider = .volume
    var bottom: Slider = .none
    var buttons: [Act] = [.sys(.previous), .sys(.playPause), .sys(.next)]
    /// Shape id to action.
    var shapes: [String: Act] = [:]

    static let standard = Layout(name: "Везде", shapes: [
        "circle": .sys(.missionControl),
        "check": .sys(.clipboard),
        "caret": .sys(.showDesktop),
        "z": .sys(.undo),
        "right": .snap(.right),
        "left": .snap(.left),
    ])
}

enum Trigger: String, Codable, CaseIterable {
    case rightCommand, rightOption, rightControl, rightShift, leftCommand, leftOption, leftControl, fn

    var title: String {
        switch self {
        case .rightCommand: tr("Правый ⌘ Command")
        case .rightOption: tr("Правый ⌥ Option")
        case .rightControl: tr("Правый ⌃ Control")
        case .rightShift: tr("Правый ⇧ Shift")
        case .leftCommand: tr("Левый ⌘ Command")
        case .leftOption: tr("Левый ⌥ Option")
        case .leftControl: tr("Левый ⌃ Control")
        case .fn: "fn"
        }
    }

    /// Device-dependent bit that tells left and right modifiers apart.
    var bit: UInt64 {
        switch self {
        case .rightCommand: 0x10
        case .leftCommand: 0x08
        case .rightOption: 0x40
        case .leftOption: 0x20
        case .rightControl: 0x2000
        case .leftControl: 0x01
        case .rightShift: 0x04
        case .fn: 0x800000
        }
    }

    var mask: CGEventFlags {
        switch self {
        case .rightCommand, .leftCommand: .maskCommand
        case .rightOption, .leftOption: .maskAlternate
        case .rightControl, .leftControl: .maskControl
        case .rightShift: .maskShift
        case .fn: .maskSecondaryFn
        }
    }
}

// MARK: - Settings

struct Settings: Codable {
    var pad = true, notch = true, windows = true, clipboard = true
    var needsInput: Bool { pad || windows || (clipboard && (doubleCommand || copyScreenshots)) || levelKeys }
    var glass = true
    var colors = ColorPreferences()
    var language = "auto"
    var levelKeys = true
    var automaticUpdates = true
    var journal = false                 // for whoever works on Snegir

    var trigger: Trigger = .rightCommand
    var showPad = true
    var haptics = true
    var layouts: [Layout] = [.standard]
    var shapes: [Shape] = []            // shapes the user has taught

    var notchHover = true
    var notchHoverMilliseconds = 90
    var notchLive = true
    var notices = true
    var noticeText = true               // the notch comes down by itself to show the text
    var calendar = true
    var notes = ""
    var shelf: [String] = []

    var gap = 0.0
    var dragSnap = true
    var dragAnywhere = true
    var hotkeys: [Snap: KeyCombo] = Snap.defaultHotkeys

    var doubleCommand = true
    var copyScreenshots = true
    var historyLimit = 200
    var historyPause: HistoryPause?
    var readImages = true
}

/// Settings that require restarting a service or refreshing registered shortcuts.
/// Notes, shelf contents and appearance are observed directly by their views.
struct RuntimeSettings: Equatable {
    let input: Gate.Rules
    let hotkeys: [Snap: KeyCombo]
    let notch, clipboard, levelKeys, journal, notices, calendar, readImages: Bool
    let language: String

    init(_ s: Settings) {
        input = Gate.Rules(s)
        hotkeys = s.windows ? s.hotkeys : [:]
        notch = s.notch
        clipboard = s.clipboard
        levelKeys = s.levelKeys
        journal = s.journal
        notices = s.notices
        calendar = s.notch && s.calendar
        readImages = s.clipboard && s.readImages
        language = s.language
    }
}

struct HistoryPause: Codable, Equatable {
    /// A pause without a deadline lasts until the user explicitly resumes.
    var until: Date?
    func expired(at now: Date) -> Bool { until.map { $0 <= now } ?? false }
}

final class Store: ObservableObject {
    static let shared = Store()

    @Published var s: Settings {
        didSet {
            if s.language != oldValue.language { Language.use(s.language) }
            if s.colors != oldValue.colors { Colors.shared.apply(s.colors) }
            scheduleSave()
        }
    }
    var onChange: (() -> Void)?

    static let folder: URL = {
        // Demo screens and tests both write settings, clipboard history and journals.
        if let temporary = TemporaryProfile.current { return temporary }
        let base = ProcessInfo.processInfo.environment["SNEGIR_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Snegir")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return base
    }()

    private let file = Store.folder.appendingPathComponent("settings.json")
    private var pending: DispatchWorkItem?
    private var applied: RuntimeSettings?

    private init() {
        if let data = try? Data(contentsOf: file) {
            if let saved = Store.decode(data) {
                s = saved
            } else {
                // Keep an unreadable file instead of overwriting it.
                let backup = file.deletingPathExtension().appendingPathExtension("broken.json")
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.moveItem(at: file, to: backup)
                s = Settings()
            }
        } else {
            s = Settings()
        }
        applied = RuntimeSettings(s)
        if s.colors.mode != .mono { Colors.shared.apply(s.colors) }
        Language.use(ProcessInfo.processInfo.environment["SNEGIR_LANG"] ?? s.language)
    }

    /// Settings added in a newer version keep their defaults when an older file is read.
    static func decode(_ data: Data) -> Settings? {
        guard let defaults = try? JSONEncoder().encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        merged.merge(saved) { $1 }
        // Whoever used Snegir before it learned other languages keeps the Russian they know.
        if saved["language"] == nil { merged["language"] = "ru" }
        guard let all = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: all)
    }

    private func scheduleSave() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            self.save()
            let next = RuntimeSettings(self.s)
            guard next != self.applied else { return }
            self.applied = next
            self.onChange?()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func layout(for bundleID: String?) -> Layout {
        s.layouts.first { $0.bundleID != nil && $0.bundleID == bundleID } ?? s.layouts.first ?? .standard
    }

    var allShapes: [Shape] { Shape.builtin + s.shapes }
}
