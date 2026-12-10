import Foundation
import UIKit
import Display
import AccountContext
import TelegramPresentationData
import PresentationDataUtils
import SwiftSignalKit
import ContextUI
import TelegramCore
import AvatarNode
import AsyncDisplayKit
import ComponentFlow
import ComponentDisplayAdapters
import EmojiStatusComponent
import SettingsUI
import TelegramUIPreferences

extension PeerInfoScreenNode {
    func accountContextMenuItems(context: AccountContext, moveUp: (() -> Void)? = nil, moveDown: (() -> Void)? = nil, logout: @escaping () -> Void) -> Signal<[ContextMenuItem], NoError> {
        let strings = context.sharedContext.currentPresentationData.with({ $0 }).strings
        return context.engine.messages.unreadChatListPeerIds(groupId: .root, filterPredicate: nil)
        |> map { unreadChatListPeerIds -> [ContextMenuItem] in
            var items: [ContextMenuItem] = []
            
            if !unreadChatListPeerIds.isEmpty {
                items.append(.action(ContextMenuActionItem(text: strings.ChatList_Context_MarkAllAsRead, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/MarkAsRead"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    let _ = (context.engine.messages.markAllChatsAsReadInteractively(items: [(groupId: .root, filterPredicate: nil)])
                    |> deliverOnMainQueue).startStandalone(completed: {
                        f(.default)
                    })
                })))
            }
            
            // AlkuGram: the accounts' order in this list (and in the account switcher).
            if let moveUp {
                items.append(.action(ContextMenuActionItem(text: alkuL("Переместить выше", "Move Up", "上移", "نقل للأعلى"), icon: { theme in generateTintedImage(image: UIImage(systemName: "arrow.up"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    moveUp()
                })))
            }
            if let moveDown {
                items.append(.action(ContextMenuActionItem(text: alkuL("Переместить ниже", "Move Down", "下移", "نقل للأسفل"), icon: { theme in generateTintedImage(image: UIImage(systemName: "arrow.down"), color: theme.contextMenu.primaryColor) }, action: { _, f in
                    f(.default)
                    moveDown()
                })))
            }
            
            items.append(.action(ContextMenuActionItem(text: strings.Settings_Context_Logout, textColor: .destructive, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Logout"), color: theme.contextMenu.destructiveColor) }, action: { _, f in
                logout()
                f(.default)
            })))
            
            return items
        }
    }
    
    func accountContextMenu(id: AccountRecordId, node: ASDisplayNode, gesture: ContextGesture?) {
        var selectedAccount: Account?
        var listedIds: [AccountRecordId] = []
        let _ = (self.accountsAndPeers.get()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { accountsAndPeers in
            listedIds = accountsAndPeers.map { $0.0.account.id }
            for (account, _, _) in accountsAndPeers {
                if account.account.id == id {
                    selectedAccount = account.account
                    break
                }
            }
        })
        if let selectedAccount = selectedAccount {
            let accountContext = self.context.sharedContext.makeTempAccountContext(account: selectedAccount)
            let chatListController = accountContext.sharedContext.makeChatListController(context: accountContext, location: .chatList(groupId: EngineChatList.Group(.root)), controlsHistoryPreload: false, hideNetworkActivityStatus: true, previewing: true, enableDebugActions: false, isSideList: false)
                    
            var moveUp: (() -> Void)?
            var moveDown: (() -> Void)?
            if let index = listedIds.firstIndex(of: id) {
                if index > 0 {
                    let neighbor = listedIds[index - 1]
                    moveUp = { [weak self] in
                        self?.alkuSwapAccounts(id, neighbor)
                    }
                }
                if index + 1 < listedIds.count {
                    let neighbor = listedIds[index + 1]
                    moveDown = { [weak self] in
                        self?.alkuSwapAccounts(id, neighbor)
                    }
                }
            }
            let contextController = makeContextController(presentationData: self.presentationData, source: .controller(ContextControllerContentSourceImpl(controller: chatListController, sourceNode: node)), items: accountContextMenuItems(context: accountContext, moveUp: moveUp, moveDown: moveDown, logout: { [weak self] in
                self?.logoutAccount(id: id)
            }) |> map { ContextController.Items(content: .list($0)) }, gesture: gesture)
            self.controller?.presentInGlobalOverlay(contextController)
        } else {
            gesture?.cancel()
        }
    }

    /// AlkuGram: swaps two accounts in the order every account list follows (the current account keeps its place).
    func alkuSwapAccounts(_ first: AccountRecordId, _ second: AccountRecordId) {
        let accountManager = self.context.sharedContext.accountManager
        let _ = (self.context.sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { _, accounts, _ -> Signal<Never, NoError> in
            var ids = accounts.map { $0.0 }
            guard let firstIndex = ids.firstIndex(of: first), let secondIndex = ids.firstIndex(of: second) else {
                return .complete()
            }
            ids.swapAt(firstIndex, secondIndex)
            return alkuGramUpdateAccountOrder(accountManager: accountManager, orderedIds: ids)
        }).startStandalone()
    }

    func switchToAccount(id: AccountRecordId) {
        self.accountsAndPeers.set(.never())
        self.context.sharedContext.switchToAccount(id: id, fromSettingsController: nil, withChatListController: nil)
    }
    
    func logoutAccount(id: AccountRecordId) {
        let presentationData = self.presentationData
        self.logoutConfirmationDisposable.set(nil)
        self.logoutConfirmationDisposable.set((self.context.sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { primary, accounts, _ -> Signal<String, NoError> in
            let accountContext: AccountContext?
            if let primary, primary.account.id == id {
                accountContext = primary
            } else {
                accountContext = accounts.first(where: { $0.0 == id })?.1
            }
            guard let accountContext else { return .complete() }
            return logoutConfirmationText(context: accountContext, presentationData: presentationData)
        }
        |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self else { return }
            let controller = textAlertController(
                context: self.context,
                updatedPresentationData: self.controller?.updatedPresentationData,
                title: presentationData.strings.Settings_LogoutConfirmationTitle,
                text: text,
                actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                    }),
                    TextAlertAction(type: .defaultDestructiveAction, title: presentationData.strings.Settings_Logout, action: { [weak self] in
                        if let strongSelf = self {
                            let _ = logoutFromAccount(id: id, accountManager: strongSelf.context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).startStandalone()
                        }
                    })
                ],
                parseMarkdown: true
            )
            self.controller?.present(controller, in: .window(.root))
        }))
    }
}

private func cancelContextGestures(view: UIView) {
    if let gestureRecognizers = view.gestureRecognizers {
        for gesture in gestureRecognizers {
            if let gesture = gesture as? ContextGesture {
                gesture.cancel()
            }
        }
    }
    for subview in view.subviews {
        cancelContextGestures(view: subview)
    }
}
