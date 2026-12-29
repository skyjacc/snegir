// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import CryptoKit
import Foundation
import Security

// This utility runs on the release Mac only. The private key stays in its
// keychain. Neither the updater nor the GitHub build can sign a release.
let tag = Data("app.snegir.mac.release.p256.v1".utf8)
let signingAlgorithm = SecKeyAlgorithm.ecdsaSignatureMessageX962SHA256

func stop(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("Signing failed. \(reason)\n".utf8))
    exit(1)
}

func lookup(create: Bool) -> SecKey {
    let q: [CFString: Any] = [
        kSecClass: kSecClassKey, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrApplicationTag: tag,
        kSecMatchLimit: kSecMatchLimitOne, kSecReturnRef: true
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &item)
    if status == errSecSuccess, let item { return item as! SecKey }
    guard status == errSecItemNotFound, create else {
        stop("Release key unavailable (\(status)). Use the Mac where the key was created.")
    }
    let properties: [CFString: Any] = [
        kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
        kSecPrivateKeyAttrs: [
            kSecAttrApplicationTag: tag, kSecAttrLabel: "Snegir Update Signing v1",
            kSecAttrIsPermanent: true, kSecAttrIsSensitive: true, kSecAttrIsExtractable: false
        ] as [CFString: Any]
    ]
    var err: Unmanaged<CFError>?
    guard let key = SecKeyCreateRandomKey(properties as CFDictionary, &err) else {
        stop("Keychain could not create a signing key (\(err.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0)).")
    }
    return key
}

func publicBytes(_ key: SecKey) -> Data {
    guard let pub = SecKeyCopyPublicKey(key), let data = SecKeyCopyExternalRepresentation(pub, nil),
          CFDataGetLength(data) == 65 else { stop("No public key.") }
    return data as Data
}

func sign(_ message: Data, using key: SecKey) -> Data {
    guard let result = SecKeyCreateSignature(key, signingAlgorithm, message as CFData, nil),
          let pub = SecKeyCopyPublicKey(key), SecKeyVerifySignature(pub, signingAlgorithm, message as CFData, result, nil)
    else { stop("The keychain could not sign or verify the update.") }
    return result as Data
}

let args = CommandLine.arguments
guard (args.count == 3 && args[1] == "init") || (args.count == 6 && args[1] == "sign") else {
    stop("Use Tools/sign-update.sh.")
}
let keyFile = URL(fileURLWithPath: args[2])
let hasPublicKey = FileManager.default.fileExists(atPath: keyFile.path)
let key = lookup(create: args[1] == "init" && !hasPublicKey)
let bytes = publicBytes(key)
let publicData = Data((bytes.base64EncodedString() + "\n").utf8)
if hasPublicKey {
    guard try Data(contentsOf: keyFile) == publicData else { stop("The pinned public key does not match this Mac.") }
}
if args[1] == "init" {
    guard publicBytes(lookup(create: false)) == bytes else { stop("Could not reopen the signing key.") }
    _ = sign(Data("Snegir release key test".utf8), using: key)
    if !hasPublicKey { try publicData.write(to: keyFile, options: .withoutOverwriting) }
    print("Public key fingerprint (SHA-256) \(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())")
} else {
    guard hasPublicKey, args[3].range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
        stop("Check the release version and public key.")
    }
    let data = try Data(contentsOf: URL(fileURLWithPath: args[4]), options: .mappedIfSafe)
    guard (1...100_000_000).contains(data.count) else { stop("Unexpected disk image size.") }
    let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let fields: [String: Any] = ["format": 1, "bundle": "app.snegir.mac", "version": args[3], "bytes": data.count, "sha256": hash]
    let message = try JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
    let signature = sign(message, using: key)
    let envelope = ["payload": message.base64EncodedString(), "signature": signature.base64EncodedString()]
    let raw = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys, .prettyPrinted])
    try raw.write(to: URL(fileURLWithPath: args[5]), options: .atomic)
    print("Signed Snegir \(args[3]). SHA-256 of Snegir.dmg \(hash)")
}
