import Foundation
import UIKit
import Display
import TelegramCore
import GlassBackgroundComponent
import ChatMessageItemView
import ChatMessageInteractiveInstantVideoNode
import ChatInputAccessoryPanel

/// Swipe-to-reply on a round video message: the circle peels off the message and is swallowed by the
/// composer's liquid glass, the way the profile avatar is absorbed into the Dynamic Island.
///
/// While the circle sinks towards the reply panel's thumbnail and shrinks, the composer's glass swells
/// out of its top edge into a bump, reaches up to the circle with a glass neck and closes around it
/// with a glass rim; the circle is pulled down through the neck into the composer, the bump springs
/// back with a wobble, and the thumbnail appears where the circle went in.
///
/// Everything is one glass sheet below the input panel, shaped by a vector mask: the circle with its
/// rim, the bump, and a neck whose sides leave the circle along its tangent and land on the bump
/// along its top, so the joints are smooth without any blur (a blurred and thresholded metaball mask
/// is computed at a reduced resolution and its edges come out jagged). The video rides on top of the
/// glass, clipped to the circle. Below the composer's edge the real composer covers the sheet, so
/// only the part of the glass that comes out of it is seen; the bump and the neck are kept within the
/// composer's width.
///
/// The copy is on screen from the moment of the swipe (the original is hidden in the same frame) and
/// follows the message while the list moves, until the reply panel is laid out and the flight starts.
/// The panel is looked up again every frame, so a panel that is rebuilt mid-flight does not cut the
/// flight short.
final class ChatReplyCircleMergeTransition {
    /// Keeps the running transition alive; the display link only holds it weakly.
    private static var current: ChatReplyCircleMergeTransition?

    private static let flightDuration: Double = 0.72
    /// After the circle is in: the bump springs back.
    private static let settleDuration: Double = 0.45
    private static let dampingRatio: Double = 0.9
    /// Distance from the composer's edge at which the glass starts reaching for the circle.
    private static let neckReach: CGFloat = 170.0
    private static let maxRim: CGFloat = 4.0
    private static let maxBump: CGFloat = 18.0
    /// How long the copy waits in place for the reply panel before giving up.
    private static let panelTimeout: Double = 0.5

    private let snapshotView: UIView
    private let sourceRect: CGRect
    private let messageId: EngineMessage.Id
    private let captureTimestamp: Double
    /// The message's list item, followed while the list moves.
    private weak var itemNode: ChatMessageItemView?
    /// The circle's centre in the item node's coordinates; tracked to follow the list.
    private let itemAnchor: CGPoint
    private let captureAnchor: CGPoint
    private var sourceDelta = CGPoint()

    private weak var hostView: UIView?
    private var panelProvider: (() -> ChatInputAccessoryPanelView?)?
    private weak var thumbnailView: UIView?
    private var thumbnailAlpha: CGFloat = 1.0
    private var lastTarget: (thumbnail: CGRect, composer: CGRect)?
    private var lastBumpX: CGFloat?
    private var peakBump: CGFloat = 0.0

    private let containerView = UIView()
    private let glassView = GlassBackgroundView()
    private let circleClipLayer = CALayer()
    private let maskLayer = CALayer()
    private let maskCircleLayer = CALayer()
    private let maskNeckLayer = CAShapeLayer()
    private let maskBumpLayer = CALayer()

    private var displayLink: CADisplayLink?
    private var flightStartTimestamp: Double?
    private var hapticFeedback: HapticFeedback?
    private var playedLandingHaptic = false
    private var isStarted = false
    private var isFinished = false

