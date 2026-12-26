// SPDX-License-Identifier: MIT
import SwiftUI
import XCTest
@testable import mtats

final class GPUIconTests: XCTestCase {
    /// SF Symbols has no graphics-card glyph, so the GPU icon is drawn; it must actually paint pixels.
    @MainActor func test_gpuGlyph_rendersVisiblePixels() throws {
        let renderer = ImageRenderer(content: WidgetIcon(name: "mtats.gpu", side: 32).foregroundStyle(.black))
        renderer.scale = 2
        let cg = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
        XCTAssertTrue(data.contains { $0 != 0 }, "glyph rendered fully transparent")
    }
}
