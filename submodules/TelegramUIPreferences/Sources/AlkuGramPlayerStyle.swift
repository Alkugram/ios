import Foundation
import UIKit

/// AlkuGram: how a plugin restyles the music player (`alkugram_player.set_style`, `AlkuGram.player.setStyle`).
/// Nothing is stored: the style lives while the plugin that set it is loaded. Read by the full-screen player
/// (TelegramUI) and the mini player (MediaPlaybackHeaderPanelComponent), which is why it lives here.
public struct AlkuGramPlayerStyle: Equatable {
    public enum Background: Equatable {
        /// The cover's colour behind the blur (the player's own look).
        case cover
        /// Only the theme's blur, no colour.
        case theme
        case color(UIColor)
        /// A flowing, shimmering gradient of `gradient` (the defaults when empty).
        case flow
    }

    public enum CoverAnimation: String, Equatable {
        case none
        /// A gentle beat-like pulse.
        case pulse
        /// Turns like a record; the cover becomes round.
        case spin
        /// Floats up and down.
        case float
    }

    public enum ButtonStyle: String, Equatable {
        case `default`
        case filled
        case outline
        case minimal
    }

    public var accent: UIColor?
    public var textColor: UIColor?
    public var background: Background
    /// How strongly the background colour shows over the blur, 0...1; nil keeps the player's own.
    public var backgroundAlpha: CGFloat?
    public var buttonStyle: ButtonStyle
    /// Corner radius of the large cover; nil keeps the player's own.
    public var coverRadius: CGFloat?
    /// Colours of the `.flow` background.
    public var gradient: [UIColor] = []
    /// How fast the `.flow` background moves, 0.1...5.
    public var flowSpeed: CGFloat = 1.0
    /// Runs only while the music plays.
    public var coverAnimation: CoverAnimation = .none

    public init(accent: UIColor? = nil, textColor: UIColor? = nil, background: Background = .cover, backgroundAlpha: CGFloat? = nil, buttonStyle: ButtonStyle = .default, coverRadius: CGFloat? = nil) {
        self.accent = accent
        self.textColor = textColor
        self.background = background
        self.backgroundAlpha = backgroundAlpha
        self.buttonStyle = buttonStyle
        self.coverRadius = coverRadius
    }
}

/// The plugins' player styles. Main queue only. One style shows at a time: the one set last.
public final class AlkuGramPlayerStyleStore {
    public static let shared = AlkuGramPlayerStyleStore()
    public static let didChangeNotification = Notification.Name("AlkuGramPlayerStyleDidChange")

    private var entries: [(owner: String, style: AlkuGramPlayerStyle)] = []

    public var current: AlkuGramPlayerStyle? {
        return self.entries.last?.style
    }

    #if !ALKUGRAM_APPSTORE
    public func set(owner: String, style: AlkuGramPlayerStyle?) {
        let previous = self.current
        self.entries.removeAll(where: { $0.owner == owner })
        if let style {
            self.entries.append((owner, style))
        }
        if previous != self.current {
            NotificationCenter.default.post(name: AlkuGramPlayerStyleStore.didChangeNotification, object: nil)
        }
    }
    #endif
}
