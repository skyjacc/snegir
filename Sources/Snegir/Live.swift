// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import IOKit.ps

struct Track: Decodable, Equatable {
    var app: String?
    var title: String?
    var artist: String?
    var duration: Double?
    var elapsed: Double?
    var stamp: Double?     // seconds since 1970 when `elapsed` was true
    var playing: Bool
    var id: Int?           // the process that plays it
    /// The one macOS sends media keys to.
    var main: Bool?
    var next: Bool?
    var previous: Bool?

    var key: Int { id ?? 0 }
    func elapsed(at now: Date) -> Double {
        let passed = playing ? max(0, now.timeIntervalSince1970 - (stamp ?? now.timeIntervalSince1970)) : 0
        return min(duration ?? .infinity, (elapsed ?? 0) + passed)
    }

    /// Programs that can be asked by name, should the helper be unable to.
    static let scriptable: Set = ["com.spotify.client", "com.apple.Music", "com.apple.TV"]
}

enum Order: String {
    case toggle = "playpause", next = "next track", previous = "previous track"
    var word: String { switch self { case .toggle: "toggle"; case .next: "next"; case .previous: "previous" } }
    var key: Sys { switch self { case .toggle: .playPause; case .next: .next; case .previous: .previous } }
}

/// Reads what every program plays. Since macOS 15.4 only Apple's own processes may ask MediaRemote,
/// so `helper/Players.m` runs inside `perl` and prints a line whenever something changes.
/// Should that ever stop working, a small script inside `osascript` still tells about the active player.
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    @Published private(set) var players: [Track] = []
    @Published private var covers: [Int: (title: String?, image: NSImage)] = [:]
    private var icons: [String: NSImage] = [:]
    private var process: Process?
    private var input: FileHandle?
    /// Whether the helper can order a player that is not the active one.
    private(set) var able = false
    var waiting: Bool { !asked.isEmpty }
    private var asked: [Int: (order: Order, done: (Bool) -> Void)] = [:]
    private var buffer = Data()
    private var wanted = false
    private var simple = NowPlaying.helper == nil
    /// Lines from the helper that were understood, and those that were not.
    private(set) var heard = 0, lost = 0

    /// The one shown beside the closed notch.
    var track: Track? {
        get { players.first { $0.playing && $0.main != false } ?? players.first(where: \.playing) ?? players.first { $0.main != false } ?? players.first }
        set { set(newValue.map { [$0] } ?? []) }
    }
    var art: NSImage? {
        get { track.flatMap(art) }
        set { if let t = track { covers[t.key] = newValue.map { (t.title, $0) } } }
    }
    func art(_ t: Track) -> NSImage? { covers[t.key].flatMap { $0.title == t.title ? $0.image : nil } }

    func set(_ new: [Track]) {
        let all = Self.merge(players, new.filter { $0.title?.isEmpty == false })
        guard all != players else { return }
        players = all
        if covers.keys.contains(where: { k in !all.contains { $0.key == k } }) { covers = covers.filter { k, _ in all.contains { $0.key == k } } }
    }
    /// Rows keep their places, so that a button does not move away from under the mouse. New ones come first.
    static func merge(_ old: [Track], _ new: [Track]) -> [Track] {
        new.filter { n in !old.contains { $0.key == n.key } } + old.compactMap { o in new.first { $0.key == o.key } }
    }

    private static let script = """
    function run(){
      ObjC.import('Foundation'); ObjC.import('unistd');
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
      const R=$.NSClassFromString('MRNowPlayingRequest'), out=$.NSFileHandle.fileHandleWithStandardOutput;
      const parent=$.getppid(); let old='';
      while($.getppid()===parent){
        let o={playing:false};
        try{
          const d=R.localNowPlayingItem.nowPlayingInfo, k=n=>ObjC.unwrap(d.valueForKey('kMRMediaRemoteNowPlayingInfo'+n));
          o.title=k('Title')||null; o.artist=k('Artist')||null; o.duration=k('Duration')||null; o.elapsed=k('ElapsedTime')||0;
          const t=k('Timestamp'); o.stamp=t?t.getTime()/1000:null;
          o.playing=!!R.localIsPlaying;
          o.app=ObjC.unwrap(R.localNowPlayingPlayerPath.client.bundleIdentifier)||null;
        }catch(e){}
        const s=JSON.stringify(o);
        if(s!==old){old=s;out.writeData($(s+'\\n').dataUsingEncoding(4));}
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(o.playing?1:2));
      }
    }
    """

    private static let loader = "my $l=DynaLoader::dl_load_file($ARGV[0],0) or exit 1; my $s=DynaLoader::dl_find_symbol($l,'snegir_players') or exit 1; DynaLoader::dl_install_xsub('main::go',$s); go();"

    func start() {
        wanted = true
        guard process == nil else { return }
        let p = Process(), pipe = Pipe(), began = Date()
        if !simple, let helper = Self.helper {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = ["-MDynaLoader", "-e", Self.loader, helper]
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-l", "JavaScript", "-e", Self.script]
        }
        let orders = Pipe()
        _ = fcntl(orders.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        p.standardInput = orders // the helper ends when this closes, also when Snegir is killed
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { Journal.time("players.read") { NowPlaying.shared.feed(d) } }
        }
        p.terminationHandler = { _ in
            let early = Date().timeIntervalSince(began) < 5
            Journal.note("players", "the helper has ended\(early ? " at once" : "")")
            DispatchQueue.main.asyncAfter(deadline: .now() + (early ? 1 : 10)) {
                let me = NowPlaying.shared
                me.process = nil
                me.input = nil
                me.able = false
                me.asked = [:]
                me.buffer = Data()
                if early, me.wanted { me.simple.toggle() }
                if me.wanted { me.start() }
            }
        }
        do { try p.run(); process = p; input = orders.fileHandleForWriting } catch { process = nil }
    }

    func stop() {
        wanted = false
        // The helper leaves by itself then, after finishing what it does. The script looks for its parent only.
        if able { try? input?.close(); input = nil } else { process?.terminate() }
        set([])
    }

    private struct Cover: Decodable { var id: Int; var title: String; var art: Data }
    private struct Answer: Decodable { var id: Int; var sent: Bool }
    private struct Hello: Decodable { var able: Bool }

    func feed(_ d: Data) {
        buffer.append(d)
        while let i = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<i]), read = JSONDecoder()
            buffer = Data(buffer[(i + 1)...])
            heard += 1
            if let all = try? read.decode([Track].self, from: line) { set(all) }
            else if let c = try? read.decode(Cover.self, from: line) { if let i = Self.small(c.art) { covers[c.id] = (c.title, i) } }
            else if let a = try? read.decode(Answer.self, from: line) { answered(a.id, a.sent) }
            else if let h = try? read.decode(Hello.self, from: line) { able = h.able }
            else if let t = try? read.decode(Track.self, from: line) { set([t]) }
            else { heard -= 1; lost += 1 }
        }
    }

    // MARK: Orders

    func obeys(_ t: Track) -> Bool { t.main != false || able || Track.scriptable.contains(t.app ?? "") }

    /// macOS gives media keys to the active player only. For another one the helper changes the active player for a moment.
    func order(_ o: Order, _ t: Track) {
        if t.main != false { Run.act(.sys(o.key)); return }
        guard able, let input else { ask(o, t); return }
        guard asked[t.key] == nil else { return } // still busy with the last press
        asked[t.key] = (o, Journal.began("players.order"))
        do { try input.write(contentsOf: Data("\(t.key) \(o.word)\n".utf8)) } catch { answered(t.key, false) }
    }

    private func answered(_ id: Int, _ sent: Bool) {
        guard let a = asked.removeValue(forKey: id) else { return }
        a.done(sent)
        if !sent, let t = players.first(where: { $0.key == id }) { ask(a.order, t) }
    }

    /// The other way: by name if the program can be asked, or by opening it.
    private func ask(_ o: Order, _ t: Track) {
        guard let id = t.app, Track.scriptable.contains(id) else { show(t); return }
        let p = Process(), done = Journal.began("players.ask")
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application id \"\(id)\" to \(o.rawValue)"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { q in
            done(q.terminationStatus == 0)
            guard q.terminationStatus != 0 else { return }
            let refused = Grant(Permissions.automation(id, ask: false)) == .off
            DispatchQueue.main.async { if refused { Permissions.shared.open() } else { self.show(t) } }
        }
        try? p.run()
    }

    func show(_ t: Track) {
        guard let id = t.app, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NotchState.shared.close()
        NSWorkspace.shared.openApplication(at: u, configuration: .init())
    }

    // MARK: Cover

    static let helper: String? = {
        let own = (Bundle.main.privateFrameworksPath ?? "") + "/Players.dylib"
        return FileManager.default.fileExists(atPath: own) ? own : ProcessInfo.processInfo.environment["SNEGIR_PLAYERS"]
    }()

    /// Covers can be huge; the notch shows 104 points.
    static func small(_ d: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: c, size: CGSize(width: c.width / 2, height: c.height / 2))
    }

    var icon: NSImage? { track.flatMap(icon) }
    func icon(_ t: Track) -> NSImage? {
        guard let id = t.app else { return nil }
        if let i = icons[id] { return i }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        icons[id] = i
        return i
    }
}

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
        minutes = m
        total = Double(m) * 60
        run(total)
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
        let n = Int(s.rounded(.up))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
}

final class Battery: ObservableObject {
    static let shared = Battery()
    @Published var percent: Int?
    @Published var charging = false
    private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        update(tell: false)
        source = IOPSNotificationCreateRunLoopSource({ _ in Battery.shared.update(tell: true) }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    private let reader = DispatchQueue(label: "app.snegir.battery", qos: .utility)

    /// The system answers from another process, which can take seconds on a busy Mac.
    private func update(tell: Bool) {
        reader.async {
            guard let new = Self.read() else { return }
            DispatchQueue.main.async {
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
