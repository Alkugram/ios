import Foundation
import UIKit
import Display
import ComponentFlow

/// AlkuGram: the colors of a collectible username's card, picked by the username itself the way Telegram for Android
/// does it: Java's `String.hashCode` of the lowercased name, modulo the 19 palettes below (gift backdrops).
struct UsernameCardPalette: Equatable {
    let center: UInt32
    let edge: UInt32
    let pattern: UInt32
    let text: UInt32
    
    private static let all: [UsernameCardPalette] = [
        UsernameCardPalette(center: 0xc2af64, edge: 0x887e45, pattern: 0x594c04, text: 0xf5ebbc), // Light Olive
        UsernameCardPalette(center: 0xdab345, edge: 0xb1802a, pattern: 0x7a3100, text: 0xffedc7), // Amber
        UsernameCardPalette(center: 0x95b457, edge: 0x3d9755, pattern: 0x046b06, text: 0xc2efbe), // Malachite
        UsernameCardPalette(center: 0x78c585, edge: 0x42a171, pattern: 0x006532, text: 0xb9f9d9), // Emerald
        UsernameCardPalette(center: 0x5abea6, edge: 0x3d95ba, pattern: 0x02648d, text: 0xb6efff), // Pacific Cyan
        UsernameCardPalette(center: 0x6c9edd, edge: 0x5c6ec9, pattern: 0x1239a2, text: 0xd3e1ff), // Navy Blue
        UsernameCardPalette(center: 0xa980f3, edge: 0x5b62d8, pattern: 0x3722ab, text: 0xd8d8ff), // Electric Indigo
        UsernameCardPalette(center: 0xca70c6, edge: 0x9662d4, pattern: 0x620fb4, text: 0xebceff), // Electric Purple
        UsernameCardPalette(center: 0xe36692, edge: 0xc9497c, pattern: 0x750230, text: 0xffd6e6), // Mexican Pink
        UsernameCardPalette(center: 0xf05f4f, edge: 0xc43949, pattern: 0x690009, text: 0xffb7a6), // Fire Engine
        UsernameCardPalette(center: 0xa35e66, edge: 0x6d414a, pattern: 0x340307, text: 0xe7bcc0), // Burgundy
        UsernameCardPalette(center: 0xda896b, edge: 0xc4654f, pattern: 0x891200, text: 0xffd9d2), // Coral Red
        UsernameCardPalette(center: 0x97a2ac, edge: 0x63727c, pattern: 0x334552, text: 0xdfe4e8), // Steel Grey
        UsernameCardPalette(center: 0x6ba97c, edge: 0x3e7970, pattern: 0x0b4833, text: 0xd8f5e5), // Pine Green
        UsernameCardPalette(center: 0xa46e58, edge: 0x74443b, pattern: 0x3e0a02, text: 0xe4b6ac), // Chocolate
        UsernameCardPalette(center: 0x363738, edge: 0x0e0f0f, pattern: 0x6c6868, text: 0x8c8f91), // Black
        UsernameCardPalette(center: 0x537991, edge: 0x416479, pattern: 0x031b29, text: 0xc2dcee), // Indigo Dye
        UsernameCardPalette(center: 0x7596f9, edge: 0x6862e4, pattern: 0x2828bc, text: 0xcfddff), // Neon Blue
        UsernameCardPalette(center: 0x9d74c1, edge: 0x794da0, pattern: 0x3e0a6b, text: 0xe0bdfe) // Grape
    ]
    
    static func index(username: String) -> Int {
        var hash: Int32 = 0
        for unit in username.lowercased().utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        let count = Int32(self.all.count)
        return Int((hash % count + count) % count)
    }
    
    static func palette(username: String) -> UsernameCardPalette {
        return self.all[self.index(username: username)]
    }
}

/// The colored top of a collectible username's card: a radial gradient, scattered symbols, sparkles and the name.
final class UsernameCardHeaderComponent: Component {
    let username: String
    let subtitle: String
    let palette: UsernameCardPalette
    
    init(username: String, subtitle: String, palette: UsernameCardPalette) {
        self.username = username
        self.subtitle = subtitle
        self.palette = palette
    }
    
    static func ==(lhs: UsernameCardHeaderComponent, rhs: UsernameCardHeaderComponent) -> Bool {
        return lhs.username == rhs.username && lhs.subtitle == rhs.subtitle && lhs.palette == rhs.palette
    }
    
    final class View: UIView {
        private enum Symbol {
            case crown
            case star
            case plane
            case diamond
        }
        
