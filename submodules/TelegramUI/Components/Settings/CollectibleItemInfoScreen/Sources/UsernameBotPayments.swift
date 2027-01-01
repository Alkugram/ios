import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

/// A collectible username can be linked to bots after one payment, which lets it be linked to any bot of the account.
/// Between the payment and the server seeing it the username waits here: the server is asked every few seconds, and once
/// it allows bots the username is linked to the one that was picked. Kept across launches, so that a paid link is not
/// lost with the app.
final class UsernameBotPayments {
    struct Pending: Codable, Equatable {
        var date: Int32
        /// 0 when the username was linked elsewhere meanwhile: the payment is remembered, the username stays there.
        var botId: Int64
        /// The wallet has sent the payment; before that it may have failed on the way.
        var isAccepted: Bool
    }
    
    enum Event {
        case linked(username: String, botId: EnginePeer.Id)
        case failed(username: String, error: CollectibleUsernameAssignmentError)
        case updated(username: String)
    }
    
    static let shared = UsernameBotPayments()
    
    private static let storageKey = "alkugram.usernameBotPayments"
    private static let maximumPollCount = 48
    
    private var items: [String: Pending]
    private var polls: [String: Disposable] = [:]
    private let eventPipe = ValuePipe<Event>()
    
    var events: Signal<Event, NoError> {
        return self.eventPipe.signal()
    }
    
    private init() {
        self.items = UserDefaults.standard.data(forKey: UsernameBotPayments.storageKey).flatMap { try? JSONDecoder().decode([String: Pending].self, from: $0) } ?? [:]
    }
    
    private static func key(context: AccountContext, username: String) -> String {
        return "\(context.account.peerId.toInt64())_\(username.lowercased())"
    }
    
    private static func currentTime() -> Int32 {
        return Int32(Date().timeIntervalSince1970)
    }
    
    private func save() {
        if let data = try? JSONEncoder().encode(self.items) {
            UserDefaults.standard.set(data, forKey: UsernameBotPayments.storageKey)
        }
    }
    
    func pending(context: AccountContext, username: String) -> Pending? {
        let key = UsernameBotPayments.key(context: context, username: username)
        guard let item = self.items[key] else {
            return nil
        }
        // One the wallet never confirmed sending is given up sooner.
        guard UsernameBotPayments.currentTime() - item.date < (item.isAccepted ? 24 * 60 * 60 : 15 * 60) else {
            self.items[key] = nil
            self.save()
            return nil
        }
        return item
    }
    
    func pendingBotId(context: AccountContext, username: String) -> EnginePeer.Id? {
        guard let item = self.pending(context: context, username: username), item.botId != 0 else {
            return nil
        }
        return EnginePeer.Id(item.botId)
    }
    
    /// Written before the wallet signs: a payment that left the phone must not be forgotten if the app is closed.
    func begin(context: AccountContext, username: String, botId: EnginePeer.Id) {
        self.items[UsernameBotPayments.key(context: context, username: username)] = Pending(date: UsernameBotPayments.currentTime(), botId: botId.toInt64(), isAccepted: false)
        self.save()
        self.eventPipe.putNext(.updated(username: username))
    }
    
    func accept(context: AccountContext, username: String) {
        let key = UsernameBotPayments.key(context: context, username: username)
        self.items[key]?.isAccepted = true
        self.save()
        self.resume(context: context, username: username)
    }
    
    func changeBot(context: AccountContext, username: String, botId: EnginePeer.Id) {
        let key = UsernameBotPayments.key(context: context, username: username)
        self.items[key]?.botId = botId.toInt64()
        self.save()
        self.resume(context: context, username: username)
        self.eventPipe.putNext(.updated(username: username))
    }
    
    func cancel(context: AccountContext, username: String) {
        let key = UsernameBotPayments.key(context: context, username: username)
        self.polls.removeValue(forKey: key)?.dispose()
        if self.items.removeValue(forKey: key) != nil {
            self.save()
            self.eventPipe.putNext(.updated(username: username))
        }
    }
    
    /// Linked to something that is not a bot: the payment stays paid, but must not move the username later.
    func linkedElsewhere(context: AccountContext, username: String) {
        let key = UsernameBotPayments.key(context: context, username: username)
        guard self.items[key] != nil else {
            return
        }
        self.polls.removeValue(forKey: key)?.dispose()
        self.items[key]?.botId = 0
        self.save()
    }
    
    /// Asks the server until it allows bots: every 5 seconds for the first minute, then every 15, about 10 minutes in all.
    func resume(context: AccountContext, username: String) {
        let key = UsernameBotPayments.key(context: context, username: username)
        guard self.polls[key] == nil, self.pendingBotId(context: context, username: username) != nil else {
            return
        }
        self.poll(context: context, username: username, key: key, attempt: 0, delayBy: 0.0)
    }
    
    private func poll(context: AccountContext, username: String, key: String, attempt: Int, delayBy delayValue: Double) {
        guard attempt < UsernameBotPayments.maximumPollCount else {
            self.polls.removeValue(forKey: key)?.dispose()
            return
        }
        let request = context.engine.peers.getCollectibleUsernameInfo(username: username)
        let delayed: Signal<TelegramCollectibleItemInfo?, NoError> = delayValue > 0.0 ? (request |> delay(delayValue, queue: .mainQueue())) : request
        self.polls[key] = (delayed
        |> deliverOnMainQueue).start(next: { [weak self] info in
            guard let self else {
                return
            }
            guard let botId = self.pendingBotId(context: context, username: username) else {
                self.polls.removeValue(forKey: key)?.dispose()
                return
            }
            guard let info, info.isAllowedForBots else {
                self.poll(context: context, username: username, key: key, attempt: attempt + 1, delayBy: attempt < 12 ? 5.0 : 15.0)
                return
            }
            self.polls[key] = (context.engine.peers.assignCollectibleUsername(username: username, peerId: botId)
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self else {
                    return
                }
                switch result {
                case .assigned:
                    self.cancel(context: context, username: username)
                    self.eventPipe.putNext(.linked(username: username, botId: botId))
                case .transaction:
                    // It is asking for the payment again, so it has not taken in the one that was made.
                    self.poll(context: context, username: username, key: key, attempt: attempt + 1, delayBy: 15.0)
                }
            }, error: { [weak self] error in
                guard let self else {
                    return
                }
                if case let .floodWait(seconds) = error {
                    self.poll(context: context, username: username, key: key, attempt: attempt + 1, delayBy: Double(seconds))
                } else {
                    self.cancel(context: context, username: username)
                    self.eventPipe.putNext(.failed(username: username, error: error))
                }
            })
        })
    }
}
