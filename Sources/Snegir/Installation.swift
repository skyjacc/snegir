// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import Security

/// Only the two standard Applications folders are update destinations.
/// A launch from a DMG, a download or an App Translocation is setup only.
enum AppLocation {
    static let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
    static let personal = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    static let filename = "Snegir.app"

    static func installed(_ url: URL) -> Bool {
        guard url.lastPathComponent == filename else { return false }
        let folder = url.deletingLastPathComponent().path
        return (folder == system.path || folder == personal.path) && url.resolvingSymlinksInPath().path == url.standardizedFileURL.path
    }

    static func needsSetup(_ url: URL) -> Bool {
        guard url.pathExtension == "app", !installed(url) else { return false }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        return url.pathComponents.contains("AppTranslocation") || url.path.hasPrefix("/Volumes/")
            || downloads.map { url.path.hasPrefix($0.path + "/") } == true
    }

    static func destination() throws -> URL {
        let fm = FileManager.default
        let common = system.appendingPathComponent(filename)
        let user = personal.appendingPathComponent(filename)
        let existing = [common, user].filter { AppIdentity.exists($0) }
        guard existing.count < 2 else { throw UpdateError.occupied }
        let url = existing.first ?? (fm.isWritableFile(atPath: system.path) ? common : user)
        guard installed(url) else { throw UpdateError.location }
        return url
    }
}

/// Read the plist from disk. Bundle(url:) may cache the previous build at
/// the same path after an atomic rename.
struct AppIdentity: Equatable, Sendable {
    let version: ReleaseVersion
    private let file: ino_t
    private let device: dev_t
    private let cdHash: Data
    private let team: String?

    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 || errno != ENOENT
    }

    static func version(at url: URL) throws -> ReleaseVersion {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let contents = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              contents["CFBundleIdentifier"] as? String == UpdateFeed.bundleID,
              contents["CFBundlePackageType"] as? String == "APPL",
              contents["CFBundleExecutable"] as? String == "Snegir",
              let short = contents["CFBundleShortVersionString"] as? String,
              contents["CFBundleVersion"] as? String == short, let version = ReleaseVersion(short)
        else { throw UpdateError.occupied }
        guard let minimum = contents["LSMinimumSystemVersion"] as? String,
              let minOS = ReleaseVersion(minimum.split(separator: ".").count == 2 ? minimum + ".0" : minimum)
        else { throw UpdateError.incompatible }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard let current = ReleaseVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"), current >= minOS
        else { throw UpdateError.incompatible }
        return version
    }

    init(_ url: URL) throws {
        var attrs = stat()
        guard lstat(url.path, &attrs) == 0, attrs.st_mode & S_IFMT == S_IFDIR else { throw UpdateError.occupied }
        file = attrs.st_ino
        device = attrs.st_dev
        // Snegir ships regular files and directories only. Never follow a link
        // inside the bundle when copying between volumes.
        var failed = false
        guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileResourceTypeKey],
            errorHandler: { _, _ in failed = true; return false }) else { throw UpdateError.unverified }
        for case let entry as URL in entries {
            let type = try entry.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
            guard type == .regular || type == .directory else { throw UpdateError.unverified }
        }
        guard !failed else { throw UpdateError.unverified }
        version = try Self.version(at: url)
        var code: SecStaticCode?, info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any],
              values[kSecCodeInfoIdentifier as String] as? String == UpdateFeed.bundleID,
              let hash = values[kSecCodeInfoUnique as String] as? Data, !hash.isEmpty
        else { throw UpdateError.unverified }
        cdHash = hash
        team = values[kSecCodeInfoTeamIdentifier as String] as? String
        if team != nil {
            var requirement: SecRequirement?
            let developerID = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            guard SecRequirementCreateWithString(developerID as CFString, [], &requirement) == errSecSuccess,
                  let requirement, SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
            else { throw UpdateError.unverified }
        }
    }

    func sameBuild(as other: Self) -> Bool { cdHash == other.cdHash && version == other.version && team == other.team }
    func allows(_ next: Self) -> Bool { next.version > version && (team == nil || team == next.team) }
}

