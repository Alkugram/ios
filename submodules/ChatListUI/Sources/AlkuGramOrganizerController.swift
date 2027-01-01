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

// AlkuGram ▸ Labels and Tabs: which automatic tabs the chat list shows, and the labels with their colors.

private final class AlkuGramOrganizerArguments {
    let setTab: (AlkuGramAutoTab, Bool) -> Void
    let openLabel: (Int32) -> Void
    let addLabel: () -> Void

    init(setTab: @escaping (AlkuGramAutoTab, Bool) -> Void, openLabel: @escaping (Int32) -> Void, addLabel: @escaping () -> Void) {
        self.setTab = setTab
        self.openLabel = openLabel
        self.addLabel = addLabel
    }
}

private enum AlkuGramOrganizerEntry: ItemListNodeEntry {
    case labelsHeader
    case label(Int32, AlkuGramChatLabel)
    case addLabel
    case labelsFooter
    case tabsHeader
    case tab(AlkuGramAutoTab, Bool)
    case tabsFooter

    var section: ItemListSectionId {
        switch self {
        case .labelsHeader, .label, .addLabel, .labelsFooter:
            return 0
        case .tabsHeader, .tab, .tabsFooter:
            return 1
        }
    }

    enum StableId: Hashable {
        case fixed(Int32)
        case label(Int32)
        case tab(Int32)
    }

    var stableId: StableId {
        switch self {
        case .labelsHeader: return .fixed(0)
        case let .label(_, label): return .label(label.id)
        case .addLabel: return .fixed(1)
        case .labelsFooter: return .fixed(2)
        case .tabsHeader: return .fixed(3)
        case let .tab(tab, _): return .tab(tab.rawValue)
        case .tabsFooter: return .fixed(4)
        }
    }

    private var order: Int32 {
        switch self {
        case .labelsHeader: return 0
        case let .label(index, _): return 1 + index
        case .addLabel: return 10_000
        case .labelsFooter: return 10_001
        case .tabsHeader: return 10_002
        case let .tab(tab, _): return 10_003 + tab.rawValue
        case .tabsFooter: return 20_000
        }
    }

    static func <(lhs: AlkuGramOrganizerEntry, rhs: AlkuGramOrganizerEntry) -> Bool {
        return lhs.order < rhs.order
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramOrganizerArguments
        switch self {
        case .labelsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("МЕТКИ ЧАТОВ", "CHAT LABELS", "聊天标签", "وسوم الدردشات"), sectionId: self.section)
        case let .label(_, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: label.title, label: "\(alkuGramLabelColorTitle(label.colorId)) · \(label.peerIds.count)", sectionId: self.section, style: .blocks, action: {
                arguments.openLabel(label.id)
            })
        case .addLabel:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Новая метка", "New Label", "新建标签", "وسم جديد"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.addLabel()
            })
        case .labelsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Метка видна прямо в строке чата. Поставить её: зажмите чат ▸ «Метки». Метки хранятся только на этом устройстве.", "A label shows right in the chat's row. To put one on, hold a chat ▸ “Labels”. Labels are stored on this device only.", "标签直接显示在聊天行中。长按聊天 ▸「标签」即可添加。标签仅保存在此设备上。", "يظهر الوسم في صف الدردشة. لإضافته اضغط مطولاً على الدردشة ▸ «الوسوم». تُحفظ الوسوم على هذا الجهاز فقط.")), sectionId: self.section)
        case .tabsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ВКЛАДКИ НАД СПИСКОМ", "TABS ABOVE THE LIST", "列表上方的分类", "علامات التبويب فوق القائمة"), sectionId: self.section)
        case let .tab(tab, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: tab.title, text: alkuGramAutoTabText(tab), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setTab(tab, value)
            })
        case .tabsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Чаты раскладываются сами, папки настраивать не нужно. Вкладки идут после ваших папок; архив в них не входит.", "Chats sort themselves, there are no folders to set up. The tabs come after your folders and leave out the archive.", "聊天会自动归类，无需设置文件夹。这些分类排在你的文件夹之后，不含归档。", "تُفرز الدردشات تلقائيًا دون إعداد مجلدات. تأتي علامات التبويب بعد مجلداتك ولا تشمل الأرشيف.")), sectionId: self.section)
        }
    }
}

private func alkuGramAutoTabText(_ tab: AlkuGramAutoTab) -> String? {
    switch tab {
    case .unread: return alkuL("Чаты с непрочитанным", "Chats with unread messages", "有未读消息的聊天", "دردشات بها رسائل غير مقروءة")
    case .admin: return alkuL("Группы и каналы, где вы админ или владелец", "Groups and channels where you are an admin or the owner", "你是管理员或所有者的群组和频道", "المجموعات والقنوات التي أنت مشرف أو مالك فيها")
    case .owner: return alkuL("Группы и каналы, которые создали вы", "Groups and channels you own", "你拥有的群组和频道", "المجموعات والقنوات التي تملكها")
    case .mentions: return alkuL("Чаты, где вас упомянули или ответили вам", "Chats where you were mentioned or replied to", "提到你或回复你的聊天", "دردشات أُشير إليك أو رُدّ عليك فيها")
    case .deletedAccounts: return alkuL("Чаты с удалёнными аккаунтами", "Chats with deleted accounts", "与已注销账号的聊天", "دردشات مع حسابات محذوفة")
    case .personal, .groups, .channels, .bots: return nil
    }
}

