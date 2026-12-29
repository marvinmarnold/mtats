// SPDX-License-Identifier: MIT
// Opens the agent a `mtats://agent/<id>` link names. It only focuses or attaches, never stops or types into a
// session, and nothing from the link reaches a shell or a script. Attaching to a stopped job starts it again, so
// for a link from outside the app the person is asked first.
import AgentOpen
import AppKit

private struct ListedSession: Decodable {
    var pid: Int32?
    var sessionId, id, name, cwd, kind: String?
}

private struct Proc {
    var ppid: Int32
    var tty: String?
    var words: [String]
}

/// What was found off the main thread.
private struct Found {
    var agent: ListedSession
    var folderAlone = false
    /// Nil when Claude Code cannot be found, which only an agent of another tool gets this far with.
    var claude: String?
    var processes: [Int32: Proc]
    /// Set for an agent of another tool: the words its tab's title may hold.
    var toolWords: [String]?
}

final class AgentOpener {
    /// One sentence for the panel about the last link, or nil.
    private(set) var notice: String?
    private var busy = false
    private let queue = DispatchQueue(label: "com.mtats.open", qos: .userInitiated)

    private static let ghostty = "com.mitchellh.ghostty", iterm = "com.googlecode.iterm2", terminal = "com.apple.Terminal"
    private struct Refused: Error { let app: String }

    /// `inApp` is a press on a row of the panel; any other link may come from anywhere, a web page too.
    func open(_ url: URL, inApp: Bool = false) {
        guard !busy, let id = AgentLink.id(url) else { return }
        busy = true
        queue.async { [self] in
            let found = Self.look(for: id)
            DispatchQueue.main.async { [self] in
                if let found { act(found, inApp: inApp) }
                else if AgentLink.process(id) != nil { notice = "mtats found no terminal tab for this agent." }
                busy = false
            }
        }
    }

    // MARK: - What is there

