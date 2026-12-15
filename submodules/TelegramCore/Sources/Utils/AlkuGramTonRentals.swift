import Foundation
import SwiftSignalKit

/// AlkuGram: whether an on-chain gift is rented out or up for sale, read from toncenter.com.
///
/// Rental services move the gift NFT from the lender's wallet onto a per-rental contract, which sends it back and
/// destroys itself when the term ends. While it is out, the NFT's owner is such a contract; after it is back, the last
/// transfer came from one, and Telegram may still list the gift on the renter's profile for a while.
///
/// A sale moves the NFT too, so its owner is a contract then as well, which is not a rental:
/// - GetGems (and the marketplaces on its contracts): a sale or auction contract, `nft_sale_*` / `nft_auction_*`.
/// - Fragment: a username or number stays on its own teleitem contract, which runs the auction itself; the owner is
///   null while Fragment's first auction runs. The lot's page says "For sale" (a buy-now price) or "On auction".
/// - Marketapp: its factory deploys a listing contract for the NFT, which deploys a contract with the same code for
///   each renter and gets the NFT back when the term ends. Both report a highload v2 wallet's interface.
public enum AlkuGramGiftRentalState: Equatable {
    case notRented
    /// The NFT sits on a rental contract now.
    case rented
    /// The NFT's last move was back from a rental contract to its owner.
    case returned
    /// The NFT is up for sale (or at auction) and not rented.
    case onSale(AlkuGramNftSaleVenue)
    /// The NFT sits on its Marketapp listing contract: offered there, not rented out right now.
    case marketappListing
}

/// Where an NFT is up for sale.
public enum AlkuGramNftSaleVenue: Equatable {
    /// A GetGems fixed-price sale contract.
    case getgems
    /// A GetGems auction contract.
    case getgemsAuction
    /// Fragment, at a buy-now price.
    case fragmentSale
    /// Fragment, at auction.
    case fragmentAuction
    /// Another marketplace's sale contract.
    case marketplace
}

/// What kind of account holds an NFT.
public enum AlkuGramNftHolderKind: Equatable {
    /// A regular wallet, or an address not deployed yet.
    case wallet
    /// A rental contract: a known rental code hash, or a highload v2 wallet that is not a Marketapp listing.
    case rental
    /// A Marketapp listing contract: the NFT is offered there and not rented out right now.
    case marketappListing
    /// A sale or auction contract.
    case onSale(AlkuGramNftSaleVenue)
    /// Any other contract.
    case contract
}

/// Code hashes of the per-rental contracts seen holding gifts and numbers. A highload v2 wallet (one is created for
/// every number rental) is recognised by its interface as well.
private let alkuGramRentalCodeHashes: Set<String> = [
    "7Zoi0+jCVvzuR22v+YSt64jlmx10voy77J+DE9R4hVM=",
    "EqNWTBJkEgG/eZu4Z0MlCGGsgpFcst4F/hZVywYuIko="
]

/// Marketapp's factory, which deploys a listing contract for every NFT put up there (raw form, upper case), and its
/// code hash, for a factory at another address.
private let alkuGramMarketappFactories: Set<String> = [
    "0:EE007F6B7BF272A50821E2558373FB1C0C64EAA62951E008EAC7F3451A516E46"
]
private let alkuGramMarketappFactoryCodeHashes: Set<String> = [
    "7Jj1I3I5zySNPpF+cFblB8ZjAoxhfwCv9rjbO6kxtN0="
]

/// The sale venue that toncenter's interfaces of a contract name, if it is a sale or auction contract.
private func alkuGramSaleVenue(interfaces: [String]) -> AlkuGramNftSaleVenue? {
    guard let interface = interfaces.first(where: { $0.hasPrefix("nft_sale") || $0.hasPrefix("nft_auction") }) else {
        return nil
    }
    let isGetgems = interface.contains("getgems")
    if interface.hasPrefix("nft_auction") {
        return isGetgems ? .getgemsAuction : .marketplace
    }
    return isGetgems ? .getgems : .marketplace
}

private final class AlkuGramGiftRentalChecker {
    static let shared = AlkuGramGiftRentalChecker()

    private let lock = NSLock()
    private var states: [String: (state: AlkuGramGiftRentalState, timestamp: Double)] = [:]
    private var pending = Set<String>()
    // toncenter.com answers one request per second without an API key (10 with one). Every request takes a slot from
    // one shared limiter; checks run one at a time without a key and several at once with one, so their requests
    // overlap instead of each waiting for the previous answer.
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "alkugram.gift-rentals"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    private let limiterLock = NSLock()
    private var nextRequestSlot: Double = 0.0
    let updates = ValuePipe<String>()

    /// Checks at once: one without a key (its budget is a request a second), several with one.
    private static let concurrentChecksWithKey = 6

    private func run(_ block: @escaping () -> Void) {
        let concurrency = alkuGramRentalsToncenterKey() != nil ? AlkuGramGiftRentalChecker.concurrentChecksWithKey : 1
        if self.queue.maxConcurrentOperationCount != concurrency {
            self.queue.maxConcurrentOperationCount = concurrency
        }
        self.queue.addOperation(block)
    }

