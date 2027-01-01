import Foundation
import UIKit
import SwiftSignalKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import ItemListPeerItem
import UndoUI

private final class NewsHiddenChannelsArguments {
    let context: AccountContext
    let updateQuery: (String) -> Void
    let open: (EnginePeer) -> Void
    let unhide: (EnginePeer) -> Void
    let setRevealed: (EnginePeer.Id?, EnginePeer.Id?) -> Void

    init(context: AccountContext, updateQuery: @escaping (String) -> Void, open: @escaping (EnginePeer) -> Void, unhide: @escaping (EnginePeer) -> Void, setRevealed: @escaping (EnginePeer.Id?, EnginePeer.Id?) -> Void) {
        self.context = context
        self.updateQuery = updateQuery
        self.open = open
        self.unhide = unhide
        self.setRevealed = setRevealed
    }
}

private enum NewsHiddenChannelsEntry: ItemListNodeEntry {
    case search(placeholder: String, query: String)
    case channel(index: Int32, peer: EnginePeer, text: String, isEditing: Bool, isRevealed: Bool)
    case info(String)

    var section: ItemListSectionId {
        switch self {
        case .search:
            return 0
        case .channel, .info:
            return 1
        }
    }

    var stableId: Int64 {
        switch self {
        case .search:
            return -1
        case let .channel(_, peer, _, _, _):
            return peer.id.toInt64()
        case .info:
            return -2
        }
    }

    private var order: Int64 {
        switch self {
        case .search:
            return -1
        case let .channel(index, _, _, _, _):
            return Int64(index)
        case .info:
            return Int64.max
        }
    }

