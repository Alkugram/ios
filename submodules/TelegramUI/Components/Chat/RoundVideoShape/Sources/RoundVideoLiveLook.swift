import CoreGraphics
import Foundation

/// The look of a video message while it is being recorded: the shape, which camera is the big picture and the other
/// one's window. It moves with the receiver's own curves, so the screen shows what will be sent; only a dragged window
/// follows the finger at once and springs into its corner.
///
/// The back camera is `primary`, the front one `secondary` of the state.
public struct RoundVideoLiveLook {
    public struct Corner: Equatable {
        public var isLeft: Bool
        public var isBottom: Bool

        public init(isLeft: Bool, isBottom: Bool) {
            self.isLeft = isLeft
            self.isBottom = isBottom
        }
    }

    private struct Spring {
        let time: Double
        let from: CGPoint
        let to: CGPoint
        let velocity: CGPoint

        static let duration: Double = 0.9

        func value(at time: Double) -> CGPoint {
            let t = CGFloat(max(0.0, time - self.time))
            if Double(t) >= Spring.duration {
                return self.to
            }
            let damping: CGFloat = 0.86
            let omega = 2.0 * CGFloat.pi / 0.42
            let dampedOmega = omega * sqrt(1.0 - damping * damping)
            let decay = exp(-damping * omega * t)
            func axis(_ from: CGFloat, _ to: CGFloat, _ velocity: CGFloat) -> CGFloat {
                let offset = from - to
                return to + decay * (offset * cos(dampedOmega * t) + (velocity + damping * omega * offset) / dampedOmega * sin(dampedOmega * t))
            }
            return CGPoint(x: axis(self.from.x, self.to.x, self.velocity.x), y: axis(self.from.y, self.to.y, self.velocity.y))
        }
    }

    private static let whole = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
    private static let flipDuration: Double = 0.2

    public private(set) var shape: RoundVideoShapes.Shape
    public private(set) var isDual = false
    public private(set) var isFrontMain: Bool
    public private(set) var corner: Corner
    public private(set) var drag: CGPoint?

    private let hasBothCameras: Bool
    private var shapeChannel: RoundVideoTimeline.Channel
    private var pip = RoundVideoTimeline.Channel(initial: [0.0])
    private var swap: RoundVideoTimeline.Channel
    /// How much of the front camera shows over the back one while there is no window.
    private var front: RoundVideoTimeline.Channel
    private var spring: Spring?
    private var settledTime: Double = 0.0

    /// `hasBothCameras`: both deliver all the time, so the picture of either is at hand.
    public init(shape: RoundVideoShapes.Shape, isFrontMain: Bool, hasBothCameras: Bool, corner: Corner) {
        self.shape = shape
        self.isFrontMain = isFrontMain
        self.hasBothCameras = hasBothCameras
        self.corner = corner
        self.shapeChannel = RoundVideoTimeline.Channel(initial: RoundVideoShapeWeights(shape).values)
        self.swap = RoundVideoTimeline.Channel(initial: [isFrontMain ? 1.0 : 0.0], curve: .swap)
        self.front = RoundVideoTimeline.Channel(initial: [isFrontMain ? 1.0 : 0.0])
    }

    public mutating func setShape(_ shape: RoundVideoShapes.Shape, time: Double) {
        if self.shape == shape {
            return
        }
        self.shape = shape
        self.shapeChannel.add(time: time, duration: RoundVideoTimeline.transitionDuration, target: RoundVideoShapeWeights(shape).values)
        self.settle(time + RoundVideoTimeline.transitionDuration)
    }

    public mutating func setDual(_ isDual: Bool, time: Double) {
        if self.isDual == isDual || (isDual && !self.hasBothCameras) {
            return
        }
        self.isDual = isDual
        if !isDual {
            self.drag = nil
        }
        self.pip.add(time: time, duration: RoundVideoTimeline.transitionDuration, target: [isDual ? 1.0 : 0.0])
        self.settle(time + RoundVideoTimeline.transitionDuration)
    }

