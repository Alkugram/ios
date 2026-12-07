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
    let setIslandStyle: (Int) -> Void
    var openMentionBotsLimit: () -> Void = {}
    var openPlugins: () -> Void = {}
    var resetHints: () -> Void = {}
    var notificationDiagnostics: () -> Void = {}
    var openDeleteUnread: () -> Void = {}
    var openLongText: () -> Void = {}
    var openUnreadButton: () -> Void = {}
    var openExplorer: () -> Void = {}
    var openTransferSpeed: () -> Void = {}
    var openTranslator: () -> Void = {}
    var openEqualizer: () -> Void = {}
    var openUpdate: () -> Void = {}
    var openHiddenChats: () -> Void = {}
    var openLockInterval: () -> Void = {}
    var openToncenterKey: () -> Void = {}
    var openHiddenCovers: () -> Void = {}
    var setHiddenMessages: (Bool) -> Void = { _ in }

    init(toggle: @escaping (WritableKeyPath<AlkuGramSettings, Bool>, Bool) -> Void, setIslandStyle: @escaping (Int) -> Void) {
        self.toggle = toggle
        self.setIslandStyle = setIslandStyle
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
}

private enum AlkuGramToggle: Int32, CaseIterable {
    case spyMode
    case askSpyStories
    case ghostMode
    case alwaysOnline
    case unreadCountOnAvatars
    case showSecondsInTime
    case showDeletedMark
    case dimDeletedMessages
    case showEditedMark
    case showEditHistory
    case smartEditHistory
    case hideGroupAvatars
    case hideStories
    case buttonContextMenu
    case hideAds
    case disableBotWidgets
    case islandCaption
    case keepAliveInBackground
    case hideWallet
    case trackBotMessages
    case hideExpiredSubscriptions
    case showViewsGain
    case showMessageIds
    case voiceAsText
    case shareRegistrationDates
    case ignoreCopyProtection
    case massBlockSkipContacts
    case massBlockSkipAdmins
    case massBlockSkipBots
    case showAlkuGramPresence
    case showNumberOwnerWallet
    case giftMarketPrices

    var keyPath: WritableKeyPath<AlkuGramSettings, Bool> {
        switch self {
        case .spyMode: return \.spyMode
        case .askSpyStories: return \.askSpyStories
        case .ghostMode: return \.ghostMode
        case .alwaysOnline: return \.alwaysOnline
        case .unreadCountOnAvatars: return \.unreadCountOnAvatars
        case .showSecondsInTime: return \.showSecondsInTime
        case .showDeletedMark: return \.showDeletedMark
        case .dimDeletedMessages: return \.dimDeletedMessages
        case .showEditedMark: return \.showEditedMark
        case .showEditHistory: return \.showEditHistory
        case .smartEditHistory: return \.smartEditHistory
        case .hideGroupAvatars: return \.hideGroupAvatars
        case .hideStories: return \.hideStories
        case .buttonContextMenu: return \.buttonContextMenu
        case .hideAds: return \.hideAds
        case .disableBotWidgets: return \.disableBotWidgets
        case .islandCaption: return \.islandCaption
        case .keepAliveInBackground: return \.keepAliveInBackground
        case .hideWallet: return \.hideWallet
        case .trackBotMessages: return \.trackBotMessages
        case .hideExpiredSubscriptions: return \.hideExpiredSubscriptions
        case .showViewsGain: return \.showViewsGain
        case .showMessageIds: return \.showMessageIds
        case .voiceAsText: return \.voiceAsText
        case .shareRegistrationDates: return \.shareRegistrationDates
        case .ignoreCopyProtection: return \.ignoreCopyProtection
        case .massBlockSkipContacts: return \.massBlockSkipContacts
        case .massBlockSkipAdmins: return \.massBlockSkipAdmins
        case .massBlockSkipBots: return \.massBlockSkipBots
        case .showAlkuGramPresence: return \.showAlkuGramPresence
        case .showNumberOwnerWallet: return \.showNumberOwnerWallet
        case .giftMarketPrices: return \.giftMarketPrices
        }
    }

    var section: AlkuGramSettingsSection {
        switch self {
        case .spyMode, .askSpyStories, .ghostMode, .alwaysOnline, .showAlkuGramPresence, .shareRegistrationDates:
            return .privacy
        case .keepAliveInBackground:
            return .island
        case .unreadCountOnAvatars, .buttonContextMenu, .hideAds, .disableBotWidgets, .showViewsGain, .ignoreCopyProtection, .voiceAsText:
            return .chats
        case .showDeletedMark, .dimDeletedMessages, .showEditedMark, .showEditHistory, .smartEditHistory, .trackBotMessages:
            return .editsAndDeletes
        case .islandCaption:
            return .island
        case .massBlockSkipContacts, .massBlockSkipAdmins, .massBlockSkipBots:
            return .massBlock
        case .showSecondsInTime, .hideGroupAvatars, .hideStories, .hideWallet, .hideExpiredSubscriptions, .showMessageIds, .showNumberOwnerWallet, .giftMarketPrices:
            return .appearance
        }
    }

