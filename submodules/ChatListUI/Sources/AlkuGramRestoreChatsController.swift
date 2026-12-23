import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

// AlkuGram: Settings ▸ AlkuGram ▸ "Restore Chats". Lists every chat the database or the saved copy holds (chats
// deleted on the server, chats no chat list shows after a reset or a login, left groups and channels read from the
// server), opens any of them read-only, and runs the long jobs: reading the full history from the server, the left
// groups and channels, and saving a copy that survives logging out. The jobs outlive the screen.

// MARK: - Jobs

enum AlkuGramArchiveJobKind: Equatable {
    case history
    case leftChannels
    case saveCopy

    var title: String {
        switch self {
        case .history:
            return alkuL("Скачивание истории", "Downloading history")
        case .leftChannels:
            return alkuL("Покинутые группы и каналы", "Left groups and channels")
        case .saveCopy:
            return alkuL("Сохранение копии", "Saving a copy")
        }
    }
}

struct AlkuGramArchiveJobState: Equatable {
    var kind: AlkuGramArchiveJobKind
    var progress: AlkuGramArchiveProgress
    /// Stopped by hand before it was done.
    var cancelled: Bool = false
}

final class AlkuGramArchiveJobs {
    static let shared = AlkuGramArchiveJobs()

    private let statePromise = ValuePromise<AlkuGramArchiveJobState?>(nil, ignoreRepeated: true)
    private(set) var current: AlkuGramArchiveJobState?
    private let disposable = MetaDisposable()
    private let finishedPipe = ValuePipe<AlkuGramArchiveJobState>()

    var state: Signal<AlkuGramArchiveJobState?, NoError> {
        return self.statePromise.get()
    }

    var finished: Signal<AlkuGramArchiveJobState, NoError> {
        return self.finishedPipe.signal()
    }

    var isRunning: Bool {
        if let current = self.current {
            return !current.progress.finished
        }
        return false
    }

    /// Runs the steps one after another; a step that ends with an error stops the rest.
    func run(_ steps: [(AlkuGramArchiveJobKind, Signal<AlkuGramArchiveProgress, NoError>)]) {
        self.disposable.set(nil)
        func runStep(_ index: Int) {
            guard index < steps.count else {
                return
            }
            let (kind, signal) = steps[index]
            self.update(AlkuGramArchiveJobState(kind: kind, progress: AlkuGramArchiveProgress(title: "", chatIndex: 0, chatCount: 0, messages: 0, finished: false, error: nil, failedChats: 0)))
            self.disposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] progress in
                guard let self else {
                    return
                }
                let state = AlkuGramArchiveJobState(kind: kind, progress: progress)
                if progress.finished {
                    self.finishedPipe.putNext(state)
                    if progress.error == nil && index + 1 < steps.count {
                        runStep(index + 1)
                        return
                    }
                }
                self.update(state)
            }))
        }
        runStep(0)
    }

    func cancel() {
        self.disposable.set(nil)
        if var current = self.current {
            current.progress.finished = true
            current.cancelled = true
            self.update(current)
            self.finishedPipe.putNext(current)
        }
    }

    private func update(_ state: AlkuGramArchiveJobState?) {
        self.current = state
        self.statePromise.set(state)
    }
}

private func alkuGramJobErrorText(_ error: String) -> String {
    let delayPrefix = "TAKEOUT_INIT_DELAY_"
    if error.hasPrefix(delayPrefix), let seconds = Int(error.dropFirst(delayPrefix.count)) {
        let hours = max(1, (seconds + 3599) / 3600)
        return alkuL("Telegram разрешит выгрузку через \(hours) ч. Обычно ждать не нужно, если подтвердить запрос «Экспорт данных» в «Уведомлениях Telegram» на другом устройстве, где вы давно вошли.", "Telegram will allow the export in \(hours) h. Usually there is no wait if you allow the “Data export” request in Telegram's service notifications on another device you have used for a long time.")
    }
    if error == "LEFT_CHANNELS_FAILED" {
        return alkuL("Telegram не отдал список покинутых групп и каналов. Попробуйте позже.", "Telegram did not return the list of left groups and channels. Try again later.")
    }
    return alkuL("Ошибка Telegram: \(error)", "Telegram error: \(error)")
}

