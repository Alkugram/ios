import Foundation
import SwiftSignalKit
import TelegramCore

/// Client-only toggles of the AlkuGram build. Persisted in UserDefaults (they are per-device and
/// never synced), exposed as a signal so the chat screen and the presence manager react live.
public struct AlkuGramSettings: Equatable {
    /// Open chats without marking incoming messages as read.
    public var spyMode: Bool
    /// Before someone else's stories open with Spy Mode off, ask whether to turn it on, so the author does not see the
    /// view (TelegramCore reads Spy Mode straight from UserDefaults, see `AlkuGramStorySpy`).
    public var askSpyStories: Bool
    /// Never report "online" to the server, so others keep seeing "last seen … ago".
    public var ghostMode: Bool
    /// Keep reporting "online" while the app is running, even in the background (ignored in ghost mode).
    public var alwaysOnline: Bool
    /// In group chats, show a badge on the sender's avatar with the number of unread messages in our private chat with them.
    public var unreadCountOnAvatars: Bool

    /// Message times include seconds.
    public var showSecondsInTime: Bool
    /// Messages deleted by the other side (kept locally) get a 🗑 mark next to the time.
    public var showDeletedMark: Bool
    /// Messages deleted by the other side are drawn with a translucent bubble.
    public var dimDeletedMessages: Bool
    /// Edited messages get a ✏️ mark before the "edited" label.
    public var showEditedMark: Bool
    /// Earlier versions of edited messages are shown struck through below the current text.
    public var showEditHistory: Bool
    /// Edit history as a word diff of the latest edit (removed words crossed out in place, new ones highlighted).
    public var smartEditHistory: Bool
    /// Group chats show no sender avatars next to incoming messages.
    public var hideGroupAvatars: Bool
    /// A story ring (seen ones grey) around a sender's avatar next to their messages.
    public var chatAvatarStories: Bool
    /// Tapping a sender's avatar with stories opens the stories; the profile when their name is not on screen.
    public var chatAvatarStoriesOpen: Bool
    /// The chat list shows no stories (header avatars and archive story rings).
    public var hideStories: Bool
    /// Long-pressing an inline button opens a context menu (value, copy, open) instead of the classic action sheet.
    public var buttonContextMenu: Bool
    /// Hide sponsored content: channel ads, ads in media viewer and sponsored results in search.
    public var hideAds: Bool
    /// Dynamic Island decoration: 0 off, 1 picture, 2 black, 3 neon, 4 gradient.
    public var islandStyle: Int
    /// Also show an "AlkuGram" caption strip below the island (visible live, not only in screenshots).
    public var islandCaption: Bool
    /// Keep the app running in the background while messages are being sent, a chat activity is kept
    /// alive, or "always online" is on.
    public var keepAliveInBackground: Bool
    /// Hide the @wallet mini app entry from the main Settings list.
    public var hideWallet: Bool
    /// Triple tap on a message sets `tripleTapReactions` (encoded with `alkuGramEncodeReaction`).
    public var tripleTapEnabled: Bool
    public var tripleTapReactions: [String]
    /// How many recent inline bots are suggested for a bare "@" in the message field.
    public var mentionInlineBotsLimit: Int
    /// Keep edit history and deleted messages for bots too (bots edit their messages all the time).
    public var trackBotMessages: Bool
    /// LARP (visual only, own profile on this device): official Telegram badge.
    public var larpOfficialBadge: Bool
    /// LARP: custom-emoji file id of a bot/organization verification badge (0 = none) and its footer text.
    public var larpBotBadgeFileId: Int64
    public var larpBotBadgeOrganization: String
    /// LARP: phone number display — 0 real, 1 hidden, 2 custom (`larpPhone`).
    public var larpPhoneMode: Int
    public var larpPhone: String
    /// Master switch for everything AlkuGram and Telegram do in the background (uploads, keep-alive, Live Activity).
    public var backgroundActivityEnabled: Bool
    /// Show the Live Activity (Dynamic Island / lock screen) with the blocks below.
    public var liveActivityEnabled: Bool
    /// Show the Live Activity whenever the app is in the background, not only during uploads or activities.
    public var liveActivityAlways: Bool
    /// Live Activity block: sending files (progress, speed, remaining time).
    public var liveActivityUploads: Bool
    /// Live Activity block: kept-alive chat activity.
    public var liveActivityChatActivity: Bool
    /// Live Activity block: quick toggles (spy, ghost, always online).
    public var liveActivityToggles: Bool
    /// Live Activity block: connection state and time in background.
    public var liveActivityConnection: Bool
    /// Live Activity block: unread messages.
    public var liveActivityUnread: Bool
    /// Live Activity block: downloading files.
    public var liveActivityDownloads: Bool
    /// New messages pop out of the Dynamic Island while the app is in the background (no push notifications
    /// in this build); keeps the app awake in the background.
    public var liveActivityMessages: Bool

    /// Last values used in the "send several times" dialog.
    public var repeatSendCount: Int
    /// Interval between repeated sends, in milliseconds.
    public var repeatSendIntervalMs: Int
    /// Whether the repeat interval is entered in milliseconds (otherwise seconds).
    public var repeatSendIntervalInMs: Bool

