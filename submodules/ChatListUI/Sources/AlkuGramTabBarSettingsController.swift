import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import AccountContext
import UndoUI
import AvatarNode
import AppBundle
import ItemListPeerActionItem

private final class TabBarPreviewModel: Equatable {
    struct Slot {
        var token: String
        var title: String
        var image: UIImage?
        var avatar: Bool
    }

    let slots: [Slot]

    init(slots: [Slot]) {
        self.slots = slots
    }

    static func ==(lhs: TabBarPreviewModel, rhs: TabBarPreviewModel) -> Bool {
        guard lhs.slots.count == rhs.slots.count else {
            return false
        }
        for (lhsSlot, rhsSlot) in zip(lhs.slots, rhs.slots) {
            if lhsSlot.token != rhsSlot.token || lhsSlot.title != rhsSlot.title || lhsSlot.avatar != rhsSlot.avatar || lhsSlot.image !== rhsSlot.image {
                return false
            }
        }
        return true
    }
}

private final class TabBarSettingsArguments {
    let context: AccountContext
    var toggle: (String, Bool) -> Void = { _, _ in }
    var toggleSearch: (Bool) -> Void = { _ in }
    var addChat: () -> Void = {}
    var remove: (String) -> Void = { _ in }
    var reorder: ([String]) -> Void = { _ in }
    var peers: [String: EnginePeer] = [:]

    init(context: AccountContext) {
        self.context = context
    }
}

private func tabBarTokenId(_ token: String) -> Int32 {
    var hash: UInt32 = 2166136261
    for byte in token.utf8 {
        hash ^= UInt32(byte)
        hash &*= 16777619
    }
    return Int32(bitPattern: hash | 0x40000000)
}

private func tabBarLetterAvatar(_ peer: EnginePeer, size: CGFloat) -> UIImage? {
    let canvas = CGSize(width: size, height: size)
    return generateImage(canvas, rotatedContext: { canvas, context in
        context.clear(CGRect(origin: .zero, size: canvas))
        drawPeerAvatarLetters(context: context, size: canvas, font: avatarPlaceholderFont(size: floor(size * 0.42)), letters: peer.displayLetters, peerId: peer.id, nameColor: peer.nameColor)
    })
}

private func tabBarTemplateIcon(_ name: String, color: UIColor) -> UIImage? {
    return generateTintedImage(image: UIImage(bundleImageName: name), color: color)
}

