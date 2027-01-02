// SPDX-License-Identifier: MIT
import AgentOpen
import AgentsCore
import Foundation
import MTatsPluginKit
import UserNotifications

/// Counts on a queue of its own and posts the result to the host as it lands (ADR-0013). Nothing runs that a call did not start, so a widget that is off, or a display that is asleep, costs nothing.
public final class AgentsWidget: MTatsWidget {
    public let id = "agents"
    public let displayName = "mAgents"
    public let icon: String? = "terminal"

    /// Seconds between two counts of the process table, and between two runs of `claude`.
    static let scanEvery = 5.0, askEvery = 30.0, askEveryLowPower = 120.0

    private let gather: (_ ask: Bool, _ context: SampleContext) -> Reading
    private let start: (@escaping () -> Void) -> Void
    private var scanned: Date?, asked: Date?
    private var busy = false, shown = false

    public convenience init() {
        let queue = DispatchQueue(label: "com.mtats.agents", qos: .utility)
        // Subtasks show in the panel alone: closed, they are counted again only every 30 seconds.
        var counts: [String: Int] = [:], counted = Date.distantPast
        let census = AgentCensus(subtasks: { id in
            let count = counts[id] ?? Subtasks.count(session: id)
            counts[id] = count
            return count
        })
        var listed: [ListedAgent]?
        var weekly = WeeklyLimit.Cache()
        var score = TokenScore.Cache()
        var files = OtherLimit.Cache()
        var others: [OtherLimit] = []
        var gate = ClaudeAgents.Gate()
        var daily = DailySummary()
        var history = Insights.Cache(), insights: [Insight] = []
        self.init(gather: { ask, context in
            // Other tools' limits show in the panel alone, so their files are read only then.
            if context.panelOpen || context.reason == .panelOpened { others = OtherLimit.read(cache: &files) }
            if context.panelOpen || context.now.timeIntervalSince(counted) >= 29.5 { (counts, counted) = ([:], context.now) }
            // An opened panel and a list not had yet are asked for whatever the files say. So is a change in who waits, which is looked for at every count, except in Low Power Mode.
            let waiting = context.lowPower ? nil : ClaudeAgents.waiting()
            let ask = gate.asks(due: ask, waiting: waiting.map { Set($0.keys) }, stamp: ClaudeAgents.stamp(), at: context.now,
                                anyway: context.reason == .panelOpened || listed == nil)
            AgentsWidget.refresh(&listed, ask: ask, binary: ClaudeAgents.find()) { ClaudeAgents.list(binary: $0) }
            let summary = census.count(listed: listed)
            let notes = summary.agents.filter { !$0.live }.compactMap { a in a.job.flatMap { job in JobNote.read(job: job).map { (a.id, $0) } } }
            let names = Dictionary(summary.agents.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let today = TokenScore.count(cache: &score, context: context, names: listed == nil ? nil : names, now: Date())
            // The older files are read as the panel opens, and not again while it stays open.
            if context.reason == .panelOpened { insights = Insights.read(folder: WeeklyLimit.folder, cache: &history, now: context.now) }
            let shownIDs = context.panelOpen || context.reason == .panelOpened ? summary.agents.map(\.id) : []
            // Sessions of today's turns that no list holds any more, by project.
            let open = Set(summary.agents.filter(\.live).map(\.id))
            let ended = Dictionary(score.tally.sessions.filter { !open.contains($0.key) }.map { ($0.value.project, 1) }, uniquingKeysWith: +)
            return AgentsWidget.reading(summary, weekly: WeeklyLimit.read(cache: &weekly, now: Date()),
                                        notes: Dictionary(notes, uniquingKeysWith: { a, _ in a }),
                                        score: today.score, board: today.board, waiting: waiting ?? [:], others: others,
                                        safe: Set(shownIDs.filter { CloseVerdict.isSafe($0, now: Date()) }),
                                        yesterday: daily.check(now: Date(), notify: AgentsWidget.post), insights: insights,
                                        goal: Goal.read(), ended: ended)
        }, start: { job in queue.async(execute: job) })
    }

    init(gather: @escaping (Bool, SampleContext) -> Reading, start: @escaping (@escaping () -> Void) -> Void) {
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
                guard let reading = self?.gather(ask, context) else { return }
                Self.onMain {
                    guard let self else { return }
                    (self.busy, self.shown) = (false, true)
                    NotificationCenter.default.post(name: Notification.Name("com.mtats.landed"), object: self, userInfo: ["reading": reading])
                }
            }
        }
        return shown ? nil : Reading(lines: [], rows: [Row("", "Looking for agents…")])
    }

    private static func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    static func reading(_ summary: AgentSummary, weekly: WeeklyLimit, notes: [String: JobNote] = [:], score: Int? = nil,
                        board: ScoreBoard? = nil, waiting: [String: Double?] = [:], others: [OtherLimit] = [],
                        safe: Set<String> = [], yesterday: [DailySummary.Project] = [],
                        insights: [Insight] = [], now: Date = Date(), hype: Bool = UserDefaults.standard.bool(forKey: "hypeMode"),
                        goal: Goal? = nil, ended: [String: Int] = [:]) -> Reading {
        let totals = AgentList.totals(summary.agents)
        var lines: [Line] = []
        // With nothing to count the item keeps its symbol alone: no item of the app is ever hidden.
        if totals.live > 0 {
            // Three bare numbers: agents, the week used, today's token score. The panel has the words.
            var text = "\(totals.live)"
            if case .at(let percent, _) = weekly { text += String(format: " · %.0f%%", percent) }
            if let score { text += " · " + TokenScore.short(score) }
            // Somebody waits: in front, a mark with how many, which the host colours and says in words.
            if totals.waiting > 0 { text = "● \(totals.waiting)  " + text }
            lines = [Line(text)]
        }
        // With more than one tool the head says how many of each.
        let tools = Dictionary(grouping: summary.agents.filter(\.live), by: \.toolName).sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
        var head = totals.headline
        if tools.count > 1 {
            let each = tools.map { "\($0.value.count) \($0.key)" }.joined(separator: ", ")
            head = head.replacingOccurrences(of: "\(totals.live) agents", with: "\(totals.live) agents (\(each))")
        }
        var top = [head, AgentList.idleWords(summary.agents), totals.stoppedWords].compactMap { $0 }.joined(separator: " · ")
        let safe = Set(summary.agents.filter { $0.live && $0.state == .idle && safe.contains($0.id) }.map(\.id))
        // Said in the head only where it stays one line of the panel.
        if !safe.isEmpty, top.count <= 24 { top += " · \(safe.count) safe to close" }
        // Hype mode (a Settings switch): an emoji and a caption of our own after the words. Off, the words stay as they are.
        func say(_ words: String, _ extra: String) -> String { hype ? words + " " + extra : words }
        var rows = [Row("", say(top, totals.live > 0 ? "🔥 the robots are clocked in" : "💤 the robots are napping"))]
        // The goal stands first, then what to do next and a line for each thread. With none set, one quiet row.
        if let goal {
            if goal.goal.isEmpty {
                rows.append(Row("Goal", "none. In Claude Code: /mtats goal <sentence>"))
            } else {
                let next = goal.next(summary.agents).map { [Row("Next", $0)] } ?? []
                rows.insert(contentsOf: [Row("Goal", goal.goal)] + next + goal.threads(summary.agents, ended: ended).map { Row($0.folder, $0.words) }, at: 0)
            }
        }
        // The host draws 64 rows at most; the lines about the week must be among them.
        let shown = summary.agents.prefix(40)
        // A heading where the state changes, in the list's own order, so one over each group.
        let headings = [("Needs you", "🙋 your cue"), ("Working", "🛠️ tiny hands, big plans"), ("Running", "🏃 somewhere, presumably"), ("Idle", "🛋️ couch committee")]
        var above: AgentState?
        for a in shown where a.live {
            if a.state != above {
                let (words, extra) = headings[a.state.rawValue]
                rows.append(Row("", say(words, extra)))
                above = a.state
            }
            var parts = [safe.contains(a.id) ? "Safe to close" : a.words]
            // How long it has waited, where its file says; else, as for the others, how long it has run.
            let since = a.state == .needsYou ? waiting[a.id] ?? nil : nil
            if let since { parts.append("waiting " + age(now.timeIntervalSince1970 - since)) }
            parts.append(a.toolName)
            if a.subtasks > 0 { parts.append("\(a.subtasks) subtask" + (a.subtasks == 1 ? "" : "s")) }
            parts.append(a.folder)
            if since == nil, let started = a.started { parts.append(age(now.timeIntervalSince1970 - started)) }
            if let by = a.startedBy { parts.append("started by " + by) }
            rows.append(Row(a.name, parts.joined(separator: " · "), link: AgentLink.url(a.id)))
        }
        // These wait, but not for the person now: a group of their own, never counted in the bar.
        let stopped = shown.filter { !$0.live }
        if !stopped.isEmpty { rows.append(Row("", "Stopped, waiting for an answer")) }
        rows += stopped.map { a in
            let since = notes[a.id]?.updated?.timeIntervalSince1970 ?? a.started
            let parts = ["stopped", a.toolName, since.map { age(now.timeIntervalSince1970 - $0) }, notes[a.id]?.needs ?? a.folder]
            return Row(a.name, parts.compactMap { $0 }.joined(separator: " · "), link: AgentLink.url(a.id))
        }
        if summary.agents.count > 40 { rows.append(Row("", "And \(summary.agents.count - 40) more.")) }
        if let busiest = summary.busiest { rows.append(Row("Busiest", busiest)) }
        switch weekly {
        case .notSetUp: break // No release has the helper yet, so nothing asks for it.
        case .stale: rows.append(Row("", "Weekly limit: a new week. It shows after the next reply in Claude Code."))
        case .at(let percent, let resets):
            var used = String(format: "%.0f%%", percent)
            if let exhausts = weekly.exhaustsAt(now: now) {
                // The host colours the percent in the bar by "runs short".
                used += ", runs short " + exhausts.formatted(.dateTime.weekday(.abbreviated).hour())
            }
            // The host draws a tick on the bar where these words say (PanelLayout.mark), and colours it by the pace.
            var pace: [Row] = []
            if let mark = onTrack(resets, now: now) {
                used += String(format: ", on track %.0f%%", mark * 100)
                pace = [Row("", say(String(format: "%.0f%% used, %.0f%% of the week gone", percent, mark * 100), "🧮 the week is doing math"))]
            }
            rows.append(Row("Claude week", used, fraction: percent / 100))
            rows += pace + [Row("Resets", resets.formatted(.dateTime.weekday(.abbreviated).hour().minute()))]
        }
        let scores = (board?.rows ?? []).map { $0.label == "Token score" ? Row($0.label, say($0.value, "🌱 points are sprouting")) : $0 }
        rows += OtherLimit.rows(others, now: now) + scores
        // A headed list: its note ends it, and needs the full stop to be read as a note.
        if !yesterday.isEmpty {
            rows.append(Row("", "Yesterday by project"))
            rows += yesterday.prefix(5).map { Row($0.name, "\(DailySummary.percent($0.share)) · \(DailySummary.count($0.tokens)) tokens") }
            rows.append(Row("", "A cached token weighs less. Claude Code only."))
        }
        if !insights.isEmpty {
            rows.append(Row("", "Insights"))
            rows += insights.map { Row($0.label, $0.value) }
            rows.append(Row("", "Last 14 days of Claude Code. Costs are estimates at list prices, not a bill; harder work may just cost more."))
        }
        return Reading(lines: lines, severity: totals.waiting > 0 ? .warning : .normal, rows: rows)
    }

    private static var askedOn = ""

    /// One notification. macOS asks the person for permission the first time one is due, never before.
    private static func post(_ text: String) -> DailySummary.Delivery {
        // Not from a test or the smoke copy, which must not put a question on the screen.
        guard let id = Bundle.main.bundleIdentifier, !id.hasSuffix(".smoke"), Bundle.main.bundleURL.pathExtension == "app" else { return .accepted }
        let center = UNUserNotificationCenter.current(), done = DispatchSemaphore(value: 0)
        var result = DailySummary.Delivery.open
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .denied:
                result = .denied
                done.signal()
            case .notDetermined:
                // Asked once a day; the answer is looked for at the next checks.
                let today = TokenScore.day(Date(), TokenScore.days)
                if askedOn != today { center.requestAuthorization(options: .alert) { _, _ in } }
                askedOn = today
                done.signal()
            default:
                let content = UNMutableNotificationContent()
                content.body = text
                center.add(UNNotificationRequest(identifier: "com.mtats.agents.daily", content: content, trigger: nil)) { error in
                    if error == nil { result = .accepted }
                    done.signal()
                }
            }
        }
        // This runs on the gathering queue, never the main one.
        // Read only once signalled: a callback that comes later may still be writing it.
        return done.wait(timeout: .now() + 5) == .success ? result : .open
    }

    /// The share of the week gone by, which is the use at a steady pace; nil once the reset is past.
    static func onTrack(_ resets: Date, now: Date) -> Double? {
        let week = 7 * 86400.0, left = resets.timeIntervalSince(now)
        return left > 0 ? min(max((week - left) / week, 0), 1) : nil
    }

    /// Time since the start, in one unit.
    static func age(_ seconds: Double) -> String {
        let s = Int(min(max(seconds, 0), 1e9))
        return s >= 86400 ? "\(s / 86400)d" : s >= 3600 ? "\(s / 3600)h" : "\(max(1, s / 60))m"
    }
}
