import Foundation
import Postbox
import SwiftSignalKit

public struct EngineConversationRestoreProgress: Equatable {
    public var fraction: Double
    public var chats: Int
    public var historyChats: Int
    public var historyTotal: Int
    public var foldersDone: Int
    public var foldersTotal: Int
    public var finished: Bool

    public init(fraction: Double, chats: Int, historyChats: Int, historyTotal: Int, foldersDone: Int, foldersTotal: Int, finished: Bool) {
        self.fraction = fraction
        self.chats = chats
        self.historyChats = historyChats
        self.historyTotal = historyTotal
        self.foldersDone = foldersDone
        self.foldersTotal = foldersTotal
        self.finished = finished
    }
}

// Fetches the chat list again from the top and the recent history of the newest dialogs. Nothing already stored is
// deleted, and the account is never reset: a differenceTooLong reset drops messages above a dialog's top message.
// The list is fetched again rather than searched for gaps: a list that skipped chats while it was first loaded (see
// `parseDialogs` in FetchChatList.swift) has no hole where they are missing, and no gap in dates tells where.
private let conversationRestoreDialogCap = 1500
private let conversationRestoreHistoryCap = 80
private let conversationRestoreHistoryCount = 40
private let conversationRestoreDialogTimeout: Double = 180.0
private let conversationRestoreHistoryTimeout: Double = 8.0

private func conversationRestoreChatList(_ messages: TelegramEngine.Messages, group: EngineChatList.Group, predicate: ChatListFilterPredicate?, cap: Int) -> Signal<EngineChatList, NoError> {
    return Signal { subscriber in
        let latest = Atomic<EngineChatList?>(value: nil)
        let done = Atomic<Bool>(value: false)
        let inner = MetaDisposable()
        let timerHolder = Atomic<SwiftSignalKit.Timer?>(value: nil)

        func finish() {
            guard done.swap(true) == false else {
                return
            }
            timerHolder.with { $0 }?.invalidate()
            if latest.with({ $0 }) == nil {
                subscriber.putNext(EngineChatList(items: [], groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false))
            }
            subscriber.putCompletion()
        }

        let timer = SwiftSignalKit.Timer(timeout: conversationRestoreDialogTimeout, repeat: false, completion: {
            finish()
        }, queue: Queue.concurrentDefaultQueue())
        let _ = timerHolder.swap(timer)
        timer.start()

        inner.set(messages.account.viewTracker.tailChatListView(groupId: group._asGroup(), filterPredicate: predicate, count: cap).start(next: { view, _ in
            let list = EngineChatList(view, accountPeerId: messages.account.peerId)
            let _ = latest.swap(list)
            subscriber.putNext(list)
            // Done once no hole is left within the view's `cap` chats: each fill moves the hole down a page in
            // the same transaction, so the view reports loading until the hole is past them or gone.
            guard !list.isLoading else {
                return
            }
            finish()
        }))

        return ActionDisposable {
            timer.invalidate()
            inner.dispose()
        }
    }
}

