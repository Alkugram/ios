import Foundation
import UIKit
import UserNotifications
import Intents
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUIPreferences
import AccountContext
import FetchManagerImpl
import AlkuGramLiveActivityAttributes
#if canImport(ActivityKit)
import ActivityKit
#endif

/// AlkuGram: drives the Live Activity (Dynamic Island / lock screen): collects uploads, downloads, kept-alive
/// chat activities, quick toggles, connection state and unread count, starts the activity when there is
/// something to show, updates it, ends it, and handles the `tg://alkugram/…` links of its buttons.
final class AlkuGramLiveActivityController {
    static let shared = AlkuGramLiveActivityController()

    private struct Inputs {
        var context: AccountContext?
        var inForeground: Bool = true
        var settings: AlkuGramSettings = AlkuGramSettingsStore.shared.current
        var uploads: [EngineMessage.Id: (progress: Float, size: Int64)] = [:]
        var downloads: [(progress: Float, size: Int64)] = []
        #if !ALKUGRAM_APPSTORE
        var activities: [AlkuGramFakeActivityManager.Entry] = []
        var activityTitle: String = ""
        #endif
        var connection: ConnectionStatus?
        var unreadCount: Int = 0
        var message: AlkuGramActivityMessage?
    }

    private var inputs = Inputs()
    private var backgroundSince: Date?
    private var disposables = DisposableSet()
    private var contextDisposables = DisposableSet()
    private var currentContextId: AccountRecordId?
    private var updateTimer: SwiftSignalKit.Timer?
    private var lastState: AlkuGramActivityContentState?
    private var activityObject: AnyObject?
    /// Title and body of a new message to announce (expands the island / lights the lock screen).
    private var pendingAlert: (title: String, body: String)?

    private var uploadSample: (time: Double, bytes: Int64)?
    private var uploadSpeed: Double = 0.0
    private var downloadSample: (time: Double, bytes: Int64)?
    private var downloadSpeed: Double = 0.0

    private init() {
    }

