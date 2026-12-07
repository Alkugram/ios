import Foundation
import CommonCrypto
import AlkuGramArgon2
import SwiftSignalKit

/// AlkuGram: which Telegram users use AlkuGram, from AlkuGram's registry on the push relay's server.
///
/// An account that allows it registers an Argon2id hash of its user id (password
/// "alkugram-presence-v2:<id>", salt "alkugram-presence-v2", 19 MiB, 2 iterations, 32 bytes as 64 hex
/// characters — the same parameters as the Android client). Clients download the whole list of hashes,
/// refreshed at most every few hours and answered with 304 when unchanged, and check people on the device,
/// so showing a badge never costs a request and the server never learns whose profile is open.
/// `hash(userId:)` is the older SHA-256 key and is only still used for card appearance.
public final class AlkuGramPresence {
    public static let shared = AlkuGramPresence()
    public static let didChangeNotification = Notification.Name("AlkuGramPresenceDidChange")

    private static let registryUrl = AlkuGramWebPush.defaultRelayUrl + "/presence"
    private static let refreshInterval: TimeInterval = 3.0 * 60.0 * 60.0
    private static let registrationInterval: TimeInterval = 24.0 * 60.0 * 60.0

    private let defaults = UserDefaults.standard
    private let hashes = Atomic<Set<String>>(value: Set())
    private let queue = DispatchQueue(label: "alkugram.presence")
    private var isRefreshing = false
    private static let hashLock = NSLock()
    private static var hashCache: [Int64: String] = [:]

    private enum Key {
        static let list = "alkugram.presence.list"
        static let etag = "alkugram.presence.etag"
        static let fetchedAt = "alkugram.presence.fetchedAt"
        static let registered = "alkugram.presence.registered"
    }

    private init() {
        if let list = self.defaults.array(forKey: Key.list) as? [String] {
            let _ = self.hashes.swap(Set(list.filter(AlkuGramPresence.isPresenceHash)))
        }
    }

    /// 64 lowercase hex characters, Argon2id. Nil if the hash itself fails. The first call for an id takes
    /// the memory-hard hash; later calls are a lookup. Cached so a profile layout does not hash twice.
    public static func presenceHash(userId: Int64) -> String? {
        self.hashLock.lock()
        if let cached = self.hashCache[userId] {
            self.hashLock.unlock()
            return cached
        }
        self.hashLock.unlock()
        var output = [UInt8](repeating: 0, count: 32)
        let status = output.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let pointer = buffer.baseAddress else {
                return -1
            }
            return AlkuGramPresenceHash(userId, pointer)
        }
        guard status == 0 else {
            return nil
        }
        let hex = self.hexBytes(output)
        self.hashLock.lock()
        if self.hashCache[userId] == nil {
            self.hashCache[userId] = hex
        }
        self.hashLock.unlock()
        return hex
    }

    private static func hexBytes(_ bytes: [UInt8]) -> String {
        var string = ""
        string.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            string.append(String(format: "%02x", byte))
        }
        return string
    }

    private static func isPresenceHash(_ value: String) -> Bool {
        guard value.count == 64 else {
            return false
        }
        for byte in value.utf8 {
            let digit = byte >= 48 && byte <= 57
            let hex = byte >= 97 && byte <= 102
            if !digit && !hex {
                return false
            }
        }
        return true
    }

    /// Legacy appearance key: first 8 bytes of SHA-256 of "alkugram-presence-v1:<id>", as an integer.
    /// The badge and the registry use `presenceHash` instead.
    public static func hash(userId: Int64) -> UInt64 {
        let data = Array("alkugram-presence-v1:\(userId)".utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(data, CC_LONG(data.count), &digest)
        var value: UInt64 = 0
        for byte in digest.prefix(8) {
            value = (value << 8) | UInt64(byte)
        }
        return value
    }

    /// Whether the user with this Telegram user id uses AlkuGram. Hashes that one id (cached) and looks it up. Safe from any thread.
    public func isAlkuGramUser(userId: Int64) -> Bool {
        guard let hash = AlkuGramPresence.presenceHash(userId: userId) else {
            return false
        }
        return self.hashes.with { $0.contains(hash) }
    }

    /// Downloads the registry when the cached copy is older than a few hours (or always, with `force`).
    public func refreshIfNeeded(force: Bool = false) {
        self.queue.async {
            let fetchedAt = self.defaults.double(forKey: Key.fetchedAt)
            guard !self.isRefreshing, force || Date().timeIntervalSince1970 - fetchedAt > AlkuGramPresence.refreshInterval, let url = URL(string: AlkuGramPresence.registryUrl) else {
                return
            }
            self.isRefreshing = true
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
            if let etag = self.defaults.string(forKey: Key.etag), self.hashes.with({ !$0.isEmpty }) {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                self.queue.async {
                    self.isRefreshing = false
                    guard let response = response as? HTTPURLResponse else {
                        return
                    }
                    if response.statusCode == 304 {
                        self.defaults.set(Date().timeIntervalSince1970, forKey: Key.fetchedAt)
                        return
                    }
                    guard response.statusCode == 200, let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = object["h"] as? [String] else {
                        return
                    }
                    let accepted = list.filter(AlkuGramPresence.isPresenceHash)
                    let updated = Set(accepted)
                    self.defaults.set(accepted, forKey: Key.list)
                    self.defaults.set(response.value(forHTTPHeaderField: "Etag"), forKey: Key.etag)
                    self.defaults.set(Date().timeIntervalSince1970, forKey: Key.fetchedAt)
                    let previous = self.hashes.swap(updated)
                    if previous != updated {
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: AlkuGramPresence.didChangeNotification, object: nil)
                        }
                    }
                }
            }).resume()
        }
    }

    /// Registers the signed-in accounts (when `enabled`) or removes them. A registration is repeated at most
    /// once a day; an account that is signed out or turned off is removed once.
    public func updateRegistration(userIds: [Int64], enabled: Bool) {
        self.queue.async {
            var registered = (self.defaults.dictionary(forKey: Key.registered) as? [String: Double]) ?? [:]
            let now = Date().timeIntervalSince1970
            let wanted = enabled ? Set(userIds.compactMap { AlkuGramPresence.presenceHash(userId: $0) }) : Set()
            var requests: [(String, String)] = []
            for hash in wanted where now - (registered[hash] ?? 0.0) > AlkuGramPresence.registrationInterval {
                requests.append(("PUT", hash))
                registered[hash] = now
            }
            for hash in registered.keys where !wanted.contains(hash) {
                requests.append(("DELETE", hash))
                registered[hash] = nil
            }
            guard !requests.isEmpty else {
                return
            }
            self.defaults.set(registered, forKey: Key.registered)
            for (method, hash) in requests {
                guard let url = URL(string: AlkuGramPresence.registryUrl + "/" + hash) else {
                    continue
                }
                var request = URLRequest(url: url, timeoutInterval: 20.0)
                request.httpMethod = method
                URLSession.shared.dataTask(with: request, completionHandler: { _, response, _ in
                    // A failed call is retried on the next launch.
                    if (response as? HTTPURLResponse)?.statusCode != 204 {
                        self.queue.async {
                            var registered = (self.defaults.dictionary(forKey: Key.registered) as? [String: Double]) ?? [:]
                            if method == "PUT" {
                                registered[hash] = nil
                            } else {
                                registered[hash] = 0.0
                            }
                            self.defaults.set(registered, forKey: Key.registered)
                        }
                    } else if method == "PUT" {
                        self.refreshIfNeeded(force: true)
                    }
                }).resume()
            }
        }
    }
}
