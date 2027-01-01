import Foundation
import Postbox
import SwiftSignalKit

#if !ALKUGRAM_APPSTORE
/// AlkuGram: a plugin's `messages.deleteHistory` finished on the server for the private chat `peerId`, up to `maxId`
/// (0: the whole history). The user deleted these messages, so they go from this device too, as when the app clears or
/// deletes a chat itself. Without this the deletion came back later as a remote one: the messages stayed, marked
/// deleted, and so did an empty chat in the list.
///
/// `justClear` keeps the chat in the list, empty. What came after `maxId` stays, and the chat with it. `pts` and
/// `ptsCount` are the server's answer (`messages.affectedHistory`).
public func alkuGramApplyPluginDeletedHistory(account: Account, peerId: EnginePeer.Id, maxId: Int32, justClear: Bool, pts: Int32, ptsCount: Int32) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Void in
        guard peerId.namespace == Namespaces.Peer.CloudUser else {
            return
        }
        if let topIndex = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud) {
            let lastId = maxId > 0 ? min(maxId, topIndex.id.id) : topIndex.id.id
            if lastId >= 1 {
                transaction.deleteMessagesInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, minId: 1, maxId: lastId, forEachMedia: nil)
            }
            if topIndex.id.id > lastId {
                return
            }
            raiseHistoryAnchor(transaction: transaction, peerId: peerId, to: topIndex.id.id)
            if justClear {
                // The empty message that keeps a cleared chat listed (`_internal_clearHistoryInteractively`).
                let _ = transaction.addMessages([StoreMessage(id: topIndex.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: topIndex.timestamp, flags: StoreMessageFlags(), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [TelegramMediaAction(action: .historyCleared)])], location: .Random)
            }
        }
        if !justClear {
            transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
        }
    }
    |> afterNext { _ in
        account.stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
    }
}
#endif