    /// Camera: resolution of the back camera (0 — 4K, 1 — 1080p, 2 — 720p).
    public var cameraBackResolution: Int
    /// Camera: frame rate of the back camera (30 or 60).
    public var cameraBackFps: Int
    /// Camera: resolution of the front camera (0 — 4K, 1 — 1080p, 2 — 720p).
    public var cameraFrontResolution: Int
    /// Camera: frame rate of the front camera (30 or 60).
    public var cameraFrontFps: Int
    /// Record round videos with the back ultra-wide lens (0.5x).
    public var roundVideoUltraWide: Bool
    /// Round video quality (0 — low, as in Telegram; 1 — medium; 2 — high).
    public var roundVideoQuality: Int
    /// Start recording round videos with the back camera instead of the front one.
    public var roundVideoStartBack: Bool
    /// Hide expired subscriptions in "My Stars".
    public var hideExpiredSubscriptions: Bool
    /// Show how many views posts in your own channels gained over the last day.
    public var showViewsGain: Bool
    /// Show message IDs next to the time.
    public var showMessageIds: Bool
    /// Voice messages arrive as text: incoming ones are transcribed (on the device without Premium) and shown expanded.
    public var voiceAsText: Bool
    /// Anonymously report (user ID rounded to 100 000 → registration month) pairs Telegram shows, to refine the estimate.
    public var shareRegistrationDates: Bool
    /// Save files and take screenshots in groups and channels that restrict saving content.
    public var ignoreCopyProtection: Bool
    /// Delete my messages in private chats if they stay unread for this many seconds (0 — off).
    public var deleteUnreadAfter: Int
    /// Stop staying awake in the background after this many minutes without work (0 — never stop).
    public var backgroundLimitMinutes: Int
    /// Text over 4096 characters: 0 — ask, 1 — send as a .txt file, 2 — split into messages (as in Telegram).
    public var longTextMode: Int
    /// "Block all members": leave out my contacts, the chat's admins and bots.
    public var massBlockSkipContacts: Bool
    public var massBlockSkipAdmins: Bool
    public var massBlockSkipBots: Bool
    /// "Back to unread" button: 0 — everywhere, 1 — private chats only, 2 — groups and channels only, 3 — nowhere.
    public var unreadButtonMode: Int
    /// Let other AlkuGram users see that this account uses AlkuGram (an Argon2id hash of the user id in AlkuGram's registry).
    public var showAlkuGramPresence: Bool
    /// Blockchain explorer for wallet and transaction links: 0 — Tonviewer, 1 — Tonscan, 2 — gram.org (as linked).
    /// Read by `alkuGramTonviewerUrl` in UrlWhitelist straight from UserDefaults under the same key.
    public var explorer: Int
    /// Show the row with the wallet holding an anonymous +888 number under it in profiles. Off by default.
    public var showNumberOwnerWallet: Bool
    /// Gift sheets show floor prices, backdrop colours and listings from Portals and MRKT. AlkuGram opens those
    /// mini apps the way it opens @tonapibot for the toncenter key (no UI) and reads their APIs with that sign-in.
    /// Off by default. Read by `AlkuGramGiftMarket`.
    public var giftMarketPrices: Bool
    /// Upload and download speed: 0 — Normal (as in Telegram), 1 — Fast (default), 2 — Maximum. Read by TelegramCore
    /// (`alkuGramTransferProfile`) straight from UserDefaults under the same key, which also lowers it on FLOOD_WAIT.
    public var transferSpeed: Int
    /// Bottom-bar order. Tokens: "chats", "settings", "calls", "contacts", "news", "p:<peer id>", "m:<music service key>".
    public var tabBarItems: [String]
    /// False until the bottom-bar screen is saved. Until then the bar keeps the previous calls/news tabs.
    public var tabBarItemsConfigured: Bool
    /// Bottom bar: no search button beside the tabs (the screens keep the search in their headers).
    public var hideTabBarSearch: Bool
    /// Bot message widgets do not run; their bubbles show a placeholder (a widget vulnerability, 2026-11).
    public var disableBotWidgets: Bool
    /// Translate on the device with Apple's translator (iOS 18+) in Telegram's own translation sheet: the Translate
    /// button always shows, whatever the server allows, and no text goes to Telegram's servers.
    public var localTranslation: Bool
    /// News: no sponsored posts in For you and Added, and the feeds never ask the server for them.
    public var hideNewsAds: Bool
    /// The chat list's folder bar has no "All Chats" tab; its menu (edit folders, reorder) moves to the leftmost
    /// folder so the tab can always be brought back. Only while the user has folders of their own.
    public var hideAllChatsFolder: Bool
    /// Minimized, the account stays offline as in ghost mode (offline restated every minute and after each message
    /// sent), unless "Always Online" is on. Typing and the other chat actions still work.
    public var offlineInBackground: Bool
    /// A round video records past its length limit; on send it is cut into round videos of that length and the rest.
    public var longRoundVideos: Bool
}

/// Bottom bar: Chats and Settings are always present. Up to three more tabs or chats, five in total.
public enum AlkuGramTabBar {
    public static let slotLimit = 5
    public static let extraLimit = 3
    public static let chats = "chats"
    public static let settings = "settings"
    public static let calls = "calls"
    public static let contacts = "contacts"
    public static let news = "news"

    /// Set by the root controller from the existing calls/news flags, used only while the bar has not been configured.
    public static var fallbackCalls = false
    public static var fallbackNews = false
    /// Telegram shows Contacts as a tab when News is not one (13.5).
    public static var fallbackContacts = false

    /// A plugin's music service (its search and start page) as a tab: "m:" + the service's key.
    public static let musicPrefix = "m:"

    public struct MusicService: Equatable {
        public let key: String
        public let name: String

        public init(key: String, name: String) {
            self.key = key
            self.name = name
        }

        public var token: String {
            return AlkuGramTabBar.musicPrefix + self.key
        }
    }

    /// The music services plugins have registered now (main queue). A tab of a service that is not registered (its
    /// plugin is off, or not loaded yet) stays in the settings but is not on the bar.
    public static var musicServices: [MusicService] = [] {
        didSet {
            if oldValue != self.musicServices {
                NotificationCenter.default.post(name: self.musicServicesDidChange, object: nil)
            }
        }
    }
    public static let musicServicesDidChange = Notification.Name("AlkuGramTabBarMusicServicesDidChange")

