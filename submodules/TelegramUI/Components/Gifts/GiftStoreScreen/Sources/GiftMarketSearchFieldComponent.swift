import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent

/// The market's search field: a glass capsule under the navigation bar, a plain one inside a sheet.
final class GiftMarketSearchFieldComponent: Component {
    enum Style {
        case glass
        case plain
    }
    
    let theme: PresentationTheme
    let placeholder: String
    let clearTitle: String
    let style: Style
    let updated: (String) -> Void
    
    init(theme: PresentationTheme, placeholder: String, clearTitle: String, style: Style, updated: @escaping (String) -> Void) {
        self.theme = theme
        self.placeholder = placeholder
        self.clearTitle = clearTitle
        self.style = style
        self.updated = updated
    }
    
    static func ==(lhs: GiftMarketSearchFieldComponent, rhs: GiftMarketSearchFieldComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.placeholder == rhs.placeholder && lhs.clearTitle == rhs.clearTitle && lhs.style == rhs.style
    }
    
    final class View: UIView, UITextFieldDelegate {
        private let plainBackgroundView = UIView()
        private var glassBackgroundView: GlassBackgroundView?
        private let iconView = UIImageView(image: UIImage(bundleImageName: "Components/Search Bar/Loupe")?.withRenderingMode(.alwaysTemplate))
        private let textField = UITextField()
        private let clearButton = HighlightableButton()
        
        private var component: GiftMarketSearchFieldComponent?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.plainBackgroundView)
            
            self.textField.delegate = self
            self.textField.font = Font.regular(17.0)
            self.textField.returnKeyType = .search
            self.textField.autocorrectionType = .no
            self.textField.addTarget(self, action: #selector(self.textChanged), for: .editingChanged)
            self.clearButton.setImage(UIImage(bundleImageName: "Components/Search Bar/Clear")?.withRenderingMode(.alwaysTemplate), for: [])
            self.clearButton.addTarget(self, action: #selector(self.clearPressed), for: .touchUpInside)
            self.clearButton.isHidden = true
            
            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.backgroundTapped)))
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func endEditing() {
            self.textField.resignFirstResponder()
        }
        
        func clear() {
            self.textField.text = ""
            self.textChanged()
        }
        
        @objc private func backgroundTapped() {
            self.textField.becomeFirstResponder()
        }
        
        @objc private func clearPressed() {
            self.clear()
        }
        
        @objc private func textChanged() {
            let text = self.textField.text ?? ""
            self.clearButton.isHidden = text.isEmpty
            self.component?.updated(text)
        }
        
        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return false
        }
        
        func update(component: GiftMarketSearchFieldComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let previousTheme = self.component?.theme
            self.component = component
            
            let size = CGSize(width: availableSize.width, height: 44.0)
            let bounds = CGRect(origin: CGPoint(), size: size)
            let colors = component.theme.rootController.navigationSearchBar
            
            let contentView: UIView
            switch component.style {
            case .glass:
                let glassBackgroundView: GlassBackgroundView
                if let current = self.glassBackgroundView {
                    glassBackgroundView = current
                } else {
                    glassBackgroundView = GlassBackgroundView()
                    self.glassBackgroundView = glassBackgroundView
                    self.addSubview(glassBackgroundView)
                }
                transition.setFrame(view: glassBackgroundView, frame: bounds)
                glassBackgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)
                self.plainBackgroundView.isHidden = true
                contentView = glassBackgroundView.contentView
            case .plain:
                self.plainBackgroundView.backgroundColor = component.theme.list.itemInputField.backgroundColor
                self.plainBackgroundView.layer.cornerRadius = size.height * 0.5
                transition.setFrame(view: self.plainBackgroundView, frame: bounds)
                contentView = self
            }
            for view in [self.iconView, self.textField, self.clearButton] where view.superview !== contentView {
                contentView.addSubview(view)
            }
            
            if previousTheme !== component.theme {
                self.iconView.tintColor = colors.inputIconColor
                self.clearButton.tintColor = colors.inputClearButtonColor
                self.textField.textColor = component.theme.list.itemPrimaryTextColor
                self.textField.tintColor = component.theme.list.itemAccentColor
                self.textField.keyboardAppearance = component.theme.rootController.keyboardColor.keyboardAppearance
            }
            self.textField.attributedPlaceholder = NSAttributedString(string: component.placeholder, font: Font.regular(17.0), textColor: colors.inputPlaceholderTextColor)
            self.clearButton.accessibilityLabel = component.clearTitle
            
            let iconSize = self.iconView.image?.size ?? CGSize(width: 20.0, height: 20.0)
            let iconFrame = CGRect(origin: CGPoint(x: 14.0, y: floorToScreenPixels((size.height - iconSize.height) * 0.5)), size: iconSize)
            transition.setFrame(view: self.iconView, frame: iconFrame)
            let clearFrame = CGRect(x: size.width - 44.0, y: 0.0, width: 44.0, height: size.height)
            transition.setFrame(view: self.clearButton, frame: clearFrame)
            transition.setFrame(view: self.textField, frame: CGRect(x: iconFrame.maxX + 6.0, y: 0.0, width: max(1.0, clearFrame.minX - iconFrame.maxX - 6.0), height: size.height))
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
