// SPDX-License-Identifier: MIT
// The tmux behind `mtats-agent term`: where it is, its private socket and the configuration written for it.
// `term` never reads or writes the person's own tmux or ~/.tmux.conf; `top` lists its panes to go to one.
import AgentsCore
import Foundation

struct TermSettings {
    var top = false, modifier = "M", tools = ["claude", "agy", "codex", "shell"]

    /// The key "term" of agent.json. Every key is optional.
    init(_ data: Data?) {
        let file = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        guard let j = file?["term"] as? [String: Any] else { return }
        top = j["position"] as? String == "top"
        if (j["keys"] as? [String: Any])?["modifier"] as? String ?? j["keys"] as? String == "ctrl" { modifier = "C" }
        if let t = j["tools"] as? [String] { tools = t }
    }
}

var termSettings: TermSettings { TermSettings(FileManager.default.contents(atPath: home + "/.config/mtats/agent.json")) }
var termSocket: String { environment["MTATS_TERM_SOCKET"] ?? "mtats" }
var termHelper: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }

func program(_ name: String) -> String? {
    let places = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        + [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    return places.map { $0 + "/" + name }.first(where: ClaudeAgents.isProgram)
}

/// Beside this helper (where the app will put it), then on PATH, then $MTATS_TMUX.
let tmuxPath: String? = {
    let beside = URL(fileURLWithPath: termHelper).deletingLastPathComponent().appendingPathComponent("tmux").path
    if FileManager.default.isExecutableFile(atPath: beside) { return beside }
    return program("tmux") ?? environment["MTATS_TMUX"].flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
}()

/// One tmux command on the private socket. Its output, or nil when it failed.
@discardableResult
func tmux(_ arguments: [String]) -> String? {
    guard let path = tmuxPath else { return nil }
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = ["-u", "-L", termSocket, "-f", store.folder.appendingPathComponent("term.conf").path] + arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

/// A word for a tmux configuration file.
private func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// A shell command for `run-shell` and `display-popup`, as one word of the configuration.
func ownCommand(_ words: String) -> String {
    let shell = quoted(termHelper).replacingOccurrences(of: "#", with: "##") + " term " + words
    return "\"" + shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "$", with: "\\$") + "\""
}

let popup = "display-popup -E -w 90% -h 70%"

func termConfiguration(_ s: TermSettings) -> String {
    let m = s.modifier
    var lines = """
    set -g prefix None
    set -g prefix2 None
    unbind -a -T prefix
    unbind -a -T root
    set -g default-terminal tmux-256color
    set -g mouse on
    set -g escape-time 10
    set -g history-limit 50000
    set -g status on
    set -g status-position \(s.top ? "top" : "bottom")
    set -g status-interval 1
    set -g status-style bg=default,fg=default
    set -g renumber-windows off
    set -g allow-rename off
    set -g set-titles on
    set -g set-titles-string mtats
    set -g allow-passthrough on
    set -g focus-events on
    set -g set-clipboard on
    set -s extended-keys on
    set -s terminal-features[10] 'xterm*:extkeys'
    set -s terminal-features[11] 'xterm-ghostty:RGB:hyperlinks:sync:extkeys:clipboard'
    set-environment -g MTATS_TERM 1
    bind -n WheelUpPane if -F '#{||:#{alternate_on},#{mouse_any_flag}}' 'send -M' 'copy-mode -e'
    bind -n WheelDownPane send -M
    bind -n MouseDown1Pane select-pane -t= \\; send -M
    bind -n MouseDrag1Pane if -F '#{mouse_any_flag}' 'send -M' 'copy-mode -M'
    bind -n MouseDown1Status if -F '#{==:#{mouse_status_range},window}' { select-window -t= } { if -F '#{==:#{mouse_status_range},list}' { \(popup) \(ownCommand("list")) } { if -F '#{==:#{mouse_status_range},new}' { \(popup) \(ownCommand("new")) } { run-shell -b \(ownCommand("go '#{mouse_status_range}'")) } } }
    bind -n \(m)-a run-shell -b \(ownCommand("go next"))
    bind -n \(m)-s \(popup) \(ownCommand("list"))
    bind -n \(m)-n \(popup) \(ownCommand("new"))

    """
    for hook in ["client-attached", "client-resized", "session-window-changed", "window-unlinked"] {
        lines += "set-hook -g \(hook) { run-shell -b \(ownCommand("draw")) }\n"
    }
    return lines
}
