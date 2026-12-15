import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

private enum BackgroundSettingsSection: Int32 {
    case master
    case keepAlive
    case liveActivity
    case blocks
}

private enum BackgroundSettingsEntry: ItemListNodeEntry {
    case master(Bool)
    case masterFooter
    #if !ALKUGRAM_APPSTORE
    case keepAliveHeader
    case keepAlive(Bool, Bool)
    case limit(Int32, Int, String, Bool)
    case keepAliveFooter
    #endif
    case liveActivityHeader
    case liveActivity(Bool, Bool)
    case liveActivityAlways(Bool, Bool)
    case liveActivityFooter
    case blocksHeader
    case block(Int32, WritableKeyPath<AlkuGramSettings, Bool>, String, String, Bool, Bool)
    case blocksFooter

    var section: ItemListSectionId {
        switch self {
        case .master, .masterFooter:
            return BackgroundSettingsSection.master.rawValue
        #if !ALKUGRAM_APPSTORE
        case .keepAliveHeader, .keepAlive, .limit, .keepAliveFooter:
            return BackgroundSettingsSection.keepAlive.rawValue
        #endif
        case .liveActivityHeader, .liveActivity, .liveActivityAlways, .liveActivityFooter:
            return BackgroundSettingsSection.liveActivity.rawValue
        case .blocksHeader, .block, .blocksFooter:
            return BackgroundSettingsSection.blocks.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .master: return 0
        case .masterFooter: return 1
        #if !ALKUGRAM_APPSTORE
        case .keepAliveHeader: return 10
        case .keepAlive: return 11
        case let .limit(index, _, _, _): return 12 + index
        case .keepAliveFooter: return 19
        #endif
        case .liveActivityHeader: return 20
        case .liveActivity: return 21
        case .liveActivityAlways: return 22
        case .liveActivityFooter: return 23
        case .blocksHeader: return 30
        case let .block(index, _, _, _, _, _): return 31 + index
        case .blocksFooter: return 99
        }
    }

    static func ==(lhs: BackgroundSettingsEntry, rhs: BackgroundSettingsEntry) -> Bool {
        switch lhs {
        case let .master(value):
            if case .master(value) = rhs { return true } else { return false }
        #if !ALKUGRAM_APPSTORE
        case let .keepAlive(value, enabled):
            if case .keepAlive(value, enabled) = rhs { return true } else { return false }
        case let .limit(index, minutes, title, checked):
            if case .limit(index, minutes, title, checked) = rhs { return true } else { return false }
        #endif
        case let .liveActivity(value, enabled):
            if case .liveActivity(value, enabled) = rhs { return true } else { return false }
        case let .liveActivityAlways(value, enabled):
            if case .liveActivityAlways(value, enabled) = rhs { return true } else { return false }
        case let .block(index, _, title, text, value, enabled):
            if case .block(index, _, title, text, value, enabled) = rhs { return true } else { return false }
        default:
            return lhs.stableId == rhs.stableId
        }
    }

