import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import ViewControllerComponent
import MultilineTextComponent
import EmojiStatusComponent
import BundleIconComponent
import ResizableSheetComponent
import GlassBarButtonComponent
import ButtonComponent
import CheckComponent
import TextFormat
import UndoUI

struct GiftMarketFilterItem: Equatable {
    enum Id: Hashable {
        case collection(Int64)
        case attribute(ResaleGiftsContext.Attribute)
    }
    
    enum Icon: Equatable {
        case file(TelegramMediaFile)
        case gradient(inner: UInt32, outer: UInt32)
    }
    
    let id: Id
    let icon: Icon
    let title: String
    let count: Int64?
}

private final class FilterRowComponent: Component {
    let context: AccountContext
    let theme: PresentationTheme
    let dateTimeFormat: PresentationDateTimeFormat
    let item: GiftMarketFilterItem
    let isSelected: Bool
    let hasSeparator: Bool
    let action: () -> Void
    
    init(context: AccountContext, theme: PresentationTheme, dateTimeFormat: PresentationDateTimeFormat, item: GiftMarketFilterItem, isSelected: Bool, hasSeparator: Bool, action: @escaping () -> Void) {
        self.context = context
        self.theme = theme
        self.dateTimeFormat = dateTimeFormat
        self.item = item
        self.isSelected = isSelected
        self.hasSeparator = hasSeparator
        self.action = action
    }
    
    static func ==(lhs: FilterRowComponent, rhs: FilterRowComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.item == rhs.item && lhs.isSelected == rhs.isSelected && lhs.hasSeparator == rhs.hasSeparator
    }
    
    final class View: HighlightTrackingButton {
        private let check = ComponentView<Empty>()
        private let icon = ComponentView<Empty>()
        private let gradientView = UIImageView()
        private let title = ComponentView<Empty>()
        private let count = ComponentView<Empty>()
        private let highlightView = UIView()
        private let separatorView = UIView()
        
        private var component: FilterRowComponent?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.highlightView.isUserInteractionEnabled = false
            self.highlightView.alpha = 0.0
            self.separatorView.isUserInteractionEnabled = false
            self.addSubview(self.highlightView)
            self.addSubview(self.gradientView)
            self.addSubview(self.separatorView)
            
            self.isAccessibilityElement = true
            self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
            self.internalHighligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                if highlighted {
                    self.highlightView.layer.removeAnimation(forKey: "opacity")
                    self.highlightView.alpha = 1.0
                } else {
                    self.highlightView.alpha = 0.0
                    self.highlightView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                }
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func pressed() {
            self.component?.action()
        }
        
