import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public extension TelegramEngine.Messages {
    /// AlkuGram (chat export): one page of a chat's history straight from `messages.getHistory`, what the chat itself
    /// loads, newest first and older than `offsetId` (0: from the newest). Nothing is stored. `messages.search` with an
    /// empty query, which `searchMessages` sends for private chats and groups, answers the same pages several times
    /// slower. `totalCount` is the chat's message count as the server reports it.
    func alkuGramHistoryPage(peerId: EnginePeer.Id, offsetId: Int32, limit: Int32) -> Signal<(messages: [EngineMessage], totalCount: Int), NoError> {
        let account = self.account
        let accountPeerId = account.peerId
        return account.postbox.transaction { transaction -> (Api.InputPeer, Bool)? in
            guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer) else {
                return nil
            }
            return (inputPeer, peer.isForumOrMonoForum)
        }
        |> mapToSignal { values -> Signal<(messages: [EngineMessage], totalCount: Int), NoError> in
            guard let (inputPeer, peerIsForum) = values else {
                return .single(([], 0))
            }
            return account.network.request(Api.functions.messages.getHistory(peer: inputPeer, offsetId: offsetId, offsetDate: 0, addOffset: 0, limit: limit, maxId: Int32.max - 1, minId: 0, hash: 0))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<(messages: [EngineMessage], totalCount: Int), NoError> in
                guard let result else {
                    return .single(([], 0))
                }
                let messages: [Api.Message]
                let chats: [Api.Chat]
                let users: [Api.User]
                let totalCount: Int
                switch result {
                case let .channelMessages(data):
                    messages = data.messages
                    chats = data.chats
                    users = data.users
                    totalCount = Int(data.count)
                case let .messages(data):
                    messages = data.messages
                    chats = data.chats
                    users = data.users
                    totalCount = data.messages.count
                case let .messagesSlice(data):
                    messages = data.messages
                    chats = data.chats
                    users = data.users
                    totalCount = Int(data.count)
                case .messagesNotModified:
                    messages = []
                    chats = []
                    users = []
                    totalCount = 0
                }
                return account.postbox.transaction { transaction -> (messages: [EngineMessage], totalCount: Int) in
                    var peers: [PeerId: Peer] = [:]
                    for user in users {
                        if let user = TelegramUser.merge(transaction.getPeer(user.peerId) as? TelegramUser, rhs: user) {
                            peers[user.id] = user
                        }
                    }
                    for chat in chats {
                        if let groupOrChannel = mergeGroupOrChannel(lhs: transaction.getPeer(chat.peerId), rhs: chat) {
                            peers[groupOrChannel.id] = groupOrChannel
                        }
                    }
                    var rendered: [EngineMessage] = []
                    rendered.reserveCapacity(messages.count)
                    for apiMessage in messages {
                        if let message = StoreMessage(apiMessage: apiMessage, accountPeerId: accountPeerId, peerIsForum: peerIsForum), let renderedMessage = locallyRenderedMessage(message: message, peers: peers) {
                            rendered.append(EngineMessage(renderedMessage))
                        }
                    }
                    return (rendered, max(totalCount, rendered.count))
                }
            }
        }
    }
}
