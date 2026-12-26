// SPDX-License-Identifier: MIT
import AppKit
import Darwin
import SwiftUI
import XCTest
@testable import RAMCore

/// Holds what a person sees for a given input to the data under `Tests/Golden/ram/`, one case a file.
/// Every figure comes out of the widget's own code; the data is added to and never rewritten.
final class RAMGoldenTests: XCTestCase {
    @MainActor func test_everyCaseShowsWhatItsFileSays() throws {
        // The byte rows come from `ByteCountFormatter`, which takes the process's region and cannot be given one.
        let probe = [0, 1_024_000, 1_610_612_736].map { RAMDetailView.bytesText($0) }
        guard probe == ["Zero KB", "1,000 KB", "1.5 GB"] else {
            return XCTFail("the Memory data is recorded for en_US; this process runs in \(Locale.current.identifier)")
        }
        let cases = try goldenCases()
        XCTAssertGreaterThanOrEqual(cases.count, 8, "cases are missing from Tests/Golden/ram")
        for (name, file) in cases {
            let shown = try show(file)
            for difference in differences(file, menuBar: shown.menuBar, dropdown: shown.dropdown) {
                XCTFail("\(name): \(difference)")
            }
        }
    }

    // MARK: - The widget's side

    private static let inputKeys: Set<String> = [
        "sample", "sample.wired_pages", "sample.active_pages", "sample.inactive_pages", "sample.compressed_pages",
        "sample.free_pages", "sample.page_size", "sample.total_bytes",
    ]

    /// What the widget shows for one case. A text in quotes here stands in the view itself.
    @MainActor private func show(_ file: [String: Any]) throws -> (source: RAMMetricsSource, menuBar: [String], dropdown: [[String]]) {
        let input: [String: Any] = try entry(file, "input")
        let source = RAMMetricsSource()
        let sample: [String: Any]? = try optional(input, "sample")
        if let sample {
            var stats = vm_statistics64()
            stats.wire_count = try entry(sample, "wired_pages")
            stats.active_count = try entry(sample, "active_pages")
            stats.inactive_count = try entry(sample, "inactive_pages")
            stats.compressor_page_count = try entry(sample, "compressed_pages")
            stats.free_count = try entry(sample, "free_pages")
            source.latest = RAMCalculator.snapshot(stats: stats, pageSize: try entry(sample, "page_size"),
                                                   totalPhysicalBytes: try entry(sample, "total_bytes"))
        }
        let menuBar = [RAMMenuBarView.percentText(RAMMenuBarView(source: source).used)]
        guard let s = source.latest else { return (source, menuBar, [["", "Waiting for data…"]]) }
        let labelled = (file["dropdown"] as? [[String]])?.first
        var rows = [split(RAMDetailView.usedText(s.usedFraction), labelledAs: labelled)]
        rows += [("Wired", s.wiredBytes), ("Active", s.activeBytes), ("Inactive", s.inactiveBytes),
                 ("Compressed", s.compressedBytes), ("Free", s.freeBytes)].map { [$0.0, RAMDetailView.bytesText($0.1)] }
        return (source, menuBar, rows)
    }

    // MARK: - Reading and comparing

