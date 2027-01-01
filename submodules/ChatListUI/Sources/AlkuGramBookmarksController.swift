import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramStringFormatting
import ItemListUI
import PresentationDataUtils
import AccountContext

// AlkuGram ▸ Bookmarks: the messages saved from their menu, newest first. A tap opens the message, a swipe removes it.

private final class AlkuGramBookmarksArguments {
    let open: (AlkuGramBookmark) -> Void
    let remove: (AlkuGramBookmark) -> Void

    init(open: @escaping (AlkuGramBookmark) -> Void, remove: @escaping (AlkuGramBookmark) -> Void) {
        self.open = open
        self.remove = remove
    }
}

private enum AlkuGramBookmarksEntry: ItemListNodeEntry {
    case bookmark(Int, AlkuGramBookmark, String)
    case footer(String)

    var section: ItemListSectionId {
        return 0
    }

    enum StableId: Hashable {
        case bookmark(EngineMessage.Id)
        case footer
    }

    var stableId: StableId {
        switch self {
        case let .bookmark(_, bookmark, _): return .bookmark(bookmark.messageId)
        case .footer: return .footer
        }
    }

    private var order: Int {
        switch self {
        case let .bookmark(index, _, _): return index
        case .footer: return Int.max
        }
    }

    static func <(lhs: AlkuGramBookmarksEntry, rhs: AlkuGramBookmarksEntry) -> Bool {
        return lhs.order < rhs.order
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramBookmarksArguments
        switch self {
        case let .bookmark(_, bookmark, date):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: bookmark.text, subtitle: "\(bookmark.chatTitle) · \(date)", style: .right, checked: false, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.open(bookmark)
            }, deleteAction: {
                arguments.remove(bookmark)
            })
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

public func alkuGramBookmarksController(context: AccountContext) -> ViewController {
    let organizer = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId)
    var openImpl: ((AlkuGramBookmark) -> Void)?
    let arguments = AlkuGramBookmarksArguments(open: { bookmark in
        openImpl?(bookmark)
    }, remove: { bookmark in
        organizer.update { state in
            state.bookmarks.removeAll(where: { $0.messageId == bookmark.messageId })
        }
    })
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, organizer.state)
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AlkuGramBookmarksEntry] = []
        for (index, bookmark) in state.bookmarks.enumerated() {
            entries.append(.bookmark(index, bookmark, stringForMediumDate(timestamp: bookmark.messageDate, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)))
        }
        if state.bookmarks.isEmpty {
            entries.append(.footer(alkuL("Закладок пока нет. Зажмите сообщение ▸ «В закладки»: AlkuGram запомнит ссылку на него, ничего никуда не пересылая.", "No bookmarks yet. Hold a message ▸ “Add Bookmark”: AlkuGram remembers a link to it without forwarding anything.", "暂无书签。长按消息 ▸「添加书签」：AlkuGram 会记住该消息的链接，不会转发任何内容。", "لا إشارات مرجعية بعد. اضغط مطولاً على رسالة ▸ «إضافة إشارة»: يحفظ AlkuGram رابطها دون إعادة توجيه أي شيء.")))
        } else {
            entries.append(.footer(alkuL("Нажмите, чтобы открыть сообщение; смахните влево, чтобы убрать. Закладки хранятся только на этом устройстве.", "Tap to open the message, swipe left to remove it. Bookmarks are stored on this device only.", "点按打开消息，向左滑动移除。书签仅保存在此设备上。", "اضغط لفتح الرسالة، واسحب لليسار لإزالتها. تُحفظ الإشارات على هذا الجهاز فقط.")))
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Закладки", "Bookmarks", "书签", "الإشارات المرجعية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    openImpl = { [weak controller] bookmark in
        guard let navigationController = controller?.navigationController as? NavigationController else {
            return
        }
        alkuGramOpenMessage(context: context, messageId: bookmark.messageId, threadId: bookmark.threadId, navigationController: navigationController)
    }
    return controller
}
