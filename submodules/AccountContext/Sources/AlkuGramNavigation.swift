import Foundation
import Display
import SwiftSignalKit
import TelegramCore

/// AlkuGram: opens the chat at one message (in its topic, for a forum).
public func alkuGramOpenMessage(context: AccountContext, messageId: EngineMessage.Id, threadId: Int64?, navigationController: NavigationController) {
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
    |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] peer in
        guard let peer, let navigationController else {
            return
        }
        if case let .channel(channel) = peer, channel.isForumOrMonoForum, let threadId {
            let _ = context.sharedContext.navigateToForumThread(context: context, peerId: peer.id, threadId: threadId, messageId: messageId, navigationController: navigationController, activateInput: nil, scrollToEndIfExists: false, keepStack: .default, animated: true).startStandalone()
        } else {
            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false)))
        }
    })
}

/// AlkuGram: opens the chat at its very first message. `failed` runs when the server names none (an empty chat, no
/// connection for 15 seconds).
public func alkuGramOpenFirstMessage(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64? = nil, navigationController: NavigationController, failed: @escaping () -> Void) {
    // The message next after the beginning of time.
    let _ = (context.engine.messages.searchMessageIdByTimestamp(peerId: peerId, threadId: threadId, timestamp: 1)
    |> take(1)
    |> timeout(15.0, queue: Queue.mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] messageId in
        guard let navigationController else {
            return
        }
        guard let messageId else {
            failed()
            return
        }
        alkuGramOpenMessage(context: context, messageId: messageId, threadId: threadId, navigationController: navigationController)
    })
}
