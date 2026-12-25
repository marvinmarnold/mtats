// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class UpdateReminderTests: XCTestCase {
    private var activations = 0
    private func reminder() -> UpdateReminder { UpdateReminder { self.activations += 1 } }

    func test_scheduledUpdateNotInImmediateFocus_isDeclined() {
        XCTAssertFalse(UpdateReminder.updaterShows(inImmediateFocus: false))
    }

    func test_scheduledUpdateInImmediateFocus_isLeftToTheUpdater() {
        XCTAssertTrue(UpdateReminder.updaterShows(inImmediateFocus: true))
    }

    func test_declinedUpdate_setsTheRowAndDoesNotActivate() {
        let r = reminder()
        r.willShow(updaterShowsIt: false)
        XCTAssertTrue(r.updateAvailable)
        XCTAssertEqual(activations, 0)
    }

    // A check the person started, or a scheduled one in immediate focus: the updater shows it.
    func test_updateTheUpdaterShows_activatesTheAppAndSetsNoRow() {
        let r = reminder()
        r.willShow(updaterShowsIt: true)
        XCTAssertFalse(r.updateAvailable)
        XCTAssertEqual(activations, 1)
    }

    func test_attention_clearsTheRow() {
        let delegate = UserDriverDelegate()
        delegate.reminder.willShow(updaterShowsIt: false)
        delegate.reminder.clear()
        XCTAssertFalse(delegate.reminder.updateAvailable)
    }

    func test_endOfTheSession_clearsTheRow() {
        let delegate = UserDriverDelegate()
        delegate.reminder.willShow(updaterShowsIt: false)
        delegate.standardUserDriverWillFinishUpdateSession()
        XCTAssertFalse(delegate.reminder.updateAvailable)
    }

    // A misspelt Swift signature of an optional delegate method is silently never called.
    func test_userDriverDelegate_declaresGentleRemindersAndIsAskedAndTold() {
        let delegate = UserDriverDelegate()
        XCTAssertTrue(delegate.supportsGentleScheduledUpdateReminders)
        for selector in [
            "supportsGentleScheduledUpdateReminders",
            "standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:",
            "standardUserDriverWillHandleShowingUpdate:forUpdate:state:",
            "standardUserDriverDidReceiveUserAttentionForUpdate:",
            "standardUserDriverWillFinishUpdateSession",
        ] {
            XCTAssertTrue(delegate.responds(to: NSSelectorFromString(selector)), selector)
        }
    }
}
