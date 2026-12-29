// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

struct AppearancePage: View {
    @ObservedObject private var store = Store.shared
    @ThemePalette private var palette
    @ViewState private var selected: ColorElement = .navigation
    @ViewState private var confirmReset = false

    private var mode: ColorMode { store.s.colors.mode }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker(tr("Цвета"), selection: $store.s.colors.mode) {
                ForEach(ColorMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
            if mode == .custom {
                HStack(spacing: 10) {
                    Text(tr("Выбери элемент и задай цвет. Изменения видны сразу."))
                        .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(tr("Сбросить всё…")) { confirmReset = true }
                        .disabled(store.s.colors.custom.isEmpty)
                        .confirmationDialog(tr("Сбросить все свои цвета?"), isPresented: $confirmReset, titleVisibility: .visible) {
                            Button(tr("Сбросить цвета"), role: .destructive) { store.s.colors.reset() }
                            Button(tr("Отмена"), role: .cancel) {}
                        }
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 2) {
                        ForEach(ColorElement.allCases) { element in
                            roleButton(element)
                        }
                    }.padding(9).frame(width: 224).surface()
                    ColorEditor(element: selected).id(selected)
                }
            } else {
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 12) {
                        ColorDot(rgb: palette[.navigation].rgb, side: 26)
                        Text(mode == .system
                             ? tr("Акцент меняется вместе с macOS. Светлая и тёмная темы переключаются автоматически.")
                             : tr("Светлые и тёмные оттенки. Фотографии, обложки и предупреждения сохраняют свои цвета."))
                            .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    Divider()
                    HStack(spacing: 16) {
                        sample(.selection, .filters)
                        sample(.island, .playback)
                    }
                }.padding(18).surface()
                Label(tr("В режиме «Свой» у каждого элемента свой цвет. При смене режима твои цвета сохранятся."), systemImage: "paintpalette")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 3)
            }
        }
    }

    private func sample(_ item: ColorElement, _ secondary: ColorElement) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(item == .selection ? tr("Буфер") : tr("Остров")).font(.system(size: 13, weight: .semibold))
            ColorExample(element: item, tone: palette[item], other: palette[secondary])
        }
    }

    private func roleButton(_ role: ColorElement) -> some View {
        let active = selected == role
        let rgb = palette[role].rgb
        return Button {
            selected = role
        } label: {
            HStack(spacing: 9) {
                Image(systemName: role.symbol).frame(width: 18)
                Text(role.title).lineLimit(1).font(.system(size: 13, weight: active ? .semibold : .regular))
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                ColorDot(rgb: rgb, side: 15)
            }.padding(.horizontal, 9).frame(height: 33)
                .background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(active ? 0.1 : 0)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityValue(rgb.hex).help(role.title + "  " + rgb.hex)
    }
}

private struct ColorDot: View {
    let rgb: TintRGB
    let side: CGFloat
    var body: some View {
        Circle().fill(rgb.color).frame(width: side, height: side)
            .overlay(Circle().strokeBorder(.primary.opacity(0.25))).accessibilityHidden(true)
    }
}

private struct ColorEditor: View {
    let element: ColorElement
    @ObservedObject private var store = Store.shared
    @ThemePalette private var palette
    @ViewState private var draft = ""
    @ViewState private var rejected: String?
    @ViewState private var all = false
    @FocusState private var focused: Bool

    private static let presets = [0xffffff, 0x252525, 0xff746a, 0xffb356, 0x8ddd87, 0x59d5c4, 0x6b9ffc, 0xb495ff, 0xf390c8]
    private var tone: Tone { palette[element] }
    private var peer: ColorElement {
        switch element {
        case .filters: .selection
        case .selection: .filters
        case .island: .playback
        case .playback: .island
        default: element
        }
    }

    private func choose(_ rgb: TintRGB?) {
        guard store.s.colors.mode == .custom else { return }
        if store.s.colors[element] != rgb { store.s.colors[element] = rgb }
        draft = (rgb ?? tone.rgb).hex
        rejected = nil
    }