    private var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Golden/ram")
    }

    private func goldenCases() throws -> [(name: String, file: [String: Any])] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return try files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map { url in
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            return (url.deletingPathExtension().lastPathComponent, try XCTUnwrap(object as? [String: Any]))
        }
    }

    /// Every key under `value`, as a dotted path. Arrays add nothing to the path.
    private func keyPaths(_ value: Any, under prefix: String = "") -> Set<String> {
        if let array = value as? [Any] {
            return array.reduce(into: []) { $0.formUnion(keyPaths($1, under: prefix)) }
        }
        guard let object = value as? [String: Any] else { return [] }
        return object.reduce(into: []) { paths, entry in
            paths.insert(prefix + entry.key)
            paths.formUnion(keyPaths(entry.value, under: prefix + entry.key + "."))
        }
    }

    /// What the file holds and the widget does not show, or the other way round; and every key nothing reads.
    private func differences(_ file: [String: Any], menuBar: [String], dropdown: [[String]]) -> [String] {
        var found = Set(file.keys).subtracting(["input", "menu_bar", "dropdown"]).sorted().map { "unknown key \($0)" }
        found += keyPaths(file["input"] ?? [:]).subtracting(Self.inputKeys).sorted().map { "unknown key input.\($0)" }
        let lines = file["menu_bar"] as? [String]
        if lines != menuBar { found.append("menu_bar: file \(String(describing: lines)), widget \(menuBar)") }
        guard let rows = file["dropdown"] as? [[String]] else { return found + ["dropdown is not rows of text"] }
        for index in 0..<max(rows.count, dropdown.count) {
            let expected = index < rows.count ? rows[index] : nil
            let made = index < dropdown.count ? dropdown[index] : nil
            if expected != made {
                found.append("dropdown row \(index): file \(expected?.description ?? "none"), widget \(made?.description ?? "none")")
            }
        }
        return found
    }

    private func entry<T>(_ object: [String: Any], _ key: String) throws -> T {
        try XCTUnwrap(object[key] as? T, "\(key) is missing or of the wrong kind")
    }

    /// nil when the data says null; a missing key is an error.
    private func optional<T>(_ object: [String: Any], _ key: String) throws -> T? {
        if object[key] is NSNull { return nil }
        let value: T = try entry(object, key)
        return value
    }

    func test_comparisonNamesAnAddedRowAndAnUnknownKey() {
        let file: [String: Any] = ["input": ["surprise": 1], "note": "", "menu_bar": ["a"],
                                   "dropdown": [["One", "1"], ["Added", "2"]]]
        let found = differences(file, menuBar: ["a"], dropdown: [["One", "1"]]).joined(separator: "\n")
        XCTAssertTrue(found.contains("unknown key note"), found)
        XCTAssertTrue(found.contains("unknown key input.surprise"), found)
        XCTAssertTrue(found.contains("dropdown row 1: file [\"Added\", \"2\"], widget none"), found)
    }

    // MARK: - A label and its figure in one string

    /// Today's view draws "Used" and its figure as one string. The row is split here: the string has to begin
    /// with the label in the data and exactly two spaces, and the rest is the value, compared as it is.
    private func split(_ text: String, labelledAs row: [String]?) -> [String] {
        let label = row?.first ?? ""
        guard text.hasPrefix(label + "  ") else {
            return [label, "\"\(text)\" does not begin with \"\(label)\" and two spaces"]
        }
        return [label, String(text.dropFirst(label.count + 2))]
    }

    func test_splitNamesAnotherLabelAndAnotherFigure() {
        let file: [String: Any] = ["input": [String: Any](), "menu_bar": [String](), "dropdown": [["Used", "50%"]]]
        for wrong in ["Other  50%", "Used  51%", "Used   50%", "Used 50%"] {
            let row = split(wrong, labelledAs: ["Used", "50%"])
            let found = differences(file, menuBar: [], dropdown: [row])
            XCTAssertEqual(found.count, 1, wrong)
            XCTAssertTrue(found.first?.hasPrefix("dropdown row 0") == true, found.description)
        }
        XCTAssertEqual(split("Used  50%", labelledAs: ["Used", "50%"]), ["Used", "50%"])
    }

    // MARK: - Pictures

    /// Writes the label and the dropdown of every case as PNG files, drawn from the data and never from this
    /// Mac. Does nothing unless MTATS_GOLDEN_PICTURES names a folder.
    @MainActor func test_writesPicturesWhenAskedTo() throws {
        guard let path = ProcessInfo.processInfo.environment["MTATS_GOLDEN_PICTURES"], !path.isEmpty else { return }
        let target = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        for (name, file) in try goldenCases() {
            let source = try show(file).source
            try draw(RAMMenuBarView(source: source), to: target.appendingPathComponent("ram-\(name)-menu-bar.png"))
            try draw(RAMDetailView(source: source), to: target.appendingPathComponent("ram-\(name)-dropdown.png"))
        }
    }

    /// Through a hosting view and not `ImageRenderer`, which cannot draw the AppKit bars and buttons.
    @MainActor private func draw(_ view: some View, to url: URL) throws {
        let host = NSHostingView(rootView: view.background(Color.white))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
