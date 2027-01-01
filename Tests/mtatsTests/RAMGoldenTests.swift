// SPDX-License-Identifier: MIT
import Darwin
import MTatsPluginKit
import XCTest
@testable import RAMCore

final class RAMGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        // The byte rows come from `ByteCountFormatter`, which takes the process's region and cannot be given one.
        let probe = [0, 1_024_000, 1_610_612_736].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) }
        guard probe == ["Zero KB", "1,000 KB", "1.5 GB"] else {
            return XCTFail("the Memory data is recorded for en_US; this process runs in \(Locale.current.identifier)")
        }
        try checkGolden("ram", atLeast: 8, inputKeys: [
            "sample", "sample.wired_pages", "sample.active_pages", "sample.inactive_pages", "sample.compressed_pages",
            "sample.free_pages", "sample.page_size", "sample.total_bytes",
        ], show: show)
    }

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let sample: [String: Any]? = try optional(input, "sample")
        guard let sample else { return RAMWidget.reading(nil) }
        var stats = vm_statistics64()
        stats.wire_count = try entry(sample, "wired_pages")
        stats.active_count = try entry(sample, "active_pages")
        stats.inactive_count = try entry(sample, "inactive_pages")
        stats.compressor_page_count = try entry(sample, "compressed_pages")
        stats.free_count = try entry(sample, "free_pages")
        return RAMWidget.reading(RAMWidget.snapshot(stats: stats, pageSize: try entry(sample, "page_size"),
                                                    totalPhysicalBytes: try entry(sample, "total_bytes")))
    }
}
