import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// `updateDeleteMessagesUpTo` (layer 238): a cleared history named by its newest id instead of a list of ids. A private
/// chat's is in the account's pts sequence, a channel's in the channel's.
final class DeleteMessagesUpToTests: StateSyncTestCase {
    private func deleteUpTo(_ peer: Api.Peer, _ maxId: Int32, pts: Int32, ptsCount: Int32, topMsgId: Int32? = nil) -> Api.Update {
        return .updateDeleteMessagesUpTo(.init(flags: topMsgId == nil ? 0 : (1 << 0), peer: peer, topMsgId: topMsgId, maxId: maxId, pts: pts, ptsCount: ptsCount))
    }

    /// What a deletion leaves of `id`: nothing, or the copy AlkuGram keeps marked as deleted.
    private func isDeleted(_ peerId: PeerId, _ id: Int32) -> Bool {
        guard let message = self.fixture.message(self.messageId(peerId, id)) else {
            return true
        }
        return message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute })
    }

    func testPrivateChatDeletionMovesTheAccountPtsAndKeepsLaterMessages() {
        let user = self.seedUserChat(200)
        let other = self.seedUserChat(201)
        for id in [9, 10, 12] as [Int32] {
            self.fixture.storeMessage(peerId: user, id: id, timestamp: self.baseDate + id, authorId: user, text: "\(id)")
        }
        self.fixture.storeMessage(peerId: other, id: 8, timestamp: self.baseDate + 8, authorId: other, text: "8")
        self.launchIdle()

        self.server.push(StateSyncApi.updates([self.deleteUpTo(StateSyncApi.peerUser(200), 10, pts: 102, ptsCount: 2)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 102)
        XCTAssertTrue(self.isDeleted(user, 9))
        XCTAssertTrue(self.isDeleted(user, 10))
        XCTAssertFalse(self.isDeleted(user, 12), "a message above the range was deleted")
        XCTAssertFalse(self.isDeleted(other, 8), "a message of another chat was deleted")
        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "a contiguous deletion asked for a difference")
    }

    func testChannelDeletionMovesTheChannelPtsOnly() {
        let channel = self.seedChannel(320, pts: 50, storedMessageId: 10)
        self.fixture.storeMessage(peerId: channel, id: 11, timestamp: self.baseDate + 1, authorId: nil, text: "kept")
        self.launchIdle()

        self.server.push(StateSyncApi.updates([self.deleteUpTo(StateSyncApi.peerChannel(320), 10, pts: 51, ptsCount: 1)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 100, "a channel's deletion moved the account's pts")
        XCTAssertTrue(self.isDeleted(channel, 10))
        XCTAssertFalse(self.isDeleted(channel, 11))
    }

    /// A deletion past a hole in the channel's sequence is not applied by itself: the channel is polled.
    func testChannelDeletionPastAHolePollsTheChannel() {
        let channel = self.seedChannel(321, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 55, otherUpdates: [
            self.deleteUpTo(StateSyncApi.peerChannel(321), 10, pts: 55, ptsCount: 1)
        ])))

        self.server.push(StateSyncApi.updates([self.deleteUpTo(StateSyncApi.peerChannel(321), 10, pts: 55, ptsCount: 1)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 55)
        XCTAssertTrue(self.isDeleted(channel, 10))
    }

    /// The range covers messages never stored here too: a fetch asked before the deletion must not bring one back.
    func testDeletionIsRememberedForMessagesNotStored() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "10")
        self.launchIdle()

        self.server.push(StateSyncApi.updates([self.deleteUpTo(StateSyncApi.peerUser(200), 10, pts: 101, ptsCount: 1)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        let remembered = self.fixture.transaction { transaction -> [Bool] in
            return [5, 10, 11].map { transaction.wasMessageDeletedRecently(self.messageId(user, $0)) }
        }
        XCTAssertEqual(remembered, [true, true, false])
    }
}
