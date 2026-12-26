// SPDX-License-Identifier: MIT
import MTatsPluginKit
import XCTest
@testable import NetworkCore

/// Holds what a person sees for a given input to the data under `Tests/Golden/network/`, one case a file.
/// Every figure comes out of the widget's own code; the data is added to and never rewritten.
final class NetworkGoldenTests: XCTestCase {
    func test_everyCaseShowsWhatItsFileSays() throws {
        let cases = try goldenCases()
        XCTAssertGreaterThanOrEqual(cases.count, 9, "cases are missing from Tests/Golden/network")
        for (name, file) in cases {
            let reading = try show(file)
            for difference in differences(file, menuBar: reading.lines.map(\.text), dropdown: reading.rows.map { [$0.label, $0.value] }) {
                XCTFail("\(name): \(difference)")
            }
        }
    }

    // MARK: - The widget's side

    private static let inputKeys: Set<String> = [
        "sample", "sample.names", "sample.interfaces", "sample.interfaces.name", "sample.interfaces.before", "sample.interfaces.after",
        "sample.interfaces.before.rx_bytes", "sample.interfaces.before.tx_bytes", "sample.interfaces.after.rx_bytes",
        "sample.interfaces.after.tx_bytes", "sample.seconds", "sample.local_address", "sample.lookup",
        "sample.public_address",
    ]

    /// What the widget hands over for one case.
    private func show(_ file: [String: Any]) throws -> Reading {
        let input: [String: Any] = try entry(file, "input")
        let sample: [String: Any]? = try optional(input, "sample")
        guard let sample else {
            return NetworkWidget.reading(previous: nil, current: [:], seconds: 0, localAddress: nil, publicIP: nil, lookup: false, names: [:])
        }
        let interfaces: [[String: Any]] = try entry(sample, "interfaces")
        return NetworkWidget.reading(previous: try counters(interfaces, "before"), current: try counters(interfaces, "after"),
                                     seconds: try entry(sample, "seconds"), localAddress: try optional(sample, "local_address"),
                                     publicIP: try optional(sample, "public_address"), lookup: try entry(sample, "lookup"),
                                     names: try entry(sample, "names"))
    }

    private func counters(_ interfaces: [[String: Any]], _ key: String) throws -> Counters {
        try interfaces.reduce(into: [:]) { found, interface in
            let bytes: [String: Any]? = try optional(interface, key)
            guard let bytes else { return }
            found[try entry(interface, "name")] = (try entry(bytes, "rx_bytes"), try entry(bytes, "tx_bytes"))
        }
    }

    // MARK: - Reading and comparing

    private var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Golden/network")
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
        // The keys of `names` are interfaces and not fields.
        guard let object = value as? [String: Any], prefix != "sample.names." else { return [] }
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
}