private func conversationRestorePredicate(_ data: ChatListFilterData, accountPeerId: PeerId) -> ChatListFilterPredicate {
    var includePeers = Set(data.includePeers.peers)
    var excludePeers = Set(data.excludePeers)
    if !data.includePeers.pinnedPeers.isEmpty {
        includePeers.subtract(data.includePeers.pinnedPeers)
        excludePeers.subtract(data.includePeers.pinnedPeers)
    }
    var additionalGroups: [PeerGroupId] = []
    if !data.excludeArchived {
        additionalGroups.append(Namespaces.PeerGroup.archive)
    }
    return ChatListFilterPredicate(includePeerIds: includePeers, excludePeerIds: excludePeers, pinnedPeerIds: data.includePeers.pinnedPeers, messageCounterKind: nil, includeAdditionalPeerGroupIds: additionalGroups, include: { peer, isMuted, isUnread, isContact, _ in
        if data.excludeRead && !isUnread {
            return false
        }
        if data.excludeMuted && isMuted {
            return false
        }
        if !data.categories.contains(.contacts) && isContact {
            if let user = peer as? TelegramUser {
                if user.botInfo == nil && !user.flags.contains(.isSupport) {
                    return false
                }
            } else if peer is TelegramSecretChat {
                return false
            }
        }
        if !data.categories.contains(.nonContacts) && !isContact && peer.id != accountPeerId {
            if let user = peer as? TelegramUser {
                if user.botInfo == nil {
                    return false
                }
            } else if peer is TelegramSecretChat {
                return false
            }
        }
        if data.categories.contains(.nonContacts) && peer.id == accountPeerId {
            return false
        }
        if !data.categories.contains(.bots) {
            if let user = peer as? TelegramUser, user.botInfo != nil || user.flags.contains(.isSupport) {
                return false
            }
        }
        if !data.categories.contains(.groups) {
            if peer is TelegramGroup {
                return false
            } else if let channel = peer as? TelegramChannel, case .group = channel.info {
                return false
            } else if peer is TelegramCommunity {
                return false
            }
        }
        if !data.categories.contains(.channels) {
            if let channel = peer as? TelegramChannel, case .broadcast = channel.info {
                return false
            }
        }
        return true
    })
}

private func conversationRestoreHistory(_ messages: TelegramEngine.Messages, peerId: EnginePeer.Id, count: Int) -> Signal<Void, NoError> {
    return Signal { subscriber in
        let done = Atomic<Bool>(value: false)
        let inner = MetaDisposable()
        let timerHolder = Atomic<SwiftSignalKit.Timer?>(value: nil)

        func finish() {
            guard done.swap(true) == false else {
                return
            }
            timerHolder.with { $0 }?.invalidate()
            subscriber.putNext(Void())
            subscriber.putCompletion()
        }

        let timer = SwiftSignalKit.Timer(timeout: conversationRestoreHistoryTimeout, repeat: false, completion: {
            finish()
        }, queue: Queue.concurrentDefaultQueue())
        let _ = timerHolder.swap(timer)
        timer.start()

        inner.set(messages.account.viewTracker.aroundMessageOfInterestHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), count: count, trackHoles: true).start(next: { view, _, _ in
            if !view.isLoading {
                finish()
            }
        }))

        return ActionDisposable {
            timer.invalidate()
            inner.dispose()
        }
    }
}

private func conversationRestoreHistories(_ messages: TelegramEngine.Messages, peerIds: [EnginePeer.Id], count: Int) -> Signal<Int, NoError> {
    let batchSize = 3
    return Signal { subscriber in
        let disposable = MetaDisposable()

        func run(index: Int, done: Int) {
            if index >= peerIds.count {
                subscriber.putNext(done)
                subscriber.putCompletion()
                return
            }
            let end = min(index + batchSize, peerIds.count)
            let remaining = Atomic<Int>(value: end - index)
            let batch = DisposableSet()
            for peerId in peerIds[index..<end] {
                batch.add(conversationRestoreHistory(messages, peerId: peerId, count: count).start(completed: {
                    if remaining.modify({ $0 - 1 }) == 0 {
                        let nextDone = done + (end - index)
                        Queue.mainQueue().async {
                            subscriber.putNext(nextDone)
                            run(index: end, done: nextDone)
                        }
                    }
                }))
            }
            disposable.set(batch)
        }

        run(index: 0, done: 0)
        return disposable
    }
}