    var title: String {
        switch self {
        case .spyMode: return alkuL("Spy-режим", "Spy Mode")
        case .askSpyStories: return alkuL("Спрашивать перед историями", "Ask Before Stories")
        case .ghostMode: return alkuL("Режим невидимки", "Ghost Mode")
        case .alwaysOnline: return alkuL("Всегда в сети", "Always Online")
        case .unreadCountOnAvatars: return alkuL("Непрочитанные на аватарках", "Unread on Avatars")
        case .showSecondsInTime: return alkuL("Секунды во времени", "Seconds in Time")
        case .showDeletedMark: return alkuL("Значок 🗑 у удалённых", "🗑 Mark on Deleted")
        case .dimDeletedMessages: return alkuL("Полупрозрачные удалённые", "Dim Deleted Messages")
        case .showEditedMark: return alkuL("Значок ✏️ у изменённых", "✏️ Mark on Edited")
        case .showEditHistory: return alkuL("История правок", "Edit History")
        case .smartEditHistory: return alkuL("Смарт-редактирование", "Smart Edit History")
        case .hideGroupAvatars: return alkuL("Скрыть аватарки в группах", "Hide Avatars in Groups")
        case .hideStories: return alkuL("Скрыть истории", "Hide Stories")
        case .buttonContextMenu: return alkuL("Меню у кнопок ботов", "Bot Button Menu")
        case .hideAds: return alkuL("Отключить рекламу", "Disable Ads")
        case .disableBotWidgets: return alkuL("Отключить виджеты ботов", "Disable Bot Widgets")
        case .islandCaption: return alkuL("Подпись под островком", "Caption Under the Island")
        case .keepAliveInBackground: return alkuL("Работа в фоне", "Background Work")
        case .hideWallet: return alkuL("Скрыть Wallet", "Hide Wallet")
        case .trackBotMessages: return alkuL("Правки и удаления у ботов", "Bot Edits and Deletions")
        case .hideExpiredSubscriptions: return alkuL("Скрыть истёкшие подписки", "Hide Expired Subscriptions")
        case .showViewsGain: return alkuL("Просмотры за сегодня", "Views Today")
        case .showMessageIds: return alkuL("ID сообщений", "Message IDs")
        case .voiceAsText: return alkuL("Голосовые текстом", "Voice Messages as Text")
        case .shareRegistrationDates: return alkuL("Уточнять даты регистрации", "Refine Registration Dates")
        case .ignoreCopyProtection: return alkuL("Сохранение в защищённых чатах", "Save in Protected Chats")
        case .massBlockSkipContacts: return alkuL("Не блокировать контакты", "Skip Contacts")
        case .massBlockSkipAdmins: return alkuL("Не блокировать админов", "Skip Admins")
        case .massBlockSkipBots: return alkuL("Не блокировать ботов", "Skip Bots")
        case .showAlkuGramPresence: return alkuL("Показывать, что я в AlkuGram", "Show That I Use AlkuGram")
        case .showNumberOwnerWallet: return alkuL("Кошелёк владельца +888", "+888 Owner Wallet")
        case .giftMarketPrices: return alkuL("Цены с маркетов", "Marketplace Prices")
        }
    }

