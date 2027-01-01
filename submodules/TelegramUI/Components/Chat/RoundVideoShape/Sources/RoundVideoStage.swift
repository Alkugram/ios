import CoreGraphics
import Foundation
import QuartzCore

/// The picture of a video message with a look of its own: the main camera's and the other one's window, each a square of
/// a video frame cut to a silhouette. It arranges layers its owner made: everything follows from the look and the size.
public final class RoundVideoStage {
    private final class Window {
        let layer: CALayer
        /// Holds the whole video frame, moved and scaled so that the wanted square fills the window.
        let contentLayer: CALayer
        let maskLayer = CAShapeLayer()
        /// The whole silhouette, for the part of it that another picture is dissolving over.
        private let coveredMaskLayer = CAShapeLayer()
        let shadowLayer = CAGradientLayer()
        let rimLayer = CAShapeLayer()
        /// A thin line of light along the whole outline, brightest at the top left. Only while recording.
        let outlineLayer = CAGradientLayer()
        private let outlineMaskLayer = CAShapeLayer()
        var hasOutline = false
        private var appliedOutline: (shape: RoundVideoShapeWeights, side: CGFloat)?
        private var appliedShape: RoundVideoShapeWeights?
        private var appliedSide: CGFloat = 0.0
        private var appliedCrop: CGRect?

        init(layer: CALayer, contentLayer: CALayer) {
            self.layer = layer
            self.contentLayer = contentLayer
            let black = CGColor(gray: 0.0, alpha: 1.0)
            self.maskLayer.fillColor = black
            self.coveredMaskLayer.fillColor = black
            self.coveredMaskLayer.isHidden = true
            self.maskLayer.addSublayer(self.coveredMaskLayer)
            self.layer.mask = self.maskLayer

            self.shadowLayer.type = .radial
            self.shadowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
            self.shadowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
            // The fall-off Android's shadow has: the square of a smooth step from 0.55 of the radius to its edge.
            let stops: [CGFloat] = [0.0, 0.55, 0.65, 0.75, 0.85, 0.95, 1.0]
            self.shadowLayer.locations = stops.map { NSNumber(value: Double($0)) }
            self.shadowLayer.colors = stops.map { stop -> CGColor in
                let t = max(0.0, min(1.0, (stop - 0.55) / 0.45))
                let value = 1.0 - t * t * (3.0 - 2.0 * t)
                return CGColor(gray: 0.0, alpha: value * value)
            }
            self.rimLayer.fillColor = nil
            self.rimLayer.strokeColor = CGColor(gray: 1.0, alpha: 1.0)

            self.outlineLayer.startPoint = CGPoint(x: 0.25, y: 0.0)
            self.outlineLayer.endPoint = CGPoint(x: 0.75, y: 1.0)
            self.outlineLayer.locations = [0.0, 0.45, 1.0]
            self.outlineLayer.colors = [0.9, 0.35, 0.5].map { CGColor(gray: 1.0, alpha: $0) }
            self.outlineMaskLayer.fillColor = nil
            self.outlineMaskLayer.strokeColor = black
            self.outlineMaskLayer.lineWidth = 1.33
            self.outlineMaskLayer.lineJoin = .round
            self.outlineLayer.mask = self.outlineMaskLayer
            self.outlineLayer.isHidden = true
        }

        func updateOrder(isOnTop: Bool) {
            let base: CGFloat = isOnTop ? RoundVideoStage.windowZPosition : 0.0
            self.shadowLayer.zPosition = base
            self.layer.zPosition = base + 1.0
            self.rimLayer.zPosition = base + 2.0
            self.outlineLayer.zPosition = base + 2.0
        }

        func hide() {
            self.layer.isHidden = true
            self.shadowLayer.isHidden = true
            self.rimLayer.isHidden = true
            self.outlineLayer.isHidden = true
        }

