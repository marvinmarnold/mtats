// SPDX-License-Identifier: MIT
import XCTest
import AgentsCore
@testable import mtats_agent

private final class FakeProcesses: ProcessSource {
    var processes: [Int32: (ProcessRecord, ProcessUsage)] = [:]
    func set(_ pid: Int32, parent: Int32, own: Double, child: Double = 0, mb: UInt64 = 0, start: Int64 = 1) {
        processes[pid] = (ProcessRecord(pid: pid, ppid: parent, start: start), ProcessUsage(ownMs: own, childMs: child, footprint: mb << 20))
    }
    func table() -> [ProcessRecord] { processes.values.map(\.0).sorted { $0.pid < $1.pid } }
    func usage(_ pid: Int32) -> ProcessUsage? { processes[pid]?.1 }
    func path(_ pid: Int32) -> String { "" }
    func workingDirectory(_ pid: Int32) -> String? { "/made/up/kite-shop" }
}

/// Pid 10 is a shell, 20 the session it started, 30 and above the session's own processes.
final class AgentTrackerTests: XCTestCase {
    private let fake = FakeProcesses()
    private lazy var tracker = AgentTracker(source: fake, cores: 1) { table in
        table.contains { $0.pid == 20 } ? [20: "claude"] : [:]
    }
    private var time = 0.0
    private func sample() -> SessionLoad? {
        time += 10
        return tracker.sample(now: Date(timeIntervalSince1970: time)).sessions.first
    }

    func testAFinishedChildCountsOnce() {
        fake.set(10, parent: 1, own: 5)
        fake.set(20, parent: 10, own: 100, mb: 200)
        fake.set(30, parent: 20, own: 50, mb: 100)
        XCTAssertEqual(sample()?.cpuMs, 150)
        // 30 ends at 80 ms: the session is told its whole time.
        fake.processes[30] = nil
        fake.set(20, parent: 10, own: 100, child: 80, mb: 200)
        let s = sample()
        XCTAssertEqual(s?.cpuMs, 180)
        XCTAssertEqual(s?.processes, 1)
        XCTAssertEqual(s?.peakProcesses, 2)
        XCTAssertEqual(s?.peakFootprint, 300 << 20)
        XCTAssertEqual(s?.folder, "kite-shop")
        XCTAssertEqual(s?.cpuPercent, 0.3)
    }

    func testAShortChildNeverSeenStillCounts() {
        fake.set(20, parent: 1, own: 100)
        _ = sample()
        fake.set(20, parent: 1, own: 100, child: 400)
        XCTAssertEqual(sample()?.cpuMs, 500)
    }

    func testTheParentHoldsTheLastIntervalOfASessionThatExits() {
        fake.set(10, parent: 1, own: 5, child: 1000)
        fake.set(20, parent: 10, own: 100)
        fake.set(30, parent: 20, own: 50)
        _ = sample()
        fake.processes = [:]
        fake.set(10, parent: 1, own: 6, child: 1000 + 220) // the session ended at 220 ms in all
        let s = sample()
        XCTAssertEqual(s?.ended, true)
        XCTAssertEqual(s?.cpuMs, 220)
        XCTAssertNil(sample())
    }

    func testAReusedPidIsANewProcess() {
        fake.set(20, parent: 1, own: 100)
        fake.set(30, parent: 20, own: 90)
        _ = sample()
        fake.set(30, parent: 20, own: 10, start: 2)
        fake.set(20, parent: 1, own: 100, child: 90)
        XCTAssertEqual(sample()?.cpuMs, 200)
    }
}