    private func commit() {
        guard let rgb = TintRGB(hex: draft) else { rejected = draft; return }
        choose(rgb)
        focused = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(element.title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                Button(tr("Сбросить")) { choose(nil) }.controlSize(.small)
                    .disabled(store.s.colors[element] == nil)
            }
            ColorExample(element: element, tone: tone, other: palette[peer])
            HStack(spacing: 9) {
                ColorPicker(tr("Выбрать цвет"), selection: Binding(get: { tone.fill }, set: {
                    if let rgb = TintRGB(NSColor($0)) { choose(rgb) }
                }), supportsOpacity: false).labelsHidden().help(tr("Выбрать цвет"))
                Text("HEX").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                TextField("#RRGGBB", text: Binding(get: { draft }, set: {
                    draft = $0
                    rejected = nil
                }))
                    .font(.system(size: 13, design: .monospaced)).focused($focused)
                    .accessibilityLabel(tr("Код цвета HEX")).textFieldStyle(.roundedBorder)
                    .onSubmit { commit() }
                    .onExitCommand { draft = tone.rgb.hex; rejected = nil; focused = false }
                Button { commit() } label: { Image(systemName: "checkmark") }
                    .accessibilityLabel(tr("Применить цвет")).help(tr("Применить цвет"))
            }
            HStack(spacing: 5) {
                ForEach(Self.presets, id: \.self) { value in
                    let rgb = TintRGB(value)
                    Button { choose(rgb) } label: {
                        ColorDot(rgb: rgb, side: 22).overlay {
                            if tone.rgb == rgb {
                                Image(systemName: "checkmark").foregroundStyle(rgb.foreground.color).font(.system(size: 11, weight: .bold))
                            }
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(rgb.hex)
                        .accessibilityAddTraits(tone.rgb == rgb ? .isSelected : []).help(rgb.hex)
                }
            }
            Divider()
            if rejected == draft {
                Label(tr("Неверный код. Введи #86A5FF или #ABC."), systemImage: "exclamationmark.triangle").foregroundStyle(Look.warning)
            } else {
                Text(tr("Для читаемости текст и тонкие линии подстраиваются под фон.")).foregroundStyle(.secondary)
            }
            Button(tr("Применить ко всем…")) { all = true }
                .confirmationDialog(tr("Задать цвет \(tone.rgb.hex) всем элементам?"), isPresented: $all, titleVisibility: .visible) {
                    Button(tr("Применить ко всем")) {
                        var colors = store.s.colors
                        for item in ColorElement.allCases { colors[item] = tone.rgb }
                        store.s.colors = colors
                    }
                    Button(tr("Отмена"), role: .cancel) {}
                }
        }.font(.system(size: 12)).padding(17).frame(maxWidth: .infinity, alignment: .leading)
            .surface()
            .onAppear { draft = tone.rgb.hex }
            .onChange(of: tone.rgb) { draft = tone.rgb.hex; rejected = nil }
    }
}

/// A preview uses no real clipboard entries, system events or running players.
private struct ColorExample: View {
    let element: ColorElement
    let tone, other: Tone
    private var background: Color { element.floating ? Look.night : Look.sidebar }

    var body: some View {
        Group {
            switch element {
            case .navigation:
                HStack(spacing: 9) {
                    Image(systemName: "house").foregroundStyle(tone.mark)
                    Text(tr("Обзор")).fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(tone.mark)
                }.padding(11).background(tone.fill.opacity(0.15), in: RoundedRectangle(cornerRadius: 11))
            case .switches:
                HStack {
                    Text(tr("Стекло")).fontWeight(.medium)
                    Spacer()
                    Capsule().fill(tone.fill).frame(width: 42, height: 25)
                        .overlay(alignment: .trailing) { Circle().fill(tone.text).padding(3) }
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.22)))
                }
            case .filters, .selection:
                let filter = element == .filters ? tone : other
                let row = element == .selection ? tone : other
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 12) {
                        Text(tr("Всё")).fontWeight(.semibold).padding(.horizontal, 11).frame(height: 23)
                            .foregroundStyle(filter.text).background(filter.fill, in: Capsule())
                            .overlay(Capsule().strokeBorder(filter.outline))
                        Text(tr("Текст")).foregroundStyle(Look.fog)
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                        Text("github.com").fontWeight(.medium)
                        Spacer()
                        Text("⌘1")
                    }.padding(.horizontal, 10).frame(height: 31).foregroundStyle(row.text)
                        .background(row.fill, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(row.outline))
                }
            case .island, .playback:
                let button = element == .island ? tone : other
                let line = element == .playback ? tone : other
                VStack(spacing: 15) {
                    HStack(spacing: 19) {
                        Image(systemName: "backward.fill")
                        Image(systemName: "play.fill").frame(width: 36, height: 36)
                            .foregroundStyle(button.text).background(button.fill, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(button.outline))
                        Image(systemName: "forward.fill")
                    }.foregroundStyle(.white)
                    meter(line.mark)
                }
            case .volume, .brightness:
                HStack(spacing: 14) {
                    Image(systemName: element.symbol).font(.system(size: 18)).foregroundStyle(.white)
                    meter(tone.mark)
                }
            case .window:
                let shape = RoundedRectangle(cornerRadius: 9)
                HStack(spacing: 6) {
                    shape.fill(tone.fill.opacity(0.24)).overlay(shape.strokeBorder(tone.mark, lineWidth: 2))
                    shape.fill(Look.slate)
                }
            case .trackpad:
                Image(systemName: "scribble").font(.system(size: 46, weight: .medium)).foregroundStyle(tone.mark)
            }
        }.font(.system(size: 13)).padding(.horizontal, 19).padding(.vertical, 14)
            .frame(maxWidth: .infinity).frame(height: 98)
            .background(background, in: RoundedRectangle(cornerRadius: 13))
            .accessibilityElement(children: .ignore).accessibilityLabel(tr("Пример")).accessibilityValue(tone.rgb.hex)
            .allowsHitTesting(false)
    }

    private func meter(_ color: Color) -> some View {
        GeometryReader { g in
            Capsule().fill(Look.slate)
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: g.size.width * 0.62) }
        }.frame(height: 5)
    }
}
