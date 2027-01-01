import Foundation
import UniversalMediaPlayer
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import TooltipUI
import UndoUI
import UserNotifications

private final class AlkuGramSettingsControllerArguments {
    let toggle: (WritableKeyPath<AlkuGramSettings, Bool>, Bool) -> Void
    var openMentionBotsLimit: () -> Void = {}
    var openPlugins: () -> Void = {}
    var resetHints: () -> Void = {}
    var notificationDiagnostics: () -> Void = {}
    var reportProblem: () -> Void = {}
    var openDeleteUnread: () -> Void = {}
    var openLongText: () -> Void = {}
    var openUnreadButton: () -> Void = {}
    var openExplorer: () -> Void = {}
    var openTransferSpeed: () -> Void = {}
    var openTranslator: () -> Void = {}
    var openEqualizer: () -> Void = {}
    var openUpdate: () -> Void = {}
    var openHiddenChats: () -> Void = {}
    var openRestoreChats: () -> Void = {}
    var openDeletedStorage: () -> Void = {}
    var openLockInterval: () -> Void = {}
    var openAdmin: () -> Void = {}
    var openToncenterKey: () -> Void = {}
    var openHiddenCovers: () -> Void = {}
    var setHiddenMessages: (Bool) -> Void = { _ in }
    var openPage: (AlkuGramSettingsPage) -> Void = { _ in }
    var openOrganizer: () -> Void = {}
    var openBookmarks: () -> Void = {}

    init(toggle: @escaping (WritableKeyPath<AlkuGramSettings, Bool>, Bool) -> Void) {
        self.toggle = toggle
    }
}

// Declared in display order: entry stableIds derive from these raw values and must ascend.
private enum AlkuGramSettingsSection: Int32 {
    case privacy
    case editsAndDeletes
    case chats
    case appearance
    case island
    case massBlock
    case media
    case ton
}

private enum AlkuGramToggle: Int32, CaseIterable {
    #if !ALKUGRAM_APPSTORE
    case spyMode
    #endif
    #if !ALKUGRAM_APPSTORE
    case askSpyStories
    #endif
    #if !ALKUGRAM_APPSTORE
    case ghostMode
    #endif
    #if !ALKUGRAM_APPSTORE
    case alwaysOnline
    #endif
    #if !ALKUGRAM_APPSTORE
    case offlineInBackground
    #endif
    case unreadCountOnAvatars
    case showSecondsInTime
    #if !ALKUGRAM_APPSTORE
    case showDeletedMark
    #endif
    #if !ALKUGRAM_APPSTORE
    case dimDeletedMessages
    #endif
    case showEditedMark
    #if !ALKUGRAM_APPSTORE
    case showEditHistory
    #endif
    #if !ALKUGRAM_APPSTORE
    case smartEditHistory
    #endif
    case hideGroupAvatars
    case hideStories
    case hideAllChatsFolder
    case chatAvatarStories
    case chatAvatarStoriesOpen
    case buttonContextMenu
    #if !ALKUGRAM_APPSTORE
    case hideAds
    #endif
    #if !ALKUGRAM_APPSTORE
    case hideNewsAds
    #endif
    case disableBotWidgets
    #if !ALKUGRAM_APPSTORE
    case keepAliveInBackground
    #endif
    #if !ALKUGRAM_APPSTORE
    case hideWallet
    #endif
    #if !ALKUGRAM_APPSTORE
    case trackBotMessages
    #endif
    case hideExpiredSubscriptions
    case showViewsGain
    case showMessageIds
    case showProfileIdRow
    case showHeaderButton
    case voiceAsText
    case longRoundVideos
    case confirmStickerSend
    case confirmGifSend
    case showCollectiblePrices
    case showRatingSpent
    case showForwardsCount
    case confirmBotStart
    #if !ALKUGRAM_APPSTORE
    case shareRegistrationDates
    #endif
    #if !ALKUGRAM_APPSTORE
    case ignoreCopyProtection
    #endif
    case massBlockSkipContacts
    case massBlockSkipAdmins
    case massBlockSkipBots
    #if !ALKUGRAM_APPSTORE
    case showAlkuGramPresence
    #endif
    #if !ALKUGRAM_APPSTORE
    case showNumberOwnerWallet
    #endif
    case giftMarketPrices

    var keyPath: WritableKeyPath<AlkuGramSettings, Bool> {
        switch self {
        #if !ALKUGRAM_APPSTORE
        case .spyMode: return \.spyMode
        #endif
        #if !ALKUGRAM_APPSTORE
        case .askSpyStories: return \.askSpyStories
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ghostMode: return \.ghostMode
        #endif
        #if !ALKUGRAM_APPSTORE
        case .alwaysOnline: return \.alwaysOnline
        #endif
        #if !ALKUGRAM_APPSTORE
        case .offlineInBackground: return \.offlineInBackground
        #endif
        case .unreadCountOnAvatars: return \.unreadCountOnAvatars
        case .showSecondsInTime: return \.showSecondsInTime
        #if !ALKUGRAM_APPSTORE
        case .showDeletedMark: return \.showDeletedMark
        #endif
        #if !ALKUGRAM_APPSTORE
        case .dimDeletedMessages: return \.dimDeletedMessages
        #endif
        case .showEditedMark: return \.showEditedMark
        #if !ALKUGRAM_APPSTORE
        case .showEditHistory: return \.showEditHistory
        #endif
        #if !ALKUGRAM_APPSTORE
        case .smartEditHistory: return \.smartEditHistory
        #endif
        case .hideGroupAvatars: return \.hideGroupAvatars
        case .hideStories: return \.hideStories
        case .chatAvatarStories: return \.chatAvatarStories
        case .chatAvatarStoriesOpen: return \.chatAvatarStoriesOpen
        case .buttonContextMenu: return \.buttonContextMenu
        #if !ALKUGRAM_APPSTORE
        case .hideAds: return \.hideAds
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideNewsAds: return \.hideNewsAds
        #endif
        case .hideAllChatsFolder: return \.hideAllChatsFolder
        case .disableBotWidgets: return \.disableBotWidgets
        #if !ALKUGRAM_APPSTORE
        case .keepAliveInBackground: return \.keepAliveInBackground
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideWallet: return \.hideWallet
        #endif
        #if !ALKUGRAM_APPSTORE
        case .trackBotMessages: return \.trackBotMessages
        #endif
        case .hideExpiredSubscriptions: return \.hideExpiredSubscriptions
        case .showViewsGain: return \.showViewsGain
        case .showMessageIds: return \.showMessageIds
        case .showProfileIdRow: return \.showProfileIdRow
        case .showHeaderButton: return \.showHeaderButton
        case .voiceAsText: return \.voiceAsText
        case .longRoundVideos: return \.longRoundVideos
        case .confirmStickerSend: return \.confirmStickerSend
        case .confirmGifSend: return \.confirmGifSend
        case .showCollectiblePrices: return \.showCollectiblePrices
        case .showRatingSpent: return \.showRatingSpent
        case .showForwardsCount: return \.showForwardsCount
        case .confirmBotStart: return \.confirmBotStart
        #if !ALKUGRAM_APPSTORE
        case .shareRegistrationDates: return \.shareRegistrationDates
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ignoreCopyProtection: return \.ignoreCopyProtection
        #endif
        case .massBlockSkipContacts: return \.massBlockSkipContacts
        case .massBlockSkipAdmins: return \.massBlockSkipAdmins
        case .massBlockSkipBots: return \.massBlockSkipBots
        #if !ALKUGRAM_APPSTORE
        case .showAlkuGramPresence: return \.showAlkuGramPresence
        #endif
        #if !ALKUGRAM_APPSTORE
        case .showNumberOwnerWallet: return \.showNumberOwnerWallet
        #endif
        case .giftMarketPrices: return \.giftMarketPrices
        }
    }

    var section: AlkuGramSettingsSection {
        #if ALKUGRAM_APPSTORE
        switch self {
        case .showForwardsCount, .confirmBotStart, .confirmStickerSend, .confirmGifSend, .unreadCountOnAvatars, .buttonContextMenu, .disableBotWidgets, .showViewsGain:
            return .chats
        case .voiceAsText, .longRoundVideos:
            return .media
        case .giftMarketPrices, .showCollectiblePrices, .showRatingSpent:
            return .ton
        case .massBlockSkipContacts, .massBlockSkipAdmins, .massBlockSkipBots:
            return .massBlock
        case .showSecondsInTime, .showEditedMark, .hideGroupAvatars, .hideStories, .hideAllChatsFolder, .chatAvatarStories, .chatAvatarStoriesOpen, .hideExpiredSubscriptions, .showMessageIds, .showProfileIdRow, .showHeaderButton:
            return .appearance
        }
        #else
        switch self {
        case .spyMode, .askSpyStories, .ghostMode, .alwaysOnline, .offlineInBackground, .showAlkuGramPresence, .shareRegistrationDates:
            return .privacy
        case .keepAliveInBackground:
            return .island
        case .showForwardsCount, .confirmBotStart, .confirmStickerSend, .confirmGifSend, .unreadCountOnAvatars, .buttonContextMenu, .hideAds, .hideNewsAds, .disableBotWidgets, .showViewsGain, .ignoreCopyProtection:
            return .chats
        case .voiceAsText, .longRoundVideos:
            return .media
        case .hideWallet, .showNumberOwnerWallet, .giftMarketPrices, .showCollectiblePrices, .showRatingSpent:
            return .ton
        case .showDeletedMark, .dimDeletedMessages, .showEditedMark, .showEditHistory, .smartEditHistory, .trackBotMessages:
            return .editsAndDeletes
        case .massBlockSkipContacts, .massBlockSkipAdmins, .massBlockSkipBots:
            return .massBlock
        case .showSecondsInTime, .hideGroupAvatars, .hideStories, .hideAllChatsFolder, .chatAvatarStories, .chatAvatarStoriesOpen, .hideExpiredSubscriptions, .showMessageIds, .showProfileIdRow, .showHeaderButton:
            return .appearance
        }
        #endif
    }