public func alkuGramOrganizerController(context: AccountContext) -> ViewController {
    let organizer = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId)
    var pushImpl: ((ViewController) -> Void)?
    var presentImpl: ((ViewController) -> Void)?
    let arguments = AlkuGramOrganizerArguments(setTab: { tab, value in
        organizer.update { state in
            state.tabs.removeAll(where: { $0 == tab })
            if value {
                state.tabs.append(tab)
            }
        }
    }, openLabel: { id in
        pushImpl?(alkuGramLabelController(context: context, id: id))
    }, addLabel: {
        alkuGramCreateLabel(context: context, peerId: nil, present: { presentImpl?($0) })
    })
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, organizer.state)
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AlkuGramOrganizerEntry] = [.labelsHeader]
        for (index, label) in state.labels.enumerated() {
            entries.append(.label(Int32(index), label))
        }
        entries.append(.addLabel)
        entries.append(.labelsFooter)
        entries.append(.tabsHeader)
        for tab in AlkuGramAutoTab.allCases {
            entries.append(.tab(tab, state.tabs.contains(tab)))
        }
        entries.append(.tabsFooter)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Метки и вкладки", "Labels and Tabs", "标签与分类", "الوسوم وعلامات التبويب")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    pushImpl = { [weak controller] c in
        controller?.push(c)
    }
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}

// MARK: - One label

private final class AlkuGramLabelArguments {
    let updateTitle: (String) -> Void
    let setColor: (Int32) -> Void
    let setShowsTab: (Bool) -> Void
    let delete: () -> Void

    init(updateTitle: @escaping (String) -> Void, setColor: @escaping (Int32) -> Void, setShowsTab: @escaping (Bool) -> Void, delete: @escaping () -> Void) {
        self.updateTitle = updateTitle
        self.setColor = setColor
        self.setShowsTab = setShowsTab
        self.delete = delete
    }
}

private enum AlkuGramLabelEntry: ItemListNodeEntry {
    case title(String)
    case showsTab(Bool)
    case colorHeader
    case color(Int32, Bool)
    case delete

    var section: ItemListSectionId {
        switch self {
        case .title, .showsTab: return 0
        case .colorHeader, .color: return 1
        case .delete: return 2
        }
    }

    var stableId: Int32 {
        switch self {
        case .title: return 0
        case .showsTab: return 1
        case .colorHeader: return 2
        case let .color(id, _): return 3 + id
        case .delete: return 100
        }
    }

    static func <(lhs: AlkuGramLabelEntry, rhs: AlkuGramLabelEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramLabelArguments
        switch self {
        case let .title(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: ""), text: text, placeholder: alkuL("Название", "Name", "名称", "الاسم"), type: .regular(capitalization: true, autocorrection: false), spacing: 0.0, maxLength: 24, sectionId: self.section, textUpdated: { value in
                arguments.updateTitle(value)
            }, action: {})
        case let .showsTab(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Вкладка над списком", "Tab Above the List", "列表上方的分类", "علامة تبويب فوق القائمة"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setShowsTab(value)
            })
        case .colorHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ЦВЕТ", "COLOR", "颜色", "اللون"), sectionId: self.section)
        case let .color(id, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: alkuGramLabelColorTitle(id), style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.setColor(id)
            })
        case .delete:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Удалить метку", "Delete Label", "删除标签", "حذف الوسم"), kind: .destructive, alignment: .center, sectionId: self.section, style: .blocks, action: {
                arguments.delete()
            })
        }
    }
}

private func alkuGramLabelController(context: AccountContext, id: Int32) -> ViewController {
    let organizer = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId)
    var dismissImpl: (() -> Void)?
    var presentImpl: ((ViewController) -> Void)?
    let update: (@escaping (inout AlkuGramChatLabel) -> Void) -> Void = { f in
        organizer.update { state in
            if let index = state.labels.firstIndex(where: { $0.id == id }) {
                f(&state.labels[index])
            }
        }
    }
    let arguments = AlkuGramLabelArguments(updateTitle: { value in
        // An empty field while retyping keeps the last name.
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            update { $0.title = title }
        }
    }, setColor: { colorId in
        update { $0.colorId = colorId }
    }, setShowsTab: { value in
        update { $0.showsTab = value }
    }, delete: {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentImpl?(textAlertController(context: context, title: nil, text: alkuL("Удалить метку? Сами чаты останутся.", "Delete this label? The chats stay.", "删除此标签？聊天会保留。", "حذف هذا الوسم؟ ستبقى الدردشات."), actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .destructiveAction, title: presentationData.strings.Common_Delete, action: {
                organizer.update { state in
                    state.labels.removeAll(where: { $0.id == id })
                }
                dismissImpl?()
            })
        ]))
    })
    // The field keeps what is typed; the stored name is only its first value.
    let initialTitle = organizer.current.labels.first(where: { $0.id == id })?.title ?? ""
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, organizer.state)
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AlkuGramLabelEntry] = []
        if let label = state.labels.first(where: { $0.id == id }) {
            entries.append(.title(initialTitle))
            entries.append(.showsTab(label.showsTab))
            entries.append(.colorHeader)
            for colorId in 0 ..< AlkuGramChatLabel.colorCount {
                entries.append(.color(colorId, label.colorId == colorId))
            }
            entries.append(.delete)
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Метка", "Label", "标签", "الوسم")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