    var text: String {
        switch self {
        case .spyMode: return alkuL("Открывать чаты и истории, не отмечая прочитанными: автор не увидит просмотр", "Open chats and stories without marking them read: the author won’t see the view")
        case .askSpyStories: return alkuL("Перед чужими историями предлагать включить Spy-режим", "Offer to turn on Spy Mode before someone else’s stories open")
        case .ghostMode: return alkuL("Не показывать «в сети» — видно «был(а) … назад»", "Don’t show “online” — others see “last seen … ago”")
        case .alwaysOnline: return alkuL("Оставаться «в сети», пока приложение работает, в том числе в фоне", "Stay “online” while the app is running, including in background")
        case .unreadCountOnAvatars: return alkuL("Счётчик непрочитанных личных сообщений от участника под его аватаркой", "Count of unread private messages from a member under their avatar")
        case .showSecondsInTime: return alkuL("Время сообщений с точностью до секунды", "Message time down to the second")
        case .showDeletedMark: return alkuL("Отмечать сообщения, которые собеседник удалил", "Mark messages the other person deleted")
        case .dimDeletedMessages: return alkuL("Рисовать удалённые сообщения приглушённо", "Draw deleted messages dimmed")
        case .showEditedMark: return alkuL("Отмечать изменённые сообщения значком", "Mark edited messages with an icon")
        case .showEditHistory: return alkuL("Показывать прежние версии текста зачёркнутыми", "Show previous versions of the text crossed out")
        case .smartEditHistory: return alkuL("Только последняя правка: удалённые слова зачёркнуты прямо в тексте, новые выделены цветом", "Latest edit only: removed words are crossed out right in the text, new ones are highlighted")
        case .hideGroupAvatars: return alkuL("Не показывать аватарки отправителей рядом с сообщениями", "Don’t show sender avatars next to messages")
        case .hideStories: return alkuL("Убрать истории над списком чатов", "Remove stories above the chat list")
        case .buttonContextMenu: return alkuL("Зажатие кнопки под сообщением: меню со значением кнопки и копированием. Выкл. — прежний вид", "Holding a button under a message opens a menu with its value and copying. Off — the old behavior")
        case .hideAds: return alkuL("Спонсорские сообщения в каналах, реклама в видео и в поиске — даже без Premium", "Sponsored messages in channels, ads in videos and in search — even without Premium")
        case .disableBotWidgets: return alkuL("Виджеты в сообщениях ботов не запускаются — вместо них плашка. Защита от уязвимости в виджетах", "Widgets in bot messages do not run; a placeholder shows instead. Protects from the widget vulnerability")
        case .islandCaption: return alkuL("Надпись AlkuGram видна и на экране, а не только на скриншотах", "The AlkuGram caption is visible on screen too, not only on screenshots")
        case .keepAliveInBackground: return alkuL("Не засыпать в фоне, пока отправляются файлы, работает вечная активность или «всегда в сети». Немного расходует батарею", "Don’t sleep in background while files upload, endless activity or “always online” is on. Uses a little battery")
        case .hideWallet: return alkuL("Убрать пункт Wallet из списка настроек", "Remove Wallet from the settings list")
        case .trackBotMessages: return alkuL("Сохранять историю правок и удалённые сообщения ботов. Выкл. — у ботов как в обычном Telegram", "Keep edit history and deleted messages of bots. Off — bots behave as in regular Telegram")
        case .ignoreCopyProtection: return alkuL("Скачивание файлов и медиа, копирование текста и скриншоты там, где это запрещено, включая личные чаты. Пересылку из групп и каналов блокирует сервер Telegram. Секретные чаты остаются защищёнными", "Download files and media, copy text and take screenshots where that is restricted, including private chats. Forwarding from groups and channels is blocked by Telegram’s server. Secret chats stay protected")
        case .shareRegistrationDates: return alkuL("Анонимно отправлять пары «ID, округлённый до 100 000 → месяц регистрации», которые показывает Telegram. Без вашего ID, имён и номеров. Так оценка даты в профилях становится точнее у всех", "Anonymously send the (ID rounded to 100,000 → registration month) pairs Telegram shows. No ID of yours, names or numbers. This makes the date estimate in profiles more accurate for everyone")
        case .voiceAsText: return alkuL("Входящие голосовые сразу расшифровываются на устройстве и показываются текстом. Послушать можно как обычно", "Incoming voice messages are transcribed on the device right away and shown as text. You can still listen as usual")
        case .showMessageIds: return alkuL("Номер сообщения рядом со временем, например «#1234 · 21:08»", "Message number next to the time, e.g. “#1234 · 21:08”")
        case .showViewsGain: return alkuL("В своих каналах рядом с просмотрами поста — сколько прибавилось за сегодня (с 00:00 по вашему времени), например «1.234 (+340)»", "In your own channels, next to a post’s views — how many it gained today (since 00:00 your time), e.g. “1,234 (+340)”")
        case .hideExpiredSubscriptions: return alkuL("Не показывать закончившиеся подписки в «Мои звёзды»", "Don’t show ended subscriptions in “My Stars”")
        case .massBlockSkipContacts: return alkuL("Люди из ваших контактов остаются незаблокированными", "People in your contacts stay unblocked")
        case .massBlockSkipAdmins: return alkuL("Владелец и администраторы чата остаются незаблокированными", "The chat’s owner and admins stay unblocked")
        case .massBlockSkipBots: return alkuL("Боты в чате остаются незаблокированными", "Bots in the chat stay unblocked")
        case .giftMarketPrices: return alkuL("В окне подарка — флоры модели и фона, цвет фона, лоты и средняя цена. AlkuGram сам открывает мини-приложения Portals и MRKT и читает ответы, как ключ toncenter", "In a gift's sheet — model and backdrop floors, the backdrop colour, listings and the average sale. AlkuGram opens the Portals and MRKT mini apps itself and reads their replies, the way it gets the toncenter key")
        case .showNumberOwnerWallet: return alkuL("В профиле под анонимным номером — строка с кошельком, на котором он лежит. Метка «свой» / «аренда» видна всегда", "In a profile, under an anonymous number — a row with the wallet holding it. The “owned” / “rented” mark is always shown")
        case .showAlkuGramPresence: return alkuL("Другие пользователи AlkuGram увидят значок у вашего имени. На сервер AlkuGram уходит Argon2id-хеш вашего ID; чьи профили вы открываете, сервер не знает", "Other AlkuGram users see a badge by your name. An Argon2id hash of your ID goes to AlkuGram’s server; it never learns whose profiles you open")
        }
    }
}

private enum AlkuGramSettingsEntry: ItemListNodeEntry {
    case header(AlkuGramSettingsSection, String)
    case toggle(AlkuGramToggle, Bool)
    case footer(AlkuGramSettingsSection, String)
    case islandStyle(Int, String, String, Bool)
    case mentionBotsLimit(Int)
    case deleteUnread(Int)
    case longText(Int)
    case unreadButton(Int)
    case explorer(Int)
    case transferSpeed(Int)
    case translator(Bool)
    case equalizer(Bool)
    case denoiseRecord(Bool)
    case denoisePlayback(Bool)
    case toncenterKey(String?)
    case plugins
    case resetHints
    case notificationDiagnostics
    case update(Int)
    case hiddenChats(Int)
    case lockInterval(Int)
    case hiddenMessages(Bool)
    case hiddenRevealOnHold(Bool)
    case hiddenCovers(Bool)

