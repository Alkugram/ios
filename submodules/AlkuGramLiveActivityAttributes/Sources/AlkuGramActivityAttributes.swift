import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// AlkuGram: data shared between the app (which starts and updates the Live Activity) and the
/// Live Activity widget extension (which draws it in the Dynamic Island and on the lock screen).
public struct AlkuGramActivityTransfer: Codable, Hashable {
    public var count: Int
    /// 0...1
    public var progress: Double
    public var bytesPerSecond: Int64?
    public var secondsLeft: Int?

    public init(count: Int, progress: Double, bytesPerSecond: Int64?, secondsLeft: Int?) {
        self.count = count
        self.progress = progress
        self.bytesPerSecond = bytesPerSecond
        self.secondsLeft = secondsLeft
    }
}

#if !ALKUGRAM_APPSTORE
public struct AlkuGramActivityChat: Codable, Hashable {
    /// "печатает…", "выбирает стикер…"
    public var text: String
    public var chatTitle: String
    public var since: Date
    /// More than one chat has a kept-alive activity.
    public var additionalCount: Int

    public init(text: String, chatTitle: String, since: Date, additionalCount: Int) {
        self.text = text
        self.chatTitle = chatTitle
        self.since = since
        self.additionalCount = additionalCount
    }
}
#endif

/// The latest incoming message, shown while the app is in the background (a stand-in for push notifications).
public struct AlkuGramActivityMessage: Codable, Hashable {
    public var title: String
    public var text: String
    public var peerId: Int64
    public var namespace: Int32
    public var id: Int32
    public var date: Date
    /// New messages since the app was last opened.
    public var count: Int

    public init(title: String, text: String, peerId: Int64, namespace: Int32, id: Int32, date: Date, count: Int) {
        self.title = title
        self.text = text
        self.peerId = peerId
        self.namespace = namespace
        self.id = id
        self.date = date
        self.count = count
    }

    public var url: URL {
        return URL(string: "tg://alkugram/\(AlkuGramActivityLink.openMessage.rawValue)?peer=\(self.peerId)&ns=\(self.namespace)&id=\(self.id)")!
    }
}

public struct AlkuGramActivityContentState: Codable, Hashable {
    public var uploads: AlkuGramActivityTransfer?
    public var downloads: AlkuGramActivityTransfer?
    #if !ALKUGRAM_APPSTORE
    public var chatActivity: AlkuGramActivityChat?
    /// nil when the toggles block is hidden.
    public var spyMode: Bool?
    public var ghostMode: Bool?
    public var alwaysOnline: Bool?
    #endif
    /// nil when the connection block is hidden.
    public var connection: String?
    public var backgroundSince: Date?
    /// nil when the unread block is hidden.
    public var unreadCount: Int?
    /// App language: the widget runs in its own process and can't read it.
    public var isEnglish: Bool?
    /// `ru` / `en` / `zh` / `ar`. Missing on activities started by an older build.
    public var uiLanguage: String?
    /// Connection is established (the text itself is localized).
    public var isConnected: Bool?
    /// Latest incoming message (nil when the block is off or nothing new).
    public var message: AlkuGramActivityMessage?

    #if ALKUGRAM_APPSTORE
    public init(uploads: AlkuGramActivityTransfer?, downloads: AlkuGramActivityTransfer?, connection: String?, backgroundSince: Date?, unreadCount: Int?, isEnglish: Bool? = nil, isConnected: Bool? = nil, message: AlkuGramActivityMessage? = nil, uiLanguage: String? = nil) {
        self.uploads = uploads
        self.downloads = downloads
        self.connection = connection
        self.backgroundSince = backgroundSince
        self.unreadCount = unreadCount
        self.isEnglish = isEnglish
        self.isConnected = isConnected
        self.message = message
        self.uiLanguage = uiLanguage
    }
    #else
    public init(uploads: AlkuGramActivityTransfer?, downloads: AlkuGramActivityTransfer?, chatActivity: AlkuGramActivityChat?, spyMode: Bool?, ghostMode: Bool?, alwaysOnline: Bool?, connection: String?, backgroundSince: Date?, unreadCount: Int?, isEnglish: Bool? = nil, isConnected: Bool? = nil, message: AlkuGramActivityMessage? = nil, uiLanguage: String? = nil) {
        self.uploads = uploads
        self.downloads = downloads
        self.chatActivity = chatActivity
        self.spyMode = spyMode
        self.ghostMode = ghostMode
        self.alwaysOnline = alwaysOnline
        self.connection = connection
        self.backgroundSince = backgroundSince
        self.unreadCount = unreadCount
        self.isEnglish = isEnglish
        self.isConnected = isConnected
        self.message = message
        self.uiLanguage = uiLanguage
    }
    #endif

