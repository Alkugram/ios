import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

// AlkuGram: Settings ▸ Data and Storage ▸ "Deleted Messages". The messages the server deleted and this device keeps,
// by kind (photos, videos, text…) and by chat, so a part of them can be removed from the device while the rest stays
// in the chats as before. Removing only touches this device.

extension AlkuGramDeletedCategory {
    var title: String {
        switch self {
        case .photos:
            return alkuL("Фото", "Photos")
        case .videos:
            return alkuL("Видео", "Videos")
        case .roundVideos:
            return alkuL("Видеосообщения", "Video Messages")
        case .voice:
            return alkuL("Голосовые", "Voice Messages")
        case .music:
            return alkuL("Музыка", "Music")
        case .files:
            return alkuL("Файлы", "Files")
        case .stickersAndGifs:
            return alkuL("Стикеры и GIF", "Stickers and GIFs")
        case .text:
            return alkuL("Текст и ссылки", "Text and Links")
        case .other:
            return alkuL("Другое (опросы, места, контакты…)", "Other (polls, places, contacts…)")
        }
    }
}

private final class AlkuGramDeletedStorageArguments {
    let context: AccountContext
    let toggle: (AlkuGramDeletedCategory) -> Void
    let deleteSelected: () -> Void
    let openPeer: (EnginePeer.Id) -> Void
    let recount: () -> Void

    init(context: AccountContext, toggle: @escaping (AlkuGramDeletedCategory) -> Void, deleteSelected: @escaping () -> Void, openPeer: @escaping (EnginePeer.Id) -> Void, recount: @escaping () -> Void) {
        self.context = context
        self.toggle = toggle
        self.deleteSelected = deleteSelected
        self.openPeer = openPeer
        self.recount = recount
    }
}

private enum AlkuGramDeletedStorageEntry: ItemListNodeEntry {
    case loading(String)
    case categoriesHeader(String)
    case category(AlkuGramDeletedCategory, String, Bool)
    case deleteSelected(String, Bool)
    case info(String)
    case peersHeader(String)
    case peer(Int32, EnginePeer.Id, EnginePeer?, String, String)
    case recount

    var section: ItemListSectionId {
        switch self {
        case .loading, .categoriesHeader, .category, .deleteSelected, .info:
            return 0
        case .peersHeader, .peer:
            return 1
        case .recount:
            return 2
        }
    }

    var stableId: Int64 {
        switch self {
        case .loading:
            return 0
        case .categoriesHeader:
            return 1
        case let .category(category, _, _):
            return 10 + Int64(category.rawValue)
        case .deleteSelected:
            return 50
        case .info:
            return 51
        case .peersHeader:
            return 60
        case let .peer(index, _, _, _, _):
            return 100 + Int64(index)
        case .recount:
            return Int64.max
        }
    }

    static func ==(lhs: AlkuGramDeletedStorageEntry, rhs: AlkuGramDeletedStorageEntry) -> Bool {
        switch lhs {
        case let .loading(text):
            if case .loading(text) = rhs { return true } else { return false }
        case let .categoriesHeader(text):
            if case .categoriesHeader(text) = rhs { return true } else { return false }
        case let .category(category, label, checked):
            if case .category(category, label, checked) = rhs { return true } else { return false }
        case let .deleteSelected(text, enabled):
            if case .deleteSelected(text, enabled) = rhs { return true } else { return false }
        case let .info(text):
            if case .info(text) = rhs { return true } else { return false }
        case let .peersHeader(text):
            if case .peersHeader(text) = rhs { return true } else { return false }
        case let .peer(index, peerId, peer, title, label):
            if case .peer(index, peerId, peer, title, label) = rhs { return true } else { return false }
        case .recount:
            if case .recount = rhs { return true } else { return false }
        }
    }

    static func <(lhs: AlkuGramDeletedStorageEntry, rhs: AlkuGramDeletedStorageEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramDeletedStorageArguments
        switch self {
        case let .loading(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .categoriesHeader(text), let .peersHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .category(category, label, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: category.title, subtitle: label, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.toggle(category)
            })
        case let .deleteSelected(text, enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: text, kind: enabled ? .destructive : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                if enabled {
                    arguments.deleteSelected()
                }
            })
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .peer(_, peerId, peer, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, context: arguments.context, iconPeer: peer, title: title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openPeer(peerId)
            })
        case .recount:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Пересчитать", "Recount"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.recount()
            })
        }
    }
}

