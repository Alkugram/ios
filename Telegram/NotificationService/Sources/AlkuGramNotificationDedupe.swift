import Foundation
import UserNotifications

/// AlkuGram: drops a second notification for a message that was already shown.
///
/// Telegram can push the same message to this device twice, e.g. when an earlier login session of the same
/// account (from a reinstall) is still registered with this device's push token. Each push runs the extension
/// separately, possibly at the same time, so the shown messages are kept in a small file in the app group and
/// claimed under an exclusive `flock`. The key is recipient account + chat + message id: message ids are per
/// account in private chats and basic groups, so the recipient is part of it.
enum AlkuGramNotificationDedupe {
    private static let maxEntries = 300
    /// Marks a reaction's notification, which carries the id of the message reacted to.
    static let reactionKey = "alkugram_reaction"

    /// Returns true when the message in `userInfo` was already shown; otherwise records it and returns false.
    static func isDuplicate(_ userInfo: [AnyHashable: Any]) -> Bool {
        if userInfo[self.reactionKey] != nil {
            return false
        }
        guard let accountPeerId = userInfo["accountPeerId"] as? String, let peerId = userInfo["peerId"] as? String, let messageId = userInfo["msg_id"] as? String else {
            return false
        }
        guard let path = self.storePath() else {
            return false
        }
        let key = "\(accountPeerId):\(peerId):\(messageId)"

        let fd = open(path, O_RDWR | O_CREAT, 0o600)
        if fd < 0 {
            return false
        }
        defer {
            close(fd)
        }
        if flock(fd, LOCK_EX) != 0 {
            return false
        }
        defer {
            flock(fd, LOCK_UN)
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        lseek(fd, 0, SEEK_SET)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 {
                break
            }
            data.append(contentsOf: buffer[0 ..< count])
        }
        var keys = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        if keys.contains(key) {
            return true
        }
        keys.append(key)
        if keys.count > self.maxEntries {
            keys.removeFirst(keys.count - self.maxEntries)
        }
        let updated = Array((keys.joined(separator: "\n") + "\n").utf8)
        ftruncate(fd, 0)
        lseek(fd, 0, SEEK_SET)
        _ = updated.withUnsafeBytes { bytes in
            write(fd, bytes.baseAddress, bytes.count)
        }
        return false
    }

    private static func storePath() -> String? {
        guard let bundleId = Bundle.main.bundleIdentifier, let range = bundleId.range(of: ".", options: .backwards) else {
            return nil
        }
        let baseBundleId = String(bundleId[..<range.lowerBound])
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(baseBundleId)") else {
            return nil
        }
        return url.appendingPathComponent("alkugram-shown-notifications").path
    }
}

/// AlkuGram: keeps the notifications that have nothing to show out of the way.
///
/// Telegram pushes this device for things that must not be displayed: a chat read on another device
/// (READ_HISTORY), deleted messages, read reactions, and a duplicate dropped by `AlkuGramNotificationDedupe`.
/// The extension answers those with empty content, which the official app's
/// `com.apple.developer.usernotifications.filtering` entitlement turns into "show nothing". AlkuGram's bundle
/// does not have that entitlement, so the system displays the empty content as a blank notification with a
/// sound, one per read on another device. Without the entitlement it cannot be suppressed, so it is made
/// passive (no sound, no banner, screen stays off) and removed from Notification Center as soon as possible.
enum AlkuGramBlankNotification {
    private static let threadIdentifier = "alkugram-blank"

    /// Telegram's service pushes (reads, deletions, mute updates, logout): they never show a message, so the
    /// extension hands them over blank from the start. Otherwise a slow account open or a timeout delivers the
    /// push's original alert, which for a relayed Web Push is the relay's "Новое сообщение" placeholder.
    static func isServicePush(_ payload: [String: Any]) -> Bool {
        guard let locKey = payload["loc-key"] as? String else {
            return false
        }
        return ["SESSION_REVOKE", "MESSAGE_MUTED", "MESSAGE_DELETED", "READ_REACTION", "READ_HISTORY", "READ_STORIES"].contains(locKey)
    }

    static func isBlank(_ content: UNNotificationContent) -> Bool {
        return content.title.isEmpty && content.subtitle.isEmpty && content.body.isEmpty
    }

    /// `content` unchanged when it shows something; otherwise a silent passive copy carrying the same badge.
    static func quieted(_ content: UNNotificationContent) -> UNNotificationContent {
        if !self.isBlank(content) {
            return content
        }
        let result = UNMutableNotificationContent()
        result.badge = content.badge
        result.threadIdentifier = self.threadIdentifier
        if #available(iOS 15.0, *) {
            result.interruptionLevel = .passive
            result.relevanceScore = 0.0
        }
        return result
    }

    /// Removes every blank notification already delivered by earlier pushes.
    static func removeDelivered() {
        UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
            let identifiers = notifications.filter { self.isBlank($0.request.content) }.map(\.request.identifier)
            if !identifiers.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
            }
        })
    }

    /// Best effort: the system may suspend the extension before this runs, in which case the next push or
    /// the app coming to the foreground clears it.
    static func removeAfterDelivery(requestIdentifier: String) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0, execute: {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestIdentifier])
        })
    }
}
