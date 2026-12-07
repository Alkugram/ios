import Foundation
import Postbox

/// AlkuGram: previous texts of a message, oldest first, captured locally whenever an edit arrives.
public class EditHistoryMessageAttribute: MessageAttribute {
    /// Only the most recent versions are kept: bots that edit a message every few seconds (price
    /// tickers) would otherwise grow the stored message without bound and slow down every re-save.
    public static let maxStoredVersions = 10

    public let previousTexts: [String]

    public init(previousTexts: [String]) {
        self.previousTexts = previousTexts
    }

    required public init(decoder: PostboxDecoder) {
        self.previousTexts = decoder.decodeStringArrayForKey("t")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeStringArray(self.previousTexts, forKey: "t")
    }
}
