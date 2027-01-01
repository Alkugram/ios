import Foundation
import XCTest
import ChatInputDictationEngine

/// Which word is being said at a playback time, and where each word is in the shown text.
final class TranscriptionWordTimingsTests: XCTestCase {
    private let timings = TranscriptionWordTimings(words: [
        TinyASRWord(text: "a,", start: 0.0, end: 0.4),
        TinyASRWord(text: "b", start: 0.5, end: 0.9),
        TinyASRWord(text: "c", start: 1.0, end: 1.3)
    ])

    func testPositionFollowsTheWords() {
        XCTAssertTrue(self.timings.position(at: -0.1) == (nil, 0))
        XCTAssertTrue(self.timings.position(at: 0.2) == (0, 0))
        // Between words the last one stays.
        XCTAssertTrue(self.timings.position(at: 0.45) == (0, 0))
        XCTAssertTrue(self.timings.position(at: 0.6) == (1, 1))
        XCTAssertTrue(self.timings.position(at: 1.25) == (2, 2))
        // Past the last word's end (+ 0.3 s): everything spoken, nothing current.
        XCTAssertTrue(self.timings.position(at: 1.7) == (nil, 3))
    }

    func testRangesInTheShownText() {
        XCTAssertEqual(self.timings.ranges(in: "a, b c"), [NSRange(location: 0, length: 2), NSRange(location: 3, length: 1), NSRange(location: 5, length: 1)])
        // Not this text (a translation, say): no highlighting.
        XCTAssertNil(self.timings.ranges(in: "x y z"))
    }

    func testRangesCountUTF16() {
        let timings = TranscriptionWordTimings(words: [TinyASRWord(text: "Привет,", start: 0.0, end: 0.4), TinyASRWord(text: "😀мир", start: 0.5, end: 0.9)])
        XCTAssertEqual(timings.ranges(in: "Привет, 😀мир"), [NSRange(location: 0, length: 7), NSRange(location: 8, length: 5)])
    }

    /// Khmer: each syllable is a word of its own, written without a space; the highlight follows the syllables.
    func testJoinedSyllablesGetTheirOwnRanges() {
        let timings = TranscriptionWordTimings(words: [TinyASRWord(text: "ក", start: 0.0, end: 0.1), TinyASRWord(text: "ខ", start: 0.1, end: 0.2, joinsPrevious: true)])
        XCTAssertEqual(timings.ranges(in: "កខ"), [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)])
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(self.timings)
        XCTAssertEqual(try JSONDecoder().decode(TranscriptionWordTimings.self, from: data), self.timings)
        XCTAssertEqual(self.timings.startMilliseconds, [0, 500, 1000])
        XCTAssertEqual(self.timings.endMilliseconds, [400, 900, 1300])
    }

    // MARK: The server's and the sender's timestamps

    func testTimestampsBecomeWordsUpToTheNextOne() throws {
        let text = "Hello there. How are you? "
        // The second one points at the space before its word; the third covers a phrase.
        let timings = try XCTUnwrap(TranscriptionWordTimings(text: text, timestamps: [(0, 100), (5, 600), (13, 1200)]))
        XCTAssertEqual(timings.words, ["Hello", "there.", "How are you?"])
        XCTAssertEqual(timings.startMilliseconds, [100, 600, 1200])
        XCTAssertEqual(timings.endMilliseconds, [600, 1200, 1800])
        XCTAssertEqual(timings.ranges(in: text), [NSRange(location: 0, length: 5), NSRange(location: 6, length: 6), NSRange(location: 13, length: 12)])
    }

    func testBrokenTimestampsAreSkipped() throws {
        let text = "one two three"
        let timings = try XCTUnwrap(TranscriptionWordTimings(text: text, timestamps: [(0, 500), (-4, 600), (4, 100), (4, 700), (4, 800), (400, 900)]))
        XCTAssertEqual(timings.words, ["one", "two three"])
        XCTAssertNil(TranscriptionWordTimings(text: text, timestamps: []))
        XCTAssertNil(TranscriptionWordTimings(text: "   ", timestamps: [(0, 0)]))
        XCTAssertNil(TranscriptionWordTimings(text: "", timestamps: [(0, 0)]))
    }

    // MARK: Paragraphs

    private func sentences(_ count: Int) -> String {
        return (0 ..< count).map { "Sentence number \($0) is about forty letters." }.joined(separator: " ")
    }

    func testShortTextAndDividedTextStay() {
        let short = self.sentences(6)
        XCTAssertLessThanOrEqual((short as NSString).length, transcriptionParagraphsMinimumLength)
        XCTAssertEqual(transcriptionParagraphs(short, timings: nil), short)
        let divided = self.sentences(10) + "\n" + self.sentences(10)
        XCTAssertEqual(transcriptionParagraphs(divided, timings: nil), divided)
        let endless = String(repeating: "word ", count: 200)
        XCTAssertEqual(transcriptionParagraphs(endless, timings: nil), endless)
    }

    func testLongTextIsDividedAtSentenceEnds() {
        let text = self.sentences(30)
        let result = transcriptionParagraphs(text, timings: nil)
        let paragraphs = result.components(separatedBy: "\n\n")
        XCTAssertGreaterThan(paragraphs.count, 2)
        XCTAssertEqual(paragraphs.joined(separator: " "), text)
        for paragraph in paragraphs {
            XCTAssertTrue(paragraph.hasSuffix("."))
            XCTAssertTrue(paragraph.hasPrefix("Sentence"))
        }
    }

    func testAPauseEndsAParagraphAndTheWordsAreStillFound() throws {
        let text = self.sentences(12)
        let string = text as NSString
        var timestamps: [(offset: Int, milliseconds: Int)] = []
        var words: [TinyASRWord] = []
        var time = 0.0
        for (index, sentence) in text.components(separatedBy: ". ").enumerated() {
            let offset = string.range(of: sentence).location
            // A second and a half of silence after the fourth sentence.
            time += index == 4 ? 1.5 : 0.1
            timestamps.append((offset, Int(time * 1000.0)))
            words.append(TinyASRWord(text: sentence.hasSuffix(".") ? sentence : sentence + ".", start: time, end: time + 2.0))
            time += 2.0
        }
        let timings = TranscriptionWordTimings(words: words)
        let result = transcriptionParagraphs(text, timings: timings)
        XCTAssertTrue(result.hasPrefix(self.sentences(4) + "\n\n"))
        XCTAssertEqual(timings.ranges(in: result)?.count, 12)
        XCTAssertEqual(TranscriptionWordTimings(text: text, timestamps: timestamps)?.ranges(in: result)?.count, 12)
    }
}
