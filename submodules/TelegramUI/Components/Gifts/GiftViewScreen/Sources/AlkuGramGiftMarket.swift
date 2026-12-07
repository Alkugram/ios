import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import ComponentFlow

/// AlkuGram: market prices and the backdrop colour of a collectible gift.
///
/// Portals and MRKT answer the way their own mini apps do. AlkuGram does not open those apps on screen: it asks
/// Telegram for the main web view (`messages.requestMainWebView`, the same call that fetches the toncenter key from
/// @tonapibot) and uses the signed `tgWebAppData` from that URL. Portals takes it as `Authorization: tma …`. MRKT
/// exchanges it at `POST /auth` and then wants that token together with the cookie and the page origin Telegram
/// returned. Prices are TON. Off unless Settings ▸ AlkuGram ▸ "Цены с маркетов" (`giftMarketPrices`) is on.
public struct AlkuGramGiftBackdropColors: Equatable {
    public var center: UInt32
    public var edge: UInt32
}

public struct AlkuGramGiftMarketInfo: Equatable {
    /// Cheapest listing of this model in the collection (the lower of Portals and MRKT).
    public var modelFloor: Double?
    /// Cheapest listing with this backdrop in the collection.
    public var backdropFloor: Double?
    /// Cheapest listing with both this model and this backdrop (Portals).
    public var modelBackdropFloor: Double?
    /// This very gift's price, when it is listed on Portals.
    public var listedPrice: Double?
    /// Portals' average sale price of this model over 7 days.
    public var averageSale: Double?
    /// Cheapest gift of the collection, any model.
    public var collectionFloor: Double?
    /// Backdrop colours from MRKT (center and edge), the same RGB the gift card paints.
    public var backdropColors: AlkuGramGiftBackdropColors?
    /// The market whose listing gave `modelFloor` (the cheaper one when both have the model).
    public var modelFloorMarket: AlkuGramGiftMarketplace?
    /// Portals' id of the collection, for its deep link.
    public var portalsCollectionId: String?

    /// The market to open from the gift sheet: where this model is cheapest, Portals when that is unknown.
    public var marketToOpen: AlkuGramGiftMarketplace {
        return self.modelFloorMarket ?? .portals
    }

    /// Deep link into that market. Portals opens the gift's collection (`startapp=collection-<id>`, the only
    /// filter its links carry); MRKT's links name a single listing or nothing, so it opens on its main screen.
    public var marketUrl: String {
        return alkuGramMarketUrl(self.marketToOpen, portalsCollectionId: self.portalsCollectionId)
    }

    /// What the gift would fetch: the model × backdrop floor, else the higher of the two floors.
    public var estimate: Double? {
        if let modelBackdropFloor {
            return modelBackdropFloor
        }
        switch (self.modelFloor, self.backdropFloor) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    public var isEmpty: Bool {
        return self.modelFloor == nil && self.backdropFloor == nil && self.modelBackdropFloor == nil && self.listedPrice == nil && self.averageSale == nil && self.collectionFloor == nil && self.backdropColors == nil
    }
}

public enum AlkuGramGiftMarketplace: Equatable {
    case portals
    case mrkt

    public var title: String {
        switch self {
        case .portals: return "Portals"
        case .mrkt: return "MRKT"
        }
    }
}

public func alkuGramMarketUrl(_ market: AlkuGramGiftMarketplace, portalsCollectionId: String?) -> String {
    switch market {
    case .portals:
        if let portalsCollectionId, !portalsCollectionId.isEmpty {
            return "https://t.me/portals?startapp=collection-\(portalsCollectionId)"
        }
        return "https://t.me/portals?startapp"
    case .mrkt:
        return "https://t.me/mrkt?startapp"
    }
}

public func alkuGramFormatTon(_ value: Double) -> String {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = value < 10.0 ? 2 : (value < 1000.0 ? 1 : 0)
    formatter.usesGroupingSeparator = true
    return (formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)) + " TON"
}

/// A 12 pt disc of the backdrop's center and edge colours, beside its floor.
public struct AlkuGramColorSwatchComponent: Component {
    public let center: UInt32
    public let edge: UInt32

    public init(center: UInt32, edge: UInt32) {
        self.center = center
        self.edge = edge
    }

    public static func ==(lhs: AlkuGramColorSwatchComponent, rhs: AlkuGramColorSwatchComponent) -> Bool {
        return lhs.center == rhs.center && lhs.edge == rhs.edge
    }