        /// Centers are fractions of the header, measured from its middle.
        private static let symbols: [(symbol: Symbol, x: CGFloat, y: CGFloat, size: CGFloat, angle: CGFloat)] = [
            (.diamond, 0.0, -0.34, 17.0, 0.0),
            (.crown, -0.18, -0.25, 17.0, -8.0),
            (.plane, 0.18, -0.24, 16.0, 10.0),
            (.plane, -0.40, -0.14, 14.0, -12.0),
            (.star, 0.42, -0.12, 15.0, 12.0),
            (.star, -0.30, -0.06, 15.0, -10.0),
            (.crown, 0.32, -0.02, 16.0, 10.0),
            (.plane, -0.33, 0.14, 15.0, -8.0),
            (.diamond, 0.34, 0.17, 15.0, 6.0),
            (.diamond, -0.42, 0.28, 12.0, -6.0),
            (.star, 0.44, 0.32, 13.0, -8.0),
            (.star, -0.25, 0.36, 15.0, 8.0),
            (.crown, 0.25, 0.38, 15.0, 8.0),
            (.plane, 0.0, 0.42, 14.0, 0.0)
        ]
        private static let sparkles: [(x: CGFloat, y: CGFloat, size: CGFloat)] = [
            (-0.08, -0.40, 6.0), (0.08, -0.41, 6.0), (-0.25, -0.36, 5.0), (0.27, -0.33, 5.0),
            (-0.08, -0.14, 5.0), (0.10, -0.13, 5.0), (-0.21, 0.24, 6.0), (0.22, 0.27, 6.0),
            (-0.36, 0.05, 5.0), (0.38, 0.08, 5.0), (-0.12, 0.34, 5.0), (0.12, 0.33, 5.0)
        ]
        
        private let gradientLayer = SimpleGradientLayer()
        private let patternView = UIView()
        private var symbolViews: [UIImageView] = []
        private var sparkleViews: [UIImageView] = []
        private var titleSparkleViews: [UIImageView] = []
        private let titleLabel = UILabel()
        private let subtitleLabel = UILabel()
        
        private var component: UsernameCardHeaderComponent?
        private var didAnimateIn = false
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.clipsToBounds = true
            
            self.gradientLayer.type = .radial
            self.gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
            self.layer.addSublayer(self.gradientLayer)
            
            self.patternView.isUserInteractionEnabled = false
            self.addSubview(self.patternView)
            
            self.titleLabel.textAlignment = .center
            self.titleLabel.adjustsFontSizeToFitWidth = true
            self.titleLabel.minimumScaleFactor = 0.4
            self.titleLabel.baselineAdjustment = .alignCenters
            self.titleLabel.textColor = .white
            self.titleLabel.font = Font.with(size: 40.0, design: .round, weight: .bold)
            self.addSubview(self.titleLabel)
            
            self.subtitleLabel.textAlignment = .center
            self.subtitleLabel.font = Font.regular(15.0)
            self.addSubview(self.subtitleLabel)
            
            self.isAccessibilityElement = true
            self.accessibilityTraits = .header
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        // Layer animations are dropped when the app goes to the background or the view leaves its window.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            
            NotificationCenter.default.removeObserver(self, name: UIApplication.willEnterForegroundNotification, object: nil)
            if self.window != nil {
                NotificationCenter.default.addObserver(self, selector: #selector(self.startTwinkling), name: UIApplication.willEnterForegroundNotification, object: nil)
                self.startTwinkling()
                self.animateInIfNeeded()
            }
        }
        
        @objc private func startTwinkling() {
            guard self.window != nil, !UIAccessibility.isReduceMotionEnabled else {
                return
            }
            for (i, view) in (self.sparkleViews + self.titleSparkleViews).enumerated() {
                let animation = CABasicAnimation(keyPath: "opacity")
                animation.fromValue = view.alpha
                animation.toValue = view.alpha * 0.15
                animation.duration = 0.9 + Double(i % 5) * 0.25
                animation.timeOffset = Double((i * 7) % 11) * 0.3
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                view.layer.add(animation, forKey: "twinkle")
            }
        }
        
