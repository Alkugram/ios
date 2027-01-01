import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

public enum CollectibleUsernameAssignment: Equatable {
    case assigned
    /// The wallet has to send this first: `amount` nanograms with the contract message `payload` to `address`.
    case transaction(address: String, payload: Data, amount: Int64)
}

public enum CollectibleUsernameAssignmentError: Error, Equatable {
    /// The username is not in the account's wallet any more.
    case notOwned
    case invalidTarget
    /// The target has as many active usernames as it may.
    case activeLimitReached
    case notFound
    case floodWait(seconds: Int32)
    case generic(String)
    
    init(_ error: MTRpcError) {
        let description = error.errorDescription ?? ""
        if description.hasPrefix("FLOOD_WAIT_") {
            self = .floodWait(seconds: Int32(description.dropFirst("FLOOD_WAIT_".count)) ?? 60)
            return
        }
        switch description {
        case "COLLECTIBLE_NFT_NOT_OWNED":
            self = .notOwned
        case "ASSIGN_OWNER_INVALID":
            self = .invalidTarget
        case "USERNAMES_ACTIVE_TOO_MUCH":
            self = .activeLimitReached
        case "COLLECTIBLE_INVALID", "COLLECTIBLE_NOT_FOUND":
            self = .notFound
        default:
            self = .generic(description)
        }
    }
}

public struct CollectibleUsernameTargets: Equatable {
    public struct Item: Equatable {
        public let peer: EnginePeer
        /// Subscribers or members; nil when the server names none.
        public let memberCount: Int32?
        
        public init(peer: EnginePeer, memberCount: Int32?) {
            self.peer = peer
            self.memberCount = memberCount
        }
    }
    
    public let channels: [Item]
    public let groups: [Item]
    public let bots: [Item]
}

func _internal_assignCollectibleUsername(account: Account, username: String, peerId: PeerId?) -> Signal<CollectibleUsernameAssignment, CollectibleUsernameAssignmentError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return peerId.flatMap(transaction.getPeer).flatMap(apiInputPeer)
    }
    |> castError(CollectibleUsernameAssignmentError.self)
    |> mapToSignal { inputPeer -> Signal<CollectibleUsernameAssignment, CollectibleUsernameAssignmentError> in
        // Never without the peer that was picked: the request would then mean the wallet.
        guard peerId == nil || inputPeer != nil else {
            return .fail(.invalidTarget)
        }
        return account.network.request(Api.functions.fragment.assignUsername(flags: inputPeer != nil ? (1 << 0) : 0, peer: inputPeer, username: username), automaticFloodWait: false)
        |> mapError(CollectibleUsernameAssignmentError.init)
        |> map { result -> CollectibleUsernameAssignment in
            switch result {
            case .assignUsernameResultAssigned:
                return .assigned
            case let .assignUsernameResultWallet(data):
                return .transaction(address: data.nftAddress, payload: data.payload.makeData(), amount: data.amount)
            }
        }
    }
}

func _internal_collectibleUsernameTargets(account: Account) -> Signal<CollectibleUsernameTargets, NoError> {
    return combineLatest(
        account.network.request(Api.functions.bots.getAdminedBots())
        |> `catch` { _ -> Signal<[Api.User], NoError> in
            return .single([])
        },
        account.network.request(Api.functions.channels.getAdminedPublicChannels(flags: 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.messages.Chats?, NoError> in
            return .single(nil)
        }
    )
    |> mapToSignal { apiBots, apiChats -> Signal<CollectibleUsernameTargets, NoError> in
        return account.postbox.transaction { transaction -> CollectibleUsernameTargets in
            let chats: [Api.Chat]
            switch apiChats {
            case let .chats(data):
                chats = data.chats
            case let .chatsSlice(data):
                chats = data.chats
            case nil:
                chats = []
            }
            updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: apiBots))
            
            var channels: [CollectibleUsernameTargets.Item] = []
            var groups: [CollectibleUsernameTargets.Item] = []
            for chat in chats {
                guard let channel = transaction.getPeer(chat.peerId) as? TelegramChannel, !channel.flags.contains(.isMonoforum) else {
                    continue
                }
                var memberCount: Int32?
                if case let .channel(data) = chat {
                    memberCount = data.participantsCount
                }
                let item = CollectibleUsernameTargets.Item(peer: EnginePeer(channel), memberCount: memberCount)
                if case .broadcast = channel.info {
                    channels.append(item)
                } else {
                    groups.append(item)
                }
            }
            let bots = apiBots.compactMap { bot in
                return transaction.getPeer(bot.peerId).flatMap { CollectibleUsernameTargets.Item(peer: EnginePeer($0), memberCount: nil) }
            }
            return CollectibleUsernameTargets(channels: channels, groups: groups, bots: bots)
        }
    }
}
