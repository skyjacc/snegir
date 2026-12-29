// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

/// The date, and under it what comes next.
private struct TodayColumn: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var agenda = Agenda.shared
    @ObservedObject var permissions = Permissions.shared
    var body: some View {
        TimelineView(.everyMinute) { c in
            if store.s.calendar, agenda.allowed { list(c.date).frame(width: 196) } else { date(c.date).frame(width: 128) }
        }
        .environment(\.locale, Language.locale)
    }

    private func date(_ d: Date) -> some View {
        VStack(spacing: 0) {
            Text(d, format: .dateTime.weekday(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
            Text(d, format: .dateTime.day()).font(.system(size: 52, weight: .bold)).foregroundStyle(Look.pearl)
            Text(d, format: .dateTime.month(.wide)).font(.system(size: 13)).foregroundStyle(Look.fog)
            if store.s.calendar {
                Button { if permissions.busy { permissions.stopWaiting() } else { permissions.askCalendar() } } label: {
                    Text(permissions.busy ? tr("Не ждать") : tr("Показать встречи")).font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(Look.slate)).contentShape(Capsule())
                }.buttonStyle(.plain).padding(.top, 8)
            }
        }
    }

    private func list(_ d: Date) -> some View {
        let next = Agenda.upcoming(agenda.meetings, now: d).prefix(2)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text(d, format: .dateTime.day()).font(.system(size: 38, weight: .bold)).foregroundStyle(Look.pearl)
                VStack(alignment: .leading, spacing: 0) {
                    Text(d, format: .dateTime.weekday(.wide))
                    Text(d, format: .dateTime.month(.wide))
                }.font(.system(size: 12)).foregroundStyle(Look.fog)
            }
            if next.isEmpty { Text(tr("Сегодня и завтра встреч больше нет")).font(.system(size: 12)).foregroundStyle(Look.fog).fixedSize(horizontal: false, vertical: true) }
            ForEach(next) { m in
                Button { NotchState.shared.close(); Agenda.openCalendar() } label: {
                    HStack(spacing: 8) {
                        Capsule().fill(m.color.map(Color.init(nsColor:)) ?? Look.pearl).frame(width: 3, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title.isEmpty ? tr("Без названия") : m.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(Agenda.when(m, now: d)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HomeTab: View {
    @ObservedObject var music = NowPlaying.shared
    var body: some View {
        HStack(spacing: 18) {
            if music.players.count > 1 {
                ScrollView(showsIndicators: false) { VStack(spacing: 8) { ForEach(music.players, id: \.key) { PlayerRow(track: $0) } } }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: CGFloat(min(3, music.players.count)) * (PlayerRow.height + 8) - 8)
                    .frame(maxWidth: .infinity)
            } else { single }
            TodayColumn().padding(.horizontal, 10).frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Look.slate.opacity(0.6)))
        }
    }

    @ViewBuilder private var single: some View {
        PlayerCover(track: music.track, size: 104)
        VStack(alignment: .leading, spacing: 5) {
            Text(music.track?.title ?? tr("Ничего не играет")).font(.system(size: 17, weight: .semibold)).lineLimit(1)
            Text(music.track.map { $0.artist ?? "" } ?? tr("Включи музыку или видео")).font(.system(size: 13)).foregroundStyle(Look.fog).lineLimit(1)
            if let t = music.track, let d = t.duration, d > 0 {
                TimelineView(.periodic(from: .now, by: t.playing ? 1 : 3600)) { c in
                    HStack(spacing: 8) {
                        Text(Countdown.text(t.elapsed(at: c.date)))
                        Progress(part: t.elapsed(at: c.date) / d).frame(height: 5)
                        Text(Countdown.text(d))
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Look.fog)
                }
            }
            PlayerButtons(track: music.track, size: 34).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Progress: View {
    @ThemePalette private var palette
    var part: Double
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Look.slate).overlay(alignment: .leading) { Capsule().fill(palette[.playback].mark).frame(width: g.size.width * min(1, max(0, part))) }
        }
    }
}

/// The cover with the program's icon in its corner.
private struct PlayerCover: View {
    @ObservedObject var music = NowPlaying.shared
    var track: Track?
    var size: CGFloat
    var body: some View {
        Group {
            if let t = track, let i = music.art(t) {
                Color.clear.overlay(Image(nsImage: i).resizable().scaledToFill())
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.155, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let app = music.icon(t) { Image(nsImage: app).resizable().frame(width: size < 60 ? 20 : 30, height: size < 60 ? 20 : 30).offset(x: size < 60 ? 5 : 7, y: size < 60 ? 3 : 7) }
                    }
            } else if let t = track, let i = music.icon(t) { Image(nsImage: i).resizable() }
            else {
                RoundedRectangle(cornerRadius: size * 0.19, style: .continuous).fill(Look.slate)
                    .overlay(Image(systemName: "music.note").font(.system(size: size / 3)).foregroundStyle(Look.fog))
            }
        }
        .frame(width: size, height: size)
    }
}

private struct PlayerButtons: View {
    @ObservedObject private var music = NowPlaying.shared
    var track: Track?
    var size: CGFloat
    var body: some View {
        HStack(spacing: size > 30 ? 8 : 5) {
            if let t = track, !music.obeys(t) {
                Button { NowPlaying.shared.show(t) } label: { Image(systemName: "arrow.up.forward.app") }
                    .help(tr("macOS даёт управлять этой программой, только когда она играла последней. Кнопка откроет её.")).accessibilityLabel(tr("Открыть программу"))
            } else {
                button("backward.fill", .previous, track?.previous).accessibilityLabel(tr("Предыдущий трек"))
                button(track?.playing == true ? "pause.fill" : "play.fill", .toggle, true).accessibilityLabel(tr("Играть или пауза"))
                button("forward.fill", .next, track?.next).accessibilityLabel(tr("Следующий трек"))
            }
        }
        .buttonStyle(SquareButton(size: size))
    }
    private func button(_ icon: String, _ o: Order, _ can: Bool?) -> some View {
        Button { if let track { NowPlaying.shared.order(o, track) } else { Run.act(.sys(o.key)) } } label: { Image(systemName: icon).opacity(can == false ? 0.3 : 1) }.buttonStyle(SquareButton(on: o == .toggle, size: size)).disabled(can == false)
    }
}

/// One of several programs that play something.
private struct PlayerRow: View {
    static let height: CGFloat = 44
    var track: Track
    var body: some View {
        HStack(spacing: 14) {
            Button { NowPlaying.shared.show(track) } label: { PlayerCover(track: track, size: 40) }.buttonStyle(.plain).help(tr("Открыть программу")).accessibilityLabel(tr("Открыть программу"))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let a = track.artist, !a.isEmpty { Text(a).font(.system(size: 11)).foregroundStyle(Look.fog).lineLimit(1) }
                if let d = track.duration, d > 0 {
                    TimelineView(.periodic(from: .now, by: track.playing ? 1 : 3600)) { c in Progress(part: track.elapsed(at: c.date) / d) }.frame(height: 3).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayerButtons(track: track, size: 30)
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .contain).accessibilityLabel(track.title ?? "")
    }
}