/// A plugin's music service: the bar has no music icon of its own.
private func tabBarMusicIcon(color: UIColor) -> UIImage? {
    let configuration = UIImage.SymbolConfiguration(pointSize: 21.0, weight: .medium)
    guard let symbol = UIImage(systemName: "music.note", withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else {
        return nil
    }
    let size = CGSize(width: 30.0, height: 30.0)
    return UIGraphicsImageRenderer(size: size).image { _ in
        symbol.draw(at: CGPoint(x: floor((size.width - symbol.size.width) / 2.0), y: floor((size.height - symbol.size.height) / 2.0)))
    }
}

private enum TabBarSettingsEntry: ItemListNodeEntry {
    case preview(TabBarPreviewModel)
    case previewFooter
    case tabsHeader(String)
    case calls(Bool, Bool)
    case contacts(Bool, Bool)
    case news(Bool, Bool)
    case music(Int, AlkuGramTabBar.MusicService, Bool, Bool)
    case tabsFooter
    case chatsHeader
    case chat(Int, String)
    case addChat(Bool)
    case chatsFooter
    case searchButton(Bool)
    case searchFooter

    var section: ItemListSectionId {
        switch self {
        case .preview, .previewFooter:
            return 0
        case .tabsHeader, .calls, .contacts, .news, .music, .tabsFooter:
            return 1
        case .chatsHeader, .chat, .addChat, .chatsFooter:
            return 2
        case .searchButton, .searchFooter:
            return 3
        }
    }

    var stableId: Int32 {
        switch self {
        case .preview:
            return 1
        case .previewFooter:
            return 2
        case .tabsHeader:
            return 3
        case .calls:
            return 4
        case .contacts:
            return 5
        case .news:
            return 6
        case let .music(_, service, _, _):
            return tabBarTokenId(service.token)
        case .tabsFooter:
            return 7
        case .chatsHeader:
            return 8
        case let .chat(_, token):
            return tabBarTokenId(token)
        case .addChat:
            return 9
        case .chatsFooter:
            return 10
        case .searchButton:
            return 11
        case .searchFooter:
            return 12
        }
    }

    private var sortIndex: Int {
        switch self {
        case .preview:
            return 0
        case .previewFooter:
            return 1
        case .tabsHeader:
            return 0
        case .calls:
            return 1
        case .contacts:
            return 2
        case .news:
            return 3
        case let .music(index, _, _, _):
            return 10 + index
        case .tabsFooter:
            return 100
        case .chatsHeader:
            return 0
        case let .chat(index, _):
            return 1 + index
        case .addChat:
            return 100
        case .chatsFooter:
            return 101
        case .searchButton:
            return 0
        case .searchFooter:
            return 1
        }
    }

    static func ==(lhs: TabBarSettingsEntry, rhs: TabBarSettingsEntry) -> Bool {
        switch (lhs, rhs) {
        case let (.preview(lhsModel), .preview(rhsModel)):
            return lhsModel == rhsModel
        case (.previewFooter, .previewFooter), (.tabsFooter, .tabsFooter), (.chatsHeader, .chatsHeader), (.chatsFooter, .chatsFooter):
            return true
        case let (.tabsHeader(lhsText), .tabsHeader(rhsText)):
            return lhsText == rhsText
        case let (.calls(lhsOn, lhsRoom), .calls(rhsOn, rhsRoom)), let (.contacts(lhsOn, lhsRoom), .contacts(rhsOn, rhsRoom)), let (.news(lhsOn, lhsRoom), .news(rhsOn, rhsRoom)):
            return lhsOn == rhsOn && lhsRoom == rhsRoom
        case let (.chat(lhsIndex, lhsToken), .chat(rhsIndex, rhsToken)):
            return lhsIndex == rhsIndex && lhsToken == rhsToken
        case let (.addChat(lhsEnabled), .addChat(rhsEnabled)):
            return lhsEnabled == rhsEnabled
        case let (.music(lhsIndex, lhsService, lhsOn, lhsRoom), .music(rhsIndex, rhsService, rhsOn, rhsRoom)):
            return lhsIndex == rhsIndex && lhsService == rhsService && lhsOn == rhsOn && lhsRoom == rhsRoom
        case let (.searchButton(lhsOn), .searchButton(rhsOn)):
            return lhsOn == rhsOn
        case (.searchFooter, .searchFooter):
            return true
        default:
            return false
        }
    }

    static func <(lhs: TabBarSettingsEntry, rhs: TabBarSettingsEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! TabBarSettingsArguments
        switch self {
        case let .preview(model):
            return TabBarPreviewItem(presentationData: presentationData, model: model, vertical: DeviceMetrics.hasMultipleDisplays, reorder: { tokens in
                arguments.reorder(tokens)
            })
        case .previewFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Удерживайте вкладку на панели и перетащите её, чтобы поменять порядок.", "Hold a tab on the bar and drag it to change the order.", "按住栏上的标签页并拖动以更改顺序。", "اضغط مطولًا على علامة تبويب في الشريط واسحبها لتغيير الترتيب.")), sectionId: self.section)
        case let .tabsHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .calls(on, canTurnOn):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: tabBarTemplateIcon("Chat List/Tabs/IconCalls", color: presentationData.theme.list.itemAccentColor), title: presentationData.strings.Calls_TabTitle, value: on, enabled: on || canTurnOn, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(AlkuGramTabBar.calls, value)
            }, activatedWhileDisabled: {
                arguments.toggle(AlkuGramTabBar.calls, true)
            })
        case let .contacts(on, canTurnOn):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: tabBarTemplateIcon("Chat List/Tabs/IconContacts", color: presentationData.theme.list.itemAccentColor), title: presentationData.strings.Contacts_Title, value: on, enabled: on || canTurnOn, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(AlkuGramTabBar.contacts, value)
            }, activatedWhileDisabled: {
                arguments.toggle(AlkuGramTabBar.contacts, true)
            })
        case let .news(on, canTurnOn):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: tabBarTemplateIcon("Chat List/Tabs/IconNews", color: presentationData.theme.list.itemAccentColor), title: presentationData.strings.News_Title, value: on, enabled: on || canTurnOn, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(AlkuGramTabBar.news, value)
            }, activatedWhileDisabled: {
                arguments.toggle(AlkuGramTabBar.news, true)
            })
        case let .music(_, service, on, canTurnOn):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: tabBarMusicIcon(color: presentationData.theme.list.itemAccentColor), title: service.name, value: on, enabled: on || canTurnOn, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggle(service.token, value)
            }, activatedWhileDisabled: {
                arguments.toggle(service.token, true)
            })
        case .tabsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Чаты и Настройки всегда на панели. Всего на ней помещается пять вкладок.", "Chats and Settings always stay on the bar. It holds five tabs in total.", "聊天和设置始终留在栏上。栏上最多可容纳五个标签页。", "تبقى المحادثات والإعدادات دائمًا على الشريط. يتسع لخمس علامات تبويب.")), sectionId: self.section)
        case .chatsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ЧАТЫ НА ПАНЕЛИ", "CHATS ON THE BAR", "栏上的聊天", "المحادثات على الشريط"), sectionId: self.section)
        case let .chat(_, token):
            let peer = arguments.peers[token]
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: nil, context: arguments.context, iconPeer: peer, title: peer?.compactDisplayTitle ?? "…", label: alkuL("Убрать", "Remove", "移除", "إزالة"), sectionId: self.section, style: .blocks, disclosureStyle: .none, action: {
                arguments.remove(token)
            })
        case let .addChat(enabled):
            return ItemListPeerActionItem(presentationData: presentationData, systemStyle: .glass, icon: PresentationResourcesItemList.plusIconImage(presentationData.theme), title: alkuL("Добавить чат", "Add Chat", "添加聊天", "إضافة محادثة"), sectionId: self.section, height: .generic, color: enabled ? .accent : .disabled, editing: false, action: {
                arguments.addChat()
            })
        case .chatsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Чат на панели открывается одним нажатием.", "A chat on the bar opens with one tap.", "栏上的聊天点一下即可打开。", "تُفتح دردشة على الشريط بلمسة واحدة.")), sectionId: self.section)
        case let .searchButton(on):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: tabBarTemplateIcon("Navigation/Search", color: presentationData.theme.list.itemAccentColor), title: alkuL("Кнопка поиска", "Search Button", "搜索按钮", "زر البحث"), value: on, sectionId: self.section, style: .blocks, updated: { value in
                arguments.toggleSearch(value)
            })
        case .searchFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Лупа справа от вкладок. Без неё поиск остаётся вверху экранов.", "The magnifier beside the tabs. Without it, search stays at the top of the screens.", "标签页右侧的放大镜。没有它时，搜索仍留在屏幕顶部。", "العدسة بجانب علامات التبويب. بدونها يبقى البحث أعلى الشاشات.")), sectionId: self.section)
        }
    }
}

