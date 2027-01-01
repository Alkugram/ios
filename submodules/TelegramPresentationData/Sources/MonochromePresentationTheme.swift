import Foundation
import UIKit
import CoreImage
import TelegramCore
import TelegramUIPreferences

// AlkuGram: the black-and-white theme of Telegram for macOS (its builtin `monochrome` and `monochromeDark` palettes in
// ColorPalette.swift), switched on in Appearance ▸ Monochrome over whatever theme is chosen: the light half while that
// theme is light, the dark half while it is dark, so auto-night keeps working.
//
// It is a flag (`PresentationChatBubbleSettings.monochrome`, key "mono") and not a builtin theme reference, because older
// builds and the extensions crash on a builtin raw value they do not know (TelegramUIPreferences/CLAUDE.md).
//
// The theme is built from Day or Night with the macOS palette's accent, outgoing bubble and chat background, then every
// remaining colour is turned gray with the macOS content filter's weights, except the destructive reds the macOS palette
// keeps as well.

private struct MonochromePalette {
    let accent: UInt32
    let outgoingBubble: UInt32
    let chatBackground: UInt32
}

// monochromePalette: accent 0x424242, bubbleBackground_outgoing 0xdfdfdf, chatBackground 0xf5f5f5.
private let monochromeLightPalette = MonochromePalette(accent: 0x424242, outgoingBubble: 0xdfdfdf, chatBackground: 0xf5f5f5)
// monochromeDarkPalette: accent 0xe6e6e6, bubbleBackground_outgoing 0x494949, chatBackground 0x161616.
private let monochromeDarkPalette = MonochromePalette(accent: 0xe6e6e6, outgoingBubble: 0x494949, chatBackground: 0x161616)

private let monochromeThemeCacheLock = NSLock()
private var monochromeThemeCache: [Int: PresentationTheme] = [:]

/// The monochrome theme: light or dark, with bubbles or for the bubble-free plain page. Built once per variant.
public func makeMonochromePresentationTheme(dark: Bool, bubbleless: Bool) -> PresentationTheme {
    let key = (dark ? 1 : 0) | (bubbleless ? 2 : 0)
    monochromeThemeCacheLock.lock()
    if let cached = monochromeThemeCache[key] {
        monochromeThemeCacheLock.unlock()
        return cached
    }
    monochromeThemeCacheLock.unlock()

    let palette = dark ? monochromeDarkPalette : monochromeLightPalette
    var theme: PresentationTheme
    if dark {
        theme = customizeDefaultDarkPresentationTheme(theme: makeDefaultDarkPresentationTheme(extendingThemeReference: nil, preview: false), editing: true, title: nil, accentColor: UIColor(rgb: palette.accent), backgroundColors: [], bubbleColors: [palette.outgoingBubble], animateBubbleColors: false, wallpaper: .color(palette.chatBackground))
        theme = blackOnAccentPresentationTheme(theme)
    } else {
        theme = customizeDefaultDayTheme(theme: makeDefaultDayPresentationTheme(extendingThemeReference: nil, serviceBackgroundColor: nil, day: true, preview: false), editing: true, title: nil, accentColor: UIColor(rgb: palette.accent), outgoingAccentColor: nil, backgroundColors: [], bubbleColors: [palette.outgoingBubble], animateBubbleColors: false, wallpaper: .color(palette.chatBackground), serviceBackgroundColor: nil)
    }
    // Your own messages read like the other side's, as on macOS, where both share the text colour.
    theme = neutralizedOutgoingColors(theme)
    if bubbleless {
        theme = bubblelessPresentationTheme(theme)
    }
    // Marked by its reference, which survives the copies screens make of a theme (the Settings backdrop, profile cards)
    // and is stored as Day or Night (`storableRawValue`).
    let result = (desaturatedPresentationTheme(theme, reference: .builtin(dark ? .night : .day)) ?? theme).withUpdated(referenceTheme: dark ? .monochromeNight : .monochrome)

    monochromeThemeCacheLock.lock()
    monochromeThemeCache[key] = result
    monochromeThemeCacheLock.unlock()
    return result
}