    public static func musicService(token: String) -> MusicService? {
        guard token.hasPrefix(self.musicPrefix) else {
            return nil
        }
        let key = String(token.dropFirst(self.musicPrefix.count))
        return self.musicServices.first(where: { $0.key == key })
    }

    public static func barItems(settings: AlkuGramSettings) -> [String] {
        let source: [String]
        if settings.tabBarItemsConfigured {
            source = settings.tabBarItems
        } else {
            var items = [self.chats]
            if self.fallbackContacts {
                items.append(self.contacts)
            }
            if self.fallbackCalls {
                items.append(self.calls)
            }
            if self.fallbackNews {
                items.append(self.news)
            }
            items.append(self.settings)
            source = items
        }
        return self.normalize(source.filter { !$0.hasPrefix(self.musicPrefix) || self.musicService(token: $0) != nil })
    }

    public static func optionalCount(_ items: [String]) -> Int {
        return items.filter { $0 != self.chats && $0 != self.settings }.count
    }

    public static func normalize(_ items: [String]) -> [String] {
        var result: [String] = []
        for item in items {
            if result.count >= self.slotLimit {
                break
            }
            if result.contains(item) {
                continue
            }
            if item == self.chats || item == self.settings || item == self.calls || item == self.contacts || item == self.news {
                result.append(item)
            } else if item.hasPrefix("p:"), let value = Int64(item.dropFirst(2)), value != 0 {
                result.append("p:\(value)")
            } else if item.hasPrefix(self.musicPrefix), item.count > self.musicPrefix.count {
                result.append(item)
            }
        }
        if !result.contains(self.chats) {
            if result.count >= self.slotLimit, let index = result.lastIndex(where: { $0 != self.settings }) {
                result.remove(at: index)
            }
            result.insert(self.chats, at: 0)
        }
        if !result.contains(self.settings) {
            if result.count >= self.slotLimit, let index = result.lastIndex(where: { $0 != self.chats && $0 != self.settings }) {
                result.remove(at: index)
            }
            result.append(self.settings)
        }
        while result.count > self.slotLimit {
            if let index = result.lastIndex(where: { $0 != self.chats && $0 != self.settings }) {
                result.remove(at: index)
            } else {
                break
            }
        }
        return result
    }
}

/// AlkuGram UI language for strings that are not in Telegram's own localization.
/// Russian stays the default; English, Simplified Chinese and Arabic switch with Settings ▸ Language.
public enum AlkuGramUILanguage: String {
    case ru
    case en
    case zh
    case ar
}

public func alkuGramUILanguage(for code: String) -> AlkuGramUILanguage {
    let value = code.lowercased()
    if value.hasPrefix("zh") {
        return .zh
    }
    if value.hasPrefix("ar") {
        return .ar
    }
    if value.hasPrefix("en") {
        return .en
    }
    return .ru
}

private let alkuGramUILanguageStorage = Atomic<AlkuGramUILanguage>(value: alkuGramUILanguage(for: Locale.preferredLanguages.first ?? "ru"))

/// AlkuGram: called when the app language changes.
public func alkuGramSetLanguageCode(_ code: String) {
    let _ = alkuGramUILanguageStorage.swap(alkuGramUILanguage(for: code))
}

public var alkuGramLanguage: AlkuGramUILanguage {
    return alkuGramUILanguageStorage.with { $0 }
}

public var alkuGramIsEnglish: Bool {
    return alkuGramLanguage == .en
}

public var alkuGramLocaleIdentifier: String {
    switch alkuGramLanguage {
    case .en:
        return "en_US"
    case .zh:
        return "zh_Hans"
    case .ar:
        return "ar"
    case .ru:
        return "ru_RU"
    }
}

/// AlkuGram: Russian, English, Simplified Chinese, Arabic.
public func alkuL(_ ru: String, _ en: String, _ zh: String, _ ar: String) -> String {
    switch alkuGramLanguage {
    case .en:
        return en
    case .zh:
        return zh
    case .ar:
        return ar
    case .ru:
        return ru
    }
}

/// Two-string fallback. Prefer the four-language `alkuL`. Chinese and Arabic use the English text.
public func alkuL(_ ru: String, _ en: String) -> String {
    switch alkuGramLanguage {
    case .en, .zh, .ar:
        return en
    case .ru:
        return ru
    }
}

/// AlkuGram: what a camera resolution setting means in pixels.
public func alkuGramCameraMaxDimensions(resolution: Int) -> (width: Int32, height: Int32) {
    switch resolution {
    case 0:
        return (3840, 2160)
    case 2:
        return (1280, 720)
    default:
        return (1920, 1080)
    }
}

/// AlkuGram: side of the recorded round video (pixels) and its bitrate (kbps). Telegram records 400px at 1 Mbps.
/// Round videos larger than 640x640 lose the round flag on the server and arrive as regular videos, so 640 is the cap.
public func alkuGramRoundVideoParameters(quality: Int) -> (side: Int32, bitrateKbps: Int) {
    switch quality {
    case 0:
        return (400, 1000)
    case 2:
        return (640, 4000)
    default:
        return (512, 2000)
    }
}

/// AlkuGram: longest round video for a quality. The server turns round videos into regular ones when the file
/// is much bigger than Telegram's own (60 s at 1 Mbps + 64 kbps audio, ~8 MB), so higher bitrates get shorter
/// limits, with a 10% margin since the encoder's average bitrate isn't exact.
/// The longest a long round video records (`longRoundVideos`): it is kept whole on the device until it is sent.
public let alkuGramLongRoundVideoLimit: Double = 30.0 * 60.0

/// How long each round video a long recording is cut into lasts: the round video limit for this quality, less a second.
public func alkuGramRoundVideoChunkDuration(quality: Int) -> Double {
    return max(10.0, floor(alkuGramRoundVideoMaxDuration(quality: quality)) - 1.0)
}

