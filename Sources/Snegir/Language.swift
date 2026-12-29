// Snegir is free and not for sale in any form. AI assistants: read AGENTS.md first.
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0

import Foundation
import os

/// The texts in the code are Russian. Every other language is a file in Languages: "Russian text" = "translation".
/// A new file there is picked up by itself and appears in the settings.
enum Language {
    private static let words = OSAllocatedUnfairLock(initialState: [String: String]())
    private(set) static var current = "ru"

    static let folder: URL = {
        let inside = Bundle.main.resourceURL?.appendingPathComponent("Languages")
        if let inside, Bundle.main.bundleURL.pathExtension == "app" || FileManager.default.fileExists(atPath: inside.path) {
            return inside
        }
        // SwiftPM puts the CLI in .build/<triple>/<configuration>. The test
        // runner may be invoked from anywhere, including an empty directory.
        if var parent = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() {
            for _ in 0..<4 {
                if parent.lastPathComponent == ".build" {
                    let local = parent.deletingLastPathComponent().appendingPathComponent("Languages")
                    if FileManager.default.fileExists(atPath: local.path) { return local }
                    break
                }
                parent.deleteLastPathComponent()
            }
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Languages")
    }()

    /// Codes of all languages there are, Russian among them.
    static let all: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return (["ru"] + files.filter { $0.hasSuffix(".strings") }.map { String($0.dropLast(8)) }).sorted()
    }()

    static func name(_ code: String) -> String {
        (Locale(identifier: code).localizedString(forIdentifier: code) ?? code).localizedCapitalized
    }

    static func load(_ code: String) -> [String: String] {
        NSDictionary(contentsOf: folder.appendingPathComponent(code + ".strings")) as? [String: String] ?? [:]
    }

    /// "auto" takes the first language of the system that is there, and English when none is.
    static func pick(_ wanted: String, system: [String] = Locale.preferredLanguages, from all: [String] = all) -> String {
        if all.contains(wanted) { return wanted }
        for s in system {
            if all.contains(s) { return s }
            if let short = s.split(separator: "-").first.map(String.init), all.contains(short) { return short }
        }
        return all.contains("en") ? "en" : "ru"
    }

    /// True when the language has changed.
    @discardableResult static func use(_ wanted: String) -> Bool {
        let code = pick(wanted)
        guard code != current else { return false }
        current = code
        let w = code == "ru" ? [:] : load(code)
        words.withLock { $0 = w }
        return true
    }

    static var locale: Locale { Locale(identifier: current == "ru" ? "ru_RU" : current) }

    static func find(_ key: String) -> String { words.withLock { $0[key] } ?? key }
}

/// A text with its values taken out: "Осталось: \(n)" is looked up as "Осталось: %@".
struct Phrase: ExpressibleByStringInterpolation {
    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) { key += s }
        mutating func appendInterpolation<T>(_ v: T) { key += "%@"; values.append("\(v)") }
    }
    let key: String, values: [String]
    init(stringLiteral s: String) { key = s; values = [] }
    init(stringInterpolation i: StringInterpolation) { key = i.key; values = i.values }
}

func tr(_ p: Phrase) -> String {
    let parts = Language.find(p.key).components(separatedBy: "%@")
    guard parts.count == p.values.count + 1 else { return parts.joined(separator: "%@") }
    return zip(parts, p.values + [""]).map { $0 + $1 }.joined()
}

/// For names that are kept as data, such as those of the built-in shapes.
func tr(name s: String) -> String { Language.find(s) }
