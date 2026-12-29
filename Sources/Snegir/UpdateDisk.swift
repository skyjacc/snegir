// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// The disk image is never opened in Finder. Work in a private directory and
/// keep the mount read-only. Only a copy in Applications will be launched.
enum UpdateDisk {
    private static let modern = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    private static let utility = modern ? "/usr/sbin/diskutil" : "/usr/bin/hdiutil"

    private static func run(_ arguments: [String]) throws {
        let command = Process()
        command.executableURL = URL(fileURLWithPath: utility)
        command.arguments = arguments
        command.standardInput = FileHandle.nullDevice
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        command.terminationHandler = { _ in done.signal() }
        do { try command.run() } catch { throw UpdateError.disk }
        guard done.wait(timeout: .now() + 90) == .success else {
            if command.isRunning { command.terminate() }
            _ = done.wait(timeout: .now() + 5)
            throw UpdateError.disk
        }
        guard command.terminationStatus == 0 else { throw UpdateError.disk }
    }

    private static func device(_ url: URL) -> dev_t? {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR ? info.st_dev : nil
    }

    static func read<T>(_ bytes: Data, update: VerifiedUpdate, body: (URL) throws -> T) throws -> T {
        try update.verify(bytes)
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Snegir-\(UUID().uuidString)", isDirectory: true)
        let disk = dir.appendingPathComponent("Snegir.dmg")
        let mount = dir.appendingPathComponent("volume", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            // Never recursively delete a volume, or eject a disk by its display name.
            try? fm.removeItem(at: disk)
            _ = rmdir(mount.path)
            _ = rmdir(dir.path)
        }
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try bytes.write(to: disk, options: .withoutOverwriting)
        guard let parent = device(dir) else { throw UpdateError.disk }
        func mounted() -> Bool {
            guard let id = device(mount) else { return false }
            return id != parent
        }
        func eject() throws {
            guard mounted() else { return }
            try run(modern ? ["eject", mount.path] : ["detach", mount.path])
            if mounted() { throw UpdateError.disk }
        }
        defer { if mounted() { try? eject() } }
        let arguments = modern
            ? ["image", "attach", "--readOnly", "--nobrowse", "--mountOptions", "noexec,nosuid,nodev", "--mountPoint", mount.path, disk.path]
            : ["attach", "-readonly", "-noautoopen", "-nobrowse", "-mountpoint", mount.path, disk.path]
        try run(arguments)
        guard mounted() else { throw UpdateError.disk }
        let value = try body(mount.appendingPathComponent("Snegir.app"))
        try eject()
        return value
    }
}