    /// Replaces the circle on screen with a copy that the flight will carry. Returns nil when it
    /// cannot animate (no video on screen, Reduce Motion); the original is left untouched then.
    /// `hostView` must sit below the input panel; the copy is inserted right above `aboveView`.
    static func capture(itemNode: ChatMessageItemView, circleNode: ChatMessageInteractiveInstantVideoNode, messageId: EngineMessage.Id, hostView: UIView, aboveView: UIView?, isDark: Bool, preferClearGlass: Bool) -> ChatReplyCircleMergeTransition? {
        if UIAccessibility.isReduceMotionEnabled {
            return nil
        }
        guard let (snapshotView, circleFrame) = circleNode.makeCircleSnapshot() else {
            return nil
        }
        let frame = circleNode.view.convert(circleFrame, to: itemNode.view)
        let sourceRect = itemNode.view.convert(frame, to: hostView)
        if sourceRect.width < 1.0 || !sourceRect.intersects(hostView.bounds) {
            return nil
        }
        let itemAnchor = CGPoint(x: frame.midX, y: frame.midY)
        guard let captureAnchor = ChatReplyCircleMergeTransition.presentedPoint(itemAnchor, of: itemNode.view, in: hostView) else {
            return nil
        }

        ChatReplyCircleMergeTransition.current?.finish()

        let transition = ChatReplyCircleMergeTransition(snapshotView: snapshotView, sourceRect: sourceRect, messageId: messageId, itemNode: itemNode, itemAnchor: itemAnchor, captureAnchor: captureAnchor)
        ChatReplyCircleMergeTransition.current = transition
        transition.install(hostView: hostView, aboveView: aboveView, isDark: isDark, preferClearGlass: preferClearGlass)
        // The whole message leaves with the circle: a round video in a bubble keeps a circular
        // bubble background behind the video, and the duration and time labels would hang in the air.
        itemNode.alpha = 0.0
        return transition
    }

