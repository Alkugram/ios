import Foundation
import UIKit
import Display
import ChatMessageItemView
import ChatInputAccessoryPanel

/// Swipe-to-reply: a copy of the swiped bubble peels off where the finger released it, travels on an
/// arc into the composer and turns into the reply panel there.
///
/// The copy is captured while the bubble is still displaced by the swipe (`setupReply` runs before the
/// bubble springs back), so the original returning to its place and the copy leaving it read as one
/// motion. The panel's own line, title and text stay hidden while the copy is in the air and are
/// revealed on landing, where the copy matches them exactly.
///
/// The flight is driven frame by frame rather than by Core Animation because its target moves: the
/// panel slides in and the composer rises with the keyboard while the copy is travelling, so every
/// frame re-reads the panel's on-screen (presentation) position.
final class ChatReplyFlightTransition {
    /// Keeps the running flight alive; the display link only holds it weakly.
    private static var current: ChatReplyFlightTransition?

    private static let duration: Double = 0.48
    private static let dampingRatio: Double = 0.82

    private let bubbleImage: UIImage
    private let sourceRect: CGRect
    private let captureTimestamp: Double

    private weak var hostView: UIView?
    private weak var panelView: ChatInputAccessoryPanelView?
    private var transitionData: ChatInputAccessoryPanelTransitionData?
    private var hiddenViews: [(UIView, CGFloat)] = []

    private let containerView = UIView()
    private let shadowLayer = CALayer()
    private let clipLayer = CALayer()
    private let bubbleLayer = CALayer()
    private let lineLayer = CALayer()
    private let titleLayer = CALayer()
    private let textLayer = CALayer()
    private var renderedPanelContent = false

    private var displayLink: CADisplayLink?
    private var startTimestamp: Double = 0.0
    private var hapticFeedback: HapticFeedback?
    private var playedLandingHaptic = false
    private var isFinished = false

    /// Captures the bubble as it is on screen right now. Returns nil when the message cannot fly
    /// (no bubble snapshot, Reduce Motion, or a bubble too large to be worth rasterizing).
    static func capture(itemNode: ChatMessageItemView, hostView: UIView) -> ChatReplyFlightTransition? {
        if UIAccessibility.isReduceMotionEnabled {
            return nil
        }
        let contentFrame = itemNode.contentFrame()
        if contentFrame.width < 1.0 || contentFrame.height < 1.0 || contentFrame.height > hostView.bounds.height * 1.5 {
            return nil
        }
        guard let (image, subFrame) = itemNode.makeContentSnapshot() else {
            return nil
        }
        let sourceRect = itemNode.view.convert(subFrame, to: hostView)
        if !sourceRect.intersects(hostView.bounds) {
            return nil
        }
        return ChatReplyFlightTransition(bubbleImage: image, sourceRect: sourceRect)
    }

