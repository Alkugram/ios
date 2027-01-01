import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import ButtonComponent
import MultilineTextComponent
import ScreenCaptureDetection

/// The chats login and verification codes come to.
func chatHasSecurityCodes(_ chatLocation: ChatLocation) -> Bool {
    guard case let .peer(peerId) = chatLocation else {
        return false
    }
    return peerId.isTelegramNotifications || peerId.isVerificationCodes
}

/// Whether a code on screen could reach somebody else now: a call is on (one still ringing here is not), or the screen
/// is recorded or mirrored.
func securityCodesAreExposed(context: AccountContext) -> Signal<Bool, NoError> {
    #if DEBUG
    // The simulator has neither calls nor a recording an app can see.
    if ProcessInfo.processInfo.environment["TG_SECURITY_CODES_EXPOSED"] == "1" {
        return .single(true)
    }
    #endif
    let isInCall: Signal<Bool, NoError>
    if let callManager = context.sharedContext.callManager {
        let isInPersonalCall = callManager.currentCallSignal
        |> mapToSignal { call -> Signal<Bool, NoError> in
            guard let call else {
                return .single(false)
            }
            return call.state
            |> map { state -> Bool in
                switch state.state {
                case .ringing, .terminating, .terminated:
                    return false
                default:
                    return true
                }
            }
        }
        isInCall = combineLatest(isInPersonalCall, callManager.currentGroupCallSignal |> map { $0 != nil })
        |> map { $0 || $1 }
    } else {
        isInCall = .single(false)
    }
    return combineLatest(isInCall, screenRecordingActive())
    |> map { $0 || $1 }
    |> distinctUntilChanged
}

/// Covers the whole chat with the login codes: a shield, why the chat is hidden, and the way back. The messages are
/// under an opaque background, so nothing of them reaches a recording.
final class ChatSecurityCodeOverlayView: UIView {
    private static let shieldSize = CGSize(width: 72.0, height: 80.0)

    private let contentView = UIView()
    private let shieldView = UIImageView()
    private let titleText = ComponentView<Empty>()
    private let texts: [ComponentView<Empty>] = [ComponentView(), ComponentView(), ComponentView(), ComponentView()]
    private let button = ComponentView<Empty>()
    private let goBack: () -> Void

    init(goBack: @escaping () -> Void) {
        self.goBack = goBack

        super.init(frame: CGRect())

        self.shieldView.image = generateSecurityShield(size: Self.shieldSize)
        self.contentView.addSubview(self.shieldView)
        self.addSubview(self.contentView)
        self.accessibilityViewIsModal = true
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    /// Nothing under the overlay takes a touch.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isUserInteractionEnabled, !self.isHidden, self.bounds.contains(point) else {
            return nil
        }
        return super.hitTest(point, with: event) ?? self
    }

    func update(size: CGSize, insets: UIEdgeInsets, theme: PresentationTheme, strings: PresentationStrings, showsButton: Bool) {
        self.backgroundColor = theme.list.plainBackgroundColor

        let textWidth = max(1.0, min(360.0, size.width - insets.left - insets.right - 48.0))
        let contentWidth = size.width - insets.left - insets.right
        var y: CGFloat = 0.0
        self.shieldView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((contentWidth - Self.shieldSize.width) * 0.5), y: y), size: Self.shieldSize)
        y += Self.shieldSize.height + 20.0

        func place(_ view: ComponentView<Empty>, text: String, font: UIFont, color: UIColor, spacing: CGFloat) {
            let textSize = view.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: text, font: font, textColor: color)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.15
                )),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )
            if let textView = view.view {
                if textView.superview == nil {
                    self.contentView.addSubview(textView)
                }
                textView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((contentWidth - textSize.width) * 0.5), y: y), size: textSize)
            }
            y += textSize.height + spacing
        }
        place(self.titleText, text: strings.Chat_SecurityCode_Title, font: Font.bold(22.0), color: theme.list.itemPrimaryTextColor, spacing: 12.0)
        place(self.texts[0], text: strings.Chat_SecurityCode_Hidden, font: Font.regular(15.0), color: theme.list.itemPrimaryTextColor, spacing: 14.0)
        place(self.texts[1], text: strings.Chat_SecurityCode_Code, font: Font.regular(15.0), color: theme.list.itemPrimaryTextColor, spacing: 14.0)
        place(self.texts[2], text: strings.Chat_SecurityCode_Warning, font: Font.regular(15.0), color: theme.list.itemPrimaryTextColor, spacing: 14.0)
        place(self.texts[3], text: strings.Chat_SecurityCode_Never, font: Font.semibold(15.0), color: theme.list.itemPrimaryTextColor, spacing: 0.0)
        let contentHeight = y

        let buttonHeight: CGFloat = 52.0
        let buttonInset: CGFloat = 30.0
        let buttonBottomInset = max(16.0, insets.bottom)
        var bottom = size.height - insets.bottom
        if showsButton {
            let goBack = self.goBack
            let buttonWidth = min(420.0, contentWidth - buttonInset * 2.0)
            let buttonSize = self.button.update(
                transition: .immediate,
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: theme.list.itemCheckColors.fillColor,
                        foreground: theme.list.itemCheckColors.foregroundColor,
                        pressedColor: theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                    ),
                    content: AnyComponentWithIdentity(id: AnyHashable("back"), component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: strings.Chat_SecurityCode_GoBack, font: Font.semibold(17.0), textColor: theme.list.itemCheckColors.foregroundColor))
                    ))),
                    action: {
                        goBack()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, buttonWidth), height: buttonHeight)
            )
            if let buttonView = self.button.view {
                if buttonView.superview == nil {
                    self.addSubview(buttonView)
                }
                let buttonFrame = CGRect(origin: CGPoint(x: insets.left + floorToScreenPixels((contentWidth - buttonSize.width) * 0.5), y: size.height - buttonBottomInset - buttonSize.height), size: buttonSize)
                buttonView.frame = buttonFrame
                bottom = buttonFrame.minY - 16.0
            }
        } else {
            self.button.view?.removeFromSuperview()
        }

        // Centred between the top and the button; in a short window (a phone on its side) the whole block scales down to
        // fit rather than being cut.
        let availableHeight = max(1.0, bottom - insets.top - 16.0)
        let scale = min(1.0, availableHeight / max(1.0, contentHeight))
        self.contentView.bounds = CGRect(origin: CGPoint(), size: CGSize(width: contentWidth, height: contentHeight))
        self.contentView.center = CGPoint(x: insets.left + contentWidth * 0.5, y: insets.top + 8.0 + availableHeight * 0.5)
        self.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
}

