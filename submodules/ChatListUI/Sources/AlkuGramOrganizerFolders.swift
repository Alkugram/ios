import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI
import AppBundle
import PromptUI

// AlkuGram: chat labels and automatic tabs in the chat list. Both are local folders (`alkuGramIsLocalFolderId`) that the
// root's folder bar shows after the user's own; both chat list screens (v2 and the old one) read them here.

/// The label folders' colors, in the order of the folder tag colors.
func alkuGramLabelColorTitle(_ colorId: Int32) -> String {
    switch colorId {
    case 0: return alkuL("Красный", "Red", "红色", "أحمر")
    case 1: return alkuL("Оранжевый", "Orange", "橙色", "برتقالي")
    case 2: return alkuL("Фиолетовый", "Violet", "紫色", "بنفسجي")
    case 3: return alkuL("Зелёный", "Green", "绿色", "أخضر")
    case 4: return alkuL("Голубой", "Cyan", "青色", "سماوي")
    case 5: return alkuL("Синий", "Blue", "蓝色", "أزرق")
    default: return alkuL("Розовый", "Pink", "粉色", "وردي")
    }
}

/// `filters` with the labels as folders, for the tags of the chat rows; `current` is the folder the list itself shows.
public func alkuGramFiltersWithLabels(context: AccountContext, filters: Signal<[ChatListFilter]?, NoError>, current: Int32?) -> Signal<[ChatListFilter]?, NoError> {
    let labels = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId).state
    |> map { state -> [ChatListFilter] in
        return alkuGramLabelFolders(state).filter { $0.id != current }
    }
    |> distinctUntilChanged
    return combineLatest(filters, labels)
    |> map { filters, labels -> [ChatListFilter]? in
        if labels.isEmpty {
            return filters
        }
        return labels + (filters ?? [])
    }
}

/// The root's folders with the automatic and label tabs after the user's own, and the folder limit they leave in force.
/// Local tabs don't count against Telegram's limit; an account over that limit (locked folders) goes without them.
public func alkuGramResolvedFolderItems(_ items: [(ChatListFilter, Int, Bool)], isPremium: Bool?, limit: Int32) -> (items: [(ChatListFilter, Int, Bool)], limit: Int32?) {
    let own = items.filter { !alkuGramIsLocalFolderId($0.0.id) }
    let effectiveLimit = isPremium == false ? limit : nil
    if own.count == items.count {
        return (items, effectiveLimit)
    }
    let ownFolderCount = own.filter { item in
        if case .filter = item.0 {
            return true
        }
        return false
    }.count
    if let effectiveLimit, ownFolderCount > Int(effectiveLimit) {
        return (own, effectiveLimit)
    }
    return (items, nil)
}

/// Takes a local tab off the folder bar; a label keeps its chats.
public func alkuGramHideLocalTab(context: AccountContext, id: Int32) {
    AlkuGramOrganizer.shared(accountPeerId: context.account.peerId).update { state in
        state.hideTab(folderId: id)
    }
}

/// A local tab's menu, in place of a folder's (Edit, Add Chats, Share, Remove).
public func alkuGramLocalTabMenuItems(context: AccountContext, id: Int32, push: @escaping (ViewController) -> Void) -> [ContextMenuItem] {
    return [
        .action(ContextMenuActionItem(text: alkuL("Метки и вкладки", "Labels and Tabs", "标签与分类", "الوسوم وعلامات التبويب"), icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/EditFolder"), color: theme.contextMenu.primaryColor)
        }, action: { c, _ in
            c?.dismiss(completion: {
                push(alkuGramOrganizerController(context: context))
            })
        })),
        .action(ContextMenuActionItem(text: alkuL("Убрать вкладку", "Hide Tab", "隐藏分类", "إخفاء علامة التبويب"), textColor: .destructive, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Clear"), color: theme.contextMenu.destructiveColor)
        }, action: { c, _ in
            c?.dismiss(completion: {
                alkuGramHideLocalTab(context: context, id: id)
            })
        }))
    ]
}

/// Asks for a new label's name; `peerId` is the chat it is put on at once.
func alkuGramCreateLabel(context: AccountContext, peerId: EnginePeer.Id?, present: (ViewController) -> Void) {
    present(promptController(context: context, text: alkuL("Название метки", "Label Name", "标签名称", "اسم الوسم"), value: nil, placeholder: alkuL("Работа", "Work", "工作", "العمل"), characterLimit: 24, apply: { value in
        guard let title = value?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return
        }
        AlkuGramOrganizer.shared(accountPeerId: context.account.peerId).update { state in
            state.addLabel(title: title, peerId: peerId)
        }
    }))
}

/// The "Labels" page of a chat's menu: every label with a check on those the chat has, and a new one.
func alkuGramChatLabelItems(context: AccountContext, peerId: EnginePeer.Id, back: @escaping (ContextControllerProtocol?) -> Void, present: @escaping (ViewController) -> Void) -> [ContextMenuItem] {
    let organizer = AlkuGramOrganizer.shared(accountPeerId: context.account.peerId)
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    var items: [ContextMenuItem] = []
    items.append(.action(ContextMenuActionItem(text: strings.ChatList_Context_Back, icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
    }, iconPosition: .left, action: { c, _ in
        back(c)
    })))
    items.append(.separator)
    for label in organizer.current.labels {
        let isOn = label.peerIds.contains(peerId.toInt64())
        items.append(.action(ContextMenuActionItem(text: label.title, icon: { theme in
            let color = context.peerNameColors.getChatFolderTag(PeerNameColor(rawValue: label.colorId), dark: theme.overallDarkAppearance).main
            if isOn {
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: color)
            }
            return generateImage(CGSize(width: 24.0, height: 24.0), rotatedContext: { size, context in
                context.clear(CGRect(origin: .zero, size: size))
                context.setFillColor(color.cgColor)
                context.fillEllipse(in: CGRect(x: 7.0, y: 7.0, width: 10.0, height: 10.0))
            })
        }, action: { c, _ in
            organizer.update { state in
                state.toggleLabel(id: label.id, peerId: peerId)
            }
            // Several labels in one go: the page stays open with the new checks.
            c?.setItems(.single(ContextController.Items(content: .list(alkuGramChatLabelItems(context: context, peerId: peerId, back: back, present: present)))), minHeight: nil, animated: false)
        })))
    }
    items.append(.action(ContextMenuActionItem(text: alkuL("Новая метка…", "New Label…", "新建标签…", "وسم جديد…"), icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
    }, action: { c, _ in
        c?.dismiss(completion: {
            alkuGramCreateLabel(context: context, peerId: peerId, present: present)
        })
    })))
    return items
}