/// Night writes in white on every accent but pure white. The dark half's accent is almost white, so what stands on it is
/// black: the count of a reaction you chose, the check of a selected message, the unread count of the scroll-down button.
private func blackOnAccentPresentationTheme(_ theme: PresentationTheme) -> PresentationTheme {
    let ink = UIColor(rgb: 0x000000)
    let message = theme.chat.message
    let incomingBubble = message.incoming.bubble
    let freeform = message.freeform
    let chat = theme.chat.withUpdated(
        message: message.withUpdated(
            incoming: message.incoming.withUpdated(bubble: incomingBubble.withUpdated(
                withWallpaper: incomingBubble.withWallpaper.withUpdated(reactionActiveForeground: ink),
                withoutWallpaper: incomingBubble.withoutWallpaper.withUpdated(reactionActiveForeground: ink)
            )),
            freeform: freeform.withUpdated(
                withWallpaper: freeform.withWallpaper.withUpdated(reactionActiveForeground: ink),
                withoutWallpaper: freeform.withoutWallpaper.withUpdated(reactionActiveForeground: ink)
            ),
            selectionControlColors: message.selectionControlColors.withUpdated(foregroundColor: ink)
        ),
        historyNavigation: theme.chat.historyNavigation.withUpdated(badgeTextColor: ink)
    )
    let chatList = theme.chatList.withUpdated(verifiedIconForegroundColor: ink)
    return PresentationTheme(name: theme.name, index: theme.index, referenceTheme: theme.referenceTheme, overallDarkAppearance: theme.overallDarkAppearance, intro: theme.intro, passcode: theme.passcode, rootController: theme.rootController, list: theme.list, chatList: chatList, chat: chat, actionSheet: theme.actionSheet, contextMenu: theme.contextMenu, inAppNotification: theme.inAppNotification, chart: theme.chart)
}

/// The theme with every colour turned gray (luma 0.299 / 0.587 / 0.114, the macOS `ContentFilter.monochrome`), by way of
/// the theme file format, which carries every colour of the theme. Destructive colours keep their red.
func desaturatedPresentationTheme(_ theme: PresentationTheme, reference: PresentationThemeReference) -> PresentationTheme? {
    guard let encoded = encodePresentationTheme(theme) else {
        return nil
    }
    var lines: [String] = []
    for line in encoded.split(separator: "\n", omittingEmptySubsequences: false) {
        guard let colon = line.firstIndex(of: ":") else {
            lines.append(String(line))
            continue
        }
        let key = line[line.startIndex ..< colon]
        let lowercasedKey = key.lowercased()
        if lowercasedKey.contains("destructive") || lowercasedKey.contains("wallpaper") {
            lines.append(String(line))
            continue
        }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if value.isEmpty {
            lines.append(String(line))
            continue
        }
        let components = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        var mapped: [String] = []
        var isColorValue = true
        for component in components {
            if let gray = desaturatedHexColor(component) {
                mapped.append(gray)
            } else {
                isColorValue = false
                break
            }
        }
        if isColorValue {
            lines.append("\(key): \(mapped.joined(separator: ","))")
        } else {
            lines.append(String(line))
        }
    }
    guard let data = lines.joined(separator: "\n").data(using: .utf8) else {
        return nil
    }
    return makePresentationTheme(data: data, themeReference: reference, resolvedWallpaper: theme.chat.defaultWallpaper)
}

private func desaturatedHexColor(_ value: String) -> String? {
    guard value.count == 6 || value.count == 8, let raw = UInt32(value, radix: 16) else {
        return nil
    }
    let hasAlpha = value.count == 8
    let alpha = hasAlpha ? (raw >> 24) & 0xff : 0xff
    let r = Double((raw >> 16) & 0xff)
    let g = Double((raw >> 8) & 0xff)
    let b = Double(raw & 0xff)
    let y = UInt32(max(0.0, min(255.0, (0.299 * r + 0.587 * g + 0.114 * b).rounded())))
    if hasAlpha {
        return String(format: "%08x", (alpha << 24) | (y << 16) | (y << 8) | y)
    } else {
        return String(format: "%06x", (y << 16) | (y << 8) | y)
    }
}

public extension PresentationTheme {
    /// Whether this is one of the monochrome themes, for drawing that colours images the theme does not reach (as macOS
    /// does with `monochromeIcon` for its settings icons).
    var isMonochrome: Bool {
        return self.referenceTheme.isMonochrome
    }
}

private let monochromeIconCache = NSCache<UIImage, UIImage>()

/// The image in grays when `theme` is monochrome, else the image itself. Cached per image.
public func monochromeImageIfNeeded(_ image: UIImage?, theme: PresentationTheme) -> UIImage? {
    guard let image, theme.isMonochrome else {
        return image
    }
    if let cached = monochromeIconCache.object(forKey: image) {
        return cached
    }
    guard let ciImage = CIImage(image: image), let filter = CIFilter(name: "CIColorControls") else {
        return image
    }
    filter.setValue(ciImage, forKey: kCIInputImageKey)
    filter.setValue(0.0, forKey: kCIInputSaturationKey)
    guard let output = filter.outputImage, let cgImage = CIContext(options: nil).createCGImage(output, from: ciImage.extent) else {
        return image
    }
    let result = UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation).withRenderingMode(image.renderingMode)
    monochromeIconCache.setObject(result, forKey: image)
    return result
}