    var section: ItemListSectionId {
        switch self {
        case let .header(section, _), let .footer(section, _):
            return section.rawValue
        case let .toggle(toggle, _):
            return toggle.section.rawValue
        case .islandStyle:
            return AlkuGramSettingsSection.island.rawValue
        case .hiddenChats, .lockInterval, .hiddenMessages, .hiddenRevealOnHold, .hiddenCovers:
            return AlkuGramSettingsSection.privacy.rawValue
        case .mentionBotsLimit, .deleteUnread, .longText, .unreadButton, .explorer, .transferSpeed, .translator, .equalizer, .denoiseRecord, .denoisePlayback, .toncenterKey:
            return AlkuGramSettingsSection.chats.rawValue
        case .plugins, .resetHints, .notificationDiagnostics, .update:
            return 100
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
        case let .islandStyle(value, _, _, _):
            return AlkuGramSettingsSection.island.rawValue * 100 + 1 + Int32(value)
        case .mentionBotsLimit:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 87
        case .deleteUnread:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 88
        case .longText:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 89
        case .unreadButton:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 90
        case .explorer:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 91
        case .transferSpeed:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 92
        case .translator:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 93
        case .equalizer:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 96
        case .denoiseRecord:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 94
        case .denoisePlayback:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 95
        case .toncenterKey:
            return AlkuGramSettingsSection.chats.rawValue * 100 + 97
        case .plugins:
            return -1
        case .resetHints:
            return -2
        case .notificationDiagnostics:
            return -5
        case .update:
            return -4
        case .hiddenChats:
            return AlkuGramSettingsSection.privacy.rawValue * 100 + 90
        case .lockInterval:
            return AlkuGramSettingsSection.privacy.rawValue * 100 + 91
        case .hiddenMessages:
            return AlkuGramSettingsSection.privacy.rawValue * 100 + 92
        case .hiddenRevealOnHold:
            return AlkuGramSettingsSection.privacy.rawValue * 100 + 93
        case .hiddenCovers:
            return AlkuGramSettingsSection.privacy.rawValue * 100 + 94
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
        case let .islandStyle(value, title, subtitle, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, subtitle: subtitle, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.setIslandStyle(value)
            })
        case .notificationDiagnostics:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Диагностика уведомлений", "Notification Diagnostics"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.notificationDiagnostics()
            })
        case .resetHints:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Показать подсказки заново", "Show Tips Again"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.resetHints()
            })
        case let .hiddenChats(count):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрытые чаты", "Hidden Chats"), label: count > 0 ? "\(count)" : "", additionalDetailLabel: alkuL("Открываются по Face ID. Ещё — долгое нажатие на логотип AlkuGram", "Open with Face ID. Also: long-press the AlkuGram logo"), sectionId: self.section, style: .blocks, action: {
                arguments.openHiddenChats()
            })
        case let .lockInterval(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Повторный Face ID для чатов", "Ask Face ID Again"), label: alkuGramLockIntervalTitle(value), additionalDetailLabel: alkuL("Как долго защищённый чат и папка остаются открытыми", "How long a locked chat or folder stays open"), sectionId: self.section, style: .blocks, action: {
                arguments.openLockInterval()
            })
        case let .update(build):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Доступно обновление", "Update Available"), titleColor: .accent, label: alkuL("сборка \(build)", "build \(build)"), sectionId: self.section, style: .blocks, action: {
                arguments.openUpdate()
            })
        case .plugins:
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Плагины", "Plugins"), label: "", sectionId: self.section, style: .blocks, action: {
                arguments.openPlugins()
            })
        case let .unreadButton(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Кнопка «к непрочитанным»", "“Back to Unread” Button"), label: alkuGramUnreadButtonTitle(value), additionalDetailLabel: alkuL("Стрелка вверх над кнопкой «вниз» — возвращает к первому непрочитанному", "Up arrow above the down button — jumps back to the first unread message"), sectionId: self.section, style: .blocks, action: {
                arguments.openUnreadButton()
            })
        case let .transferSpeed(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скорость загрузки", "Transfer Speed"), label: alkuGramTransferSpeedTitle(value), additionalDetailLabel: alkuL("Сколько файлов и частей файла качается и отправляется одновременно. Пачки уходят по порядку", "How many files and parts download and upload at once. Batches are still sent in order"), sectionId: self.section, style: .blocks, action: {
                arguments.openTransferSpeed()
            })
        case let .translator(isApple):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Переводчик", "Translator"), label: isApple ? "Apple" : "Telegram", additionalDetailLabel: alkuL("Чем переводить сообщения. Apple — на iPhone (iOS 18+), без серверов и лимитов, кнопка «Перевести» есть всегда", "What translates messages. Apple: on the iPhone (iOS 18+), no servers or limits, Translate always shows"), sectionId: self.section, style: .blocks, action: {
                arguments.openTranslator()
            })
        case let .denoiseRecord(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Шумодав при записи", "Noise Reduction When Recording"), text: alkuL("Убирает шум улицы, ветра, транспорта и клавиатуры из ваших голосовых до отправки. Собеседнику ничего ставить не нужно", "Removes street, wind, traffic and keyboard noise from your voice messages before sending. The recipient needs nothing installed"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramVoiceDenoise.recordEnabled = value
            })
        case let .denoisePlayback(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Шумодав при прослушивании", "Noise Reduction When Listening"), text: alkuL("Чистит от шума чужие голосовые и кружки, пока вы их слушаете. Сами сообщения не меняются", "Cleans noise from incoming voice and video messages while you listen. The messages themselves are not changed"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramVoiceDenoise.playbackEnabled = value
            })
        case let .hiddenMessages(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрытые сообщения", "Hidden Messages"), text: alkuL("Зажмите «Отправить» ▸ «Скрытое сообщение»: в чате все увидят обычное «ок» или «👍», а собеседник с AlkuGram — настоящий текст. Он зашифрован на устройстве, сервер AlkuGram хранит только открытые ключи", "Hold Send ▸ Hidden Message: everyone in the chat sees a plain “ok” or “👍”, and people with AlkuGram see the real text. It's encrypted on the device; AlkuGram's server keeps only public keys"), textColor: .primary, value: value, maximumNumberOfLines: 5, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setHiddenMessages(value)
            })
        case let .hiddenRevealOnHold(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скрывать до нажатия", "Hide Until Tapped"), text: alkuL("Скрытые сообщения закрыты пеленой, пока на них не нажать, а в списке чатов видно только «🤫 Скрытое сообщение»", "Hidden messages stay veiled until tapped, and the chat list shows only “🤫 Hidden message”"), textColor: .primary, value: value, maximumNumberOfLines: 4, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramHidden.shared.revealOnHold = value
            })
        case let .hiddenCovers(matches):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Слова-прикрытия", "Cover Words"), label: matches ? alkuL("По смыслу", "By meaning") : alkuL("Случайно", "Random"), additionalDetailLabel: alkuL("Что видят в чате вместо скрытого текста: на вопрос — «хм», на привет — «привет». Можно задать свои слова", "What the chat sees instead of the hidden text: “hmm” for a question, “hi” for a hi. You can set your own words"), sectionId: self.section, style: .blocks, action: {
                arguments.openHiddenCovers()
            })
        case let .toncenterKey(key):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Ключ toncenter", "toncenter Key"), label: key.flatMap(AlkuGramToncenterKey.masked) ?? alkuL("Нет", "None"), additionalDetailLabel: alkuL("Подарки и номера Fragment проверяются до 10 раз быстрее. Ключ бесплатный, AlkuGram сам получит его у @tonapibot", "Gifts and Fragment numbers are checked up to 10 times faster. The key is free; AlkuGram gets it from @tonapibot by itself"), sectionId: self.section, style: .blocks, action: {
                arguments.openToncenterKey()
            })
        case let .equalizer(isEnabled):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Эквалайзер", "Equalizer"), label: isEnabled ? alkuL("Вкл.", "On") : alkuL("Выкл.", "Off"), additionalDetailLabel: alkuL("10 полос и пресеты для музыки и видео: бас, рок, вокал и другие", "10 bands and presets for music and video: bass, rock, vocal and more"), sectionId: self.section, style: .blocks, action: {
                arguments.openEqualizer()
            })
        case let .explorer(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Обозреватель блокчейна", "Blockchain Explorer"), label: alkuGramExplorerTitle(value), additionalDetailLabel: alkuL("Где открывать кошельки и транзакции, в том числе ссылки gram.org с Fragment", "Where wallets and transactions open, including gram.org links from Fragment"), sectionId: self.section, style: .blocks, action: {
                arguments.openExplorer()
            })
        case let .longText(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Длинные сообщения", "Long Messages"), label: alkuGramLongTextTitle(value), additionalDetailLabel: alkuL("Текст длиннее 4096 символов: файлом .txt или несколькими сообщениями", "Text over 4096 characters: as a .txt file or several messages"), sectionId: self.section, style: .blocks, action: {
                arguments.openLongText()
            })
        case let .deleteUnread(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Удалять непрочитанные", "Delete Unread Messages"), label: alkuGramDeleteUnreadTitle(value), additionalDetailLabel: alkuL("Мои сообщения в личных чатах удаляются у обоих, если их не прочитали за это время", "My messages in private chats are deleted for both sides if not read within this time"), sectionId: self.section, style: .blocks, action: {
                arguments.openDeleteUnread()
            })
        case let .mentionBotsLimit(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Инлайн-боты при вводе @", "Inline Bots When Typing @"), label: value == 0 ? alkuL("Не показывать", "Don’t Show") : "\(value)", additionalDetailLabel: alkuL("Сколько недавних ботов показывать над участниками", "How many recent bots to show above members"), sectionId: self.section, style: .blocks, action: {
                arguments.openMentionBotsLimit()
            })
        }
    }
}

