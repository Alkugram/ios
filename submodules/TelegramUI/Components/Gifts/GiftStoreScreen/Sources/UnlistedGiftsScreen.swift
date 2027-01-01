import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ViewControllerComponent
import MultilineTextComponent
import BundleIconComponent
import PlainButtonComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import GiftItemComponent

/// The gifts that match the market's filters but are not for sale: those that take offers first, then the rest.
private final class UnlistedContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let offerable: UnlistedStarGiftsContext.State?
    let notOfferable: UnlistedStarGiftsContext.State?
    let loadMore: () -> Void
    let openGift: (StarGift.UniqueGift) -> Void
    let boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>
    
    init(context: AccountContext, offerable: UnlistedStarGiftsContext.State?, notOfferable: UnlistedStarGiftsContext.State?, loadMore: @escaping () -> Void, openGift: @escaping (StarGift.UniqueGift) -> Void, boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>) {
        self.context = context
        self.offerable = offerable
        self.notOfferable = notOfferable
        self.loadMore = loadMore
        self.openGift = openGift
        self.boundsUpdated = boundsUpdated
    }
    
    static func ==(lhs: UnlistedContentComponent, rhs: UnlistedContentComponent) -> Bool {
        return lhs.context === rhs.context && lhs.offerable == rhs.offerable && lhs.notOfferable == rhs.notOfferable
    }
    
    final class View: UIView {
        private struct Item {
            let gift: StarGift.UniqueGift
            let frame: CGRect
        }
        
        private var headers: [ComponentView<Empty>] = [ComponentView(), ComponentView()]
        private let activityIndicator = UIActivityIndicatorView(style: .medium)
        private var items: [Item] = []
        private var itemViews: [String: ComponentView<Empty>] = [:]
        
        private var component: UnlistedContentComponent?
        private var environment: EnvironmentType?
        private var visibleBounds: CGRect?
        private var contentHeight: CGFloat = 0.0
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.activityIndicator)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        private func updateItems() {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let bounds = (self.visibleBounds ?? CGRect(x: 0.0, y: 0.0, width: self.bounds.width, height: 1200.0)).insetBy(dx: 0.0, dy: -200.0)
            var validIds = Set<String>()
            for item in self.items where item.frame.maxY >= bounds.minY && item.frame.minY <= bounds.maxY {
                let gift = item.gift
                validIds.insert(gift.slug)
                let itemView: ComponentView<Empty>
                if let current = self.itemViews[gift.slug] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[gift.slug] = itemView
                }
                var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                for attribute in gift.attributes {
                    if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                        ribbonColor = .custom(outerColor, innerColor)
                        break
                    }
                }
                let _ = itemView.update(
                    transition: .immediate,
                    component: AnyComponent(PlainButtonComponent(
                        content: AnyComponent(GiftItemComponent(
                            context: component.context,
                            style: .glass,
                            theme: environment.theme,
                            strings: environment.strings,
                            peer: nil,
                            subject: .uniqueGift(gift: gift, price: nil),
                            ribbon: GiftItemComponent.Ribbon(text: "#\(gift.number)", font: .monospaced, color: ribbonColor),
                            mode: .profile
                        )),
                        effectAlignment: .center,
                        action: { [weak self] in
                            self?.component?.openGift(gift)
                        },
                        animateAlpha: false
                    )),
                    environment: {},
                    containerSize: item.frame.size
                )
                if let view = itemView.view {
                    if view.superview == nil {
                        self.addSubview(view)
                    }
                    view.frame = item.frame
                }
            }
            for (id, itemView) in self.itemViews where !validIds.contains(id) {
                itemView.view?.removeFromSuperview()
                self.itemViews.removeValue(forKey: id)
            }
        }
        
        func update(component: UnlistedContentComponent, availableSize: CGSize, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            if self.component == nil {
                component.boundsUpdated.connect { [weak self] update in
                    guard let self else {
                        return
                    }
                    self.visibleBounds = update.bounds
                    self.updateItems()
                    if update.isInteractive, self.contentHeight - update.bounds.maxY < 800.0 {
                        self.component?.loadMore()
                    }
                }
            }
            self.component = component
            let environment = environment[EnvironmentType.self].value
            self.environment = environment
            
            let leftInset: CGFloat = 16.0 + environment.safeInsets.left
            let rightInset: CGFloat = 16.0 + environment.safeInsets.right
            let spacing: CGFloat = 10.0
            let itemWidth = floorToScreenPixels((availableSize.width - leftInset - rightInset - spacing * 2.0) / 3.0)
            let itemSize = CGSize(width: itemWidth, height: itemWidth)
            
            var contentHeight: CGFloat = 76.0
            var items: [Item] = []
            let sections: [(String, [StarGift.UniqueGift])] = [
                (environment.strings.Gift_Market_UnlistedOfferable, component.offerable?.gifts ?? []),
                (environment.strings.Gift_Market_UnlistedNotOfferable, component.notOfferable?.gifts ?? [])
            ]
            for (index, section) in sections.enumerated() {
                let header = self.headers[index]
                guard !section.1.isEmpty else {
                    header.view?.removeFromSuperview()
                    continue
                }
                if !items.isEmpty {
                    contentHeight += 24.0
                }
                let headerSize = header.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: section.0, font: Font.semibold(17.0), textColor: environment.theme.list.itemPrimaryTextColor)))),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - leftInset - rightInset, height: 100.0)
                )
                if let headerView = header.view {
                    if headerView.superview == nil {
                        self.addSubview(headerView)
                    }
                    headerView.frame = CGRect(origin: CGPoint(x: leftInset + 4.0, y: contentHeight), size: headerSize)
                }
                contentHeight += headerSize.height + 12.0
                for (giftIndex, gift) in section.1.enumerated() {
                    let origin = CGPoint(x: leftInset + CGFloat(giftIndex % 3) * (itemSize.width + spacing), y: contentHeight + CGFloat(giftIndex / 3) * (itemSize.height + spacing))
                    items.append(Item(gift: gift, frame: CGRect(origin: origin, size: itemSize)))
                }
                contentHeight += CGFloat((section.1.count + 2) / 3) * (itemSize.height + spacing) - spacing
            }
            self.items = items
            
            let isLoading = component.offerable?.isLoading != false || component.notOfferable?.isLoading == true
            if isLoading {
                contentHeight += 24.0
                self.activityIndicator.color = environment.theme.list.itemSecondaryTextColor
                self.activityIndicator.isHidden = false
                self.activityIndicator.startAnimating()
                self.activityIndicator.center = CGPoint(x: availableSize.width * 0.5, y: contentHeight + 10.0)
                contentHeight += 20.0
            } else {
                self.activityIndicator.isHidden = true
                self.activityIndicator.stopAnimating()
            }
            contentHeight += 24.0 + environment.safeInsets.bottom
            self.contentHeight = max(contentHeight, 320.0)
            
            self.updateItems()
            return CGSize(width: availableSize.width, height: self.contentHeight)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment, transition: transition)
    }
}

