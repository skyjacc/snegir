// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import CryptoKit
import Foundation

/// Stable releases use three decimal components. Never compare tags as strings
/// and never put a value supplied by the server into a URL before parsing it.
struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]

    init?(_ value: String) {
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ field in
            (1...9).contains(field.utf8.count) && field.utf8.allSatisfy { (48...57).contains($0) }
                && (field == "0" || field.first != "0")
        }) else { return nil }
        parts = fields.compactMap { Int($0) }
    }

    var description: String { parts.map(String.init).joined(separator: ".") }
    static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }

    static let current = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(ReleaseVersion.init)
}

enum UpdateError: Error, Equatable {
    case network, limited, invalidRelease, unverified, wrongImage, incompatible
    case location, occupied, running, disk, launch, recovery
}

struct ReleaseFiles: Sendable {
    let version: ReleaseVersion
    let imageBytes: Int
    let manifestBytes: Int

    func asset(_ name: String) -> URL {
        URL(string: "https://github.com/skyjacc/snegir/releases/download/v\(version)/\(name)")!
    }
    var imageURL: URL { asset("Snegir.dmg") }
    var manifestURL: URL { asset("Snegir.update.json") }
}

struct VerifiedUpdate: Sendable {
    let files: ReleaseFiles
    let manifest: Data
    private let digest: String

    fileprivate init(files: ReleaseFiles, manifest: Data, digest: String) {
        self.manifest = manifest
        self.files = files
        self.digest = digest
    }

    /// Check the exact bytes before passing them to the disk image driver.
    func verify(_ data: Data) throws {
        guard data.count == files.imageBytes,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
        else { throw UpdateError.wrongImage }
    }
}

enum UpdateFeed {
    static let bundleID = "app.snegir.mac"
    static let latest = URL(string: "https://api.github.com/repos/skyjacc/snegir/releases/latest")!
    static let releaseLimit = 1_048_576, manifestLimit = 8192, imageLimit = 100_000_000

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, size: Int, browser_download_url: String }
        let tag_name: String, draft: Bool, prerelease: Bool, assets: [Asset]
    }
    private struct Envelope: Decodable { let payload: Data, signature: Data }
    private struct Manifest: Decodable {
        let format: Int, bundle: String, version: String, bytes: Int, sha256: String
    }

    static func keyFile(in app: URL) -> URL { app.appendingPathComponent("Contents/Resources/UpdateKey.pub") }

    static func key(in app: URL = Bundle.main.bundleURL) throws -> Data {
        let file = keyFile(in: app)
        guard let raw = try? String(contentsOf: file, encoding: .ascii),
              let bytes = Data(base64Encoded: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              bytes.count == 65, (try? P256.Signing.PublicKey(x963Representation: bytes)) != nil
        else { throw UpdateError.unverified }
        return bytes
    }

    /// GitHub only locates the release. It cannot authorize installation.
    static func newer(_ data: Data, than current: ReleaseVersion) throws -> ReleaseFiles? {
        guard data.count <= releaseLimit, let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease, release.tag_name.first == "v",
              let version = ReleaseVersion(String(release.tag_name.dropFirst()))
        else { throw UpdateError.invalidRelease }
        guard version > current else { return nil }
        let images = release.assets.filter { $0.name == "Snegir.dmg" }
        let manifests = release.assets.filter { $0.name == "Snegir.update.json" }
        guard images.count == 1, manifests.count == 1, let image = images.first, let manifest = manifests.first,
              (1...imageLimit).contains(image.size), (1...manifestLimit).contains(manifest.size)
        else { throw UpdateError.unverified }
        let files = ReleaseFiles(version: version, imageBytes: image.size, manifestBytes: manifest.size)
        guard files.imageURL.absoluteString == image.browser_download_url,
              files.manifestURL.absoluteString == manifest.browser_download_url
        else { throw UpdateError.invalidRelease }
        return files
    }

    static func verify(_ raw: Data, files: ReleaseFiles, current: ReleaseVersion, key: Data) throws -> VerifiedUpdate {
        let decoder = JSONDecoder()
        guard files.version > current, (1...imageLimit).contains(files.imageBytes),
              raw.count == files.manifestBytes, raw.count <= manifestLimit,
              let envelope = try? decoder.decode(Envelope.self, from: raw),
              let signer = try? P256.Signing.PublicKey(x963Representation: key),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: envelope.signature),
              signer.isValidSignature(signature, for: envelope.payload),
              let manifest = try? decoder.decode(Manifest.self, from: envelope.payload),
              manifest.format == 1, manifest.bundle == bundleID, manifest.version == files.version.description,
              manifest.bytes == files.imageBytes, manifest.sha256.utf8.count == 64,
              manifest.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw UpdateError.unverified }
        return VerifiedUpdate(files: files, manifest: raw, digest: manifest.sha256)
    }

    static func check(current: ReleaseVersion, key: Data) async throws -> VerifiedUpdate? {
        let raw = try await UpdateTransfer.get(latest, limit: releaseLimit)
        guard let files = try newer(raw, than: current) else { return nil }
        try Task.checkCancellation()
        let manifest = try await UpdateTransfer.get(files.manifestURL, limit: files.manifestBytes)
        return try verify(manifest, files: files, current: current, key: key)
    }
}
