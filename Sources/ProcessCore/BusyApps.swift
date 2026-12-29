// SPDX-License-Identifier: MIT
// The busiest apps, for an open panel. Structs and closures alone: every plugin links its own copy of this module,
// and a class would exist twice in one process.
import AppKit

/// One app and its helpers. `cpu` is in percent of one core, as Activity Monitor counts it.
public struct AppUse: Equatable {
    public var name: String
    public var cpu: Double
    public var memory: UInt64
    public init(_ name: String, cpu: Double = 0, memory: UInt64 = 0) { (self.name, self.cpu, self.memory) = (name, cpu, memory) }
}

public struct ProcessSample {
    var app: String
    var cpuMs: Double
    var footprint: UInt64
}

/// The person's own processes at one instant, by `ProcessRecord.key`.
public struct Snapshot {
    var timeMs: Double
    var processes: [String: ProcessSample]
}

public enum BusyApps {
    /// A helper belongs to the outermost app bundle it lives in.
    public static func appName(path: String, process: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        guard let last = parts.last else { return process }
        if last.hasPrefix("com.apple.WebKit.") { return "Web pages (WebKit)" }
        // A tool installed by version, such as `…/claude/versions/2.1.3`, is named after its folder.
        if last.allSatisfy({ $0.isNumber || $0 == "." }), let folder = parts.dropLast().last(where: { $0 != "versions" }) { return folder }
        return last
    }

    /// Only processes of `user` whose figures the system gives; the others are left out.
    public static func snapshot(_ source: ProcessSource, user: UInt32, nowMs: Double, names: inout [String: String]) -> Snapshot {
        var found: [String: ProcessSample] = [:]
        for record in source.table() where record.uid == user {
            guard let usage = source.usage(record.pid) else { continue }
            let name = names[record.key] ?? appName(path: source.path(record.pid), process: record.name)
            found[record.key] = ProcessSample(app: name, cpuMs: usage.ownMs, footprint: usage.footprint)
        }
        names = found.mapValues(\.app)
        return Snapshot(timeMs: nowMs, processes: found)
    }

    public static func percent(cpuMs: Double, overMs: Double) -> Double { overMs > 0 ? max(cpuMs, 0) / overMs * 100 : 0 }

    /// A process born since the earlier snapshot has no CPU figure yet.
    public static func apps(from earlier: Snapshot?, to now: Snapshot) -> [AppUse] {
        var apps: [String: AppUse] = [:]
        for (key, process) in now.processes {
            var app = apps[process.app] ?? AppUse(process.app)
            app.memory += process.footprint
            if let earlier, let before = earlier.processes[key] {
                app.cpu += percent(cpuMs: process.cpuMs - before.cpuMs, overMs: now.timeMs - earlier.timeMs)
            }
            apps[process.app] = app
        }
        return Array(apps.values)
    }

    public static func top<Value: Comparable>(_ apps: [AppUse], by value: KeyPath<AppUse, Value>, count: Int = 5) -> [AppUse] {
        Array(apps.sorted { $0[keyPath: value] == $1[keyPath: value] ? $0.name < $1.name : $0[keyPath: value] > $1[keyPath: value] }.prefix(count))
    }

    /// Asked on every call of a widget. nil with the panel closed, and then nothing is measured; empty until the
    /// first measurement is back, which a later call hands over.
    public static func watcher(measure: @escaping () -> [AppUse], start: @escaping (@escaping () -> Void) -> Void,
                               isOpen: @escaping () -> Bool) -> (_ opened: Bool) -> [AppUse]? {
        var held: [AppUse] = []
        var busy = false
        return { opened in
            if opened { held = [] } // nothing from an earlier opening
            guard opened || isOpen() else { return nil }
            if !busy {
                busy = true
                start {
                    let apps = measure()
                    let done = { held = apps; busy = false }
                    if Thread.isMainThread { done() } else { DispatchQueue.main.async(execute: done) }
                }
            }
            return held
        }
    }

    /// The watcher of this Mac. `interval` says that CPU figures are wanted, which takes two snapshots.
    public static func watcher(interval: Bool) -> (_ opened: Bool) -> [AppUse]? {
        let queue = DispatchQueue(label: "com.mtats.apps", qos: .utility)
        let source = SystemProcesses()
        var names: [String: String] = [:]
        var last: Snapshot?
        func take() -> Snapshot {
            snapshot(source, user: getuid(), nowMs: Double(DispatchTime.now().uptimeNanoseconds) / 1e6, names: &names)
        }
        return watcher(measure: {
            var earlier = last
            if interval, earlier.map({ Double(DispatchTime.now().uptimeNanoseconds) / 1e6 - $0.timeMs > 10_000 }) ?? true {
                earlier = take()
                Thread.sleep(forTimeInterval: 0.5) // on the queue of its own, once an opening
            }
            let now = take()
            last = now
            return apps(from: earlier, to: now)
        }, start: { job in queue.async(execute: job) }, isOpen: panelIsOpen)
    }

    /// The kit does not tell a widget whether the panel is open, so this looks for a visible popover window. Should
    /// the class be renamed, the list is still measured at each opening and no longer refreshed.
    static func panelIsOpen() -> Bool {
        NSApplication.shared.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
    }

    /// Says what the list leaves out.
    public static let note = "Your own apps only. System processes are not listed."
}
