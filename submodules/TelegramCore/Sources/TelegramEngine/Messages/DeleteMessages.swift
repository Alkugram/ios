import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

func addMessageMediaResourceIdsToRemove(media: Media, resourceIds: inout [MediaResourceId]) {
    if let image = media as? TelegramMediaImage {
        for representation in image.representations {
            resourceIds.append(representation.resource.id)
        }
    } else if let file = media as? TelegramMediaFile {
        for representation in file.previewRepresentations {
            resourceIds.append(representation.resource.id)
        }
        resourceIds.append(file.resource.id)
    }
}

func addMessageMediaResourceIdsToRemove(message: Message, resourceIds: inout [MediaResourceId]) {
    for media in message.effectiveMedia {
        addMessageMediaResourceIdsToRemove(media: media, resourceIds: &resourceIds)
    }
}

func partitionRetainedDeletedMessageIds(_ ids: [MessageId], transaction: Transaction) -> (retain: [MessageId], delete: [MessageId]) {
    #if ALKUGRAM_APPSTORE
    // A message the server deleted is deleted here too, as in Telegram.
    return ([], ids)
    #else
    var retain: [MessageId] = []
    var delete: [MessageId] = []
    let tracksBots = alkuGramTracksBotMessages()
    for id in ids {
        guard let message = transaction.getMessage(id) else {
            // Nothing to keep, but a fetch in flight may be bringing it: deleting it records that it is gone, and takes it
            // out of the chat's counters.
            delete.append(id)
            continue
        }
        if message.media.contains(where: { ($0 as? TelegramMediaAction)?.action == .historyCleared }) {
            // The empty mark of a cleared chat: nothing to read, and keeping it would keep a chat deleted on another
            // device in the list as a blank row.
            delete.append(id)
        } else if !tracksBots, alkuGramIsBotMessage(message) {
            delete.append(id)
        } else if id.namespace == Namespaces.Message.Cloud || id.namespace == Namespaces.Message.SecretIncoming {
            retain.append(id)
        } else {
            delete.append(id)
        }
    }
    return (retain, delete)
    #endif
}

/// AlkuGram: applies a deletion the server reported (an update, a MESSAGE_DELETED push handled by the notification
/// extension, or history validation finding a message gone): messages the user keeps are marked deleted, the rest are
/// removed. Returns the ids actually removed. Every remote deletion goes through here, or a message deleted while its
/// chat is closed (or the app is) vanishes instead of being kept.
@discardableResult
public func _internal_deleteOrRetainRemotelyDeletedMessages(transaction: Transaction, mediaBox: MediaBox, ids: [MessageId], manualAddMessageThreadStatsDifference: ((MessageThreadKey, Int, Int) -> Void)? = nil) -> [MessageId] {
    let (retainIds, deleteIds) = partitionRetainedDeletedMessageIds(ids, transaction: transaction)
    #if !ALKUGRAM_APPSTORE
    _internal_retainMessagesAsDeleted(transaction: transaction, ids: retainIds)
    #else
    let _ = retainIds
    #endif
    if !deleteIds.isEmpty {
        _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: deleteIds, manualAddMessageThreadStatsDifference: manualAddMessageThreadStatsDifference)
    }
    return deleteIds
}

#if !ALKUGRAM_APPSTORE
func _internal_retainMessagesAsDeleted(transaction: Transaction, ids: [MessageId]) {
    // A deleted message is kept to be shown, but it stops counting as an unread mention, reaction or poll vote,
    // exactly as a real deletion would: the server has already dropped it from its counters. Since 13.5 a message's
    // counters follow its attributes (`messageCounterKinds`), which leave out a message with
    // `RetainedDeletedMessageAttribute`, so storing the attribute takes it out of them.
    // A fetch asked before the deletion must not store the message again without its mark.
    transaction.recordMessagesDeleted(ids: ids)
    for id in ids {
        guard let message = transaction.getMessage(id) else {
            continue
        }
        let isRetained = message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute })
        if isRetained {
            continue
        }
        var attributes = message.attributes
        if !isRetained {
            attributes.append(RetainedDeletedMessageAttribute())
        }
        for j in 0 ..< attributes.count {
            if let attribute = attributes[j] as? ConsumablePersonalMentionMessageAttribute, !attribute.consumed {
                attributes[j] = ConsumablePersonalMentionMessageAttribute(consumed: true, pending: false)
            }
        }
        let tags = message.tags
        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: nil)
        transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: nil)
        let forwardInfo = message.forwardInfo.flatMap(StoreMessageForwardInfo.init)
        transaction.updateMessage(id, update: { _ in
            return .update(StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags.union(.AlkuGramRetainedDeleted), forwardInfo: forwardInfo, authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media))
        })
    }
}
#endif

