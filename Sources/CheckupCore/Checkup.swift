// SPDX-License-Identifier: MIT
// Checkup's rules: one scan of what the system says, and the rows made of it. No system call is made here.
import Foundation
import MTatsPluginKit
import ProcessCore

/// What was read at one instant.
public struct Scan {
    struct Process {
        var record: ProcessRecord
        var path: String
        var usage: Usage?
        var listeners: [Listener] = []
        var folder: String?
    }
    var time: Date
    var user: UInt32
    var processes: [Int32: Process]
    var holds: [Hold]
}

public enum Checkup {
    static let tools: Set<String> = ["node", "bun", "deno", "python", "ruby", "java", "php", "go", "cargo", "rustc", "esbuild", "watchman", "ffmpeg", "docker"]
    private static let day = 86_400.0

    /// `names` keeps each process's path between scans, by `ProcessRecord.key` and the kernel's name, which an exec changes, so that it is read once.
    /// Of other users' processes only those are read that hold an assertion.
    public static func scan(_ source: CheckupSource, names: inout [String: String], user: UInt32 = getuid(), now: Date = Date()) -> Scan {
        let holds = source.holds()
        let holders = Set(holds.flatMap { [$0.pid, $0.onBehalf ?? $0.pid] })
        var processes: [Int32: Scan.Process] = [:], paths: [String: String] = [:]
        for record in source.table() {
            let own = record.uid == user
            guard own || holders.contains(record.pid) else { continue }
            let key = record.key + " " + record.name
            let path = names[key] ?? source.path(record.pid)
            paths[key] = path
            var process = Scan.Process(record: record, path: path)
            if own {
                process.usage = source.usage(record.pid)
                if !isSystem(path) { process.listeners = source.listeners(record.pid) }
                let oldTool = owner(path, record.name).isTool && age(of: record, at: now) >= day
                if oldTool || !process.listeners.isEmpty { process.folder = source.workingDirectory(record.pid) }
            }
            processes[record.pid] = process
        }
        names = paths
        return Scan(time: now, user: user, processes: processes, holds: holds)
    }

    public static func rows(from earlier: Scan?, to now: Scan, home: String) -> [Row] {
        var rows = [Row("Kept awake by", keptAwake(now))]
        let background = background(from: earlier, to: now)
        if !background.isEmpty { rows.append(Row("Background", background.joined(separator: " · "))) }
        let own = now.processes.values.filter { $0.record.uid == now.user }
        let others = own.filter { !isSystem($0.path) }
        if let wrote = wroteMost(others, at: now.time) { rows.append(Row("Wrote most", wrote)) }
        let (ports, shown) = portRows(others, at: now.time, home: home)
        return rows + ports + toolRows(own.filter { !shown.contains($0.record.pid) }, at: now.time, home: home)
    }

    // MARK: - Shared words

    static func age(_ seconds: Double) -> String {
        let s = Int(min(max(seconds, 0), 1e9))
        return s >= 86400 ? "\(s / 86400) d" : s >= 3600 ? "\(s / 3600) h" : "\(max(1, s / 60)) min"
    }

    private static func age(of record: ProcessRecord, at time: Date) -> Double { time.timeIntervalSince1970 - Double(record.start) / 1e6 }