    private static func look(for id: String) -> Found? {
        let home = NSHomeDirectory(), user = NSUserName()
        let places = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
                      "\(home)/.bun/bin", "\(home)/.nix-profile/bin", "/etc/profiles/per-user/\(user)/bin", "/run/current-system/sw/bin"]
        let claude = places.map({ $0 + "/claude" }).first(where: FileManager.default.isExecutableFile)
        let list = claude.flatMap { run($0, ["agents", "--json"]) }
            .flatMap { try? JSONDecoder().decode([ListedSession].self, from: $0) } ?? []
        var processes: [Int32: Proc] = [:]
        for line in String(decoding: run("/bin/ps", ["-axo", "pid=,ppid=,tty=,command="]) ?? Data(), as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ").map(String.init)
            guard f.count > 3, let pid = Int32(f[0]), let ppid = Int32(f[1]) else { continue }
            processes[pid] = Proc(ppid: ppid, tty: f[2].hasPrefix("tty") ? "/dev/" + f[2] : nil, words: Array(f.dropFirst(3)))
        }
        func found(_ agent: ListedSession) -> Found {
            let shared = list.filter { $0.pid != nil && $0.cwd == agent.cwd }.count > (agent.pid == nil ? 0 : 1)
            return Found(agent: agent, folderAlone: agent.kind != "background" && !shared, claude: claude, processes: processes)
        }
        guard let key = AgentLink.process(id) else {
            return list.first { $0.sessionId == id || $0.id == id }.map(found)
        }
        guard birth(key.pid) == key.start else { return nil }
        // A one-shot run has no terminal of its own: the session or the terminal that started it is opened.
        var at = key.pid, hops = 0
        while at > 1, hops < 24 {
            if at != key.pid, let session = list.first(where: { $0.pid == at }) { return found(session) }
            if processes[at]?.tty != nil { break }
            (at, hops) = (processes[at]?.ppid ?? 0, hops + 1)
        }
        if processes[at]?.tty == nil { at = key.pid }
        let line = processes[key.pid]?.words.joined(separator: " ").lowercased() ?? ""
        return Found(agent: ListedSession(pid: at, cwd: folder(key.pid)), claude: claude, processes: processes,
                     toolWords: ["agy", "codex", "dsh", "glm"].filter(line.contains))
    }

    /// When this user's process of that pid was born, in microseconds since 1970.
    private static func birth(_ pid: Int32) -> Int64? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid], info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_eproc.e_ucred.cr_uid == getuid() else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return Int64(t.tv_sec) * 1_000_000 + Int64(t.tv_usec)
    }

    private static func folder(_ pid: Int32) -> String? {
        var v = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &v, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        return withUnsafeBytes(of: &v.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// What a command wrote, or nil when it failed or took more than 15 s.
    private static func run(_ path: String, _ arguments: [String]) -> Data? {
        let process = Process(), pipe = Pipe(), done = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [(path as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                               environment["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        environment["DISABLE_AUTOUPDATER"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        var output = Data()
        DispatchQueue.global().async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        guard done.wait(timeout: .now() + 15) == .success else { process.terminate(); return nil }
        process.waitUntilExit()
        return process.terminationStatus == 0 ? output : nil
    }

    // MARK: - The order: a window of mtats term, an open tab, a new tab that attaches, the terminal

    private func act(_ found: Found, inApp: Bool) {
        notice = nil
        let agent = found.agent, processes = found.processes
        let job = agent.id.flatMap { AgentLink.isID($0) ? $0 : nil }
        let attach = processes.first { _, p in
            guard let at = p.words.firstIndex(of: "attach"), at > 0, at + 1 < p.words.count else { return false }
            return p.words[at + 1] == job && p.words[..<at].contains { $0.hasSuffix("claude") }
        }?.key
        let pids = [attach, agent.pid].compactMap { $0 }
        do {
            if try showInTerm(found, job: job) { return }
            if try show(ttys: pids.compactMap { processes[$0]?.tty }) { return }
            let app = pids.lazy.compactMap { self.owner($0, processes) }.first
            // Another tool's tab has no name to go by, so Ghostty is searched only when the agent runs in it.
            var choice: TabMatch.Choice?
            if let words = found.toolWords {
                if app?.bundleIdentifier == Self.ghostty, let folder = agent.cwd, let tabs = try ghosttyTabs() {
                    choice = TabMatch.choose(tabs, folder: folder, words: words)
                }
            } else if let tabs = try ghosttyTabs() {
                choice = TabMatch.choose(tabs, name: agent.name, folder: agent.cwd, folderAlone: found.folderAlone)
            }
            if let choice {
                try focusGhostty(choice.id)
                if choice.ambiguous { notice = "Two tabs look like this agent, so mtats showed the first one." }
            } else if found.toolWords != nil {
                notice = "mtats found no terminal tab for this agent."
                raise(app)
            } else if agent.kind == "background" || agent.pid == nil, attach == nil, let job, let claude = found.claude {
                // With no process it is stopped, and attaching starts it again.
                if agent.pid != nil || inApp || confirmed(agent.name ?? "this agent") { try newTab(claude: claude, job: job) }
            } else {
                raise(app ?? running().first)
            }
        } catch let refused as Refused {
            notice = "To let mtats show your agent's tab, allow it in System Settings, Privacy & Security, Automation."
            raise(NSRunningApplication.runningApplications(withBundleIdentifier: refused.app).first)
        } catch {}
    }

    private func confirmed(_ name: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Open \(String(name.filter { !$0.isNewline }.prefix(60)))? It will start again."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].keyEquivalent = "" // a link from a web page must not be accepted by a key already on its way
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// A window of `mtats-agent term`, when a client is looking at it.
    private func showInTerm(_ found: Found, job: String?) throws -> Bool {
        let home = NSHomeDirectory()
        let places = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.nix-profile/bin",
                      "/etc/profiles/per-user/\(NSUserName())/bin", "/run/current-system/sw/bin"]
        guard let tmux = places.map({ $0 + "/tmux" }).first(where: FileManager.default.isExecutableFile) else { return false }
        func ask(_ words: [String]) -> [[String]] {
            String(decoding: Self.run(tmux, ["-u", "-L", "mtats"] + words) ?? Data(), as: UTF8.self)
                .split(separator: "\n").map { $0.split(separator: "|", omittingEmptySubsequences: false).map(String.init) }
        }
        var above = Set<Int32>(), at = found.agent.pid ?? 0
        while at > 1, above.insert(at).inserted { at = found.processes[at]?.ppid ?? 0 }
        let window = ask(["list-windows", "-a", "-F", "#{window_id}|#{@job}|#{pane_pid}"]).first {
            $0.count == 3 && (($0[1] == job && job != nil) || Int32($0[2]).map(above.contains) == true)
        }
        guard let window, let client = ask(["list-clients", "-F", "#{client_pid}"]).first?.first.flatMap({ Int32($0) }),
              Self.run(tmux, ["-u", "-L", "mtats", "select-window", "-t", window[0]]) != nil else { return false }
        if try show(ttys: [found.processes[client]?.tty].compactMap { $0 }) { return true }
        // Ghostty tells no tty: the tab of a client is titled "mtats" (the settings `mtats-agent term` writes).
        if let tab = try ghosttyTabs()?.first(where: { $0.title == "mtats" }) { try focusGhostty(tab.id) }
        else { raise(owner(client, found.processes)) }
        return true
    }

    /// The terminal app a process runs in.
    private func owner(_ pid: Int32, _ processes: [Int32: Proc]) -> NSRunningApplication? {
        var at = pid, hops = 0
        while at > 1, hops < 24 {
            if let app = NSRunningApplication(processIdentifier: at), app.activationPolicy == .regular { return app }
            (at, hops) = (processes[at]?.ppid ?? 0, hops + 1)
        }
        return nil
    }

    private func running() -> [NSRunningApplication] {
        [Self.ghostty, Self.iterm, Self.terminal].flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
    }

    private func isRunning(_ app: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty }

    private func raise(_ app: NSRunningApplication?) {
        guard let url = app?.bundleURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    // MARK: - Apple events

    /// A value as an AppleScript string literal.
    private func literal(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    private func script(_ app: String, _ body: String) throws -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let source = "with timeout of 10 seconds\ntell application id \(literal(app))\n\(body)\nend tell\nend timeout"
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if error?[NSAppleScript.errorNumber] as? Int == -1743 { throw Refused(app: app) }
        return error == nil ? result : nil
    }

    private func show(ttys: [String]) throws -> Bool {
        for tty in ttys {
            if isRunning(Self.terminal), try script(Self.terminal, """
                repeat with w in windows
                repeat with t in tabs of w
                if tty of t is \(literal(tty)) then
                set selected of t to true
                set index of w to 1
                activate
                return "shown"
                end if
                end repeat
                end repeat
                """)?.stringValue == "shown" { return true }
            if isRunning(Self.iterm), try script(Self.iterm, """
                repeat with w in windows
                repeat with t in tabs of w
                repeat with s in sessions of t
                if tty of s is \(literal(tty)) then
                select w
                tell t to select
                tell s to select
                activate
                return "shown"
                end if
                end repeat
                end repeat
                end repeat
                """)?.stringValue == "shown" { return true }
        }
        return false
    }

    private func ghosttyTabs() throws -> [TerminalTab]? {
        guard isRunning(Self.ghostty), let list = try script(Self.ghostty, """
            set found to {}
            repeat with t in terminals
            set end of found to {id of t, name of t, working directory of t}
            end repeat
            return found
            """), list.numberOfItems > 0 else { return nil }
        return (1...list.numberOfItems).compactMap { n in
            guard let item = list.atIndex(n), let id = item.atIndex(1)?.stringValue else { return nil }
            return TerminalTab(id: id, title: item.atIndex(2)?.stringValue ?? "", folder: item.atIndex(3)?.stringValue ?? "")
        }
    }

    private func focusGhostty(_ id: String) throws {
        try script(Self.ghostty, "focus terminal id \(literal(id))\nactivate")
    }

    /// A new tab of the terminal in use that attaches to a background session.
    private func newTab(claude: String, job: String) throws {
        let command = literal("'" + claude.replacingOccurrences(of: "'", with: "'\\''") + "' attach " + job)
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.ghostty) != nil
        switch running().first?.bundleIdentifier ?? (installed ? Self.ghostty : Self.terminal) {
        case Self.ghostty:
            try script(Self.ghostty, """
                set cfg to new surface configuration
                set command of cfg to \(command)
                if (count of windows) is 0 then
                new window with configuration cfg
                else
                new tab in front window with configuration cfg
                end if
                activate
                """)
        case Self.iterm:
            try script(Self.iterm, """
                if (count of windows) is 0 then
                create window with default profile command \(command)
                else
                tell current window to create tab with default profile command \(command)
                end if
                activate
                """)
        default:
            // Terminal.app has no scripting for a new tab; `do script` opens a window.
            try script(Self.terminal, "do script \(command)\nactivate")
        }
    }
}