    private enum CodingKeys: String, CodingKey {
        #if ALKUGRAM_APPSTORE
        case uploads, downloads, connection, backgroundSince, unreadCount, isEnglish, isConnected, message, uiLanguage
        #else
        case uploads, downloads, chatActivity, spyMode, ghostMode, alwaysOnline, connection, backgroundSince, unreadCount, isEnglish, isConnected, message, uiLanguage
        #endif
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.uploads = try container.decodeIfPresent(AlkuGramActivityTransfer.self, forKey: .uploads)
        self.downloads = try container.decodeIfPresent(AlkuGramActivityTransfer.self, forKey: .downloads)
        #if !ALKUGRAM_APPSTORE
        self.chatActivity = try container.decodeIfPresent(AlkuGramActivityChat.self, forKey: .chatActivity)
        self.spyMode = try container.decodeIfPresent(Bool.self, forKey: .spyMode)
        self.ghostMode = try container.decodeIfPresent(Bool.self, forKey: .ghostMode)
        self.alwaysOnline = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnline)
        #endif
        self.connection = try container.decodeIfPresent(String.self, forKey: .connection)
        self.backgroundSince = try container.decodeIfPresent(Date.self, forKey: .backgroundSince)
        self.unreadCount = try container.decodeIfPresent(Int.self, forKey: .unreadCount)
        self.isEnglish = try container.decodeIfPresent(Bool.self, forKey: .isEnglish)
        self.isConnected = try container.decodeIfPresent(Bool.self, forKey: .isConnected)
        self.message = try container.decodeIfPresent(AlkuGramActivityMessage.self, forKey: .message)
        self.uiLanguage = try container.decodeIfPresent(String.self, forKey: .uiLanguage)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(self.uploads, forKey: .uploads)
        try container.encodeIfPresent(self.downloads, forKey: .downloads)
        #if !ALKUGRAM_APPSTORE
        try container.encodeIfPresent(self.chatActivity, forKey: .chatActivity)
        try container.encodeIfPresent(self.spyMode, forKey: .spyMode)
        try container.encodeIfPresent(self.ghostMode, forKey: .ghostMode)
        try container.encodeIfPresent(self.alwaysOnline, forKey: .alwaysOnline)
        #endif
        try container.encodeIfPresent(self.connection, forKey: .connection)
        try container.encodeIfPresent(self.backgroundSince, forKey: .backgroundSince)
        try container.encodeIfPresent(self.unreadCount, forKey: .unreadCount)
        try container.encodeIfPresent(self.isEnglish, forKey: .isEnglish)
        try container.encodeIfPresent(self.isConnected, forKey: .isConnected)
        try container.encodeIfPresent(self.message, forKey: .message)
        try container.encodeIfPresent(self.uiLanguage, forKey: .uiLanguage)
    }
}

/// Deep links used by the Live Activity buttons (handled by the app before Telegram's own URL handling).
public enum AlkuGramActivityLink: String {
    case open
    case cancelUploads = "cancel-uploads"
    #if !ALKUGRAM_APPSTORE
    case stopActivity = "stop-activity"
    case toggleSpy = "toggle-spy"
    case toggleGhost = "toggle-ghost"
    case toggleOnline = "toggle-online"
    #endif
    case openMessage = "open-message"

    public var url: URL {
        return URL(string: "tg://alkugram/\(self.rawValue)")!
    }

    public init?(url: URL) {
        guard url.scheme == "tg", url.host == "alkugram" else {
            return nil
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.init(rawValue: path)
    }
}

#if canImport(ActivityKit)
@available(iOS 16.1, *)
public struct AlkuGramActivityAttributes: ActivityAttributes {
    public typealias ContentState = AlkuGramActivityContentState

    public init() {
    }
}
#endif