func _internal_ephemeralReplacementMessageIds(transaction: Transaction, anchorIds: [MessageId]) -> [MessageId] {
    var result = Set<MessageId>()
    for anchorId in anchorIds {
        if let message = transaction.getMessage(anchorId), let attribute = message.attributes.first(where: { $0 is EphemeralReplacementMessageAttribute }) as? EphemeralReplacementMessageAttribute {
            result.insert(attribute.replacementMessageId)
        }
    }
    return Array(result)
}

func _internal_deleteEphemeralReplacements(transaction: Transaction, anchorIds: [MessageId]) {
    let replacementMessageIds = _internal_ephemeralReplacementMessageIds(transaction: transaction, anchorIds: anchorIds)
    if !replacementMessageIds.isEmpty {
        transaction.deleteMessages(replacementMessageIds, forEachMedia: nil)
    }
}

public func _internal_deleteMessages(transaction: Transaction, mediaBox: MediaBox, ids: [MessageId], deleteMedia: Bool = true, manualAddMessageThreadStatsDifference: ((MessageThreadKey, Int, Int) -> Void)? = nil) {
    var resourceIds: [MediaResourceId] = []
    if deleteMedia {
        for id in ids {
            if id.peerId.namespace == Namespaces.Peer.SecretChat {
                if let message = transaction.getMessage(id) {
                    addMessageMediaResourceIdsToRemove(message: message, resourceIds: &resourceIds)
                }
            }
        }
    }
    if !resourceIds.isEmpty {
        let _ = mediaBox.removeCachedResources(Array(Set(resourceIds)), force: true).start()
    }
    for id in ids {
        if id.peerId.namespace == Namespaces.Peer.CloudChannel && id.namespace == Namespaces.Message.Cloud {
            if let message = transaction.getMessage(id) {
                if let threadId = message.threadId {
                    let messageThreadKey = MessageThreadKey(peerId: message.id.peerId, threadId: threadId)
                    if id.peerId.namespace == Namespaces.Peer.CloudChannel {
                        if let manualAddMessageThreadStatsDifference = manualAddMessageThreadStatsDifference {
                            manualAddMessageThreadStatsDifference(messageThreadKey, 0, 1)
                        } else {
                            updateMessageThreadStats(transaction: transaction, threadKey: messageThreadKey, removedCount: 1, addedMessagePeers: [])
                        }
                    }
                }
            }
        }
    }
    let replacementMessageIds = _internal_ephemeralReplacementMessageIds(transaction: transaction, anchorIds: ids)
    transaction.deleteMessages(ids + replacementMessageIds, forEachMedia: { _ in
    })
}

func _internal_deleteAllMessagesWithAuthor(transaction: Transaction, mediaBox: MediaBox, peerId: PeerId, authorId: PeerId, namespace: MessageId.Namespace) {
    var resourceIds: [MediaResourceId] = []
    transaction.removeAllMessagesWithAuthor(peerId, authorId: authorId, namespace: namespace, forEachMedia: { media in
        addMessageMediaResourceIdsToRemove(media: media, resourceIds: &resourceIds)
    })
    if !resourceIds.isEmpty {
        let _ = mediaBox.removeCachedResources(Array(Set(resourceIds))).start()
    }
}

func _internal_deleteAllMessagesWithForwardAuthor(transaction: Transaction, mediaBox: MediaBox, peerId: PeerId, forwardAuthorId: PeerId, namespace: MessageId.Namespace) {
    var resourceIds: [MediaResourceId] = []
    transaction.removeAllMessagesWithForwardAuthor(peerId, forwardAuthorId: forwardAuthorId, namespace: namespace, forEachMedia: { media in
        addMessageMediaResourceIdsToRemove(media: media, resourceIds: &resourceIds)
    })
    if !resourceIds.isEmpty {
        let _ = mediaBox.removeCachedResources(Array(Set(resourceIds)), force: true).start()
    }
}

