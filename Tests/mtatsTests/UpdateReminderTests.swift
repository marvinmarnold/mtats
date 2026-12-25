// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class UpdateReminderTests: XCTestCase {
    private var activations = 0
    private func reminder() -> UpdateReminder { UpdateReminder { self.activations += 1 } }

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

    // The delegate methods are reached as the updater reaches them, with stand-ins for its own objects, which
    // they never look at. Only values that activate nothing are passed to the one that may activate.
    private typealias Should = @convention(c) (AnyObject, Selector, AnyObject, Bool) -> Bool

    private func updaterShows(_ delegate: UserDriverDelegate, inImmediateFocus: Bool) -> Bool {
        let should = NSSelectorFromString("standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:")
        return unsafeBitCast(delegate.method(for: should), to: Should.self)(delegate, should, NSObject(), inImmediateFocus)
    }

    func test_delegate_leavesAScheduledUpdateInImmediateFocusToTheUpdater() {
        XCTAssertTrue(updaterShows(UserDriverDelegate(), inImmediateFocus: true))
    }

    func test_delegate_declinesOutOfFocus_setsTheRow_andAttentionClearsIt() {
        typealias Will = @convention(c) (AnyObject, Selector, Bool, AnyObject, AnyObject) -> Void
        let delegate = UserDriverDelegate()
        let will = NSSelectorFromString("standardUserDriverWillHandleShowingUpdate:forUpdate:state:")
        XCTAssertFalse(updaterShows(delegate, inImmediateFocus: false))
        unsafeBitCast(delegate.method(for: will), to: Will.self)(delegate, will, false, NSObject(), NSObject())
        XCTAssertTrue(delegate.reminder.updateAvailable)
        delegate.perform(NSSelectorFromString("standardUserDriverDidReceiveUserAttentionForUpdate:"), with: NSObject())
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
