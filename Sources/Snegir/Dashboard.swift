// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import ServiceManagement
import SwiftUI

struct OverviewActions: View {
    @ObservedObject private var store = Store.shared
    @ObservedObject private var answer = Answer.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { AppDelegate.shared?.clips.open() } label: {
                Label(tr("История"), systemImage: "list.clipboard")
            }.disabled(!store.s.clipboard)
            Button { AppDelegate.shared?.notch.present(.home) } label: {
                Label(tr("Остров"), systemImage: "macbook")
            }.disabled(!store.s.notch || answer.busy)
        }.buttonStyle(.bordered).controlSize(.regular)
    }
}

struct HomePage: View {
    @ThemePalette private var palette
    @ObservedObject private var store = Store.shared
    @ObservedObject private var access = Access.shared
    @ObservedObject private var clips = ClipStore.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @ObservedObject private var island = NotchState.shared
    @ViewState private var login = SMAppService.mainApp.status
    @ViewState private var loginError: String?

    private var history: String {
        if !store.s.clipboard { return tr("История выключена") }
        if clips.paused { return clips.pauseLabel }
        if clips.saveFailed { return tr("История не записана на диск") }
        if access.pasteboard == .denied { return tr("macOS запретила чтение") }
        let count = tr("История · \(clips.items.count)")
        return hotkeys.historyUnavailable ? count : "\(count)   ·   ⌃⌘V"
    }

    private var notch: String {
        if !store.s.notch { return tr("Остров выключен") }
        if island.open && island.pinned { return tr("Закреплён · \(island.tab.title)") }
        return store.s.notchHover ? tr("Открывается наведением") : tr("Открывается щелчком")
    }

    var body: some View {
        VStack(spacing: 12) {
            if !access.accessibility || access.listenerUnavailable || (store.s.clipboard && !access.control.canPaste) {
                Button { Router.shared.page = .access } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.raised.fill").foregroundStyle(Look.warning).font(.system(size: 17))
                        Text(access.listenerUnavailable ? tr("Не удалось включить глобальные жесты. Проверь клавиши в разрешениях.") :
                            access.accessibility ? tr("Вставка из истории доступна через ⌘V.") :
                            access.control.scope == .selected ? tr("Управление доступно в выбранных приложениях.") :
                            tr("Для глобальных жестов и ⌘⇧3 проверь доступ к Mac."))
                            .font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(tr("Разрешения")).fixedSize().foregroundStyle(palette[.navigation].mark).font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 15).padding(.vertical, 12).frame(minHeight: 44)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.primary.opacity(0.06)))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            HStack(spacing: 13) {
                ModuleTile(page: .pad, note: store.s.trigger.title, enabled: $store.s.pad)
                ModuleTile(page: .notch, note: notch, enabled: $store.s.notch)
            }
            HStack(spacing: 13) {
                ModuleTile(page: .windows, note: tr("Горячие клавиши · \(store.s.hotkeys.count)"), enabled: $store.s.windows)
                ModuleTile(page: .clipboard, note: history, enabled: $store.s.clipboard)
            }
        }
        Card(title: tr("Основные настройки")) {
            toggle(tr("Стекло"), tr("Полупрозрачный фон панелей и окна настроек."), $store.s.glass)
            Divider()
            toggle(tr("Шкалы громкости и яркости"), tr("При нажатии клавиш показывать шкалу Снегиря у края экрана."), $store.s.levelKeys)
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
        return home.hasPrefix("/Applications/") || home.hasPrefix(NSHomeDirectory() + "/Applications/") ? tr("Включится само, когда войдёшь в Mac.") : tr("Сначала перенеси Снегирь в «Программы» и запусти оттуда.")
    }

}

private struct ModuleTile: View {
    @ThemePalette private var palette
    let page: Page
    let note: String
    @Binding var enabled: Bool
    @ViewState private var hovered = false

    var body: some View {
        HStack(spacing: 6) {
            Button { Router.shared.page = page } label: {
                HStack(spacing: 12) {
                    Image(systemName: page.icon).font(.system(size: 21, weight: .medium))
                        .frame(width: 42, height: 42).foregroundStyle(enabled ? palette[.navigation].mark : .secondary)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(enabled ? palette[.navigation].mark.opacity(0.125) : Color.primary.opacity(0.07)))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(page.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                                .foregroundStyle(hovered ? palette[.navigation].mark : Color.secondary.opacity(0.7))
                        }
                        Text(note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, minHeight: 62).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovered = $0 }
            Toggle(page.title, isOn: $enabled).toggleStyle(SettingsSwitch())
        }
        .frame(maxWidth: .infinity, minHeight: 76).padding(.horizontal, 14)
        .surface().overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(palette[.navigation].mark.opacity(hovered ? 0.55 : 0)).allowsHitTesting(false))
    }
}