    private init(snapshotView: UIView, sourceRect: CGRect, messageId: EngineMessage.Id, itemNode: ChatMessageItemView, itemAnchor: CGPoint, captureAnchor: CGPoint) {
        self.snapshotView = snapshotView
        self.sourceRect = sourceRect
        self.messageId = messageId
        self.itemNode = itemNode
        self.itemAnchor = itemAnchor
        self.captureAnchor = captureAnchor
        self.captureTimestamp = CACurrentMediaTime()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    private func install(hostView: UIView, aboveView: UIView?, isDark: Bool, preferClearGlass: Bool) {
        self.hostView = hostView

        self.containerView.isUserInteractionEnabled = false
        self.containerView.frame = hostView.bounds
        if let aboveView, aboveView.superview === hostView {
            hostView.insertSubview(self.containerView, aboveSubview: aboveView)
        } else {
            hostView.addSubview(self.containerView)
        }

        // The glass covers the whole area; the mask gives it its shape.
        self.glassView.frame = self.containerView.bounds
        self.glassView.update(size: self.containerView.bounds.size, cornerRadius: 0.0, isDark: isDark, tintColor: .init(kind: preferClearGlass ? .clear : .panel), isInteractive: false, transition: .immediate)
        self.containerView.addSubview(self.glassView)

        self.circleClipLayer.masksToBounds = true
        self.containerView.layer.addSublayer(self.circleClipLayer)
        self.circleClipLayer.addSublayer(self.snapshotView.layer)

        self.maskLayer.frame = self.containerView.bounds
        for layer in [self.maskBumpLayer, self.maskCircleLayer] {
            layer.backgroundColor = UIColor.white.cgColor
        }
        self.maskNeckLayer.fillColor = UIColor.white.cgColor
        self.maskLayer.addSublayer(self.maskBumpLayer)
        self.maskLayer.addSublayer(self.maskNeckLayer)
        self.maskLayer.addSublayer(self.maskCircleLayer)
        self.containerView.layer.mask = self.maskLayer

        let hapticFeedback = HapticFeedback()
        hapticFeedback.prepareImpact(.soft)
        self.hapticFeedback = hapticFeedback

        self.update()

        let displayLink = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick))
        if #available(iOS 15.0, *) {
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        }
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    /// Shows the original circle again. Used when the reply is not set up after all.
    func cancel() {
        self.finish()
    }

    /// Lets the flight begin as soon as `panelProvider` returns the reply panel. Call it once the
    /// reply has been applied, so an older panel is never mistaken for the target.
    func start(panelProvider: @escaping () -> ChatInputAccessoryPanelView?) {
        if self.isFinished {
            return
        }
        self.panelProvider = panelProvider
        self.isStarted = true
    }

    private final class DisplayLinkTarget {
        private weak var owner: ChatReplyCircleMergeTransition?

        init(_ owner: ChatReplyCircleMergeTransition) {
            self.owner = owner
        }

        @objc func tick() {
            self.owner?.update()
        }
    }

    /// Damped spring from 0 to 1 that settles at `flightDuration`.
    private static func spring(_ t: Double) -> Double {
        let zeta = ChatReplyCircleMergeTransition.dampingRatio
        let decay = 5.3 / ChatReplyCircleMergeTransition.flightDuration
        let omega = decay / zeta
        let omegaD = omega * sqrt(1.0 - zeta * zeta)
        let envelope = exp(-decay * t)
        return 1.0 - envelope * (cos(omegaD * t) + (decay / omegaD) * sin(omegaD * t))
    }

    private static func ramp(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let x = max(0.0, min(1.0, (value - start) / (end - start)))
        return x * x * (3.0 - 2.0 * x)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        return a + (b - a) * t
    }

    /// Where a point of `view` is on screen this frame, in `hostView` coordinates. The list scrolls,
    /// the composer follows the keyboard and the panel slides in while the circle travels, so
    /// presentation geometry is read every frame.
    private static func presentedPoint(_ point: CGPoint, of view: UIView, in hostView: UIView) -> CGPoint? {
        guard view.window != nil else {
            return nil
        }
        if let layer = view.layer.presentation(), let hostLayer = hostView.layer.presentation() {
            return layer.convert(point, to: hostLayer)
        }
        return view.convert(point, to: hostView)
    }

    private static func presentedRect(of view: UIView, in hostView: UIView) -> CGRect {
        if let layer = view.layer.presentation(), let hostLayer = hostView.layer.presentation() {
            return layer.convert(layer.bounds, to: hostLayer)
        }
        return view.convert(view.bounds, to: hostView)
    }

    /// The reply panel's thumbnail and the composer's top edge, in host coordinates. Hides whichever
    /// thumbnail view the panel currently shows.
    private func resolveTarget(hostView: UIView) -> (thumbnail: CGRect, composer: CGRect)? {
        guard self.isStarted, let panelView = self.panelProvider?(), panelView.window != nil, let containerView = panelView.superview, let transitionData = panelView.transitionData else {
            return nil
        }
        let composerRect = ChatReplyCircleMergeTransition.presentedRect(of: containerView, in: hostView)
        guard let thumbnailView = transitionData.imageView else {
            // The panel shows its thumbnail only once the replied message has loaded. Fly to where
            // it is going to be, right after the panel's line, rather than holding the circle.
            let lineRect = transitionData.lineView.convert(transitionData.lineView.bounds, to: hostView)
            let panelRect = panelView.convert(panelView.bounds, to: hostView)
            let side: CGFloat = 30.0
            return (CGRect(x: lineRect.maxX + 8.0, y: panelRect.midY - side * 0.5, width: side, height: side), composerRect)
        }
        if thumbnailView !== self.thumbnailView {
            if let previous = self.thumbnailView {
                previous.alpha = self.thumbnailAlpha
            }
            self.thumbnailView = thumbnailView
            self.thumbnailAlpha = thumbnailView.alpha
            thumbnailView.alpha = 0.0
        }
        // The thumbnail is aimed at where it will be once the layout settles: a reply opens the
        // keyboard, and the composer jumps up by its height while the circle travels, so aiming at
        // the composer's on-screen position would send the circle down under the keyboard. The
        // glass still grows from the composer's edge where it is on screen right now.
        let thumbnailRect = thumbnailView.convert(thumbnailView.bounds, to: hostView)
        return (thumbnailRect, composerRect)
    }

    private func update() {
        guard !self.isFinished else {
            return
        }
        guard let hostView = self.hostView, hostView.window != nil else {
            self.finish()
            return
        }
        let now = CACurrentMediaTime()

        // Follow the message while the list moves under it (the composer grows by the reply panel).
        // Vertically only: the item's horizontal motion is the swipe springing back (its bounds
        // origin), and the copy must leave from where the finger released the circle.
        if let itemNode = self.itemNode, itemNode.item?.message.id == self.messageId, let anchor = ChatReplyCircleMergeTransition.presentedPoint(self.itemAnchor, of: itemNode.view, in: hostView) {
            self.sourceDelta = CGPoint(x: 0.0, y: anchor.y - self.captureAnchor.y)
        }
        let source = self.sourceRect.offsetBy(dx: self.sourceDelta.x, dy: self.sourceDelta.y)

        if let target = self.resolveTarget(hostView: hostView) {
            self.lastTarget = target
            if self.flightStartTimestamp == nil {
                self.flightStartTimestamp = now
            }
        }

        var center = CGPoint(x: source.midX, y: source.midY)
        var diameter = source.width
        var neckStrength: CGFloat = 0.0
        var edge: CGFloat = .greatestFiniteMagnitude
        var circleAlpha: CGFloat = 1.0
        var containerAlpha: CGFloat = 1.0
        var liftScale: CGFloat = 1.0
        var bump: CGFloat = 0.0
        var time: Double = 0.0
        var isSettling = false

        if let flightStartTimestamp = self.flightStartTimestamp, let target = self.lastTarget {
            time = now - flightStartTimestamp
            edge = target.composer.minY

            if time < ChatReplyCircleMergeTransition.flightDuration {
                let progress = CGFloat(ChatReplyCircleMergeTransition.spring(time))
                let clamped = max(0.0, min(1.0, progress))

                // Nearly straight towards the thumbnail, bowing slightly so the last stretch comes
                // down into the composer rather than across it.
                let sourceCenter = center
                let targetCenter = CGPoint(x: target.thumbnail.midX, y: target.thumbnail.midY)
                let control = CGPoint(x: ChatReplyCircleMergeTransition.lerp(sourceCenter.x, targetCenter.x, 0.4), y: ChatReplyCircleMergeTransition.lerp(sourceCenter.y, targetCenter.y, 0.6))
                let u = 1.0 - progress
                center = CGPoint(
                    x: u * u * sourceCenter.x + 2.0 * u * progress * control.x + progress * progress * targetCenter.x,
                    y: u * u * sourceCenter.y + 2.0 * u * progress * control.y + progress * progress * targetCenter.y
                )

                // The circle gets smaller all the way down, the way the avatar shrinks into the island.
                diameter = max(1.0, ChatReplyCircleMergeTransition.lerp(source.width, target.thumbnail.width, clamped))

                let gap = edge - (center.y + diameter * 0.5)
                neckStrength = 1.0 - ChatReplyCircleMergeTransition.ramp(gap, from: 0.0, to: ChatReplyCircleMergeTransition.neckReach)

                // The glass swells out of the composer as the circle comes, and is at its fullest
                // while it swallows the circle.
                bump = ChatReplyCircleMergeTransition.maxBump * neckStrength
                self.peakBump = bump

                // Under the composer the video dissolves into the glass.
                circleAlpha = 1.0 - ChatReplyCircleMergeTransition.ramp(clamped, from: 0.82, to: 1.0)
                if let thumbnailView = self.thumbnailView {
                    let reveal = ChatReplyCircleMergeTransition.ramp(clamped, from: 0.8, to: 0.97)
                    thumbnailView.alpha = self.thumbnailAlpha * reveal
                }

                // Lift: the copy rises off the message for a moment before it travels.
                let liftDuration: Double = 0.16
                liftScale = time < liftDuration ? 1.0 + 0.04 * CGFloat(sin(Double.pi * time / liftDuration)) : 1.0
            } else {
                // Swallowed: the bump springs back into the composer with a wobble.
                isSettling = true
                let settleTime = CGFloat(time - ChatReplyCircleMergeTransition.flightDuration)
                bump = max(0.0, self.peakBump * exp(-7.0 * settleTime) * cos(17.0 * settleTime))
                circleAlpha = 0.0
                center = CGPoint(x: target.thumbnail.midX, y: target.thumbnail.midY)
                diameter = target.thumbnail.width
                containerAlpha = 1.0 - ChatReplyCircleMergeTransition.ramp(settleTime, from: CGFloat(ChatReplyCircleMergeTransition.settleDuration) - 0.12, to: CGFloat(ChatReplyCircleMergeTransition.settleDuration))
                if let thumbnailView = self.thumbnailView {
                    thumbnailView.alpha = self.thumbnailAlpha
                }
            }
        } else if now - self.captureTimestamp > ChatReplyCircleMergeTransition.panelTimeout {
            self.finish()
            return
        }

        let radius = diameter * 0.5
        // The glass closes around the circle as it is caught.
        let rim = isSettling ? 0.0 : ChatReplyCircleMergeTransition.maxRim * neckStrength

        // While the neck pulls on it, the circle stretches towards the composer, keeping its top.
        let stretch = isSettling ? 0.0 : neckStrength * (edge > center.y ? 1.0 : 0.0)
        let scaleX = liftScale * (1.0 - 0.04 * stretch)
        let scaleY = liftScale * (1.0 + 0.1 * stretch)
        let circleCenter = CGPoint(x: center.x, y: center.y + radius * (scaleY - liftScale))
        let circleTransform = CATransform3DMakeScale(scaleX, scaleY, 1.0)
        let circleBounds = CGRect(origin: CGPoint(), size: CGSize(width: diameter, height: diameter))

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        self.containerView.alpha = containerAlpha

        self.circleClipLayer.opacity = Float(circleAlpha)
        self.circleClipLayer.bounds = circleBounds
        self.circleClipLayer.position = circleCenter
        self.circleClipLayer.cornerRadius = radius
        self.circleClipLayer.transform = circleTransform
        self.snapshotView.layer.bounds = CGRect(origin: CGPoint(), size: source.size)
        self.snapshotView.layer.position = CGPoint(x: radius, y: radius)
        let snapshotScale = diameter / max(1.0, source.width)
        self.snapshotView.layer.transform = CATransform3DMakeScale(snapshotScale, snapshotScale, 1.0)

        let glassDiameter = isSettling ? 0.0 : diameter + 2.0 * rim
        self.maskCircleLayer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: glassDiameter, height: glassDiameter))
        self.maskCircleLayer.position = circleCenter
        self.maskCircleLayer.cornerRadius = glassDiameter * 0.5
        self.maskCircleLayer.transform = circleTransform

        // The bump and the neck stay within the composer's width.
        let composerRect = self.lastTarget?.composer ?? CGRect(x: 0.0, y: edge, width: self.containerView.bounds.width, height: 0.0)
        let bumpX: CGFloat
        if isSettling, let lastBumpX = self.lastBumpX {
            bumpX = lastBumpX
        } else {
            let bumpHalfWidth = (56.0 + 4.0 * ChatReplyCircleMergeTransition.maxBump) * 0.5
            bumpX = max(composerRect.minX + bumpHalfWidth, min(composerRect.maxX - bumpHalfWidth, circleCenter.x))
            self.lastBumpX = bumpX
        }
        let bumpTop = edge - bump

        // The bump: a capsule rising `bump` points out of the composer's edge, wider the higher it is.
        if bump > 0.5 {
            let bumpWidth = 56.0 + 4.0 * bump
            let bumpHeight = bump + 30.0
            self.maskBumpLayer.isHidden = false
            self.maskBumpLayer.frame = CGRect(x: bumpX - bumpWidth * 0.5, y: bumpTop, width: bumpWidth, height: bumpHeight)
            self.maskBumpLayer.cornerRadius = min(bumpWidth, bumpHeight) * 0.5
        } else {
            self.maskBumpLayer.isHidden = true
        }

        // The neck. Each side leaves the circle along its tangent, heading in and down, and lands on
        // the bump heading out along its top, so it meets both shapes without a corner and pinches
        // in between; it grows wider at both ends as the circle comes closer.
        let radiusX = (radius + rim) * scaleX
        let radiusY = (radius + rim) * scaleY
        let attachAngle = (12.0 + 38.0 * neckStrength) * CGFloat.pi / 180.0
        let attachY = circleCenter.y + radiusY * cos(attachAngle)
        let landY = bumpTop + 3.0
        let gap = landY - attachY
        if !isSettling && neckStrength > 0.05 && gap > 1.0 && glassDiameter > 0.0 {
            let attachHalfWidth = radiusX * sin(attachAngle)
            let landHalfWidth = min(8.0 + 30.0 * neckStrength, (56.0 + 4.0 * bump) * 0.5 - 4.0)
            let minHalfWidth = 1.5 + 5.0 * neckStrength
            // The tangent at the attachment point, pointing towards the bottom of the circle.
            var tangent = CGPoint(x: radiusX * cos(attachAngle), y: radiusY * sin(attachAngle))
            let tangentLength = max(0.001, hypot(tangent.x, tangent.y))
            tangent = CGPoint(x: tangent.x / tangentLength, y: tangent.y / tangentLength)
            let leave = gap * 0.55
            let arrive = gap * 0.45 + landHalfWidth * 0.3

            func side(_ sign: CGFloat) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
                let start = CGPoint(x: circleCenter.x + sign * attachHalfWidth, y: attachY)
                var control1 = CGPoint(x: start.x - sign * tangent.x * leave, y: start.y + tangent.y * leave)
                let end = CGPoint(x: bumpX + sign * landHalfWidth, y: landY)
                var control2 = CGPoint(x: end.x - sign * arrive, y: end.y)
                // Never past the neck's middle: the two sides would cross into a bow tie.
                if sign < 0.0 {
                    control1.x = min(control1.x, circleCenter.x - minHalfWidth)
                    control2.x = min(control2.x, bumpX - minHalfWidth)
                } else {
                    control1.x = max(control1.x, circleCenter.x + minHalfWidth)
                    control2.x = max(control2.x, bumpX + minHalfWidth)
                }
                return (start, control1, control2, end)
            }
            let left = side(-1.0)
            let right = side(1.0)
            let path = CGMutablePath()
            path.move(to: left.0)
            path.addCurve(to: left.3, control1: left.1, control2: left.2)
            path.addLine(to: CGPoint(x: left.3.x, y: landY + 10.0))
            path.addLine(to: CGPoint(x: right.3.x, y: landY + 10.0))
            path.addLine(to: right.3)
            path.addCurve(to: right.0, control1: right.2, control2: right.1)
            path.addLine(to: circleCenter)
            path.closeSubpath()
            self.maskNeckLayer.path = path
            self.maskNeckLayer.isHidden = false
        } else {
            self.maskNeckLayer.path = nil
            self.maskNeckLayer.isHidden = true
        }

        CATransaction.commit()

        if !self.playedLandingHaptic && self.flightStartTimestamp != nil && circleAlpha < 0.6 {
            self.playedLandingHaptic = true
            self.hapticFeedback?.impact(.soft)
        }

        if self.flightStartTimestamp != nil && time >= ChatReplyCircleMergeTransition.flightDuration + ChatReplyCircleMergeTransition.settleDuration {
            self.finish()
        }
    }

    /// Hands over to the real thumbnail and brings the original circle back.
    func finish() {
        if self.isFinished {
            return
        }
        self.isFinished = true

        self.displayLink?.invalidate()
        self.displayLink = nil

        if let thumbnailView = self.thumbnailView {
            thumbnailView.alpha = self.thumbnailAlpha
        }
        self.thumbnailView = nil
        self.panelProvider = nil

        self.containerView.removeFromSuperview()
        self.containerView.layer.mask = nil

        // A copy that never left sits exactly over the original, so swap back without a fade.
        let flew = self.flightStartTimestamp != nil
        if let itemNode = self.itemNode {
            let transition: ContainedViewLayoutTransition = flew ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
            transition.updateAlpha(node: itemNode, alpha: 1.0)
        }

        if ChatReplyCircleMergeTransition.current === self {
            ChatReplyCircleMergeTransition.current = nil
        }
    }
}
