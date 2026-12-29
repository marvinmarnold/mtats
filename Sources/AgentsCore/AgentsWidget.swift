// SPDX-License-Identifier: MIT
import Foundation
import MTatsPluginKit

/// Counts on a queue of its own and hands the result over at a later call (ADR-0008). Nothing runs that a call
/// did not start, so a widget that is off, or a display that is asleep, costs nothing.
public final class AgentsWidget: MTatsWidget {
    public let id = "agents"
    public let displayName = "Agents"
    public let icon: String? = "terminal"

    /// Seconds between two counts of the process table, and between two runs of `claude`.
    static let scanEvery = 5.0, askEvery = 30.0, askEveryLowPower = 120.0

    private let gather: (_ ask: Bool) -> Reading
    private let start: (@escaping () -> Void) -> Void
    private var pending: Reading?
    private var scanned: Date?, asked: Date?
    private var busy = false, shown = false

    public convenience init() {
        let queue = DispatchQueue(label: "com.mtats.agents", qos: .utility)
        let census = AgentCensus()
        var listed: [ListedAgent]?
        var weekly = WeeklyLimit.Cache()
        self.init(gather: { ask in
            AgentsWidget.refresh(&listed, ask: ask, binary: ClaudeAgents.find()) { ClaudeAgents.list(binary: $0) }
            return AgentsWidget.reading(census.count(listed: listed), weekly: WeeklyLimit.read(cache: &weekly, now: Date()))
        }, start: { job in queue.async(execute: job) })
    }

    init(gather: @escaping (Bool) -> Reading, start: @escaping (@escaping () -> Void) -> Void) {
        (self.gather, self.start) = (gather, start)
    }

    /// A list that could not be had again is dropped, so that nothing stale stays; the processes are then counted.
    static func refresh(_ listed: inout [ListedAgent]?, ask: Bool, binary: String?, list: (String) -> [ListedAgent]?) {
        guard let binary else { return listed = nil }
        if ask { listed = list(binary) }
    }

    public func sample(_ context: SampleContext) -> Reading? {
        let opened = context.reason == .panelOpened
        // Half a second of room, so that a timer that fires early does not wait a whole tick more.
        func due(_ last: Date?, _ every: Double) -> Bool { last.map { context.now.timeIntervalSince($0) >= every - 0.5 } ?? true }
        if !busy, opened || due(scanned, Self.scanEvery) {
            let ask = opened || due(asked, context.lowPower ? Self.askEveryLowPower : Self.askEvery)
            (busy, scanned) = (true, context.now)
            if ask { asked = context.now }
            start { [weak self] in
                guard let reading = self?.gather(ask) else { return }
                Self.onMain { self?.pending = reading; self?.busy = false }
            }
        }
        if let reading = pending {
            (pending, shown) = (nil, true)
            return reading
        }
        return shown ? nil : Reading(lines: [], rows: [Row("", "Looking for agents…")])
    }

    private static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    static func reading(_ summary: AgentSummary, weekly: WeeklyLimit, now: Date = Date()) -> Reading {
        let totals = AgentList.totals(summary.agents)
        var lines: [Line] = []
        // With nothing to count the item keeps its symbol alone: no item of the app is ever hidden.
        if totals.live > 0 {
            var text = "\(totals.live) agent" + (totals.live == 1 ? "" : "s")
            if case .at(let percent, _) = weekly { text += String(format: " · %.0f%%", percent) }
            lines = [Line(text, icon: totals.waiting > 0 ? "exclamationmark.circle.fill" : nil)]
        }
        var rows = [Row("", [totals.headline, totals.stoppedWords].compactMap { $0 }.joined(separator: " · "))]
        // The host draws 64 rows at most; the lines about the week must be among them.
        rows += summary.agents.prefix(40).map { a in
            var parts = [a.words]
            if a.subtasks > 0 { parts.append("\(a.subtasks) subtask" + (a.subtasks == 1 ? "" : "s")) }
            parts.append(a.folder)
            if a.live, let started = a.started { parts.append(age(now.timeIntervalSince1970 - started)) }
            return Row(a.name, parts.joined(separator: " · "))
        }
        if summary.agents.count > 40 { rows.append(Row("", "And \(summary.agents.count - 40) more.")) }
        if let busiest = summary.busiest { rows.append(Row("Busiest", busiest)) }
        switch weekly {
        case .notSetUp: rows.append(Row("", "Weekly limit: not set up. It needs the mtats status line helper in Claude Code."))
        case .stale: rows.append(Row("", "Weekly limit: a new week. It shows after the next reply in Claude Code."))
        case .at(let percent, let resets):
            rows.append(Row("Week", String(format: "%.0f%%", percent), fraction: percent / 100))
            rows.append(Row("Resets", resets.formatted(.dateTime.weekday(.abbreviated).hour().minute())))
        }
        return Reading(lines: lines, severity: totals.waiting > 0 ? .warning : .normal, rows: rows)
    }

    /// Time since the start, in one unit.
    static func age(_ seconds: Double) -> String {
        let s = Int(min(max(seconds, 0), 1e9))
        return s >= 86400 ? "\(s / 86400)d" : s >= 3600 ? "\(s / 3600)h" : "\(max(1, s / 60))m"
    }
}
