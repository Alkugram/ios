import Foundation
import CryptoKit
import SwiftSignalKit

/// AlkuGram: Web Push subscription used to receive notifications through AlkuGram's own relay.
/// Telegram only holds APNs keys for its own apps, so it can't push to AlkuGram directly; instead the app
/// registers a Web Push endpoint (token_type 10) on the relay, and the relay forwards the still-encrypted
/// payload to APNs. The payload is encrypted (RFC 8291) to the key pair below, which never leaves the device.
///
/// Endpoint: `<relay>/push/<s|p>/<apnsTokenHex>/<accountRecordId>`, plus `/<bundleId>` for a build re-signed under
/// another bundle id (the relay then pushes with that signer's APNs key, if it has one). The relay is stateless: it forwards the
/// body to the APNs token in the path (sandbox or production) as
/// `{"aps": {..., "mutable-content": 1}, "wp": {"a": <accountRecordId>, "e": <encoding>, "b": <body>, "s": <salt>, "k": <dh>}}`
/// and the Notification Service Extension decrypts it with `decryptedPayload(_:)`.
///
/// Everything is stored in the app group's defaults so the extension can read the keys.
public final class AlkuGramWebPush {
    public static let shared = AlkuGramWebPush()

    /// The relay used when the user hasn't entered another one in settings.
    public static let defaultRelayUrl = "https://push.alkugram.lol"

    /// The bundle id AlkuGram's own builds have; the relay's default APNs key is for it.
    public static let defaultBundleId = "com.alkugram.ios"

    /// The app's bundle id (also when running in an extension), the APNs topic pushes to this build need.
    public static let appBundleId: String = {
        var bundleId = Bundle.main.bundleIdentifier ?? ""
        if Bundle.main.bundlePath.hasSuffix(".appex"), let range = bundleId.range(of: ".", options: .backwards) {
            bundleId = String(bundleId[..<range.lowerBound])
        }
        return bundleId
    }()

    /// True for a build re-signed under someone else's bundle id.
    public static var isResigned: Bool {
        return !appBundleId.isEmpty && appBundleId != defaultBundleId
    }

