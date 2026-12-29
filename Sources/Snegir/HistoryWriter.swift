// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import os

/// The history is a complete snapshot. While a write is in progress only
/// the latest pending snapshot matters, including an empty one after Clear.
final class HistoryWriter {
    let queue = DispatchQueue(label: "app.snegir.history", qos: .utility)
    private struct State {
        var latest: [Clip]?
        var running = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let write: ([Clip]) -> Void

    init(write: @escaping ([Clip]) -> Void) { self.write = write }

    func submit(_ items: [Clip]) {
        let start = state.withLock { s in
            s.latest = items
            guard !s.running else { return false }
            s.running = true
            return true
        }
        guard start else { return }
        queue.async {
            while let next = self.take() {
                autoreleasepool { self.write(next) }
            }
        }
    }

    // Checking for work and going idle must be atomic with respect to submit.
    private func take() -> [Clip]? {
        state.withLock { s in
            guard let snapshot = s.latest else { s.running = false; return nil }
            s.latest = nil
            return snapshot
        }
    }

    /// Called on the same thread as submit, once all clipboard reads have completed.
    func finish() { queue.sync {} }
}
