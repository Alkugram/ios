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

/// AlkuGram: the card of a collectible username, after Telegram for Android's: a header colored by the name, the
/// purchase in a table and a button that copies the link. Fragment and sharing are in the "…" menu.
final class UsernameCardContentComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let username: String
    let info: TelegramCollectibleItemInfo
    let dismiss: () -> Void
    
    init(context: AccountContext, username: String, info: TelegramCollectibleItemInfo, dismiss: @escaping () -> Void) {
        self.context = context
        self.username = username
        self.info = info
        self.dismiss = dismiss
    }
    
    static func ==(lhs: UsernameCardContentComponent, rhs: UsernameCardContentComponent) -> Bool {
        return lhs.context === rhs.context && lhs.username == rhs.username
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
        
        /// The coin's dollar rate at the purchase, loaded once. Telegram's own dollar figure is at today's rate, so it
        /// only stands in where there is no history.
        private enum PurchaseRate {
            case loading
            case loaded(Double)
            case unavailable
        }
        private var purchaseRate: PurchaseRate?
        private var purchaseRateTask: URLSessionDataTask?
        
        deinit {
            self.purchaseRateTask?.cancel()
        }
        
        private func place(_ componentView: ComponentView<Empty>, frame: CGRect, transition: ComponentTransition) {
            guard let view = componentView.view else {
                return
            }
            if view.superview == nil {
                self.addSubview(view)
            }
            transition.setFrame(view: view, frame: frame)
        }
        
        private func openMenu(sourceView: UIView) {
            guard let component = self.component, let controller = self.environment?.controller() else {
                return
            }
            let context = component.context
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let link = "https://t.me/\(component.username)"
            let username = component.username
            let fragmentUrl = component.info.url
            let dismiss = component.dismiss
            
            var items: [ContextMenuItem] = []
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
            self.component = component
            
            let environment = environment[EnvironmentType.self].value
            self.environment = environment
            
            let theme = environment.theme
            let strings = environment.strings
            let sideInset: CGFloat = 16.0
            let palette = UsernameCardPalette.palette(username: component.username)
            
            var contentHeight: CGFloat = 0.0
            
            let headerSize = self.header.update(
                transition: transition,
                component: AnyComponent(UsernameCardHeaderComponent(
                    username: component.username,
                    subtitle: alkuL("Коллекционный юзернейм", "Collectible username", "收藏用户名", "اسم مستخدم قابل للجمع"),
                    palette: palette
                )),
                environment: {},
                containerSize: CGSize(width: availableSize.width, height: 208.0)
            )
            self.place(self.header, frame: CGRect(origin: CGPoint(), size: headerSize), transition: transition)
            contentHeight += headerSize.height
            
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
            
            let coin = component.info.cryptoCurrency.isEmpty ? "TON" : component.info.cryptoCurrency
            if self.purchaseRate == nil {
                if coin == "TON" || coin == "GRAM" {
                    self.purchaseRate = .loading
                    self.purchaseRateTask = AlkuGramPurchaseRate.load(timestamp: component.info.purchaseDate, completion: { [weak self, weak state] rate in
                        guard let self else {
                            return
                        }
                        self.purchaseRate = rate.flatMap { .loaded($0) } ?? .unavailable
                        state?.updated(transition: .immediate)
                    })
                } else {
                    self.purchaseRate = .unavailable
                }
            }
            
            let font = Font.regular(15.0)
            let textColor = theme.list.itemPrimaryTextColor
            let secondaryColor = theme.list.itemSecondaryTextColor
            
            var dollarText: String?
            var rateText: String?
            switch self.purchaseRate {
            case let .loaded(rate):
                let cents = Int64((rate * Double(component.info.cryptoCurrencyAmount) / 1_000_000_000.0 * 100.0).rounded())
                dollarText = formatTonUsdValue(cents, divide: false, rate: 0.01, dateTimeFormat: environment.dateTimeFormat)
                rateText = "$" + String(format: rate < 1.0 ? "%.4f" : "%.2f", rate).replacingOccurrences(of: ".", with: environment.dateTimeFormat.decimalSeparator)
            case .unavailable:
                dollarText = formatTonUsdValue(component.info.currencyAmount, divide: false, rate: 0.01, dateTimeFormat: environment.dateTimeFormat)
            case .loading, nil:
                rateText = "…"
            }
            
            let priceText = NSMutableAttributedString(string: formatTonAmountText(component.info.cryptoCurrencyAmount, dateTimeFormat: environment.dateTimeFormat), font: font, textColor: textColor)
            if let dollarText {
                priceText.append(NSAttributedString(string: " ≈\(dollarText)", font: font, textColor: secondaryColor))
            }
            
            var tableItems: [TableComponent.Item] = [
                TableComponent.Item(
                    id: "date",
                    title: alkuL("Дата покупки", "Purchased", "购买日期", "تاريخ الشراء"),
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: stringForDate(timestamp: component.info.purchaseDate, strings: strings), font: font, textColor: textColor))))
                ),
                TableComponent.Item(
                    id: "price",
                    title: alkuL("Куплен за", "Bought for", "购买价格", "سعر الشراء"),
                    component: AnyComponent(HStack([
                        AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(name: "Peer Info/CollectibleTonSymbolInline", tintColor: theme.list.itemAccentColor))),
                        AnyComponentWithIdentity(id: "text", component: AnyComponent(MultilineTextComponent(text: .plain(priceText))))
                    ], spacing: 5.0))
                )
            ]
            if let rateText {
                tableItems.append(TableComponent.Item(
                    id: "rate",
                    title: alkuL("Курс тогда", "Rate then", "当时汇率", "السعر حينها"),
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: rateText, font: font, textColor: textColor))))
                ))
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
            if let note = alkuGramCollectibleNote(key: "username:\(component.username)") {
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
                contentHeight += noteSize.height
                contentHeight += 18.0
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
                        UIPasteboard.general.string = "https://t.me/\(component.username)"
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