    /// Waits for this request's slot: 1.1 s apart without a key, 0.11 s with one (toncenter's 1 and 10 per second).
    private func waitForRequestSlot(hasKey: Bool) {
        let interval = hasKey ? 0.11 : 1.1
        self.limiterLock.lock()
        let now = CFAbsoluteTimeGetCurrent()
        let slot = max(now, self.nextRequestSlot)
        self.nextRequestSlot = slot + interval
        self.limiterLock.unlock()
        let wait = slot - now
        if wait > 0.0 {
            Thread.sleep(forTimeInterval: wait)
        }
    }

    func cached(_ address: String) -> AlkuGramGiftRentalState? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard let entry = self.states[address], CFAbsoluteTimeGetCurrent() - entry.timestamp < 30.0 * 60.0 else {
            return nil
        }
        return entry.state
    }

    func request(_ address: String) {
        self.lock.lock()
        if self.pending.contains(address) {
            self.lock.unlock()
            return
        }
        if let entry = self.states[address], CFAbsoluteTimeGetCurrent() - entry.timestamp < 30.0 * 60.0 {
            self.lock.unlock()
            return
        }
        self.pending.insert(address)
        self.lock.unlock()

        self.run {
            let state = self.check(address)
            self.lock.lock()
            self.pending.remove(address)
            if let state {
                self.states[address] = (state, CFAbsoluteTimeGetCurrent())
            }
            self.lock.unlock()
            if state != nil {
                self.updates.putNext(address)
            }
        }
    }

    /// Runs `get` on the shared queue, so other checks share toncenter's budget.
    func enqueue(_ path: String, _ query: [String: String], completion: @escaping ([String: Any]?) -> Void) {
        self.run {
            completion(self.get(path, query))
        }
    }
    
    private func get(_ path: String, _ query: [String: String]) -> [String: Any]? {
        var components = URLComponents(string: "https://toncenter.com" + path)
        components?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components?.url else {
            return nil
        }
        var result: [String: Any]?
        // With the user's own API key (AlkuGramToncenterKey) toncenter allows 10 requests per second instead of one.
        var apiKey = alkuGramRentalsToncenterKey()
        for attempt in 0 ..< 2 {
            self.waitForRequestSlot(hasKey: apiKey != nil)
            let semaphore = DispatchSemaphore(value: 0)
            var status = 0
            var request = URLRequest(url: url)
            if let apiKey {
                request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
            }
            URLSession.shared.dataTask(with: request, completionHandler: { data, response, _ in
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if let data {
                    result = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                }
                semaphore.signal()
            }).resume()
            let _ = semaphore.wait(timeout: .now() + 15.0)
            if apiKey != nil && (status == 401 || status == 403) {
                // A revoked or frozen key: this request goes again without it.
                apiKey = nil
                result = nil
                continue
            }
            if status != 429 || attempt == 1 {
                break
            }
            result = nil
        }
        return result
    }

    /// What kind of account holds an NFT, or nil when toncenter did not answer. `deployedCodeIfGone`: a destroyed
    /// account is judged by the code it was deployed with (a rental contract destroys itself when it returns the NFT).
    func holderKind(_ address: String, deployedCodeIfGone: Bool) -> AlkuGramNftHolderKind? {
        guard let states = self.get("/api/v3/accountStates", ["address": address, "include_boc": "false"]), let account = (states["accounts"] as? [[String: Any]])?.first else {
            return nil
        }
        let interfaces = (account["interfaces"] as? [String]) ?? []
        if let venue = alkuGramSaleVenue(interfaces: interfaces) {
            return .onSale(venue)
        }
        if let codeHash = account["code_hash"] as? String, alkuGramRentalCodeHashes.contains(codeHash) {
            return .rental
        }
        if interfaces.contains("wallet_highload_v2") {
            return self.isMarketappListing(address) ? .marketappListing : .rental
        }
        // `tg_wallet`: Telegram's own in-app wallet (the address a profile's "@name.t.me" domain points to), a
        // personal wallet like any other, not a rental contract.
        if interfaces.contains(where: { $0.hasPrefix("wallet_v") || $0.hasPrefix("wallet_highload_v3") || $0.contains("multisig") || $0 == "tg_wallet" }) {
            return .wallet
        }
        let status = (account["status"] as? String) ?? ""
        if status != "active" {
            if deployedCodeIfGone, let first = self.firstTransaction(address), let after = first["account_state_after"] as? [String: Any], let codeHash = after["code_hash"] as? String, alkuGramRentalCodeHashes.contains(codeHash) {
                return .rental
            }
            return .wallet
        }
        return .contract
    }

    private func firstTransaction(_ address: String) -> [String: Any]? {
        return (self.get("/api/v3/transactions", ["account": address, "limit": "1", "sort": "asc"])?["transactions"] as? [[String: Any]])?.first
    }

    /// Whether a highload-v2-like contract was deployed by Marketapp's factory, which makes it the NFT's listing
    /// contract. The per-renter contracts are deployed by the listing contract instead.
    private func isMarketappListing(_ address: String) -> Bool {
        guard let first = self.firstTransaction(address), let source = (first["in_msg"] as? [String: Any])?["source"] as? String else {
            return false
        }
        if alkuGramMarketappFactories.contains(source.uppercased()) {
            return true
        }
        guard let states = self.get("/api/v3/accountStates", ["address": source, "include_boc": "false"]), let account = (states["accounts"] as? [[String: Any]])?.first, let codeHash = account["code_hash"] as? String else {
            return false
        }
        return alkuGramMarketappFactoryCodeHashes.contains(codeHash)
    }

    /// Runs `holderKind` on the shared queue.
    func enqueueHolderKind(_ address: String, completion: @escaping (AlkuGramNftHolderKind?) -> Void) {
        self.run {
            completion(self.holderKind(address, deployedCodeIfGone: false))
        }
    }

    private func check(_ address: String) -> AlkuGramGiftRentalState? {
        guard let items = self.get("/api/v3/nft/items", ["address": address, "limit": "1"]), let item = (items["nft_items"] as? [[String: Any]])?.first else {
            return nil
        }
        guard let owner = item["owner_address"] as? String else {
            // A teleitem has no owner while Fragment's own first auction for it runs.
            return (item["on_sale"] as? Bool) == true ? .onSale(.fragmentAuction) : nil
        }
        guard let holder = self.holderKind(owner, deployedCodeIfGone: false) else {
            return nil
        }
        switch holder {
        case let .onSale(venue):
            return .onSale(venue)
        case .rental:
            return .rented
        case .marketappListing:
            return .marketappListing
        case .wallet, .contract:
            break
        }
        guard let transfers = self.get("/api/v3/nft/transfers", ["item_address": address, "limit": "1", "sort": "desc"]), let last = (transfers["nft_transfers"] as? [[String: Any]])?.first else {
            return .notRented
        }
        // However long ago: the renter's profile can keep listing a returned gift for months.
        guard let previousOwner = last["old_owner"] as? String, let previous = self.holderKind(previousOwner, deployedCodeIfGone: true) else {
            return .notRented
        }
        return previous == .rental ? .returned : .notRented
    }
}