private func alkuGramDeletedUsageText(_ usage: AlkuGramDeletedUsage, presentationData: PresentationData) -> String {
    if usage.bytes > 0 {
        return alkuL("\(usage.count) сообщ. · \(dataSizeString(usage.bytes, formatting: DataSizeStringFormatting(presentationData: presentationData)))", "\(usage.count) msgs · \(dataSizeString(usage.bytes, formatting: DataSizeStringFormatting(presentationData: presentationData)))")
    }
    return alkuL("\(usage.count) сообщ.", "\(usage.count) msgs")
}

public func alkuGramDeletedStorageController(context: AccountContext) -> ViewController {
    let statsPromise = Promise<AlkuGramDeletedStats?>(nil)
    let selectedPromise = ValuePromise<Set<AlkuGramDeletedCategory>>(Set(), ignoreRepeated: true)
    var selected = Set<AlkuGramDeletedCategory>()
    var currentStats: AlkuGramDeletedStats?
    let indexKey = "alkugram.deletedIndex.v1.\(context.account.peerId.toInt64())"

    func reload(reindex: Bool) {
        statsPromise.set(.single(nil))
        let account = context.account
        let index: Signal<Int, NoError>
        if reindex || !UserDefaults.standard.bool(forKey: indexKey) {
            index = alkuGramIndexRetainedDeletedMessages(account: account)
            |> afterNext { _ in
                UserDefaults.standard.set(true, forKey: indexKey)
            }
        } else {
            index = .single(0)
        }
        statsPromise.set(.single(nil) |> then(index
        |> mapToSignal { _ -> Signal<AlkuGramDeletedStats?, NoError> in
            return .single(nil) |> then(alkuGramDeletedMessagesStats(account: account) |> map(Optional.init))
        }))
    }
    reload(reindex: false)

    var presentImpl: ((ViewController) -> Void)?

    func performDelete(categories: Set<AlkuGramDeletedCategory>, peerIds: Set<EnginePeer.Id>?, usage: AlkuGramDeletedUsage) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let text = alkuL("Удалить с устройства \(usage.count) сообщ.? Они уже удалены на сервере, поэтому вернуть их будет нельзя.", "Delete \(usage.count) messages from this device? They were already deleted on the server, so they cannot be brought back.")
        presentImpl?(textAlertController(context: context, title: alkuL("Удалить из памяти", "Delete from Storage"), text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: alkuL("Удалить", "Delete"), action: {
                let _ = (alkuGramDeleteRetainedMessages(account: context.account, categories: categories, peerIds: peerIds)
                |> deliverOnMainQueue).start(next: { _ in
                    selected.subtract(categories)
                    selectedPromise.set(selected)
                    reload(reindex: false)
                })
            })
        ]))
    }

    let arguments = AlkuGramDeletedStorageArguments(context: context, toggle: { category in
        if selected.contains(category) {
            selected.remove(category)
        } else {
            selected.insert(category)
        }
        selectedPromise.set(selected)
    }, deleteSelected: {
        guard let stats = currentStats, !selected.isEmpty else {
            return
        }
        var usage = AlkuGramDeletedUsage(count: 0, bytes: 0)
        for category in selected {
            if let value = stats.byCategory[category] {
                usage.count += value.count
                usage.bytes += value.bytes
            }
        }
        performDelete(categories: selected, peerIds: nil, usage: usage)
    }, openPeer: { peerId in
        guard let stats = currentStats, let byCategory = stats.byPeer[peerId] else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let sheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = []
        let title = stats.peers[peerId]?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) ?? ""
        items.append(ActionSheetTextItem(title: title))
        var total = AlkuGramDeletedUsage(count: 0, bytes: 0)
        for category in AlkuGramDeletedCategory.allCases {
            guard let usage = byCategory[category], usage.count > 0 else {
                continue
            }
            total.count += usage.count
            total.bytes += usage.bytes
            items.append(ActionSheetButtonItem(title: alkuL("Удалить: \(category.title) — ", "Delete: \(category.title) — ") + alkuGramDeletedUsageText(usage, presentationData: presentationData), color: .destructive, action: { [weak sheet] in
                sheet?.dismissAnimated()
                performDelete(categories: [category], peerIds: [peerId], usage: usage)
            }))
        }
        let allTotal = total
        items.append(ActionSheetButtonItem(title: alkuL("Удалить всё из этого чата", "Delete Everything from This Chat"), color: .destructive, action: { [weak sheet] in
            sheet?.dismissAnimated()
            performDelete(categories: Set(AlkuGramDeletedCategory.allCases), peerIds: [peerId], usage: allTotal)
        }))
        sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                sheet?.dismissAnimated()
            })
        ])])
        presentImpl?(sheet)
    }, recount: {
        reload(reindex: true)
    })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statsPromise.get(), selectedPromise.get())
    |> map { presentationData, stats, selectedCategories -> (ItemListControllerState, (ItemListNodeState, Any)) in
        currentStats = stats
        var entries: [AlkuGramDeletedStorageEntry] = []
        if let stats = stats {
            let total = stats.total
            if total.count == 0 {
                entries.append(.info(alkuL("Удалённых сообщений в памяти нет. Когда собеседник или сервер удалит сообщение, AlkuGram оставит его в чате с пометкой 🗑, и оно появится здесь.", "No deleted messages are stored. When someone or the server deletes a message, AlkuGram keeps it in the chat marked 🗑, and it shows up here.")))
            } else {
                entries.append(.categoriesHeader(alkuL("ВСЕГО: ", "TOTAL: ") + alkuGramDeletedUsageText(total, presentationData: presentationData).uppercased()))
                var selectedUsage = AlkuGramDeletedUsage(count: 0, bytes: 0)
                for category in AlkuGramDeletedCategory.allCases {
                    guard let usage = stats.byCategory[category], usage.count > 0 else {
                        continue
                    }
                    let isSelected = selectedCategories.contains(category)
                    if isSelected {
                        selectedUsage.count += usage.count
                        selectedUsage.bytes += usage.bytes
                    }
                    entries.append(.category(category, alkuGramDeletedUsageText(usage, presentationData: presentationData), isSelected))
                }
                if selectedUsage.count > 0 {
                    entries.append(.deleteSelected(alkuL("Удалить выбранное: ", "Delete Selected: ") + alkuGramDeletedUsageText(selectedUsage, presentationData: presentationData), true))
                } else {
                    entries.append(.deleteSelected(alkuL("Выберите, что удалить", "Choose What to Delete"), false))
                }
                entries.append(.info(alkuL("Сообщения, удалённые на сервере, остаются в чатах с пометкой 🗑, пока вы их не удалите здесь. Удаление касается только этого устройства.", "Messages deleted on the server stay in the chats marked 🗑 until you delete them here. Deleting only affects this device.")))

                let peers = stats.byPeer.map { peerId, byCategory -> (EnginePeer.Id, AlkuGramDeletedUsage) in
                    var usage = AlkuGramDeletedUsage(count: 0, bytes: 0)
                    for (_, value) in byCategory {
                        usage.count += value.count
                        usage.bytes += value.bytes
                    }
                    return (peerId, usage)
                }.sorted(by: { lhs, rhs in
                    if lhs.1.bytes != rhs.1.bytes {
                        return lhs.1.bytes > rhs.1.bytes
                    }
                    if lhs.1.count != rhs.1.count {
                        return lhs.1.count > rhs.1.count
                    }
                    return lhs.0.toInt64() < rhs.0.toInt64()
                })
                entries.append(.peersHeader(alkuL("ПО ЧАТАМ", "BY CHAT")))
                for (index, item) in peers.enumerated() {
                    let peer = stats.peers[item.0]
                    let title = peer?.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) ?? alkuL("Без названия", "Untitled")
                    entries.append(.peer(Int32(index), item.0, peer, title, alkuGramDeletedUsageText(item.1, presentationData: presentationData)))
                }
            }
            entries.append(.recount)
        } else {
            entries.append(.loading(alkuL("Подсчёт удалённых сообщений… В первый раз AlkuGram просматривает всю базу, это может занять время.", "Counting deleted messages… The first time AlkuGram reads the whole database, which may take a while.")))
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Удалённые сообщения", "Deleted Messages")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}

/// Whether Data and Storage lists "Deleted Messages": not in the App Store build, which keeps no deleted messages.
#if ALKUGRAM_APPSTORE
public let alkuGramDeletedStorageAvailable = false
#else
public let alkuGramDeletedStorageAvailable = true
#endif
