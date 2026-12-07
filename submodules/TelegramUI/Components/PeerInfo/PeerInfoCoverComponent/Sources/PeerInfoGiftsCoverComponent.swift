import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import ComponentDisplayAdapters
import AnimationCache
import MultiAnimationRenderer
import TelegramCore
import AccountContext
import SwiftSignalKit
import EmojiTextAttachmentView
import TextFormat
import HierarchyTrackingLayer
import PeerInfoPaneNode
import TelegramStringFormatting
import UniversalMediaPlayer

/// The pinned gifts around the profile avatar, ported from Telegram 13.3 for macOS (`SpawnGiftsView`): each gift floats
/// in a liquid drop drawn by 13.3's own shaders, and the drops ride a carousel of tilted rings around the avatar. A drop
/// on the near half of its ring is drawn in `frontView`, which the header places above the avatar; on the far half in
/// this view, below it. A touch on a drop grabs it (it swells and its pattern symbols come out), a drag pulls it and
/// letting go throws it; a sideways drag on empty space spins the carousel; a tap opens the gift.
public final class PeerInfoGiftsCoverComponent: Component {
    public let context: AccountContext
    public let peerId: EnginePeer.Id
    public let giftsContext: ProfileGiftsContext
    public let hasBackground: Bool
    public let avatarCenter: CGPoint
    public let avatarSize: CGSize
    public let defaultHeight: CGFloat
    public let avatarTransitionFraction: CGFloat
    public let statusBarHeight: CGFloat
    public let topLeftButtonsSize: CGSize
    public let topRightButtonsSize: CGSize
    public let titleWidth: CGFloat
    /// The title's center on a layout with a side strip (iPhone Duo); nil centers on the full width.
    public let titleCenterX: CGFloat?
    /// Keeps the drops out of a side strip (iPhone Duo).
    public let sideInsets: PeerInfoSideInsets
    public let bottomHeight: CGFloat
    public let action: (ProfileGiftsContext.State.StarGift) -> Void

    public init(
        context: AccountContext,
        peerId: EnginePeer.Id,
        giftsContext: ProfileGiftsContext,
        hasBackground: Bool,
        avatarCenter: CGPoint,
        avatarSize: CGSize,
        defaultHeight: CGFloat,
        avatarTransitionFraction: CGFloat,
        statusBarHeight: CGFloat,
        topLeftButtonsSize: CGSize,
        topRightButtonsSize: CGSize,
        titleWidth: CGFloat,
        titleCenterX: CGFloat?,
        sideInsets: PeerInfoSideInsets,
        bottomHeight: CGFloat,
        action: @escaping (ProfileGiftsContext.State.StarGift) -> Void
    ) {
        self.context = context
        self.peerId = peerId
        self.giftsContext = giftsContext
        self.hasBackground = hasBackground
        self.avatarCenter = avatarCenter
        self.avatarSize = avatarSize
        self.defaultHeight = defaultHeight
        self.avatarTransitionFraction = avatarTransitionFraction
        self.statusBarHeight = statusBarHeight
        self.topLeftButtonsSize = topLeftButtonsSize
        self.topRightButtonsSize = topRightButtonsSize
        self.titleWidth = titleWidth
        self.titleCenterX = titleCenterX
        self.sideInsets = sideInsets
        self.bottomHeight = bottomHeight
        self.action = action
    }

    public static func ==(lhs: PeerInfoGiftsCoverComponent, rhs: PeerInfoGiftsCoverComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.hasBackground != rhs.hasBackground {
            return false
        }
        if lhs.avatarCenter != rhs.avatarCenter {
            return false
        }
        if lhs.avatarSize != rhs.avatarSize {
            return false
        }
        if lhs.defaultHeight != rhs.defaultHeight {
            return false
        }
        if lhs.avatarTransitionFraction != rhs.avatarTransitionFraction {
            return false
        }
        if lhs.statusBarHeight != rhs.statusBarHeight {
            return false
        }
        if lhs.topLeftButtonsSize != rhs.topLeftButtonsSize {
            return false
        }
        if lhs.topRightButtonsSize != rhs.topRightButtonsSize {
            return false
        }
        if lhs.titleWidth != rhs.titleWidth {
            return false
        }
        if lhs.titleCenterX != rhs.titleCenterX {
            return false
        }
        if lhs.sideInsets != rhs.sideInsets {
            return false
        }
        if lhs.bottomHeight != rhs.bottomHeight {
            return false
        }
        return true
    }

    public final class View: UIView, UIGestureRecognizerDelegate {
        private var currentSize: CGSize?
        private var component: PeerInfoGiftsCoverComponent?
        private var state: EmptyComponentState?

        private var giftsDisposable: Disposable?
        private var gifts: [String: ProfileGiftsContext.State.StarGift] = [:]

        /// The near half of every ring: the header places it above the avatar, with this view's frame and alpha.
        public let frontView: UIView

