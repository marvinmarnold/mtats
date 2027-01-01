// SPDX-License-Identifier: MIT
// mtats-agent top [seconds]   the Mac and its agents on one screen, made for a phone over SSH.
// A digit or Enter opens a session; q leaves. Without a terminal it prints one plain snapshot.
import AgentsCore
import Foundation

// MARK: the list of agents

/// Asks for the list off the screen's thread, so that a slow `claude` never holds the keys.
private final class TopAgents: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.mtats.top", qos: .utility), lock = NSLock()
    private var busy = false, unanswered = false, known: AgentCache.Contents?
    // Of the queue alone.
    private var listed: [ListedAgent]?, seen: [String] = [], asked = Date.distantPast

    init() { known = cache.read().flatMap { Date().timeIntervalSince1970 - $0.at < 60 ? $0 : nil } }

    var now: (contents: AgentCache.Contents?, unanswered: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (known, unanswered)
    }

    /// `claude` is started when its files changed, at most every 10 s, and after five minutes anyway. With working
    /// sessions the files change all the time, and a call every 5 s alone takes more than 1% of a core.
    private func collect(_ now: Date) -> (agents: [AgentEntry], unrun: Int) {
        let stamp = ClaudeAgents.stamp(claude: claudeFolder), since = now.timeIntervalSince(asked)
        if (stamp != seen && since >= 10) || since >= 300 || (listed == nil && since >= 30) {
            (seen, asked) = (stamp, now)
            let there = program("claude") ?? ClaudeAgents.find(home: home)
            listed = there == nil ? nil : ClaudeAgents.parse(claudeAnswer())
            lock.lock(); unanswered = there != nil && listed == nil; lock.unlock()
        }
        let source = SystemProcesses(), table = source.table()
        let agents = AgentList.make(listed: listed, table: table, source: source,
                                    agy: { cache.agyState(pid: $0) }, subtasks: { Subtasks.count(session: $0, claude: claudeFolder, now: now) })
        return (agents, AgentList.unrun(listed: listed, table: table))
    }

    private func read() {
        let now = Date()
        // Before `claude` has answered, what the process table shows.
        if self.now.contents == nil {
            let source = SystemProcesses()
            keep(AgentCache.Contents(at: 0, agents: AgentList.make(listed: nil, table: source.table(), source: source)))
        }
        var unrun = 0
        cache.refresh(now: now, unrun: { unrun }) {
            let found = collect(now)
            unrun = found.unrun
            return found.agents
        }
        if let contents = cache.read() { keep(contents) }
    }

    private func keep(_ contents: AgentCache.Contents) {
        lock.lock(); known = contents; lock.unlock()
    }

    /// Starts a new reading when one is due and none runs.
    func refresh(wait: Bool = false) {
        if wait { return queue.sync { read() } }
        lock.lock()
        let start = !busy && cache.isDue(now: Date())
        if start { busy = true }
        lock.unlock()
        if start { queue.async { [self] in read(); lock.lock(); busy = false; lock.unlock() } }
    }
}

// MARK: what is shown

private struct TopSession {
    var items: [TermItem] = []
    var book: [String: TermSlot] = [:]
    var entries: [String: AgentEntry] = [:]
    private var windows: [TermWindow] = []
    private var read = 0.0