    private enum Key {
        static let relayUrl = "alkugram.webPush.relayUrl"
        static let deviceId = "alkugram.webPush.deviceId"
        static let privateKey = "alkugram.webPush.privateKey"
        static let authSecret = "alkugram.webPush.authSecret"
        static let status = "alkugram.webPush.status"
        static let migrated = "alkugram.webPush.migratedToGroup"
        static let relayEnabled = "alkugram.webPush.relayEnabled"
        static let lastApsToken = "alkugram.webPush.lastApsToken"
        static let results = "alkugram.webPush.results"
        static let resultsDate = "alkugram.webPush.resultsDate"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    private init() {
        let bundleId = AlkuGramWebPush.appBundleId
        if let groupDefaults = UserDefaults(suiteName: "group.\(bundleId)"), FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)") != nil {
            self.defaults = groupDefaults
            // Builds before the app group kept the subscription in the app's own defaults.
            if !groupDefaults.bool(forKey: Key.migrated) {
                let standard = UserDefaults.standard
                for key in [Key.relayUrl, Key.deviceId, Key.privateKey, Key.authSecret, Key.status] {
                    if groupDefaults.object(forKey: key) == nil, let value = standard.object(forKey: key) {
                        groupDefaults.set(value, forKey: key)
                    }
                }
                groupDefaults.set(true, forKey: Key.migrated)
            }
        } else {
            self.defaults = UserDefaults.standard
        }
    }

    /// Base URL of the relay, e.g. https://alkugram-push.example.workers.dev
    public var relayUrl: String {
        get {
            if let value = self.defaults.string(forKey: Key.relayUrl), !value.isEmpty {
                return value
            }
            return AlkuGramWebPush.defaultRelayUrl
        }
        set {
            self.defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.relayUrl)
        }
    }

    /// Last registration result shown in settings.
    public var status: String {
        get {
            return self.defaults.string(forKey: Key.status) ?? ""
        }
        set {
            self.defaults.set(newValue, forKey: Key.status)
        }
    }

    /// Whether notifications come through the relay. Off by default: with the APNs certificate set on
    /// my.telegram.org Telegram pushes the app directly, in its own format, without the relay's size limit. Both at
    /// once means every message is notified twice, so the relay is an opt-in fallback. (The key replaces the
    /// earlier opt-out "disabled" flag, so installs that had the relay on by default move to direct pushes.)
    public var isEnabled: Bool {
        get {
            return self.defaults.bool(forKey: Key.relayEnabled)
        }
        set {
            self.defaults.set(newValue, forKey: Key.relayEnabled)
        }
    }

    /// The APNs token the endpoints were last built from, kept so settings can unregister them.
    public var lastApsToken: Data? {
        get {
            return self.defaults.data(forKey: Key.lastApsToken)
        }
        set {
            self.defaults.set(newValue, forKey: Key.lastApsToken)
        }
    }

    /// Per-account result of the last automatic registration: nil = accepted, otherwise Telegram's error text.
    public func noteRegistration(accountRecordId: Int64, error: String?) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        var results = self.defaults.dictionary(forKey: Key.results) as? [String: String] ?? [:]
        results["\(accountRecordId)"] = error ?? ""
        self.defaults.set(results, forKey: Key.results)
        self.defaults.set(Date().timeIntervalSince1970, forKey: Key.resultsDate)
    }

    /// Account record id → nil when Telegram accepted the subscription, else its error text; plus when it was set.
    public var registrationResults: (results: [Int64: String?], date: Date?) {
        let stored = self.defaults.dictionary(forKey: Key.results) as? [String: String] ?? [:]
        var results: [Int64: String?] = [:]
        for (key, value) in stored {
            if let id = Int64(key) {
                results[id] = value.isEmpty ? nil : value
            }
        }
        let time = self.defaults.double(forKey: Key.resultsDate)
        return (results, time > 0 ? Date(timeIntervalSince1970: time) : nil)
    }

    public func clearRegistrationResults() {
        self.defaults.removeObject(forKey: Key.results)
        self.defaults.removeObject(forKey: Key.resultsDate)
    }

    private var privateKey: P256.KeyAgreement.PrivateKey {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let data = self.defaults.data(forKey: Key.privateKey), let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: data) {
            return key
        }
        let key = P256.KeyAgreement.PrivateKey()
        self.defaults.set(key.rawRepresentation, forKey: Key.privateKey)
        return key
    }

    private var authSecret: Data {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if let data = self.defaults.data(forKey: Key.authSecret), data.count == 16 {
            return data
        }
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let data = Data(bytes)
        self.defaults.set(data, forKey: Key.authSecret)
        return data
    }

    /// Whether this build talks to the APNs sandbox: true when the embedded provisioning profile is a development
    /// one. App Store and TestFlight builds have no embedded profile and use production.
    public static let apsSandbox: Bool = {
        guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return false
        }
        let text = String(decoding: data, as: UTF8.self)
        guard let keyRange = text.range(of: "<key>aps-environment</key>") else {
            return false
        }
        let rest = text[keyRange.upperBound...].prefix(64)
        return rest.contains("development")
    }()

    /// The subscription Telegram needs for one account: endpoint plus the public key (uncompressed point) and auth
    /// secret, base64url. Nil while no relay is set.
    public func subscription(apsToken: Data, sandbox: Bool, accountRecordId: Int64, ignoringEnabled: Bool = false) -> (endpoint: String, p256dh: String, auth: String)? {
        guard self.isEnabled || ignoringEnabled else {
            return nil
        }
        var base = self.relayUrl
        while base.hasSuffix("/") {
            base.removeLast()
        }
        guard base.hasPrefix("https://"), URL(string: base) != nil else {
            return nil
        }
        let token = apsToken.map { String(format: "%02x", $0) }.joined()
        let publicKey = self.privateKey.publicKey.x963Representation
        var endpoint = "\(base)/push/\(sandbox ? "s" : "p")/\(token)/\(accountRecordId)"
        if AlkuGramWebPush.isResigned {
            endpoint += "/\(AlkuGramWebPush.appBundleId)"
        }
        return (endpoint, alkuGramBase64Url(publicKey), alkuGramBase64Url(self.authSecret))
    }

    /// Whether the relay has an APNs key for this build's bundle id: true, false, or nil when the relay didn't
    /// answer (or is an older one without `/topics`).
    public func relaySupportsThisBuild() -> Signal<Bool?, NoError> {
        var base = self.relayUrl
        while base.hasSuffix("/") {
            base.removeLast()
        }
        guard base.hasPrefix("https://"), let url = URL(string: "\(base)/topics/\(AlkuGramWebPush.appBundleId)") else {
            return .single(nil)
        }
        return Signal { subscriber in
            var request = URLRequest(url: url)
            request.timeoutInterval = 10.0
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let task = URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                var result: Bool?
                if let response = response as? HTTPURLResponse, response.statusCode == 200 || response.statusCode == 404, let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let supported = object["supported"] as? Bool {
                    result = supported
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            })
            task.resume()
            return ActionDisposable {
                task.cancel()
            }
        }
    }

    /// Tells the relay to answer 410 for this account's endpoint (`revoked`), so Telegram drops the subscription —
    /// it doesn't reliably do that on account.unregisterDevice — or to forward pushes again before re-subscribing.
    /// Completes after the relay answers, or after 10 seconds.
    public func setRelayEndpointRevoked(_ revoked: Bool, apsToken: Data, sandbox: Bool, accountRecordId: Int64) -> Signal<Never, NoError> {
        guard let endpoint = self.subscription(apsToken: apsToken, sandbox: sandbox, accountRecordId: accountRecordId, ignoringEnabled: true)?.endpoint, let range = endpoint.range(of: "/push/", options: .backwards), let url = URL(string: endpoint.replacingCharacters(in: range, with: revoked ? "/revoke/" : "/restore/")) else {
            return .complete()
        }
        return Signal { subscriber in
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 10.0
            let task = URLSession.shared.dataTask(with: request, completionHandler: { _, _, _ in
                subscriber.putCompletion()
            })
            task.resume()
            return ActionDisposable {
                task.cancel()
            }
        }
    }

    /// The account record id the relay echoed back from the endpoint path.
    public static func accountRecordId(_ payload: [AnyHashable: Any]) -> Int64? {
        guard let webPush = payload["wp"] as? [String: Any] else {
            return nil
        }
        if let value = webPush["a"] as? String {
            return Int64(value)
        }
        return (webPush["a"] as? NSNumber)?.int64Value
    }

    /// Decrypts the Web Push body the relay forwarded in `payload["wp"]` and returns Telegram's JSON object, or nil
    /// when the push isn't one of ours or can't be decrypted.
    public func decryptedPayload(_ payload: [AnyHashable: Any]) -> [String: Any]? {
        guard let webPush = payload["wp"] as? [String: Any], let bodyString = webPush["b"] as? String, let body = alkuGramDataFromBase64(bodyString) else {
            return nil
        }
        let encoding = (webPush["e"] as? String ?? "aes128gcm").lowercased()
        let plaintext: Data?
        if encoding == "aesgcm" {
            guard let saltString = webPush["s"] as? String, let salt = alkuGramDataFromBase64(saltString), let dhString = webPush["k"] as? String, let dh = alkuGramDataFromBase64(dhString) else {
                return nil
            }
            plaintext = self.decryptAesGcm(body: body, salt: salt, senderPublicKey: dh)
        } else {
            plaintext = self.decryptAes128Gcm(body: body)
        }
        guard let plaintext, let object = try? JSONSerialization.jsonObject(with: plaintext, options: []) as? [String: Any] else {
            return nil
        }
        return object
    }

    private func sharedSecret(senderPublicKey: Data) -> Data? {
        guard let publicKey = try? P256.KeyAgreement.PublicKey(x963Representation: senderPublicKey), let secret = try? self.privateKey.sharedSecretFromKeyAgreement(with: publicKey) else {
            return nil
        }
        return secret.withUnsafeBytes { Data($0) }
    }

    /// RFC 8291 / RFC 8188: salt(16) | rs(4) | idlen(1) | keyid (sender public key) | records.
    private func decryptAes128Gcm(body: Data) -> Data? {
        let bytes = [UInt8](body)
        guard bytes.count > 21 else {
            return nil
        }
        let salt = Data(bytes[0 ..< 16])
        let recordSize = Int(bytes[16]) << 24 | Int(bytes[17]) << 16 | Int(bytes[18]) << 8 | Int(bytes[19])
        let idLength = Int(bytes[20])
        guard recordSize > 17, bytes.count > 21 + idLength else {
            return nil
        }
        let senderPublicKey = Data(bytes[21 ..< 21 + idLength])
        guard let ecdhSecret = self.sharedSecret(senderPublicKey: senderPublicKey) else {
            return nil
        }
        let receiverPublicKey = self.privateKey.publicKey.x963Representation

        var keyInfo = Data("WebPush: info".utf8)
        keyInfo.append(0)
        keyInfo.append(receiverPublicKey)
        keyInfo.append(senderPublicKey)
        let ikm = alkuGramHkdf(salt: self.authSecret, ikm: ecdhSecret, info: keyInfo, length: 32)

        var cekInfo = Data("Content-Encoding: aes128gcm".utf8)
        cekInfo.append(0)
        var nonceInfo = Data("Content-Encoding: nonce".utf8)
        nonceInfo.append(0)
        let cek = alkuGramHkdf(salt: salt, ikm: ikm, info: cekInfo, length: 16)
        let baseNonce = alkuGramHkdf(salt: salt, ikm: ikm, info: nonceInfo, length: 12)

        var result = Data()
        var offset = 21 + idLength
        var sequence: UInt64 = 0
        while offset < bytes.count {
            let end = min(offset + recordSize, bytes.count)
            let isLast = end == bytes.count
            guard let record = alkuGramOpenGcm(key: cek, nonce: alkuGramNonce(baseNonce, sequence: sequence), sealed: Data(bytes[offset ..< end])) else {
                return nil
            }
            // Plaintext is data | delimiter (2 for the last record, 1 otherwise) | zero padding.
            var recordBytes = [UInt8](record)
            while let last = recordBytes.last, last == 0 {
                recordBytes.removeLast()
            }
            guard let delimiter = recordBytes.popLast(), delimiter == (isLast ? 2 : 1) else {
                return nil
            }
            result.append(contentsOf: recordBytes)
            offset = end
            sequence += 1
        }
        return result
    }

    /// The older draft encoding (draft-ietf-webpush-encryption-04): salt and sender key come in headers, and each
    /// record starts with a two-byte padding length.
    private func decryptAesGcm(body: Data, salt: Data, senderPublicKey: Data) -> Data? {
        guard let ecdhSecret = self.sharedSecret(senderPublicKey: senderPublicKey) else {
            return nil
        }
        let receiverPublicKey = self.privateKey.publicKey.x963Representation

        var authInfo = Data("Content-Encoding: auth".utf8)
        authInfo.append(0)
        let ikm = alkuGramHkdf(salt: self.authSecret, ikm: ecdhSecret, info: authInfo, length: 32)

        var context = Data("P-256".utf8)
        context.append(0)
        context.append(contentsOf: [0, 65])
        context.append(receiverPublicKey)
        context.append(contentsOf: [0, 65])
        context.append(senderPublicKey)

        var cekInfo = Data("Content-Encoding: aesgcm".utf8)
        cekInfo.append(0)
        cekInfo.append(context)
        var nonceInfo = Data("Content-Encoding: nonce".utf8)
        nonceInfo.append(0)
        nonceInfo.append(context)
        let cek = alkuGramHkdf(salt: salt, ikm: ikm, info: cekInfo, length: 16)
        let baseNonce = alkuGramHkdf(salt: salt, ikm: ikm, info: nonceInfo, length: 12)

        let bytes = [UInt8](body)
        let recordSize = 4096 + 16
        var result = Data()
        var offset = 0
        var sequence: UInt64 = 0
        while offset < bytes.count {
            let end = min(offset + recordSize, bytes.count)
            guard let record = alkuGramOpenGcm(key: cek, nonce: alkuGramNonce(baseNonce, sequence: sequence), sealed: Data(bytes[offset ..< end])), record.count >= 2 else {
                return nil
            }
            let recordBytes = [UInt8](record)
            let padding = Int(recordBytes[0]) << 8 | Int(recordBytes[1])
            guard 2 + padding <= recordBytes.count else {
                return nil
            }
            result.append(contentsOf: recordBytes[(2 + padding)...])
            offset = end
            sequence += 1
        }
        return result
    }

    /// Converts Telegram's Web Push object (`loc_key`, `loc_args`, `custom`, `title`, `description`, `mute`, as
    /// web.telegram.org receives it) into the dictionary the notification extension reads from a decrypted APNs
    /// payload: service pushes keep their `loc-key`, messages get an `aps.alert`, and `custom` is flattened.
    public static func notificationPayload(fromWebPush object: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        if let custom = object["custom"] as? [String: Any] {
            for (key, value) in custom {
                if let string = value as? String {
                    result[key] = string
                } else if let number = value as? NSNumber {
                    result[key] = number.stringValue
                } else {
                    result[key] = value
                }
            }
        }
        let locKey = object["loc_key"] as? String ?? ""
        let serviceKeys: Set<String> = ["SESSION_REVOKE", "MESSAGE_MUTED", "MESSAGE_DELETED", "READ_REACTION", "READ_HISTORY", "READ_STORIES"]
        if serviceKeys.contains(locKey) {
            result["loc-key"] = locKey
            return result
        }
        if let mute = object["mute"] as? String, mute != "0", !mute.isEmpty {
            result["silent"] = "1"
        } else if let mute = object["mute"] as? NSNumber, mute.intValue != 0 {
            result["silent"] = "1"
        }

        var alert: [String: Any] = [:]
        if let title = object["title"] as? String, !title.isEmpty {
            alert["title"] = title
        }
        if let description = object["description"] as? String, !description.isEmpty {
            alert["body"] = description
        } else if let args = object["loc_args"] as? [String], let last = args.last {
            alert["body"] = last
        }
        var aps: [String: Any] = ["alert": alert]
        if let fromId = result["from_id"] as? String {
            aps["thread-id"] = fromId
        } else if let chatId = result["chat_id"] as? String {
            aps["thread-id"] = "-\(chatId)"
        } else if let channelId = result["channel_id"] as? String {
            aps["thread-id"] = "-100\(channelId)"
        }
        if locKey.hasPrefix("REACT_") {
            aps["category"] = "t"
            result["r"] = "1"
        } else if locKey.hasPrefix("CHANNEL_") {
            aps["category"] = "m"
        } else if !locKey.isEmpty {
            aps["category"] = "r"
        }
        result["aps"] = aps
        return result
    }
}

