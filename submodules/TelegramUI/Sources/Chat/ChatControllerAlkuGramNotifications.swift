import Foundation
import UIKit
import UserNotifications
import TelegramCore
import AccountContext

extension ChatControllerImpl {
    /// AlkuGram: removes this chat's delivered notifications when the chat is opened.
    ///
    /// Telegram clears them only when the chat is marked as read: the server then pushes READ_HISTORY and the
    /// notification service extension removes them. With spy mode or the per-chat "don't mark as read" rule
    /// opening a chat sends no read receipt, so nothing ever cleared them and they piled up on the lock screen.
    /// This clears them on the device only; the read state on the server is untouched.
    ///
    /// Matches the userInfo the extension writes: "peerId" (`PeerId.toInt64()`), "accountPeerId" (the recipient's
    /// user id; "accountId", the account record id, on notifications from older builds) and, for forum topics,
    /// "threadId".
    func alkuGramClearDeliveredNotifications() {
        guard let peerId = self.chatLocation.peerId else {
            return
        }
        let peerIdString = "\(peerId.toInt64())"
        let accountIdString = "\(self.context.account.id.int64)"
        let accountPeerIdString = "\(self.context.account.peerId.toInt64())"
        let threadId = self.chatLocation.threadId
        UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
            var removeIdentifiers: [String] = []
            for notification in notifications {
                let userInfo = notification.request.content.userInfo
                // The extension writes strings; AlkuGram's own background notifications (sideloaded builds without
                // pushes, AlkuGramLiveActivity) write numbers.
                let notificationPeerId = (userInfo["peerId"] as? String) ?? (userInfo["peerId"] as? NSNumber).map { "\($0.int64Value)" }
                guard notificationPeerId == peerIdString else {
                    continue
                }
                // The recipient's Telegram user id when the extension recorded it: a copy shown for an earlier login
                // session of the same account carries another account record id. Older notifications only have
                // the record id.
                if let notificationAccountPeerId = userInfo["accountPeerId"] as? String {
                    if notificationAccountPeerId != accountPeerIdString {
                        continue
                    }
                } else if let notificationAccountId = (userInfo["accountId"] as? String) ?? (userInfo["accountId"] as? NSNumber).map({ "\($0.int64Value)" }), notificationAccountId != accountIdString {
                    continue
                }
                if let threadId {
                    let notificationThreadId = (userInfo["threadId"] as? NSNumber)?.int64Value
                    if notificationThreadId != threadId {
                        continue
                    }
                }
                removeIdentifiers.append(notification.request.identifier)
            }
            if !removeIdentifiers.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: removeIdentifiers)
            }
        })
    }

    /// Notifications that arrive while the app is in the background with this chat open are cleared when the user
    /// comes back (tapping one of them returns to this same chat, and `viewDidAppear` doesn't run again).
    func alkuGramObserveDidBecomeActive() {
        if self.alkuGramDidBecomeActiveObserver != nil {
            return
        }
        self.alkuGramDidBecomeActiveObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self, self.isNodeLoaded, self.view.window != nil, self.navigationController?.topViewController === self else {
                return
            }
            self.alkuGramClearDeliveredNotifications()
        })
    }
}
