import Foundation
import UIKit
import Display
import TelegramCore
import GlassBackgroundComponent
import ChatMessageItemView
import ChatMessageInteractiveInstantVideoNode
import ChatInputAccessoryPanel

/// Swipe-to-reply carries a snapshot to the live upper edge of the composer.
/// A single glass outline rises to meet the video and recedes as it dissolves.
final class ChatReplyCircleMergeTransition {
    /// Keeps the running transition alive; the display link only holds it weakly.
    private static var current: ChatReplyCircleMergeTransition?

    private static let flightDuration: Double = 0.72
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
    private var lastTarget: CGRect?
    private var lastPanelTime: Double = 0.0
    private let originalAlpha: CGFloat

    private let containerView = UIView()
    private let glassView = GlassBackgroundView()
    private let videoView = UIView()
    private let blurView = UIVisualEffectView(effect: nil)
    private var blurAnimator: UIViewPropertyAnimator?
    private let maskLayer = CAShapeLayer()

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
        guard !transition.isFinished else { return nil }
        // The whole message leaves with the circle: a round video in a bubble keeps a circular
        // bubble background behind the video, and the duration and time labels would hang in the air.
        itemNode.alpha = 0.0
        return transition
    }

    private init(snapshotView: UIView, sourceRect: CGRect, messageId: EngineMessage.Id, itemNode: ChatMessageItemView, itemAnchor: CGPoint, captureAnchor: CGPoint) {
        self.snapshotView = snapshotView
        self.sourceRect = sourceRect
        self.messageId = messageId
        self.originalAlpha = itemNode.alpha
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

        self.maskLayer.frame = self.containerView.bounds
        self.maskLayer.contentsScale = hostView.window?.screen.scale ?? UIScreen.main.scale
        self.maskLayer.fillColor = UIColor.white.cgColor
        self.glassView.layer.mask = self.maskLayer

        self.videoView.clipsToBounds = true
        self.containerView.addSubview(self.videoView)
        self.videoView.addSubview(self.snapshotView)
        self.videoView.addSubview(self.blurView)
        // Scrub the blur as in DynamicIslandBlurNode, confined to the video.
        let animator = UIViewPropertyAnimator(duration: 1.0, curve: .linear)
        animator.addAnimations { [weak self] in
            self?.blurView.effect = UIBlurEffect(style: isDark ? .dark : .light)
        }
        self.blurAnimator = animator

        let hapticFeedback = HapticFeedback()
        hapticFeedback.prepareImpact(.soft)
        self.hapticFeedback = hapticFeedback

        self.update()
        guard !self.isFinished else { return }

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

    private func resolveTarget(hostView: UIView) -> CGRect? {
        guard self.isStarted, let panel = self.panelProvider?(), panel.window === hostView.window,
              let composer = panel.superview, !panel.bounds.isEmpty else {
            return nil
        }
        let rect = Self.presentedRect(of: composer, in: hostView)
        return rect.isEmpty ? nil : rect
    }

    /// The two fillet centres sit one fillet radius above the raised lip and
    /// exactly radius + fillet away from the video centre (external tangency).
    /// At first contact and full immersion their horizontal offset goes to zero.
    private static func outline(center: CGPoint, radius: CGFloat, edge: CGFloat, lift: CGFloat, span: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let lip = edge - lift
        let depth = center.y + radius - lip
        var offset: CGFloat = 0.0
        if depth <= 0.0 {
            path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: 2.0 * radius, height: 2.0 * radius))
            if lift <= 0.0 { return path }
        } else if depth < 2.0 * radius {
            let fillet = min(0.85 * radius, 1.25 * depth)
            let dy = lip - fillet - center.y
            offset = sqrt(max(0.0, (2.0 * radius - depth) * (depth + 2.0 * fillet)))
            let angle = atan2(dy, offset)
            let left = CGPoint(x: center.x - offset, y: lip - fillet)
            let right = CGPoint(x: center.x + offset, y: lip - fillet)
            path.addArc(center: left, radius: fillet, startAngle: .pi / 2.0, endAngle: -angle, clockwise: true)
            path.addArc(center: center, radius: radius, startAngle: .pi - angle, endAngle: 2.0 * .pi + angle, clockwise: false)
            path.addArc(center: right, radius: fillet, startAngle: .pi + angle, endAngle: .pi / 2.0, clockwise: true)
        } else if lift <= 0.0 {
            return path
        }

        // Continue both tangents to the real edge. Keep overlap under clear glass subpixel.
        let x = center.x
        let width = max(offset, span)
        let handle = (width - offset) * 0.42
        if offset == 0.0 {
            path.move(to: CGPoint(x: x, y: lip))
        }
        path.addCurve(to: CGPoint(x: x + width, y: edge),
                      control1: CGPoint(x: x + offset + handle, y: lip),
                      control2: CGPoint(x: x + width - handle, y: edge))
        path.addLine(to: CGPoint(x: x + width, y: edge + 0.35))
        path.addLine(to: CGPoint(x: x - width, y: edge + 0.35))
        path.addLine(to: CGPoint(x: x - width, y: edge))
        path.addCurve(to: CGPoint(x: x - offset, y: lip),
                      control1: CGPoint(x: x - width + handle, y: edge),
                      control2: CGPoint(x: x - offset - handle, y: lip))
        path.closeSubpath()
        return path
    }

    private func update() {
        guard !self.isFinished else {
            return
        }
        guard !UIAccessibility.isReduceMotionEnabled, let hostView = self.hostView, hostView.window != nil else {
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
            self.lastPanelTime = now
            if self.flightStartTimestamp == nil {
                self.flightStartTimestamp = now
            }
        } else if self.flightStartTimestamp != nil, now - self.lastPanelTime > 0.06 {
            // Allow a short panel rebuild, but abandon a dismissed reply.
            self.cancel()
            return
        } else if self.flightStartTimestamp == nil && now - self.captureTimestamp > Self.panelTimeout {
            self.cancel()
            return
        }

        var center = CGPoint(x: source.midX, y: source.midY)
        var radius = source.width * 0.5
        var lift: CGFloat = 0.0
        var span: CGFloat = 0.0
        var rim: CGFloat = 0.0
        var blur: CGFloat = 0.0
        var fade: CGFloat = 0.0
        var edge = source.maxY + 1.0

        if let start = self.flightStartTimestamp, let target = self.lastTarget {
            let t = CGFloat((now - start) / Self.flightDuration)
            if t >= 1.0 {
                self.finish()
                return
            }
            // Finish lateral travel before contact. Express the last stretch in
            // panel coordinates so the keyboard can move throughout absorption.
            let align = Self.ramp(t, from: 0.0, to: 0.52)
            let approach = Self.ramp(t, from: 0.0, to: 0.60)
            let sink = Self.ramp(t, from: 0.50, to: 0.94)
            let reach = Self.ramp(t, from: 0.52, to: 0.68)
            let settle = Self.ramp(t, from: 0.72, to: 1.0)
            edge = target.minY
            span = min(66.0, target.width * 0.36)
            let contactRadius = min(radius, 23.0, span * 0.32)
            radius = Self.lerp(radius, contactRadius, approach) * (1.0 - 0.55 * sink)
            center.x = Self.lerp(source.midX, target.midX, align)
            let clearance = Self.lerp(max(0.0, edge - source.maxY), 14.0, approach)
            let initialOverlap = max(0.0, source.maxY - edge) * (1.0 - align)
            center.y = edge - radius - clearance + initialOverlap + (16.0 + contactRadius) * sink
            // A partially occluded source can start below the edge. Delay the
            // glass contact until the snapshot has cleared the composer.
            if t < 0.52 {
                span = 0.0
                edge = max(edge, center.y + radius + 3.0)
            }
            lift = 9.0 * reach * (1.0 - settle)
            rim = 2.0 * reach
            blur = Self.ramp(t, from: 0.53, to: 0.76)
            fade = Self.ramp(t, from: 0.63, to: 0.80)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let diameter = 2.0 * radius
        self.videoView.bounds = CGRect(x: 0.0, y: 0.0, width: diameter, height: diameter)
        self.videoView.center = center
        self.videoView.layer.cornerRadius = radius
        self.snapshotView.bounds = CGRect(origin: .zero, size: source.size)
        self.snapshotView.center = CGPoint(x: radius, y: radius)
        let scale = diameter / source.width
        self.snapshotView.transform = CGAffineTransform(scaleX: scale, y: scale)
        self.snapshotView.alpha = 1.0 - fade
        self.blurView.frame = self.videoView.bounds
        self.maskLayer.path = Self.outline(center: center, radius: radius + rim, edge: edge, lift: lift, span: span)
        CATransaction.commit()

        // Let the glass show through as the snapshot fades. Keep the effect
        // view itself opaque throughout, as required by UIVisualEffectView.
        self.blurAnimator?.fractionComplete = 0.85 * blur * (1.0 - fade * fade)
        if !self.playedLandingHaptic && fade > 0.4 {
            self.playedLandingHaptic = true
            self.hapticFeedback?.impact(.soft)
        }
    }

    func finish() {
        if self.isFinished {
            return
        }
        self.isFinished = true

        self.displayLink?.invalidate()
        self.displayLink = nil

        self.blurAnimator?.stopAnimation(true)
        self.blurAnimator = nil
        self.panelProvider = nil

        self.containerView.removeFromSuperview()
        self.glassView.layer.mask = nil

        // A copy that never left sits exactly over the original, so swap back without a fade.
        let flew = self.flightStartTimestamp != nil && !UIAccessibility.isReduceMotionEnabled
        if let itemNode = self.itemNode {
            let transition: ContainedViewLayoutTransition = flew ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
            transition.updateAlpha(node: itemNode, alpha: self.originalAlpha)
        }

        if ChatReplyCircleMergeTransition.current === self {
            ChatReplyCircleMergeTransition.current = nil
        }
    }
}
