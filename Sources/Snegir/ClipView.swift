// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

struct ClipPreview: View {
    let clip: Clip
    var lines = 1
    var body: some View {
        switch clip.kind {
        case .image:
            ClipPicture(clip: clip, side: ClipStore.sides[lines > 4 ? 1 : 0])
        case .color:
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(hex: clip.text) ?? .clear).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.2)))
                    .frame(width: lines > 1 ? 44 : 20, height: lines > 1 ? 44 : 20)
                Text(clip.text)
            }.font(.system(size: 13))
        default:
            Text(clip.title.prefix(600).trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 13, design: clip.kind == .code ? .monospaced : .default)).lineLimit(lines).multilineTextAlignment(.leading)
        }
    }
}

/// Shows the size first and the picture as soon as it is unpacked.
private struct ClipPicture: View {
    let clip: Clip
    let side: Int
    @ViewState private var image: NSImage?
    @ViewState private var requested: UUID?
    var body: some View {
        Group {
            if let i = image ?? ClipStore.shared.picture(clip, side: side) { Image(nsImage: i).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6)) } else { Text(clip.title).font(.system(size: 13)) }
        }
        .onAppear { load() }
        .onChange(of: clip.id) { image = nil; load() }
        .onDisappear { requested = nil }
    }
    private func load() {
        let id = clip.id
        requested = id
        // Held here as well: macOS empties the cache when memory runs short.
        if let i = ClipStore.shared.picture(clip, side: side) { image = i } else { ClipStore.shared.paint(clip, side: side) { if id == requested { image = $0 } } }
    }
}

extension Color {
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        if h.count == 6 { h += "FF" }
        guard h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        self.init(.sRGB, red: Double(v >> 24 & 255) / 255, green: Double(v >> 16 & 255) / 255, blue: Double(v >> 8 & 255) / 255, opacity: Double(v & 255) / 255)
    }
}

/// TextKit lays out a whole paragraph at a time. Break up very long lines for display only.
final class ClipTextView: NSTextView {
    private var original = ""
    private var breaks = IndexSet()

    func show(_ text: String) {
        guard original != text else { return }
        original = text
        breaks.removeAll()
        let source = text as NSString, block = 4096
        var start = 0, copied = 0
        var display = ""
        while start + block < source.length {
            let line = source.rangeOfCharacter(from: .newlines, options: .backwards, range: NSRange(location: start, length: block))
            if line.location != NSNotFound { start = NSMaxRange(line); continue }
            start = NSMaxRange(source.rangeOfComposedCharacterSequence(at: start + block - 1))
            guard start < source.length else { break }
            display += source.substring(with: NSRange(location: copied, length: start - copied))
            breaks.insert(start + breaks.count)
            display += "\n"
            copied = start
        }
        string = copied == 0 ? text : display + source.substring(from: copied)
        scrollToBeginningOfDocument(nil)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return false }
        let r = selectedRange()
        guard r.location != NSNotFound, r.length > 0 else { return false }
        let start = r.location - breaks.count(in: 0..<r.location)
        let end = NSMaxRange(r) - breaks.count(in: 0..<NSMaxRange(r))
        guard end > start else { return false }
        return board.setString((original as NSString).substring(with: NSRange(location: start, length: end - start)), forType: .string)
    }
}

/// Let AppKit lay out the visible part of a copy. Keep the full string for scrolling and selection.
struct LongText: NSViewRepresentable {
    let text: String
    var mono = false
    var size: CGFloat = 13

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ClipTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isRichText = false
            view.drawsBackground = false
            view.textContainer?.lineFragmentPadding = 0
            view.layoutManager?.allowsNonContiguousLayout = true
            view.font = mono ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
            view.textColor = NSColor(white: 0.95, alpha: 1)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? ClipTextView)?.show(text)
    }
}

/// The panel stays over another active app. Track motion there too, without stealing clicks
/// or changing the keyboard selection when rows scroll under a stationary pointer.
private struct ClipHover: NSViewRepresentable {
    let select: () -> Void

    final class Area: NSView {
        var select: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseMoved(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { select?() }
        }
    }

    func makeNSView(context: Context) -> Area {
        let area = Area()
        area.clipsToBounds = true
        area.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved], owner: area))
        return area
    }

    func updateNSView(_ area: Area, context: Context) { area.select = select }
}

