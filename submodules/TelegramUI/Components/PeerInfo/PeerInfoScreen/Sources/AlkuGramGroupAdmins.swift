import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import ContextUI
import TelegramPresentationData
import PresentationDataUtils
import TelegramUIPreferences

/// AlkuGram: the administrators of a group, available to every member from the profile's "more" menu, each with the
/// rights they hold in this group. Telegram shows this only to administrators.
extension PeerInfoScreenNode {
    func alkuGramPresentGroupAdmins(contextController: ContextControllerProtocol?, channel: TelegramChannel) {
        let presentationData = self.presentationData
        let items: Signal<ContextController.Items, NoError> = self.context.engine.peers.channelMembers(peerId: channel.id, category: .admins, limit: 200)
        |> take(1)
        |> map { [weak self] participants -> ContextController.Items in
            var subItems: [ContextMenuItem] = []
            subItems.append(.action(ContextMenuActionItem(text: presentationData.strings.Common_Back, icon: { theme in
                generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.contextMenu.primaryColor)
            }, iconPosition: .left, action: { c, _ in
                c?.popItems()
            })))
            subItems.append(.separator)
            
            guard let participants else {
                subItems.append(.action(ContextMenuActionItem(text: alkuL("Не удалось загрузить список", "Couldn’t load the list", "无法加载列表", "تعذّر تحميل القائمة"), textColor: .disabled, icon: { _ in nil }, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
                return ContextController.Items(content: .list(subItems))
            }
            
            // The owner first, then the others by name.
            let sorted = participants.sorted { lhs, rhs in
                var lhsIsOwner = false
                if case .creator = lhs.participant {
                    lhsIsOwner = true
                }
                var rhsIsOwner = false
                if case .creator = rhs.participant {
                    rhsIsOwner = true
                }
                if lhsIsOwner != rhsIsOwner {
                    return lhsIsOwner
                }
                return lhs.peer.debugDisplayTitle.localizedCaseInsensitiveCompare(rhs.peer.debugDisplayTitle) == .orderedAscending
            }
            
            for participant in sorted {
                let name = participant.peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                var role: String
                if case .creator = participant.participant {
                    role = alkuL("Владелец", "Owner", "所有者", "المالك")
                } else {
                    role = alkuL("Администратор", "Admin", "管理员", "مسؤول")
                }
                if let rank = participant.participant.rank, !rank.isEmpty {
                    role = rank
                }
                subItems.append(.action(ContextMenuActionItem(text: name, textLayout: .secondLineWithValue(role), icon: { _ in nil }, action: { _, f in
                    f(.dismissWithoutContent)
                    
                    self?.alkuGramShowAdminRights(channel: channel, participant: participant)
                })))
            }
            if sorted.isEmpty {
                subItems.append(.action(ContextMenuActionItem(text: alkuL("Администраторов нет", "No administrators", "无管理员", "لا يوجد مشرفون"), textColor: .disabled, icon: { _ in nil }, action: nil as ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?)))
            }
            return ContextController.Items(content: .list(subItems))
        }
        contextController?.pushItems(items: items)
    }
    
    private func alkuGramShowAdminRights(channel: TelegramChannel, participant: RenderedChannelParticipant) {
        let presentationData = self.presentationData
        let strings = presentationData.strings
        let name = participant.peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        
        var lines: [String] = []
        if let rank = participant.participant.rank, !rank.isEmpty {
            lines.append("\(alkuL("Должность", "Title", "职位", "المسمى الوظيفي")): \(rank)")
        }
        
        var rights: TelegramChatAdminRightsFlags?
        var promotedBy: EnginePeer?
        switch participant.participant {
        case let .creator(_, adminInfo, _):
            lines.append(alkuL("Владелец группы: есть все права", "Group owner: holds every right", "群主：拥有全部权限", "مالك المجموعة: يملك كل الصلاحيات"))
            rights = nil
            _ = adminInfo
        case let .member(_, _, adminInfo, _, _, _):
            if let adminInfo {
                rights = adminInfo.rights.rights
                promotedBy = participant.peers[adminInfo.promotedBy]
            }
        }
        if let promotedBy {
            lines.append("\(alkuL("Назначил(а)", "Appointed by", "指定者", "عيّنه")): \(promotedBy.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder))")
        }
        
        if let rights {
            var order: [(TelegramChatAdminRightsFlags, String)] = [
                (.canChangeInfo, strings.Group_EditAdmin_PermissionChangeInfo),
                (.canDeleteMessages, strings.Channel_EditAdmin_PermissionDeleteMessages),
                (.canBanUsers, strings.Channel_EditAdmin_PermissionBanUsers),
                (.canInviteUsers, strings.Channel_EditAdmin_PermissionInviteViaLink),
                (.canManageRanks, strings.Channel_EditAdmin_PermissionManageRanks),
                (.canPinMessages, strings.Channel_EditAdmin_PermissionPinMessages)
            ]
            if channel.isForum {
                order.append((.canManageTopics, strings.Channel_EditAdmin_PermissionManageTopics))
            }
            order.append(contentsOf: [
                (.canManageCalls, strings.Channel_AdminLog_CanManageCalls),
                (.canBeAnonymous, strings.Channel_AdminLog_CanBeAnonymous),
                (.canAddAdmins, strings.Channel_EditAdmin_PermissionAddAdmins)
            ])
            if !lines.isEmpty {
                lines.append("")
            }
            for (flag, title) in order {
                lines.append("\(rights.contains(flag) ? "✅" : "❌") \(title)")
            }
        }
        
        self.controller?.present(textAlertController(
            context: self.context,
            title: name,
            text: lines.joined(separator: "\n"),
            actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]
        ), in: .window(.root))
    }
}
