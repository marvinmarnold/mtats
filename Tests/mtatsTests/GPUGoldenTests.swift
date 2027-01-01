// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import GPUCore

final class GPUGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        try checkGolden("gpu", atLeast: 8, inputKeys: ["sample", "sample.device_utilization_percent"], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let sample: [String: Any]? = try optional(input, "sample")
        guard let sample else { return GPUWidget.reading(utilization: nil) }
        let percent: NSNumber? = try optional(sample, "device_utilization_percent")
        let statistics: [String: Any] = percent.map { ["Device Utilization %": $0] } ?? [:]
        return GPUWidget.reading(utilization: GPUWidget.utilization(fromPerformanceStatistics: statistics))
    }
}