    var title: String {
        switch self {
        #if !ALKUGRAM_APPSTORE
        case .spyMode: return alkuL("Spy-режим", "Spy Mode", "Spy 模式", "وضع Spy")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .askSpyStories: return alkuL("Спрашивать перед историями", "Ask Before Stories", "查看动态前先询问", "السؤال قبل القصص")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ghostMode: return alkuL("Режим невидимки", "Ghost Mode", "隐身模式", "وضع التخفي")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .alwaysOnline: return alkuL("Всегда в сети", "Always Online", "始终在线", "دائماً متصل")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .offlineInBackground: return alkuL("Не в сети после сворачивания", "Offline When Minimized", "最小化后离线", "غير متصل عند التصغير")
        #endif
        case .unreadCountOnAvatars: return alkuL("Непрочитанные на аватарках", "Unread on Avatars", "头像显示未读标记", "غير المقروء على الصور الرمزية")
        case .showSecondsInTime: return alkuL("Секунды во времени", "Seconds in Time", "时间中的秒数", "الثواني في الوقت")
        #if !ALKUGRAM_APPSTORE
        case .showDeletedMark: return alkuL("Значок 🗑 у удалённых", "🗑 Mark on Deleted", "🗑 标记已删除", "🗑 علامة على المحذوف")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .dimDeletedMessages: return alkuL("Полупрозрачные удалённые", "Dim Deleted Messages", "淡化已删除的消息", "تعتيم الرسائل المحذوفة")
        #endif
        case .showEditedMark: return alkuL("Значок ✏️ у изменённых", "✏️ Mark on Edited", "✏️ 标记已编辑", "✏️ علامة على المعدّل")
        #if !ALKUGRAM_APPSTORE
        case .showEditHistory: return alkuL("История правок", "Edit History", "编辑历史", "سجل التعديلات")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .smartEditHistory: return alkuL("Смарт-редактирование", "Smart Edit History", "智能编辑历史", "سجل التعديل الذكي")
        #endif
        case .hideGroupAvatars: return alkuL("Скрыть аватарки в группах", "Hide Avatars in Groups", "在群组中隐藏头像", "إخفاء الصور الرمزية في المجموعات")
        case .hideStories: return alkuL("Скрыть истории", "Hide Stories", "隐藏动态", "إخفاء القصص")
        case .chatAvatarStories: return alkuL("Истории на аватарках в чатах", "Stories on Avatars in Chats", "聊天头像上的动态", "القصص على الصور الرمزية في الدردشات")
        case .chatAvatarStoriesOpen: return alkuL("Открывать истории по аватарке", "Open Stories from the Avatar", "点击头像打开动态", "فتح القصص من الصورة الرمزية")
        case .buttonContextMenu: return alkuL("Меню у кнопок ботов", "Bot Button Menu", "机器人按钮菜单", "قائمة أزرار البوت")
        #if !ALKUGRAM_APPSTORE
        case .hideAds: return alkuL("Отключить рекламу", "Disable Ads", "关闭广告", "تعطيل الإعلانات")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideNewsAds: return alkuL("Без рекламы в новостях", "No Ads in News", "新闻中无广告", "بلا إعلانات في الأخبار")
        #endif
        case .hideAllChatsFolder: return alkuL("Скрыть папку «Все чаты»", "Hide “All Chats” Folder", "隐藏「所有聊天」文件夹", "إخفاء مجلد «كل الدردشات»")
        case .disableBotWidgets: return alkuL("Отключить виджеты ботов", "Disable Bot Widgets", "禁用机器人小组件", "تعطيل ويدجت البوتات")
        #if !ALKUGRAM_APPSTORE
        case .keepAliveInBackground: return alkuL("Работа в фоне", "Background Work", "后台工作", "العمل في الخلفية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideWallet: return alkuL("Скрыть Wallet", "Hide Wallet", "隐藏 Wallet", "إخفاء Wallet")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .trackBotMessages: return alkuL("Правки и удаления у ботов", "Bot Edits and Deletions", "机器人的编辑与删除", "تعديلات وحذف البوتات")
        #endif
        case .hideExpiredSubscriptions: return alkuL("Скрыть истёкшие подписки", "Hide Expired Subscriptions", "隐藏已过期的订阅", "إخفاء الاشتراكات المنتهية")
        case .showViewsGain: return alkuL("Просмотры за сегодня", "Views Today", "今日浏览", "المشاهدات اليوم")
        case .showMessageIds: return alkuL("ID сообщений", "Message IDs", "消息 ID", "مُعرّفات الرسائل")
        case .showHeaderButton: return alkuL("Кнопка AlkuGram в чатах", "AlkuGram Button in Chats", "聊天列表中的 AlkuGram 按钮", "زر AlkuGram في الدردشات")
        case .showProfileIdRow: return alkuL("ID в профиле", "ID in Profiles", "资料中的 ID", "المُعرّف في الملف الشخصي")
        case .voiceAsText: return alkuL("Голосовые текстом", "Voice Messages as Text", "语音转文字", "الرسائل الصوتية كنص")
        case .confirmStickerSend: return alkuL("Предпросмотр стикера", "Sticker Preview", "贴纸预览", "معاينة الملصق")
        case .confirmGifSend: return alkuL("Предпросмотр GIF", "GIF Preview", "GIF 预览", "معاينة GIF")
        case .showCollectiblePrices: return alkuL("Цена номера и юзернейма", "Number and Username Prices", "号码与用户名价格", "سعر الرقم واسم المستخدم")
        case .showForwardsCount: return alkuL("Пересылки постов", "Post Forwards", "帖子转发数", "إعادات توجيه المنشورات")
        case .confirmBotStart: return alkuL("Не запускать ботов по ссылке", "Don’t Start Bots from Links", "不通过链接自动启动机器人", "عدم تشغيل البوتات من الروابط")
        case .showRatingSpent: return alkuL("Траты по рейтингу", "Spending by Rating", "按评级估算消费", "الإنفاق حسب التقييم")
        case .longRoundVideos: return alkuL("Длинные кружки", "Long Video Messages", "长视频消息", "رسائل فيديو طويلة")
        #if !ALKUGRAM_APPSTORE
        case .shareRegistrationDates: return alkuL("Уточнять даты регистрации", "Refine Registration Dates", "细化注册日期", "تحسين تواريخ التسجيل")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ignoreCopyProtection: return alkuL("Сохранение в защищённых чатах", "Save in Protected Chats", "在受保护聊天中保存", "الحفظ في الدردشات المحمية")
        #endif
        case .massBlockSkipContacts: return alkuL("Не блокировать контакты", "Skip Contacts", "跳过联系人", "تخطي جهات الاتصال")
        case .massBlockSkipAdmins: return alkuL("Не блокировать админов", "Skip Admins", "跳过管理员", "تخطي المشرفين")
        case .massBlockSkipBots: return alkuL("Не блокировать ботов", "Skip Bots", "跳过机器人", "تخطي البوتات")
        #if !ALKUGRAM_APPSTORE
        case .showAlkuGramPresence: return alkuL("Показывать, что я в AlkuGram", "Show That I Use AlkuGram", "显示我正在使用 AlkuGram", "إظهار أنني أستخدم AlkuGram")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .showNumberOwnerWallet: return alkuL("Кошелёк владельца +888", "+888 Owner Wallet", "+888 所有者钱包", "محفظة المالك +888")
        #endif
        case .giftMarketPrices: return alkuL("Цены с маркетов", "Marketplace Prices", "市场价格", "أسعار الأسواق")
        }
    }

    var text: String {
        switch self {
        #if !ALKUGRAM_APPSTORE
        case .spyMode: return alkuL("Открывать чаты и истории, не отмечая прочитанными: автор не увидит просмотр", "Open chats and stories without marking them read: the author won’t see the view", "打开聊天和动态且不留已读标记：作者不会看到浏览记录", "افتح المحادثات والقصص دون تعليمها كمقروءة: لن يرى المؤلف المشاهدة")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .askSpyStories: return alkuL("Перед чужими историями предлагать включить Spy-режим", "Offer to turn on Spy Mode before someone else’s stories open", "在打开他人的动态前提示开启 Spy 模式", "اعرض تفعيل وضع Spy قبل فتح قصص شخص آخر")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ghostMode: return alkuL("Не показывать «в сети» — видно «был(а) … назад»", "Don’t show “online” — others see “last seen … ago”", "不显示「在线」— 他人看到「上次在线 … 前」", "عدم إظهار «متصل» — يرى الآخرون «آخر ظهور … مضت»")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .alwaysOnline: return alkuL("Оставаться «в сети», пока приложение работает, в том числе в фоне", "Stay “online” while the app is running, including in background", "应用在运行时保持「在线」，包括后台运行时", "ابق «متصلًا» أثناء تشغيل التطبيق، بما في ذلك في الخلفية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .offlineInBackground: return alkuL("Свернули приложение — вы не в сети, даже если оно продолжает работать в фоне (вечная активность, отправка файлов). Не действует при «Всегда в сети»", "Once the app is minimized you’re offline, even while it keeps working in the background (endless activity, uploads). Doesn’t apply with “Always Online”", "应用最小化后即离线，即使它仍在后台运行（持续活动、上传）。开启「始终在线」时不生效", "بعد تصغير التطبيق تصبح غير متصل، حتى لو استمر بالعمل في الخلفية (النشاط الدائم، الرفع). لا يسري مع «متصل دائمًا»")
        #endif
        case .unreadCountOnAvatars: return alkuL("Счётчик непрочитанных личных сообщений от участника под его аватаркой", "Count of unread private messages from a member under their avatar", "成员头像下显示来自该成员的未读私聊消息数", "عدد الرسائل الخاصة غير المقروءة من عضو تحت صورته")
        case .showSecondsInTime: return alkuL("Время сообщений с точностью до секунды", "Message time down to the second", "消息时间精确到秒", "وقت الرسالة بدقة الثانية")
        #if !ALKUGRAM_APPSTORE
        case .showDeletedMark: return alkuL("Отмечать сообщения, которые собеседник удалил", "Mark messages the other person deleted", "标记对方已删除的消息", "وضع علامة على الرسائل التي حذفها الطرف الآخر")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .dimDeletedMessages: return alkuL("Рисовать удалённые сообщения приглушённо", "Draw deleted messages dimmed", "以淡化样式绘制已删除的消息", "رسم الرسائل المحذوفة باهتة")
        #endif
        case .showEditedMark: return alkuL("Отмечать изменённые сообщения значком", "Mark edited messages with an icon", "用图标标记已编辑的消息", "وضع علامة على الرسائل المعدّلة بأيقونة")
        #if !ALKUGRAM_APPSTORE
        case .showEditHistory: return alkuL("Показывать прежние версии текста зачёркнутыми", "Show previous versions of the text crossed out", "以删除线显示文本的先前版本", "إظهار الإصدارات السابقة من النص مشطوبة")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .smartEditHistory: return alkuL("Только последняя правка: удалённые слова зачёркнуты прямо в тексте, новые выделены цветом", "Latest edit only: removed words are crossed out right in the text, new ones are highlighted", "仅显示最后一次编辑：删除的词在文中删除线，新增词高亮显示", "آخر تعديل فقط: الكلمات المحذوفة مشطوبة في النص، والجديدة مميزة باللون")
        #endif
        case .hideGroupAvatars: return alkuL("Не показывать аватарки отправителей рядом с сообщениями", "Don’t show sender avatars next to messages", "不在消息旁显示发送者头像", "عدم إظهار صور المرسل بجانب الرسائل")
        case .hideStories: return alkuL("Убрать истории над списком чатов", "Remove stories above the chat list", "移除聊天列表上方的动态", "إزالة القصص فوق قائمة الدردشة")
        case .chatAvatarStories: return alkuL("Кольцо вокруг аватарки отправителя, у которого есть истории; просмотренные — серым", "A ring around the avatar of a sender who has stories; watched ones in grey", "有动态的发送者头像外显示圆环；已看过的为灰色", "حلقة حول صورة المرسل الذي لديه قصص؛ المشاهَدة باللون الرمادي")
        case .chatAvatarStoriesOpen: return alkuL("Нажатие на аватарку с кольцом открывает истории. Если имени отправителя рядом не видно (например, только фото), откроется профиль", "Tapping an avatar with a ring opens the stories. If the sender’s name isn’t shown nearby (a photo alone, say), the profile opens", "点击带圆环的头像会打开动态。若附近没有显示发送者名字（例如只有一张照片），则打开资料页", "النقر على صورة رمزية بحلقة يفتح القصص. إن لم يظهر اسم المرسل قريبًا (صورة فقط مثلًا)، يُفتح الملف الشخصي")
        case .buttonContextMenu: return alkuL("Зажатие кнопки под сообщением: меню со значением кнопки и копированием. Выкл. — прежний вид", "Holding a button under a message opens a menu with its value and copying. Off — the old behavior", "长按消息下方按钮：打开含按钮值与复制的菜单。关闭 — 恢复旧行为", "الضغط مطولًا على زر تحت الرسالة: قائمة بقيمته والنسخ. إيقاف — السلوك السابق")
        #if !ALKUGRAM_APPSTORE
        case .hideAds: return alkuL("Спонсорские сообщения в каналах, реклама в видео и в поиске — даже без Premium", "Sponsored messages in channels, ads in videos and in search — even without Premium", "频道中的赞助消息、视频和搜索中的广告——即使未开通 Premium", "رسائل مدعومة في القنوات وإعلانات في الفيديو والبحث — حتى بدون Premium")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideNewsAds: return alkuL("Спонсорские посты не показываются во вкладке «Новости» (Для вас и Добавленные), и AlkuGram их даже не запрашивает", "Sponsored posts don’t show in the News tab (For You and Added), and AlkuGram doesn’t even ask for them", "「新闻」标签页（为你推荐和已添加）中不显示赞助帖子，AlkuGram 也不会请求它们", "لا تظهر المنشورات المموّلة في تبويب «الأخبار» (لك والمضافة)، ولا يطلبها AlkuGram أصلًا")
        #endif
        case .hideAllChatsFolder: return alkuL("Над списком чатов остаются только ваши папки. Меню «Все чаты» (редактирование и порядок папок) переезжает на самую левую папку — оттуда «Все чаты» можно вернуть", "Only your own folders stay above the chat list. The “All Chats” menu (editing and reordering folders) moves to the leftmost folder — bring “All Chats” back from there", "聊天列表上方只保留你自己的文件夹。「所有聊天」的菜单（编辑与排序文件夹）移到最左侧的文件夹——可从那里恢复「所有聊天」", "تبقى مجلداتك فقط فوق قائمة الدردشات. تنتقل قائمة «كل الدردشات» (تعديل المجلدات وترتيبها) إلى المجلد الأيسر — ومنه يمكن إعادة «كل الدردشات»")
        case .disableBotWidgets: return alkuL("Виджеты в сообщениях ботов не запускаются — вместо них плашка. Защита от уязвимости в виджетах", "Widgets in bot messages do not run; a placeholder shows instead. Protects from the widget vulnerability", "机器人消息中的小组件不会运行，仅显示占位。用于防范小组件漏洞", "لا تعمل الودجات في رسائل البوت؛ يظهر بديل. يحمي من ثغرة الودجات")
        #if !ALKUGRAM_APPSTORE
        case .keepAliveInBackground: return alkuL("Не засыпать в фоне, пока отправляются файлы, работает вечная активность или «всегда в сети». Немного расходует батарею", "Don’t sleep in background while files upload, endless activity or “always online” is on. Uses a little battery", "文件上传、持续活动或「始终在线」开启时不在后台休眠。会略微增加耗电", "لا ينام في الخلفية أثناء رفع الملفات أو النشاط الدائم أو «متصل دائمًا». يستهلك قليلًا من البطارية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hideWallet: return alkuL("Убрать пункт Wallet из списка настроек", "Remove Wallet from the settings list", "从设置列表中移除 Wallet", "إزالة Wallet من قائمة الإعدادات")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .trackBotMessages: return alkuL("Сохранять историю правок и удалённые сообщения ботов. Выкл. — у ботов как в обычном Telegram", "Keep edit history and deleted messages of bots. Off — bots behave as in regular Telegram", "保留机器人的编辑历史与已删除消息。关闭 — 机器人行为与普通 Telegram 相同", "الاحتفاظ بسجل تعديلات ورسائل البوت المحذوفة. إيقاف — يتصرف البوت كـ Telegram العادي")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .ignoreCopyProtection: return alkuL("Скачивание файлов и медиа, копирование текста и скриншоты там, где это запрещено, включая личные чаты. Пересылку из групп и каналов блокирует сервер Telegram. Секретные чаты остаются защищёнными", "Download files and media, copy text and take screenshots where that is restricted, including private chats. Forwarding from groups and channels is blocked by Telegram’s server. Secret chats stay protected", "在受限处（含私聊）下载文件和媒体、复制文字、截图。群组和频道的转发由 Telegram 服务器阻止。秘密聊天仍受保护", "تنزيل الملفات والوسائط ونسخ النص ولقطات الشاشة حيث ذلك مقيّد، بما في ذلك المحادثات الخاصة. إعادة التوجيه من المجموعات والقنوات يحظره خادم Telegram. المحادثات السرية محمية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .shareRegistrationDates: return alkuL("Анонимно отправлять пары «ID, округлённый до 100 000 → месяц регистрации», которые показывает Telegram. Без вашего ID, имён и номеров. Так оценка даты в профилях становится точнее у всех", "Anonymously send the (ID rounded to 100,000 → registration month) pairs Telegram shows. No ID of yours, names or numbers. This makes the date estimate in profiles more accurate for everyone", "匿名发送 Telegram 显示的（ID 四舍五入到 100,000 → 注册月份）配对。不含你的 ID、姓名或号码。这会让大家的资料日期估计更准确", "إرسال مجهول لأزواج (المعرّف مقرّب إلى 100,000 ← شهر التسجيل) التي يعرضها Telegram. بلا معرّفك أو أسمائك أو أرقامك. يجعل تقدير التاريخ في الملفات أدق للجميع")
        #endif
        case .voiceAsText: return alkuL("Входящие голосовые сразу расшифровываются на устройстве и показываются текстом. Послушать можно как обычно", "Incoming voice messages are transcribed on the device right away and shown as text. You can still listen as usual", "收到的语音消息会立即在设备上转写并以文字显示。仍可照常收听", "تُنسَخ رسائل الصوت الواردة على الجهاز فورًا وتُعرض كنص. يمكنك الاستماع كالمعتاد")
        case .confirmStickerSend: return alkuL("Нажатие на стикер сначала показывает его крупно, а отправляет кнопка", "Tapping a sticker shows it large first; a button sends it", "点按贴纸先放大预览，再由按钮发送", "الضغط على الملصق يعرضه مكبرًا أولاً، ثم يرسله زر")
        case .confirmGifSend: return alkuL("Перед отправкой GIF AlkuGram переспросит", "AlkuGram asks before sending a GIF", "发送 GIF 前先确认", "يسأل AlkuGram قبل إرسال GIF")
        case .showCollectiblePrices: return alkuL("За сколько куплены номер +888 и NFT-юзернейм в профиле", "What the +888 number and the NFT username in a profile were bought for", "资料中 +888 号码与 NFT 用户名的购买价格", "بكم اشتُري رقم ‎+888 واسم المستخدم NFT في الملف الشخصي")
        case .showForwardsCount: return alkuL("Сколько раз переслали пост канала, рядом с просмотрами: «8.120 ↗\u{FE0E}37»", "How many times a channel post was forwarded, next to its views: “8.120 ↗\u{FE0E}37”", "频道帖子的转发次数，显示在浏览量旁：“8.120 ↗\u{FE0E}37”", "عدد مرات إعادة توجيه منشور القناة بجانب المشاهدات: «8.120 ↗\u{FE0E}37»")
        case .confirmBotStart: return alkuL("Бот ждёт кнопку «Начать», и на ней виден параметр ссылки", "The bot waits for the Start button, which shows the link’s parameter", "机器人会等待您点按“开始”按钮，按钮上显示链接参数", "ينتظر البوت زر «ابدأ» الذي يعرض معامل الرابط")
        case .showRatingSpent: return alkuL("Примерная сумма в окне рейтинга", "An approximate sum in the rating window", "在评级窗口中显示大致金额", "مبلغ تقريبي في نافذة التقييم")
        case .longRoundVideos: return alkuL("Кружок пишется сколько угодно, а при отправке делится на кружки длиной, как в настройках камеры (до 59 с), и остаток", "A video message records as long as you like and is sent as several, each as long as the camera settings allow (up to 59 s), plus the rest", "视频消息可任意时长录制，发送时按相机设置的时长（最长 59 秒）拆分为多条，外加剩余部分", "تُسجَّل رسالة الفيديو بأي طول وتُرسل كعدة رسائل بطول إعدادات الكاميرا (حتى 59 ث) والباقي")
        case .showHeaderButton: return alkuL("Если выключить, вход сюда останется в настройках Telegram: строка «AlkuGram»", "When off, this menu opens from the “AlkuGram” row in Telegram’s Settings", "关闭后，可从 Telegram 设置中的「AlkuGram」进入此菜单", "عند الإيقاف تُفتح هذه القائمة من صف «AlkuGram» في إعدادات Telegram")
        case .showProfileIdRow: return alkuL("Строка «ID · DC · дата регистрации» в профиле пользователя", "The “ID · DC · registration date” row in user profiles", "用户资料中的「ID · DC · 注册日期」一行", "سطر «المُعرّف · DC · تاريخ التسجيل» في ملف المستخدم")
        case .showMessageIds: return alkuL("Номер сообщения рядом со временем, например «#1234 · 21:08»", "Message number next to the time, e.g. “#1234 · 21:08”", "时间旁的消息编号，例如「#1234 · 21:08」", "رقم الرسالة بجانب الوقت، مثل «#1234 · 21:08»")
        case .showViewsGain: return alkuL("В своих каналах рядом с просмотрами поста — сколько прибавилось за сегодня (с 00:00 по вашему времени), например «1.234 (+340)»", "In your own channels, next to a post’s views — how many it gained today (since 00:00 your time), e.g. “1,234 (+340)”", "在你自己的频道中，帖子浏览量旁显示今日增量（自你时区 00:00 起），例如「1,234 (+340)」", "في قنواتك، بجانب مشاهدات المنشور — ما أُضيف اليوم (من 00:00 بتوقيتك)، مثل «1,234 (+340)»")
        case .hideExpiredSubscriptions: return alkuL("Не показывать закончившиеся подписки в «Мои звёзды»", "Don’t show ended subscriptions in “My Stars”", "不在「My Stars」中显示已结束的订阅", "عدم إظهار الاشتراكات المنتهية في «My Stars»")
        case .massBlockSkipContacts: return alkuL("Люди из ваших контактов остаются незаблокированными", "People in your contacts stay unblocked", "你通讯录中的联系人保持未屏蔽状态", "يبقى الأشخاص في جهات اتصالك غير محظورين")
        case .massBlockSkipAdmins: return alkuL("Владелец и администраторы чата остаются незаблокированными", "The chat’s owner and admins stay unblocked", "聊天的所有者和管理员保持未屏蔽状态", "يبقى مالك المحادثة والمسؤولون غير محظورين")
        case .massBlockSkipBots: return alkuL("Боты в чате остаются незаблокированными", "Bots in the chat stay unblocked", "聊天中的机器人保持未封禁", "تبقى البوتات في الدردشة غير محظورة")
        #if ALKUGRAM_APPSTORE
        case .giftMarketPrices: return alkuL("В окне подарка — флоры модели и фона, цвет фона, лоты и средняя цена с маркетов Portals и MRKT", "In a gift's sheet — model and backdrop floors, the backdrop colour, listings and the average sale from the Portals and MRKT marketplaces", "在礼物面板中可查看来自 Portals 和 MRKT 市场的模型与背景底价、背景色、挂单与平均成交价", "في لوحة الهدية — أرضيات النموذج والخلفية ولون الخلفية والعروض ومتوسط البيع من سوقي Portals وMRKT")
        #else
        case .giftMarketPrices: return alkuL("В окне подарка — флоры модели и фона, цвет фона, лоты и средняя цена. AlkuGram сам открывает мини-приложения Portals и MRKT и читает ответы, как ключ toncenter", "In a gift's sheet — model and backdrop floors, the backdrop colour, listings and the average sale. AlkuGram opens the Portals and MRKT mini apps itself and reads their replies, the way it gets the toncenter key", "在礼物面板中可查看模型与背景底价、背景色、挂单与平均成交价。AlkuGram 会自动打开 Portals 和 MRKT 小程序并读取回复，与获取 toncenter 密钥的方式相同", "في لوحة الهدية — أرضيات النموذج والخلفية ولون الخلفية والعروض ومتوسط البيع. يفتح AlkuGram تطبيقي Portals وMRKT المصغرين بنفسه ويقرأ ردودهما كما يحصل على مفتاح toncenter")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .showNumberOwnerWallet: return alkuL("В профиле под анонимным номером — строка с кошельком, на котором он лежит. Метка «свой» / «аренда» видна всегда", "In a profile, under an anonymous number — a row with the wallet holding it. The “owned” / “rented” mark is always shown", "资料中匿名号码下方显示持有该号码的钱包行。「自有」/「租用」标记始终显示", "في الملف، تحت الرقم المجهول — صف بالمحفظة الحاملة. علامة «مملوك» / «مؤجّر» تظهر دائمًا")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .showAlkuGramPresence: return alkuL("Другие пользователи AlkuGram увидят значок у вашего имени. На сервер AlkuGram уходит Argon2id-хеш вашего ID; чьи профили вы открываете, сервер не знает", "Other AlkuGram users see a badge by your name. An Argon2id hash of your ID goes to AlkuGram’s server; it never learns whose profiles you open", "其他 AlkuGram 用户会在你的名字旁看到徽章。会向 AlkuGram 服务器发送你 ID 的 Argon2id 哈希；服务器不会知道你打开了哪些资料", "يرى مستخدمو AlkuGram الآخرون شارة بجانب اسمك. يُرسل تجزئة Argon2id لمعرّفك إلى خادم AlkuGram؛ لا يعرف أية ملفات تفتح")
        #endif
        }
    }
}

/// The screens of the AlkuGram menu: the main one lists the categories, each category is a screen of its own.
enum AlkuGramSettingsPage: Int32, CaseIterable {
    case main
    #if !ALKUGRAM_APPSTORE
    case privacy
    case editsAndDeletes
    #endif
    case chats
    case media
    case ton
    case appearance
    case island
    case massBlock

    var title: String {
        switch self {
        case .main: return ""
        #if !ALKUGRAM_APPSTORE
        case .privacy: return alkuL("Конфиденциальность", "Privacy", "隐私", "الخصوصية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .editsAndDeletes: return alkuL("Удалённые и изменённые", "Deleted and Edited", "已删除和已编辑", "المحذوفة والمعدّلة")
        #endif
        case .chats: return alkuL("Чаты", "Chats", "聊天", "الدردشات")
        case .media: return alkuL("Медиа и звук", "Media and Sound", "媒体与声音", "الوسائط والصوت")
        #if ALKUGRAM_APPSTORE
        case .ton: return alkuL("Подарки", "Gifts", "礼物", "الهدايا")
        #else
        case .ton: return alkuL("TON, подарки и номера", "TON, Gifts and Numbers", "TON、礼物与号码", "TON والهدايا والأرقام")
        #endif
        case .appearance: return alkuL("Оформление", "Appearance", "外观", "المظهر")
        case .island: return alkuL("Динамический островок", "Dynamic Island", "灵动岛", "الجزيرة الديناميكية")
        case .massBlock: return alkuL("Блокировка всех участников", "Block All Members", "封禁所有成员", "حظر جميع الأعضاء")
        }
    }

    /// What the category holds, under its title on the main screen.
    var summary: String {
        switch self {
        case .main: return ""
        #if !ALKUGRAM_APPSTORE
        case .privacy: return alkuL("Spy-режим, невидимка, скрытые чаты и сообщения", "Spy Mode, Ghost Mode, hidden chats and messages", "Spy 模式、隐身、隐藏聊天与消息", "وضع Spy والتخفي والمحادثات والرسائل المخفية")
        #endif
        #if !ALKUGRAM_APPSTORE
        case .editsAndDeletes: return alkuL("Удалённые сообщения и история правок", "Deleted messages and edit history", "已删除消息与编辑历史", "الرسائل المحذوفة وسجل التعديلات")
        #endif
        #if ALKUGRAM_APPSTORE
        case .chats: return alkuL("Кнопки ботов, перевод, длинные сообщения", "Bot buttons, translation, long messages", "机器人按钮、翻译、长消息", "أزرار البوت والترجمة والرسائل الطويلة")
        #else
        case .chats: return alkuL("Реклама, кнопки ботов, перевод, длинные сообщения", "Ads, bot buttons, translation, long messages", "广告、机器人按钮、翻译、长消息", "الإعلانات وأزرار البوت والترجمة والرسائل الطويلة")
        #endif
        case .media: return alkuL("Голосовые, шумодав, эквалайзер, скорость загрузки", "Voice messages, noise reduction, equalizer, transfer speed", "语音、降噪、均衡器、传输速度", "الرسائل الصوتية وتقليل الضوضاء والمعادل وسرعة النقل")
        #if ALKUGRAM_APPSTORE
        case .ton: return alkuL("Цены подарков с маркетов", "Gift prices from marketplaces", "来自市场的礼物价格", "أسعار الهدايا من الأسواق")
        #else
        case .ton: return alkuL("Кошельки, цены подарков, обозреватель, ключ toncenter", "Wallets, gift prices, explorer, toncenter key", "钱包、礼物价格、浏览器、toncenter 密钥", "المحافظ وأسعار الهدايا والمستكشف ومفتاح toncenter")
        #endif
        case .appearance: return alkuL("Секунды, ID сообщений, аватарки, истории, «Все чаты»", "Seconds, message IDs, avatars, stories, “All Chats”", "秒数、消息 ID、头像、动态、「所有聊天」", "الثواني ومعرّفات الرسائل والصور الرمزية والقصص و«كل الدردشات»")
        case .island: return alkuL("Что показывать вокруг островка", "What shows around the island", "灵动岛周围显示的内容", "ما يظهر حول الجزيرة")
        case .massBlock: return alkuL("Исключения для «Заблокировать всех»", "Exceptions for “Block All Members”", "「封禁所有成员」的例外", "استثناءات «حظر كل الأعضاء»")
        }
    }

    fileprivate var section: AlkuGramSettingsSection? {
        switch self {
        case .main: return nil
        #if !ALKUGRAM_APPSTORE
        case .privacy: return .privacy
        #endif
        #if !ALKUGRAM_APPSTORE
        case .editsAndDeletes: return .editsAndDeletes
        #endif
        case .chats: return .chats
        case .media: return .media
        case .ton: return .ton
        case .appearance: return .appearance
        case .island: return .island
        case .massBlock: return .massBlock
        }
    }
}

private enum AlkuGramSettingsEntry: ItemListNodeEntry {
    case header(AlkuGramSettingsSection, String)
    case toggle(AlkuGramToggle, Bool)
    case footer(AlkuGramSettingsSection, String)
    case mentionBotsLimit(Int)
    case deleteUnread(Int)
    case longText(Int)
    case unreadButton(Int)
    #if !ALKUGRAM_APPSTORE
    case explorer(Int)
    #endif
    case transferSpeed(Int)
    case translator(Bool)
    case equalizer(Bool)
    case denoiseRecord(Bool)
    case denoisePlayback(Bool)
    #if !ALKUGRAM_APPSTORE
    case toncenterKey(String?)
    #endif
    #if !ALKUGRAM_APPSTORE
    case plugins
    #endif
    case resetHints
    #if !ALKUGRAM_APPSTORE
    case notificationDiagnostics
    #endif
    case reportProblem
    #if !ALKUGRAM_APPSTORE
    case admin
    #endif
    #if !ALKUGRAM_APPSTORE
    case update(Int)
    #endif
    #if !ALKUGRAM_APPSTORE
    case hiddenChats(Int)
    #endif
    #if !ALKUGRAM_APPSTORE
    case restoreChats
    case deletedStorage
    #endif
    #if !ALKUGRAM_APPSTORE
    case lockInterval(Int)
    #endif
    #if !ALKUGRAM_APPSTORE
    case hiddenMessages(Bool)
    #endif
    #if !ALKUGRAM_APPSTORE
    case hiddenRevealOnHold(Bool)
    #endif
    #if !ALKUGRAM_APPSTORE
    case hiddenCovers(Bool)
    #endif
    case bookmarks(Int)
    case organizer
    case category(AlkuGramSettingsPage)

    /// The section an entry other than a header, toggle or footer sits in, and its place there (after the toggles,
    /// whose places are 1 + their raw value).
    private var placement: (AlkuGramSettingsSection, Int32)? {
        switch self {
        case .mentionBotsLimit: return (.chats, 87)
        case .deleteUnread: return (.chats, 88)
        case .longText: return (.chats, 89)
        case .unreadButton: return (.chats, 90)
        case .translator: return (.chats, 93)
        case .transferSpeed: return (.media, 90)
        case .denoiseRecord: return (.media, 91)
        case .denoisePlayback: return (.media, 92)
        case .equalizer: return (.media, 93)
        #if !ALKUGRAM_APPSTORE
        case .explorer: return (.ton, 90)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .toncenterKey: return (.ton, 91)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hiddenChats: return (.privacy, 90)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .restoreChats: return (.editsAndDeletes, 90)
        case .deletedStorage: return (.editsAndDeletes, 91)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .lockInterval: return (.privacy, 91)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hiddenMessages: return (.privacy, 92)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hiddenRevealOnHold: return (.privacy, 93)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .hiddenCovers: return (.privacy, 94)
        #endif
        default: return nil
        }
    }

    var section: ItemListSectionId {
        switch self {
        case let .header(section, _), let .footer(section, _):
            return section.rawValue
        case let .toggle(toggle, _):
            return toggle.section.rawValue
        #if ALKUGRAM_APPSTORE
        case .resetHints:
            return 100
        #else
        case .plugins, .resetHints, .notificationDiagnostics, .admin, .update:
            return 100
        #endif
        case .category, .bookmarks, .organizer:
            return 101
        case .reportProblem:
            return 102
        default:
            return self.placement?.0.rawValue ?? 0
        }
    }

    var stableId: Int32 {
        switch self {
        case let .header(section, _):
            return section.rawValue * 100
        case let .toggle(toggle, _):
            return toggle.section.rawValue * 100 + 1 + toggle.rawValue
        case let .footer(section, _):
            return section.rawValue * 100 + 99
        #if !ALKUGRAM_APPSTORE
        case .plugins:
            return -1
        #endif
        case .resetHints:
            return -2
        #if !ALKUGRAM_APPSTORE
        case .notificationDiagnostics:
            return -5
        #endif
        #if !ALKUGRAM_APPSTORE
        case .admin:
            return -3
        #endif
        #if !ALKUGRAM_APPSTORE
        case .update:
            return -4
        #endif
        case .bookmarks:
            return 9_998
        case .organizer:
            return 9_999
        case let .category(page):
            return 10_000 + page.rawValue
        case .reportProblem:
            return 20_000
        default:
            if let placement = self.placement {
                return placement.0.rawValue * 100 + placement.1
            }
            return 0
        }
    }

    static func <(lhs: AlkuGramSettingsEntry, rhs: AlkuGramSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramSettingsControllerArguments
        switch self {
        case let .header(_, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .toggle(toggle, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: toggle.title, text: toggle.text, textColor: .primary, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(toggle.keyPath, value)
            })
        case let .footer(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .reportProblem:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Сообщить о проблеме", "Report a Problem", "报告问题", "الإبلاغ عن مشكلة"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.reportProblem()
            })
        #if !ALKUGRAM_APPSTORE
        case .notificationDiagnostics:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Диагностика уведомлений", "Notification Diagnostics", "通知诊断", "تشخيص الإشعارات"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.notificationDiagnostics()
            })
        #endif
        case .resetHints:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Показать подсказки заново", "Show Tips Again", "再次显示提示", "إظهار التلميحات مجددًا"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.resetHints()
            })
        #if !ALKUGRAM_APPSTORE
        case .restoreChats:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Восстановить переписки", "Restore Conversations", "恢复聊天记录", "استعادة المحادثات"), label: "", additionalDetailLabel: alkuL("Все чаты из базы, даже удалённые; копия, которая переживает выход из аккаунта", "Every chat in the database, deleted ones too; a copy that survives logging out", "数据库中的所有聊天，包括已删除的；退出登录后仍保留的副本", "كل المحادثات في قاعدة البيانات حتى المحذوفة؛ نسخة تبقى بعد تسجيل الخروج"), sectionId: self.section, style: .blocks, action: {
                arguments.openRestoreChats()
            })
        case .deletedStorage:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Удалённые сообщения в памяти", "Deleted Messages in Storage", "存储中的已删除消息", "الرسائل المحذوفة في التخزين"), label: "", additionalDetailLabel: alkuL("Фото, видео, текст по отдельности: удалить ненужное", "Photos, videos, text separately: delete what you don't need", "照片、视频、文本分别管理：删除不需要的", "الصور والفيديو والنص كلٌّ على حدة: احذف ما لا تحتاجه"), sectionId: self.section, style: .blocks, action: {
                arguments.openDeletedStorage()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .hiddenChats(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрытые чаты", "Hidden Chats", "隐藏聊天", "محادثات مخفية"), label: count > 0 ? "\(count)" : "", additionalDetailLabel: alkuL("Открываются по Face ID. Ещё — долгое нажатие на логотип AlkuGram", "Open with Face ID. Also: long-press the AlkuGram logo", "使用 Face ID 打开。也可长按 AlkuGram 标志", "افتح بـ Face ID. أيضًا: اضغط مطولًا على شعار AlkuGram"), sectionId: self.section, style: .blocks, action: {
                arguments.openHiddenChats()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .lockInterval(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Повторный Face ID для чатов", "Ask Face ID Again", "再次请求 Face ID", "طلب Face ID مرة أخرى"), label: alkuGramLockIntervalTitle(value), additionalDetailLabel: alkuL("Как долго защищённый чат и папка остаются открытыми", "How long a locked chat or folder stays open", "受保护的聊天或文件夹保持打开的时长", "المدة التي تبقى فيها المحادثة أو المجلد المقفل مفتوحًا"), sectionId: self.section, style: .blocks, action: {
                arguments.openLockInterval()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .update(build):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Доступно обновление", "Update Available", "有可用更新", "يتوفر تحديث"), titleColor: .accent, label: alkuL("сборка \(build)", "build \(build)", "构建 \(build)", "build \(build)"), sectionId: self.section, style: .blocks, action: {
                arguments.openUpdate()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case .admin:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Админка", "Admin", "管理", "الإدارة"), label: alkuL("Статистика", "Statistics", "统计", "الإحصائيات"), sectionId: self.section, style: .blocks, action: {
                arguments.openAdmin()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case .plugins:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Плагины", "Plugins", "插件", "الإضافات"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPlugins()
            })
        #endif
        case let .bookmarks(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Закладки", "Bookmarks", "书签", "الإشارات المرجعية"), label: count > 0 ? "\(count)" : "", additionalDetailLabel: alkuL("Сообщения, к которым хочется вернуться", "Messages to come back to", "想要回看的消息", "رسائل للعودة إليها"), sectionId: self.section, style: .blocks, action: {
                arguments.openBookmarks()
            })
        case .organizer:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Метки и вкладки", "Labels and Tabs", "标签与分类", "الوسوم وعلامات التبويب"), label: "", additionalDetailLabel: alkuL("Цветные метки чатов и автосортировка", "Colored chat labels and automatic sorting", "彩色聊天标签与自动分类", "وسوم ملوّنة للدردشات وفرز تلقائي"), sectionId: self.section, style: .blocks, action: {
                arguments.openOrganizer()
            })
        case let .category(page):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: page.title, label: "", additionalDetailLabel: page.summary, sectionId: self.section, style: .blocks, action: {
                arguments.openPage(page)
            })
        case let .unreadButton(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Кнопка «к непрочитанным»", "“Back to Unread” Button", "「返回未读」按钮", "زر «العودة إلى غير المقروء»"), label: alkuGramUnreadButtonTitle(value), additionalDetailLabel: alkuL("Стрелка вверх над кнопкой «вниз» — возвращает к первому непрочитанному", "Up arrow above the down button — jumps back to the first unread message", "「向下」按钮上方的向上箭头——跳回第一条未读消息", "سهم لأعلى فوق زر «لأسفل» — يعود إلى أول رسالة غير مقروءة"), sectionId: self.section, style: .blocks, action: {
                arguments.openUnreadButton()
            })
        case let .transferSpeed(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скорость загрузки", "Transfer Speed", "传输速度", "سرعة النقل"), label: alkuGramTransferSpeedTitle(value), additionalDetailLabel: alkuL("Сколько файлов и частей файла качается и отправляется одновременно. Пачки уходят по порядку", "How many files and parts download and upload at once. Batches are still sent in order", "同时下载与上传的文件及分片数量。批次仍按顺序发送", "عدد الملفات والأجزاء التي تُنزَّل وترفع معًا. تُرسل الدفعات بالترتيب"), sectionId: self.section, style: .blocks, action: {
                arguments.openTransferSpeed()
            })
        case let .translator(isApple):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Переводчик", "Translator", "翻译", "المترجم"), label: isApple ? "Apple" : "Telegram", additionalDetailLabel: alkuL("Чем переводить сообщения. Apple — на iPhone (iOS 18+), без серверов и лимитов, кнопка «Перевести» есть всегда", "What translates messages. Apple: on the iPhone (iOS 18+), no servers or limits, Translate always shows", "翻译消息的方式。Apple：在 iPhone（iOS 18+）上，无服务器与限制，「翻译」始终可用", "ما يترجم الرسائل. Apple: على iPhone (iOS 18+)، بلا خوادم أو حدود، يظهر «ترجمة» دائمًا"), sectionId: self.section, style: .blocks, action: {
                arguments.openTranslator()
            })
        case let .denoiseRecord(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Шумодав при записи", "Noise Reduction When Recording", "录制时降噪", "تقليل الضوضاء عند التسجيل"), text: alkuL("Убирает шум улицы, ветра, транспорта и клавиатуры из ваших голосовых до отправки. Собеседнику ничего ставить не нужно", "Removes street, wind, traffic and keyboard noise from your voice messages before sending. The recipient needs nothing installed", "发送前去除语音消息中的街道、风、交通和键盘噪声。对方无需安装任何东西", "يزيل ضجيج الشارع والرياح والمرور ولوحة المفاتيح من رسائلك الصوتية قبل الإرسال. لا يحتاج المستلم لتثبيت شيء"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramVoiceDenoise.recordEnabled = value
            })
        case let .denoisePlayback(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Шумодав при прослушивании", "Noise Reduction When Listening", "收听时降噪", "تقليل الضوضاء أثناء الاستماع"), text: alkuL("Чистит от шума чужие голосовые и кружки, пока вы их слушаете. Сами сообщения не меняются", "Cleans noise from incoming voice and video messages while you listen. The messages themselves are not changed", "收听时降噪处理收到的语音与视频消息。消息本身不会被修改", "ينظّف ضجيج الرسائل الصوتية والفيديو الواردة أثناء الاستماع. الرسائل نفسها لا تتغير"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramVoiceDenoise.playbackEnabled = value
            })
        #if !ALKUGRAM_APPSTORE
        case let .hiddenMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрытые сообщения", "Hidden Messages", "隐藏的消息", "الرسائل المخفية"), text: alkuL("Зажмите «Отправить» ▸ «Скрытое сообщение»: в чате все увидят обычное «ок» или «👍», а собеседник с AlkuGram — настоящий текст. Он зашифрован на устройстве, сервер AlkuGram хранит только открытые ключи", "Hold Send ▸ Hidden Message: everyone in the chat sees a plain “ok” or “👍”, and people with AlkuGram see the real text. It's encrypted on the device; AlkuGram's server keeps only public keys", "按住发送 ▸ 隐藏消息：聊天中所有人看到普通的「ok」或「👍」，装有 AlkuGram 的人看到真实文本。在设备上加密；AlkuGram 服务器仅保存公钥", "اضغط مطولًا إرسال ▸ رسالة مخفية: يرى الجميع في المحادثة «ok» أو «👍» عاديًا، ومن لديه AlkuGram النص الحقيقي. مُشفَّر على الجهاز؛ خادم AlkuGram يحتفظ بالمفاتيح العامة فقط"), textColor: .primary, value: value, maximumNumberOfLines: 5, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setHiddenMessages(value)
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .hiddenRevealOnHold(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрывать до нажатия", "Hide Until Tapped", "点击前隐藏", "إخفاء حتى النقر"), text: alkuL("Скрытые сообщения закрыты пеленой, пока на них не нажать, а в списке чатов видно только «🤫 Скрытое сообщение»", "Hidden messages stay veiled until tapped, and the chat list shows only “🤫 Hidden message”", "隐藏消息在点按前保持遮蔽，聊天列表仅显示「🤫 隐藏消息」", "تبقى الرسائل المخفية مقنّعة حتى النقر، وتعرض قائمة المحادثات فقط «🤫 رسالة مخفية»"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramHidden.shared.revealOnHold = value
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .hiddenCovers(matches):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Слова-прикрытия", "Cover Words", "掩护词", "كلمات التمويه"), label: matches ? alkuL("По смыслу", "By meaning", "按含义", "حسب المعنى") : alkuL("Случайно", "Random", "随机", "عشوائي"), additionalDetailLabel: alkuL("Что видят в чате вместо скрытого текста: на вопрос — «хм», на привет — «привет». Можно задать свои слова", "What the chat sees instead of the hidden text: “hmm” for a question, “hi” for a hi. You can set your own words", "聊天中代替隐藏文字的显示：问题显示「嗯」，问候显示「你好」。可自定义词语", "ما يراه المحادثة بدل النص المخفي: «هم» للسؤال، «مرحبًا» للتحية. يمكنك تعيين كلماتك"), sectionId: self.section, style: .blocks, action: {
                arguments.openHiddenCovers()
            })
        #endif
        #if !ALKUGRAM_APPSTORE
        case let .toncenterKey(key):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Ключ toncenter", "toncenter Key", "toncenter 密钥", "مفتاح toncenter"), label: key.flatMap(AlkuGramToncenterKey.masked) ?? alkuL("Нет", "None", "无", "لا شيء"), additionalDetailLabel: alkuL("Подарки и номера Fragment проверяются до 10 раз быстрее. Ключ бесплатный, AlkuGram сам получит его у @tonapibot", "Gifts and Fragment numbers are checked up to 10 times faster. The key is free; AlkuGram gets it from @tonapibot by itself", "礼物和 Fragment 号码检查最多快 10 倍。密钥免费，AlkuGram 会自行从 @tonapibot 获取", "تُفحص الهدايا وأرقام Fragment أسرع حتى 10 مرات. المفتاح مجاني؛ يحصل AlkuGram عليه من @tonapibot بنفسه"), sectionId: self.section, style: .blocks, action: {
                arguments.openToncenterKey()
            })
        #endif
        case let .equalizer(isEnabled):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Эквалайзер", "Equalizer", "均衡器", "المعادل"), label: isEnabled ? alkuL("Вкл.", "On", "开", "تشغيل") : alkuL("Выкл.", "Off", "关", "إيقاف"), additionalDetailLabel: alkuL("10 полос и пресеты для музыки и видео: бас, рок, вокал и другие", "10 bands and presets for music and video: bass, rock, vocal and more", "音乐和视频共 10 段均衡及预设：低音、摇滚、人声等", "10 نطاقات وإعدادات مسبقة للموسيقى والفيديو: باس، روك، غناء وغيرها"), sectionId: self.section, style: .blocks, action: {
                arguments.openEqualizer()
            })
        #if !ALKUGRAM_APPSTORE
        case let .explorer(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Обозреватель блокчейна", "Blockchain Explorer", "区块链浏览器", "مستكشف البلوكشين"), label: alkuGramExplorerTitle(value), additionalDetailLabel: alkuL("Где открывать кошельки и транзакции, в том числе ссылки gram.org с Fragment", "Where wallets and transactions open, including gram.org links from Fragment", "钱包和交易的打开方式，包括来自 Fragment 的 gram.org 链接", "أين تُفتح المحافظ والمعاملات، بما في ذلك روابط gram.org من Fragment"), sectionId: self.section, style: .blocks, action: {
                arguments.openExplorer()
            })
        #endif
        case let .longText(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Длинные сообщения", "Long Messages", "长消息", "الرسائل الطويلة"), label: alkuGramLongTextTitle(value), additionalDetailLabel: alkuL("Текст длиннее 4096 символов: файлом .txt или несколькими сообщениями", "Text over 4096 characters: as a .txt file or several messages", "超过 4096 个字符的文本：以 .txt 文件或多个消息发送", "نص يتجاوز 4096 حرفًا: كملف .txt أو عدة رسائل"), sectionId: self.section, style: .blocks, action: {
                arguments.openLongText()
            })
        case let .deleteUnread(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Удалять непрочитанные", "Delete Unread Messages", "删除未读消息", "حذف الرسائل غير المقروءة"), label: alkuGramDeleteUnreadTitle(value), additionalDetailLabel: alkuL("Мои сообщения в личных чатах удаляются у обоих, если их не прочитали за это время", "My messages in private chats are deleted for both sides if not read within this time", "私聊中我的消息若在此时间内未读，双方将一并删除", "رسائلي في المحادثات الخاصة تُحذف لكلا الطرفين إن لم تُقرأ خلال هذا الوقت"), sectionId: self.section, style: .blocks, action: {
                arguments.openDeleteUnread()
            })
        case let .mentionBotsLimit(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Инлайн-боты при вводе @", "Inline Bots When Typing @", "输入 @ 时显示内联机器人", "بوتات مضمّنة عند كتابة @"), label: value == 0 ? alkuL("Не показывать", "Don’t Show", "不显示", "لا تعرض") : "\(value)", additionalDetailLabel: alkuL("Сколько недавних ботов показывать над участниками", "How many recent bots to show above members", "在成员上方显示的最近机器人数量", "عدد البوتات الأخيرة المعروضة فوق الأعضاء"), sectionId: self.section, style: .blocks, action: {
                arguments.openMentionBotsLimit()
            })
        }
    }
}

