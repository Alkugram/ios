import Foundation
import UIKit
import SwiftSignalKit
import Display
import AsyncDisplayKit
import Postbox
import TelegramCore
import TelegramUIPreferences
import ContextUI
import TooltipUI
import ChatMessageItem
import ChatMessageItemView
import ChatMessageBubbleItemNode

/// AlkuGram: the chat screen's one-time onboarding hints (`AlkuGramHints`). Every check here is cheap and starts
/// with `canShow`, so once a hint has been shown its hook costs one UserDefaults read.
extension ChatControllerImpl {
    /// Whether the chat is on screen, on top and not covered by a menu.
    private func alkuGramCanPresentHint() -> Bool {
        guard self.isNodeLoaded, self.didAppear, self.view.window != nil, case .standard(.default) = self.presentationInterfaceState.mode else {
            return false
        }
        if self.effectiveNavigationController?.topViewController !== self {
            return false
        }
        if self.currentContextController != nil || self.presentationInterfaceState.search != nil {
            return false
        }
        #if !ALKUGRAM_APPSTORE
        // A locked chat is under its blur cover until Face ID succeeds.
        if let peerId = self.chatLocation.peerId, AlkuGramChatRules.shared.has(.locked, peerId), !AlkuGramChatRules.shared.isUnlocked(peerId) {
            return false
        }
        #endif
        if let navigationController = self.navigationController as? NavigationController, navigationController.globalOverlayControllers.contains(where: { $0 is ContextController }) {
            return false
        }
        return true
    }

    /// The part of the window where messages are not covered by the navigation bar or the input panel.
    private func alkuGramVisibleHistoryRect() -> CGRect? {
        guard self.isNodeLoaded else {
            return nil
        }
        let rect = self.chatDisplayNode.view.convert(self.chatDisplayNode.bounds, to: nil)
        var minY = rect.minY
        var maxY = rect.maxY
        if let navigationBar = self.navigationBar, !navigationBar.isHidden {
            minY = max(minY, navigationBar.view.convert(navigationBar.bounds, to: nil).maxY)
        }
        let inputBackground = self.chatDisplayNode.inputPanelBackgroundNode
        if !inputBackground.isHidden, inputBackground.bounds.height > 0.0 {
            maxY = min(maxY, inputBackground.view.convert(inputBackground.bounds, to: nil).minY)
        }
        minY += 8.0
        maxY -= 8.0
        if maxY <= minY {
            return nil
        }
        return CGRect(x: rect.minX, y: minY, width: rect.width, height: maxY - minY)
    }

    /// Window rect of a visible, laid-out view, or nil.
    private func alkuGramWindowRect(of view: UIView) -> CGRect? {
        if view.window == nil || view.isHidden || view.alpha < 0.01 || view.bounds.width < 1.0 || view.bounds.height < 1.0 {
            return nil
        }
        return view.convert(view.bounds, to: nil)
    }

    /// Runs `check` after `delay`, once per hint at a time; `check` returns false to retry (a menu was open).
    private func alkuGramScheduleHint(_ hint: AlkuGramHint, delay: Double, attempts: Int = 6, _ check: @escaping (ChatControllerImpl) -> Bool) {
        if self.alkuGramScheduledHints.contains(hint) || !AlkuGramHints.shared.canShow(hint, ignoringCooldown: true) {
            return
        }
        self.alkuGramScheduledHints.insert(hint)
        Queue.mainQueue().after(delay, { [weak self] in
            guard let self else {
                return
            }
            self.alkuGramScheduledHints.remove(hint)
            if !check(self) && attempts > 1 && !AlkuGramHints.shared.wasShown(hint) {
                self.alkuGramScheduleHint(hint, delay: 1.0, attempts: attempts - 1, check)
            }
        })
    }

    /// `.chatActivity`: points at the persistent-activity header button the first time a regular chat appears.
    func alkuGramScheduleChatActivityHint() {
        #if ALKUGRAM_APPSTORE
        let _ = self
        #else
        if !AlkuGramHints.shared.canShow(.chatActivity) {
            return
        }
        self.alkuGramScheduleHint(.chatActivity, delay: 0.8, attempts: 1, { controller in
            guard controller.alkuGramCanPresentHint(), case .standard(.default) = controller.presentationInterfaceState.mode else {
                return false
            }
            // The button is in the bar only for eligible chats (see `updateRightNavigationButtons`).
            guard let activityButton = controller.alkuActivityNavigationButton, controller.secondaryRightNavigationButton?.buttonItem === activityButton.buttonItem else {
                return false
            }
            guard controller.alkuActivityBarButton.isNodeLoaded, let rect = controller.alkuGramWindowRect(of: controller.alkuActivityBarButton.view) else {
                return false
            }
            return AlkuGramHints.shared.present(
                .chatActivity,
                context: controller.context,
                in: controller,
                sourceRect: rect,
                arrow: .top,
                text: alkuL("**Вечная активность:** «печатает…», «записывает голосовое» и «всегда в сети» для этого чата", "**Endless activity:** “typing…”, “recording voice” and “always online” for this chat", "**持续活动：** 本聊天的「正在输入…」「正在录制语音」和「始终在线」", "**النشاط الدائم:** «يكتب…» و«يسجّل صوتًا» و«متصل دائمًا» لهذه المحادثة")
            )
        })
        #endif
    }

