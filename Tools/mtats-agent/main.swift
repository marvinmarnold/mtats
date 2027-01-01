// SPDX-License-Identifier: MIT
// mtats-agent bar [--wrap '<command>']                      the terminal bar, for Claude Code and Antigravity
// mtats-agent setup [--yes] [--wrap] | setup --undo        points their status lines at it, and back
// mtats-agent statusline ['<your status line command>']   keeps this session's numbers, then runs yours unchanged
// mtats-agent watch [interval s] [seconds]                live sessions and their load
// mtats-agent receipt                                     one receipt for each session seen
// mtats-agent top [seconds]                                the Mac and its agents, for a phone over SSH
import AgentOpen
import AgentsCore
import Foundation

let environment = ProcessInfo.processInfo.environment
// $HOME first, so that a test can point the helper at a folder of its own.
let home = environment["HOME"] ?? NSHomeDirectory()
let store = SessionStore(folder: URL(fileURLWithPath: environment["MTATS_AGENT_DIR"]
    ?? home + "/Library/Application Support/mtats/agents"))
let arguments = Array(CommandLine.arguments.dropFirst())

/// The agent session this helper was started from: the nearest process above it that is one.
func ownSessionKey() -> String? {
    let source = SystemProcesses(), roots = AgentRoots()
    let table = Dictionary(source.table().map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    let claude = roots.claudePIDs()
    var at = getppid(), hops = 0
    while at > 1, hops < 16, let p = table[at] {
        if roots.tool(p, claudePIDs: claude, source: source) != nil { return p.key }
        (at, hops) = (p.ppid, hops + 1)
    }
    return nil
}

func statusLine() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    if let file = StatusLine.parse(input, key: ownSessionKey(), now: Date()) { store.record(file) }
    if arguments.count > 1 { wrapped(arguments[1], input: input) }
}

/// The person's own status line gets the same input, and its output goes out unchanged.
func wrapped(_ command: String, input: Data) {
    signal(SIGPIPE, SIG_IGN)
    let process = Process(), pipe = Pipe(), answer = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    process.standardInput = pipe
    process.standardOutput = answer
    guard (try? process.run()) != nil else { return }
    try? pipe.fileHandleForWriting.write(contentsOf: input)
    try? pipe.fileHandleForWriting.close()
    var output = answer.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if !output.isEmpty, output.last != 10 { output.append(10) }
    try? FileHandle.standardOutput.write(contentsOf: output)
}

let claudeFolder = Subtasks.claudeFolder(environment)
let cache = AgentCache(folder: store.folder)

/// The Antigravity process this bar was started from.
func ownAgyPID(_ table: [ProcessRecord]) -> Int32? {
    let parents = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    var at = getppid(), hops = 0
    while at > 1, hops < 16, let p = parents[at] {
        if p.name == "agy" { return at }
        (at, hops) = (p.ppid, hops + 1)
    }
    return nil
}