private func alkuGramSettingsEntries(settings: AlkuGramSettings, bookmarkCount: Int, isAdmin: Bool, page: AlkuGramSettingsPage) -> [AlkuGramSettingsEntry] {
    var entries: [AlkuGramSettingsEntry] = []
    guard let pageSection = page.section else {
        // Notification diagnostics (delivered notifications' routing fields) is kept wired but not listed; append
        // `.notificationDiagnostics` here to bring it back when debugging duplicates again.
        #if ALKUGRAM_APPSTORE
        let latestBuild = 0
        let currentBuild = 0
        #else
        let latestBuild = UserDefaults.standard.integer(forKey: "alkugram.update.latestBuild")
        let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        #endif
        #if !ALKUGRAM_APPSTORE
        if latestBuild > currentBuild && !(UserDefaults.standard.string(forKey: "alkugram.update.latestUrl") ?? "").isEmpty {
            entries.append(.update(latestBuild))
        }
        if isAdmin && alkuGramAdminControllerFactory != nil {
            entries.append(.admin)
        }
        #else
        let _ = (latestBuild, currentBuild, isAdmin)
        #endif
        // Entries must stay ordered by stableId: update -4, admin -3, resetHints -2, plugins -1, then the categories.
        entries.append(.resetHints)
        #if !ALKUGRAM_APPSTORE
        if alkuGramPluginsControllerFactory != nil {
            entries.append(.plugins)
        }
        #endif
        #if !ALKUGRAM_APPSTORE
        entries.append(.restoreChats)
        #endif
        entries.append(.bookmarks(bookmarkCount))
        entries.append(.organizer)
        for category in AlkuGramSettingsPage.allCases where category != .main {
            entries.append(.category(category))
        }
        entries.append(.reportProblem)
        return entries
    }

    let footer: String
    switch pageSection {
    #if !ALKUGRAM_APPSTORE
    case .privacy:
        footer = alkuL("Настройки хранятся только на этом устройстве. Отправка своего сообщения в чат по-прежнему отмечает его прочитанным на сервере.", "Settings are stored only on this device. Sending your own message to a chat still marks it as read on the server.", "设置仅保存在本设备。向聊天发送你自己的消息仍会在服务器上标为已读。", "تُخزَّن الإعدادات على هذا الجهاز فقط. إرسال رسالتك إلى محادثة ما زال يعلّمها مقروءة على الخادم.")
    #endif
    #if !ALKUGRAM_APPSTORE
    case .editsAndDeletes:
        footer = alkuL("Удалённые и прежние версии сообщений сохраняются только на этом устройстве, пока AlkuGram их видел. Кнопка с часами рядом с изменённым сообщением переключает смарт-вид и все версии.", "Deleted messages and earlier versions are kept only on this device, for what AlkuGram has seen. The clock button next to an edited message switches between the smart view and all versions.", "已删除的消息和较早版本仅保存在本设备上（AlkuGram 曾见过的部分）。编辑消息旁的时钟按钮可在智能视图与全部版本间切换。", "الرسائل المحذوفة والإصدارات السابقة تُحفظ على هذا الجهاز فقط لما رآه AlkuGram. زر الساعة بجانب الرسالة المعدّلة يبدّل بين العرض الذكي وكل الإصدارات.")
    #else
    case .privacy, .editsAndDeletes:
        footer = ""
    #endif
    case .chats:
        #if ALKUGRAM_APPSTORE
        footer = alkuL("В группах на аватарке участника показывается, сколько его сообщений в личном чате с вами вы ещё не прочитали.", "In groups, a member’s avatar shows how many of their messages in your private chat you haven’t read yet.", "群组中，成员头像显示其在你私聊中你尚未阅读的消息数。", "في المجموعات، يظهر على صورة العضو عدد رسائله في محادثتك الخاصة التي لم تقرأها بعد.")
        #else
        footer = alkuL("В группах на аватарке участника показывается, сколько его сообщений в личном чате с вами вы ещё не прочитали. Долгое нажатие на кнопку отправки → «Отправить несколько раз» повторяет сообщение с заданным интервалом.", "In groups, a member’s avatar shows how many of their messages in your private chat you haven’t read yet. Long-press the send button → “Send Several Times” repeats a message with the set interval.", "群组中，成员头像显示其在你私聊中你尚未阅读的消息数。长按发送按钮 →「多次发送」可按设定间隔重复发送消息。", "في المجموعات، يظهر على صورة العضو عدد رسائله في محادثتك الخاصة التي لم تقرأها بعد. اضغط مطولًا على إرسال ← «إرسال عدة مرات» لتكرار الرسالة بالفاصل المحدد.")
        #endif
    case .media:
        footer = alkuL("Шумодав и эквалайзер работают на устройстве: ничего не уходит на серверы.", "Noise reduction and the equalizer run on the device: nothing goes to any server.", "降噪与均衡器在设备上运行：不会发送到任何服务器。", "تقليل الضوضاء والمعادل يعملان على الجهاز: لا يُرسل شيء إلى أي خادم.")
    case .ton:
        #if ALKUGRAM_APPSTORE
        footer = alkuL("Цены берутся из открытых данных маркетов Portals и MRKT.", "Prices come from the public data of the Portals and MRKT marketplaces.", "价格来自 Portals 和 MRKT 市场的公开数据。", "الأسعار من البيانات العامة لسوقي Portals وMRKT.")
        #else
        footer = alkuL("Метка «свой» / «аренда» у юзернеймов и номеров видна всегда; здесь — что показывать дополнительно.", "The “owned” / “rented” mark on usernames and numbers always shows; here is what to show in addition.", "用户名和号码上的「自有」/「租用」标记始终显示；此处设置额外显示的内容。", "علامة «مملوك» / «مؤجّر» على أسماء المستخدمين والأرقام تظهر دائمًا؛ هنا ما يُعرض إضافةً.")
        #endif
    case .appearance:
        footer = alkuL("Прозрачность пузырей и жидкое стекло — в Настройки ▸ Оформление ▸ Сообщения. Изменения применяются к сообщениям при следующей отрисовке чата.", "Bubble transparency and liquid glass are in Settings ▸ Appearance ▸ Messages. Changes apply the next time the chat is drawn.", "气泡透明度与液态玻璃在 设置 ▸ 外观 ▸ 消息。更改在下次绘制聊天时生效。", "شفافية الفقاعات والزجاج السائل في الإعدادات ▸ المظهر ▸ الرسائل. تُطبَّق التغييرات عند رسم المحادثة التالي.")
    case .massBlock:
        footer = alkuL("Профиль группы или канала ▸ ⋯ ▸ «Заблокировать всех участников» добавляет участников в ваш личный чёрный список (не в бан группы). «Разблокировать всех участников» возвращает их обратно с теми же исключениями.", "Group or channel profile ▸ ⋯ ▸ “Block All Members” adds the members to your personal block list (not the group’s ban list). “Unblock All Members” reverses it with the same exceptions.", "群组或频道资料 ▸ ⋯ ▸「屏蔽所有成员」将成员加入你的个人黑名单（非群组封禁列表）。「取消屏蔽所有成员」在相同例外下撤销。", "ملف المجموعة أو القناة ▸ ⋯ ▸ «حظر كل الأعضاء» يضيف الأعضاء إلى قائمة حظرك الشخصية (وليس حظر المجموعة). «إلغاء حظر كل الأعضاء» يعكس ذلك بنفس الاستثناءات.")
    case .island:
        footer = ""
    }

    // The page's title is in the navigation bar; the list starts with the switches.
    for toggle in AlkuGramToggle.allCases where toggle.section == pageSection {
        #if !ALKUGRAM_APPSTORE
        // A sub-option of "Edit History", shown only while it's on.
        if toggle == .smartEditHistory && !settings.showEditHistory {
            continue
        }
        #endif
        entries.append(.toggle(toggle, settings[keyPath: toggle.keyPath]))
    }
    // Ascending stableIds (87…97) after the toggles: ItemListControllerNode asserts the order in debug builds.
    switch pageSection {
    #if !ALKUGRAM_APPSTORE
    case .editsAndDeletes:
        entries.append(.restoreChats)
        entries.append(.deletedStorage)
    #endif
    #if !ALKUGRAM_APPSTORE
    case .privacy:
        entries.append(.hiddenChats(AlkuGramChatRules.shared.peerIds(with: .hidden).count))
        entries.append(.lockInterval(AlkuGramChatRules.shared.lockInterval))
        entries.append(.hiddenMessages(AlkuGramHidden.shared.isEnabled))
        if AlkuGramHidden.shared.isEnabled {
            entries.append(.hiddenRevealOnHold(AlkuGramHidden.shared.revealOnHold))
            entries.append(.hiddenCovers(AlkuGramHidden.shared.matchCovers))
        }
    #endif
    case .chats:
        entries.append(.mentionBotsLimit(settings.mentionInlineBotsLimit))
        entries.append(.deleteUnread(settings.deleteUnreadAfter))
        entries.append(.longText(settings.longTextMode))
        entries.append(.unreadButton(settings.unreadButtonMode))
        entries.append(.translator(settings.localTranslation))
    case .media:
        entries.append(.transferSpeed(settings.transferSpeed))
        entries.append(.denoiseRecord(AlkuGramVoiceDenoise.recordEnabled))
        entries.append(.denoisePlayback(AlkuGramVoiceDenoise.playbackEnabled))
        entries.append(.equalizer(AlkuGramEqualizer.shared.isEnabled))
    #if !ALKUGRAM_APPSTORE
    case .ton:
        entries.append(.explorer(settings.explorer))
        entries.append(.toncenterKey(AlkuGramToncenterKey.apiKey))
    #endif
    default:
        break
    }
    entries.append(.footer(pageSection, footer))
    return entries
}

