// SPDX-License-Identifier: MIT
import Darwin
import MTatsPluginKit
import XCTest
@testable import CPUCore

final class CPUGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("cpu", atLeast: 7, inputKeys: ["cores", "cores.before", "cores.after"], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let cores: [[String: Any]]? = try optional(input, "cores")
        guard let cores else { return CPUWidget.reading(previous: nil, current: []) }
        return CPUWidget.reading(previous: try cores.map { try load($0, "before") },
                                 current: try cores.map { try load($0, "after") })
    }

    /// Ticks as the data gives them: user, system, idle, nice.
    private func load(_ core: [String: Any], _ key: String) throws -> host_cpu_load_info {
        let ticks: [UInt32] = try entry(core, key)
        XCTAssertEqual(ticks.count, 4, key)
        var info = host_cpu_load_info()
        info.cpu_ticks = (ticks[0], ticks[1], ticks[2], ticks[3])
        return info
    }
}
