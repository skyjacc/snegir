// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import CSystem
import os

/// Small knocks of the trackpad under the finger.
enum Haptic {
    enum Kind: Int32 { case step = 3, end = 4 }

    private static let queue = DispatchQueue(label: "app.snegir.haptic", qos: .userInteractive)
    private static let last = OSAllocatedUnfairLock(initialState: 0.0)
    /// Tests listen here instead of shaking the trackpad.
    static var intercept: ((Kind) -> Void)?

    static func tick(_ k: Kind) {
        guard Store.shared.s.haptics else { return }
        if let intercept { intercept(k); return }
        // A quick finger would otherwise turn the knocks into a buzz.
        let now = ProcessInfo.processInfo.systemUptime
        guard last.withLock({ l -> Bool in guard k == .end || now - l > 0.03 else { return false }; l = now; return true }) else { return }
        queue.async {
            if !SNTick(k.rawValue) {
                DispatchQueue.main.async { NSHapticFeedbackManager.defaultPerformer.perform(k == .end ? .levelChange : .alignment, performanceTime: .now) }
            }
        }
    }

    /// Every five percent, and more firmly at both ends.
    static func mark(from old: Float, to new: Float) -> Kind? {
        guard old != new else { return nil }
        if new <= 0 || new >= 1 { return .end }
        return Int((old * 20).rounded(.down)) != Int((new * 20).rounded(.down)) ? .step : nil
    }
}
