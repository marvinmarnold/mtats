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
    private var listed: [ListedAgent]?, gate = ClaudeAgents.Gate(), asked = Date.distantPast

    init() { known = cache.read().flatMap { Date().timeIntervalSince1970 - $0.at < 60 ? $0 : nil } }

    var now: (contents: AgentCache.Contents?, unanswered: Bool) {
        lock.lock(); defer { lock.unlock() }
        return (known, unanswered)
    }

    /// `claude` is started when its files changed, at most every 10 s, and after five minutes anyway. With working
    /// sessions the files change all the time, and a call every 5 s alone takes more than 1% of a core.
    private func ask() -> [ListedAgent]? {
        let now = Date(), since = now.timeIntervalSince(asked)
        if since >= 10, gate.passes(ClaudeAgents.stamp(claude: claudeFolder), now: now, anyway: listed == nil && since >= 30) {
            asked = now
            let there = program("claude") ?? ClaudeAgents.find(home: home)
            listed = there == nil ? nil : ClaudeAgents.parse(claudeAnswer())
            lock.lock(); unanswered = there != nil && listed == nil; lock.unlock()
        }
        return listed
    }

    private func read() {
        // Before `claude` has answered, what the process table shows.
        if now.contents == nil {
            let source = SystemProcesses()
            keep(AgentCache.Contents(at: 0, agents: AgentList.make(listed: nil, table: source.table(), source: source)))
        }
        mtats_agent.refresh(listed: ask)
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

private struct TopModel {
    var sampler = TopSampler()
    var screen = TopScreen()
    /// When a row last changed its place, and so its number.
    var moved = Date.distantPast
    private var week = WeeklyLimit.Cache()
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

    mutating func sample(agentsToo: Bool = true) {
        let now = Date()
        sampler.sample(now: now)
        if agentsToo { agents.refresh() }
        let (contents, unanswered) = agents.now
        screen.readings = sampler.readings
        screen.notice = unanswered ? "claude did not answer" : nil
        if case .at(let percent, _) = WeeklyLimit.read(folder: store.folder, cache: &week, now: now) { screen.week = percent } else { screen.week = nil }
        guard let contents else { return }
        let before = screen.rows?.map(\.id)
        let rows = TopLayout.order(contents.agents, previous: before ?? [])
        if let before, before != rows.map(\.id) { moved = Date() }
        screen.rows = rows
        screen.stopped = contents.agents.count { !$0.live } + (contents.unrun ?? 0)
    }
}

// MARK: the terminal

private var topSaved = termios()
private var topOnScreen = false, topAway = false, topChild = pid_t()
private let topEnter = "\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l\u{1B}[2J"
private let topLeave = strdup("\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l")!

private func enterScreen() {
    var raw = topSaved
    raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
    raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
    topOnScreen = true
    tcsetattr(0, TCSANOW, &raw)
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
    // A global is made at its first use, which must not be inside a handler.
    _ = (topLeave, topOnScreen, topAway, topChild, topSaved)
    for number in [SIGHUP, SIGTERM, SIGPIPE, SIGINT, SIGQUIT] {
        signal(number) { number in
            // Ctrl-C in an opened session is that session's.
            if topAway, number == SIGINT || number == SIGQUIT { return }
            if topAway, topChild > 0 { kill(topChild, number) }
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
    // tmux refuses to attach from inside another; to move its own client it must know which one that is.
    if command.contains("attach-session") { env["TMUX"] = nil }
    let argv: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = env.map { strdup($0.key + "=" + $0.value) } + [nil]
    defer { (argv + envp).forEach { free($0) } }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let folder, FileManager.default.fileExists(atPath: folder) { posix_spawn_file_actions_addchdir_np(&actions, folder) }
    var status: Int32 = 0
    defer { topChild = 0 }
    // Nothing typed before the other program shows is meant for it.
    tcflush(0, TCIFLUSH)
    guard posix_spawn(&topChild, command[0], &actions, nil, argv, envp) == 0 else { return "could not be started" }
    while waitpid(topChild, &status, 0) < 0, errno == EINTR {}
    return status == 0 ? nil : "did not work"
}

/// The pane this process runs in: of `mtats term`, or of the person's own tmux on its usual socket.
private func tmuxPane(of pid: Int32) -> (server: [String], pane: String, session: String, socket: String)? {
    guard let path = tmuxPath else { return nil }
    let parents = Dictionary(SystemProcesses().table().map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
    for server in [[path, "-L", termSocket], [path]] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = server.dropFirst() + ["list-panes", "-a", "-F", "#{pane_pid} #{pane_id} #{session_id} #{socket_path}"]
        process.environment = environment.filter { $0.key != "TMUX" }
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { continue }
        let answer = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        var panes: [Int32: [String]] = [:]
        for line in answer.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 3).map(String.init)
            if f.count == 4, let id = Int32(f[0]) { panes[id] = f }
        }
        var at = pid, hops = 0
        while at > 1, hops < 24 {
            if let f = panes[at] { return (server, f[1], f[2], f[3]) }
            (at, hops) = (parents[at] ?? 0, hops + 1)
        }
    }
    return nil
}

private func canOpen(_ a: AgentEntry) -> Bool { a.job != nil || a.pid.flatMap { tmuxPane(of: $0) } != nil }

/// Shows the session: its pane in a tmux, or `claude attach`. Never a second copy of it.
/// Nil, or the line that says why not.
private func show(_ agent: AgentEntry) -> String? {
    if let found = agent.pid.flatMap({ tmuxPane(of: $0) }) {
        let select = found.server + ["select-window", "-t", found.pane, ";", "select-pane", "-t", found.pane, ";"]
        // Inside that tmux the client moves; from anywhere else one is attached.
        if environment["TMUX"]?.hasPrefix(found.socket + ",") == true {
            return hand(to: select + ["switch-client", "-t", found.pane]).map { "tmux \($0)." }
        }
        return hand(to: select + ["attach-session", "-t", found.session]).map { "tmux \($0)." }
    }
    if let job = agent.job {
        // The list may come from the shared file: never a word that reads as an option.
        guard isPlainID(job), let claude = program("claude") ?? ClaudeAgents.find(home: home) else { return "claude was not found." }
        return hand(to: [claude, "attach", job], folder: agent.cwd).map { "claude attach \($0)." }
    }
    let name = Bar.cut(Bar.clean(agent.name), 24)
    if agent.tool != "claude" { return "\(name) runs in a window on the Mac. Only that window can show it." }
    return "\(name) runs in a window on the Mac. Start agents in mtats term, or send one to the background with /bg, to reach them from here."
}

// MARK: the command

func top(_ arguments: [String]) {
    let interval = min(max(1, arguments.first.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } ?? 2), 3600)
    let terminal = isatty(0) == 1 && isatty(1) == 1 && !["", "dumb"].contains(environment["TERM"] ?? "")
    var model = TopModel(plain: !terminal)
    guard terminal else {
        model.sample(agentsToo: false)
        model.agents.refresh(wait: true)
        Thread.sleep(forTimeInterval: 1)
        let width = environment["COLUMNS"].flatMap(Int.init) ?? (isatty(1) == 1 ? size().width : 80)
        model.sample(agentsToo: false)
        print(TopLayout.lines(model.screen, width: min(max(20, width), 500), height: nil, now: Date()).joined(separator: "\n"))
        return
    }
    tcgetattr(0, &topSaved)
    watchSignals()
    enterScreen()
    var drawn: [String] = [], drawnSize = (width: 0, height: 0), visible = 0
    var next = Date.distantPast, messageUntil = Date.distantPast, opened = "", first = true
    while true {
        let now = Date(), area = size()
        if now >= next {
            model.sample()
            // The first figures that need two looks come sooner.
            next = now.addingTimeInterval(first ? 0.5 : interval)
            first = false
        }
        if now >= messageUntil { model.screen.message = nil }
        let lines: [String]
        (lines, visible) = TopLayout.frame(model.screen, width: area.width, height: area.height, now: now)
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
        // Arrows, function keys, the mouse and a paste are not keys, and have digits in them; on a slow link they
        // can come in pieces, so what follows at once goes with them.
        if n > 1 || bytes[0] == 27 {
            while poll(&wait, 1, 50) > 0, read(0, &bytes, bytes.count) > 0 {}
            continue
        }
        var chosen: AgentEntry?
        model.screen.message = nil
        let rows = model.screen.rows ?? []
        switch bytes[0] {
        case UInt8(ascii: "q"), 3, 4: leaveScreen(); return
        case 10, 13:
            let waiting = rows.filter { $0.state == .needsYou }, open = waiting.filter(canOpen)
            let last = open.firstIndex { $0.id == opened } ?? -1
            chosen = open.isEmpty ? waiting.first : open[(last + 1) % open.count]
            if chosen == nil { (model.screen.message, messageUntil) = ("Nobody needs you.", now.addingTimeInterval(4)) }
        case UInt8(ascii: "1")...UInt8(ascii: "9"):
            chosen = TopLayout.choice(digit: Int(bytes[0] - UInt8(ascii: "0")), rows: Array(rows.prefix(visible)), sinceMoved: Date().timeIntervalSince(model.moved))
        default: break
        }
        guard let agent = chosen else { continue }
        opened = agent.id
        let answer = show(agent)
        (model.screen.message, messageUntil) = (answer, Date().addingTimeInterval(8))
        (drawnSize, next) = ((0, 0), .distantPast)
    }
    leaveScreen()
}
