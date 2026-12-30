// SPDX-License-Identifier: MIT
// Points a tool's status line at this helper, and back. Only `statusLine` is touched.
import Foundation

public struct Setup {
    public struct Target {
        public var tool: String
        public var settings: URL
        /// Claude Code runs the bar again on a timer. Antigravity has no such setting.
        public var refresh: Int?
        public init(tool: String, settings: URL, refresh: Int?) { (self.tool, self.settings, self.refresh) = (tool, settings, refresh) }
    }

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        public init(description: String) { self.description = description }
    }

    /// What was there before, so that it can come back.
    private struct Former: Codable {
        var command: String?
        var refresh: Int?
        var hadStatusLine: Bool
        var ours: String
    }

    public let state: URL
    public init(state: URL) { self.state = state }
    private func formerFile(_ t: Target) -> URL { state.appendingPathComponent("\(t.tool).setup") }
    private func former(_ t: Target) -> Former? {
        (try? Data(contentsOf: formerFile(t))).flatMap { try? JSONDecoder().decode(Former.self, from: $0) }
    }

    private func load(_ t: Target) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: t.settings.path) else { return [:] }
        guard let data = try? Data(contentsOf: t.settings),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure(description: "\(t.settings.path) is not a JSON object; nothing changed")
        }
        return j
    }

    /// `absent`, `off`, `on`, `changed` (the command is no longer ours) or `error` with why.
    public func status(_ t: Target) -> String {
        guard FileManager.default.fileExists(atPath: t.settings.deletingLastPathComponent().path) else { return "absent" }
        do {
            let line = try load(t)["statusLine"] as? [String: Any]
            guard let before = former(t) else { return "off" }
            return line?["command"] as? String == before.ours ? "on" : "changed"
        } catch {
            return "error \(error)"
        }
    }

    private func record(_ f: Former, _ t: Target) throws {
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(f).write(to: formerFile(t), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: formerFile(t).path)
    }

    private func save(_ j: [String: Any], _ t: Target) throws {
        // A linked file is written where it lives, so the link stays a link.
        let real = t.settings.resolvingSymlinksInPath()
        let mode = (try? FileManager.default.attributesOfItem(atPath: real.path))?[.posixPermissions] ?? 0o600
        var data = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])
        data.append(10)
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: real, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: real.path)
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The command our own bar runs above itself, taken out of its quotes.
    private static func wrapped(_ command: String, after mine: String) -> String? {
        let head = mine + " --wrap '"
        guard command.hasPrefix(head), command.hasSuffix("'") else { return nil }
        return command.dropFirst(head.count).dropLast().replacingOccurrences(of: "'\\''", with: "'")
    }

    /// Says what it would change, or changes it with `apply`. With `wrap` the former command stays above ours.
    public func install(_ t: Target, binary: String, wrap: Bool, apply: Bool, now: Date = Date()) throws -> String {
        var j = try load(t)
        var line = j["statusLine"] as? [String: Any] ?? [:]
        let old = line["command"] as? String
        let mine = Self.quote(binary) + " bar"
        // A second run with --wrap must not wrap our own bar, also when its record is gone.
        let kept = former(t)
        let orphan = kept == nil && (old == mine || old?.hasPrefix(mine + " ") == true)
        let formerCommand = orphan ? Self.wrapped(old!, after: mine) : old == kept?.ours ? kept?.command : old
        let command = wrap && formerCommand != nil ? mine + " --wrap " + Self.quote(formerCommand!) : mine
        if old == command, !orphan, t.refresh == nil || line["refreshInterval"] as? Int == t.refresh {
            return "\(t.tool): already set, nothing to do"
        }
        var report = "\(t.tool): \(t.settings.path)\n  statusLine.command: \(old ?? "(none)") -> \(command)"
        if let r = t.refresh { report += "\n  statusLine.refreshInterval: \(line["refreshInterval"].map { "\($0)" } ?? "(none)") -> \(r)" }
        guard apply else { return report }
        let before = old != nil && old == kept?.ours ? kept! : Former(
            command: formerCommand, refresh: orphan ? nil : line["refreshInterval"] as? Int,
            hadStatusLine: orphan ? formerCommand != nil : j["statusLine"] != nil, ours: command)
        let saved = Former(command: before.command, refresh: before.refresh, hadStatusLine: before.hadStatusLine, ours: command)
        if FileManager.default.fileExists(atPath: t.settings.path) {
            let stamp = DateFormatter()
            (stamp.locale, stamp.dateFormat) = (Locale(identifier: "en_US_POSIX"), "yyyyMMdd-HHmmss")
            let backup = t.settings.path + ".backup-" + stamp.string(from: now)
            if !FileManager.default.fileExists(atPath: backup) {
                try FileManager.default.copyItem(atPath: t.settings.resolvingSymlinksInPath().path, toPath: backup)
            }
            report += "\n  backup: \(backup)"
        }
        if line["type"] == nil { line["type"] = "command" }
        line["command"] = command
        if let r = t.refresh { line["refreshInterval"] = r }
        j["statusLine"] = line
        // The settings first: a save that fails leaves no record of a setup that never happened.
        let real = t.settings.resolvingSymlinksInPath(), bytes = try? Data(contentsOf: real)
        try save(j, t)
        do {
            try record(saved, t)
        } catch {
            if let bytes { try bytes.write(to: real) } else { try FileManager.default.removeItem(at: real) }
            throw Failure(description: "could not keep the former status line in \(state.path); nothing changed")
        }
        return report + "\n  done"
    }

    public func undo(_ t: Target) throws -> String {
        guard let before = former(t) else { return "\(t.tool): nothing to undo" }
        var j = try load(t)
        guard var line = j["statusLine"] as? [String: Any], line["command"] as? String == before.ours else {
            return "\(t.tool): the status line was changed since setup; left as it is"
        }
        if before.hadStatusLine {
            line["command"] = before.command
            if t.refresh != nil { line["refreshInterval"] = before.refresh }
            j["statusLine"] = line
        } else {
            j["statusLine"] = nil
        }
        try save(j, t)
        try? FileManager.default.removeItem(at: formerFile(t))
        return "\(t.tool): restored \(before.command ?? "no status line")"
    }
}
