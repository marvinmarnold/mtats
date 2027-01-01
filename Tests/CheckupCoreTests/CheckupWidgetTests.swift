// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import CheckupCore

/// The widget's calls, on a scan the test gives and jobs the test runs.
final class CheckupWidgetTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 2_000_000_000)
    private let checking = Reading(lines: [], rows: [Row("", "Checking…")])
    private var scans = 0
    private var openings: [Bool] = []
    private var took = 0.001
    private var jobs: [() -> Void] = []
    private var clock = Date(timeIntervalSince1970: 2_000_000_000)

    private lazy var widget = CheckupWidget(scan: { [unowned self] opening in
        scans += 1
        openings.append(opening)
        return ([Row("Kept awake by", "scan \(scans)")], took, clock)
    }, start: { [unowned self] in jobs.append($0) })

    private func call(_ seconds: Double, opened: Bool = false, open: Bool = true) -> Reading? {
        clock = start + seconds
        return widget.sample(SampleContext(reason: opened ? .panelOpened : .tick, now: clock, lowPower: false, lookupAllowed: true, panelOpen: open))
    }

    private func finish() {
        let waiting = jobs
        jobs = []
        waiting.forEach { $0() }
    }

    private func reading(_ n: Int) -> Reading { Reading(lines: [], rows: [Row("Kept awake by", "scan \(n)")]) }

    func test_aClosedPanel_startsNothing() {
        for tick in 0..<100 { XCTAssertNil(call(Double(tick) * 2, open: false)) }
        XCTAssertTrue(jobs.isEmpty)
    }

    func test_anOpening_saysChecking_andTheNextCallHasTheRows() {
        XCTAssertEqual(call(0, opened: true), checking)
        XCTAssertNil(call(1), "not back yet")
        finish()
        XCTAssertEqual(call(2), reading(1))
        XCTAssertNil(call(3))
        XCTAssertEqual(call(100, opened: true), checking, "never the rows of an earlier opening")
    }

    func test_anAnswerOfAnEarlierOpening_isThrownAway() {
        _ = call(0, opened: true)
        let old = jobs
        jobs = []
        _ = call(1, open: false)
        _ = call(2, opened: true)
        old.forEach { $0() }
        XCTAssertNil(call(3))
        finish()
        XCTAssertEqual(call(4), reading(2))
    }

    func test_theNextScan_isDueAfterFiveSeconds_or200TimesTheWork() {
        for (work, gap) in [(0.001, 5.0), (0.1, 20.0)] {
            took = work
            _ = call(0, opened: true)
            finish()
            _ = call(1)
            _ = call(gap - 0.5)
            XCTAssertTrue(jobs.isEmpty, "work \(work)")
            _ = call(gap + 0.5)
            XCTAssertEqual(jobs.count, 1, "work \(work)")
            jobs = []
        }
    }

    func test_onlyTheFirstScanOfAnOpening_startsAfresh_howeverLateTheNextIs() {
        _ = call(0, opened: true)
        finish()
        _ = call(11)
        finish()
        _ = call(22, opened: true)
        finish()
        XCTAssertEqual(openings, [true, false, true])
    }
}