func _internal_deleteAllReactionsWithAuthor(account: Account, peerId: PeerId, authorId: PeerId, aroundMessageId: MessageId?) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> (Peer?, Peer?) in
        let peer = transaction.getPeer(peerId)
        let author = transaction.getPeer(authorId)

        if peer.flatMap(apiInputPeer) != nil && author.flatMap(apiInputPeer) != nil {
            let anchor: HistoryViewInputAnchor
            if let aroundMessageId, aroundMessageId.peerId == peerId {
                anchor = .message(aroundMessageId)
            } else {
                anchor = .upperBound
            }
            let historyView = transaction.getMessagesHistoryViewState(input: .single(peerId: peerId, threadId: nil), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 50, clipHoles: true, anchor: anchor, namespaces: .just(Set([Namespaces.Message.Cloud])))
            for entry in historyView.entries {
                transaction.updateMessage(entry.message.id, update: { currentMessage in
                    var attributes = currentMessage.attributes
                    var updated = false

                    for i in 0 ..< attributes.count {
                        guard let attribute = attributes[i] as? ReactionsMessageAttribute else {
                            continue
                        }

                        let removedRecentPeers = attribute.recentPeers.filter { $0.peerId == authorId }
                        var updatedTopPeers = attribute.topPeers
                        var removedStarsTopPeerCount: Int32 = 0
                        for j in (0 ..< updatedTopPeers.count).reversed() {
                            if updatedTopPeers[j].peerId == authorId {
                                removedStarsTopPeerCount += updatedTopPeers[j].count
                                updatedTopPeers.remove(at: j)
                            }
                        }

                        if removedRecentPeers.isEmpty && removedStarsTopPeerCount == 0 {
                            continue
                        }

                        var updatedReactions = attribute.reactions
                        for removedRecentPeer in removedRecentPeers {
                            if let index = updatedReactions.firstIndex(where: { $0.value == removedRecentPeer.value }) {
                                if removedRecentPeer.value != .stars || removedStarsTopPeerCount == 0 {
                                    updatedReactions[index].count -= 1
                                }
                                if removedRecentPeer.isMy {
                                    updatedReactions[index].chosenOrder = nil
                                }
                            }
                        }
                        if removedStarsTopPeerCount != 0, let index = updatedReactions.firstIndex(where: { $0.value == .stars }) {
                            updatedReactions[index].count -= removedStarsTopPeerCount
                        }
                        for j in (0 ..< updatedReactions.count).reversed() {
                            if updatedReactions[j].count <= 0 {
                                updatedReactions.remove(at: j)
                            }
                        }

                        let updatedRecentPeers = attribute.recentPeers.filter { $0.peerId != authorId }
                        let updatedAttribute = ReactionsMessageAttribute(canViewList: attribute.canViewList, isTags: attribute.isTags, reactions: updatedReactions, recentPeers: updatedRecentPeers, topPeers: updatedTopPeers)
                        if updatedAttribute != attribute {
                            attributes[i] = updatedAttribute
                            updated = true
                        }
                    }

                    if !updated {
                        return .skip
                    }

                    var storeForwardInfo: StoreMessageForwardInfo?
                    if let forwardInfo = currentMessage.forwardInfo {
                        storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                    }

                    let tags = currentMessage.tags

                    return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                })
            }
        }

        return (peer, author)
    }
    |> mapToSignal { peer, author in
        guard let inputPeer = peer.flatMap(apiInputPeer), let inputAuthor = author.flatMap(apiInputPeer) else {
            return .complete()
        }
        return account.network.request(Api.functions.messages.deleteParticipantReactions(peer: inputPeer, participant: inputAuthor))
        |> ignoreValues
        |> `catch` { _ -> Signal<Never, NoError> in
            return .complete()
        }
    }
}

