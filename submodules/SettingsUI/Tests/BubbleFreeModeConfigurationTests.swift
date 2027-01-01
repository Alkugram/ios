import XCTest
import TelegramCore
@testable import SettingsUI

/// AlkuGram offers the bubble-free mode's settings (the Bubble Mode switch, the New York text choice) to everybody, whatever
/// the server says.
final class BubbleFreeModeConfigurationTests: XCTestCase {
    private func configuration(_ value: JSON) -> AppConfiguration {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["ios_bubble_free_mode": value])
        return configuration
    }

    func testEverybodyHasIt() {
        XCTAssertTrue(isBubbleFreeModeAvailable(appConfiguration: AppConfiguration.defaultValue))
        XCTAssertTrue(isBubbleFreeModeAvailable(appConfiguration: self.configuration(.bool(true))))
        XCTAssertTrue(isBubbleFreeModeAvailable(appConfiguration: self.configuration(.bool(false))))
    }

    func testSettingsShowWhereAvailable() {
        XCTAssertTrue(showsBubbleFreeModeSetting(isBubbleFreeModeAvailable: true, isInUse: false))
        XCTAssertTrue(showsBubbleFreeModeSetting(isBubbleFreeModeAvailable: true, isInUse: true))
    }

    /// Bubbles already off, or New York already chosen: the setting stays, so that it can be turned back.
    func testSettingsHiddenElseUnlessInUse() {
        XCTAssertFalse(showsBubbleFreeModeSetting(isBubbleFreeModeAvailable: false, isInUse: false))
        XCTAssertTrue(showsBubbleFreeModeSetting(isBubbleFreeModeAvailable: false, isInUse: true))
    }
}