public extension TelegramEngine.Messages {
    func restoreConversations() -> Signal<EngineConversationRestoreProgress, NoError> {
        let dialogCap = conversationRestoreDialogCap
        return Signal { subscriber in
            let disposable = MetaDisposable()
            let rootList = Atomic<EngineChatList?>(value: nil)
            let archiveList = Atomic<EngineChatList?>(value: nil)

            let foldersDone = Atomic<Int>(value: 0)
            let foldersTotal = Atomic<Int>(value: 0)

            func emit(fraction: Double, historyChats: Int, historyTotal: Int, finished: Bool) {
                let chats = (rootList.with { $0 }?.items.count ?? 0) + (archiveList.with { $0 }?.items.count ?? 0)
                subscriber.putNext(EngineConversationRestoreProgress(fraction: min(1.0, max(0.0, fraction)), chats: chats, historyChats: historyChats, historyTotal: historyTotal, foldersDone: foldersDone.with { $0 }, foldersTotal: foldersTotal.with { $0 }, finished: finished))
            }

            func portion(_ list: EngineChatList) -> Double {
                if !list.hasEarlier || list.items.count >= dialogCap {
                    return 1.0
                }
                return min(1.0, Double(list.items.count) / Double(dialogCap))
            }

            func startHistories() {
                let root = rootList.with { $0 }
                let archive = archiveList.with { $0 }
                var seen = Set<EnginePeer.Id>()
                var peerIds: [EnginePeer.Id] = []
                for item in (root?.items ?? []) + (archive?.items ?? []) {
                    if seen.insert(item.renderedPeer.peerId).inserted {
                        peerIds.append(item.renderedPeer.peerId)
                    }
                    if peerIds.count >= conversationRestoreHistoryCap {
                        break
                    }
                }
                if peerIds.isEmpty {
                    emit(fraction: 1.0, historyChats: 0, historyTotal: 0, finished: true)
                    subscriber.putCompletion()
                    return
                }
                emit(fraction: 0.5, historyChats: 0, historyTotal: peerIds.count, finished: false)
                disposable.set(conversationRestoreHistories(self, peerIds: peerIds, count: conversationRestoreHistoryCount).start(next: { done in
                    let finished = done >= peerIds.count
                    emit(fraction: 0.5 + 0.5 * Double(done) / Double(peerIds.count), historyChats: done, historyTotal: peerIds.count, finished: finished)
                    if finished {
                        subscriber.putCompletion()
                    }
                }))
            }

            func startJob(_ jobs: [(EngineChatList.Group, ChatListFilterPredicate?)], index: Int) {
                if index >= jobs.count {
                    startHistories()
                    return
                }
                let (group, predicate) = jobs[index]
                let span = 0.5 / Double(jobs.count)
                let base = span * Double(index)
                disposable.set(conversationRestoreChatList(self, group: group, predicate: predicate, cap: dialogCap).start(next: { list in
                    if predicate == nil {
                        if case .root = group {
                            let _ = rootList.swap(list)
                        } else {
                            let _ = archiveList.swap(list)
                        }
                    }
                    if predicate != nil {
                        let _ = foldersDone.swap(index - 1)
                    }
                    emit(fraction: base + span * portion(list), historyChats: 0, historyTotal: 0, finished: false)
                }, completed: {
                    Queue.mainQueue().async {
                        startJob(jobs, index: index + 1)
                    }
                }))
            }

            disposable.set(self.account.postbox.transaction { transaction -> [ChatListFilter] in
                return _internal_currentChatListFilters(transaction: transaction)
            }.start(next: { filters in
                let _ = self.account.postbox.transaction { transaction -> Void in
                    // A hole at the top of the root list and of the archive: the views below fill them page by page.
                    let topHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))
                    transaction.addChatListHole(groupId: .root, hole: topHole)
                    transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: topHole)
                }.start()
                var jobs: [(EngineChatList.Group, ChatListFilterPredicate?)] = [(.root, nil), (.archive, nil)]
                for filter in filters {
                    guard case let .filter(_, _, _, data) = filter else {
                        continue
                    }
                    let predicate = conversationRestorePredicate(data, accountPeerId: self.account.peerId)
                    jobs.append((.root, predicate))
                    if !data.excludeArchived {
                        jobs.append((.archive, predicate))
                    }
                }
                let _ = foldersTotal.swap(max(0, jobs.count - 2))
                startJob(jobs, index: 0)
            }))
            return disposable
        }
    }
}
