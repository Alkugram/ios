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

/// AlkuGram: chats removed from the chat list. Opened by a long press on the AlkuGram logo or from
/// AlkuGram settings, always behind Face ID / the passcode.
public func alkuGramOpenHiddenChats(context: AccountContext, navigationController: NavigationController?) {
    alkuGramAuthenticate(reason: alkuL("Открыть скрытые чаты", "Open hidden chats", "打开隐藏聊天", "فتح المحادثات المخفية"), completion: { [weak navigationController] success in
        guard success else {
            return
        }
        navigationController?.pushViewController(alkuGramHiddenChatsController(context: context))
    })
}

private final class HiddenChatsArguments {
    let open: (EnginePeer) -> Void
    let context: AccountContext

    init(context: AccountContext, open: @escaping (EnginePeer) -> Void) {
        self.context = context
        self.open = open
    }
}

private enum HiddenChatsEntry: ItemListNodeEntry {
    case peer(Int32, EnginePeer, String)
    case footer(String)

    var section: ItemListSectionId {
        return 0
    }

    var stableId: Int64 {
        switch self {
        case let .peer(_, peer, _):
            return peer.id.toInt64()
        case .footer:
            return Int64.max
        }
    }

    static func ==(lhs: HiddenChatsEntry, rhs: HiddenChatsEntry) -> Bool {
        switch lhs {
        case let .peer(index, peer, label):
            if case .peer(index, peer, label) = rhs {
                return true
            }
            return false
        case let .footer(text):
            if case .footer(text) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: HiddenChatsEntry, rhs: HiddenChatsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.peer(lhsIndex, _, _), .peer(rhsIndex, _, _)):
            return lhsIndex < rhsIndex
        case (.peer, .footer):
            return true
        default:
            return false
        }
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! HiddenChatsArguments
        switch self {
        case let .peer(_, peer, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, context: arguments.context, iconPeer: peer, title: peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder), label: label, sectionId: self.section, style: .blocks, action: {
                arguments.open(peer)
            })
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

func alkuGramHiddenChatsController(context: AccountContext) -> ViewController {
    var openImpl: ((EnginePeer) -> Void)?
    let arguments = HiddenChatsArguments(context: context, open: { peer in
        openImpl?(peer)
    })

    let peers: Signal<[EnginePeer], NoError> = AlkuGramChatRules.shared.rules
    |> map { rules -> [EnginePeer.Id] in
        return rules.filter { $0.value.contains(.hidden) }.map { EnginePeer.Id($0.key) }
    }
    |> mapToSignal { ids -> Signal<[EnginePeer], NoError> in
        return context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        |> map { peers -> [EnginePeer] in
            return ids.compactMap { peers[$0] ?? nil }
        }
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, peers)
    |> map { presentationData, peers -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [HiddenChatsEntry] = []
        let sorted = peers.sorted(by: { $0.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) < $1.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder) })
        for (index, peer) in sorted.enumerated() {
            let locked = AlkuGramChatRules.shared.has(.locked, peer.id)
            entries.append(.peer(Int32(index), peer, locked ? "🔒" : ""))
        }
        entries.append(.footer(peers.isEmpty ? alkuL("Скрытых чатов нет. Скрыть чат: профиль ▸ ⋯ ▸ AlkuGram ▸ «Скрыть чат».", "No hidden chats. To hide one: profile ▸ ⋯ ▸ AlkuGram ▸ “Hide Chat”.", "没有隐藏的聊天。要隐藏聊天：资料 ▸ ⋯ ▸ AlkuGram ▸「隐藏聊天」。", "لا محادثات مخفية. لإخفاء واحدة: الملف الشخصي ▸ ⋯ ▸ AlkuGram ▸ «إخفاء المحادثة».") : alkuL("Нажмите на чат, чтобы открыть его или вернуть в общий список. Сюда же можно попасть долгим нажатием на логотип AlkuGram в списке чатов.", "Tap a chat to open it or bring it back to the list. You can also get here by long-pressing the AlkuGram logo in the chat list.", "点按聊天以打开或将其移回列表。也可在聊天列表中长按 AlkuGram 标志进入此处。", "انقر محادثة لفتحها أو إعادتها إلى القائمة. يمكنك أيضًا الوصول هنا بالضغط مطولًا على شعار AlkuGram في قائمة المحادثات.")))
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Скрытые чаты", "Hidden Chats", "隐藏聊天", "محادثات مخفية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    openImpl = { [weak controller] peer in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        actionSheet.setItemGroups([ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: alkuL("Открыть чат", "Open Chat", "打开聊天", "فتح المحادثة"), color: .accent, action: { [weak actionSheet, weak controller] in
                actionSheet?.dismissAnimated()
                guard let navigationController = controller?.navigationController as? NavigationController else {
                    return
                }
                // The hidden list is already behind Face ID: don't ask again for a locked chat.
                AlkuGramChatRules.shared.markUnlocked(peer.id)
                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), keepStack: .always))
            }),
            ActionSheetButtonItem(title: alkuL("Вернуть в список чатов", "Show in Chat List", "显示在聊天列表", "إظهار في قائمة المحادثات"), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramChatRules.shared.set(.hidden, false, peerId: peer.id)
            })
        ]), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        controller?.present(actionSheet, in: .window(.root))
    }
    return controller
}
