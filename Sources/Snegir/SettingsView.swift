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
                        HStack(spacing: 8) {
                            Image(systemName: p.icon).frame(width: 22)
                            Text(p.title).lineLimit(1).minimumScaleFactor(0.85).layoutPriority(1)
                            Spacer(minLength: 0)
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
            .id(router.page)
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

func toggle(_ title: String, _ note: String? = nil, _ value: Binding<Bool>) -> some View {
    Row(title: title, note: note) { Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch) }
}

struct AccessBanner: View {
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
                Button { access.fix() } label: {
                    Text(access.outdated ? tr("Починить") : tr("Открыть настройки"))
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(Look.onAccent)).foregroundStyle(Look.accent)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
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
