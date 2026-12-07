import Foundation
import UIKit

/// AlkuGram: a slowly flowing, shimmering gradient (`alkugram_ui.set_flow`, the player's `background="flow"`).
/// Two Core Animation layers do all the work on the render server: a large axial gradient that turns and cycles
/// its colours, and a soft radial glow that drifts around. Nothing runs on the main thread per frame.
public final class AlkuGramFlowingGradientView: UIView {
    private let axialLayer = CAGradientLayer()
    private let glowLayer = CAGradientLayer()
    private var colors: [UIColor] = []
    private var speed: CGFloat = 1.0
    private var appliedKey: String?

    public static let defaultColors: [UIColor] = [
        UIColor(red: 0.50, green: 0.0, blue: 1.0, alpha: 1.0),
        UIColor(red: 0.88, green: 0.0, blue: 1.0, alpha: 1.0),
        UIColor(red: 0.0, green: 0.82, blue: 1.0, alpha: 1.0),
        UIColor(red: 0.23, green: 0.48, blue: 0.84, alpha: 1.0)
    ]

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.axialLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.axialLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.layer.addSublayer(self.axialLayer)
        self.glowLayer.type = .radial
        self.glowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.glowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.glowLayer.opacity = 0.75
        self.layer.addSublayer(self.glowLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 1–6 colours (fewer than two repeat the defaults); `speed` multiplies the motion (0.1–5).
    public func update(colors: [UIColor], speed: CGFloat) {
        var palette = colors
        if palette.isEmpty {
            palette = AlkuGramFlowingGradientView.defaultColors
        } else if palette.count == 1 {
            palette = [palette[0], palette[0].withAlphaComponent(0.55), palette[0]]
        }
        self.colors = Array(palette.prefix(6))
        self.speed = max(0.1, min(5.0, speed))
        self.appliedKey = nil
        self.setNeedsLayout()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        // Core Animation drops repeating animations when a layer leaves the window.
        if self.window != nil {
            self.appliedKey = nil
            self.setNeedsLayout()
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        guard bounds.width > 0.0, bounds.height > 0.0, !self.colors.isEmpty else {
            return
        }
        let key = "\(bounds.size)|\(self.speed)|\(self.colors.count)|\(self.colors.map { $0.description }.joined())"
        if key == self.appliedKey {
            return
        }
        self.appliedKey = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A square larger than the diagonal, so turning it never shows a corner.
        let side = ceil(sqrt(bounds.width * bounds.width + bounds.height * bounds.height)) * 1.1
        self.axialLayer.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        self.axialLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let cgColors = self.colors.map { $0.cgColor }
        self.axialLayer.colors = cgColors + [cgColors[0]]
        let glowSide = max(bounds.width, bounds.height) * 1.1
        self.glowLayer.bounds = CGRect(x: 0.0, y: 0.0, width: glowSide, height: glowSide)
        self.glowLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let glowColor = self.colors[self.colors.count / 2]
        self.glowLayer.colors = [glowColor.withAlphaComponent(0.9).cgColor, glowColor.withAlphaComponent(0.0).cgColor]
        CATransaction.commit()

        self.axialLayer.removeAllAnimations()
        self.glowLayer.removeAllAnimations()
        let speed = Double(self.speed)

        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0.0
        turn.toValue = Double.pi * 2.0
        turn.duration = 24.0 / speed
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        AlkuGramFestivePower.throttle(turn)
        self.axialLayer.add(turn, forKey: "turn")

        // Each step shifts the palette by one, so the colours flow into each other.
        var steps: [[CGColor]] = []
        for shift in 0 ... cgColors.count {
            let rotated = (0 ..< cgColors.count).map { cgColors[($0 + shift) % cgColors.count] }
            steps.append(rotated + [rotated[0]])
        }
        let cycle = CAKeyframeAnimation(keyPath: "colors")
        cycle.values = steps
        cycle.duration = Double(cgColors.count) * 3.0 / speed
        cycle.repeatCount = .infinity
        cycle.calculationMode = .linear
        cycle.isRemovedOnCompletion = false
        AlkuGramFestivePower.throttle(cycle)
        self.axialLayer.add(cycle, forKey: "cycle")

        let drift = CAKeyframeAnimation(keyPath: "position")
        let rx = bounds.width * 0.35
        let ry = bounds.height * 0.3
        drift.path = UIBezierPath(ovalIn: CGRect(x: bounds.midX - rx, y: bounds.midY - ry, width: rx * 2.0, height: ry * 2.0)).cgPath
        drift.duration = 14.0 / speed
        drift.repeatCount = .infinity
        drift.calculationMode = .paced
        drift.isRemovedOnCompletion = false
        AlkuGramFestivePower.throttle(drift)
        self.glowLayer.add(drift, forKey: "drift")

        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.35
        breathe.toValue = 0.85
        breathe.duration = 4.0 / speed
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.isRemovedOnCompletion = false
        AlkuGramFestivePower.throttle(breathe)
        self.glowLayer.add(breathe, forKey: "breathe")
    }
}

/// AlkuGram: a flowing gradient over the whole interface (`alkugram_ui.set_flow`). Inactive when `colors` is nil.
public struct AlkuGramFlowSettings: Equatable {
    public var colors: [UIColor]?
    public var alpha: CGFloat = 0.18
    public var speed: CGFloat = 1.0

    public var isActive: Bool {
        return self.colors != nil && self.alpha > 0.001
    }

    public init() {
    }
}
