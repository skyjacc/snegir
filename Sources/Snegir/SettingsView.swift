// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
    case home, access, pad, notch, windows, clipboard, appearance, health, updates
    var id: String { rawValue }

    // Also accept terms typed before switching keyboard layouts or app language.
    private var keywords: String {
        switch self {
        case .home: "обзор язык стекло запуск вход тема громкость яркость overview language glass login volume brightness" // not shown
        case .access: "разрешения доступ конфиденциальность защита permissions accessibility control privacy security access" // not shown
        case .pad: "трекпад жесты клавиша рисунок вибрация раскладки trackpad gesture trigger command haptics layout" // not shown
        case .notch: "чёлка челка остров музыка уведомления таймер полка заметки встречи календарь батарея dynamic island notch music timer notes calendar notifications shelf airdrop hover" // not shown
        case .windows: "окна привязка горячие клавиши отступы раскладка windows snap tiling gap resize drag shortcuts" // not shown
        case .clipboard: "буфер история снимок снимки экрана скриншот пауза текст ссылки файлы картинки распознавание закрепить clipboard history screenshot capture copy paste pause image ocr link text pin ⌘⇧3 ⌃⌘v" // not shown
        case .appearance: "оформление цвета цвет тема палитра акцент чб вид appearance colours colors themes accent tint custom hex" // not shown
        case .health: "диагностика зависания журнал память нагрузка diagnostics freeze cpu ram fps performance" // not shown
        case .updates: "обновления версия загрузка обновить скачать updates version download github" // not shown
        }
    }

    static func matching(_ query: String) -> [Page] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return allCases }
        return allCases.filter { page in
            let index = page.title + " " + page.keywords
            return words.allSatisfy { index.localizedCaseInsensitiveContains($0) }
        }
    }
    var title: String {
        switch self {
        case .home: tr("Обзор")
        case .access: tr("Разрешения")
        case .pad: tr("Трекпад")
        case .notch: tr("Чёлка")
        case .windows: tr("Окна")
        case .clipboard: tr("Буфер")
        case .appearance: tr("Оформление")
        case .health: tr("Диагностика")
        case .updates: tr("Обновления")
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
        case .appearance: "paintpalette"
        case .health: "waveform.path.ecg"
        case .updates: "arrow.down.circle"
        }
    }
}

final class Router: ObservableObject {
    static let shared = Router()
    @Published var query = ""
    @Published var focusRequest = 0
    @Published var page: Page = .home {
        didSet {
            if !query.isEmpty { query = "" }
            Journal.step("page \(page.rawValue)")
        }
    }
}

struct SettingsView: View {
    @ThemePalette private var palette
    @ObservedObject var router = Router.shared
    @ObservedObject var store = Store.shared
    static let standard = CGSize(width: 960, height: 660)
    @Environment(\.accessibilityReduceTransparency) private var solid
    static let least = CGSize(width: 860, height: 624)

    /// The window knows its smallest size, so the whole page is not measured once more for it.
    static func host() -> NSView {
        let v = NSHostingView(rootView: SettingsView())
        v.sizingOptions = []
        return v
    }

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: router.page == .home ? 17 : 20) {
                    HStack(spacing: 11) {
                        if router.page != .home {
                            Image(systemName: router.page.icon).font(.system(size: 21, weight: .medium))
                                .foregroundStyle(palette[.navigation].mark).frame(width: 42, height: 42)
                                .background(RoundedRectangle(cornerRadius: 13).fill(palette[.navigation].mark.opacity(0.12)))
                                .accessibilityHidden(true)
                        }
                        Text(router.page.title).font(.system(size: 27, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        if router.page == .home { OverviewActions() }
                    }.frame(minHeight: 42)
                    switch router.page {
                    case .home: HomePage()
                    case .access: AccessPage()
                    case .pad: PadPage()
                    case .notch: NotchPage()
                    case .windows: WindowsPage()
                    case .clipboard: ClipboardPage()
                    case .appearance: AppearancePage()
                    case .health: HealthPage()
                    case .updates: UpdatesPage()
                    }
                }
                .padding(.horizontal, 26).padding(.top, 36).padding(.bottom, 26).frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Look.canvas.opacity(store.s.glass && !solid ? 0.88 : 1))
            .id(router.page)
        }
        .id(store.s.language)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if store.s.glass, !solid { WindowGlass() } else { Color(nsColor: .windowBackgroundColor) } }
        .tint(palette.mode == .mono ? Look.tint : palette[.navigation].mark)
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
                .surface()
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
    Row(title: title, note: note) { Toggle(title, isOn: value).toggleStyle(SettingsSwitch()) }
}

struct AccessBanner: View {
    @ThemePalette private var palette
    @ObservedObject var access = Access.shared
    var body: some View {
        if !access.accessibility {
            HStack(spacing: 14) {
                Image(systemName: "hand.raised.fill").font(.system(size: 24))
                VStack(alignment: .leading, spacing: 3) {
                    Text(Access.appControls ? tr("Проверь доступ к приложениям") : access.outdated ? tr("После обновления доступ нужно включить заново") : tr("Включи «Универсальный доступ»")).font(.system(size: 14, weight: .semibold))
                    Text(Access.appControls ? Access.review : access.outdated ? tr("Переключатель может выглядеть включённым, но он от прошлой версии. Снегирь уберёт старую запись и перезапустится, останется включить новую.") : tr("Без него Снегирь не видит клавишу трекпада, не двигает окна и не нажимает ⌘V за тебя.")).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    if Access.appControls { Router.shared.page = .access } else { access.fix() }
                } label: {
                    Text(Access.appControls ? tr("Разрешения") : access.outdated ? tr("Починить") : tr("Открыть настройки"))
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(palette[.navigation].text)).foregroundStyle(palette[.navigation].fill)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16).foregroundStyle(palette[.navigation].text)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette[.navigation].fill))
        }
    }
}
