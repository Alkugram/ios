import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import UndoUI

// AlkuGram: the row and banner actions chat list v2 declares (`ChatListV2PageInteractionHost`) but upstream never wired,
// so their taps did nothing: a web app bot's inline Open, and the banners' birthday, Premium, Stars top-up, photo setup
// and account freeze. Each does what today's chat list does (`ChatListControllerImpl.loadDisplayNode`).
extension ChatListV2Screen {
    func alkuGramSetupMissingRowHooks(_ host: ChatListV2PageInteractionHost) {
        host.openWebApp = { [weak self] user in
            guard let self else {
                return
            }
            self.context.sharedContext.openWebApp(
                context: self.context,
                parentController: self,
                updatedPresentationData: nil,
                botPeer: .user(user),
                chatPeer: nil,
                threadId: nil,
                buttonText: "",
                url: "",
                simple: true,
                source: .generic,
                skipTermsOfService: true,
                payload: nil,
                verifyAgeCompletion: nil
            )
        }
        host.openStarsTopup = { [weak self] amount in
            guard let self, let starsContext = self.context.starsContext else {
                return
            }
            let controller = self.context.sharedContext.makeStarsPurchaseScreen(context: self.context, starsContext: starsContext, options: [], purpose: amount.flatMap({ .topUp(requiredStars: $0, purpose: "subs") }) ?? .generic, targetPeerId: nil, customTheme: nil, completion: { _ in })
            self.push(controller)
        }
        host.openPremiumManagement = { [weak self] in
            guard let self else {
                return
            }
            let context = self.context
            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
            let url = premiumConfiguration.subscriptionManagementUrl
            guard !url.isEmpty else {
                return
            }
            context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: !url.hasPrefix("tg://") && !url.contains("?start="), presentationData: context.sharedContext.currentPresentationData.with({ $0 }), navigationController: self.navigationController as? NavigationController, dismissInput: {})
        }
        host.openAccountFreezeInfo = { [weak self] in
            guard let self else {
                return
            }
            self.push(self.context.sharedContext.makeAccountFreezeInfoScreen(context: self.context))
        }
        host.openPhotoSetup = { [weak self] in
            guard let self, let rootController = self.navigationController as? TelegramRootControllerInterface else {
                return
            }
            rootController.openPhotoSetup(completedWithUploadingImage: { _, _ in
                return nil
            })
        }
        host.openBirthdaySetup = { [weak self] in
            self?.alkuGramOpenBirthdaySetup()
        }
    }

    private func alkuGramOpenBirthdaySetup() {
        let context = self.context
        let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()

        let settingsPromise: Promise<AccountPrivacySettings?>
        if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface, let current = rootController.getPrivacySettings() {
            settingsPromise = current
        } else {
            settingsPromise = Promise()
            settingsPromise.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        }

        let controller = context.sharedContext.makeBirthdayPickerScreen(
            context: context,
            settings: settingsPromise,
            openSettings: { [weak self] in
                guard let self else {
                    return
                }
                self.context.sharedContext.makeBirthdayPrivacyController(context: self.context, settings: settingsPromise, openedFromBirthdayScreen: true, present: { [weak self] c in
                    self?.push(c)
                })
            },
            completion: { [weak self] value in
                guard let self else {
                    return
                }
                let _ = context.engine.accountData.updateBirthday(birthday: value).startStandalone()
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                self.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: presentationData.strings.Birthday_Added, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                    return true
                }), in: .current)
            }
        )
        self.push(controller)
    }
}
