// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Vision

/// Finds the words in a picture. macOS does it on this Mac, nothing is sent anywhere.
/// It takes about 80 MB, so it runs as a short process of its own: `Snegir --read file.png`.
enum Reading {
    static func read(_ file: String) -> String {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return "" }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = true
        r.automaticallyDetectsLanguage = true
        let can = (try? r.supportedRecognitionLanguages()) ?? []
        r.recognitionLanguages = ["ru-RU", "en-US"].filter(can.contains)
        try? VNImageRequestHandler(cgImage: image).perform([r])
        return clean((r.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    /// Card numbers are left out here as well.
    static func clean(_ lines: [String]) -> String {
        String(lines.filter { !ClipStore.looksLikeCard($0) }.joined(separator: "\n").prefix(20_000))
    }

    /// Waits for the other process; call it away from the main thread.
    static func words(in file: URL) -> String {
        guard let me = Bundle.main.executableURL else { return "" }
        let p = Process(), pipe = Pipe()
        p.executableURL = me
        p.arguments = ["--read", file.path]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.qualityOfService = .utility
        guard (try? p.run()) != nil else { return "" }
        // The very first time macOS prepares itself for a good ten seconds.
        let limit = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 60, execute: limit)
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        limit.cancel()
        return p.terminationStatus == 0 ? String(decoding: d, as: UTF8.self) : ""
    }
}
