// SPDX-License-Identifier: MIT
import AppKit

/// The app's side of the panel helper (ADR-0014): starts it, sends what to draw, hears what was pressed. Without an
/// answer in time the app draws the panel itself, and after two such openings in a row it does so for 10 minutes.
final class PanelLink {
    private let program: URL
    private let limit: TimeInterval
    private var child: (process: Process, input: FileHandle, queue: DispatchQueue)?
    private var opening = 0, failures = 0
    private var answered = false, reused = false
    private var sidelinedUntil: TimeInterval = 0
    private weak var button: NSStatusBarButton?
    private(set) var isOpen = false
    /// What was in front when the item was pressed.
    private(set) var previous: NSRunningApplication?
    var hello: () -> ToHelper? = { nil }
    var messages: (CGRect, Int) -> [ToHelper] = { _, _ in [] }
    var received: (ToApp) -> Void = { _ in }
    var onClosed: () -> Void = {}
    var fallBack: (NSStatusBarButton) -> Void = { _ in }
    /// For the smoke test: who drew the panel.
    var drew: (String) -> Void = { _ in }

    init(program: URL, limit: TimeInterval = 2) { (self.program, self.limit) = (program, limit) }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var usable: Bool {
        FileManager.default.isExecutableFile(atPath: program.path) && !UserDefaults.standard.bool(forKey: "panelInApp")
            && !NSWorkspace.shared.isVoiceOverEnabled && !NSWorkspace.shared.isSwitchControlEnabled && now >= sidelinedUntil
    }
    var note: String? { now < sidelinedUntil ? "The app is drawing the panel itself for now: its panel helper did not answer." : nil }

    func show(below button: NSStatusBarButton) {
        (self.button, isOpen, answered, reused) = (button, true, false, child != nil)
        opening += 1
        previous = NSWorkspace.shared.frontmostApplication
        if child == nil { start() }
        guard child != nil, let frame = button.window?.frame else { return failed() }
        messages(frame, opening).forEach(send)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self, opening] in
            if let self, opening == self.opening, isOpen, !answered { failed() }
        }
    }

    func close() {
        if isOpen { send(.close) }
        isOpen = false
    }

    func send(_ message: ToHelper) {
        guard let child else { return }
        let line = PanelWire.line(message)
        child.queue.async { try? child.input.write(contentsOf: line) } // a helper that does not read holds up only this queue
    }

    func receive(_ message: ToApp) {
        switch message {
        case .shown(let number): if number == opening { (answered, failures) = (true, 0); drew("helper") }
        case .closed(let number): if number == opening, isOpen { isOpen = false; onClosed() }
        default: received(message)
        }
    }

    private func failed() {
        if let child { kill(child.process.processIdentifier, SIGKILL) }
        (child, isOpen, failures) = (nil, false, failures + 1)
        if failures >= 2 { sidelinedUntil = now + 600 }
        NSLog("mtats: the panel helper did not answer; the app draws the panel")
        drew("app")
        if let button { fallBack(button) }
    }

    private func ended(_ process: Process) {
        guard child?.process === process else { return }
        child = nil
        guard isOpen else { return }
        if !answered {
            // One that was about to leave when the press came is no failure.
            if reused, let button { show(below: button) } else { failed() }
        } else {
            NSLog("mtats: the panel helper ended with its panel open")
            isOpen = false
            onClosed()
        }
    }

    private func start() {
        let (process, input, output) = (Process(), Pipe(), Pipe())
        process.executableURL = program
        process.environment = ProcessInfo.processInfo.environment.merging(["MallocSpaceEfficient": "1"]) { $1 }
        (process.standardInput, process.standardOutput) = (input, output)
        process.terminationHandler = { [weak self] ended in DispatchQueue.main.async { self?.ended(ended) } }
        var held = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return handle.readabilityHandler = nil }
            held += data
            while let end = held.firstIndex(of: 10) {
                let line = Data(held[..<end])
                held = Data(held[(end + 1)...])
                DispatchQueue.main.async { if let message: ToApp = PanelWire.read(line) { self?.receive(message) } }
            }
        }
        guard (try? process.run()) != nil else { return }
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        child = (process, input.fileHandleForWriting, DispatchQueue(label: "com.mtats.panel", qos: .userInteractive))
        hello().map(send)
    }
}
