import Foundation
import Postbox

/// AlkuGram: "track edits and deletions of bot messages" (stored by the app's settings, read here directly
/// because TelegramCore can't depend on the settings module). Off by default.
func alkuGramTracksBotMessages() -> Bool {
    return UserDefaults.standard.bool(forKey: "alkugram.trackBotMessages")
}

func alkuGramIsBotMessage(_ message: Message) -> Bool {
    if let author = message.author as? TelegramUser, author.botInfo != nil {
        return true
    }
    if let peer = message.peers[message.id.peerId] as? TelegramUser, peer.botInfo != nil {
        return true
    }
    return false
}
