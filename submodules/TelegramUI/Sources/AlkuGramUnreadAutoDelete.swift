import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUIPreferences
import AccountContext

/// AlkuGram: deletes your own messages in private chats for everyone if the other person hasn't read them
/// within the time chosen in settings. Telegram has no server-side timer for this, so the app does it itself:
/// it works while AlkuGram is running (also in the background), and overdue messages are handled at launch.
final class AlkuGramUnreadAutoDelete {
    static let shared = AlkuGramUnreadAutoDelete()

    private struct Entry: Codable, Equatable {
        var accountPeerId: Int64
        var peerId: Int64
        var id: Int32
        var deadline: Int32
    }

    private let defaultsKey = "alkugram.unreadAutoDelete.entries"
    private var entries: [Entry] = []
    private var contexts: [AccountContext] = []
    private var contextsDisposable: Disposable?
    private var timer: SwiftSignalKit.Timer?
    /// Due entries waiting for their account to catch up with the server.
    private var checking: [Entry] = []

    private init() {
    }

    func setup(contexts: Signal<[AccountContext], NoError>) {
        if let data = UserDefaults.standard.data(forKey: self.defaultsKey), let entries = try? JSONDecoder().decode([Entry].self, from: data) {
            self.entries = entries
        }
        alkuGramMessageDelivered = { [weak self] accountPeerId, messageId in
            Queue.mainQueue().async {
                self?.delivered(accountPeerId: accountPeerId, messageId: messageId)
            }
        }
        self.contextsDisposable = (contexts |> deliverOnMainQueue).start(next: { [weak self] contexts in
            self?.contexts = contexts
            self?.check()
        })
    }

    private func save() {
        if let data = try? JSONEncoder().encode(self.entries) {
            UserDefaults.standard.set(data, forKey: self.defaultsKey)
        }
    }

    private func delivered(accountPeerId: PeerId, messageId: MessageId) {
        let seconds = AlkuGramSettingsStore.shared.current.deleteUnreadAfter
        // Private chats with people only: there a read receipt means one specific person read it.
        guard seconds > 0, messageId.peerId.namespace == Namespaces.Peer.CloudUser, messageId.peerId != accountPeerId else {
            return
        }
        let deadline = Int32(Date().timeIntervalSince1970) + Int32(clamping: seconds)
        self.entries.append(Entry(accountPeerId: accountPeerId.toInt64(), peerId: messageId.peerId.toInt64(), id: messageId.id, deadline: deadline))
        if self.entries.count > 500 {
            self.entries.removeFirst(self.entries.count - 500)
        }
        self.save()
        self.reschedule()
    }

    /// One timer for the nearest deadline — nothing runs while there is nothing to delete.
    private func reschedule() {
        self.timer?.invalidate()
        self.timer = nil
        // An account that isn't loaded (or was logged out) has nothing to wake up for: `contexts` re-runs the check.
        let loaded = Set(self.contexts.map { $0.account.peerId.toInt64() })
        guard let nearest = self.entries.filter({ loaded.contains($0.accountPeerId) && !self.checking.contains($0) }).map(\.deadline).min() else {
            return
        }
        let delay = max(1.0, Double(nearest) - Date().timeIntervalSince1970 + 0.5)
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            self?.check()
        }, queue: .mainQueue())
        self.timer = timer
        timer.start()
    }

    private func check() {
        let now = Int32(Date().timeIntervalSince1970)
        // Left over from an account that was logged out.
        let countBefore = self.entries.count
        self.entries.removeAll(where: { $0.deadline < now - 30 * 24 * 60 * 60 })
        if self.entries.count != countBefore {
            self.save()
        }
        let due = self.entries.filter { $0.deadline <= now && !self.checking.contains($0) }
        for entry in due {
            guard let context = self.contexts.first(where: { $0.account.peerId.toInt64() == entry.accountPeerId }) else {
                // The account isn't loaded yet: keep the entry for the next check.
                continue
            }
            self.checking.append(entry)
            let peerId = PeerId(entry.peerId)
            let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: entry.id)
            // The message may have been read while the app was closed: decide only once the account has caught up.
            let caughtUp = combineLatest(context.account.networkState, context.account.stateManager.isUpdating)
            |> map { networkState, isUpdating -> Bool in
                if case .online = networkState {
                    return !isUpdating
                }
                return false
            }
            |> distinctUntilChanged
            |> mapToSignal { value -> Signal<Void, NoError> in
                return value ? .single(Void()) |> delay(5.0, queue: .mainQueue()) : .complete()
            }
            |> take(1)
            let _ = (caughtUp
            |> mapToSignal { _ -> Signal<Bool, NoError> in
            return context.account.postbox.transaction { transaction -> Bool in
                guard let message = transaction.getMessage(messageId), !message.flags.contains(.Incoming) else {
                    return false
                }
                if let user = transaction.getPeer(peerId) as? TelegramUser, user.botInfo != nil {
                    return false
                }
                if let readState = transaction.getCombinedPeerReadState(peerId), readState.isOutgoingMessageIndexRead(message.index) {
                    return false
                }
                return true
            }
            }
            |> deliverOnMainQueue).start(next: { [weak self] shouldDelete in
                if let self {
                    self.checking.removeAll(where: { $0 == entry })
                    self.entries.removeAll(where: { $0 == entry })
                    self.save()
                }
                if shouldDelete {
                    let _ = context.engine.messages.deleteMessagesInteractively(messageIds: [messageId], type: .forEveryone).startStandalone()
                }
            })
        }
        self.reschedule()
    }
}
