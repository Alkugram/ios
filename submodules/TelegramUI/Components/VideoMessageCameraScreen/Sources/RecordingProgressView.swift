import Foundation
import UIKit
import Display
import RoundVideoShape

private extension SimpleShapeLayer {
    func animateStrokeStart(from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0.0, timingFunction: String = CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: Bool = true, completion: ((Bool) -> ())? = nil) {
        self.animate(from: NSNumber(value: Float(from)), to: NSNumber(value: Float(to)), keyPath: "strokeStart", timingFunction: timingFunction, duration: duration, delay: delay, removeOnCompletion: removeOnCompletion, completion: completion)
    }
    
    func animateStrokeEnd(from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0.0, timingFunction: String = CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: Bool = true, completion: ((Bool) -> ())? = nil) {
        self.animate(from: NSNumber(value: Float(from)), to: NSNumber(value: Float(to)), keyPath: "strokeEnd", timingFunction: timingFunction, duration: duration, delay: delay, removeOnCompletion: removeOnCompletion, completion: completion)
    }
}

final class RecordingProgressView: UIView {
    let shapeLayer = SimpleShapeLayer()
    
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
    
    /// AlkuGram: the ring keeps to the outline of the round video.
    var shape = RoundVideoShapeWeights(.circle) {
        didSet {
            if self.shape != oldValue {
                self.updatePath()
            }
        }
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        self.shapeLayer.fillColor = UIColor.clear.cgColor
        self.shapeLayer.strokeColor = UIColor(white: 1.0, alpha: 0.6).cgColor
        self.shapeLayer.lineWidth = 4.0
        self.shapeLayer.lineCap = .round
        self.shapeLayer.transform = CATransform3DMakeRotation(-.pi / 2.0, 0.0, 0.0, 1.0)
        self.shapeLayer.strokeEnd = 0.0
        
        self.layer.addSublayer(self.shapeLayer)
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        if self.shapeLayer.frame != self.bounds {
            self.shapeLayer.frame = self.bounds
            self.updatePath()
        }
    }
    
    private func updatePath() {
        if self.shape.singleShape == .circle {
            self.shapeLayer.transform = CATransform3DMakeRotation(-.pi / 2.0, 0.0, 0.0, 1.0)
            self.shapeLayer.path = CGPath(ellipseIn: self.bounds.insetBy(dx: self.shapeLayer.lineWidth, dy: self.shapeLayer.lineWidth), transform: nil)
        } else {
            // From the top, clockwise, as the turned circle.
            let points = RoundVideoShapes.insetPoints(radii: RoundVideoShapes.radii(weights: self.shape), center: CGPoint(x: self.bounds.midX, y: self.bounds.midY), side: self.bounds.width, inset: self.shapeLayer.lineWidth)
            let top = points.count * 3 / 4
            self.shapeLayer.transform = CATransform3DIdentity
            self.shapeLayer.path = RoundVideoShapes.path(points: Array(points[top...] + points[..<top]))
        }
    }
}
