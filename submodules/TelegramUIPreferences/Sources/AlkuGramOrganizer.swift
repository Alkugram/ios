import Foundation
import SwiftSignalKit
import TelegramCore

// AlkuGram: what the user sorts their chats and messages with: chat labels, automatic chat tabs and message bookmarks.
// Everything stays on this device (UserDefaults, per account) and nothing is sent to Telegram.

/// A colored label ("Work", "Urgent") the user puts on chats. The color is a folder tag color (0...6).
public struct AlkuGramChatLabel: Codable, Equatable {
    public static let colorCount: Int32 = 7

    public var id: Int32
    public var title: String
    public var colorId: Int32
    public var peerIds: [Int64]
    /// Whether the label has a tab of its own above the chat list.
    public var showsTab: Bool

    public init(id: Int32, title: String, colorId: Int32, peerIds: [Int64], showsTab: Bool) {
        self.id = id
        self.title = title
        self.colorId = colorId
        self.peerIds = peerIds
        self.showsTab = showsTab
    }
}

/// A tab the chats sort themselves into, without a Telegram folder.
public enum AlkuGramAutoTab: Int32, CaseIterable, Codable {
    case unread = 0
    case personal = 1
    case groups = 2
    case channels = 3
    case bots = 4
    case admin = 5
    case owner = 6
    case mentions = 7
    case deletedAccounts = 8

    public var title: String {
        switch self {
        case .unread: return alkuL("Новые", "New", "未读", "جديد")
        case .personal: return alkuL("Личные", "Personal", "私聊", "شخصي")
        case .groups: return alkuL("Группы", "Groups", "群组", "مجموعات")
        case .channels: return alkuL("Каналы", "Channels", "频道", "قنوات")
        case .bots: return alkuL("Боты", "Bots", "机器人", "بوتات")
        case .admin: return alkuL("Я админ", "I'm Admin", "我管理的", "أنا مشرف")
        case .owner: return alkuL("Мои", "Owned", "我创建的", "أملكها")
        case .mentions: return alkuL("Упоминания", "Mentions", "提及", "إشارات")
        case .deletedAccounts: return alkuL("Удалённые", "Deleted", "已注销", "محذوفة")
        }
    }
}

/// A message the user saved to come back to.
public struct AlkuGramBookmark: Codable, Equatable {
    public var peerId: Int64
    public var namespace: Int32
    public var id: Int32
    /// The forum topic the message is in.
    public var threadId: Int64?
    public var chatTitle: String
    public var text: String
    public var messageDate: Int32
    public var addedDate: Int32

    public init(messageId: EngineMessage.Id, threadId: Int64?, chatTitle: String, text: String, messageDate: Int32, addedDate: Int32) {
        self.peerId = messageId.peerId.toInt64()
        self.namespace = messageId.namespace
        self.id = messageId.id
        self.threadId = threadId
        self.chatTitle = chatTitle
        self.text = text
        self.messageDate = messageDate
        self.addedDate = addedDate
    }

    public var messageId: EngineMessage.Id {
        return EngineMessage.Id(peerId: EnginePeer.Id(self.peerId), namespace: self.namespace, id: self.id)
    }
}

public struct AlkuGramOrganizerState: Codable, Equatable {
    public var labels: [AlkuGramChatLabel] = []
    public var tabs: [AlkuGramAutoTab] = []
    public var bookmarks: [AlkuGramBookmark] = []

    public init() {
    }

    public func labels(for peerId: EnginePeer.Id) -> [AlkuGramChatLabel] {
        let value = peerId.toInt64()
        return self.labels.filter { $0.peerIds.contains(value) }
    }

    public mutating func addLabel(title: String, peerId: EnginePeer.Id?) {
        let id = (self.labels.map(\.id).max() ?? 0) + 1
        // The first color no label uses yet.
        let used = Set(self.labels.map(\.colorId))
        let colorId = (0 ..< AlkuGramChatLabel.colorCount).first(where: { !used.contains($0) }) ?? (id % AlkuGramChatLabel.colorCount)
        self.labels.append(AlkuGramChatLabel(id: id, title: title, colorId: colorId, peerIds: peerId.map { [$0.toInt64()] } ?? [], showsTab: false))
    }

    public mutating func toggleLabel(id: Int32, peerId: EnginePeer.Id) {
        guard let index = self.labels.firstIndex(where: { $0.id == id }) else {
            return
        }
        let value = peerId.toInt64()
        if self.labels[index].peerIds.contains(value) {
            self.labels[index].peerIds.removeAll(where: { $0 == value })
        } else {
            self.labels[index].peerIds.append(value)
        }
    }

    /// Takes the tab of a local folder (an automatic tab, or a label's) off the folder bar.
    public mutating func hideTab(folderId: Int32) {
        if folderId >= alkuGramLabelIdBase {
            if let index = self.labels.firstIndex(where: { alkuGramLabelIdBase + $0.id == folderId }) {
                self.labels[index].showsTab = false
            }
        } else {
            self.tabs.removeAll(where: { alkuGramAutoTabIdBase + $0.rawValue == folderId })
        }
    }

