import XCTest
import MediaScrubberComponent

final class MediaScrubberPreciseTrimTests: XCTestCase {
    func testFollowsTheFingerUntilItRests() {
        var trim = MediaScrubberPreciseTrim()
        trim.begin(at: 10.0)
        XCTAssertTrue(trim.move(to: 40.0))
        XCTAssertEqual(trim.handleX(for: 40.0), 40.0)
        XCTAssertTrue(trim.didDrag)
        XCTAssertFalse(trim.wasPrecise)
    }

    func testMovesSlowerFromWhereItRested() {
        var trim = MediaScrubberPreciseTrim()
        trim.begin(at: 10.0)
        _ = trim.move(to: 50.0)
        XCTAssertTrue(trim.activate(duration: 25.0))
        XCTAssertFalse(trim.activate(duration: 25.0))
        XCTAssertFalse(trim.move(to: 80.0))
        XCTAssertEqual(trim.handleX(for: 50.0), 50.0)
        XCTAssertEqual(trim.handleX(for: 80.0), 53.0)
        XCTAssertTrue(trim.wasPrecise)
    }

    func testFactorGrowsWithTheVideo() {
        XCTAssertEqual(MediaScrubberPreciseTrim.factor(duration: 1.0), 2.0)
        XCTAssertEqual(MediaScrubberPreciseTrim.factor(duration: 15.0), 6.0)
        XCTAssertEqual(MediaScrubberPreciseTrim.factor(duration: 300.0), 12.0)
        XCTAssertEqual(MediaScrubberPreciseTrim.factor(duration: 0.0), 1.0)
    }
}