    /// The same numbers and windows as in `mtats term`, when that runs.
    mutating func update(_ contents: AgentCache.Contents, table: [ProcessRecord]) {
        let shared = readNow()
        if contents.at != read { windows = shared == nil ? [] : termWindows().all; read = contents.at }
        let live = contents.agents.filter(\.live)
        entries = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let parents = Dictionary(table.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
        let merged = Term.merge(agents: live.map(TermAgent.init), windows: windows) { parents[$0] }
            .filter { entries[$0.key] != nil || $0.tool != "shell" }
        (items, book) = Term.number(merged, book: book.merging(shared?.book ?? [:]) { _, term in term }, now: Date().timeIntervalSince1970)
    }

    /// CPU time and memory of each session with all it started.
    func load(table: [ProcessRecord], source: SystemProcesses) -> [String: (ms: Double, bytes: UInt64)] {
        let children = Dictionary(grouping: table, by: \.ppid)
        return entries.compactMapValues { entry in
            guard let pid = entry.pid else { return nil }
            var left = [pid], seen: Set<Int32> = [], ms = 0.0, bytes: UInt64 = 0
            while let next = left.popLast() {
                guard seen.insert(next).inserted else { continue }
                if let usage = source.usage(next) { ms += usage.ownMs; bytes += usage.footprint }
                left += (children[next] ?? []).map(\.pid)
            }
            return (ms, bytes)
        }
    }
}

private struct TopModel {
    var sampler = TopSampler()
    var session = TopSession()
    var screen = TopScreen()
    private var week = WeeklyLimit.Cache()
    private var earlier: (at: Date, ms: [String: Double]) = (.distantPast, [:])
    private var loads: [String: (cpu: Double?, bytes: UInt64)] = [:]
    let agents = TopAgents()

    init(plain: Bool) {
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, 255)
        screen.host = String(cString: name).components(separatedBy: ".")[0]
        let locale = ["LC_ALL", "LC_CTYPE", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty }
        screen.ascii = plain || locale == "C" || locale == "POSIX"
        screen.plain = plain
        screen.colour = BarSettings(FileManager.default.contents(atPath: home + "/.config/mtats/agent.json")).colour
            && environment["NO_COLOR"]?.isEmpty != false
    }

    mutating func sample(wide: Bool, agentsToo: Bool = true) {
        let now = Date()
        sampler.sample(now: now)
        if agentsToo { agents.refresh() }
        let (contents, unanswered) = agents.now
        screen.readings = sampler.readings
        screen.notice = unanswered ? "claude did not answer" : nil
        switch WeeklyLimit.read(folder: store.folder, cache: &week, now: now) {
        case .at(let percent, let resets): (screen.week, screen.weekResets) = (percent, resets)
        default: (screen.week, screen.weekResets) = (nil, nil)
        }
        guard let contents else { return }
        let source = SystemProcesses(), table = source.table()
        session.update(contents, table: table)
        if wide, now.timeIntervalSince(earlier.at) >= 1 {
            let next = session.load(table: table, source: source)
            loads = Dictionary(uniqueKeysWithValues: next.map { key, load in
                let cpu = earlier.ms[key].map { BusyApps.percent(cpuMs: load.ms - $0, overMs: now.timeIntervalSince(earlier.at) * 1000) }
                return (key, (cpu, load.bytes))
            })
            earlier = (now, next.mapValues(\.ms))
        }
        screen.stopped = contents.agents.count { !$0.live } + (contents.unrun ?? 0)
        screen.rows = session.items.map { item in
            let entry = session.entries[item.key]
            return TopRow(number: item.number, name: item.name, folder: item.folder, tool: item.tool, state: item.state,
                          waitingFor: entry?.waitingFor, subtasks: item.subtasks, started: item.started,
                          cpu: loads[item.key]?.cpu, memory: loads[item.key]?.bytes)
        }
    }
}

// MARK: the terminal

private var topSaved = termios()
private var topOnScreen = false, topAway = false
private let topEnter = "\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l\u{1B}[2J"
private let topLeave = strdup("\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l")!

private func enterScreen() {
    var raw = topSaved
    raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
    raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
    tcsetattr(0, TCSANOW, &raw)
    topOnScreen = true
    send(topEnter)
}

/// Safe in a signal handler: `write` and `tcsetattr` only.
private func leaveScreen() {
    guard topOnScreen else { return }
    topOnScreen = false
    _ = write(1, topLeave, strlen(topLeave))
    tcsetattr(0, TCSANOW, &topSaved)
}

/// A connection that is gone takes the helper with it.
private func send(_ text: String) {
    var bytes = Array(text.utf8)[...]
    while !bytes.isEmpty {
        let n = bytes.withUnsafeBytes { write(1, $0.baseAddress, $0.count) }
        if n < 0, errno == EINTR { continue }
        if n <= 0 { leaveScreen(); exit(0) }
        bytes = bytes.dropFirst(n)
    }
}