private func alkuGramJobText(_ state: AlkuGramArchiveJobState) -> String {
    let progress = state.progress
    if let error = progress.error {
        return alkuGramJobErrorText(error)
    }
    var lines: [String] = []
    if state.cancelled {
        lines.append(alkuL("\(state.kind.title): остановлено. Сообщений: \(progress.messages).", "\(state.kind.title): stopped. Messages: \(progress.messages).", "\(state.kind.title)：已停止。消息：\(progress.messages)。", "\(state.kind.title): تم الإيقاف. الرسائل: \(progress.messages)."))
    } else if progress.finished {
        lines.append(alkuL("\(state.kind.title): готово. Сообщений: \(progress.messages).", "\(state.kind.title): done. Messages: \(progress.messages)."))
    } else {
        if progress.chatCount > 0 {
            lines.append(alkuL("\(state.kind.title): чат \(progress.chatIndex + 1) из \(progress.chatCount)", "\(state.kind.title): chat \(progress.chatIndex + 1) of \(progress.chatCount)"))
        } else {
            lines.append(alkuL("\(state.kind.title)…", "\(state.kind.title)…"))
        }
        if !progress.title.isEmpty {
            lines.append(progress.title)
        }
        lines.append(alkuL("Сообщений: \(progress.messages)", "Messages: \(progress.messages)"))
    }
    if progress.failedChats > 0 {
        lines.append(alkuL("Не удалось: \(progress.failedChats)", "Failed: \(progress.failedChats)"))
    }
    return lines.joined(separator: "\n")
}

// MARK: - List

enum AlkuGramRestoreFilter: Int32, CaseIterable {
    case all
    case deletedOnServer
    case notListed
    case copyOnly

    var title: String {
        switch self {
        case .all:
            return alkuL("Все чаты", "All Chats")
        case .deletedOnServer:
            return alkuL("С удалёнными сообщениями", "With Deleted Messages")
        case .notListed:
            return alkuL("Нет в списке чатов", "Not in Chat List")
        case .copyOnly:
            return alkuL("Только в копии", "Only in the Copy")
        }
    }

    func includes(_ chat: AlkuGramArchivedChat) -> Bool {
        switch self {
        case .all:
            return true
        case .deletedOnServer:
            return chat.deletedCount > 0
        case .notListed:
            return !chat.isListed
        case .copyOnly:
            return chat.copy != nil && !chat.hasLocalMessages
        }
    }
}

private final class AlkuGramRestoreArguments {
    let context: AccountContext
    let reloadChatList: () -> Void
    let downloadAll: () -> Void
    let leftChannels: () -> Void
    let saveCopy: () -> Void
    let stop: () -> Void
    let filter: () -> Void
    let openChat: (AlkuGramArchivedChat) -> Void

    init(context: AccountContext, reloadChatList: @escaping () -> Void, downloadAll: @escaping () -> Void, leftChannels: @escaping () -> Void, saveCopy: @escaping () -> Void, stop: @escaping () -> Void, filter: @escaping () -> Void, openChat: @escaping (AlkuGramArchivedChat) -> Void) {
        self.context = context
        self.reloadChatList = reloadChatList
        self.downloadAll = downloadAll
        self.leftChannels = leftChannels
        self.saveCopy = saveCopy
        self.stop = stop
        self.filter = filter
        self.openChat = openChat
    }
}

private enum AlkuGramRestoreEntry: ItemListNodeEntry {
    case reloadChatList
    case downloadAll
    case leftChannels
    case saveCopy(String)
    case job(String)
    case stop
    case info(String)
    case chatsHeader(String)
    case filter(String)
    case chat(Int32, AlkuGramArchivedChat, String, String)
    case footer(String)

    var section: ItemListSectionId {
        switch self {
        case .reloadChatList, .downloadAll, .leftChannels, .saveCopy, .job, .stop, .info:
            return 0
        case .chatsHeader, .filter, .chat, .footer:
            return 1
        }
    }