    func setup(primaryContext: Signal<AccountContext?, NoError>, inForeground: Signal<Bool, NoError>) {
        guard #available(iOS 16.2, *) else {
            return
        }
        // Activities left over from a previous run are stale.
        for activity in Activity<AlkuGramActivityAttributes>.activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }

        self.disposables.add((inForeground |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else {
                return
            }
            self.inputs.inForeground = value
            if value {
                self.backgroundSince = nil
                // Opened the app: the messages were seen.
                self.inputs.message = nil
                self.pendingAlert = nil
            } else if self.backgroundSince == nil {
                self.backgroundSince = Date()
            }
            self.scheduleUpdate()
        }))
        self.disposables.add((AlkuGramSettingsStore.shared.settings |> deliverOnMainQueue).start(next: { [weak self] settings in
            if settings.liveActivityMessages {
                // Message banners are local notifications: make sure they are allowed.
                UNUserNotificationCenter.current().getNotificationSettings { notificationSettings in
                    if notificationSettings.authorizationStatus == .notDetermined {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge], completionHandler: { _, _ in })
                    }
                }
            }
            self?.inputs.settings = settings
            self?.scheduleUpdate()
        }))
        #if !ALKUGRAM_APPSTORE
        self.disposables.add((AlkuGramFakeActivityManager.shared.entries.get() |> deliverOnMainQueue).start(next: { [weak self] entries in
            self?.inputs.activities = entries
            self?.updateActivityTitle()
            self?.scheduleUpdate()
        }))
        #endif
        self.disposables.add((primaryContext |> deliverOnMainQueue).start(next: { [weak self] context in
            self?.attach(context: context)
        }))
    }

    private func attach(context: AccountContext?) {
        if context?.account.id == self.currentContextId {
            return
        }
        self.currentContextId = context?.account.id
        self.contextDisposables.dispose()
        self.contextDisposables = DisposableSet()
        self.inputs.context = context
        self.inputs.uploads = [:]
        self.inputs.downloads = []
        guard let context else {
            self.scheduleUpdate()
            return
        }

        // Uploads: progress per message, with file sizes for speed and remaining time.
        let uploads = context.account.pendingMessageManager.pendingMediaUploads
        |> mapToSignal { progressById -> Signal<[EngineMessage.Id: (progress: Float, size: Int64)], NoError> in
            if progressById.isEmpty {
                return .single([:])
            }
            let ids = Array(progressById.keys)
            return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Messages.Message.init)))
            |> map { messages -> [EngineMessage.Id: (progress: Float, size: Int64)] in
                var result: [EngineMessage.Id: (progress: Float, size: Int64)] = [:]
                for (id, progress) in progressById {
                    var size: Int64 = 0
                    if let message = messages[id] ?? nil {
                        for media in message.media {
                            if let file = media as? TelegramMediaFile {
                                size += file.size ?? 0
                            } else if let image = media as? TelegramMediaImage, let largest = image.representations.last {
                                size += largest.resource.size ?? 0
                            }
                        }
                    }
                    result[id] = (progress, size)
                }
                return result
            }
        }
        self.contextDisposables.add((uploads |> deliverOnMainQueue).start(next: { [weak self] uploads in
            self?.inputs.uploads = uploads
            self?.scheduleUpdate()
        }))

        // Downloads from chats (the Downloads list).
        if let fetchManager = context.fetchManager as? FetchManagerImpl {
            let postbox = context.account.postbox
            let downloads = fetchManager.entriesSummary
            |> mapToSignal { entries -> Signal<[(progress: Float, size: Int64)], NoError> in
                let active = entries.filter { !$0.isPaused }.prefix(12)
                if active.isEmpty {
                    return .single([])
                }
                return combineLatest(active.map { entry -> Signal<(progress: Float, size: Int64), NoError> in
                    let resource = entry.resourceReference.resource
                    return postbox.mediaBox.resourceStatus(resource)
                    |> map { status -> (progress: Float, size: Int64) in
                        let progress: Float
                        switch status {
                        case let .Fetching(_, value), let .Remote(value):
                            progress = value
                        case .Local:
                            progress = 1.0
                        default:
                            progress = 0.0
                        }
                        return (progress, resource.size ?? 0)
                    }
                })
                |> map { values in
                    return values.filter { $0.progress < 1.0 }
                }
            }
            self.contextDisposables.add((downloads |> deliverOnMainQueue).start(next: { [weak self] downloads in
                self?.inputs.downloads = downloads
                self?.scheduleUpdate()
            }))
        }

        self.contextDisposables.add((context.account.network.connectionStatus |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.inputs.connection = status
            self?.scheduleUpdate()
        }))
        self.contextDisposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TotalReadCounters()) |> deliverOnMainQueue).start(next: { [weak self] counters in
            self?.inputs.unreadCount = Int(counters.count(for: .filtered, in: .messages, with: .all))
            self?.scheduleUpdate()
        }))
        // New messages (already filtered by Telegram for muted chats) while the app is in the background.
        let accountPeerId = context.account.peerId
        self.contextDisposables.add((context.account.stateManager.notificationMessages |> deliverOnMainQueue).start(next: { [weak self] list in
            guard let self, !self.inputs.inForeground, self.inputs.settings.liveActivityMessages else {
                return
            }
            var latest: Message?
            var count = 0
            for (messages, _, notify, _) in list where notify {
                for message in messages where message.flags.contains(.Incoming) && message.author?.id != accountPeerId {
                    count += 1
                    if latest == nil || message.timestamp >= latest!.timestamp {
                        latest = message
                    }
                }
            }
            guard let message = latest else {
                return
            }
            let title = alkuGramNotificationTitle(message)
            let text = alkuGramNotificationText(message)
            let total = (self.inputs.message?.count ?? 0) + count
            self.inputs.message = AlkuGramActivityMessage(title: title, text: text, peerId: message.id.peerId.toInt64(), namespace: message.id.namespace, id: message.id.id, date: Date(timeIntervalSince1970: Double(message.timestamp)), count: total)
            self.scheduleUpdate()
            // A local notification banner: iOS doesn't reliably expand the island for updates made by the app
            // itself, and local notifications need neither push entitlements nor a paid developer account.
            // Sender avatar (from the local cache; skipped if it isn't there within a moment).
            let avatarPeer = message.author ?? message.peers[message.id.peerId]
            var avatarSignal: Signal<Data?, NoError> = .single(nil)
            if let representation = avatarPeer?.smallProfileImage {
                avatarSignal = context.account.postbox.mediaBox.resourceData(representation.resource)
                |> take(1)
                |> map { data -> Data? in
                    return data.complete ? (try? Data(contentsOf: URL(fileURLWithPath: data.path))) : nil
                }
                |> timeout(1.5, queue: Queue.mainQueue(), alternate: .single(nil))
            }
            let senderName = avatarPeer.flatMap { EnginePeer($0).compactDisplayTitle } ?? title
            let chatTitle = message.peers[message.id.peerId].flatMap { EnginePeer($0).compactDisplayTitle } ?? ""
            let isGroup = message.author.map { $0.id != message.id.peerId } ?? false
            let accountId = context.account.id
            // Builds that can receive pushes (signed with AlkuGram's team: Telegram pushes them directly with the
            // APNs certificate on my.telegram.org) already get a notification for this message; posting a local
            // one too showed every message twice. Sideloaded builds have no push entitlement and keep these.
            let _ = (avatarSignal |> deliverOnMainQueue).start(next: { avatarData in
                if UIApplication.shared.isRegisteredForRemoteNotifications {
                    return
                }
                alkuGramPostLocalNotification(accountId: accountId, message: message, title: title, text: text, senderName: senderName, senderId: avatarPeer?.id.toInt64() ?? 0, chatTitle: chatTitle, isGroup: isGroup, avatarData: avatarData)
            })
        }))
        #if !ALKUGRAM_APPSTORE
        self.updateActivityTitle()
        #endif
        self.scheduleUpdate()
    }

    #if !ALKUGRAM_APPSTORE
    private func updateActivityTitle() {
        guard let context = self.inputs.context, let first = self.inputs.activities.first else {
            self.inputs.activityTitle = ""
            return
        }
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: first.peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.inputs.activityTitle = peer?.compactDisplayTitle ?? ""
            self.scheduleUpdate()
        })
    }
    #endif

    private func scheduleUpdate() {
        if self.updateTimer != nil {
            return
        }
        // Coalesce bursts of changes; ActivityKit throttles frequent updates anyway. In the background without
        // transfers nothing is urgent (counters, connection state), so update rarely to save battery.
        let hasTransfers = !self.inputs.uploads.isEmpty || !self.inputs.downloads.isEmpty
        let delay: Double = (self.inputs.inForeground || hasTransfers) ? 1.0 : 30.0
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.updateTimer = nil
            self.update()
        }, queue: .mainQueue())
        self.updateTimer = timer
        timer.start()
    }

    private func transfer(_ items: [(progress: Float, size: Int64)], sample: inout (time: Double, bytes: Int64)?, speed: inout Double) -> AlkuGramActivityTransfer? {
        if items.isEmpty {
            sample = nil
            speed = 0.0
            return nil
        }
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        let done = items.reduce(Int64(0)) { $0 + Int64(Double($1.size) * Double($1.progress)) }
        let progress: Double
        if total > 0 {
            progress = Double(done) / Double(total)
        } else {
            progress = Double(items.reduce(Float(0.0)) { $0 + $1.progress }) / Double(items.count)
        }
        let now = CACurrentMediaTime()
        if let previous = sample, now > previous.time, done >= previous.bytes {
            let instant = Double(done - previous.bytes) / (now - previous.time)
            speed = speed == 0.0 ? instant : speed * 0.7 + instant * 0.3
        }
        sample = (now, done)
        var secondsLeft: Int?
        if speed > 1.0 && total > done {
            secondsLeft = Int(Double(total - done) / speed)
        }
        return AlkuGramActivityTransfer(count: items.count, progress: progress, bytesPerSecond: speed > 0.0 ? Int64(speed) : nil, secondsLeft: secondsLeft)
    }

    private func update() {
        guard #available(iOS 16.2, *) else {
            return
        }
        let settings = self.inputs.settings

        let uploads = self.transfer(Array(self.inputs.uploads.values), sample: &self.uploadSample, speed: &self.uploadSpeed)
        let downloads = self.transfer(self.inputs.downloads, sample: &self.downloadSample, speed: &self.downloadSpeed)
        #if ALKUGRAM_APPSTORE
        let hasWork = uploads != nil || downloads != nil
        #else
        var chatActivity: AlkuGramActivityChat?
        if let first = self.inputs.activities.first {
            chatActivity = AlkuGramActivityChat(text: first.activity.title + "…", chatTitle: self.inputs.activityTitle, since: first.since, additionalCount: self.inputs.activities.count - 1)
        }
        let hasWork = uploads != nil || downloads != nil || chatActivity != nil
        #endif

        var connection: String?
        if settings.liveActivityConnection, let status = self.inputs.connection {
            switch status {
            case .waitingForNetwork:
                connection = alkuL("Нет сети", "No Network", "无网络", "لا يوجد اتصال")
            case .connecting:
                connection = alkuL("Подключение", "Connecting", "正在连接", "جارٍ الاتصال")
            case .updating:
                connection = alkuL("Обновление", "Updating", "正在更新", "جارٍ التحديث")
            case .online:
                connection = alkuL("В сети", "Online", "在线", "متصل")
            }
        }

        #if ALKUGRAM_APPSTORE
        let state = AlkuGramActivityContentState(
            uploads: settings.liveActivityUploads ? uploads : nil,
            downloads: settings.liveActivityDownloads ? downloads : nil,
            connection: connection,
            backgroundSince: self.backgroundSince,
            unreadCount: settings.liveActivityUnread ? self.inputs.unreadCount : nil,
            isEnglish: alkuGramIsEnglish,
            isConnected: connection == alkuL("В сети", "Online", "在线", "متصل"),
            message: settings.liveActivityMessages ? self.inputs.message : nil,
            uiLanguage: alkuGramLanguage.rawValue
        )
        #else
        let state = AlkuGramActivityContentState(
            uploads: settings.liveActivityUploads ? uploads : nil,
            downloads: settings.liveActivityDownloads ? downloads : nil,
            chatActivity: settings.liveActivityChatActivity ? chatActivity : nil,
            spyMode: settings.liveActivityToggles ? settings.spyMode : nil,
            ghostMode: settings.liveActivityToggles ? settings.ghostMode : nil,
            alwaysOnline: settings.liveActivityToggles ? settings.alwaysOnline : nil,
            connection: connection,
            backgroundSince: self.backgroundSince,
            unreadCount: settings.liveActivityUnread ? self.inputs.unreadCount : nil,
            isEnglish: alkuGramIsEnglish,
            isConnected: connection == alkuL("В сети", "Online", "在线", "متصل"),
            message: settings.liveActivityMessages ? self.inputs.message : nil,
            uiLanguage: alkuGramLanguage.rawValue
        )
        #endif

        let shouldExist = self.inputs.context != nil && settings.backgroundActivityEnabled && settings.liveActivityEnabled && ActivityAuthorizationInfo().areActivitiesEnabled && (settings.liveActivityAlways || settings.liveActivityMessages || hasWork)

        if !shouldExist {
            if let activity = self.activityObject as? Activity<AlkuGramActivityAttributes> {
                self.activityObject = nil
                self.lastState = nil
                Task {
                    await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
                }
            }
            return
        }

        // Only one AlkuGram activity may be on screen. A stale one (its stale date passed while nothing changed in
        // the background) is still shown, so it is refreshed rather than replaced: requesting a new activity for it
        // used to stack another copy on the lock screen every time.
        let current = self.activityObject as? Activity<AlkuGramActivityAttributes>
        for other in Activity<AlkuGramActivityAttributes>.activities where other.id != current?.id {
            Task {
                await other.end(nil, dismissalPolicy: .immediate)
            }
        }
        if let activity = current, activity.activityState == .active || activity.activityState == .stale {
            if self.lastState != state || activity.activityState == .stale {
                self.lastState = state
                let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(15.0 * 60.0))
                if let alert = self.pendingAlert {
                    self.pendingAlert = nil
                    // The alert expands the island and lights up the lock screen, like a notification.
                    let configuration = AlertConfiguration(title: LocalizedStringResource(stringLiteral: alert.title), body: LocalizedStringResource(stringLiteral: alert.body), sound: .default)
                    Task {
                        await activity.update(content, alertConfiguration: configuration)
                    }
                } else {
                    Task {
                        await activity.update(content)
                    }
                }
            }
        } else {
            // Starting is only allowed while the app is in the foreground; in the background this fails and
            // is retried on the next change.
            do {
                let activity = try Activity.request(attributes: AlkuGramActivityAttributes(), content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(15.0 * 60.0)), pushType: nil)
                self.activityObject = activity
                self.lastState = state
            } catch let e {
                Logger.shared.log("AlkuGram", "Live Activity request failed: \(e)")
            }
        }
    }

    /// Handles `tg://alkugram/…` links from the Live Activity; returns true when the URL was consumed.
    func handle(url: URL) -> Bool {
        guard let link = AlkuGramActivityLink(url: url) else {
            return false
        }
        Queue.mainQueue().async {
            switch link {
            case .open:
                break
            case .cancelUploads:
                if let context = self.inputs.context, !self.inputs.uploads.isEmpty {
                    let _ = context.engine.messages.deleteMessagesInteractively(messageIds: Array(self.inputs.uploads.keys), type: .forLocalPeer).startStandalone()
                }
            #if !ALKUGRAM_APPSTORE
            case .stopActivity:
                AlkuGramFakeActivityManager.shared.stopAll()
            case .toggleSpy:
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.spyMode = !settings.spyMode
                    return settings
                }
            case .toggleGhost:
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.ghostMode = !settings.ghostMode
                    return settings
                }
            case .toggleOnline:
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.alwaysOnline = !settings.alwaysOnline
                    return settings
                }
            #endif
            case .openMessage:
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func value(_ name: String) -> String? {
                    return query.first(where: { $0.name == name })?.value
                }
                guard let context = self.inputs.context, let peerValue = value("peer").flatMap(Int64.init), let namespace = value("ns").flatMap(Int32.init), let id = value("id").flatMap(Int32.init) else {
                    return
                }
                let peerId = EnginePeer.Id(peerValue)
                self.inputs.message = nil
                self.scheduleUpdate()
                context.sharedContext.navigateToChat(accountId: context.account.id, peerId: peerId, messageId: EngineMessage.Id(peerId: peerId, namespace: namespace, id: id))
            }
        }
        return true
    }
}

