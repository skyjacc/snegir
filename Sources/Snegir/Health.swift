// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import SwiftUI
import os

/// How the program and the Mac are doing. Measures only while its page is open, so it costs nothing otherwise.
final class Health: NSObject, ObservableObject {
    static let shared = Health()
    struct Now { var fps = 0.0, missed = 0, cpu = 0.0, memory = 0.0, delay: Double?, load = 0.0 }

    @Published private(set) var now = Now()
    @Published private(set) var frames: [Double] = []
    @Published private(set) var work: [Double] = []
    private(set) var worstDelay = 0.0, worstCPU = 0.0, missed = 0, seconds = 0

    private var timer: Timer?
    private var link: CADisplayLink?
    private var ticks = 0, skipped = 0, lastTick = 0.0
    private var lastTime = 0.0, lastCPU = 0.0

    var running: Bool { timer != nil }
    let cores = ProcessInfo.processInfo.activeProcessorCount

    func start() {
        guard timer == nil else { return }
        now = Now(); frames = []; work = []; worstDelay = 0; worstCPU = 0; missed = 0; seconds = 0
        ticks = 0; skipped = 0; lastTick = 0
        lastTime = ProcessInfo.processInfo.systemUptime; lastCPU = Self.cpuSeconds()
        Self.listen(true)
        link = NSScreen.main?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.measure() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate(); timer = nil
        link?.invalidate(); link = nil
        Self.listen(false)
    }

    @objc private func tick(_ l: CADisplayLink) {
        ticks += 1
        if lastTick > 0 { skipped += Self.skipped(l.timestamp - lastTick, frame: l.duration) }
        lastTick = l.timestamp
    }

    /// Frames that should have come between two that did.
    static func skipped(_ gap: Double, frame: Double) -> Int { frame > 0 ? max(0, Int((gap / frame).rounded()) - 1) : 0 }

    private func measure() {
        let t = ProcessInfo.processInfo.systemUptime, c = Self.cpuSeconds(), passed = max(0.01, t - lastTime)
        var n = Now()
        n.fps = Double(ticks) / passed
        n.missed = skipped
        n.cpu = max(0, (c - lastCPU) / passed * 100)
        n.memory = Self.memory()
        let d = Self.delay()
        n.delay = d?.average ?? (Access.shared.listening ? now.delay : nil)
        var l = [0.0, 0, 0]
        if getloadavg(&l, 3) > 0 { n.load = l[0] }
        ticks = 0; skipped = 0; lastTime = t; lastCPU = c
        record(n, delay: d?.worst)
    }

    /// Peaks and the current values cover the same interval, including the
    /// first second in which the window was built.
    func record(_ n: Now, delay: Double?) {
        seconds += 1
        missed += n.missed
        worstCPU = max(worstCPU, n.cpu)
        worstDelay = max(worstDelay, delay ?? 0)
        frames = (frames + [n.fps]).suffix(60)
        work = (work + [n.cpu]).suffix(60)
        now = n
    }

    var report: String {
        let i = ProcessInfo.processInfo
        let yes = Access.shared.control.description
        let version = ReleaseVersion.current?.description ?? tr("локальная сборка")
        let input = Access.shared.input(Store.shared.s, paused: Store.shared.s.historyPause != nil,
                                        shortcut: Hotkeys.shared.historyRegistered)
        let glass = Store.shared.s.glass ? tr("включено") : tr("выключено")
        return [
            tr("Снегирь \(version), диагностика за \(seconds) с"),
            tr("macOS \(i.operatingSystemVersionString), ядер: \(cores)"),
            tr("Кадры: \(Int(now.fps.rounded())) в секунду, пропущено \(missed)"),
            tr("Процессор: \(Self.number(now.cpu)) %, больше всего \(Self.number(worstCPU)) %"),
            tr("Память: \(Int(now.memory)) МБ"),
            now.delay.map { tr("Задержка ввода: \(Self.number($0)) мс, худшая \(Self.number(worstDelay)) мс") } ?? tr("Задержка ввода: событий не было"),
            tr("Средняя нагрузка Mac за минуту: \(Self.number(now.load)) на \(cores) ядер"),
            tr("Нагрев: \(heat)"),
            tr("\(Access.controlTitle): \(yes), стекло: \(glass)"),
            Access.shared.diagnostics,
            input.diagnostics,
        ].joined(separator: "\n") + (Journal.running ? Self.journal(Journal.now) : "")
    }

    /// The journal's part is for whoever reads the code, so it is English like the file itself.
    static func journal(_ j: Journal.Sums) -> String {
        let f = j.freezes.suffix(12).map { "\($0.date.formatted(date: .omitted, time: .standard)) freeze \(Journal.ms($0.seconds)): \($0.place)" }
        return "\n\n" + (["journal since \(j.since.formatted(date: .omitted, time: .standard)) (\(Int(max(0, ProcessInfo.processInfo.systemUptime - j.started))) s), UI freezes: \(j.freezeCount)"] + f + Journal.table(j)).joined(separator: "\n")
    }

    var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: tr("нормальный")
        case .fair: tr("тёплый")
        case .serious: tr("горячий, Mac замедляется")
        case .critical: tr("перегрев")
        @unknown default: tr("неизвестно")
        }
    }

    static func number(_ v: Double) -> String { String(format: v < 10 ? "%.1f" : "%.0f", v).replacingOccurrences(of: ".", with: Language.current == "ru" ? "," : Language.locale.decimalSeparator ?? ".") }

    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Megabytes, the same figure Activity Monitor shows.
    static func memory() -> Double {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &i) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) }
        }
        return ok == KERN_SUCCESS ? Double(i.phys_footprint) / 1_048_576 : 0
    }

    // MARK: Delay of keys and mouse events

    struct Ages { var on = false, count = 0, sum = 0.0, worst = 0.0 }
    /// Whoever wants to know; each empties only its own figures.
    enum Reader: Int, CaseIterable { case page, journal }
    private static let ages = OSAllocatedUnfairLock(initialState: Reader.allCases.map { _ in Ages() })

    /// Called on the input thread for every event we get. The event carries the time it was made.
    /// (The latency macOS reports for an event tap is no good: it also grows while nothing happens at all.)
    static func saw(_ e: CGEvent) {
        guard e.timestamp > 0 else { return }
        let age = Double(Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) - Int64(e.timestamp)) / 1e6
        ages.withLock { a in
            guard age >= 0 else { return }
            for i in a.indices where a[i].on { a[i].count += 1; a[i].sum += age; a[i].worst = max(a[i].worst, age) }
        }
    }

    static func listen(_ on: Bool, for r: Reader = .page) { ages.withLock { $0[r.rawValue] = Ages(on: on) } }

    /// In milliseconds; nil when there was nothing to measure.
    static func delay(for r: Reader = .page) -> (average: Double, worst: Double)? {
        let a = ages.withLock { a in defer { a[r.rawValue] = Ages(on: a[r.rawValue].on) }; return a[r.rawValue] }
        return a.count > 0 ? (a.sum / Double(a.count), a.worst) : nil
    }
}

/// The last minute, one point a second.
struct Spark: View {
    @ThemePalette private var palette
    var values: [Double]
    var top: Double
    var body: some View {
        GeometryReader { g in
            let points = values.enumerated().map { i, v in
                CGPoint(x: g.size.width * CGFloat(60 - values.count + i) / 59, y: g.size.height * (1 - min(1, max(0, v / top))))
            }
            if points.count > 1 {
                Path { $0.addLines(points) }.stroke(palette[.navigation].mark, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: 150, height: 26)
        .accessibilityHidden(true)
    }
}
