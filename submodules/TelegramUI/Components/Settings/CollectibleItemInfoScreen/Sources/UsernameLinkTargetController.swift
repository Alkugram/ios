import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import ItemListUI
import ItemListPeerItem
import PresentationDataUtils
import AccountContext

/// What a collectible username can be linked to: a peer, or the wallet that owns it (its record in TON DNS).
enum UsernameLinkTarget: Equatable {
    case peer(EnginePeer)
    case wallet
}

private final class UsernameLinkTargetArguments {
    let context: AccountContext
    let select: (UsernameLinkTarget) -> Void
    
    init(context: AccountContext, select: @escaping (UsernameLinkTarget) -> Void) {
        self.context = context
        self.select = select
    }
}

private enum UsernameLinkTargetSection: Int32 {
    case own
    case channels
    case groups
    case bots
}

private enum UsernameLinkTargetEntry: ItemListNodeEntry {
    case wallet(address: String, isLinked: Bool)
    case header(section: Int32, title: String)
    case peer(section: Int32, index: Int32, peer: EnginePeer, text: String, isLinked: Bool)
    
    var section: ItemListSectionId {
        switch self {
        case .wallet:
            return UsernameLinkTargetSection.own.rawValue
        case let .header(section, _):
            return section
        case let .peer(section, _, _, _, _):
            return section
        }
    }
    
    enum StableId: Hashable {
        case wallet
        case header(Int32)
        case peer(Int32, EnginePeer.Id)
    }
    
    var stableId: StableId {
        switch self {
        case .wallet:
            return .wallet
        case let .header(section, _):
            return .header(section)
        case let .peer(section, _, peer, _, _):
            return .peer(section, peer.id)
        }
    }
    
    private var sortIndex: (Int32, Int32) {
        switch self {
        case .wallet:
            return (UsernameLinkTargetSection.own.rawValue, Int32.max)
        case let .header(section, _):
            return (section, -1)
        case let .peer(section, index, _, _, _):
            return (section, index)
        }
    }
    
    static func <(lhs: UsernameLinkTargetEntry, rhs: UsernameLinkTargetEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }
    
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! UsernameLinkTargetArguments
        let strings = presentationData.strings
        switch self {
        case let .wallet(address, isLinked):
            return ItemListDisclosureItem(
                presentationData: presentationData,
                systemStyle: .glass,
                icon: PresentationResourcesSettings.money,
                title: strings.Username_Link_TargetWallet,
                enabled: !isLinked,
                label: isLinked ? strings.Username_Link_Linked : address,
                sectionId: self.section,
                style: .blocks,
                disclosureStyle: .none,
                action: isLinked ? nil : {
                    arguments.select(.wallet)
                }
            )
        case let .header(_, title):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: title, sectionId: self.section)
        case let .peer(_, _, peer, text, isLinked):
            return ItemListPeerItem(
                presentationData: presentationData,
                systemStyle: .glass,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                context: arguments.context,
                peer: peer,
                presence: nil,
                text: .text(text, .secondary),
                label: isLinked ? .text(strings.Username_Link_Linked, .standard, nil, false) : .none,
                editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false),
                switchValue: nil,
                enabled: true,
                selectable: !isLinked,
                sectionId: self.section,
                action: isLinked ? nil : {
                    arguments.select(.peer(peer))
                },
                setPeerIdWithRevealedOptions: { _, _ in },
                removePeer: { _ in }
            )
        }
    }
}

