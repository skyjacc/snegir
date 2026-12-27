// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

struct NotchPage: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), tr("На экране без чёлки её место в середине строки меню."), $store.s.notch)
            Divider()
            toggle(tr("Открывать наведением"), tr("Иначе открывается щелчком."), $store.s.notchHover)
            Divider()
            toggle(tr("Показывать события по бокам"), tr("Музыка, таймер, зарядка, громкость с трекпада."), $store.s.notchLive)
            Divider()
            toggle(tr("Уведомления в чёлке"), tr("Вместо баннера в углу. Под мышкой открывается карточка. В Центре уведомлений всё остаётся. Предупреждения с кнопками по-прежнему показывает macOS."), $store.s.notices)
            if store.s.notices {
                Divider()
                toggle(tr("Сразу показывать текст"), tr("Чёлка сама чуть опускается, и текст видно без мышки. Иначе приходит только строчка."), $store.s.noticeText)
            }
        }
        CalendarCard()
        Card(title: tr("Внутри")) {
            ForEach(NotchTab.allCases, id: \.self) { t in
                HStack(spacing: 12) {
                    Image(systemName: t.icon).foregroundStyle(Look.accent).frame(width: 24)
                    Text(t.title)
                    Spacer()
                    Text(note(t)).foregroundStyle(.secondary).font(.system(size: 13))
                }
            }
        }
    }
    private func note(_ t: NotchTab) -> String {
        switch t {
        case .home: tr("Трек из любой программы, дата и встречи")
        case .notices: tr("Последние 30, на диск не пишутся")
        case .timer: tr("От 1 минуты до 3 часов, со звуком")
        case .shelf: tr("Поднеси файлы к чёлке: на полку или сразу в AirDrop")
        case .notes: tr("Сохраняются сами")
        case .clips: tr("Последние копии, щелчок копирует снова")
        }
    }
}

private struct CalendarCard: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var agenda = Agenda.shared
    @ObservedObject var permissions = Permissions.shared
    var body: some View {
        Card {
            toggle(tr("Встречи из календаря"), tr("Ближайшие две рядом с датой. За 10 минут до начала чёлка показывает, сколько осталось."), $store.s.calendar)
            if store.s.calendar, !agenda.allowed {
                Divider()
                Row(title: tr("Нужен доступ к календарю"), note: tr("Снегирь только читает его и никуда не отправляет.")) {
                    Button(permissions.busy ? tr("Не ждать") : tr("Разрешить")) {
                        if permissions.busy { permissions.stopWaiting() } else { permissions.askCalendar() }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in agenda.check(store.s.notch && store.s.calendar) }
    }
}

struct WindowsPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var hotkeys = Hotkeys.shared
    private var systemTiling: Bool {
        UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: "EnableTilingByEdgeDrag") as? Bool ?? true
    }
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), nil, $store.s.windows)
            Divider()
            toggle(tr("Перетаскивать к краям"), tr("Верхний край разворачивает, бока делят пополам, углы дают четверть."), $store.s.dragSnap)
            if store.s.dragSnap, systemTiling, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 {
                HStack {
                    Text(tr("В macOS тоже включена раскладка у краёв. Две сразу мешают друг другу: выключи системную в разделе «Рабочий стол и Dock».")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(tr("Открыть")) { Access.shared.openPane("com.apple.Desktop-Settings.extension") }
                }
            }
            Divider()
            toggle(tr("Двигать за любое место с ⌃⌥"), tr("Левая кнопка двигает, правая меняет размер."), $store.s.dragAnywhere)
            Divider()
            Row(title: tr("Отступ между окнами"), note: nil) {
                HStack { SwiftUI.Slider(value: $store.s.gap, in: 0...24, step: 2).frame(width: 160); Text("\(Int(store.s.gap))").monospacedDigit().frame(width: 24) }
            }
        }
        Card(title: tr("Сочетания")) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 28), GridItem(.flexible())], spacing: 10) {
                ForEach(Snap.allCases, id: \.self) { s in
                    HStack {
                        Image(systemName: s.icon).foregroundStyle(Look.accent).frame(width: 24)
                        Text(s.title).lineLimit(1)
                        Spacer()
                        KeyRecorder(combo: store.s.hotkeys[s]) { k in
                            for (other, used) in store.s.hotkeys where used == k { store.s.hotkeys[other] = nil }
                            store.s.hotkeys[s] = k
                        }
                    }
                }
            }
            if !hotkeys.failed.isEmpty {
                Text(tr("Заняты другой программой: ") + hotkeys.failed.map(\.label).joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Look.accent)
            }
            Divider()
            HStack {
                Text(tr("Нажми половину ещё раз, и окно займёт две трети, затем треть.")).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button(tr("Вернуть как было")) { store.s.hotkeys = Snap.defaultHotkeys }
            }
        }
    }
}

