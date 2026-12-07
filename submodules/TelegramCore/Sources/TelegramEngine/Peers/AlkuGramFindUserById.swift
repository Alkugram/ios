import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// AlkuGram: a user by numeric ID. First the local database (anyone this account has seen: a common chat, a
/// message, a mention); otherwise `users.getUsers` with access hash 0, which the server answers for users the
/// account is allowed to see without a hash and refuses for the rest. Nil when neither works.
func _internal_alkuGramFindUser(account: Account, id: Int64) -> Signal<EnginePeer?, NoError> {
    guard id > 0 else {
        return .single(nil)
    }
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
    let accountPeerId = account.peerId
    let postbox = account.postbox
    let network = account.network
    return postbox.transaction { transaction -> EnginePeer? in
        return transaction.getPeer(peerId).flatMap(EnginePeer.init)
    }
    |> mapToSignal { local -> Signal<EnginePeer?, NoError> in
        if let local {
            return .single(local)
        }
        return network.request(Api.functions.users.getUsers(id: [.inputUser(.init(userId: id, accessHash: 0))]))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<[Api.User]?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { users -> Signal<EnginePeer?, NoError> in
            guard let users, users.contains(where: { $0.peerId == peerId }) else {
                return .single(nil)
            }
            return postbox.transaction { transaction -> EnginePeer? in
                // An `userEmpty` answer parses to no peer, so it stays nil.
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(users: users))
                return transaction.getPeer(peerId).flatMap(EnginePeer.init)
            }
        }
    }
}