func bar() {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    if arguments.count > 2, arguments[1] == "--wrap" { wrapped(arguments[2], input: data) }
    var input = BarInput(data)
    let now = Date()
    var settings = BarSettings(FileManager.default.contents(atPath: home + "/.config/mtats/agent.json"))
    if environment["NO_COLOR"]?.isEmpty == false { settings.colour = false }
    if settings.links { settings.linkKey = LinkKey.load(folder: store.folder) }
    // The strip of mtats term already shows every agent.
    if environment["MTATS_TERM"] != nil || shownInTerm(input.sessionID) { settings.lines.removeAll { $0 == "agents" } }
    var here = input.sessionID, subtasks = input.subtasks, key: String?
    if input.tool == "antigravity" {
        let table = SystemProcesses().table()
        if let pid = ownAgyPID(table) {
            cache.record(agy: AgyState(input), pid: pid)
            here = table.first { $0.pid == pid }?.key ?? here
        }
    } else {
        key = ownSessionKey()
        if let path = input.transcriptPath, path.hasSuffix(".jsonl") {
            subtasks = Subtasks.running(in: URL(fileURLWithPath: String(path.dropLast(6)) + "/subagents"), now: now)
        }
    }
    if var file = StatusLine.parse(data, key: key, now: now, tool: input.tool) {
        file.subtasks = subtasks.count
        store.record(file)
    }
    // Claude's week is the same figure the panel shows, not what this session last heard.
    if input.tool == "claude" {
        var seen = WeeklyLimit.Cache()
        switch WeeklyLimit.read(folder: store.folder, cache: &seen, now: now) {
        case .at(let percent, let resets): input.weekly = Limit(percent, resetsAt: resets.timeIntervalSince1970)
        case .stale: input.weekly = nil
        case .notSetUp: break
        }
    }
    let known = cache.read()
    var agents = known.flatMap { now.timeIntervalSince1970 - $0.at < 120 ? $0.agents : nil } ?? []
    if let i = agents.firstIndex(where: { $0.id == here }) {
        agents[i].subtasks = subtasks.count
        // It is drawing its bar, so it runs now, whatever the list said a few seconds ago.
        if input.tool == "antigravity" { agents[i].state = AgyState(input).state }
    }
    // Claude Code and Antigravity both indent the status line.
    let columns = environment["COLUMNS"].flatMap { Int($0) } ?? input.width ?? 80
    let lines = Bar.lines(input: input, agents: agents, here: here, subtasks: subtasks, settings: settings,
                          width: max(10, columns - (input.tool == "claude" ? 6 : 2)), now: now)
    for line in lines { print(line) }
    fflush(stdout)
    if cache.isDue(now: now) { startRefresh() }
}

