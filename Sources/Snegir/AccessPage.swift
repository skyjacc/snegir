// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import SwiftUI

struct AccessPage: View {
    @ThemePalette private var palette
    @ObservedObject var access = Access.shared
    @ObservedObject var all = Permissions.shared
    @ObservedObject var store = Store.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @ViewState private var checked: Date?
    @ViewState private var sure = false
    private let clock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var missing: Int { Permissions.missing(store.s, access: access.accessibility, calendar: all.calendar, clipboard: all.clipboard, players: all.players) }

    private var input: InputStatus {
        access.input(store.s, paused: store.s.historyPause != nil, shortcut: !all.live || hotkeys.historyRegistered)
    }
    private var degraded: Bool { access.listenerUnavailable || (access.accessibility && store.s.clipboard && !access.control.canPaste) }
    private var reviewOnly: Bool { (Access.appControls && !access.accessibility && missing == 1) || (degraded && missing == 0) }
    private var accessTitle: String {
        if access.listenerUnavailable { return tr("Глобальные жесты недоступны") }
        if access.accessibility { return tr("Ручная вставка") }
        if access.reviewBuild { return tr("Проверь доступ после обновления") }
        return access.control.scope == .selected ? tr("Доступ к выбранным приложениям") : tr("Общий доступ не подтверждён")
    }
    private var controlNote: String {
        if Access.appControls {
            if access.reviewBuild {
                return tr("Раньше доступ был у другой сборки. Проверь ⓘ рядом со Снегирём. Если доступ уже выбран, укажи текущую копию через «+» и заново открой Снегирь.")
            }
            if access.accessibility && !access.control.canPaste {
                return tr("Для вставки выбери запись в истории и нажми ⌘V. Автоматическая вставка недоступна.")
            }
            return access.accessibility ? tr("Снегирь может управлять Mac. Уровень доступа можно изменить в Системных настройках.") : Access.review
        }
        return access.outdated ? tr("Переключатель может выглядеть включённым, но он от прошлой версии. Снегирь уберёт старую запись и перезапустится, останется включить новую.") : tr("Клавиша трекпада, окна, кнопки плеера, уведомления, копирование снимков ⌘⇧3 и вставка из буфера.")
    }

    var body: some View {
        summary
        Card(title: Access.appControls ? tr("Управление Mac") : tr("Без этого не работает")) {
            row("accessibility", Access.controlTitle, controlNote,
                access.accessibility ? .on : .off, access.outdated ? tr("Починить") : tr("Открыть настройки")) { all.stopWaiting(); access.fix() }
            if store.s.clipboard {
                Divider()
                HStack(spacing: 12) {
                    keyState(tr("Двойное ⌘"), input.doubleCommand)
                    keyState(tr("Копия ⌘⇧3"), input.screenshots)
                    keyState(tr("История ⌃⌘V"), input.history)
                }
            }
            if (Access.appControls && !access.accessibility) || degraded || checked != nil {
                Divider()
                review
            }
        }
        Card(title: tr("По желанию")) {
            ForEach(all.players) { p in
                row(nil, p.name, p.grant == .closed ? tr("Кнопки в чёлке, когда последней играла другая программа. Сейчас закрыта: Снегирь запустит её на время вопроса и закроет.") : tr("Кнопки в чёлке, когда последней играла другая программа."),
                    p.grant, p.grant == .off ? tr("Открыть настройки") : tr("Разрешить"), app: p.id) { all.ask(p) }
                Divider()
            }
            row("calendar", tr("Календарь"), tr("Ближайшие встречи в чёлке. Снегирь только читает календарь."), all.calendar, all.calendar == .off ? tr("Открыть настройки") : tr("Разрешить")) {
                all.askCalendar()
            }
            Divider()
            row("list.clipboard", tr("Буфер обмена"), access.pasteboard.note, access.pasteboard.grant,
                access.pasteboard == .pending ? tr("Настроить буфер") : tr("Открыть настройки")) {
                if access.pasteboard == .pending { Router.shared.page = .clipboard }
                else { access.openPane("com.apple.preference.security?Privacy_Pasteboard") }
            }
        }
        if !Access.appControls { resetCard }
        Text(tr("Снегирю не нужны запись экрана, камера и микрофон.")).font(.system(size: 12)).foregroundStyle(.secondary)
            .onAppear { all.refresh() }
            .onDisappear { if all.busy { all.stopWaiting() } }
            .onReceive(clock) { _ in all.refresh() }
    }