    public final class View: UIView {
        private let disc = CAGradientLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.disc.startPoint = CGPoint(x: 0.5, y: 0.0)
            self.disc.endPoint = CGPoint(x: 0.5, y: 1.0)
            self.layer.addSublayer(self.disc)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(center: UIColor, edge: UIColor, side: CGFloat) {
            self.disc.colors = [center.cgColor, edge.cgColor]
            self.disc.frame = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
            self.disc.cornerRadius = side / 2.0
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        let side = min(12.0, availableSize.width > 0.0 ? availableSize.width : 12.0)
        view.update(center: UIColor(rgb: self.center), edge: UIColor(rgb: self.edge), side: side)
        transition.setFrame(view: view, frame: CGRect(origin: CGPoint(), size: CGSize(width: side, height: side)))
        let _ = (state, environment)
        return CGSize(width: side, height: side)
    }
}

private struct AlkuGramMiniAppLaunch {
    var initData: String
    var origin: String?
}

private struct AlkuGramMarketCredentials {
    var portalsInitData: String?
    var portalsOrigin: String?
    var mrktToken: String?
    var mrktOrigin: String?
}

private let alkuGramPortalsApi = "https://portal-market.com/api"
private let alkuGramMrktApi = "https://api.tgmrkt.io/api/v1"
private let alkuGramMarketUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

public final class AlkuGramGiftMarket {
    public static let shared = AlkuGramGiftMarket()

    public static var isEnabled: Bool {
        return AlkuGramSettingsStore.shared.current.giftMarketPrices
    }

    private let queue = Queue(name: "AlkuGramGiftMarket")
    private let session: URLSession
    private let mrktSession: URLSession
    private var collections: (Double, [[String: Any]])?
    private var mrktCollections: (Double, [[String: Any]])?
    private var cache: [String: (Double, AlkuGramGiftMarketInfo)] = [:]
    private var lastPortalsRequest: Double = 0.0
    private var lastMrktRequest: Double = 0.0

    /// Time and value. A nil value is a failed sign-in, remembered for 45 s so a down bot is not asked on every gift.
    private var portalsLaunch: (Double, AlkuGramMiniAppLaunch?)?
    private var mrktToken: (Double, (String, String?)?)?
    private var credentialsPipe: Promise<AlkuGramMarketCredentials>?
    private let credentialsLock = NSLock()

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15.0
        configuration.httpCookieStorage = nil
        self.session = URLSession(configuration: configuration)

        let mrktConfiguration = URLSessionConfiguration.ephemeral
        mrktConfiguration.timeoutIntervalForRequest = 15.0
        mrktConfiguration.httpShouldSetCookies = true
        mrktConfiguration.httpCookieAcceptPolicy = .always
        mrktConfiguration.httpCookieStorage = HTTPCookieStorage()
        self.mrktSession = URLSession(configuration: mrktConfiguration)
    }

    /// Market prices of the gift `collection` #`number` with `model` and `backdrop`. Nil when neither market knows it.
    /// The first call in a while signs in to @portals and @mrkt through their main web views; later calls reuse that.
    public func info(engine: TelegramEngine, collection: String, number: Int32, model: String?, backdrop: String?) -> Signal<AlkuGramGiftMarketInfo?, NoError> {
        let key = "\(collection)#\(number)"
        return self.cached(key)
        |> mapToSignal { cached -> Signal<AlkuGramGiftMarketInfo?, NoError> in
            if let cached {
                return .single(cached)
            }
            return self.credentials(engine: engine)
            |> mapToSignal { credentials in
                return Signal { subscriber in
                    var cancelled = false
                    let lock = NSLock()
                    self.queue.async {
                        if let (time, cached) = self.cache[key], CFAbsoluteTimeGetCurrent() - time < 120.0 {
                            subscriber.putNext(cached)
                            subscriber.putCompletion()
                            return
                        }
                        let isCancelled: () -> Bool = {
                            lock.lock()
                            defer { lock.unlock() }
                            return cancelled
                        }
                        let result = self.load(collection: collection, number: number, model: model, backdrop: backdrop, credentials: credentials, isCancelled: isCancelled)
                        if let result {
                            self.cache[key] = (CFAbsoluteTimeGetCurrent(), result)
                        }
                        subscriber.putNext(result.flatMap { $0.isEmpty ? nil : $0 })
                        subscriber.putCompletion()
                    }
                    return ActionDisposable {
                        lock.lock()
                        cancelled = true
                        lock.unlock()
                    }
                }
            }
        }
    }