private func tabBarIconName(_ token: String) -> String {
    switch token {
    case AlkuGramTabBar.calls:
        return "Chat List/Tabs/IconCalls"
    case AlkuGramTabBar.contacts:
        return "Chat List/Tabs/IconContacts"
    case AlkuGramTabBar.news:
        return "Chat List/Tabs/IconNews"
    case AlkuGramTabBar.settings:
        return "Chat List/Tabs/IconSettings"
    default:
        return "Chat List/Tabs/IconChats"
    }
}

private func tabBarSlotTitle(token: String, peers: [String: EnginePeer], strings: PresentationStrings) -> String {
    switch token {
    case AlkuGramTabBar.chats:
        return strings.DialogList_Title
    case AlkuGramTabBar.settings:
        return strings.Settings_Title
    case AlkuGramTabBar.calls:
        return strings.Calls_TabTitle
    case AlkuGramTabBar.contacts:
        return strings.Contacts_Title
    case AlkuGramTabBar.news:
        return strings.News_Title
    default:
        if let service = AlkuGramTabBar.musicService(token: token) {
            return service.name
        }
        return peers[token]?.compactDisplayTitle ?? token
    }
}

public func alkuGramTabBarSettingsController(context: AccountContext) -> ViewController {
    let arguments = TabBarSettingsArguments(context: context)

    let namesSignal = AlkuGramSettingsStore.shared.settings
    |> mapToSignal { settings -> Signal<(AlkuGramSettings, [String: EnginePeer], [String: UIImage]), NoError> in
        let items = AlkuGramTabBar.barItems(settings: settings)
        let peers: [(String, EnginePeer.Id)] = items.compactMap { token in
            guard token.hasPrefix("p:"), let value = Int64(token.dropFirst(2)) else {
                return nil
            }
            return (token, EnginePeer.Id(value))
        }
        if peers.isEmpty {
            return .single((settings, [:], [:]))
        }
        return combineLatest(peers.map { token, peerId in
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<(String, EnginePeer?, UIImage?), NoError> in
                guard let peer else {
                    return .single((token, nil, nil))
                }
                let letters = tabBarLetterAvatar(peer, size: 32.0)
                if let representation = peer.profileImageRepresentations.first, let signal = peerAvatarImage(account: context.account, peerReference: PeerReference(peer), authorOfMessage: nil, representation: representation, displayDimensions: CGSize(width: 32.0, height: 32.0), emptyColor: nil, synchronousLoad: false) {
                    return signal
                    |> map { image in
                        return (token, peer, image?.0 ?? letters)
                    }
                }
                return .single((token, peer, letters))
            }
        })
        |> map { rows in
            var peers: [String: EnginePeer] = [:]
            var avatars: [String: UIImage] = [:]
            for (token, peer, image) in rows {
                if let peer {
                    peers[token] = peer
                }
                if let image {
                    avatars[token] = image
                }
            }
            return (settings, peers, avatars)
        }
    }

    // Music services of plugins, which can be tabs too; the list changes as plugins are turned on and off.
    let musicServicesSignal: Signal<[AlkuGramTabBar.MusicService], NoError> = Signal { subscriber in
        subscriber.putNext(AlkuGramTabBar.musicServices)
        let observer = NotificationCenter.default.addObserver(forName: AlkuGramTabBar.musicServicesDidChange, object: nil, queue: .main, using: { _ in
            subscriber.putNext(AlkuGramTabBar.musicServices)
        })
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    |> runOn(.mainQueue())

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        namesSignal,
        musicServicesSignal
    )
    |> map { presentationData, names, musicServices -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let (settings, peers, avatars) = names
        let items = AlkuGramTabBar.barItems(settings: settings)
        let room = AlkuGramTabBar.optionalCount(items) < AlkuGramTabBar.extraLimit
        let accent = presentationData.theme.list.itemAccentColor
        let inactive = presentationData.theme.list.itemPrimaryTextColor
        var slots: [TabBarPreviewModel.Slot] = []
        for token in items {
            if token.hasPrefix("p:") {
                slots.append(TabBarPreviewModel.Slot(token: token, title: peers[token]?.compactDisplayTitle ?? "", image: avatars[token], avatar: true))
            } else if AlkuGramTabBar.musicService(token: token) != nil {
                slots.append(TabBarPreviewModel.Slot(token: token, title: tabBarSlotTitle(token: token, peers: peers, strings: presentationData.strings), image: tabBarMusicIcon(color: inactive), avatar: false))
            } else {
                let color = token == AlkuGramTabBar.chats ? accent : inactive
                slots.append(TabBarPreviewModel.Slot(token: token, title: tabBarSlotTitle(token: token, peers: peers, strings: presentationData.strings), image: tabBarTemplateIcon(tabBarIconName(token), color: color), avatar: false))
            }
        }
        arguments.peers = peers

        var entries: [TabBarSettingsEntry] = [.preview(TabBarPreviewModel(slots: slots)), .previewFooter]
        entries.append(.tabsHeader(alkuL("ВКЛАДКИ · \(items.count) ИЗ \(AlkuGramTabBar.slotLimit)", "TABS · \(items.count) OF \(AlkuGramTabBar.slotLimit)", "标签页 · \(items.count) / \(AlkuGramTabBar.slotLimit)", "علامات التبويب · \(items.count) من \(AlkuGramTabBar.slotLimit)")))
        entries.append(.calls(items.contains(AlkuGramTabBar.calls), room))
        entries.append(.contacts(items.contains(AlkuGramTabBar.contacts), room))
        entries.append(.news(items.contains(AlkuGramTabBar.news), room))
        for (index, service) in musicServices.enumerated() {
            entries.append(.music(index, service, items.contains(service.token), room))
        }
        entries.append(.tabsFooter)
        entries.append(.chatsHeader)
        for (index, token) in items.filter({ $0.hasPrefix("p:") }).enumerated() {
            entries.append(.chat(index, token))
        }
        entries.append(.addChat(room))
        entries.append(.chatsFooter)
        entries.append(.searchButton(!settings.hideTabBarSearch))
        entries.append(.searchFooter)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Нижняя панель", "Bottom Bar", "底部栏", "الشريط السفلي")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: true)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)

    let showToast: (String) -> Void = { [weak controller] text in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }

    let commit: ([String]) -> Void = { items in
        let normalized = AlkuGramTabBar.normalize(items)
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings.tabBarItemsConfigured = true
            settings.tabBarItems = normalized
            return settings
        }
    }

    let currentItems: () -> [String] = {
        return AlkuGramTabBar.barItems(settings: AlkuGramSettingsStore.shared.current)
    }

    arguments.toggleSearch = { on in
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings.hideTabBarSearch = !on
            return settings
        }
    }

    arguments.toggle = { token, on in
        var items = currentItems()
        if on {
            if items.contains(token) {
                return
            }
            if AlkuGramTabBar.optionalCount(items) >= AlkuGramTabBar.extraLimit {
                showToast(alkuL("В панели уже 5 вкладок.", "The bar already has 5 tabs.", "栏位已有 5 个标签页。", "الشريط يحتوي بالفعل على 5 علامات تبويب."))
                return
            }
            if let settingsIndex = items.lastIndex(of: AlkuGramTabBar.settings), settingsIndex == items.count - 1 {
                items.insert(token, at: settingsIndex)
            } else {
                items.append(token)
            }
        } else {
            items.removeAll { $0 == token }
        }
        commit(items)
    }
    arguments.remove = { token in
        if token == AlkuGramTabBar.chats || token == AlkuGramTabBar.settings {
            return
        }
        var items = currentItems()
        items.removeAll { $0 == token }
        commit(items)
    }
    arguments.addChat = { [weak controller] in
        let items = currentItems()
        if AlkuGramTabBar.optionalCount(items) >= AlkuGramTabBar.extraLimit {
            showToast(alkuL("В панели уже 5 вкладок.", "The bar already has 5 tabs.", "栏位已有 5 个标签页。", "الشريط يحتوي بالفعل على 5 علامات تبويب."))
            return
        }
        var excluded = Set<EnginePeer.Id>()
        for token in items {
            if token.hasPrefix("p:"), let value = Int64(token.dropFirst(2)) {
                excluded.insert(EnginePeer.Id(value))
            }
        }
        let selection = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.excludeSecretChats], title: alkuL("Чат в панели", "Chat in the Bar", "栏内聊天", "محادثة في الشريط"), excludedPeerIds: excluded))
        selection.peerSelected = { [weak selection] peer, _ in
            var items = currentItems()
            let token = "p:\(peer.id.toInt64())"
            if !items.contains(token) && AlkuGramTabBar.optionalCount(items) < AlkuGramTabBar.extraLimit {
                if let settingsIndex = items.lastIndex(of: AlkuGramTabBar.settings), settingsIndex == items.count - 1 {
                    items.insert(token, at: settingsIndex)
                } else {
                    items.append(token)
                }
                commit(items)
            }
            selection?.dismiss()
        }
        (controller?.navigationController as? NavigationController)?.pushViewController(selection)
    }

    arguments.reorder = { tokens in
        commit(tokens)
    }

    return controller
}