/// A second copy of this helper in its own session, holding none of the tool's pipes.
func startRefresh() {
    guard let me = Bundle.main.executablePath else { return }
    var actions: posix_spawn_file_actions_t?, attributes: posix_spawnattr_t?
    posix_spawn_file_actions_init(&actions)
    posix_spawnattr_init(&attributes)
    for fd: Int32 in 0...2 { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
    let argv: [UnsafeMutablePointer<CChar>?] = [strdup(me), strdup("refresh"), nil]
    var pid = pid_t()
    posix_spawn(&pid, me, &actions, &attributes, argv, environ)
}

/// `claude agents --json`, or nothing when there is no `claude` or it does not answer in 20 s.
func claudeAnswer() -> Data {
    (program("claude") ?? ClaudeAgents.find(home: home)).flatMap { ClaudeAgents.output(binary: $0) } ?? Data()
}

func refresh() {
    let now = Date()
    var unrun: Int?
    cache.refresh(now: now, unrun: { unrun }) {
        let source = SystemProcesses()
        let listed = ClaudeAgents.parse(claudeAnswer()), table = source.table()
        unrun = AgentList.unrun(listed: listed, table: table)
        return AgentList.make(listed: listed, table: table, source: source,
                              agy: { cache.agyState(pid: $0) }, subtasks: { Subtasks.count(session: $0, claude: claudeFolder, now: now) })
    }
}

/// Copies the helper where no build or clean-up removes it, and sets or restores the status lines.
func setup() {
    let options = Set(arguments.dropFirst())
    guard options.isSubset(of: ["--yes", "--undo", "--wrap"]) else { return usage() }
    var targets = [Setup.Target(tool: "claude", settings: claudeFolder.appendingPathComponent("settings.json"), refresh: 5)]
    let agy = URL(fileURLWithPath: home + "/.gemini/antigravity-cli")
    if FileManager.default.fileExists(atPath: agy.path) {
        targets.append(Setup.Target(tool: "antigravity", settings: agy.appendingPathComponent("settings.json"), refresh: nil))
    }
    let setup = Setup(state: store.folder)
    let installed = store.folder.deletingLastPathComponent().appendingPathComponent("bin/mtats-agent")
    let apply = options.contains("--yes")
    do {
        if options.contains("--undo") {
            for t in targets { print(try setup.undo(t)) }
            TopLink.remove(to: installed.path, places: TopLink.places(home: home))
            return
        }
        if let me = Bundle.main.executablePath, me != installed.path {
            print("helper: \(me) -> \(installed.path)")
            if apply {
                try FileManager.default.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
                // The helper loads the kit's library from its own folder, so the two go together. Both are copied
                // before either takes its place, so a full disk leaves the former pair.
                let built = URL(fileURLWithPath: me).resolvingSymlinksInPath()
                let kit = "libMTatsPluginKit.dylib", folder = installed.deletingLastPathComponent()
                let files = [(built.deletingLastPathComponent().appendingPathComponent(kit), folder.appendingPathComponent(kit)),
                             (built, installed)].map { ($0.0, $0.1, $0.1.appendingPathExtension("new\(getpid())")) }
                defer { for (_, _, next) in files { try? FileManager.default.removeItem(at: next) } }
                for (from, _, next) in files { try FileManager.default.copyItem(at: from, to: next) }
                for (_, to, next) in files {
                    guard rename(next.path, to.path) == 0 else { throw Setup.Failure(description: "could not install the helper") }
                }
            }
        }
        for t in targets { print(try setup.install(t, binary: installed.path, wrap: options.contains("--wrap"), apply: apply)) }
        print(TopLink.make(to: installed.path, path: environment["PATH"] ?? "", places: TopLink.places(home: home), apply: apply))
        if !apply { print("Nothing changed. Run `mtats-agent setup --yes` to do it.") }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
}

func usage() {
    FileHandle.standardError.write(Data(
        "usage: mtats-agent bar [--wrap command] | setup [--yes] [--wrap] | setup --undo | watch [interval] [seconds] | receipt | term | top [seconds]\n".utf8))
    exit(64)
}

func watch() {
    let interval = max(1, arguments.count > 1 ? Double(arguments[1]) ?? 5 : 5)
    let end = arguments.count > 2 ? Date().addingTimeInterval(Double(arguments[2]) ?? 0) : .distantFuture
    let tracker = AgentTracker()
    tracker.sessionIDs = {
        Dictionary(store.files().compactMap { f in f.reading.key.map { ($0, f.reading.sessionID) } }, uniquingKeysWith: { _, b in b })
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    while true {
        let snapshot = tracker.sample()
        store.record(snapshot)
        let reporting = Set(store.files().compactMap(\.reading.key))
        // Over 2% of one core is taken as busy. An idle prompt stays under it.
        let busy = 2 / Double(ProcessInfo.processInfo.activeProcessorCount)
        if snapshot.sessions.contains(where: { !reporting.contains($0.key) && ($0.cpuPercent ?? 0) > busy }) {
            store.append(UsageReading(at: Date().timeIntervalSince1970, sessionID: "", unmetered: true))
        }
        let live = snapshot.sessions.filter { !$0.ended }
        print("\(Date().formatted(date: .omitted, time: .standard))  \(live.count) sessions, \(live.reduce(0) { $0 + $1.processes }) processes, "
            + String(format: "other processes %.1f s CPU", snapshot.notAttributedMs / 1000))
        for s in snapshot.sessions {
            let load = s.cpuPercent.map { String(format: "%5.1f%%", $0) } ?? "    ? "
            print("  \(s.folder.padding(toLength: 22, withPad: " ", startingAt: 0)) \(s.tool)  CPU \(load) of the Mac, "
                + "\(Receipt.time(s.cpuMs / 1000)) in all  \(Receipt.bytes(s.footprint))  \(s.processes) processes"
                + (s.ended ? "  ended" : "") + (reporting.contains(s.key) ? "" : "  no status line"))
        }
        if Date() >= end { return }
        Thread.sleep(forTimeInterval: interval)
    }
}

func receipt() {
    let readings = store.readings()
    let shares = LimitShare.split(readings)
    for r in ReceiptBuilder.receipts(load: store.loadRecords(), files: store.files(), readings: readings, shares: shares) {
        print(r.text)
    }
    let measured = readings.contains { $0.weeklyPercent != nil }
    print("other use of the weekly limit: " + (measured ? String(format: "%.1f points", shares.other) : "not known"))
}

switch arguments.first {
case "bar": bar()
case "term": term(Array(arguments.dropFirst()))
case "top": top(Array(arguments.dropFirst()))
case "refresh": refresh()
case "setup": setup()
case "statusline": statusLine()
case "watch": watch()
case "receipt": receipt()
default: usage()
}
