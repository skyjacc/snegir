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
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let i = image ?? ClipStore.shared.picture(clip, side: side) { Image(nsImage: i).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6)) } else { Text(clip.title).font(.system(size: 13)) }
        }
        .onAppear { load() }
        .onChange(of: clip.id) { image = nil; load() }
    }
    private func load() {
        let id = clip.id
        // Held here as well: macOS empties the cache when memory runs short.
        if let i = ClipStore.shared.picture(clip, side: side) { image = i } else { ClipStore.shared.paint(clip, side: side) { if id == clip.id { image = $0 } } }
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

struct ClipPanelView: View {
    @ObservedObject var state: ClipPanelState
    @ObservedObject var store = ClipStore.shared
    @ObservedObject private var access = Access.shared
    var choose: () -> Void
    @FocusState private var focus: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: state.source == nil ? "magnifyingglass" : "wand.and.stars").font(.system(size: 18, weight: .semibold)).foregroundStyle(Look.pearl)
                if state.source == nil {
                    TextField("", text: $state.query, prompt: Text(tr("Найти в скопированном")).foregroundStyle(Look.fog)).textFieldStyle(.plain).font(.system(size: 20)).focused($focus)
                    if store.textTooLarge {
                        Label(tr("Текст больше \(ClipStore.textLimitMB) МБ не сохранён"), systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12)).foregroundStyle(Look.pearl).fixedSize()
                    }
                } else {
                    Text(access.accessibility ? tr("Изменить и вставить") : tr("Изменить и скопировать")).font(.system(size: 20))
                    Spacer()
                }
                if store.copyFailed {
                    Label(tr("Не удалось скопировать"), systemImage: "exclamationmark.triangle")
                        .font(.system(size: 12)).foregroundStyle(Look.pearl).fixedSize()
                }
            }
            .padding(.horizontal, 20).frame(height: 60)

            if state.source == nil {
                HStack(spacing: 6) {
                    pill(tr("Всё"), nil)
                    ForEach(ClipKind.allCases, id: \.self) { pill($0.title, $0) }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.bottom, 10)
            }

            HStack(spacing: 0) {
                list.frame(width: 400)
                Rectangle().fill(Look.slate).frame(width: 1)
                ZStack(alignment: .topLeading) {
                    if state.presented { detail }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(18)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 14) {
                if access.accessibility { hint("↩", tr("вставить")) }
                else { hint("↩", tr("скопировать")); hint("⌘V", tr("вставить")) }
                if let clip = state.selected {
                    if !clip.readable.isEmpty {
                        hint("⇧↩", clip.kind == .image ? tr("только текст") : tr("без стиля"))
                        hint("⌘K", tr("изменить"))
                    }
                    hint("⌘P", clip.pinned ? tr("открепить") : tr("закрепить"))
                    hint("⌘⌫", tr("удалить"))
                } else if state.source != nil { hint("⎋", tr("назад")) }
                Spacer()
            }
            .padding(.horizontal, 20).frame(height: 40).background(Look.slate.opacity(0.5))
        }
        .foregroundStyle(Look.snow)
        .frame(width: 760, height: 480)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modifier(GlassBack(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)))
        .environment(\.colorScheme, .dark)
        .onAppear { focus = true }
        .onChange(of: state.opened) { focus = true }
        .onChange(of: state.source) { if state.source == nil { focus = true } }
    }

    private func pill(_ t: String, _ k: ClipKind?) -> some View {
        let selected = state.kind == k
        return Button {
            state.kind = k
            focus = true
        } label: {
            HStack(spacing: 5) {
                Text(t).font(.system(size: 13, weight: .medium))
                Text("\(state.matches(k).count)").font(.system(size: 11, weight: .medium)).monospacedDigit().opacity(0.72)
            }
            .lineLimit(1).padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(selected ? Look.pearl : Look.slate))
            .foregroundStyle(selected ? Look.ink : Look.snow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func hint(_ k: String, _ t: String) -> some View {
        HStack(spacing: 5) { Text(k).fontWeight(.semibold); Text(t).foregroundStyle(Look.fog) }.font(.system(size: 12))
    }

    private var list: some View {
        // A filtered row must keep the identity of its copy, never its old position.
        let entries = state.list
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if state.source != nil {
                        ForEach(Array(state.transforms.enumerated()), id: \.offset) { i, t in row(i) { Text(t.0.title).font(.system(size: 14)); Spacer() } }
                    } else {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { i, c in
                            row(i) {
                                Image(systemName: c.kind.icon).font(.system(size: 13)).foregroundStyle(i == state.index ? Look.ink.opacity(0.65) : Look.fog).frame(width: 20)
                                if c.kind == .image { Text(c.title).font(.system(size: 13)) } else { ClipPreview(clip: c) }
                                Spacer(minLength: 4)
                                if c.pinned { Image(systemName: "pin.fill").font(.system(size: 11)) }
                                if i < 9 { Text("⌘\(i + 1)").font(.system(size: 11)).foregroundStyle(i == state.index ? Look.ink.opacity(0.65) : Look.fog) }
                            }
                        }
                    }
                }.padding(8)
            }
            .onChange(of: state.scrollRequest) {
                if state.source != nil { scroll.scrollTo(state.index) }
                else if entries.indices.contains(state.index) { scroll.scrollTo(entries[state.index].id) }
            }
            .onChange(of: state.opened) { if let first = entries.first { scroll.scrollTo(first.id, anchor: .top) } }
            .overlay {
                if state.preparing {
                    ProgressView(tr("Подготовка вариантов…")).controlSize(.small)
                } else if state.count == 0 {
                    Text(state.source != nil ? tr("Нечего менять") : store.items.isEmpty ? tr("Скопируй что-нибудь, и оно появится здесь") : tr("Ничего не нашлось"))
                        .font(.system(size: 14)).foregroundStyle(Look.fog)
                }
            }
        }
    }

    private func row<V: View>(_ i: Int, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 8, content: content)
            .padding(.horizontal, 10).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(i == state.index ? Look.pearl : .clear))
            .foregroundStyle(i == state.index ? Look.ink : Look.snow)
            .contentShape(Rectangle())
            .background { ClipHover { state.hover(i) } }
            .onTapGesture { state.index = i; choose() }
    }

    @ViewBuilder private var detail: some View {
        if state.source != nil {
            if state.transforms.indices.contains(state.index) { LongText(text: state.transforms[state.index].1, mono: true).id(state.index) }
        } else if state.list.indices.contains(state.index) {
            let c = state.list[state.index]
            VStack(alignment: .leading, spacing: 10) {
                if c.kind == .image {
                    ClipPreview(clip: c, lines: 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !c.readable.isEmpty { LongText(text: c.readable, size: 12).frame(height: 96) }
                } else if c.kind == .color {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: c.text) ?? .clear).frame(maxHeight: .infinity)
                } else {
                    LongText(text: c.kind == .file ? c.paths.joined(separator: "\n") : c.text, mono: c.kind == .code)
                }
                Text([c.app, c.date.formatted(.relative(presentation: .named).locale(Language.locale))].filter { !$0.isEmpty }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(Look.fog)
            }.id(c.id)
        }
    }
}
