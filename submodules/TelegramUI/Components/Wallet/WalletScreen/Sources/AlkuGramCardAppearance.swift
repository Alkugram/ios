import Foundation
import Security
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import WalletCardComponent

/// AlkuGram: how a user decorated their wallet card — the card skin (with a MyTonWallet card's traits) and the
/// Telegram gifts on it — published so other AlkuGram users see that card when they open this user's wallet.
struct AlkuGramCardAppearance: Codable, Equatable {
    var skin: AlkuGramCardSkin
    var traits: [String: String]
    var gifts: AlkuGramCardGiftLayout?

    var isStandard: Bool {
        return self.skin.isStandard && self.gifts?.backdrop == nil && (self.gifts?.stickers.isEmpty ?? true)
    }
}

#if ALKUGRAM_APPSTORE
/// AlkuGram: the App Store build keeps the card appearance on this device only: nothing is published to or fetched
/// from AlkuGram's server, so other users' cards always show as standard.
public final class AlkuGramCardAppearanceSync {
    public static let shared = AlkuGramCardAppearanceSync()

    private init() {
    }

    public func update(accountUserIds: [Int64], enabled: Bool) {
    }

    func ownAppearanceChanged() {
    }

    func appearance(userId: Int64) -> Signal<AlkuGramCardAppearance?, NoError> {
        return .single(nil)
    }
}
#else
/// Publishes the accounts' own card appearance to AlkuGram's server (next to the user registry) and fetches other
/// users'. Records stay keyed by `AlkuGramPresence.hash` (the old SHA-256 key), not the Argon2id badge hash; the first write sets a per-account
/// secret, so nobody else can replace a user's card.
public final class AlkuGramCardAppearanceSync {
    public static let shared = AlkuGramCardAppearanceSync()

    private static let baseUrl = AlkuGramWebPush.defaultRelayUrl + "/appearance/"
    private static let cacheLifetime: TimeInterval = 10.0 * 60.0

    private let queue = Queue(name: "AlkuGramCardAppearance")
    private var accountUserIds: [Int64] = []
    private var isEnabled = false
    private var publishTimer: SwiftSignalKit.Timer?
    private var cache: [Int64: (appearance: AlkuGramCardAppearance?, fetchedAt: Date)] = [:]
    private var observer: NSObjectProtocol?

    private init() {
        self.observer = NotificationCenter.default.addObserver(forName: AlkuGramCardSkinStore.didChangeNotification, object: nil, queue: nil, using: { [weak self] _ in
            self?.ownAppearanceChanged()
        })
    }

    private static func hex(_ value: UInt64) -> String {
        let string = String(value, radix: 16)
        return String(repeating: "0", count: max(0, 16 - string.count)) + string
    }

    private func secret(userId: Int64) -> String {
        let key = "alkugram.appearance.secret.\(userId)"
        if let existing = UserDefaults.standard.string(forKey: key), existing.count == 64 {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let value = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    // MARK: - Own card

    /// The signed-in accounts and whether they may be shown (the "Show That I Use AlkuGram" setting).
    public func update(accountUserIds: [Int64], enabled: Bool) {
        self.queue.async {
            self.accountUserIds = accountUserIds
            self.isEnabled = enabled
            self.schedulePublish()
        }
    }

    /// The card skin, its gifts or their places changed on this device.
    func ownAppearanceChanged() {
        self.queue.async {
            self.schedulePublish()
        }
    }

    private func schedulePublish() {
        self.publishTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 2.0, repeat: false, completion: { [weak self] in
            self?.publish()
        }, queue: self.queue)
        self.publishTimer = timer
        timer.start()
    }

    private func publish() {
        for userId in self.accountUserIds {
            let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(userId))
            let appearance = AlkuGramCardAppearance(skin: AlkuGramCardSkinStore.shared.current, traits: AlkuGramCardSkinStore.shared.traits, gifts: AlkuGramCardGiftStore.load(accountPeerId: accountPeerId))
            let publishedKey = "alkugram.appearance.published.\(userId)"
            if !self.isEnabled || appearance.isStandard {
                if UserDefaults.standard.string(forKey: publishedKey) != nil {
                    self.send(method: "DELETE", userId: userId, body: nil, completion: { ok in
                        if ok {
                            UserDefaults.standard.removeObject(forKey: publishedKey)
                        }
                    })
                }
                continue
            }
            guard let data = try? JSONEncoder().encode(appearance) else {
                continue
            }
            let fingerprint = data.base64EncodedString()
            if UserDefaults.standard.string(forKey: publishedKey) == fingerprint {
                continue
            }
            self.send(method: "PUT", userId: userId, body: data, completion: { ok in
                if ok {
                    UserDefaults.standard.set(fingerprint, forKey: publishedKey)
                }
            })
        }
    }

    private func send(method: String, userId: Int64, body: Data?, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: AlkuGramCardAppearanceSync.baseUrl + AlkuGramCardAppearanceSync.hex(AlkuGramPresence.hash(userId: userId))) else {
            return
        }
        var request = URLRequest(url: url, timeoutInterval: 20.0)
        request.httpMethod = method
        request.setValue(self.secret(userId: userId), forHTTPHeaderField: "X-Alku-Secret")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        URLSession.shared.dataTask(with: request, completionHandler: { _, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            completion(status == 204)
        }).resume()
    }

    // MARK: - Other users' cards

    /// Another user's card, or nil when they use the standard one or don't use AlkuGram.
    func appearance(userId: Int64) -> Signal<AlkuGramCardAppearance?, NoError> {
        guard AlkuGramPresence.shared.isAlkuGramUser(userId: userId) else {
            return .single(nil)
        }
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.queue.async {
                if let cached = self.cache[userId], Date().timeIntervalSince(cached.fetchedAt) < AlkuGramCardAppearanceSync.cacheLifetime {
                    subscriber.putNext(cached.appearance)
                    subscriber.putCompletion()
                    return
                }
                guard let url = URL(string: AlkuGramCardAppearanceSync.baseUrl + AlkuGramCardAppearanceSync.hex(AlkuGramPresence.hash(userId: userId))) else {
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                    return
                }
                let task = URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 10.0), completionHandler: { data, response, _ in
                    var appearance: AlkuGramCardAppearance?
                    if (response as? HTTPURLResponse)?.statusCode == 200, let data {
                        appearance = try? JSONDecoder().decode(AlkuGramCardAppearance.self, from: data)
                    }
                    self.queue.async {
                        if response != nil {
                            self.cache[userId] = (appearance, Date())
                        }
                        subscriber.putNext(appearance)
                        subscriber.putCompletion()
                    }
                })
                task.resume()
                disposable.set(ActionDisposable {
                    task.cancel()
                })
            }
            return disposable
        }
    }
}
#endif
