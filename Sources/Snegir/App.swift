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

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        _ = Store.shared // sets the language
        Journal.shared.check(Store.shared.s.journal)
        Access.shared.remember()
        // A program that does not answer must not hold us up for the default six seconds.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        Run.openClipboard = { [weak self] in self?.clips.toggle() }
        Run.screenshot = { time in
            guard Store.shared.s.clipboard, Store.shared.s.copyScreenshots, let folder = ScreenshotCopy.destination else { return }
            ScreenshotCopy.shared.begin(in: folder, at: time)
        }
        makeMenus()
        apply()
        Store.shared.onChange = { [weak self] in self?.apply() }

        // The permission can be granted or withdrawn at any time.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkAccess() }
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.notch.place(); LevelKeys.check() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Journal.note("wake")
            // Trackpads go quiet after sleep until they are opened again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.touching = false; self?.apply() }
        }

        let first = "launchedBefore"
        if !UserDefaults.standard.bool(forKey: first) || !AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: first)
            Router.shared.page = .access
            openSettings()
        }
        Access.shared.goOn()
    }

    func applicationWillTerminate(_ n: Notification) {
        Notices.shared.watcher.stop()
        tap.stop()
        pad.stopTouches()
        notch.stop()
        ScreenshotCopy.shared.stop()
        Store.shared.save()
        ClipStore.shared.finish()
        Journal.shared.stop()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    private func checkAccess() {
        let ok = AXIsProcessTrusted()
        if Access.shared.accessibility != ok { Access.shared.accessibility = ok; Journal.note("access", ok ? "on" : "off") }
        if ok { Access.shared.granted() }
        Notices.shared.watcher.check(Store.shared.s.notch && Store.shared.s.notices)
        if ok, tap.quiet() > 2 { clips.prepare() }
        let wanted = ok && Store.shared.s.needsInput
        if wanted != tap.running { if wanted { apply() } else { tap.stop() } }
    }

    /// Starts and stops the parts to match the settings.
    func apply() {
        let s = Store.shared.s
        Journal.shared.check(s.journal)
        if menuLanguage != Language.current { makeMainMenu() }
        tap.configure(s)
        if s.needsInput { _ = tap.start() } else if tap.running { tap.stop() }
        tap.takeLevelKeys(s.levelKeys)
        if s.pad, !touching { touching = pad.startTouches() > 0 }
        if !s.pad, touching { pad.cancel(); pad.stopTouches(); touching = false }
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
        makeMainMenu()
    }

    /// Gives text fields their usual editing shortcuts.
    private func makeMainMenu() {
        menuLanguage = Language.current
        item?.button?.setAccessibilityLabel(tr("Снегирь"))
        window?.title = tr("Снегирь")
        let main = NSMenu(), app = NSMenuItem(), edit = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: tr("Настройки…"), action: #selector(openSettings), keyEquivalent: ",").target = self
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
        main.addItem(app)
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        m.autoenablesItems = false
        let s = Store.shared.s
        func add(_ title: String, _ action: Selector, on: Bool? = nil, key: String = "", enabled: Bool = true) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.isEnabled = enabled
            if let on { i.state = on ? .on : .off }
            m.addItem(i)
        }
        if !AXIsProcessTrusted() {
            if Access.shared.outdated { add(tr("Починить доступ…"), #selector(repairAccess)) } else { add(tr("Дать доступ…"), #selector(askAccess)) }
            m.addItem(.separator())
        }
        add(tr("Трекпад"), #selector(flipPad), on: s.pad)
        add(tr("Чёлка"), #selector(flipNotch), on: s.notch)
        add(tr("Окна"), #selector(flipWindows), on: s.windows)
        add(tr("Буфер"), #selector(flipClipboard), on: s.clipboard)
        m.addItem(.separator())
        add(tr("История буфера"), #selector(openClips), enabled: s.clipboard)
        add(tr("Не давать Mac уснуть"), #selector(flipAwake), on: Awake.shared.on)
        m.addItem(.separator())
        add(tr("Настройки…"), #selector(openSettings), key: ",")
        add(tr("Завершить Снегирь"), #selector(quit), key: "q")
    }

    @objc private func askAccess() { Access.shared.ask() }
    @objc private func repairAccess() { Access.shared.repair() }
    @objc private func flipPad() { Store.shared.s.pad.toggle() }
    @objc private func flipNotch() { Store.shared.s.notch.toggle() }
    @objc private func flipWindows() { Store.shared.s.windows.toggle() }
    @objc private func flipClipboard() { Store.shared.s.clipboard.toggle() }
    @objc private func flipAwake() { Awake.shared.toggle() }
    @objc private func openClips() { DispatchQueue.main.async { self.clips.open() } }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc func openSettings() {
        Journal.step("the settings open")
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 920, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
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
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