    private func keyState(_ name: String, _ status: InputStatus.State) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.system(size: 13, weight: .medium))
            Label(status.title, systemImage: status == .ready ? "checkmark.circle.fill" : status == .paused ? "pause.circle" : status == .off ? "minus.circle" : "info.circle")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private var review: some View {
        HStack(spacing: 10) {
            if let checked {
                Text(tr("Проверено в \(checked.formatted(date: .omitted, time: .standard))"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(tr("Текущая копия")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if Bundle.main.bundleURL.pathExtension == "app" {
                Button(tr("Показать в Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }.fixedSize()
            }
            Button(tr("Проверить снова")) {
                AppDelegate.shared?.checkAccess(retry: true)
                if !hotkeys.failed.isEmpty { hotkeys.retry() }
                all.refresh()
                checked = Date()
            }.fixedSize()
        }
    }

    private var resetCard: some View {
        Card {
            Row(title: tr("Включено, но не работает?"), note: tr("macOS привязывает разрешения к одной сборке, и после обновления они могут застрять. Снегирь удалит свои старые записи и перезапустится, а ты выдашь их заново.")) {
                Button(tr("Сбросить…")) { sure = true }.disabled(all.busy)
            }
        }
        .confirmationDialog(tr("Сбросить все разрешения Снегиря?"), isPresented: $sure) {
            Button(tr("Сбросить и перезапустить")) { access.repair(all: true) }
            Button(tr("Отмена"), role: .cancel) {}
        } message: { Text(tr("Настройки, заметки и история останутся. Другие программы это не затронет.")) }
    }

    private var hint: String {
        if let name = all.waitingFor { return tr("Ответь на запрос macOS для «\(name)». Если окно не видно, останови ожидание и попробуй ещё раз.") }
        if missing == 0 && access.listenerUnavailable {
            return tr("Управление разрешено, но Снегирь не получает нажатия. Нажми «Проверить снова».")
        }
        if missing == 0 && degraded { return tr("Вставка из истории доступна через ⌘V.") }
        if missing == 0 { return tr("У включённых разделов есть всё, что им нужно.") }
        if all.timedOut { return tr("macOS не ответила. Проверь системное окно или запроси доступ ещё раз.") }
        if reviewOnly {
            if !store.s.clipboard { return tr("Для глобальных жестов нужен доступ к управлению всем Mac.") }
            if input.history == .ready { return tr("Открой историю через ⌃⌘V, выбери запись и нажми ⌘V. Для двойного ⌘ и копирования после ⌘⇧3 нужен общий доступ.") }
            return Access.limited
        }
        if Access.appControls { return tr("Снегирь спросит по очереди. Доступ к приложениям выбираешь ты в Системных настройках.") }
        return tr("Снегирь спросит по очереди. Универсальный доступ включаешь ты сам в Системных настройках.")
    }

    private var summary: some View {
        let ready = missing == 0 && !all.busy && !degraded
        return HStack(spacing: 14) {
            Image(systemName: all.busy ? "hourglass" : ready ? "checkmark.shield.fill" : "hand.raised.fill").font(.system(size: 24))
            VStack(alignment: .leading, spacing: 3) {
                Text(all.busy ? tr("Жду ответа…") : ready ? tr("Всё готово") : reviewOnly ? accessTitle : tr("Осталось разрешить: \(missing)")).font(.system(size: 14, weight: .semibold))
                Text(hint).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !ready && (!reviewOnly || all.busy) {
                Button {
                    if all.busy { all.stopWaiting() } else { all.askAll() }
                } label: {
                    Text(all.busy ? tr("Не ждать") : tr("Выдать по очереди"))
                        .font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(palette[.navigation].text)).foregroundStyle(palette[.navigation].fill).contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(16).foregroundStyle(ready ? Color.primary : palette[.navigation].text)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ready ? Color.primary.opacity(0.06) : palette[.navigation].fill))
    }

    private func row(_ icon: String?, _ title: String, _ note: String, _ g: Grant, _ button: String, app: String? = nil, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Group {
                if let app, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) { Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable() }
                else { Image(systemName: icon ?? "app").font(.system(size: 17, weight: .medium)) }
            }
            .frame(width: 30, height: 30)
            Row(title: title, note: note) {
                if g == .on {
                    Label(tr("Есть"), systemImage: "checkmark.circle.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    Button(button, action: act).fixedSize().disabled(all.busy && (g == .ask || g == .closed))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
