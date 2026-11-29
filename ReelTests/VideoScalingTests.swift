import XCTest
@testable import Reel

final class VideoScalingTests: XCTestCase {
    func testGravityAndCycle() {
        XCTAssertEqual(VideoScaling.fit.gravity, .resizeAspect)
        XCTAssertEqual(VideoScaling.fill.gravity, .resizeAspectFill)
        XCTAssertEqual(VideoScaling.stretch.gravity, .resize)
        XCTAssertEqual(VideoScaling.fit.next, .fill)
        XCTAssertEqual(VideoScaling.stretch.next, .fit)
    }

    func testSubtitlesUseTheWholeWindowUnlessLetterboxed() {
        let size = CGSize(width: 1920, height: 800)
        XCTAssertEqual(VideoScaling.fit.subtitleVideoSize(size), size)
        XCTAssertNil(VideoScaling.fill.subtitleVideoSize(size))
        XCTAssertNil(VideoScaling.stretch.subtitleVideoSize(size))
    }

    func testSearchFindsIt() {
        XCTAssertEqual(SettingsSearchItem.matching("stretch").first?.pane, .controls)
    }
}