struct Installation: Sendable {
    let target: URL
    let previous: AppIdentity?
    let version: ReleaseVersion
    let publicKey: Data

    init(target: URL, version: ReleaseVersion, publicKey: Data) throws {
        let parent = target.deletingLastPathComponent()
        guard target.lastPathComponent == AppLocation.filename,
              parent.resolvingSymlinksInPath().path == parent.standardizedFileURL.path else { throw UpdateError.location }
        self.target = target
        self.version = version
        self.publicKey = publicKey
        previous = AppIdentity.exists(target) ? try AppIdentity(target) : nil
        if let previous {
            guard previous.version < version else { throw UpdateError.occupied }
            // Early releases had no key. Setup must respect the original pin
            // once the user has installed an update-capable version.
            if AppIdentity.exists(UpdateFeed.keyFile(in: target)), try UpdateFeed.key(in: target) != publicKey {
                throw UpdateError.unverified
            }
        }
    }

    private func validate(_ source: URL) throws -> AppIdentity {
        let next = try AppIdentity(source)
        guard next.version == version, try UpdateFeed.key(in: source) == publicKey,
              previous?.allows(next) != false else { throw UpdateError.unverified }
        return next
    }

    /// Stage beside the destination so the switch is a single filesystem
    /// operation even if the download was on another disk.
    func prepare(copyFrom source: URL) throws -> StagedInstall {
        let next = try validate(source)
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        if parent.path == AppLocation.personal.path && !AppIdentity.exists(parent) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: false)
        }
        guard parent.resolvingSymlinksInPath().path == parent.standardizedFileURL.path, fm.isWritableFile(atPath: parent.path)
        else { throw UpdateError.location }
        let folder = parent.appendingPathComponent(".Snegir-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let app = folder.appendingPathComponent(AppLocation.filename)
            try fm.copyItem(at: source, to: app)
            let staged = try validate(app)
            guard staged.sameBuild(as: next) else { throw UpdateError.unverified }
            return StagedInstall(plan: self, copy: app, expected: staged)
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}

/// Only the process that staged the verified copy may swap it into place.
/// The old build remains available until the replacement reports a launch.
final class StagedInstall {
    private let plan: Installation
    private let copy: URL
    private let expected: AppIdentity
    private var swapped = false
    private var done = false

    fileprivate init(plan: Installation, copy: URL, expected: AppIdentity) {
        self.plan = plan
        self.copy = copy
        self.expected = expected
    }

    deinit {
        // Keep the previous build if recovery could not be confirmed.
        if !swapped && !done { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
    }

    var target: URL { plan.target }

    func apply() throws {
        guard !swapped, !done, target.deletingLastPathComponent().resolvingSymlinksInPath().path == target.deletingLastPathComponent().standardizedFileURL.path,
              try AppIdentity(copy) == expected else { throw UpdateError.unverified }
        let flags: UInt32
        if let previous = plan.previous {
            guard try AppIdentity(target) == previous else { throw UpdateError.occupied }
            flags = UInt32(RENAME_SWAP)
        } else {
            flags = UInt32(RENAME_EXCL)
        }
        guard renamex_np(copy.path, target.path, flags) == 0 else { throw UpdateError.location }
        swapped = true
        do {
            guard try AppIdentity(target) == expected else { throw UpdateError.unverified }
            if let previous = plan.previous, try AppIdentity(copy) != previous { throw UpdateError.occupied }
        } catch {
            try rollback()
            throw error
        }
    }

    func rollback() throws {
        guard swapped, !done else { return }
        let old = plan.previous
        let flags = UInt32(old == nil ? RENAME_EXCL : RENAME_SWAP)
        guard (try? AppIdentity(target)) == expected,
              old == nil || (try? AppIdentity(copy)) == old,
              renamex_np(target.path, copy.path, flags) == 0 else { throw UpdateError.recovery }
        swapped = false
    }

    func finish() {
        guard swapped, !done else { return }
        done = true
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }
}
