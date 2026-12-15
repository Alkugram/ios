import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// AlkuGram: an anonymous gift on the user's own profile carries no sender, but its service message sits in the chat
/// with the sender, and ids of private-chat messages are global to the account. Fetching the message by that id gives
/// the chat, hence the sender. The users of the answer are stored, so the sender can be shown and opened.
func _internal_alkuGiftMessagePeerId(account: Account, messageId: Int32) -> Signal<PeerId?, NoError> {
    #if ALKUGRAM_APPSTORE
    // An anonymous gift stays anonymous, as in Telegram.
    let _ = (account, messageId)
    return .single(nil)
    #else
    let accountPeerId = account.peerId
    let postbox = account.postbox
    return account.network.request(Api.functions.messages.getMessages(id: [Api.InputMessage.inputMessageID(.init(id: messageId))]))
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<PeerId?, NoError> in
        guard let result else {
            return .single(nil)
        }
        let apiMessages: [Api.Message]
        let chats: [Api.Chat]
        let users: [Api.User]
        switch result {
        case let .messages(data):
            apiMessages = data.messages
            chats = data.chats
            users = data.users
        case let .messagesSlice(data):
            apiMessages = data.messages
            chats = data.chats
            users = data.users
        case let .channelMessages(data):
            apiMessages = data.messages
            chats = data.chats
            users = data.users
        case .messagesNotModified:
            return .single(nil)
        }
        return postbox.transaction { transaction -> PeerId? in
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
            for apiMessage in apiMessages {
                guard let message = StoreMessage(apiMessage: apiMessage, accountPeerId: accountPeerId, peerIsForum: false) else {
                    continue
                }
                let peerId = message.id.peerId
                if peerId.namespace == Namespaces.Peer.CloudUser && peerId != accountPeerId {
                    return peerId
                }
            }
            return nil
        }
    }
    #endif
}