/// Observation lives in the detail view. Recognition never writes to the pasteboard.
struct RecognitionLabel: View {
    let progress: Reading.Progress
    let priority: Bool
    var request: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch progress {
            case .reading:
                ProgressView().controlSize(.small)
                Text(tr("Распознаю текст. Картинку уже можно скопировать."))
            case .queued:
                Image(systemName: "text.viewfinder")
                Text(priority ? tr("Эта картинка следующая") : tr("В очереди на распознавание"))
                if !priority {
                    Spacer(minLength: 0)
                    Button(tr("Читать следующей"), action: request).fixedSize()
                }
            case .waiting:
                Label(tr("Распознавание затянулось. Повторю через минуту."), systemImage: "clock")
            case .failed:
                Label(tr("Не удалось прочитать текст"), systemImage: "exclamationmark.circle")
                Spacer(minLength: 0)
                Button(tr("Проверить снова"), action: request).fixedSize()
            case .paused:
                Label(tr("Распознавание на паузе"), systemImage: "pause.circle")
            case .empty:
                Label(tr("Текст не найден"), systemImage: "text.viewfinder")
            case .off, .done: EmptyView()
            }
        }
        .font(.system(size: 12)).foregroundStyle(Look.pearl)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct RecognitionNote: View {
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var settings = Store.shared
    let clip: Clip
    var body: some View {
        if settings.s.readImages {
            RecognitionLabel(progress: store.progress(clip), priority: store.priority == clip.id) { store.retryReading(clip) }
        }
    }
}

struct ClipPanelView: View {
    @ThemePalette private var palette
    @ObservedObject var state: ClipPanelState
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var access = Access.shared
    var choose: () -> Void
    var copyOnly: () -> Void = {}
    var plain: () -> Void = {}
    var dismiss: () -> Void = {}
    @FocusState private var focus: Bool

