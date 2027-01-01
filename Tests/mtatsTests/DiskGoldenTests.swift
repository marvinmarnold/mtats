// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import DiskCore

final class DiskGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("disk", atLeast: 5, inputKeys: [
            "volumes", "volumes.name", "volumes.free", "volumes.total", "rates", "rates.read", "rates.written",
        ], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let listed: [[String: Any]] = try entry(input, "volumes")
        let volumes = try listed.map { Volume(name: try entry($0, "name"), free: try entry($0, "free"), total: try entry($0, "total")) }
        let sample: [String: Any]? = try optional(input, "rates")
        let rates: (read: Double, written: Double)? = try sample.map { (try entry($0, "read"), try entry($0, "written")) }
        return DiskWidget.reading(volumes: volumes, rates: rates)
    }
}
