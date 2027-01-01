import Foundation
import UIKit
import Display
import XCTest
import TelegramPresentationData

/// AlkuGram's black-and-white theme: what is written on the accent is readable in both halves, with bubbles and without.
final class MonochromeThemeTests: XCTestCase {
    private func assertReadable(_ foreground: UIColor, on background: UIColor, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // A clear count is cut out of the pill.
        if foreground.alpha.isZero {
            return
        }
        // `contrastRatio` takes the colours as they are, without gamma: white on the light half's 0x424242 is 3.4 by it.
        XCTAssertGreaterThan(foreground.contrastRatio(with: background), 3.0, name, file: file, line: line)
    }

    func testTextOnTheAccentIsReadable() {
        for dark in [false, true] {
            for bubbleless in [false, true] {
                let name = "dark \(dark), bubbleless \(bubbleless)"
                let theme = makeMonochromePresentationTheme(dark: dark, bubbleless: bubbleless)
                let message = theme.chat.message
                for components in [message.incoming.bubble.withWallpaper, message.incoming.bubble.withoutWallpaper, message.freeform.withWallpaper, message.freeform.withoutWallpaper] {
                    self.assertReadable(components.reactionActiveForeground, on: components.reactionActiveBackground, "reaction, " + name)
                }
                self.assertReadable(message.selectionControlColors.foregroundColor, on: message.selectionControlColors.fillColor, "selection, " + name)
                self.assertReadable(theme.chat.historyNavigation.badgeTextColor, on: theme.chat.historyNavigation.badgeBackgroundColor, "scroll-down badge, " + name)
                self.assertReadable(theme.list.itemCheckColors.foregroundColor, on: theme.list.itemCheckColors.fillColor, "checkbox, " + name)
                self.assertReadable(theme.chatList.unreadBadgeActiveTextColor, on: theme.chatList.unreadBadgeActiveBackgroundColor, "unread badge, " + name)
                self.assertReadable(theme.chat.inputPanel.actionControlForegroundColor, on: theme.chat.inputPanel.actionControlFillColor, "send button, " + name)
            }
        }
    }
}