        func update(component: FilterRowComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let previousComponent = self.component
            self.component = component
            
            let size = availableSize
            let theme = component.theme
            
            self.highlightView.backgroundColor = theme.list.itemHighlightedBackgroundColor
            self.highlightView.frame = CGRect(origin: CGPoint(), size: size)
            
            let checkTheme = CheckComponent.Theme(
                backgroundColor: theme.list.itemCheckColors.fillColor,
                strokeColor: theme.list.itemCheckColors.foregroundColor,
                borderColor: theme.list.itemCheckColors.strokeColor,
                overlayBorder: false,
                hasInset: false,
                hasShadow: false
            )
            let checkSize = self.check.update(
                transition: previousComponent == nil ? .immediate : .spring(duration: 0.25),
                component: AnyComponent(CheckComponent(theme: checkTheme, selected: component.isSelected)),
                environment: {},
                containerSize: CGSize(width: 22.0, height: 22.0)
            )
            if let checkView = self.check.view {
                if checkView.superview == nil {
                    checkView.isUserInteractionEnabled = false
                    self.addSubview(checkView)
                }
                checkView.frame = CGRect(origin: CGPoint(x: 16.0, y: floorToScreenPixels((size.height - checkSize.height) * 0.5)), size: checkSize)
            }
            
            let iconSide: CGFloat = 32.0
            let iconFrame = CGRect(x: 52.0, y: floorToScreenPixels((size.height - iconSide) * 0.5), width: iconSide, height: iconSide)
            switch component.item.icon {
            case let .gradient(inner, outer):
                if previousComponent?.item.icon != component.item.icon {
                    self.gradientView.image = generateGradientFilledCircleImage(diameter: iconSide, colors: [UIColor(rgb: inner).cgColor, UIColor(rgb: outer).cgColor])
                }
                self.gradientView.isHidden = false
                self.gradientView.frame = iconFrame
                self.icon.view?.removeFromSuperview()
            case let .file(file):
                self.gradientView.isHidden = true
                let iconSize = self.icon.update(
                    transition: .immediate,
                    component: AnyComponent(EmojiStatusComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        content: .animation(
                            content: .file(file: file),
                            size: CGSize(width: 64.0, height: 64.0),
                            placeholderColor: theme.list.mediaPlaceholderColor,
                            themeColor: theme.list.itemPrimaryTextColor,
                            loopMode: .count(0)
                        ),
                        isVisibleForAnimations: false,
                        action: nil
                    )),
                    environment: {},
                    containerSize: iconFrame.size
                )
                if let iconView = self.icon.view {
                    if iconView.superview == nil {
                        iconView.isUserInteractionEnabled = false
                        self.addSubview(iconView)
                    }
                    iconView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(iconFrame.midX - iconSize.width * 0.5), y: floorToScreenPixels(iconFrame.midY - iconSize.height * 0.5)), size: iconSize)
                }
            }
            
            let countText = component.item.count.map { presentationStringsFormattedNumber(Int32(clamping: $0), component.dateTimeFormat.groupingSeparator) } ?? ""
            let countSize = self.count.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: countText, font: Font.regular(17.0), textColor: theme.list.itemSecondaryTextColor)))),
                environment: {},
                containerSize: CGSize(width: 120.0, height: size.height)
            )
            if let countView = self.count.view {
                if countView.superview == nil {
                    countView.isUserInteractionEnabled = false
                    self.addSubview(countView)
                }
                countView.frame = CGRect(origin: CGPoint(x: size.width - 16.0 - countSize.width, y: floorToScreenPixels((size.height - countSize.height) * 0.5)), size: countSize)
            }
            
            let titleX = iconFrame.maxX + 12.0
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.item.title, font: Font.regular(17.0), textColor: theme.list.itemPrimaryTextColor)))),
                environment: {},
                containerSize: CGSize(width: max(1.0, size.width - titleX - 16.0 - countSize.width - 8.0), height: size.height)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    titleView.isUserInteractionEnabled = false
                    self.addSubview(titleView)
                }
                titleView.frame = CGRect(origin: CGPoint(x: titleX, y: floorToScreenPixels((size.height - titleSize.height) * 0.5)), size: titleSize)
            }
            
            self.separatorView.backgroundColor = theme.list.itemBlocksSeparatorColor
            self.separatorView.isHidden = !component.hasSeparator
            self.separatorView.frame = CGRect(x: titleX, y: size.height - UIScreenPixel, width: size.width - titleX, height: UIScreenPixel)
            
            self.accessibilityLabel = component.item.title
            self.accessibilityValue = countText.isEmpty ? nil : countText
            self.accessibilityTraits = component.isSelected ? [.button, .selected] : [.button]
            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The search field and the rows, of which only those on screen exist: a market has hundreds of symbols.