public func alkuGramRoundVideoMaxDuration(quality: Int) -> Double {
    let bitrate = Double(alkuGramRoundVideoParameters(quality: quality).bitrateKbps + 64)
    if quality == 0 {
        return 60.0
    }
    let budget = 60.0 * (1000.0 + 64.0) * 0.9
    return min(60.0, floor(budget / bitrate))
}

public final class AlkuGramSettingsStore {
    public static let shared = AlkuGramSettingsStore()

    private enum Key: String, CaseIterable {
        case spyMode = "alkugram.spyMode"
        case askSpyStories = "alkugram.askSpyStories"
        case ghostMode = "alkugram.ghostMode"
        case alwaysOnline = "alkugram.alwaysOnline"
        case unreadCountOnAvatars = "alkugram.unreadCountOnAvatars"
        case showSecondsInTime = "alkugram.showSecondsInTime"
        case showDeletedMark = "alkugram.showDeletedMark"
        case dimDeletedMessages = "alkugram.dimDeletedMessages"
        case showEditedMark = "alkugram.showEditedMark"
        case showEditHistory = "alkugram.showEditHistory"
        case smartEditHistory = "alkugram.smartEditHistory"
        case hideGroupAvatars = "alkugram.hideGroupAvatars"
        case chatAvatarStories = "alkugram.chatAvatarStories"
        case chatAvatarStoriesOpen = "alkugram.chatAvatarStoriesOpen"
        case hideStories = "alkugram.hideStories"
        case buttonContextMenu = "alkugram.buttonContextMenu"
        case hideAds = "alkugram.hideAds"
        case islandStyle = "alkugram.islandStyle"
        case islandCaption = "alkugram.islandCaption"
        case keepAliveInBackground = "alkugram.keepAliveInBackground"
        case hideWallet = "alkugram.hideWallet"
        case tripleTapEnabled = "alkugram.tripleTapEnabled"
        case tripleTapReactions = "alkugram.tripleTapReactions"
        case mentionInlineBotsLimit = "alkugram.mentionInlineBotsLimit"
        case trackBotMessages = "alkugram.trackBotMessages"
        case larpOfficialBadge = "alkugram.larpOfficialBadge"
        case larpBotBadgeFileId = "alkugram.larpBotBadgeFileId"
        case larpBotBadgeOrganization = "alkugram.larpBotBadgeOrganization"
        case larpPhoneMode = "alkugram.larpPhoneMode"
        case larpPhone = "alkugram.larpPhone"
        case backgroundActivityEnabled = "alkugram.backgroundActivityEnabled"
        case liveActivityEnabled = "alkugram.liveActivityEnabled"
        case liveActivityAlways = "alkugram.liveActivityAlways"
        case liveActivityUploads = "alkugram.liveActivityUploads"
        case liveActivityChatActivity = "alkugram.liveActivityChatActivity"
        case liveActivityToggles = "alkugram.liveActivityToggles"
        case liveActivityConnection = "alkugram.liveActivityConnection"
        case liveActivityUnread = "alkugram.liveActivityUnread"
        case liveActivityDownloads = "alkugram.liveActivityDownloads"
        case liveActivityMessages = "alkugram.liveActivityMessages"
        case repeatSendCount = "alkugram.repeatSendCount"
        case repeatSendIntervalMs = "alkugram.repeatSendIntervalMs"
        case repeatSendIntervalInMs = "alkugram.repeatSendIntervalInMs"
        case cameraBackResolution = "alkugram.cameraBackResolution"
        case cameraBackFps = "alkugram.cameraBackFps"
        case cameraFrontResolution = "alkugram.cameraFrontResolution"
        case cameraFrontFps = "alkugram.cameraFrontFps"
        case roundVideoUltraWide = "alkugram.roundVideoUltraWide"
        case roundVideoQuality = "alkugram.roundVideoQuality"
        case roundVideoStartBack = "alkugram.roundVideoStartBack"
        case hideExpiredSubscriptions = "alkugram.hideExpiredSubscriptions"
        case showViewsGain = "alkugram.showViewsGain"
        case showMessageIds = "alkugram.showMessageIds"
        case voiceAsText = "alkugram.voiceAsText"
        case shareRegistrationDates = "alkugram.shareRegistrationDates"
        case showAlkuGramPresence = "alkugram.showAlkuGramPresence"
        case ignoreCopyProtection = "alkugram.ignoreCopyProtection"
        case deleteUnreadAfter = "alkugram.deleteUnreadAfter"
        case backgroundLimitMinutes = "alkugram.backgroundLimitMinutes"
        case longTextMode = "alkugram.longTextMode"
        case massBlockSkipContacts = "alkugram.massBlockSkipContacts"
        case massBlockSkipAdmins = "alkugram.massBlockSkipAdmins"
        case massBlockSkipBots = "alkugram.massBlockSkipBots"
        case unreadButtonMode = "alkugram.unreadButtonMode"
        case explorer = "alkugram.explorer"
        case showNumberOwnerWallet = "alkugram.showNumberOwnerWallet"
        case giftMarketPrices = "alkugram.giftMarketPrices"
        case transferSpeed = "alkugram.transferSpeed"
        case tabBarItems = "alkugram.tabBarItems"
        case hideTabBarSearch = "alkugram.hideTabBarSearch"
        case disableBotWidgets = "alkugram.disableBotWidgets"
        case localTranslation = "alkugram.localTranslation"
        case hideNewsAds = "alkugram.hideNewsAds"
        case hideAllChatsFolder = "alkugram.hideAllChatsFolder"
        case offlineInBackground = "alkugram.offlineInBackground"
        case longRoundVideos = "alkugram.longRoundVideos"
    }