        private func updateOutline(layer: RoundVideoState.Layer, side: CGFloat) {
            if !self.hasOutline || layer.alpha <= 0.0 || layer.size <= 0.0 {
                self.outlineLayer.isHidden = true
                return
            }
            self.outlineLayer.isHidden = false
            self.outlineLayer.opacity = Float(layer.alpha)
            let ownSide = layer.size * side
            let center = CGPoint(x: layer.center.x * side, y: layer.center.y * side)
            self.outlineLayer.frame = CGRect(x: center.x - ownSide * 0.5, y: center.y - ownSide * 0.5, width: ownSide, height: ownSide)
            if self.appliedOutline?.shape != layer.shape || self.appliedOutline?.side != ownSide {
                self.appliedOutline = (layer.shape, ownSide)
                self.outlineMaskLayer.frame = self.outlineLayer.bounds
                let points = RoundVideoShapes.points(radii: RoundVideoShapes.radii(weights: layer.shape), center: CGPoint(x: ownSide * 0.5, y: ownSide * 0.5), side: ownSide - self.outlineMaskLayer.lineWidth)
                self.outlineMaskLayer.path = RoundVideoShapes.path(points: points)
            }
        }

        /// `cover`: a picture under this one that still shows through it, and how much.
        func update(layer: RoundVideoState.Layer, frameSize: CGSize, contentSize: CGSize, side: CGFloat, cover: (layer: RoundVideoState.Layer, amount: CGFloat)? = nil) {
            self.layer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
            self.layer.position = CGPoint(x: layer.center.x * side, y: layer.center.y * side)
            self.layer.transform = CATransform3DMakeScale(layer.size, layer.size, 1.0)
            self.layer.opacity = Float(layer.alpha)
            self.layer.isHidden = layer.alpha <= 0.0

            if self.appliedShape != layer.shape || self.appliedSide != side || cover != nil {
                self.appliedShape = layer.shape
                self.maskLayer.frame = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
                var path = RoundVideoShapes.path(radii: RoundVideoShapes.radii(weights: layer.shape), center: CGPoint(x: side * 0.5, y: side * 0.5), side: side)
                self.coveredMaskLayer.isHidden = true
                if let cover, layer.size > 0.0, #available(iOS 16.0, macOS 13.0, *) {
                    self.coveredMaskLayer.isHidden = false
                    self.coveredMaskLayer.frame = self.maskLayer.bounds
                    self.coveredMaskLayer.path = path
                    self.coveredMaskLayer.opacity = Float(1.0 - cover.amount)
                    // The other picture's silhouette in this one's coordinates.
                    let center = CGPoint(x: ((cover.layer.center.x - layer.center.x) / layer.size + 0.5) * side, y: ((cover.layer.center.y - layer.center.y) / layer.size + 0.5) * side)
                    path = path.subtracting(RoundVideoShapes.path(radii: RoundVideoShapes.radii(weights: cover.layer.shape), center: center, side: cover.layer.size / layer.size * side))
                    self.appliedShape = nil
                }
                self.maskLayer.path = path
            }
            let crop = layer.crop(frameSize: frameSize)
            if self.appliedCrop != crop || self.appliedSide != side {
                self.appliedCrop = crop
                let scale = side / crop.width
                self.contentLayer.bounds = CGRect(origin: CGPoint(), size: contentSize)
                self.contentLayer.position = CGPoint(x: -crop.minX * scale, y: -crop.minY * scale)
                self.contentLayer.transform = CATransform3DMakeScale(frameSize.width * scale / contentSize.width, frameSize.height * scale / contentSize.height, 1.0)
            }
            self.appliedSide = side

            self.updateOutline(layer: layer, side: side)

