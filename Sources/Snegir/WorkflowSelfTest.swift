// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Combine
import Carbon.HIToolbox

extension SelfTest {
    private static func interfaceTests(_ check: (Bool, String) -> Void) {
        if #available(macOS 15.4, *) {
            check(PasteboardAccess(.default).grant == .ask, "macOS must still ask before reading a new general pasteboard")
            check(PasteboardAccess(.ask) == .prompt && PasteboardAccess(.alwaysDeny) == .denied,
                  "repeated prompts and blocked reads have distinct explanations")
            check(PasteboardAccess(.alwaysAllow).grant == .on, "only a confirmed grant is marked allowed")
        }
        if #available(macOS 27.3, *) {
            check(ControlAccess.targetCheckingAvailable, "the target-specific system check is available")
        }
        let selected = ControlAccess(system: false, any: true, posts: false)
        let full = ControlAccess(system: true, any: true, posts: true)
        check(!selected.allowsWindow(nil) && !selected.allowsWindow(""), "limited access needs an identified target")
        check(full.allowsWindow(nil), "a globally trusted app can move a window with no bundle identifier")
        check(!selected.canMonitor(Settings()) && full.canMonitor(Settings()), "limited access cannot start the global input engine")
        let previousBuild = String(repeating: "a", count: 40), currentBuild = String(repeating: "b", count: 40)
        check(Access.differentBuild(current: currentBuild, last: previousBuild)
              && !Access.differentBuild(current: currentBuild, last: currentBuild)
              && !Access.differentBuild(current: "", last: previousBuild)
              && !Access.differentBuild(current: currentBuild, last: "1.0")
              && !Access.differentBuild(current: currentBuild, last: nil), "build review uses known signatures only")
        let limited = InputStatus(Settings(), control: selected, listening: true, paused: false, shortcut: true)
        check(limited.listener == .limited && limited.doubleCommand == .limited && limited.screenshots == .limited && limited.history == .ready,
              "per-app access does not imply global gestures even with a stale listener")
        let inactive = InputStatus(Settings(), control: full, listening: false, paused: false, shortcut: false)
        check(inactive.listener == .unavailable && inactive.screenshots == .unavailable && inactive.doubleCommand == .unavailable
              && inactive.history == .unavailable, "a grant alone cannot promise that shortcuts work")
        let pausedInput = InputStatus(Settings(), control: full, listening: true, paused: true, shortcut: true)
        check(pausedInput.listener == .ready && pausedInput.screenshots == .paused && pausedInput.doubleCommand == .ready
              && pausedInput.history == .ready, "a pause affects saving screenshots, not opening existing history")
        var settings = Settings()
        settings.pad = false
        settings.windows = false
        settings.levelKeys = false
        settings.clipboard = false
        check(!full.canMonitor(settings), "without input features the event tap stays off")
        let off = InputStatus(settings, control: full, listening: true, paused: false, shortcut: true)
        check(off.listener == .off && off.screenshots == .off && off.doubleCommand == .off && off.history == .off,
              "disabled features are never reported as active")
        check(NotchTab.visible(settings).contains(.clips) == false && NotchTab.clamped(.clips, for: settings) == .home,
              "a hidden tab safely falls back to Now")
        var hover = NoticeHover()
        let banner = CGRect(x: 100, y: 20, width: 240, height: 90)
        let bar = CGRect(x: 100, y: 85, width: 240, height: 25)
        let pointer = CGPoint(x: 260, y: 70)
        hover.outside(pointer)
        check(!hover.accepts(pointer, bar: bar, banner: banner, id: "first"),
              "a new notice under the pointer does not cover a working window")
        check(!hover.accepts(CGPoint(x: 261, y: 69), bar: bar, banner: banner, id: "first"),
              "a small motion inside a new notice stays click-through")
        hover.outside(CGPoint(x: 910, y: 640))
        check(hover.accepts(pointer, bar: bar, banner: banner, id: "first"),
              "a direct move from far away into a notice opens it")
        check(hover.accepts(CGPoint(x: 260, y: 102), bar: bar, banner: banner, id: "second"),
              "a new notice never blocks the notch itself")
        let island = NotchState()
        island.open = true
        island.pinned = true
        check(!island.canAutoClose && !island.canDismissOnClick, "a pinned island stays open outside its bounds")
        island.pinned = false
        check(island.canAutoClose && island.canDismissOnClick, "an unpinned island can collapse")
        island.pinned = true
        island.reset()
        check(!island.open && !island.pinned, "turning the island off also releases its pin")
        check(NotchController.hoverDelay(-1) == 0.05 && NotchController.hoverDelay(5000) == 0.8,
              "invalid imported delays are clamped")
        check(NotchController.hoverDelay(250) == 0.25, "island hover timing uses milliseconds")
        check(SetupStep.checking.action == nil && SetupStep.copying.action == nil,
              "checking and copying cannot start a second installation")
        check(SetupStep.installed.action == .show && SetupStep.failed(.occupied).action == .retry,
              "current or conflicting installations cannot be overwritten from the setup prompt")
        check(SetupStep.failed(.recovery).action == nil, "a pending manual recovery blocks another install")
        let current = ReleaseVersion("2.0.0")!
        check(SetupStep.ready(current, previous: nil).action == .install &&
              SetupStep.ready(current, previous: ReleaseVersion("1.2.3")).action == .install,
              "validated installs and upgrades have one confirmation")
        let monitor = NowPlaying()
        var updates = 0
        let observe = monitor.objectWillChange.sink { updates += 1 }
        let hello = Data("{\"able\":true}\n".utf8)
        monitor.feed(hello)
        monitor.feed(hello)
        check(monitor.able && updates == 1, "player controls refresh once when permission to control a secondary player arrives")
        observe.cancel()
        let packet = Data("{\"title\":\"Снегирь\",\"playing\":true}\n?\n{\"able\":false}\n".utf8)
        let split = (packet.firstIndex(of: 0xD0) ?? 0) + 1
        monitor.feed(packet.prefix(split))
        check(monitor.track == nil, "a fragmented Unicode record waits for its newline")
        monitor.feed(packet.dropFirst(split))
        check(monitor.heard == 4 && monitor.lost == 1 && monitor.track?.title == "Снегирь" && !monitor.able,
              "the player stream resumes at the next line after malformed input")
        monitor.feed(Data(" {\"id\":1,\"sent\":\"bad\",\"playing\":true}\n".utf8))
        check(monitor.heard == 4 && monitor.lost == 2 && monitor.track?.title == "Снегирь",
              "a malformed transport reply cannot replace the displayed track")
        monitor.feed(Data(" \t [{\"playing\":false,\"id\":5,\"title\":\"Track\"}]\r\n{\"able\":true}\n".utf8))
        check(monitor.heard == 6 && monitor.track?.key == 5 && monitor.able,
              "the player parser accepts leading spaces, CRLF and a following control record")

        let language = Language.current
        for locale in ["en", "ru"] {
            Language.use(locale)
            check(Page.matching("  ").count == Page.allCases.count, "empty search restores settings sections")
            check(Page.matching("screenshot").contains(.clipboard) && Page.matching("снимок").contains(.clipboard),
                  "clipboard search accepts English and Russian in either locale")
            check(Page.matching("таймер").contains(.notch) && Page.matching("timer").contains(.notch),
                  "timer search opens the island in either locale")
            check(Page.matching("no-such-setting-in-this-app").isEmpty, "no settings match returns an empty state")
            check(Page.allCases.allSatisfy { Page.matching($0.title).contains($0) }, "every section is searchable by localized title")
        }
        Language.use(language)
    }

    private static func colorTests(_ check: (Bool, String) -> Void) {
        check(TintRGB(hex: " #bAE ")?.hex == "#BBAAEE" && TintRGB(hex: "0134af")?.hex == "#0134AF",
              "hex accepts three and six digit RGB, leading zeros and case differences")
        check(["", "#", "##abc", "hello!", "3f", "ffff", "#ff001122", "+32", "-FF", "00 0FF", "１２３"].allSatisfy { TintRGB(hex: $0) == nil },
              "invalid or transparent colors cannot replace a working color")
        check(TintRGB(NSColor(srgbRed: 0.5, green: 1, blue: 0, alpha: 1))?.hex == "#80FF00",
              "the color panel is normalized to sRGB before saving")
        check(TintRGB(NSColor(white: 1, alpha: 1)) == .white,
              "monochrome picker values work without RGB color components")
        var contrast = true
        for n in 0..<4096 {
            let rgb = TintRGB((n >> 8) * 0x110000 + ((n >> 4) & 15) * 0x1100 + (n & 15) * 0x11)
            if rgb.contrast(rgb.foreground) < 4.5 { contrast = false; break }
            for paper in [TintRGB(0x262626), TintRGB(0xececec)] {
                let adjusted = rgb.readable(on: paper)
                if adjusted.contrast(paper) < 4.5 || (rgb.contrast(paper) >= 4.5 && adjusted != rgb) {
                    contrast = false
                }
            }
        }
        check(contrast, "4096 colors retain contrast for glyphs and for marks on light and dark backgrounds")
        let damaged = Store.decode(Data(#"{"colors":null,"notes":"ok","language":"en"}"#.utf8))
        check(damaged?.colors == ColorPreferences() && damaged?.notes == "ok", "a null palette leaves other settings intact")
        let future = Store.decode(Data(#"{"colors":{"mode":"new","custom":{"brightness":-1,"volume":255}}}"#.utf8))
        check(future?.colors.mode == .mono && future?.colors[.brightness] == nil && future?.colors[.volume] == TintRGB(255),
              "a future appearance mode uses monochrome safely while preserving saved colors")
        var prefs = ColorPreferences()
        prefs.mode = .custom
        prefs[.selection] = TintRGB(0x227788)
        prefs[.switches] = TintRGB(0xb14a60)
        let previous = prefs
        let test = Colors.Pair(prefs) { _ in
            check(false, "custom colors must not read macOS accents")
            return nil
        }
        check(test.light[.selection].rgb == prefs[.selection] && test.dark[.switches].rgb == prefs[.switches],
              "a custom fill keeps its exact value in both appearances")
        check(test.light[.filters].rgb == .white && test.light[.navigation].rgb != test.dark[.navigation].rgb,
              "unmodified elements retain defaults appropriate to their surface")
        prefs.mode = .system
        let day = TintRGB(0x224466), night = TintRGB(0x88aaff)
        let system = Colors.Pair(prefs) { $0 == .aqua ? day : night }
        check(ColorElement.allCases.allSatisfy { system.dark[$0].rgb == night && system.light[$0].rgb == ($0.floating ? night : day) },
              "system mode resolves accents for the current surface, including floating dark panels")
        let second = Colors.Pair(prefs) { _ in TintRGB(0xc069fa) }
        check(second.light[.navigation].rgb != system.light[.navigation].rgb && second.dark[.island].rgb != system.dark[.island].rgb,
              "a changed system accent replaces previous light and dark values")
        prefs.mode = .mono
        let neutral = Colors.Pair(prefs) { _ in nil }
        check(neutral.dark[.selection].rgb == ColorElement.selection.neutral(dark: true), "monochrome temporarily ignores overrides")
        prefs.mode = .custom
        check(prefs == previous, "switching between modes never erases custom colors")
        prefs[.selection] = nil
        check(prefs[.selection] == nil && prefs[.switches] == previous[.switches], "resetting a single color keeps other choices")
        prefs.reset()
        check(prefs.mode == .custom && prefs.custom.isEmpty, "resetting all colors leaves the editor open")
        check(ColorElement.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil },
              "each appearance item has an available symbol")
    }

    static func workflowTests(_ check: (Bool, String) -> Void) {
        let store = Store.shared, clips = ClipStore.shared
        guard TemporaryProfile.current != nil, clips.board.name != .general else {
            check(false, "Workflow checks need a private profile and pasteboard")
            return
        }
        interfaceTests(check)
        colorTests(check)
        let legacy = Store.decode(Data(#"{"language":"en","notes":"keep"}"#.utf8))
        let varied = Store.decode(Data(#"{"colors":{"mode":"custom","custom":{"filters":1122867,"selection":0,"navigation":"blue","outside":21,"island":16777216}},"notes":"keep"}"#.utf8))
        func savedColors(_ settings: Settings?) -> [String: Any]? {
            guard let settings, let data = try? JSONEncoder().encode(settings),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return json["colors"] as? [String: Any]
        }
        check(legacy?.notes == "keep" && savedColors(legacy)?["mode"] as? String == "mono",
              "old settings open in black and white without losing notes")
        check(varied?.notes == "keep" && savedColors(varied)?["custom"] as? [String: Int] == ["filters": 1122867, "selection": 0],
              "a malformed color cannot erase other overrides or reset the profile")
        check(Page.matching("цвет").count == 1 && Page.matching("accent").count == 1,
              "color controls are searchable in both languages")
        let original = store.s
        defer { store.onChange = nil; store.s = original; clips.clear(); clips.finish() }
        var applications = 0
        store.onChange = { applications += 1 }
        store.s.notes = "проверка"
        store.s.shelf = ["/tmp/shelf-test"]
        let level = LevelView()
        level.set(.volume, 0.55)
        store.s.colors.mode = .custom
        store.s.colors[.filters] = TintRGB(0x16bb87)
        store.s.colors[.volume] = TintRGB(0xfb8438)
        store.s.colors[.brightness] = TintRGB(0x79d5ef)
        check(Colors.shared.pair.dark[.filters].rgb == TintRGB(0x16bb87),
              "a theme change reaches panels before the settings save")
        check(level.color == TintRGB(0xfb8438), "a visible volume bar changes while the user edits its color")
        level.set(.brightness, 0.4)
        check(level.color == TintRGB(0x79d5ef), "the same panel changes to the brightness color on the next key")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let saved = try? Data(contentsOf: Store.folder.appendingPathComponent("settings.json"))
        check(saved.flatMap(Store.decode)?.colors == store.s.colors && applications == 0,
              "custom colors survive saving without interrupting input, player or clipboard services")
        check(saved.flatMap(Store.decode)?.notes == "проверка" && applications == 0,
              "saving notes and shelf does not reconfigure input, menus or clipboard")
        applications = 0
        store.s.doubleCommand.toggle()
        store.s.notes = ""
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(applications == 1, "a later note edit cannot hide a pending shortcut change")
        applications = 0
        store.s.pad.toggle()
        store.s.pad.toggle()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(applications == 0, "reverting a toggle before the save avoids a restart")
        store.onChange = nil

        let file = Clip(kind: .file, paths: ["/tmp/Залив/лист.txt"], app: "Finder")
        let message = Clip(kind: .text, text: "Winter Forest", app: "Notes")
        check(ClipStore.filter([message], query: "notes\tWINTER\nForest", kind: nil) == [message],
              "search splits pasted multi-line queries")
        check(ClipStore.filter([file], query: "залив лист", kind: .file) == [file],
              "history search includes parent folder names")
        let large = Clip(kind: .text, text: String(repeating: "hello bay ", count: 180_000) + "край")
        clips.add(large)
        clips.add(message)
        let view = ClipPanelState()
        view.query = "край"
        check(view.list.isEmpty && view.selected == nil, "book-length searches never scan inline or select an earlier result")
        view.query = "forest"
        let until = Date().addingTimeInterval(4)
        while view.list.count != 1, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        check(view.list == [message] && view.selected?.id == message.id, "only the last search becomes selectable")
        view.query = "край"
        _ = view.list
        view.reset()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        check(view.list == [message, large], "closing the clipboard discards queued searches")

        // A hidden panel can change its query without asking for a list until it reopens.
        let reopened = ClipPanelState()
        reopened.query = "forest"
        _ = reopened.list
        reopened.query = "крыша"
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        reopened.query = "forest"
        let again = Date().addingTimeInterval(1)
        while reopened.list.isEmpty, Date() < again { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        check(reopened.selected == message && !reopened.searching, "returning to a discarded query starts a fresh search")

        let clicked = ClipPanelState()
        clicked.kind = .code
        clicked.cycleKind(1)
        check(clicked.kind == nil, "keyboard next wraps to All")
        clicked.cycleKind(-1)
        check(clicked.kind == .code, "keyboard previous wraps to Code")
        clicked.kind = .text
        let next = Clip(kind: .text, text: "new after hover")
        clips.add(next)
        check(clicked.select(message.id) && clicked.selected?.text == message.text,
              "a visible row still chooses its own copy after a new one arrives")
        clips.delete(next)
        check(!clicked.select(next.id), "a deleted row can never choose its replacement")
        clicked.pinnedOnly = true
        clicked.query = "missing"
        clicked.clearFilters()
        check(clicked.kind == nil && !clicked.pinnedOnly && clicked.query.isEmpty,
              "one action clears text, category and pin filters")
        let rect = CGRect(x: -1280, y: 0, width: 1280, height: 620)
        let placed = ClipPanel.frame(in: rect)
        check(rect.contains(placed) && abs(placed.midX - rect.midX) < 1, "the clipboard fits an external display with negative origin")
        let small = CGRect(x: 13, y: 50, width: 768, height: 485)
        check(small.contains(ClipPanel.frame(in: small)), "clipboard fits a short usable screen")
        let relay = ClipPanel()
        relay.state.presented = true
        relay.state.index = 0
        func press(_ code: Int, _ mods: NSEvent.ModifierFlags) -> Bool {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code)) else { return false }
            return relay.key(event)
        }
        check(!press(kVK_ANSI_3, [.command, .shift]) && !press(kVK_ANSI_3, [.command, .control, .shift]),
              "clipboard does not swallow either system screenshot shortcut")
        check(press(kVK_ANSI_P, [.command, .shift]) && relay.state.pinnedOnly && relay.state.selected == nil,
              "keyboard pin filter shows an empty state rather than a previous selection")
        check(press(kVK_ANSI_P, [.command, .shift]) && !relay.state.pinnedOnly,
              "repeating the pin filter restores all rows")
        check(press(kVK_ANSI_RightBracket, .command) && relay.state.kind == ClipKind.allCases.first &&
              press(kVK_ANSI_LeftBracket, .command) && relay.state.kind == nil,
              "bracket shortcuts return from the first category to All")
        check(press(kVK_DownArrow, []) && relay.state.selected?.id == large.id &&
              press(kVK_UpArrow, []) && relay.state.selected?.id == message.id,
              "arrow shortcuts select by the current row")
        check(press(kVK_Return, .command), "command-return invokes copy only")
        check(clips.board.string(forType: .string) == message.text && !relay.state.presented,
              "copy-only sends the selected full copy to the private board without a paste event")
        clips.pin(message)
        view.pinnedOnly = true
        check(view.list.map(\.id) == [message.id] && view.selected?.pinned == true && view.matches(.link).isEmpty, "pinned-only respects all filters")
        view.togglePin()
        check(view.selected == nil && view.list.isEmpty, "unpin removes the last pinned item from a filtered result")
        view.reset()
        check(!view.pinnedOnly && view.list.count == 2, "the next visit starts in All")
        var writes = [Int]()
        let writer = HistoryWriter { writes.append($0.count) }
        writer.queue.suspend()
        for _ in 0..<40 { writer.submit([message]) }
        writer.submit([])
        writer.queue.resume()
        writer.finish()
        check(writes == [0], "coalesced writer commits only the final clear")
        let deadline = Date().addingTimeInterval(900)
        clips.start()
        clips.pause(until: deadline)
        let persisted = (try? JSONEncoder().encode(store.s)).flatMap(Store.decode)
        check(!clips.polling && clips.paused && persisted?.historyPause?.until == deadline,
              "a timed pause stops polling and survives restarting the app")
        clips.board.clearContents()
        clips.board.setString("private interval", forType: .string)
        clips.resumeIfNeeded(at: deadline.addingTimeInterval(-1))
        check(clips.paused, "pause is not shortened")
        clips.resumeIfNeeded(at: deadline)
        clips.poll(wait: true)
        check(clips.polling && !clips.paused && store.s.historyPause == nil && clips.items.count == 2,
              "resume after sleep skips everything copied during a pause")
        clips.paused = true
        clips.resumeIfNeeded(at: .distantFuture)
        check(clips.paused && !clips.polling, "a manual pause has no timeout")
        clips.stop()
        clips.paused = false
        check(!clips.polling, "resuming after a module stop does not restart it")
        let clock = Countdown()
        clock.start(0)
        check(clock.minutes == 1 && clock.total == 60, "a zero-minute timer clamps to one minute")
        clock.start(1000)
        check(clock.minutes == 180 && clock.total == 10800, "the timer enforces its three-hour limit")
        check(clock.extensionMinutes == 0, "at the limit the island hides the add-time control")
        clock.extend(by: 5)
        check(clock.total == 10800, "adding time respects the limit")
        clock.start(178)
        check(clock.extensionMinutes == 2, "near the limit the island offers the remaining minutes only")
        clock.start(10)
        clock.togglePause()
        let frozen = clock.remaining()
        clock.extend(by: 5)
        check(clock.paused == frozen + 300 && clock.total == 900 && clock.minutes == 15, "extend preserves pause state and progress")
        clock.togglePause()
        clock.extend(by: 1)
        check(clock.paused == nil && clock.total == 960 && clock.remaining() > 958, "a live timer extends without a reset")
        clock.cancel()
        clock.extend(by: 5)
        check(!clock.active, "adding time cannot revive a cancelled timer")
    }
}
