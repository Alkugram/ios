import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import InviteLinksUI

/// Whether `channel` has collectible links that an admin may show or hide without being able to change its public link:
/// the owner, and whoever may set the link, do that on the link's own screen.
public func canManageCollectibleLinks(channel: TelegramChannel, canChangeUsername: Bool) -> Bool {
    guard !channel.flags.contains(.isCreator), channel.adminRights != nil, !canChangeUsername else {
        return false
    }
    return channel.usernames.contains(where: { !$0.flags.contains(.isEditable) })
}

private final class CollectibleLinksArguments {
    let toggle: (TelegramPeerUsername) -> Void
    
    init(toggle: @escaping (TelegramPeerUsername) -> Void) {
        self.toggle = toggle
    }
}

private enum CollectibleLinksEntry: ItemListNodeEntry {
    case header(String)
    case link(Int32, TelegramPeerUsername)
    case info(String)
    
    var section: ItemListSectionId {
        return 0
    }
    
    enum StableId: Hashable {
        case header
        case link(String)
        case info
    }
    
    var stableId: StableId {
        switch self {
        case .header:
            return .header
        case let .link(_, username):
            return .link(username.username)
        case .info:
            return .info
        }
    }
    
    private var sortIndex: Int32 {
        switch self {
        case .header:
            return -1
        case let .link(index, _):
            return index
        case .info:
            return Int32.max
        }
    }
    
    static func <(lhs: CollectibleLinksEntry, rhs: CollectibleLinksEntry) -> Bool {
        return lhs.sortIndex < rhs.sortIndex
    }
    
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! CollectibleLinksArguments
        switch self {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .link(_, username):
            return AdditionalLinkItem(presentationData: presentationData, systemStyle: .glass, username: username, sectionId: self.section, style: .blocks, tapAction: {
                arguments.toggle(username)
            })
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

/// A channel's or group's collectible links: a tap shows or hides one on its info page.
public func collectibleLinksController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, peerId: EnginePeer.Id) -> ViewController {
    var presentImpl: ((ViewController) -> Void)?
    let disposable = DisposableSet()
    
    let arguments = CollectibleLinksArguments(toggle: { username in
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { peer in
            var isGroup = true
            if case let .channel(channel) = peer, case .broadcast = channel.info {
                isGroup = false
            }
            let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
            let isActive = username.flags.contains(.isActive)
            let title: String
            let text: String
            let action: String
            switch (isGroup, isActive) {
            case (true, false):
                (title, text, action) = (strings.Group_Setup_ActivateAlertTitle, strings.Group_Setup_ActivateAlertText, strings.Group_Setup_ActivateAlertShow)
            case (true, true):
                (title, text, action) = (strings.Group_Setup_DeactivateAlertTitle, strings.Group_Setup_DeactivateAlertText, strings.Group_Setup_DeactivateAlertHide)
            case (false, false):
                (title, text, action) = (strings.Channel_Setup_ActivateAlertTitle, strings.Channel_Setup_ActivateAlertText, strings.Channel_Setup_ActivateAlertShow)
            case (false, true):
                (title, text, action) = (strings.Channel_Setup_DeactivateAlertTitle, strings.Channel_Setup_DeactivateAlertText, strings.Channel_Setup_DeactivateAlertHide)
            }
            presentImpl?(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: title, text: text, actions: [
                TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: action, action: {
                    disposable.add((context.engine.peers.toggleAddressNameActive(domain: .peer(peerId), name: username.username, active: !isActive)
                    |> deliverOnMainQueue).start(error: { error in
                        let errorText: String
                        switch error {
                        case .activeLimitReached:
                            errorText = isGroup ? strings.Group_Setup_ActiveLimitReachedError : strings.Channel_Setup_ActiveLimitReachedError
                        default:
                            errorText = strings.Login_UnknownError
                        }
                        presentImpl?(textAlertController(context: context, updatedPresentationData: updatedPresentationData, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]))
                    }))
                })
            ]))
        })
    })
    
    let presentationData = updatedPresentationData?.signal ?? context.sharedContext.presentationData
    let signal = combineLatest(queue: .mainQueue(),
        presentationData,
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    )
    |> map { presentationData, peer -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentationData.strings
        let links = (peer?.usernames ?? []).filter { !$0.flags.contains(.isEditable) }
        let ordered = links.filter { $0.flags.contains(.isActive) } + links.filter { !$0.flags.contains(.isActive) }
        
        var entries: [CollectibleLinksEntry] = [.header(strings.Channel_CollectibleLinks_Header)]
        for (index, link) in ordered.enumerated() {
            entries.append(.link(Int32(index), link))
        }
        entries.append(.info(strings.Channel_CollectibleLinks_Help))
        
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(strings.Channel_CollectibleLinks_Title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        disposable.dispose()
    }
    
    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
