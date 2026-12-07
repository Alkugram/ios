import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PeerInfoData
import ProfileModel
import ProfileMotion

// AlkuGram: profile v2's music island and Balance pill, in one row under the status, hosted by the old profile's header
// (`PeerInfoHeaderNode`), which keeps its own look otherwise. The island is v2's: the track's progress filling it, the
// bars on the music, a tap plays or pauses here, a sideways drag seeks. A long press opens AlkuGram's player (the old
// profile's `displaySavedMusic`, the overlay player with its extras), not v2's. While this peer's music plays, the gifts
// on orbits (`AlkuGramGiftOrbitsHost`) dance to it and the avatar beats, as in v2 (`ProfilePageCore+Music`).
// Only this file and `AlkuGramGiftOrbitsHost` are AlkuGram's in ProfileScreen; upstream's files stay untouched.

public final class AlkuGramProfileMusicRow {
    public struct Balance: Equatable {
        public var title: String
        public var amount: String
        public var decimalSeparator: String
        public var accessibilityLabel: String

        public init(title: String, amount: String, decimalSeparator: String, accessibilityLabel: String) {
            self.title = title
            self.amount = amount
            self.decimalSeparator = decimalSeparator
            self.accessibilityLabel = accessibilityLabel
        }
    }

    public struct Colors {
        /// The text and the bars.
        public var ink: UIColor
        /// The glass's tint (nil: untinted).
        public var tint: UIColor?
        public var isDark: Bool
        /// The progress's light.
        public var fill: UIColor
        /// The wallet icon's colour.
        public var iconColor: UIColor
        /// The profile's colour shows behind the header: the gifts glow neon on the beat.
        public var isColorful: Bool

        public init(ink: UIColor, tint: UIColor?, isDark: Bool, fill: UIColor, iconColor: UIColor, isColorful: Bool) {
            self.ink = ink
            self.tint = tint
            self.isDark = isDark
            self.fill = fill
            self.iconColor = iconColor
            self.isColorful = isColorful
        }
    }

    /// A long press on the island: AlkuGram's player.
    public var onOpenPlayer: (() -> Void)?
    /// A tap on the Balance pill.
    public var onOpenWallet: (() -> Void)?
    /// The avatar's scale on the beat (1 at rest).
    public var onAvatarBeat: ((CGFloat) -> Void)?
    /// The gifts that dance to the music.
    public weak var giftOrbits: AlkuGramGiftOrbitsHost? {
        didSet {
            if self.giftOrbits !== oldValue {
                self.connectOrbits()
            }
        }
    }
    /// The profile is on screen: the player's frames are asked for only then.
    public var isVisible: Bool = true {
        didSet {
            if self.isVisible != oldValue {
                self.pulse?.setActive(self.isVisible)
                if self.isVisible {
                    self.wakeTicker()
                }
            }
        }
    }

    private let context: AccountContext
    private let handler: ProfileMusicHandler
    private let motion: ProfileMotion
    private let motionDriver: ProfileMotionDriver
    private var pulse: ProfileMusicPulseSource?
    private var ticker: ProfileMotionTicker?
    private var club: (value: CGFloat, velocity: CGFloat) = (0.0, 0.0)
    /// The photo's expansion and the header's collapse take the dance away (v2's groove).
    private var expand: CGFloat = 0.0
    private var collapse: CGFloat = 0.0
    private var isColorful = false
    private var lastBeat: CGFloat = 1.0

    private var islandView: ProfileMusicIslandView?
    private var pillView: ProfileHeaderPillView?

    public init(context: AccountContext) {
        self.context = context
        self.handler = ProfileMusicHandler(context: context)
        self.motion = ProfileMotion(reduceMotion: {
            return UIAccessibility.isReduceMotionEnabled
        })
        self.motionDriver = ProfileMotionDriver(motion: self.motion)
        self.handler.onUpdate = { [weak self] in
            self?.statusChanged()
        }
        self.handler.onStatus = { [weak self] in
            self?.statusChanged()
        }
    }

    /// The views, for hit testing and fades.
    public var views: [UIView] {
        return [self.islandView, self.pillView].compactMap { $0 }
    }

    /// The profile's data: its saved music and the full user's track.
    public func update(data: PeerInfoScreenData?) {
        self.handler.update(data: data)
        self.updatePulse()
    }

    /// Whether the island shows (the profile has a track).
    public var hasTrack: Bool {
        return self.handler.displayTrack != nil
    }

    /// The row's height.
    public static var height: CGFloat {
        return ProfileMusicIslandMetrics.height
    }