private let alkuGramUnreadButtonModes: [(Int, String, String, String, String)] = [
    (0, "Везде", "Everywhere", "所有聊天", "كل الدردشات"),
    (1, "Только в личных", "Private Chats Only", "仅私聊", "المحادثات الخاصة فقط"),
    (2, "Только в группах и каналах", "Groups and Channels Only", "仅群组和频道", "المجموعات والقنوات فقط"),
    (3, "Нигде", "Nowhere", "不显示", "في أي مكان")
]

#if !ALKUGRAM_APPSTORE
private let alkuGramExplorers: [(Int, String)] = [
    (0, "Tonviewer"),
    (1, "Tonscan"),
    (2, "gram.org")
]
#endif

private let alkuGramTransferSpeeds: [(Int, String, String, String, String, String, String, String, String)] = [
    (0, "Обычная", "Normal", "普通", "عادية", "Как в Telegram: по одному файлу", "As in Telegram: one file at a time", "和 Telegram 一样：一次一个文件", "كما في Telegram: ملف واحد في كل مرة"),
    (1, "Быстрая", "Fast", "快速", "سريعة", "3 файла сразу, больше частей", "3 files at once, more parts", "一次 3 个文件，更多分片", "3 ملفات دفعة واحدة، أجزاء أكثر"),
    (2, "Максимальная", "Maximum", "最快", "القصوى", "5 файлов сразу; при ограничении сервера снизится сама", "5 files at once; drops by itself if the server limits it", "一次 5 个文件；服务器限速时会自动降档", "5 ملفات دفعة واحدة؛ تنخفض تلقائيًا إذا قيّدها الخادم")
]

