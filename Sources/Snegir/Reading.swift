// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Vision

/// Finds the words in a picture. macOS does it on this Mac, nothing is sent anywhere.
/// It takes about 80 MB, so it runs as a short process of its own: `Snegir --read file.png`.
enum Reading {
    /// The first time after an update macOS prepares itself, on a busy Mac for more than a minute.
    static let limit: UInt32 = 240

    /// Nil when it did not work out, which is not the same as a picture without words.
    static func read(_ file: String) -> String? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        r.automaticallyDetectsLanguage = true
        let can = (try? r.supportedRecognitionLanguages()) ?? []
        r.recognitionLanguages = ["ru-RU", "en-US"].filter(can.contains)
        guard (try? VNImageRequestHandler(cgImage: image).perform([r])) != nil, let found = r.results else { return nil }
        return clean(found.compactMap { $0.topCandidates(1).first?.string })
    }

    /// Card numbers are left out here as well.
    static func clean(_ lines: [String]) -> String {
        String(lines.filter { !ClipStore.looksLikeCard($0) }.joined(separator: "\n").prefix(20_000))
    }

    /// Waits for the other process; call it away from the main thread.
    static func words(in file: URL) -> String? {
        guard let me = Bundle.main.executableURL else { return nil }
        let p = Process(), pipe = Pipe()
        p.executableURL = me
        p.arguments = ["--read", file.path]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.qualityOfService = .utility
        guard (try? p.run()) != nil else { return nil } // it ends by itself at the limit
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : nil
    }
}
