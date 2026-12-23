import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext

/// AlkuGram: the messages of a restored chat for a read-only chat screen ("Restore Chats"). They come from the
/// database (`.local`, paged by id, newest first) or from the saved copy (`.copy`, read whole, shown a page at a
/// time). Nothing here sends, edits, deletes or marks anything read: the chat screen has no input panel for this kind.
final class AlkuGramArchiveChatContents: ChatCustomContentsProtocol {
    enum Source {
        case local
        case copy
    }

    private static let pageSize = 200

    let kind: ChatCustomContentsKind
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let source: Source

    private var messages: [EngineMessage] = []
    private var copyMessages: [EngineMessage] = []
    private var copyVisibleCount = 0
    private var nextBeforeId: Int32?
    private var hasMore = true
    private var isLoading = false
    private var currentView: EngineRawMessageHistoryView?
    private let viewPipe = ValuePipe<(EngineRawMessageHistoryView, EngineViewUpdateType)>()
    private let disposable = MetaDisposable()

    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }

    init(context: AccountContext, peerId: EnginePeer.Id, source: Source, title: String, subtitle: String?) {
        self.context = context
        self.peerId = peerId
        self.source = source
        self.kind = .alkuGramArchive(title: title, subtitle: subtitle)
        self.load(updateType: .Initial)
    }

    deinit {
        self.disposable.dispose()
    }

    var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            if let currentView = self.currentView {
                subscriber.putNext((currentView, .Initial))
            }
            return self.viewPipe.signal().start(next: subscriber.putNext)
        }
        |> runOn(.mainQueue())
    }

    var messageLimit: Int? {
        return nil
    }

    private func load(updateType: EngineViewUpdateType) {
        guard !self.isLoading, self.hasMore else {
            return
        }
        self.isLoading = true
        switch self.source {
        case .local:
            self.disposable.set((alkuGramArchiveLocalMessages(account: self.context.account, peerId: self.peerId, beforeId: self.nextBeforeId, limit: AlkuGramArchiveChatContents.pageSize)
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else {
                    return
                }
                self.isLoading = false
                self.messages.append(contentsOf: result.messages)
                self.nextBeforeId = result.nextBeforeId
                self.hasMore = result.nextBeforeId != nil
                self.publish(updateType: updateType)
            }))
        case .copy:
            if !self.copyMessages.isEmpty || self.copyVisibleCount > 0 {
                self.isLoading = false
                self.copyVisibleCount = min(self.copyMessages.count, self.copyVisibleCount + AlkuGramArchiveChatContents.pageSize)
                self.messages = Array(self.copyMessages.suffix(self.copyVisibleCount))
                self.hasMore = self.copyVisibleCount < self.copyMessages.count
                self.publish(updateType: updateType)
                return
            }
            self.disposable.set((alkuGramArchiveCopyMessages(account: self.context.account, peerId: self.peerId)
            |> deliverOnMainQueue).start(next: { [weak self] messages in
                guard let self else {
                    return
                }
                self.isLoading = false
                self.copyMessages = messages
                self.copyVisibleCount = min(messages.count, AlkuGramArchiveChatContents.pageSize)
                self.messages = Array(messages.suffix(self.copyVisibleCount))
                self.hasMore = self.copyVisibleCount < messages.count
                self.publish(updateType: updateType)
            }))
        }
    }

    private func publish(updateType: EngineViewUpdateType) {
        var entries = self.messages.map { message in
            return EngineRawMessageHistoryEntry(message: message._asMessage(), isRead: true, location: nil, monthLocation: nil, attributes: EngineRawMutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        entries.sort(by: { $0.message.index < $1.message.index })
        let view = EngineRawMessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: self.hasMore, holeLater: false, isLoading: false)
        self.currentView = view
        self.viewPipe.putNext((view, updateType))
    }

    func loadMore() {
        Queue.mainQueue().async {
            self.load(updateType: .FillHole)
        }
    }

    func enqueueMessages(messages: [EnqueueMessage]) {
    }

    func deleteMessages(ids: [EngineMessage.Id]) {
    }

    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {
    }

    func quickReplyUpdateShortcut(value: String) {
    }

    func businessLinkUpdate(message: String, entities: [MessageTextEntity], title: String?) {
    }

    func hashtagSearchUpdate(query: String) {
    }
}