private func alkuGramTransferSpeedTitle(_ value: Int) -> String {
    let item = alkuGramTransferSpeeds.first(where: { $0.0 == value }) ?? alkuGramTransferSpeeds[1]
    return alkuL(item.1, item.2, item.3, item.4)
}

#if !ALKUGRAM_APPSTORE
private func alkuGramExplorerTitle(_ value: Int) -> String {
    return (alkuGramExplorers.first(where: { $0.0 == value }) ?? alkuGramExplorers[0]).1
}
#endif

private func alkuGramUnreadButtonTitle(_ mode: Int) -> String {
    let item = alkuGramUnreadButtonModes.first(where: { $0.0 == mode }) ?? alkuGramUnreadButtonModes[0]
    return alkuL(item.1, item.2, item.3, item.4)
}

private let alkuGramSettingsRefreshCounter = Atomic<Int>(value: 0)
private let alkuGramSettingsRefresh = ValuePromise<Int>(0, ignoreRepeated: true)
// The equalizer lives outside AlkuGramSettings; refresh its On/Off label when it changes (one app-wide observer).
#if ALKUGRAM_APPSTORE
private let alkuGramRefreshNotifications: [Notification.Name] = [AlkuGramEqualizer.didChangeNotification, AlkuGramVoiceDenoise.didChangeNotification]
#else
private let alkuGramRefreshNotifications: [Notification.Name] = [AlkuGramEqualizer.didChangeNotification, AlkuGramVoiceDenoise.didChangeNotification, AlkuGramToncenterKey.didChangeNotification, AlkuGramHidden.didChangeNotification]
#endif
private let alkuGramEqualizerRefreshObserver: [NSObjectProtocol] = alkuGramRefreshNotifications.map { name in
    NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: { _ in
        alkuGramSettingsRefresh.set(alkuGramSettingsRefreshCounter.modify { $0 + 1 })
    })
}