private func watchSignals() {
    for number in [SIGHUP, SIGTERM, SIGPIPE, SIGINT, SIGQUIT] {
        signal(number) { number in
            // Ctrl-C in an opened session is that session's.
            if topAway, number == SIGINT || number == SIGQUIT { return }
            leaveScreen()
            _exit(0)
        }
    }
    // After an error too: the terminal first, then the crash as it was.
    for number in [SIGILL, SIGTRAP, SIGABRT, SIGSEGV, SIGBUS] {
        signal(number) { number in
            leaveScreen()
            signal(number, SIG_DFL)
            raise(number)
        }
    }
    signal(SIGWINCH) { _ in }
    atexit { leaveScreen() }
}

private func size() -> (width: Int, height: Int) {
    var size = winsize()
    _ = ioctl(1, UInt(TIOCGWINSZ), &size)
    return (size.ws_col > 0 ? Int(size.ws_col) : 80, size.ws_row > 0 ? Int(size.ws_row) : 24)
}

// MARK: going there

/// Gives the terminal to a program and takes it back. Nil, or why it did not work.
private func hand(to command: [String], folder: String? = nil) -> String? {
    leaveScreen()
    topAway = true
    defer { topAway = false; enterScreen(); tcflush(0, TCIFLUSH) }
    var env = environment
    env["TMUX"] = nil
    let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0.key + "=" + $0.value) } + [nil]
    defer { (argv + envp).forEach { free($0) } }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let folder, FileManager.default.fileExists(atPath: folder) { posix_spawn_file_actions_addchdir_np(&actions, folder) }
    var pid = pid_t(), status: Int32 = 0
    guard posix_spawn(&pid, command[0], &actions, nil, argv, envp) == 0 else { return "could not be started" }
    while waitpid(pid, &status, 0) < 0, errno == EINTR {}
    return status == 0 ? nil : "did not work"
}

