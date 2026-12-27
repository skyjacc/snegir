// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import SwiftUI

final class ClipPanelState: ObservableObject {
    @Published var query = "" { didSet { selectFirst() } }
    @Published var kind: ClipKind? { didSet { selectFirst() } }
    /// Follow an explicit choice through new copies, OCR results and pin changes.
    /// The initial row stays unbound so a just-finished copy appears first on open.
    private struct Selection { var row = 0; var id: UUID? }
    @Published private var selection = Selection()
    var index: Int {
        get {
            guard source == nil, let id = selection.id else { return selection.row }
            let rows = list
            if rows.indices.contains(selection.row), rows[selection.row].id == id { return selection.row }
            return rows.firstIndex { $0.id == id } ?? max(0, min(selection.row, rows.count - 1))
        }
        set {
            let id = source == nil && list.indices.contains(newValue) ? list[newValue].id : nil
            selection = Selection(row: newValue, id: id)
        }
    }
    @Published var source: Clip? { didSet { prepareTransforms() } }
    @Published private(set) var transforms: [(Transform, String)] = []
    @Published private var preparation: BlockOperation?
    var preparing: Bool { preparation != nil }
    @Published var opened = 0
    @Published var presented = true
    @Published private(set) var scrollRequest = 0

    func selectFirst() {
        selection = Selection()
        scrollRequest += 1
    }

    func move(_ step: Int) {
        index = max(0, min(count - 1, index + step))
        scrollRequest += 1
    }

    /// Following the mouse must never move the list under it.
    func hover(_ row: Int) {
        guard presented, row >= 0, row < count, row != index || (source == nil && selection.id == nil) else { return }
        index = row
    }

    var selected: Clip? { source == nil && list.indices.contains(index) ? list[index] : nil }

    func togglePin() {
        guard let current = selected else { return }
        ClipStore.shared.pin(current)
        index = list.firstIndex { $0.id == current.id } ?? 0
        scrollRequest += 1
    }

    // Every part of the window asks for these, several times for one letter, so they are worked out once.
    private struct Question: Equatable { var version: Int, query: String, language: String }
    private var asked: Question?, found: [Clip] = []
    private var groups: [ClipKind: [Clip]] = [:]
    private static let conversion: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.snegir.transforms"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    var list: [Clip] { matches(kind) }
    func matches(_ filter: ClipKind?) -> [Clip] {
        let q = Question(version: ClipStore.shared.version, query: query, language: Language.current)
        if q != asked {
            found = ClipStore.filter(ClipStore.shared.items, query: query, kind: nil)
            groups = Dictionary(grouping: found, by: \.kind)
            asked = q
        }
        return filter.map { groups[$0] ?? [] } ?? found
    }

    private static func changes(_ text: String, job: Operation? = nil) -> [(Transform, String)] {
        var result: [(Transform, String)] = []
        for k in Transform.allCases {
            if job?.isCancelled == true { return [] }
            if let value = autoreleasepool(invoking: { k.apply(text) }), value != text { result.append((k, value)) }
        }
        return result
    }

    private func prepareTransforms() {
        preparation?.cancel()
        preparation = nil
        transforms = []
        guard let text = source?.readable, !text.isEmpty else { return }
        // Small copies remain instant. Sorting and encoding a long document must not
        // lock the panel, and a late result must never replace a newer choice.
        guard text.utf8.count > 8_192 else { transforms = Self.changes(text); return }
        let job = BlockOperation()
        job.addExecutionBlock { [weak self, weak job] in
            guard let job else { return }
            let values = Self.changes(text, job: job)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.preparation === job, !job.isCancelled else { return }
                self.transforms = values
                self.preparation = nil
            }
        }
        preparation = job
        Self.conversion.addOperation(job)
    }

    /// A closed window is still laid out with every copy. With a search left in it, it would search again each time.
    func reset() {
        if !query.isEmpty { query = "" }
        if kind != nil { kind = nil }
        if source != nil { source = nil }
        if selection.row != 0 || selection.id != nil { selection = Selection() }
    }
    var count: Int { source == nil ? list.count : transforms.count }
}