private final class TabBarPreviewItem: ListViewItem, ItemListItem {
    let presentationData: ItemListPresentationData
    let model: TabBarPreviewModel
    /// iPhone Duo: the app's tab bar is a vertical column at the screen's side edge, so the preview shows it that way.
    let vertical: Bool
    let reorder: ([String]) -> Void
    let sectionId: ItemListSectionId = 0
    let tag: ItemListItemTag? = nil

    init(presentationData: ItemListPresentationData, model: TabBarPreviewModel, vertical: Bool, reorder: @escaping ([String]) -> Void) {
        self.presentationData = presentationData
        self.model = model
        self.vertical = vertical
        self.reorder = reorder
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = TabBarPreviewItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let nodeValue = node() as? TabBarPreviewItemNode else {
                return
            }
            let makeLayout = nodeValue.asyncLayout()
            async {
                let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                Queue.mainQueue().async {
                    completion(layout, { _ in apply() })
                }
            }
        }
    }

    let selectable = false
}

/// One tab of the preview bar: an icon or a round avatar over its title, with the selection pill for Chats.
private final class TabBarPreviewSlotView: UIView {
    let token: String
    private let pillView = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let isSelectedTab: Bool

    init(slot: TabBarPreviewModel.Slot, theme: PresentationTheme) {
        self.token = slot.token
        self.isSelectedTab = slot.token == AlkuGramTabBar.chats
        super.init(frame: .zero)

        self.pillView.backgroundColor = theme.list.itemAccentColor.withAlphaComponent(0.16)
        self.pillView.isHidden = !self.isSelectedTab
        self.addSubview(self.pillView)

        self.iconView.image = slot.image
        self.iconView.contentMode = slot.avatar ? .scaleAspectFill : .center
        self.iconView.clipsToBounds = slot.avatar
        self.addSubview(self.iconView)

        self.titleLabel.text = slot.title
        self.titleLabel.font = Font.medium(10.0)
        self.titleLabel.textAlignment = .center
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.textColor = self.isSelectedTab ? theme.list.itemAccentColor : theme.list.itemPrimaryTextColor
        self.addSubview(self.titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        let pillFrame = CGRect(x: 3.0, y: 4.0, width: size.width - 6.0, height: size.height - 8.0)
        self.pillView.frame = pillFrame
        self.pillView.layer.cornerRadius = pillFrame.height / 2.0
        let iconSide: CGFloat = 28.0
        self.iconView.frame = CGRect(x: floor((size.width - iconSide) / 2.0), y: 8.0, width: iconSide, height: iconSide)
        self.iconView.layer.cornerRadius = self.iconView.clipsToBounds ? iconSide / 2.0 : 0.0
        self.titleLabel.frame = CGRect(x: 4.0, y: 39.0, width: size.width - 8.0, height: 14.0)
    }
}

private final class TabBarPreviewItemNode: ListViewItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    private var item: TabBarPreviewItem?