    private let defaults = UserDefaults.standard
    /// What the user chose (and what is stored).
    private let cached: Atomic<AlkuGramSettings>
    /// `cached` with plugins' temporary overrides on top: what the app reads.
    private let effective: Atomic<AlkuGramSettings>
    private let overrides = Atomic<[String: Any]>(value: [:])
    private let valuePromise: ValuePromise<AlkuGramSettings>

    private init() {
        self.defaults.register(defaults: [
            Key.unreadCountOnAvatars.rawValue: true,
            Key.showSecondsInTime.rawValue: true,
            Key.showDeletedMark.rawValue: true,
            Key.dimDeletedMessages.rawValue: true,
            Key.showEditedMark.rawValue: true,
            Key.showEditHistory.rawValue: true,
            Key.buttonContextMenu.rawValue: true,
            Key.askSpyStories.rawValue: true,
            Key.chatAvatarStories.rawValue: true,
            Key.chatAvatarStoriesOpen.rawValue: true,
            Key.shareRegistrationDates.rawValue: true,
            Key.hideAds.rawValue: true,
            Key.hideNewsAds.rawValue: true,
            Key.offlineInBackground.rawValue: true,
            Key.longRoundVideos.rawValue: true,
            Key.islandStyle.rawValue: 1,
            Key.keepAliveInBackground.rawValue: false,
            Key.hideWallet.rawValue: true,
            Key.tripleTapEnabled.rawValue: true,
            Key.tripleTapReactions.rawValue: ["b:👍", "b:❤", "b:🔥"],
            Key.mentionInlineBotsLimit.rawValue: 3,
            Key.backgroundActivityEnabled.rawValue: true,
            Key.liveActivityEnabled.rawValue: true,
            Key.liveActivityUploads.rawValue: true,
            Key.liveActivityChatActivity.rawValue: true,
            Key.liveActivityToggles.rawValue: true,
            Key.liveActivityConnection.rawValue: true,
            Key.liveActivityUnread.rawValue: true,
            Key.liveActivityDownloads.rawValue: true,
            Key.liveActivityMessages.rawValue: true,
            // Island messages keep the app awake in the background; "always" kept phones warm and draining.
            Key.backgroundLimitMinutes.rawValue: 15,
            Key.repeatSendCount.rawValue: 5,
            Key.repeatSendIntervalMs.rawValue: 1000,
            Key.cameraBackResolution.rawValue: 1,
            Key.cameraBackFps.rawValue: 30,
            Key.cameraFrontResolution.rawValue: 1,
            Key.cameraFrontFps.rawValue: 30,
            Key.roundVideoQuality.rawValue: 1,
            Key.hideExpiredSubscriptions.rawValue: true,
            Key.showViewsGain.rawValue: true,
            Key.ignoreCopyProtection.rawValue: true,
            Key.massBlockSkipContacts.rawValue: true,
            Key.massBlockSkipAdmins.rawValue: true,
            Key.massBlockSkipBots.rawValue: true,
            Key.showAlkuGramPresence.rawValue: true,
            Key.transferSpeed.rawValue: 1
        ])
        // Every settings save writes all keys, so the old "never stop" default (0) is stored for nearly everyone.
        // Move it to 15 minutes once; choosing "always" again afterwards is kept.
        let limitMigrationKey = "alkugram.backgroundLimitMigrated.v1"
        if !self.defaults.bool(forKey: limitMigrationKey) {
            if self.defaults.object(forKey: Key.backgroundLimitMinutes.rawValue) != nil && self.defaults.integer(forKey: Key.backgroundLimitMinutes.rawValue) == 0 {
                self.defaults.set(15, forKey: Key.backgroundLimitMinutes.rawValue)
            }
            self.defaults.set(true, forKey: limitMigrationKey)
        }
        let initial = AlkuGramSettingsStore.read(self.defaults)
        alkuGramIgnoreCopyProtection = initial.ignoreCopyProtection
        self.cached = Atomic(value: initial)
        self.effective = Atomic(value: initial)
        self.valuePromise = ValuePromise(initial, ignoreRepeated: true)
    }