private func alkuGramSettingsEntries(settings: AlkuGramSettings, isAdmin: Bool) -> [AlkuGramSettingsEntry] {
    var entries: [AlkuGramSettingsEntry] = []
    // Notification diagnostics (delivered notifications' routing fields) is kept wired but not listed; append
    // `.notificationDiagnostics` here to bring it back when debugging duplicates again.
    let latestBuild = UserDefaults.standard.integer(forKey: "alkugram.update.latestBuild")
    let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    #if !ALKUGRAM_APPSTORE
    if latestBuild > currentBuild && !(UserDefaults.standard.string(forKey: "alkugram.update.latestUrl") ?? "").isEmpty {
        entries.append(.update(latestBuild))
    }
    #else
    let _ = (latestBuild, currentBuild)
    #endif
    // Entries must stay ordered by stableId: update -4, resetHints -2, plugins -1.
    entries.append(.resetHints)
    if alkuGramPluginsControllerFactory != nil {
        entries.append(.plugins)
    }
    let sections: [(AlkuGramSettingsSection, String, String)] = [
        (.privacy, alkuL("КОНФИДЕНЦИАЛЬНОСТЬ", "PRIVACY"), alkuL("Настройки хранятся только на этом устройстве. Отправка своего сообщения в чат по-прежнему отмечает его прочитанным на сервере.", "Settings are stored only on this device. Sending your own message to a chat still marks it as read on the server.")),
        (.editsAndDeletes, alkuL("УДАЛЁННЫЕ И ИЗМЕНЁННЫЕ", "DELETED AND EDITED"), alkuL("Удалённые и прежние версии сообщений сохраняются только на этом устройстве, пока AlkuGram их видел. Кнопка с часами рядом с изменённым сообщением переключает смарт-вид и все версии.", "Deleted messages and earlier versions are kept only on this device, for what AlkuGram has seen. The clock button next to an edited message switches between the smart view and all versions.")),
        (.chats, alkuL("ЧАТЫ", "CHATS"), alkuL("В группах на аватарке участника показывается, сколько его сообщений в личном чате с вами вы ещё не прочитали. Долгое нажатие на кнопку отправки → «Отправить несколько раз» повторяет сообщение с заданным интервалом.", "In groups, a member’s avatar shows how many of their messages in your private chat you haven’t read yet. Long-press the send button → “Send Several Times” repeats a message with the set interval.")),
        (.appearance, alkuL("ОФОРМЛЕНИЕ", "APPEARANCE"), alkuL("Прозрачность пузырей и жидкое стекло — в Настройки ▸ Оформление ▸ Сообщения. Изменения применяются к сообщениям при следующей отрисовке чата.", "Bubble transparency and liquid glass are in Settings ▸ Appearance ▸ Messages. Changes apply the next time the chat is drawn."))
    ]
    for (section, header, footer) in sections {
        entries.append(.header(section, header))
        for toggle in AlkuGramToggle.allCases where toggle.section == section && section != .island {
            // A sub-option of "Edit History", shown only while it's on.
            if toggle == .smartEditHistory && !settings.showEditHistory {
                continue
            }
            entries.append(.toggle(toggle, settings[keyPath: toggle.keyPath]))
        }
        if section == .privacy {
            entries.append(.hiddenChats(AlkuGramChatRules.shared.peerIds(with: .hidden).count))
            entries.append(.lockInterval(AlkuGramChatRules.shared.lockInterval))
            entries.append(.hiddenMessages(AlkuGramHidden.shared.isEnabled))
            if AlkuGramHidden.shared.isEnabled {
                entries.append(.hiddenRevealOnHold(AlkuGramHidden.shared.revealOnHold))
                entries.append(.hiddenCovers(AlkuGramHidden.shared.matchCovers))
            }
        }
        if section == .chats {
            entries.append(.mentionBotsLimit(settings.mentionInlineBotsLimit))
            entries.append(.deleteUnread(settings.deleteUnreadAfter))
            entries.append(.longText(settings.longTextMode))
            entries.append(.unreadButton(settings.unreadButtonMode))
            entries.append(.explorer(settings.explorer))
            entries.append(.transferSpeed(settings.transferSpeed))
            // Ascending stableIds (87…97): ItemListControllerNode asserts the order in debug builds.
            entries.append(.translator(settings.localTranslation))
            entries.append(.denoiseRecord(AlkuGramVoiceDenoise.recordEnabled))
            entries.append(.denoisePlayback(AlkuGramVoiceDenoise.playbackEnabled))
            entries.append(.equalizer(AlkuGramEqualizer.shared.isEnabled))
            entries.append(.toncenterKey(AlkuGramToncenterKey.apiKey))
        }
        entries.append(.footer(section, footer))
    }
    entries.append(.header(.island, alkuL("ДИНАМИЧЕСКИЙ ОСТРОВОК", "DYNAMIC ISLAND")))
    for style in alkuGramIslandStyles {
        entries.append(.islandStyle(style.value, style.title, style.subtitle, alkuGramEffectiveIslandStyle(settings) == style.value))
    }
    entries.append(.toggle(.islandCaption, settings.islandCaption))
    entries.append(.footer(.island, alkuGramIslandFooterText))
    entries.append(.header(.massBlock, alkuL("БЛОКИРОВКА ВСЕХ УЧАСТНИКОВ", "BLOCK ALL MEMBERS")))
    for toggle in [AlkuGramToggle.massBlockSkipContacts, .massBlockSkipAdmins, .massBlockSkipBots] {
        entries.append(.toggle(toggle, settings[keyPath: toggle.keyPath]))
    }
    entries.append(.footer(.massBlock, alkuL("Профиль группы или канала ▸ ⋯ ▸ «Заблокировать всех участников» добавляет участников в ваш личный чёрный список (не в бан группы). «Разблокировать всех участников» возвращает их обратно с теми же исключениями.", "Group or channel profile ▸ ⋯ ▸ “Block All Members” adds the members to your personal block list (not the group’s ban list). “Unblock All Members” reverses it with the same exceptions.")))
    return entries
}

