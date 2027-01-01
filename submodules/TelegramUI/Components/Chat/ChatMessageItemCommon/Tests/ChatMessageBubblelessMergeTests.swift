import XCTest
import Postbox
import TelegramCore
import ChatMessageItemCommon

private func makeRoundVideoFile() -> TelegramMediaFile {
    return TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1),
        partialReference: nil,
        resource: LocalFileMediaResource(fileId: 1),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "video/mp4",
        size: 1024,
        attributes: [.Video(duration: 1.0, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
        alternativeRepresentations: []
    )
}

// Runs without bubbles: one author's messages within ten minutes, whatever they carry (spec 5.4).
final class ChatMessageBubblelessMergeTests: XCTestCase {
    private let group = makeGroupChannel(id: 100)
    private let userA = makeUser(id: 2)
    private let userB = makeUser(id: 3)

    private func fingerprint(_ message: Message) -> ChatMessageMergeFingerprint {
        return ChatMessageMergeFingerprint(message: message, accountPeerId: accountPeerIdForTests, bubbleless: true)
    }

    private func merge(_ upper: Message, _ lower: Message) -> ChatMessageMerge {
        return chatMessageBubblelessMerge(upper: self.fingerprint(upper), lower: self.fingerprint(lower))
    }

    func testSameAuthorWithinTenMinutesMergesWhateverTheMedia() {
        let text = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000)
        let roundVideo = makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1300, media: [makeRoundVideoFile()])
        XCTAssertEqual(chatMessageMerge(upper: self.fingerprint(roundVideo), lower: self.fingerprint(text)), .none)
        XCTAssertEqual(self.merge(roundVideo, text), .semanticallyMerged)
    }

    func testTenMinutesApartStartsANewRun() {
        let first = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, media: [makeRoundVideoFile()])
        let tooLate = makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1000 + chatMessageBubblelessRunInterval, media: [makeRoundVideoFile()])
        let justInTime = makeMessage(stableId: 3, peer: self.group, author: self.userA, timestamp: 1000 + chatMessageBubblelessRunInterval - 1, media: [makeRoundVideoFile()])
        XCTAssertEqual(self.merge(tooLate, first), .none)
        XCTAssertEqual(self.merge(justInTime, first), .semanticallyMerged)
    }

    func testPaidStarsAndServiceBreakARun() {
        let first = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, media: [makeRoundVideoFile()])
        let paid = makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1010, attributes: [PaidStarsMessageAttribute(stars: StarsAmount(value: 5, nanos: 0), postponeSending: false)], media: [makeRoundVideoFile()])
        let service = makeMessage(stableId: 3, peer: self.group, author: self.userA, timestamp: 1020, media: [TelegramMediaAction(action: .groupCreated(title: "G"))])
        XCTAssertEqual(self.merge(paid, first), .none)
        XCTAssertEqual(self.merge(service, first), .none)
    }

    func testAnotherAuthorOrSourceAuthorBreaksARun() {
        let first = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, media: [makeRoundVideoFile()])
        let other = makeMessage(stableId: 2, peer: self.group, author: self.userB, timestamp: 1010, media: [makeRoundVideoFile()])
        XCTAssertEqual(self.merge(other, first), .none)
    }

    func testConsecutiveServiceMessagesMerge() {
        let first = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, media: [TelegramMediaAction(action: .groupCreated(title: "G"))])
        let second = makeMessage(stableId: 2, peer: self.group, author: self.userB, timestamp: 5000, media: [TelegramMediaAction(action: .groupCreated(title: "H"))])
        XCTAssertEqual(self.merge(second, first), .semanticallyMerged)
    }

    func testOutgoingMergesAsWithBubbles() {
        let pairs: [(Message, Message)] = [
            (makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, isOutgoing: true), makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1010, isOutgoing: true)),
            (makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000, isOutgoing: true, media: [makeRoundVideoFile()]), makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1010, isOutgoing: true))
        ]
        for (lower, upper) in pairs {
            XCTAssertEqual(self.merge(upper, lower), chatMessageMerge(upper: self.fingerprint(upper), lower: self.fingerprint(lower)))
        }
    }

    func testFingerprintCarriesNoBubblelessFactsByDefault() {
        let service = makeMessage(peer: self.group, author: self.userA, media: [TelegramMediaAction(action: .groupCreated(title: "G"))])
        let withBubbles = ChatMessageMergeFingerprint(message: service, accountPeerId: accountPeerIdForTests)
        XCTAssertNil(withBubbles.bubblelessMediaKind)
        XCTAssertEqual(self.fingerprint(service).bubblelessMediaKind, .service)
        XCTAssertFalse(self.fingerprint(service).keepsBubbleWithoutBubbleMode)
        let outgoing = makeMessage(peer: self.group, author: self.userA, isOutgoing: true)
        XCTAssertTrue(self.fingerprint(outgoing).keepsBubbleWithoutBubbleMode)
    }

    // AlkuGram: a message with its reply's line above it heads a run of its own; the next one may continue that run.
    func testAReplyLineStartsARun() {
        let first = makeMessage(stableId: 1, peer: self.group, author: self.userA, timestamp: 1000)
        let reply = makeMessage(stableId: 2, peer: self.group, author: self.userA, timestamp: 1010)
        let next = makeMessage(stableId: 3, peer: self.group, author: self.userA, timestamp: 1020)
        let replyFingerprint = ChatMessageMergeFingerprint(message: reply, accountPeerId: accountPeerIdForTests, bubbleless: true, hasReplyLine: true)
        XCTAssertEqual(chatMessageBubblelessMerge(upper: self.fingerprint(first), lower: replyFingerprint), .none)
        XCTAssertNotEqual(chatMessageBubblelessMerge(upper: replyFingerprint, lower: self.fingerprint(next)), .none)
        XCTAssertNotEqual(chatMessageBubblelessMerge(upper: self.fingerprint(first), lower: self.fingerprint(reply)), .none)
    }
}

