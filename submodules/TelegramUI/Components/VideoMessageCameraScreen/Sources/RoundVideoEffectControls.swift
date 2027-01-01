import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent
import TelegramPresentationData
import TelegramUIPreferences
import RoundVideoShape

/// AlkuGram: what the recording screen offers beside flip and flash: a shape for the round video and the second camera.
struct RoundVideoEffectsState: Equatable {
    /// Not in secret chats, where the receiver could not be told how to show it.
    var isAvailable: Bool
    var hasSecondCamera: Bool
    var shape: RoundVideoShapes.Shape
    var isDual: Bool
    var isShapePickerOpen: Bool
}

/// The shape a round video is recorded in, kept from one to the next.
enum RoundVideoLastShape {
    private static let key = "alkugram.roundVideoShape"
    
    static var value: RoundVideoShapes.Shape {
        get {
            return RoundVideoShapes.Shape(rawValue: UserDefaults.standard.integer(forKey: self.key)) ?? .circle
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: self.key)
        }
    }
}

let roundVideoEffectButtonSpacing: CGFloat = 11.0

/// The width the buttons take after flip and flash.
func roundVideoEffectControlsWidth(_ effects: RoundVideoEffectsState) -> CGFloat {
    if !effects.isAvailable {
        return 0.0
    }
    return (roundVideoEffectButtonSpacing + 40.0) * (effects.hasSecondCamera ? 2.0 : 1.0)
}

/// A glass button with the chosen shape that opens into a capsule with all of them.
final class RoundVideoShapePickerComponent: Component {
    static let itemSide: CGFloat = 40.0
    
    static func size(isOpen: Bool) -> CGSize {
        return CGSize(width: isOpen ? self.itemSide * CGFloat(RoundVideoShapes.Shape.allCases.count) + 8.0 : self.itemSide, height: self.itemSide)
    }
    
    let theme: PresentationTheme
    let shape: RoundVideoShapes.Shape
    let isOpen: Bool
    /// nil opens the capsule.
    let action: (RoundVideoShapes.Shape?) -> Void
    
    init(theme: PresentationTheme, shape: RoundVideoShapes.Shape, isOpen: Bool, action: @escaping (RoundVideoShapes.Shape?) -> Void) {
        self.theme = theme
        self.shape = shape
        self.isOpen = isOpen
        self.action = action
    }
    
    static func ==(lhs: RoundVideoShapePickerComponent, rhs: RoundVideoShapePickerComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.shape == rhs.shape && lhs.isOpen == rhs.isOpen
    }
    
    private final class ItemView: UIButton {
        let shape: RoundVideoShapes.Shape
        let glyphLayer = SimpleShapeLayer()
        
        init(shape: RoundVideoShapes.Shape) {
            self.shape = shape
            
            super.init(frame: .zero)
            
            let itemSide = RoundVideoShapePickerComponent.itemSide
            // By the outline's extent they look of different sizes.
            let glyphSide: CGFloat
            switch shape {
            case .circle:
                glyphSide = 19.0
            case .heart:
                glyphSide = 20.0
            case .hexagon:
                glyphSide = 19.5
            case .squircle:
                glyphSide = 18.0
            }
            self.glyphLayer.frame = CGRect(origin: CGPoint(), size: CGSize(width: itemSide, height: itemSide))
            self.glyphLayer.path = RoundVideoShapes.path(radii: RoundVideoShapes.profile(shape), center: CGPoint(x: itemSide * 0.5, y: itemSide * 0.5 + (shape == .heart ? 0.5 : 0.0)), side: glyphSide)
            self.glyphLayer.lineWidth = 1.66
            self.glyphLayer.lineJoin = .round
            self.layer.addSublayer(self.glyphLayer)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override var isHighlighted: Bool {
            didSet {
                if self.isHighlighted != oldValue {
                    ComponentTransition.easeInOut(duration: 0.2).setSublayerTransform(view: self, transform: CATransform3DMakeScale(self.isHighlighted ? 0.8 : 1.0, self.isHighlighted ? 0.8 : 1.0, 1.0))
                }
            }
        }
    }
    
    final class View: UIView {
        private let backgroundView = GlassBackgroundView()
        private var itemViews: [ItemView] = []
        private var component: RoundVideoShapePickerComponent?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
            for shape in RoundVideoShapes.Shape.allCases {
                let itemView = ItemView(shape: shape)
                itemView.addTarget(self, action: #selector(self.itemPressed(_:)), for: .touchUpInside)
                self.itemViews.append(itemView)
                self.backgroundView.contentView.addSubview(itemView)
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        @objc private func itemPressed(_ sender: UIButton) {
            guard let component = self.component, let itemView = sender as? ItemView else {
                return
            }
            component.action(component.isOpen ? itemView.shape : nil)
        }
        
        private static func title(_ shape: RoundVideoShapes.Shape) -> String {
            switch shape {
            case .circle:
                return alkuL("Круг", "Circle")
            case .heart:
                return alkuL("Сердце", "Heart")
            case .hexagon:
                return alkuL("Шестиугольник", "Hexagon")
            case .squircle:
                return alkuL("Скруглённый квадрат", "Rounded square")
            }
        }
        
        func update(component: RoundVideoShapePickerComponent, transition: ComponentTransition) -> CGSize {
            self.component = component
            
            let size = RoundVideoShapePickerComponent.size(isOpen: component.isOpen)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: size))
            self.backgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)
            
