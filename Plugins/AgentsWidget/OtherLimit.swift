// SPDX-License-Identifier: MIT
// The plan limits of other tools, from `agents/limits/<tool>.json`, which something outside the app writes. The app
// only reads them. The format is described in site/src/pages/agents.astro.
import AgentsCore
import Foundation
import MTatsPluginKit

public struct OtherLimit: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        var label: String, percent: Double, resets: Date
    }
    var name: String, at: Date, windows: [Window]

    static let fileCap = 16384, toolsCap = 8

    /// What each file held when it was last read, so that an unchanged one is not read again.
    public struct Cache {
        var files: [String: (changed: Date, size: Int, tool: OtherLimit?)] = [:]
        /// How many files the last call opened.
        var opened = 0
        public init() {}
    }

    public static func read(folder: URL = WeeklyLimit.folder.appendingPathComponent("limits"), cache: inout Cache) -> [OtherLimit] {
        var entries: [(name: String, changed: Date, size: Int)] = []
        scan(folder.path) { at, name in
            // Claude's week has rows of its own. Only ordinary files: opening a pipe would never return.
            guard name.wholeMatch(of: #/[a-z0-9-]+\.json/#) != nil, name != "claude.json",
                  let s = status(at, name), s.mode & S_IFMT == S_IFREG, s.size <= fileCap else { return }
            entries.append((name, s.modified, s.size))
        }
        var next: Cache = Cache()
        for file in entries.sorted(by: { $0.name < $1.name }).prefix(toolsCap) {
            if let old = cache.files[file.name], old.changed == file.changed, old.size == file.size { next.files[file.name] = old; continue }
            next.opened += 1
            let handle = try? FileHandle(forReadingFrom: folder.appendingPathComponent(file.name))
            let data = (try? handle?.read(upToCount: fileCap)) ?? Data()
            next.files[file.name] = (file.changed, file.size, parse(data, tool: String(file.name.dropLast(5))))
        }
        cache = next
        return next.files.values.compactMap(\.tool)
    }

    /// A bad or missing field drops what it belongs to: nothing is guessed.
    private static func parse(_ data: Data, tool: String) -> OtherLimit? {
        func words(_ x: Any?, _ cap: Int) -> String? {
            guard let s = x as? String, !s.isEmpty, s.count <= cap, cleanText(s) == s,
                  !s.unicodeScalars.contains(where: \.properties.isBidiControl) else { return nil }
            return s
        }
        func number(_ x: Any?) -> Double? {
            guard let n = x as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), abs(n.doubleValue) < 1e11 else { return nil }
            return n.doubleValue
        }
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], j["tool"] as? String == tool,
              let name = words(j["name"], 40), let at = number(j["at"]), let limits = j["limits"] as? [Any] else { return nil }
        let windows = limits.compactMap { x -> Window? in
            guard let w = x as? [String: Any], let label = words(w["label"], 20), let percent = number(w["percent"]),
                  let resets = number(w["resets"]) else { return nil }
            return Window(label: label, percent: min(max(percent, 0), 100), resets: Date(timeIntervalSince1970: resets))
        }
        return OtherLimit(name: name, at: Date(timeIntervalSince1970: at), windows: windows)
    }

    /// For each tool by name, its first window with the bar, and a line with its reset and the second one. The value
    /// is short, as the name stands on the same line of a narrow panel.
    static func rows(_ tools: [OtherLimit], now: Date) -> [Row] {
        func when(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        func percent(_ w: Window) -> String { String(format: "%.0f%%", w.percent) }
        return tools.sorted { ($0.name, $0.at) < ($1.name, $1.at) }.flatMap { tool -> [Row] in
            // A window past its reset says nothing about the new one.
            let open = tool.windows.filter { $0.resets > now }
            guard let first = open.first else { return [] }
            let full = first.percent >= 100
            var notes = full ? [] : ["Resets " + when(first.resets)]
            if let w = open.dropFirst().first {
                notes.append(w.percent >= 100 ? "\(w.label) used up until \(when(w.resets))"
                    : "\(w.label) \(percent(w)), resets \(when(w.resets))")
            }
            let old = now.timeIntervalSince(tool.at)
            if old > 3600 {
                notes.append("as of " + (old < 86400 ? tool.at.formatted(.dateTime.hour().minute()) : when(tool.at)))
            }
            let row = Row(tool.name, full ? "used up until " + when(first.resets) : "\(percent(first)) of the \(first.label)",
                          fraction: first.percent / 100)
            return notes.isEmpty ? [row] : [row, Row("", notes.joined(separator: " · "))]
        }
    }
}
