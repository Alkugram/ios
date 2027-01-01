import Foundation
import Postbox
internal import TelegramApi

func audioTranscriptionTimestamps(_ apiTimestamps: [Api.TranscriptionTimestamp]?) -> [AudioTranscriptionMessageAttribute.Timestamp] {
    guard let apiTimestamps else {
        return []
    }
    return apiTimestamps.map { apiTimestamp in
        switch apiTimestamp {
        case let .transcriptionTimestamp(data):
            return AudioTranscriptionMessageAttribute.Timestamp(offset: data.offset, milliseconds: data.timeMs)
        }
    }
}

/// The text of a voice or round video message sent with `transcribed` (layer 239) is what is said in it, not a caption:
/// it becomes the message's transcription, and the message is stored without text. nil: the text is a usual one.
func senderAudioTranscription(isTranscribed: Bool, text: String, timestamps: [Api.TranscriptionTimestamp]?, media: [Media]) -> AudioTranscriptionMessageAttribute? {
    guard isTranscribed, !text.isEmpty else {
        return nil
    }
    guard media.contains(where: { media in
        guard let file = media as? TelegramMediaFile else {
            return false
        }
        return file.isVoice || file.isInstantVideo
    }) else {
        return nil
    }
    return AudioTranscriptionMessageAttribute(id: 0, text: text, isPending: false, didRate: true, error: nil, timestamps: audioTranscriptionTimestamps(timestamps), isFromSender: true)
}
