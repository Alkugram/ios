import Foundation
import CoreGraphics

/// One change of a video message's look, at a moment of its video track.
public struct RoundVideoEvent: Equatable {
    /// A track's rect in tenths of a pixel of the video frame.
    public struct TrackRect: Equatable {
        public var x: Int32
        public var y: Int32
        public var width: Int32
        public var height: Int32

        public init(x: Int32, y: Int32, width: Int32, height: Int32) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public enum Change: Equatable {
        /// Where the frame holds each camera's picture.
        case tracks(primary: TrackRect, secondary: TrackRect?)
        /// `swapped`: the second camera is the main picture. `pip`: the other camera's window is shown.
        case layout(swapped: Bool, pip: Bool)
        case shape(RoundVideoShapes.Shape)
        /// The window's centre, in tenths of a pixel of the main picture.
        case pipMove(x: Int32, y: Int32)
        case pipCorner(left: Bool, bottom: Bool)
    }

    public var isInstant: Bool
    /// In ticks of the video track.
    public var pts: Int64
    public var change: Change

    public init(isInstant: Bool, pts: Int64, change: Change) {
        self.isInstant = isInstant
        self.pts = pts
        self.change = change
    }
}

/// What a video message shows at one moment. Positions are in units of the message's square (0 ... 1, y down), source
/// rects in units of the video frame.
public struct RoundVideoState: Equatable {
    public struct Layer: Equatable {
        public var source: CGRect
        public var center: CGPoint
        public var size: CGFloat
        public var shape: RoundVideoShapeWeights
        /// How much the picture is the other camera's window: its shadow and its rim of light.
        public var windowness: CGFloat
        public var alpha: CGFloat

        /// The square of the source that fills the window, in pixels of a frame of `frameSize`. Edges next to the other
        /// track are pulled in: codec blocks and filtering leak across the seam.
        public func crop(frameSize: CGSize) -> CGRect {
            let seam: CGFloat = 2.0
            var minX = self.source.minX * frameSize.width
            var minY = self.source.minY * frameSize.height
            var maxX = self.source.maxX * frameSize.width
            var maxY = self.source.maxY * frameSize.height
            if self.source.minX > 0.0 {
                minX += seam
            }
            if self.source.minY > 0.0 {
                minY += seam
            }
            if self.source.maxX < 1.0 {
                maxX -= seam
            }
            if self.source.maxY < 1.0 {
                maxY -= seam
            }
            let side = max(0.001, min(maxX - minX, maxY - minY))
            return CGRect(x: (minX + maxX - side) * 0.5, y: (minY + maxY - side) * 0.5, width: side, height: side)
        }
    }

    /// The silhouette of the message.
    public var shape: RoundVideoShapeWeights
    public var primary: Layer
    /// The second camera's picture, nil while there is none.
    public var secondary: Layer?
    /// How much the second camera's picture covers the main one where the two overlap: 1 in front of it, 0 behind it.
    public var secondaryCover: CGFloat
}

/// The display metadata of a video message as a function of its playback time, so seeking and looping need nothing
/// more. Each property keeps its own keyframes; a transition starts from wherever the property is at that moment. The
/// rules and the curves are Android's (`RoundVideoTimeline`, `RoundVideoDualLayout`).
public final class RoundVideoTimeline {
    public static let maxEventCount = 1024
    public static let transitionDuration: Double = 0.3
    public static let swapDuration: Double = 0.46
    /// Ticks per second assumed while the video's own are unknown.
    public static let defaultTimescale: Int32 = 30

    static let pipRadius: CGFloat = 0.18
    static let pipDistance: CGFloat = 0.44
    static let pipHiddenRadius: CGFloat = 0.02
    static let pipHiddenDistance: CGFloat = 0.30

    public let frameSize: CGSize
    /// The moment after which nothing changes any more.
    public private(set) var lastEventTime: Double = 0.0
    public private(set) var hasSecondaryTrack = false
    /// Whether the message is ever anything but a circle.
    public let hasOtherShapes: Bool

