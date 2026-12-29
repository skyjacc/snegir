// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import CSystem
import os

/// Writes down all day how Snegir and the Mac are doing, for whoever works on it. Off until it is turned on in Diagnostics.
/// Only times, figures and names of functions: no message, no copied text, no key and no program's name gets in here.
/// The file stays on this Mac, in the folder `journal` beside the settings.
final class Journal {
    static let shared = Journal()

    static let pictureText = "clip.words"
    struct Count {
        var times = 0, failed = 0, total = 0.0, worst = 0.0, last = 0.0
        var average: Double { total / Double(max(1, times)) }
    }
    struct Freeze { var date: Date, seconds: Double, ours: Bool, place: String }
    struct Sums {
        let started = ProcessInfo.processInfo.systemUptime
        var since = Date(), counts: [String: Count] = [:]
        private(set) var freezes: [Freeze] = []
        private(set) var freezeCount = 0, ownFreezeCount = 0

        mutating func record(_ freeze: Freeze) {
            freezeCount += 1
            if freeze.ours { ownFreezeCount += 1 }
            freezes.append(freeze)
            if freezes.count > 100 { freezes.removeFirst() }
        }
    }

    /// The main thread is asked this often, and it is a freeze when no answer comes for this long.
    static let pause = 0.25, patience = 0.2
    static let days = 7, limit = 5_000_000

    private static let on = OSAllocatedUnfairLock(initialState: false)
    private static let latest = OSAllocatedUnfairLock(initialState: (what: "", time: 0.0))
    private static let sums = OSAllocatedUnfairLock(initialState: Sums())
    static var running: Bool { on.withLock { $0 } }
    static var now: Sums { sums.withLock { $0 } }

    private let queue = DispatchQueue(label: "app.snegir.journal", qos: .utility)
    private var watcher: Thread?
    // The file belongs to the queue.
    private var file: FileHandle?
    private var day = "", size = 0
    static let folder = Store.folder.appendingPathComponent("journal")

    // MARK: On and off

    func check(_ wanted: Bool) { if wanted != Self.running { wanted ? start() : stop() } }

    /// Call it on the main thread: that is the one to be watched.
    private func start() {
        Self.sums.withLock { $0 = Sums() }
        Self.latest.withLock { $0 = ("", 0) }
        Self.on.withLock { $0 = true }
        let unfinished = queue.sync { () -> Bool in open(Date()); return Self.last(of: day).map { !$0.contains(" stop ") } ?? false }
        let i = ProcessInfo.processInfo, v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        if unfinished { Self.note("crash?", "the last run did not end by itself: see the lines above") }
        Self.note("start", "Snegir \(v), macOS \(i.operatingSystemVersionString), \(i.activeProcessorCount) cores, accessibility \(Access.shared.control.scope.rawValue)")
        Health.listen(true, for: .journal)
        let me = pthread_self(), top = UInt(bitPattern: pthread_get_stackaddr_np(me)), low = top - UInt(pthread_get_stacksize_np(me)), main = pthread_mach_thread_np(me)
        let t = Thread { [weak self] in self?.watch(main, low, top) }
        t.name = "Snegir journal"
        t.qualityOfService = .userInitiated // on a busy Mac it must still get its turn
        watcher = t
        t.start()
    }

    func stop() {
        guard Self.running else { return }
        watcher?.cancel()
        Self.note("stop", "")
        Self.on.withLock { $0 = false }
        Health.listen(false, for: .journal)
        watcher = nil
        queue.sync { try? file?.close(); file = nil; day = "" }
    }

    // MARK: Writing

    static func note(_ what: String, _ more: @autoclosure () -> String = "") {
        guard running else { return }
        let line = more(), date = Date()
        shared.queue.async { shared.write(what, line, date) }
    }