/// The person's own tmux, on its usual socket: the pane this process runs in.
private func ownPane(of pid: Int32) -> (pane: String, session: String, socket: String)? {
    guard let path = tmuxPath else { return nil }
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = ["list-panes", "-a", "-F", "#{pane_pid} #{pane_id} #{session_id} #{socket_path}"]
    process.environment = environment.filter { $0.key != "TMUX" }
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let answer = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    var panes: [Int32: (String, String, String)] = [:]
    for line in answer.split(separator: "\n") {
        let f = line.split(separator: " ", maxSplits: 3).map(String.init)
        if f.count == 4, let id = Int32(f[0]) { panes[id] = (f[1], f[2], f[3]) }
    }
    let parents = Dictionary(SystemProcesses().table().map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
    var at = pid, hops = 0
    while at > 1, hops < 24 {
        if let found = panes[at] { return found }
        (at, hops) = (parents[at] ?? 0, hops + 1)
    }
    return nil
}

private func canOpen(_ item: TermItem, _ pid: Int32?) -> Bool { !item.elsewhere || pid.flatMap { ownPane(of: $0) } != nil }

/// Shows the session: its window, `claude attach`, or a pane of the person's tmux. Never a second copy of it.
/// Nil, or the line that says why not.
private func show(_ item: TermItem, pid: Int32?) -> String? {
    let inside = environment["MTATS_TERM"] != nil
    if let window = item.window, let path = tmuxPath {
        tmux(["select-window", "-t", window])
        if inside { return nil }
        let conf = store.folder.appendingPathComponent("term.conf").path
        return hand(to: [path, "-u", "-L", termSocket, "-f", conf, "attach-session", "-t", "=mtats"]).map { "tmux \($0)." }
    }
    if let job = item.job {
        guard let claude = program("claude") ?? ClaudeAgents.find(home: home) else { return "claude was not found." }
        return hand(to: [claude, "attach", job], folder: item.cwd).map { "claude attach \($0)." }
    }
    if let path = tmuxPath, let pid, let own = ownPane(of: pid) {
        let select = [path, "select-window", "-t", own.pane, ";", "select-pane", "-t", own.pane, ";"]
        // Inside that tmux the client moves; from anywhere else one is attached.
        if environment["TMUX"]?.hasPrefix(own.socket + ",") == true {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = Array(select.dropFirst()) + ["switch-client", "-t", own.pane]
            try? process.run()
            process.waitUntilExit()
            return nil
        }
        return hand(to: select + ["attach-session", "-t", own.session]).map { "tmux \($0)." }
    }
    let name = Bar.cut(Bar.clean(item.name), 24)
    if item.tool != "claude" { return "\(name) runs in a window on the Mac. Only that window can show it." }
    return "\(name) runs in a window on the Mac. Start agents in mtats term, or send one to the background with /bg, to reach them from here."
}

// MARK: the command

func top(_ arguments: [String]) {
    let interval = max(1, arguments.first.flatMap(Double.init) ?? 2)
    let terminal = isatty(0) == 1 && isatty(1) == 1 && !["", "dumb"].contains(environment["TERM"] ?? "")
    var model = TopModel(plain: !terminal)
    guard terminal else {
        model.sample(wide: true, agentsToo: false)
        model.agents.refresh(wait: true)
        Thread.sleep(forTimeInterval: 1)
        let width = environment["COLUMNS"].flatMap(Int.init) ?? (isatty(1) == 1 ? size().width : 80)
        model.sample(wide: true, agentsToo: false)
        print(TopLayout.lines(model.screen, width: max(20, width), height: nil, now: Date()).joined(separator: "\n"))
        return
    }
    tcgetattr(0, &topSaved)
    watchSignals()
    enterScreen()
    var drawn: [String] = [], drawnSize = (width: 0, height: 0)
    var next = Date.distantPast, messageUntil = Date.distantPast, opened = 0, first = true
    while true {
        let now = Date(), area = size()
        if now >= next {
            model.sample(wide: area.width >= 90)
            // The first figures that need two looks come sooner.
            next = now.addingTimeInterval(first ? 0.5 : interval)
            first = false
        }
        if now >= messageUntil { model.screen.message = nil }
        let lines = TopLayout.lines(model.screen, width: area.width, height: area.height, now: now)
        var out = ""
        if area != drawnSize { (out, drawn, drawnSize) = ("\u{1B}[2J", [], area) }
        // Only lines that changed are sent.
        for row in 0..<max(lines.count, drawn.count) {
            let line = row < lines.count ? lines[row] : ""
            // Cleared first: clearing after a full line would take its last column.
            if row >= drawn.count || drawn[row] != line { out += "\u{1B}[\(row + 1);1H\u{1B}[K\(line)" }
        }
        drawn = lines
        if !out.isEmpty { send(out) }

        var wait = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
        let ready = poll(&wait, 1, Int32(max(0, next.timeIntervalSinceNow) * 1000) + 1)
        if ready <= 0 { continue } // the time is up, or the size changed
        var bytes = [UInt8](repeating: 0, count: 64)
        let n = read(0, &bytes, bytes.count)
        if n < 0, errno == EINTR { continue }
        if n <= 0 { break } // the connection is gone
        // Arrows, function keys and the mouse send escape sequences, which have digits in them.
        if bytes[0] == 27 { continue }
        var chosen: TermItem?
        model.screen.message = nil
        switch bytes[0] {
        case UInt8(ascii: "q"), 3, 4: leaveScreen(); return
        case 10, 13:
            let waiting = model.session.items.filter { $0.state == .needsYou }
            let open = waiting.filter { canOpen($0, model.session.entries[$0.key]?.pid) }
            chosen = open.first { $0.number > opened } ?? open.first ?? waiting.first
            if chosen == nil { (model.screen.message, messageUntil) = ("Nobody needs you.", now.addingTimeInterval(4)) }
        case UInt8(ascii: "1")...UInt8(ascii: "9"):
            chosen = model.session.items.first { $0.number == Int(bytes[0] - UInt8(ascii: "0")) }
        default: break
        }
        guard let item = chosen else { continue }
        opened = item.number
        let answer = show(item, pid: model.session.entries[item.key]?.pid)
        (model.screen.message, messageUntil) = (answer, Date().addingTimeInterval(8))
        (drawnSize, next) = ((0, 0), .distantPast)
    }
    leaveScreen()
}
