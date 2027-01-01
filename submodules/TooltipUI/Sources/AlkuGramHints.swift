import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext

/// AlkuGram: one-time coach marks for features that are only reachable by a gesture or a hidden menu.
///
/// Each hint is shown once per install (UserDefaults, like the rest of AlkuGram's per-device settings) and
/// points at the element it explains with a `TooltipScreen`. At most one hint is on screen at a time, and after
/// one is shown the next waits `AlkuGramHints.cooldown`, so a user opening the app for the first time sees them
/// one by one as they visit screens rather than all at once. Settings ▸ AlkuGram can reset them.
public enum AlkuGramHint: String, CaseIterable {
    case chatListLogo
    case folderLock
    case chatActivity
    #if !ALKUGRAM_APPSTORE
    case tripleTap
    case sendRepeat
    #endif
    case botButtons
    #if !ALKUGRAM_APPSTORE
    case editHistory
    #endif
    case forwardAsReply
    case cameraZoom
    case roundVideoZoom
    case peerMenu
    case massBlock
    case musicFullscreen
    #if !ALKUGRAM_APPSTORE
    case settingsLarp
    #endif
    case settingsStorage
}

public final class AlkuGramHints {
    public static let shared = AlkuGramHints()

    /// Seconds between two hints, so they never stack up on one screen.
    public static let cooldown: Double = 20.0

    private let defaults = UserDefaults.standard
    private var lastShownTime: Double = 0.0
    private weak var currentTooltip: TooltipScreen?

    private init() {
    }

    private func key(_ hint: AlkuGramHint) -> String {
        return "alkugram.hint.\(hint.rawValue)"
    }

    public func wasShown(_ hint: AlkuGramHint) -> Bool {
        return self.defaults.bool(forKey: self.key(hint))
    }

    public func markShown(_ hint: AlkuGramHint) {
        self.defaults.set(true, forKey: self.key(hint))
    }

    /// Whether `hint` may be shown now: never shown before, nothing else on screen, cooldown passed.
    /// `ignoringCooldown` is for hints tied to a moment that won't repeat soon (the first quick reaction).
    public func canShow(_ hint: AlkuGramHint, ignoringCooldown: Bool = false) -> Bool {
        if self.wasShown(hint) {
            return false
        }
        if self.currentTooltip != nil {
            return false
        }
        if !ignoringCooldown && CFAbsoluteTimeGetCurrent() - self.lastShownTime < AlkuGramHints.cooldown {
            return false
        }
        return true
    }

    public func resetAll() {
        for hint in AlkuGramHint.allCases {
            self.defaults.removeObject(forKey: self.key(hint))
        }
        self.lastShownTime = 0.0
    }

    /// Shows `hint` pointing at `sourceRect` (window coordinates) unless it was shown already or another hint is
    /// up. The arrow sits on the side of the bubble given by `arrow` (`.top`: bubble below the element). Returns
    /// whether it was presented. Tapping anywhere dismisses it; a tap on the bubble itself is consumed.
    @discardableResult
    public func present(
        _ hint: AlkuGramHint,
        context: AccountContext,
        in controller: ViewController,
        sourceRect: CGRect,
        arrow: TooltipScreen.ArrowPosition,
        text: String,
        ignoringCooldown: Bool = false,
        duration: Double = 6.0
    ) -> Bool {
        guard self.canShow(hint, ignoringCooldown: ignoringCooldown) else {
            return false
        }
        guard !sourceRect.isNull, !sourceRect.isInfinite, sourceRect.width.isFinite, sourceRect.height.isFinite else {
            return false
        }
        let location: CGRect
        switch arrow {
        case .top:
            location = CGRect(origin: CGPoint(x: sourceRect.midX, y: sourceRect.maxY - 2.0), size: CGSize())
        case .bottom:
            location = CGRect(origin: CGPoint(x: sourceRect.midX, y: sourceRect.minY + 2.0), size: CGSize())
        case .left:
            location = CGRect(origin: CGPoint(x: sourceRect.maxX - 2.0, y: sourceRect.midY), size: CGSize())
        case .right:
            location = CGRect(origin: CGPoint(x: sourceRect.minX + 2.0, y: sourceRect.midY), size: CGSize())
        }
        let tooltip = TooltipScreen(
            context: context,
            account: context.account,
            sharedContext: context.sharedContext,
            text: .markdown(text: text),
            textAlignment: .natural,
            balancedTextLayout: true,
            icon: .animation(name: "anim_infotip", delay: 0.2, tintColor: nil),
            location: .point(location, arrow),
            displayDuration: .custom(duration),
            inset: 16.0,
            shouldDismissOnTouch: { point, containerFrame in
                return containerFrame.contains(point) ? .dismiss(consume: true) : .dismiss(consume: false)
            }
        )
        self.markShown(hint)
        self.lastShownTime = CFAbsoluteTimeGetCurrent()
        self.currentTooltip = tooltip
        controller.present(tooltip, in: .current)
        return true
    }

    /// For hints that explain a gesture rather than an element: the bubble appears near the top or bottom of the
    /// screen without an arrow target.
    @discardableResult
    public func presentFloating(
        _ hint: AlkuGramHint,
        context: AccountContext,
        in controller: ViewController,
        atTop: Bool,
        text: String,
        ignoringCooldown: Bool = false,
        duration: Double = 6.0
    ) -> Bool {
        guard self.canShow(hint, ignoringCooldown: ignoringCooldown) else {
            return false
        }
        let tooltip = TooltipScreen(
            context: context,
            account: context.account,
            sharedContext: context.sharedContext,
            text: .markdown(text: text),
            textAlignment: .natural,
            balancedTextLayout: true,
            icon: .animation(name: "anim_infotip", delay: 0.2, tintColor: nil),
            location: atTop ? .top : .bottom,
            displayDuration: .custom(duration),
            inset: 16.0,
            shouldDismissOnTouch: { _, _ in
                return .dismiss(consume: false)
            }
        )
        self.markShown(hint)
        self.lastShownTime = CFAbsoluteTimeGetCurrent()
        self.currentTooltip = tooltip
        controller.present(tooltip, in: .current)
        return true
    }
}
