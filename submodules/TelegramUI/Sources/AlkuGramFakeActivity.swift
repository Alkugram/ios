import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import TelegramUIPreferences
import ContextUI
import MoreHeaderButton

/// AlkuGram: a chat activity ("typing", "choosing a sticker", …) that is kept alive until switched off,
/// so the other side keeps seeing it. Lives per account and chat, independently of the open chat screen.
enum AlkuGramFakeActivity: Int, CaseIterable {
    case typing
    case choosingSticker
    case recordingVoice
    case recordingInstantVideo
    case uploadingPhoto
    case uploadingVideo
    case uploadingFile
    case playingGame

    var title: String {
        switch self {
        case .typing: return alkuL("Печатает", "Typing", "正在输入", "يكتب")
        case .choosingSticker: return alkuL("Выбирает стикер", "Choosing a Sticker", "正在选择贴纸", "جارٍ اختيار ملصق")
        case .recordingVoice: return alkuL("Записывает голосовое", "Recording Voice", "正在录制语音", "تسجيل الصوت")
        case .recordingInstantVideo: return alkuL("Записывает кружок", "Recording Video Message", "正在录制视频消息", "جارٍ تسجيل رسالة فيديو")
        case .uploadingPhoto: return alkuL("Отправляет фото", "Sending Photo", "正在发送照片", "جارٍ إرسال الصورة")
        case .uploadingVideo: return alkuL("Отправляет видео", "Sending Video", "正在发送视频", "جارٍ إرسال الفيديو")
        case .uploadingFile: return alkuL("Отправляет файл", "Sending File", "正在发送文件", "جارٍ إرسال الملف")
        case .playingGame: return alkuL("Играет", "Playing a Game", "正在玩游戏", "يلعب لعبة")
        }
    }

    var systemIconName: String {
        switch self {
        case .typing: return "keyboard"
        case .choosingSticker: return "face.smiling"
        case .recordingVoice: return "mic"
        case .recordingInstantVideo: return "video.circle"
        case .uploadingPhoto: return "photo"
        case .uploadingVideo: return "video"
        case .uploadingFile: return "doc"
        case .playingGame: return "gamecontroller"
        }
    }

    var inputActivity: PeerInputActivity {
        switch self {
        case .typing: return .typingText
        case .choosingSticker: return .choosingSticker
        case .recordingVoice: return .recordingVoice
        case .recordingInstantVideo: return .recordingInstantVideo
        case .uploadingPhoto: return .uploadingPhoto(progress: 0)
        case .uploadingVideo: return .uploadingVideo(progress: 0)
        case .uploadingFile: return .uploadingFile(progress: 0)
        case .playingGame: return .playingGame
        }
    }
}

final class AlkuGramFakeActivityManager {
    static let shared = AlkuGramFakeActivityManager()

    private struct Key: Hashable {
        let accountId: AccountRecordId
        let space: PeerActivitySpace
    }

    struct Entry: Equatable {
        let accountId: AccountRecordId
        let peerId: EnginePeer.Id
        let activity: AlkuGramFakeActivity
        let since: Date
    }

    private var active: [Key: (activity: AlkuGramFakeActivity, since: Date, disposable: Disposable)] = [:] {
        didSet {
            self.activeCount.set(self.active.count)
            self.entries.set(self.active.map { key, value in
                return Entry(accountId: key.accountId, peerId: key.space.peerId, activity: value.activity, since: value.since)
            }.sorted(by: { $0.since < $1.since }))
        }
    }
    /// Number of kept-alive activities, for the background keep-alive.
    let activeCount = ValuePromise<Int>(0, ignoreRepeated: true)
    /// Kept-alive activities, oldest first, for the Live Activity.
    let entries = ValuePromise<[Entry]>([], ignoreRepeated: true)

    func activity(account: Account, space: PeerActivitySpace) -> AlkuGramFakeActivity? {
        assert(Queue.mainQueue().isCurrent())
        return self.active[Key(accountId: account.id, space: space)]?.activity
    }

    /// Pass nil to switch the activity off.
    func setActivity(_ activity: AlkuGramFakeActivity?, account: Account, space: PeerActivitySpace) {
        assert(Queue.mainQueue().isCurrent())
        let key = Key(accountId: account.id, space: space)
        if let current = self.active.removeValue(forKey: key) {
            current.disposable.dispose()
        }
        if let activity {
            let disposable = account.acquireLocalInputActivity(peerId: space, activity: activity.inputActivity)
            self.active[key] = (activity, Date(), disposable)
        }
    }

