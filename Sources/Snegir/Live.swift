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
}

/// Reads the current track. Since macOS 15.4 only Apple's own processes may ask MediaRemote,
/// so a small script runs inside `osascript` and prints a line whenever something changes.
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    @Published var track: Track? { didSet { if track?.title != oldValue?.title || track?.artist != oldValue?.artist || track?.app != oldValue?.app { lookForArt() } } }
    @Published var art: NSImage?
    private var process: Process?
    private var buffer = Data()
    private var wanted = false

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

    func start() {
        wanted = true
        guard process == nil else { return }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", Self.script]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { NowPlaying.shared.feed(d) }
        }
        p.terminationHandler = { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                let me = NowPlaying.shared
                me.process = nil
                if me.wanted { me.start() }
            }
        }
        do { try p.run(); process = p } catch { process = nil }
    }

    func stop() {
        wanted = false
        process?.terminate()
        track = nil
    }

    private func feed(_ d: Data) {
        buffer.append(d)
        while let i = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<i]
            buffer = Data(buffer[(i + 1)...])
            if let t = try? JSONDecoder().decode(Track.self, from: Data(line)) { track = t.title == nil ? nil : t }
        }
    }

    func elapsed(at now: Date) -> Double {
        guard let t = track, let e = t.elapsed else { return 0 }
        let passed = t.playing ? max(0, now.timeIntervalSince1970 - (t.stamp ?? now.timeIntervalSince1970)) : 0
        return min(t.duration ?? .infinity, e + passed)
    }

    // MARK: Cover

    /// Programs often announce a track before its cover, so this looks a few times.
    private func lookForArt() {
        art = nil
        guard wanted, let t = track, t.title != nil else { return }
        for delay in [0.2, 1.5, 4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.track?.title == t.title, self.track?.artist == t.artist, self.track?.app == t.app else { return }
                DispatchQueue.global(qos: .utility).async {
                    guard let found = Self.cover(), found.title == t.title else { return }
                    let image = Self.small(found.data)
                    DispatchQueue.main.async { if self.track?.title == t.title, self.track?.artist == t.artist, let image { self.art = image } }
                }
            }
        }
    }

    private static let helper: String? = {
        let own = (Bundle.main.privateFrameworksPath ?? "") + "/Artwork.dylib"
        return FileManager.default.fileExists(atPath: own) ? own : ProcessInfo.processInfo.environment["SNEGIR_ARTWORK"]
    }()

    /// Asks macOS itself. Nothing is looked up on the internet.
    static func cover() -> (title: String, data: Data)? {
        guard let helper else { return nil }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-MDynaLoader", "-e", "my $l=DynaLoader::dl_load_file($ARGV[0],0) or exit 1; my $s=DynaLoader::dl_find_symbol($l,'snegir_artwork') or exit 1; DynaLoader::dl_install_xsub('main::go',$s); go();", helper]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let i = d.firstIndex(of: 10), let title = String(data: d[..<i], encoding: .utf8) else { return nil }
        return (title, Data(d[(i + 1)...]))
    }

    /// Covers can be huge; the notch shows 104 points.
    static func small(_ d: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: c, size: CGSize(width: c.width / 2, height: c.height / 2))
    }

    var icon: NSImage? {
        guard let id = track?.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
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
        read()
        source = IOPSNotificationCreateRunLoopSource({ _ in
            let b = Battery.shared, was = b.charging
            b.read()
            if b.charging, !was, let p = b.percent { NotchState.shared.flash(icon: "bolt.fill", text: "\(p) %") }
        }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    private func read() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for item in list {
            guard let d = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            percent = d[kIOPSCurrentCapacityKey] as? Int
            charging = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        }
    }

    var icon: String {
        guard let p = percent else { return "powerplug.fill" }
        if charging { return "battery.100percent.bolt" }
        return p > 87 ? "battery.100percent" : p > 62 ? "battery.75percent" : p > 37 ? "battery.50percent" : p > 12 ? "battery.25percent" : "battery.0percent"
    }
}
