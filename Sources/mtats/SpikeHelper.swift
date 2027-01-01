// SPDX-License-Identifier: MIT
// SPIKE, never merged: the panel and Settings in a second process made of the app's own binary (-spike 3).
import AppKit

/// In the app: starts the helper and writes one command a line to it.
final class SpikeLink {
    private var process: Process?
    private var input: FileHandle?
    private(set) var isOpen = false
    var onOpen: (String) -> Void = { _ in }

    func send(_ command: String) {
        if process?.isRunning != true { start() }
        isOpen = command.hasPrefix("show")
        try? input?.write(contentsOf: Data((command + "\n").utf8))
    }

    private func start() {
        let (child, input, output) = (Process(), Pipe(), Pipe())
        child.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Panel.app/Contents/MacOS/mtats")
        child.arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("--smoke") }
        (child.standardInput, child.standardOutput) = (input, output)
        child.environment = ProcessInfo.processInfo.environment.merging(["MallocSpaceEfficient": "1"]) { $1 }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                print("HELPER \(line)")
                DispatchQueue.main.async {
                    if line == "closed" { self?.isOpen = false }
                    if line.hasPrefix("open ") { self?.onOpen(String(line.dropFirst(5))) }
                }
            }
        }
        do { try child.run() } catch { print("SPIKE helper: \(error)") }
        (process, self.input) = (child, input.fileHandleForWriting)
    }
}

/// In the helper: reads commands, and exits 5 s after its last window closed or when the app is gone.
enum SpikeHelper {
    static var quit: Timer?
    static func run(_ statusBar: StatusBarController) {
        setbuf(stdout, nil)
        func idle() {
            quit?.invalidate()
            quit = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in
                if NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { idle() } else { exit(0) }
            }
        }
        statusBar.spikeClosed = { print("closed"); idle() }
        DispatchQueue.global(qos: .userInteractive).async {
            while let line = readLine() {
                DispatchQueue.main.async {
                    quit?.invalidate()
                    let parts = line.split(separator: " ")
                    switch parts.first {
                    case "show": statusBar.spikeShow(midX: Double(parts[1]) ?? 0, top: Double(parts[2]) ?? 0)
                    case "close": statusBar.spikeClose()
                    case "settings": statusBar.openSettings(); idle()
                    default: break
                    }
                }
            }
            exit(0)
        }
    }
}

/// A borderless panel that takes keys without activating the app.
final class SpikePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