    private var canPaste: Bool { access.control.canPaste && state.acceptsPaste }
    private var hasFilters: Bool { !state.query.isEmpty || state.kind != nil || state.pinnedOnly }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if state.source == nil { filters }
            Rectangle().fill(Look.slate).frame(height: 1)
            GeometryReader { space in
                HStack(spacing: 0) {
                    list.frame(width: floor(space.size.width * 0.46))
                    Rectangle().fill(Look.slate).frame(width: 1)
                    ZStack(alignment: .topLeading) {
                        if state.presented { detail }
                    }
                    .padding(17).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.black.opacity(0.12))
                }
            }
            footer
        }
        .foregroundStyle(Look.snow)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modifier(GlassBack(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
        .environment(\.colorScheme, .dark)
        .onAppear { focus = true }
        .onChange(of: state.opened) { focus = true }
        .onChange(of: state.source) { if state.source == nil { focus = true } }
    }

    private var topBar: some View {
        HStack(spacing: 11) {
            if state.source == nil {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(palette[.filters].mark)
                TextField(tr("Найти в скопированном"), text: $state.query,
                          prompt: Text(tr("Найти в скопированном")).foregroundStyle(Look.fog))
                    .textFieldStyle(.plain).font(.system(size: 18)).focused($focus)
                if !state.query.isEmpty {
                    tool("xmark.circle.fill", tr("Сбросить поиск")) { state.query = ""; focus = true }
                }
                if store.paused {
                    Button { store.paused = false } label: {
                        Label(store.pauseLabel, systemImage: "pause.fill")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Look.pearl)
                    }.buttonStyle(.plain).help(tr("Возобновить историю"))
                }
                if store.textTooLarge {
                    warning(tr("Текст больше \(ClipStore.textLimitMB) МБ не сохранён"))
                } else if store.saveFailed {
                    warning(tr("История не записана на диск"))
                } else if access.pasteboard == .denied {
                    warning(tr("macOS запретила чтение"))
                }
            } else {
                tool("chevron.left", tr("Назад")) { state.source = nil; state.selectFirst() }
                Text(canPaste ? tr("Изменить и вставить") : tr("Изменить и скопировать"))
                    .font(.system(size: 18, weight: .semibold))
                Spacer(minLength: 0)
            }
            if store.copyFailed { warning(tr("Не удалось скопировать")) }
            tool("xmark", tr("Закрыть окно"), dismiss)
        }.padding(.horizontal, 18).frame(height: 57)
    }

    private func warning(_ title: String) -> some View {
        Label(title, systemImage: "exclamationmark.triangle").font(.system(size: 12))
            .foregroundStyle(Look.pearl).lineLimit(2).fixedSize(horizontal: false, vertical: true)
    }

    private func tool(_ icon: String, _ title: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon) }
            .buttonStyle(SquareButton(on: on, size: 28, role: .filters)).help(title).accessibilityLabel(title)
    }

    private var filters: some View {
        HStack(spacing: 6) {
            pill(tr("Всё"), nil)
            ForEach(ClipKind.allCases, id: \.self) { pill($0.title, $0) }
            Spacer(minLength: 0)
            tool(state.pinnedOnly ? "pin.fill" : "pin", tr("Только закреплённые") + "   ⇧⌘P", on: state.pinnedOnly) {
                state.pinnedOnly.toggle()
                focus = true
            }.accessibilityAddTraits(state.pinnedOnly ? .isSelected : [])
        }.padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func pill(_ title: String, _ kind: ClipKind?) -> some View {
        let selected = state.kind == kind
        let count = state.presented ? state.matches(kind).count : 0
        return Button {
            state.kind = kind
            focus = true
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(state.searching ? "…" : String(count)).font(.system(size: 11, weight: .medium)).monospacedDigit().opacity(selected ? 1 : 0.8)
            }
            .lineLimit(1).minimumScaleFactor(0.85).padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(selected ? palette[.filters].fill : Look.slate))
            .overlay(Capsule().strokeBorder(selected ? palette[.filters].outline : .clear).allowsHitTesting(false))
            .foregroundStyle(selected ? palette[.filters].text : Look.snow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title + "   ⌘[   ⌘]")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if state.source != nil {
                Button { state.source = nil; state.selectFirst() } label: { hint("⎋", tr("назад")) }.buttonStyle(.plain)
            } else if state.presented, let clip = state.selected {
                if !clip.readable.isEmpty {
                    Button(action: plain) { hint("⇧↩", clip.kind == .image ? tr("только текст") : tr("без стиля")) }.buttonStyle(.plain)
                }
            }
            if !canPaste { hint("⌘V", tr("вставить")) }
            Spacer(minLength: 2)
            if canPaste {
                Button(action: copyOnly) { hint("⌘↩", tr("скопировать")) }.buttonStyle(.plain)
                    .disabled(!state.presented || state.count == 0)
            }
            Button(action: choose) {
                HStack(spacing: 8) {
                    Text(canPaste ? tr("Вставить") : tr("Скопировать"))
                    Image(systemName: "return")
                }
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(palette[.filters].fill)).foregroundStyle(palette[.filters].text)
                .overlay(Capsule().strokeBorder(palette[.filters].outline).allowsHitTesting(false))
                .opacity(state.presented && state.count > 0 ? 1 : 0.45)
                .contentShape(Capsule())
            }.buttonStyle(.plain).disabled(!state.presented || state.count == 0)
        }
        .padding(.horizontal, 18).frame(height: 52).background(Look.slate.opacity(0.48))
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Text(key).fontWeight(.semibold).padding(.horizontal, 6).frame(height: 21)
                .background(RoundedRectangle(cornerRadius: 5).fill(Look.slate))
            Text(text).foregroundStyle(Look.fog)
        }.font(.system(size: 12)).lineLimit(1).contentShape(Rectangle())
    }

    private var list: some View {
        let entries = state.presented && state.source == nil ? state.list : []
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 3) {
                    if state.source != nil {
                        ForEach(Array(state.transforms.enumerated()), id: \.offset) { i, t in
                            row(i, id: nil) { Text(t.0.title).font(.system(size: 14)); Spacer() }
                        }
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { i, clip in
                            row(i, id: clip.id) {
                                Image(systemName: clip.kind.icon).font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(i == state.index ? palette[.selection].text : Look.pearl).frame(width: 22)
                                if clip.kind == .image { Text(clip.title).font(.system(size: 13)) }
                                else { ClipPreview(clip: clip) }
                                Spacer(minLength: 3)
                                if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 11)) }
                                if i < 9 { Text("⌘\(i + 1)").font(.system(size: 11, weight: .medium)).opacity(i == state.index ? 1 : 0.75) }
                            }
                        }
                    }
                }.padding(9)
            }
            .onChange(of: state.scrollRequest) {
                if state.source != nil { scroll.scrollTo(state.index) }
                else if entries.indices.contains(state.index) { scroll.scrollTo(entries[state.index].id) }
            }
            .onChange(of: state.opened) { if let first = entries.first { scroll.scrollTo(first.id, anchor: .top) } }
            .overlay {
                if state.presented && state.count == 0 { emptyList }
            }
        }
    }

    @ViewBuilder private var emptyList: some View {
        if state.preparing || state.searching {
            ProgressView(state.preparing ? tr("Подготовка вариантов…") : tr("Ищу в истории…")).controlSize(.small)
        } else {
            VStack(spacing: 12) {
                Image(systemName: state.pinnedOnly ? "pin.slash" : "doc.text.magnifyingglass")
                    .font(.system(size: 27)).foregroundStyle(Look.pearl)
                Text(state.source != nil ? tr("Нечего менять") :
                    store.paused && store.items.isEmpty ? store.pauseLabel :
                    store.items.isEmpty ? tr("Скопируй что-нибудь, и оно появится здесь") : tr("Ничего не нашлось"))
                    .font(.system(size: 14)).foregroundStyle(Look.fog).multilineTextAlignment(.center)
                if hasFilters, state.source == nil {
                    Button(tr("Сбросить фильтры")) { state.clearFilters(); focus = true }
                }
            }.padding(22)
        }
    }

    private func row<V: View>(_ i: Int, id: UUID?, @ViewBuilder _ content: () -> V) -> some View {
        let selected = i == state.index
        return Button {
            if let id {
                guard state.select(id) else { return }
            } else {
                guard state.source != nil, state.transforms.indices.contains(i) else { return }
                state.index = i
            }
            choose()
        } label: {
            HStack(spacing: 8, content: content)
                .padding(.horizontal, 11).frame(height: 41)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(selected ? palette[.selection].fill : .clear))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? palette[.selection].outline : .clear).allowsHitTesting(false))
                .foregroundStyle(selected ? palette[.selection].text : Look.snow)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .background {
            ClipHover {
                if let id, !(state.list.indices.contains(i) && state.list[i].id == id) { return }
                state.hover(i)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if state.source != nil {
            if state.transforms.indices.contains(state.index) { LongText(text: state.transforms[state.index].1, mono: true).id(state.index) }
        } else if let clip = state.selected {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text(clip.kind.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Look.pearl)
                    Spacer(minLength: 4)
                    if !clip.readable.isEmpty {
                        tool("wand.and.stars", tr("изменить") + "   ⌘K") { state.transformSelected() }
                    }
                    tool(clip.pinned ? "pin.fill" : "pin", (clip.pinned ? tr("открепить") : tr("закрепить")) + "   ⌘P", on: clip.pinned) {
                        if state.select(clip.id) { state.togglePin() }
                    }
                    tool("trash", tr("удалить") + "   ⌘⌫") {
                        if state.select(clip.id) { state.removeSelected() }
                    }
                }
                if clip.kind == .image {
                    ClipPreview(clip: clip, lines: 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !clip.readable.isEmpty { LongText(text: clip.readable, size: 12).frame(height: 86) }
                    else { RecognitionNote(clip: clip) }
                } else if clip.kind == .color {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: clip.text) ?? .clear).frame(maxHeight: .infinity)
                    Text(clip.text).font(.system(size: 16, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                } else {
                    LongText(text: clip.kind == .file ? clip.paths.joined(separator: "\n") : clip.text, mono: clip.kind == .code)
                }
                HStack(spacing: 6) {
                    Text([clip.app, clip.date.formatted(.relative(presentation: .named).locale(Language.locale))]
                        .filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                    Spacer(minLength: 0)
                    if let size = clip.size { Text(size) }
                    else if !clip.text.isEmpty {
                        Text(Int64(clip.text.utf8.count).formatted(.byteCount(style: .file).locale(Language.locale)))
                    }
                }.font(.system(size: 12)).foregroundStyle(Look.fog)
            }.id(clip.id)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "text.viewfinder").font(.system(size: 34, weight: .light))
                Text(tr("Предпросмотр")).font(.system(size: 13, weight: .medium))
            }.foregroundStyle(Look.fog).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
