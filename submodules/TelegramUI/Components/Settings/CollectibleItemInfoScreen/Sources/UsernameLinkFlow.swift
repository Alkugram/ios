import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PresentationDataUtils
import AlertComponent
import OverlayStatusController
import UndoUI
import WalletContext
import WalletAuthorizationUI

/// Whether the account's wallet holds the NFT of `username`.
func walletUsernameCollectible(walletContext: WalletContext, username: String) -> WalletContext.Collectible? {
    return walletContext.stateValue.collectibles.items.first(where: { item in
        guard item.kind == .username else {
            return false
        }
        var name = item.name.lowercased()
        if name.hasPrefix("@") {
            name.removeFirst()
        }
        if name.hasSuffix(".t.me") {
            name.removeLast(5)
        }
        return name == username.lowercased()
    })
}

/// Links a collectible username of the account's wallet: to the profile, a public channel or group (a request), to a
/// bot (after one payment on the blockchain) or to the wallet itself (a transaction that changes its TON DNS record).
/// The transactions come ready from the server; the wallet signs them as they are, and only after the user has seen
/// what they cost.
final class UsernameLinkFlow {
    private let context: AccountContext
    private let username: String
    private let getController: () -> ViewController?
    /// The link changed or may have: the card asks the server again.
    private let updated: () -> Void
    
    private let disposable = MetaDisposable()
    private let signingDisposable = MetaDisposable()
    private static var transferObservers: [String: Disposable] = [:]
    
    init(context: AccountContext, username: String, getController: @escaping () -> ViewController?, updated: @escaping () -> Void) {
        self.context = context
        self.username = username
        self.getController = getController
        self.updated = updated
    }
    
    deinit {
        self.disposable.dispose()
        self.signingDisposable.dispose()
    }
    
    private var presentationData: PresentationData {
        return self.context.sharedContext.currentPresentationData.with { $0 }
    }
    
    private var strings: PresentationStrings {
        return self.presentationData.strings
    }
    
    private func gramsText(_ amount: Int64) -> String {
        return formatTonAmountText(amount, dateTimeFormat: self.presentationData.dateTimeFormat, maxDecimalPositions: nil, formatString: self.strings.Currency_Grams)
    }
    
    func openTargets(info: TelegramCollectibleItemInfo, targets: Signal<CollectibleUsernameTargets, NoError>) {
        let controller = usernameLinkTargetController(
            context: self.context,
            info: info,
            walletAddress: self.context.walletContext?.stateValue.walletAddress,
            pendingBotId: UsernameBotPayments.shared.pendingBotId(context: self.context, username: self.username),
            targets: targets,
            select: { [weak self] target, controller in
                guard let self else {
                    return
                }
                switch target {
                case let .peer(peer):
                    self.confirm(peer: peer, info: info, listController: controller)
                case .wallet:
                    controller.dismiss()
                    self.requestWalletLink()
                }
            }
        )
        self.getController()?.push(controller)
    }
    
    private func placeText(_ peer: EnginePeer?) -> String {
        guard let peer else {
            return self.strings.Username_Link_YourWallet
        }
        if peer.id == self.context.account.peerId {
            return self.strings.Username_Link_YourProfile
        }
        return "**\(peer.displayTitle(strings: self.strings, displayOrder: self.presentationData.nameDisplayOrder))**"
    }
    
