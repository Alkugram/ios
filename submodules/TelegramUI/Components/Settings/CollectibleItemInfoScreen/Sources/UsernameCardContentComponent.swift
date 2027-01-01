import Foundation
import UIKit
import Display
import ComponentFlow
import ViewControllerComponent
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import TelegramUIPreferences
import SwiftSignalKit
import MultilineTextComponent
import BalancedTextComponent
import BundleIconComponent
import ButtonComponent
import GlassBarButtonComponent
import TableComponent
import ContextUI
import UndoUI
import PlainButtonComponent
import WalletContext

/// AlkuGram: the card of a collectible username, after Telegram for Android's: a header colored by the name, the
/// purchase in a table and a button that copies the link. Fragment and sharing are in the "…" menu, and so is linking the
/// username elsewhere when it is in the account's wallet. A user's other
/// collectible usernames are a swipe away, as gifts are; `isPreview` shows the card an ordinary username would get.
final class UsernameCardContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let usernames: [String]
    let initialIndex: Int
    let initialInfo: TelegramCollectibleItemInfo?
    let isPreview: Bool
    let dismiss: () -> Void
    
    init(context: AccountContext, usernames: [String], initialIndex: Int, initialInfo: TelegramCollectibleItemInfo?, isPreview: Bool, dismiss: @escaping () -> Void) {
        self.context = context
        self.usernames = usernames
        self.initialIndex = initialIndex
        self.initialInfo = initialInfo
        self.isPreview = isPreview
        self.dismiss = dismiss
    }
    
    static func ==(lhs: UsernameCardContentComponent, rhs: UsernameCardContentComponent) -> Bool {
        return lhs.context === rhs.context && lhs.usernames == rhs.usernames && lhs.initialIndex == rhs.initialIndex && lhs.isPreview == rhs.isPreview
    }
    
    final class View: UIView {
        private let header = ComponentView<Empty>()
        private let closeButton = ComponentView<Empty>()
        private let moreButton = ComponentView<Empty>()
        private let table = ComponentView<Empty>()
        private let note = ComponentView<Empty>()
        private let copyButton = ComponentView<Empty>()
        
        private var component: UsernameCardContentComponent?
        private var environment: EnvironmentType?
        private weak var state: EmptyComponentState?
        
        private var index: Int?
        private var infos: [String: TelegramCollectibleItemInfo] = [:]
        private var infoDisposables: [String: Disposable] = [:]
        private let pageDots = UIView()
        private var pageDotViews: [UIView] = []
        private var isSwitching = false
        fileprivate weak var pagePan: UIPanGestureRecognizer?
        
        private var linkFlows: [String: UsernameLinkFlow] = [:]
        private var linkTargets: Promise<CollectibleUsernameTargets>?
        private var botPaymentEventsDisposable: Disposable?
        
        private var username: String {
            guard let component = self.component else {
                return ""
            }
            let index = max(0, min(component.usernames.count - 1, self.index ?? component.initialIndex))
            return component.usernames.isEmpty ? "" : component.usernames[index]
        }
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.pageDots.isUserInteractionEnabled = false
            
            let pan = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
            self.pagePan = pan
            self.addGestureRecognizer(pan)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        /// The views that slide with a swipe.
        private var pagedViews: [UIView] {
            return [self.header.view, self.table.view, self.note.view].compactMap { $0 }
        }
        
        @objc private func panGesture(_ gesture: UIPanGestureRecognizer) {
            guard let component = self.component, component.usernames.count > 1, !self.isSwitching else {
                return
            }
            let index = self.index ?? component.initialIndex
            let width = max(1.0, self.bounds.width)
            var translation = gesture.translation(in: self).x
            let atEdge = (translation > 0.0 && index == 0) || (translation < 0.0 && index == component.usernames.count - 1)
            if atEdge {
                translation *= 0.3
            }
            switch gesture.state {
            case .changed:
                for view in self.pagedViews {
                    view.transform = CGAffineTransform(translationX: translation, y: 0.0)
                }
            case .ended, .cancelled:
                let velocity = gesture.velocity(in: self).x
                let commit = gesture.state == .ended && !atEdge && (abs(translation) > width * 0.25 || abs(velocity) > 600.0)
                if commit {
                    let direction: CGFloat = translation < 0.0 ? -1.0 : 1.0
                    self.switchPage(to: index + (direction < 0.0 ? 1 : -1), direction: direction)
                } else {
                    UIView.animate(withDuration: 0.3, delay: 0.0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.0, options: [.allowUserInteraction], animations: {
                        for view in self.pagedViews {
                            view.transform = .identity
                        }
                    })
                }
            default:
                break
            }
        }
        
        private func switchPage(to newIndex: Int, direction: CGFloat) {
            let width = self.bounds.width
            self.isSwitching = true
            UIView.animate(withDuration: 0.16, delay: 0.0, options: [.curveEaseIn], animations: {
                for view in self.pagedViews {
                    view.transform = CGAffineTransform(translationX: direction * width, y: 0.0)
                    view.alpha = 0.0
                }
            }, completion: { _ in
                // The new page is laid out at rest: a frame set under a translation would stay shifted by it.
                for view in self.pagedViews {
                    view.transform = .identity
                }
                self.index = newIndex
                self.state?.updated(transition: .immediate)
                for view in self.pagedViews {
                    view.transform = CGAffineTransform(translationX: -direction * width * 0.6, y: 0.0)
                    view.alpha = 0.0
                }
                UIView.animate(withDuration: 0.32, delay: 0.0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0.0, options: [], animations: {
                    for view in self.pagedViews {
                        view.transform = .identity
                        view.alpha = 1.0
                    }
                }, completion: { _ in
                    self.isSwitching = false
                })
            })
        }
        
        private func loadInfoIfNeeded(username: String) {
            guard let component = self.component, !component.isPreview, self.infos[username] == nil, self.infoDisposables[username] == nil else {
                return
            }
            self.infoDisposables[username] = (component.context.engine.peers.getCollectibleUsernameInfo(username: username)
            |> deliverOnMainQueue).start(next: { [weak self] info in
                guard let self else {
                    return
                }
                guard let info else {
                    // A failed load is tried again when the username is next shown.
                    self.infoDisposables[username] = nil
                    return
                }
                self.infos[username] = info
                self.state?.updated(transition: .immediate)
            })
        }
        
        private func updatePageDots(count: Int, index: Int) {
            if self.pageDotViews.count != count {
                self.pageDotViews.forEach { $0.removeFromSuperview() }
                self.pageDotViews = (0 ..< count).map { _ in
                    let view = UIView()
                    view.backgroundColor = .white
                    view.layer.cornerRadius = 3.0
                    self.pageDots.addSubview(view)
                    return view
                }
            }
            let size: CGFloat = 6.0
            let spacing: CGFloat = 6.0
            for (i, view) in self.pageDotViews.enumerated() {
                view.frame = CGRect(x: CGFloat(i) * (size + spacing), y: 0.0, width: size, height: size)
                view.alpha = i == index ? 1.0 : 0.4
            }
            self.pageDots.bounds = CGRect(x: 0.0, y: 0.0, width: max(0.0, CGFloat(count) * (size + spacing) - spacing), height: size)
        }
        
        /// The coin's dollar rate at each purchase, loaded once. Telegram's own dollar figure is at today's rate, so it
        /// only stands in where there is no history.
        private enum PurchaseRate {
            case loading
            case loaded(Double)
            case unavailable
        }
        private var purchaseRates: [String: PurchaseRate] = [:]
        private var purchaseRateTasks: [URLSessionDataTask] = []
        
        deinit {
            self.purchaseRateTasks.forEach { $0.cancel() }
            self.infoDisposables.values.forEach { $0.dispose() }
            self.botPaymentEventsDisposable?.dispose()
        }
        
        /// Whether the account can link the username: its NFT is in the account's own wallet.
        private func canLink(username: String) -> Bool {
            guard let component = self.component, !component.isPreview, let info = self.infos[username], let walletContext = component.context.walletContext, case .wallet = walletContext.stateValue.phase else {
                return false
            }
            if info.isAssignedToMyWallet || walletUsernameCollectible(walletContext: walletContext, username: username) != nil {
                return true
            }
            return info.ownerAddress.flatMap { WalletContext.isSelfTransfer(recipient: $0, walletAddress: walletContext.stateValue.walletAddress) } ?? false
        }
        
        private func reloadInfo(username: String) {
            guard let component = self.component else {
                return
            }
            self.infoDisposables[username]?.dispose()
            self.infoDisposables[username] = (component.context.engine.peers.getCollectibleUsernameInfo(username: username)
            |> deliverOnMainQueue).start(next: { [weak self] info in
                guard let self, let info else {
                    return
                }
                self.infos[username] = info
                self.state?.updated(transition: .immediate)
            })
        }
        
        private func openLinkTargets() {
            let username = self.username
            guard let component = self.component, let info = self.infos[username], self.canLink(username: username) else {
                return
            }
            let targets: Promise<CollectibleUsernameTargets>
            if let current = self.linkTargets {
                targets = current
            } else {
                targets = Promise()
                targets.set(component.context.engine.peers.collectibleUsernameTargets())
                self.linkTargets = targets
            }
            let flow: UsernameLinkFlow
            if let current = self.linkFlows[username] {
                flow = current
            } else {
                flow = UsernameLinkFlow(context: component.context, username: username, getController: { [weak self] in
                    return self?.environment?.controller()
                }, updated: { [weak self] in
                    self?.reloadInfo(username: username)
                })
                self.linkFlows[username] = flow
            }
            flow.openTargets(info: info, targets: targets.get())
        }
        
        private func openLinkedPeer(_ peer: EnginePeer) {
            guard let component = self.component, let controller = self.environment?.controller(), let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            let context = component.context
            component.dismiss()
            context.sharedContext.pushPeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .generic, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil, source: nil, push: { [weak navigationController] infoController in
                navigationController?.pushViewController(infoController)
            })
        }
        
        /// A bot paid for earlier is linked once the server has seen the payment, which may be while the card is open.
        private func observeBotPayments(context: AccountContext) {
            guard self.botPaymentEventsDisposable == nil else {
                return
            }
            self.botPaymentEventsDisposable = (UsernameBotPayments.shared.events
            |> deliverOnMainQueue).start(next: { [weak self] event in
                guard let self else {
                    return
                }
                switch event {
                case let .linked(username, _), let .failed(username, _):
                    self.reloadInfo(username: username)
                    if case let .failed(_, error) = event {
                        self.linkFlows[username]?.present(error: error)
                    }
                case .updated:
                    self.state?.updated(transition: .immediate)
                }
            })
        }
        
        private func place(_ componentView: ComponentView<Empty>, frame: CGRect, transition: ComponentTransition) {
            guard let view = componentView.view else {
                return
            }
            if view.superview == nil {
                self.addSubview(view)
            }
            // Not `frame`: a load that ends during a drag lays the page out while its views are translated.
            transition.setBounds(view: view, bounds: CGRect(origin: CGPoint(), size: frame.size))
            transition.setPosition(view: view, position: CGPoint(x: frame.midX, y: frame.midY))
        }

        private func openMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let username = self.username
            let link = "https://t.me/\(username)"
            let fragmentUrl = self.infos[username]?.url ?? "https://fragment.com/username/\(username)"
            let dismiss = component.dismiss
            
            var items: [ContextMenuItem] = []
            if self.canLink(username: username) {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Username_Link_Action, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self] c, _ in
                    c?.dismiss(completion: {
                        self?.openLinkTargets()
                    })
                })))
                items.append(.separator)
            }
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.MyProfile_UsernameActionCopy, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
            }, action: { [weak controller] c, _ in
                c?.dismiss(completion: nil)
                UIPasteboard.general.string = "@\(username)"
                controller?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_UsernameCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
            })))
            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_ContextMenuShare, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Share"), color: theme.contextMenu.primaryColor)
            }, action: { [weak controller] c, _ in
                c?.dismiss(completion: {
                    controller?.present(context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .url(link))), in: .window(.root))
                })
            })))
            items.append(.action(ContextMenuActionItem(text: alkuL("Открыть на Fragment", "Open on Fragment", "在 Fragment 上打开", "فتح في Fragment"), icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Globe"), color: theme.contextMenu.primaryColor)
            }, action: { c, _ in
                c?.dismiss(completion: nil)
                context.sharedContext.applicationBindings.openUrl(fragmentUrl)
                dismiss()
            })))
            
            let contextController = makeContextController(presentationData: presentationData, source: .reference(UsernameCardContextReferenceContentSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
            controller.presentInGlobalOverlay(contextController)
        }
        
        func update(component: UsernameCardContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            if self.component == nil, let info = component.initialInfo, component.initialIndex < component.usernames.count {
                self.infos[component.usernames[component.initialIndex]] = info
            }
            self.component = component
            self.state = state
            let username = self.username
            self.loadInfoIfNeeded(username: username)
            let info = self.infos[username]
            if !component.isPreview {
                self.observeBotPayments(context: component.context)
                UsernameBotPayments.shared.resume(context: component.context, username: username)
            }
            
            let environment = environment[EnvironmentType.self].value
            self.environment = environment
            
            let theme = environment.theme
            let strings = environment.strings
            let sideInset: CGFloat = 16.0
            let palette = UsernameCardPalette.palette(username: username)
            
            var contentHeight: CGFloat = 0.0
            
            let headerSize = self.header.update(
                transition: transition,
                component: AnyComponent(UsernameCardHeaderComponent(
                    username: username,
                    subtitle: component.isPreview ? alkuL("Так выглядел бы коллекционный", "As a collectible it would look so", "成为收藏品后的样子", "هكذا سيبدو كقابل للجمع") : alkuL("Коллекционный юзернейм", "Collectible username", "收藏用户名", "اسم مستخدم قابل للجمع"),
                    palette: palette
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: 208.0)
            )
            self.place(self.header, frame: CGRect(origin: CGPoint(), size: headerSize), transition: transition)
            contentHeight += headerSize.height
            
            if component.usernames.count > 1 {
                let index = self.index ?? component.initialIndex
                self.updatePageDots(count: component.usernames.count, index: index)
                if self.pageDots.superview == nil {
                    self.addSubview(self.pageDots)
                }
                self.pageDots.center = CGPoint(x: availableSize.width * 0.5, y: headerSize.height - 14.0)
            }
            
            let barButtonSize = CGSize(width: 44.0, height: 44.0)
            let barButtonColor = UIColor(rgb: palette.center).mixedWith(.white, alpha: 0.2)
            let closeButtonSize = self.closeButton.update(
                transition: transition,
                component: AnyComponent(GlassBarButtonComponent(
                    size: barButtonSize,
                    backgroundColor: barButtonColor,
                    isDark: true,
                    state: .tintedGlass,
                    component: AnyComponentWithIdentity(id: "close", component: AnyComponent(BundleIconComponent(
                        name: "Navigation/Close",
                        tintColor: .white
                    ))),
                    action: { [weak self] _ in
                        self?.component?.dismiss()
                    },
                    accessibility: ComponentAccessibility(label: strings.Common_Close, traits: .button)
                )),
                environment: {},
                containerSize: barButtonSize
            )
            self.place(self.closeButton, frame: CGRect(origin: CGPoint(x: sideInset, y: sideInset), size: closeButtonSize), transition: transition)
            
            let moreButtonSize = self.moreButton.update(
                transition: transition,
                component: AnyComponent(GlassBarButtonComponent(
                    size: barButtonSize,
                    backgroundColor: barButtonColor,
                    isDark: true,
                    state: .tintedGlass,
                    component: AnyComponentWithIdentity(id: "more", component: AnyComponent(Image(
                        image: usernameCardMoreImage,
                        tintColor: .white,
                        size: usernameCardMoreImage?.size
                    ))),
                    action: { [weak self] sourceView in
                        self?.openMenu(sourceView: sourceView)
                    },
                    accessibility: ComponentAccessibility(label: strings.Common_More, traits: .button)
                )),
                environment: {},
                containerSize: barButtonSize
            )
            self.place(self.moreButton, frame: CGRect(origin: CGPoint(x: availableSize.width - sideInset - moreButtonSize.width, y: sideInset), size: moreButtonSize), transition: transition)
            
            contentHeight += 18.0
            
            let font = Font.regular(15.0)
            let textColor = theme.list.itemPrimaryTextColor
            let secondaryColor = theme.list.itemSecondaryTextColor
            
            var tableItems: [TableComponent.Item] = []
            if component.isPreview {
                tableItems.append(TableComponent.Item(
                    id: "status",
                    title: alkuL("Сейчас", "Now", "当前", "الآن"),
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: alkuL("Обычный юзернейм", "Ordinary username", "普通用户名", "اسم مستخدم عادي"), font: font, textColor: textColor))))
                ))
                tableItems.append(TableComponent.Item(
                    id: "color",
                    title: alkuL("Цвет", "Color", "颜色", "اللون"),
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: "#" + String(format: "%06X", palette.center), font: font, textColor: textColor))))
                ))
            } else if let info {
                let coin = info.cryptoCurrency.isEmpty ? "TON" : info.cryptoCurrency
                if self.purchaseRates[username] == nil {
                    if coin == "TON" || coin == "GRAM" {
                        self.purchaseRates[username] = .loading
                        if let task = AlkuGramPurchaseRate.load(timestamp: info.purchaseDate, completion: { [weak self, weak state] rate in
                            guard let self else {
                                return
                            }
                            self.purchaseRates[username] = rate.flatMap { .loaded($0) } ?? .unavailable
                            state?.updated(transition: .immediate)
                        }) {
                            self.purchaseRateTasks.append(task)
                        }
                    } else {
                        self.purchaseRates[username] = .unavailable
                    }
                }
                
                var dollarText: String?
                var rateText: String?
                switch self.purchaseRates[username] {
                case let .loaded(rate):
                    let cents = Int64((rate * Double(info.cryptoCurrencyAmount) / 1_000_000_000.0 * 100.0).rounded())
                    dollarText = formatTonUsdValue(cents, divide: false, rate: 0.01, dateTimeFormat: environment.dateTimeFormat)
                    rateText = "$" + String(format: rate < 1.0 ? "%.4f" : "%.2f", rate).replacingOccurrences(of: ".", with: environment.dateTimeFormat.decimalSeparator)
                case .unavailable:
                    dollarText = formatTonUsdValue(info.currencyAmount, divide: false, rate: 0.01, dateTimeFormat: environment.dateTimeFormat)
                case .loading, nil:
                    rateText = "…"
                }
                
                let priceText = NSMutableAttributedString(string: formatTonAmountText(info.cryptoCurrencyAmount, dateTimeFormat: environment.dateTimeFormat), font: font, textColor: textColor)
                if let dollarText {
                    priceText.append(NSAttributedString(string: " ≈\(dollarText)", font: font, textColor: secondaryColor))
                }
                
                tableItems.append(TableComponent.Item(
                    id: "date",
                    title: alkuL("Дата покупки", "Purchased", "购买日期", "تاريخ الشراء"),
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: stringForDate(timestamp: info.purchaseDate, strings: strings), font: font, textColor: textColor))))
                ))
                tableItems.append(TableComponent.Item(
                    id: "price",
                    title: alkuL("Куплен за", "Bought for", "购买价格", "سعر الشراء"),
                    component: AnyComponent(HStack([
                        AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(name: "Peer Info/CollectibleTonSymbolInline", tintColor: theme.list.itemAccentColor))),
                        AnyComponentWithIdentity(id: "text", component: AnyComponent(MultilineTextComponent(text: .plain(priceText))))
                    ], spacing: 5.0))
                ))
                if let rateText {
                    tableItems.append(TableComponent.Item(
                        id: "rate",
                        title: alkuL("Курс тогда", "Rate then", "当时汇率", "السعر حينها"),
                        component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: rateText, font: font, textColor: textColor))))
                    ))
                }
                
                if let ownerAddress = info.ownerAddress, !ownerAddress.isEmpty {
                    let ownerText = ownerAddress.count > 20 ? "\(ownerAddress.prefix(6))…\(ownerAddress.suffix(6))" : ownerAddress
                    tableItems.append(TableComponent.Item(
                        id: "owner",
                        title: strings.Username_Link_Owner,
                        component: AnyComponent(PlainButtonComponent(
                            content: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: ownerText, font: font, textColor: textColor)))),
                            effectAlignment: .left,
                            action: { [weak self] in
                                guard let self, let component = self.component, let environment = self.environment else {
                                    return
                                }
                                UIPasteboard.general.string = ownerAddress
                                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                                environment.controller()?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: environment.strings.Gift_View_CopiedAddress), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                            },
                            animateScale: false
                        ))
                    ))
                }
                
                let canLink = self.canLink(username: username)
                let hasPendingPayment = UsernameBotPayments.shared.pendingBotId(context: component.context, username: username) != nil
                if canLink || info.assignedTo != nil || info.isAssignedToMyWallet {
                    var linkedItems: [AnyComponentWithIdentity<Empty>] = []
                    if let peer = info.assignedTo {
                        linkedItems.append(AnyComponentWithIdentity(id: "peer", component: AnyComponent(PlainButtonComponent(
                            content: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: peer.displayTitle(strings: strings, displayOrder: component.context.sharedContext.currentPresentationData.with { $0 }.nameDisplayOrder), font: font, textColor: theme.list.itemAccentColor)))),
                            effectAlignment: .left,
                            action: { [weak self] in
                                self?.openLinkedPeer(peer)
                            },
                            animateScale: false
                        ))))
                    } else if hasPendingPayment {
                        linkedItems.append(AnyComponentWithIdentity(id: "pending", component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Username_Link_PaymentPending, font: font, textColor: secondaryColor))))))
                    } else if info.isAssignedToMyWallet {
                        linkedItems.append(AnyComponentWithIdentity(id: "wallet", component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Username_Link_TargetWallet, font: font, textColor: textColor))))))
                    }
                    if canLink {
                        linkedItems.append(AnyComponentWithIdentity(id: "link", component: AnyComponent(PlainButtonComponent(
                            content: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: linkedItems.isEmpty ? strings.Username_Link_Action : strings.Username_Link_Change, font: Font.regular(11.0), textColor: theme.list.itemAccentColor)))),
                            background: AnyComponent(RoundedRectangle(color: theme.list.itemAccentColor.withMultipliedAlpha(0.1), cornerRadius: 9.0)),
                            minSize: CGSize(width: 1.0, height: 18.0),
                            contentInsets: UIEdgeInsets(top: 0.0, left: 7.0, bottom: 0.0, right: 7.0),
                            action: { [weak self] in
                                self?.openLinkTargets()
                            },
                            accessibility: ComponentAccessibility(label: strings.Username_Link_Action, traits: .button)
                        ))))
                    }
                    // The number of parts is in the id: TableComponent cannot change the kind of component under one id.
                    tableItems.append(TableComponent.Item(
                        id: "linked-\(linkedItems.map { "\($0.id)" }.joined(separator: "-"))",
                        title: strings.Username_Link_LinkedTo,
                        component: AnyComponent(HStack(linkedItems, spacing: 6.0))
                    ))
                    if info.isAssignedToMyWallet && (info.assignedTo != nil || hasPendingPayment) {
                        tableItems.append(TableComponent.Item(
                            id: "linked-wallet",
                            title: strings.Username_Link_AlsoLinkedTo,
                            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: strings.Username_Link_TargetWallet, font: font, textColor: textColor))))
                        ))
                    }
                }
            } else {
                // Ids of their own: TableComponent cannot change the kind of component under one id.
                for (id, title) in [("date-loading", alkuL("Дата покупки", "Purchased", "购买日期", "تاريخ الشراء")), ("price-loading", alkuL("Куплен за", "Bought for", "购买价格", "سعر الشراء"))] {
                    tableItems.append(TableComponent.Item(
                        id: id,
                        title: title,
                        component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: "…", font: font, textColor: secondaryColor))))
                    ))
                }
            }
            let tableSize = self.table.update(
                transition: transition,
                component: AnyComponent(TableComponent(theme: theme, items: tableItems)),
                environment: {},
                containerSize: CGSize(width: availableSize.width - sideInset * 2.0, height: 1000.0)
            )
            self.place(self.table, frame: CGRect(origin: CGPoint(x: sideInset, y: contentHeight), size: tableSize), transition: transition)
            contentHeight += tableSize.height
            contentHeight += 18.0
            
            // Who really holds it, as worked out in the profile (own wallet, rental, or unknown).
            if !component.isPreview, let note = alkuGramCollectibleNote(key: "username:\(username)") {
                let noteColor: UIColor
                switch note.kind {
                case .owned:
                    noteColor = UIColor(rgb: 0x34C759)
                case .rented:
                    noteColor = theme.list.itemDestructiveColor
                case .unknown:
                    noteColor = secondaryColor
                case .onSale:
                    noteColor = UIColor(rgb: 0x0A84FF)
                }
                let noteSize = self.note.update(
                    transition: .immediate,
                    component: AnyComponent(BalancedTextComponent(
                        text: .plain(NSAttributedString(string: note.text, font: Font.semibold(14.0), textColor: noteColor)),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.185
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width - (sideInset + 8.0) * 2.0, height: 1000.0)
                )
                self.place(self.note, frame: CGRect(origin: CGPoint(x: floor((availableSize.width - noteSize.width) * 0.5), y: contentHeight), size: noteSize), transition: .immediate)
                self.note.view?.isHidden = false
                contentHeight += noteSize.height
                contentHeight += 18.0
            } else {
                self.note.view?.isHidden = true
            }
            
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: environment.safeInsets.bottom, innerDiameter: 52.0, sideInset: 30.0)
            let copyButtonSize = self.copyButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                    ),
                    content: AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(
                        Text(text: strings.CollectibleItemInfo_ButtonCopyUsername, font: Font.semibold(17.0), color: theme.list.itemCheckColors.foregroundColor)
                    )),
                    isEnabled: true,
                    displaysProgress: false,
                    action: { [weak self] in
                        guard let self, let component = self.component, let environment = self.environment else {
                            return
                        }
                        UIPasteboard.general.string = "https://t.me/\(self.username)"
                        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                        environment.controller()?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: environment.strings.Conversation_LinkCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                        component.dismiss()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width - buttonInsets.left - buttonInsets.right, height: 52.0)
            )
            self.place(self.copyButton, frame: CGRect(origin: CGPoint(x: buttonInsets.left, y: contentHeight), size: copyButtonSize), transition: transition)
            contentHeight += copyButtonSize.height
            contentHeight += buttonInsets.bottom
            
            return CGSize(width: availableSize.width, height: contentHeight)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private let usernameCardMoreImage: UIImage? = generateImage(CGSize(width: 20.0, height: 4.0), rotatedContext: { size, context in
    context.clear(CGRect(origin: CGPoint(), size: size))
    context.setFillColor(UIColor.white.cgColor)
    for i in 0 ..< 3 {
        context.fillEllipse(in: CGRect(x: CGFloat(i) * 8.0, y: 0.0, width: 4.0, height: 4.0))
    }
})?.withRenderingMode(.alwaysTemplate)

private final class UsernameCardContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView
    
    init(sourceView: UIView) {
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}

extension UsernameCardContentComponent.View {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.pagePan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let component = self.component, component.usernames.count > 1 else {
            return false
        }
        let velocity = pan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 1.5
    }
}