// AlkuGram: which messages show what they answer in a line above their author.
final class ChatMessageBubblelessReplyLineTests: XCTestCase {
    private let group = makeGroupChannel(id: 100)
    private let userA = makeUser(id: 2)
    private let userB = makeUser(id: 3)

    private func reply(quote: EngineMessageReplyQuote? = nil, media: [Media] = [], isLoaded: Bool = true) -> Message {
        let target = makeMessage(stableId: 1, peer: self.group, author: self.userB)
        return makeMessage(stableId: 2, peer: self.group, author: self.userA, attributes: [ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: quote, isQuote: quote != nil, innerSubject: nil)], media: media, associatedMessages: isLoaded ? [target] : [])
    }

    private func hasLine(_ message: Message, style: ChatMessageBubbleStyle = .bubbleless, threadRootId: MessageId? = nil, isLargeEmoji: Bool = false) -> Bool {
        return chatMessageBubblelessHasReplyLine(style: style, message: message, threadRootId: threadRootId, isLargeEmoji: isLargeEmoji)
    }

    func testAPlainReplyHasALineOnlyWithoutABubble() {
        XCTAssertTrue(self.hasLine(self.reply()))
        XCTAssertFalse(self.hasLine(self.reply(), style: .bubble))
        XCTAssertFalse(self.hasLine(self.reply(), style: .bubblelessCard))
        XCTAssertFalse(self.hasLine(makeMessage(peer: self.group, author: self.userA)))
    }

    func testOtherRepliesKeepTheirBlock() {
        XCTAssertFalse(self.hasLine(self.reply(quote: EngineMessageReplyQuote(text: "a", offset: nil, entities: [], media: nil))))
        XCTAssertFalse(self.hasLine(self.reply(media: [makeRoundVideoFile()])))
        XCTAssertFalse(self.hasLine(self.reply(), isLargeEmoji: true))
        XCTAssertFalse(self.hasLine(self.reply(isLoaded: false)))
    }

    func testAnAnswerToThePostOfAThreadHasNoLine() {
        let message = self.reply()
        XCTAssertFalse(self.hasLine(message, threadRootId: MessageId(peerId: message.id.peerId, namespace: message.id.namespace, id: 1)))
        XCTAssertTrue(self.hasLine(message, threadRootId: MessageId(peerId: message.id.peerId, namespace: message.id.namespace, id: 7)))
    }

    // The connector stands over the middle of the avatar, turns with a round corner and ends before the line.
    func testTheConnectorLeadsFromTheAvatarToTheLine() {
        for lineHeight in [18.0, 37.0] as [CGFloat] {
            let bounds = chatMessageBubblelessReplyConnectorPath(lineHeight: lineHeight, firstLineCenterY: 9.0).cgPath.boundingBoxOfPath
            XCTAssertEqual(bounds.minX, -(chatMessageBubblelessAvatarGap + chatMessageBubblelessAvatarSize * 0.5), accuracy: 0.01)
            XCTAssertEqual(bounds.minY, 9.0, accuracy: 0.01)
            XCTAssertLessThan(bounds.maxX, 0.0)
            XCTAssertLessThan(bounds.maxY, lineHeight + chatMessageBubblelessReplyLineAvatarSpacing)
        }
    }
}