#if !ALKUGRAM_APPSTORE
private let alkuGramLockIntervals: [Int] = [0, 60, 300, 900, 3600, -1]

private func alkuGramLockIntervalTitle(_ value: Int) -> String {
    switch value {
    case 0:
        return alkuL("Каждый раз", "Every Time", "每次", "في كل مرة")
    case -1:
        return alkuL("До сворачивания", "Until App Closes", "直至关闭应用", "حتى إغلاق التطبيق")
    case ..<3600:
        return alkuL("\(value / 60) мин", "\(value / 60) min", "\(value / 60) 分钟", "\(value / 60) د")
    default:
        return alkuL("\(value / 3600) ч", "\(value / 3600) h", "\(value / 3600) 小时", "\(value / 3600) س")
    }
}
#endif

private func alkuGramLongTextTitle(_ mode: Int) -> String {
    switch mode {
    case 1:
        return alkuL("Файлом .txt", "As .txt File", "作为 .txt 文件", "كملف .txt")
    case 2:
        return alkuL("Разбивать", "Split", "拆分", "تقسيم")
    default:
        return alkuL("Спрашивать", "Ask", "询问", "اسأل")
    }
}

private func alkuGramDeleteUnreadTitle(_ seconds: Int) -> String {
    switch seconds {
    case 0:
        return alkuL("Выкл", "Off", "关", "إيقاف")
    case ..<60:
        return alkuL("\(seconds) с", "\(seconds) s", "\(seconds) 秒", "\(seconds) ث")
    case ..<3600:
        return alkuL("\(seconds / 60) мин", "\(seconds / 60) min", "\(seconds / 60) 分钟", "\(seconds / 60) د")
    default:
        return alkuL("\(seconds / 3600) ч", "\(seconds / 3600) h", "\(seconds / 3600) 小时", "\(seconds / 3600) س")
    }
}