/// The rental state of an on-chain gift (its NFT address) if it was checked within the last 30 minutes; otherwise
/// starts a check and returns nil. `alkuGramGiftRentalUpdates` reports each address whose state became known.
public func alkuGramGiftRentalState(giftAddress: String) -> AlkuGramGiftRentalState? {
    if let state = AlkuGramGiftRentalChecker.shared.cached(giftAddress) {
        return state
    }
    AlkuGramGiftRentalChecker.shared.request(giftAddress)
    return nil
}

public var alkuGramGiftRentalUpdates: Signal<String, NoError> {
    return AlkuGramGiftRentalChecker.shared.updates.signal()
}

/// AlkuGram: what kind of account holds an NFT (a wallet, a rental or sale contract, a Marketapp listing), through
/// the same toncenter queue as the gift rental checks.
public func alkuGramNftHolderKind(address: String) -> Signal<AlkuGramNftHolderKind?, NoError> {
    return Signal { subscriber in
        AlkuGramGiftRentalChecker.shared.enqueueHolderKind(address, completion: { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        })
        return EmptyDisposable
    }
}

/// AlkuGram: a toncenter.com GET (e.g. `/api/v3/nft/items`) through the same queue as the gift rental checks, which
/// keeps every AlkuGram request to toncenter within its keyless limit of one per second.
public func alkuGramToncenterRequest(path: String, query: [String: String]) -> Signal<[String: Any]?, NoError> {
    return Signal { subscriber in
        AlkuGramGiftRentalChecker.shared.enqueue(path, query, completion: { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        })
        return EmptyDisposable
    }
}

/// AlkuGram: a line about who really holds a collectible (a username or an anonymous number), shown in its Fragment
/// info sheet. The profile that worked it out stores it here under `"username:<name>"` or `"phone:<digits>"`.
public enum AlkuGramCollectibleNoteKind {
    case owned
    case unknown
    case rented
    case onSale
}

private let alkuGramCollectibleNotesLock = NSLock()
private var alkuGramCollectibleNotes: [String: (text: String, kind: AlkuGramCollectibleNoteKind)] = [:]

public func alkuGramSetCollectibleNote(key: String, text: String, kind: AlkuGramCollectibleNoteKind) {
    alkuGramCollectibleNotesLock.lock()
    alkuGramCollectibleNotes[key.lowercased()] = (text, kind)
    alkuGramCollectibleNotesLock.unlock()
}

public func alkuGramCollectibleNote(key: String) -> (text: String, kind: AlkuGramCollectibleNoteKind)? {
    alkuGramCollectibleNotesLock.lock()
    defer { alkuGramCollectibleNotesLock.unlock() }
    return alkuGramCollectibleNotes[key.lowercased()]
}

/// The user's toncenter key, if any. The App Store build has no key flow, so its requests always go without one.
private func alkuGramRentalsToncenterKey() -> String? {
    #if ALKUGRAM_APPSTORE
    return nil
    #else
    return AlkuGramToncenterKey.apiKey
    #endif
}
