import XCTest
@testable import ChatMessageDateAndStatusNode

/// AlkuGram's additions to a message's date, the same with a bubble and without one.
final class AlkuGramDateTextTests: XCTestCase {
    func testPlainTimeStaysAsItIs() {
        XCTAssertEqual(alkuGramDateText("12:30", editedLabel: nil, messageId: nil), "12:30")
    }

    func testMarksStandBeforeTheTime() {
        XCTAssertEqual(alkuGramDateText("🗑 12:30", editedLabel: "✏️ edited", messageId: nil), "✏️ edited 🗑 12:30")
        XCTAssertEqual(alkuGramDateText("12:30", editedLabel: "✏️ edited", messageId: 57), "#57 · ✏️ edited 12:30")
    }

    func testViews() {
        XCTAssertEqual(alkuGramViewsText(1234567, extras: nil, format: alkuGramFullCountString), "1.234.567")
        let extras = AlkuGramStatusExtras(viewsGain: 1500, messageId: 57, forwardCount: 12)
        XCTAssertEqual(alkuGramViewsText(1234567, extras: extras, format: alkuGramFullCountString), "1.234.567 (+1.500) ↗\u{FE0E}12")
        XCTAssertEqual(alkuGramViewsText(1234567, extras: extras, format: { _ in "1.2M" }), "1.2M (+1.2M) ↗\u{FE0E}1.2M")
    }
}
