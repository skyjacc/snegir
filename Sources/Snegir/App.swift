// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static weak var shared: AppDelegate?
    let pad = PadEngine()
    lazy var tap = InputTap(pad: pad)
    let notch = NotchController()
    let clips = ClipPanel()
    private var item: NSStatusItem?
    private var menuLanguage = ""
    private(set) var window: NSWindow?
    private var touching = false
    private var timer: Timer?

    private var started = false

    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains(Relaunch.argument) {
            Task { @MainActor in
                guard await Relaunch.waitForPrevious() else { exit(1) }
                start()
                Router.shared.page = Access.shared.accessibility ? .updates : .access
                openSettings()
            }
        } else {
            start()
        }
    }

    @MainActor private func start() {
        started = true
        AppDelegate.shared = self
        _ = Store.shared // sets the language
        Journal.shared.check(Store.shared.s.journal)
        Access.shared.remember()
        // A program that does not answer must not hold us up for the default six seconds.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        Run.openClipboard = { [weak self] in self?.clips.toggle() }
        Run.screenshot = { time in
            guard Store.shared.s.clipboard, Store.shared.s.copyScreenshots, !ClipStore.shared.paused,
                  ControlAccess.current.scope == .system else { return }
            ScreenshotCopy.shared.trigger(in: ScreenshotCopy.destination, at: time)
        }
        Journal.time("start.statusMenu") { makeMenus() }
        Journal.time("start.modules") { apply() }
        Store.shared.onChange = { [weak self] in self?.apply() }

        // The permission can be granted or withdrawn at any time.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in AppDelegate.shared?.checkAccess(prepare: true) }
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in AppDelegate.shared?.notch.place(); LevelKeys.check() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Journal.note("wake")
            ClipStore.shared.resumeIfNeeded()
            Task { @MainActor in Updates.shared.schedule() }
            // Trackpads go quiet after sleep until they are opened again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                AppDelegate.shared?.touching = false
                AppDelegate.shared?.apply()
            }
        }

        let first = "launchedBefore"
        let welcome = !UserDefaults.standard.bool(forKey: first)
        if welcome { UserDefaults.standard.set(true, forKey: first) }
        // The user may have granted control of only selected apps.
        if welcome || (!Access.appControls && !Access.shared.accessibility) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window == nil else { return }
                Router.shared.page = .access
                self.openSettings()
            }
        }
        Access.shared.goOn()
        Updates.shared.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppReplacement.switching ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ n: Notification) {
        guard started else { return }
        Updates.shared.cancel()
        Notices.shared.watcher.stop()
        tap.stop()
        pad.stopTouches()
        notch.stop()
        ScreenshotCopy.shared.stop()
        Store.shared.save()
        ClipStore.shared.finish()
        Journal.shared.stop()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { if started { openSettings() }; return false }

    func checkAccess(prepare: Bool = false, retry: Bool = false) {
        guard started else { return }
        let control = ControlAccess.current
        if Access.shared.control != control {
            Access.shared.control = control
            Journal.note("access", control.scope.rawValue)
        }
        Access.shared.refreshPasteboard()
        if control.scope == .system { Access.shared.granted() }
        Notices.shared.watcher.check(Store.shared.s.notch && Store.shared.s.notices)
        if prepare, Store.shared.s.clipboard, tap.quiet() > 2 { clips.prepare() }
        let monitor = control.canMonitor(Store.shared.s)
        if retry, monitor, tap.installed, !tap.listening { tap.stop() }
        if monitor != tap.running || (tap.installed && !tap.running) || tap.listening != Access.shared.listening || (touching && !monitor) {
            applyInput(Store.shared.s, control)
        } else {
            updateListener()
        }
    }

    private func updateListener() {
        let active = tap.listening
        if Access.shared.listening != active {
            Access.shared.listening = active
            Journal.note("input", active ? "listener ready" : "listener stopped")
        }
    }

    private func applyInput(_ settings: Settings, _ control: ControlAccess) {
        let allowed = control.canMonitor(settings)
        // On wake macOS may have invalidated a port without clearing its reference.
        if tap.installed && !tap.running { tap.stop() }
        if allowed {
            tap.configure(settings)
            _ = tap.start()
            tap.takeLevelKeys(settings.levelKeys)
        } else {
            if tap.running { tap.stop() }
            if !ScreenshotCopy.shared.armed { ScreenshotCopy.shared.stop() }
        }
        updateListener()
        let wantTouches = allowed && settings.pad && tap.listening
        if wantTouches, !touching { touching = pad.startTouches() > 0 }
        if !wantTouches, touching { pad.cancel(); pad.stopTouches(); touching = false }
    }

    /// Starts and stops the parts to match the settings.
    func apply() {
        let s = Store.shared.s
        Journal.shared.check(s.journal)
        if !menuLanguage.isEmpty { ensureEditMenu() }
        let control = ControlAccess.current
        if Access.shared.control != control { Access.shared.control = control }
        applyInput(s, control)
        if s.notch { notch.start() } else { notch.stop() }
        Notices.shared.watcher.check(s.notch && s.notices)
        if !s.notices { Notices.shared.clear() }
        Agenda.shared.check(s.notch && s.calendar)
        if !s.copyScreenshots { ScreenshotCopy.shared.stop() }
        if s.clipboard {
            ClipStore.shared.start()
            ClipStore.shared.readPictures()
        } else {
            ClipStore.shared.stop()
            if clips.visible { clips.close() }
        }

        applyShortcuts()
    }

    func applyShortcuts() {
        let s = Store.shared.s
        var keys: [(KeyCombo, () -> Void)] = []
        if s.clipboard { keys.append((KeyCombo.history, { [weak self] in self?.clips.toggle() })) }
        if s.windows {
            for snap in Snap.allCases {
                guard let key = s.hotkeys[snap] else { continue }
                keys.append((key, { Journal.time("window.snap") { WindowMover.snapFront(snap) } }))
            }
        }
        Hotkeys.shared.set(keys)
    }

    // MARK: Menus and windows

    private func makeMenus() {
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        i.button?.image = NSImage(systemSymbolName: "bird.fill", accessibilityDescription: tr("Снегирь"))
        let m = NSMenu()
        m.delegate = self
        i.menu = m
        item = i
    }

    /// The menu bar item works independently. Only editable windows need
    /// the application menu, which can load extra AppKit code on first use.
    func ensureEditMenu() {
        guard menuLanguage.isEmpty || menuLanguage != Language.current else { return }
        Journal.time("menu.edit") { makeMainMenu() }
    }

    /// Gives text fields their usual editing shortcuts.
    private func makeMainMenu() {
        menuLanguage = Language.current
        item?.button?.setAccessibilityLabel(tr("Снегирь"))
        window?.title = tr("Снегирь")
        let main = NSMenu(), app = NSMenuItem(), edit = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: tr("Настройки…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        app.submenu?.addItem(withTitle: tr("Проверить обновления…"), action: #selector(checkUpdates), keyEquivalent: "").target = self
        app.submenu?.addItem(.separator())
        app.submenu?.addItem(withTitle: tr("Закрыть окно"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.submenu?.addItem(withTitle: tr("Завершить Снегирь"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.submenu = NSMenu(title: tr("Правка"))
        edit.submenu?.addItem(withTitle: tr("Отменить"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.submenu?.addItem(withTitle: tr("Повторить"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.submenu?.addItem(withTitle: tr("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.submenu?.addItem(withTitle: tr("Скопировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.submenu?.addItem(withTitle: tr("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.submenu?.addItem(withTitle: tr("Выделить всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu?.addItem(.separator())
        edit.submenu?.addItem(withTitle: tr("Найти настройку"), action: #selector(findSetting), keyEquivalent: "f").target = self
        main.addItem(app)
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    private struct StatusEntry: Equatable {
        let title: String
        let icon: String
        let action: Selector
        let on: Bool?
        let key: String
        let enabled: Bool
        let modifiers: NSEvent.ModifierFlags
    }
    private weak var displayedMenu: NSMenu?
    private var displayedRows: [StatusEntry?] = []
    private var menuSymbols: [String: NSImage] = [:]

    func menuNeedsUpdate(_ m: NSMenu) {
        var rows: [StatusEntry?] = []
        m.autoenablesItems = false
        let s = Store.shared.s
        func add(_ title: String, _ icon: String, _ action: Selector, on: Bool? = nil,
                 key: String = "", enabled: Bool = true, modifiers: NSEvent.ModifierFlags = .command) {
            rows.append(StatusEntry(title: title, icon: icon, action: action, on: on,
                                    key: key, enabled: enabled, modifiers: modifiers))
        }
        let clips = ClipStore.shared
        let island = NotchState.shared
        add(tr("История буфера"), "list.clipboard", #selector(openClips),
            key: Hotkeys.shared.historyUnavailable ? "" : "v", enabled: s.clipboard, modifiers: [.command, .control])
        if s.clipboard && s.copyScreenshots && !clips.paused && (!Access.shared.listening || ScreenshotCopy.shared.armed) {
            add(ScreenshotCopy.shared.armed ? tr("Отменить ожидание снимка") : tr("Скопировать следующий снимок (15 с)"),
                "camera.viewfinder", #selector(copyNextScreenshot))
        }
        add(clips.paused ? tr("Возобновить историю") : tr("Пауза на 15 минут"),
            clips.paused ? "play.circle" : "pause.circle", #selector(togglePause), enabled: s.clipboard)
        add(island.pinned ? tr("Свернуть остров") : tr("Закрепить остров"),
            island.pinned ? "pin.slash" : "pin", #selector(toggleIsland), enabled: s.notch && !Answer.shared.busy)
        add(tr("Не давать Mac уснуть"), "cup.and.saucer", #selector(flipAwake), on: Awake.shared.on)
        rows.append(nil)
        add(tr("Трекпад"), Page.pad.icon, #selector(flipPad), on: s.pad)
        add(tr("Чёлка"), Page.notch.icon, #selector(flipNotch), on: s.notch)
        add(tr("Окна"), Page.windows.icon, #selector(flipWindows), on: s.windows)
        add(tr("Буфер"), Page.clipboard.icon, #selector(flipClipboard), on: s.clipboard)
        rows.append(nil)
        if !Access.shared.accessibility || Access.shared.listenerUnavailable {
            if Access.shared.outdated { add(tr("Починить доступ…"), "hand.raised", #selector(repairAccess)) }
            else { add(Access.appControls ? tr("Проверить доступ…") : tr("Дать доступ…"), "hand.raised", #selector(askAccess)) }
        }
        if let offer = Updates.shared.offer {
            add(tr("Доступен Снегирь \(offer.files.version)") + "…", Page.updates.icon, #selector(checkUpdates))
        } else {
            add(tr("Проверить обновления…"), Page.updates.icon, #selector(checkUpdates))
        }
        add(tr("Настройки…"), "gearshape", #selector(openSettings), key: ",")
        add(tr("Завершить Снегирь"), "power", #selector(quit), key: "q")

        // AppKit may ask again while the pointer is already over an item.
        // Recompute all live values, but keep the actual items when nothing changed.
        if displayedMenu === m, displayedRows == rows, m.numberOfItems == rows.count { return }
        displayedMenu = m
        displayedRows = rows
        m.removeAllItems()
        for row in rows {
            guard let row else { m.addItem(.separator()); continue }
            let item = NSMenuItem(title: row.title, action: row.action, keyEquivalent: row.key)
            if menuSymbols[row.icon] == nil {
                menuSymbols[row.icon] = NSImage(systemSymbolName: row.icon, accessibilityDescription: nil)
            }
            item.image = menuSymbols[row.icon]
            item.keyEquivalentModifierMask = row.modifiers
            item.target = self
            item.isEnabled = row.enabled
            if let on = row.on { item.state = on ? .on : .off }
            m.addItem(item)
        }
    }

    @objc private func togglePause() {
        guard Store.shared.s.clipboard else { return }
        let clips = ClipStore.shared
        if clips.paused { clips.paused = false }
        else { clips.pause(until: Date().addingTimeInterval(15 * 60)) }
    }

    @objc private func toggleIsland() {
        guard !Answer.shared.busy else { return }
        if NotchState.shared.pinned { notch.hide() }
        else { notch.present(NotchState.shared.tab) }
    }

    @objc private func askAccess() {
        if Access.appControls { Permissions.shared.open() } else { Access.shared.ask() }
    }
    @objc private func repairAccess() { Access.shared.repair() }
    @objc private func flipPad() { Store.shared.s.pad.toggle() }
    @objc private func flipNotch() { Store.shared.s.notch.toggle() }
    @objc private func flipWindows() { Store.shared.s.windows.toggle() }
    @objc private func flipClipboard() { Store.shared.s.clipboard.toggle() }
    @objc private func flipAwake() { Awake.shared.toggle() }
    @objc private func copyNextScreenshot() { ScreenshotCopy.shared.toggleNext() }
    @objc private func openClips() { DispatchQueue.main.async { self.clips.open() } }
    @objc private func quit() { NSApp.terminate(nil) }

    @MainActor @objc private func checkUpdates() {
        Updates.shared.hidePrompt()
        Router.shared.page = .updates
        openSettings()
        if Updates.shared.offer == nil { Updates.shared.check(manual: true) }
    }

    @objc private func findSetting() {
        openSettings()
        DispatchQueue.main.async { Router.shared.focusRequest &+= 1 }
    }

    @objc func openSettings() {
        Journal.step("the settings open")
        ensureEditMenu()
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: SettingsView.standard.width, height: SettingsView.standard.height), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = tr("Снегирь")
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.delegate = self
            w.contentView = SettingsView.host()
            w.contentMinSize = SettingsView.least
            w.center()
            window = w
        }
        // With its window open Snegir is an ordinary program: it shows up in ⌘Tab and the Dock.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationDidBecomeActive(_ n: Notification) {
        guard started else { return }
        checkAccess()
        if !Hotkeys.shared.failed.isEmpty { Hotkeys.shared.retry() }
    }

    func windowDidResignKey(_ n: Notification) {
        if n.object as? NSWindow === window { Hotkeys.shared.endRecording() }
    }

    func windowWillClose(_ n: Notification) {
        guard n.object as? NSWindow === window else { return }
        Hotkeys.shared.endRecording()
        Probe.shared.watching = false
        Health.shared.stop()
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async { [weak self, weak closing = window] in
            if self?.window === closing, closing?.isVisible == false { self?.window = nil }
        }
    }
}

@main
@MainActor
enum Main {
    static let delegate = AppDelegate()
    static func main() {
        if CommandLine.arguments.contains("--selftest") { exit(SelfTest.run() ? 0 : 1) }
        if let i = CommandLine.arguments.firstIndex(of: "--read"), CommandLine.arguments.count > i + 1 {
            alarm(Reading.limit)
            // Nobody waits for the words any more once Snegir has quit.
            let gone = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
            gone.setEventHandler { exit(1) }
            gone.resume()
            defer { gone.cancel() }
            guard let words = Reading.read(CommandLine.arguments[i + 1]) else { exit(1) }
            FileHandle.standardOutput.write(Data(words.utf8))
            return
        }
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--noticecheck") { app.setActivationPolicy(.accessory); NoticeCheck.run(); return }
        if let i = CommandLine.arguments.firstIndex(of: "--shots") {
            guard CommandLine.arguments.count > i + 1 else { print("Usage: Snegir --shots <folder>"); exit(2) }
            app.setActivationPolicy(.prohibited)
            let ok = TemporaryProfile.run { Shots.run(to: CommandLine.arguments[i + 1]); return true }
            exit(ok ? 0 : 1)
        }
        #if DEBUG
        if CommandLine.arguments.contains("--replycheck") { app.setActivationPolicy(.accessory); ReplyCheck.run(); return }
        if let i = CommandLine.arguments.firstIndex(of: "--promo") {
            app.setActivationPolicy(.prohibited)
            let ok = TemporaryProfile.run { Promo.run(Array(CommandLine.arguments.dropFirst(i + 1))); return true }
            exit(ok ? 0 : 1)
        }
        #endif
        // A failed handoff must not start a second installer or read the old
        // profile. The parent is still running and will restore its bundle.
        if CommandLine.arguments.contains(Relaunch.argument), !AppLocation.installed(Bundle.main.bundleURL) { exit(1) }
        if AppLocation.needsSetup(Bundle.main.bundleURL) {
            Language.use(ProcessInfo.processInfo.environment["SNEGIR_LANG"] ?? "auto")
            app.setActivationPolicy(.regular)
            app.delegate = SetupController.shared
            app.run()
            return
        }
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
