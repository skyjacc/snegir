// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

struct AccessPage: View {
    @ObservedObject var access = Access.shared
    @ObservedObject var all = Permissions.shared
    @ObservedObject var store = Store.shared
    @State private var sure = false
    private let clock = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var missing: Int { Permissions.missing(store.s, access: access.accessibility, calendar: all.calendar, clipboard: all.clipboard, players: all.players) }

    var body: some View {
        summary
        Card(title: tr("Без этого не работает")) {
            row("accessibility", tr("Универсальный доступ"),
                access.outdated ? tr("Переключатель может выглядеть включённым, но он от прошлой версии. Снегирь уберёт старую запись и перезапустится, останется включить новую.") : tr("Клавиша трекпада, окна, кнопки плеера, уведомления, копирование снимков ⌘⇧3 и вставка из буфера."),
                access.accessibility ? .on : .off, access.outdated ? tr("Починить") : tr("Открыть настройки")) { all.stopWaiting(); access.fix() }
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
            row("list.clipboard", tr("Буфер обмена"), tr("История буфера. Выбери «Разрешить», чтобы macOS не спрашивала при каждом копировании."), all.clipboard, tr("Открыть настройки")) {
                access.openPane("com.apple.preference.security?Privacy_Pasteboard")
            }
        }
        Card {
            Row(title: tr("Включено, но не работает?"), note: tr("macOS привязывает разрешения к одной сборке, и после обновления они могут застрять. Снегирь удалит свои старые записи и перезапустится, а ты выдашь их заново.")) {
                Button(tr("Сбросить…")) { sure = true }.disabled(all.busy)
            }
        }
        .confirmationDialog(tr("Сбросить все разрешения Снегиря?"), isPresented: $sure) {
            Button(tr("Сбросить и перезапустить")) { access.repair(all: true) }
            Button(tr("Отмена"), role: .cancel) {}
        } message: { Text(tr("Настройки, заметки и история останутся. Другие программы это не затронет.")) }
        Text(tr("Снегирю не нужны запись экрана, камера и микрофон.")).font(.system(size: 12)).foregroundStyle(.secondary)
            .onAppear { all.refresh() }
            .onDisappear { if all.busy { all.stopWaiting() } }
            .onReceive(clock) { _ in all.refresh() }
    }

    private var hint: String {
        if let name = all.waitingFor { return tr("Ответь на запрос macOS для «\(name)». Если окно не видно, останови ожидание и попробуй ещё раз.") }
        if missing == 0 { return tr("У включённых разделов есть всё, что им нужно.") }
        if all.timedOut { return tr("macOS не ответила. Проверь системное окно или запроси доступ ещё раз.") }
        return tr("Снегирь спросит по очереди. Универсальный доступ включаешь ты сам в Системных настройках.")
    }

    private var summary: some View {
        let ready = missing == 0 && !all.busy
        return HStack(spacing: 14) {
            Image(systemName: all.busy ? "hourglass" : ready ? "checkmark.shield.fill" : "hand.raised.fill").font(.system(size: 24))
            VStack(alignment: .leading, spacing: 3) {
                Text(all.busy ? tr("Жду ответа…") : ready ? tr("Всё готово") : tr("Осталось разрешить: \(missing)")).font(.system(size: 14, weight: .semibold))
                Text(hint).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !ready {
                Button {
                    if all.busy { all.stopWaiting() } else { all.askAll() }
                } label: {
                    Text(all.busy ? tr("Не ждать") : tr("Выдать по очереди"))
                        .font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(Look.onAccent)).foregroundStyle(Look.accent).contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(16).foregroundStyle(ready ? Color.primary : Look.onAccent)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ready ? Color.primary.opacity(0.06) : Look.accent))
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
