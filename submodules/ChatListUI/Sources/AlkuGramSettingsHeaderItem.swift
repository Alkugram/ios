import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramPresentationData
import ItemListUI
import ComponentFlow
import AppBundle
import PremiumStarComponent

/// AlkuGram settings header: the logo as a 3D coin with the Telegram Premium star's motion
/// (spin on open, idle re-spins, drag to rotate, flick to burst particles) in our blue palette.
final class AlkuGramSettingsHeaderItem: ItemListControllerHeaderItem {
    let theme: PresentationTheme
    let title: String
    let text: String

    init(theme: PresentationTheme, title: String, text: String) {
        self.theme = theme
        self.title = title
        self.text = text
    }

    func isEqual(to: ItemListControllerHeaderItem) -> Bool {
        if let item = to as? AlkuGramSettingsHeaderItem {
            return self.theme === item.theme && self.title == item.title && self.text == item.text
        } else {
            return false
        }
    }

    func node(current: ItemListControllerHeaderItemNode?) -> ItemListControllerHeaderItemNode {
        if let current = current as? AlkuGramSettingsHeaderItemNode {
            current.item = self
            return current
        } else {
            return AlkuGramSettingsHeaderItemNode(item: self)
        }
    }
}

private let titleFont = Font.bold(28.0)
private let textFont = Font.regular(15.0)

private let logoImage: UIImage? = UIImage(bundleImageName: "AlkuGram/Logo")

private let logoParticleColors: [UIColor] = [
    UIColor(rgb: 0x2a7bff),
    UIColor(rgb: 0x4fb3ff),
    UIColor(rgb: 0x1f5bff),
    UIColor(rgb: 0x7cc8ff),
    UIColor(rgb: 0xbfe3ff),
    UIColor(rgb: 0x8fd0ff),
    UIColor(rgb: 0x5c9dff)
]

private let logoAreaHeight: CGFloat = 220.0

final class AlkuGramSettingsHeaderItemNode: ItemListControllerHeaderItemNode {
    private let titleNode: ImmediateTextNode
    private let textNode: ImmediateTextNode

    private var hostView: ComponentHostView<Empty>?

    private var component: AnyComponent<Empty>?
    private var validLayout: ContainerViewLayout?

    fileprivate var item: AlkuGramSettingsHeaderItem {
        didSet {
            self.updateItem()
            if let layout = self.validLayout {
                let _ = self.updateLayout(layout: layout, transition: .immediate)
            }
        }
    }

    init(item: AlkuGramSettingsHeaderItem) {
        self.item = item

        self.titleNode = ImmediateTextNode()
        self.titleNode.isUserInteractionEnabled = false
        self.titleNode.contentsScale = UIScreen.main.scale

        self.textNode = ImmediateTextNode()
        self.textNode.isUserInteractionEnabled = false
        self.textNode.contentsScale = UIScreen.main.scale
        self.textNode.maximumNumberOfLines = 0
        self.textNode.textAlignment = .center

        super.init()

        self.addSubnode(self.textNode)
        self.addSubnode(self.titleNode)

        self.updateItem()
    }

    override func didLoad() {
        super.didLoad()

        let hostView = ComponentHostView<Empty>()
        self.hostView = hostView
        self.view.insertSubview(hostView, at: 0)

        if let layout = self.validLayout, let component = self.component {
            let size = hostView.update(
                transition: .immediate,
                component: component,
                environment: {},
                containerSize: CGSize(width: min(414.0, layout.size.width), height: logoAreaHeight)
            )
            hostView.bounds = CGRect(origin: .zero, size: size)
        }
    }

    private func updateItem() {
        self.titleNode.attributedText = NSAttributedString(string: self.item.title, font: titleFont, textColor: self.item.theme.list.itemPrimaryTextColor, paragraphAlignment: .center)
        self.textNode.attributedText = NSAttributedString(string: self.item.text, font: textFont, textColor: self.item.theme.list.freeTextColor, paragraphAlignment: .center)
    }

    override func updateContentOffset(_ contentOffset: CGFloat, transition: ContainedViewLayoutTransition) {
        guard let layout = self.validLayout else {
            return
        }
        let navigationHeight: CGFloat = 56.0
        let statusBarHeight = layout.statusBarHeight ?? 0.0
        let topInset = statusBarHeight + navigationHeight - 20.0

        if let view = self.hostView {
            transition.updatePosition(layer: view.layer, position: CGPoint(x: layout.size.width / 2.0, y: -contentOffset + topInset + logoAreaHeight / 2.0 - 30.0))
        }
        transition.updatePosition(node: self.titleNode, position: CGPoint(x: layout.size.width / 2.0, y: -contentOffset + topInset + logoAreaHeight - 18.0))
        transition.updatePosition(node: self.textNode, position: CGPoint(x: layout.size.width / 2.0, y: -contentOffset + topInset + logoAreaHeight + 22.0))
    }

    override func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) -> CGFloat {
        let sideInset: CGFloat = 24.0
        let constrainedSize = CGSize(width: layout.size.width - sideInset * 2.0, height: CGFloat.greatestFiniteMagnitude)
        let titleSize = self.titleNode.updateLayout(constrainedSize)
        let textSize = self.textNode.updateLayout(constrainedSize)

        let component = AnyComponent(PremiumStarComponent(
            theme: self.item.theme,
            isIntro: true,
            isVisible: true,
            hasIdleAnimations: true,
            backgroundColor: self.item.theme.list.blocksBackgroundColor,
            logoImage: logoImage,
            logoParticleColors: logoParticleColors
        ))
        if let hostView = self.hostView {
            let size = hostView.update(
                transition: .immediate,
                component: component,
                environment: {},
                containerSize: CGSize(width: min(414.0, layout.size.width), height: logoAreaHeight)
            )
            hostView.bounds = CGRect(origin: .zero, size: size)
        }

        self.titleNode.bounds = CGRect(origin: .zero, size: titleSize)
        self.textNode.bounds = CGRect(origin: .zero, size: textSize)

        self.component = component
        self.validLayout = layout

        return logoAreaHeight + textSize.height + 30.0
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if let hostView = self.hostView, hostView.frame.contains(point) {
            return true
        } else {
            return super.point(inside: point, with: event)
        }
    }
}