    var stableId: Int64 {
        switch self {
        case .reloadChatList:
            return -1
        case .downloadAll:
            return 0
        case .leftChannels:
            return 1
        case .saveCopy:
            return 2
        case .job:
            return 3
        case .stop:
            return 4
        case .info:
            return 5
        case .chatsHeader:
            return 6
        case .filter:
            return 7
        case let .chat(index, _, _, _):
            return 100 + Int64(index)
        case .footer:
            return Int64.max
        }
    }

    static func ==(lhs: AlkuGramRestoreEntry, rhs: AlkuGramRestoreEntry) -> Bool {
        switch lhs {
        case .reloadChatList:
            if case .reloadChatList = rhs { return true } else { return false }
        case .downloadAll:
            if case .downloadAll = rhs { return true } else { return false }
        case .leftChannels:
            if case .leftChannels = rhs { return true } else { return false }
        case let .saveCopy(text):
            if case .saveCopy(text) = rhs { return true } else { return false }
        case let .job(text):
            if case .job(text) = rhs { return true } else { return false }
        case .stop:
            if case .stop = rhs { return true } else { return false }
        case let .info(text):
            if case .info(text) = rhs { return true } else { return false }
        case let .chatsHeader(text):
            if case .chatsHeader(text) = rhs { return true } else { return false }
        case let .filter(text):
            if case .filter(text) = rhs { return true } else { return false }
        case let .chat(index, chat, label, detail):
            if case .chat(index, chat, label, detail) = rhs { return true } else { return false }
        case let .footer(text):
            if case .footer(text) = rhs { return true } else { return false }
        }
    }

    static func <(lhs: AlkuGramRestoreEntry, rhs: AlkuGramRestoreEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramRestoreArguments
        switch self {
        case .reloadChatList:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Заново загрузить список чатов", "Reload the Chat List"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.reloadChatList()
            })
        case .downloadAll:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Скачать всю историю с сервера", "Download All History from the Server"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.downloadAll()
            })
        case .leftChannels:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Покинутые группы и каналы", "Left Groups and Channels"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.leftChannels()
            })
        case let .saveCopy(label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Сохранить копию на устройстве", "Save a Copy on This Device"), label: label, sectionId: self.section, style: .blocks, action: {
                arguments.saveCopy()
            })
        case let .job(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .stop:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Остановить", "Stop"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.stop()
            })
        case let .info(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .chatsHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .filter(text):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Показывать", "Show"), label: text, sectionId: self.section, style: .blocks, action: {
                arguments.filter()
            })
        case let .chat(_, chat, label, detail):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, context: arguments.context, iconPeer: chat.peer, title: chat.title.isEmpty ? alkuL("Без названия", "Untitled") : chat.title, label: label, additionalDetailLabel: detail, sectionId: self.section, style: .blocks, action: {
                arguments.openChat(chat)
            })
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func alkuGramRestoreDate(_ timestamp: Int32) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .none
    return formatter.string(from: Date(timeIntervalSince1970: Double(timestamp)))
}

private func alkuGramRestoreChatTexts(_ chat: AlkuGramArchivedChat) -> (label: String, detail: String) {
    var badges: [String] = []
    if chat.deletedCount > 0 {
        badges.append("🗑 \(chat.deletedCount)")
    }
    if chat.copy != nil {
        badges.append("💾")
    }
    var details: [String] = []
    if !chat.hasLocalMessages {
        details.append(alkuL("только в копии", "only in the copy"))
    } else if !chat.isListed {
        details.append(alkuL("нет в списке чатов", "not in the chat list"))
    }
    if let copy = chat.copy {
        if copy.source == .server {
            details.append(alkuL("с сервера, \(copy.messageCount) сообщ.", "from the server, \(copy.messageCount) msgs"))
        } else {
            details.append(alkuL("копия: \(copy.messageCount) сообщ.", "copy: \(copy.messageCount) msgs"))
        }
    }
    if chat.topTimestamp > 0 {
        details.append(alkuGramRestoreDate(chat.topTimestamp))
    }
    return (badges.joined(separator: " "), details.joined(separator: " · "))
}