        private let orbit = ProfileOrbit(ids: [], keepsHeldGiftCentered: true)
        private var layers: [String: GiftIconLayer] = [:]
        private let avatarRim: ProfileGiftDropLayer?
        private var avatarFrame: CGRect = .zero
        /// The avatar's radius while the header is expanded: the rings keep their size while the avatar shrinks.
        private var baseAvatarRadius: CGFloat = 50.0
        private var transitionFraction: CGFloat = 0.0

        private let trackingLayer = HierarchyTrackingLayer()
        private var isCurrentlyInHierarchy = false
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval?
        private var scheduledAnimateIn = false
        private var isCoverVisible = true

        private var pointer: ProfileGiftDrag?
        private var grabRecognizer: UILongPressGestureRecognizer?
        private var spinRecognizer: UIPanGestureRecognizer?
        private weak var suspendedScrollView: UIScrollView?

        private let music = ProfileGiftMusicPulse()
        private var musicDisposable: Disposable?

        private var isUpdating = false

        override public init(frame: CGRect) {
            self.frontView = UIView()
            self.frontView.isUserInteractionEnabled = false
            self.frontView.clipsToBounds = false

            self.avatarRim = ProfileGiftDropLayer.isAvailable ? ProfileGiftDropLayer(pass: .rim) : nil

            super.init(frame: frame)

            self.clipsToBounds = false
            self.layer.addSublayer(self.trackingLayer)

            if let avatarRim = self.avatarRim {
                avatarRim.zPosition = -1000.0
                avatarRim.isHidden = true
                self.frontView.layer.addSublayer(avatarRim)
            }

            self.trackingLayer.didEnterHierarchy = { [weak self] in
                guard let self else {
                    return
                }
                self.isCurrentlyInHierarchy = true
                self.refresh()
            }
            self.trackingLayer.didExitHierarchy = { [weak self] in
                guard let self else {
                    return
                }
                self.isCurrentlyInHierarchy = false
                self.refresh()
            }

            // A drop is grabbed the moment it is touched, before the page can take the touch for a scroll.
            let grabRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(self.grabGesture(_:)))
            grabRecognizer.minimumPressDuration = 0.0
            grabRecognizer.allowableMovement = .greatestFiniteMagnitude
            grabRecognizer.delegate = self
            self.addGestureRecognizer(grabRecognizer)
            self.grabRecognizer = grabRecognizer

