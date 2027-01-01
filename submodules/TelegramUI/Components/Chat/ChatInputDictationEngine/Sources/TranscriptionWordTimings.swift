import Foundation

/// When each word of an on-device transcription is said, from tinyasr's whole-file mode: what playback highlights
/// (`ChatMessageInteractiveFileNode`). Stored with the message as local derived data; server transcriptions have none.
/// Values only.
public struct TranscriptionWordTimings: Codable, Equatable {
    public var words: [String]
    public var startMilliseconds: [Int32]
    public var endMilliseconds: [Int32]

    /// After the last word's end the highlight lingers this long, then everything counts as spoken.
    private static let tail: Double = 0.3

    public init(words: [TinyASRWord]) {
        self.words = words.map(\.text)
        self.startMilliseconds = words.map { Int32(($0.start * 1000.0).rounded()) }
        self.endMilliseconds = words.map { Int32(($0.end * 1000.0).rounded()) }
    }

    /// The times the server or the sender gave (`transcription_timestamps`, layer 239): each is where a word or a whole
    /// phrase starts, as a UTF-16 offset in `text`, and covers the text up to the next one. nil when none is usable.
    public init?(text: String, timestamps: [(offset: Int, milliseconds: Int)]) {
        let string = text as NSString
        func isWhitespace(_ index: Int) -> Bool {
            guard let scalar = Unicode.Scalar(string.character(at: index)) else {
                return false
            }
            return CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        var length = string.length
        while length > 0, isWhitespace(length - 1) {
            length -= 1
        }

        var starts: [Int] = []
        var times: [Int] = []
        for timestamp in timestamps {
            guard timestamp.offset >= 0, timestamp.milliseconds >= 0, timestamp.milliseconds >= times.last ?? 0, timestamp.milliseconds <= Int(Int32.max) - 1000 else {
                continue
            }
            // It may point at the space before the word.
            var start = timestamp.offset
            while start < length, isWhitespace(start) {
                start += 1
            }
            guard start < length, start > starts.last ?? -1 else {
                continue
            }
            starts.append(start)
            times.append(timestamp.milliseconds)
        }
        guard !starts.isEmpty else {
            return nil
        }

        self.words = []
        self.startMilliseconds = []
        self.endMilliseconds = []
        for index in 0 ..< starts.count {
            var end = index + 1 < starts.count ? starts[index + 1] : length
            while end > starts[index] + 1, isWhitespace(end - 1) {
                end -= 1
            }
            self.words.append(string.substring(with: NSRange(location: starts[index], length: end - starts[index])))
            self.startMilliseconds.append(Int32(times[index]))
            self.endMilliseconds.append(Int32(index + 1 < times.count ? times[index + 1] : times[index] + 600))
        }
    }

    /// Words `0 ..< spoken` have been said; `current` is the one being said. Before the first word: (nil, 0). Between
    /// two words the earlier one stays current. Past the last word's end (and a short tail): (nil, count).
    public func position(at seconds: Double) -> (current: Int?, spoken: Int) {
        let count = min(self.words.count, self.startMilliseconds.count, self.endMilliseconds.count)
        guard count > 0 else {
            return (nil, 0)
        }
        let milliseconds = seconds * 1000.0
        if milliseconds < Double(self.startMilliseconds[0]) {
            return (nil, 0)
        }
        if milliseconds > Double(self.endMilliseconds[count - 1]) + TranscriptionWordTimings.tail * 1000.0 {
            return (nil, count)
        }
        // The last word starting at or before the time.
        var lower = 0
        var upper = count - 1
        while lower < upper {
            let middle = (lower + upper + 1) / 2
            if Double(self.startMilliseconds[middle]) <= milliseconds {
                lower = middle
            } else {
                upper = middle - 1
            }
        }
        return (lower, lower)
    }

    /// Each word's UTF-16 range in `text`, found in order from where the previous one ended; nil when a word isn't
    /// there (the shown text isn't the transcription, e.g. a translation). A phrase of several words is found even where
    /// paragraphs changed the space inside it (`transcriptionParagraphs`).
    public func ranges(in text: String) -> [NSRange]? {
        let string = text as NSString
        var ranges: [NSRange] = []
        var location = 0
        for word in self.words {
            var wordRange: NSRange?
            for part in word.components(separatedBy: .whitespacesAndNewlines) where !part.isEmpty {
                let range = string.range(of: part, options: [.literal], range: NSRange(location: location, length: string.length - location))
                if range.location == NSNotFound {
                    return nil
                }
                wordRange = wordRange.map { NSUnionRange($0, range) } ?? range
                location = range.location + range.length
            }
            guard let wordRange else {
                return nil
            }
            ranges.append(wordRange)
        }
        return ranges
    }
}