/// "Link Username to": the account itself, the wallet, the account's public channels and groups, and its bots.
func usernameLinkTargetController(context: AccountContext, info: TelegramCollectibleItemInfo, walletAddress: String?, pendingBotId: EnginePeer.Id?, targets: Signal<CollectibleUsernameTargets, NoError>, select: @escaping (UsernameLinkTarget, ViewController) -> Void) -> ViewController {
    var dismissImpl: (() -> Void)?
    var selectImpl: ((UsernameLinkTarget) -> Void)?
    let arguments = UsernameLinkTargetArguments(context: context, select: { target in
        selectImpl?(target)
    })
    
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
        targets |> map(Optional.init) |> prependNil()
    )
    |> map { presentationData, accountPeer, targets -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentationData.strings
        let assignedId = info.assignedTo?.id
        var entries: [UsernameLinkTargetEntry] = []
        
        let own = UsernameLinkTargetSection.own.rawValue
        if let accountPeer {
            entries.append(.peer(section: own, index: 0, peer: accountPeer, text: strings.Username_Link_TargetProfile, isLinked: assignedId == accountPeer.id))
        }
        if let peer = info.assignedTo, case let .user(user) = peer, user.botInfo == nil, peer.id != accountPeer?.id {
            entries.append(.peer(section: own, index: 1, peer: peer, text: strings.Username_Link_TargetProfile, isLinked: true))
        }
        var walletText = ""
        if let address = walletAddress ?? info.ownerAddress {
            walletText = address.count > 14 ? "\(address.prefix(5))…\(address.suffix(5))" : address
        }
        entries.append(.wallet(address: walletText, isLinked: info.isAssignedToMyWallet))
        
        func addSection(_ section: UsernameLinkTargetSection, title: String, items: [CollectibleUsernameTargets.Item], text: (CollectibleUsernameTargets.Item) -> String) {
            var items = items
            // The one it is linked to now is always there, and first.
            if let assigned = info.assignedTo {
                let belongs: Bool
                switch assigned {
                case let .channel(channel):
                    if case .broadcast = channel.info {
                        belongs = section == .channels
                    } else {
                        belongs = section == .groups
                    }
                case let .user(user):
                    belongs = section == .bots && user.botInfo != nil
                default:
                    belongs = false
                }
                if belongs {
                    let current = items.first(where: { $0.peer.id == assigned.id }) ?? CollectibleUsernameTargets.Item(peer: assigned, memberCount: nil)
                    items.removeAll(where: { $0.peer.id == assigned.id })
                    items.insert(current, at: 0)
                }
            }
            guard !items.isEmpty else {
                return
            }
            entries.append(.header(section: section.rawValue, title: title.uppercased()))
            for (index, item) in items.enumerated() {
                entries.append(.peer(section: section.rawValue, index: Int32(index), peer: item.peer, text: text(item), isLinked: item.peer.id == assignedId))
            }
        }
        addSection(.channels, title: strings.ChatListFolder_CategoryChannels, items: targets?.channels ?? [], text: { item in
            if let count = item.memberCount, count > 0 {
                return strings.Conversation_StatusSubscribers(count)
            }
            return strings.Username_Link_PublicChannel
        })
        addSection(.groups, title: strings.ChatListFolder_CategoryGroups, items: targets?.groups ?? [], text: { item in
            if let count = item.memberCount, count > 0 {
                return strings.Conversation_StatusMembers(count)
            }
            return strings.Username_Link_PublicGroup
        })
        addSection(.bots, title: strings.ChatListFolder_CategoryBots, items: targets?.bots ?? [], text: { item in
            return item.peer.id == pendingBotId ? strings.Username_Link_PaymentPending : strings.Bot_GenericBotStatus
        })
        
        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(strings.Username_Link_Title),
            leftNavigationButton: ItemListNavigationButton(content: .text(strings.Common_Cancel), style: .regular, enabled: true, action: {
                dismissImpl?()
            }),
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: strings.Common_Back),
            animateChanges: false
        )
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries.sorted(), style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }
    
    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    selectImpl = { [weak controller] target in
        guard let controller else {
            return
        }
        select(target, controller)
    }
    return controller
}

private func prependNil<T>() -> (Signal<T?, NoError>) -> Signal<T?, NoError> {
    return { signal in
        return .single(nil) |> then(signal)
    }
}
