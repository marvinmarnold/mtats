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
    public static func parse(_ data: Data) -> [ListedAgent]? { try? JSONDecoder().decode([ListedAgent].self, from: data) }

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
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in exited.signal() }
        guard (try? process.run()) != nil else { return nil }
        let output = read(pipe.fileHandleForReading.fileDescriptor, from: process, timeout: timeout, cap: cap)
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
    private static func read(_ pipe: Int32, from process: Process, timeout: TimeInterval, cap: Int) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < end {
            let ended = !process.isRunning
            var wait = pollfd(fd: pipe, events: Int16(POLLIN), revents: 0)
            if poll(&wait, 1, 100) <= 0 {
                if ended { return data }
                continue
            }
            let count = Darwin.read(pipe, &buffer, buffer.count)
            if count == 0 { return data }
            guard count > 0, data.count + count <= cap else { return nil }
            data.append(contentsOf: buffer[0..<count])
        }
        return nil
    }
}
