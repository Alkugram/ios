import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI
import StickerPeekUI
import AlertUI
import PresentationDataUtils

// AlkuGram: a second step before a tapped sticker or GIF is sent (Settings ▸ AlkuGram ▸ Chats).
extension ChatControllerImpl {
    func alkuGramPresentStickerPreview(file: TelegramMediaFile, send: @escaping () -> Void) {
        let presentationData = self.presentationData
        let content = StickerPreviewPeekContent(
            context: self.context,
            theme: presentationData.theme,
            strings: presentationData.strings,
            item: .pack(file),
            menu: [
                .action(ContextMenuActionItem(text: alkuL("Отправить", "Send", "发送", "إرسال"), icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Resend"), color: theme.actionSheet.primaryTextColor)
                }, action: { _, f in
                    f(.default)
                    send()
                }))
            ],
            openPremiumIntro: {}
        )
        self.presentInGlobalOverlay(makePeekController(presentationData: presentationData, content: content, sourceView: { return nil }, activateImmediately: true))
    }

    func alkuGramConfirmGif(send: @escaping () -> Void) {
        self.present(textAlertController(context: self.context, updatedPresentationData: self.updatedPresentationData, title: nil, text: alkuL("Отправить эту GIF?", "Send this GIF?", "发送此 GIF？", "إرسال هذه الصورة المتحركة؟"), actions: [
            TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: alkuL("Отправить", "Send", "发送", "إرسال"), action: send)
        ]), in: .window(.root))
    }
}