private let alkuGramUnreadButtonModes: [(Int, String, String)] = [
    (0, "Везде", "Everywhere"),
    (1, "Только в личных", "Private Chats Only"),
    (2, "Только в группах и каналах", "Groups and Channels Only"),
    (3, "Нигде", "Nowhere")
]

private let alkuGramExplorers: [(Int, String)] = [
    (0, "Tonviewer"),
    (1, "Tonscan"),
    (2, "gram.org")
]

private let alkuGramTransferSpeeds: [(Int, String, String, String, String)] = [
    (0, "Обычная", "Normal", "Как в Telegram: по одному файлу", "As in Telegram: one file at a time"),
    (1, "Быстрая", "Fast", "3 файла сразу, больше частей", "3 files at once, more parts"),
    (2, "Максимальная", "Maximum", "5 файлов сразу; при ограничении сервера снизится сама", "5 files at once; drops by itself if the server limits it")
]

private func alkuGramTransferSpeedTitle(_ value: Int) -> String {
    let item = alkuGramTransferSpeeds.first(where: { $0.0 == value }) ?? alkuGramTransferSpeeds[1]
    return alkuL(item.1, item.2)
}

private func alkuGramExplorerTitle(_ value: Int) -> String {
    return (alkuGramExplorers.first(where: { $0.0 == value }) ?? alkuGramExplorers[0]).1
}

