// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import XCTest
@testable import RAMCore

/// The menu bar label keeps one width whatever it says, and is wide enough to say "100%".
final class RAMLabelTests: XCTestCase {
    @MainActor func test_labelHasOneWidthAndShowsAllOfOneHundredPercent() throws {
        let source = RAMMetricsSource()
        var widths: [Int] = []
        var drawings: Set<Data> = []
        for value in [0.05, 0.5, 1.0] {
            source.latest = RAMSnapshot(wiredBytes: UInt64(value * 100), activeBytes: 0, inactiveBytes: 0, compressedBytes: 0,
                                        freeBytes: 0, totalBytes: 100)
            let renderer = ImageRenderer(content: RAMMenuBarView(source: source))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            widths.append(image.width)
            drawings.insert(try XCTUnwrap(image.dataProvider?.data as Data?))
        }
        XCTAssertEqual(Set(widths).count, 1, "pixel widths at 5%, 50% and 100%: \(widths)")
        XCTAssertEqual(drawings.count, 3, "the value did not reach the view")

        // A text that does not fit is cut to "10…" and leaves the width alone, so the fit is checked on its own:
        // the text, its font and the width it is given are all taken from the view's body, still at 100%.
        let body = RAMMenuBarView(source: source).body
        let (text, given) = try XCTUnwrap(framedText(in: body), "no text with a frame around it in the label")
        let font = try XCTUnwrap(font(in: body), "no font on the label")
        let natural = NSHostingView(rootView: text.font(font)).fittingSize.width
        XCTAssertLessThanOrEqual(natural, given, "\"100%\" needs \(natural) points and is given \(given)")
    }

    private func framedText(in value: Any) -> (Text, CGFloat)? {
        let children = Mirror(reflecting: value).children
        if let text = children.first(where: { $0.label == "content" })?.value as? Text,
           let modifier = children.first(where: { $0.label == "modifier" })?.value,
           let width = Mirror(reflecting: modifier).children.first(where: { $0.label == "width" })?.value as? CGFloat {
            return (text, width)
        }
        return children.lazy.compactMap { self.framedText(in: $0.value) }.first
    }

    private func font(in value: Any) -> Font? {
        if let font = value as? Font { return font }
        return Mirror(reflecting: value).children.lazy.compactMap { self.font(in: $0.value) }.first
    }
}