struct HealthPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var health = Health.shared
    @State private var copied = false
    var body: some View {
        let n = health.now, f = Health.number
        VStack(alignment: .leading, spacing: 20) {
            Card(title: tr("Снегирь")) {
                row(tr("Кадры в секунду"), health.missed == 0 ? tr("Ни одного пропуска") : tr("Пропущено за всё время: \(health.missed)"), "\(Int(n.fps.rounded()))", health.frames, 60)
                Divider()
                row(tr("Процессор"), tr("Больше всего: \(f(health.worstCPU)) %"), "\(f(n.cpu)) %", health.work, 100)
                Divider()
                row(tr("Задержка клавиш и мыши"), n.delay == nil ? tr("Щёлкни мышкой или нажми ⌘, чтобы измерить.") : tr("Худшая: \(f(health.worstDelay)) мс"), n.delay.map { tr("\(f($0)) мс") } ?? tr("нет"))
                Divider()
                row(tr("Память"), nil, tr("\(Int(n.memory)) МБ"))
            }
            Card(title: tr("Весь Mac")) {
                row(tr("Задач в очереди"), n.load > Double(health.cores) ? tr("Больше, чем ядер (\(health.cores)): тормозить может сам Mac.") : tr("Ядер \(health.cores), запас есть."), f(n.load))
                Divider()
                row(tr("Нагрев"), nil, health.heat)
            }
            Card(title: tr("Журнал разработчика")) {
                Row(title: tr("Вести журнал"), note: tr("Целый день пишет в файл нагрузку, время работы функций и место каждого зависания. Без текстов и названий программ, хранит неделю, никуда не отправляет.")) {
                    Toggle(tr("Вести журнал"), isOn: $store.s.journal).labelsHidden().toggleStyle(.switch)
                }
                if Journal.running {
                    let j = Journal.now
                    Divider()
                    row(tr("Зависания"), j.freezes.last.map { tr("Последнее в \($0.date.formatted(date: .omitted, time: .standard)). Из-за Снегиря: \(j.ownFreezeCount)") } ?? tr("Пока ни одного"), "\(j.freezeCount)")
                    if let slow = j.counts.max(by: { $0.value.worst < $1.value.worst }), slow.value.worst > 0 {
                        Divider()
                        row(tr("Самая долгая функция"), slow.key, tr("\(f(slow.value.worst * 1000)) мс"))
                    }
                    Divider()
                    Row(title: tr("Файл журнала"), note: nil) { Button(tr("Показать")) { NSWorkspace.shared.activateFileViewerSelecting([Journal.today]) } }
                }
            }
            HStack(spacing: 14) {
                Button(copied ? tr("Скопировано") : tr("Скопировать отчёт")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(health.report, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                Text(store.s.journal ? tr("Отчёт включает и журнал.") : tr("Замеры идут, только пока открыта эта страница.")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .onAppear { health.start() }
        .onDisappear { health.stop() }
    }

    private func row(_ title: String, _ note: String?, _ value: String, _ line: [Double]? = nil, _ top: Double = 1) -> some View {
        Row(title: title, note: note) {
            if let line { Spark(values: line, top: top) }
            Text(value).font(.system(size: 15, weight: .semibold)).monospacedDigit().frame(minWidth: 62, alignment: .trailing)
        }
    }
}

struct ClipboardPage: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var clips = ClipStore.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @State private var sure = false
    var body: some View {
        AccessBanner()
        Card {
            toggle(tr("Включить"), nil, $store.s.clipboard)
            Divider()
            toggle(tr("Открывать двойным ⌘"), hotkeys.historyUnavailable ? nil : tr("Историю также открывает ⌃⌘V."), $store.s.doubleCommand)
                .disabled(!store.s.clipboard)
            if store.s.clipboard, hotkeys.historyUnavailable {
                Row(title: tr("Сочетание ⌃⌘V занято"), note: tr("Открой историю из меню Снегиря или освободи сочетание в другой программе.")) {
                    Button(tr("Проверить снова")) { hotkeys.retry() }
                }
            }
            Divider()
            toggle(tr("Копировать снимки ⌘⇧3"), tr("Нужен «Универсальный доступ». После сохранения снимок попадёт в буфер и историю. Файл и миниатюра останутся. macOS может запросить доступ к папке."), $store.s.copyScreenshots)
                .disabled(!store.s.clipboard)
            Divider()
            Row(title: tr("Хранить копий"), note: tr("Закреплённые не считаются.")) {
                Picker(tr("Хранить копий"), selection: $store.s.historyLimit) { ForEach([50, 100, 200, 500], id: \.self) { Text("\($0)").tag($0) } }.labelsHidden().frame(width: 90)
            }
            Divider()
            toggle(tr("Искать текст на картинках"), tr("Mac читает его сам, без интернета. ⇧↩ вставляет только текст."), $store.s.readImages)
            Divider()
            toggle(tr("Пауза"), tr("Пока включена, ничего не запоминается."), $clips.paused)
        }
        if Access.shared.clipboardNeedsAllowing {
            Card {
                Row(title: tr("macOS спрашивает о каждом чтении буфера"), note: tr("Разреши Снегирю «Вставку из других программ» в разделе «Конфиденциальность».")) {
                    Button(tr("Открыть")) { Access.shared.openPane("com.apple.preference.security?Privacy_Pasteboard") }
                }
            }
        }
        Card(title: tr("Личное")) {
            Text(tr("История хранится на этом Mac без шифрования. Снегирь пропускает помеченные пароли и распознанные номера карт. Перед копированием личных данных включи паузу.")).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            Button(tr("Очистить историю…"), role: .destructive) { sure = true }.disabled(clips.items.isEmpty)
                .confirmationDialog(tr("Удалить всю историю, кроме закреплённого?"), isPresented: $sure) { Button(tr("Удалить"), role: .destructive) { clips.clear() } }
        }
    }
}
