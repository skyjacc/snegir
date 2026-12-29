// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Vision
import os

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

    enum Result: Equatable {
        case text(String), timeout, failed
    }

    enum Progress { case off, paused, queued, reading, waiting, failed, empty, done }

    /// After an OS update Vision can still be preparing its model when the
    /// worker times out. Retry that image once, without blocking newer items.
    struct Retries {
        private enum State { case waiting, retry, skipped }
        private var state: [UUID: State] = [:]

        func progress(_ id: UUID) -> Progress {
            switch state[id] {
            case .waiting: .waiting
            case .skipped: .failed
            case .retry, nil: .queued
            }
        }

        func canRead(_ id: UUID) -> Bool { progress(id) == .queued }

        mutating func record(_ result: Result, for id: UUID) -> Bool {
            switch result {
            case .text: state[id] = nil
            case .timeout where state[id] == nil:
                state[id] = .waiting
                return true
            case .failed, .timeout: state[id] = .skipped
            }
            return false
        }

        mutating func resume(_ id: UUID) -> Bool {
            guard state[id] == .waiting else { return false }
            state[id] = .retry
            return true
        }

        mutating func remove(_ id: UUID) { state[id] = nil }
    }

    static func words(in file: URL) -> String? {
        if case .text(let words) = Worker(UUID()).attempt(in: file) { return words }
        return nil
    }

    /// A single image, on the serial OCR queue. Only the worker that started
    /// this child may stop it. Cancellation never waits for Vision on the UI thread.
    final class Worker {
        let id: UUID
        init(_ id: UUID) { self.id = id }

        private struct State {
            var cancelled = false
            var process: Process?
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        var cancelled: Bool { state.withLock { $0.cancelled } }

        func cancel() {
            let child = state.withLock { s -> Process? in
                guard !s.cancelled else { return nil }
                s.cancelled = true
                return s.process
            }
            if let child {
                DispatchQueue.global(qos: .utility).async { if child.isRunning { child.terminate() } }
            }
        }

        /// A cancelled attempt has no result, including if it lost a race with launch.
        func attempt(in file: URL) -> Result? {
            guard !cancelled else { return nil }
            guard let me = Bundle.main.executableURL else { return .failed }
            let child = Process(), pipe = Pipe()
            child.executableURL = me
            child.arguments = ["--read", file.path]
            child.standardOutput = pipe
            child.standardError = FileHandle.nullDevice
            child.qualityOfService = .utility
            guard (try? child.run()) != nil else { return cancelled ? nil : .failed }
            let stop = state.withLock { s in s.process = child; return s.cancelled }
            if stop && child.isRunning { child.terminate() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            child.waitUntilExit()
            let ignored = state.withLock { s in s.process = nil; return s.cancelled }
            guard !ignored else { return nil }
            if child.terminationReason == .uncaughtSignal, child.terminationStatus == SIGALRM { return .timeout }
            guard child.terminationReason == .exit, child.terminationStatus == 0 else { return .failed }
            return .text(String(decoding: data, as: UTF8.self))
        }
    }
}
