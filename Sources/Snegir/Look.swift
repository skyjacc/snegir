// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

/// SwiftUI ships both a State macro and a State property wrapper in SDK 27.
/// Command Line Tools can lack the macro plugin. Select the stable wrapper
/// explicitly so every supported SDK preserves SwiftUI's dynamic storage.
typealias ViewState<Value> = SwiftUI.State<Value>

/// The island and clipboard stay dark. Settings follow the system.
/// Selection uses lightness and shape. Keep media and warnings in color.
enum Look {
    static let pearl = Color(white: 0.91)
    static let highlight = Color.white
    static let ink = Color(white: 0.07)
    static let night = Color(white: 0.055)
    static let slate = Color.white.opacity(0.105)
    static let fog = Color.white.opacity(0.74)
    static let snow = Color(white: 0.97)

    static let accent = adaptive(0.10, 0.96)
    static let onAccent = adaptive(1.0, 0.075)
    static let tint = adaptive(0.16, 0.40)
    static let canvas = adaptive(0.963, 0.076)
    static let card = adaptive(1.0, 0.14)
    static let sidebar = adaptive(0.925, 0.102)
    static let warning = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 1, green: 0.79, blue: 0.46, alpha: 1)
        }
        return NSColor(srgbRed: 0.50, green: 0.29, blue: 0.02, alpha: 1)
    })

    private static func adaptive(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: value, green: value, blue: value, alpha: 1)
        })
    }
}

extension View {
    func surface(radius: CGFloat = 16) -> some View {
        modifier(PanelSurface(radius: radius))
    }
}

private struct PanelSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid
    @ObservedObject private var store = Store.shared
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background(shape.fill(Look.card.opacity(solid || !store.s.glass ? 1 : 0.84)))
            .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.36 : 0.085)).allowsHitTesting(false))
    }
}

/// Keep the system switch for pointer, keyboard and accessibility handling.
/// The custom track stays readable even when macOS dims an inactive window.
struct SettingsSwitch: ToggleStyle {
    @ThemePalette private var palette
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Toggle(isOn: configuration.$isOn) { configuration.label }
            .labelsHidden().toggleStyle(.switch)
            .overlay {
                GeometryReader { bounds in
                    let h = bounds.size.height
                    Capsule().fill(Look.card)
                        .overlay(Capsule().fill(on ? palette[.switches].fill : Color.primary.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(on ? 0.2 : 0.24), lineWidth: 1))
                        .overlay(alignment: on ? .trailing : .leading) {
                            Circle().fill(on ? palette[.switches].text : Color.primary.opacity(0.67))
                                .frame(width: max(0, h - 6), height: max(0, h - 6)).padding(3)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: on)
                }.allowsHitTesting(false).accessibilityHidden(true)
            }.opacity(enabled ? 1 : 0.58)
    }
}

/// Dark glass behind a floating panel. Solid when glass is off here or in the system's settings.
struct GlassBack<S: InsettableShape>: ViewModifier {
    var shape: S
    var allowed = true
    @ObservedObject private var store = Store.shared
    @Environment(\.accessibilityReduceTransparency) private var solid

    init(shape: S, allowed: Bool = true) { self.shape = shape; self.allowed = allowed }

    func body(content: Content) -> some View {
        content
            .background { back }
            .overlay { shape.strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
    }

    @ViewBuilder private var back: some View {
        if !allowed || !store.s.glass || solid {
            shape.fill(Look.night)
        } else if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular.tint(Look.night.opacity(0.68)), in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(Look.night.opacity(0.67)))
        }
    }
}

/// Lets the desktop show softly through a whole window.
struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .underWindowBackground
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

struct SquareButton: ButtonStyle {
    @ThemePalette private var palette
    var on = false
    var size = 30.0
    var role: ColorElement = .island
    func makeBody(configuration: Configuration) -> some View {
        // SwiftUI can keep the previous symbol tint after switching tabs in a nonactivating panel.
        // Tint the silhouette so an active glyph always contrasts with the chosen fill.
        (on ? palette[role].text : Look.snow)
            .frame(width: size, height: size)
            .mask { configuration.label.font(.system(size: size * 0.46, weight: .semibold)) }
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(on ? palette[role].fill : .white.opacity(configuration.isPressed ? 0.22 : 0.11)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .strokeBorder(on ? palette[role].outline : .clear)
                .allowsHitTesting(false))
            .opacity(configuration.isPressed && on ? 0.76 : 1)
            .contentShape(Rectangle())
    }
}
