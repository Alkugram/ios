import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// Unique gifts that are not for sale, under the filters of the market (`payments.getUnlistedStarGifts`): either those
/// whose owners take offers or the others.
public final class UnlistedStarGiftsContext {
    public struct Filter: Equatable {
        /// Empty for all the collections.
        public var giftIds: [Int64]
        public var attributes: [ResaleGiftsContext.Attribute]
        public var number: Int32?
        
        public init(giftIds: [Int64], attributes: [ResaleGiftsContext.Attribute], number: Int32?) {
            self.giftIds = giftIds
            self.attributes = attributes
            self.number = number
        }
        
        /// The market's own filters. This request has no text query: a number is the gift's number, a text picks the
        /// attributes whose names have it, of the kinds no filter is picked for, and the collections whose titles have
        /// it when none is picked (`collections`: the store's).
        public init(state: ResaleGiftsContext.State, collections: [(id: Int64, title: String)]) {
            let filtersModels = state.giftIds.count == 1
            var attributes = state.filterAttributes.filter { attribute in
                if case .model = attribute {
                    return filtersModels
                }
                return true
            }
            var giftIds = state.giftIds
            var number: Int32?
            if let query = state.query?.lowercased(), !query.isEmpty {
                let digits = (query.hasPrefix("#") ? String(query.dropFirst()) : query).replacingOccurrences(of: ",", with: "")
                if !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int32(digits) {
                    number = value
                } else {
                    var picksModels = filtersModels
                    var picksPatterns = true
                    var picksBackdrops = true
                    for attribute in attributes {
                        switch attribute {
                        case .model:
                            picksModels = false
                        case .pattern:
                            picksPatterns = false
                        case .backdrop:
                            picksBackdrops = false
                        }
                    }
                    for attribute in state.attributes {
                        switch attribute {
                        case let .model(name, file, _, _):
                            if picksModels && name.lowercased().contains(query) {
                                attributes.append(.model(file.fileId.id))
                            }
                        case let .pattern(name, file, _):
                            if picksPatterns && name.lowercased().contains(query) {
                                attributes.append(.pattern(file.fileId.id))
                            }
                        case let .backdrop(name, id, _, _, _, _, _):
                            if picksBackdrops && name.lowercased().contains(query) {
                                attributes.append(.backdrop(id))
                            }
                        default:
                            break
                        }
                    }
                    if giftIds.isEmpty {
                        giftIds = collections.filter({ $0.title.lowercased().contains(query) }).map(\.id)
                    }
                }
            }
            self.init(giftIds: giftIds, attributes: attributes, number: number)
        }
    }
    
    public struct State: Equatable {
        public var gifts: [StarGift.UniqueGift]
        public var isLoading: Bool
        public var canLoadMore: Bool
    }
    
    private let account: Account
    private let filter: Filter
    private let isOfferable: Bool
    
    private var nextOffset: String = ""
    private var currentState = State(gifts: [], isLoading: false, canLoadMore: true)
    private let statePromise: ValuePromise<State>
    public var state: Signal<State, NoError> {
        return self.statePromise.get()
    }
    private let disposable = MetaDisposable()
    
    /// Used on the main queue. Loads nothing until `loadMore`.
    public init(account: Account, filter: Filter, isOfferable: Bool) {
        self.account = account
        self.filter = filter
        self.isOfferable = isOfferable
        self.statePromise = ValuePromise(self.currentState, ignoreRepeated: true)
    }
    
    deinit {
        self.disposable.dispose()
    }
    
    public func loadMore() {
        guard !self.currentState.isLoading, self.currentState.canLoadMore else {
            return
        }
        self.currentState.isLoading = true
        self.statePromise.set(self.currentState)
        
        var flags: Int32 = 0
        if self.isOfferable {
            flags |= (1 << 0)
        }
        if !self.filter.attributes.isEmpty {
            flags |= (1 << 1)
        }
        if self.filter.number != nil {
            flags |= (1 << 2)
        }
        let postbox = self.account.postbox
        let accountPeerId = self.account.peerId
        let signal = self.account.network.request(Api.functions.payments.getUnlistedStarGifts(flags: flags, giftIds: self.filter.giftIds, attributes: self.filter.attributes.isEmpty ? nil : self.filter.attributes.map(\.apiAttributeId), giftNum: self.filter.number, offset: self.nextOffset, limit: 30))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.payments.UnlistedStarGifts?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<([StarGift.UniqueGift], String?), NoError> in
            // An error ends the list here: the sheet opened again asks anew.
            guard case let .unlistedStarGifts(data) = result else {
                return .single(([], nil))
            }
            return postbox.transaction { transaction -> ([StarGift.UniqueGift], String?) in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users))
                let gifts = data.gifts.compactMap { apiGift -> StarGift.UniqueGift? in
                    if case let .unique(gift) = StarGift(apiStarGift: apiGift) {
                        return gift
                    }
                    return nil
                }
                return (gifts, data.gifts.isEmpty ? nil : data.nextOffset)
            }
        }
        |> deliverOnMainQueue
        self.disposable.set(signal.start(next: { [weak self] gifts, nextOffset in
            guard let self else {
                return
            }
            let known = Set(self.currentState.gifts.map(\.slug))
            self.currentState.gifts.append(contentsOf: gifts.filter { !known.contains($0.slug) })
            self.currentState.isLoading = false
            self.currentState.canLoadMore = nextOffset.map { !$0.isEmpty && $0 != self.nextOffset } ?? false
            self.nextOffset = nextOffset ?? ""
            self.statePromise.set(self.currentState)
        }))
    }
}
