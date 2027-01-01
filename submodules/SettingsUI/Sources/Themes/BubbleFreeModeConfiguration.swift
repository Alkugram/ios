import Foundation
import TelegramCore

/// Whether the bubble-free mode's settings (Appearance's Bubble Mode switch, Text Size's New York choice) are offered to
/// this account. AlkuGram: to everybody; bubbles stay the default. (Telegram offers them to dev accounts and to accounts the
/// server turns them on for with `ios_bubble_free_mode`.)
func isBubbleFreeModeAvailable(appConfiguration: AppConfiguration) -> Bool {
    return true
}

/// Whether one of the bubble-free mode's settings is shown: where the mode is available, and wherever the setting is
/// already in use (bubbles off, New York chosen), so that it can be turned back.
func showsBubbleFreeModeSetting(isBubbleFreeModeAvailable: Bool, isInUse: Bool) -> Bool {
    return isBubbleFreeModeAvailable || isInUse
}
