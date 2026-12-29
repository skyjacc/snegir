// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import SwiftUI

struct UpdatePrompt: View {
    let version: ReleaseVersion
    let choose: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle").font(.system(size: 28, weight: .medium))
                    .frame(width: 36, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Доступен Снегирь \(version)")).font(.system(size: 15, weight: .semibold))
                    Text(tr("После установки приложение откроется снова."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button(tr("Позже")) { choose(false) }
                Button(tr("Обновить и перезапустить")) { choose(true) }.buttonStyle(UpdateActionStyle(compact: true))
            }
        }
        .padding(17).frame(width: 360, height: 138)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct UpdatesPage: View {
    @ObservedObject var updates = Updates.shared
    @ObservedObject var store = Store.shared

    private var title: String {
        switch updates.activity {
        case .checking: return tr("Проверяю обновления…")
        case .downloading(let percent): return tr("Загрузка обновления · \(percent) %")
        case .preparing: return tr("Проверяю файл и подпись…")
        case .relaunching: return tr("Перезапускаю Снегирь…")
        case .idle:
            if !updates.enabled { return tr("Открой Снегирь из «Программ»") }
            if let offer = updates.offer { return tr("Доступен Снегирь \(offer.files.version)") }
            if updates.problem != nil { return tr("Не удалось проверить обновления") }
            return updates.checked == nil ? tr("Обновления Снегиря") : tr("У тебя последняя версия")
        }
    }

    private var detail: String {
        if !updates.enabled {
            return tr("Для обновлений установи приложение в папку «Программы» и запусти его оттуда.")
        }
        if updates.activity == .preparing || updates.activity == .relaunching {
            return tr("Дождись перезапуска. Настройки, заметки и история буфера сохранятся.")
        }
        if let offer = updates.offer, !updates.busy {
            let size = ByteCountFormatter.string(fromByteCount: Int64(offer.files.imageBytes), countStyle: .file)
            return tr("Размер загрузки \(size). После установки Снегирь откроется снова.")
        }
        if let checked = updates.checked {
            return tr("Последняя успешная проверка \(checked.formatted(date: .abbreviated, time: .shortened))")
        }
        return tr("Проверка не загружает само приложение.")
    }

    var body: some View {
        Card {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if updates.busy {
                    if updates.activity == .checking || !updates.activity.cancellable { ProgressView().controlSize(.small) }
                    if updates.activity.cancellable { Button(tr("Отмена")) { updates.cancel() } }
                } else if updates.offer != nil {
                    Button(tr("Обновить и перезапустить")) { updates.install() }.buttonStyle(UpdateActionStyle())
                } else {
                    Button(tr("Проверить сейчас")) { updates.check(manual: true) }.disabled(!updates.enabled).fixedSize()
                }
            }
            if case .downloading(let percent) = updates.activity {
                ProgressView(value: Double(percent), total: 100).accessibilityLabel(tr("Загрузка обновления"))
            }
            if let error = updates.problem {
                Divider()
                Label(error.explanation, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            if !updates.busy, updates.offer != nil {
                Button(tr("Проверить ещё раз")) { updates.check(manual: true) }.buttonStyle(.link)
            }
        }
        Card {
            toggle(tr("Проверять раз в день"), tr("Снегирь предлагает новую версию. Загрузка и перезапуск начнутся только после твоего нажатия."),
                   Binding(get: { store.s.automaticUpdates }, set: { value in
                       store.s.automaticUpdates = value
                       updates.configure(value)
                   }))
                .disabled(!updates.enabled)
        }
        Label(tr("Запросы идут на GitHub. История буфера, заметки и журнал остаются на Mac. Снегирь проверяет подпись обновления перед установкой."), systemImage: "lock.shield")
            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