private func alkuGramUnreadButtonTitle(_ mode: Int) -> String {
    let item = alkuGramUnreadButtonModes.first(where: { $0.0 == mode }) ?? alkuGramUnreadButtonModes[0]
    return alkuL(item.1, item.2)
}

private let alkuGramSettingsRefreshCounter = Atomic<Int>(value: 0)
private let alkuGramSettingsRefresh = ValuePromise<Int>(0, ignoreRepeated: true)
// The equalizer lives outside AlkuGramSettings; refresh its On/Off label when it changes (one app-wide observer).
private let alkuGramEqualizerRefreshObserver: [NSObjectProtocol] = [AlkuGramEqualizer.didChangeNotification, AlkuGramVoiceDenoise.didChangeNotification, AlkuGramToncenterKey.didChangeNotification, AlkuGramHidden.didChangeNotification].map { name in
    NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: { _ in
        alkuGramSettingsRefresh.set(alkuGramSettingsRefreshCounter.modify { $0 + 1 })
    })
}

private let alkuGramLockIntervals: [Int] = [0, 60, 300, 900, 3600, -1]

private func alkuGramLockIntervalTitle(_ value: Int) -> String {
    switch value {
    case 0:
        return alkuL("Каждый раз", "Every Time")
    case -1:
        return alkuL("До сворачивания", "Until App Closes")
    case ..<3600:
        return alkuL("\(value / 60) мин", "\(value / 60) min")
    default:
        return alkuL("\(value / 3600) ч", "\(value / 3600) h")
    }
}

private func alkuGramLongTextTitle(_ mode: Int) -> String {
    switch mode {
    case 1:
        return alkuL("Файлом .txt", "As .txt File")
    case 2:
        return alkuL("Разбивать", "Split")
    default:
        return alkuL("Спрашивать", "Ask")
    }
}

private func alkuGramDeleteUnreadTitle(_ seconds: Int) -> String {
    switch seconds {
    case 0:
        return alkuL("Выкл", "Off")
    case ..<60:
        return alkuL("\(seconds) с", "\(seconds) s")
    case ..<3600:
        return alkuL("\(seconds / 60) мин", "\(seconds / 60) min")
    default:
        return alkuL("\(seconds / 3600) ч", "\(seconds / 3600) h")
    }
}

/// "Версия 12.9.2 · сборка 7" — the build number is sequential (Make.py `--buildNumber=auto`), so installs are distinguishable.
private func alkuGramVersionString() -> String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let build = info?["CFBundleVersion"] as? String ?? "?"
    return alkuL("Версия \(version) · сборка \(build)", "Version \(version) · build \(build)")
}

/// Set by TelegramUI (which owns the plugin engine) at startup.
public var alkuGramPluginsControllerFactory: ((AccountContext) -> ViewController)?