    /// Counts how long something took. Slow ones and failures also get a line of their own.
    static func took(_ what: String, _ seconds: Double, ok: Bool = true, slow: Double = 0.1, started: Double? = nil) {
        guard running else { return }
        // OCR and other asynchronous operations can outlive a stop and restart.
        guard sums.withLock({ s -> Bool in
            if let started, started < s.started { return false }
            var c = s.counts[what] ?? Count()
            c.times += 1; c.total += seconds; c.worst = max(c.worst, seconds)
            if !ok { c.failed += 1 }
            c.last = seconds
            s.counts[what] = c
            return true
        }) else { return }
        if !ok || seconds >= slow { note(ok ? "slow" : "failed", "\(what) \(ms(seconds))\(Thread.isMainThread ? " on the main thread" : "")") }
    }

    /// What is happening now, for a freeze that comes right after it: windows are drawn when the function that opened them is long over.
    static func step(_ what: String) {
        guard running else { return }
        latest.withLock { $0 = (what, ProcessInfo.processInfo.systemUptime) }
        note("step", what)
    }

    private static func after() -> String {
        let l = latest.withLock { $0 }, ago = ProcessInfo.processInfo.systemUptime - l.time
        return l.what.isEmpty || ago > 5 ? "" : ", \(ms(ago)) after: \(l.what)"
    }

    static func time<T>(_ what: String, slow: Double = 0.1, _ f: () -> T) -> T {
        guard running else { return f() }
        let t = ProcessInfo.processInfo.systemUptime
        defer { took(what, ProcessInfo.processInfo.systemUptime - t, slow: slow, started: t) }
        return f()
    }

    /// For what ends somewhere else: call the answer when it is done.
    static func began(_ what: String, slow: Double = 1) -> (Bool) -> Void {
        guard running else { return { _ in } }
        let t = ProcessInfo.processInfo.systemUptime
        return { ok in took(what, ProcessInfo.processInfo.systemUptime - t, ok: ok, slow: slow, started: t) }
    }

    static func ms(_ s: Double) -> String { s < 1 ? String(format: "%.0f ms", s * 1000) : String(format: "%.2f s", s) }

    private static let clock = format("HH:mm:ss.SSS"), date = format("yyyy-MM-dd")
    private static func format(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f
        return d
    }

    private static func url(_ day: String) -> URL { folder.appendingPathComponent(day + ".txt") }
    static var today: URL { url(date.string(from: Date())) }