    static func <(lhs: BackgroundSettingsEntry, rhs: BackgroundSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let set = arguments as! (WritableKeyPath<AlkuGramSettings, Bool>, Bool) -> Void
        func toggle(_ title: String, _ text: String, _ value: Bool, _ enabled: Bool, _ keyPath: WritableKeyPath<AlkuGramSettings, Bool>) -> ListViewItem {
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, text: text, textColor: .primary, value: value, enabled: enabled, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                set(keyPath, value)
            })
        }
        switch self {
        case let .master(value):
            return toggle(alkuL("Фоновая активность", "Background Activity", "后台活动", "النشاط في الخلفية"), alkuL("Работа AlkuGram после сворачивания", "AlkuGram keeps working after you leave the app", "离开应用后 AlkuGram 继续在后台运行", "يواصل AlkuGram العمل بعد مغادرة التطبيق"), value, true, \.backgroundActivityEnabled)
        case .masterFooter:
        #if ALKUGRAM_APPSTORE
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Если выключить, AlkuGram засыпает сразу после сворачивания: файлы не догружаются, а островок не обновляется.", "When off, AlkuGram sleeps as soon as you leave it: files stop loading and the island stops updating.", "关闭后，离开应用时 AlkuGram 会立即休眠：文件停止加载，灵动岛不再更新。", "عند الإيقاف، يتوقف AlkuGram فور مغادرته: يتوقف تحميل الملفات ولا تُحدَّث الجزيرة.")), sectionId: self.section)
        #else
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Если выключить, AlkuGram засыпает сразу после сворачивания: файлы не догружаются, вечная активность и «всегда в сети» останавливаются, островок не обновляется, а сообщения, которые пришли и были удалены, пока приложение спало, не сохранятся.", "When off, AlkuGram sleeps as soon as you leave it: files stop uploading, endless activity and “always online” stop, the island stops updating, and messages that arrive and get deleted while the app sleeps won’t be saved.", "关闭后，AlkuGram 在你离开后立即休眠：文件停止上传，持续活动和「始终在线」停止，灵动岛不再更新，应用休眠期间到达并被删除的消息不会保存。", "عند الإيقاف، ينام AlkuGram فور مغادرتك: تتوقف رفع الملفات والنشاط الدائم و«متصل دائمًا»، وتتوقف الجزيرة عن التحديث، والرسائل التي تصل وتُحذف أثناء نوم التطبيق لن تُحفظ.")), sectionId: self.section)
        #endif
        #if !ALKUGRAM_APPSTORE
        case .keepAliveHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("РАБОТА В ФОНЕ", "BACKGROUND WORK", "后台工作", "العمل في الخلفية"), sectionId: self.section)
        case let .keepAlive(value, enabled):
            return toggle(alkuL("Не засыпать", "Stay Awake", "保持唤醒", "البقاء مستيقظاً"), alkuL("Пока отправляются файлы, работает вечная активность или «всегда в сети»", "While files are uploading, endless activity or “always online” is on", "文件上传期间，会持续显示活动或「始终在线」", "أثناء رفع الملفات، يكون النشاط المتواصل أو «متصل دائمًا» مفعّلًا"), value, enabled, \.keepAliveInBackground)
        case let .limit(_, minutes, title, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.backgroundLimitMinutes = minutes
                    return settings
                }
            })
        case .keepAliveFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Приложение тихо проигрывает тишину и не мешает музыке. Это главный расход батареи AlkuGram в фоне. С ограничением по времени приложение ждёт новые сообщения столько, сколько выбрано, и потом засыпает до следующего открытия — уведомления после этого не приходят. Отправка файлов и вечная активность ограничением не прерываются.", "The app quietly plays silence and doesn’t interrupt your music. This is AlkuGram’s main battery cost in the background. With a time limit the app waits for new messages for the chosen time and then sleeps until you open it again — no notifications after that. File uploads and endless activity are not cut off by the limit.", "应用在后台安静播放静音，不会打断你的音乐。这是 AlkuGram 在后台主要的电池消耗。启用时间限制后，应用会在所选时间内等待新消息，然后休眠直到你再次打开——之后不再收到通知。文件上传和持续活动不受该限制中断。", "يشغّل التطبيق صمتًا بهدوء ولا يقطع موسيقاك. هذا أبرز استهلاك بطارية AlkuGram في الخلفية. مع حد زمني ينتظر التطبيق رسائل جديدة للمدة المختارة ثم ينام حتى تعيد فتحه — لا إشعارات بعد ذلك. رفع الملفات والنشاط الدائم لا يُقطعان بالحد.")), sectionId: self.section)
        #endif
        case .liveActivityHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОСТРОВОК И ЭКРАН БЛОКИРОВКИ", "ISLAND AND LOCK SCREEN", "灵动岛与锁定屏幕", "الجزيرة وشاشة القفل"), sectionId: self.section)
        case let .liveActivity(value, enabled):
            return toggle(alkuL("Показывать в островке", "Show in Dynamic Island", "在灵动岛显示", "إظهار في الجزيرة الديناميكية"), alkuL("Прогресс и быстрые действия в Dynamic Island и на экране блокировки", "Progress and quick actions in the Dynamic Island and on the Lock Screen", "在动态岛和锁定屏幕上显示进度和快捷操作", "التقدم والإجراءات السريعة في الجزيرة الديناميكية وعلى شاشة القفل"), value, enabled, \.liveActivityEnabled)
        case let .liveActivityAlways(value, enabled):
            return toggle(alkuL("Всегда в фоне", "Always in Background", "始终在后台", "دائماً في الخلفية"), alkuL("Иначе — только пока идёт отправка, загрузка или активность", "Otherwise only while uploading, downloading or an activity is running", "否则仅在上传、下载或活动进行期间", "وإلا فقط أثناء الرفع أو التنزيل أو أثناء نشاط جارٍ"), value, enabled, \.liveActivityAlways)
        case .liveActivityFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Нажмите и удерживайте островок, чтобы развернуть меню с действиями.", "Touch and hold the island to expand the menu with actions.", "触按并按住灵动岛以展开操作菜单。", "المس الجزيرة مطولًا لتوسيع القائمة مع الإجراءات.")), sectionId: self.section)
        case .blocksHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ЧТО ПОКАЗЫВАТЬ", "WHAT TO SHOW", "显示内容", "ما الذي تُعرض"), sectionId: self.section)
        case let .block(_, keyPath, title, text, value, enabled):
            return toggle(title, text, value, enabled, keyPath)
        case .blocksFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Блоки показываются в развёрнутом островке и на экране блокировки в этом порядке.", "Blocks appear in the expanded island and on the Lock Screen in this order.", "模块按此顺序显示在展开的灵动岛与锁定屏幕上。", "تظهر الكتل في الجزيرة الموسّعة وشاشة القفل بهذا الترتيب.")), sectionId: self.section)
        }
    }
}

