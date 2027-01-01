import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

/// The filters of a `tg://gifts` link: `collection`, `sort` (`date`, `price_asc`, `price_desc`, `number`), `currency`
/// (`stars`, `all`), `model`, `backdrop`, `symbol`. Names are written with "_" for spaces, in any case, several with
/// commas; those the market does not have are skipped.
public struct GiftMarketLink {
    private let collections: Set<String>
    private let models: Set<String>
    private let backdrops: Set<String>
    private let symbols: Set<String>
    private let sorting: ResaleGiftsContext.Sorting?
    private let starsOnly: Bool
    
    public init(url: URL) {
        var values: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            values[item.name.lowercased()] = item.value
        }
        func names(_ key: String) -> Set<String> {
            return Set((values[key] ?? "").components(separatedBy: ",").map(GiftMarketLink.normalizedName).filter { !$0.isEmpty })
        }
        self.collections = names("collection")
        self.models = names("model")
        self.backdrops = names("backdrop")
        self.symbols = names("symbol")
        switch values["sort"]?.lowercased() {
        case "date":
            self.sorting = .date
        case "price_asc":
            self.sorting = .value
        case "price_desc":
            self.sorting = .valueDescending
        case "number":
            self.sorting = .number
        default:
            self.sorting = nil
        }
        self.starsOnly = values["currency"]?.lowercased() == "stars"
    }
    
    private static func normalizedName(_ name: String) -> String {
        return name.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    
    func apply(context: AccountContext, to resaleContext: ResaleGiftsContext) -> Disposable {
        if let sorting = self.sorting {
            resaleContext.updateSorting(sorting)
        }
        if self.starsOnly {
            resaleContext.updateCurrencyFilter([.stars])
        }
        
        let link = self
        let collectionsApplied: Signal<Bool, NoError>
        if link.collections.isEmpty {
            collectionsApplied = .single(true)
        } else {
            collectionsApplied = marketCollections(context: context)
            |> filter { !$0.isEmpty }
            |> take(1)
            |> deliverOnMainQueue
            |> map { collections -> Bool in
                let limit = GiftMarketConfiguration(appConfiguration: context.currentAppConfiguration.with { $0 }).collectionsLimit
                let giftIds = collections.filter({ link.collections.contains(GiftMarketLink.normalizedName($0.title ?? "")) }).prefix(limit).map(\.id)
                if !giftIds.isEmpty {
                    resaleContext.updateGiftIds(giftIds.sorted())
                }
                return true
            }
        }
        
        guard !link.models.isEmpty || !link.backdrops.isEmpty || !link.symbols.isEmpty else {
            return collectionsApplied.startStrict()
        }
        // The attributes and their ids come with the list's first page.
        return (collectionsApplied
        |> mapToSignal { _ -> Signal<ResaleGiftsContext.State, NoError> in
            return resaleContext.state
        }
        |> filter { state in
            if case .loading = state.dataState {
                return false
            }
            return !state.attributes.isEmpty
        }
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { state in
            var attributes: [ResaleGiftsContext.Attribute] = []
            for attribute in state.attributes {
                switch attribute {
                case let .model(name, file, _, _):
                    if state.giftIds.count == 1, link.models.contains(GiftMarketLink.normalizedName(name)) {
                        attributes.append(.model(file.fileId.id))
                    }
                case let .backdrop(name, id, _, _, _, _, _):
                    if link.backdrops.contains(GiftMarketLink.normalizedName(name)) {
                        attributes.append(.backdrop(id))
                    }
                case let .pattern(name, file, _):
                    if link.symbols.contains(GiftMarketLink.normalizedName(name)) {
                        attributes.append(.pattern(file.fileId.id))
                    }
                default:
                    break
                }
            }
            if !attributes.isEmpty {
                resaleContext.updateFilterAttributes(attributes)
            }
        })
    }
}

/// The collections with lots on sale, the newest first. Keeps the store's list fresh while it is watched.
func marketCollections(context: AccountContext) -> Signal<[StarGift.Gift], NoError> {
    return Signal { subscriber in
        let disposables = DisposableSet()
        disposables.add(context.engine.payments.keepStarGiftsUpdated().startStrict())
        disposables.add((context.engine.payments.cachedStarGifts()
        |> map { gifts -> [StarGift.Gift] in
            return (gifts ?? []).compactMap { gift -> StarGift.Gift? in
                guard case let .generic(gift) = gift, let title = gift.title, !title.isEmpty, (gift.availability?.resale ?? 0) > 0 else {
                    return nil
                }
                return gift
            }.sorted(by: { $0.id > $1.id })
        }
        |> distinctUntilChanged).startStrict(next: { gifts in
            subscriber.putNext(gifts)
        }))
        return disposables
    }
}
