// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

/// Pale and nearly colourless: pearl on black, ink on white.
enum Look {
    // For surfaces that are always dark: the notch, the trackpad picture, the clipboard
    static let pearl = Color(red: 0.945, green: 0.937, blue: 0.925)
    static let ink = Color(white: 0.07)
    static let night = Color(white: 0.06)
    static let slate = Color.white.opacity(0.11)
    static let fog = Color.white.opacity(0.62)
    static let snow = Color(white: 0.95)

    // For windows that follow the system's light or dark look
    static let accent = pair(light: 0.12, dark: 0.93)
    static let onAccent = pair(light: 0.98, dark: 0.07)
    /// Switches keep a white knob, so their colour stays in the middle.
    static let tint = pair(light: 0.22, dark: 0.55)

    private static func pair(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: dark, alpha: 1) : NSColor(white: light, alpha: 1) })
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
            Color.clear.glassEffect(.regular.tint(.black.opacity(0.5)), in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(.black.opacity(0.4)))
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
    var on = false
    var size = 30.0
    func makeBody(configuration: Configuration) -> some View {
        // SwiftUI can keep the previous symbol tint after switching tabs in a nonactivating panel.
        // Tint the silhouette so an active button always has a dark glyph on its light background.
        (on ? Look.ink : Look.snow)
            .frame(width: size, height: size)
            .mask { configuration.label.font(.system(size: size * 0.46, weight: .semibold)) }
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(on ? Look.pearl : .white.opacity(configuration.isPressed ? 0.22 : 0.11)))
            .opacity(configuration.isPressed && on ? 0.76 : 1)
            .contentShape(Rectangle())
    }
}