private func alkuGramHmac(key: Data, data: Data) -> Data {
    return Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
}

/// HKDF-SHA256 (RFC 5869) for outputs of at most 32 bytes, as Web Push needs.
private func alkuGramHkdf(salt: Data, ikm: Data, info: Data, length: Int) -> Data {
    let prk = alkuGramHmac(key: salt, data: ikm)
    var input = info
    input.append(1)
    return alkuGramHmac(key: prk, data: input).prefix(length)
}

/// The record nonce: the base nonce XORed with the record sequence number in its last bytes (big-endian).
private func alkuGramNonce(_ base: Data, sequence: UInt64) -> Data {
    var bytes = [UInt8](base)
    for i in 0 ..< 8 {
        bytes[bytes.count - 1 - i] ^= UInt8((sequence >> (8 * UInt64(i))) & 0xff)
    }
    return Data(bytes)
}

private func alkuGramOpenGcm(key: Data, nonce: Data, sealed: Data) -> Data? {
    guard sealed.count >= 16, let gcmNonce = try? AES.GCM.Nonce(data: nonce) else {
        return nil
    }
    guard let box = try? AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: sealed.prefix(sealed.count - 16), tag: sealed.suffix(16)) else {
        return nil
    }
    return try? AES.GCM.open(box, using: SymmetricKey(data: key))
}

func alkuGramBase64Url(_ data: Data) -> String {
    return data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

/// Accepts both base64 and base64url, with or without padding.
func alkuGramDataFromBase64(_ string: String) -> Data? {
    var value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while value.count % 4 != 0 {
        value.append("=")
    }
    return Data(base64Encoded: value)
}