    func stopAll() {
        assert(Queue.mainQueue().isCurrent())
        let current = self.active
        self.active = [:]
        for (_, value) in current {
            value.disposable.dispose()
        }
    }
}

extension ChatControllerImpl {
    /// Activity space of the open chat (the thread for topic/reply-thread chats).
    var alkuGramActivitySpace: PeerActivitySpace? {
        switch self.chatLocation {
        case let .peer(peerId):
            return PeerActivitySpace(peerId: peerId, category: .global)
        case let .replyThread(replyThreadMessage):
            return PeerActivitySpace(peerId: replyThreadMessage.peerId, category: .thread(replyThreadMessage.threadId))
        default:
            return nil
        }
    }

    static func alkuGramActivityButtonImage(isActive: Bool, color: UIColor) -> UIImage? {
        let image = UIImage(systemName: isActive ? "ellipsis.bubble.fill" : "ellipsis.bubble", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17.0, weight: .medium))
        return generateTintedImage(image: image, color: color)
    }

    func updateAlkuGramActivityButton() {
        guard let space = self.alkuGramActivitySpace else {
            return
        }
        let isActive = AlkuGramFakeActivityManager.shared.activity(account: self.context.account, space: space) != nil
        self.alkuActivityBarButton.setContent(.image(ChatControllerImpl.alkuGramActivityButtonImage(isActive: isActive, color: self.presentationData.theme.rootController.navigationBar.buttonColor)))
    }

    @objc func alkuActivityButtonPressed() {
        self.alkuActivityBarButton.contextAction?(self.alkuActivityBarButton.containerNode, nil)
    }

    func openAlkuGramActivityMenu(sourceView: UIView, gesture: ContextGesture?) {
        guard let space = self.alkuGramActivitySpace else {
            return
        }
        let account = self.context.account
        let current = AlkuGramFakeActivityManager.shared.activity(account: account, space: space)
        let settings = AlkuGramSettingsStore.shared.current

        var items: [ContextMenuItem] = []
        for activity in AlkuGramFakeActivity.allCases {
            let isSelected = activity == current
            items.append(.action(ContextMenuActionItem(text: activity.title, icon: { theme in
                if isSelected {
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
                }
                return generateTintedImage(image: UIImage(systemName: activity.systemIconName), color: theme.contextMenu.primaryColor)
            }, action: { [weak self] _, f in
                f(.default)
                AlkuGramFakeActivityManager.shared.setActivity(isSelected ? nil : activity, account: account, space: space)
                self?.updateAlkuGramActivityButton()
            })))
        }
        if current != nil {
            items.append(.separator)
            items.append(.action(ContextMenuActionItem(text: alkuL("Остановить активность", "Stop Activity", "停止活动", "إيقاف النشاط"), textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(systemName: "stop.circle"), color: theme.contextMenu.destructiveColor)
            }, action: { [weak self] _, f in
                f(.default)
                AlkuGramFakeActivityManager.shared.setActivity(nil, account: account, space: space)
                self?.updateAlkuGramActivityButton()
            })))
        }
        items.append(.separator)
        let alwaysOnline = settings.alwaysOnline
        items.append(.action(ContextMenuActionItem(text: alkuL("Всегда в сети", "Always Online", "始终在线", "دائماً متصل"), textLayout: .secondLineWithValue(settings.ghostMode ? alkuL("Не работает в режиме невидимки", "Doesn’t work in ghost mode", "隐身模式下不可用", "لا يعمل في وضع الشبح") : alkuL("Для всех чатов", "For all chats", "适用于所有聊天", "لجميع المحادثات")), icon: { theme in
            if alwaysOnline {
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
            }
            return generateTintedImage(image: UIImage(systemName: "circle.fill"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            AlkuGramSettingsStore.shared.update { settings in
                var settings = settings
                settings.alwaysOnline = !alwaysOnline
                return settings
            }
        })))

        let contextController = makeContextController(presentationData: self.presentationData, source: .reference(AlkuGramHeaderContextReferenceContentSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), gesture: gesture)
        self.presentInGlobalOverlay(contextController)
    }
}

private final class AlkuGramHeaderContextReferenceContentSource: ContextReferenceContentSource {
    private let sourceView: UIView

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: UIScreen.main.bounds)
    }
}