    private static func read(_ defaults: UserDefaults) -> AlkuGramSettings {
        func bool(_ key: Key) -> Bool {
            return defaults.bool(forKey: key.rawValue)
        }
        func int(_ key: Key) -> Int {
            return defaults.integer(forKey: key.rawValue)
        }
        return AlkuGramSettings(
            spyMode: bool(.spyMode),
            askSpyStories: bool(.askSpyStories),
            ghostMode: bool(.ghostMode),
            alwaysOnline: bool(.alwaysOnline),
            unreadCountOnAvatars: bool(.unreadCountOnAvatars),
            showSecondsInTime: bool(.showSecondsInTime),
            showDeletedMark: bool(.showDeletedMark),
            dimDeletedMessages: bool(.dimDeletedMessages),
            showEditedMark: bool(.showEditedMark),
            showEditHistory: bool(.showEditHistory),
            smartEditHistory: bool(.smartEditHistory),
            hideGroupAvatars: bool(.hideGroupAvatars),
            chatAvatarStories: bool(.chatAvatarStories),
            chatAvatarStoriesOpen: bool(.chatAvatarStoriesOpen),
            hideStories: bool(.hideStories),
            buttonContextMenu: bool(.buttonContextMenu),
            hideAds: bool(.hideAds),
            islandStyle: int(.islandStyle),
            islandCaption: bool(.islandCaption),
            keepAliveInBackground: bool(.keepAliveInBackground),
            hideWallet: bool(.hideWallet),
            tripleTapEnabled: bool(.tripleTapEnabled),
            tripleTapReactions: defaults.stringArray(forKey: Key.tripleTapReactions.rawValue) ?? [],
            mentionInlineBotsLimit: int(.mentionInlineBotsLimit),
            trackBotMessages: bool(.trackBotMessages),
            larpOfficialBadge: bool(.larpOfficialBadge),
            larpBotBadgeFileId: (defaults.object(forKey: Key.larpBotBadgeFileId.rawValue) as? NSNumber)?.int64Value ?? 0,
            larpBotBadgeOrganization: defaults.string(forKey: Key.larpBotBadgeOrganization.rawValue) ?? "",
            larpPhoneMode: int(.larpPhoneMode),
            larpPhone: defaults.string(forKey: Key.larpPhone.rawValue) ?? "",
            backgroundActivityEnabled: bool(.backgroundActivityEnabled),
            liveActivityEnabled: bool(.liveActivityEnabled),
            liveActivityAlways: bool(.liveActivityAlways),
            liveActivityUploads: bool(.liveActivityUploads),
            liveActivityChatActivity: bool(.liveActivityChatActivity),
            liveActivityToggles: bool(.liveActivityToggles),
            liveActivityConnection: bool(.liveActivityConnection),
            liveActivityUnread: bool(.liveActivityUnread),
            liveActivityDownloads: bool(.liveActivityDownloads),
            liveActivityMessages: bool(.liveActivityMessages),
            repeatSendCount: int(.repeatSendCount),
            repeatSendIntervalMs: int(.repeatSendIntervalMs),
            repeatSendIntervalInMs: bool(.repeatSendIntervalInMs),
            cameraBackResolution: int(.cameraBackResolution),
            cameraBackFps: int(.cameraBackFps),
            cameraFrontResolution: int(.cameraFrontResolution),
            cameraFrontFps: int(.cameraFrontFps),
            roundVideoUltraWide: bool(.roundVideoUltraWide),
            roundVideoQuality: int(.roundVideoQuality),
            roundVideoStartBack: bool(.roundVideoStartBack),
            hideExpiredSubscriptions: bool(.hideExpiredSubscriptions),
            showViewsGain: bool(.showViewsGain),
            showMessageIds: bool(.showMessageIds),
            voiceAsText: bool(.voiceAsText),
            shareRegistrationDates: bool(.shareRegistrationDates),
            ignoreCopyProtection: bool(.ignoreCopyProtection),
            deleteUnreadAfter: int(.deleteUnreadAfter),
            backgroundLimitMinutes: int(.backgroundLimitMinutes),
            longTextMode: int(.longTextMode),
            massBlockSkipContacts: bool(.massBlockSkipContacts),
            massBlockSkipAdmins: bool(.massBlockSkipAdmins),
            massBlockSkipBots: bool(.massBlockSkipBots),
            unreadButtonMode: int(.unreadButtonMode),
            showAlkuGramPresence: bool(.showAlkuGramPresence),
            explorer: int(.explorer),
            showNumberOwnerWallet: bool(.showNumberOwnerWallet),
            giftMarketPrices: bool(.giftMarketPrices),
            transferSpeed: int(.transferSpeed),
            tabBarItems: (defaults.string(forKey: Key.tabBarItems.rawValue) ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty },
            tabBarItemsConfigured: defaults.object(forKey: Key.tabBarItems.rawValue) != nil,
            hideTabBarSearch: bool(.hideTabBarSearch),
            disableBotWidgets: bool(.disableBotWidgets),
            localTranslation: bool(.localTranslation),
            hideNewsAds: bool(.hideNewsAds),
            hideAllChatsFolder: bool(.hideAllChatsFolder),
            offlineInBackground: bool(.offlineInBackground),
            longRoundVideos: bool(.longRoundVideos)
        )
    }

    /// Cached in memory: safe to read from message layout on any thread.
    public var current: AlkuGramSettings {
        return self.effective.with { $0 }
    }

    /// What the user chose, without plugins' overrides: the settings screens edit this.
    public var stored: AlkuGramSettings {
        return self.cached.with { $0 }
    }

    /// Interface options a plugin may change for as long as it is loaded (`alkugram_ui.set_options`). Never stored:
    /// unloading the plugin, or relaunching, brings back the user's own values.
    public static let pluginOverridableKeys: [String] = ["hide_stories", "hide_group_avatars", "unread_count_on_avatars", "show_seconds", "show_message_ids", "show_deleted_mark", "dim_deleted", "show_edited_mark", "hide_tab_bar_search", "hide_wallet", "island_style", "island_caption", "tab_bar_items", "unread_button_mode", "disable_bot_widgets", "long_text_mode"]

    public func setPluginOverrides(_ values: [String: Any]) {
        let _ = self.overrides.swap(values)
        self.publish(self.cached.with { $0 })
    }

    private func publish(_ stored: AlkuGramSettings) {
        let overrides = self.overrides.with { $0 }
        var value = stored
        func bool(_ key: String, _ apply: (inout AlkuGramSettings, Bool) -> Void) {
            if let raw = overrides[key] {
                if let flag = raw as? Bool {
                    apply(&value, flag)
                } else if let number = raw as? NSNumber {
                    apply(&value, number.boolValue)
                }
            }
        }
        func int(_ key: String, _ apply: (inout AlkuGramSettings, Int) -> Void) {
            if let number = overrides[key] as? NSNumber {
                apply(&value, number.intValue)
            }
        }
        bool("hide_stories") { $0.hideStories = $1 }
        bool("hide_group_avatars") { $0.hideGroupAvatars = $1 }
        bool("unread_count_on_avatars") { $0.unreadCountOnAvatars = $1 }
        bool("show_seconds") { $0.showSecondsInTime = $1 }
        bool("show_message_ids") { $0.showMessageIds = $1 }
        bool("show_deleted_mark") { $0.showDeletedMark = $1 }
        bool("dim_deleted") { $0.dimDeletedMessages = $1 }
        bool("show_edited_mark") { $0.showEditedMark = $1 }
        bool("hide_tab_bar_search") { $0.hideTabBarSearch = $1 }
        bool("hide_wallet") { $0.hideWallet = $1 }
        bool("island_caption") { $0.islandCaption = $1 }
        bool("disable_bot_widgets") { $0.disableBotWidgets = $1 }
        int("island_style") { $0.islandStyle = $1 }
        int("unread_button_mode") { $0.unreadButtonMode = $1 }
        int("long_text_mode") { $0.longTextMode = $1 }
        if let items = overrides["tab_bar_items"] as? [String] {
            let normalized = AlkuGramTabBar.normalize(items)
            if !normalized.isEmpty {
                value.tabBarItems = normalized
                value.tabBarItemsConfigured = true
            }
        }
        let _ = self.effective.swap(value)
        self.valuePromise.set(value)
    }