    static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }

    /// Who a process is to the person: a tool by its own name, anything else by its app.
    static func owner(_ path: String, _ process: String) -> (name: String, isTool: Bool) {
        var tool = (path.split(separator: "/").last.map(String.init) ?? process).lowercased()
        while let last = tool.last, last.isNumber || last == "." { tool.removeLast() }
        let app = BusyApps.appName(path: path, process: process)
        let isTool = tools.contains(tool) && (!path.contains(".app/") || app == "Python" || app == "Xcode")
        return (isTool ? tool : app, isTool)
    }

    /// The last part of the working folder, where it says something.
    private static func folder(_ process: Scan.Process, home: String) -> String? {
        guard let folder = process.folder, folder != "/", folder != home,
              owner(process.path, process.record.name).isTool || !process.path.contains(".app/") else { return nil }
        return folder.split(separator: "/").last.map(String.init)
    }

    // MARK: - The rows

    private static func keptAwake(_ scan: Scan) -> String {
        let types: Set<String> = ["PreventUserIdleSystemSleep", "PreventSystemSleep", "PreventUserIdleDisplaySleep"]
        var since: [String: Date] = [:]
        for hold in scan.holds where types.contains(hold.type) && hold.level > 0 {
            let process = scan.processes[hold.onBehalf ?? hold.pid]
            // Held for a process that is gone.
            if hold.onBehalf != nil, process == nil { continue }
            let kernel = hold.onBehalf == nil ? hold.process : process?.record.name ?? ""
            let name = owner(process?.path ?? "", kernel.isEmpty ? process?.record.name ?? "" : kernel).name
            if name.isEmpty || name == "powerd" || name == "WindowServer" { continue }
            since[name] = min(since[name] ?? hold.since, hold.since)
        }
        if since.isEmpty { return "no app" }
        let oldest = since.sorted { ($0.value, $0.key) < ($1.value, $1.key) }
        let two = oldest.prefix(2).map { "\($0.key) · \(age(scan.time.timeIntervalSince($0.value)))" }.joined(separator: ", ")
        return oldest.count > 2 ? two + " and \(oldest.count - 2) more" : two
    }

    /// System work, each only when it is seen to be at it; a process that merely exists is never listed.
    private static func background(from earlier: Scan?, to now: Scan) -> [String] {
        let spotlight = "Spotlight is indexing"
        let busy: [(names: Set<String>, words: String)] = [
            (["mediaanalysisd"], "macOS is looking through photos and videos"),
            (["photoanalysisd", "photolibraryd"], "Photos is going through your library"),
            (["mdworker_shared", "corespotlightd"], spotlight),
            (["bird", "cloudd"], "iCloud is syncing"),
        ]
        let root: [(names: Set<String>, words: String)] = [
            (["mds_stores", "mds"], "Spotlight is working on its index"),
            (["backupd"], "Time Machine is at work"),
            (["softwareupdated"], "macOS is working on an update"),
        ]
        func name(_ process: Scan.Process) -> String { process.path.split(separator: "/").last.map(String.init) ?? process.record.name }
        var found: [String] = []
        if let earlier {
            let over = now.time.timeIntervalSince(earlier.time) * 1000
            for (names, words) in busy {
                let used = now.processes.values.reduce(0.0) { sum, process in
                    guard process.record.uid == now.user, process.path.hasPrefix("/System/"), names.contains(name(process)),
                          let usage = process.usage, let before = earlier.processes[process.record.pid],
                          before.record.key == process.record.key, let then = before.usage else { return sum }
                    return sum + BusyApps.percent(cpuMs: usage.cpuMs - then.cpuMs, overMs: over)
                }
                if used >= 20 { found.append(words) }
            }
        }
        let holding = Set(now.holds.filter { $0.level > 0 }.map(\.pid))
        for (names, words) in root where now.processes.values.contains(where: { $0.record.uid == 0 && holding.contains($0.record.pid) && names.contains(name($0)) }) {
            if !(found.contains(spotlight) && names.contains("mds")) { found.append(words) }
        }
        return Array(found.prefix(2))
    }

    /// Helpers that have quit are not in the sum, so it is a lower bound: "over", and rounded down.
    private static func wroteMost(_ processes: [Scan.Process], at time: Date) -> String? {
        var apps: [String: (bytes: UInt64, oldest: Double)] = [:]
        for process in processes {
            guard let usage = process.usage else { continue }
            let name = owner(process.path, process.record.name).name
            let held = apps[name] ?? (0, 0)
            apps[name] = (held.bytes + usage.written, max(held.oldest, age(of: process.record, at: time)))
        }
        guard let most = apps.min(by: { $0.value.bytes == $1.value.bytes ? $0.key < $1.key : $0.value.bytes > $1.value.bytes }),
              most.value.bytes >= 1_000_000_000 else { return nil }
        let bytes = most.value.bytes
        let size = bytes >= 1_000_000_000_000 ? String(format: "%.1f TB", Double(bytes / 100_000_000_000) / 10) : "\(bytes / 1_000_000_000) GB"
        return "\(most.key) · over \(size) in \(age(most.value.oldest))"
    }

    private struct Port: Hashable {
        var number: UInt16
        var name: String
    }

    private struct Entry {
        var oldest: Scan.Process
        var isTool = false, onNetwork = false
        var pids: Set<Int32> = []
    }

    /// The rows, and the processes that have one.
    private static func portRows(_ processes: [Scan.Process], at time: Date, home: String) -> ([Row], Set<Int32>) {
        var entries: [Port: Entry] = [:]
        for process in processes {
            let who = owner(process.path, process.record.name)
            for listener in process.listeners {
                let port = Port(number: listener.port, name: who.name)
                var entry = entries[port] ?? Entry(oldest: process)
                if process.record.start < entry.oldest.record.start { entry.oldest = process }
                entry.isTool = entry.isTool || who.isTool
                entry.onNetwork = entry.onNetwork || !listener.isLocal
                entry.pids.insert(process.record.pid)
                entries[port] = entry
            }
        }
        // From 49152 on macOS gives the ports out: only counted.
        let lasting = entries.filter { $0.key.number < 49152 }.sorted { a, b in
            if a.value.onNetwork != b.value.onNetwork { return a.value.onNetwork }
            if a.value.isTool != b.value.isTool { return a.value.isTool }
            let (x, y) = (a.value.oldest.record.start, b.value.oldest.record.start)
            return x != y ? x < y : (a.key.number, a.key.name) < (b.key.number, b.key.name)
        }.prefix(6).sorted { ($0.key.number, $0.key.name) < ($1.key.number, $1.key.name) }
        if lasting.isEmpty {
            let only = "only \(entries.count) temporary one" + (entries.count == 1 ? "" : "s")
            return ([Row("Ports", entries.isEmpty ? "none of your programs listens" : only)], [])
        }
        var rows = [Row("", "Ports your programs listen on")]
        rows += lasting.map { port, entry in
            let parts = [port.name, folder(entry.oldest, home: home), age(age(of: entry.oldest.record, at: time)), entry.onNetwork ? "on the network" : nil]
            return Row(":\(port.number)", parts.compactMap { $0 }.joined(separator: " · "))
        }
        if entries.count > lasting.count { rows.append(Row("and \(entries.count - lasting.count) more", "")) }
        return (rows, lasting.reduce(into: []) { $0.formUnion($1.value.pids) })
    }

    private static func toolRows(_ processes: [Scan.Process], at time: Date, home: String) -> [Row] {
        var tools: [String: [Scan.Process]] = [:]
        for process in processes where age(of: process.record, at: time) >= day {
            let who = owner(process.path, process.record.name)
            if who.isTool { tools[who.name, default: []].append(process) }
        }
        func memory(_ list: [Scan.Process]) -> UInt64 { list.reduce(0) { $0 + ($1.usage?.footprint ?? 0) } }
        let largest = tools.sorted { (memory($1.value), $0.key) < (memory($0.value), $1.key) }
        if largest.isEmpty { return [] }
        var rows = [Row("", "Tools running for more than a day")]
        rows += largest.prefix(4).map { name, list in
            let oldest = list.min { $0.record.start < $1.record.start }!
            let since = age(age(of: oldest.record, at: time))
            let first = list.count > 1 ? ["\(list.count) running", "oldest " + since] : [folder(oldest, home: home), since].compactMap { $0 }
            let size = ByteCountFormatter.string(fromByteCount: Int64(memory(list)), countStyle: .memory)
            return Row(name, (first + [size]).joined(separator: " · "))
        }
        if largest.count > 4 { rows.append(Row("and \(largest.count - 4) more", "")) }
        return rows
    }
}