            let windowness = layer.windowness * layer.alpha
            self.shadowLayer.isHidden = windowness <= 0.0
            self.rimLayer.isHidden = windowness <= 0.0 || self.hasOutline
            if windowness > 0.0 {
                let radius = layer.size * side * 0.5
                let center = CGPoint(x: layer.center.x * side, y: layer.center.y * side)
                let shadowRadius = radius * 1.1
                self.shadowLayer.frame = CGRect(x: center.x - shadowRadius, y: center.y + radius * 0.06 - shadowRadius, width: shadowRadius * 2.0, height: shadowRadius * 2.0)
                self.shadowLayer.opacity = Float(0.24 * windowness)

                let rimWidth = min(radius * 0.1, 1.0)
                let rimRadius = max(0.0, radius - rimWidth * 0.5)
                self.rimLayer.lineWidth = rimWidth
                self.rimLayer.path = CGPath(ellipseIn: CGRect(x: center.x - rimRadius, y: center.y - rimRadius, width: rimRadius * 2.0, height: rimRadius * 2.0), transform: nil)
                self.rimLayer.opacity = Float(0.17 * windowness)
            }
        }
    }

    /// The layers of the picture on top start here; those under it stay below.
    public static let windowZPosition: CGFloat = 3.0

    private let primary: Window
    private let secondary: Window

    /// The size of the whole video frame inside the content layers.
    public private(set) var contentSize = CGSize()

    /// Go beside the two windows' layers, into the same superlayer.
    public var decorationLayers: [CALayer] {
        return [self.primary.shadowLayer, self.primary.rimLayer, self.primary.outlineLayer, self.secondary.shadowLayer, self.secondary.rimLayer, self.secondary.outlineLayer]
    }

    /// The outline of light around both pictures, which they have while they are being recorded. Shown from the next update.
    public var hasOutline: Bool = false {
        didSet {
            self.primary.hasOutline = self.hasOutline
            self.secondary.hasOutline = self.hasOutline
        }
    }

    /// A content layer is its window's sublayer and has its anchor at the origin.
    public init(primaryLayer: CALayer, primaryContentLayer: CALayer, secondaryLayer: CALayer, secondaryContentLayer: CALayer) {
        self.primary = Window(layer: primaryLayer, contentLayer: primaryContentLayer)
        self.secondary = Window(layer: secondaryLayer, contentLayer: secondaryContentLayer)
        self.secondary.hide()
    }

    /// `side` is the message's square; `frameSize` the video's, in pixels. `contentSizeUpdated` comes before the layers
    /// are arranged, for what lies in the content layers.
    public func update(state: RoundVideoState, frameSize: CGSize, side: CGFloat, contentSizeUpdated: (CGSize) -> Void = { _ in }) {
        if side <= 0.0 || frameSize.width <= 0.0 || frameSize.height <= 0.0 {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }

        // The video at the scale the main picture needs, so that its layer is not resampled twice.
        let contentScale = side / min(frameSize.width, frameSize.height)
        let contentSize = CGSize(width: frameSize.width * contentScale, height: frameSize.height * contentScale)
        if self.contentSize != contentSize {
            self.contentSize = contentSize
            contentSizeUpdated(contentSize)
        }

        var isPrimaryOnTop = state.secondaryCover <= 0.0
        var cover: (layer: RoundVideoState.Layer, amount: CGFloat)?
        if let secondary = state.secondary, state.secondaryCover > 0.0 && state.secondaryCover < 1.0 {
            if #available(iOS 16.0, macOS 13.0, *) {
                isPrimaryOnTop = true
                cover = (secondary, state.secondaryCover)
            } else {
                isPrimaryOnTop = state.secondaryCover < 0.5
            }
        }
        self.primary.update(layer: state.primary, frameSize: frameSize, contentSize: contentSize, side: side, cover: cover)
        if let secondary = state.secondary {
            self.secondary.update(layer: secondary, frameSize: frameSize, contentSize: contentSize, side: side)
        } else {
            self.secondary.hide()
        }
        self.primary.updateOrder(isOnTop: isPrimaryOnTop)
        self.secondary.updateOrder(isOnTop: !isPrimaryOnTop)
    }
}
