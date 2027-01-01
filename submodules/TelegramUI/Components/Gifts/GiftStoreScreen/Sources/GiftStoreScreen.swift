import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import ComponentFlow
import ViewControllerComponent
import MultilineTextComponent
import BalancedTextComponent
import BundleIconComponent
import Markdown
import TelegramStringFormatting
import PlainButtonComponent
import BlurredBackgroundComponent
import PremiumStarComponent
import TextFormat
import GiftItemComponent
import InAppPurchaseManager
import GiftViewScreen
import UndoUI
import ContextUI
import LottieComponent
import GiftLoadingShimmerView
import EdgeEffect
import GlassBackgroundComponent
import ContextUI

// Debug builds show the filters whatever the number of listings.
#if DEBUG
private let minimumCountToDisplayFilters = 0
#else
private let minimumCountToDisplayFilters = 18
#endif

/// What the market's search field takes under the navigation bar.
private let marketSearchHeight: CGFloat = 52.0

public final class GiftStoreContentComponent: Component {
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let safeInsets: UIEdgeInsets
    let statusBarHeight: CGFloat
    let navigationHeight: CGFloat
    let overNavigationContainer: UIView
    let peerId: EnginePeer.Id
    let gift: StarGift.Gift?
    let isMarket: Bool
    let isPlain: Bool
    let confirmPurchaseImmediately: Bool
    let starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?
    let scrollToTop: () -> Void
    let controller: () -> ViewController?
    let completion: ((StarGift.UniqueGift) -> Void)?
    