    private var shape = Channel(initial: RoundVideoShapeWeights(.circle).values)
    private var primary: Channel
    private var secondary = Channel(initial: [0.0, 0.0, 0.0, 0.0])
    private var secondaryPresence = Channel(initial: [0.0])
    private var swapped = Channel(initial: [0.0], curve: .swap)
    private var pip = Channel(initial: [0.0])
    private var pipPosition: Channel

    /// nil when there is nothing to apply: the message is then a plain circle.
    public init?(events: [RoundVideoEvent], frameSize: CGSize, timescale: Int32?) {
        if events.isEmpty || events.count > RoundVideoTimeline.maxEventCount || frameSize.width <= 0.0 || frameSize.height <= 0.0 {
            return nil
        }
        self.frameSize = frameSize
        self.hasOtherShapes = events.contains(where: { event in
            if case let .shape(shape) = event.change {
                return shape != .circle
            }
            return false
        })
        let side = min(frameSize.width, frameSize.height)
        let insetX = (frameSize.width - side) * 0.5 / frameSize.width
        let insetY = (frameSize.height - side) * 0.5 / frameSize.height
        self.primary = Channel(initial: [insetX, insetY, 1.0 - insetX, 1.0 - insetY])
        self.pipPosition = Channel(initial: RoundVideoTimeline.cornerPosition(left: false, bottom: false))

        let ticksPerSecond: Double
        if let timescale, timescale > 0 {
            ticksPerSecond = Double(timescale)
        } else {
            ticksPerSecond = Double(RoundVideoTimeline.defaultTimescale)
        }
        // Events of one moment keep their order: the later one wins.
        let sorted = events.enumerated().sorted(by: { lhs, rhs in
            if lhs.element.pts != rhs.element.pts {
                return lhs.element.pts < rhs.element.pts
            }
            return lhs.offset < rhs.offset
        })
        for (_, event) in sorted {
            let time = Double(max(0, event.pts)) / ticksPerSecond
            if self.apply(event.change, time: time, duration: event.isInstant ? 0.0 : RoundVideoTimeline.transitionDuration) {
                self.lastEventTime = max(self.lastEventTime, event.isInstant ? time : time + max(RoundVideoTimeline.transitionDuration, RoundVideoTimeline.swapDuration))
            }
        }
    }

    private func apply(_ change: RoundVideoEvent.Change, time: Double, duration: Double) -> Bool {
        switch change {
        case let .tracks(primary, secondary):
            guard let primaryRect = self.normalized(primary) else {
                return false
            }
            self.primary.add(time: time, duration: duration, target: primaryRect)
            let hadSecondary = self.secondaryPresence.value(at: time)[0] > 0.0
            if let secondary, let secondaryRect = self.normalized(secondary) {
                // A window that is not shown yet has no place to move from.
                self.secondary.add(time: time, duration: hadSecondary ? duration : 0.0, target: secondaryRect)
                self.secondaryPresence.add(time: time, duration: duration, target: [1.0])
                self.hasSecondaryTrack = true
            } else {
                self.secondaryPresence.add(time: time, duration: duration, target: [0.0])
            }
            return true
        case let .layout(swapped, pip):
            self.swapped.add(time: time, duration: duration > 0.0 ? RoundVideoTimeline.swapDuration : 0.0, target: [swapped ? 1.0 : 0.0])
            self.pip.add(time: time, duration: duration, target: [pip ? 1.0 : 0.0])
            return true
        case let .shape(shape):
            self.shape.add(time: time, duration: duration, target: RoundVideoShapeWeights(shape).values)
            return true
        case let .pipMove(x, y):
            let isSwapped = self.swapped.target[0] > 0.5 && self.secondaryPresence.target[0] > 0.0
            let rect = isSwapped ? self.secondary.target : self.primary.target
            let side = min((rect[2] - rect[0]) * self.frameSize.width, (rect[3] - rect[1]) * self.frameSize.height)
            if side <= 0.0 {
                return false
            }
            self.pipPosition.add(time: time, duration: duration, target: [CGFloat(x) / 10.0 / side, CGFloat(y) / 10.0 / side])
            return true
        case let .pipCorner(left, bottom):
            self.pipPosition.add(time: time, duration: duration, target: RoundVideoTimeline.cornerPosition(left: left, bottom: bottom))
            return true
        }
    }