private func backgroundSettingsEntries(_ settings: AlkuGramSettings) -> [BackgroundSettingsEntry] {
    let master = settings.backgroundActivityEnabled
    let liveActivity = master && settings.liveActivityEnabled
    var entries: [BackgroundSettingsEntry] = [
        .master(master),
        .masterFooter,
    ]
    #if !ALKUGRAM_APPSTORE
    if !AlkuGramSettingsStore.isAppStoreBuild {
        entries.append(.keepAliveHeader)
        entries.append(.keepAlive(settings.keepAliveInBackground, master))
        entries += [
            .limit(0, 0, alkuL("Ждать сообщения всегда", "Wait for Messages Always", "始终等待消息", "انتظار الرسائل دائمًا"), settings.backgroundLimitMinutes == 0),
            .limit(1, 15, alkuL("15 минут после сворачивания", "15 Minutes After Leaving", "离开应用 15 分钟后", "بعد 15 دقيقة من المغادرة"), settings.backgroundLimitMinutes == 15),
            .limit(2, 60, alkuL("1 час", "1 Hour", "1 小时", "ساعة واحدة"), settings.backgroundLimitMinutes == 60),
            .limit(3, 180, alkuL("3 часа", "3 Hours", "3 小时", "3 ساعات"), settings.backgroundLimitMinutes == 180),
            .keepAliveFooter,
        ]
    }
    #endif
    entries += [
        .liveActivityHeader,
        .liveActivity(settings.liveActivityEnabled, master),
        .liveActivityAlways(settings.liveActivityAlways, liveActivity),
        .liveActivityFooter,
        .blocksHeader
    ]
    var blocks: [(WritableKeyPath<AlkuGramSettings, Bool>, String, String)] = []
    #if ALKUGRAM_APPSTORE
    blocks.append((\.liveActivityMessages, alkuL("Новые сообщения", "New Messages", "新消息", "رسائل جديدة"), alkuL("Выпадают из островка, пока AlkuGram ещё работает в фоне, нажатие открывает сообщение", "Pop out of the island while AlkuGram is still running in the background, tapping opens the message", "AlkuGram 仍在后台运行时从灵动岛弹出，点按打开消息", "تخرج من الجزيرة ما دام AlkuGram يعمل في الخلفية، النقر يفتح الرسالة")))
    #else
    blocks.append((\.liveActivityMessages, alkuL("Новые сообщения", "New Messages", "新消息", "رسائل جديدة"), alkuL("Выпадают из островка, нажатие открывает сообщение. Замена пуш-уведомлениям: AlkuGram будет постоянно работать в фоне и тратить больше батареи", "Pop out of the island, tapping opens the message. A stand-in for push notifications: AlkuGram stays running in the background and uses more battery", "从灵动岛弹出，点按打开消息。可代替推送通知：AlkuGram 会持续在后台运行并更耗电", "تخرج من الجزيرة، النقر يفتح الرسالة. بديل للإشعارات: يبقى AlkuGram في الخلفية ويستهلك بطارية أكثر")))
    #endif
    blocks.append((\.liveActivityUploads, alkuL("Отправка файлов", "Uploading Files", "正在上传文件", "جارٍ رفع الملفات"), alkuL("Сколько файлов, процент, скорость, сколько осталось, «Отменить»", "Number of files, percent, speed, time left, “Cancel”", "文件数、百分比、速度、剩余时间、「取消」", "عدد الملفات، النسبة، السرعة، الوقت المتبقي، «إلغاء»")))
    #if !ALKUGRAM_APPSTORE
    blocks.append((\.liveActivityChatActivity, alkuL("Вечная активность", "Endless Activity", "持续在线", "نشاط دائم"), alkuL("«Печатает… в чате», таймер, «Остановить»", "“Typing… in chat”, timer, “Stop”", "「正在聊天中输入…」、计时器、「停止」", "«يكتب… في الدردشة»، مؤقت، «إيقاف»")))
    blocks.append((\.liveActivityToggles, alkuL("Быстрые переключатели", "Quick Toggles", "快捷开关", "مفاتيح سريعة"), alkuL("Spy-режим, невидимка, «всегда в сети»", "Spy mode, ghost mode, “always online”", "Spy 模式、隐身模式、「始终在线」", "وضع Spy، وضع الشبح، «متصل دائمًا»")))
    #endif
    blocks.append((\.liveActivityConnection, alkuL("Подключение", "Connection", "连接", "الاتصال"), alkuL("В сети / подключение / обновление и время в фоне", "Online / connecting / updating and time in background", "在线 / 连接中 / 更新及后台时间", "متصل / جارٍ الاتصال / التحديث والوقت في الخلفية")))
    blocks.append((\.liveActivityUnread, alkuL("Непрочитанные", "Unread", "未读", "غير مقروء"), alkuL("Общее число непрочитанных", "Total unread count", "未读消息总数", "إجمالي غير المقروء")))
    blocks.append((\.liveActivityDownloads, alkuL("Скачивание файлов", "Downloading Files", "正在下载文件", "جارٍ تنزيل الملفات"), alkuL("Прогресс загрузок из чатов", "Progress of downloads from chats", "来自聊天的下载进度", "تقدّم التنزيلات من الدردشات")))
    for (index, block) in blocks.enumerated() {
        entries.append(.block(Int32(index), block.0, block.1, block.2, settings[keyPath: block.0], liveActivity))
    }
    entries.append(.blocksFooter)
    return entries
}

/// alkuL("Фоновая активность", "Background Activity", "后台活动", "النشاط في الخلفية") screen, opened from the main Settings list.
public func alkuGramBackgroundSettingsController(context: AccountContext) -> ViewController {
    let set: (WritableKeyPath<AlkuGramSettings, Bool>, Bool) -> Void = { keyPath, value in
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings[keyPath: keyPath] = value
            return settings
        }
    }
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        AlkuGramSettingsStore.shared.settings
    )
    |> map { presentationData, settings -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Фоновая активность", "Background Activity", "后台活动", "النشاط في الخلفية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: backgroundSettingsEntries(settings), style: .blocks)
        return (controllerState, (listState, set))
    }
    return ItemListController(context: context, state: signal)
}