private final class FilterContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let items: [GiftMarketFilterItem]
    let selectedIds: Set<GiftMarketFilterItem.Id>
    let searchPlaceholder: String
    let emptyText: String
    let toggle: (GiftMarketFilterItem.Id) -> Void
    let queryUpdated: (String) -> Void
    let boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>
    
    init(context: AccountContext, items: [GiftMarketFilterItem], selectedIds: Set<GiftMarketFilterItem.Id>, searchPlaceholder: String, emptyText: String, toggle: @escaping (GiftMarketFilterItem.Id) -> Void, queryUpdated: @escaping (String) -> Void, boundsUpdated: ActionSlot<ResizableSheetComponentEnvironment.BoundsUpdate>) {
        self.context = context
        self.items = items
        self.selectedIds = selectedIds
        self.searchPlaceholder = searchPlaceholder
        self.emptyText = emptyText
        self.toggle = toggle
        self.queryUpdated = queryUpdated
        self.boundsUpdated = boundsUpdated
    }
    
    static func ==(lhs: FilterContentComponent, rhs: FilterContentComponent) -> Bool {
        return lhs.context === rhs.context && lhs.items == rhs.items && lhs.selectedIds == rhs.selectedIds && lhs.searchPlaceholder == rhs.searchPlaceholder && lhs.emptyText == rhs.emptyText
    }
    
    final class View: UIView {
        private let search = ComponentView<Empty>()
        private let cardView = UIView()
        private let emptyText = ComponentView<Empty>()
        private var rows: [GiftMarketFilterItem.Id: ComponentView<Empty>] = [:]
        
        private var component: FilterContentComponent?
        private var environment: EnvironmentType?
        private var visibleBounds: CGRect?
        private var cardFrame = CGRect()
        /// The list does not shrink while a query narrows it, so the sheet keeps its height.
        private var largestHeight: CGFloat = 0.0
        
        private static let rowHeight: CGFloat = 52.0
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.cardView.clipsToBounds = true
            self.cardView.layer.cornerRadius = 26.0
            if #available(iOS 13.0, *) {
                self.cardView.layer.cornerCurve = .continuous
            }
            self.addSubview(self.cardView)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        private func updateRows() {
            guard let component = self.component, let environment = self.environment else {
                return
            }
            let bounds = (self.visibleBounds ?? CGRect(origin: CGPoint(), size: CGSize(width: self.bounds.width, height: 1200.0))).offsetBy(dx: 0.0, dy: -self.cardFrame.minY)
            let rowHeight = View.rowHeight
            let first = max(0, Int(floor((bounds.minY - 200.0) / rowHeight)))
            let last = min(component.items.count - 1, Int(ceil((bounds.maxY + 200.0) / rowHeight)))
            
            var validIds = Set<GiftMarketFilterItem.Id>()
            if first <= last {
                for index in first ... last {
                    let item = component.items[index]
                    validIds.insert(item.id)
                    let row: ComponentView<Empty>
                    if let current = self.rows[item.id] {
                        row = current
                    } else {
                        row = ComponentView()
                        self.rows[item.id] = row
                    }
                    let size = CGSize(width: self.cardFrame.width, height: rowHeight)
                    let _ = row.update(
                        transition: .immediate,
                        component: AnyComponent(FilterRowComponent(
                            context: component.context,
                            theme: environment.theme,
                            dateTimeFormat: environment.dateTimeFormat,
                            item: item,
                            isSelected: component.selectedIds.contains(item.id),
                            hasSeparator: index != component.items.count - 1,
                            action: { [weak self] in
                                self?.component?.toggle(item.id)
                            }
                        )),
                        environment: {},
                        containerSize: size
                    )
                    if let rowView = row.view {
                        if rowView.superview == nil {
                            self.cardView.addSubview(rowView)
                        }
                        rowView.frame = CGRect(origin: CGPoint(x: 0.0, y: CGFloat(index) * rowHeight), size: size)
                    }
                }
            }
            for (id, row) in self.rows where !validIds.contains(id) {
                row.view?.removeFromSuperview()
                self.rows.removeValue(forKey: id)
            }
        }
        
        func update(component: FilterContentComponent, availableSize: CGSize, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            if self.component == nil {
                component.boundsUpdated.connect { [weak self] update in
                    guard let self else {
                        return
                    }
                    self.visibleBounds = update.bounds
                    self.updateRows()
                }
            }
            self.component = component
            let environment = environment[EnvironmentType.self].value
            self.environment = environment
            
            let leftInset: CGFloat = 16.0 + environment.safeInsets.left
            let rightInset: CGFloat = 16.0 + environment.safeInsets.right
            let width = availableSize.width - leftInset - rightInset
            
            var contentHeight: CGFloat = 76.0
            let searchSize = self.search.update(
                transition: transition,
                component: AnyComponent(GiftMarketSearchFieldComponent(
                    theme: environment.theme,
                    placeholder: component.searchPlaceholder,
                    clearTitle: environment.strings.WebSearch_RecentSectionClear,
                    style: .plain,
                    updated: { [weak self] query in
                        self?.component?.queryUpdated(query)
                    }
                )),
                environment: {},
                containerSize: CGSize(width: width, height: 44.0)
            )
            if let searchView = self.search.view {
                if searchView.superview == nil {
                    self.addSubview(searchView)
                }
                searchView.frame = CGRect(origin: CGPoint(x: leftInset, y: contentHeight), size: searchSize)
            }
            contentHeight += searchSize.height + 16.0
            
            self.cardView.backgroundColor = environment.theme.list.itemModalBlocksBackgroundColor
            self.cardView.isHidden = component.items.isEmpty
            self.cardFrame = CGRect(x: leftInset, y: contentHeight, width: width, height: CGFloat(component.items.count) * View.rowHeight)
            self.cardView.frame = self.cardFrame
            
            if component.items.isEmpty {
                let emptySize = self.emptyText.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: component.emptyText, font: Font.regular(15.0), textColor: environment.theme.list.freeTextColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0
                    )),
                    environment: {},
                    containerSize: CGSize(width: width - 32.0, height: 200.0)
                )
                if let emptyView = self.emptyText.view {
                    if emptyView.superview == nil {
                        self.addSubview(emptyView)
                    }
                    emptyView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - emptySize.width) * 0.5), y: contentHeight + 40.0), size: emptySize)
                }
                contentHeight += 120.0
            } else {
                self.emptyText.view?.removeFromSuperview()
                contentHeight = self.cardFrame.maxY
            }
            contentHeight += 16.0 + 52.0 + 30.0 + environment.safeInsets.bottom
            self.largestHeight = max(self.largestHeight, contentHeight)
            
            self.updateRows()
            return CGSize(width: availableSize.width, height: self.largestHeight)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, environment: environment, transition: transition)
    }
}

