import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ContextUI
import AppBundle
import ChatListFilterTabContainerNode

// AlkuGram "Hide “All Chats” Folder" (`hideAllChatsFolder`): the root's folder bar drops its All Chats tab while the user
// has folders of their own. The tab's menu (Edit Folders) and a way back move to the leftmost folder's menu, and the
// Chats tab icon's menu offers the way back too. Both chat list screens (v2 and the old one) read it here.

/// Whether the All Chats tab is hidden now (the setting alone: callers also need a folder of the user's own).
public var alkuGramAllChatsFolderHidden: Bool {
    return AlkuGramSettingsStore.shared.current.hideAllChatsFolder
}

/// The setting as it changes, for the folders' subscriptions.
public var alkuGramAllChatsFolderHiddenSignal: Signal<Bool, NoError> {
    return AlkuGramSettingsStore.shared.settings
    |> map { $0.hideAllChatsFolder }
    |> distinctUntilChanged
}

public func alkuGramSetAllChatsFolderHidden(_ hidden: Bool) {
    AlkuGramSettingsStore.shared.update { settings in
        var settings = settings
        settings.hideAllChatsFolder = hidden
        return settings
    }
}

/// The tab entries without All Chats when it is hidden and a folder of the user's own is left to show.
public func alkuGramResolvedFolderTabEntries(_ entries: [ChatListFilterTabEntry], hidden: Bool) -> [ChatListFilterTabEntry] {
    guard hidden else {
        return entries
    }
    let filtered = entries.filter { entry in
        if case .all = entry {
            return false
        }
        return true
    }
    return filtered.isEmpty ? entries : filtered
}

/// "Show “All Chats”": brings the tab back.
public func alkuGramShowAllChatsMenuItem(presentationData: PresentationData, completion: @escaping () -> Void) -> ContextMenuItem {
    return .action(ContextMenuActionItem(text: alkuL("Показать «Все чаты»", "Show “All Chats”", "显示「所有聊天」", "إظهار «كل الدردشات»"), icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Chats"), color: theme.contextMenu.primaryColor)
    }, action: { c, _ in
        c?.dismiss(completion: {
            alkuGramSetAllChatsFolderHidden(false)
            // The folders' subscriptions put the tab back on their next main-queue turn: select it after that.
            Queue.mainQueue().after(0.25, completion)
        })
    }))
}

/// What the hidden All Chats tab's menu offered, on the leftmost folder's menu: Edit Folders and the way back.
public func alkuGramLeftmostFolderMenuItems(presentationData: PresentationData, openFilterSettings: @escaping () -> Void, showAllChats: @escaping () -> Void) -> [ContextMenuItem] {
    var items: [ContextMenuItem] = []
    items.append(.separator)
    items.append(.action(ContextMenuActionItem(text: presentationData.strings.ChatList_EditFolders, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/EditFolder"), color: theme.contextMenu.primaryColor)
    }, action: { c, _ in
        c?.dismiss(completion: {
            openFilterSettings()
        })
    })))
    items.append(alkuGramShowAllChatsMenuItem(presentationData: presentationData, completion: showAllChats))
    return items
}

/// A reordered folder list from a bar without All Chats keeps All Chats where it was (its id is 0); otherwise the
/// reorder's commit would append it after the folders, moving it on every device.
public func alkuGramKeepingAllChatsPosition(_ reorderedIds: [Int32], stateFilters: [ChatListFilter]) -> [Int32] {
    guard !reorderedIds.contains(0), let index = stateFilters.firstIndex(where: { $0.id == 0 }) else {
        return reorderedIds
    }
    var result = reorderedIds
    result.insert(0, at: min(index, result.count))
    return result
}
