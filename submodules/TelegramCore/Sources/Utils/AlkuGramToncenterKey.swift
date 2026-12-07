import Foundation
import SwiftSignalKit

/// AlkuGram: a personal toncenter.com API key. Without one toncenter answers one request per second, which makes the
/// gift and Fragment number checks slow; the free plan's key allows 10 per second.
///
/// The key comes from @tonapibot's mini app (twa.toncenter.com), driven without its UI: the bot's main web view URL
/// carries the signed `tgWebAppData`, and the mini app's backend (`/api/v1`) authorizes every request by that value in
/// the `X-Telegram-Data` header, exactly as its own JavaScript does. `GET /my_tokens` lists the account's keys (with
/// the secret), `POST /token` creates one. The free plan allows one key per network, so an active mainnet key is
/// reused before a new one is created.
public enum AlkuGramToncenterKey {
    private static let keyDefaultsKey = "alkugram.toncenter.apiKey"
    private static let promptedDefaultsKey = "alkugram.toncenter.prompted"

    /// The stored key, or nil. Read on every toncenter request.
    public static var apiKey: String? {
        get {
            let value = UserDefaults.standard.string(forKey: keyDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (value?.isEmpty ?? true) ? nil : value
        }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: keyDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: keyDefaultsKey)
            }
            NotificationCenter.default.post(name: didChangeNotification, object: nil)
        }
    }

    /// Whether the one-time "get a key" question was already asked on this device.
    public static var prompted: Bool {
        get { UserDefaults.standard.bool(forKey: promptedDefaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: promptedDefaultsKey) }
    }

    public static let didChangeNotification = Notification.Name("AlkuGramToncenterKeyDidChange")

    /// Shown masked in settings: `b0085d…8f75`.
    public static func masked(_ key: String) -> String {
        guard key.count > 12 else {
            return key
        }
        return "\(key.prefix(6))…\(key.suffix(4))"
    }
}

public enum AlkuGramToncenterKeyResult {
    /// An active key the account already had.
    case existing(String)
    /// A key created now.
    case created(String)

    public var key: String {
        switch self {
        case let .existing(key), let .created(key):
            return key
        }
    }
}

public enum AlkuGramToncenterKeyError {
    case botUnavailable
    case webViewFailed
    case unauthorized
    /// Every mainnet slot of the plan is taken by keys that are frozen or disabled by the plan.
    case noFreeSlot
    case network(String)
}

private let alkuGramToncenterBot = "tonapibot"
private let alkuGramToncenterApiBase = "https://twa.toncenter.com/api/v1"

/// Copies the account's active mainnet key from @tonapibot, or creates one when there is none, and stores it.
public func alkuGramProvisionToncenterKey(engine: TelegramEngine) -> Signal<AlkuGramToncenterKeyResult, AlkuGramToncenterKeyError> {
    return engine.peers.resolvePeerByName(name: alkuGramToncenterBot, referrer: nil)
    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
        if case let .result(peer) = result {
            return .single(peer)
        }
        return .complete()
    }
    |> take(1)
    |> castError(AlkuGramToncenterKeyError.self)
    |> mapToSignal { peer -> Signal<String, AlkuGramToncenterKeyError> in
        guard let peer, case .user = peer else {
            return .fail(.botUnavailable)
        }
        return engine.messages.requestMainWebView(peerId: peer.id, botId: peer.id, source: .generic, themeParams: nil, compact: false, fullscreen: false)
        |> mapError { _ -> AlkuGramToncenterKeyError in
            return .webViewFailed
        }
        |> mapToSignal { result -> Signal<String, AlkuGramToncenterKeyError> in
            guard let initData = alkuGramWebAppInitData(url: result.url) else {
                return .fail(.webViewFailed)
            }
            return .single(initData)
        }
    }
    |> mapToSignal { initData -> Signal<AlkuGramToncenterKeyResult, AlkuGramToncenterKeyError> in
        return Signal { subscriber in
            let task = AlkuGramToncenterKeyTask(initData: initData)
            task.run(completion: { result in
                switch result {
                case let .success(value):
                    AlkuGramToncenterKey.apiKey = value.key
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                case let .failure(error):
                    subscriber.putError(error.error)
                }
            })
            return ActionDisposable {
                task.cancel()
            }
        }
    }
}