/// "Версия 12.9.2 · сборка 7" — the build number is sequential (Make.py `--buildNumber=auto`), so installs are distinguishable.
private func alkuGramVersionString() -> String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return alkuL("Версия \(version) · сборка \(build)", "Version \(version) · build \(build)", "版本 \(version) · 构建 \(build)", "الإصدار \(version) · البناء \(build)")
}

#if !ALKUGRAM_APPSTORE
/// Set by TelegramUI (which owns the plugin engine) at startup.
public var alkuGramPluginsControllerFactory: ((AccountContext) -> ViewController)?
/// Set by TelegramUI: the developer-only usage statistics screen.
public var alkuGramAdminControllerFactory: ((AccountContext) -> ViewController)?
/// The admin entry is shown only on these accounts; the stats themselves are protected by the server-side admin key.
private let alkuGramAdminUsernames: Set<String> = ["alkury"]
#endif

/// The screen menus and alerts are presented from: the menu's pages are pushed over the main one, and a controller
/// whose view is off screen has no window, so presenting from the main controller on a category page shows nothing.
private func alkuGramPresenter(_ controller: ViewController?) -> ViewController? {
    if let top = (controller?.navigationController as? NavigationController)?.topViewController as? ViewController {
        return top
    }
    return controller
}

public func alkuGramSettingsController(context: AccountContext) -> ViewController {
    let arguments = AlkuGramSettingsControllerArguments(toggle: { keyPath, value in
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings[keyPath: keyPath] = value
            return settings
        }
    })

    func makeController(page: AlkuGramSettingsPage) -> ItemListController {
        func makeState(presentationData: PresentationData, settings: AlkuGramSettings, bookmarkCount: Int, isAdmin: Bool) -> (ItemListControllerState, (ItemListNodeState, Any)) {
            let headerItem: ItemListControllerHeaderItem? = page == .main ? AlkuGramSettingsHeaderItem(theme: presentationData.theme, title: "AlkuGram", text: alkuGramVersionString()) : nil
            let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(page.title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
            let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: alkuGramSettingsEntries(settings: settings, bookmarkCount: bookmarkCount, isAdmin: isAdmin, page: page), style: .blocks, headerItem: headerItem)
            return (controllerState, (listState, arguments))
        }
        let bookmarkCount = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId).state
        |> map { $0.bookmarks.count }
        |> distinctUntilChanged
        #if ALKUGRAM_APPSTORE
        let signal = combineLatest(queue: .mainQueue(),
            context.sharedContext.presentationData,
            AlkuGramSettingsStore.shared.settings,
            bookmarkCount,
            alkuGramSettingsRefresh.get()
        )
        |> map { presentationData, settings, bookmarkCount, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
            return makeState(presentationData: presentationData, settings: settings, bookmarkCount: bookmarkCount, isAdmin: false)
        }
        #else
        let signal = combineLatest(queue: .mainQueue(),
            context.sharedContext.presentationData,
            AlkuGramSettingsStore.shared.settings,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
            AlkuGramChatRules.shared.rules,
            bookmarkCount,
            alkuGramSettingsRefresh.get()
        )
        |> map { presentationData, settings, accountPeer, _, bookmarkCount, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
            let isAdmin = accountPeer.flatMap { peer in
                peer.usernames.contains(where: { alkuGramAdminUsernames.contains($0.username.lowercased()) }) || peer.addressName.map { alkuGramAdminUsernames.contains($0.lowercased()) } == true
            } ?? false
            return makeState(presentationData: presentationData, settings: settings, bookmarkCount: bookmarkCount, isAdmin: isAdmin)
        }
        #endif
        return ItemListController(context: context, state: signal)
    }

    let controller = makeController(page: .main)
    arguments.openOrganizer = { [weak controller] in
        controller?.push(alkuGramOrganizerController(context: context))
    }
    arguments.openBookmarks = { [weak controller] in
        controller?.push(alkuGramBookmarksController(context: context))
    }
    arguments.openPage = { [weak controller] page in
        controller?.push(page == .island ? alkuGramIslandSettingsController(context: context) : makeController(page: page))
    }
    _ = alkuGramEqualizerRefreshObserver
    // Push notifications always come directly from Telegram (APNs certificate on my.telegram.org); the relay
    // screen is no longer offered, since two delivery paths at once notified every message twice.
    #if !ALKUGRAM_APPSTORE
    arguments.notificationDiagnostics = { [weak controller] in
        let accounts = context.sharedContext.activeAccountContexts
        |> take(1)
        let _ = (accounts |> deliverOnMainQueue).start(next: { accounts in
            var lines: [String] = []
            for (_, accountContext, _) in accounts.accounts {
                lines.append("acc rec=\(accountContext.account.id.int64) peer=\(accountContext.account.peerId.toInt64())")
            }
            UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
                for notification in notifications.prefix(12) {
                    let u = notification.request.content.userInfo
                    func v(_ key: String) -> String {
                        if let value = u[key] { return "\(value)" }
                        return "-"
                    }
                    let id = notification.request.identifier
                    lines.append("• id=\(id.prefix(8)) peer=\(v("peerId")) msg=\(v("msg_id")) rec=\(v("accountId")) to=\(v("accountPeerId")) from=\(v("from_id")) thr=\(v("threadId")) keys=\(u.keys.map { "\($0)" }.sorted().joined(separator: ","))")
                }
                if notifications.isEmpty {
                    lines.append(alkuL("Уведомлений на экране нет", "No delivered notifications", "屏幕上没有通知", "لا إشعارات مُسلَّمة على الشاشة"))
                }
                let text = lines.joined(separator: "\n")
                Queue.mainQueue().async {
                    UIPasteboard.general.string = text
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    alkuGramPresenter(controller)?.present(textAlertController(context: context, title: alkuL("Скопировано в буфер", "Copied", "已复制", "تم النسخ"), text: text, actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
                    let _ = presentationData
                }
            })
        })
    }
    #endif
    arguments.reportProblem = { [weak controller] in
        var report = AlkuGramDefaultsBackup.diagnosticsReport()
        UNUserNotificationCenter.current().getNotificationSettings(completionHandler: { settings in
            let status: String
            switch settings.authorizationStatus {
            case .authorized: status = "authorized"
            case .denied: status = "DENIED"
            case .notDetermined: status = "not asked"
            case .provisional: status = "provisional"
            case .ephemeral: status = "ephemeral"
            @unknown default: status = "unknown"
            }
            #if ALKUGRAM_APPSTORE
            let line = "notifications \(status), alerts \(settings.alertSetting == .enabled ? "on" : "OFF")\n"
            #else
            let line = "notifications \(status), alerts \(settings.alertSetting == .enabled ? "on" : "OFF"), relay \(AlkuGramWebPush.shared.isEnabled ? "on" : "off") \(AlkuGramWebPush.shared.status)\n"
            #endif
            Queue.mainQueue().async {
                report = line + report
            }
        })
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let text = alkuL("Отчёт о запусках AlkuGram уйдёт разработчику через @AlkuHelperbot. В нём модель телефона, версия iOS и сборки и что приложение сохранило с прошлых запусков: без сообщений, контактов и значений настроек. Опишите проблему в чате с ботом после отправки.", "A report of AlkuGram's launches goes to the developer via @AlkuHelperbot: the phone model, iOS and build versions and what the app kept from earlier launches — no messages, contacts or setting values. Describe the problem in the bot's chat after sending.", "AlkuGram 启动报告将通过 @AlkuHelperbot 发送给开发者：手机型号、iOS 和构建版本，以及应用从之前启动中保留的内容——不含消息、联系人或设置值。发送后请在机器人聊天中描述问题。", "سيُرسل تقرير تشغيل AlkuGram إلى المطوّر عبر @AlkuHelperbot: طراز الهاتف وإصدار iOS والبناء وما احتفظ به التطبيق من التشغيلات السابقة — بلا رسائل أو جهات اتصال أو قيم إعدادات. صف المشكلة في محادثة البوت بعد الإرسال.")
        alkuGramPresenter(controller)?.present(textAlertController(context: context, title: alkuL("Сообщить о проблеме", "Report a Problem", "报告问题", "الإبلاغ عن مشكلة"), text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: alkuL("Отправить", "Send", "发送", "إرسال"), action: {
                let _ = (context.engine.peers.resolvePeerByName(name: "AlkuHelperbot", referrer: nil)
                |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    if case let .result(peer) = result {
                        return .single(peer)
                    }
                    return .complete()
                }
                |> take(1)
                |> timeout(15.0, queue: Queue.mainQueue(), alternate: .single(nil))
                |> deliverOnMainQueue).start(next: { peer in
                    guard let peer else {
                        alkuGramPresenter(controller)?.present(textAlertController(context: context, title: nil, text: alkuL("Не удалось найти @AlkuHelperbot. Проверьте соединение.", "Couldn't find @AlkuHelperbot. Check your connection.", "找不到 @AlkuHelperbot。请检查网络连接。", "تعذّر العثور على @AlkuHelperbot. تحقق من الاتصال."), actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
                        return
                    }
                    let data = Data(report.utf8)
                    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
                    let id = Int64.random(in: Int64.min ... Int64.max)
                    let resource = LocalFileMediaResource(fileId: id, size: Int64(data.count), isSecretRelated: false)
                    context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)
                    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: Int64(data.count), attributes: [.FileName(fileName: "AlkuGram-diagnostics-\(build)-\(Int(Date().timeIntervalSince1970)).txt")], alternativeRepresentations: [])
                    let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                    let _ = (enqueueMessages(account: context.account, peerId: peer.id, messages: [message])
                    |> deliverOnMainQueue).start(next: { _ in
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        alkuGramPresenter(controller)?.present(UndoOverlayController(presentationData: presentationData, content: .succeed(text: alkuL("Отчёт отправлен в @AlkuHelperbot", "Report sent to @AlkuHelperbot", "报告已发送至 @AlkuHelperbot", "أُرسل التقرير إلى @AlkuHelperbot"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                    })
                })
            })
        ]), in: .window(.root))
    }
    arguments.resetHints = { [weak controller] in
        AlkuGramHints.shared.resetAll()
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        #if ALKUGRAM_APPSTORE
        alkuGramPresenter(controller)?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Подсказки AlkuGram появятся снова", "AlkuGram tips will show again", "AlkuGram 提示会再次显示", "ستظهر نصائح AlkuGram مجددًا"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        #else
        alkuGramPresenter(controller)?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Подсказки снова появятся на экранах, где есть скрытые возможности", "Tips will show again on screens with hidden features", "带有隐藏功能的屏幕会再次显示提示", "ستظهر النصائح مجددًا على الشاشات التي تحتوي ميزات مخفية"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
        #endif
    }
    #if !ALKUGRAM_APPSTORE
    arguments.openUpdate = {
        if let url = UserDefaults.standard.string(forKey: "alkugram.update.latestUrl"), !url.isEmpty {
            context.sharedContext.applicationBindings.openUrl(url)
        }
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    arguments.openLockInterval = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Сколько защищённый чат или папка остаются открытыми после Face ID. «До сворачивания» — пока вы не выйдете из AlkuGram.", "How long a locked chat or folder stays open after Face ID. “Until App Closes” — until you leave AlkuGram.", "Face ID 后锁定聊天或文件夹保持打开的时长。「直到关闭应用」— 直到你退出 AlkuGram。", "مدة بقاء محادثة أو مجلد مقفل مفتوحًا بعد Face ID. «حتى إغلاق التطبيق» — حتى تغادر AlkuGram."))]
        for value in alkuGramLockIntervals {
            items.append(ActionSheetButtonItem(title: alkuGramLockIntervalTitle(value), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramChatRules.shared.lockInterval = value
                alkuGramSettingsRefresh.set(alkuGramSettingsRefreshCounter.modify { $0 + 1 })
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    #if !ALKUGRAM_APPSTORE
    arguments.openRestoreChats = { [weak controller] in
        (controller?.navigationController as? NavigationController)?.pushViewController(alkuGramRestoreChatsController(context: context))
    }
    arguments.openDeletedStorage = { [weak controller] in
        (controller?.navigationController as? NavigationController)?.pushViewController(alkuGramDeletedStorageController(context: context))
    }
    #endif
    arguments.openHiddenChats = { [weak controller] in
        alkuGramOpenHiddenChats(context: context, navigationController: controller?.navigationController as? NavigationController)
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    arguments.openAdmin = { [weak controller] in
        if let factory = alkuGramAdminControllerFactory {
            (controller?.navigationController as? NavigationController)?.pushViewController(factory(context))
        }
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    arguments.openPlugins = { [weak controller] in
        if let factory = alkuGramPluginsControllerFactory {
            (controller?.navigationController as? NavigationController)?.pushViewController(factory(context))
        }
    }
    #endif
    arguments.openUnreadButton = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Где показывать стрелку вверх, которая возвращает к первому непрочитанному сообщению.", "Where to show the up arrow that jumps back to the first unread message.", "显示返回首条未读消息的向上箭头的位置。", "أين تُعرض السهم لأعلى الذي يعود إلى أول رسالة غير مقروءة."))]
        for (mode, ru, en, zh, ar) in alkuGramUnreadButtonModes {
            items.append(ActionSheetButtonItem(title: alkuL(ru, en, zh, ar), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.unreadButtonMode = mode
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    arguments.openTransferSpeed = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Если сервер Telegram начнёт ограничивать загрузку, скорость автоматически снизится на ступень.", "If Telegram’s server starts limiting transfers, the speed drops one step automatically.", "若 Telegram 服务器开始限制传输，速度会自动降低一级。", "إن بدأ خادم Telegram بتقييد النقل، تنخفض السرعة تلقائيًا بدرجة واحدة."))]
        for (value, ru, en, zh, ar, ruHint, enHint, zhHint, arHint) in alkuGramTransferSpeeds {
            items.append(ActionSheetButtonItem(title: "\(alkuL(ru, en, zh, ar)) — \(alkuL(ruHint, enHint, zhHint, arHint))", color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.transferSpeed = value
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    #if !ALKUGRAM_APPSTORE
    arguments.setHiddenMessages = { value in
        AlkuGramHidden.shared.isEnabled = value
        // Off takes this device's key out of the directory, on puts it back: nobody seals for a device that left.
        let _ = (value ? AlkuGramHidden.shared.registerIfNeeded(engine: context.engine, force: true) : AlkuGramHidden.shared.unregister(engine: context.engine)).start()
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    arguments.openToncenterKey = { [weak controller] in
        alkuGramOpenToncenterKeyMenu(context: context, present: { [weak controller] c in
            alkuGramPresenter(controller)?.present(c, in: .window(.root))
        })
        let _ = controller
    }
    #endif
    #if !ALKUGRAM_APPSTORE
    arguments.openHiddenCovers = { [weak controller] in
        controller?.push(alkuGramHiddenCoversController(context: context))
    }
    #endif
    arguments.openEqualizer = { [weak controller] in
        controller?.push(AlkuGramEqualizerController(context: context))
    }
    arguments.openTranslator = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Окно перевода — всегда Telegram. Меняется только то, кто переводит текст.", "The translation sheet is always Telegram's. Only what translates the text changes.", "翻译面板始终是 Telegram 的。仅翻译文本的方式会改变。", "ورقة الترجمة دائمًا من Telegram. يتغير فقط ما يترجم النص."))]
        let options: [(Bool, String, String)] = [
            (false, alkuL("Telegram — серверы Telegram", "Telegram — Telegram's servers", "Telegram — Telegram 服务器", "Telegram — خوادم Telegram"), ""),
            (true, alkuL("Apple — на iPhone, без интернета", "Apple — on the iPhone, offline", "Apple — 在 iPhone 上，离线可用", "Apple — على iPhone، دون اتصال"), "")
        ]
        for (isApple, title, _) in options {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak actionSheet, weak controller] in
                actionSheet?.dismissAnimated()
                var appleAvailable = false
                if #available(iOS 18.0, *) {
                    appleAvailable = true
                }
                if isApple && !appleAvailable {
                    alkuGramPresenter(controller)?.present(textAlertController(context: context, title: nil, text: alkuL("Переводчик Apple работает с iOS 18.", "Apple's translator needs iOS 18.", "Apple 翻译需要 iOS 18。", "مترجم Apple يتطلب iOS 18."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    return
                }
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.localTranslation = isApple
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    #if !ALKUGRAM_APPSTORE
    arguments.openExplorer = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Где открывать адреса кошельков и транзакции.", "Where to open wallet addresses and transactions.", "钱包地址与交易在何处打开。", "أين تُفتح عناوين المحفظة والمعاملات."))]
        for (value, title) in alkuGramExplorers {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.explorer = value
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    #endif
    arguments.openLongText = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Что делать, если текст сообщения длиннее 4096 символов — лимита Telegram.", "What to do when a message is longer than 4096 characters — Telegram’s limit.", "消息超过 4096 个字符时该怎么办——Telegram 的限制。", "ماذا تفعل عندما تتجاوز الرسالة 4096 حرفًا — حد Telegram."))]
        for (mode, title) in [(0, alkuL("Спрашивать", "Ask", "询问", "اسأل")), (1, alkuL("Всегда отправлять файлом .txt", "Always Send as .txt File", "始终以 .txt 文件发送", "الإرسال دائمًا كملف ‎.txt")), (2, alkuL("Разбивать на сообщения, как в Telegram", "Split into Messages, as in Telegram", "像 Telegram 一样拆成多条消息", "تقسيم إلى رسائل، كما في Telegram"))] {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.longTextMode = mode
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    arguments.openDeleteUnread = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Если собеседник не прочитал ваше сообщение за выбранное время, оно удалится у обоих. Только личные чаты с людьми. Работает, пока AlkuGram запущен, в том числе в фоне; просроченные сообщения удалятся при следующем открытии.", "If the other person hasn’t read your message within the chosen time, it is deleted for both sides. Private chats with people only. Works while AlkuGram is running, including in the background; overdue messages are deleted the next time you open the app.", "若对方在选定时间内未读你的消息，双方将一并删除。仅限与他人的私聊。AlkuGram 运行期间有效，包括后台；过期消息在你下次打开应用时删除。", "إن لم يقرأ الطرف الآخر رسالتك خلال الوقت المختار، تُحذف لكلا الطرفين. محادثات خاصة مع أشخاص فقط. يعمل ما دام AlkuGram يعمل، بما في ذلك الخلفية؛ تُحذف المتأخرة عند الفتح التالي."))]
        for value in [0, 30, 60, 300, 900, 3600, 21600, 86400] {
            items.append(ActionSheetButtonItem(title: alkuGramDeleteUnreadTitle(value), color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.deleteUnreadAfter = value
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    arguments.openMentionBotsLimit = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Сколько недавних инлайн-ботов показывать, когда в поле ввода только «@». Если начать набирать имя, подходящие боты найдутся все.", "How many recent inline bots to show when the input field contains only “@”. Once you start typing a name, all matching bots are found.", "输入框仅含「@」时显示多少最近用过的内联机器人。开始输入名称后会找到所有匹配的机器人。", "كم بوتًا مضمنًا حديثًا عند احتواء حقل الإدخال على «@» فقط. عند كتابة الاسم تُعثر على كل البوتات المطابقة."))]
        for value in [0, 1, 2, 3, 5, 10] {
            items.append(ActionSheetButtonItem(title: value == 0 ? alkuL("Не показывать", "Don’t Show", "不显示", "لا تعرض") : "\(value)", color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.mentionInlineBotsLimit = value
                    return settings
                }
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        alkuGramPresenter(controller)?.present(actionSheet, in: .window(.root))
    }
    return controller
}

/// AlkuGram: replaces story subscriptions with an empty list while "hide stories" is on.
func alkuGramFilterStorySubscriptions(_ signal: Signal<EngineStorySubscriptions, NoError>) -> Signal<EngineStorySubscriptions, NoError> {
    return combineLatest(
        signal,
        AlkuGramSettingsStore.shared.settings
        |> map { $0.hideStories }
        |> distinctUntilChanged
    )
    |> map { subscriptions, hideStories -> EngineStorySubscriptions in
        if hideStories {
            return EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil)
        }
        return subscriptions
    }
}