    private func cached(_ key: String) -> Signal<AlkuGramGiftMarketInfo?, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let (time, cached) = self.cache[key], CFAbsoluteTimeGetCurrent() - time < 120.0 {
                    subscriber.putNext(cached)
                } else {
                    subscriber.putNext(nil)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    private func credentials(engine: TelegramEngine) -> Signal<AlkuGramMarketCredentials, NoError> {
        let now = CFAbsoluteTimeGetCurrent()
        self.credentialsLock.lock()
        let portalsCached = alkuGramFresh(self.portalsLaunch, now: now)
        let mrktCached = alkuGramFresh(self.mrktToken, now: now)
        if let portalsCached, let mrktCached {
            let mrkt = mrktCached ?? nil
            let credentials = AlkuGramMarketCredentials(portalsInitData: portalsCached?.initData, portalsOrigin: portalsCached?.origin, mrktToken: mrkt?.0, mrktOrigin: mrkt?.1)
            self.credentialsLock.unlock()
            return .single(credentials)
        }
        if let pipe = self.credentialsPipe {
            self.credentialsLock.unlock()
            return pipe.get() |> take(1)
        }
        let pipe = Promise<AlkuGramMarketCredentials>()
        self.credentialsPipe = pipe
        self.credentialsLock.unlock()

        let portalsSignal: Signal<AlkuGramMiniAppLaunch?, NoError>
        if let portalsCached {
            portalsSignal = .single(portalsCached)
        } else {
            portalsSignal = alkuGramMiniAppLaunch(engine: engine, username: "portals")
        }
        let mrktSignal: Signal<AlkuGramMiniAppLaunch?, NoError>
        if mrktCached != nil {
            mrktSignal = .single(nil)
        } else {
            mrktSignal = alkuGramMiniAppLaunch(engine: engine, username: "mrkt")
        }

        let signal = combineLatest(portalsSignal, mrktSignal)
        |> mapToSignal { [weak self] portals, mrkt -> Signal<AlkuGramMarketCredentials, NoError> in
            guard let self else {
                return .single(AlkuGramMarketCredentials())
            }
            return Signal { subscriber in
                self.queue.async {
                    let remembered = mrktCached ?? nil
                    var credentials = AlkuGramMarketCredentials(portalsInitData: portals?.initData, portalsOrigin: portals?.origin, mrktToken: remembered?.0, mrktOrigin: remembered?.1)
                    if credentials.mrktToken == nil, let mrkt {
                        let origin = mrkt.origin ?? "https://www.mrkt.land"
                        credentials.mrktToken = self.mrktAuthenticate(initData: mrkt.initData, origin: origin)
                        credentials.mrktOrigin = origin
                    }
                    let now = CFAbsoluteTimeGetCurrent()
                    self.credentialsLock.lock()
                    if portalsCached == nil {
                        self.portalsLaunch = (now, portals)
                    }
                    if mrktCached == nil {
                        self.mrktToken = (now, credentials.mrktToken.map { ($0, credentials.mrktOrigin) })
                    }
                    self.credentialsPipe = nil
                    self.credentialsLock.unlock()
                    subscriber.putNext(credentials)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
        pipe.set(signal)
        return pipe.get() |> take(1)
    }

    // Runs on `queue`, one gift at a time.
    private func load(collection: String, number: Int32, model: String?, backdrop: String?, credentials: AlkuGramMarketCredentials, isCancelled: () -> Bool) -> AlkuGramGiftMarketInfo? {
        let resolved = self.collection(name: collection, credentials: credentials)
        var info = AlkuGramGiftMarketInfo()
        info.collectionFloor = resolved?.floor
        info.portalsCollectionId = resolved?.id

        func search(_ extra: [String: String], limit: Int = 1, status: String = "listed") -> [[String: Any]] {
            guard let resolved else {
                return []
            }
            var params: [String: String] = [
                "offset": "0", "limit": "\(limit)", "status": status, "sort_by": "price asc",
                "collection_ids": resolved.id, "exclude_bundled": "true", "premarket_status": "all"
            ]
            for (key, value) in extra {
                params[key] = value
            }
            return (self.portalsGet("/nfts/search", params, credentials: credentials) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        }

        if isCancelled() { return nil }
        if let listed = search(["external_collection_number": "\(number)"]).first {
            info.listedPrice = alkuGramParseNumber(listed["price"])
        }
        if let model {
            if isCancelled() { return nil }
            if let cheapest = search(["filter_by_models": model]).first {
                info.modelFloor = alkuGramParseNumber(cheapest["price"])
                if info.modelFloor != nil {
                    info.modelFloorMarket = .portals
                }
                if let id = cheapest["id"] as? String {
                    if isCancelled() { return nil }
                    if let average = self.portalsGet("/nfts/\(id)/price/average/detailed", ["period": "7 days"], credentials: credentials) as? [String: Any] {
                        info.averageSale = alkuGramParseNumber(average["avg_price"])
                    }
                }
            }
            if let backdrop {
                if isCancelled() { return nil }
                if let floors = self.portalsGet("/collections/models/backgrounds/floors", ["models": model], credentials: credentials) as? [String: Any], let byModel = (floors["model_backgrounds"] as? [String: Any])?[model] as? [String: Any] {
                    info.modelBackdropFloor = alkuGramParseNumber(byModel[backdrop])
                }
            }
        }
        if let backdrop {
            if isCancelled() { return nil }
            if let cheapest = search(["filter_by_backdrops": backdrop]).first {
                info.backdropFloor = alkuGramParseNumber(cheapest["price"])
            }
        }
        if !isCancelled(), credentials.mrktToken != nil {
            self.fillFromMrkt(&info, collection: collection, model: model, backdrop: backdrop, credentials: credentials)
        }
        return info
    }

    private struct CollectionRef {
        var id: String
        var floor: Double?
    }

    private func collection(name: String, credentials: AlkuGramMarketCredentials) -> CollectionRef? {
        let now = CFAbsoluteTimeGetCurrent()
        if self.collections == nil || now - self.collections!.0 > 600.0 {
            if let list = (self.portalsGet("/collections", ["limit": "500", "offset": "0"], credentials: credentials) as? [String: Any])?["collections"] as? [[String: Any]] {
                self.collections = (now, list)
            }
        }
        let key = alkuGramNormalizeMarketName(name)
        for item in self.collections?.1 ?? [] {
            if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["short_name"] as? String ?? "") == key {
                guard let id = item["id"] as? String else {
                    continue
                }
                return CollectionRef(id: id, floor: alkuGramParseNumber(item["floor_price"]))
            }
        }
        return nil
    }

    private func portalsGet(_ path: String, _ params: [String: String], credentials: AlkuGramMarketCredentials) -> Any? {
        var components = URLComponents(string: alkuGramPortalsApi + path)!
        components.queryItems = params.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("tma \(credentials.portalsInitData ?? "")", forHTTPHeaderField: "Authorization")
        if let origin = credentials.portalsOrigin {
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        }

        for attempt in 0 ..< 3 {
            let wait = 0.6 - (CFAbsoluteTimeGetCurrent() - self.lastPortalsRequest)
            if wait > 0.0 {
                Thread.sleep(forTimeInterval: wait)
            }
            self.lastPortalsRequest = CFAbsoluteTimeGetCurrent()

            let semaphore = DispatchSemaphore(value: 0)
            var result: (Data?, Int) = (nil, 0)
            self.session.dataTask(with: request, completionHandler: { data, response, _ in
                result = (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
                semaphore.signal()
            }).resume()
            semaphore.wait()

            if result.1 == 429 {
                Thread.sleep(forTimeInterval: 1.5 * Double(attempt + 1))
                continue
            }
            guard result.1 == 200, let data = result.0 else {
                return nil
            }
            return try? JSONSerialization.jsonObject(with: data)
        }
        return nil
    }

    /// `POST /auth` with the mini app's init data. MRKT rejects any other origin, so the header is the page Telegram
    /// just opened (and `www.mrkt.land` when that page's host is not the one the API allows).
    private func mrktAuthenticate(initData: String, origin: String) -> String? {
        var origins = [origin]
        if origin != "https://www.mrkt.land" {
            origins.append("https://www.mrkt.land")
        }
        for candidate in origins {
            self.mrktWarm(origin: candidate)
            let json = self.mrktCall("/auth", body: ["data": initData, "appId": NSNull()], origin: candidate, token: nil)
            if let token = (json as? [String: Any])?["token"] as? String, !token.isEmpty {
                return token
            }
        }
        return nil
    }

    private func mrktWarm(origin: String) {
        guard let url = URL(string: origin + "/") else {
            return
        }
        var request = URLRequest(url: url)
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        let semaphore = DispatchSemaphore(value: 0)
        self.mrktSession.dataTask(with: request, completionHandler: { _, _, _ in
            semaphore.signal()
        }).resume()
        semaphore.wait()
    }

    private func fillFromMrkt(_ info: inout AlkuGramGiftMarketInfo, collection: String, model: String?, backdrop: String?, credentials: AlkuGramMarketCredentials) {
        guard let token = credentials.mrktToken else {
            return
        }
        let origin = credentials.mrktOrigin ?? "https://www.mrkt.land"
        guard let collectionName = self.mrktCollectionName(collection, token: token, origin: origin) else {
            return
        }
        if let list = self.mrktCollections?.1 {
            let key = alkuGramNormalizeMarketName(collection)
            for item in list {
                if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["title"] as? String ?? "") == key {
                    info.collectionFloor = alkuGramLowerPrice(info.collectionFloor, alkuGramMrktTon(item["floorPriceNanoTons"]))
                }
            }
        }
        if let model {
            let models = alkuGramJsonObjects(self.mrktCall("/gifts/models", body: ["collections": [collectionName]], origin: origin, token: token))
            for item in models {
                let name = (item["modelName"] as? String) ?? (item["name"] as? String) ?? ""
                if alkuGramNormalizeMarketName(name) == alkuGramNormalizeMarketName(model) {
                    let mrktFloor = alkuGramMrktTon(item["floorPriceNanoTons"])
                    if let mrktFloor, info.modelFloor.map({ mrktFloor < $0 }) ?? true {
                        info.modelFloorMarket = .mrkt
                    }
                    info.modelFloor = alkuGramLowerPrice(info.modelFloor, mrktFloor)
                }
            }
        }
        let backdrops = alkuGramJsonObjects(self.mrktCall("/gifts/backdrops", body: ["collections": [collectionName]], origin: origin, token: token))
        for item in backdrops {
            let name = (item["backdropName"] as? String) ?? (item["name"] as? String) ?? ""
            guard let backdrop, alkuGramNormalizeMarketName(name) == alkuGramNormalizeMarketName(backdrop) else {
                continue
            }
            info.backdropFloor = alkuGramLowerPrice(info.backdropFloor, alkuGramMrktTon(item["floorNanoTons"] ?? item["floorPriceNanoTons"]))
            if let colors = alkuGramBackdropColors(item) {
                info.backdropColors = colors
            }
        }
    }

    private func mrktCollectionName(_ name: String, token: String, origin: String) -> String? {
        let now = CFAbsoluteTimeGetCurrent()
        if self.mrktCollections == nil || now - self.mrktCollections!.0 > 600.0 {
            let json = self.mrktCall("/gifts/collections", body: nil, origin: origin, token: token)
            let list = alkuGramJsonObjects(json)
            if !list.isEmpty {
                self.mrktCollections = (now, list)
            }
        }
        let key = alkuGramNormalizeMarketName(name)
        for item in self.mrktCollections?.1 ?? [] {
            if alkuGramNormalizeMarketName(item["name"] as? String ?? "") == key || alkuGramNormalizeMarketName(item["title"] as? String ?? "") == key {
                return (item["name"] as? String) ?? name
            }
        }
        return name
    }

    private func mrktCall(_ path: String, body: Any?, origin: String, token: String?) -> Any? {
        guard let url = URL(string: alkuGramMrktApi + path) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil && path == "/gifts/collections" ? "GET" : "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(alkuGramMarketUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        if let token {
            request.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        for attempt in 0 ..< 3 {
            let wait = 0.8 - (CFAbsoluteTimeGetCurrent() - self.lastMrktRequest)
            if wait > 0.0 {
                Thread.sleep(forTimeInterval: wait)
            }
            self.lastMrktRequest = CFAbsoluteTimeGetCurrent()

            let semaphore = DispatchSemaphore(value: 0)
            var result: (Data?, Int) = (nil, 0)
            self.mrktSession.dataTask(with: request, completionHandler: { data, response, _ in
                result = (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
                semaphore.signal()
            }).resume()
            semaphore.wait()

            if result.1 == 429 {
                Thread.sleep(forTimeInterval: 1.5 * Double(attempt + 1))
                continue
            }
            guard result.1 == 200, let data = result.0 else {
                return nil
            }
            return try? JSONSerialization.jsonObject(with: data)
        }
        return nil
    }
}

private func alkuGramMiniAppLaunch(engine: TelegramEngine, username: String) -> Signal<AlkuGramMiniAppLaunch?, NoError> {
    let resolved = engine.peers.resolvePeerByName(name: username, referrer: nil)
    |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
        if case let .result(peer) = result {
            return .single(peer)
        }
        return .complete()
    }
    |> take(1)
    |> map { peer -> EnginePeer?? in
        return peer
    }
    |> then(.single(nil))
    |> take(1)

    return resolved
    |> mapToSignal { wrapped -> Signal<AlkuGramMiniAppLaunch?, NoError> in
        guard let peer = wrapped.flatMap({ $0 }), case .user = peer else {
            return .single(nil)
        }
        return engine.messages.requestMainWebView(peerId: peer.id, botId: peer.id, source: .generic, themeParams: nil, compact: false, fullscreen: false)
        |> map { result -> AlkuGramMiniAppLaunch? in
            guard let initData = alkuGramGiftMarketInitData(url: result.url), !initData.isEmpty else {
                return nil
            }
            return AlkuGramMiniAppLaunch(initData: initData, origin: alkuGramWebAppPageOrigin(url: result.url))
        }
        |> `catch` { (_: RequestWebViewError) -> Signal<AlkuGramMiniAppLaunch?, NoError> in
            return .single(nil)
        }
    }
    |> timeout(12.0, queue: Queue.mainQueue(), alternate: .single(nil))
}

/// `tgWebAppData` from a main-web-view URL's fragment. Kept here: the same parser in TelegramCore is internal to that module.
private func alkuGramGiftMarketInitData(url: String) -> String? {
    guard let fragmentStart = url.firstIndex(of: "#") else {
        return nil
    }
    var components = URLComponents()
    components.percentEncodedQuery = String(url[url.index(after: fragmentStart)...])
    return components.queryItems?.first(where: { $0.name == "tgWebAppData" })?.value
}

private func alkuGramWebAppPageOrigin(url: String) -> String? {
    let base = url.split(separator: "#", maxSplits: 1).first.map(String.init) ?? url
    guard let components = URLComponents(string: base), let scheme = components.scheme, let host = components.host else {
        return nil
    }
    if let port = components.port {
        return "\(scheme)://\(host):\(port)"
    }
    return "\(scheme)://\(host)"
}

/// nil when missing or expired. `.some(nil)` is a failure still inside its 45 s pause; `.some(value)` lasts 20 min.
private func alkuGramFresh<T>(_ entry: (Double, T?)?, now: Double) -> T?? {
    guard let entry else {
        return nil
    }
    let lifetime = entry.1 == nil ? 45.0 : 1200.0
    if now - entry.0 >= lifetime {
        return nil
    }
    return .some(entry.1)
}

private func alkuGramParseNumber(_ value: Any?) -> Double? {
    if let string = value as? String {
        return Double(string)
    } else if let number = value as? NSNumber {
        return number.doubleValue
    }
    return nil
}

private func alkuGramMrktTon(_ value: Any?) -> Double? {
    guard let number = alkuGramParseNumber(value), number > 0.0 else {
        return nil
    }
    if number >= 1000.0 {
        return number / 1_000_000_000.0
    }
    return number
}

private func alkuGramLowerPrice(_ first: Double?, _ second: Double?) -> Double? {
    switch (first, second) {
    case let (first?, second?):
        return min(first, second)
    case let (first?, nil):
        return first
    case let (nil, second?):
        return second
    default:
        return nil
    }
}

private func alkuGramNormalizeMarketName(_ string: String) -> String {
    return String(string.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
}

private func alkuGramJsonObjects(_ value: Any?) -> [[String: Any]] {
    if let list = value as? [[String: Any]] {
        return list
    }
    if let object = value as? [String: Any] {
        for key in ["collections", "models", "backdrops", "gifts", "items"] {
            if let list = object[key] as? [[String: Any]] {
                return list
            }
        }
    }
    return []
}

private func alkuGramColor(_ object: [String: Any], _ keys: [String]) -> UInt32? {
    for key in keys {
        guard let number = object[key] as? NSNumber else {
            continue
        }
        return number.uint32Value & 0x00ff_ffff
    }
    return nil
}

private func alkuGramBackdropColors(_ object: [String: Any]) -> AlkuGramGiftBackdropColors? {
    let center = alkuGramColor(object, ["colorsCenterColor", "centerColor", "colors_center_color"])
    let edge = alkuGramColor(object, ["colorsEdgeColor", "edgeColor", "colors_edge_color"])
    let resolvedCenter = center ?? edge
    let resolvedEdge = edge ?? center
    guard let resolvedCenter, let resolvedEdge else {
        return nil
    }
    return AlkuGramGiftBackdropColors(center: resolvedCenter, edge: resolvedEdge)
}