    public init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        theme: PresentationTheme,
        strings: PresentationStrings,
        dateTimeFormat: PresentationDateTimeFormat,
        safeInsets: UIEdgeInsets,
        statusBarHeight: CGFloat,
        navigationHeight: CGFloat,
        overNavigationContainer: UIView,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift?,
        isMarket: Bool = false,
        isPlain: Bool,
        confirmPurchaseImmediately: Bool,
        starsTopUpOptions: Signal<[StarsTopUpOption]?, NoError>?,
        scrollToTop: @escaping () -> Void,
        controller: @escaping () -> ViewController?,
        completion: ((StarGift.UniqueGift) -> Void)?
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.theme = theme
        self.strings = strings
        self.dateTimeFormat = dateTimeFormat
        self.safeInsets = safeInsets
        self.statusBarHeight = statusBarHeight
        self.navigationHeight = navigationHeight
        self.overNavigationContainer = overNavigationContainer
        self.peerId = peerId
        self.gift = gift
        self.isMarket = isMarket
        self.isPlain = isPlain
        self.confirmPurchaseImmediately = confirmPurchaseImmediately
        self.starsTopUpOptions = starsTopUpOptions
        self.scrollToTop = scrollToTop
        self.controller = controller
        self.completion = completion
    }

    public static func ==(lhs: GiftStoreContentComponent, rhs: GiftStoreContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.gift != rhs.gift {
            return false
        }
        if lhs.safeInsets != rhs.safeInsets {
            return false
        }
        if lhs.statusBarHeight != rhs.statusBarHeight {
            return false
        }
        if lhs.navigationHeight != rhs.navigationHeight {
            return false
        }
        return true
    }
    
    public final class View: UIView {
        private let loadingView = GiftLoadingShimmerView()
        private let emptyResultsAnimation = ComponentView<Empty>()
        private let emptyResultsTitle = ComponentView<Empty>()
        private let clearFilters = ComponentView<Empty>()
        
        private var giftItems: [AnyHashable: ComponentView<Empty>] = [:]
        private let filterSelector = ComponentView<Empty>()
        private let searchField = ComponentView<Empty>()
        private let unlistedNote = ComponentView<Empty>()
        private var unlistedNoteSize: CGSize?
        
        /// The collections with lots, for the filter, the title and the "of M listed" count. Only the market reads them.
        private(set) var collections: [StarGift.Gift] = []
        private var collectionsDisposable: Disposable?
        private var searchQuery = ""
        private var searchDisposable: Disposable?
        
        private var initialCount: Int32?
        private var showLoading = true
        
        private var selectedFilterId: AnyHashable?
        
        private var starGiftsDisposable: Disposable?
        fileprivate var starGiftsContext: ResaleGiftsContext?
        fileprivate var starGiftsState: ResaleGiftsContext.State?
        
        private var component: GiftStoreContentComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.loadingView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starGiftsDisposable?.dispose()
            self.collectionsDisposable?.dispose()
            self.searchDisposable?.dispose()
        }
        
        func endSearchEditing() {
            (self.searchField.view as? GiftMarketSearchFieldComponent.View)?.endEditing()
        }
        
        private func updateSearchQuery(_ query: String) {
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard self.searchQuery != query else {
                return
            }
            self.searchQuery = query
            self.searchDisposable?.dispose()
            self.searchDisposable = (Signal<Never, NoError>.complete()
            |> delay(query.isEmpty ? 0.0 : 0.25, queue: Queue.mainQueue())).startStrict(completed: { [weak self] in
                guard let self, let component = self.component else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateQuery(query)
                component.scrollToTop()
            })
        }
        
        /// Filters differ from those the screen opened with.
        private var hasActiveFilters: Bool {
            guard let component = self.component, let state = self.starGiftsState else {
                return false
            }
            if !state.filterAttributes.isEmpty {
                return true
            }
            return component.isMarket && (state.query != nil || state.giftIds != component.gift.map({ [$0.id] }) ?? [])
        }
        
        private func clearAllFilters() {
            guard let component = self.component else {
                return
            }
            self.showLoading = true
            if component.isMarket {
                self.searchDisposable?.dispose()
                self.searchQuery = ""
                (self.searchField.view as? GiftMarketSearchFieldComponent.View)?.clear()
                self.starGiftsContext?.updateQuery(nil)
                self.starGiftsContext?.updateGiftIds(component.gift.map({ [$0.id] }) ?? [])
            }
            self.starGiftsContext?.updateFilterAttributes([])
            component.scrollToTop()
        }
        
        private func displaysFilters(initialCount: Int32?) -> Bool {
            if self.component?.isMarket == true {
                return true
            }
            #if DEBUG
            // With no listings at all `initialCount` stays nil: the filters are shown then as well.
            return true
            #else
            return (initialCount ?? 0) >= minimumCountToDisplayFilters
            #endif
        }
        
        private var currentGifts: ([StarGift], Set<String>, Set<String>, Set<String>)?
        private var effectiveGifts: [StarGift]? {
            if let gifts = self.starGiftsState?.gifts {
                return gifts
            } else {
                return nil
            }
        }
        
        private var effectiveIsLoading: Bool {
            if self.starGiftsState?.gifts == nil || self.starGiftsState?.dataState == .loading {
                return true
            }
            return false
        }
        
        private var currentBounds: CGRect?
        private var contentHeight: CGFloat = 0.0
        public func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            guard let component = self.component else {
                return
            }
            self.currentBounds = bounds
                        
            let availableWidth = bounds.width
            let availableHeight = bounds.height
            
            var topInset = component.navigationHeight + 53.0
            if component.isMarket {
                topInset += marketSearchHeight
            } else if let initialCount = self.initialCount, initialCount < minimumCountToDisplayFilters {
                topInset = component.navigationHeight
            }
                        
            let visibleBounds = bounds.insetBy(dx: 0.0, dy: -10.0)
            if let starGifts = self.effectiveGifts {
                let sideInset: CGFloat = 16.0 + component.safeInsets.left
                // iPhone Duo: the right margin is the right side's own (the side strip), so the third column stays out of
                // the strip. With equal insets this is the old width.
                let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                
                let optionSpacing: CGFloat = 10.0
                let optionWidth = (availableWidth - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                
                var validIds: [AnyHashable] = []
                var itemFrame = CGRect(origin: CGPoint(x: sideInset, y: topInset + 9.0), size: starsOptionSize)
                
                let controller = component.controller
                
                for gift in starGifts {
                    guard case let .unique(uniqueGift) = gift else {
                        continue
                    }
                    var isVisible = false
                    if visibleBounds.intersects(itemFrame) {
                        isVisible = true
                    }
                    
                    if isVisible {
                        let itemId = AnyHashable(gift.id)
                        validIds.append(itemId)
                        
                        var itemTransition = transition
                        let visibleItem: ComponentView<Empty>
                        if let current = self.giftItems[itemId] {
                            visibleItem = current
                        } else {
                            visibleItem = ComponentView()
                            if !transition.animation.isImmediate {
                                itemTransition = .immediate
                            }
                            self.giftItems[itemId] = visibleItem
                        }
                        
                        var ribbon: GiftItemComponent.Ribbon?
                        var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                        for attribute in uniqueGift.attributes {
                            if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                                ribbonColor = .custom(outerColor, innerColor)
                                break
                            }
                        }
                        ribbon = GiftItemComponent.Ribbon(
                            text: "#\(uniqueGift.number)",
                            font: .monospaced,
                            color: ribbonColor
                        )
                                                
                        let priceString: String
                        if uniqueGift.resellAmounts?.contains(where: { $0.currency == .stars }) != true, let tonAmount = uniqueGift.resellAmounts?.first(where: { $0.currency == .ton }) {
                            // A Fragment lot may be priced in TON alone.
                            priceString = formatTonAmountText(tonAmount.amount.value, dateTimeFormat: component.dateTimeFormat, maxDecimalPositions: nil, formatString: component.strings.Currency_Grams)
                        } else {
                            priceString = "# \(presentationStringsFormattedNumber(Int32(uniqueGift.resellAmounts?.first(where: { $0.currency == .stars })?.amount.value ?? 0), component.dateTimeFormat.groupingSeparator))"
                        }
                        let subject: GiftItemComponent.Subject = .uniqueGift(
                            gift: uniqueGift,
                            price: priceString
                        )
                        let _ = visibleItem.update(
                            transition: itemTransition,
                            component: AnyComponent(
                                PlainButtonComponent(
                                    content: AnyComponent(
                                        GiftItemComponent(
                                            context: component.context,
                                            style: .glass,
                                            theme: component.theme,
                                            strings: component.strings,
                                            peer: nil,
                                            subject: subject,
                                            ribbon: ribbon
                                        )
                                    ),
                                    effectAlignment: .center,
                                    action: { [weak self] in
                                        guard let self, let component = self.component else {
                                            return
                                        }
                                        if component.confirmPurchaseImmediately, let starsTopUpOptions = component.starsTopUpOptions {
                                            buyStarGiftImpl(
                                                context: component.context,
                                                recipientPeerId: component.context.account.peerId,
                                                uniqueGift: uniqueGift,
                                                showAttributes: true,
                                                acceptedPrice: nil,
                                                skipConfirmation: false,
                                                starsTopUpOptions: starsTopUpOptions,
                                                buyGift: { [weak self] slug, peerId, price, hideName, text, entities in
                                                    return self?.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                },
                                                getController: controller,
                                                updateProgress: { _ in },
                                                updateIsBalanceVisible: { _ in },
                                                purchaseSentFromWallet: { [weak self] in
                                                    // Paid with Grams from the wallet, not through the context's
                                                    // buyStarGift: the lot leaves the list here.
                                                    self?.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                },
                                                completion: { [weak self] in
                                                    if let self, let component = self.component {
                                                        if uniqueGift.flags.contains(.isOnchainSale) {
                                                            // Bought from the wallet, not through the context's buyStarGift.
                                                            self.starGiftsContext?.removeStarGift(gift: .unique(uniqueGift))
                                                        }
                                                        component.completion?(uniqueGift)
                                                    }
                                                }
                                            )
                                        } else {
                                            if let controller = controller() {
                                                let mainController: ViewController
                                                if let controller = controller as? GiftStoreScreen,
                                                   let parentController = controller.parentController() {
                                                    mainController = parentController
                                                } else {
                                                    mainController = controller
                                                }
                                                
                                                let allSubjects: [GiftViewScreen.Subject] = (self.effectiveGifts ?? []).compactMap { gift in
                                                    if case let .unique(uniqueGift) = gift {
                                                        return .uniqueGift(uniqueGift, component.peerId)
                                                    }
                                                    return nil
                                                }
                                                let index = self.effectiveGifts?.firstIndex(where: { $0 == .unique(uniqueGift) }) ?? 0
                                                
                                                let giftController = GiftViewScreen(
                                                    context: component.context,
                                                    subject: .uniqueGift(uniqueGift, component.peerId),
                                                    allSubjects: allSubjects,
                                                    index: index,
                                                    allSubjectsUpdates: self.starGiftsContext.flatMap { starGiftsContext in
                                                        starGiftsContext.state
                                                        |> map { state -> [GiftViewScreen.Subject] in
                                                            return state.gifts.compactMap { gift in
                                                                if case let .unique(uniqueGift) = gift {
                                                                    return .uniqueGift(uniqueGift, component.peerId)
                                                                }
                                                                return nil
                                                            }
                                                        }
                                                    },
                                                    loadMoreSubjects: { [weak self] in
                                                        self?.starGiftsContext?.loadMore()
                                                    },
                                                    buyGift: { slug, peerId, price, hideName, text, entities in
                                                        return self.starGiftsContext?.buyStarGift(slug: slug, peerId: peerId, price: price, hideName: hideName, text: text, entities: entities) ?? .complete()
                                                    },
                                                    updateResellStars: { _, price in
                                                        return self.starGiftsContext?.updateStarGiftResellPrice(slug: uniqueGift.slug, price: price) ?? .complete()
                                                    }
                                                )
                                                giftController.allowsSendingAsGift = component.isMarket && component.peerId == component.context.account.peerId
                                                // Bought from the wallet, not through the context's buyStarGift: the lot
                                                // leaves the list here (the page swipes between gifts, so the one bought
                                                // is the one reported).
                                                giftController.onchainPurchaseSent = { [weak self] boughtGift in
                                                    guard let self else {
                                                        return
                                                    }
                                                    // The list's own copy, by slug: the page may hold a refreshed one, and
                                                    // the context removes by equality.
                                                    let listedGift = self.effectiveGifts?.first(where: { gift in
                                                        if case let .unique(uniqueGift) = gift {
                                                            return uniqueGift.slug == boughtGift.slug
                                                        }
                                                        return false
                                                    })
                                                    self.starGiftsContext?.removeStarGift(gift: listedGift ?? .unique(boughtGift))
                                                }
                                                mainController.push(giftController)
                                            }
                                        }
                                    },
                                    animateAlpha: false
                                )
                            ),
                            environment: {
                            },
                            containerSize: starsOptionSize
                        )
                        if let itemView = visibleItem.view {
                            if itemView.superview == nil {
                                if let _ = self.loadingView.superview {
                                    self.insertSubview(itemView, belowSubview: self.loadingView)
                                } else {
                                    self.addSubview(itemView)
                                }
                            }
                            itemTransition.setFrame(view: itemView, frame: itemFrame)
                        }
                    }
                    itemFrame.origin.x += itemFrame.width + optionSpacing
                    if itemFrame.maxX > availableWidth {
                        itemFrame.origin.x = sideInset
                        itemFrame.origin.y += starsOptionSize.height + optionSpacing
                    }
                }
                
                var removeIds: [AnyHashable] = []
                for (id, item) in self.giftItems {
                    if !validIds.contains(id) {
                        removeIds.append(id)
                        if let itemView = item.view {
                            if !transition.animation.isImmediate {
                                itemView.layer.animateScale(from: 1.0, to: 0.01, duration: 0.25, removeOnCompletion: false)
                                itemView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                                    itemView.removeFromSuperview()
                                })
                            } else {
                                itemView.removeFromSuperview()
                            }
                        }
                    }
                }
                for id in removeIds {
                    self.giftItems.removeValue(forKey: id)
                }
            }
            
            let fadeTransition = ComponentTransition.easeInOut(duration: 0.25)
            let emptyResultsActionSize = self.clearFilters.update(
                transition: .immediate,
                component: AnyComponent(
                    PlainButtonComponent(
                        content: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: component.strings.Gift_Store_ClearFilters, font: Font.regular(17.0), textColor: component.theme.list.itemAccentColor)),
                                horizontalAlignment: .center,
                                maximumNumberOfLines: 0
                            )
                        ),
                        effectAlignment: .center,
                        action: { [weak self] in
                            self?.clearAllFilters()
                        },
                        animateScale: false
                    )
                ),
                environment: {},
                containerSize: CGSize(width: availableWidth - 44.0 * 2.0, height: 100.0)
            )
            
            let showClearFilters = self.hasActiveFilters
            let unlistedNoteSize = self.unlistedNoteSize
            var unlistedNoteFrame = CGRect(
                origin: CGPoint(
                    x: floorToScreenPixels((availableWidth - (unlistedNoteSize?.width ?? 0.0)) / 2.0),
                    y: self.contentHeight - component.safeInsets.bottom - (showClearFilters ? 78.0 : 28.0) - (unlistedNoteSize?.height ?? 0.0)
                ),
                size: unlistedNoteSize ?? CGSize()
            )
            var showsUnlistedNote = unlistedNoteSize != nil && self.starGiftsState?.dataState != .loading
            if case let .ready(canLoadMore, _) = self.starGiftsState?.dataState, canLoadMore, self.effectiveGifts?.isEmpty == false {
                showsUnlistedNote = false
            }
            
            let bottomInset: CGFloat = component.safeInsets.bottom
            
            var emptyResultsActionFrame = CGRect(
                origin: CGPoint(
                    x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0),
                    y: max(self.contentHeight - 70.0, availableHeight - bottomInset - emptyResultsActionSize.height - 16.0)
                ),
                size: emptyResultsActionSize
            )
            
            if let effectiveGifts = self.effectiveGifts, effectiveGifts.isEmpty && self.starGiftsState?.dataState != .loading {
                let emptyAnimationHeight = 148.0
                let visibleHeight = availableHeight
                let emptyAnimationSpacing: CGFloat = 20.0
                let emptyTextSpacing: CGFloat = 18.0
                                                                
                let emptyResultsTitleSize = self.emptyResultsTitle.update(
                    transition: .immediate,
                    component: AnyComponent(
                        MultilineTextComponent(
                            text: .plain(NSAttributedString(string: component.strings.Gift_Store_EmptyResults, font: Font.semibold(17.0), textColor: component.theme.list.itemPrimaryTextColor)),
                            horizontalAlignment: .center
                        )
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableWidth, height: 100.0)
                )
               
                let emptyResultsAnimationSize = self.emptyResultsAnimation.update(
                    transition: .immediate,
                    component: AnyComponent(LottieComponent(
                        content: LottieComponent.AppBundleContent(name: "ChatListNoResults")
                    )),
                    environment: {},
                    containerSize: CGSize(width: emptyAnimationHeight, height: emptyAnimationHeight)
                )
      
                let unlistedHeight = unlistedNoteSize.map { $0.height + 8.0 } ?? 0.0
                let emptyTotalHeight = emptyAnimationHeight + emptyAnimationSpacing + emptyResultsTitleSize.height + unlistedHeight + emptyResultsActionSize.height + emptyTextSpacing
                let emptyAnimationY = topInset + floorToScreenPixels((visibleHeight - topInset - bottomInset - emptyTotalHeight) / 2.0)
                
                let emptyResultsAnimationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsAnimationSize.width) / 2.0), y: emptyAnimationY), size: emptyResultsAnimationSize)
                
                let emptyResultsTitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsTitleSize.width) / 2.0), y: emptyResultsAnimationFrame.maxY + emptyAnimationSpacing), size: emptyResultsTitleSize)
                
                emptyResultsActionFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableWidth - emptyResultsActionSize.width) / 2.0), y: emptyResultsTitleFrame.maxY + unlistedHeight + emptyTextSpacing), size: emptyResultsActionSize)
                unlistedNoteFrame.origin.y = emptyResultsTitleFrame.maxY + 8.0
                
                if let view = self.emptyResultsAnimation.view as? LottieComponent.View {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                        view.playOnce()
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsAnimationFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsAnimationFrame.center)
                }
                if let view = self.emptyResultsTitle.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsTitleFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsTitleFrame.center)
                }
            } else {
                if let view = self.emptyResultsAnimation.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
                if let view = self.emptyResultsTitle.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            if let view = self.unlistedNote.view {
                if showsUnlistedNote {
                    if view.superview == nil {
                        view.alpha = 0.0
                        self.addSubview(view)
                    }
                    fadeTransition.setAlpha(view: view, alpha: 1.0)
                    view.bounds = CGRect(origin: .zero, size: unlistedNoteFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: unlistedNoteFrame.center)
                } else if view.superview != nil {
                    view.removeFromSuperview()
                }
            }
            
            if showClearFilters {
                if let view = self.clearFilters.view {
                    if view.superview == nil {
                        view.alpha = 0.0
                        fadeTransition.setAlpha(view: view, alpha: 1.0)
                        self.addSubview(view)
                    }
                    view.bounds = CGRect(origin: .zero, size: emptyResultsActionFrame.size)
                    ComponentTransition.immediate.setPosition(view: view, position: emptyResultsActionFrame.center)
                    
                    view.alpha = self.starGiftsState?.attributes.isEmpty == true ? 0.0 : 1.0
                }
            } else {
                if let view = self.clearFilters.view {
                    fadeTransition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                        view.removeFromSuperview()
                    })
                }
            }
            
            let bottomContentOffset = max(0.0, self.contentHeight - bounds.origin.y - bounds.height)
            if interactive, bottomContentOffset < 800.0 {
                self.starGiftsContext?.loadMore()
            }
        }
        
        func updateCurrencyFilter(_ currencyFilter: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            self.showLoading = true
            component.resaleGiftsContext.updateCurrencyFilter(currencyFilter)
            component.scrollToTop()
        }
        
        /// Toggles one listing category. The request names every checked category: Stars and TON together are not the
        /// same as the empty filter, which leaves out the on-chain fixed sales held in wallets (`ton_only` brings them).
        func toggleCurrencyFilter(_ item: ResaleGiftsContext.CurrencyFilter) {
            guard let component = self.component else {
                return
            }
            var filter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            if filter.contains(item) {
                filter.remove(item)
            } else {
                filter.insert(item)
            }
            // The empty filter would bring back Stars and TON listings, hidden ones included: the last checked
            // category stays checked.
            if filter.isEmpty {
                return
            }
            self.updateCurrencyFilter(filter)
        }
        
        func openSortContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = component.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            
            var items: [ContextMenuItem] = []
            let priceItems: [(String, ResaleGiftsContext.Sorting)] = component.isMarket ? [
                (presentationData.strings.Gift_Market_SortPriceAscending, .value),
                (presentationData.strings.Gift_Market_SortPriceDescending, .valueDescending)
            ] : [(presentationData.strings.Gift_Store_SortByPrice, .value)]
            for (title, sorting) in priceItems {
                items.append(.action(ContextMenuActionItem(text: title, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortValue"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] _, f in
                    f(.default)
                    guard let self else {
                        return
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateSorting(sorting)
                    component.scrollToTop()
                })))
            }
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByDate, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortDate"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.date)
                component.scrollToTop()
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Gift_Store_SortByNumber, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SortNumber"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                guard let self else {
                    return
                }
                self.showLoading = true
                self.starGiftsContext?.updateSorting(.number)
                component.scrollToTop()
            })))
            
            items.append(.separator)
            let displayedFilter = displayedCurrencyFilter(component.resaleGiftsContext.currentState?.currencyFilter ?? [])
            let offeredFilter = offeredResaleCurrencyFilter(context: component.context, forCrafting: component.resaleGiftsContext.forCrafting, peerId: component.peerId)
            let filterItems: [(ResaleGiftsContext.CurrencyFilter, String)] = [
                (.stars, presentationData.strings.Gift_Store_Filter_Stars),
                (.ton, presentationData.strings.Gift_Store_Filter_Ton),
                (.fragment, presentationData.strings.Gift_Store_Filter_Fragment)
            ].filter { offeredFilter.contains($0.0) }
            for (item, title) in filterItems {
                let isChecked = displayedFilter.contains(item)
                items.append(.action(ContextMenuActionItem(text: title, icon: { theme in
                    return isChecked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage()
                }, action: { [weak self] _, f in
                    f(.default)
                    self?.toggleCurrencyFilter(item)
                })))
            }
            
            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        private func openCollectionsFilter() {
            guard let component = self.component, let controller = component.controller() else {
                return
            }
            self.endSearchEditing()
            let strings = component.strings
            let configuration = GiftMarketConfiguration(appConfiguration: component.context.currentAppConfiguration.with { $0 })
            let items = marketCollections(context: component.context)
            |> map { collections -> [GiftMarketFilterItem] in
                return collections.map { gift in
                    return GiftMarketFilterItem(id: .collection(gift.id), icon: .file(gift.file), title: gift.title ?? "", count: gift.availability?.resale)
                }
            }
            controller.push(GiftMarketFilterScreen(
                context: component.context,
                title: strings.Gift_Market_Collections,
                searchPlaceholder: strings.Gift_Store_Search,
                emptyText: strings.Gift_Market_NoCollections,
                items: items,
                selectedIds: Set((self.starGiftsState?.giftIds ?? []).map { GiftMarketFilterItem.Id.collection($0) }),
                maximumCount: configuration.collectionsLimit,
                limitText: strings.Gift_Market_CollectionsLimit(Int32(clamping: configuration.collectionsLimit)),
                apply: { [weak self] ids in
                    guard let self, let component = self.component else {
                        return
                    }
                    let giftIds = ids.compactMap { id -> Int64? in
                        if case let .collection(giftId) = id {
                            return giftId
                        }
                        return nil
                    }.sorted()
                    guard giftIds != (self.starGiftsState?.giftIds ?? []).sorted() else {
                        return
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateGiftIds(giftIds)
                    component.scrollToTop()
                }
            ))
        }
        
        private enum AttributeKind {
            case model
            case backdrop
            case symbol
            
            func matches(_ attribute: ResaleGiftsContext.Attribute) -> Bool {
                switch (self, attribute) {
                case (.model, .model), (.backdrop, .backdrop), (.symbol, .pattern):
                    return true
                default:
                    return false
                }
            }
            
            func item(_ attribute: StarGift.UniqueGift.Attribute, counts: [ResaleGiftsContext.Attribute: Int32]) -> GiftMarketFilterItem? {
                let id: ResaleGiftsContext.Attribute
                let icon: GiftMarketFilterItem.Icon
                let title: String
                switch (self, attribute) {
                case let (.model, .model(name, file, _, _)):
                    id = .model(file.fileId.id)
                    icon = .file(file)
                    title = name
                case let (.backdrop, .backdrop(name, backdropId, innerColor, outerColor, _, _, _)):
                    id = .backdrop(backdropId)
                    icon = .gradient(inner: UInt32(bitPattern: innerColor), outer: UInt32(bitPattern: outerColor))
                    title = name
                case let (.symbol, .pattern(name, file, _)):
                    id = .pattern(file.fileId.id)
                    icon = .file(file)
                    title = name
                default:
                    return nil
                }
                return GiftMarketFilterItem(id: .attribute(id), icon: icon, title: title, count: counts[id].flatMap(Int64.init))
            }
        }
        
        private func openAttributesFilter(kind: AttributeKind) {
            guard let component = self.component, let controller = component.controller() else {
                return
            }
            self.endSearchEditing()
            let strings = component.strings
            
            if case .model = kind, self.starGiftsState?.giftIds.count != 1 {
                // The models of one collection only: the request takes no others.
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                controller.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: strings.Gift_Market_ModelNeedsSingleCollection, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return true }), in: .current)
                return
            }
            
            let title: String
            let searchPlaceholder: String
            let emptyText: String
            switch kind {
            case .model:
                title = strings.Gift_Store_Filter_Model
                searchPlaceholder = strings.Gift_Market_SearchModels
                emptyText = strings.Gift_Market_NoModels
            case .backdrop:
                title = strings.Gift_Store_Filter_Backdrop
                searchPlaceholder = strings.Gift_Market_SearchBackdrops
                emptyText = strings.Gift_Market_NoBackdrops
            case .symbol:
                title = strings.Gift_Store_Filter_Symbol
                searchPlaceholder = strings.Gift_Market_SearchSymbols
                emptyText = strings.Gift_Market_NoSymbols
            }
            let items = component.resaleGiftsContext.state
            |> map { state -> [GiftMarketFilterItem] in
                return state.attributes.compactMap({ kind.item($0, counts: state.attributeCount) }).sorted(by: { lhs, rhs in
                    if lhs.count != rhs.count {
                        return (lhs.count ?? 0) > (rhs.count ?? 0)
                    }
                    return lhs.title < rhs.title
                })
            }
            |> distinctUntilChanged
            controller.push(GiftMarketFilterScreen(
                context: component.context,
                title: title,
                searchPlaceholder: searchPlaceholder,
                emptyText: emptyText,
                items: items,
                selectedIds: Set((self.starGiftsState?.filterAttributes ?? []).filter(kind.matches).map { GiftMarketFilterItem.Id.attribute($0) }),
                apply: { [weak self] ids in
                    guard let self, let component = self.component else {
                        return
                    }
                    let current = self.starGiftsState?.filterAttributes ?? []
                    let picked = ids.compactMap { id -> ResaleGiftsContext.Attribute? in
                        if case let .attribute(attribute) = id {
                            return attribute
                        }
                        return nil
                    }
                    guard Set(picked) != Set(current.filter(kind.matches)) else {
                        return
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(current.filter({ !kind.matches($0) }) + picked)
                    component.scrollToTop()
                }
            ))
        }
        
        private func openUnlisted() {
            guard let component = self.component, let state = self.starGiftsState, let controller = component.controller() else {
                return
            }
            self.endSearchEditing()
            let filter = UnlistedStarGiftsContext.Filter(state: state, collections: self.collections.map { ($0.id, $0.title ?? "") })
            controller.push(UnlistedGiftsScreen(context: component.context, filter: filter, openGift: { [weak controller] gift in
                (controller?.navigationController as? NavigationController)?.pushViewController(GiftViewScreen(context: component.context, subject: .uniqueGift(gift, nil)))
            }))
        }
        
        func openModelContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
                        
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let modelAttributes = attributes.filter { attribute in
                if case let .model(_, _, _, crafted) = attribute {
                    if component.resaleGiftsContext.forCrafting && crafted {
                        return false
                    }
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .model(_, lhsFile, _, _) = lhs, case let .model(_, rhsFile, _, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.model(lhsFile.fileId.id)], let rhsCount = self.starGiftsState?.attributeCount[.model(rhsFile.fileId.id)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedModelAttributes = currentFilterAttributes.filter { attribute in
                if case .model = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if modelAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: modelAttributes,
                selectedAttributes: selectedModelAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .model = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedModelAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .model = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func openBackdropContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let backdropAttributes = attributes.filter { attribute in
                if case .backdrop = attribute {
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .backdrop(_, lhsId, _, _, _, _, _) = lhs, case let .backdrop(_, rhsId, _, _, _, _, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.backdrop(lhsId)], let rhsCount = self.starGiftsState?.attributeCount[.backdrop(rhsId)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedBackdropAttributes = currentFilterAttributes.filter { attribute in
                if case .backdrop = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if backdropAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: backdropAttributes,
                selectedAttributes: selectedBackdropAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .backdrop = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedBackdropAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .backdrop = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func openSymbolContextMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.component?.controller(), !self.effectiveIsLoading else {
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let searchQueryPromise = ValuePromise<String>("")
            
            let attributes = self.starGiftsState?.attributes ?? []
            let patternAttributes = attributes.filter { attribute in
                if case .pattern = attribute {
                    return true
                } else {
                    return false
                }
            }.sorted(by: { lhs, rhs in
                if case let .pattern(_, lhsFile, _) = lhs, case let .pattern(_, rhsFile, _) = rhs, let lhsCount = self.starGiftsState?.attributeCount[.pattern(lhsFile.fileId.id)], let rhsCount = self.starGiftsState?.attributeCount[.pattern(rhsFile.fileId.id)] {
                    return lhsCount > rhsCount
                } else {
                    return false
                }
            })
            
            let currentFilterAttributes = self.starGiftsState?.filterAttributes ?? []
            let selectedPatternAttributes = currentFilterAttributes.filter { attribute in
                if case .pattern = attribute {
                    return true
                } else {
                    return false
                }
            }
            
            var items: [ContextMenuItem] = []
            if patternAttributes.count >= 8 {
                items.append(.custom(SearchContextItem(
                    context: component.context,
                    placeholder: presentationData.strings.Gift_Store_Search,
                    value: "",
                    valueChanged: { value in
                        searchQueryPromise.set(value)
                    }
                ), false))
                items.append(.separator)
            }
            items.append(.custom(GiftAttributeListContextItem(
                context: component.context,
                attributes: patternAttributes,
                selectedAttributes: selectedPatternAttributes,
                attributeCount: self.starGiftsState?.attributeCount ?? [:],
                searchQuery: searchQueryPromise.get(),
                attributeSelected: { [weak self] attribute, exclusive in
                    guard let self else {
                        return
                    }
                    var updatedFilterAttributes: [ResaleGiftsContext.Attribute]
                    if exclusive {
                        updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                            if case .pattern = attribute {
                                return false
                            }
                            return true
                        }
                        updatedFilterAttributes.append(attribute)
                    } else {
                        updatedFilterAttributes = currentFilterAttributes
                        if selectedPatternAttributes.contains(attribute) {
                            updatedFilterAttributes.removeAll(where: { $0 == attribute })
                        } else {
                            updatedFilterAttributes.append(attribute)
                        }
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                },
                selectAll: { [weak self] in
                    guard let self else {
                        return
                    }
                    let updatedFilterAttributes = currentFilterAttributes.filter { attribute in
                        if case .pattern = attribute {
                            return false
                        }
                        return true
                    }
                    self.showLoading = true
                    self.starGiftsContext?.updateFilterAttributes(updatedFilterAttributes)
                    component.scrollToTop()
                }
            ), false))
            
            let contextController = makeContextController(
                context: component.context,
                presentationData: presentationData,
                source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)),
                items: .single(ContextController.Items(content: .list(items))),
                gesture: nil
            )
            contextController.dismissed = { [weak self] in
                guard let self else {
                    return
                }
                self.selectedFilterId = nil
                self.state?.updated()
            }
            controller.presentInGlobalOverlay(contextController)
        }
        
        func update(component: GiftStoreContentComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            self.state = state
            
            if self.component == nil {
                self.starGiftsContext = component.resaleGiftsContext
                self.starGiftsDisposable = (self.starGiftsContext!.state
                |> deliverOnMainQueue).start(next: { [weak self] state in
                    guard let self else {
                        return
                    }
                    let previousFilterAttributes = self.starGiftsState?.filterAttributes
                    let previousSorting = self.starGiftsState?.sorting
                    let previousDataState = self.starGiftsState?.dataState
                    let previousItems = self.starGiftsState?.gifts
                    self.starGiftsState = state
                    
                    // Loading the next page keeps the list on screen, so no shimmer. A currency filter change goes
                    // straight to `.loading` too, from a state that still has an offset, but with the list emptied.
                    if case .loading = state.dataState, case let .ready(_, nextOffset) = previousDataState, nextOffset != nil, !state.gifts.isEmpty {
                        self.showLoading = false
                    }
                    
                    var transition: ComponentTransition = .immediate
                    if let previousFilterAttributes, previousFilterAttributes != state.filterAttributes {
                        transition = .easeInOut(duration: 0.25)
                    } else if let previousSorting, previousSorting != state.sorting {
                        transition = .easeInOut(duration: 0.25)
                    }
                    
                    if previousItems?.isEmpty == true, case .loading = previousDataState, component.confirmPurchaseImmediately {
                        transition = .spring(duration: 0.3)
                    }
                    
                    if !self.isUpdating {
                        self.state?.updated(transition: transition)
                    }
                })
                if component.isMarket {
                    self.collectionsDisposable = (marketCollections(context: component.context)
                    |> deliverOnMainQueue).startStrict(next: { [weak self] collections in
                        guard let self, self.collections != collections else {
                            return
                        }
                        self.collections = collections
                        if !self.isUpdating {
                            self.state?.updated(transition: .immediate)
                        }
                    })
                }
            }
            self.component = component
            
            if let count = self.starGiftsState?.count, count > 0 {
                if self.initialCount == nil {
                    self.initialCount = count
                }
            }
            
            let isLoading = self.effectiveIsLoading
            if case let .ready(loadMore, nextOffset) = self.starGiftsState?.dataState {
                if loadMore && nextOffset == nil {
                } else {
                    self.showLoading = false
                }
            }
            
            let theme = component.theme
            let strings = component.strings
                                    
            let bottomContentInset: CGFloat = 56.0
            let sideInset: CGFloat = 16.0 + component.safeInsets.left
            // iPhone Duo: the right side's own margin (the side strip), matching `updateScrolling`.
            let rightSideInset: CGFloat = 16.0 + component.safeInsets.right
                        
            var contentHeight: CGFloat = 0.0
            contentHeight += component.navigationHeight
            
            var topInset: CGFloat = 0.0
            if component.statusBarHeight > 0.0 {
                topInset = component.statusBarHeight - 6.0
            }
            
            let optionSpacing: CGFloat = 10.0
            let optionWidth = (availableSize.width - sideInset - rightSideInset - optionSpacing * 2.0) / 3.0
                         
            var sortingTitle = strings.Gift_Store_Sort_Date
            var sortingIcon: String = "GiftFilterDate"
            var sortingIndex: Int = 0
            if let sorting = self.starGiftsState?.sorting {
                switch sorting {
                case .value, .valueDescending:
                    sortingTitle = component.strings.Gift_Store_Sort_Price
                    sortingIcon = "GiftFilterPrice"
                    sortingIndex = 0
                case .date:
                    sortingTitle = component.strings.Gift_Store_Sort_Date
                    sortingIcon = "GiftFilterDate"
                    sortingIndex = 1
                case .number:
                    sortingTitle = component.strings.Gift_Store_Sort_Number
                    sortingIcon = "GiftFilterNumber"
                    sortingIndex = 2
                }
            }
            
            enum FilterItemId: Int32 {
                case sort
                case collections
                case model
                case backdrop
                case symbol
            }
            
            var filterItems: [FilterSelectorComponent.Item] = []
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.sort),
                index: sortingIndex,
                iconName: sortingIcon,
                title: sortingTitle,
                action: { [weak self] view in
                    if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.sort)
                        self.openSortContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            
            if component.isMarket {
                let giftIds = self.starGiftsState?.giftIds ?? component.gift.map({ [$0.id] }) ?? []
                var collectionsTitle = strings.Gift_Market_Collections
                if giftIds.count == 1, let title = self.collections.first(where: { $0.id == giftIds[0] })?.title ?? (component.gift?.id == giftIds[0] ? component.gift?.title : nil) {
                    collectionsTitle = title
                } else if !giftIds.isEmpty {
                    collectionsTitle = strings.Gift_Market_CollectionsCount(Int32(giftIds.count))
                }
                filterItems.append(FilterSelectorComponent.Item(
                    id: AnyHashable(FilterItemId.collections),
                    index: giftIds.count,
                    title: collectionsTitle,
                    action: { [weak self] _ in
                        self?.openCollectionsFilter()
                    }
                ))
            }
            
            var modelTitle = component.strings.Gift_Store_Filter_Model
            var backdropTitle = component.strings.Gift_Store_Filter_Backdrop
            var symbolTitle = component.strings.Gift_Store_Filter_Symbol
            var modelCount: Int32 = 0
            var backdropCount: Int32 = 0
            var symbolCount: Int32 = 0
            if let filterAttributes = self.starGiftsState?.filterAttributes {
                for attribute in filterAttributes {
                    switch attribute {
                    case .model:
                        modelCount += 1
                    case .backdrop:
                        backdropCount += 1
                    case .pattern:
                        symbolCount += 1
                    }
                }
                
                if modelCount > 0 {
                    modelTitle = component.strings.Gift_Store_Filter_Selected_Model(modelCount)
                }
                if backdropCount > 0 {
                    backdropTitle = component.strings.Gift_Store_Filter_Selected_Backdrop(backdropCount)
                }
                if symbolCount > 0 {
                    symbolTitle = component.strings.Gift_Store_Filter_Selected_Symbol(symbolCount)
                }
            }
            
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.model),
                index: Int(modelCount),
                title: modelTitle,
                action: { [weak self] view in
                    if let self, self.component?.isMarket == true {
                        self.openAttributesFilter(kind: .model)
                    } else if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.model)
                        self.openModelContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.backdrop),
                index: Int(backdropCount),
                title: backdropTitle,
                action: { [weak self] view in
                    if let self, self.component?.isMarket == true {
                        self.openAttributesFilter(kind: .backdrop)
                    } else if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.backdrop)
                        self.openBackdropContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
            filterItems.append(FilterSelectorComponent.Item(
                id: AnyHashable(FilterItemId.symbol),
                index: Int(symbolCount),
                title: symbolTitle,
                action: { [weak self] view in
                    if let self, self.component?.isMarket == true {
                        self.openAttributesFilter(kind: .symbol)
                    } else if let self, !self.effectiveIsLoading {
                        self.selectedFilterId = AnyHashable(FilterItemId.symbol)
                        self.openSymbolContextMenu(sourceView: view)
                        self.state?.updated()
                    }
                }
            ))
                        
            let loadingTransition: ComponentTransition = .easeInOut(duration: 0.25)
            
            var showingFilters = false
            let filterSize = self.filterSelector.update(
                transition: transition,
                component: AnyComponent(FilterSelectorComponent(
                    context: component.context,
                    theme: theme,
                    items: filterItems,
                    selectedItemId: self.selectedFilterId
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - 10.0 * 2.0, height: 50.0)
            )
            if let filterSelectorView = self.filterSelector.view {
                if filterSelectorView.superview == nil {
                    filterSelectorView.alpha = 0.0
                    component.overNavigationContainer.addSubview(filterSelectorView)
                }
                transition.setFrame(view: filterSelectorView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - filterSize.width) / 2.0), y: topInset + 60.0 + 18.0 + (component.isMarket ? marketSearchHeight : 0.0)), size: filterSize))
                
                if self.displaysFilters(initialCount: self.initialCount) {
                    loadingTransition.setAlpha(view: filterSelectorView, alpha: 1.0)
                    showingFilters = true
                }
            }
            
            if component.isMarket {
                let searchSize = self.searchField.update(
                    transition: transition,
                    component: AnyComponent(GiftMarketSearchFieldComponent(
                        theme: theme,
                        placeholder: strings.Gift_Market_Search,
                        clearTitle: strings.WebSearch_RecentSectionClear,
                        style: .glass,
                        updated: { [weak self] query in
                            self?.updateSearchQuery(query)
                        }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - sideInset - rightSideInset, height: 44.0)
                )
                if let searchView = self.searchField.view {
                    if searchView.superview == nil {
                        component.overNavigationContainer.addSubview(searchView)
                    }
                    transition.setFrame(view: searchView, frame: CGRect(origin: CGPoint(x: sideInset, y: topInset + 60.0 + 14.0), size: searchSize))
                }
                contentHeight += marketSearchHeight
            }
            
            if let starGifts = self.starGiftsState?.gifts {
                let starsOptionSize = CGSize(width: optionWidth, height: 154.0)
                let optionSpacing: CGFloat = 10.0
                contentHeight += ceil(CGFloat(starGifts.count) / 3.0) * (starsOptionSize.height + optionSpacing)
                contentHeight += -optionSpacing + 66.0
            }
            
            if component.isMarket, let state = self.starGiftsState, state.unlistedCount > 0 {
                let countText = state.gifts.isEmpty ? strings.Gift_Market_UnlistedOnly(state.unlistedCount) : strings.Gift_Market_UnlistedMore(state.unlistedCount)
                let noteText = NSMutableAttributedString(string: countText + " ", font: Font.regular(14.0), textColor: theme.list.freeTextColor)
                noteText.append(NSAttributedString(string: strings.Gift_Market_UnlistedView, font: Font.regular(14.0), textColor: theme.list.itemAccentColor))
                if let range = noteText.string.range(of: ">", options: .backwards), let chevron = generateTintedImage(image: UIImage(bundleImageName: "Item List/InlineTextRightArrow"), color: theme.list.itemAccentColor) {
                    noteText.addAttribute(.attachment, value: chevron, range: NSRange(range, in: noteText.string))
                }
                let noteSize = self.unlistedNote.update(
                    transition: .immediate,
                    component: AnyComponent(PlainButtonComponent(
                        content: AnyComponent(MultilineTextComponent(
                            text: .plain(noteText),
                            horizontalAlignment: .center,
                            maximumNumberOfLines: 0,
                            lineSpacing: 0.1
                        )),
                        effectAlignment: .center,
                        action: { [weak self] in
                            self?.openUnlisted()
                        },
                        animateScale: false
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - component.safeInsets.left - component.safeInsets.right - 64.0, height: 200.0)
                )
                self.unlistedNoteSize = noteSize
                contentHeight += noteSize.height + 16.0
            } else {
                self.unlistedNoteSize = nil
                self.unlistedNote.view?.removeFromSuperview()
            }
            
            contentHeight += bottomContentInset
            contentHeight += component.safeInsets.bottom
            
            self.contentHeight = contentHeight
                        
            self.updateScrolling(bounds: self.currentBounds ?? .zero, transition: transition)
                        
            let loadingSize = CGSize(width: availableSize.width, height: min(1000.0, availableSize.height))
            if isLoading && self.showLoading {
                self.loadingView.update(size: loadingSize, theme: component.theme, showFilters: !showingFilters, isPlain: component.isPlain, transition: .immediate)
                loadingTransition.setAlpha(view: self.loadingView, alpha: 1.0)
            } else {
                loadingTransition.setAlpha(view: self.loadingView, alpha: 0.0)
            }
            transition.setFrame(view: self.loadingView, frame: CGRect(origin: CGPoint(x: 0.0, y: component.navigationHeight + 10.0 + (component.isMarket ? marketSearchHeight : 0.0)), size: loadingSize))
                
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }
    
    public func makeView() -> View {
        return View()
    }
            
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

final class GiftStoreScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let resaleGiftsContext: ResaleGiftsContext
    let overNavigationContainer: UIView
    let peerId: EnginePeer.Id
    let gift: StarGift.Gift?
    
    init(
        context: AccountContext,
        resaleGiftsContext: ResaleGiftsContext,
        overNavigationContainer: UIView,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift?
    ) {
        self.context = context
        self.resaleGiftsContext = resaleGiftsContext
        self.overNavigationContainer = overNavigationContainer
        self.peerId = peerId
        self.gift = gift
    }

    static func ==(lhs: GiftStoreScreenComponent, rhs: GiftStoreScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.gift != rhs.gift {
            return false
        }
        return true
    }
    
    private final class ScrollView: UIScrollView {
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }
     
    final class View: UIView, UIScrollViewDelegate {
        private let scrollView: ScrollView
        
        private let edgeEffectView: EdgeEffectView
        
        private let balance = ComponentView<Empty>()
        private let balanceBackgroundView: GlassContextExtractableContainer
        
        private let title = ComponentView<Empty>()
        private let subtitle = ComponentView<Empty>()
        private let content = ComponentView<Empty>()
        private let starsFilter = ComponentView<Empty>()
                
        private var starsStateDisposable: Disposable?
        /// The Grams balance the corner button shows (`giftGramsBalance`): the wallet plus the Gram earnings available to withdraw.
        private var gramsBalance: Int64?
        
        private var initialCount: Int32?
        
        private var component: GiftStoreScreenComponent?
        private(set) weak var state: EmptyComponentState?
        private var environment: EnvironmentType?
        private var isUpdating: Bool = false
        
        override init(frame: CGRect) {
            self.balanceBackgroundView = GlassContextExtractableContainer()
            self.balanceBackgroundView.morphsIntoContextMenu = true
            
            self.scrollView = ScrollView()
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.alwaysBounceVertical = true
                        
            self.edgeEffectView = EdgeEffectView()
            
            super.init(frame: frame)
            
            self.scrollView.delegate = self
            self.addSubview(self.scrollView)
            
            self.addSubview(self.edgeEffectView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.starsStateDisposable?.dispose()
        }

        func scrollToTop() {
            self.scrollView.setContentOffset(CGPoint(), animated: true)
        }
        
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            (self.content.view as? GiftStoreContentComponent.View)?.endSearchEditing()
        }
        
        var starsFilterIsHidden = false
        
        var nextScrollTransition: ComponentTransition?
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            self.updateScrolling(bounds: scrollView.bounds, interactive: !self.isUpdating, transition: self.nextScrollTransition ?? .immediate)
        }
        
        private func updateScrolling(bounds: CGRect, interactive: Bool = false, transition: ComponentTransition) {
            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                contentView.updateScrolling(bounds: bounds, interactive: interactive, transition: transition)
            }
            
            let starsFilterIsHidden = bounds.origin.y > 100.0
            if starsFilterIsHidden != self.starsFilterIsHidden {
                self.starsFilterIsHidden = starsFilterIsHidden
                self.updateStarsFilterFrame(transition: .spring(duration: 0.4))
            }
        }
        
        private var starsFilterLayout: (size: CGSize, containerSize: CGSize, bottomInset: CGFloat)?
        
        private func updateStarsFilterFrame(transition: ComponentTransition) {
            guard let layout = self.starsFilterLayout, let starsFilterView = self.starsFilter.view else {
                return
            }
            let starsFilterFrame = CGRect(origin: CGPoint(x: floor((layout.containerSize.width - layout.size.width) / 2.0), y: self.starsFilterIsHidden ? layout.containerSize.height + 64.0 : layout.containerSize.height - layout.size.height - layout.bottomInset - 16.0), size: layout.size)
            if starsFilterView.superview == nil {
                self.addSubview(starsFilterView)
            }
            transition.setFrame(view: starsFilterView, frame: starsFilterFrame)
        }
        
        func presentBalanceMenu() {
            guard let component = self.component, let starsContext = component.context.starsContext, let controller = self.environment?.controller() else {
                return
            }
            let tonBalance = self.gramsBalance ?? 0
            if tonBalance == 0 {
                let starsController = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                controller.push(starsController)
                return
            }
            
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                
            let sourceView = self.balanceBackgroundView
            
            let items: Signal<[ContextMenuItem], NoError> = combineLatest(
                queue: Queue.mainQueue(),
                starsContext.state,
                giftGramsBalance(context: component.context)
            )
            |> take(1)
            |> map { [weak self] starsState, tonBalance -> [ContextMenuItem] in
                let starsBalance = starsState?.balance ?? .zero
                
                var items: [ContextMenuItem] = []
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyStars,
                    textLayout: .secondLineWithValue(formatStarsAmountText(starsBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Stars"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeStarsTransactionsScreen(context: component.context, starsContext: starsContext)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                items.append(.action(ContextMenuActionItem(
                    text: presentationData.strings.Gift_Store_Balance_MyTon,
                    textLayout: .secondLineWithValue(formatTonAmountText(tonBalance, dateTimeFormat: presentationData.dateTimeFormat)),
                    icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Ton"), color: theme.contextMenu.primaryColor) },
                    action: { [weak self] _, f in
                        f(.dismissWithoutContent)
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            let controller = component.context.sharedContext.makeWalletScreen(context: component.context, opensCollectibles: false)
                            environment.controller()?.push(controller)
                        }
                    }
                )))
                
                return items
            }

            let contextController = makeContextController(presentationData: presentationData, source: .reference(GiftStoreReferenceContentSource(controller: controller, sourceView: sourceView)), items: items |> map { ContextController.Items(content: .list($0)) }, gesture: nil)
            controller.presentInGlobalOverlay(contextController)
        }
                
        func update(component: GiftStoreScreenComponent, availableSize: CGSize, state: State, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }
            
            let environment = environment[EnvironmentType.self].value
            let themeUpdated = self.environment?.theme !== environment.theme
            self.environment = environment
            self.state = state
            
            if self.component == nil {
                self.starsStateDisposable = (giftGramsBalance(context: component.context)
                |> deliverOnMainQueue).start(next: { [weak self] gramsBalance in
                    guard let self else {
                        return
                    }
                    self.gramsBalance = gramsBalance
                    if !self.isUpdating {
                        self.state?.updated()
                    }
                })
            }
            self.component = component
                        
            let theme = environment.theme
            let strings = environment.strings
            
            if themeUpdated {
                self.backgroundColor = environment.theme.list.blocksBackgroundColor
            }
                        
            let headerSideInset: CGFloat = 24.0 + environment.safeInsets.left
                        
            let topPanelHeight = environment.navigationHeight + 53.0 + marketSearchHeight
            
            let edgeEffectHeight: CGFloat = topPanelHeight + 8.0
            let edgeEffectFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: availableSize.width, height: edgeEffectHeight))
            transition.setFrame(view: self.edgeEffectView, frame: edgeEffectFrame)
            self.edgeEffectView.update(content: environment.theme.list.blocksBackgroundColor, blur: true, rect: edgeEffectFrame, edge: .top, edgeSize: min(30, edgeEffectFrame.height), transition: transition)
                              
            
            let balanceSize = self.balance.update(
                transition: .immediate,
                component: AnyComponent(
                    BalanceComponent(
                        context: component.context,
                        theme: environment.theme,
                        action: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.presentBalanceMenu()
                        }
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            let balanceFrame = CGRect(origin: .zero, size: balanceSize)
            if let balanceView = self.balance.view {
                if balanceView.superview == nil {
                    self.balanceBackgroundView.contentView.addSubview(balanceView)
                }
                balanceView.frame = balanceFrame

                let balanceBackgroundFrame = CGRect(origin: CGPoint(x: availableSize.width - environment.safeInsets.right - environment.navigationBarTrailingButtonsInset - 16.0 - balanceSize.width, y: environment.navigationHeight - 60.0 + 2.0 + floor((60.0 - 44.0) * 0.5)), size: balanceSize)
                
                transition.setFrame(view: self.balanceBackgroundView, frame: balanceBackgroundFrame)
                self.balanceBackgroundView.update(size: balanceBackgroundFrame.size, cornerRadius: balanceBackgroundFrame.height * 0.5, isDark: environment.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)
            }
            if self.balanceBackgroundView.superview == nil {
                component.overNavigationContainer.addSubview(self.balanceBackgroundView)
            }
            
            var topInset: CGFloat = 0.0
            if environment.statusBarHeight > 0.0 {
                topInset = environment.statusBarHeight - 6.0
            }
            
            let controller = environment.controller
            self.content.parentState = state
            let contentSize = self.content.update(
                transition: transition,
                component: AnyComponent(
                    GiftStoreContentComponent(
                        context: component.context,
                        resaleGiftsContext: component.resaleGiftsContext,
                        theme: theme,
                        strings: strings,
                        dateTimeFormat: environment.dateTimeFormat,
                        safeInsets: environment.safeInsets,
                        statusBarHeight: environment.statusBarHeight,
                        navigationHeight: environment.navigationHeight,
                        overNavigationContainer: component.overNavigationContainer,
                        peerId: component.peerId,
                        gift: component.gift,
                        isMarket: true,
                        isPlain: false,
                        confirmPurchaseImmediately: false,
                        starsTopUpOptions: nil,
                        scrollToTop: { [weak self] in
                            self?.scrollToTop()
                        },
                        controller: {
                            return controller()
                        },
                        completion: nil
                    )
                ),
                environment: {
                },
                containerSize: CGSize(width: availableSize.width, height: .greatestFiniteMagnitude)
            )
            let contentFrame = CGRect(origin: .zero, size: contentSize)
            if let contentView = self.content.view {
                if contentView.superview == nil {
                    self.scrollView.addSubview(contentView)
                }
                transition.setFrame(view: contentView, frame: contentFrame)
            }
            
            let contentView = self.content.view as? GiftStoreContentComponent.View
            let collections = contentView?.collections ?? []
            let giftIds = contentView?.starGiftsState?.giftIds ?? component.gift.map({ [$0.id] }) ?? []
            let titleText: String
            if giftIds.count == 1 {
                titleText = collections.first(where: { $0.id == giftIds[0] })?.title ?? (component.gift?.id == giftIds[0] ? component.gift?.title : nil) ?? strings.Gift_Market_Title
            } else if giftIds.isEmpty {
                titleText = strings.Gift_Market_Title
            } else {
                titleText = strings.Gift_Market_CollectionsCount(Int32(giftIds.count))
            }
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: titleText, font: Font.semibold(17.0), textColor: theme.rootController.navigationBar.primaryTextColor)),
                    horizontalAlignment: .center
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    component.overNavigationContainer.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - titleSize.width) / 2.0), y: topInset + 22.0), size: titleSize))
            }
                            

            let effectiveCount: Int32
            if let count = contentView?.starGiftsState?.count, count > 0 || self.initialCount != nil {
                if self.initialCount == nil {
                    self.initialCount = count
                }
                effectiveCount = Int32(count)
            } else if let gift = component.gift, giftIds == [gift.id], let resale = gift.availability?.resale {
                effectiveCount = Int32(clamping: resale)
            } else {
                effectiveCount = 0
            }
            
            let listedCount = collections.reduce(Int64(0), { result, gift in
                return giftIds.isEmpty || giftIds.contains(gift.id) ? result + (gift.availability?.resale ?? 0) : result
            })
            let countText = presentationStringsFormattedNumber(effectiveCount, environment.dateTimeFormat.groupingSeparator)
            let subtitleText: String
            if effectiveCount == 0 {
                if case .loading = contentView?.starGiftsState?.dataState {
                    subtitleText = " "
                } else if contentView?.starGiftsState == nil {
                    subtitleText = " "
                } else {
                    subtitleText = strings.Gift_Store_ForResaleNoResults
                }
            } else if listedCount > Int64(effectiveCount) {
                subtitleText = strings.Gift_Market_ListedOf(countText, compactNumericCountString(Int(clamping: listedCount), decimalSeparator: environment.dateTimeFormat.decimalSeparator)).string
            } else {
                subtitleText = strings.Gift_Market_Listed(countText).string
            }
            
            let subtitleSize = self.subtitle.update(
                transition: transition,
                component: AnyComponent(BalancedTextComponent(
                    text: .plain(NSAttributedString(string: subtitleText, font: Font.regular(13.0), textColor: theme.rootController.navigationBar.secondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
            )
            let subtitleFrame = CGRect(origin: CGPoint(x: floor((availableSize.width - subtitleSize.width) / 2.0), y: topInset + 43.0), size: subtitleSize)
            if let subtitleView = self.subtitle.view {
                if subtitleView.superview == nil {
                    component.overNavigationContainer.addSubview(subtitleView)
                }
                transition.setFrame(view: subtitleView, frame: subtitleFrame)
            }
            
            if let gramsBalance = self.gramsBalance, gramsBalance == 0, offeredResaleCurrencyFilter(context: component.context, forCrafting: component.resaleGiftsContext.forCrafting, peerId: component.peerId).contains(.stars) {
                let starsFilterSize = self.starsFilter.update(
                    transition: transition,
                    component: AnyComponent(
                        StarsFilterComponent(theme: theme, text: environment.strings.Gift_Store_ShowStarsListings, isSelected: component.resaleGiftsContext.currentState?.currencyFilter == [.stars], selectionUpdated: { [weak self] starsOnly in
                            guard let self else {
                                return
                            }
                            if let contentView = self.content.view as? GiftStoreContentComponent.View {
                                contentView.updateCurrencyFilter(starsOnly ? [.stars] : initialResaleCurrencyFilter(context: component.context, peerId: component.peerId))
                            }
                        })
                    ),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - headerSideInset * 2.0, height: 100.0)
                )
                self.starsFilterLayout = (starsFilterSize, availableSize, environment.safeInsets.bottom)
                self.updateStarsFilterFrame(transition: transition)
            }
            
            let previousBounds = self.scrollView.bounds
            
            if self.scrollView.frame != CGRect(origin: CGPoint(), size: availableSize) {
                self.scrollView.frame = CGRect(origin: CGPoint(), size: availableSize)
            }
            if self.scrollView.contentSize != contentSize {
                if contentSize.height < self.scrollView.contentSize.height, !transition.animation.isImmediate {
                    self.nextScrollTransition = transition
                }
                self.scrollView.contentSize = contentSize
                self.nextScrollTransition = nil
            }
            let scrollInsets = UIEdgeInsets(top: topPanelHeight, left: 0.0, bottom: 0.0, right: 0.0)
            if self.scrollView.verticalScrollIndicatorInsets != scrollInsets {
                self.scrollView.verticalScrollIndicatorInsets = scrollInsets
            }
                        
            if !previousBounds.isEmpty, !transition.animation.isImmediate {
                let bounds = self.scrollView.bounds
                if bounds.maxY != previousBounds.maxY {
                    let offsetY = previousBounds.maxY - bounds.maxY
                    transition.animateBoundsOrigin(view: self.scrollView, from: CGPoint(x: 0.0, y: offsetY), to: CGPoint(), additive: true)
                }
            }
                        
            self.updateScrolling(bounds: self.scrollView.bounds, transition: transition)
                        
            return availableSize
        }
    }
    
    func makeView() -> View {
        return View()
    }
            
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public class GiftStoreScreen: ViewControllerComponentContainer {
    private let context: AccountContext
    
    private let overNavigationContainer: UIView
    private var linkDisposable: Disposable?
    
    public var parentController: () -> ViewController? = {
        return nil
    }
    
    public init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        gift: StarGift.Gift?,
        link: GiftMarketLink? = nil
    ) {
        self.context = context
        self.overNavigationContainer = SparseContainerView()
        
        let initialCurrencyFilter = initialResaleCurrencyFilter(context: context, peerId: peerId)
        let resaleGiftsContext = ResaleGiftsContext(account: self.context.account, giftIds: gift.map({ [$0.id] }) ?? [], forCrafting: false, currencyFilter: initialCurrencyFilter, onchainFixedSalesOnly: false, ownListingsExcluded: peerId != context.account.peerId)
        
        super.init(context: context, component: GiftStoreScreenComponent(
            context: context,
            resaleGiftsContext: resaleGiftsContext,
            overNavigationContainer: self.overNavigationContainer,
            peerId: peerId,
            gift: gift
        ), navigationBarAppearance: .transparent, theme: .default, updatedPresentationData: nil)
        
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, style: .plain, target: nil, action: nil)
        
        if let link {
            self.linkDisposable = link.apply(context: context, to: resaleGiftsContext)
        }
        
        self.scrollToTop = { [weak self] in
            guard let self, let componentView = self.node.hostView.componentView as? GiftStoreScreenComponent.View else {
                return
            }
            componentView.scrollToTop()
        }
        
        if let navigationBar = self.navigationBar {
            navigationBar.customOverBackgroundContentView.insertSubview(self.overNavigationContainer, at: 0)
        }
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.linkDisposable?.dispose()
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
    }
}

