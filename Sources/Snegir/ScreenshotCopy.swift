// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import AppKit
import Carbon.HIToolbox
import CoreServices

/// macOS owns the screenshot, the floating thumbnail and the file. Only listen after
/// the full-screen shortcut, for the short interval in which macOS saves that file.
final class ScreenshotCopy {
    static let shared = ScreenshotCopy()

    private var feed: Feed?
    private var directory: URL?
    private var requests: [Date] = []
    private var delivered = Set<URL>()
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

    func begin(in directory: URL, at date: Date = Date()) {
        guard enabled, Date().timeIntervalSince(date) < 2 else { return }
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
        expiry?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.stop() }
        expiry = end
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait, execute: end)
        guard starting else { return }
        let current = session
        reader.async {
            guard let feed = Self.listen(in: directory, since: date) else {
                DispatchQueue.main.async { if current == self.session { self.stop() } }
                return
            }
            DispatchQueue.main.async {
                guard current == self.session, self.enabled, ClipStore.shared.board.changeCount == self.change else {
                    FSEventStreamRelease(feed.source)
                    if current == self.session { self.stop() }
                    return
                }
                self.feed = feed
                FSEventStreamSetDispatchQueue(feed.source, .main)
                if !FSEventStreamStart(feed.source) {
                    FSEventStreamInvalidate(feed.source)
                    FSEventStreamRelease(feed.source)
                    self.feed = nil
                    self.stop()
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
    private static func listen(in directory: URL, since date: Date) -> Feed? {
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
            if path.hasPrefix(mount) {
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

    func stop() {
        session &+= 1
        requests.removeAll()
        delivered.removeAll()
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
        guard enabled, ClipStore.shared.board.changeCount == change else { stop(); return }
        guard ["png", "jpg", "jpeg", "heic", "tiff", "tif", "gif", "bmp"].contains(file.pathExtension.lowercased()) else { return }
        guard !delivered.contains(file), let start = requests.first else { return }
        let current = session
        reader.async {
            guard let picture = Self.picture(file, since: start) else { return }
            DispatchQueue.main.async {
                guard self.session == current, !self.delivered.contains(file) else { return }
                let history = ClipStore.shared
                guard self.enabled, history.board.changeCount == self.change else { self.stop(); return }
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
                if self.requests.isEmpty { self.stop() }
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
