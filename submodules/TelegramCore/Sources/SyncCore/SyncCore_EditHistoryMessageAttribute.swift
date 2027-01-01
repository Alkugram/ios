import Foundation
import Postbox

/// AlkuGram: previous texts and photos of a message, oldest first, captured locally whenever an edit arrives.
public class EditHistoryMessageAttribute: MessageAttribute {
    /// Only the most recent versions are kept: bots that edit a message every few seconds (price
    /// tickers) would otherwise grow the stored message without bound and slow down every re-save.
    public static let maxStoredVersions = 10
    public static let maxStoredPhotos = 5

    public let previousTexts: [String]
    public let previousPhotos: [TelegramMediaImage]

    public init(previousTexts: [String], previousPhotos: [TelegramMediaImage] = []) {
        self.previousTexts = previousTexts
        self.previousPhotos = previousPhotos
    }

    required public init(decoder: PostboxDecoder) {
        self.previousTexts = decoder.decodeStringArrayForKey("t")
        self.previousPhotos = decoder.decodeObjectArrayWithDecoderForKey("p")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeStringArray(self.previousTexts, forKey: "t")
        if !self.previousPhotos.isEmpty {
            encoder.encodeObjectArray(self.previousPhotos, forKey: "p")
        } else {
            encoder.encodeNil(forKey: "p")
        }
    }

    /// The history of a message that changes from the previous content to the updated one; nil for none. With `records` false
    /// what is already kept stays and nothing is added.
    static func updated(previousText: String, updatedText: String, previousMedia: [Media], updatedMedia: [Media], previousAttributes: [MessageAttribute], records: Bool) -> EditHistoryMessageAttribute? {
        let current = previousAttributes.first(where: { $0 is EditHistoryMessageAttribute }) as? EditHistoryMessageAttribute
        var texts = current?.previousTexts ?? []
        var photos = current?.previousPhotos ?? []
        if records {
            if previousText != updatedText && !previousText.isEmpty && texts.last != previousText {
                texts.append(previousText)
            }
            // A photo is replaced by another photo or a video. A disappearing one is not kept, nor one still being sent.
            if updatedMedia.contains(where: { $0 is TelegramMediaImage || $0 is TelegramMediaFile }) && !previousAttributes.contains(where: { $0 is AutoclearTimeoutMessageAttribute }) {
                for case let photo as TelegramMediaImage in previousMedia where photo.imageId.namespace == Namespaces.Media.CloudImage {
                    if updatedMedia.contains(where: { $0.id == photo.imageId }) || photos.last?.imageId == photo.imageId {
                        continue
                    }
                    photos.append(photo)
                }
            }
        }
        if texts.isEmpty && photos.isEmpty {
            return nil
        }
        return EditHistoryMessageAttribute(previousTexts: Array(texts.suffix(EditHistoryMessageAttribute.maxStoredVersions)), previousPhotos: Array(photos.suffix(EditHistoryMessageAttribute.maxStoredPhotos)))
    }
}
