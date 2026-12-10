import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public extension TelegramEngine.Messages {
    /// AlkuGram: the copy of a channel post in the channel's discussion group, the message the group's replies to the
    /// post are threaded under. The server gives a post with inline buttons no comments thread
    /// (`messages.getDiscussionMessage` answers `MSG_ID_INVALID`), yet still forwards it to the group, so its comments
    /// can be opened as the replies to that copy. Found among the group's messages around the post's date; nil when the
    /// channel has no discussion group, the group cannot be read, or the copy is not there.
    func alkuGramDiscussionCopy(postId: EngineMessage.Id) -> Signal<EngineMessage.Id?, NoError> {
        let account = self.account
        return account.postbox.transaction { transaction -> (Api.InputPeer, PeerId, Int32)? in
            guard let cachedData = transaction.getPeerCachedData(peerId: postId.peerId) as? CachedChannelData, case let .known(groupIdValue) = cachedData.linkedDiscussionPeerId, let groupId = groupIdValue else {
                return nil
            }
            guard let group = transaction.getPeer(groupId), let inputPeer = apiInputPeer(group) else {
                return nil
            }
            guard let post = transaction.getMessage(postId) else {
                return nil
            }
            return (inputPeer, groupId, post.timestamp)
        }
        |> mapToSignal { data -> Signal<EngineMessage.Id?, NoError> in
            guard let (inputPeer, groupId, timestamp) = data else {
                return .single(nil)
            }
            // The copy is made when the post goes out: the group's messages up to a minute after it hold it.
            return account.network.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: 0, offsetDate: timestamp + 60, addOffset: 0, limit: 30, maxId: 0, minId: 0, hash: 0))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                return .single(nil)
            }
            |> map { result -> EngineMessage.Id? in
                guard let result else {
                    return nil
                }
                let apiMessages: [Api.Message]
                switch result {
                case let .messages(data):
                    apiMessages = data.messages
                case let .messagesSlice(data):
                    apiMessages = data.messages
                case let .channelMessages(data):
                    apiMessages = data.messages
                case .messagesNotModified:
                    apiMessages = []
                }
                for apiMessage in apiMessages {
                    guard let message = StoreMessage(apiMessage: apiMessage, accountPeerId: account.peerId, peerIsForum: false), case let .Id(id) = message.id, id.peerId == groupId else {
                        continue
                    }
                    // The copy names the post twice: its forward header and the saved-from reference.
                    if let forwardInfo = message.forwardInfo, forwardInfo.sourceMessageId == postId {
                        return id
                    }
                    if message.attributes.contains(where: { ($0 as? SourceReferenceMessageAttribute)?.messageId == postId }) {
                        return id
                    }
                }
                return nil
            }
        }
    }
}