public func alkuGramRestoreChatsController(context: AccountContext) -> ViewController {
    let filterPromise = ValuePromise<AlkuGramRestoreFilter>(.all, ignoreRepeated: true)
    var currentFilter: AlkuGramRestoreFilter = .all
    let reloadPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    var reloadCounter = 0
    func reload() {
        reloadCounter += 1
        reloadPromise.set(reloadCounter)
    }

    var presentImpl: ((ViewController) -> Void)?
    var pushImpl: ((ViewController) -> Void)?

    func confirm(title: String, text: String, action: String, completion: @escaping () -> Void) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentImpl?(textAlertController(context: context, title: title, text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: action, action: completion)
        ]))
    }

    func actionSheet(title: String?, items: [(String, Bool, () -> Void)]) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let sheet = ActionSheetController(presentationData: presentationData)
        var sheetItems: [ActionSheetItem] = []
        if let title = title {
            sheetItems.append(ActionSheetTextItem(title: title))
        }
        for (text, destructive, action) in items {
            sheetItems.append(ActionSheetButtonItem(title: text, color: destructive ? .destructive : .accent, action: { [weak sheet] in
                sheet?.dismissAnimated()
                action()
            }))
        }
        sheet.setItemGroups([ActionSheetItemGroup(items: sheetItems), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                sheet?.dismissAnimated()
            })
        ])])
        presentImpl?(sheet)
    }

    func busy() -> Bool {
        if AlkuGramArchiveJobs.shared.isRunning {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            presentImpl?(textAlertController(context: context, title: nil, text: alkuL("Уже идёт задача. Дождитесь её или остановите.", "A job is already running. Wait for it or stop it."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
            return true
        }
        return false
    }

    func saveCopySteps(peerIds: [EnginePeer.Id]?, maxMediaFileSize: Int64) -> (AlkuGramArchiveJobKind, Signal<AlkuGramArchiveProgress, NoError>) {
        return (.saveCopy, alkuGramArchiveSaveLocalChats(account: context.account, peerIds: peerIds, maxMediaFileSize: maxMediaFileSize))
    }

    func startDownloadAll(includeChannels: Bool) {
        let account = context.account
        let history: Signal<AlkuGramArchiveProgress, NoError> = alkuGramArchiveListedPeerIds(account: account, includeChannels: includeChannels)
        |> mapToSignal { peerIds -> Signal<AlkuGramArchiveProgress, NoError> in
            return alkuGramArchiveDownloadHistory(account: account, peerIds: peerIds, maxMessagesPerChat: nil)
        }
        AlkuGramArchiveJobs.shared.run([(.history, history), saveCopySteps(peerIds: nil, maxMediaFileSize: 20 * 1024 * 1024)])
    }

    var currentController: (() -> ViewController?)?
    let arguments = AlkuGramRestoreArguments(context: context, reloadChatList: {
        // The list of chats and folders again from the server, and the recent history of the newest chats: what the
        // Settings row did before it opened this screen.
        alkuGramRestoreConversations(context: context, controller: currentController?())
    }, downloadAll: {
        if busy() {
            return
        }
        actionSheet(title: alkuL("История читается с сервера так же, как при прокрутке чата, и остаётся на устройстве: если её потом удалят, она сохранится. Ничего не отправляется и не отмечается прочитанным. Затем сохраняется копия. Для больших каналов это долго.", "History is read from the server the way scrolling a chat reads it and stays on this device: if it is deleted later, it is kept. Nothing is sent or marked read. A copy is saved afterwards. Large channels take long."), items: [
            (alkuL("Личные чаты и группы", "Private Chats and Groups"), false, {
                startDownloadAll(includeChannels: false)
            }),
            (alkuL("Всё, включая каналы", "Everything, Channels Too"), false, {
                startDownloadAll(includeChannels: true)
            })
        ])
    }, leftChannels: {
        if busy() {
            return
        }
        confirm(title: alkuL("Покинутые группы и каналы", "Left Groups and Channels"), text: alkuL("Telegram отдаёт историю покинутых групп и каналов только в сеансе экспорта данных, как в Telegram Desktop. Telegram может прислать в «Уведомления Telegram» запрос на экспорт или попросить подождать. История сохраняется в копию на этом устройстве.", "Telegram returns the history of left groups and channels only inside a data export session, as in Telegram Desktop. Telegram may send an export request to its service notifications or ask you to wait. The history is saved to the copy on this device."), action: alkuL("Начать", "Start"), completion: {
            AlkuGramArchiveJobs.shared.run([(.leftChannels, alkuGramArchiveDownloadLeftChannels(account: context.account, maxMessagesPerChat: nil))])
        })
    }, saveCopy: {
        if busy() {
            return
        }
        actionSheet(title: alkuL("Копия всех чатов из базы, включая удалённые сообщения, в отдельной папке. Она остаётся после выхода из аккаунта и открывается здесь, когда вы снова войдёте в этот аккаунт. Переустановку приложения копия не переживает.", "A copy of every chat in the database, deleted messages included, in a separate folder. It stays after logging out and opens here when you log back into this account. It does not survive reinstalling the app."), items: [
            (alkuL("Только сообщения", "Messages Only"), false, {
                AlkuGramArchiveJobs.shared.run([saveCopySteps(peerIds: nil, maxMediaFileSize: 0)])
            }),
            (alkuL("С медиа до 20 МБ", "With Media up to 20 MB"), false, {
                AlkuGramArchiveJobs.shared.run([saveCopySteps(peerIds: nil, maxMediaFileSize: 20 * 1024 * 1024)])
            }),
            (alkuL("Со всеми загруженными медиа", "With All Downloaded Media"), false, {
                AlkuGramArchiveJobs.shared.run([saveCopySteps(peerIds: nil, maxMediaFileSize: Int64.max)])
            })
        ])
    }, stop: {
        AlkuGramArchiveJobs.shared.cancel()
    }, filter: {
        actionSheet(title: nil, items: AlkuGramRestoreFilter.allCases.map { filter in
            return ((filter == currentFilter ? "✓ " : "") + filter.title, false, {
                currentFilter = filter
                filterPromise.set(filter)
            })
        })
    }, openChat: { chat in
        func open(_ source: AlkuGramArchiveChatContents.Source) {
            let subtitle: String
            switch source {
            case .local:
                subtitle = chat.deletedCount > 0 ? alkuL("только чтение · 🗑 \(chat.deletedCount)", "read-only · 🗑 \(chat.deletedCount)") : alkuL("только чтение", "read-only")
            case .copy:
                subtitle = alkuL("сохранённая копия · только чтение", "saved copy · read-only")
            }
            let contents = AlkuGramArchiveChatContents(context: context, peerId: chat.peerId, source: source, title: chat.title, subtitle: subtitle)
            let controller = context.sharedContext.makeChatController(context: context, chatLocation: .customChatContents, subject: .customChatContents(contents: contents), botStart: nil, mode: .standard(.default), params: nil)
            pushImpl?(controller)
        }
        var items: [(String, Bool, () -> Void)] = []
        if chat.hasLocalMessages {
            items.append((alkuL("Открыть переписку", "Open Conversation"), false, {
                open(.local)
            }))
        }
        if chat.copy != nil {
            items.append((alkuL("Открыть сохранённую копию", "Open Saved Copy"), false, {
                open(.copy)
            }))
        }
        if chat.hasLocalMessages {
            items.append((alkuL("Сохранить копию этого чата", "Save a Copy of This Chat"), false, {
                if busy() {
                    return
                }
                AlkuGramArchiveJobs.shared.run([saveCopySteps(peerIds: [chat.peerId], maxMediaFileSize: Int64.max)])
            }))
        }
        if chat.isListed, let peer = chat.peer, peer.id.namespace != Namespaces.Peer.SecretChat {
            items.append((alkuL("Скачать всю историю этого чата", "Download This Chat's Full History"), false, {
                if busy() {
                    return
                }
                AlkuGramArchiveJobs.shared.run([(.history, alkuGramArchiveDownloadHistory(account: context.account, peerIds: [peer.id], maxMessagesPerChat: nil)), saveCopySteps(peerIds: [peer.id], maxMediaFileSize: Int64.max)])
            }))
        }
        if chat.copy != nil {
            items.append((alkuL("Удалить копию", "Delete Copy"), true, {
                confirm(title: alkuL("Удалить копию?", "Delete the Copy?"), text: alkuL("Сохранённая копия этого чата будет удалена с устройства. Переписка в базе не меняется.", "The saved copy of this chat will be deleted from this device. The conversation in the database does not change."), action: alkuL("Удалить", "Delete"), completion: {
                    let _ = alkuGramArchiveDeleteCopy(account: context.account, peerId: chat.peerId).start(completed: {
                        Queue.mainQueue().async {
                            reload()
                        }
                    })
                })
            }))
        }
        if items.count == 1, !chat.hasLocalMessages, chat.copy != nil {
            open(.copy)
            return
        }
        actionSheet(title: chat.title, items: items)
    })

    let chats: Signal<[AlkuGramArchivedChat]?, NoError> = reloadPromise.get()
    |> mapToSignal { _ -> Signal<[AlkuGramArchivedChat]?, NoError> in
        return .single(nil) |> then(alkuGramArchivedChats(account: context.account) |> map(Optional.init))
    }
    let copySize: Signal<Int64, NoError> = reloadPromise.get()
    |> mapToSignal { _ -> Signal<Int64, NoError> in
        return alkuGramArchiveCopySize(account: context.account)
    }

    let finishedDisposable = (AlkuGramArchiveJobs.shared.finished
    |> deliverOnMainQueue).start(next: { _ in
        reload()
    })

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, chats, filterPromise.get(), AlkuGramArchiveJobs.shared.state, copySize)
    |> map { presentationData, chats, filter, job, copySize -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AlkuGramRestoreEntry] = []
        entries.append(.reloadChatList)
        entries.append(.downloadAll)
        entries.append(.leftChannels)
        entries.append(.saveCopy(copySize > 0 ? dataSizeString(copySize, formatting: DataSizeStringFormatting(presentationData: presentationData)) : ""))
        if let job = job {
            entries.append(.job(alkuGramJobText(job)))
            if !job.progress.finished {
                entries.append(.stop)
            }
        } else {
            entries.append(.info(alkuL("Удалённые сообщения уже хранятся в базе. Здесь видно все чаты из неё, включая удалённые на сервере и пропавшие после сброса или входа. Ничего из этого никуда не отправляется.", "Deleted messages are already kept in the database. Every chat in it is listed here, including chats deleted on the server and chats gone after a reset or a login. None of this is sent anywhere.")))
        }

        if let chats = chats {
            let filtered = chats.filter(filter.includes)
            entries.append(.chatsHeader(alkuL("ЧАТЫ В БАЗЕ И КОПИИ: \(filtered.count)", "CHATS IN THE DATABASE AND COPY: \(filtered.count)")))
            entries.append(.filter(filter.title))
            for (index, chat) in filtered.enumerated() {
                let texts = alkuGramRestoreChatTexts(chat)
                entries.append(.chat(Int32(index), chat, texts.label, texts.detail))
            }
            if filtered.isEmpty {
                entries.append(.footer(alkuL("Нет чатов для этого фильтра.", "No chats for this filter.")))
            } else {
                entries.append(.footer(alkuL("🗑 — сообщения, удалённые на сервере и сохранённые здесь. 💾 — есть сохранённая копия. Переписка открывается только для чтения.", "🗑 — messages deleted on the server and kept here. 💾 — a saved copy exists. Conversations open read-only.")))
            }
        } else {
            entries.append(.chatsHeader(alkuL("ЧАТЫ: ЗАГРУЗКА…", "CHATS: LOADING…")))
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Восстановить переписки", "Restore Conversations")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        finishedDisposable.dispose()
    }

    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    currentController = { [weak controller] in
        return controller
    }
    pushImpl = { [weak controller] c in
        (controller?.navigationController as? NavigationController)?.pushViewController(c)
    }
    return controller
}