        private func animateInIfNeeded() {
            guard !self.didAnimateIn, self.window != nil, !self.symbolViews.isEmpty, !UIAccessibility.isReduceMotionEnabled else {
                return
            }
            self.didAnimateIn = true
            
            // The symbols fly out from behind the name.
            let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            for (i, view) in self.symbolViews.enumerated() {
                let delay = 0.1 + Double(i % 4) * 0.03
                view.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: (center.x - view.center.x) * 0.6, y: (center.y - view.center.y) * 0.6)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: 0.7, delay: delay, damping: 90.0, additive: true)
                view.layer.animateScale(from: 0.2, to: 1.0, duration: 0.35, delay: delay)
                view.layer.animateAlpha(from: 0.0, to: view.alpha, duration: 0.2, delay: delay)
            }
        }
        
        private static func image(symbol: Symbol, size: CGFloat) -> UIImage? {
            let name: String
            switch symbol {
            case .crown:
                name = "crown.fill"
            case .star:
                name = "star.fill"
            case .plane:
                name = "paperplane.fill"
            case .diamond:
                guard let image = UIImage(bundleImageName: "Peer Info/CollectibleTonSymbolInline"), image.size.width > 0.0 else {
                    return nil
                }
                let targetSize = CGSize(width: size, height: ceil(image.size.height * size / image.size.width))
                return generateImage(targetSize, rotatedContext: { size, context in
                    context.clear(CGRect(origin: CGPoint(), size: size))
                    UIGraphicsPushContext(context)
                    image.draw(in: CGRect(origin: CGPoint(), size: size))
                    UIGraphicsPopContext()
                })?.withRenderingMode(.alwaysTemplate)
            }
            return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .medium))?.withRenderingMode(.alwaysTemplate)
        }
        
        private static func sparkleImage(size: CGFloat) -> UIImage? {
            return generateImage(CGSize(width: size, height: size), rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                context.move(to: CGPoint(x: center.x, y: 0.0))
                for point in [CGPoint(x: size.width, y: center.y), CGPoint(x: center.x, y: size.height), CGPoint(x: 0.0, y: center.y), CGPoint(x: center.x, y: 0.0)] {
                    context.addQuadCurve(to: point, control: center)
                }
                context.setFillColor(UIColor.white.cgColor)
                context.fillPath()
            })
        }
        
        private func setupPattern() {
            for item in View.symbols {
                let view = UIImageView(image: View.image(symbol: item.symbol, size: item.size))
                view.alpha = 0.32
                view.transform = CGAffineTransform(rotationAngle: item.angle * .pi / 180.0)
                self.patternView.addSubview(view)
                self.symbolViews.append(view)
            }
            for item in View.sparkles {
                let view = UIImageView(image: View.sparkleImage(size: item.size))
                view.alpha = 0.4
                self.patternView.addSubview(view)
                self.sparkleViews.append(view)
            }
            for size in [6.0, 5.0, 4.0, 5.0] as [CGFloat] {
                let view = UIImageView(image: View.sparkleImage(size: size))
                self.addSubview(view)
                self.titleSparkleViews.append(view)
            }
        }
        
        func update(component: UsernameCardHeaderComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let previousComponent = self.component
            self.component = component
            
            let size = availableSize
            
            if self.symbolViews.isEmpty {
                self.setupPattern()
            }
            if previousComponent?.palette != component.palette {
                self.gradientLayer.colors = [UIColor(rgb: component.palette.center).cgColor, UIColor(rgb: component.palette.edge).cgColor]
                for view in self.symbolViews {
                    view.tintColor = UIColor(rgb: component.palette.pattern)
                }
                self.subtitleLabel.textColor = UIColor(rgb: component.palette.text)
            }
            self.titleLabel.text = "@\(component.username)"
            self.subtitleLabel.text = component.subtitle
            self.accessibilityLabel = "@\(component.username), \(component.subtitle)"
            
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.gradientLayer.frame = CGRect(origin: CGPoint(), size: size)
            // A circle rather than an ellipse: it reaches the edge color at the side edges.
            self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5 + size.width * 0.5 / max(1.0, size.height))
            CATransaction.commit()
            self.patternView.frame = CGRect(origin: CGPoint(), size: size)
            
            for (view, item) in zip(self.symbolViews, View.symbols) {
                view.center = CGPoint(x: size.width * (0.5 + item.x), y: size.height * (0.5 + item.y))
            }
            for (view, item) in zip(self.sparkleViews, View.sparkles) {
                view.center = CGPoint(x: size.width * (0.5 + item.x), y: size.height * (0.5 + item.y))
            }
            
            let titleMaxWidth = size.width - 40.0 * 2.0
            let titleHeight: CGFloat = 48.0
            let titleWidth = min(titleMaxWidth, ceil(self.titleLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: titleHeight)).width))
            let titleFrame = CGRect(origin: CGPoint(x: floor((size.width - titleWidth) * 0.5), y: floor(size.height * 0.5) - 28.0), size: CGSize(width: titleWidth, height: titleHeight))
            self.titleLabel.frame = titleFrame
            self.subtitleLabel.frame = CGRect(x: 20.0, y: titleFrame.maxY + 1.0, width: size.width - 40.0, height: 20.0)
            
            let titleSparkles: [CGPoint] = [
                CGPoint(x: titleFrame.minX - 11.0, y: titleFrame.midY - 7.0),
                CGPoint(x: titleFrame.minX - 13.0, y: titleFrame.midY + 11.0),
                CGPoint(x: titleFrame.maxX + 12.0, y: titleFrame.midY - 11.0),
                CGPoint(x: titleFrame.maxX + 10.0, y: titleFrame.midY + 7.0)
            ]
            for (view, position) in zip(self.titleSparkleViews, titleSparkles) {
                view.center = position
            }
            
            if previousComponent == nil {
                self.startTwinkling()
                self.animateInIfNeeded()
            }
            
            return size
        }
    }
    
    func makeView() -> View {
        return View(frame: CGRect())
    }
    
    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
