// SPDX-License-Identifier: MIT
import XCTest
@testable import ProcessCore

private struct Fake: ProcessSource {
    let records: [ProcessRecord]
    let used: [Int32: ProcessUsage]
    let paths: [Int32: String]
    func table() -> [ProcessRecord] { records }
    func usage(_ pid: Int32) -> ProcessUsage? { used[pid] }
    func path(_ pid: Int32) -> String { paths[pid] ?? "" }
    func workingDirectory(_ pid: Int32) -> String? { nil }
}

final class BusyAppsTests: XCTestCase {
    func test_names() {
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/x/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        XCTAssertEqual(BusyApps.appName(path: helper, process: "Google Chrome He"), "Google Chrome")
        XCTAssertEqual(BusyApps.appName(path: "/Users/x/.local/share/claude/versions/2.1.3", process: "2.1.3"), "claude")
        XCTAssertEqual(BusyApps.appName(path: "/opt/homebrew/bin/node", process: "node"), "node")
        XCTAssertEqual(BusyApps.appName(path: "", process: "zsh"), "zsh")
    }

    func test_helpersAreAddedToTheirApp_andOtherPeopleAreLeftOut() {
        let records = [(Int32(1), UInt32(501)), (2, 501), (3, 0), (4, 501)].map { ProcessRecord(pid: $0.0, ppid: 1, start: 1, uid: $0.1) }
        let paths: [Int32: String] = [1: "/Applications/A.app/Contents/MacOS/A", 2: "/Applications/A.app/Contents/Helpers/h", 3: "/bin/root", 4: "/bin/gone"]
        func source(_ ms: Double) -> Fake {
            Fake(records: records, used: [1: ProcessUsage(ownMs: ms, footprint: 10), 2: ProcessUsage(ownMs: ms * 2, footprint: 5),
                                          3: ProcessUsage(ownMs: ms, footprint: 99)], paths: paths)
        }
        var names: [String: String] = [:]
        let first = BusyApps.snapshot(source(100), user: 501, nowMs: 0, names: &names)
        let second = BusyApps.snapshot(source(200), user: 501, nowMs: 1000, names: &names)
        XCTAssertEqual(BusyApps.apps(from: first, to: second), [AppUse("A", cpu: 30, memory: 15)])
    }

    func test_percentOverAnInterval() {
        XCTAssertEqual(BusyApps.percent(cpuMs: 1500, overMs: 1000), 150)
        XCTAssertEqual(BusyApps.percent(cpuMs: -5, overMs: 1000), 0)
        XCTAssertEqual(BusyApps.percent(cpuMs: 5, overMs: 0), 0)
    }

    func test_topFive_largestFirst_thenByName() {
        let apps = [("c", 1.0), ("b", 9), ("a", 1), ("d", 3), ("e", 2), ("f", 0)].map { AppUse($0.0, cpu: $0.1) }
        XCTAssertEqual(BusyApps.top(apps, by: \.cpu).map(\.name), ["b", "d", "e", "a", "c"])
    }

    func test_watcher_measuresOnlyWhileThePanelIsOpen() {
        var open = false, runs = 0
        let watch = BusyApps.watcher(measure: { runs += 1; return [AppUse("A")] }, start: { $0() }, isOpen: { open })
        XCTAssertNil(watch(false))
        XCTAssertEqual(runs, 0)
        XCTAssertEqual(watch(true), [AppUse("A")])
        open = true
        XCTAssertNotNil(watch(false))
        open = false
        XCTAssertNil(watch(false))
        XCTAssertEqual(runs, 2)
    }
}