func _internal_deleteReaction(account: Account, messageId: MessageId, authorId: PeerId) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> (Peer?, Peer?) in
        let peer = transaction.getPeer(messageId.peerId)
        let author = transaction.getPeer(authorId)

        if peer.flatMap(apiInputPeer) != nil && author.flatMap(apiInputPeer) != nil {
            transaction.updateMessage(messageId, update: { currentMessage in
                var attributes = currentMessage.attributes
                var updated = false

                for i in 0 ..< attributes.count {
                    guard let attribute = attributes[i] as? ReactionsMessageAttribute else {
                        continue
                    }

                    let removedRecentPeers = attribute.recentPeers.filter { $0.peerId == authorId }
                    var updatedTopPeers = attribute.topPeers
                    var removedStarsTopPeerCount: Int32 = 0
                    for j in (0 ..< updatedTopPeers.count).reversed() {
                        if updatedTopPeers[j].peerId == authorId {
                            removedStarsTopPeerCount += updatedTopPeers[j].count
                            updatedTopPeers.remove(at: j)
                        }
                    }

                    if removedRecentPeers.isEmpty && removedStarsTopPeerCount == 0 {
                        continue
                    }

                    var updatedReactions = attribute.reactions
                    for removedRecentPeer in removedRecentPeers {
                        if let index = updatedReactions.firstIndex(where: { $0.value == removedRecentPeer.value }) {
                            if removedRecentPeer.value != .stars || removedStarsTopPeerCount == 0 {
                                updatedReactions[index].count -= 1
                            }
                            if removedRecentPeer.isMy {
                                updatedReactions[index].chosenOrder = nil
                            }
                        }
                    }
                    if removedStarsTopPeerCount != 0, let index = updatedReactions.firstIndex(where: { $0.value == .stars }) {
                        updatedReactions[index].count -= removedStarsTopPeerCount
                    }
                    for j in (0 ..< updatedReactions.count).reversed() {
                        if updatedReactions[j].count <= 0 {
                            updatedReactions.remove(at: j)
                        }
                    }

                    let updatedRecentPeers = attribute.recentPeers.filter { $0.peerId != authorId }
                    let updatedAttribute = ReactionsMessageAttribute(canViewList: attribute.canViewList, isTags: attribute.isTags, reactions: updatedReactions, recentPeers: updatedRecentPeers, topPeers: updatedTopPeers)
                    if updatedAttribute != attribute {
                        attributes[i] = updatedAttribute
                        updated = true
                    }
                }

                if !updated {
                    return .skip
                }

                var storeForwardInfo: StoreMessageForwardInfo?
                if let forwardInfo = currentMessage.forwardInfo {
                    storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
                }

                let tags = currentMessage.tags

                return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
            })
        }

        return (peer, author)
    }
    |> mapToSignal { peer, author in
        guard let inputPeer = peer.flatMap(apiInputPeer), let inputAuthor = author.flatMap(apiInputPeer) else {
            return .complete()
        }
        return account.network.request(Api.functions.messages.deleteParticipantReaction(peer: inputPeer, msgId: messageId.id, participant: inputAuthor))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { updates -> Signal<Never, NoError> in
            if let updates {
                account.stateManager.addUpdates(updates)
            }
            return .complete()
        }
    }
}

func _internal_clearHistory(transaction: Transaction, mediaBox: MediaBox, peerId: PeerId, threadId: Int64?, namespaces: MessageIdNamespaces) {
    if peerId.namespace == Namespaces.Peer.SecretChat {
        var resourceIds: [MediaResourceId] = []
        transaction.withAllMessages(peerId: peerId, { message in
            addMessageMediaResourceIdsToRemove(message: message, resourceIds: &resourceIds)
            return true
        })
        if !resourceIds.isEmpty {
            let _ = mediaBox.removeCachedResources(Array(Set(resourceIds)), force: true).start()
        }
    }
    transaction.clearHistory(peerId, threadId: threadId, minTimestamp: nil, maxTimestamp: nil, namespaces: namespaces, forEachMedia: { _ in
    })
}

func _internal_clearHistoryInRange(transaction: Transaction, mediaBox: MediaBox, peerId: PeerId, threadId: Int64?, minTimestamp: Int32, maxTimestamp: Int32, namespaces: MessageIdNamespaces) {
    if peerId.namespace == Namespaces.Peer.SecretChat {
        var resourceIds: [MediaResourceId] = []
        transaction.withAllMessages(peerId: peerId, { message in
            if message.timestamp >= minTimestamp && message.timestamp <= maxTimestamp {
                addMessageMediaResourceIdsToRemove(message: message, resourceIds: &resourceIds)
            }
            return true
        })
        if !resourceIds.isEmpty {
            let _ = mediaBox.removeCachedResources(Array(Set(resourceIds)), force: true).start()
        }
    }
    transaction.clearHistory(peerId, threadId: threadId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, namespaces: namespaces, forEachMedia: { _ in
    })
}

