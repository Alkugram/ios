import Foundation
import Postbox
import SwiftSignalKit

/// AlkuGram: replies to my story arrive as ordinary messages in the viewer's chat, marked with `ReplyStoryAttribute`.
/// There is no server-side list of them, so the local history of private chats is scanned (recent messages only).
func _internal_alkuStoryReplies(account: Account, storyId: StoryId, storyTimestamp: Int32) -> Signal<[EngineMessage], NoError> {
    let accountPeerId = account.peerId
    return account.postbox.transaction { transaction -> [EngineMessage] in
        var result: [Message] = []
        for id in AlkuGramStoryReplyIndex.recorded(accountPeerId: accountPeerId, storyId: storyId.id) {
            if let message = transaction.getMessage(id) {
                result.append(message)
            }
        }
        // Stories from before the index began are found by scanning the chats.
        if storyTimestamp >= AlkuGramStoryReplyIndex.baseline(accountPeerId: accountPeerId) {
            result.sort(by: { $0.timestamp > $1.timestamp })
            return result.map(EngineMessage.init)
        }
        var peerIds = Set<PeerId>()
        for groupId in [PeerGroupId.root, PeerGroupId.group(1)] {
            for peer in transaction.getChatListPeers(groupId: groupId, filterPredicate: nil, additionalFilter: nil) {
                if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id != accountPeerId {
                    peerIds.insert(peer.id)
                }
            }
        }
        let known = Set(result.map { $0.id })
        for peerId in peerIds {
            var reachedStoryDate = false
            transaction.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, limit: 150, { message in
                // History runs newest to oldest: nothing before the story's publication can reply to it.
                if reachedStoryDate || message.timestamp < storyTimestamp {
                    reachedStoryDate = true
                    return false
                }
                if message.flags.contains(.Incoming), !known.contains(message.id) {
                    for attribute in message.attributes {
                        if let attribute = attribute as? ReplyStoryAttribute, attribute.storyId == storyId {
                            result.append(message)
                            break
                        }
                    }
                }
                return true
            })
        }
        result.sort(by: { $0.timestamp > $1.timestamp })
        return result.map(EngineMessage.init)
    }
}