private final class FilterSheetComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let title: String
    let searchPlaceholder: String
    let emptyText: String
    let items: Signal<[GiftMarketFilterItem], NoError>
    let selectedIds: Set<GiftMarketFilterItem.Id>
    let maximumCount: Int
    let limitReached: () -> Void
    let apply: (Set<GiftMarketFilterItem.Id>) -> Void
    
    init(context: AccountContext, title: String, searchPlaceholder: String, emptyText: String, items: Signal<[GiftMarketFilterItem], NoError>, selectedIds: Set<GiftMarketFilterItem.Id>, maximumCount: Int, limitReached: @escaping () -> Void, apply: @escaping (Set<GiftMarketFilterItem.Id>) -> Void) {
        self.context = context
        self.title = title
        self.searchPlaceholder = searchPlaceholder
        self.emptyText = emptyText
        self.items = items
        self.selectedIds = selectedIds
        self.maximumCount = maximumCount
        self.limitReached = limitReached
        self.apply = apply
    }
    
    static func ==(lhs: FilterSheetComponent, rhs: FilterSheetComponent) -> Bool {
        return lhs.context === rhs.context && lhs.title == rhs.title
    }
    
    final class State: ComponentState {
        private(set) var visibleItems: [GiftMarketFilterItem] = []
        private(set) var selectedIds: Set<GiftMarketFilterItem.Id>
        
        private var items: [GiftMarketFilterItem] = []
        private var query = ""
        private let maximumCount: Int
        private let limitReached: () -> Void
        private var itemsDisposable: Disposable?
        
        init(items: Signal<[GiftMarketFilterItem], NoError>, selectedIds: Set<GiftMarketFilterItem.Id>, maximumCount: Int, limitReached: @escaping () -> Void) {
            self.selectedIds = selectedIds
            self.maximumCount = maximumCount
            self.limitReached = limitReached
            
            super.init()
            
            self.itemsDisposable = (items
            |> deliverOnMainQueue).startStrict(next: { [weak self] items in
                guard let self, self.items != items else {
                    return
                }
                self.items = items
                self.refilter()
            })
        }
        
        deinit {
            self.itemsDisposable?.dispose()
        }
        
        private func refilter() {
            if self.query.isEmpty {
                self.visibleItems = self.items
            } else {
                self.visibleItems = self.items.filter { item in
                    return item.title.range(of: self.query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            self.updated(transition: .immediate)
        }
        
        func updateQuery(_ query: String) {
            let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard self.query != query else {
                return
            }
            self.query = query
            self.refilter()
        }
        
        func toggle(_ id: GiftMarketFilterItem.Id) {
            if self.selectedIds.contains(id) {
                self.selectedIds.remove(id)
            } else if self.selectedIds.count >= self.maximumCount {
                self.limitReached()
                return
            } else {
                self.selectedIds.insert(id)
            }
            self.updated(transition: .immediate)
        }
        
        func reset() {
            self.selectedIds = []
            self.updated(transition: .immediate)
        }
    }
    
    func makeState() -> State {
        return State(items: self.items, selectedIds: self.selectedIds, maximumCount: self.maximumCount, limitReached: self.limitReached)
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
                controller()?.view.endEditing(true)
                if animated {
                    animateOut.invoke(Action { _ in
                        controller()?.dismiss(completion: nil)
                    })
                } else {
                    controller()?.dismiss(completion: nil)
                }
            }
            
            let barButtonSize = CGSize(width: 44.0, height: 44.0)
            let sheet = sheet.update(
                component: ResizableSheetComponent<EnvironmentType>(
                    content: AnyComponent<EnvironmentType>(FilterContentComponent(
                        context: component.context,
                        items: state.visibleItems,
                        selectedIds: state.selectedIds,
                        searchPlaceholder: component.searchPlaceholder,
                        emptyText: component.emptyText,
                        toggle: { [weak state] id in
                            state?.toggle(id)
                        },
                        queryUpdated: { [weak state] query in
                            state?.updateQuery(query)
                        },
                        boundsUpdated: boundsUpdated
                    )),
                    titleItem: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.title, font: Font.semibold(17.0), textColor: theme.list.itemPrimaryTextColor)))),
                    leftItem: AnyComponent(GlassBarButtonComponent(
                        size: barButtonSize,
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(name: "Navigation/Close", tintColor: theme.chat.inputPanel.panelControlColor))),
                        action: { _ in
                            dismiss(true)
                        }
                    )),
                    rightItem: state.selectedIds.isEmpty ? nil : AnyComponent(GlassBarButtonComponent(
                        size: nil,
                        backgroundColor: nil,
                        isDark: theme.overallDarkAppearance,
                        state: .glass,
                        component: AnyComponentWithIdentity(id: "reset", component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: environment.strings.WebSearch_RecentSectionClear, font: Font.regular(17.0), textColor: theme.chat.inputPanel.panelControlColor))))),
                        action: { [weak state] _ in
                            state?.reset()
                        }
                    )),
                    bottomItem: AnyComponent(ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: theme.list.itemCheckColors.fillColor,
                            foreground: theme.list.itemCheckColors.foregroundColor,
                            pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                        ),
                        content: AnyComponentWithIdentity(id: "show", component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: environment.strings.Gift_Market_ShowResults, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center))))),
                        action: { [weak state] in
                            guard let state else {
                                return
                            }
                            component.apply(state.selectedIds)
                            dismiss(true)
                        }
                    )),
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