    private func confirm(peer: EnginePeer, info: TelegramCollectibleItemInfo, listController: ViewController) {
        let strings = self.strings
        let title: String
        let text: String
        if info.assignedTo != nil || info.isAssignedToMyWallet {
            title = strings.Username_Link_ReassignTitle
            text = strings.Username_Link_ReassignText("@\(self.username)", self.placeText(info.assignedTo), self.placeText(peer)).string
        } else {
            title = strings.Username_Link_ConfirmTitle
            text = strings.Username_Link_ConfirmText("@\(self.username)", self.placeText(peer)).string
        }
        listController.present(textAlertController(context: self.context, title: title, text: text, actions: [
            TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: strings.Username_Link_Proceed, action: { [weak self, weak listController] in
                listController?.dismiss()
                self?.link(to: peer)
            })
        ], parseMarkdown: true), in: .window(.root))
    }
    
    // MARK: A peer
    
    private func link(to peer: EnginePeer) {
        let hideProgress = self.showProgress(cancelled: { [weak self] in
            // The server may have done it already.
            self?.disposable.set(nil)
            self?.updated()
        })
        self.disposable.set((self.context.engine.peers.assignCollectibleUsername(username: self.username, peerId: peer.id)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            hideProgress()
            guard let self else {
                return
            }
            var isBot = false
            if case let .user(user) = peer, user.botInfo != nil {
                isBot = true
            }
            switch result {
            case .assigned:
                if isBot {
                    UsernameBotPayments.shared.cancel(context: self.context, username: self.username)
                } else {
                    UsernameBotPayments.shared.linkedElsewhere(context: self.context, username: self.username)
                }
                self.updated()
                self.presentLinked(peer: peer)
            case let .transaction(address, payload, amount):
                if isBot {
                    self.payForBots(bot: peer, address: address, payload: payload, amount: amount)
                } else {
                    self.present(error: .generic(""))
                }
            }
        }, error: { [weak self] error in
            hideProgress()
            self?.updated()
            self?.present(error: error)
        }))
    }
    
    private func presentLinked(peer: EnginePeer) {
        HapticFeedback().success()
        self.presentToast(self.strings.Username_Link_Done("@\(self.username)", peer.displayTitle(strings: self.strings, displayOrder: self.presentationData.nameDisplayOrder)).string, isSuccess: true)
    }
    
    // MARK: A bot: one payment, then every bot of the account
    
    private func payForBots(bot: EnginePeer, address: String, payload: Data, amount: Int64) {
        let botName = bot.displayTitle(strings: self.strings, displayOrder: self.presentationData.nameDisplayOrder)
        if UsernameBotPayments.shared.pending(context: self.context, username: self.username) != nil {
            // Paid already, the server has yet to see it.
            UsernameBotPayments.shared.changeBot(context: self.context, username: self.username, botId: bot.id)
            self.presentToast(self.strings.Username_Link_PaymentWait("@\(self.username)", botName).string, isSuccess: false)
            return
        }
        self.prepare(address: address, payload: payload, amount: amount, completion: { [weak self] walletContext, prepared in
            guard let self else {
                let _ = walletContext.discardPreparedTransfer(prepared).start()
                return
            }
            let strings = self.strings
            let text = strings.Username_Link_PaymentText("@\(self.username)").string
                + "\n\n" + strings.Username_Link_PaymentPrice(self.gramsText(amount)).string
                + "\n" + strings.Username_Link_NetworkFee(self.gramsText(prepared.fee)).string
            self.presentConfirmation(title: strings.Username_Link_PaymentTitle, text: text, action: strings.Username_Link_Pay, confirmed: { [weak self] in
                self?.sendBotPayment(walletContext: walletContext, prepared: prepared, bot: bot, botName: botName)
            }, cancelled: {
                let _ = walletContext.discardPreparedTransfer(prepared).start()
            })
        })
    }
    
    private func sendBotPayment(walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, bot: EnginePeer, botName: String) {
        let context = self.context
        let username = self.username
        UsernameBotPayments.shared.begin(context: context, username: username, botId: bot.id)
        self.submit(walletContext: walletContext, prepared: prepared, sent: { [self] isUncertain in
            if isUncertain {
                // It may have left the phone: the payment is remembered, and the server asked for it.
                UsernameBotPayments.shared.resume(context: context, username: username)
                self.presentAlert(text: self.strings.Username_Link_ErrorUncertain)
            } else {
                UsernameBotPayments.shared.accept(context: context, username: username)
                self.presentToast(self.strings.Username_Link_PaymentSent("@\(username)", botName).string, isSuccess: true)
            }
        }, failed: {
            UsernameBotPayments.shared.cancel(context: context, username: username)
        }, settled: { [self] isCompleted in
            guard !isCompleted else {
                return
            }
            UsernameBotPayments.shared.cancel(context: context, username: username)
            self.presentAlert(text: self.strings.Username_Link_PaymentFailed("@\(username)").string)
        })
    }
    
    // MARK: The wallet: the username's TON DNS record
    
    private func requestWalletLink() {
        guard let walletContext = self.context.walletContext, case .wallet = walletContext.stateValue.phase else {
            self.presentAlert(text: self.strings.Username_Link_ErrorWallet)
            return
        }
        let hideProgress = self.showProgress(cancelled: { [weak self] in
            self?.disposable.set(nil)
        })
        self.disposable.set((self.context.engine.peers.assignCollectibleUsername(username: self.username, peerId: nil)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            hideProgress()
            guard let self else {
                return
            }
            guard case let .transaction(address, payload, amount) = result else {
                self.updated()
                return
            }
            // The record lives in the username's own NFT: a transaction to any other contract is not signed.
            if let collectible = walletUsernameCollectible(walletContext: walletContext, username: self.username), !WalletContext.isSelfTransfer(recipient: address, walletAddress: collectible.address) {
                self.presentAlert(text: self.strings.Username_Link_ErrorTarget)
                return
            }
            self.presentConfirmation(
                title: self.strings.Username_Link_WalletTitle,
                text: self.strings.Username_Link_WalletText("@\(self.username)", self.gramsText(amount)).string,
                action: self.strings.Username_Link_Proceed,
                confirmed: { [weak self] in
                    self?.prepare(address: address, payload: payload, amount: amount, completion: { walletContext, prepared in
                        guard let self else {
                            let _ = walletContext.discardPreparedTransfer(prepared).start()
                            return
                        }
                        self.sendWalletLink(walletContext: walletContext, prepared: prepared)
                    })
                },
                cancelled: {}
            )
        }, error: { [weak self] error in
            hideProgress()
            self?.present(error: error)
        }))
    }
    
    private func sendWalletLink(walletContext: WalletContext, prepared: WalletContext.PreparedTransfer) {
        let username = self.username
        self.submit(walletContext: walletContext, prepared: prepared, sent: { [self] isUncertain in
            if isUncertain {
                self.presentAlert(text: self.strings.Username_Link_ErrorUncertain)
            } else {
                self.presentToast(self.strings.Username_Link_WalletSent("@\(username)").string, isSuccess: true)
            }
        }, failed: {}, settled: { [self] isCompleted in
            if isCompleted {
                self.updated()
                HapticFeedback().success()
                self.presentToast(self.strings.Username_Link_WalletDone("@\(username)").string, isSuccess: true)
            } else {
                self.presentAlert(text: self.strings.Username_Link_WalletFailed("@\(username)").string)
            }
        })
    }
    
    // MARK: Transactions
    
    /// Unlocks the wallet if it has to be, then prepares the transaction, which also counts its network fee.
    private func prepare(address: String, payload: Data, amount: Int64, completion: @escaping (WalletContext, WalletContext.PreparedTransfer) -> Void) {
        guard let walletContext = self.context.walletContext, case .wallet = walletContext.stateValue.phase else {
            self.presentAlert(text: self.strings.Username_Link_ErrorWallet)
            return
        }
        self.signingDisposable.set(requestWalletSigningAccess(
            context: self.context,
            walletContext: walletContext,
            present: { [weak self] controller in
                self?.getController()?.present(controller, in: .window(.root))
            },
            push: { [weak self] controller in
                self?.getController()?.push(controller)
            },
            completion: { [weak self] granted in
                guard let self, granted else {
                    return
                }
                let hideProgress = self.showProgress(cancelled: { [weak self] in
                    self?.disposable.set(nil)
                })
                self.disposable.set((walletContext.whenIdle {
                    return walletContext.prepareGiftOnchainSaleTransfer(collectible: nil, address: address, payload: payload, amount: amount, allowsGasless: false)
                }
                |> deliverOnMainQueue).start(next: { prepared in
                    hideProgress()
                    completion(walletContext, prepared)
                }, error: { [weak self] error in
                    hideProgress()
                    self?.present(walletError: error)
                }))
            }
        ))
    }
    
    /// The callbacks keep the flow alive, so that the outcome is told also when the card is closed by then.
    /// `sent` once the wallet has handed the transaction over (`isUncertain` when it cannot tell whether it did), then
    /// `settled` with what the blockchain made of it.
    private func submit(walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, sent: @escaping (Bool) -> Void, failed: @escaping () -> Void, settled: @escaping (Bool) -> Void) {
        let hideProgress = self.showProgress(cancelled: nil)
        // Not kept in `disposable`: a transaction being sent does not stop with the card.
        let _ = (walletContext.submitTransfer(prepared)
        |> deliverOnMainQueue).start(next: { transfer in
            hideProgress()
            sent(transfer.status == .submissionUnknown)
            
            UsernameLinkFlow.transferObservers[transfer.id]?.dispose()
            UsernameLinkFlow.transferObservers[transfer.id] = (walletContext.state
            |> map { state -> Bool? in
                switch state.transactions.items.first(where: { $0.presentationId == "pending:\(transfer.id)" })?.status {
                case .completed:
                    return true
                case .failed:
                    return false
                default:
                    return nil
                }
            }
            |> filter { $0 != nil }
            |> take(1)
            |> timeout(30.0 * 60.0, queue: .mainQueue(), alternate: .single(nil))
            |> deliverOnMainQueue).start(next: { isCompleted in
                UsernameLinkFlow.transferObservers.removeValue(forKey: transfer.id)?.dispose()
                if let isCompleted {
                    settled(isCompleted)
                }
            })
        }, error: { [weak self] error in
            hideProgress()
            failed()
            self?.present(walletError: error)
        })
    }
    
    // MARK: Presentation
    
    private func showProgress(cancelled: (() -> Void)?) -> () -> Void {
        let controller = OverlayStatusController(theme: self.presentationData.theme, type: .loading(cancelled: cancelled))
        let presentation = (Signal<Never, NoError> { [weak self] _ in
            self?.getController()?.present(controller, in: .window(.root))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.3, queue: Queue.mainQueue())).start()
        return {
            presentation.dispose()
        }
    }
    
    private func presentConfirmation(title: String, text: String, action: String, confirmed: @escaping () -> Void, cancelled: @escaping () -> Void) {
        guard let controller = self.getController() else {
            cancelled()
            return
        }
        var isConfirmed = false
        let alertController = textAlertController(context: self.context, title: title, text: text, actions: [
            TextAlertAction(type: .genericAction, title: self.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: action, action: {
                isConfirmed = true
                confirmed()
            })
        ], parseMarkdown: true, dismissOnOutsideTap: true)
        // Every way out of it: Cancel, a tap outside, Escape.
        (alertController as? AlertScreen)?.dismissed = { _ in
            if !isConfirmed {
                cancelled()
            }
        }
        controller.present(alertController, in: .window(.root))
    }
    
    private func presentAlert(text: String) {
        guard !text.isEmpty else {
            return
        }
        let alertController = textAlertController(context: self.context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: self.strings.Common_OK, action: {})], parseMarkdown: true)
        if let controller = self.getController() {
            controller.present(alertController, in: .window(.root))
        } else {
            self.context.sharedContext.presentGlobalController(alertController, nil)
        }
    }
    
    private func presentToast(_ text: String, isSuccess: Bool) {
        let content: UndoOverlayContent = isSuccess ? .actionSucceeded(title: nil, text: text, cancel: nil, destructive: false) : .info(title: nil, text: text, timeout: nil, customUndoText: nil)
        let toast = UndoOverlayController(presentationData: self.presentationData, content: content, elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false })
        if let controller = self.getController() {
            controller.present(toast, in: .window(.root))
        } else {
            self.context.sharedContext.presentGlobalController(toast, nil)
        }
    }
    
    func present(error: CollectibleUsernameAssignmentError) {
        let strings = self.strings
        let text: String
        switch error {
        case .notOwned:
            text = strings.Username_Link_ErrorNotOwned
        case .invalidTarget:
            text = strings.Username_Link_ErrorTarget
        case .activeLimitReached:
            text = strings.Username_ActiveLimitReachedError
        case .notFound:
            text = strings.Username_Link_ErrorNotFound
        case .floodWait:
            text = strings.Login_CodeFloodError
        case .generic:
            text = strings.Login_UnknownError
        }
        self.presentAlert(text: text)
    }
    
    private func present(walletError error: WalletContext.WalletError) {
        let strings = self.strings
        switch error {
        case .authorizationCancelled:
            break
        case .unavailable, .noWallet:
            self.presentAlert(text: strings.Username_Link_ErrorWallet)
        case let .insufficientBalance(required):
            self.presentAlert(text: strings.Username_Link_ErrorBalance(self.gramsText(required)).string)
        default:
            self.presentAlert(text: walletAuthorizationErrorMessage(error, strings: strings)?.text ?? strings.Username_Link_ErrorNotSent)
        }
    }
}
