import Foundation
import UIKit
import TelegramCore

// AlkuGram: without bubbles, what an incoming message answers stands in a line above its author, as in Telegram for
// iOS 13.6: a small avatar, the name and the text in up to two lines, and a connector from it down to the message's own
// avatar. Measured there on a 402pt wide screen with 17pt text.

/// Between the line and the top of the message's avatar.
public let chatMessageBubblelessReplyLineAvatarSpacing: CGFloat = 5.0
/// How much lower the message's own avatar starts than the line would without it, besides the line's height: the line
/// stands where the author's name did.
public let chatMessageBubblelessReplyLineTopOffset: CGFloat = 1.0

/// The connector: from above the middle of the message's avatar up to the middle of the line, then right to the line.
public func chatMessageBubblelessReplyConnectorPath(lineHeight: CGFloat, firstLineCenterY: CGFloat) -> UIBezierPath {
    let startX = -(chatMessageBubblelessAvatarGap + chatMessageBubblelessAvatarSize * 0.5)
    let startY = lineHeight + chatMessageBubblelessReplyLineAvatarSpacing - 5.0
    let endX: CGFloat = -5.5
    let radius = min(12.0, max(0.0, startY - firstLineCenterY))
    let path = UIBezierPath()
    path.move(to: CGPoint(x: startX, y: startY))
    path.addLine(to: CGPoint(x: startX, y: firstLineCenterY + radius))
    path.addArc(withCenter: CGPoint(x: startX + radius, y: firstLineCenterY + radius), radius: radius, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
    path.addLine(to: CGPoint(x: endX, y: firstLineCenterY))
    return path
}

/// Whether an incoming message shows what it answers in a line above its author; such a message starts a run of its own.
/// A quote, a story, a poll's option, and what stands beside a sticker, a round video or a large emoji keep their block,
/// as does a card, which keeps the block inside its outline.
public func chatMessageBubblelessHasReplyLine(style: ChatMessageBubbleStyle, message: EngineRawMessage, threadRootId: EngineMessage.Id?, isLargeEmoji: Bool) -> Bool {
    guard style == .bubbleless, !isLargeEmoji else {
        return false
    }
    var targetId: EngineMessage.Id?
    for attribute in message.attributes {
        if let attribute = attribute as? ReplyMessageAttribute {
            if attribute.quote != nil || attribute.innerSubject != nil {
                return false
            }
            targetId = attribute.messageId
        } else if attribute is QuotedReplyMessageAttribute || attribute is ReplyStoryAttribute {
            return false
        }
    }
    guard let targetId, message.associatedMessages[targetId] != nil, targetId != threadRootId else {
        return false
    }
    if let threadId = message.threadId, Int32(clamping: threadId) == targetId.id, let peer = message.peers[message.id.peerId], peer.isForumOrMonoForum {
        // The topic's first message, which every message of the topic answers.
        return false
    }
    for media in message.media {
        if let file = media as? TelegramMediaFile, file.isInstantVideo || file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
            return false
        } else if media is TelegramMediaDice || media is TelegramMediaUnsupported || media is TelegramMediaStory {
            return false
        }
    }
    return true
}
