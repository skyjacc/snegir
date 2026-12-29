// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import IOKit.ps

final class Countdown: ObservableObject {
    static let shared = Countdown()
    @Published private(set) var end: Date?
    @Published private(set) var paused: Double?
    @Published var minutes = 25
    private(set) var total = 0.0
    private var timer: Timer?

    var active: Bool { end != nil || paused != nil }

    func remaining(_ now: Date = Date()) -> Double { paused ?? max(0, end?.timeIntervalSince(now) ?? 0) }

    func start(_ m: Int) {
        minutes = min(180, max(1, m))
        total = Double(minutes) * 60
        run(total)
    }

    var extensionMinutes: Int { active ? min(5, max(0, 180 - minutes)) : 0 }

    func extend(by extra: Int) {
        guard active, extra > 0, minutes < 180 else { return }
        let added = min(180 - minutes, extra)
        let seconds = Double(added) * 60
        minutes += added
        total += seconds
        if let paused { self.paused = paused + seconds }
        else { run(remaining() + seconds) }
    }

    private func run(_ seconds: Double) {
        paused = nil
        end = Date().addingTimeInterval(seconds)
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            self?.cancel()
            NSSound(named: "Glass")?.play()
            NotchState.shared.flash(icon: "bell.fill", text: tr("Время вышло"), seconds: 6)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func togglePause() {
        if let p = paused { run(p) } else if end != nil {
            paused = remaining()
            end = nil
            timer?.invalidate()
        }
    }

    func cancel() { timer?.invalidate(); end = nil; paused = nil }

    static func text(_ s: Double) -> String {
        let n = s.isFinite ? Int(min(Double(Int32.max), max(0, s.rounded(.up)))) : 0
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
}

final class Battery: ObservableObject {
    static let shared = Battery()
    @Published var percent: Int?
    @Published var charging = false
    private var source: CFRunLoopSource?
    private var generation = 0

    func start() {
        guard source == nil else { return }
        generation &+= 1
        update(tell: false)
        source = IOPSNotificationCreateRunLoopSource({ _ in Battery.shared.update(tell: true) }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    func stop() {
        generation &+= 1
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
        percent = nil
        charging = false
    }

    private let reader = DispatchQueue(label: "app.snegir.battery", qos: .utility)

    /// The system answers from another process, which can take seconds on a busy Mac.
    private func update(tell: Bool) {
        let current = generation
        reader.async {
            guard let new = Self.read() else { return }
            DispatchQueue.main.async {
                guard current == self.generation else { return }
                let was = self.charging
                if self.percent != new.percent { self.percent = new.percent }
                if self.charging != new.charging { self.charging = new.charging }
                if tell, new.charging, !was, let p = new.percent { NotchState.shared.flash(icon: "bolt.fill", text: "\(p) %") }
            }
        }
    }

    private static func read() -> (percent: Int?, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for item in list {
            guard let d = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return (d[kIOPSCurrentCapacityKey] as? Int, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    var icon: String {
        guard let p = percent else { return "powerplug.fill" }
        if charging { return "battery.100percent.bolt" }
        return p > 87 ? "battery.100percent" : p > 62 ? "battery.75percent" : p > 37 ? "battery.50percent" : p > 12 ? "battery.25percent" : "battery.0percent"
    }
}
