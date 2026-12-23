import Foundation
import Postbox
import SwiftSignalKit

/// AlkuGram: a person's stories that are gone from Telegram but that this device saw: expired ones (Postbox never removes
/// a story's entry, only its place in the active list) and ones the author deleted (their contents are kept beside the
/// emptied entry, `StoryTable`). Stories the profile shows anyway (still active, or pinned to the profile) are left out.
/// Shown in the profile's "Expired" tab; read only from this device, nothing is asked of the server.
public final class AlkuGramExpiredStoryListContext: StoryListContext {
    public let peerId: EnginePeer.Id
    private let statePromise = Promise<State>()
    private let deletedIdsValue = Atomic<Set<Int32>>(value: Set())

    public var state: Signal<State, NoError> {
        return self.statePromise.get()
    }

    /// The ids, among the listed stories, of those the author deleted (the rest expired).
    public var deletedIds: Set<Int32> {
        return self.deletedIdsValue.with { $0 }
    }

    public init(account: Account, peerId: EnginePeer.Id) {
        self.peerId = peerId
        let deletedIdsValue = self.deletedIdsValue
        self.statePromise.set(.single(State(peerReference: nil, items: [], availableLanguages: [], availableFolders: [], pinnedIds: [], totalCount: 0, loadMoreToken: nil, isCached: true, hasCache: false, allEntityFiles: [:], isLoading: true))
        |> then(account.postbox.transaction { transaction -> State in
            let (items, deletedIds) = alkuGramExpiredStoryItems(transaction: transaction, peerId: peerId)
            let _ = deletedIdsValue.swap(deletedIds)
            let peer = transaction.getPeer(peerId)
            return State(
                peerReference: peer.flatMap(PeerReference.init),
                items: items.map { State.Item(id: StoryId(peerId: peerId, id: $0.id), storyItem: $0, peer: peer.flatMap(EnginePeer.init)) },
                availableLanguages: [],
                availableFolders: [],
                pinnedIds: [],
                totalCount: items.count,
                loadMoreToken: nil,
                isCached: false,
                hasCache: true,
                allEntityFiles: [:],
                isLoading: false
            )
        }))
    }

    public func loadMore(completion: (() -> Void)?) {
        storyListCompleteLoadMoreWithNothingToLoad(queue: .mainQueue(), completion: completion)
    }
}

/// How many stories the profile's "Expired" tab would list for the peer.
public func alkuGramExpiredStoriesCount(account: Account, peerId: EnginePeer.Id) -> Signal<Int, NoError> {
    #if ALKUGRAM_APPSTORE
    return .single(0)
    #else
    return account.postbox.transaction { transaction -> Int in
        return alkuGramExpiredStoryItems(transaction: transaction, peerId: peerId).items.count
    }
    #endif
}

private func alkuGramExpiredStoryItems(transaction: Transaction, peerId: PeerId) -> (items: [EngineStoryItem], deletedIds: Set<Int32>) {
    let activeIds = Set(transaction.getStoryItems(peerId: peerId).map(\.id))
    let now = Int32(Date().timeIntervalSince1970)
    var items: [EngineStoryItem] = []
    var deletedIds = Set<Int32>()
    for (id, entry, isDeleted) in transaction.alkuGramAllStories(peerId: peerId) {
        guard !activeIds.contains(id), let stored = entry.get(Stories.StoredItem.self), case let .item(item) = stored, let media = item.media else {
            continue
        }
        if !isDeleted {
            // Still on the profile, or not yet expired: the usual tabs show it.
            if item.isPinned || item.expirationTimestamp > now {
                continue
            }
        }
        if isDeleted {
            deletedIds.insert(id)
        }
        items.append(EngineStoryItem(
            id: item.id,
            timestamp: item.timestamp,
            expirationTimestamp: item.expirationTimestamp,
            media: EngineMedia(media),
            alternativeMediaList: item.alternativeMediaList.map(EngineMedia.init),
            mediaAreas: item.mediaAreas,
            text: item.text,
            entities: item.entities,
            views: nil,
            privacy: item.privacy.flatMap(EngineStoryPrivacy.init),
            isPinned: false,
            isExpired: true,
            isPublic: item.isPublic,
            isPending: false,
            isCloseFriends: item.isCloseFriends,
            isContacts: item.isContacts,
            isSelectedContacts: item.isSelectedContacts,
            isForwardingDisabled: item.isForwardingDisabled,
            isEdited: item.isEdited,
            isMy: item.isMy,
            myReaction: item.myReaction,
            forwardInfo: item.forwardInfo.flatMap { EngineStoryItem.ForwardInfo($0, transaction: transaction) },
            music: item.music.flatMap(EngineMedia.init),
            author: item.authorId.flatMap { transaction.getPeer($0).flatMap(EnginePeer.init) },
            folderIds: nil
        ))
    }
    items.sort(by: { $0.id > $1.id })
    return (items, deletedIds)
}
