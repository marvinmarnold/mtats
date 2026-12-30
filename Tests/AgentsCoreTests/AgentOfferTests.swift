// SPDX-License-Identifier: MIT
import XCTest
@testable import AgentsSettings

final class AgentOfferTests: XCTestCase {
    func testEveryStateHasItsWordsAndButtons() {
        func offer(_ status: String) -> (String?, String?, Bool) {
            let o = AgentOffer(status: status)
            return (o.words, o.setUp, o.undo)
        }
        XCTAssert(offer("claude absent\nantigravity absent") == ("Claude Code was not found", nil, false))
        XCTAssert(offer("claude off\nantigravity absent") == (nil, "Set up", false))
        XCTAssert(offer("claude on\nantigravity on") == ("On", nil, true))
        XCTAssert(offer("claude on\nantigravity off") == ("On in Claude Code", "Set up the rest", true))
        XCTAssert(offer("claude changed\nantigravity on") == ("Another status line has replaced it in Claude Code", "Set up again", true))
        XCTAssert(offer("claude changed\nantigravity off") == ("Another status line has replaced it in Claude Code", "Set up again", false))
        XCTAssert(offer("claude error /x is not a JSON object; nothing changed\nantigravity on") == ("/x is not a JSON object; nothing changed", nil, false))
    }
}