/// An orange shield with an exclamation mark.
private func generateSecurityShield(size: CGSize) -> UIImage? {
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        let path = UIBezierPath()
        path.move(to: CGPoint(x: size.width * 0.5, y: 0.0))
        path.addCurve(to: CGPoint(x: size.width, y: size.height * 0.16), controlPoint1: CGPoint(x: size.width * 0.64, y: size.height * 0.1), controlPoint2: CGPoint(x: size.width * 0.82, y: size.height * 0.15))
        path.addLine(to: CGPoint(x: size.width, y: size.height * 0.46))
        path.addCurve(to: CGPoint(x: size.width * 0.5, y: size.height), controlPoint1: CGPoint(x: size.width, y: size.height * 0.73), controlPoint2: CGPoint(x: size.width * 0.78, y: size.height * 0.91))
        path.addCurve(to: CGPoint(x: 0.0, y: size.height * 0.46), controlPoint1: CGPoint(x: size.width * 0.22, y: size.height * 0.91), controlPoint2: CGPoint(x: 0.0, y: size.height * 0.73))
        path.addLine(to: CGPoint(x: 0.0, y: size.height * 0.16))
        path.addCurve(to: CGPoint(x: size.width * 0.5, y: 0.0), controlPoint1: CGPoint(x: size.width * 0.18, y: size.height * 0.15), controlPoint2: CGPoint(x: size.width * 0.36, y: size.height * 0.1))
        path.close()

        context.saveGState()
        context.addPath(path.cgPath)
        context.clip()
        let colors = [UIColor(rgb: 0xfd993a).cgColor, UIColor(rgb: 0xfe6a3d).cgColor] as CFArray
        var locations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
            context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: [])
        }
        context.restoreGState()

        context.setFillColor(UIColor.white.cgColor)
        let barWidth: CGFloat = 7.0
        context.addPath(UIBezierPath(roundedRect: CGRect(x: (size.width - barWidth) * 0.5, y: size.height * 0.26, width: barWidth, height: size.height * 0.27), cornerRadius: barWidth * 0.5).cgPath)
        context.fillPath()
        let dotSize: CGFloat = 8.0
        context.fillEllipse(in: CGRect(x: (size.width - dotSize) * 0.5, y: size.height * 0.60, width: dotSize, height: dotSize))
    })
}
