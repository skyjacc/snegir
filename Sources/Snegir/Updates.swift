// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI

enum UpdateSchedule {
    static let day: TimeInterval = 86_400
    /// A bad date or a clock moved backwards must not suppress checks forever.
    static func remaining(from last: Date?, now: Date) -> TimeInterval {
        guard let last, last <= now else { return 0 }
        return max(0, day - now.timeIntervalSince(last))
    }
}

/// An offer may survive a restart. Treat the cache as untrusted and validate
/// the signed metadata again against the currently running copy.
struct SavedOffer: Codable {
    let version: String
    let bytes: Int
    let manifest: Data

    init(_ update: VerifiedUpdate) {
        version = update.files.version.description
        bytes = update.files.imageBytes
        manifest = update.manifest
    }

    func restore(current: ReleaseVersion, key: Data) throws -> VerifiedUpdate {
        guard let version = ReleaseVersion(version) else { throw UpdateError.invalidRelease }
        let files = ReleaseFiles(version: version, imageBytes: bytes, manifestBytes: manifest.count)
        return try UpdateFeed.verify(manifest, files: files, current: current, key: key)
    }
}

@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()
    enum Activity: Equatable {
        case idle, checking, downloading(Int), preparing, relaunching
        var cancellable: Bool {
            switch self {
            case .checking, .downloading: true
            default: false
            }
        }
    }

    @Published private(set) var offer: VerifiedUpdate?
    @Published private(set) var activity = Activity.idle
    @Published private(set) var problem: UpdateError?
    @Published private(set) var checked: Date?
    private let defaults = UserDefaults.standard
    private let lastAttempt = "updates.attempt", success = "updates.checked", saved = "updates.offer"
    private var automatic = false
    private var job: Task<Void, Never>?
    private var backgroundCheck = false
    private var timer: Timer?
    private var prompt: NSPanel?
    private var dismiss: DispatchWorkItem?

    var busy: Bool { activity != .idle }
    var enabled: Bool {
        TemporaryProfile.current == nil && ReleaseVersion.current != nil &&
        Bundle.main.bundleIdentifier == UpdateFeed.bundleID && AppLocation.installed(Bundle.main.bundleURL) &&
        ProcessInfo.processInfo.environment["SNEGIR_HOME"] == nil
    }

    func start() {
        guard enabled, let current = ReleaseVersion.current else { return }
        if let cache = defaults.data(forKey: saved),
           let item = try? JSONDecoder().decode(SavedOffer.self, from: cache),
           let verified = try? item.restore(current: current, key: UpdateFeed.key()) {
            offer = verified
        } else { defaults.removeObject(forKey: saved) }
        if defaults.string(forKey: "updates.build") == current.description {
            checked = defaults.object(forKey: success) as? Date
        }
        configure(Store.shared.s.automaticUpdates)
    }

    func configure(_ value: Bool) {
        guard value != automatic else { return }
        automatic = value
        if !value {
            if backgroundCheck { cancel() }
            hidePrompt()
        }
        schedule()
    }

    func schedule() {
        timer?.invalidate()
        timer = nil
        guard automatic, enabled, !busy else { return }
        let remaining = UpdateSchedule.remaining(from: defaults.object(forKey: lastAttempt) as? Date, now: Date())
        let t = Timer(timeInterval: max(20, remaining), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.check(manual: false) }
        }
        t.tolerance = 10
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func check(manual: Bool) {
        guard enabled, !busy, let current = ReleaseVersion.current else { return }
        guard manual || automatic else { return }
        let now = Date()
        if !manual, UpdateSchedule.remaining(from: defaults.object(forKey: lastAttempt) as? Date, now: now) > 0 {
            schedule()
            return
        }
        hidePrompt()
        timer?.invalidate()
        defaults.set(now, forKey: lastAttempt)
        problem = nil
        activity = .checking
        backgroundCheck = !manual
        job = Task { [self] in
            defer { finishJob() }
            do {
                let update = try await UpdateFeed.check(current: current, key: UpdateFeed.key())
                try Task.checkCancellation()
                offer = update
                checked = Date()
                defaults.set(checked, forKey: success)
                defaults.set(current.description, forKey: "updates.build")
                if let update {
                    defaults.set(try JSONEncoder().encode(SavedOffer(update)), forKey: saved)
                    if !manual && automatic { showPrompt(update) }
                } else { defaults.removeObject(forKey: saved) }
            } catch {
                guard !Task.isCancelled else { return }
                problem = error as? UpdateError ?? .network
                if problem != .network && problem != .limited {
                    offer = nil
                    defaults.removeObject(forKey: saved)
                }
            }
        }
    }

    func install() {
        guard !busy, enabled, let offer, let current = ReleaseVersion.current else { return }
        hidePrompt()
        timer?.invalidate()
        problem = nil
        activity = .downloading(0)
        job = Task { [self] in
            defer { finishJob() }
            do {
                let app = Bundle.main.bundleURL
                let key = try UpdateFeed.key()
                let update = try SavedOffer(offer).restore(current: current, key: key)
                let data = try await UpdateTransfer.get(update.files.imageURL, limit: update.files.imageBytes) { [weak self] percent in
                    Task { @MainActor in
                        guard let self, case .downloading(let prior) = self.activity, percent > prior else { return }
                        self.activity = .downloading(percent)
                    }
                }
                try Task.checkCancellation()
                activity = .preparing
                let staged = try await Task.detached(priority: .userInitiated) {
                    let plan = try Installation(target: app, version: update.files.version, publicKey: key)
                    guard plan.previous?.version == current, try UpdateFeed.key(in: app) == key else { throw UpdateError.occupied }
                    return try UpdateDisk.read(data, update: update) { try plan.prepare(copyFrom: $0) }
                }.value
                activity = .relaunching
                try await AppReplacement.activate(staged)
            } catch {
                if !Task.isCancelled { problem = error as? UpdateError ?? .disk }
            }
        }
    }

    func cancel() {
        if activity.cancellable { job?.cancel() }
    }

    private func finishJob() {
        activity = .idle
        job = nil
        backgroundCheck = false
        schedule()
    }

    func hidePrompt() {
        dismiss?.cancel()
        dismiss = nil
        prompt?.orderOut(nil)
        prompt = nil
    }

    /// A nonactivating panel avoids stealing keystrokes or requiring a new
    /// notification permission. The action stays in the menu after it fades.
    private func showPrompt(_ update: VerifiedUpdate) {
        guard let area = NSScreen.main?.visibleFrame else { return }
        let frame = NSRect(x: area.maxX - 378, y: area.maxY - 156, width: 360, height: 138)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: UpdatePrompt(version: update.files.version) { [weak self] install in
            self?.hidePrompt()
            if install {
                Router.shared.page = .updates
                AppDelegate.shared?.openSettings()
                self?.install()
            }
        })
        prompt = panel
        panel.orderFrontRegardless()
        let close = DispatchWorkItem { [weak self] in self?.hidePrompt() }
        dismiss = close
        DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: close)
    }
}