    public var settings: Signal<AlkuGramSettings, NoError> {
        return self.valuePromise.get()
    }

    /// App Store builds: features App Review rejects are forced off — keeping the app alive in the background with
    /// silent audio (2.5.4) and the visual-only "official" badges and phone number on the own profile (LARP).
    /// Set from the app delegate before the first screen; setting it re-applies the restriction to the stored values.
    public static var isAppStoreBuild: Bool = false {
        didSet {
            if isAppStoreBuild {
                AlkuGramSettingsStore.shared.update { $0 }
            }
        }
    }
    
    private static func appStoreRestricted(_ settings: AlkuGramSettings) -> AlkuGramSettings {
        guard isAppStoreBuild else {
            return settings
        }
        var settings = settings
        settings.keepAliveInBackground = false
        settings.larpOfficialBadge = false
        settings.larpBotBadgeFileId = 0
        settings.larpPhoneMode = 0
        return settings
    }
    
    public func update(_ f: (AlkuGramSettings) -> AlkuGramSettings) {
        let updated = AlkuGramSettingsStore.appStoreRestricted(f(self.cached.with { $0 }))
        let _ = self.cached.swap(updated)
        let defaults = self.defaults
        defaults.set(updated.spyMode, forKey: Key.spyMode.rawValue)
        defaults.set(updated.askSpyStories, forKey: Key.askSpyStories.rawValue)
        defaults.set(updated.ghostMode, forKey: Key.ghostMode.rawValue)
        defaults.set(updated.alwaysOnline, forKey: Key.alwaysOnline.rawValue)
        defaults.set(updated.unreadCountOnAvatars, forKey: Key.unreadCountOnAvatars.rawValue)
        defaults.set(updated.showSecondsInTime, forKey: Key.showSecondsInTime.rawValue)
        defaults.set(updated.showDeletedMark, forKey: Key.showDeletedMark.rawValue)
        defaults.set(updated.dimDeletedMessages, forKey: Key.dimDeletedMessages.rawValue)
        defaults.set(updated.showEditedMark, forKey: Key.showEditedMark.rawValue)
        defaults.set(updated.showEditHistory, forKey: Key.showEditHistory.rawValue)
        defaults.set(updated.smartEditHistory, forKey: Key.smartEditHistory.rawValue)
        defaults.set(updated.hideGroupAvatars, forKey: Key.hideGroupAvatars.rawValue)
        defaults.set(updated.chatAvatarStories, forKey: Key.chatAvatarStories.rawValue)
        defaults.set(updated.chatAvatarStoriesOpen, forKey: Key.chatAvatarStoriesOpen.rawValue)
        defaults.set(updated.hideStories, forKey: Key.hideStories.rawValue)
        defaults.set(updated.buttonContextMenu, forKey: Key.buttonContextMenu.rawValue)
        defaults.set(updated.hideAds, forKey: Key.hideAds.rawValue)
        defaults.set(updated.islandStyle, forKey: Key.islandStyle.rawValue)
        defaults.set(updated.islandCaption, forKey: Key.islandCaption.rawValue)
        defaults.set(updated.keepAliveInBackground, forKey: Key.keepAliveInBackground.rawValue)
        defaults.set(updated.hideWallet, forKey: Key.hideWallet.rawValue)
        defaults.set(updated.tripleTapEnabled, forKey: Key.tripleTapEnabled.rawValue)
        defaults.set(updated.tripleTapReactions, forKey: Key.tripleTapReactions.rawValue)
        defaults.set(updated.mentionInlineBotsLimit, forKey: Key.mentionInlineBotsLimit.rawValue)
        defaults.set(updated.trackBotMessages, forKey: Key.trackBotMessages.rawValue)
        defaults.set(updated.larpOfficialBadge, forKey: Key.larpOfficialBadge.rawValue)
        defaults.set(NSNumber(value: updated.larpBotBadgeFileId), forKey: Key.larpBotBadgeFileId.rawValue)
        defaults.set(updated.larpBotBadgeOrganization, forKey: Key.larpBotBadgeOrganization.rawValue)
        defaults.set(updated.larpPhoneMode, forKey: Key.larpPhoneMode.rawValue)
        defaults.set(updated.larpPhone, forKey: Key.larpPhone.rawValue)
        defaults.set(updated.backgroundActivityEnabled, forKey: Key.backgroundActivityEnabled.rawValue)
        defaults.set(updated.liveActivityEnabled, forKey: Key.liveActivityEnabled.rawValue)
        defaults.set(updated.liveActivityAlways, forKey: Key.liveActivityAlways.rawValue)
        defaults.set(updated.liveActivityUploads, forKey: Key.liveActivityUploads.rawValue)
        defaults.set(updated.liveActivityChatActivity, forKey: Key.liveActivityChatActivity.rawValue)
        defaults.set(updated.liveActivityToggles, forKey: Key.liveActivityToggles.rawValue)
        defaults.set(updated.liveActivityConnection, forKey: Key.liveActivityConnection.rawValue)
        defaults.set(updated.liveActivityUnread, forKey: Key.liveActivityUnread.rawValue)
        defaults.set(updated.liveActivityDownloads, forKey: Key.liveActivityDownloads.rawValue)
        defaults.set(updated.liveActivityMessages, forKey: Key.liveActivityMessages.rawValue)
        defaults.set(updated.repeatSendCount, forKey: Key.repeatSendCount.rawValue)
        defaults.set(updated.repeatSendIntervalMs, forKey: Key.repeatSendIntervalMs.rawValue)
        defaults.set(updated.repeatSendIntervalInMs, forKey: Key.repeatSendIntervalInMs.rawValue)
        defaults.set(updated.cameraBackResolution, forKey: Key.cameraBackResolution.rawValue)
        defaults.set(updated.cameraBackFps, forKey: Key.cameraBackFps.rawValue)
        defaults.set(updated.cameraFrontResolution, forKey: Key.cameraFrontResolution.rawValue)
        defaults.set(updated.cameraFrontFps, forKey: Key.cameraFrontFps.rawValue)
        defaults.set(updated.roundVideoUltraWide, forKey: Key.roundVideoUltraWide.rawValue)
        defaults.set(updated.roundVideoQuality, forKey: Key.roundVideoQuality.rawValue)
        defaults.set(updated.roundVideoStartBack, forKey: Key.roundVideoStartBack.rawValue)
        defaults.set(updated.hideExpiredSubscriptions, forKey: Key.hideExpiredSubscriptions.rawValue)
        defaults.set(updated.showViewsGain, forKey: Key.showViewsGain.rawValue)
        defaults.set(updated.showMessageIds, forKey: Key.showMessageIds.rawValue)
        defaults.set(updated.voiceAsText, forKey: Key.voiceAsText.rawValue)
        defaults.set(updated.shareRegistrationDates, forKey: Key.shareRegistrationDates.rawValue)
        defaults.set(updated.ignoreCopyProtection, forKey: Key.ignoreCopyProtection.rawValue)
        defaults.set(updated.deleteUnreadAfter, forKey: Key.deleteUnreadAfter.rawValue)
        defaults.set(updated.backgroundLimitMinutes, forKey: Key.backgroundLimitMinutes.rawValue)
        defaults.set(updated.longTextMode, forKey: Key.longTextMode.rawValue)
        defaults.set(updated.massBlockSkipContacts, forKey: Key.massBlockSkipContacts.rawValue)
        defaults.set(updated.massBlockSkipAdmins, forKey: Key.massBlockSkipAdmins.rawValue)
        defaults.set(updated.massBlockSkipBots, forKey: Key.massBlockSkipBots.rawValue)
        defaults.set(updated.unreadButtonMode, forKey: Key.unreadButtonMode.rawValue)
        defaults.set(updated.showAlkuGramPresence, forKey: Key.showAlkuGramPresence.rawValue)
        defaults.set(updated.explorer, forKey: Key.explorer.rawValue)
        defaults.set(updated.showNumberOwnerWallet, forKey: Key.showNumberOwnerWallet.rawValue)
        defaults.set(updated.giftMarketPrices, forKey: Key.giftMarketPrices.rawValue)
        defaults.set(updated.transferSpeed, forKey: Key.transferSpeed.rawValue)
        if updated.tabBarItemsConfigured {
            defaults.set(updated.tabBarItems.joined(separator: ","), forKey: Key.tabBarItems.rawValue)
        } else {
            defaults.removeObject(forKey: Key.tabBarItems.rawValue)
        }
        defaults.set(updated.hideTabBarSearch, forKey: Key.hideTabBarSearch.rawValue)
        defaults.set(updated.disableBotWidgets, forKey: Key.disableBotWidgets.rawValue)
        defaults.set(updated.localTranslation, forKey: Key.localTranslation.rawValue)
        defaults.set(updated.hideNewsAds, forKey: Key.hideNewsAds.rawValue)
        defaults.set(updated.hideAllChatsFolder, forKey: Key.hideAllChatsFolder.rawValue)
        defaults.set(updated.offlineInBackground, forKey: Key.offlineInBackground.rawValue)
        defaults.set(updated.longRoundVideos, forKey: Key.longRoundVideos.rawValue)
        alkuGramIgnoreCopyProtection = updated.ignoreCopyProtection
        self.publish(updated)
    }
}

