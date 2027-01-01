import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import AppBundle
import ChatMessageItemCommon

/// "Edit Caption" of an own photo or video in the viewer: the chat opens at the message with its text in the input, as
/// Edit in the message's menu. Nil where the message cannot be edited, or where its chat would not open at it (a
/// scheduled or a quick reply message, a topic's).
func galleryEditCaptionItem(context: AccountContext, limitsConfiguration: EngineConfiguration.Limits, peer: EnginePeer?, message: EngineRawMessage?, presentationData: PresentationData, open: @escaping (NavigateToChatControllerParams) -> Void, navigationController: @escaping () -> NavigationController?) -> ContextMenuItem? {
    guard let peer, let message, message.id.namespace == Namespaces.Message.Cloud, message.adAttribute == nil else {
        return nil
    }
    if case let .channel(channel) = peer, channel.flags.contains(.isForum) || channel.flags.contains(.isMonoforum) {
        return nil
    }
    guard canEditMessage(accountPeerId: context.account.peerId, limitsConfiguration: limitsConfiguration, message: message) else {
        return nil
    }
    let messageId = message.id
    return .action(ContextMenuActionItem(text: presentationData.strings.Conversation_EditingCaptionPanelTitle, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.contextMenu.primaryColor)
    }, action: { _, f in
        if let navigationController = navigationController() {
            open(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: nil, timecode: nil, setupReply: false), completion: { controller in
                controller.beginEditingMessage(id: messageId)
            }))
        }
        f(.default)
    }))
}