    /// Left, top, right, bottom in units of the frame, clipped to it.
    private func normalized(_ rect: RoundVideoEvent.TrackRect) -> [CGFloat]? {
        if rect.width <= 0 || rect.height <= 0 {
            return nil
        }
        let width = self.frameSize.width * 10.0
        let height = self.frameSize.height * 10.0
        let result: [CGFloat] = [
            CGFloat(rect.x) / width,
            CGFloat(rect.y) / height,
            (CGFloat(rect.x) + CGFloat(rect.width)) / width,
            (CGFloat(rect.y) + CGFloat(rect.height)) / height
        ].map { max(0.0, min(1.0, $0)) }
        if result[2] <= result[0] || result[3] <= result[1] {
            return nil
        }
        return result
    }

    static func cornerPosition(left: Bool, bottom: Bool) -> [CGFloat] {
        let offset = self.pipDistance * 0.70710677
        return [0.5 + (left ? -offset : offset), 0.5 + (bottom ? offset : -offset)]
    }

    public func state(at time: Double) -> RoundVideoState {
        let time = max(0.0, time)
        let position = self.pipPosition.value(at: time)
        return RoundVideoTimeline.state(
            shape: RoundVideoShapeWeights(values: self.shape.value(at: time)),
            primarySource: RoundVideoTimeline.rect(self.primary.value(at: time)),
            secondarySource: RoundVideoTimeline.rect(self.secondary.value(at: time)),
            presence: self.secondaryPresence.value(at: time)[0],
            swap: self.swapped.value(at: time)[0],
            pip: self.pip.value(at: time)[0],
            position: CGPoint(x: position[0], y: position[1])
        )
    }

    /// `presence` of the second camera, `swap`: how far it has become the main picture, `pip`: how far the other one's
    /// window is out, at `position`.
    static func state(shape: RoundVideoShapeWeights, primarySource: CGRect, secondarySource: CGRect, presence: CGFloat, swap: CGFloat, pip: CGFloat, position: CGPoint) -> RoundVideoState {
        var state = RoundVideoState(
            shape: shape,
            primary: RoundVideoState.Layer(source: primarySource, center: CGPoint(x: 0.5, y: 0.5), size: 1.0, shape: shape, windowness: 0.0, alpha: 1.0),
            secondary: nil,
            secondaryCover: 1.0
        )
        if presence <= 0.0 {
            return state
        }

        let epsilon: CGFloat = 0.001
        let window = RoundVideoTimeline.window(position: position, shown: pip)
        var secondary = RoundVideoState.Layer(source: secondarySource, center: CGPoint(x: 0.5, y: 0.5), size: 1.0, shape: shape, windowness: 0.0, alpha: 1.0)

        func place(_ layer: inout RoundVideoState.Layer, _ circle: (center: CGPoint, radius: CGFloat), morph: CGFloat) {
            layer.center = circle.center
            layer.size = circle.radius * 2.0
            layer.shape = shape.fromCircle(amount: morph)
            layer.windowness = 1.0 - morph
        }

        if swap <= epsilon {
            place(&secondary, window, morph: 0.0)
            secondary.alpha = pip > epsilon ? presence : 0.0
            state.secondary = secondary
            state.secondaryCover = 1.0
        } else if swap >= 1.0 - epsilon {
            place(&state.primary, window, morph: 0.0)
            state.primary.alpha = pip > epsilon ? 1.0 : 0.0
            state.secondary = secondary
            state.secondaryCover = 0.0
        } else {
            let (growing, shrinking) = RoundVideoTimeline.swap(progress: swap, window: window)
            place(&secondary, growing, morph: swap)
            place(&state.primary, shrinking, morph: 1.0 - swap)
            state.secondary = secondary
            // The two still overlap half-way, so the order changes through a dissolve.
            let fade = max(0.0, min(1.0, (swap - 0.36) / (0.64 - 0.36)))
            state.secondaryCover = 1.0 - fade * fade * (3.0 - 2.0 * fade)
        }
        return state
    }

