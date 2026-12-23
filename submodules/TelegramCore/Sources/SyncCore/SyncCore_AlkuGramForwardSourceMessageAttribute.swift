import Foundation
import Postbox

/// AlkuGram: local-only reference from a message we forwarded to the message it was forwarded from.
/// The server does not report the source of forwards out of private chats and groups, so it is
/// recorded when the forward is enqueued and carried over when the server acknowledges the send.
public class AlkuGramForwardSourceMessageAttribute: MessageAttribute {
    public let messageId: MessageId

    public init(messageId: MessageId) {
        self.messageId = messageId
    }

    required public init(decoder: PostboxDecoder) {
        self.messageId = MessageId(peerId: PeerId(decoder.decodeInt64ForKey("p", orElse: 0)), namespace: decoder.decodeInt32ForKey("n", orElse: 0), id: decoder.decodeInt32ForKey("i", orElse: 0))
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.messageId.peerId.toInt64(), forKey: "p")
        encoder.encodeInt32(self.messageId.namespace, forKey: "n")
        encoder.encodeInt32(self.messageId.id, forKey: "i")
    }
}

/// AlkuGram: persistent "sent message → forward source" map. The attribute above can be lost when the server
/// delivers the same message again through the update stream (Postbox then replaces it with the server's
/// copy), so the link is also kept here, keyed by the final cloud message id.
public final class AlkuGramForwardSourceStore {
    public static let shared = AlkuGramForwardSourceStore()

    private let key = "alkugram.forwardSources"
    private let maxCount = 5000
    private let lock = NSLock()
    private var entries: [String: String]

    private init() {
        self.entries = (UserDefaults.standard.dictionary(forKey: self.key) as? [String: String]) ?? [:]
    }

    private static func key(_ id: MessageId) -> String {
        return "\(id.peerId.toInt64()):\(id.namespace):\(id.id)"
    }

    public func set(source: MessageId, for messageId: MessageId) {
        let now = Int32(Date().timeIntervalSince1970)
        self.lock.lock()
        self.entries[AlkuGramForwardSourceStore.key(messageId)] = "\(source.peerId.toInt64()):\(source.namespace):\(source.id):\(now)"
        if self.entries.count > self.maxCount {
            let sorted = self.entries.sorted { lhs, rhs in
                return (Int32(lhs.value.split(separator: ":").last ?? "") ?? 0) < (Int32(rhs.value.split(separator: ":").last ?? "") ?? 0)
            }
            for (key, _) in sorted.prefix(self.entries.count - self.maxCount) {
                self.entries.removeValue(forKey: key)
            }
        }
        let snapshot = self.entries
        self.lock.unlock()
        UserDefaults.standard.set(snapshot, forKey: self.key)
    }

    public func source(for messageId: MessageId) -> MessageId? {
        self.lock.lock()
        let value = self.entries[AlkuGramForwardSourceStore.key(messageId)]
        self.lock.unlock()
        guard let value else {
            return nil
        }
        let parts = value.split(separator: ":")
        guard parts.count >= 3, let peerId = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else {
            return nil
        }
        return MessageId(peerId: PeerId(peerId), namespace: namespace, id: id)
    }
}

public extension Message {
    /// AlkuGram: where this forward of ours came from, if recorded.
    var alkuGramForwardSourceId: MessageId? {
        if let attribute = self.attributes.first(where: { $0 is AlkuGramForwardSourceMessageAttribute }) as? AlkuGramForwardSourceMessageAttribute {
            return attribute.messageId
        }
        return AlkuGramForwardSourceStore.shared.source(for: self.id)
    }
}

/// AlkuGram: called (on a Postbox queue) when one of our messages is acknowledged by the server, with the
/// account's peer id and the message's final cloud id. Set by the app.
public var alkuGramMessageDelivered: ((PeerId, MessageId) -> Void)?

/// AlkuGram: whether a chat's draft must stay on this device (account, chat), set by the app: a text typed in hidden
/// mode is not uploaded in clear as a cloud draft. Called on Postbox's queue.
public var alkuGramKeepsDraftLocal: ((PeerId, PeerId) -> Bool)?