    public func isBookmarked(_ id: EngineMessage.Id) -> Bool {
        return self.bookmarks.contains(where: { $0.messageId == id })
    }
}

public final class AlkuGramOrganizer {
    private static let instances = Atomic<[Int64: AlkuGramOrganizer]>(value: [:])

    public static func shared(accountPeerId: EnginePeer.Id) -> AlkuGramOrganizer {
        let key = accountPeerId.toInt64()
        var result: AlkuGramOrganizer?
        let _ = self.instances.modify { instances in
            if let current = instances[key] {
                result = current
                return instances
            }
            var instances = instances
            let created = AlkuGramOrganizer(key: "alkugram.organizer.\(key)")
            instances[key] = created
            result = created
            return instances
        }
        return result!
    }

    private let key: String
    private let value: Atomic<AlkuGramOrganizerState>
    private let promise: ValuePromise<AlkuGramOrganizerState>

    private init(key: String) {
        self.key = key
        var state = AlkuGramOrganizerState()
        if let data = UserDefaults.standard.data(forKey: key), let decoded = try? JSONDecoder().decode(AlkuGramOrganizerState.self, from: data) {
            state = decoded
        }
        self.value = Atomic(value: state)
        self.promise = ValuePromise(state, ignoreRepeated: true)
    }

    public var current: AlkuGramOrganizerState {
        return self.value.with { $0 }
    }

    public var state: Signal<AlkuGramOrganizerState, NoError> {
        return self.promise.get()
    }

    public func update(_ f: (inout AlkuGramOrganizerState) -> Void) {
        let updated = self.value.modify { state in
            var state = state
            f(&state)
            return state
        }
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: self.key)
        }
        self.promise.set(updated)
    }
}

// MARK: - Labels and tabs as local folders

/// Local folders use ids Telegram never gives out (its folders are 2...255), so they cannot be mistaken for a server one.
private let alkuGramAutoTabIdBase: Int32 = 1_000_000_000
private let alkuGramLabelIdBase: Int32 = 1_100_000_000

public func alkuGramIsLocalFolderId(_ id: Int32) -> Bool {
    return id >= alkuGramAutoTabIdBase && id != Int32.max
}

private func alkuGramLocalFolder(id: Int32, title: String, categories: ChatListFilterPeerCategories, excludeRead: Bool = false, peerIds: [EnginePeer.Id] = [], kind: ChatListFilterData.AlkuGramKind, colorId: Int32? = nil) -> ChatListFilter {
    var includePeers = ChatListFilterIncludePeers()
    for peerId in peerIds.reversed() {
        let _ = includePeers.addPeer(peerId)
    }
    var data = ChatListFilterData(
        isShared: false,
        hasSharedLinks: false,
        categories: categories,
        excludeMuted: false,
        excludeRead: excludeRead,
        excludeArchived: true,
        includePeers: includePeers,
        excludePeers: [],
        color: colorId.flatMap { PeerNameColor(rawValue: $0) }
    )
    data.alkuGramKind = kind
    return .filter(id: id, title: ChatFolderTitle(text: title, entities: [], enableAnimations: false), emoticon: nil, data: data)
}

/// The labels as folders of their chats: chat rows draw them as folder tags.
public func alkuGramLabelFolders(_ state: AlkuGramOrganizerState) -> [ChatListFilter] {
    return state.labels.map { label in
        return alkuGramLocalFolder(id: alkuGramLabelIdBase + label.id, title: label.title, categories: [], peerIds: label.peerIds.map { EnginePeer.Id($0) }, kind: .label, colorId: label.colorId)
    }
}

/// The tabs that follow the user's own folders above the chat list.
public func alkuGramTabFolders(_ state: AlkuGramOrganizerState) -> [ChatListFilter] {
    var result: [ChatListFilter] = []
    for tab in AlkuGramAutoTab.allCases where state.tabs.contains(tab) {
        let id = alkuGramAutoTabIdBase + tab.rawValue
        switch tab {
        case .unread:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: .all, excludeRead: true, kind: .category))
        case .personal:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: [.contacts, .nonContacts], kind: .category))
        case .groups:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: .groups, kind: .category))
        case .channels:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: .channels, kind: .category))
        case .bots:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: .bots, kind: .category))
        case .admin:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: [.groups, .channels], kind: .admin))
        case .owner:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: [.groups, .channels], kind: .owner))
        case .mentions:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: .all, kind: .mentions))
        case .deletedAccounts:
            result.append(alkuGramLocalFolder(id: id, title: tab.title, categories: [.contacts, .nonContacts], kind: .deletedAccounts))
        }
    }
    let labelsWithTabs = Set(state.labels.filter(\.showsTab).map { alkuGramLabelIdBase + $0.id })
    result.append(contentsOf: alkuGramLabelFolders(state).filter { labelsWithTabs.contains($0.id) })
    return result
}