    private static func rect(_ values: [CGFloat]) -> CGRect {
        return CGRect(x: values[0], y: values[1], width: values[2] - values[0], height: values[3] - values[1])
    }

    /// The window shown `shown` of the way towards its place; hidden, it waits small on the same line, nearer the centre.
    private static func window(position: CGPoint, shown: CGFloat) -> (center: CGPoint, radius: CGFloat) {
        let hidden = self.pipHiddenDistance / self.pipDistance
        let hiddenX = 0.5 + (position.x - 0.5) * hidden
        let hiddenY = 0.5 + (position.y - 0.5) * hidden
        return (
            CGPoint(x: hiddenX + (position.x - hiddenX) * shown, y: hiddenY + (position.y - hiddenY) * shown),
            self.pipHiddenRadius + (self.pipRadius - self.pipHiddenRadius) * shown
        )
    }

    /// Both pictures `progress` of the way through a swap: they move along mirrored arcs, the big one giving up its size
    /// early and the small one taking it late.
    private static func swap(progress k: CGFloat, window: (center: CGPoint, radius: CGFloat)) -> (growing: (center: CGPoint, radius: CGFloat), shrinking: (center: CGPoint, radius: CGFloat)) {
        let dx = window.center.x - 0.5
        let dy = window.center.y - 0.5
        let distance = hypot(dx, dy)
        let ux = distance > 0.0001 ? dx / distance : 0.70710677
        let uy = distance > 0.0001 ? dy / distance : -0.70710677
        let sx: CGFloat = window.center.x >= 0.5 ? 1.0 : -1.0
        let sy: CGFloat = window.center.y < 0.5 ? 1.0 : -1.0
        let flip: CGFloat = -uy * sx + ux * sy >= 0.0 ? 1.0 : -1.0
        let nx = -uy * flip
        let ny = ux * flip
        let windowScale = window.radius / 0.5
        let swing = max(0.04, min(0.18, 0.42 * distance))
        let grown = pow(k, 2.5)
        let kept = pow(1.0 - k, 2.5)
        let wall = pow(sin(CGFloat.pi * k), 2.0)
        let side: CGFloat = dy * nx - dx * ny >= 0.0 ? 1.0 : -1.0
        let center = CGPoint(x: 0.5, y: 0.5)
        return (
            self.arc(from: window.center, to: center, sagitta: swing * side, progress: k, radius: (windowScale + (1.0 - windowScale) * grown) * 0.5, wall: wall),
            self.arc(from: center, to: window.center, sagitta: swing * side, progress: k, radius: (1.0 - (1.0 - windowScale) * (1.0 - kept)) * 0.5, wall: wall)
        )
    }

    private static func arc(from: CGPoint, to: CGPoint, sagitta: CGFloat, progress: CGFloat, radius: CGFloat, wall: CGFloat) -> (center: CGPoint, radius: CGFloat) {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let chord = hypot(dx, dy)
        let height = abs(sagitta)
        var x = from.x + dx * progress
        var y = from.y + dy * progress
        if chord > 0.0001 && height > 0.0001 {
            let arcRadius = (chord * chord / 4.0 + height * height) / (2.0 * height)
            let sign: CGFloat = sagitta > 0.0 ? 1.0 : -1.0
            let lx = -dy / chord * sign
            let ly = dx / chord * sign
            let ox = (from.x + to.x) * 0.5 - lx * (arcRadius - height)
            let oy = (from.y + to.y) * 0.5 - ly * (arcRadius - height)
            let start = atan2(from.y - oy, from.x - ox)
            var sweep = atan2(to.y - oy, to.x - ox) - start
            if sweep > CGFloat.pi {
                sweep -= 2.0 * CGFloat.pi
            }
            if sweep < -CGFloat.pi {
                sweep += 2.0 * CGFloat.pi
            }
            let angle = start + sweep * progress
            x = ox + arcRadius * cos(angle)
            y = oy + arcRadius * sin(angle)
        }
        return (
            CGPoint(
                x: x + (self.softClamp(x, radius * 1.10, 1.0 - radius * 1.10) - x) * wall,
                y: y + (self.softClamp(y, radius * 1.04, 1.0 - radius * 1.16) - y) * wall
            ),
            radius
        )
    }