    /// `.tripleTap`: after the user's first quick reaction (double tap), points at that message.
    func alkuGramScheduleTripleTapHint(messageId: EngineMessage.Id) {
        #if ALKUGRAM_APPSTORE
        let _ = self
        #else
        if !AlkuGramHints.shared.canShow(.tripleTap, ignoringCooldown: true) || !AlkuGramSettingsStore.shared.current.tripleTapEnabled {
            return
        }
        self.alkuGramScheduleHint(.tripleTap, delay: 0.7, attempts: 1, { controller in
            guard controller.alkuGramCanPresentHint(), let visibleRect = controller.alkuGramVisibleHistoryRect() else {
                return false
            }
            var messageRect: CGRect?
            controller.chatDisplayNode.historyNode.forEachItemNode { itemNode in
                guard messageRect == nil, let itemNode = itemNode as? ChatMessageItemView, let item = itemNode.item, item.message.id == messageId else {
                    return
                }
                let rect = itemNode.view.convert(itemNode.contentFrame(), to: nil).intersection(visibleRect)
                if !rect.isNull, rect.height >= 1.0 {
                    messageRect = rect
                }
            }
            guard let messageRect else {
                return false
            }
            // Keep the bubble on screen: above a message in the lower half, below one in the upper half.
            let arrow: TooltipScreen.ArrowPosition = messageRect.midY > visibleRect.midY ? .bottom : .top
            return AlkuGramHints.shared.present(
                .tripleTap,
                context: controller.context,
                in: controller,
                sourceRect: messageRect,
                arrow: arrow,
                text: alkuL("**Тройной тап** ставит сразу три реакции. Выбрать их: Настройки ▸ Стикеры и эмодзи ▸ Быстрая реакция", "**Triple-tap** sets three reactions at once. Choose them in Settings ▸ Stickers and Emoji ▸ Quick Reaction", "**三击**可一次设置三种反应。选择位置：设置 ▸ 贴纸与表情 ▸ 快速反应", "**النقر الثلاثي** يضع ثلاث تفاعلات دفعة واحدة. اخترها في الإعدادات ▸ الملصقات والرموز ▸ التفاعل السريع"),
                ignoringCooldown: true,
                duration: 7.0
            )
        })
        #endif
    }

    /// `.sendRepeat` and `.forwardAsReply`: hints that follow the input panel, checked on every interface state update.
    func alkuGramCheckInputStateHints() {
        let interfaceState = self.presentationInterfaceState.interfaceState
        #if !ALKUGRAM_APPSTORE
        // Repeat send is not in the App Store build.
        if interfaceState.editMessage == nil, !interfaceState.composeInputState.isEmpty, AlkuGramHints.shared.canShow(.sendRepeat) {
            self.alkuGramScheduleHint(.sendRepeat, delay: 1.0, attempts: 1, { controller in
                let interfaceState = controller.presentationInterfaceState.interfaceState
                guard controller.alkuGramCanPresentHint(), interfaceState.editMessage == nil, !interfaceState.composeInputState.isEmpty else {
                    return false
                }
                guard let buttonFrame = controller.chatDisplayNode.frameForInputActionButton(), buttonFrame.width >= 1.0, buttonFrame.height >= 1.0 else {
                    return false
                }
                return AlkuGramHints.shared.present(
                    .sendRepeat,
                    context: controller.context,
                    in: controller,
                    sourceRect: controller.chatDisplayNode.view.convert(buttonFrame, to: nil),
                    arrow: .bottom,
                    text: alkuL("Зажмите **«Отправить»** — отправить несколько раз подряд или с интервалом", "Press and hold **Send** to send several times in a row or with an interval", "长按**发送**可连续多次发送或按间隔发送", "اضغط مطولًا على **إرسال** للإرسال عدة مرات متتالية أو بفاصل زمني")
                )
            })
        }
        #endif
        if interfaceState.forwardMessageIds != nil, interfaceState.forwardOptionsState?.hideNames == true, AlkuGramHints.shared.canShow(.forwardAsReply, ignoringCooldown: true) {
            // Retried while the forward options menu is still open.
            self.alkuGramScheduleHint(.forwardAsReply, delay: 0.8, { controller in
                let interfaceState = controller.presentationInterfaceState.interfaceState
                guard interfaceState.forwardMessageIds != nil, interfaceState.forwardOptionsState?.hideNames == true else {
                    return true
                }
                guard controller.alkuGramCanPresentHint(), let panelNode = controller.chatDisplayNode.accessoryPanelNode, panelNode.isNodeLoaded, let rect = controller.alkuGramWindowRect(of: panelNode.view) else {
                    return false
                }
                return AlkuGramHints.shared.present(
                    .forwardAsReply,
                    context: controller.context,
                    in: controller,
                    sourceRect: rect,
                    arrow: .bottom,
                    text: alkuL("Смахните любое сообщение для ответа — пересылка уйдёт **ответом** на него", "Swipe any message to reply — the forward will be sent **as a reply** to it", "滑动任意消息以回复——转发将**作为回复**发送给它", "اسحب أي رسالة للرد — سيُرسل إعادة التوجيه **كرد** عليها")
                )
            })
        }
    }

