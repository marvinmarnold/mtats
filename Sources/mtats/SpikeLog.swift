// SPDX-License-Identifier: MIT
// SPIKE, never merged: one log for the app and the helper (-spikeLog <file>), and the switches of the proof.
import AppKit
import MTatsPluginKit

let spikeActivate = UserDefaults.standard.bool(forKey: "spikeActivate")
private let spikeLinks = UserDefaults.standard.bool(forKey: "spikeLinks")
private let spikeLogPath = UserDefaults.standard.string(forKey: "spikeLog")

func spikeLog(_ event: String) {
    guard let spikeLogPath else { return }
    let file = open(spikeLogPath, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard file >= 0 else { return }
    let line = "\(StatusBarController.isHelper ? "helper" : "app") \(getpid()) \(event)\n"
    _ = line.withCString { write(file, $0, strlen($0)) }
    close(file)
}

func spikeFront() -> String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "?" }

/// -spikeLinks: three rows with links the proof presses, first in the agents widget.
func spikeRows(_ reading: Reading, widget: String) -> Reading {
    guard spikeLinks, widget == "agents" else { return reading }
    var reading = reading
    reading.rows = ["proof-terminal", "proof-update", "proof-alert"].map { Row($0, "working", link: "mtats://agent/\($0)") } + reading.rows
    return reading
}