final class ClipPanel: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
    let state = ClipPanelState()
    private var panel: Panel?
    private var monitor: Any?

    var ready: Bool { panel != nil }
    var visible: Bool { panel?.isVisible == true }
    func toggle() { panel?.isVisible == true ? close() : open() }

    /// The first time everything in the window has to be made, which takes half a second on a busy Mac.
    /// Called while nobody touches anything, so that the window comes at once later.
    func prepare() {
        guard panel == nil, Store.shared.s.clipboard else { return }
        make()
        if let panel { Journal.time("clips.prepare", slow: 1) { Self.warm(panel) } }
    }

    /// Lays out and draws a window that is not on the screen.
    static func warm(_ w: NSWindow) {
        guard let v = w.contentView else { return }
        v.layoutSubtreeIfNeeded()
        if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r) }
    }

    private func make() {
        state.presented = false
        let p = Panel(contentRect: CGRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .modalPanel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.contentView = NSHostingView(rootView: ClipPanelView(state: state, choose: { [weak self] in self?.choose() }))
        panel = p
    }

    func open() {
        guard Store.shared.s.clipboard else { return }
        Journal.step("the clipboard opens")
        if panel == nil { make() }
        ClipStore.shared.poll()
        state.reset(); state.presented = true; state.opened += 1
        let mouse = NSEvent.mouseLocation
        if let v = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            panel?.setFrameOrigin(CGPoint(x: v.midX - 380, y: v.midY - 480 / 2 + v.height * 0.08))
        }
        panel?.makeKeyAndOrderFront(nil)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, self.panel?.isKeyWindow == true else { return e }
                return self.key(e) ? nil : e
            }
        }
    }

    func close() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        state.presented = false
        panel?.orderOut(nil)
        state.reset()
    }

    func windowDidResignKey(_ n: Notification) { close() }

    private func key(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let cmd = mods == .command, code = Int(e.keyCode)
        // Only bare ⌘digits select history. The screenshot and global shortcuts belong to macOS.
        guard mods.isEmpty || cmd || mods == .shift else { return false }
        let current = state.selected
        switch code {
        case kVK_Escape: if state.source != nil { state.source = nil; state.selectFirst() } else { close() }
        case kVK_DownArrow where mods.isEmpty: state.move(1)
        case kVK_UpArrow where mods.isEmpty: state.move(-1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard !cmd else { return false }
            choose(plain: mods == .shift)
        case kVK_ANSI_K where cmd: if let c = current, !c.readable.isEmpty { state.source = c; state.selectFirst() }
        case kVK_ANSI_P where cmd: state.togglePin()
        case kVK_Delete where cmd: if let c = current { ClipStore.shared.delete(c); state.index = max(0, min(state.index, state.count - 1)) }
        default:
            let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if cmd, let i = digits.firstIndex(of: code), i < state.count { state.index = i; choose(); return true }
            // Editing shortcuts have no menu to come from in a menu bar app.
            if cmd, let a = [kVK_ANSI_A: #selector(NSText.selectAll(_:)), kVK_ANSI_V: #selector(NSText.paste(_:)), kVK_ANSI_C: #selector(NSText.copy(_:)), kVK_ANSI_X: #selector(NSText.cut(_:))][code] {
                return NSApp.sendAction(a, to: nil, from: nil)
            }
            return false
        }
        return true
    }

    func choose(plain: Bool = false) {
        if let source = state.source {
            guard state.transforms.indices.contains(state.index) else { return }
            guard ClipStore.shared.copy(source, text: state.transforms[state.index].1) else { return }
        } else {
            guard let c = state.selected else { return }
            // A picture without its style is the text in it.
            if plain && (c.kind == .file || c.readable.isEmpty) { return }
            guard ClipStore.shared.copy(c, plain: plain, text: plain && c.kind == .image ? c.readable : nil) else { return }
        }
        let change = ClipStore.shared.board.changeCount
        let target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        close()
        // Without Accessibility the copy is ready and ⌘V does the rest.
        guard AXIsProcessTrusted(), let target else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
            guard let self, !self.visible, Store.shared.s.clipboard, AXIsProcessTrusted(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
                  ClipStore.shared.board.changeCount == change else { return }
            Keys.press(kVK_ANSI_V, .maskCommand)
        }
    }
}