public func alkuGramSettingsController(context: AccountContext) -> ViewController {
    let arguments = AlkuGramSettingsControllerArguments(toggle: { keyPath, value in
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings[keyPath: keyPath] = value
            return settings
        }
    }, setIslandStyle: { value in
        alkuGramSetIslandStyle(value)
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        AlkuGramSettingsStore.shared.settings,
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
        AlkuGramChatRules.shared.rules,
        alkuGramSettingsRefresh.get()
    )
    |> map { presentationData, settings, accountPeer, _, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let isAdmin = false
        let headerItem = AlkuGramSettingsHeaderItem(theme: presentationData.theme, title: "AlkuGram", text: alkuGramVersionString())
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(""), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: alkuGramSettingsEntries(settings: settings, isAdmin: isAdmin), style: .blocks, headerItem: headerItem)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    _ = alkuGramEqualizerRefreshObserver
    // Push notifications always come directly from Telegram (APNs certificate on my.telegram.org); the relay
    // screen is no longer offered, since two delivery paths at once notified every message twice.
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
                    lines.append(alkuL("Уведомлений на экране нет", "No delivered notifications"))
                }
                let text = lines.joined(separator: "\n")
                Queue.mainQueue().async {
                    UIPasteboard.general.string = text
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    controller?.present(textAlertController(context: context, title: alkuL("Скопировано в буфер", "Copied"), text: text, actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
                    let _ = presentationData
                }
            })
        })
    }
    arguments.resetHints = { [weak controller] in
        AlkuGramHints.shared.resetAll()
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Подсказки снова появятся на экранах, где есть скрытые возможности", "Tips will show again on screens with hidden features"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }
    arguments.openUpdate = {
        if let url = UserDefaults.standard.string(forKey: "alkugram.update.latestUrl"), !url.isEmpty {
            context.sharedContext.applicationBindings.openUrl(url)
        }
    }
    arguments.openLockInterval = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Сколько защищённый чат или папка остаются открытыми после Face ID. «До сворачивания» — пока вы не выйдете из AlkuGram.", "How long a locked chat or folder stays open after Face ID. “Until App Closes” — until you leave AlkuGram."))]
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openHiddenChats = { [weak controller] in
        alkuGramOpenHiddenChats(context: context, navigationController: controller?.navigationController as? NavigationController)
    }
    arguments.openPlugins = { [weak controller] in
        if let factory = alkuGramPluginsControllerFactory {
            (controller?.navigationController as? NavigationController)?.pushViewController(factory(context))
        }
    }
    arguments.openUnreadButton = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Где показывать стрелку вверх, которая возвращает к первому непрочитанному сообщению.", "Where to show the up arrow that jumps back to the first unread message."))]
        for (mode, ru, en) in alkuGramUnreadButtonModes {
            items.append(ActionSheetButtonItem(title: alkuL(ru, en), color: .accent, action: { [weak actionSheet] in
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openTransferSpeed = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Если сервер Telegram начнёт ограничивать загрузку, скорость автоматически снизится на ступень.", "If Telegram’s server starts limiting transfers, the speed drops one step automatically."))]
        for (value, ru, en, ruHint, enHint) in alkuGramTransferSpeeds {
            items.append(ActionSheetButtonItem(title: "\(alkuL(ru, en)) — \(alkuL(ruHint, enHint))", color: .accent, action: { [weak actionSheet] in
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.setHiddenMessages = { value in
        AlkuGramHidden.shared.isEnabled = value
        // Off takes this device's key out of the directory, on puts it back: nobody seals for a device that left.
        let _ = (value ? AlkuGramHidden.shared.registerIfNeeded(engine: context.engine, force: true) : AlkuGramHidden.shared.unregister(engine: context.engine)).start()
    }
    arguments.openToncenterKey = { [weak controller] in
        alkuGramOpenToncenterKeyMenu(context: context, present: { [weak controller] c in
            controller?.present(c, in: .window(.root))
        })
        let _ = controller
    }
    arguments.openHiddenCovers = { [weak controller] in
        controller?.push(alkuGramHiddenCoversController(context: context))
    }
    arguments.openEqualizer = { [weak controller] in
        controller?.push(AlkuGramEqualizerController(context: context))
    }
    arguments.openTranslator = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Окно перевода — всегда Telegram. Меняется только то, кто переводит текст.", "The translation sheet is always Telegram's. Only what translates the text changes."))]
        let options: [(Bool, String, String)] = [
            (false, alkuL("Telegram — серверы Telegram", "Telegram — Telegram's servers"), ""),
            (true, alkuL("Apple — на iPhone, без интернета", "Apple — on the iPhone, offline"), "")
        ]
        for (isApple, title, _) in options {
            items.append(ActionSheetButtonItem(title: title, color: .accent, action: { [weak actionSheet, weak controller] in
                actionSheet?.dismissAnimated()
                var appleAvailable = false
                if #available(iOS 18.0, *) {
                    appleAvailable = true
                }
                if isApple && !appleAvailable {
                    controller?.present(textAlertController(context: context, title: nil, text: alkuL("Переводчик Apple работает с iOS 18.", "Apple's translator needs iOS 18."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openExplorer = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Где открывать адреса кошельков и транзакции.", "Where to open wallet addresses and transactions."))]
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openLongText = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Что делать, если текст сообщения длиннее 4096 символов — лимита Telegram.", "What to do when a message is longer than 4096 characters — Telegram’s limit."))]
        for (mode, title) in [(0, alkuL("Спрашивать", "Ask")), (1, alkuL("Всегда отправлять файлом .txt", "Always Send as .txt File")), (2, alkuL("Разбивать на сообщения, как в Telegram", "Split into Messages, as in Telegram"))] {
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openDeleteUnread = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Если собеседник не прочитал ваше сообщение за выбранное время, оно удалится у обоих. Только личные чаты с людьми. Работает, пока AlkuGram запущен, в том числе в фоне; просроченные сообщения удалятся при следующем открытии.", "If the other person hasn’t read your message within the chosen time, it is deleted for both sides. Private chats with people only. Works while AlkuGram is running, including in the background; overdue messages are deleted the next time you open the app."))]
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
        controller?.present(actionSheet, in: .window(.root))
    }
    arguments.openMentionBotsLimit = { [weak controller] in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("Сколько недавних инлайн-ботов показывать, когда в поле ввода только «@». Если начать набирать имя, подходящие боты найдутся все.", "How many recent inline bots to show when the input field contains only “@”. Once you start typing a name, all matching bots are found."))]
        for value in [0, 1, 2, 3, 5, 10] {
            items.append(ActionSheetButtonItem(title: value == 0 ? alkuL("Не показывать", "Don’t Show") : "\(value)", color: .accent, action: { [weak actionSheet] in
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
        controller?.present(actionSheet, in: .window(.root))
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