    /// Keeps `value` inside the bounds, easing into them without a kink.
    private static func softClamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        if high < low {
            return (low + high) * 0.5
        }
        let margin: CGFloat = 0.06
        if high - low < margin * 2.0 {
            return max(low, min(high, value))
        }
        if value > high - margin {
            return high - margin + margin * tanh((value - (high - margin)) / margin)
        }
        if value < low + margin {
            return low + margin - margin * tanh(((low + margin) - value) / margin)
        }
        return value
    }

    enum Curve {
        case standard
        case swap

        func value(_ t: CGFloat) -> CGFloat {
            switch self {
            case .standard:
                return Curve.bezier(t, 0.25, 0.1, 0.25, 1.0)
            case .swap:
                return Curve.bezier(t, 0.3, 0.0, 0.2, 1.0)
            }
        }

        private static func bezier(_ t: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) -> CGFloat {
            if t <= 0.0 {
                return 0.0
            } else if t >= 1.0 {
                return 1.0
            }
            func point(_ u: CGFloat, _ p1: CGFloat, _ p2: CGFloat) -> CGFloat {
                let v = 1.0 - u
                return 3.0 * v * v * u * p1 + 3.0 * v * u * u * p2 + u * u * u
            }
            func slope(_ u: CGFloat, _ p1: CGFloat, _ p2: CGFloat) -> CGFloat {
                let v = 1.0 - u
                return 3.0 * v * v * p1 + 6.0 * v * u * (p2 - p1) + 3.0 * u * u * (1.0 - p2)
            }
            var u = t
            for _ in 0 ..< 8 {
                let x = point(u, x1, x2) - t
                let dx = slope(u, x1, x2)
                if abs(x) < 0.00001 || dx == 0.0 {
                    break
                }
                u = max(0.0, min(1.0, u - x / dx))
            }
            return point(u, y1, y2)
        }
    }

    /// The keyframes of one property.
    struct Channel {
        private struct Keyframe {
            var time: Double
            var duration: Double
            var from: [CGFloat]
            var to: [CGFloat]
        }

        let initial: [CGFloat]
        let curve: Curve
        private var keyframes: [Keyframe] = []

        init(initial: [CGFloat], curve: Curve = .standard) {
            self.initial = initial
            self.curve = curve
        }

        mutating func add(time: Double, duration: Double, target: [CGFloat]) {
            self.keyframes.append(Keyframe(time: time, duration: duration, from: self.value(at: time), to: target))
        }

        /// The value the latest keyframe heads to.
        var target: [CGFloat] {
            return self.keyframes.last?.to ?? self.initial
        }

        func value(at time: Double) -> [CGFloat] {
            var low = 0
            var high = self.keyframes.count - 1
            var found: Int?
            while low <= high {
                let middle = (low + high) / 2
                if self.keyframes[middle].time <= time {
                    found = middle
                    low = middle + 1
                } else {
                    high = middle - 1
                }
            }
            guard let found else {
                return self.initial
            }
            let keyframe = self.keyframes[found]
            if keyframe.duration <= 0.0 || time >= keyframe.time + keyframe.duration {
                return keyframe.to
            }
            let progress = self.curve.value(CGFloat((time - keyframe.time) / keyframe.duration))
            return zip(keyframe.from, keyframe.to).map { $0 + ($1 - $0) * progress }
        }
    }
}
