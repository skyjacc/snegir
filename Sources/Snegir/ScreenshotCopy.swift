// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import CoreServices

/// macOS owns the screenshot, floating thumbnail and file. Listen briefly after
/// the full-screen shortcut or a one-shot request from the menu.
final class ScreenshotCopy: ObservableObject {
    static let shared = ScreenshotCopy()

    enum Outcome {
        case idle, armed, waiting, destination, unavailable, superseded, copied, failed, timedOut
        var note: String {
            switch self {
            case .idle: tr("После ⌘⇧3 Снегирь дождётся файла от macOS.")
            case .armed: tr("Сделай снимок ⌘⇧3. Жду один файл в течение 15 секунд.")
            case .waiting: tr("Жду, пока macOS сохранит файл. Миниатюру можно закрыть.")
            case .destination: tr("Выбери папку для сохранения в параметрах ⌘⇧5.")
            case .unavailable: tr("Папка снимков недоступна. Проверь её в параметрах ⌘⇧5 и доступ к файлам.")
            case .superseded: tr("Снимок пропущен, чтобы сохранить более свежую копию.")
            case .copied: tr("Последний снимок скопирован. Файл остался на месте.")
            case .failed: tr("Файл найден, но скопировать снимок не удалось.")
            case .timedOut: tr("Файл не появился вовремя. Проверь папку снимков и доступ к ней.")
            }
        }
    }
    @Published private(set) var outcome = Outcome.idle
    private static let types: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "bmp"]

    private var feed: Feed?
    private var directory: URL?
    private var requests: [Date] = []
    private var delivered = Set<URL>()
    // A burst of metadata and write events needs one read. If the file was
    // incomplete, try again only when another event arrived in the meantime.
    private var pending: [URL: Bool] = [:]
    private var newest = Date.distantPast
    private static let wait: TimeInterval = 15
    private var change = 0
    private var expiry: DispatchWorkItem?
    private var session = 0
    private let reader = DispatchQueue(label: "app.snegir.screenshot", qos: .userInitiated)

    static func matches(_ e: CGEvent) -> Bool {
        e.type == .keyDown && e.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_3 &&
            e.getIntegerValueField(.keyboardEventAutorepeat) == 0 &&
            e.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]) == [.maskCommand, .maskShift]
    }

    static var destination: URL? {
        if let test = TemporaryProfile.current { return test.appendingPathComponent("Fake Desktop", isDirectory: true) }
        let settings = UserDefaults(suiteName: "com.apple.screencapture")
        if let target = settings?.string(forKey: "target"), target != "file" { return nil }
        if let name = settings?.string(forKey: "location"), !name.isEmpty {
            let path = (name as NSString).expandingTildeInPath
            guard path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }

    private var enabled: Bool {
        let s = Store.shared.s
        return s.clipboard && s.copyScreenshots && !ClipStore.shared.paused
    }

    var armed: Bool { outcome == .armed }

    /// No event tap or permanent directory watch. The user explicitly requests
    /// one file, which must be created after this click and marked by macOS.
    func armNext(in directory: URL?) {
        guard enabled, requests.isEmpty else { return }
        guard let directory else { stop(.destination); return }
        begin(in: directory, manual: true)
    }

    func toggleNext() {
        if armed { stop() } else { armNext(in: Self.destination) }
    }

    func trigger(in directory: URL?, at date: Date) {
        guard enabled, !armed else { return }
        guard let directory else { stop(.destination); return }
        begin(in: directory, at: date)
    }

    func begin(in directory: URL, at date: Date = Date(), replay: Bool = true, manual: Bool = false) {
        guard enabled else { return }
        guard Date().timeIntervalSince(date) < 2 else {
            if requests.isEmpty { stop(.timedOut) }
            return
        }
        let count = ClipStore.shared.board.changeCount
        requests.removeAll { date.timeIntervalSince($0) >= Self.wait }
        // Several floating thumbnails can be pending at once. One stream handles
        // the whole burst, and each shortcut permits exactly one new file.
        let starting = requests.isEmpty || self.directory != directory || change != count
        if starting {
            stop()
            self.directory = directory
            change = count
        }
        requests.append(date)
        outcome = manual ? .armed : .waiting
        expiry?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.stop(ClipStore.shared.board.changeCount == self.change ? .timedOut : .superseded)
        }
        expiry = end
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait, execute: end)
        guard starting else { return }
        let current = session
        reader.async {
            guard let feed = Self.listen(in: directory, since: date, replay: replay) else {
                DispatchQueue.main.async { if current == self.session { self.stop(.unavailable) } }
                return
            }
            DispatchQueue.main.async {
                guard current == self.session, self.enabled, ClipStore.shared.board.changeCount == self.change else {
                    FSEventStreamRelease(feed.source)
                    if current == self.session { self.stop(self.enabled ? .superseded : .idle) }
                    return
                }
                self.feed = feed
                FSEventStreamSetDispatchQueue(feed.source, .main)
                if !FSEventStreamStart(feed.source) {
                    FSEventStreamInvalidate(feed.source)
                    FSEventStreamRelease(feed.source)
                    self.feed = nil
                    self.stop(.unavailable)
                } else {
                    self.catchUp(in: feed.folder, since: date)
                }
            }
        }
    }

    private struct Feed {
        let source: FSEventStreamRef
        let folder: URL
        let prefix: String
    }

    /// File names in a per-volume stream are relative to the physical mount point.
    /// Replay from the keystroke so a quick save survives time spent waiting for the UI.
    private static func listen(in directory: URL, since date: Date, replay: Bool) -> Feed? {
        guard let resolved = realpath(directory.path, nil) else { return nil }
        defer { free(resolved) }
        let path = String(cString: resolved)
        var info = stat()
        guard path != "/", stat(resolved, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { source, _, count, paths, events, _ in
            let listener = ScreenshotCopy.shared
            guard let feed = listener.feed, source == feed.source else { return }
            let names = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue()
            for i in 0..<min(count, names.count) where events[i] & UInt32(kFSEventStreamEventFlagItemIsFile) != 0 {
                guard let path = names[i] as? String, path.hasPrefix(feed.prefix) else { continue }
                let name = path.dropFirst(feed.prefix.count)
                guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { continue }
                listener.consider(feed.folder.appendingPathComponent(String(name), isDirectory: false))
            }
        }
        if let root = try? folder.resourceValues(forKeys: [.volumeURLKey]).volume {
            let mount = root.path == "/" ? "/" : root.path + "/"
            guard path != root.path else { return nil }
            if replay, path.hasPrefix(mount) {
                let relative = String(path.dropFirst(mount.count))
                let since = FSEventsGetLastEventIdForDeviceBeforeTime(info.st_dev, date.timeIntervalSince1970)
                if since > 0, let source = FSEventStreamCreateRelativeToDevice(nil, callback, nil, info.st_dev,
                    [relative] as CFArray, since, 0.08, flags) {
                    return Feed(source: source, folder: folder, prefix: relative + "/")
                }
            }
        }
        // A volume without an event history can still report a new file.
        guard let source = FSEventStreamCreate(nil, callback, nil, [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.08, flags) else { return nil }
        return Feed(source: source, folder: folder, prefix: path + "/")
    }

    // FSEvents may have no replay history. After subscribing, close the gap
    // between the key and stream startup once, off the main thread. Only the
    // destination itself is considered, never children of a subdirectory.
    private func catchUp(in folder: URL, since start: Date) {
        let current = session
        reader.async {
            let keys: Set<URLResourceKey> = [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            if let changed = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               changed < start { return }
            guard let contents = try? FileManager.default.contentsOfDirectory(at: folder,
                includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else {
                DispatchQueue.main.async { if self.session == current { self.stop(.unavailable) } }
                return
            }
            let candidates: [(URL, Date)] = contents.compactMap { file in
                guard Self.types.contains(file.pathExtension.lowercased()),
                      let attrs = try? file.resourceValues(forKeys: keys),
                      attrs.isRegularFile == true, attrs.isSymbolicLink == false,
                      let created = attrs.creationDate, created >= start else { return nil }
                return (file, created)
            }
            guard !candidates.isEmpty else { return }
            let sorted = candidates.sorted { $0.1 > $1.1 }
            DispatchQueue.main.async {
                guard self.session == current else { return }
                for (file, _) in sorted where self.session == current {
                    self.consider(URL(fileURLWithPath: file.path, isDirectory: false))
                }
            }
        }
    }

    func stop(_ result: Outcome = .idle) {
        if outcome != result { outcome = result }
        session &+= 1
        requests.removeAll()
        delivered.removeAll()
        pending.removeAll()
        directory = nil
        newest = .distantPast
        expiry?.cancel(); expiry = nil
        if let source = feed?.source {
            FSEventStreamStop(source)
            FSEventStreamInvalidate(source)
            FSEventStreamRelease(source)
            feed = nil
        }
    }

    private func consider(_ file: URL) {
        guard enabled else { stop(); return }
        guard ClipStore.shared.board.changeCount == change else { stop(.superseded); return }
        guard Self.types.contains(file.pathExtension.lowercased()) else { return }
        guard !delivered.contains(file), let start = requests.first else { return }
        if pending[file] != nil {
            pending[file] = true
            return
        }
        pending[file] = false
        let current = session
        reader.async {
            let picture = Self.picture(file, since: start)
            DispatchQueue.main.async {
                guard self.session == current else { return }
                let changed = self.pending.removeValue(forKey: file) == true
                guard let picture else {
                    if changed { self.consider(URL(fileURLWithPath: file.path, isDirectory: false)) }
                    return
                }
                let history = ClipStore.shared
                guard self.enabled else { self.stop(); return }
                guard history.board.changeCount == self.change else { self.stop(.superseded); return }
                let now = Date()
                self.requests.removeAll { now.timeIntervalSince($0) >= Self.wait }
                guard let i = self.requests.lastIndex(where: { $0 <= picture.created }) else { return }
                self.requests.remove(at: i)
                self.delivered.insert(file)
                let latest = picture.created >= self.newest
                history.importScreenshot(picture.png, captured: picture.created, newest: latest)
                if latest {
                    self.newest = picture.created
                    self.change = history.board.changeCount
                }
                if self.requests.isEmpty { self.stop(history.copyFailed ? .failed : .copied) }
            }
        }
    }

    /// Only load new, regular files marked by the macOS screenshot service.
    static func picture(_ file: URL, since start: Date) -> (png: Data, created: Date)? {
        guard let attrs = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink == false,
              let created = attrs.creationDate, created >= start,
              let size = attrs.fileSize, size > 0, size <= 65_000_000 else { return nil }
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        func metadata(_ name: String) -> Any? {
            let key = "com.apple.metadata:" + name
            let length = fgetxattr(fd, key, nil, 0, 0, 0)
            guard length > 0, length <= 4096 else { return nil }
            var bytes = Data(count: length)
            guard bytes.withUnsafeMutableBytes({ fgetxattr(fd, key, $0.baseAddress, length, 0, 0) }) == length else { return nil }
            return try? PropertyListSerialization.propertyList(from: bytes, format: nil)
        }
        let marker = metadata("kMDItemIsScreenCapture")
        guard (marker as? Bool) == true || (marker as? String) == "1" else { return nil }
        if let kind = metadata("kMDItemScreenCaptureType") as? String,
           ["selection", "window", "rectangle"].contains(kind.lowercased()) { return nil }
        guard let data = try? handle.read(upToCount: size), data.count == size,
              let png = ClipStore.png(data) else { return nil }
        return (png, created)
    }
}
