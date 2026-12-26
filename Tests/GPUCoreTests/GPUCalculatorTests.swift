// Tests/GPUCoreTests/GPUCalculatorTests.swift
// SPDX-License-Identifier: MIT
import AppKit
import XCTest
@testable import GPUCore

final class GPUCalculatorTests: XCTestCase {
    func test_extractsDeviceUtilizationPercent() {
        let dict: [String: Any] = ["Device Utilization %": 42]
        guard let utilization = GPUWidget.utilization(fromPerformanceStatistics: dict) else {
            return XCTFail("expected non-nil utilization")
        }
        XCTAssertEqual(utilization, 0.42, accuracy: 0.001)
    }

    func test_missingKey_returnsNilNotCrashing() {
        // Review Focus: undocumented IOKit keys can disappear on a macOS update.
        let dict: [String: Any] = ["Something Else": 1]
        XCTAssertNil(GPUWidget.utilization(fromPerformanceStatistics: dict))
    }

    func test_wrongValueType_returnsNilNotCrashing() {
        let dict: [String: Any] = ["Device Utilization %": "not a number"]
        XCTAssertNil(GPUWidget.utilization(fromPerformanceStatistics: dict))
    }

    // Undocumented IOKit values can be out of range across driver versions; the menu bar must
    // never show "GPU 150%" or a negative number.
    func test_outOfRangeValues_areClampedToZeroThroughOne() {
        XCTAssertEqual(GPUWidget.utilization(fromPerformanceStatistics: ["Device Utilization %": 150]), 1.0)
        XCTAssertEqual(GPUWidget.utilization(fromPerformanceStatistics: ["Device Utilization %": -5]), 0.0)
    }

    func test_emptyDictionary_returnsNil() {
        XCTAssertNil(GPUWidget.utilization(fromPerformanceStatistics: [:]))
    }
}