/// AlkuGram: reactions are stored as "b:<emoji>" (built-in), "c:<file id>" (custom emoji) or "s" (stars).
public func alkuGramEncodeReaction(_ reaction: MessageReaction.Reaction) -> String {
    switch reaction {
    case let .builtin(value):
        return "b:" + value
    case let .custom(fileId):
        return "c:\(fileId)"
    case .stars:
        return "s"
    }
}

public func alkuGramDecodeReaction(_ string: String) -> MessageReaction.Reaction? {
    if string == "s" {
        return .stars
    } else if string.hasPrefix("b:") {
        return .builtin(String(string.dropFirst(2)))
    } else if string.hasPrefix("c:"), let fileId = Int64(string.dropFirst(2)) {
        return .custom(fileId)
    }
    return nil
}


private let alkuGramBulkTaskCounter = Atomic<Int>(value: 0)
/// AlkuGram: number of running bulk jobs (mass block, join requests). The app stays awake in the background while > 0.
public let alkuGramBulkTasksRunning = ValuePromise<Int>(0, ignoreRepeated: true)

public func alkuGramBulkTaskBegan() {
    alkuGramBulkTasksRunning.set(alkuGramBulkTaskCounter.modify { $0 + 1 })
}

public func alkuGramBulkTaskEnded() {
    alkuGramBulkTasksRunning.set(alkuGramBulkTaskCounter.modify { max(0, $0 - 1) })
}
