import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import ComponentFlow
import ButtonComponent
import UndoUI
import WalletContext
import WalletCardComponent
import TelegramUIPreferences

/// AlkuGram: another user's wallet as a card. It flies out of the profile's balance pill, turning over, settles in
/// the middle of the blurred profile with "Send Money" under it, and flies back when dismissed. An AlkuGram user's
/// card wears the look they gave it (skin, gift backdrop, gifts), fetched from AlkuGram's server.
public final class AlkuGramWalletCardViewer: ViewController {
    private let context: AccountContext
    private let userId: Int64
    private let name: String
    private let address: String
    private let nanograms: Int64?
    private let usd: Double?
    private weak var sourceView: UIView?
    private let send: (() -> Void)?
    private let presentationData: PresentationData

    private let blurView = UIVisualEffectView(effect: nil)
    private let dimView = UIView()
    private let cardContainer = UIView()
    private let card = ComponentView<Empty>()
    private let sendButton = ComponentView<Empty>()
    private var decorator: AlkuGramCardGiftDecorator?
    private var appearance: AlkuGramCardAppearance?
    private let appearanceDisposable = MetaDisposable()
    private var validLayout: ContainerViewLayout?
    private var isDismissing = false
    private var didAnimateIn = false

    public init(context: AccountContext, userId: Int64, name: String, address: String, nanograms: Int64?, usd: Double?, sourceView: UIView?, send: (() -> Void)?) {
        self.context = context
        self.userId = userId
        self.name = name
        self.address = address
        self.nanograms = nanograms
        self.usd = usd
        self.sourceView = sourceView
        self.send = send
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: nil)
        self.statusBar.statusBarStyle = .White
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.appearanceDisposable.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = .clear
        self.displayNodeDidLoad()