    private var screenView: UIView?
    private var screenGradient: CAGradientLayer?
    private var placeholderRows: [UIView] = []
    private var barView: UIView?
    private var slotViews: [TabBarPreviewSlotView] = []
    private var order: [String] = []
    private var barFrame: CGRect = .zero
    private var vertical = false

    private var draggingView: TabBarPreviewSlotView?
    private var dragStartCenter: CGFloat = 0.0
    private var dragStartTouch: CGFloat = 0.0
    private let haptic = HapticFeedback()

    var tag: ItemListItemTag? {
        return nil
    }

    override var canBeSelected: Bool {
        return false
    }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false

        super.init(layerBacked: false)
    }

    func asyncLayout() -> (_ item: TabBarPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        let currentItem = self.item
        return { [weak self] item, params, neighbors in
            let height: CGFloat = item.vertical ? max(176.0, CGFloat(item.model.slots.count) * TabBarPreviewItemNode.verticalSlotHeight + 44.0) : 176.0
            let contentSize = CGSize(width: params.width, height: height)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let separatorHeight = UIScreenPixel
            return (ListViewItemNodeLayout(contentSize: contentSize, insets: insets), { [weak self] in
                guard let self else {
                    return
                }
                self.item = item
                let theme = item.presentationData.theme
                let themeUpdated = currentItem?.presentationData.theme !== theme
                if themeUpdated {
                    self.backgroundNode.backgroundColor = theme.list.itemBlocksBackgroundColor
                }
                if self.backgroundNode.supernode == nil {
                    self.insertSubnode(self.backgroundNode, at: 0)
                }
                if self.maskNode.supernode == nil {
                    self.insertSubnode(self.maskNode, aboveSubnode: self.backgroundNode)
                }
                let hasCorners = itemListHasRoundedBlockLayout(params)
                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(theme, top: true, bottom: true, glass: true) : nil
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

                let cardFrame = CGRect(x: params.leftInset, y: 0.0, width: params.width - params.leftInset - params.rightInset, height: height)
                let verticalUpdated = self.vertical != item.vertical
                self.vertical = item.vertical
                self.updateScene(cardFrame: cardFrame, model: item.model, theme: theme, themeUpdated: themeUpdated || verticalUpdated || self.screenView == nil, previousModel: currentItem?.model)
            })
        }
    }

    static let verticalSlotHeight: CGFloat = 56.0
    private static let verticalBarWidth: CGFloat = 60.0

    private func updateScene(cardFrame: CGRect, model: TabBarPreviewModel, theme: PresentationTheme, themeUpdated: Bool, previousModel: TabBarPreviewModel?) {
        let screenView: UIView
        if let current = self.screenView {
            screenView = current
        } else {
            screenView = UIView()
            screenView.clipsToBounds = true
            screenView.layer.cornerRadius = 22.0
            if #available(iOS 13.0, *) {
                screenView.layer.cornerCurve = .continuous
            }
            let gradient = CAGradientLayer()
            screenView.layer.addSublayer(gradient)
            self.screenGradient = gradient
            for _ in 0 ..< 3 {
                let row = UIView()
                screenView.addSubview(row)
                self.placeholderRows.append(row)
            }
            let barView = UIView()
            barView.layer.shadowColor = UIColor.black.cgColor
            barView.layer.shadowOpacity = 0.28
            barView.layer.shadowRadius = 12.0
            barView.layer.shadowOffset = CGSize(width: 0.0, height: 4.0)
            screenView.addSubview(barView)
            self.barView = barView
            self.view.addSubview(screenView)
            self.screenView = screenView
        }
        guard let barView = self.barView, let gradient = self.screenGradient else {
            return
        }

        let screenFrame = cardFrame.insetBy(dx: 12.0, dy: 12.0)
        screenView.frame = screenFrame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = screenView.bounds
        CATransaction.commit()

        if themeUpdated {
            let accent = theme.list.itemAccentColor
            gradient.colors = [accent.withAlphaComponent(0.26).cgColor, accent.withAlphaComponent(0.05).cgColor]
            gradient.startPoint = CGPoint(x: 0.0, y: 0.0)
            gradient.endPoint = CGPoint(x: 1.0, y: 1.0)
            screenView.backgroundColor = theme.list.blocksBackgroundColor
            barView.backgroundColor = theme.list.itemBlocksBackgroundColor
            barView.layer.borderColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.12).cgColor
            barView.layer.borderWidth = 1.0
            for row in self.placeholderRows {
                row.subviews.forEach { $0.removeFromSuperview() }
                let avatar = UIView()
                avatar.backgroundColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.10)
                row.addSubview(avatar)
                let line1 = UIView()
                line1.backgroundColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.10)
                row.addSubview(line1)
                let line2 = UIView()
                line2.backgroundColor = theme.list.itemPrimaryTextColor.withAlphaComponent(0.06)
                row.addSubview(line2)
            }
        }

        // Faint chat rows behind the bar, so the preview reads as the bottom of a chat list.
        for (index, row) in self.placeholderRows.enumerated() {
            // Beside a vertical bar the rows end short of it, as the chat list keeps clear of the side column.
            let rowsWidth = screenFrame.width - 28.0 - (self.vertical ? TabBarPreviewItemNode.verticalBarWidth + 10.0 : 0.0)
            let rowFrame = CGRect(x: 14.0, y: 12.0 + CGFloat(index) * 30.0, width: rowsWidth, height: 24.0)
            row.frame = rowFrame
            row.alpha = 1.0 - CGFloat(index) * 0.25
            if row.subviews.count == 3 {
                row.subviews[0].frame = CGRect(x: 0.0, y: 0.0, width: 24.0, height: 24.0)
                row.subviews[0].layer.cornerRadius = 12.0
                row.subviews[1].frame = CGRect(x: 34.0, y: 3.0, width: rowFrame.width * (index == 1 ? 0.42 : 0.55), height: 7.0)
                row.subviews[1].layer.cornerRadius = 3.5
                row.subviews[2].frame = CGRect(x: 34.0, y: 15.0, width: rowFrame.width * (index == 2 ? 0.5 : 0.7), height: 6.0)
                row.subviews[2].layer.cornerRadius = 3.0
            }
        }

        let barFrame: CGRect
        if self.vertical {
            // As on the device: a column at the side edge, ending near the bottom of the screen.
            let barWidth = TabBarPreviewItemNode.verticalBarWidth
            let barHeight = CGFloat(max(model.slots.count, 1)) * TabBarPreviewItemNode.verticalSlotHeight
            barFrame = CGRect(x: screenFrame.width - barWidth - 10.0, y: screenFrame.height - barHeight - 10.0, width: barWidth, height: barHeight)
        } else {
            let barHeight: CGFloat = 60.0
            barFrame = CGRect(x: 10.0, y: screenFrame.height - barHeight - 10.0, width: screenFrame.width - 20.0, height: barHeight)
        }
        barView.frame = barFrame
        barView.layer.cornerRadius = min(barFrame.width, barFrame.height) / 2.0
        if #available(iOS 13.0, *) {
            barView.layer.cornerCurve = .continuous
        }
        self.barFrame = barFrame

        if self.draggingView != nil {
            return
        }
        if themeUpdated || previousModel != model || self.slotViews.count != model.slots.count {
            self.slotViews.forEach { $0.removeFromSuperview() }
            self.slotViews = model.slots.map { slot in
                let slotView = TabBarPreviewSlotView(slot: slot, theme: theme)
                let gesture = UILongPressGestureRecognizer(target: self, action: #selector(self.slotLongPress(_:)))
                gesture.minimumPressDuration = 0.2
                slotView.addGestureRecognizer(gesture)
                barView.addSubview(slotView)
                return slotView
            }
            self.order = model.slots.map(\.token)
        }
        self.layoutSlots(animated: false)
    }

    /// A slot's length along the bar: its width in the horizontal bar, its height in the vertical one.
    private var slotLength: CGFloat {
        let length = self.vertical ? self.barFrame.height : self.barFrame.width
        return length / CGFloat(max(self.order.count, 1))
    }

    private func slotFrame(index: Int) -> CGRect {
        let length = self.slotLength
        if self.vertical {
            return CGRect(x: 0.0, y: length * CGFloat(index), width: self.barFrame.width, height: length)
        }
        return CGRect(x: length * CGFloat(index), y: 0.0, width: length, height: self.barFrame.height)
    }

    private func layoutSlots(animated: Bool) {
        let apply = {
            for slotView in self.slotViews where slotView !== self.draggingView {
                guard let index = self.order.firstIndex(of: slotView.token) else {
                    continue
                }
                let frame = self.slotFrame(index: index)
                slotView.bounds = CGRect(origin: .zero, size: frame.size)
                slotView.center = CGPoint(x: frame.midX, y: frame.midY)
            }
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    @objc private func slotLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let slotView = gesture.view as? TabBarPreviewSlotView, let barView = self.barView else {
            return
        }
        let location = gesture.location(in: barView)
        switch gesture.state {
        case .began:
            self.draggingView = slotView
            self.dragStartCenter = self.vertical ? slotView.center.y : slotView.center.x
            self.dragStartTouch = self.vertical ? location.y : location.x
            barView.bringSubviewToFront(slotView)
            self.haptic.impact(.light)
            UIView.animate(withDuration: 0.2, delay: 0.0, options: [.beginFromCurrentState], animations: {
                slotView.transform = CGAffineTransform(scaleX: 1.16, y: 1.16).translatedBy(x: 0.0, y: -4.0)
                slotView.alpha = 0.92
            })
        case .changed:
            guard self.draggingView === slotView else {
                return
            }
            let length = self.slotLength
            let barLength = self.vertical ? self.barFrame.height : self.barFrame.width
            let touch = self.vertical ? location.y : location.x
            let center = min(barLength - length / 2.0, max(length / 2.0, self.dragStartCenter + touch - self.dragStartTouch))
            slotView.center = self.vertical ? CGPoint(x: slotView.center.x, y: center) : CGPoint(x: center, y: slotView.center.y)
            let target = min(self.order.count - 1, max(0, Int(center / length)))
            if let current = self.order.firstIndex(of: slotView.token), current != target {
                self.order.remove(at: current)
                self.order.insert(slotView.token, at: target)
                self.haptic.tap()
                self.layoutSlots(animated: true)
            }
        case .ended, .cancelled, .failed:
            guard self.draggingView === slotView else {
                return
            }
            self.draggingView = nil
            let index = self.order.firstIndex(of: slotView.token) ?? 0
            let frame = self.slotFrame(index: index)
            UIView.animate(withDuration: 0.3, delay: 0.0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.0, options: [.beginFromCurrentState], animations: {
                slotView.transform = .identity
                slotView.alpha = 1.0
                slotView.center = CGPoint(x: frame.midX, y: frame.midY)
            })
            if let item = self.item, self.order != item.model.slots.map(\.token) {
                item.reorder(self.order)
            }
        default:
            break
        }
    }
}
