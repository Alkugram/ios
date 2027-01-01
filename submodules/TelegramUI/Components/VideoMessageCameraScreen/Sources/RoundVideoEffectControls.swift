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

/// By the outline's extent the shapes look of different sizes.
private func roundVideoShapeGlyphSide(_ shape: RoundVideoShapes.Shape) -> CGFloat {
    switch shape {
    case .circle:
        return 19.0
    case .heart:
        return 20.0
    case .hexagon:
        return 19.5
    case .squircle:
        return 18.0
    }
}

/// A glass button with the chosen shape that opens into a capsule with all of them.
final class RoundVideoShapePickerComponent: Component {
    private static func itemWidth(side: CGFloat) -> CGFloat {
        return side > 40.0 ? 42.66 : 40.0
    }
    
    /// `side` is the closed button's.
    static func size(isOpen: Bool, side: CGFloat) -> CGSize {
        if !isOpen {
            return CGSize(width: side, height: side)
        }
        let padding: CGFloat = side > 40.0 ? 6.0 : 4.0
        return CGSize(width: ceil(self.itemWidth(side: side) * CGFloat(RoundVideoShapes.Shape.allCases.count) + padding * 2.0), height: side)
    }
    
    let theme: PresentationTheme
    let side: CGFloat
    let shape: RoundVideoShapes.Shape
    let isOpen: Bool
    /// nil opens the capsule.
    let action: (RoundVideoShapes.Shape?) -> Void
    
    init(theme: PresentationTheme, side: CGFloat, shape: RoundVideoShapes.Shape, isOpen: Bool, action: @escaping (RoundVideoShapes.Shape?) -> Void) {
        self.theme = theme
        self.side = side
        self.shape = shape
        self.isOpen = isOpen
        self.action = action
    }
    
    static func ==(lhs: RoundVideoShapePickerComponent, rhs: RoundVideoShapePickerComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.side == rhs.side && lhs.shape == rhs.shape && lhs.isOpen == rhs.isOpen
    }
    
    private final class ItemView: UIButton {
        let shape: RoundVideoShapes.Shape
        let glyphLayer = SimpleShapeLayer()
        
        init(shape: RoundVideoShapes.Shape) {
            self.shape = shape
            
            super.init(frame: .zero)
            
            let glyphSize = CGSize(width: 40.0, height: 40.0)
            self.glyphLayer.bounds = CGRect(origin: CGPoint(), size: glyphSize)
            self.glyphLayer.path = RoundVideoShapes.path(radii: RoundVideoShapes.profile(shape), center: CGPoint(x: glyphSize.width * 0.5, y: glyphSize.height * 0.5 + (shape == .heart ? 0.5 : 0.0)), side: roundVideoShapeGlyphSide(shape))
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
            
            let size = RoundVideoShapePickerComponent.size(isOpen: component.isOpen, side: component.side)
            let itemSize = CGSize(width: RoundVideoShapePickerComponent.itemWidth(side: component.side), height: component.side)
            let padding = (size.width - itemSize.width * CGFloat(self.itemViews.count)) * 0.5
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: size))
            self.backgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: transition)
            
            let color = component.theme.chat.inputPanel.panelControlColor
            let accentColor = component.theme.chat.inputPanel.panelControlAccentColor
            for (index, itemView) in self.itemViews.enumerated() {
                let isChosen = itemView.shape == component.shape
                transition.setFrame(view: itemView, frame: CGRect(origin: CGPoint(x: component.isOpen ? padding + CGFloat(index) * itemSize.width : (size.width - itemSize.width) * 0.5, y: 0.0), size: itemSize))
                transition.setPosition(layer: itemView.glyphLayer, position: CGPoint(x: itemSize.width * 0.5, y: itemSize.height * 0.5))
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

/// The chosen shape with a small circle at its corner, for the second camera.
final class RoundVideoDualIconComponent: Component {
    let color: UIColor
    let shape: RoundVideoShapes.Shape
    let side: CGFloat
    
    init(color: UIColor, shape: RoundVideoShapes.Shape, side: CGFloat) {
        self.color = color
        self.shape = shape
        self.side = side
    }
    
    static func ==(lhs: RoundVideoDualIconComponent, rhs: RoundVideoDualIconComponent) -> Bool {
        return lhs.color == rhs.color && lhs.shape == rhs.shape && lhs.side == rhs.side
    }
    
    final class View: UIView {
        private let bigLayer = SimpleShapeLayer()
        private let smallLayer = SimpleShapeLayer()
        private var component: RoundVideoDualIconComponent?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            for layer in [self.bigLayer, self.smallLayer] {
                layer.fillColor = nil
                layer.lineWidth = 1.66
                layer.lineCap = .round
                layer.lineJoin = .round
                self.layer.addSublayer(layer)
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: RoundVideoDualIconComponent, transition: ComponentTransition) -> CGSize {
            let previous = self.component
            self.component = component
            
            if previous?.shape != component.shape || previous?.side != component.side {
                let origin = (component.side - 40.0) * 0.5
                let bigCenter = CGPoint(x: origin + 18.8, y: origin + 21.2)
                let smallCenter = CGPoint(x: origin + 26.5, y: origin + 13.5)
                let smallRadius: CGFloat = 4.2
                // The outline leaves a gap around the small circle.
                let points = RoundVideoShapes.openOutlinePoints(radii: RoundVideoShapes.profile(component.shape), center: bigCenter, side: roundVideoShapeGlyphSide(component.shape) - 1.0, hole: smallCenter, holeRadius: smallRadius + 1.66 * 0.5 + 1.8, count: 64)
                // The same number of points for every shape: one turns into the other.
                transition.setShapeLayerPath(layer: self.bigLayer, path: RoundVideoShapes.openPath(points: points))
                self.smallLayer.path = UIBezierPath(arcCenter: smallCenter, radius: smallRadius, startAngle: 0.0, endAngle: 2.0 * CGFloat.pi, clockwise: true).cgPath
            }
            transition.setShapeLayerStrokeColor(layer: self.bigLayer, color: component.color)
            transition.setShapeLayerStrokeColor(layer: self.smallLayer, color: component.color)
            return CGSize(width: component.side, height: component.side)
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, transition: transition)
    }
}