    public mutating func setFrontMain(_ isFrontMain: Bool, time: Double) {
        if self.isFrontMain == isFrontMain {
            return
        }
        self.isFrontMain = isFrontMain
        let target: CGFloat = isFrontMain ? 1.0 : 0.0
        if self.pip.value(at: time)[0] > 0.0 {
            self.swap.add(time: time, duration: RoundVideoTimeline.swapDuration, target: [target])
            self.front.add(time: time, duration: 0.0, target: [target])
            self.settle(time + RoundVideoTimeline.swapDuration)
        } else {
            self.swap.add(time: time, duration: 0.0, target: [target])
            self.front.add(time: time, duration: RoundVideoLiveLook.flipDuration, target: [target])
            self.settle(time + RoundVideoLiveLook.flipDuration)
        }
    }

    /// Where the window's centre is, in parts of the message's side.
    public func windowCenter(at time: Double) -> CGPoint {
        if let drag = self.drag {
            return drag
        }
        if let spring = self.spring {
            return spring.value(at: time)
        }
        return RoundVideoLiveLook.position(self.corner)
    }

    public mutating func startDrag(time: Double) {
        self.drag = self.windowCenter(at: time)
    }

    /// The window keeps to the message, giving a little past its edges.
    public mutating func updateDrag(_ position: CGPoint) {
        if self.drag == nil {
            return
        }
        let radius = RoundVideoTimeline.pipRadius
        func limited(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let margin: CGFloat = 0.02
            if value < low {
                return low - margin * tanh((low - value) / (margin * 4.0))
            } else if value > high {
                return high + margin * tanh((value - high) / (margin * 4.0))
            }
            return value
        }
        self.drag = CGPoint(x: limited(position.x, radius * 1.10, 1.0 - radius * 1.10), y: limited(position.y, radius * 1.04, 1.0 - radius * 1.16))
    }

    /// `velocity` in sides a second: a throw lands in the corner it heads to.
    public mutating func endDrag(velocity: CGPoint, time: Double) {
        guard let drag = self.drag else {
            return
        }
        self.drag = nil
        self.corner = Corner(isLeft: drag.x + velocity.x * 0.12 < 0.5, isBottom: drag.y + velocity.y * 0.12 > 0.5)
        let speed = hypot(velocity.x, velocity.y)
        let scale = speed > 1.2 ? 1.2 / speed : 1.0
        self.spring = Spring(time: time, from: drag, to: RoundVideoLiveLook.position(self.corner), velocity: CGPoint(x: velocity.x * scale, y: velocity.y * scale))
        self.settle(time + Spring.duration)
    }

    public func windowContains(_ position: CGPoint, time: Double) -> Bool {
        if !self.isDual {
            return false
        }
        let center = self.windowCenter(at: time)
        return hypot(position.x - center.x, position.y - center.y) <= RoundVideoTimeline.pipRadius * 1.25
    }

    public func isMoving(at time: Double) -> Bool {
        return time < self.settledTime
    }

    public func state(at time: Double) -> RoundVideoState {
        let shape = RoundVideoShapeWeights(values: self.shapeChannel.value(at: time))
        let pip = self.pip.value(at: time)[0]
        if pip <= 0.0 && self.hasBothCameras {
            // One picture, or one dissolving into the other.
            let front = self.front.value(at: time)[0]
            func layer(alpha: CGFloat) -> RoundVideoState.Layer {
                return RoundVideoState.Layer(source: RoundVideoLiveLook.whole, center: CGPoint(x: 0.5, y: 0.5), size: 1.0, shape: shape, windowness: 0.0, alpha: alpha)
            }
            return RoundVideoState(shape: shape, primary: layer(alpha: front < 1.0 ? 1.0 : 0.0), secondary: layer(alpha: front), secondaryCover: 1.0)
        }
        return RoundVideoTimeline.state(
            shape: shape,
            primarySource: RoundVideoLiveLook.whole,
            secondarySource: RoundVideoLiveLook.whole,
            presence: self.hasBothCameras ? 1.0 : 0.0,
            swap: self.swap.value(at: time)[0],
            pip: pip,
            position: self.windowCenter(at: time)
        )
    }

    private mutating func settle(_ time: Double) {
        self.settledTime = max(self.settledTime, time)
    }

    private static func position(_ corner: Corner) -> CGPoint {
        let position = RoundVideoTimeline.cornerPosition(left: corner.isLeft, bottom: corner.isBottom)
        return CGPoint(x: position[0], y: position[1])
    }
}