/// AlkuGram: "Author" for private chats, "Author → Chat" for groups and channels.
private func alkuGramNotificationTitle(_ message: Message) -> String {
    let chat = message.peers[message.id.peerId]
    let chatTitle = chat.flatMap { EnginePeer($0).compactDisplayTitle } ?? ""
    if let author = message.author, author.id != message.id.peerId {
        return "\(EnginePeer(author).compactDisplayTitle) → \(chatTitle)"
    }
    return chatTitle
}

/// AlkuGram: message text, or a short description of its media.
private func alkuGramNotificationText(_ message: Message) -> String {
    if !message.text.isEmpty {
        return message.text
    }
    for media in message.media {
        if media is TelegramMediaImage {
            return alkuL("📷 Фото", "📷 Photo", "📷 照片", "📷 صورة")
        } else if let file = media as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return alkuL("Стикер", "Sticker", "贴纸", "ملصق")
            } else if file.isInstantVideo {
                return alkuL("🎥 Видеосообщение", "🎥 Video message", "🎥 视频消息", "🎥 رسالة فيديو")
            } else if file.isVoice {
                return alkuL("🎤 Голосовое сообщение", "🎤 Voice message", "🎤 语音消息", "🎤 رسالة صوتية")
            } else if file.isVideo {
                return alkuL("🎥 Видео", "🎥 Video", "🎥 视频", "🎥 فيديو")
            } else if file.isMusic {
                return alkuL("🎵 Музыка", "🎵 Music", "🎵 音乐", "🎵 موسيقى")
            } else {
                return alkuL("📎 Файл", "📎 File", "📎 文件", "📎 ملف")
            }
        } else if media is TelegramMediaMap {
            return alkuL("📍 Геопозиция", "📍 Location", "📍 位置", "📍 الموقع")
        } else if media is TelegramMediaPoll {
            return alkuL("📊 Опрос", "📊 Poll", "📊 投票", "📊 استطلاع")
        } else if media is TelegramMediaContact {
            return alkuL("👤 Контакт", "👤 Contact", "👤 联系人", "👤 جهة اتصال")
        }
    }
    return alkuL("Новое сообщение", "New message", "新消息", "رسالة جديدة")
}