            // A sideways drag on empty space spins the carousel; a vertical one is the page's.
            let spinRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.spinGesture(_:)))
            spinRecognizer.delegate = self
            self.addGestureRecognizer(spinRecognizer)
            self.spinRecognizer = spinRecognizer

            NotificationCenter.default.addObserver(self, selector: #selector(self.updateMotionPreference), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
            self.updateMotionPreference()
        }

        required public init?(coder aDecoder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            self.giftsDisposable?.dispose()
            self.musicDisposable?.dispose()
            self.displayLink?.invalidate()
            self.frontView.removeFromSuperview()
        }

        @objc private func updateMotionPreference() {
            let reduced = UIAccessibility.isReduceMotionEnabled
            self.orbit.reduceMotion = reduced
            self.orbit.cruise = reduced ? 0.0 : 0.35
            self.refresh()
        }

        private var orbitScale: CGFloat {
            // As on macOS, where the avatar is 120pt wide; a smaller avatar scales the whole carousel down with it.
            return min(1.0, max(0.25, min((self.bounds.width - 16.0) / 408.0, self.baseAvatarRadius / 60.0 * 1.08)))
        }

        private var showsGiftBubbles: Bool {
            return self.isCurrentlyInHierarchy && self.isCoverVisible && self.transitionFraction < 1.0 && !self.scheduledAnimateIn && !self.avatarFrame.isEmpty && !self.layers.isEmpty
        }

        private var canInteract: Bool {
            return self.showsGiftBubbles && self.transitionFraction < 0.05 && self.layers.values.contains(where: { $0.opacity > 0.3 })
        }

        private func orbitPoint(_ point: CGPoint) -> CGPoint {
            let scale = self.orbitScale
            return CGPoint(x: (point.x - self.avatarFrame.midX) / scale, y: (point.y - self.avatarFrame.midY) / scale)
        }

        /// The drop under a point (the nearest one wins), in orbit units, or nil. A touch on the avatar only takes a
        /// drop passing in front of it.
        private func grabPoint(at point: CGPoint) -> CGPoint? {
            let overAvatar = hypot(point.x - self.avatarFrame.midX, point.y - self.avatarFrame.midY) < self.avatarFrame.width / 2.0
            var hit: (layer: GiftIconLayer, displayed: CALayer)?
            for (_, layer) in self.layers {
                let displayed = layer.presentation() ?? layer
                guard !displayed.isHidden, displayed.opacity > 0.3, !overAvatar || displayed.zPosition > 0.0 else {
                    continue
                }
                let distance = hypot(point.x - displayed.position.x, point.y - displayed.position.y)
                if distance < displayed.bounds.width * 0.55 {
                    if let current = hit, current.displayed.zPosition >= displayed.zPosition {
                        continue
                    }
                    hit = (layer, displayed)
                }
            }
            guard let (layer, displayed) = hit else {
                return nil
            }
            let scale = self.orbitScale
            let target = CGPoint(x: layer.orbitPosition.x + (point.x - displayed.position.x) / scale, y: layer.orbitPosition.y + (point.y - displayed.position.y) / scale)
            if self.orbit.hitTest(target) != nil {
                return target
            }
            return self.orbit.hitTest(layer.orbitPosition) != nil ? layer.orbitPosition : nil
        }

        /// The area a sideways drag spins: around the avatar, down to its bottom.
        private func isInSpinArea(_ point: CGPoint) -> Bool {
            let scale = self.orbitScale
            let area = CGRect(x: self.avatarFrame.midX - 204.0 * scale, y: 0.0, width: 408.0 * scale, height: self.avatarFrame.maxY + 8.0)
            return area.contains(point)
        }

        public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard self.canInteract else {
                return false
            }
            if self.grabPoint(at: point) != nil {
                return true
            }
            return self.isInSpinArea(point) && !self.avatarFrame.contains(point)
        }

        public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard self.canInteract else {
                return false
            }
            let location = gestureRecognizer.location(in: self)
            if gestureRecognizer === self.grabRecognizer {
                return self.grabPoint(at: location) != nil
            }
            if gestureRecognizer === self.spinRecognizer, let pan = gestureRecognizer as? UIPanGestureRecognizer {
                let velocity = pan.velocity(in: self)
                return abs(velocity.x) > abs(velocity.y) * 1.2 && self.grabPoint(at: location) == nil
            }
            return true
        }

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // The page's scroll waits until a sideways spin is ruled out.
            if gestureRecognizer === self.spinRecognizer, let scrollView = otherGestureRecognizer.view as? UIScrollView, otherGestureRecognizer === scrollView.panGestureRecognizer {
                return true
            }
            return false
        }

        @objc private func grabGesture(_ gestureRecognizer: UILongPressGestureRecognizer) {
            self.handleTouch(gestureRecognizer, location: gestureRecognizer.location(in: self))
        }

        @objc private func spinGesture(_ gestureRecognizer: UIPanGestureRecognizer) {
            self.handleTouch(gestureRecognizer, location: gestureRecognizer.location(in: self))
        }

        private func handleTouch(_ gestureRecognizer: UIGestureRecognizer, location: CGPoint) {
            let now = CACurrentMediaTime()
            switch gestureRecognizer.state {
            case .began:
                guard self.canInteract else {
                    return
                }
                let point = self.orbitPoint(location)
                self.pointer = ProfileGiftDrag(at: point, time: now)
                if gestureRecognizer === self.grabRecognizer, let grab = self.grabPoint(at: location) {
                    self.grabTarget = grab
                    self.suspendEnclosingScroll()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } else {
                    // Far outside every drop: the drag spins the carousel.
                    self.grabTarget = CGPoint(x: self.orbit.bounds.maxX + 200.0, y: self.orbit.bounds.minY)
                }
                let _ = self.orbit.drag(translation: .zero, from: self.grabTarget ?? point, now: now)
                self.refresh()
            case .changed:
                guard var pointer = self.pointer else {
                    return
                }
                let point = self.orbitPoint(location)
                let translation = CGSize(width: point.x - pointer.start.x, height: point.y - pointer.start.y)
                let _ = pointer.record(point, at: now)
                pointer.dragged = pointer.dragged || hypot(translation.width, translation.height) >= 8.0
                self.pointer = pointer
                let _ = self.orbit.drag(translation: translation, from: self.grabTarget ?? pointer.start, now: now)
                self.refresh()
            case .ended, .cancelled, .failed:
                guard var pointer = self.pointer else {
                    return
                }
                self.pointer = nil
                self.grabTarget = nil
                self.resumeEnclosingScroll()
                let point = self.orbitPoint(location)
                let translation = CGSize(width: point.x - pointer.start.x, height: point.y - pointer.start.y)
                let velocity = pointer.record(point, at: now)
                let isEnded = gestureRecognizer.state == .ended
                let outcome = self.orbit.release(translation: translation, velocity: velocity, now: now, wasDragged: pointer.dragged || !isEnded)
                self.refresh()
                if isEnded, !pointer.dragged, case let .tapped(id)? = outcome, let gift = self.gifts[id], let component = self.component {
                    component.action(gift)
                }
            default:
                break
            }
        }
        private var grabTarget: CGPoint?

        /// The page scrolls under the header: a drag that holds a drop must not scroll it.
        private func suspendEnclosingScroll() {
            var view: UIView? = self.superview
            while let current = view {
                if let scrollView = current as? UIScrollView {
                    scrollView.panGestureRecognizer.isEnabled = false
                    scrollView.panGestureRecognizer.isEnabled = true
                    scrollView.isScrollEnabled = false
                    self.suspendedScrollView = scrollView
                    return
                }
                view = current.superview
            }
        }

        private func resumeEnclosingScroll() {
            self.suspendedScrollView?.isScrollEnabled = true
            self.suspendedScrollView = nil
        }

        private var accessibilityGiftElements: [String: GiftAccessibilityElement] = [:]

        /// VoiceOver: the collectible gifts on the cover are buttons (a tap opens the gift), named as the gift screen
        /// names them ("Title #number"). Elements are kept per gift so focus survives.
        override public var accessibilityElements: [Any]? {
            get {
                guard let component = self.component else {
                    return []
                }
                let dateTimeFormat = component.context.sharedContext.currentPresentationData.with { $0 }.dateTimeFormat
                var elements: [(frame: CGRect, element: GiftAccessibilityElement)] = []
                var validIds = Set<String>()
                for (id, layer) in self.layers {
                    guard let starGift = self.gifts[id], case let .unique(gift) = starGift.gift, layer.opacity > 0.01 else {
                        continue
                    }
                    let frame = layer.superlayer.flatMap { self.layer.convert(layer.frame, from: $0) } ?? layer.frame
                    validIds.insert(id)
                    let element: GiftAccessibilityElement
                    if let current = self.accessibilityGiftElements[id] {
                        element = current
                    } else {
                        element = GiftAccessibilityElement(accessibilityContainer: self)
                        self.accessibilityGiftElements[id] = element
                    }
                    element.accessibilityLabel = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
                    element.accessibilityTraits = .button
                    element.accessibilityFrameInContainerSpace = frame
                    element.activate = { [weak self] in
                        guard let self, let component = self.component else {
                            return false
                        }
                        component.action(starGift)
                        return true
                    }
                    elements.append((frame, element))
                }
                for id in self.accessibilityGiftElements.keys where !validIds.contains(id) {
                    self.accessibilityGiftElements.removeValue(forKey: id)
                }
                elements.sort(by: { lhs, rhs in
                    if lhs.frame.minY != rhs.frame.minY {
                        return lhs.frame.minY < rhs.frame.minY
                    }
                    return lhs.frame.minX < rhs.frame.minX
                })
                return elements.map(\.element)
            } set(value) {
            }
        }

        public func willAnimateIn() {
            self.scheduledAnimateIn = true
            self.refresh()
        }

        public func animateIn() {
            self.scheduledAnimateIn = false
            self.refresh()
            guard !self.orbit.reduceMotion else {
                return
            }
            let center = CGPoint(x: self.avatarFrame.midX, y: self.avatarFrame.midY)
            for layer in self.layers.values {
                layer.animatePosition(from: center, to: layer.position, duration: 0.3, removeOnCompletion: true)
            }
        }

        /// The header fades the cover with the avatar's expansion: the carousel stops while it is hidden.
        public func updateVisibility(alpha: CGFloat) {
            let isVisible = alpha > 0.0
            if self.isCoverVisible != isVisible {
                self.isCoverVisible = isVisible
                self.refresh()
            }
        }

        func update(component: PeerInfoGiftsCoverComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.isUpdating = true
            defer {
                self.isUpdating = false
            }

            let previousComponent = self.component
            self.component = component
            self.state = state
            self.currentSize = availableSize
            self.transitionFraction = max(0.0, min(1.0, component.avatarTransitionFraction))

            if self.transitionFraction < 0.01 && component.avatarSize.width > 1.0 {
                self.baseAvatarRadius = component.avatarSize.width / 2.0
            }
            var avatarCenter = component.avatarCenter
            if avatarCenter.y < 0.0 {
                avatarCenter.y = component.statusBarHeight + 75.0
            }
            let avatarRadius = max(component.avatarSize.width / 2.0, 1.0)
            self.avatarFrame = CGRect(x: avatarCenter.x - avatarRadius, y: avatarCenter.y - avatarRadius, width: avatarRadius * 2.0, height: avatarRadius * 2.0)

            if previousComponent?.peerId != component.peerId || previousComponent?.giftsContext !== component.giftsContext {
                self.giftsDisposable?.dispose()
                self.orbit.cancelTouch()
                self.pointer = nil
                self.giftsDisposable = combineLatest(
                    queue: Queue.mainQueue(),
                    component.giftsContext.state,
                    component.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: component.peerId))
                    |> map { peer -> Int64? in
                        if case let .user(user) = peer, case let .starGift(id, _, _, _, _, _, _, _, _) = user.emojiStatus?.content {
                            return id
                        }
                        return nil
                    }
                    |> distinctUntilChanged
                ).start(next: { [weak self] state, giftStatusId in
                    self?.updateGifts(state.gifts, excluding: giftStatusId)
                })

                self.musicDisposable?.dispose()
                let peerId = component.peerId
                self.musicDisposable = (component.context.sharedContext.mediaManager.globalMediaPlayerState
                |> map { value -> Bool in
                    guard let (_, stateOrLoading, type) = value, type == .music, case let .state(state) = stateOrLoading else {
                        return false
                    }
                    guard let playlistId = state.playlistId as? PeerMessagesMediaPlaylistId, case .savedMusic(peerId) = playlistId else {
                        return false
                    }
                    if case .playing = state.status.status {
                        return true
                    }
                    return false
                }
                |> distinctUntilChanged
                |> deliverOnMainQueue).start(next: { [weak self] isPlaying in
                    guard let self else {
                        return
                    }
                    self.music.isPlaying = isPlaying
                    self.refresh()
                })
            }

            self.refresh()
            return availableSize
        }

        private func updateGifts(_ gifts: [ProfileGiftsContext.State.StarGift], excluding statusId: Int64?) {
            guard let component = self.component else {
                return
            }
            var ids: [String] = []
            var seen = Set<String>()
            for gift in gifts where gift.pinnedToTop {
                guard case let .unique(unique) = gift.gift, unique.id != statusId, seen.insert(unique.slug).inserted else {
                    continue
                }
                let id = unique.slug
                self.gifts[id] = gift
                if self.layers[id] == nil {
                    guard let layer = GiftIconLayer(context: component.context, gift: gift) else {
                        continue
                    }
                    layer.opacity = 0.0
                    self.layer.addSublayer(layer)
                    self.layers[id] = layer
                }
                ids.append(id)
                if ids.count == 12 {
                    break
                }
            }
            self.orbit.setIds(ids)
            if !self.orbit.hasTouch {
                self.pointer = nil
            }
            if !self.showsGiftBubbles {
                for id in Set(self.layers.keys).subtracting(seen) {
                    self.layers.removeValue(forKey: id)?.removeFromSuperlayer()
                }
            }
            self.refresh()
        }

        private func refresh() {
            if !self.showsGiftBubbles || self.transitionFraction >= 0.05 {
                if self.orbit.hasTouch {
                    self.orbit.cancelTouch()
                    self.resumeEnclosingScroll()
                }
                self.pointer = nil
            }
            self.render(dt: 0.0)
            if self.showsGiftBubbles && (self.orbit.isMoving || self.music.isActive) {
                if self.displayLink == nil {
                    let displayLink = CADisplayLink(target: DisplayLinkTarget(view: self), selector: #selector(DisplayLinkTarget.tick(_:)))
                    if #available(iOS 15.0, *) {
                        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 30.0, maximum: 120.0, preferred: 120.0)
                    }
                    displayLink.add(to: .main, forMode: .common)
                    self.displayLink = displayLink
                    self.lastTimestamp = nil
                }
            } else if let displayLink = self.displayLink {
                displayLink.invalidate()
                self.displayLink = nil
                self.lastTimestamp = nil
            }
        }

        fileprivate func displayLinkTick(_ displayLink: CADisplayLink) {
            let timestamp = displayLink.targetTimestamp
            var dt: Double = 0.0
            if let lastTimestamp = self.lastTimestamp {
                dt = min(0.05, max(0.0, timestamp - lastTimestamp))
            }
            self.lastTimestamp = timestamp
            self.render(dt: dt)
            if !self.showsGiftBubbles || (!self.orbit.isMoving && !self.music.isActive) {
                displayLink.invalidate()
                self.displayLink = nil
                self.lastTimestamp = nil
            }
        }

        /// Keeps a drop's top clear of the screen's top edge, easing into the limit.
        private func displayPosition(_ position: CGPoint, clearance: CGFloat) -> CGPoint {
            let viewportTop: CGFloat = self.component?.statusBarHeight ?? 0.0
            let minimumY = viewportTop + clearance
            let rolloff: CGFloat = 8.0
            let overlap = max(0.0, rolloff - abs(position.y - minimumY))
            return CGPoint(x: position.x, y: max(position.y, minimumY) + overlap * overlap / (4.0 * rolloff))
        }

        private func render(dt: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer {
                CATransaction.commit()
            }

            guard self.showsGiftBubbles, let size = self.currentSize else {
                for layer in self.layers.values {
                    layer.hideDrop()
                }
                self.hideAvatarRim()
                return
            }
            let scale = self.orbitScale
            let origin = self.orbitPoint(.zero)
            self.orbit.bounds = CGRect(x: origin.x, y: origin.y, width: size.width / scale, height: max(size.height, 600.0) / scale)
            self.orbit.center = .zero
            self.orbit.avatarRadius = self.baseAvatarRadius / scale
            let now = CACurrentMediaTime()
            let pulse = self.music.step(dt: dt, now: now)
            let moments = self.orbit.step(dt: dt, now: now, pulse: pulse)
            let backingScale = self.window?.screen.scale ?? UIScreenScale
            let rimFrame = self.avatarFrame.insetBy(dx: -7.0, dy: -7.0)
            var lights: [Float] = []
            lights.reserveCapacity(moments.count * 7)
            let fraction = self.transitionFraction

            for moment in moments {
                guard let layer = self.layers[moment.id] else {
                    continue
                }
                let distance = hypot(moment.position.x, moment.position.y) * scale
                let delay = max(0.0, min(0.5, (distance - self.avatarFrame.width / 2.0) / 144.0))
                let suck = patternScaleValueAt(fraction: min(1.0, fraction * 1.33), t: delay, reverse: false)
                let visible = (1.0 - suck) * (1.0 - suck)
                let orbitPosition = CGPoint(x: self.avatarFrame.midX + moment.position.x * scale * (1.0 - suck), y: self.avatarFrame.midY + moment.position.y * scale * (1.0 - suck))
                let radius = moment.radius * scale * (1.0 - 0.7 * suck)
                let clearance = layer.topClearance(moment, radius: radius)
                let position = self.displayPosition(orbitPosition, clearance: clearance)
                let host: CALayer = moment.z < 0.0 ? self.layer : self.frontView.layer
                if layer.superlayer !== host {
                    layer.removeFromSuperlayer()
                    host.addSublayer(layer)
                }
                layer.position = position
                layer.orbitPosition = moment.position
                layer.zPosition = moment.z
                if visible > 0.01, radius > 0.5 {
                    layer.update(moment, radius: radius, scale: backingScale, opacity: visible, dt: dt, now: now, reduceMotion: self.orbit.reduceMotion)
                    let color = layer.lightColor
                    let strength = Float(visible * (moment.z < 0.0 ? 0.55 : 1.0))
                    lights.append(contentsOf: [Float(position.x - rimFrame.minX), Float(position.y - rimFrame.minY), Float(radius), color.x, color.y, color.z, strength])
                } else {
                    layer.hideDrop()
                }
            }
            if lights.isEmpty {
                self.hideAvatarRim()
            } else if let avatarRim = self.avatarRim {
                avatarRim.isHidden = false
                avatarRim.opacity = Float(1.0 - fraction)
                avatarRim.updateRim(frame: rimFrame, radius: self.avatarFrame.width / 2.0, scale: backingScale, lights: lights)
            }
            let validIds = Set(moments.map(\.id))
            for id in Set(self.layers.keys).subtracting(validIds) {
                self.layers.removeValue(forKey: id)?.removeFromSuperlayer()
            }
        }

        private func hideAvatarRim() {
            self.avatarRim?.isHidden = true
            self.avatarRim?.clear()
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

/// A weak target for the display link, which retains its target.
private final class DisplayLinkTarget: NSObject {
    private weak var view: PeerInfoGiftsCoverComponent.View?

    init(view: PeerInfoGiftsCoverComponent.View) {
        self.view = view
    }

    @objc func tick(_ displayLink: CADisplayLink) {
        if let view = self.view {
            view.displayLinkTick(displayLink)
        } else {
            displayLink.invalidate()
        }
    }
}

/// A drag's start and its speed over the last 0.1 s.
struct ProfileGiftDrag {
    let start: CGPoint
    var dragged = false
    private var samples: [(point: CGPoint, time: Double)]

    init(at point: CGPoint, time: Double) {
        self.start = point
        self.samples = [(point, time)]
    }

    mutating func record(_ point: CGPoint, at time: Double) -> CGSize {
        self.samples.append((point, time))
        self.samples.removeAll(where: { time - $0.time > 0.1 })
        guard let first = self.samples.first, time - first.time > 0.001 else {
            return .zero
        }
        let duration = time - first.time
        return CGSize(width: (point.x - first.point.x) / duration, height: (point.y - first.point.y) / duration)
    }
}

/// The profile's own track, for the drops to move with. iOS has no live analysis of the playing audio, so while the
/// track plays a steady beat stands in for it.
private final class ProfileGiftMusicPulse {
    var isPlaying = false
    private var level: Double = 0.0
    private var time: Double = 0.0
    private var lastBeatIndex: Int = -1
    private var hits: [ProfileOrbitPulse.Hit] = []

    var isActive: Bool {
        return self.isPlaying || self.level > 0.001
    }

    func step(dt: Double, now: Double) -> ProfileOrbitPulse {
        let dt = min(max(dt, 0.0), 0.05)
        let target: Double = self.isPlaying ? 1.0 : 0.0
        self.level += (target - self.level) * (1.0 - exp(-dt / 0.35))
        guard self.level > 0.001 else {
            self.hits.removeAll()
            return .silence
        }
        self.time += dt
        let period = 60.0 / 116.0
        let beatIndex = Int(self.time / period)
        let phase = self.time.truncatingRemainder(dividingBy: period) / period
        if beatIndex != self.lastBeatIndex {
            self.lastBeatIndex = beatIndex
            self.hits.append(ProfileOrbitPulse.Hit(since: 0.0, accent: beatIndex % 4 == 0 ? 1.0 : 0.6))
        }
        for index in self.hits.indices {
            self.hits[index].since += dt
        }
        self.hits.removeAll(where: { $0.since > 1.5 })
        let accent = beatIndex % 4 == 0 ? 1.0 : 0.6
        let beat = exp(-phase * 7.0) * accent
        let bass = exp(-phase * 4.0) * (beatIndex % 2 == 0 ? 1.0 : 0.5)
        return ProfileOrbitPulse(on: self.level, beat: beat, bass: bass, energy: 0.5 + 0.5 * beat, recent: self.hits)
    }
}

/// One gift: its sticker in a liquid drop with sparkles, which turn into the gift's pattern symbols while it is held.
/// Where Metal is unavailable a plain glass bubble stands in for the drop.
private final class GiftIconLayer: SimpleLayer {
    private let glass: ProfileGiftGlass?
    private let bubble: ProfileGiftBubbleLayer?
    private let sticker: InlineStickerItemLayer
    private let globe: ProfileGiftSparkles
    let lightColor: SIMD3<Float>
    var orbitPosition: CGPoint = .zero
    private var symbolDisposable: Disposable?
    private var isStickerPlaying = false

    init?(context: AccountContext, gift: ProfileGiftsContext.State.StarGift) {
        guard case let .unique(unique) = gift.gift else {
            return nil
        }
        var model: TelegramMediaFile?
        var pattern: TelegramMediaFile?
        var tint = UIColor.white
        for attribute in unique.attributes {
            if case let .model(_, file, _, _) = attribute {
                model = file
            } else if case let .pattern(_, file, _) = attribute {
                pattern = file
            } else if case let .backdrop(_, _, innerColor, _, _, _, _) = attribute {
                tint = UIColor(rgb: UInt32(bitPattern: innerColor))
            }
        }
        guard let model else {
            return nil
        }
        let glass = ProfileGiftGlass(tint: tint)
        self.glass = glass
        self.bubble = glass == nil ? ProfileGiftBubbleLayer(tint: tint) : nil
        var red: CGFloat = 1.0
        var green: CGFloat = 1.0
        var blue: CGFloat = 1.0
        var alpha: CGFloat = 1.0
        let _ = tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.lightColor = SIMD3<Float>(Float(red), Float(green), Float(blue))
        let stickerSide: CGFloat = glass == nil ? 32.0 : 64.0
        let emoji = ChatTextInputTextCustomEmojiAttribute(
            interactivelySelectedFromPackId: nil,
            fileId: model.fileId.id,
            file: model
        )
        self.sticker = InlineStickerItemLayer(
            context: .account(context),
            userLocation: .other,
            attemptSynchronousLoad: false,
            emoji: emoji,
            file: model,
            cache: context.animationCache,
            renderer: context.animationRenderer,
            unique: true,
            placeholderColor: UIColor.white.withAlphaComponent(0.2),
            pointSize: CGSize(width: stickerSide * 2.0, height: stickerSide * 2.0),
            loopCount: 1
        )
        self.globe = ProfileGiftSparkles(count: glass == nil ? 12 : 16, seed: UInt64(bitPattern: unique.id))

        super.init()

        let side = ProfileGiftBubbleLayer.diameter
        self.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        if let glass {
            glass.attach(to: self, sticker: self.sticker)
            if let pattern {
                self.symbolDisposable = context.animationRenderer.loadFirstFrameAsImage(
                    cache: context.animationCache,
                    itemId: pattern.resource.id.stringRepresentation,
                    size: CGSize(width: 64.0, height: 64.0),
                    fetch: animationCacheFetchFile(
                        context: context,
                        userLocation: .other,
                        userContentType: .sticker,
                        resource: .media(media: .standalone(media: pattern), resource: pattern.resource),
                        type: AnimationCacheAnimationType(file: pattern),
                        keyframeOnly: true,
                        customColor: .white
                    ),
                    completion: { [weak glass] image in
                        Queue.mainQueue().async {
                            if let image {
                                let _ = glass?.setSymbol(image)
                            }
                        }
                    }
                )
            }
            return
        }
        if let bubble = self.bubble {
            bubble.position = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
            self.addSublayer(bubble)
        }
        self.sticker.frame = CGRect(x: (side - 32.0) / 2.0, y: (side - 32.0) / 2.0, width: 32.0, height: 32.0)
        self.addSublayer(self.sticker)
    }

    override init(layer: Any) {
        guard let original = layer as? GiftIconLayer else {
            preconditionFailure()
        }
        self.glass = original.glass
        self.bubble = original.bubble
        self.sticker = original.sticker
        self.globe = original.globe
        self.lightColor = original.lightColor
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    deinit {
        self.symbolDisposable?.dispose()
    }

    func hideDrop() {
        self.opacity = 0.0
        self.updateStickerPlayback(held: false, reduceMotion: true)
        self.glass?.release()
    }

    private func updateStickerPlayback(held: Bool, reduceMotion: Bool) {
        let shouldPlay = held && !reduceMotion
        if shouldPlay != self.isStickerPlaying {
            self.isStickerPlaying = shouldPlay
            self.sticker.isVisibleForAnimations = shouldPlay
        }
    }

    func topClearance(_ moment: ProfileOrbitMoment, radius: CGFloat) -> CGFloat {
        if self.glass != nil {
            return ProfileGiftGlass.topClearance(radius: radius, moment: moment)
        }
        let transform = ProfileGiftBubbleLayer.deformation(moment, time: 0.0, reduceMotion: true)
        return radius * hypot(transform.b, transform.d) + 2.0
    }

    func update(_ moment: ProfileOrbitMoment, radius: CGFloat, scale: CGFloat, opacity: CGFloat, dt: Double, now: Double, reduceMotion: Bool) {
        let dim = self.glass == nil ? 0.08 * min(max(-moment.z / 100.0, 0.0), 1.0) : 0.0
        self.opacity = Float(opacity * (1.0 - dim))
        self.updateStickerPlayback(held: moment.isPlaying, reduceMotion: reduceMotion)

        if let glass = self.glass {
            self.bounds = CGRect(x: 0.0, y: 0.0, width: radius * 2.0, height: radius * 2.0)
            let time = reduceMotion ? 0.0 : now
            let grow = min(max(moment.grow, 0.0), 1.0)
            if !reduceMotion {
                self.globe.step(dt: dt, center: self.position, radius: radius, grow: grow)
            }
            let stars = self.globe.packed(radius: radius, time: time, grow: grow, beat: moment.beat)
            let pull = ProfileGiftGlass.liquidPull(moment.pull, radius: radius, orbitRadius: moment.radius)
            let size = radius * 0.95 * (1.0 + 0.2 * grow)
            let driftX: CGFloat = reduceMotion ? 0.0 : radius * 0.07 * sin(time * 0.43)
            let driftY: CGFloat = reduceMotion ? 0.0 : radius * (0.06 * sin(time * 0.61 + 1.0) + 0.03 * sin(time * 1.1))
            self.sticker.bounds = CGRect(x: 0.0, y: 0.0, width: size, height: size)
            self.sticker.position = CGPoint(x: radius + pull.width * 0.45 + driftX, y: radius + pull.height * 0.45 + driftY)
            self.sticker.transform = CATransform3DMakeRotation(5.0 * .pi / 180.0 * sin(time * 0.5), 0.0, 0.0, 1.0)
            glass.update(radius: radius, scale: scale, time: time, moment: moment, stars: stars)
            return
        }

        let visualScale = radius / (ProfileGiftBubbleLayer.diameter / 2.0)
        self.transform = CATransform3DMakeScale(visualScale, visualScale, 1.0)
        self.bubble?.setAffineTransform(ProfileGiftBubbleLayer.deformation(moment, time: now, reduceMotion: reduceMotion))
        let lean = reduceMotion ? 0.0 : -0.22 * tanh(moment.pull.width / max(moment.radius, 1.0))
        self.sticker.transform = CATransform3DMakeRotation(lean, 0.0, 0.0, 1.0)
    }
}

/// The plain glass bubble, for devices without the drop's shaders.
private final class ProfileGiftBubbleLayer: SimpleLayer {
    static let diameter: CGFloat = 60.0

    static func deformation(_ moment: ProfileOrbitMoment, time: Double, reduceMotion: Bool) -> CGAffineTransform {
        let pull = hypot(moment.pull.width, moment.pull.height)
        let angle = pull > 0.01 ? atan2(moment.pull.height, moment.pull.width) : 0.0
        let stretch = 0.28 * tanh(pull / max(moment.radius * 0.55, 1.0))
        let wobble = reduceMotion ? 0.0 : 0.015 * sin(time * 2.0)
        return CGAffineTransform(rotationAngle: angle)
            .scaledBy(x: 1.0 + stretch - moment.squash.width * 0.15 + wobble, y: 1.0 - stretch * 0.4 - moment.squash.height * 0.15 - wobble)
            .rotated(by: -angle)
    }

    init(tint: UIColor) {
        super.init()
        let size = ProfileGiftBubbleLayer.diameter
        self.bounds = CGRect(x: 0.0, y: 0.0, width: size, height: size)
        self.cornerRadius = size / 2.0
        self.masksToBounds = true

        let fill = CAGradientLayer()
        fill.frame = self.bounds
        fill.type = .radial
        fill.startPoint = CGPoint(x: 0.46, y: 0.43)
        fill.endPoint = CGPoint(x: 0.98, y: 0.94)
        fill.colors = [UIColor.clear, tint.withAlphaComponent(0.13), tint.withAlphaComponent(0.52), tint.withAlphaComponent(0.38)].map(\.cgColor)
        fill.locations = [0.0, 0.57, 0.82, 1.0]
        self.addSublayer(fill)

        let rim = CAGradientLayer()
        rim.frame = self.bounds
        rim.startPoint = CGPoint(x: 0.2, y: 0.1)
        rim.endPoint = CGPoint(x: 0.8, y: 0.9)
        rim.colors = [UIColor.white.withAlphaComponent(0.57), tint.withAlphaComponent(0.36), UIColor.white.withAlphaComponent(0.22)].map(\.cgColor)
        let outline = CAShapeLayer()
        outline.frame = self.bounds
        outline.path = CGPath(ellipseIn: self.bounds.insetBy(dx: 0.8, dy: 0.8), transform: nil)
        outline.fillColor = UIColor.clear.cgColor
        outline.strokeColor = UIColor.white.cgColor
        outline.lineWidth = 1.6
        rim.mask = outline
        self.addSublayer(rim)

        let specular = CAGradientLayer()
        specular.frame = CGRect(x: 8.0, y: 7.0, width: 22.0, height: 15.0)
        specular.type = .radial
        specular.startPoint = CGPoint(x: 0.5, y: 0.5)
        specular.endPoint = CGPoint(x: 1.0, y: 1.0)
        specular.colors = [UIColor.white.withAlphaComponent(0.52).cgColor, UIColor.clear.cgColor]
        specular.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 6.0))
        self.addSublayer(specular)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }
}

private final class GiftAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Bool)?

    override func accessibilityActivate() -> Bool {
        return self.activate?() ?? false
    }
}