private final class UnlistedSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let filter: UnlistedStarGiftsContext.Filter
    let openGift: (StarGift.UniqueGift) -> Void
    
    init(context: AccountContext, filter: UnlistedStarGiftsContext.Filter, openGift: @escaping (StarGift.UniqueGift) -> Void) {
        self.context = context
        self.filter = filter
        self.openGift = openGift
    }
    
    static func ==(lhs: UnlistedSheetComponent, rhs: UnlistedSheetComponent) -> Bool {
        return lhs.context === rhs.context && lhs.filter == rhs.filter
    }
    
    final class State: ComponentState {
        private let offerableContext: UnlistedStarGiftsContext
        private let notOfferableContext: UnlistedStarGiftsContext
        private var disposable: Disposable?
        
        private(set) var offerable: UnlistedStarGiftsContext.State?
        private(set) var notOfferable: UnlistedStarGiftsContext.State?
        
        init(context: AccountContext, filter: UnlistedStarGiftsContext.Filter) {
            self.offerableContext = UnlistedStarGiftsContext(account: context.account, filter: filter, isOfferable: true)
            self.notOfferableContext = UnlistedStarGiftsContext(account: context.account, filter: filter, isOfferable: false)
            
            super.init()
            
            self.disposable = (combineLatest(queue: Queue.mainQueue(), self.offerableContext.state, self.notOfferableContext.state)
            |> deliverOnMainQueue).startStrict(next: { [weak self] offerable, notOfferable in
                guard let self else {
                    return
                }
                self.offerable = offerable
                self.notOfferable = notOfferable
                self.updated(transition: .immediate)
                // Scrolling loads the second section after the first; a first one too short to scroll brings it at once.
                if !offerable.isLoading, !offerable.canLoadMore, offerable.gifts.count < 15, notOfferable.gifts.isEmpty, !notOfferable.isLoading, notOfferable.canLoadMore {
                    self.notOfferableContext.loadMore()
                }
            })
            self.offerableContext.loadMore()
        }
        
        deinit {
            self.disposable?.dispose()
        }
        
        func loadMore() {
            if self.offerable?.canLoadMore != false {
                self.offerableContext.loadMore()
            } else {
                self.notOfferableContext.loadMore()
            }
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, filter: self.filter)
    }
    
    static var body: Body {
        let sheet = Child(ResizableSheetComponent<EnvironmentType>.self)
        let animateOut = StoredActionSlot(Action<Void>.self)
        let boundsUpdated = ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>()
        
        return { context in
            let component = context.component
            let state = context.state
            let environment = context.environment[EnvironmentType.self]
            let theme = environment.theme
            let controller = environment.controller
            
            let dismiss: (Bool) -> Void = { animated in
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }
            
            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(UnlistedContentComponent(
                        context: component.context,
                        offerable: state.offerable,
                        notOfferable: state.notOfferable,
                        loadMore: { [weak state] in
                            state?.loadMore()
                        },
                        openGift: component.openGift,
                        boundsUpdated: boundsUpdated
                    )),
                    titleItem: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: environment.strings.Gift_Market_UnlistedTitle, font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor)))),
                    leftItem: AnyComponent(GlassBarButtonComponent(
                        size: CGSize(width: 44.0, height: 44.0),
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(name: "Navigation/Close", tintColor: theme.chat.inputPanel.panelControlColor))),
                        action: { _ in
                            dismiss(true)
                        }
                    )),
                    hasBottomEdgeEffect: false,
                    backgroundColor: .color(theme.list.modalBlocksBackgroundColor),
                    animateOut: animateOut
                ),
                environment: {
                    environment
                    ResizableSheetComponentEnvironment(
                        theme: theme,
                        statusBarHeight: environment.statusBarHeight,
                        safeInsets: environment.safeInsets,
                        inputHeight: environment.inputHeight,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        isDisplaying: environment.value.isVisible,
                        isCentered: environment.presentsFloatingPanels,
                        screenSize: context.availableSize,
                        regularMetricsSize: CGSize(width: 430.0, height: 900.0),
                        dismiss: { animated in
                            dismiss(animated)
                        },
                        boundsUpdated: boundsUpdated
                    )
                },
                availableSize: context.availableSize,
                transition: context.transition
            )
            context.add(sheet
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
            )
            return context.availableSize
        }
    }
}

final class UnlistedGiftsScreen: ViewControllerComponentContainer {
    init(context: AccountContext, filter: UnlistedStarGiftsContext.Filter, openGift: @escaping (StarGift.UniqueGift) -> Void) {
        super.init(
            context: context,
            component: UnlistedSheetComponent(context: context, filter: filter, openGift: openGift),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
    }
    
    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