private extension StarGift {
    var id: String {
        switch self {
        case let .generic(gift):
            return "\(gift.id)"
        case let .unique(gift):
            return gift.slug
        }
    }
}

private final class GiftStoreReferenceContentSource: ContextReferenceContentSource {
    private let controller: ViewController
    private let sourceView: UIView
    
    let forceDisplayBelowKeyboard = true
    
    init(controller: ViewController, sourceView: UIView) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

/// The listing categories the catalog's filter menu offers: Stars and TON unless the app config hides them
/// (`stargifts_stars_resale`, `stargifts_ton_resale`), Fragment with `stargifts_fragment_resale_enabled`. Crafting
/// offers Stars and TON only, whatever the config. Fragment lots are bought into the user's own wallet only, so a gift
/// for someone else (`peerId` not the user) never offers them either; the on-chain fixed sales, which can be bought
/// for someone else, come with TON.
private func offeredResaleCurrencyFilter(context: AccountContext, forCrafting: Bool, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    if forCrafting {
        return [.stars, .ton]
    }
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter != .hidden {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter != .hidden {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    return result
}

/// The filter the catalog opens with: Stars and TON when the config makes them `default`, Fragment when it is enabled.
/// With none of them, every offered category, so the catalog never opens empty; with nothing offered, the server
/// default (the empty filter).
private func initialResaleCurrencyFilter(context: AccountContext, peerId: EnginePeer.Id) -> ResaleGiftsContext.CurrencyFilter {
    let allowsFragment = peerId == context.account.peerId
    let configuration = StarsSubscriptionConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    var result: ResaleGiftsContext.CurrencyFilter = []
    if configuration.starGiftStarsResaleFilter == .default {
        result.insert(.stars)
    }
    if configuration.starGiftTonResaleFilter == .default {
        result.insert(.ton)
    }
    if configuration.starGiftFragmentResaleEnabled && allowsFragment {
        result.insert(.fragment)
    }
    if result.isEmpty {
        result = offeredResaleCurrencyFilter(context: context, forCrafting: false, peerId: peerId)
    }
    // Stars and TON stay explicit in the request: the empty filter is not the same list (measured 2026-11-18, it
    // leaves out the on-chain fixed sales held in wallets, which `ton_only` brings).
    return result
}

/// The categories a filter shows checked. The empty filter (nothing offered by the config) is the server default,
/// which shows as Stars and TON.
private func displayedCurrencyFilter(_ filter: ResaleGiftsContext.CurrencyFilter) -> ResaleGiftsContext.CurrencyFilter {
    return filter.isEmpty ? [.stars, .ton] : filter
}
