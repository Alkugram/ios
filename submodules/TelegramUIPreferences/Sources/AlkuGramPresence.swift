import Foundation
import CommonCrypto
import AlkuGramArgon2
import SwiftSignalKit
import TelegramCore

/// AlkuGram: which Telegram users use AlkuGram, from AlkuGram's registry on the push relay's server.
///
/// The list holds an Argon2id hash of each registered user id (password "alkugram-presence-v2:<id>", salt
/// "alkugram-presence-v2", 19 MiB, 2 iterations, 32 bytes as 64 hex characters — the same parameters as the Android
/// client). Clients download the whole list, refreshed at most every few hours and answered with 304 when unchanged,
/// and check people on the device, so showing a badge never costs a request and the server never learns whose profile
/// is open.
///
/// Registry v3 (the relay's presence.mjs): every request is signed with AlkuGram's client key (`X-Alk-Sig`), and an
/// account proves who it is with signed @AlkuHelperbot web view data (the hidden messages' proof), traded for a token
/// at POST /presence/session. The server derives the hash from that proven id, so an account can only add or remove
/// itself; reading the list needs the token.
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
        static let registeredV3 = "alkugram.presence.registeredV3"
        static let token = "alkugram.presence.token"
        static let tokenExpires = "alkugram.presence.tokenExpires"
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
            guard !self.isRefreshing, force || Date().timeIntervalSince1970 - fetchedAt > AlkuGramPresence.refreshInterval, let url = URL(string: AlkuGramPresence.registryUrl), let token = self.validToken() else {
                return
            }
            self.isRefreshing = true
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
            AlkuGramPresence.sign(&request, method: "GET", path: "/presence")
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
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
                    if response.statusCode == 401 {
                        // The token expired or the server's secret changed: the next registration pass gets a new one.
                        self.defaults.removeObject(forKey: Key.token)
                        self.defaults.removeObject(forKey: Key.tokenExpires)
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

    /// The token from the last session, unless it expires within a day.
    private func validToken() -> String? {
        guard let token = self.defaults.string(forKey: Key.token), self.defaults.double(forKey: Key.tokenExpires) - Date().timeIntervalSince1970 > 24.0 * 60.0 * 60.0 else {
            return nil
        }
        return token
    }

    /// `X-Alk-Sig: <unix time>.<hex HMAC-SHA256(client key, "<METHOD>\n<path>\n<unix time>")>`.
    private static func sign(_ request: inout URLRequest, method: String, path: String) {
        let time = String(Int(Date().timeIntervalSince1970))
        let message = Array("\(method)\n\(path)\n\(time)".utf8)
        let key = AlkuGramClientKey.bytes
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), key, key.count, message, message.count, &mac)
        request.setValue(time + "." + self.hexBytes(mac), forHTTPHeaderField: "X-Alk-Sig")
    }

    private enum SessionAction {
        case register
        case unregister
        case tokenOnly

        var body: [String: Any] {
            switch self {
            case .register:
                return ["register": true]
            case .unregister:
                return ["unregister": true]
            case .tokenOnly:
                return [:]
            }
        }
    }

    /// Trades the account's signed web view data for a token, registering or removing the account on the way.
    /// Completes with whether the server took it.
    private func session(engine: TelegramEngine, action: SessionAction, completion: @escaping (Bool) -> Void) -> Disposable {
        return (AlkuGramHidden.shared.signedInitData(engine: engine, startParam: nil)
        |> take(1)).start(next: { initData in
            guard let initData, let url = URL(string: AlkuGramPresence.registryUrl + "/session") else {
                completion(false)
                return
            }
            var body = action.body
            body["initData"] = initData
            var request = URLRequest(url: url, timeoutInterval: 30.0)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            AlkuGramPresence.sign(&request, method: "POST", path: "/presence/session")
            URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                self.queue.async {
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let token = object["token"] as? String else {
                        completion(false)
                        return
                    }
                    let lifetime = (object["expires"] as? Double) ?? 0.0
                    self.defaults.set(token, forKey: Key.token)
                    self.defaults.set(Date().timeIntervalSince1970 + lifetime, forKey: Key.tokenExpires)
                    completion(true)
                }
            }).resume()
        })
    }

    private let sessionDisposables = DisposableSet()

    /// Registers the signed-in accounts (when `enabled`) or removes them, proving each account with Telegram's
    /// signature. A registration is renewed at most once a day; an account that is signed out or turned off is
    /// removed once while it is still signed in (a signed-out account cannot prove itself any more, and its entry
    /// leaves the list after a month without renewal). With nothing to register, one account still fetches a token,
    /// so the list can be read with the badge turned off.
    public func updateRegistration(accounts: [(userId: Int64, engine: TelegramEngine)], enabled: Bool) {
        self.queue.async {
            // Hashes registered by builds before v3 are dropped by the server; forget them.
            self.defaults.removeObject(forKey: Key.registered)
            var registered = (self.defaults.dictionary(forKey: Key.registeredV3) as? [String: Double]) ?? [:]
            let now = Date().timeIntervalSince1970
            var tasks: [(String, TelegramEngine, SessionAction)] = []
            let signedIn = Set(accounts.map { String($0.userId) })
            for (userId, engine) in accounts {
                let key = String(userId)
                if enabled {
                    if now - (registered[key] ?? 0.0) > AlkuGramPresence.registrationInterval {
                        tasks.append((key, engine, .register))
                    }
                } else if registered[key] != nil {
                    tasks.append((key, engine, .unregister))
                }
            }
            for key in registered.keys where !signedIn.contains(key) {
                registered[key] = nil
            }
            self.defaults.set(registered, forKey: Key.registeredV3)
            if tasks.isEmpty, self.validToken() == nil, let first = accounts.first {
                tasks.append((String(first.userId), first.engine, .tokenOnly))
            }
            for (key, engine, action) in tasks {
                self.sessionDisposables.add(self.session(engine: engine, action: action, completion: { success in
                    // On the queue. A failure is retried on the next pass.
                    guard success else {
                        return
                    }
                    var registered = (self.defaults.dictionary(forKey: Key.registeredV3) as? [String: Double]) ?? [:]
                    switch action {
                    case .register:
                        registered[key] = Date().timeIntervalSince1970
                    case .unregister:
                        registered[key] = nil
                    case .tokenOnly:
                        break
                    }
                    self.defaults.set(registered, forKey: Key.registeredV3)
                    self.refreshIfNeeded(force: true)
                }))
            }
        }
    }
}