    private func open(_ now: Date) {
        let new = Self.date.string(from: now), f = FileManager.default, u = Self.url(new)
        try? file?.close()
        try? f.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !f.fileExists(atPath: u.path) { f.createFile(atPath: u.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        file = try? FileHandle(forWritingTo: u)
        size = Int((try? file?.seekToEnd()) ?? 0)
        day = new
        let old = ((try? f.contentsOfDirectory(atPath: Self.folder.path)) ?? []).filter { $0.hasSuffix(".txt") }.sorted().dropLast(Self.days)
        for o in old { try? f.removeItem(at: Self.folder.appendingPathComponent(o)) }
    }

    private static func last(of day: String) -> String? {
        (try? String(contentsOf: url(day), encoding: .utf8))?.split(separator: "\n").last.map(String.init)
    }

    private func write(_ what: String, _ more: String, _ now: Date) {
        guard file != nil else { return }
        if Self.date.string(from: now) != day { open(now) }
        guard size < Self.limit else { return }
        let d = Data("\(Self.clock.string(from: now))  \(what.padding(toLength: max(8, what.count), withPad: " ", startingAt: 0)) \(more)\n".utf8)
        size += d.count
        try? file?.write(contentsOf: d)
    }

    // MARK: Watching the main thread

    private func watch(_ main: mach_port_t, _ low: UInt, _ top: UInt) {
        func up() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 } // does not count sleep
        var worst = 0.0, last = up(), cpu = Health.cpuSeconds(), turns = 0
        while Self.running, !Thread.current.isCancelled {
            let asked = up(), worked = Self.work(main), answer = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { answer.signal() }
            var found: [[UInt]] = []
            var context = ""
            var wait = Self.patience
            while answer.wait(timeout: .now() + wait) == .timedOut {
                guard !Thread.current.isCancelled else { return }
                // If the main queue was already behind when sampling began,
                // the first useful step may arrive during the same stall.
                if context.isEmpty { context = Self.after() }
                if found.count < 40 { found.append(Self.stack(main, low, top)) }
                if found.count == 40 { Self.note("freeze", "still going on after \(Self.ms(up() - asked)): \(Self.place(found).text)"); found.append([]) }
                wait = 0.1
                guard Self.running else { return }
            }
            guard !Thread.current.isCancelled else { return }
            let took = up() - asked
            worst = max(worst, took)
            if !found.isEmpty {
                // Symbolication can take seconds. Record CPU use and the triggering step
                // before that work can change the result.
                let busy = Self.work(main) - worked, p = Self.place(found)
                // Hard at work or with our own function on the stack it is our doing. Otherwise something kept us waiting.
                let ours = p.ours || busy > took * 0.4, text = "\(p.text), worked \(Self.ms(busy)) of it\(context)"
                // Resolving a stack can outlive this session. Do not add it to a new one.
                let freeze = Freeze(date: Date(), seconds: took, ours: ours, place: text)
                guard Self.sums.withLock({ sums -> Bool in
                    guard !Thread.current.isCancelled else { return false }
                    sums.record(freeze)
                    return true
                }) else { return }
                Self.note("freeze", "\(Self.ms(took)), \(ours ? "ours" : "the Mac gave no time"): \(text)")
            }
            turns += 1
            if turns % 40 == 0 {
                let t = up(), c = Health.cpuSeconds()
                Self.note("load", Self.load(cpu: (c - cpu) / max(0.01, t - last) * 100, main: worst))
                if turns % 1200 == 0 { Self.table(Self.now).forEach { Self.note("sum", $0) } }
                worst = 0; last = t; cpu = c
            }
            Thread.sleep(forTimeInterval: Self.pause)
        }
    }

    private static func load(cpu: Double, main: Double) -> String {
        var l = [0.0, 0, 0], swap = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        getloadavg(&l, 3)
        sysctlbyname("vm.swapusage", &swap, &n, nil, 0)
        let d = Health.delay(for: .journal), heat = ["cool", "warm", "hot", "critical"]
        return String(format: "cpu %.1f %%, memory %.0f MB, main thread %@, input %@; Mac: %.1f tasks on %d cores, swap %.1f of %.1f GB, ", cpu, Health.memory(), ms(main),
                      d.map { String(format: "%.0f ms (worst %.0f)", $0.average, $0.worst) } ?? "none", l[0], ProcessInfo.processInfo.activeProcessorCount,
                      Double(swap.xsu_used) / 1_073_741_824, Double(swap.xsu_total) / 1_073_741_824) + heat[min(3, ProcessInfo.processInfo.thermalState.rawValue)]
    }

    /// One line for everything that was counted, the slowest first.
    static func table(_ session: Sums) -> [String] {
        session.counts.sorted { $0.value.worst > $1.value.worst }.map { k, c in
            var line = "\(k): \(c.times) \(c.times == 1 ? "time" : "times"), average \(ms(c.average)), worst \(ms(c.worst))"
            if c.times > 1 { line += ", last \(ms(c.last))" }
            if c.failed > 0 { line += ", failed \(c.failed)" }
            if k == pictureText { line += " (background OCR)" }
            return line
        }
    }

    // MARK: Where it stands

    private static func stack(_ thread: mach_port_t, _ low: UInt, _ top: UInt) -> [UInt] {
        var a = [UInt](repeating: 0, count: 200)
        let n = a.withUnsafeMutableBufferPointer { Int(SNStack(thread, low, top, $0.baseAddress!, 200)) }
        return Array(a.prefix(n))
    }

    /// Processor time of that thread so far.
    private static func work(_ thread: mach_port_t) -> Double {
        var i = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &i) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
        return ok == KERN_SUCCESS ? Double(i.user_time.seconds + i.system_time.seconds) + Double(i.user_time.microseconds + i.system_time.microseconds) / 1e6 : 0
    }

