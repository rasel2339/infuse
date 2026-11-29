import XCTest
@testable import Reel

final class SettingsSearchTests: XCTestCase {
    func testFindsSettingsByNameOrKeyword() {
        XCTAssertEqual(SettingsSearchItem.matching("swipe").first?.pane, .controls)
        XCTAssertTrue(SettingsSearchItem.matching("api key").contains { $0.pane == .downloads })
        XCTAssertTrue(SettingsSearchItem.matching("AirPods").allSatisfy { $0.pane == .audio })
        XCTAssertEqual(SettingsSearchItem.matching("subtitle size").map(\.title), ["Subtitle size"])
    }

    func testEmptyOrUnknownQueries() {
        XCTAssertTrue(SettingsSearchItem.matching("   ").isEmpty)
        XCTAssertTrue(SettingsSearchItem.matching("zzzz").isEmpty)
        XCTAssertTrue(SettingsPane.audio.matches(""))
        XCTAssertTrue(SettingsPane.audio.matches("atmos"))
        XCTAssertFalse(SettingsPane.about.matches("atmos"))
    }
}
