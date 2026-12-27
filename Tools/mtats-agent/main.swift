// SPDX-License-Identifier: MIT
// mtats-agent statusline ['<your status line command>']   keeps this session's numbers, then runs yours unchanged
// mtats-agent watch [interval s] [seconds]                live sessions and their load
// mtats-agent receipt                                     one receipt for each session seen
import AgentsCore
import Foundation

let environment = ProcessInfo.processInfo.environment
let store = SessionStore(folder: URL(fileURLWithPath: environment["MTATS_AGENT_DIR"]
    ?? NSHomeDirectory() + "/Library/Application Support/mtats/agents"))
let arguments = Array(CommandLine.arguments.dropFirst())

/// The agent session this helper was started from: the nearest process above it that is one.
func ownSessionKey() -> String? {
    let source = SystemProcesses(), roots = AgentRoots()
    let table = Dictionary(source.table().map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
    let claude = roots.claudePIDs()
    var at = getppid(), hops = 0
    while at > 1, hops < 16, let p = table[at] {
        if roots.tool(p, claudePIDs: claude, source: source) != nil { return p.key }
        (at, hops) = (p.ppid, hops + 1)
    }
    return nil
}

func statusLine() {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    if let file = StatusLine.parse(input, key: ownSessionKey(), now: Date()) { store.record(file) }
    guard arguments.count > 1 else { return }
    // The person's own status line gets the same input, and its output goes out unchanged.
    signal(SIGPIPE, SIG_IGN)
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", arguments[1]]
    process.standardInput = pipe
    guard (try? process.run()) != nil else { return }
    try? pipe.fileHandleForWriting.write(contentsOf: input)
    try? pipe.fileHandleForWriting.close()
    process.waitUntilExit()
}

func watch() {
    let interval = max(1, arguments.count > 1 ? Double(arguments[1]) ?? 5 : 5)
    let end = arguments.count > 2 ? Date().addingTimeInterval(Double(arguments[2]) ?? 0) : .distantFuture
    let tracker = AgentTracker()
    tracker.sessionIDs = {
        Dictionary(store.files().compactMap { f in f.reading.key.map { ($0, f.reading.sessionID) } }, uniquingKeysWith: { _, b in b })
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    while true {
        let snapshot = tracker.sample()
        store.record(snapshot)
        let reporting = Set(store.files().compactMap(\.reading.key))
        // Over 2% of one core is taken as busy. An idle prompt stays under it.
        let busy = 2 / Double(ProcessInfo.processInfo.activeProcessorCount)
        if snapshot.sessions.contains(where: { !reporting.contains($0.key) && ($0.cpuPercent ?? 0) > busy }) {
            store.append(UsageReading(at: Date().timeIntervalSince1970, sessionID: "", unmetered: true))
        }
        let live = snapshot.sessions.filter { !$0.ended }
        print("\(Date().formatted(date: .omitted, time: .standard))  \(live.count) sessions, \(live.reduce(0) { $0 + $1.processes }) processes, "
            + String(format: "other processes %.1f s CPU", snapshot.notAttributedMs / 1000))
        for s in snapshot.sessions {
            let load = s.cpuPercent.map { String(format: "%5.1f%%", $0) } ?? "    ? "
            print("  \(s.folder.padding(toLength: 22, withPad: " ", startingAt: 0)) \(s.tool)  CPU \(load) of the Mac, "
                + "\(Receipt.time(s.cpuMs / 1000)) in all  \(Receipt.bytes(s.footprint))  \(s.processes) processes"
                + (s.ended ? "  ended" : "") + (reporting.contains(s.key) ? "" : "  no status line"))
        }
        if Date() >= end { return }
        Thread.sleep(forTimeInterval: interval)
    }
}

func receipt() {
    let readings = store.readings()
    let shares = LimitShare.split(readings)
    for r in ReceiptBuilder.receipts(load: store.loadRecords(), files: store.files(), readings: readings, shares: shares) {
        print(r.text)
    }
    let measured = readings.contains { $0.weeklyPercent != nil }
    print("other use of the weekly limit: " + (measured ? String(format: "%.1f points", shares.other) : "not known"))
}

switch arguments.first {
case "statusline": statusLine()
case "watch": watch()
case "receipt": receipt()
default:
    FileHandle.standardError.write(Data("usage: mtats-agent statusline [command] | watch [interval] [seconds] | receipt\n".utf8))
    exit(64)
}