/// One filter of the market in a sheet: the collections, or the models, backdrops or symbols. Nothing picked means all.
final class GiftMarketFilterScreen: ViewControllerComponentContainer {
    init(
        context: AccountContext,
        title: String,
        searchPlaceholder: String,
        emptyText: String,
        items: Signal<[GiftMarketFilterItem], NoError>,
        selectedIds: Set<GiftMarketFilterItem.Id>,
        maximumCount: Int = .max,
        limitText: String? = nil,
        apply: @escaping (Set<GiftMarketFilterItem.Id>) -> Void
    ) {
        var limitReachedImpl: (() -> Void)?
        super.init(
            context: context,
            component: FilterSheetComponent(
                context: context,
                title: title,
                searchPlaceholder: searchPlaceholder,
                emptyText: emptyText,
                items: items,
                selectedIds: selectedIds,
                maximumCount: maximumCount,
                limitReached: {
                    limitReachedImpl?()
                },
                apply: apply
            ),
            navigationBarAppearance: .none,
            statusBarStyle: .ignore,
            theme: .default
        )
        self.navigationPresentation = .flatModal
        
        limitReachedImpl = { [weak self] in
            guard let self, let limitText else {
                return
            }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            HapticFeedback().error()
            self.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: limitText, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in return true }), in: .current)
        }
    }
    
    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
