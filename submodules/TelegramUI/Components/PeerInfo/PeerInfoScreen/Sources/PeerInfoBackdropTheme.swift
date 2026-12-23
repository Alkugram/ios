import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext

/// As on macOS 13.3: a profile with a collectible status or a profile colour carries its backdrop over the whole
/// screen, and the cards on it are tinted from the backdrop's edge colour (`PeerInfoCardAppearance` there).
enum PeerInfoBackdropTheme {
    /// The colour at the header's lower edge, which the rest of the screen continues.
    static func edgeColor(peer: EnginePeer?, context: AccountContext, isDark: Bool) -> UIColor? {
        guard let peer else {
            return nil
        }
        if let status = peer.emojiStatus, case let .starGift(_, _, _, _, _, _, outerColor, _, _) = status.content {
            return UIColor(rgb: UInt32(bitPattern: outerColor))
        }
        if let profileColor = peer.profileColor {
            return context.peerNameColors.getProfile(profileColor, dark: isDark).main
        }
        return nil
    }

    private static func components(_ color: UIColor) -> (CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0.0, g: CGFloat = 0.0, b: CGFloat = 0.0, a: CGFloat = 0.0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0.0
            color.getWhite(&white, alpha: &a)
            return (white, white, white)
        }
        return (max(0.0, min(1.0, r)), max(0.0, min(1.0, g)), max(0.0, min(1.0, b)))
    }

    private static func luminance(_ color: UIColor) -> CGFloat {
        func linear(_ value: CGFloat) -> CGFloat {
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = components(color)
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        let (ar, ag, ab) = components(a)
        let (br, bg, bb) = components(b)
        return UIColor(red: ar + (br - ar) * t, green: ag + (bg - ag) * t, blue: ab + (bb - ab) * t, alpha: 1.0)
    }

    private static func overlay(_ base: UIColor, source: CGFloat, amount: CGFloat) -> UIColor {
        func channel(_ value: CGFloat) -> CGFloat {
            let overlay = value < 0.5 ? 2.0 * value * source : 1.0 - 2.0 * (1.0 - value) * (1.0 - source)
            return value + (overlay - value) * amount
        }
        let (r, g, b) = components(base)
        return UIColor(red: channel(r), green: channel(g), blue: channel(b), alpha: 1.0)
    }

    private static func saturation(_ color: UIColor) -> CGFloat {
        var h: CGFloat = 0.0, s: CGFloat = 0.0, v: CGFloat = 0.0, a: CGFloat = 0.0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return s
    }

    /// The card fill and the secondary label colour over a backdrop edge, as macOS computes them.
    static func cardAppearance(edge: UIColor) -> (fill: UIColor, label: UIColor) {
        let l = luminance(edge)
        let lightness = l > 0.008856 ? 116.0 * pow(l, 1.0 / 3.0) - 16.0 : 903.3 * l
        let x = min(max((lightness - 52.0) / 14.0, 0.0), 1.0)
        let shade: CGFloat = lightness < 26.0 ? 0.0 : 0.06 + 0.048 * x * x * (3.0 - 2.0 * x)
        let lift: CGFloat = lightness < 26.0 ? 0.06 : 0.0
        let fill: UIColor
        if lift > 0.0 {
            fill = mix(edge, .white, lift)
        } else {
            fill = mix(overlay(edge, source: 0.0, amount: 0.12), .black, shade)
        }
        let soft = overlay(overlay(fill, source: 1.0, amount: 1.0), source: 1.0, amount: 0.5)
        var label = soft
        var step: CGFloat = 0.0
        while (saturation(label) > 0.3 || (luminance(label) + 0.05) / (luminance(fill) + 0.05) < 3.5) && step < 0.7 {
            step += 0.02
            label = mix(soft, .white, step)
        }
        return (fill, label)
    }

    private static var cache: (edge: UInt32, base: PresentationTheme, theme: PresentationTheme)?

    static func theme(base: PresentationTheme, edge: UIColor) -> PresentationTheme {
        let key = edge.argb
        if let cache, cache.edge == key, cache.base === base {
            return cache.theme
        }
        let appearance = cardAppearance(edge: edge)
        let separator = UIColor(white: 1.0, alpha: 0.15).blitOver(appearance.fill, alpha: 1.0)
        let list = base.list.withUpdated(
            blocksBackgroundColor: edge,
            modalBlocksBackgroundColor: edge,
            plainBackgroundColor: edge,
            modalPlainBackgroundColor: edge,
            itemPrimaryTextColor: .white,
            itemSecondaryTextColor: appearance.label,
            itemAccentColor: mix(appearance.label, .white, 0.45),
            itemBlocksBackgroundColor: appearance.fill,
            itemModalBlocksBackgroundColor: appearance.fill,
            itemHighlightedBackgroundColor: mix(appearance.fill, .white, 0.1),
            itemBlocksSeparatorColor: separator,
            disclosureArrowColor: appearance.label.withAlphaComponent(0.7),
            sectionHeaderTextColor: appearance.label,
            freeTextColor: appearance.label
        )
        let chatList = base.chatList.withUpdated(
            backgroundColor: appearance.fill,
            itemSeparatorColor: separator,
            itemBackgroundColor: appearance.fill,
            itemHighlightedBackgroundColor: mix(appearance.fill, .white, 0.1),
            titleColor: .white,
            dateTextColor: appearance.label,
            authorNameColor: .white,
            messageTextColor: appearance.label
        )
        // Menus, alerts and toasts opened from the tinted lists look at `overallDarkAppearance` for their background and
        // take their text from these: a light theme's would be black on dark glass.
        // The tabs above the lists take their titles from the input panel's colors.
        let controls = base.overallDarkAppearance ? base : makeDefaultPresentationTheme(reference: .night, serviceBackgroundColor: nil)
        let theme = PresentationTheme(name: base.name, index: base.index, referenceTheme: base.referenceTheme, overallDarkAppearance: true, intro: base.intro, passcode: base.passcode, rootController: controls.rootController, list: list, chatList: chatList, chat: base.chat.withUpdated(inputPanel: controls.chat.inputPanel), actionSheet: controls.actionSheet, contextMenu: controls.contextMenu, inAppNotification: base.inAppNotification, chart: base.chart, preview: base.preview)
        cache = (key, base, theme)
        return theme
    }
}
