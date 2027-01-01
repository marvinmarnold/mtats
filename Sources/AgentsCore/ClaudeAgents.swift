// SPDX-License-Identifier: MIT
// `claude agents --json`: the supported way to read session state from outside.
import Foundation

/// One entry of the list. `id` is what `claude attach` takes.
public struct ListedAgent: Equatable, Decodable, Sendable {
    public var pid: Int32?
    public var cwd, sessionId: String?
    public var status, state, waitingFor: String?
    public var id, name, kind: String?
    /// Milliseconds since 1970.
    public var startedAt: Double?

    public var agentState: AgentState {
        // With a process its `status` decides: `state` can say "working" for hours after the last reply.
        if pid != nil, let status {
            if status == "waiting" || waitingFor != nil { return .needsYou }
            if status == "busy" { return .working }
            if status == "idle" { return .idle }
        }
        if state == "blocked" || waitingFor != nil { return .needsYou }
        return state == "working" ? .working : .idle
    }
}

public enum ClaudeAgents {
    /// `claude` is started when its list may have changed, and after five minutes anyway: an opened panel always asks.
    public struct Gate {
        var seen: [String] = [], at = Date.distantPast, waiting: Set<String> = [], hurried = Date.distantPast; public init() {}
        /// `due` is the widget's own pace. A change in who waits does not wait for it, once in 10 s. Nil: not read.
        public mutating func asks(due: Bool, waiting now: Set<String>?, stamp: @autoclosure () -> [String], at: Date, anyway: Bool) -> Bool {
            let turned = now.map { $0 != waiting } ?? false
            let early = !due && turned && at.timeIntervalSince(hurried) >= 9.5
            guard due || early, passes(stamp(), now: at, anyway: anyway || early) else { return false }
            waiting = now ?? waiting // a change held back is still one at the next count
            if early { hurried = at }
            return true
        }
        public mutating func passes(_ stamp: [String], now: Date, anyway: Bool) -> Bool {
            let passes = anyway || stamp != seen || now.timeIntervalSince(at) >= 299.5
            if passes { (seen, at) = (stamp, now) }
            return passes
        }
    }

    public static func parse(_ data: Data) -> [ListedAgent]? { try? JSONDecoder().decode([ListedAgent].self, from: data) }

    private struct SessionFile: Decodable {
        var sessionId, status: String?
        var statusUpdatedAt: Double?
    }

