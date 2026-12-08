import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import PeerInfoPaneNode
import TelegramPresentationData
import TelegramUIPreferences

/// AlkuGram: what the peer list pane shows. Groups in Common and "Мои чаты" (chats you administer that the user is in)
/// share the pane; `labels` is an optional subtitle per peer.
public struct PeerInfoPeerListPaneState: Equatable {
    public var peers: [EnginePeer]
    public var labels: [EnginePeer.Id: String]
    public var count: Int?
    public var isLoading: Bool
    public var canLoadMore: Bool

    public init(peers: [EnginePeer], labels: [EnginePeer.Id: String], count: Int?, isLoading: Bool, canLoadMore: Bool) {
        self.peers = peers
        self.labels = labels
        self.count = count
        self.isLoading = isLoading
        self.canLoadMore = canLoadMore
    }
}

public struct PeerInfoPeerListPaneSource {
    public let state: Signal<PeerInfoPeerListPaneState, NoError>
    public let loadMore: () -> Void
    public let statusText: (PresentationData, Int) -> String
    public let statusKey: PeerInfoPaneKey

    public init(state: Signal<PeerInfoPeerListPaneState, NoError>, loadMore: @escaping () -> Void, statusText: @escaping (PresentationData, Int) -> String, statusKey: PeerInfoPaneKey) {
        self.state = state
        self.loadMore = loadMore
        self.statusText = statusText
        self.statusKey = statusKey
    }
}

/// AlkuGram: the profile tab "Мои чаты", listing the groups and channels you own or administer that a user is in, each
/// with a short label (chat kind and the user's role there). It takes the admin chats from the local chat list (main and
/// archive), then asks the server about the user in each channel and supergroup, one request at a time. Basic groups
/// are read from their cached member list, fetched once if it is missing.
public final class AlkuGramAdminChatsContext {
    /// At most this many admin chats are checked, so a profile open never fires hundreds of requests.
    private static let maxCheckedChats = 150

    private let statePromise: ValuePromise<PeerInfoPeerListPaneState>
    private var stateValue: PeerInfoPeerListPaneState {
        didSet {
            self.statePromise.set(self.stateValue)
        }
    }
    public var state: Signal<PeerInfoPeerListPaneState, NoError> {
        return self.statePromise.get()
    }

    private let disposable = MetaDisposable()

    public init(context: AccountContext, userId: EnginePeer.Id) {
        let initialState = PeerInfoPeerListPaneState(peers: [], labels: [:], count: nil, isLoading: true, canLoadMore: false)
        self.stateValue = initialState
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)

        let engine = context.engine
        let chatPeers = combineLatest(
            engine.messages.chatListPeers(group: .root, filterPredicate: nil, count: 1000) |> take(1),
            engine.messages.chatListPeers(group: .archive, filterPredicate: nil, count: 1000) |> take(1)
        )
        |> map { root, archive -> [EnginePeer] in
            var seen = Set<EnginePeer.Id>()
            var result: [EnginePeer] = []
            for peer in root.0 + archive.0 where alkuGramIsAdminChat(peer) && !seen.contains(peer.id) {
                seen.insert(peer.id)
                result.append(peer)
            }
            return Array(result.prefix(AlkuGramAdminChatsContext.maxCheckedChats))
        }

        let checks = chatPeers
        |> mapToSignal { peers -> Signal<(EnginePeer, String)?, NoError> in
            var chain: Signal<(EnginePeer, String)?, NoError> = .complete()
            for peer in peers {
                chain = chain |> then(alkuGramCheckMembership(engine: engine, chat: peer, userId: userId))
            }
            return chain
        }

        self.disposable.set((checks |> deliverOnMainQueue).startStrict(next: { [weak self] result in
            guard let self, let (peer, label) = result else {
                return
            }
            var state = self.stateValue
            state.peers.append(peer)
            state.labels[peer.id] = label
            state.count = state.peers.count
            self.stateValue = state
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            var state = self.stateValue
            state.isLoading = false
            state.count = state.peers.count
            self.stateValue = state
        }))
    }

    deinit {
        self.disposable.dispose()
    }
}

private func alkuGramIsAdminChat(_ peer: EnginePeer) -> Bool {
    switch peer {
    case let .channel(channel):
        if case .member = channel.participationStatus {
            return channel.flags.contains(.isCreator) || channel.adminRights != nil
        }
        return false
    case let .legacyGroup(group):
        guard case .Member = group.membership else {
            return false
        }
        switch group.role {
        case .creator, .admin:
            return true
        case .member:
            return false
        }
    default:
        return false
    }
}

private func alkuGramCheckMembership(engine: TelegramEngine, chat: EnginePeer, userId: EnginePeer.Id) -> Signal<(EnginePeer, String)?, NoError> {
    switch chat {
    case let .channel(channel):
        let isBroadcast: Bool
        if case .broadcast = channel.info {
            isBroadcast = true
        } else {
            isBroadcast = false
        }
        let kind = isBroadcast ? alkuL("Канал", "Channel", "频道", "قناة") : alkuL("Группа", "Group", "群组", "مجموعة")
        return engine.peers.fetchChannelParticipant(peerId: chat.id, participantId: userId)
        |> map { participant -> (EnginePeer, String)? in
            guard let participant else {
                return nil
            }
            let role: String
            switch participant {
            case .creator:
                role = alkuL("владелец", "owner", "所有者", "مالك")
            case let .member(_, _, adminInfo, banInfo, _, _):
                if let banInfo {
                    if !banInfo.isMember || banInfo.rights.flags.contains(.banReadMessages) {
                        role = alkuL("заблокирован", "banned", "已封禁", "محظور")
                    } else {
                        role = alkuL("ограничен", "restricted", "已限制", "مقيّد")
                    }
                } else if adminInfo != nil {
                    role = alkuL("админ", "admin", "管理员", "مشرف")
                } else {
                    role = isBroadcast ? alkuL("подписчик", "subscriber", "订阅者", "مشترك") : alkuL("участник", "member", "成员", "عضو")
                }
            }
            return (chat, "\(kind) · \(role)")
        }
    case .legacyGroup:
        let participants = engine.data.get(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: chat.id))
        return participants
        |> mapToSignal { result -> Signal<EnginePeerCachedInfoItem<[EngineLegacyGroupParticipant]>, NoError> in
            if case .known = result {
                return .single(result)
            }
            return engine.peers.fetchAndUpdateCachedPeerData(peerId: chat.id)
            |> mapToSignal { _ in
                return engine.data.get(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: chat.id))
            }
        }
        |> map { result -> (EnginePeer, String)? in
            guard case let .known(list) = result, let participant = list.first(where: { $0.peerId == userId }) else {
                return nil
            }
            let role: String
            switch participant {
            case .creator:
                role = alkuL("владелец", "owner", "所有者", "مالك")
            case .admin:
                role = alkuL("админ", "admin", "管理员", "مشرف")
            case .member:
                role = alkuL("участник", "member", "成员", "عضو")
            }
            return (chat, "\(alkuL("Группа", "Group", "群组", "مجموعة")) · \(role)")
        }
    default:
        return .single(nil)
    }
}
