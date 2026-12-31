// SPDX-License-Identifier: MIT
import AgentOpen
import AgentsCore
import Foundation
import MTatsPluginKit
import UserNotifications

/// Counts on a queue of its own and hands the result over at a later call (ADR-0008). Nothing runs that a call
/// did not start, so a widget that is off, or a display that is asleep, costs nothing.
public final class AgentsWidget: MTatsWidget {
    public let id = "agents"
    public let displayName = "mAgents"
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
        var daily = DailySummary()
        self.init(gather: { ask in
            AgentsWidget.refresh(&listed, ask: ask, binary: ClaudeAgents.find()) { ClaudeAgents.list(binary: $0) }
            let summary = census.count(listed: listed)
            let notes = summary.agents.filter { !$0.live }.compactMap { a in a.job.flatMap { job in JobNote.read(job: job).map { (a.id, $0) } } }
            return AgentsWidget.reading(summary, weekly: WeeklyLimit.read(cache: &weekly, now: Date()),
                                        notes: Dictionary(notes, uniquingKeysWith: { a, _ in a }),
                                        yesterday: daily.check(now: Date(), notify: AgentsWidget.post))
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

    static func reading(_ summary: AgentSummary, weekly: WeeklyLimit, notes: [String: JobNote] = [:], yesterday: [DailySummary.Project] = [],
                        now: Date = Date()) -> Reading {
        let totals = AgentList.totals(summary.agents)
        var lines: [Line] = []
        // With nothing to count the item keeps its symbol alone: no item of the app is ever hidden.
        if totals.live > 0 {
            var text = "\(totals.live) agent" + (totals.live == 1 ? "" : "s")
            if case .at(let percent, _) = weekly { text += String(format: " · Claude week %.0f%%", percent) }
            lines = [Line(text, icon: totals.waiting > 0 ? "exclamationmark.circle.fill" : nil)]
        }
        // With more than one tool the head says how many of each.
        let tools = Dictionary(grouping: summary.agents.filter(\.live), by: \.toolName).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        var head = totals.headline
        if tools.count > 1 {
            let each = tools.map { "\($0.value.count) \($0.key)" }.joined(separator: ", ")
            head = head.replacingOccurrences(of: "\(totals.live) agents", with: "\(totals.live) agents (\(each))")
        }
        var rows = [Row("", [head, AgentList.quietWords(summary.agents), totals.stoppedWords].compactMap { $0 }.joined(separator: " · "))]
        // The host draws 64 rows at most; the lines about the week must be among them.
        let shown = summary.agents.prefix(40)
        func row(_ a: AgentEntry) -> Row {
            var parts = [a.words(now: now), a.toolName]
            if a.subtasks > 0 { parts.append("\(a.subtasks) subtask" + (a.subtasks == 1 ? "" : "s")) }
            parts.append(a.folder)
            if let started = a.started { parts.append(AgentList.age(now.timeIntervalSince1970 - started)) }
            if let by = a.startedBy { parts.append("started by " + by) }
            return Row(a.name, parts.joined(separator: " · "), link: AgentLink.url(a.id))
        }
        rows += shown.filter { $0.section < .quiet }.map(row)
        // The host folds these behind their number.
        let quiet = shown.filter { $0.section == .quiet }
        if !quiet.isEmpty { rows.append(Row("", "Quiet")) }
        rows += quiet.map(row)
        // These wait, but not for the person now: a group of their own, never counted in the bar.
        let stopped = shown.filter { !$0.live }
        if !stopped.isEmpty { rows.append(Row("", "Stopped")) }
        rows += stopped.map { a in
            let since = notes[a.id]?.updated?.timeIntervalSince1970 ?? a.started
            let parts = ["stopped", a.toolName, since.map { AgentList.age(now.timeIntervalSince1970 - $0) }, notes[a.id]?.needs ?? a.folder]
            return Row(a.name, parts.compactMap { $0 }.joined(separator: " · "), link: AgentLink.url(a.id))
        }
        if summary.agents.count > 40 { rows.append(Row("", "And \(summary.agents.count - 40) more.")) }
        if let busiest = summary.busiest { rows.append(Row("Busiest", busiest)) }
        switch weekly {
        case .notSetUp: rows.append(Row("", "Weekly limit: not set up. Turn it on in Settings."))
        case .stale: rows.append(Row("", "Weekly limit: a new week. It shows after the next reply in Claude Code."))
        case .at(let percent, let resets):
            rows.append(Row("Claude week", String(format: "%.0f%%", percent), fraction: percent / 100))
            rows.append(Row("Resets", resets.formatted(.dateTime.weekday(.abbreviated).hour().minute())))
            // The host looks for this note, and colours the percent in the bar.
            if weekly.runsOut(now: now) { rows.append(Row("", "At this pace the week runs out before it resets.")) }
        }
        // The host folds these, from the heading to the note.
        if !yesterday.isEmpty {
            rows.append(Row("", "Yesterday by project"))
            rows += yesterday.prefix(16).map { Row($0.name, "\(DailySummary.percent($0.share)) · \(DailySummary.count($0.tokens)) tokens") }
            rows.append(Row("", "Claude Code only"))
        }
        return Reading(lines: lines, severity: totals.waiting > 0 ? .warning : .normal, rows: rows)
    }

    /// One notification. macOS asks the person for permission the first time one is due, never before.
    private static func post(_ text: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: .alert) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.body = text
            center.add(UNNotificationRequest(identifier: "com.mtats.agents.daily", content: content, trigger: nil))
        }
    }
}