    /// Lays the row out in `parent`, centred on `centerX` with its top at `y`, at most `maxWidth` wide: the island
    /// first, the pill `gap` after it, the island giving way to the pill on a narrow band (v2's `ProfileHeaderLayout`).
    /// Returns the frames, in `parent`'s coordinates.
    @discardableResult
    public func update(parent: UIView, centerX: CGFloat, y: CGFloat, maxWidth: CGFloat, balance: Balance?, colors: Colors, alpha: CGFloat, strings: PresentationStrings, transition: ContainedViewLayoutTransition) -> [CGRect] {
        self.isColorful = colors.isColorful
        let componentTransition = ComponentTransition(transition)
        let content = self.handler.displayTrack.map { AlkuGramProfileMusicRow.musicContent($0, strings: strings) }

        var pillContent: ProfileHeaderPillView.Content?
        var pillWidth: CGFloat = 0.0
        if let balance {
            var items: [ProfileHeaderPillView.Content.Item] = [.text(NSAttributedString(string: balance.title, attributes: [.font: Font.regular(12.0), .foregroundColor: colors.ink]))]
            if let icon = profileWalletBalanceIconImages {
                items.append(.tintedImage(icon.mark, color: colors.iconColor, overlay: icon.highlight))
            }
            items.append(.text(tonAmountAttributedString(balance.amount, integralFont: Font.semibold(12.0), fractionalFont: Font.semibold(9.0), color: colors.ink, decimalSeparator: balance.decimalSeparator)))
            if let arrow = profileBalanceArrowImage {
                items.append(.tintedImage(arrow, color: colors.ink, overlay: nil))
            }
            let pillContentValue = ProfileHeaderPillView.Content(items: items, spacing: 4.0)
            pillContent = pillContentValue
            let pill = self.pillView ?? {
                let view = ProfileHeaderPillView(frame: CGRect())
                view.action = { [weak self] in
                    self?.onOpenWallet?()
                }
                self.pillView = view
                return view
            }()
            pill.update(content: pillContentValue, style: ProfileHeaderPillView.balanceStyle, background: .glass(tint: colors.tint, isDark: colors.isDark), accessibilityLabel: balance.accessibilityLabel, transition: .immediate)
            pillWidth = min(maxWidth, ProfileHeaderPillView.measure(pillContentValue, style: ProfileHeaderPillView.balanceStyle).width)
        }

        let gap: CGFloat = content != nil && pillContent != nil ? 8.0 : 0.0
        let islandWidth: CGFloat = content.map { min(ProfileMusicIslandView.measure($0), max(0.0, maxWidth - pillWidth - gap)) } ?? 0.0
        let rowHeight = ProfileMusicIslandMetrics.height
        var x = floor(centerX - (islandWidth + gap + pillWidth) / 2.0)
        var frames: [CGRect] = []

        if let content, islandWidth > 0.0 {
            let frame = CGRect(x: x, y: y, width: islandWidth, height: rowHeight)
            x += islandWidth + gap
            var islandTransition = componentTransition
            let island: ProfileMusicIslandView
            if let current = self.islandView {
                island = current
            } else {
                island = ProfileMusicIslandView(frame: frame)
                island.onTap = { [weak self] justScrubbed in
                    self?.handler.tap(justScrubbed: justScrubbed)
                }
                island.onSeek = { [weak self] seconds in
                    self?.handler.seek(to: seconds)
                }
                island.onShowPlaylist = { [weak self] in
                    self?.onOpenPlayer?()
                }
                island.pulseProvider = { [weak self] in
                    guard let pulse = self?.pulse, pulse.hasAnalysis else {
                        return nil
                    }
                    return pulse.current.music
                }
                self.islandView = island
                islandTransition = .immediate
                if transition.isAnimated {
                    island.alpha = 0.0
                }
            }
            if island.superview !== parent {
                parent.addSubview(island)
            }
            island.showPlaylistLabel = strings.Profile_Music_ShowPlaylist
            island.playLabel = strings.VoiceOver_Media_PlaybackPlay
            island.pauseLabel = strings.VoiceOver_Media_PlaybackPause
            islandTransition.setFrame(view: island, frame: frame)
            island.update(size: frame.size, content: content, style: ProfileMusicIslandView.Style(ink: colors.ink, tint: colors.tint, isDark: colors.isDark, fill: colors.fill), session: self.handler.session, status: self.handler.status, transition: islandTransition)
            ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateAlpha(layer: island.layer, alpha: alpha)
            island.isUserInteractionEnabled = alpha > 0.01
            frames.append(frame)
        } else if let island = self.islandView {
            self.islandView = nil
            AlkuGramProfileMusicRow.fadeOut(island, animated: transition.isAnimated)
        }

        if pillContent != nil, let pill = self.pillView {
            let frame = CGRect(x: x, y: y, width: pillWidth, height: rowHeight)
            let isNew = pill.superview !== parent
            if isNew {
                parent.addSubview(pill)
                pill.frame = frame
                if transition.isAnimated {
                    pill.alpha = 0.0
                }
            } else {
                transition.updateFrame(view: pill, frame: frame)
            }
            ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateAlpha(layer: pill.layer, alpha: alpha)
            pill.isUserInteractionEnabled = alpha > 0.01
            frames.append(frame)
        } else if let pill = self.pillView {
            self.pillView = nil
            AlkuGramProfileMusicRow.fadeOut(pill, animated: transition.isAnimated)
        }

        self.updatePulse()
        return frames
    }

