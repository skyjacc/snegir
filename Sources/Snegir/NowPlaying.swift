// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit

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
        return max(0, min(duration ?? .infinity, (elapsed ?? 0) + passed))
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
    @Published private(set) var able = false
    var waiting: Bool { !asked.isEmpty }
    private var asked: [Int: (order: Order, done: (Bool) -> Void)] = [:]
    private var buffer = Data()
    private var session = 0
    private var retry: DispatchWorkItem?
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
        let latest = Dictionary(new.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        var seen = Set<Int>()
        let keys = old.map(\.key)
        let fresh = new.map(\.key).filter { !keys.contains($0) }
        return (fresh + keys).compactMap { seen.insert($0).inserted ? latest[$0] : nil }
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
        guard process == nil, retry == nil else { return }
        session &+= 1
        let current = session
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
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wanted, self.session == current else { return }
                Journal.time("players.read") { self.feed(d) }
            }
        }
        p.terminationHandler = { [weak self] _ in
            let early = Date().timeIntervalSince(began) < 5
            Journal.note("players", "the helper has ended\(early ? " at once" : "")")
            DispatchQueue.main.async { [weak self] in
                guard let self, self.session == current else { return }
                self.disconnect()
                if self.wanted { self.scheduleRestart(early: early) }
            }
        }
        do { try p.run(); process = p; input = orders.fileHandleForWriting } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            scheduleRestart(early: true)
        }
    }

    private func scheduleRestart(early: Bool) {
        if early, Self.helper != nil { simple.toggle() }
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.wanted else { return }
            self.retry = nil
            self.start()
        }
        self.retry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + (early ? 1 : 10), execute: retry)
    }

    private func disconnect() {
        session &+= 1
        process = nil; input = nil
        if able { able = false }
        for order in asked.values { order.done(false) }
        asked.removeAll()
        buffer.removeAll()
        covers.removeAll()
        set([])
    }

    func stop() {
        wanted = false
        retry?.cancel(); retry = nil
        // The helper leaves by itself then, after finishing what it does. The script looks for its parent only.
        if able { try? input?.close() } else if process?.isRunning == true { process?.terminate() }
        disconnect()
    }

    private struct Cover: Decodable { var id: Int; var title: String; var art: Data }
    private struct Answer: Decodable { var id: Int; var sent: Bool }
    /// A malformed control response must never be interpreted as a new track.
    private enum Message: Decodable {
        case cover(Cover), reply(Answer), able(Bool), track(Track)
        private enum CodingKeys: String, CodingKey { case art, sent, able }

        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: CodingKeys.self)
            if keys.contains(.art) {
                self = .cover(try Cover(from: decoder))
            } else if keys.contains(.sent) {
                self = .reply(try Answer(from: decoder))
            } else if keys.contains(.able) {
                self = .able(try keys.decode(Bool.self, forKey: .able))
            } else {
                self = .track(try Track(from: decoder))
            }
        }
    }

    func feed(_ d: Data) {
        // Decode complete records in place. Keep only the unfinished tail
        // between reads, including a UTF-8 scalar split across two chunks.
        let read = JSONDecoder()
        var start = d.startIndex
        while let i = d[start...].firstIndex(of: 10) {
            let line: Data
            if buffer.isEmpty {
                line = d[start..<i]
            } else {
                buffer.append(d[start..<i])
                line = buffer
                buffer = Data()
            }
            start = d.index(after: i)
            do {
                // The common case is a list. Ignore JSON whitespace before "[".
                if line.first(where: { $0 != 32 && $0 != 9 && $0 != 13 }) == 0x5b {
                    set(try read.decode([Track].self, from: line))
                } else {
                    switch try read.decode(Message.self, from: line) {
                    case .cover(let c):
                        if let image = Self.small(c.art) { covers[c.id] = (c.title, image) }
                    case .reply(let a): answered(a.id, a.sent)
                    case .able(let value):
                        if able != value { able = value }
                    case .track(let t): set([t])
                    }
                }
                heard += 1
            } catch {
                lost += 1
            }
        }
        if start < d.endIndex { buffer.append(d[start...]) }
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
