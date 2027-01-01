import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import MultilineTextComponent

/// "Translate posts in other languages into …?" among For You's posts: a centred question over its two answers, in the
/// look of the interests block.
public final class NewsTranslateOfferComponent: Component {
    public let theme: PresentationTheme
    public let title: String
    public let acceptTitle: String
    public let declineTitle: String
    public let answer: (Bool) -> Void

    public init(theme: PresentationTheme, title: String, acceptTitle: String, declineTitle: String, answer: @escaping (Bool) -> Void) {
        self.theme = theme
        self.title = title
        self.acceptTitle = acceptTitle
        self.declineTitle = declineTitle
        self.answer = answer
    }

    public static func ==(lhs: NewsTranslateOfferComponent, rhs: NewsTranslateOfferComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.title == rhs.title && lhs.acceptTitle == rhs.acceptTitle && lhs.declineTitle == rhs.declineTitle
    }

    private final class AnswerButton: HighlightTrackingButton {
        let label = UILabel()
        var pressed: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.clipsToBounds = true
            self.addSubview(self.label)
            self.addTarget(self, action: #selector(self.tapped), for: .touchUpInside)
            self.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                self.layer.removeAnimation(forKey: "opacity")
                self.alpha = highlighted ? 0.6 : 1.0
                if !highlighted {
                    self.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
                }
            }
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func tapped() {
            self.pressed?()
        }

        func update(title: String, textColor: UIColor, backgroundColor: UIColor, height: CGFloat) -> CGSize {
            self.label.text = title
            self.label.font = Font.semibold(14.0)
            self.label.textColor = textColor
            self.backgroundColor = backgroundColor
            self.layer.cornerRadius = height * 0.5
            self.accessibilityLabel = title
            let labelSize = self.label.sizeThatFits(CGSize(width: 200.0, height: height))
            let size = CGSize(width: ceil(labelSize.width) + 32.0, height: height)
            self.label.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - labelSize.width) * 0.5), y: floorToScreenPixels((height - labelSize.height) * 0.5)), size: labelSize)
            return size
        }
    }

    public final class View: UIView {
        private let titleView = ComponentView<Empty>()
        private let acceptButton = AnswerButton(frame: CGRect())
        private let declineButton = AnswerButton(frame: CGRect())
        private let separatorLayer = SimpleLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.declineButton)
            self.addSubview(self.acceptButton)
            self.layer.addSublayer(self.separatorLayer)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(component: NewsTranslateOfferComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let theme = component.theme
            let sideInset: CGFloat = 16.0
            let topInset: CGFloat = 12.0
            let bottomInset: CGFloat = 14.0
            let contentSpacing: CGFloat = 12.0
            let buttonSpacing: CGFloat = 8.0
            let buttonHeight: CGFloat = 34.0

            let titleSize = self.titleView.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.semibold(15.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 3
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - sideInset * 2.0 - 16.0), height: 100.0)
            )
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) * 0.5), y: topInset), size: titleSize)
            if let view = self.titleView.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: titleFrame)
            }

            let answer = component.answer
            self.acceptButton.pressed = {
                answer(true)
            }
            self.declineButton.pressed = {
                answer(false)
            }
            let declineSize = self.declineButton.update(title: component.declineTitle, textColor: theme.list.itemAccentColor, backgroundColor: theme.list.itemAccentColor.withMultipliedAlpha(0.1), height: buttonHeight)
            let acceptSize = self.acceptButton.update(title: component.acceptTitle, textColor: theme.list.itemCheckColors.foregroundColor, backgroundColor: theme.list.itemAccentColor, height: buttonHeight)
            let buttonsY = titleFrame.maxY + contentSpacing
            let buttonsX = floorToScreenPixels((availableSize.width - declineSize.width - buttonSpacing - acceptSize.width) * 0.5)
            self.declineButton.frame = CGRect(origin: CGPoint(x: buttonsX, y: buttonsY), size: declineSize)
            self.acceptButton.frame = CGRect(origin: CGPoint(x: buttonsX + declineSize.width + buttonSpacing, y: buttonsY), size: acceptSize)

            let height = buttonsY + buttonHeight + bottomInset
            self.separatorLayer.backgroundColor = theme.list.itemPlainSeparatorColor.cgColor
            transition.setFrame(layer: self.separatorLayer, frame: CGRect(x: sideInset, y: height - UIScreenPixel, width: availableSize.width - sideInset * 2.0, height: UIScreenPixel))
            return CGSize(width: availableSize.width, height: height)
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
