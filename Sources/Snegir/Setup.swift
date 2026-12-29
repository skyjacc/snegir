// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

extension UpdateError {
    var explanation: String {
        switch self {
        case .network: tr("Не удалось связаться с GitHub. Проверь подключение и повтори позже.")
        case .limited: tr("GitHub временно ограничил запросы. Повтори проверку позже.")
        case .invalidRelease: tr("GitHub вернул неполные данные о версии. Повтори проверку позже.")
        case .unverified: tr("Не удалось подтвердить подпись Снегиря. Установка остановлена.")
        case .wrongImage: tr("Размер или контрольная сумма файла не совпали. Загрузи обновление заново.")
        case .incompatible: tr("Этой версии Снегиря нужна более новая macOS.")
        case .location: tr("Не удалось записать Снегирь в «Программы». Проверь права на эту папку или перенеси приложение вручную.")
        case .occupied: tr("В «Программах» уже есть другая копия. Проверь версию и расположение Снегиря в Finder.")
        case .running: tr("Закрой другую копию Снегиря через меню с птицей и повтори установку.")
        case .disk: tr("Не удалось подготовить приложение. Проверь свободное место и повтори попытку.")
        case .launch: tr("macOS не открыла новую копию. Изменения отменены. Проверь запуск из «Программ».")
        case .recovery: tr("Не удалось вернуть прежнюю копию. Она сохранена в скрытой папке .Snegir-… рядом с приложением. Проверь обе версии в Finder.")
        }
    }
}

struct UpdateActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: compact ? 12 : 13, weight: .semibold))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, compact ? 11 : 15)
            .frame(height: compact ? 28 : 34)
            .foregroundStyle(Look.onAccent)
            .background(Look.accent, in: Capsule())
            .contentShape(Capsule())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
    }
}

/// Shown before creating the usual AppDelegate. No profile, permission prompt,
/// clipboard polling, background checks or system-wide hooks while in setup.
@MainActor
final class SetupController: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    static let shared = SetupController()
    private var window: NSWindow?
    @Published private(set) var plan: Installation?
    @Published private(set) var problem: UpdateError?
    @Published private(set) var busy = false
    @Published private(set) var installed: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: SetupCard.size),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        self.window = window
        window.title = tr("Установка Снегиря")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: SetupView(setup: self))
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        inspect()
    }

    private func inspect() {
        guard !busy else { return }
        busy = true
        plan = nil
        installed = nil
        problem = nil
        Task {
            defer { busy = false }
            do {
                let target = try AppLocation.destination()
                let result = try await Task.detached(priority: .userInitiated) { () -> Installation? in
                    guard let version = ReleaseVersion.current else { throw UpdateError.unverified }
                    if AppIdentity.exists(target), try AppIdentity(target).version >= version { return nil }
                    return try Installation(target: target, version: version, publicKey: UpdateFeed.key())
                }.value
                if let result { plan = result } else { installed = target }
            } catch { problem = error as? UpdateError ?? .disk }
        }
    }

    var step: SetupStep {
        if busy { return plan == nil ? .checking : .copying }
        if let problem { return .failed(problem) }
        if installed != nil { return .installed }
        guard let plan else { return .checking }
        return .ready(plan.version, previous: plan.previous?.version)
    }

    func proceed() {
        switch step.action {
        case .show:
            if let installed { NSWorkspace.shared.activateFileViewerSelecting([installed]) }
        case .retry: inspect()
        case .install: install()
        case nil: break
        }
    }

    private func install() {
        guard !busy, let plan else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let staged = try await Task.detached(priority: .userInitiated) {
                    try plan.prepare(copyFrom: Bundle.main.bundleURL)
                }.value
                try await AppReplacement.activate(staged)
            } catch { problem = error as? UpdateError ?? .disk }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppReplacement.switching ? .terminateCancel : .terminateNow
    }
}

/// Only the ready state can change an installation. Retry always re-inspects the destination.
enum SetupStep: Equatable {
    case checking, ready(ReleaseVersion, previous: ReleaseVersion?), copying, installed, failed(UpdateError)
    enum Action { case install, retry, show }
    var action: Action? {
        switch self {
        case .ready: .install
        case .installed: .show
        case .failed(.recovery), .checking, .copying: nil
        case .failed: .retry
        }
    }

    var title: String {
        switch self {
        case .checking: tr("Проверка установки…")
        case .copying: tr("Установка Снегиря…")
        case .installed: tr("Снегирь уже установлен")
        case .failed: tr("Установка остановлена")
        case let .ready(version, previous):
            previous == nil ? tr("Установить Снегирь \(version)?") : tr("Обновить Снегирь до \(version)?")
        }
    }

    var detail: String {
        switch self {
        case .checking: tr("Ищем Снегирь в «Программах».")
        case .copying: tr("Снегирь откроется автоматически.")
        case .installed: tr("В «Программах» уже есть эта версия или новее.")
        case let .failed(error): error.explanation
        case .ready(_, nil): tr("Снегирь откроется из папки «Программы».")
        case let .ready(_, .some(previous)): tr("Сейчас стоит версия \(previous). Настройки и история сохранятся.")
        }
    }

    var button: String {
        switch action {
        case .install:
            if case .ready(_, nil) = self { return tr("Установить и открыть") }
            return tr("Обновить и открыть")
        case .show: return tr("Показать в Finder")
        case .retry: return tr("Проверить снова")
        case nil: return ""
        }
    }
}

private struct SetupView: View {
    @ObservedObject var setup: SetupController
    var body: some View {
        SetupCard(step: setup.step, proceed: setup.proceed, close: { NSApp.terminate(nil) })
    }
}

struct SetupCard: View {
    static let size = CGSize(width: 470, height: 232)
    let step: SetupStep
    let proceed: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 13) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text(step.title).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(step.detail).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    if case .ready = step {
                        Text(tr("Проверку обновлений на GitHub раз в день можно отключить в настройках."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.top, 5)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if step == .checking || step == .copying { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                Button(tr("Закрыть"), action: close).keyboardShortcut(.cancelAction)
                    .disabled(step == .checking || step == .copying)
                if step.action != nil {
                    Button(step.button, action: proceed)
                        .buttonStyle(UpdateActionStyle()).keyboardShortcut(.defaultAction)
                }
            }.controlSize(.large)
        }
        .padding(.horizontal, 25).padding(.top, 37).padding(.bottom, 22)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
    }
}
