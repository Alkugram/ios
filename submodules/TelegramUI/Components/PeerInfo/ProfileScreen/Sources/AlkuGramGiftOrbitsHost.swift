import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ProfileModel
import ProfileMotion

// AlkuGram: profile v2's gifts on orbits (the drops, their physics, the grab and the spin) hosted by the old profile's
// header (`PeerInfoHeaderNode`), which keeps its own look. Only the orbits' engine is reused: the drops spring in live
// (no baked open, which needs v2's page motion), and the header feeds the avatar, the collapse and the photo's expansion.
// This file is the only place the old profile reaches into ProfileScreen, so upstream's files stay untouched.

/// The recognizer's target (a recognizer holds its target weakly; the host keeps this one).
private final class AlkuGramGiftOrbitsGestureTarget: NSObject {
    weak var host: AlkuGramGiftOrbitsHost?

    @objc func gesture(_ recognizer: ProfileGiftOrbitsGestureRecognizer) {
        guard let host = self.host, let view = recognizer.view else {
            return
        }
        let orbits = host.orbits
        switch recognizer.state {
        case .began:
            orbits.beginTouch(at: view.convert(recognizer.startPoint, to: orbits.frontContainer))
            orbits.moveTouch(translation: recognizer.translation)
        case .changed:
            orbits.moveTouch(translation: recognizer.translation)
        case .ended:
            orbits.endTouch(translation: recognizer.translation, velocity: recognizer.velocity)
        case .cancelled, .failed:
            orbits.cancelTouch()
        default:
            break
        }
    }
}

public final class AlkuGramGiftOrbitsHost {
    /// The drops behind the avatar: under the avatar in the header.
    public var backView: UIView {
        return self.orbits.backContainer
    }
    /// The drops in front of the avatar: over the header's content.
    public var frontView: UIView {
        return self.orbits.frontContainer
    }
    /// A tap on a drop (or VoiceOver's activation): the gift's slug.
    public var onTap: ((String) -> Void)? {
        didSet {
            self.orbits.onTap = self.onTap
        }
    }
    /// Whether any gift is on the orbits.
    public var hasGifts: Bool {
        return !self.gifts.isEmpty
    }
    /// The profile is on screen: the orbits move only then.
    public var isVisible: Bool = true {
        didSet {
            self.orbits.isPageVisible = self.isVisible
        }
    }

    let orbits: ProfileGiftOrbitsView
    private let motion: ProfileMotion
    /// Steps the motion on the display link: without it the orbits' ticker never runs and no drop is ever laid out.
    private let motionDriver: ProfileMotionDriver
    private var intro = ProfileOrbitIntro()
    private var gifts: [ProfileGiftOrbitsView.Gift] = []
    private var giftsDisposable: Disposable?
    private let gestureTarget = AlkuGramGiftOrbitsGestureTarget()

    public init(context: AccountContext, peerId: EnginePeer.Id, giftsContext: ProfileGiftsContext) {
        self.motion = ProfileMotion(reduceMotion: {
            return UIAccessibility.isReduceMotionEnabled
        })
        self.motionDriver = ProfileMotionDriver(motion: self.motion)
        self.orbits = ProfileGiftOrbitsView(context: context, motion: self.motion)
        // No baked open in the old profile: the drops spring in live as soon as the gifts are known.
        self.intro.land()
        self.gestureTarget.host = self
        self.giftsDisposable = (profileOrbitGiftsSignal(context: context, giftsContext: giftsContext, peerId: peerId)
        |> deliverOnMainQueue).start(next: { [weak self] gifts in
            guard let self, gifts != self.gifts else {
                return
            }
            self.gifts = gifts
            self.orbits.update(gifts: gifts, intro: self.intro)
        })
    }

    deinit {
        self.giftsDisposable?.dispose()
    }

    /// The header's pass, in the containers' coordinates (the containers are laid out by the header).
    /// - `avatarFrame`: the avatar now; `collapse` 0 at rest, 1 collapsed into the bar; `expand` 0 a round avatar,
    ///   1 the photo open at the full width; `pull` the overscroll stretch; `spinArea` where a horizontal drag spins.
    public func update(avatarFrame: CGRect, bounds: CGRect, collapse: CGFloat, expand: CGFloat, pull: CGFloat, isHidden: Bool, spinArea: CGRect, glassRects: [CGRect], dateTimeFormat: PresentationDateTimeFormat) {
        let center = CGPoint(x: avatarFrame.midX, y: avatarFrame.midY)
        let radius = avatarFrame.width * 0.5
        let collapse = max(0.0, min(1.0, collapse))
        let expand = max(0.0, min(1.0, expand))
        let inputs = ProfileGiftOrbitsView.Inputs(
            center: center,
            avatarRadius: radius,
            suckCenter: center,
            bounds: bounds,
            stretch: max(0.0, pull),
            expand: expand,
            isHidden: isHidden,
            suction: collapse,
            scroll: collapse >= 0.999 ? profileGiftOrbitsGoneScroll : 0.0,
            avatarCircle: expand < 0.02 ? avatarFrame : nil,
            glassSpots: glassRects.map { ProfileGiftOrbitsView.GlassSpot(rect: $0, corner: min($0.width, $0.height) * 0.5) }
        )
        self.orbits.spinArea = spinArea
        self.orbits.update(gifts: self.gifts, intro: self.intro, inputs: inputs, dateTimeFormat: dateTimeFormat)
    }

    /// The gifts' gesture on `view` (the header's): a drop grabbed at touch-down, a horizontal drag in the spin area
    /// spins the rings, anything else fails at once to the page's scroll. `scrollRecognizers` wait for it.
    /// `swipeBackViews`: views over the gifts' area where the navigation's swipe-back keeps only its edge.
    public func installGesture(on view: UIView, scrollRecognizers: [UIGestureRecognizer], swipeBackViews: [UIView]) {
        let recognizer = ProfileGiftOrbitsGestureRecognizer(target: self.gestureTarget, action: #selector(AlkuGramGiftOrbitsGestureTarget.gesture(_:)))
        recognizer.canGrab = { [weak self, weak view] point in
            guard let self, let view, self.hasGifts else {
                return false
            }
            return self.orbits.canGrab(at: view.convert(point, to: self.orbits.frontContainer))
        }
        recognizer.isInSpinArea = { [weak self, weak view] point in
            guard let self, let view, self.hasGifts else {
                return false
            }
            return self.orbits.isInSpinArea(view.convert(point, to: self.orbits.frontContainer))
        }
        view.addGestureRecognizer(recognizer)
        for scrollRecognizer in scrollRecognizers {
            scrollRecognizer.require(toFail: recognizer)
        }
        for swipeBackView in swipeBackViews {
            swipeBackView.interactiveTransitionGestureRecognizerTest = { [weak self, weak swipeBackView] point in
                guard let self, let swipeBackView, self.hasGifts else {
                    return false
                }
                let local = swipeBackView.convert(point, to: self.orbits.frontContainer)
                return self.orbits.isInSpinArea(local) || self.orbits.canGrab(at: local)
            }
        }
    }
}
