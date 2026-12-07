import Foundation
import Postbox

/// AlkuGram: a local index of replies to my own stories, filled from incoming messages as they arrive.
/// Stories older than the index's start are found by scanning the chats instead (see `_internal_alkuStoryReplies`).
enum AlkuGramStoryReplyIndex {
    private static func key(_ accountPeerId: PeerId, _ storyId: Int32) -> String {
        return "alkugram.storyReplies.\(accountPeerId.toInt64()).\(storyId)"
    }
    
    private static func baselineKey(_ accountPeerId: PeerId) -> String {
        return "alkugram.storyReplies.baseline.\(accountPeerId.toInt64())"
    }
    
    /// The moment from which replies are indexed as they arrive; set once.
    static func baseline(accountPeerId: PeerId) -> Int32 {
        let defaults = UserDefaults.standard
        let value = defaults.integer(forKey: baselineKey(accountPeerId))
        if value != 0 {
            return Int32(value)
        }
        let now = Int32(Date().timeIntervalSince1970)
        defaults.set(Int(now), forKey: baselineKey(accountPeerId))
        return now
    }
    
    static func record(messages: [StoreMessage], accountPeerId: PeerId) {
        var touched = false
        for message in messages {
            guard message.flags.contains(.Incoming), case let .Id(id) = message.id else {
                continue
            }
            for attribute in message.attributes {
                if let attribute = attribute as? ReplyStoryAttribute, attribute.storyId.peerId == accountPeerId {
                    if !touched {
                        _ = baseline(accountPeerId: accountPeerId)
                        touched = true
                    }
                    let defaults = UserDefaults.standard
                    let k = key(accountPeerId, attribute.storyId.id)
                    var list = defaults.stringArray(forKey: k) ?? []
                    let entry = "\(id.peerId.toInt64()):\(id.id)"
                    if !list.contains(entry) {
                        list.append(entry)
                        defaults.set(list, forKey: k)
                    }
                    break
                }
            }
        }
    }
    
    static func recorded(accountPeerId: PeerId, storyId: Int32) -> [MessageId] {
        var result: [MessageId] = []
        for entry in UserDefaults.standard.stringArray(forKey: key(accountPeerId, storyId)) ?? [] {
            let parts = entry.split(separator: ":")
            if parts.count == 2, let peer = Int64(parts[0]), let id = Int32(parts[1]) {
                result.append(MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: id))
            }
        }
        return result
    }
}
