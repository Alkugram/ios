import Foundation

/// "Divide into paragraphs" (Transcription settings): a transcription longer than `transcriptionParagraphsMinimumLength`
/// is shown in paragraphs. The text itself is stored as it came; only what is shown is divided, so the switch works on
/// every transcription, a server's included.
public let transcriptionParagraphsMinimumLength = 300

/// Divides `text` at sentence ends: a paragraph ends where the speaker paused (when `timings` tell), and otherwise once
/// it has grown long enough. A text that is short, already divided, or has no sentence ends comes back as it was.
public func transcriptionParagraphs(_ text: String, timings: TranscriptionWordTimings?) -> String {
    let string = text as NSString
    guard string.length > transcriptionParagraphsMinimumLength, !text.contains("\n") else {
        return text
    }

    // A pause this long between two sentences starts a new thought; without one a paragraph ends by its length.
    let pauseMilliseconds: Int32 = 900
    let minimumLength = 120
    let preferredLength = 200
    let sentenceEnds: Set<Character> = [".", "!", "?", "\u{2026}", "\u{3002}", "\u{ff1f}", "\u{ff01}", "\u{061f}", "\u{06d4}", "\u{0964}"]
    let closings: Set<Character> = ["\"", "\u{201d}", "\u{00bb}", ")", "'", "\u{2019}"]

    // The pause before the word that starts at a UTF-16 offset.
    var pauses: [Int: Int32] = [:]
    if let timings, let ranges = timings.ranges(in: text), ranges.count == timings.startMilliseconds.count, ranges.count == timings.endMilliseconds.count {
        for index in 1 ..< max(1, ranges.count) {
            pauses[ranges[index].location] = timings.startMilliseconds[index] - timings.endMilliseconds[index - 1]
        }
    }

    var result = ""
    var paragraph = ""
    var paragraphLength = 0
    var remaining = string.length
    var offset = 0
    var sentenceEnded = false
    for character in text {
        let characterLength = String(character).utf16.count
        if character == " ", sentenceEnded, paragraphLength >= minimumLength, remaining - characterLength >= minimumLength / 2 {
            let pause = pauses[offset + characterLength] ?? 0
            if pause >= pauseMilliseconds || paragraphLength >= preferredLength {
                result.append(paragraph)
                result.append("\n\n")
                paragraph = ""
                paragraphLength = 0
                offset += characterLength
                remaining -= characterLength
                sentenceEnded = false
                continue
            }
        }
        paragraph.append(character)
        paragraphLength += characterLength
        offset += characterLength
        remaining -= characterLength
        if sentenceEnds.contains(character) {
            sentenceEnded = true
        } else if !closings.contains(character) {
            sentenceEnded = false
        }
    }
    result.append(paragraph)
    return result
}
