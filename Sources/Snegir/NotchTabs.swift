// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

final class AirDrop: NSObject, NSSharingServiceDelegate {
    private static let shared = AirDrop()
    private var service: NSSharingService?
    private var hidden: NSWindow?
    private var before: NSRunningApplication?

    /// Opens the system's own window with the people nearby.
    static func send(_ paths: [String]) {
        let files = paths.filter(FileManager.default.fileExists).map { URL(fileURLWithPath: $0) }
        NotchState.shared.close()
        guard let s = NSSharingService(named: .sendViaAirDrop), !files.isEmpty, s.canPerform(withItems: files) else {
            NotchState.shared.flash(icon: "exclamationmark.triangle.fill", text: tr("Не вышло"), seconds: 3)
            return
        }
        shared.finish()
        shared.start(s, AppDelegate.shared?.window)
        s.perform(withItems: files)
    }

    /// AirDrop brings Snegir to the front, and settings left open in the background would come along.
    func start(_ s: NSSharingService, _ settings: NSWindow?) {
        s.delegate = self
        service = s // it has to stay while its window is open
        guard !NSApp.isActive else { return }
        before = NSWorkspace.shared.frontmostApplication
        if let settings, settings.isVisible { hidden = settings; settings.orderOut(nil) }
    }

    func finish() {
        if let hidden, !hidden.isVisible { hidden.orderBack(nil) } // it may have been opened again meanwhile
        if NSApp.isActive { before?.activate() }
        hidden = nil; before = nil; service = nil
    }

    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { finish() }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) { finish() } // also when cancelled
}

struct TimerTab: View {
    @ObservedObject var timer = Countdown.shared
    var body: some View {
        if timer.active {
            HStack(spacing: 26) {
                TimelineView(.periodic(from: .now, by: 0.5)) { c in
                    let left = timer.remaining(c.date)
                    HStack(spacing: 26) {
                        Circle().stroke(Look.slate, lineWidth: 10)
                            .overlay(Circle().trim(from: 0, to: timer.total > 0 ? left / timer.total : 0)
                                .stroke(Look.pearl, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90)))
                            .frame(width: 96, height: 96)
                        Text(Countdown.text(left)).font(.system(size: 54, weight: .bold)).monospacedDigit().frame(minWidth: 170, alignment: .leading)
                    }
                }
                Button { timer.togglePause() } label: { Image(systemName: timer.paused == nil ? "pause.fill" : "play.fill") }
                    .buttonStyle(SquareButton(on: true, size: 46)).accessibilityLabel(timer.paused == nil ? tr("Пауза") : tr("Продолжить"))
                Button { timer.cancel() } label: { Image(systemName: "xmark") }.buttonStyle(SquareButton(size: 46)).accessibilityLabel(tr("Сбросить"))
            }
        } else {
            VStack(spacing: 14) {
                HStack(spacing: 16) {
                    Button { timer.minutes = max(1, timer.minutes - (timer.minutes > 10 ? 5 : 1)) } label: { Image(systemName: "minus") }.buttonStyle(SquareButton(size: 40)).accessibilityLabel(tr("Меньше"))
                    Text(tr("\(timer.minutes) мин")).font(.system(size: 40, weight: .bold)).monospacedDigit().frame(width: 190)
                    Button { timer.minutes = min(180, timer.minutes + (timer.minutes >= 10 ? 5 : 1)) } label: { Image(systemName: "plus") }.buttonStyle(SquareButton(size: 40)).accessibilityLabel(tr("Больше"))
                    Button { timer.start(timer.minutes) } label: { Image(systemName: "play.fill") }.buttonStyle(SquareButton(on: true, size: 46)).accessibilityLabel(tr("Запустить"))
                }
                HStack(spacing: 8) {
                    ForEach([3, 5, 10, 15, 25, 45], id: \.self) { m in
                        Button { timer.start(m) } label: {
                            Text("\(m)").font(.system(size: 14, weight: .semibold)).frame(width: 54, height: 30).background(Capsule().fill(Look.slate)).contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityLabel(tr("\(m) минут"))
                    }
                }
            }
        }
    }
}

struct ShelfTab: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var state = NotchState.shared
    var body: some View {
        if store.s.shelf.isEmpty || state.dropping {
            HStack(spacing: 10) {
                place("tray.and.arrow.down.fill", state.dropping ? tr("На полку") : tr("Перетащи файлы сюда"), state.dropping && !state.overAirDrop)
                if state.dropping { place("dot.radiowaves.left.and.right", "AirDrop", state.overAirDrop).frame(width: NotchState.airDropWidth) }
            }
        } else {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.s.shelf, id: \.self) { path in
                            let url = URL(fileURLWithPath: path)
                            VStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 58, height: 58)
                                Text(url.lastPathComponent).font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(width: 92, height: 116)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
                            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
                            .contextMenu { Button(tr("Отправить по AirDrop")) { AirDrop.send([path]) } }
                            // The remove button must not wait for a possible second click
                            // on the file. The next action may already be Share All.
                            .overlay(alignment: .topTrailing) {
                                Button { store.s.shelf.removeAll { $0 == path } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 15))
                                        .frame(width: 28, height: 28).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).foregroundStyle(Look.fog)
                                .help(tr("Убрать с полки")).accessibilityLabel(tr("Убрать с полки"))
                            }
                        }
                    }
                }
                VStack(spacing: 10) {
                Button { AirDrop.send(store.s.shelf) } label: { Image(systemName: "dot.radiowaves.left.and.right") }.buttonStyle(SquareButton(size: 36)).help(tr("Отправить всё по AirDrop")).accessibilityLabel(tr("Отправить всё по AirDrop"))
                Button { store.s.shelf = [] } label: { Image(systemName: "trash") }.buttonStyle(SquareButton(size: 36)).help(tr("Очистить полку, файлы останутся на месте")).accessibilityLabel(tr("Очистить полку"))
                }
            }
        }
    }

    private func place(_ icon: String, _ text: String, _ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(on ? Look.pearl : Look.slate, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
            .overlay(VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 28)).foregroundStyle(on ? Look.pearl : Look.fog)
                Text(text).font(.system(size: 15, weight: .medium))
            })
    }
}

struct NotesTab: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        TextEditor(text: $store.s.notes)
            .font(.system(size: 14)).scrollContentBackground(.hidden).padding(8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
            .overlay(alignment: .topLeading) {
                if store.s.notes.isEmpty { Text(tr("Запиши мысль…")).font(.system(size: 14)).foregroundStyle(Look.fog).padding(EdgeInsets(top: 8, leading: 13, bottom: 0, trailing: 0)).allowsHitTesting(false) }
            }
    }
}

struct ClipsTab: View {
    @ObservedObject var clips = ClipStore.shared
    @State private var copied: UUID?
    var body: some View {
        if clips.items.isEmpty {
            Text(tr("Скопируй что-нибудь, и оно появится здесь")).font(.system(size: 15)).foregroundStyle(Look.fog)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(clips.items.prefix(12)) { c in
                        Button {
                            copied = clips.copy(c) ? c.id : nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if copied == c.id { copied = nil } }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ClipPreview(clip: c, lines: 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                Text(copied == c.id ? tr("Скопировано") : c.app).font(.system(size: 11)).foregroundStyle(copied == c.id ? Look.pearl : Look.fog).lineLimit(1)
                            }
                            .padding(10).frame(width: 150, height: 124)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Look.slate.opacity(0.6)))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
