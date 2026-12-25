// SPDX-License-Identifier: MIT
import XCTest
@testable import mtats

final class UpdateChannelTests: XCTestCase {
    func test_allowedChannels_areBetaWhenTicked() {
        let d = temporaryDefaults(); d.set(true, forKey: "receiveBetaUpdates")
        XCTAssertEqual(UpdateChannel.allowedChannels(defaults: d), ["beta"])
    }

    func test_allowedChannels_areEmptyWhenUntickedOrNeverSet() {
        let d = temporaryDefaults()
        XCTAssertEqual(UpdateChannel.allowedChannels(defaults: d), [])
        d.set(false, forKey: "receiveBetaUpdates")
        XCTAssertEqual(UpdateChannel.allowedChannels(defaults: d), [])
    }

    func test_oldBetaSetting_countsAsTickedUntilTheBoxIsChanged() {
        let d = temporaryDefaults(); d.set("beta", forKey: "updateChannel")
        XCTAssertTrue(UpdateChannel.receivesBeta(defaults: d))
        XCTAssertEqual(UpdateChannel.allowedChannels(defaults: d), ["beta"])
    }

    func test_otherOldChannel_countsAsUnticked() {
        let d = temporaryDefaults(); d.set("nightly", forKey: "updateChannel")
        XCTAssertFalse(UpdateChannel.receivesBeta(defaults: d))
    }

    func test_unticking_holdsOnAnInstallWithTheOldSetting_whichStaysAsItWas() {
        let d = temporaryDefaults(); d.set("beta", forKey: "updateChannel")
        UpdateChannel.setReceivesBeta(false, defaults: d)
        XCTAssertFalse(UpdateChannel.receivesBeta(defaults: d))
        XCTAssertEqual(UpdateChannel.allowedChannels(defaults: d), [])
        XCTAssertEqual(d.string(forKey: "updateChannel"), "beta")
    }

    func test_ticking_writesOnlyTheNewKey() {
        let d = temporaryDefaults()
        UpdateChannel.setReceivesBeta(true, defaults: d)
        XCTAssertEqual(d.object(forKey: "receiveBetaUpdates") as? Bool, true)
        XCTAssertNil(d.object(forKey: "updateChannel"))
    }

    // A misspelt Swift signature of an optional delegate method is silently never called.
    func test_updaterDelegate_givesChannelsAndOverridesNoFeed() {
        let delegate = UpdaterDelegate(defaults: temporaryDefaults())
        XCTAssertTrue(delegate.responds(to: NSSelectorFromString("allowedChannelsForUpdater:")))
        XCTAssertFalse(delegate.responds(to: NSSelectorFromString("feedURLStringForUpdater:")))
    }

    // Review Focus: a debug package has no SUFeedURL and must never start the updater.
    func test_updaterDisabled_withoutFeedURL() {
        XCTAssertFalse(UpdateChannel.isEnabled(infoDictionary: ["CFBundleVersion": "1"], isSmokeTest: false))
        XCTAssertFalse(UpdateChannel.isEnabled(infoDictionary: nil, isSmokeTest: false))
    }

    func test_updaterDisabled_inSmokeTest() {
        XCTAssertFalse(UpdateChannel.isEnabled(infoDictionary: ["SUFeedURL": "https://mtats.app/appcast.xml"], isSmokeTest: true))
    }

    func test_updaterEnabled_forReleaseBuild() {
        XCTAssertTrue(UpdateChannel.isEnabled(infoDictionary: ["SUFeedURL": "https://mtats.app/appcast.xml"], isSmokeTest: false))
    }
}