    private init(bubbleImage: UIImage, sourceRect: CGRect) {
        self.bubbleImage = bubbleImage
        self.sourceRect = sourceRect
        self.captureTimestamp = CACurrentMediaTime()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    /// Starts the flight towards `panelView`. A capture that waited too long (an alert was shown in
    /// between, for example) no longer matches the screen and is dropped.
    func start(hostView: UIView, panelView: ChatInputAccessoryPanelView) {
        guard CACurrentMediaTime() - self.captureTimestamp < 0.4, panelView.window != nil, let transitionData = panelView.transitionData else {
            return
        }
        ChatReplyFlightTransition.current?.finish()
        ChatReplyFlightTransition.current = self

        self.hostView = hostView
        self.panelView = panelView
        self.transitionData = transitionData

        var hiddenViews: [UIView] = [transitionData.titleView, transitionData.textView, transitionData.lineView]
        if let tintTextView = transitionData.tintTextView {
            hiddenViews.append(tintTextView)
        }
        for view in hiddenViews {
            self.hiddenViews.append((view, view.alpha))
            view.alpha = 0.0
        }

        self.containerView.isUserInteractionEnabled = false
        self.containerView.frame = hostView.bounds
        hostView.addSubview(self.containerView)

        let scale = hostView.window?.screen.scale ?? UIScreenScale

        self.shadowLayer.shadowColor = UIColor.black.cgColor
        self.shadowLayer.shadowRadius = 14.0
        self.shadowLayer.shadowOffset = CGSize(width: 0.0, height: 6.0)
        self.shadowLayer.shadowOpacity = 0.0
        self.containerView.layer.addSublayer(self.shadowLayer)

        self.clipLayer.masksToBounds = true
        self.clipLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        self.containerView.layer.addSublayer(self.clipLayer)

        self.bubbleLayer.contents = self.bubbleImage.cgImage
        self.bubbleLayer.contentsScale = self.bubbleImage.scale
        self.bubbleLayer.anchorPoint = CGPoint()
        if let blurFilter = CALayer.blur() {
            blurFilter.setValue(0.0 as NSNumber, forKey: "inputRadius")
            self.bubbleLayer.filters = [blurFilter]
        }
        self.clipLayer.addSublayer(self.bubbleLayer)

        self.lineLayer.backgroundColor = (transitionData.lineView.tintColor ?? .systemBlue).cgColor
        self.lineLayer.cornerRadius = 1.0
        self.lineLayer.opacity = 0.0
        self.clipLayer.addSublayer(self.lineLayer)

        for layer in [self.titleLayer, self.textLayer] {
            layer.contentsScale = scale
            layer.anchorPoint = CGPoint()
            layer.opacity = 0.0
            self.clipLayer.addSublayer(layer)
        }

        let hapticFeedback = HapticFeedback()
        hapticFeedback.prepareImpact(.soft)
        self.hapticFeedback = hapticFeedback

        self.startTimestamp = CACurrentMediaTime()
        self.update(time: 0.0)

        let displayLink = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick))
        if #available(iOS 15.0, *) {
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        }
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    private final class DisplayLinkTarget {
        private weak var owner: ChatReplyFlightTransition?

        init(_ owner: ChatReplyFlightTransition) {
            self.owner = owner
        }

        @objc func tick() {
            guard let owner = self.owner else {
                return
            }
            owner.update(time: CACurrentMediaTime() - owner.startTimestamp)
        }
    }

    /// Damped spring from 0 to 1 that settles (within 0.5%) at `duration`, with ~1% overshoot.
    private static func spring(_ t: Double) -> Double {
        let zeta = ChatReplyFlightTransition.dampingRatio
        let decay = 5.3 / ChatReplyFlightTransition.duration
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

    /// The panel's on-screen frame this frame, in host coordinates. Presentation layers carry the
    /// in-flight positions of the panel sliding in and of the composer following the keyboard.
    private func targetPanelRect(hostView: UIView, panelView: UIView) -> CGRect {
        if let panelLayer = panelView.layer.presentation(), let hostLayer = hostView.layer.presentation() {
            return panelLayer.convert(panelLayer.bounds, to: hostLayer)
        }
        return panelView.convert(panelView.bounds, to: hostView)
    }

    private func renderPanelContentIfNeeded(transitionData: ChatInputAccessoryPanelTransitionData) {
        if self.renderedPanelContent {
            return
        }
        self.renderedPanelContent = true

        let render: (UIView) -> CGImage? = { view in
            let size = view.bounds.size
            if size.width < 1.0 || size.height < 1.0 {
                return nil
            }
            let format = UIGraphicsImageRendererFormat()
            format.scale = view.window?.screen.scale ?? UIScreenScale
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                context.cgContext.translateBy(x: -view.bounds.minX, y: -view.bounds.minY)
                view.layer.render(in: context.cgContext)
            }
            return image.cgImage
        }
        // The panel's views are hidden while the copy flies; show them just for the synchronous render.
        // Nothing is committed in between, so they never appear on screen.
        let renderVisible: (UIView) -> CGImage? = { view in
            let alpha = view.alpha
            view.alpha = 1.0
            let image = render(view)
            view.alpha = alpha
            return image
        }
        self.titleLayer.contents = renderVisible(transitionData.titleView)
        self.textLayer.contents = renderVisible(transitionData.textView)
    }

    private func update(time: Double) {
        guard !self.isFinished else {
            return
        }
        guard let hostView = self.hostView, let panelView = self.panelView, panelView.window != nil, let transitionData = self.transitionData else {
            self.finish()
            return
        }

        let progress = CGFloat(ChatReplyFlightTransition.spring(time))
        let clampedProgress = max(0.0, min(1.0, progress))

        let panelRect = self.targetPanelRect(hostView: hostView, panelView: panelView)
        // The trailing close button is not part of what the bubble turns into.
        let targetRect = CGRect(x: panelRect.minX, y: panelRect.minY, width: max(1.0, panelRect.width - 44.0), height: panelRect.height)

        let source = self.sourceRect
        let sourceCenter = CGPoint(x: source.midX, y: source.midY)
        let targetCenter = CGPoint(x: targetRect.midX, y: targetRect.midY)

        // A quadratic arc: the copy keeps some of the swipe's leftward momentum before dropping into the composer.
        let control = CGPoint(
            x: sourceCenter.x + (targetCenter.x - sourceCenter.x) * 0.1 - 32.0,
            y: sourceCenter.y + (targetCenter.y - sourceCenter.y) * 0.35
        )
        let u = 1.0 - progress
        let center = CGPoint(
            x: u * u * sourceCenter.x + 2.0 * u * progress * control.x + progress * progress * targetCenter.x,
            y: u * u * sourceCenter.y + 2.0 * u * progress * control.y + progress * progress * targetCenter.y
        )
        let size = CGSize(
            width: max(1.0, ChatReplyFlightTransition.lerp(source.width, targetRect.width, progress)),
            height: max(1.0, ChatReplyFlightTransition.lerp(source.height, targetRect.height, progress))
        )

        // Lift: the copy rises off the bubble for the first moments before it travels.
        let liftDuration: Double = 0.2
        let lift: CGFloat = time < liftDuration ? CGFloat(sin(Double.pi * time / liftDuration)) : 0.0
        let liftScale = 1.0 + 0.04 * lift

        let bubbleAlpha = 1.0 - ChatReplyFlightTransition.ramp(clampedProgress, from: 0.12, to: 0.6)
        let bubbleScale = ChatReplyFlightTransition.lerp(1.0, 0.9, clampedProgress)
        let bubbleBlur = 9.0 * ChatReplyFlightTransition.ramp(clampedProgress, from: 0.1, to: 0.6)

        let lineAppearance = ChatReplyFlightTransition.ramp(clampedProgress, from: 0.25, to: 0.95)
        let titleAppearance = ChatReplyFlightTransition.ramp(clampedProgress, from: 0.32, to: 0.85)
        let textAppearance = ChatReplyFlightTransition.ramp(clampedProgress, from: 0.42, to: 0.95)
        if titleAppearance > 0.0 || textAppearance > 0.0 {
            self.renderPanelContentIfNeeded(transitionData: transitionData)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let bounds = CGRect(origin: CGPoint(), size: size)
        let transform = CATransform3DMakeScale(liftScale, liftScale, 1.0)

        self.clipLayer.bounds = bounds
        self.clipLayer.position = center
        self.clipLayer.transform = transform
        self.clipLayer.cornerRadius = ChatReplyFlightTransition.lerp(min(16.0, source.height * 0.5), 12.0, clampedProgress)

        let bubbleFrame = CGRect(origin: CGPoint(), size: CGSize(width: source.width * bubbleScale, height: source.height * bubbleScale))
        self.bubbleLayer.position = CGPoint()
        self.bubbleLayer.bounds = CGRect(origin: CGPoint(), size: bubbleFrame.size)
        self.bubbleLayer.opacity = Float(bubbleAlpha)
        if self.bubbleLayer.filters != nil {
            self.bubbleLayer.setValue(bubbleBlur as NSNumber, forKeyPath: "filters.gaussianBlur.inputRadius")
        }

        let visibleBubbleRect = bubbleFrame.intersection(bounds)
        self.shadowLayer.bounds = bounds
        self.shadowLayer.position = center
        self.shadowLayer.transform = transform
        if !visibleBubbleRect.isNull {
            self.shadowLayer.shadowPath = UIBezierPath(roundedRect: visibleBubbleRect, cornerRadius: self.clipLayer.cornerRadius).cgPath
        }
        self.shadowLayer.shadowOpacity = Float(0.2 * bubbleAlpha * (0.4 + 0.6 * lift))

        // The panel's line, title and text, at their own places inside the panel.
        let lineFrame = transitionData.lineView.frame
        let lineHeight = lineFrame.height * ChatReplyFlightTransition.lerp(0.2, 1.0, lineAppearance)
        self.lineLayer.frame = CGRect(x: lineFrame.minX, y: lineFrame.midY - lineHeight * 0.5, width: lineFrame.width, height: lineHeight)
        self.lineLayer.opacity = Float(ChatReplyFlightTransition.ramp(clampedProgress, from: 0.25, to: 0.55))

        let titleFrame = transitionData.titleView.frame
        self.titleLayer.bounds = CGRect(origin: CGPoint(), size: titleFrame.size)
        self.titleLayer.position = CGPoint(x: titleFrame.minX - 10.0 * (1.0 - titleAppearance), y: titleFrame.minY)
        self.titleLayer.opacity = Float(titleAppearance)

        let textFrame = transitionData.textView.frame
        self.textLayer.bounds = CGRect(origin: CGPoint(), size: textFrame.size)
        self.textLayer.position = CGPoint(x: textFrame.minX, y: textFrame.minY + 6.0 * (1.0 - textAppearance))
        self.textLayer.opacity = Float(textAppearance)

        CATransaction.commit()

        if !self.playedLandingHaptic && progress >= 0.97 {
            self.playedLandingHaptic = true
            self.hapticFeedback?.impact(.soft)
        }

        if time >= ChatReplyFlightTransition.duration {
            self.finish()
        }
    }

    /// Hands over to the real panel. The copy is at the panel's exact frame by now, so the swap is invisible.
    func finish() {
        if self.isFinished {
            return
        }
        self.isFinished = true

        self.displayLink?.invalidate()
        self.displayLink = nil

        for (view, alpha) in self.hiddenViews {
            view.alpha = alpha
        }
        self.hiddenViews.removeAll()

        self.containerView.removeFromSuperview()

        if ChatReplyFlightTransition.current === self {
            ChatReplyFlightTransition.current = nil
        }
    }
}
