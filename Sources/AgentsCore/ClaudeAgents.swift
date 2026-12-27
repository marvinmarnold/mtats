// SPDX-License-Identifier: MIT
// `claude agents --json`: the supported way to read session state from outside.
import Foundation

/// One entry of the list. Only these fields are decoded: the session's name, which can tell of private work,
/// is not.
public struct ListedAgent: Equatable, Decodable, Sendable {
    public var pid: Int32?
    public var cwd: String?
    public var status, state, waitingFor: String?

    public var agentState: AgentState {
        if state == "blocked" || status == "waiting" || waitingFor != nil { return .needsYou }
        return status == "busy" || state == "working" ? .working : .idle
    }
}

public enum ClaudeAgents {
    public static func parse(_ data: Data) -> [ListedAgent]? { try? JSONDecoder().decode([ListedAgent].self, from: data) }

    /// The app has the system's bare PATH and starts no login shell, so the usual places are looked in.
    public static func find(home: String = NSHomeDirectory(), user: String = NSUserName(),
                            isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin",
         "\(home)/.bun/bin", "\(home)/.nix-profile/bin", "/etc/profiles/per-user/\(user)/bin", "/run/current-system/sw/bin"]
            .map { $0 + "/claude" }.first(where: isExecutable)
    }

    /// Blocks until the command ends, and kills it after 20 s. Never call it on the main thread. Nil on any failure.
    public static func list(binary: String) -> [ListedAgent]? {
        let process = Process(), pipe = Pipe()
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
        guard (try? process.run()) != nil else { return nil }
        let limit = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: limit)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        limit.cancel()
        return process.terminationStatus == 0 ? parse(data) : nil
    }
}
