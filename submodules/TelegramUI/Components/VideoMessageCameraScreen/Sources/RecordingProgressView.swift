import Foundation
import UIKit
import Display
import RoundVideoShape

private extension SimpleShapeLayer {
    func animateStrokeEnd(from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0.0, timingFunction: String = CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: Bool = true, completion: ((Bool) -> ())? = nil) {
        self.animate(from: NSNumber(value: Float(from)), to: NSNumber(value: Float(to)), keyPath: "strokeEnd", timingFunction: timingFunction, duration: duration, delay: delay, removeOnCompletion: removeOnCompletion, completion: completion)
    }
}

final class RecordingProgressView: UIView {
    /// AlkuGram: a ring inside the outline, or a short line under it that repeats the outline's lower edge.
    enum Style {
        case ring
        case line
    }
    
    let shapeLayer = SimpleShapeLayer()
    private let trackLayer = SimpleShapeLayer()
    
    var value: CGFloat = 0.0 {
        didSet {
            if abs(self.shapeLayer.strokeEnd - self.value) >= 0.01 {
                if abs(oldValue - self.value) < 0.1 {
                    let previousStrokeEnd = self.shapeLayer.strokeEnd
                    self.shapeLayer.strokeEnd = self.value
                    self.shapeLayer.animateStrokeEnd(from: previousStrokeEnd, to: self.shapeLayer.strokeEnd, duration: abs(previousStrokeEnd - self.value) * 60.0, timingFunction: CAMediaTimingFunctionName.linear.rawValue)
                } else {
                    self.shapeLayer.strokeEnd = self.value
                    self.shapeLayer.removeAllAnimations()
                }
            }
        }
    }
    
    /// AlkuGram: it keeps to the outline of the round video.
    var shape = RoundVideoShapeWeights(.circle) {
        didSet {
            if self.shape != oldValue {
                self.updatePath()
            }
        }
    }
    
    var style: Style = .ring {
        didSet {
            if self.style != oldValue {
                self.updateColors()
                self.updatePath()
            }
        }
    }
    
    /// What lies behind the line under the video.
    var isOverLight: Bool = false {
        didSet {
            if self.isOverLight != oldValue {
                self.updateColors()
            }
        }
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        for layer in [self.trackLayer, self.shapeLayer] {
            layer.fillColor = UIColor.clear.cgColor
            layer.lineWidth = 4.0
            layer.lineCap = .round
            layer.lineJoin = .round
            self.layer.addSublayer(layer)
        }
        self.shapeLayer.transform = CATransform3DMakeRotation(-.pi / 2.0, 0.0, 0.0, 1.0)
        self.shapeLayer.strokeEnd = 0.0
        self.updateColors()
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        if self.trackLayer.frame != self.bounds {
            self.trackLayer.frame = self.bounds
            self.shapeLayer.frame = self.bounds
            self.updatePath()
        }
    }
    
    private func updateColors() {
        switch self.style {
        case .ring:
            self.trackLayer.isHidden = true
            self.shapeLayer.strokeColor = UIColor(white: 1.0, alpha: 0.6).cgColor
        case .line:
            self.trackLayer.isHidden = false
            self.trackLayer.strokeColor = UIColor(white: self.isOverLight ? 0.0 : 1.0, alpha: self.isOverLight ? 0.25 : 0.5).cgColor
            self.shapeLayer.strokeColor = UIColor(white: self.isOverLight ? 0.2 : 1.0, alpha: 1.0).cgColor
        }
    }
    
    private func updatePath() {
        let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        switch self.style {
        case .line:
            let points = RoundVideoShapes.lowerLinePoints(radii: RoundVideoShapes.radii(weights: self.shape), center: center, side: self.bounds.width, gap: 20.0, halfAngle: 17.25 * CGFloat.pi / 180.0)
            let path = RoundVideoShapes.openPath(points: points)
            self.trackLayer.path = path
            self.shapeLayer.transform = CATransform3DIdentity
            self.shapeLayer.path = path
        case .ring:
            if self.shape.singleShape == .circle {
                self.shapeLayer.transform = CATransform3DMakeRotation(-.pi / 2.0, 0.0, 0.0, 1.0)
                self.shapeLayer.path = CGPath(ellipseIn: self.bounds.insetBy(dx: self.shapeLayer.lineWidth, dy: self.shapeLayer.lineWidth), transform: nil)
            } else {
                // From the top, clockwise, as the turned circle.
                let points = RoundVideoShapes.insetPoints(radii: RoundVideoShapes.radii(weights: self.shape), center: center, side: self.bounds.width, inset: self.shapeLayer.lineWidth)
                let top = points.count * 3 / 4
                self.shapeLayer.transform = CATransform3DIdentity
                self.shapeLayer.path = RoundVideoShapes.path(points: Array(points[top...] + points[..<top]))
            }
        }
    }
}