/// The raw `tgWebAppData` value of a mini app URL's fragment (what Telegram's JS SDK calls the raw init data).
func alkuGramWebAppInitData(url: String) -> String? {
    guard let fragmentStart = url.firstIndex(of: "#") else {
        return nil
    }
    var components = URLComponents()
    components.percentEncodedQuery = String(url[url.index(after: fragmentStart)...])
    return components.queryItems?.first(where: { $0.name == "tgWebAppData" })?.value
}

private struct AlkuGramToncenterKeyFailure: Error {
    let error: AlkuGramToncenterKeyError
}

private final class AlkuGramToncenterKeyTask {
    private let initData: String
    private let session: URLSession
    private var cancelled = false

    init(initData: String) {
        self.initData = initData
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20.0
        self.session = URLSession(configuration: configuration)
    }

    func cancel() {
        self.cancelled = true
        self.session.invalidateAndCancel()
    }

    func run(completion: @escaping (Result<AlkuGramToncenterKeyResult, AlkuGramToncenterKeyFailure>) -> Void) {
        self.request(method: "GET", path: "/my_tokens", body: nil, completion: { [weak self] result in
            guard let self, !self.cancelled else {
                return
            }
            switch result {
            case let .failure(error):
                completion(.failure(error))
            case let .success(json):
                let tokens = (json["tokens"] as? [[String: Any]]) ?? []
                let mainnet = tokens.filter { ($0["networks"] as? [String])?.contains("mainnet") ?? false }
                if let active = mainnet.first(where: { token in
                    (token["disabled_by_plan"] as? Bool) != true && (token["disabled_by_user"] as? Bool) != true
                }), let key = active["token"] as? String, !key.isEmpty {
                    completion(.success(.existing(key)))
                    return
                }
                let subscription = json["subscription"] as? [String: Any]
                let maxTokens = (subscription?["max_tokens"] as? Int) ?? 1
                if mainnet.count >= maxTokens {
                    completion(.failure(AlkuGramToncenterKeyFailure(error: .noFreeSlot)))
                    return
                }
                let body: [String: Any] = [
                    "name": "AlkuGram",
                    "description": "AlkuGram: gift and Fragment number checks",
                    "ips": [String](),
                    "domains": [String](),
                    "denied_ips": [String](),
                    "denied_domains": [String](),
                    "networks": ["mainnet"]
                ]
                self.request(method: "POST", path: "/token", body: body, completion: { result in
                    switch result {
                    case let .failure(error):
                        completion(.failure(error))
                    case let .success(json):
                        if let key = json["token"] as? String, !key.isEmpty {
                            completion(.success(.created(key)))
                        } else {
                            completion(.failure(AlkuGramToncenterKeyFailure(error: .network(alkuGramToncenterErrorText(json) ?? "no key in reply"))))
                        }
                    }
                })
            }
        })
    }

    private func request(method: String, path: String, body: [String: Any]?, completion: @escaping (Result<[String: Any], AlkuGramToncenterKeyFailure>) -> Void) {
        guard let url = URL(string: alkuGramToncenterApiBase + path) else {
            completion(.failure(AlkuGramToncenterKeyFailure(error: .network("bad url"))))
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(self.initData, forHTTPHeaderField: "X-Telegram-Data")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        self.session.dataTask(with: request, completionHandler: { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            if let error {
                completion(.failure(AlkuGramToncenterKeyFailure(error: .network(error.localizedDescription))))
            } else if status == 401 || status == 403 {
                completion(.failure(AlkuGramToncenterKeyFailure(error: .unauthorized)))
            } else if !(200 ..< 300).contains(status) {
                completion(.failure(AlkuGramToncenterKeyFailure(error: .network(alkuGramToncenterErrorText(json) ?? "HTTP \(status)"))))
            } else {
                completion(.success(json))
            }
        }).resume()
    }
}

private func alkuGramToncenterErrorText(_ json: [String: Any]) -> String? {
    if let detail = json["detail"] as? String {
        return detail
    }
    if let details = json["detail"] as? [[String: Any]] {
        let text = details.compactMap { $0["msg"] as? String }.joined(separator: ", ")
        return text.isEmpty ? nil : text
    }
    return json["message"] as? String
}
