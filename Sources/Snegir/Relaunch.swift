// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit

/// The old instance owns the profile until it has flushed the clipboard and
/// journal. The new one starts AppKit, acknowledges its PID, then waits for
/// the old process to exit. Neither instance receives an arbitrary file path.
struct Relaunch {
    static let argument = "--snegir-relaunch"
    private let id: UUID
    private let oldPID: pid_t
    private let folder: URL
    private var ready: URL { folder.appendingPathComponent("ready") }
    private var accepted: URL { folder.appendingPathComponent("accepted") }

    private init(_ id: UUID, _ pid: pid_t) {
        self.id = id
        oldPID = pid
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Snegir-start-\(id.uuidString)")
    }

    private func clean() {
        _ = unlink(ready.path)
        _ = unlink(accepted.path)
        _ = rmdir(folder.path)
    }

    @MainActor static func launch(_ target: URL) async throws {
        let handoff = Self(UUID(), getpid())
        try FileManager.default.createDirectory(at: handoff.folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        var success = false
        defer { if !success { handoff.clean() } }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = false
        config.arguments = [argument, "\(handoff.oldPID)", handoff.id.uuidString]
        let child = try await NSWorkspace.shared.openApplication(at: target, configuration: config)
        guard child.processIdentifier != getpid(), child.bundleIdentifier == UpdateFeed.bundleID,
              child.bundleURL?.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path
        else { throw UpdateError.launch }
        let expected = Data("\(child.processIdentifier)".utf8)
        for _ in 0..<200 {
            if child.isTerminated { break }
            if (try? Data(contentsOf: handoff.ready)) == expected {
                try expected.write(to: handoff.accepted, options: .withoutOverwriting)
                success = true
                return
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw UpdateError.launch
    }

    /// Runs only during a handoff. Exiting here must not run normal profile
    /// cleanup, since the original instance may still be using that profile.
    @MainActor static func waitForPrevious() async -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: argument), args.count > i + 2,
              let pid = pid_t(args[i + 1]), pid > 1, pid != getpid(), let id = UUID(uuidString: args[i + 2]),
              let previous = NSRunningApplication(processIdentifier: pid), previous.bundleIdentifier == UpdateFeed.bundleID,
              AppLocation.installed(Bundle.main.bundleURL)
        else { return false }
        let handoff = Self(id, pid)
        var info = stat()
        guard lstat(handoff.folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { return false }
        let mark = Data("\(getpid())".utf8)
        do { try mark.write(to: handoff.ready, options: .withoutOverwriting) } catch { return false }
        for _ in 0..<600 {
            guard AppIdentity.exists(handoff.folder) else { return false }
            if previous.isTerminated || (kill(pid, 0) != 0 && errno == ESRCH) {
                let ok = (try? Data(contentsOf: handoff.accepted)) == mark
                handoff.clean()
                return ok
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}

@MainActor
enum AppReplacement {
    private(set) static var switching = false

    private static func otherCopyRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: UpdateFeed.bundleID)
            .contains { !$0.isTerminated && $0.processIdentifier != getpid() }
    }

    /// Staging can take seconds. Only the last, atomic switch makes quitting
    /// unsafe. Failed launches restore the old bundle before showing an error.
    static func activate(_ staged: StagedInstall) async throws {
        guard !switching, !otherCopyRunning() else { throw UpdateError.running }
        guard AppLocation.installed(staged.target) else { throw UpdateError.location }
        switching = true
        defer { switching = false }
        try await Task.detached(priority: .userInitiated) { try staged.apply() }.value
        do {
            try await Relaunch.launch(staged.target)
        } catch {
            try await Task.detached(priority: .userInitiated) { try staged.rollback() }.value
            throw UpdateError.launch
        }
        await Task.detached(priority: .userInitiated) { staged.finish() }.value
        switching = false
        NSApp.terminate(nil)
    }
}