    /// The sessions whose own file says "waiting", with the second since 1970 from which it has, if it says. Three
    /// fields of each running `<pid>.json` are read. Claude Code does not document the file: a missing, broken or
    /// unlike one counts as not waiting.
    public static func waiting(claude: URL = Subtasks.claudeFolder(),
                        read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> [String: Double?] {
        var found: [String: Double?] = [:]
        func parsed(_ data: Data?) -> SessionFile? { data.flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) } }
        let folder = claude.path + "/sessions"
        scan(folder) { at, name in
            guard let pid = sessionPID(name), runs(pid), let s = status(at, name), s.mode & S_IFMT == S_IFREG, s.size < 65536,
                  // Once more where it does not parse: it may be in the middle of being written.
                  let file = parsed(read(folder + "/" + name)) ?? parsed(read(folder + "/" + name)),
                  file.status == "waiting", let id = file.sessionId else { return }
            found.updateValue(file.statusUpdatedAt.map { $0 / 1000 }, forKey: id)
        }
        return found
    }

    private static func sessionPID(_ name: String) -> Int32? {
        name.hasSuffix(".json") ? Int32(name.dropLast(5)).flatMap { $0 > 0 ? $0 : nil } : nil
    }

    private static func runs(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// What may change the list: the session files and whether their processes run, the background jobs' states
    /// and the daemon's roster. Names, sizes and times only: no file is opened.
    public static func stamp(claude: URL = Subtasks.claudeFolder()) -> [String] {
        var seen: [String] = []
        func add(_ at: Int32, _ name: String, _ more: String = "") {
            if let s = status(at, name) { seen.append("\(name) \(s.size) \(s.modified.timeIntervalSince1970) \(more)") }
        }
        scan(claude.path + "/sessions") { at, name in
            guard let pid = sessionPID(name) else { return }
            add(at, name, runs(pid) ? "runs" : "gone")
        }
        scan(claude.path + "/jobs") { at, name in add(at, name + "/state.json") }
        add(AT_FDCWD, claude.path + "/daemon/roster.json")
        return seen.sorted()
    }

    /// The app has the system's bare PATH and starts no login shell, so the usual places are looked in.
    public static func find(home: String = NSHomeDirectory(), user: String = NSUserName(),
                            isExecutable: (String) -> Bool = isProgram) -> String? {
        ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
         "\(home)/.bun/bin", "\(home)/.nix-profile/bin", "/etc/profiles/per-user/\(user)/bin", "/run/current-system/sw/bin"]
            .map { $0 + "/claude" }.first(where: isExecutable)
    }

    /// A folder can be "executable" too, and is not a program.
    public static func isProgram(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue
            && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Blocks for little more than `timeout` at most, whatever the command or a process it leaves behind does,
    /// and holds no more than `cap` bytes. Never call it on the main thread. Nil on any failure.
    public static func list(binary: String, timeout: TimeInterval = 20, cap: Int = 1 << 20) -> [ListedAgent]? {
        output(binary: binary, timeout: timeout, cap: cap).flatMap(parse)
    }

    /// What the command wrote, bounded as `list` says.
    public static func output(binary: String, timeout: TimeInterval = 20, cap: Int = 1 << 20) -> Data? {
        let process = Process(), pipe = Pipe(), exited = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["agents", "--json"]
        var environment = ProcessInfo.processInfo.environment
        // An npm install is a script that looks for `node` in the PATH.
        environment["PATH"] = [(binary as NSString).deletingLastPathComponent, "/opt/homebrew/bin", "/usr/local/bin",
                               environment["PATH"] ?? "/usr/bin:/bin"].joined(separator: ":")
        environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        environment["DISABLE_AUTOUPDATER"] = "1"
        environment["CLAUDE_CODE_SIMPLE"] = "1" // no hooks or plugins to load: a fifth less CPU, the same list
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let over = Pipe() // closed when the child ends, which wakes the wait for its output
        process.terminationHandler = { _ in (try? over.fileHandleForWriting.close(), exited.signal()).1 }
        guard (try? process.run()) != nil else { return nil }
        let output = read(pipe.fileHandleForReading.fileDescriptor, over: over.fileHandleForReading.fileDescriptor, timeout: timeout, cap: cap)
        try? pipe.fileHandleForReading.close()
        // Foundation reaps the child, so a signal goes only to one it still says is running.
        if output == nil, process.isRunning { process.terminate() }
        if exited.wait(timeout: .now() + 2) != .success {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        guard let output, process.terminationStatus == 0 else { return nil }
        return output
    }

    /// All that the child wrote, or nil when it took too long or wrote too much. A process it started may hold
    /// the pipe open: once the child has ended and nothing waits to be read, that is the end.
    private static func read(_ pipe: Int32, over: Int32, timeout: TimeInterval, cap: Int) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536), ended = false
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < end {
            var wait = [pollfd(fd: pipe, events: Int16(POLLIN), revents: 0), pollfd(fd: ended ? -1 : over, events: Int16(POLLIN), revents: 0)]
            let left = ended ? 0.1 : max(end - ProcessInfo.processInfo.systemUptime, 0)
            let ready = poll(&wait, 2, Int32(min(left, 3600) * 1000) + 1)
            if ready > 0, wait[0].revents != 0 {
                let count = Darwin.read(pipe, &buffer, buffer.count)
                if count == 0 { return data }
                guard count > 0, data.count + count <= cap else { return nil }
                data.append(contentsOf: buffer[0..<count])
            } else if ended, ready == 0 {
                return data
            } else if ready > 0 { ended = true }
        }
        return nil
    }
}
