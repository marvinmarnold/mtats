// SPDX-License-Identifier: MIT
// Where the other programs the helper starts are.
import AgentsCore
import Foundation

func program(_ name: String) -> String? {
    let places = (environment["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
        + [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    return places.map { $0 + "/" + name }.first(where: ClaudeAgents.isProgram)
}

/// Beside this helper, then on PATH, then $MTATS_TMUX.
let tmuxPath: String? = {
    let helper = Bundle.main.executablePath ?? CommandLine.arguments[0]
    let beside = URL(fileURLWithPath: helper).deletingLastPathComponent().appendingPathComponent("tmux").path
    if FileManager.default.isExecutableFile(atPath: beside) { return beside }
    return program("tmux") ?? environment["MTATS_TMUX"].flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
}()