    static func <(lhs: NewsHiddenChannelsEntry, rhs: NewsHiddenChannelsEntry) -> Bool {
        return lhs.order < rhs.order
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NewsHiddenChannelsArguments
        switch self {
        case let .search(placeholder, query):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: query, placeholder: placeholder, type: .regular(capitalization: false, autocorrection: false), returnKeyType: .search, clearType: .always, sectionId: self.section, textUpdated: { text in
                arguments.updateQuery(text)
            }, action: {
            })
        case let .channel(_, peer, text, isEditing, isRevealed):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: arguments.context,
                peer: peer,
                presence: nil,
                text: .text(text, .secondary),
                label: .none,
                editing: ItemListPeerItemEditing(editable: true, editing: isEditing, revealed: isRevealed),
                revealOptions: ItemListPeerItemRevealOptions(options: [
                    ItemListPeerItemRevealOption(type: .accent, title: presentationData.strings.News_Settings_Unhide, action: {
                        arguments.unhide(peer)
                    })
                ]),
                switchValue: nil,
                enabled: true,
                selectable: true,
                sectionId: self.section,
                action: {
                    arguments.open(peer)
                },
                setPeerIdWithRevealedOptions: { peerId, fromPeerId in
                    arguments.setRevealed(peerId, fromPeerId)
                },
                removePeer: { _ in
                    arguments.unhide(peer)
                }
            )
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private struct NewsHiddenChannelsState: Equatable {
    var query = ""
    /// The query `items` answer; the list on screen stays until the next one's answer.
    var items: [EngineFeedHiddenChannel]?
    var nextOffset: String?
    /// All of them, whatever the search says.
    var count: Int32 = 0
    var isEditing = false
    var revealedId: EnginePeer.Id?
}

/// A search field is worth its row from this many hidden channels.
private let newsHiddenChannelsSearchThreshold: Int32 = 7
private let newsHiddenChannelsPageSize: Int32 = 50

/// The channels hidden from For You, the last hidden first. A swipe or Edit brings one back; a tap opens it.
func newsHiddenChannelsController(context: AccountContext, countUpdated: @escaping (Int32) -> Void) -> ViewController {
    let state = ValuePromise<NewsHiddenChannelsState>(NewsHiddenChannelsState(), ignoreRepeated: true)
    let stateValue = Atomic<NewsHiddenChannelsState>(value: NewsHiddenChannelsState())
    let updateState: ((inout NewsHiddenChannelsState) -> Void) -> Void = { f in
        state.set(stateValue.modify { current in
            var current = current
            f(&current)
            return current
        })
    }
    let loadDisposable = MetaDisposable()
    let actionsDisposable = DisposableSet()
    actionsDisposable.add(loadDisposable)
    let isLoadingMore = Atomic<Bool>(value: false)

    var openImpl: ((EnginePeer) -> Void)?
    var presentImpl: ((UndoOverlayContent) -> Void)?
    var dismissImpl: (() -> Void)?

    let reload: (_ timeout: Double) -> Void = { timeout in
        let query = stateValue.with { $0.query }.trimmingCharacters(in: .whitespacesAndNewlines)
        let _ = isLoadingMore.swap(false)
        let load = context.engine.feed.hiddenChannels(query: query.isEmpty ? nil : query, offset: "", limit: newsHiddenChannelsPageSize)
        loadDisposable.set(((timeout > 0.0 ? load |> delay(timeout, queue: .mainQueue()) : load)
        |> deliverOnMainQueue).startStrict(next: { result in
            updateState { state in
                if let result {
                    state.items = result.items
                    state.nextOffset = result.nextOffset
                    if query.isEmpty {
                        state.count = result.count
                    }
                } else if state.items == nil {
                    state.items = []
                }
            }
            if let result, query.isEmpty {
                countUpdated(result.count)
            }
        }))
    }
    let loadMore: () -> Void = {
        let current = stateValue.with { $0 }
        guard let offset = current.nextOffset, !isLoadingMore.swap(true) else {
            return
        }
        let query = current.query.trimmingCharacters(in: .whitespacesAndNewlines)
        loadDisposable.set((context.engine.feed.hiddenChannels(query: query.isEmpty ? nil : query, offset: offset, limit: newsHiddenChannelsPageSize)
        |> deliverOnMainQueue).startStrict(next: { result in
            let _ = isLoadingMore.swap(false)
            guard let result else {
                return
            }
            updateState { state in
                let known = Set((state.items ?? []).map(\.peer.id))
                state.items = (state.items ?? []) + result.items.filter { !known.contains($0.peer.id) }
                state.nextOffset = result.nextOffset
            }
        }))
    }

    let arguments = NewsHiddenChannelsArguments(context: context, updateQuery: { query in
        guard stateValue.with({ $0.query }) != query else {
            return
        }
        updateState { $0.query = query }
        reload(0.3)
    }, open: { peer in
        openImpl?(peer)
    }, unhide: { peer in
        guard let index = stateValue.with({ $0.items })?.firstIndex(where: { $0.peer.id == peer.id }), let item = stateValue.with({ $0.items })?[index] else {
            return
        }
        updateState { state in
            state.items?.remove(at: index)
            state.count = max(0, state.count - 1)
            state.revealedId = nil
        }
        let remaining = stateValue.with { $0.count }
        countUpdated(remaining)
        // Removed from News in its post's menu as well: the choice made here is to see it again.
        alkuGramSetNewsChannelExcluded(peer.id, excluded: false)
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        presentImpl?(.info(title: nil, text: strings.News_Settings_Unhidden(peer.compactDisplayTitle).string, timeout: nil, customUndoText: nil))
        actionsDisposable.add((context.engine.feed.setChannelHidden(peerId: peer.id, isHidden: false)
        |> deliverOnMainQueue).startStrict(error: { _ in
            updateState { state in
                var items = state.items ?? []
                items.insert(item, at: min(index, items.count))
                state.items = items
                state.count += 1
            }
            countUpdated(stateValue.with { $0.count })
            presentImpl?(.info(title: nil, text: strings.Login_UnknownError, timeout: nil, customUndoText: nil))
        }, completed: {
            if remaining == 0 {
                dismissImpl?()
            }
        }))
    }, setRevealed: { peerId, fromPeerId in
        updateState { state in
            if (peerId == nil && fromPeerId == state.revealedId) || (peerId != nil && fromPeerId == nil) {
                state.revealedId = peerId
            }
        }
    })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, state.get())
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentationData.strings
        var entries: [NewsHiddenChannelsEntry] = []
        var emptyStateItem: ItemListControllerEmptyStateItem?
        let showsSearch = state.count >= newsHiddenChannelsSearchThreshold || !state.query.isEmpty
        if showsSearch {
            entries.append(.search(placeholder: strings.Common_Search, query: state.query))
        }
        if let items = state.items {
            for (index, item) in items.enumerated() {
                var text = strings.Channel_Status
                if let count = item.subscriberCount, count > 0 {
                    text = strings.Conversation_StatusSubscribers(count)
                }
                entries.append(.channel(index: Int32(index), peer: item.peer, text: text, isEditing: state.isEditing, isRevealed: item.peer.id == state.revealedId))
            }
            if !items.isEmpty {
                entries.append(.info(strings.News_Settings_HiddenInfo))
            } else if !state.query.isEmpty {
                entries.append(.info(strings.Conversation_SearchNoResults))
            } else {
                emptyStateItem = ItemListTextEmptyStateItem(text: strings.News_Settings_HiddenEmpty)
            }
        } else {
            emptyStateItem = ItemListLoadingIndicatorEmptyStateItem(theme: presentationData.theme)
        }

        var rightNavigationButton: ItemListNavigationButton?
        if let items = state.items, !items.isEmpty {
            if state.isEditing {
                rightNavigationButton = ItemListNavigationButton(content: .text(strings.Common_Done), style: .bold, enabled: true, action: {
                    updateState { $0.isEditing = false }
                })
            } else {
                rightNavigationButton = ItemListNavigationButton(content: .text(strings.Common_Edit), style: .regular, enabled: true, action: {
                    updateState { $0.isEditing = true }
                })
            }
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(strings.News_Settings_Hidden), leftNavigationButton: nil, rightNavigationButton: rightNavigationButton, backNavigationButton: ItemListBackButton(title: strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, emptyStateItem: emptyStateItem, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        actionsDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    controller.visibleBottomContentOffsetChanged = { offset in
        if case let .known(value) = offset, value < 400.0 {
            loadMore()
        }
    }
    openImpl = { [weak controller] peer in
        guard let navigationController = controller?.navigationController as? NavigationController else {
            return
        }
        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
    }
    presentImpl = { [weak controller] content in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, action: { _ in
            return false
        }), in: .window(.root))
    }
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    reload(0.0)
    return controller
}
