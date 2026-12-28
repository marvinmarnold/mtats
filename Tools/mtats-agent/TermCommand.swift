// SPDX-License-Identifier: MIT
// mtats-agent term             one terminal for every agent on this Mac
// mtats-agent term quit [--force]   ends it; background sessions keep running
// term draw | home | go <n|next> | list | new     what tmux itself runs for it
import AgentsCore
import Foundation

private let session = "mtats"
private let separator = "|:|"

func term(_ arguments: [String]) {
    switch arguments.first {
    case nil: termStart()
    case "draw": termDraw()
    case "home": termHome()
    case "go": termGo(arguments.count > 1 ? arguments[1] : "")
    case "list": termList()
    case "new": termNew()
    case "quit": termQuit(force: arguments.contains("--force"))
    default: usage()
    }
}

private func complain(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

private func termStart() {
    guard let path = tmuxPath else {
        complain("mtats term needs tmux: install it with `brew install tmux` or `nix profile install nixpkgs#tmux`, or set MTATS_TMUX to it.")
    }
    if environment["MTATS_TERM"] != nil, environment["TMUX"]?.contains("/\(termSocket),") == true { complain("You are already in mtats term.") }
    let conf = store.folder.appendingPathComponent("term.conf")
    do {
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try termConfiguration(termSettings).write(to: conf, atomically: true, encoding: .utf8)
    } catch { complain("mtats term could not write its settings: \(error.localizedDescription)") }
    unsetenv("TMUX")
    setenv("MTATS_TERM", "1", 1)
    var size = winsize()
    _ = ioctl(0, UInt(TIOCGWINSZ), &size)
    if tmux(["has-session", "-t", "=" + session]) == nil {
        guard tmux(["new-session", "-d", "-s", session, "-x", "\(max(size.ws_col, 20))", "-y", "\(max(size.ws_row, 5))",
                    "-n", "home", "/usr/bin/env", termHelper, "term", "home"]) != nil else {
            complain("mtats term could not start \(path). It needs tmux 3.4 or newer.")
        }
        tmux(["set-option", "-w", "-t", session + ":0", "@home", "1"])
    } else {
        tmux(["source-file", conf.path])
        if tmux(["list-windows", "-t", session, "-F", "#{@home}"])?.contains("1") != true {
            tmux(["new-window", "-d", "-t", session, "-n", "home", "/usr/bin/env", termHelper, "term", "home"])
            tmux(["set-option", "-w", "-t", session + ":home", "@home", "1"])
        }
    }
    termDraw(width: Int(size.ws_col))
    let words = [path, "-u", "-L", termSocket, "-f", conf.path, "attach-session", "-t", "=" + session]
    let argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    execv(path, argv)
    complain("mtats term could not start \(path).")
}

// MARK: what is there

private func windows() -> (all: [TermWindow], current: String?) {
    let fields = ["window_id", "window_index", "pane_pid", "@tool", "window_name", "pane_current_path", "@job", "@started",
                  "window_bell_flag", "window_active", "@home"]
    let answer = tmux(["list-windows", "-t", session, "-F", fields.map { "#{\($0)}" }.joined(separator: separator)]) ?? ""
    var out: [TermWindow] = [], current: String?
    for line in answer.split(separator: "\n") {
        let f = line.components(separatedBy: separator)
        guard f.count == fields.count else { continue }
        if f[9] == "1" { current = f[0] }
        if f[10] == "1" { continue }
        out.append(TermWindow(id: f[0], index: Int(f[1]) ?? 0, pid: Int32(f[2]) ?? 0, tool: f[3].isEmpty ? "shell" : f[3], name: f[4],
                              cwd: f[5], job: f[6].isEmpty ? nil : f[6], started: Double(f[7]) ?? 0, bell: f[8] == "1"))
    }
    return (out, current)
}

private func agents(_ table: [ProcessRecord]) -> [TermAgent] {
    let source = SystemProcesses()
    return (cache.read()?.agents ?? []).map { e in
        var a = TermAgent(tool: e.tool == "antigravity" ? "agy" : e.tool, key: e.id, name: e.name, cwd: e.cwd, job: e.job, pid: e.pid,
                          started: e.started ?? 0, state: e.state, subtasks: e.subtasks)
        a.stopped = !e.live
        // Antigravity is known by its process, which also says where it is and since when.
        if e.tool == "antigravity", let pid = Int32(e.id.dropFirst(4)), let p = table.first(where: { $0.pid == pid }) {
            (a.pid, a.cwd, a.started) = (pid, source.workingDirectory(pid), Double(p.start) / 1e6)
        }
        return a
    }
}

private struct TermNow: Codable {
    var items: [TermItem]
    var book: [String: TermSlot]
    var width: Int
}

private var nowFile: URL { store.folder.appendingPathComponent("term.json") }
private func readNow() -> TermNow? {
    (try? Data(contentsOf: nowFile)).flatMap { try? JSONDecoder().decode(TermNow.self, from: $0) }
}

/// Reads everything once, numbers it and gives tmux the strip and the number keys. One process at a time.
@discardableResult
private func termDraw(width known: Int = 0) -> [TermItem] {
    let lock = open(store.folder.appendingPathComponent("term.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX) == 0 else { return [] }
    defer { close(lock) }
    if cache.isDue(now: Date()) { refresh() }
    let table = SystemProcesses().table()
    let parents = Dictionary(table.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })
    let (shownWindows, current) = windows(), before = readNow()
    let merged = Term.merge(agents: agents(table), windows: shownWindows) { parents[$0] }
    let (items, book) = Term.number(merged, book: before?.book ?? [:], now: Date().timeIntervalSince1970)
    let clients = (tmux(["list-clients", "-F", "#{client_width}"]) ?? "").split(separator: "\n").compactMap { Int($0) }
    let width = clients.min() ?? (known > 0 ? known : before?.width ?? 80)
    let segments = Term.fold(items, current: items.first { $0.window != nil && $0.window == current }?.number ?? 0, width: width)
    let colour = environment["NO_COLOR"]?.isEmpty != false
    tmux(["set-option", "-g", "status-format[0]", Term.format(segments, colour: colour)])
    let modifier = termSettings.modifier
    var keys: [String] = []
    for number in 1...9 {
        if number > 1 { keys.append(";") }
        if let window = items.first(where: { $0.number == number })?.window {
            keys += ["bind-key", "-n", "\(modifier)-\(number)", "select-window", "-t", window]
        } else {
            let quoted = "'" + termHelper.replacingOccurrences(of: "'", with: "'\\''") + "'"
            keys += ["bind-key", "-n", "\(modifier)-\(number)", "run-shell", "-b", "\(quoted) term go \(number)"]
        }
    }
    tmux(keys)
    if let data = try? JSONEncoder().encode(TermNow(items: items, book: book, width: width)) {
        try? data.write(to: nowFile, options: .atomic)
    }
    return items
}

/// The first window: it says what the keys are, and it keeps the strip up to date while mtats term runs.
private func termHome() {
    signal(SIGINT, SIG_IGN)
    signal(SIGQUIT, SIG_IGN)
    signal(SIGTSTP, SIG_IGN)
    var raw = termios()
    tcgetattr(0, &raw)
    raw.c_lflag &= ~tcflag_t(ECHO | ICANON)
    tcsetattr(0, TCSANOW, &raw)
    print("\u{1B}[2J\u{1B}[H\u{1B}[?25l\n  mtats term\n\n  \(keyHelp(termSettings))\n\n  Click a name in the strip, or + new.")
    print("  Closing this window stops nothing: run `mtats-agent term` to come back.")
    fflush(stdout)
    while true {
        termDraw()
        Thread.sleep(forTimeInterval: 1)
        tcflush(0, TCIFLUSH)
    }
}

private func keyHelp(_ s: TermSettings) -> String {
    let m = s.modifier == "C" ? "Ctrl" : "Option"
    return "\(m)+1..9 go  \(m)+A next that needs you  \(m)+S all  \(m)+N new"
}

// MARK: going there

private func say(_ text: String) { tmux(["display-message", "-d", "4000", text]) }

/// Shows the session: its window, a new window attached to it, or where to find it.
private func show(_ item: TermItem) {
    if let window = item.window {
        tmux(["select-window", "-t", window])
    } else if let job = item.job {
        // It may have been opened since the strip was last read: never attach twice.
        if let open = windows().all.first(where: { $0.job == job }) { tmux(["select-window", "-t", open.id]); return }
        guard let claude = program("claude") else { return say("claude was not found.") }
        openWindow(tool: "claude", name: item.name, folder: item.cwd, job: job, command: [claude, "attach", job])
    } else if item.tool == "claude" {
        say("\(item.name) runs in another window. Type /bg there to bring it here.")
    } else {
        say("\(item.name) runs in another window. Only that window can show it.")
    }
}

private func openWindow(tool: String, name: String, folder: String?, job: String? = nil, command: [String]) {
    // tmux reads an argument ending in ";" as the end of a command.
    func word(_ s: String) -> String { s.hasSuffix(";") ? s.dropLast() + "\\;" : s }
    let title = Bar.cut(Bar.clean(name).replacingOccurrences(of: separator, with: " "), 40)
    var arguments = ["new-window", "-t", session + ":", "-n", word(title)]
    if let folder, FileManager.default.fileExists(atPath: folder) { arguments += ["-c", word(folder)] }
    // Two words or more, so that tmux runs the program itself and its process is the window's. It is tagged in
    // the same command: a redraw between the two would list an untagged window as one more session.
    func tag(_ key: String, _ value: String) -> [String] { [";", "set-option", "-w", "-t", session + ":", key, value] }
    var whole = arguments + ["/usr/bin/env"] + command.map(word) + tag("@tool", tool) + tag("@started", "\(Date().timeIntervalSince1970)")
    if let job { whole += tag("@job", job) }
    guard tmux(whole) != nil else { return say("\(tool) could not be started.") }
    termDraw()
}

private func termGo(_ target: String) {
    let items = readNow()?.items ?? termDraw()
    if target == "next" {
        let current = windows().current
        let here = items.first { $0.window != nil && $0.window == current }?.number ?? 0
        guard let next = Term.nextNeedingYou(items, after: here) else { return say("Nobody else needs you.") }
        show(next)
    } else if let item = items.first(where: { "\($0.number)" == target }) {
        show(item)
    }
}

private func termList() {
    let items = termDraw()
    let rows = items.map { i in
        "\(i.number)  \(Bar.cut(i.name, 32))  \(i.stateWords)  \(i.folder)  \(i.tool)" + (i.elsewhere ? "  (other window)" : "")
    }
    var head = [keyHelp(termSettings)]
    if termSettings.modifier == "M" {
        head.append("Keys do nothing? On a non-US layout set macos-option-as-alt = true in Ghostty.")
    }
    if let chosen = pick(head: head, rows: rows)?.index { show(items[chosen]) }
}

private func termNew() {
    let names = termSettings.tools
    let tools: [(name: String, path: String)] = names.compactMap { name in
        if name == "shell" { return (name: name, path: environment["SHELL"] ?? "/bin/zsh") }
        return program(name).map { (name: name, path: $0) }
    }
    guard let tool = pick(head: ["New agent: which tool?"], rows: tools.map(\.name))?.index else { return }
    let current = tmux(["display-message", "-p", "-t", session + ":", "#{pane_current_path}"])?.trimmingCharacters(in: .newlines)
    var folders: [String] = []
    let known: [String?] = readNow()?.items.map(\.cwd) ?? []
    let candidates: [String?] = [current] + known + [home]
    for case let f? in candidates where !f.isEmpty && !folders.contains(f) { folders.append(f) }
    guard let choice = pick(head: ["Folder? (or type a path)"], rows: folders, typed: true) else { return }
    let folder = choice.index.map { folders[$0] } ?? (choice.text as NSString).expandingTildeInPath
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else { return say("No such folder.") }
    openWindow(tool: tools[tool].name, name: tools[tool].name == "shell" ? folderName(folder) : tools[tool].name, folder: folder,
         command: [tools[tool].path])
}

// MARK: leaving

/// Whether mtats term, running now, has this session in one of its windows. An attached background session
/// does not get MTATS_TERM, so its status line asks here.
func shownInTerm(_ id: String?) -> Bool {
    let written = (try? FileManager.default.attributesOfItem(atPath: nowFile.path))?[.modificationDate] as? Date
    guard let id, let written, Date().timeIntervalSince(written) < 30 else { return false }
    return readNow()?.items.contains { $0.key == id && $0.window != nil } == true
}

/// Ends the private tmux. What was started inside it ends with it, so that is said first.
private func termQuit(force: Bool) {
    guard tmux(["has-session", "-t", "=" + session]) != nil else { return print("mtats term is not running.") }
    let inside = windows().all.filter { $0.job == nil && $0.tool != "shell" }
    if !inside.isEmpty, !force {
        complain("\(inside.count) agent(s) started inside mtats term would stop (\(inside.map(\.tool).joined(separator: ", "))). "
            + "Type /bg in them first, or run `mtats-agent term quit --force`.")
    }
    tmux(["kill-server"])
    try? FileManager.default.removeItem(at: nowFile)
    print("mtats term has quit. Background sessions keep running.")
}