public enum ClearCallHistoryError {
    case generic
}

func _internal_clearCallHistory(account: Account, forEveryone: Bool) -> Signal<Never, ClearCallHistoryError> {
    return account.postbox.transaction { transaction -> Signal<Void, NoError> in
        var flags: Int32 = 0
        if forEveryone {
            flags |= 1 << 0
        }
        
        let signal = account.network.request(Api.functions.messages.deletePhoneCallHistory(flags: flags))
        |> map { result -> Api.messages.AffectedFoundMessages? in
            return result
        }
        |> `catch` { _ -> Signal<Api.messages.AffectedFoundMessages?, Bool> in
            return .fail(false)
        }
        |> mapToSignal { result -> Signal<Void, Bool> in
            if let result = result {
                switch result {
                case let .affectedFoundMessages(affectedFoundMessagesData):
                    let (pts, ptsCount, offset) = (affectedFoundMessagesData.pts, affectedFoundMessagesData.ptsCount, affectedFoundMessagesData.offset)
                    account.stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                    if offset == 0 {
                        return .fail(true)
                    } else {
                        return .complete()
                    }
                }
            } else {
                return .fail(true)
            }
        }
        return (signal
        |> restart)
        |> `catch` { success -> Signal<Void, NoError> in
            if success {
                return account.postbox.transaction { transaction -> Void in
                    transaction.removeAllMessagesWithGlobalTag(tag: GlobalMessageTags.Calls)
                }
            } else {
                return .complete()
            }
        }
    }
    |> switchToLatest
    |> ignoreValues
    |> castError(ClearCallHistoryError.self)
}

public enum SetChatMessageAutoremoveTimeoutError {
    case generic
}

func _internal_setChatMessageAutoremoveTimeoutInteractively(account: Account, peerId: PeerId, timeout: Int32?) -> Signal<Never, SetChatMessageAutoremoveTimeoutError> {
    return account.postbox.transaction { transaction -> Api.InputPeer? in
        return transaction.getPeer(peerId).flatMap(apiInputPeer)
    }
    |> castError(SetChatMessageAutoremoveTimeoutError.self)
    |> mapToSignal { inputPeer -> Signal<Never, SetChatMessageAutoremoveTimeoutError> in
        guard let inputPeer = inputPeer else {
            return .fail(.generic)
        }
        return account.network.request(Api.functions.messages.setHistoryTTL(peer: inputPeer, period: timeout ?? 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> castError(SetChatMessageAutoremoveTimeoutError.self)
        |> mapToSignal { result -> Signal<Never, SetChatMessageAutoremoveTimeoutError> in
            if let result = result {
                account.stateManager.addUpdates(result)
                
                return account.postbox.transaction { transaction -> Void in
                    transaction.updatePeerCachedData(peerIds: [peerId], update: { _, current in
                        let updatedTimeout: CachedPeerAutoremoveTimeout
                        if let timeout = timeout {
                            updatedTimeout = .known(CachedPeerAutoremoveTimeout.Value(peerValue: timeout))
                        } else {
                            updatedTimeout = .known(nil)
                        }
                        
                        if peerId.namespace == Namespaces.Peer.CloudUser {
                            let current = (current as? CachedUserData) ?? CachedUserData()
                            return current.withUpdatedAutoremoveTimeout(updatedTimeout)
                        } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                            let current = (current as? CachedChannelData) ?? CachedChannelData()
                            return current.withUpdatedAutoremoveTimeout(updatedTimeout)
                        } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                            let current = (current as? CachedGroupData) ?? CachedGroupData()
                            return current.withUpdatedAutoremoveTimeout(updatedTimeout)
                        } else {
                            return current
                        }
                    })
                }
                |> castError(SetChatMessageAutoremoveTimeoutError.self)
                |> ignoreValues
            } else {
                return .fail(.generic)
            }
        }
        |> `catch` { _ -> Signal<Never, SetChatMessageAutoremoveTimeoutError> in
            return .complete()
        }
    }
}