    /// `.botButtons` and `.editHistory`: checked once scrolling / history updates settle.
    func alkuGramScheduleHistoryHintsCheck() {
        #if ALKUGRAM_APPSTORE
        let canShowHint = AlkuGramHints.shared.canShow(.botButtons)
        #else
        let canShowHint = AlkuGramHints.shared.canShow(.botButtons) || AlkuGramHints.shared.canShow(.editHistory)
        #endif
        if !canShowHint {
            return
        }
        self.alkuGramHistoryHintsTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 0.8, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.alkuGramHistoryHintsTimer = nil
            self.alkuGramCheckHistoryHints()
        }, queue: Queue.mainQueue())
        self.alkuGramHistoryHintsTimer = timer
        timer.start()
    }

    private func alkuGramCheckHistoryHints() {
        let wantsBotButtons = AlkuGramHints.shared.canShow(.botButtons)
        #if ALKUGRAM_APPSTORE
        // No edit history in the App Store build.
        let wantsEditHistory = false
        #else
        let wantsEditHistory = AlkuGramHints.shared.canShow(.editHistory)
        #endif
        if !wantsBotButtons && !wantsEditHistory {
            return
        }
        guard self.alkuGramCanPresentHint(), let visibleRect = self.alkuGramVisibleHistoryRect() else {
            return
        }
        var botButtonRect: CGRect?
        #if !ALKUGRAM_APPSTORE
        var editHistoryRect: CGRect?
        #endif
        self.chatDisplayNode.historyNode.forEachItemNode { itemNode in
            guard let itemNode = itemNode as? ChatMessageBubbleItemNode else {
                return
            }
            // Only an inline bot keyboard (the action-buttons node also hosts suggested-post buttons).
            if wantsBotButtons, botButtonRect == nil, let message = itemNode.item?.message, message.attributes.contains(where: { ($0 as? ReplyMarkupMessageAttribute)?.flags.contains(.inline) == true }), let view = itemNode.alkuGramFirstActionButtonView, let rect = self.alkuGramWindowRect(of: view), visibleRect.contains(rect) {
                botButtonRect = rect
            }
            #if !ALKUGRAM_APPSTORE
            if wantsEditHistory, editHistoryRect == nil, let view = itemNode.alkuGramEditHistoryButtonView, let rect = self.alkuGramWindowRect(of: view), visibleRect.contains(rect) {
                editHistoryRect = rect
            }
            #endif
        }
        if let botButtonRect {
            AlkuGramHints.shared.present(
                .botButtons,
                context: self.context,
                in: self,
                sourceRect: botButtonRect,
                arrow: botButtonRect.midY > visibleRect.midY ? .bottom : .top,
                text: alkuL("Зажмите кнопку бота — увидите, **что она отправляет**, и сможете скопировать", "Press and hold a bot button to see **what it sends** and copy it", "长按机器人按钮可查看**它发送的内容**并复制", "اضغط مطولًا على زر البوت لرؤية **ما يرسله** ونسخه")
            )
        }
        #if !ALKUGRAM_APPSTORE
        if botButtonRect == nil, let editHistoryRect {
            AlkuGramHints.shared.present(
                .editHistory,
                context: self.context,
                in: self,
                sourceRect: editHistoryRect,
                arrow: editHistoryRect.midY > visibleRect.midY ? .bottom : .top,
                text: alkuL("**История правок:** нажмите, чтобы увидеть, что было в сообщении до изменения", "**Edit history:** tap to see what the message said before it was edited", "**编辑历史：**点按查看消息编辑前的内容", "**سجل التعديلات:** اضغط لمعرفة ما كانت الرسالة تقوله قبل التعديل")
            )
        }
        #endif
    }
}
