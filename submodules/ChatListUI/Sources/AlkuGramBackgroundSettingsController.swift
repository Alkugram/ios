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
    case keepAliveHeader
    case keepAlive(Bool, Bool)
    case limit(Int32, Int, String, Bool)
    case keepAliveFooter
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
        case .keepAliveHeader, .keepAlive, .limit, .keepAliveFooter:
            return BackgroundSettingsSection.keepAlive.rawValue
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
        case .keepAliveHeader: return 10
        case .keepAlive: return 11
        case let .limit(index, _, _, _): return 12 + index
        case .keepAliveFooter: return 19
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
        case let .keepAlive(value, enabled):
            if case .keepAlive(value, enabled) = rhs { return true } else { return false }
        case let .limit(index, minutes, title, checked):
            if case .limit(index, minutes, title, checked) = rhs { return true } else { return false }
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
            return toggle(alkuL("Фоновая активность", "Background Activity"), alkuL("Работа AlkuGram после сворачивания", "AlkuGram keeps working after you leave the app"), value, true, \.backgroundActivityEnabled)
        case .masterFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Если выключить, AlkuGram засыпает сразу после сворачивания: файлы не догружаются, вечная активность и «всегда в сети» останавливаются, островок не обновляется, а сообщения, которые пришли и были удалены, пока приложение спало, не сохранятся.", "When off, AlkuGram sleeps as soon as you leave it: files stop uploading, endless activity and “always online” stop, the island stops updating, and messages that arrive and get deleted while the app sleeps won’t be saved.")), sectionId: self.section)
        case .keepAliveHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("РАБОТА В ФОНЕ", "BACKGROUND WORK"), sectionId: self.section)
        case let .keepAlive(value, enabled):
            return toggle(alkuL("Не засыпать", "Stay Awake"), alkuL("Пока отправляются файлы, работает вечная активность или «всегда в сети»", "While files are uploading, endless activity or “always online” is on"), value, enabled, \.keepAliveInBackground)
        case let .limit(_, minutes, title, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.backgroundLimitMinutes = minutes
                    return settings
                }
            })
        case .keepAliveFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Приложение тихо проигрывает тишину и не мешает музыке. Это главный расход батареи AlkuGram в фоне. С ограничением по времени приложение ждёт новые сообщения столько, сколько выбрано, и потом засыпает до следующего открытия — уведомления после этого не приходят. Отправка файлов и вечная активность ограничением не прерываются.", "The app quietly plays silence and doesn’t interrupt your music. This is AlkuGram’s main battery cost in the background. With a time limit the app waits for new messages for the chosen time and then sleeps until you open it again — no notifications after that. File uploads and endless activity are not cut off by the limit.")), sectionId: self.section)
        case .liveActivityHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОСТРОВОК И ЭКРАН БЛОКИРОВКИ", "ISLAND AND LOCK SCREEN"), sectionId: self.section)
        case let .liveActivity(value, enabled):
            return toggle(alkuL("Показывать в островке", "Show in Dynamic Island"), alkuL("Прогресс и быстрые действия в Dynamic Island и на экране блокировки", "Progress and quick actions in the Dynamic Island and on the Lock Screen"), value, enabled, \.liveActivityEnabled)
        case let .liveActivityAlways(value, enabled):
            return toggle(alkuL("Всегда в фоне", "Always in Background"), alkuL("Иначе — только пока идёт отправка, загрузка или активность", "Otherwise only while uploading, downloading or an activity is running"), value, enabled, \.liveActivityAlways)
        case .liveActivityFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Нажмите и удерживайте островок, чтобы развернуть меню с действиями.", "Touch and hold the island to expand the menu with actions.")), sectionId: self.section)
        case .blocksHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ЧТО ПОКАЗЫВАТЬ", "WHAT TO SHOW"), sectionId: self.section)
        case let .block(_, keyPath, title, text, value, enabled):
            return toggle(title, text, value, enabled, keyPath)
        case .blocksFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Блоки показываются в развёрнутом островке и на экране блокировки в этом порядке.", "Blocks appear in the expanded island and on the Lock Screen in this order.")), sectionId: self.section)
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
    if !AlkuGramSettingsStore.isAppStoreBuild {
        entries.append(.keepAliveHeader)
        entries.append(.keepAlive(settings.keepAliveInBackground, master))
        entries += [
            .limit(0, 0, alkuL("Ждать сообщения всегда", "Wait for Messages Always"), settings.backgroundLimitMinutes == 0),
            .limit(1, 15, alkuL("15 минут после сворачивания", "15 Minutes After Leaving"), settings.backgroundLimitMinutes == 15),
            .limit(2, 60, alkuL("1 час", "1 Hour"), settings.backgroundLimitMinutes == 60),
            .limit(3, 180, alkuL("3 часа", "3 Hours"), settings.backgroundLimitMinutes == 180),
            .keepAliveFooter,
        ]
    }
    entries += [
        .liveActivityHeader,
        .liveActivity(settings.liveActivityEnabled, master),
        .liveActivityAlways(settings.liveActivityAlways, liveActivity),
        .liveActivityFooter,
        .blocksHeader
    ]
    let blocks: [(WritableKeyPath<AlkuGramSettings, Bool>, String, String)] = [
        (\.liveActivityMessages, alkuL("Новые сообщения", "New Messages"), alkuL("Выпадают из островка, нажатие открывает сообщение. Замена пуш-уведомлениям: AlkuGram будет постоянно работать в фоне и тратить больше батареи", "Pop out of the island, tapping opens the message. A stand-in for push notifications: AlkuGram stays running in the background and uses more battery")),
        (\.liveActivityUploads, alkuL("Отправка файлов", "Uploading Files"), alkuL("Сколько файлов, процент, скорость, сколько осталось, «Отменить»", "Number of files, percent, speed, time left, “Cancel”")),
        (\.liveActivityChatActivity, alkuL("Вечная активность", "Endless Activity"), alkuL("«Печатает… в чате», таймер, «Остановить»", "“Typing… in chat”, timer, “Stop”")),
        (\.liveActivityToggles, alkuL("Быстрые переключатели", "Quick Toggles"), alkuL("Spy-режим, невидимка, «всегда в сети»", "Spy mode, ghost mode, “always online”")),
        (\.liveActivityConnection, alkuL("Подключение", "Connection"), alkuL("В сети / подключение / обновление и время в фоне", "Online / connecting / updating and time in background")),
        (\.liveActivityUnread, alkuL("Непрочитанные", "Unread"), alkuL("Общее число непрочитанных", "Total unread count")),
        (\.liveActivityDownloads, alkuL("Скачивание файлов", "Downloading Files"), alkuL("Прогресс загрузок из чатов", "Progress of downloads from chats"))
    ]
    for (index, block) in blocks.enumerated() {
        entries.append(.block(Int32(index), block.0, block.1, block.2, settings[keyPath: block.0], liveActivity))
    }
    entries.append(.blocksFooter)
    return entries
}

/// alkuL("Фоновая активность", "Background Activity") screen, opened from the main Settings list.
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
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Фоновая активность", "Background Activity")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: backgroundSettingsEntries(settings), style: .blocks)
        return (controllerState, (listState, set))
    }
    return ItemListController(context: context, state: signal)
}