    /// Takes the row away (the photo expanded, edit mode): the views leave, the music's dance stays wired.
    public func removeViews(animated: Bool) {
        if let island = self.islandView {
            self.islandView = nil
            AlkuGramProfileMusicRow.fadeOut(island, animated: animated)
        }
        if let pill = self.pillView {
            self.pillView = nil
            AlkuGramProfileMusicRow.fadeOut(pill, animated: animated)
        }
    }

    /// The header's state for the dance: `expand` 1 with the photo open, `collapse` 1 folded into the bar.
    public func updateHeader(expand: CGFloat, collapse: CGFloat) {
        self.expand = expand
        self.collapse = collapse
        self.wakeTicker()
    }

    private static func fadeOut(_ view: UIView, animated: Bool) {
        view.isUserInteractionEnabled = false
        if animated {
            UIView.animate(withDuration: 0.2, animations: {
                view.alpha = 0.0
            }, completion: { _ in
                view.removeFromSuperview()
            })
        } else {
            view.removeFromSuperview()
        }
    }

    /// A track's text: the title (or the file's name, or "Unknown Track") and the performer (or "Unknown Artist").
    private static func musicContent(_ file: TelegramMediaFile, strings: PresentationStrings) -> ProfileMusicIslandView.Content {
        var title: String?
        var artist = strings.MediaPlayer_UnknownArtist
        for attribute in file.attributes {
            if case let .Audio(_, _, audioTitle, performer, _) = attribute {
                title = audioTitle
                if let performer, !performer.isEmpty {
                    artist = performer
                }
                break
            }
        }
        if title?.isEmpty ?? true {
            title = file.fileName ?? strings.MediaPlayer_UnknownTrack
        }
        return ProfileMusicIslandView.Content(title: title ?? strings.MediaPlayer_UnknownTrack, artist: artist)
    }

    // MARK: - The music and the dance

    private func statusChanged() {
        self.updatePulse()
        self.islandView?.updateStatus(session: self.handler.session, status: self.handler.status)
    }

    private func connectOrbits() {
        guard let orbits = self.giftOrbits?.orbits else {
            return
        }
        orbits.pulseProvider = { [weak self] in
            return self?.pulse?.current.orbit ?? .silence
        }
        self.wakeTicker()
    }

    private func updatePulse() {
        let pulse: ProfileMusicPulseSource
        if let current = self.pulse {
            pulse = current
        } else {
            if self.handler.playingItem == nil {
                return
            }
            pulse = ProfileMusicPulseSource(context: self.context)
            pulse.onAnalysis = { [weak self] in
                self?.wakeTicker()
            }
            self.pulse = pulse
        }
        pulse.setActive(self.isVisible)
        pulse.update(item: self.handler.playingItem, isPlaying: self.handler.session?.isPlaying ?? false, status: self.handler.status)
        self.wakeTicker()
    }

    private var needsFrames: Bool {
        guard let pulse = self.pulse, self.isVisible else {
            return false
        }
        let target: CGFloat = pulse.isPlayingAnalysed ? 1.0 : 0.0
        return pulse.needsFrames || abs(self.club.value - target) > 0.001 || abs(self.club.velocity) > 0.001
    }

    private func wakeTicker() {
        guard self.needsFrames else {
            return
        }
        self.giftOrbits?.orbits.wakeForMusic()
        if let ticker = self.ticker {
            ticker.wake()
        } else {
            self.ticker = self.motion.addTicker { [weak self] dt in
                guard let self else {
                    return false
                }
                return self.step(dt)
            }
        }
    }

    private func step(_ dt: Double) -> Bool {
        guard let pulse = self.pulse else {
            return false
        }
        let frame = pulse.step(dt: dt)
        let isOn = pulse.isPlayingAnalysed
        let target: CGFloat = isOn ? 1.0 : 0.0
        let omega = 2.0 * CGFloat.pi / CGFloat(profileMusicClubDuration(isOn: isOn))
        let step = CGFloat(min(max(dt, 0.0), ProfileMotion.maximumStep))
        self.club.velocity += (omega * omega * (target - self.club.value) - 2.0 * omega * self.club.velocity) * step
        self.club.value += self.club.velocity * step
        if abs(self.club.value - target) < 0.001 && abs(self.club.velocity) < 0.001 {
            self.club = (target, 0.0)
        }

        // The header's collapse stands in for v2's scroll: the dance is gone once the avatar folds into the bar.
        let scroll = profileGiftOrbitsGoneScroll * min(max(self.collapse, 0.0), 1.0)
        let groove = profileMusicGroove(club: self.club.value, shown: 1.0, expand: self.expand, scroll: scroll)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let beat = profileAvatarPulseScale(ripple: frame.orbit.ripple(delay: 0.0), groove: groove, reduceMotion: reduceMotion)
        if abs(beat - self.lastBeat) > 0.0005 || (beat == 1.0 && self.lastBeat != 1.0) {
            self.lastBeat = beat
            self.onAvatarBeat?(beat)
        }
        self.giftOrbits?.orbits.night = self.isColorful ? groove : 0.0
        return self.needsFrames
    }
}
