import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AsyncDisplayKit
import Display
import ContextUI
import AccountContext
import AvatarNode
import UndoUI
import ChatControllerInteraction
import WalletContext
import TelegramUIPreferences

/// AlkuGram: the `.ton` domain a link names on its own ("1312.ton", "https://1312.ton/"), or nil when the link
/// points somewhere inside a tonsite (a path or a query) and is just a link.
func alkuGramTonDomain(fromUrl url: String) -> String? {
    var value = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if !value.contains("://") {
        value = "http://" + value
    }
    guard let components = URLComponents(string: value),
          let scheme = components.scheme?.lowercased(), ["http", "https", "tonsite"].contains(scheme),
          let host = components.host?.lowercased(), host.hasSuffix(".ton"), host.count > 4,
          components.user == nil, components.password == nil, components.port == nil,
          components.query == nil, components.fragment == nil,
          components.path.isEmpty || components.path == "/" else {
        return nil
    }
    return host
}

extension ChatControllerImpl {
    /// AlkuGram: the address menu (Send Money / Copy Address / Explorer) for a `.ton` domain, resolved through TON DNS.
    /// Falls back to the ordinary link menu when the domain does not resolve to a wallet.
    func openTonDomainContextMenu(domain: String, url: String, params: ChatControllerInteraction.LongTapParams) {
        guard let message = params.message, let contentNode = params.contentNode, let walletContext = self.context.walletContext else {
            self.openLinkContextMenu(url: url, params: params)
            return
        }

        let context = self.context
        let source: ContextContentSource = .extracted(ChatMessageLinkContextExtractedContentSource(chatNode: self.chatDisplayNode, contentNode: contentNode))
        var menuPresented = false
        params.progress?.set(.single(true))

        let resolved = walletContext.resolveTransferRecipient(domain)
        |> map { recipient -> String? in
            return recipient?.address
        }
        |> `catch` { _ -> Signal<String?, NoError> in
            return .single(nil)
        }
        |> timeout(8.0, queue: Queue.mainQueue(), alternate: .single(nil))
        |> mapToSignal { address -> Signal<(String, WalletSendRequest.Recipient)?, NoError> in
            guard let address, let normalizedAddress = WalletContext.transferAddress(from: address) else {
                return .single(nil)
            }
            return context.engine.wallet.getUserAddresses(addresses: [address])
            |> `catch` { _ -> Signal<[WalletUserAddress], NoError> in
                return .single([])
            }
            |> mapToSignal { addresses -> Signal<(String, WalletSendRequest.Recipient)?, NoError> in
                guard let userAddress = addresses.first(where: { WalletContext.transferAddress(from: $0.address) == normalizedAddress }),
                      let userId = userAddress.userId else {
                    return .single((address, .address(address)))
                }
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: userId))
                |> map { peer -> (String, WalletSendRequest.Recipient)? in
                    guard let peer, case .user = peer else {
                        return (address, .address(address))
                    }
                    return (address, .peer(peer, resolvedAddress: WalletUserAddress(userId: peer.id, address: address, publicKey: userAddress.publicKey)))
                }
            }
        }

        self.navigationActionDisposable.set((resolved
        |> take(1)
        |> deliverOnMainQueue
        |> afterDisposed {
            Queue.mainQueue().async {
                params.progress?.set(.single(false))
                if !menuPresented {
                    contentNode.removeFromSupernode()
                }
            }
        }).startStrict(next: { [weak self] result in
            params.progress?.set(.single(false))
            guard let self, let window = self.window else {
                return
            }
            guard let (address, recipient) = result else {
                // Not a wallet domain: the plain link menu takes over the same content node.
                menuPresented = true
                self.openLinkContextMenu(url: url, params: params)
                return
            }

            let strings = self.presentationData.strings
            var items: [ContextMenuItem] = []
            if WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 }).isAvailable {
                items.append(.action(ContextMenuActionItem(text: strings.Wallet_SendMoney, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Ton"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, dismiss in
                    dismiss(.default)
                    self?.openResolved(result: .sendGrams(transfer: WalletSendRequest(recipient: recipient, amountNanograms: nil)), sourceMessageId: message.id)
                })))
            }
            items.append(.action(ContextMenuActionItem(text: strings.Wallet_CopyAddress, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, dismiss in
                dismiss(.default)
                guard let self else {
                    return
                }
                UIPasteboard.general.string = address
                self.present(UndoOverlayController(presentationData: self.presentationData, content: .copy(text: self.presentationData.strings.Wallet_AddressCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
            })))
            items.append(.action(ContextMenuActionItem(text: alkuL("Открыть Tonsite", "Visit Tonsite", "访问 Tonsite", "زيارة Tonsite"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Browser"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, dismiss in
                dismiss(.default)
                self?.openUrl(url, concealed: false)
            })))
            items.append(.action(ContextMenuActionItem(text: strings.Wallet_ViewInExplorer, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Search"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, dismiss in
                dismiss(.default)
                guard let self,
                      let encodedAddress = address.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else {
                    return
                }
                let configuration = WalletConfiguration.with(appConfiguration: self.context.currentAppConfiguration.with { $0 })
                let baseUrl = configuration.explorerUrl.hasSuffix("/") ? configuration.explorerUrl : configuration.explorerUrl + "/"
                self.openUrl(baseUrl + encodedAddress, concealed: false)
            })))

            items.append(.separator)
            if case let .peer(peer, _) = recipient {
                let avatarSize = CGSize(width: 28.0, height: 28.0)
                let avatarSignal = peerAvatarCompleteImage(account: self.context.account, peer: peer, size: avatarSize)
                let subtitle = NSMutableAttributedString(string: strings.Wallet_ViewProfile)
                if let range = subtitle.string.range(of: ">"), let arrowImage = UIImage(bundleImageName: "Item List/InlineTextRightArrow") {
                    subtitle.addAttribute(.attachment, value: arrowImage, range: NSRange(range, in: subtitle.string))
                    subtitle.addAttribute(.baselineOffset, value: 1.0, range: NSRange(range, in: subtitle.string))
                }
                items.append(.action(ContextMenuActionItem(text: peer.displayTitle(strings: strings, displayOrder: self.presentationData.nameDisplayOrder), textLayout: .secondLineWithAttributedValue(subtitle), icon: { _ in return nil }, iconSource: ContextMenuActionItemIconSource(size: avatarSize, signal: avatarSignal), iconPosition: .left, action: { [weak self] _, dismiss in
                    dismiss(.default)
                    self?.openPeer(peer: peer, navigation: .info(ChatControllerInteractionNavigateToPeer.InfoParams(ignoreInSavedMessages: true)), fromMessage: nil)
                })))
            } else {
                let emptyAction: ((ContextMenuActionItem.Action) -> Void)? = nil
                items.append(.action(ContextMenuActionItem(text: alkuL("У этого адреса нет привязанного аккаунта Telegram.", "This address has no linked Telegram account.", "此地址未关联 Telegram 账号。", "هذا العنوان غير مرتبط بحساب Telegram."), textLayout: .multiline, textFont: .small, icon: { _ in return nil }, action: emptyAction)))
            }

            let controller = makeContextController(presentationData: self.presentationData, source: source, items: .single(ContextController.Items(content: .list(items))), recognizer: params.gesture, gesture: nil, disableScreenshots: false)
            controller.dismissed = { [weak self] in
                self?.canReadHistory.set(true)
            }
            menuPresented = true
            self.canReadHistory.set(false)
            window.presentInGlobalOverlay(controller)
        }))
    }
}
