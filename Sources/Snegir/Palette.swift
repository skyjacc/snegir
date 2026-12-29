// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import SwiftUI

enum ColorMode: String, CaseIterable, Codable {
    case mono, system, custom

    var title: String {
        switch self {
        case .mono: tr("Чёрно-белый")
        case .system: tr("Как в системе")
        case .custom: tr("Свой")
        }
    }
}

enum ColorElement: String, CaseIterable, Identifiable {
    case navigation, switches, filters, selection, island, playback, trackpad, window, volume, brightness
    var id: String { rawValue }

    var title: String {
        switch self {
        case .navigation: tr("Навигация")
        case .switches: tr("Переключатели")
        case .filters: tr("Фильтры буфера")
        case .selection: tr("Строка буфера")
        case .island: tr("Кнопки острова")
        case .playback: tr("Музыка и таймер")
        case .trackpad: tr("Жесты трекпада")
        case .window: tr("Рамка окна")
        case .volume: tr("Громкость")
        case .brightness: tr("Яркость")
        }
    }

    var symbol: String {
        switch self {
        case .navigation: "sidebar.left"
        case .switches: "switch.2"
        case .filters: "line.3.horizontal.decrease"
        case .selection: "list.clipboard"
        case .island: "macbook"
        case .playback: "waveform"
        case .trackpad: "hand.draw"
        case .window: "rectangle.split.2x1"
        case .volume: "speaker.wave.2.fill"
        case .brightness: "sun.max.fill"
        }
    }

    var floating: Bool { self != .navigation && self != .switches }

    func neutral(dark: Bool) -> TintRGB {
        switch self {
        case .navigation, .switches: TintRGB(dark ? 0xf5f5f5 : 0x1a1a1a)
        case .island, .filters, .playback: .white
        default: TintRGB(0xe8e8e8)
        }
    }
}

/// Store a color as an opaque sRGB triplet. Only the settings UI needs AppKit conversion.
struct TintRGB: Equatable {
    let value: Int
    static let white = TintRGB(0xffffff), black = TintRGB(0)

    init(_ value: Int) { self.value = min(0xffffff, max(0, value)) }

    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.first == "#" { s.removeFirst() }
        guard (s.count == 3 || s.count == 6), s.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard let value = Int(s, radix: 16) else { return nil }
        self.init(value)
    }

    init?(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        self.init(byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent))
    }

    var hex: String { String(format: "#%06X", value) }
    private var red: Double { Double(value >> 16) / 255 }
    private var green: Double { Double(value >> 8 & 255) / 255 }
    private var blue: Double { Double(value & 255) / 255 }
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    private var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(_ other: TintRGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var foreground: TintRGB { contrast(.black) >= contrast(.white) ? .black : .white }

    /// Preserve the exact choice for filled controls. Single strokes and symbols
    /// get a lighter or darker shade when they would disappear into their surface.
    func readable(on background: TintRGB) -> TintRGB {
        guard contrast(background) < 4.5 else { return self }
        let target = background.foreground
        func blended(_ weight: Double) -> TintRGB {
            func byte(_ a: Double, _ b: Double) -> Int { Int(((a + (b - a) * weight) * 255).rounded()) }
            return TintRGB(byte(red, target.red) << 16 | byte(green, target.green) << 8 | byte(blue, target.blue))
        }
        var lower = 0.0, upper = 1.0
        for _ in 0..<9 {
            let mid = (lower + upper) / 2
            if blended(mid).contrast(background) < 4.5 { lower = mid } else { upper = mid }
        }
        return blended(upper)
    }
}

struct ColorPreferences: Codable, Equatable {
    var mode: ColorMode = .mono
    private(set) var custom = [String: Int]()

    init() {}

    subscript(element: ColorElement) -> TintRGB? {
        get { custom[element.rawValue].map(TintRGB.init) }
        set { custom[element.rawValue] = newValue?.value }
    }

    mutating func reset() { custom.removeAll() }

    // Decode one role at a time. An obsolete or invalid override should never
    // cause Store to move the rest of a good settings file out of the way.
    private enum CodingKeys: CodingKey { case mode, custom }
    private struct Entry: Decodable {
        let value: Int?
        init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Int.self) }
    }

    init(from decoder: Decoder) throws {
        guard let fields = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        mode = (try? fields.decode(ColorMode.self, forKey: .mode)) ?? .mono
        let entries = (try? fields.decode([String: Entry].self, forKey: .custom)) ?? [:]
        for element in ColorElement.allCases {
            if let raw = entries[element.rawValue]?.value, (0...0xffffff).contains(raw) { custom[element.rawValue] = raw }
        }
    }
}

struct Tone {
    let rgb: TintRGB
    let fill, text, mark, markText, outline: Color
    let visible: TintRGB

    init(_ rgb: TintRGB, dark: Bool) {
        self.rgb = rgb
        fill = rgb.color
        text = rgb.foreground.color
        visible = rgb.readable(on: TintRGB(dark ? 0x262626 : 0xececec))
        mark = visible.color
        markText = visible.foreground.color
        outline = dark && rgb.contrast(.black) < 2.4 ? mark : .clear
    }
}

struct Palette {
    private let tones: [ColorElement: Tone]
    let mode: ColorMode

    init(_ preferences: ColorPreferences, dark: Bool, system: TintRGB?, floatingSystem: TintRGB? = nil) {
        mode = preferences.mode
        tones = Dictionary(uniqueKeysWithValues: ColorElement.allCases.map { role in
            let fallback = role.neutral(dark: dark)
            let rgb: TintRGB
            switch preferences.mode {
            case .mono: rgb = fallback
            case .system: rgb = (role.floating ? floatingSystem ?? system : system) ?? fallback
            case .custom: rgb = preferences[role] ?? fallback
            }
            return (role, Tone(rgb, dark: dark || role.floating))
        })
    }

    subscript(element: ColorElement) -> Tone { tones[element]! }
}

/// Rebuild only on a theme change. Gestures, progress ticks, notes and clipboard
/// activity read cached values and never resolve system colors or compute contrast.
final class Colors: ObservableObject {
    static let shared = Colors()
    struct Pair {
        let light, dark: Palette
        init(_ settings: ColorPreferences, accent: (NSAppearance.Name) -> TintRGB?) {
            let night = settings.mode == .system ? accent(.darkAqua) : nil
            let day = settings.mode == .system ? accent(.aqua) : nil
            light = Palette(settings, dark: false, system: day, floatingSystem: night)
            dark = Palette(settings, dark: true, system: night)
        }
    }

    @Published private(set) var pair = Pair(ColorPreferences()) { _ in nil }
    private var preferences = ColorPreferences()
    private var observer: AnyCancellable?

    private init() {
        observer = NotificationCenter.default.publisher(for: NSColor.systemColorsDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, self.preferences.mode == .system else { return }
                self.refresh()
            }
    }

    func apply(_ newValue: ColorPreferences) {
        guard newValue != preferences else { return }
        preferences = newValue
        refresh()
    }

    private func refresh() {
        pair = Pair(preferences) { name in
            var rgb: TintRGB?
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                rgb = TintRGB(NSColor.controlAccentColor)
            }
            return rgb
        }
    }
}

@propertyWrapper
struct ThemePalette: DynamicProperty {
    @ObservedObject private var colors = Colors.shared
    @Environment(\.colorScheme) private var scheme
    var wrappedValue: Palette { scheme == .dark ? colors.pair.dark : colors.pair.light }
}