        let view = self.displayNode.view
        self.blurView.frame = view.bounds
        self.blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(self.blurView)
        self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.35)
        self.dimView.alpha = 0.0
        self.dimView.frame = view.bounds
        self.dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(self.dimView)
        self.cardContainer.layer.allowsEdgeAntialiasing = true
        view.addSubview(self.cardContainer)

        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.backgroundTapped(_:))))

        self.appearanceDisposable.set((AlkuGramCardAppearanceSync.shared.appearance(userId: self.userId)
        |> deliverOnMainQueue).start(next: { [weak self] appearance in
            guard let self, let appearance, appearance != self.appearance else {
                return
            }
            self.appearance = appearance
            self.decorator = nil
            if let layout = self.validLayout {
                self.update(layout: layout, transition: .immediate)
            }
        }))
    }

    @objc private func backgroundTapped(_ recognizer: UITapGestureRecognizer) {
        let location = recognizer.location(in: self.displayNode.view)
        if self.cardContainer.frame.contains(location) {
            return
        }
        if let buttonView = self.sendButton.view, buttonView.frame.insetBy(dx: -8.0, dy: -8.0).contains(location) {
            return
        }
        self.dismissAnimated(completion: nil)
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let isFirst = self.validLayout == nil
        self.validLayout = layout
        self.update(layout: layout, transition: .immediate)
        if isFirst {
            DispatchQueue.main.async {
                self.animateIn()
            }
        }
    }

    private var buttonPalette: AlkuGramCardPalette {
        let isDark = self.presentationData.theme.overallDarkAppearance
        if let backdrop = self.appearance?.gifts?.backdrop {
            return backdrop.backdrop.palette(isDark: isDark)
        }
        if let appearance = self.appearance, !appearance.skin.isStandard {
            return appearance.skin.palette(art: self.art, isDark: isDark)
        }
        return .telegram
    }

    private var art: UIImage? {
        if case let .mtwCard(_, _, cardType, _) = self.appearance?.skin {
            return AlkuGramMtwCardArtwork.image(attributes: self.appearance?.traits ?? [:], cardType: cardType)
        }
        return nil
    }

    private func update(layout: ContainerViewLayout, transition: ComponentTransition) {
        let sideInset: CGFloat = 16.0
        let width = layout.size.width - layout.safeInsets.left - layout.safeInsets.right - sideInset * 2.0
        var fiatRate: WalletContext.FiatRate?
        if let nanograms = self.nanograms, let usd = self.usd, nanograms > 0 {
            fiatRate = WalletContext.FiatRate(unitsPerUsd: 1.0, unitsPerGram: usd / (Double(nanograms) / 1_000_000_000.0))
        }
        let cardSize = self.card.update(
            transition: transition,
            component: AnyComponent(WalletCardComponent(
                balance: self.nanograms,
                fiatCurrency: .usd,
                fiatRate: fiatRate,
                dateTimeFormat: self.presentationData.dateTimeFormat,
                name: self.name,
                address: self.address,
                isVisible: true,
                alkuGramSkinOverride: self.appearance?.skin ?? .standard,
                alkuGramArtOverride: self.art,
                qrPressed: { [weak self] in
                    self?.copyAddress()
                }
            )),
            environment: {},
            containerSize: CGSize(width: width, height: layout.size.height)
        )
        let cardFrame = CGRect(x: floor((layout.size.width - cardSize.width) / 2.0), y: floor(layout.size.height * 0.42 - cardSize.height / 2.0), width: cardSize.width, height: cardSize.height)
        if self.cardContainer.bounds.size != cardSize {
            self.cardContainer.bounds = CGRect(origin: .zero, size: cardSize)
        }
        if !self.isDismissing && (self.didAnimateIn || self.cardContainer.layer.animationKeys()?.isEmpty ?? true) {
            self.cardContainer.center = CGPoint(x: cardFrame.midX, y: cardFrame.midY)
        }
        if let cardView = self.card.view {
            if cardView.superview == nil {
                self.cardContainer.addSubview(cardView)
            }
            cardView.frame = CGRect(origin: .zero, size: cardSize)
            if let cardView = cardView as? WalletCardComponent.View, self.decorator == nil, let gifts = self.appearance?.gifts {
                let decorator = AlkuGramCardGiftDecorator(context: self.context, layout: gifts, isReadOnly: true)
                decorator.attach(cardView: cardView)
                self.decorator = decorator
            }
        }

        if self.send != nil {
            let palette = self.buttonPalette
            let fill = palette.applies ? palette.accent : self.presentationData.theme.list.itemCheckColors.fillColor
            let foreground = palette.applies ? palette.buttonText : self.presentationData.theme.list.itemCheckColors.foregroundColor
            let buttonSize = self.sendButton.update(
                transition: transition,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(style: .glass, color: fill, foreground: foreground, pressedColor: fill.withMultipliedAlpha(0.9)),
                    content: AnyComponentWithIdentity(id: "title", component: AnyComponent(Text(text: self.presentationData.strings.Wallet_SendMoney, font: Font.semibold(17.0), color: foreground))),
                    action: { [weak self] in
                        self?.sendPressed()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: width, height: 52.0)
            )
            if let buttonView = self.sendButton.view {
                if buttonView.superview == nil {
                    buttonView.alpha = 0.0
                    self.displayNode.view.addSubview(buttonView)
                }
                let bottomInset = max(layout.intrinsicInsets.bottom, layout.safeInsets.bottom) + 16.0
                buttonView.frame = CGRect(x: floor((layout.size.width - buttonSize.width) / 2.0), y: layout.size.height - bottomInset - buttonSize.height, width: buttonSize.width, height: buttonSize.height)
            }
        }
    }

    private func sourceFrame() -> CGRect? {
        guard let sourceView = self.sourceView, sourceView.window != nil else {
            return nil
        }
        return sourceView.convert(sourceView.bounds, to: self.displayNode.view)
    }

    /// The card's starting pose: shrunk to the pill, tilted and turned edge-on.
    private func collapsedTransform(scale: CGFloat) -> CATransform3D {
        var transform = CATransform3DIdentity
        transform.m34 = -1.0 / 900.0
        transform = CATransform3DScale(transform, scale, scale, 1.0)
        transform = CATransform3DRotate(transform, -0.5, 0.0, 0.0, 1.0)
        transform = CATransform3DRotate(transform, .pi * 0.42, 0.0, 1.0, 0.0)
        return transform
    }

    private func animateIn() {
        guard !self.didAnimateIn else {
            return
        }
        self.didAnimateIn = true
        let target = self.cardContainer.center
        let size = self.cardContainer.bounds.size
        UIView.animate(withDuration: 0.35, animations: {
            self.blurView.effect = UIBlurEffect(style: .dark)
            self.dimView.alpha = 1.0
            self.sendButton.view?.alpha = 1.0
        })
        if let source = self.sourceFrame(), size.width > 0.0 {
            let scale = max(0.08, min(0.35, source.width / size.width))
            self.cardContainer.center = CGPoint(x: source.midX, y: source.midY)
            self.cardContainer.layer.transform = self.collapsedTransform(scale: scale)
            self.cardContainer.alpha = 0.0
            UIView.animate(withDuration: 0.12, animations: {
                self.cardContainer.alpha = 1.0
            })
            UIView.animate(withDuration: 0.62, delay: 0.0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.0, options: [.allowUserInteraction], animations: {
                self.cardContainer.center = target
                self.cardContainer.layer.transform = CATransform3DIdentity
            })
        } else {
            self.cardContainer.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            self.cardContainer.alpha = 0.0
            UIView.animate(withDuration: 0.45, delay: 0.0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.0, options: [], animations: {
                self.cardContainer.transform = .identity
                self.cardContainer.alpha = 1.0
            })
        }
    }

    private func dismissAnimated(completion: (() -> Void)?) {
        guard !self.isDismissing else {
            return
        }
        self.isDismissing = true
        UIView.animate(withDuration: 0.3, animations: {
            self.blurView.effect = nil
            self.dimView.alpha = 0.0
            self.sendButton.view?.alpha = 0.0
        })
        let finish = { [weak self] in
            self?.presentingViewController?.dismiss(animated: false)
            self?.dismiss()
            completion?()
        }
        if let source = self.sourceFrame(), self.cardContainer.bounds.width > 0.0 {
            let scale = max(0.08, min(0.35, source.width / self.cardContainer.bounds.width))
            UIView.animate(withDuration: 0.42, delay: 0.0, options: [.curveEaseIn], animations: {
                self.cardContainer.center = CGPoint(x: source.midX, y: source.midY)
                self.cardContainer.layer.transform = self.collapsedTransform(scale: scale)
            }, completion: { _ in
                finish()
            })
            UIView.animate(withDuration: 0.12, delay: 0.32, options: [], animations: {
                self.cardContainer.alpha = 0.0
            })
        } else {
            UIView.animate(withDuration: 0.25, animations: {
                self.cardContainer.alpha = 0.0
                self.cardContainer.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
            }, completion: { _ in
                finish()
            })
        }
    }

    private func sendPressed() {
        let send = self.send
        self.dismissAnimated(completion: {
            send?()
        })
    }

    private func copyAddress() {
        UIPasteboard.general.string = self.address
        let undo = UndoOverlayController(presentationData: self.presentationData, content: .copy(text: self.presentationData.strings.Wallet_AddressCopied), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false })
        self.present(undo, in: .current)
    }
}