    /// The place most of the looks show. With a function of ours: what it called, then ours. Without one the parts of macOS,
    /// because names inside them are mostly guesses.
    static func place(_ all: [[UInt]]) -> (text: String, ours: Bool) {
        var seen: [String: (n: Int, ours: Bool)] = [:]
        for s in all where !s.isEmpty {
            let named = s.compactMap(name)
            let own = named.filter { $0.own && !["Main.main", "Snegir_main", "main"].contains($0.text) }.map(\.text)
            let outer = named.prefix { !$0.own }.map(\.text).filter { !$0.hasPrefix("mach_msg") }
            let steps = own.enumerated().filter { $0.offset == 0 || own[$0.offset - 1] != $0.element }.map(\.element)
            var parts: [String] = []
            for p in s.compactMap(image) where parts.last != p && !(parts.isEmpty && p.hasPrefix("libsystem")) && !parts.contains(p) { parts.append(p) }
            let shown: [String] = own.isEmpty && !outer.isEmpty ? Array(parts.prefix(5)) : Array(outer.prefix(3)) + Array(steps.prefix(6))
            seen[shown.joined(separator: " < "), default: (0, !own.isEmpty)].n += 1
        }
        guard let most = seen.max(by: { $0.value.n < $1.value.n }) else { return ("unknown", false) }
        return ("\(most.key.isEmpty ? "waiting for events" : most.key) [\(most.value.n) of \(all.filter { !$0.isEmpty }.count) looks]", most.value.ours)
    }

    private static let own = Bundle.main.executablePath.map { ($0 as NSString).lastPathComponent } ?? "Snegir"

    private static func image(_ address: UInt) -> String? {
        var i = Dl_info()
        guard address > 1, dladdr(UnsafeRawPointer(bitPattern: address - 1), &i) != 0, let f = i.dli_fname else { return nil }
        return (String(cString: f) as NSString).lastPathComponent
    }

    private static func name(_ address: UInt) -> (text: String, own: Bool)? {
        var i = Dl_info()
        // One back: a return address may already belong to the next function.
        guard address > 1, dladdr(UnsafeRawPointer(bitPattern: address - 1), &i) != 0, let s = i.dli_sname else { return nil }
        let image = i.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? ""
        return (short(demangle(s)), image == own)
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let demangler = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle").map { unsafeBitCast($0, to: Demangle.self) }
    private static func demangle(_ s: UnsafePointer<CChar>) -> String {
        guard let d = demangler?(s, strlen(s), nil, nil, 0) else { return String(cString: s) }
        defer { free(d) }
        return String(cString: d)
    }

    /// "closure #1 () -> () in Snegir.ClipStore.poll(wait: Swift.Bool) -> ()" is "ClipStore.poll" here.
    static func short(_ s: String) -> String {
        // Private ones look like "Snegir.ClipStore.(read in _A31172E4)(app: Swift.String)".
        let s = s.replacingOccurrences(of: #"\(([^()]+) in _[0-9A-F]+\)"#, with: "$1", options: .regularExpression)
        // The compiler makes copies of a function for special cases: "function signature specialization <…> of Snegir.X.y()".
        let whole = s.contains("specialization <") ? s.components(separatedBy: "> of ").last ?? s : s
        var t = whole.components(separatedBy: " in ").last ?? whole
        for w in ["static ", "specialized ", "merged ", "partial apply forwarder for ", "Snegir."] { t = t.replacingOccurrences(of: w, with: "") }
        if t.hasPrefix("-[") || t.hasPrefix("+[") { return t }
        if let i = t.firstIndex(where: { $0 == "(" || $0 == "<" }), i > t.startIndex { t = String(t[..<i]) }
        return String(t.trimmingCharacters(in: .whitespaces).prefix(80))
    }
}