            let color = component.theme.chat.inputPanel.panelControlColor
            let accentColor = component.theme.chat.inputPanel.panelControlAccentColor
            for (index, itemView) in self.itemViews.enumerated() {
                let isChosen = itemView.shape == component.shape
                let itemSide = RoundVideoShapePickerComponent.itemSide
                transition.setFrame(view: itemView, frame: CGRect(origin: CGPoint(x: component.isOpen ? 4.0 + CGFloat(index) * itemSide : 0.0, y: 0.0), size: CGSize(width: itemSide, height: itemSide)))
                transition.setAlpha(view: itemView, alpha: component.isOpen || isChosen ? 1.0 : 0.0)
                itemView.isUserInteractionEnabled = component.isOpen || isChosen
                
                let isFilled = component.isOpen && isChosen
                transition.setShapeLayerStrokeColor(layer: itemView.glyphLayer, color: isFilled ? accentColor : color)
                transition.setShapeLayerFillColor(layer: itemView.glyphLayer, color: isFilled ? accentColor : color.withAlphaComponent(0.0))
                
                itemView.isAccessibilityElement = component.isOpen || isChosen
                itemView.accessibilityLabel = component.isOpen ? View.title(itemView.shape) : alkuL("Форма видео", "Video shape")
                itemView.accessibilityValue = component.isOpen ? nil : View.title(itemView.shape)
                itemView.accessibilityTraits = isFilled ? [.button, .selected] : .button
            }
            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, transition: transition)
    }
}

/// A circle with a smaller one at its corner; the smaller one is filled while the second camera is on.
final class RoundVideoDualIconComponent: Component {
    let color: UIColor
    let accentColor: UIColor
    let isOn: Bool
    
    init(color: UIColor, accentColor: UIColor, isOn: Bool) {
        self.color = color
        self.accentColor = accentColor
        self.isOn = isOn
    }
    
    static func ==(lhs: RoundVideoDualIconComponent, rhs: RoundVideoDualIconComponent) -> Bool {
        return lhs.color == rhs.color && lhs.accentColor == rhs.accentColor && lhs.isOn == rhs.isOn
    }
    
    final class View: UIView {
        private let bigLayer = SimpleShapeLayer()
        private let smallLayer = SimpleShapeLayer()
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            let lineWidth: CGFloat = 1.66
            let bigCenter = CGPoint(x: 18.5, y: 21.5)
            let bigRadius: CGFloat = 8.5
            let smallCenter = CGPoint(x: 26.5, y: 13.5)
            let smallRadius: CGFloat = 4.4
            // The big circle leaves a gap around the small one.
            let gapRadius = smallRadius + lineWidth * 0.5 + 1.8
            let distance = hypot(smallCenter.x - bigCenter.x, smallCenter.y - bigCenter.y)
            let direction = atan2(smallCenter.y - bigCenter.y, smallCenter.x - bigCenter.x)
            let half = acos((bigRadius * bigRadius + distance * distance - gapRadius * gapRadius) / (2.0 * bigRadius * distance))
            self.bigLayer.path = UIBezierPath(arcCenter: bigCenter, radius: bigRadius, startAngle: direction + half, endAngle: direction - half + 2.0 * CGFloat.pi, clockwise: true).cgPath
            self.smallLayer.path = UIBezierPath(arcCenter: smallCenter, radius: smallRadius, startAngle: 0.0, endAngle: 2.0 * CGFloat.pi, clockwise: true).cgPath
            for layer in [self.bigLayer, self.smallLayer] {
                layer.fillColor = nil
                layer.lineWidth = lineWidth
                layer.lineCap = .round
                self.layer.addSublayer(layer)
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: RoundVideoDualIconComponent, transition: ComponentTransition) -> CGSize {
            let color = component.isOn ? component.accentColor : component.color
            transition.setShapeLayerStrokeColor(layer: self.bigLayer, color: color)
            transition.setShapeLayerStrokeColor(layer: self.smallLayer, color: color)
            transition.setShapeLayerFillColor(layer: self.smallLayer, color: color.withAlphaComponent(component.isOn ? 1.0 : 0.0))
            return CGSize(width: 40.0, height: 40.0)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, transition: transition)
    }
}