/// AlkuGram: whether this build may show communication notifications (the sender's avatar instead of the app
/// icon). The entitlement comes from the provisioning profile; free developer accounts don't have it.
private let alkuGramHasCommunicationNotifications: Bool = {
    guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"), let data = try? Data(contentsOf: path.isEmpty ? URL(fileURLWithPath: "/") : URL(fileURLWithPath: path)) else {
        return false
    }
    return String(decoding: data, as: UTF8.self).contains("com.apple.developer.usernotifications.communication")
}()

/// AlkuGram: a round avatar PNG for the notification.
private func alkuGramRoundAvatarPNG(_ data: Data) -> Data? {
    guard let image = UIImage(data: data) else {
        return nil
    }
    let side: CGFloat = 120.0
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
    let rounded = renderer.image { _ in
        UIBezierPath(ovalIn: CGRect(x: 0.0, y: 0.0, width: side, height: side)).addClip()
        image.draw(in: CGRect(x: 0.0, y: 0.0, width: side, height: side))
    }
    return rounded.pngData()
}

/// AlkuGram: shows a local notification for a message received while the app runs in the background./// AlkuGram: shows a local notification for a message received while the app runs in the background. The
/// userInfo keys are the ones AppDelegate already reads for notification taps, so tapping opens the message.
private func alkuGramPostLocalNotification(accountId: AccountRecordId, message: Message, title: String, text: String, senderName: String, senderId: Int64, chatTitle: String, isGroup: Bool, avatarData: Data?) {
    let avatarPNG = avatarData.flatMap(alkuGramRoundAvatarPNG)
    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { settings in
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        content.threadIdentifier = "\(message.id.peerId.toInt64())"
        content.categoryIdentifier = "c"
        content.userInfo = [
            "accountId": accountId.int64,
            "peerId": message.id.peerId.toInt64(),
            "messageId.namespace": message.id.namespace,
            "messageId.id": message.id.id
        ]
        var finalContent: UNNotificationContent = content
        if alkuGramHasCommunicationNotifications {
            // The sender's avatar replaces the app icon, like regular Telegram notifications.
            let person = INPerson(personHandle: INPersonHandle(value: "\(senderId)", type: .unknown), nameComponents: nil, displayName: senderName, image: avatarPNG.map { INImage(imageData: $0) }, contactIdentifier: nil, customIdentifier: "\(senderId)")
            let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: text, speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: chatTitle) : nil, conversationIdentifier: "\(message.id.peerId.toInt64())", serviceName: nil, sender: person, attachments: nil)
            let interaction = INInteraction(intent: intent, response: nil)
            interaction.direction = .incoming
            interaction.donate(completion: nil)
            if let updated = try? content.updating(from: intent) {
                finalContent = updated
            }
        } else if let avatarPNG {
            // No communication entitlement (free developer account): attach the avatar to the banner instead.
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("alkugram-avatar-\(UUID().uuidString).png")
            if (try? avatarPNG.write(to: url)) != nil, let attachment = try? UNNotificationAttachment(identifier: "avatar", url: url, options: nil) {
                content.attachments = [attachment]
            }
        }
        let request = UNNotificationRequest(identifier: "alkugram-\(message.id.peerId.toInt64())-\(message.id.id)", content: finalContent, trigger: nil)
        center.add(request, withCompletionHandler: nil)
    }
}
