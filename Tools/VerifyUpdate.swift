// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation

/// Release verification exercises the same signature, mount, copy, swap and
/// rollback code as the app. It never launches a GUI or touches Applications.
@main
enum VerifyUpdate {
    static func main() {
        do { try verify() }
        catch {
            FileHandle.standardError.write(Data("Update verification failed. \(error)\n".utf8))
            exit(1)
        }
    }

    static func verify() throws {
        let args = CommandLine.arguments
        guard (4...5).contains(args.count), let version = ReleaseVersion(args[2]) else { throw UpdateError.invalidRelease }
        let fm = FileManager.default
        let directory = URL(fileURLWithPath: args[1], isDirectory: true)
        let pub = try String(contentsOfFile: args[3], encoding: .ascii)
        guard let key = Data(base64Encoded: pub.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw UpdateError.unverified }
        let root = fm.temporaryDirectory.appendingPathComponent("Snegir-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let target = root.appendingPathComponent("Snegir.app")
        if args.count == 5 {
            let old = URL(fileURLWithPath: args[4])
            _ = try AppIdentity(old)
            try fm.copyItem(at: old, to: target)
        }
        let plan = try Installation(target: target, version: version, publicKey: key)
        let current = plan.previous?.version ?? ReleaseVersion("0.0.0")!
        let image = try Data(contentsOf: directory.appendingPathComponent("Snegir.dmg"))
        let metadata = try Data(contentsOf: directory.appendingPathComponent("Snegir.update.json"))
        let files = ReleaseFiles(version: version, imageBytes: image.count, manifestBytes: metadata.count)
        let update = try UpdateFeed.verify(metadata, files: files, current: current, key: key)
        var corrupt = image
        corrupt[corrupt.count / 2] ^= 1
        guard (try? update.verify(corrupt)) == nil else { throw UpdateError.unverified }
        print("PASS signed manifest and rejection of a one-byte change")
        let staged = try UpdateDisk.read(image, update: update) { try plan.prepare(copyFrom: $0) }
        print("PASS disk image, bundle, version, code signatures and pinned update key")
        try staged.apply()
        guard try AppIdentity(target).version == version else { throw UpdateError.wrongImage }
        try staged.rollback()
        if let old = plan.previous {
            guard try AppIdentity(target) == old else { throw UpdateError.recovery }
            print("PASS rollback restored \(old.version) with original file identity")
        } else {
            guard !AppIdentity.exists(target) else { throw UpdateError.recovery }
            print("PASS rollback restored empty destination")
        }
        try staged.apply()
        staged.finish()
        guard try AppIdentity(target).version == version, try fm.contentsOfDirectory(atPath: root.path) == ["Snegir.app"] else { throw UpdateError.disk }
        print("PASS private installation of \(version), no staging files left")
        guard (try? Installation(target: target, version: version, publicKey: key)) == nil else { throw UpdateError.occupied }
        let higher = ReleaseVersion("999999999.999999999.999999999")!
        if higher > version {
            var wrong = key
            wrong[1] ^= 1
            guard (try? Installation(target: target, version: higher, publicKey: key)) != nil,
                  (try? Installation(target: target, version: higher, publicKey: wrong)) == nil else { throw UpdateError.unverified }
        }
        print("PASS same-version replacement and unexpected key change rejected")
    }
}
