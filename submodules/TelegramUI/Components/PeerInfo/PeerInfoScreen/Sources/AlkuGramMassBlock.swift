import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import UndoUI

/// AlkuGram: "Block / Unblock All Members" — adds every visible member of a group or channel to the
/// account's own block list (contacts.block), not the chat's ban list. Exceptions come from AlkuGram settings.
private struct AlkuGramMassBlockMember {
    let peer: EnginePeer
    let isAdmin: Bool
}

private func alkuGramChannelMembers(context: AccountContext, peerId: EnginePeer.Id) -> Signal<[AlkuGramMassBlockMember], NoError> {
    let pageSize: Int32 = 200
    func page(offset: Int32, collected: [AlkuGramMassBlockMember]) -> Signal<[AlkuGramMassBlockMember], NoError> {
        return context.engine.peers.channelMembers(peerId: peerId, category: .recent(.all), offset: offset, limit: pageSize)
        |> mapToSignal { participants -> Signal<[AlkuGramMassBlockMember], NoError> in
            let participants = participants ?? []
            var collected = collected
            for participant in participants {
                var isAdmin = false
                switch participant.participant {
                case .creator:
                    isAdmin = true
                case let .member(_, _, adminInfo, _, _, _):
                    isAdmin = adminInfo != nil
                }
                collected.append(AlkuGramMassBlockMember(peer: participant.peer, isAdmin: isAdmin))
            }
            // The server returns at most ~10k members of a chat this way.
            if participants.count < Int(pageSize) || collected.count >= 10_000 {
                return .single(collected)
            }
            return page(offset: offset + pageSize, collected: collected)
        }
    }
    return page(offset: 0, collected: [])
}

private func alkuGramLegacyGroupMembers(context: AccountContext, cachedData: CachedGroupData?) -> Signal<[AlkuGramMassBlockMember], NoError> {
    guard let participants = cachedData?.participants?.participants else {
        return .single([])
    }
    let ids = participants.map(\.peerId)
    return context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
    |> map { peers -> [AlkuGramMassBlockMember] in
        var result: [AlkuGramMassBlockMember] = []
        for participant in participants {
            guard let peer = peers[participant.peerId] ?? nil else {
                continue
            }
            var isAdmin = false
            switch participant {
            case .creator, .admin:
                isAdmin = true
            case .member:
                isAdmin = false
            }
            result.append(AlkuGramMassBlockMember(peer: peer, isAdmin: isAdmin))
        }
        return result
    }
}

/// The account's whole block list (contacts.getBlocked, paged until the end).
private func alkuGramBlockedPeerIds(context: AccountContext) -> Signal<Set<EnginePeer.Id>, NoError> {
    return Signal { subscriber in
        let blockedContext = BlockedPeersContext(account: context.account, subject: .blocked)
        let disposable = (blockedContext.state |> deliverOnMainQueue).start(next: { state in
            if state.canLoadMore {
                if !state.isLoadingMore {
                    blockedContext.loadMore()
                }
            } else if !state.isLoadingMore {
                subscriber.putNext(Set(state.peers.map(\.peerId)))
                subscriber.putCompletion()
            }
        })
        return ActionDisposable {
            disposable.dispose()
            let _ = blockedContext
        }
    }
    |> runOn(Queue.mainQueue())
}

extension PeerInfoScreenNode {
    /// Members can be listed: always in basic groups, in supergroups/channels when the member list is open to us.
    func alkuGramCanMassBlock(peer: EnginePeer, cachedData: Any?) -> Bool {
        switch peer {
        case .legacyGroup:
            return true
        case let .channel(channel):
            if channel.flags.contains(.isCreator) || channel.adminRights != nil {
                return true
            }
            if case .group = channel.info, let cachedData = cachedData as? CachedChannelData {
                return cachedData.flags.contains(.canDisplayParticipants)
            }
            return false
        default:
            return false
        }
    }

    func alkuGramMassBlock(block: Bool) {
        guard let data = self.data, let peer = data.peer, let controller = self.controller else {
            return
        }
        let context = self.context
        let accountPeerId = context.account.peerId
        let settings = AlkuGramSettingsStore.shared.current
        let presentationData = self.presentationData

        let members: Signal<[AlkuGramMassBlockMember], NoError>
        switch peer {
        case .legacyGroup:
            members = alkuGramLegacyGroupMembers(context: context, cachedData: data.cachedData as? CachedGroupData)
        case .channel:
            members = alkuGramChannelMembers(context: context, peerId: peer.id)
        default:
            return
        }

        let targets: Signal<[EnginePeer], NoError> = members
        |> mapToSignal { members -> Signal<[EnginePeer], NoError> in
            var candidates: [AlkuGramMassBlockMember] = []
            var seen = Set<EnginePeer.Id>()
            for member in members {
                guard case let .user(user) = member.peer, member.peer.id != accountPeerId, !seen.contains(member.peer.id) else {
                    continue
                }
                if settings.massBlockSkipAdmins && member.isAdmin {
                    continue
                }
                if settings.massBlockSkipBots && user.botInfo != nil {
                    continue
                }
                seen.insert(member.peer.id)
                candidates.append(member)
            }
            let ids = candidates.map(\.peer.id)
            return combineLatest(
                context.engine.data.get(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.IsContact.init(id:)))),
                alkuGramBlockedPeerIds(context: context)
            )
            |> map { isContact, blockedIds -> [EnginePeer] in
                return candidates.compactMap { member -> EnginePeer? in
                    if settings.massBlockSkipContacts && isContact[member.peer.id] == true {
                        return nil
                    }
                    // Only those not yet in the wanted state.
                    if blockedIds.contains(member.peer.id) == block {
                        return nil
                    }
                    return member.peer
                }
            }
        }

        var cancelled = false
        let loadingDisposable = MetaDisposable()
        let statusController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
            cancelled = true
            loadingDisposable.dispose()
        }))
        controller.presentInGlobalOverlay(statusController)

        loadingDisposable.set((targets |> deliverOnMainQueue).startStrict(next: { [weak self, weak statusController] targets in
            statusController?.dismiss()
            guard let self, !cancelled else {
                return
            }
            if targets.isEmpty {
                self.controller?.present(textAlertController(context: context, title: nil, text: block ? alkuL("Некого блокировать: все участники уже заблокированы или попадают в исключения.", "Nobody to block: all members are already blocked or excluded.", "没有可屏蔽的人：所有成员已被屏蔽或在例外列表中。", "لا أحد لحظره: كل الأعضاء محظورون بالفعل أو مستثنون.") : alkuL("Некого разблокировать среди участников этого чата.", "Nobody to unblock among this chat’s members.", "此聊天的成员中没有可解除屏蔽的人。", "لا أحد لإلغاء حظره بين أعضاء هذه المحادثة."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                return
            }
            let title = block ? alkuL("Заблокировать \(targets.count) участников?", "Block \(targets.count) members?", "封禁 \(targets.count) 名成员？", "حظر \(targets.count) عضوًا؟") : alkuL("Разблокировать \(targets.count) участников?", "Unblock \(targets.count) members?", "解除封禁 \(targets.count) 名成员？", "إلغاء حظر \(targets.count) عضوًا؟")
            let text = block ? alkuL("Они попадут в ваш личный чёрный список: не смогут писать вам и звонить. Это не бан в группе.", "They’ll be added to your personal block list: they won’t be able to message or call you. This is not a ban in the group.", "他们将加入你的个人黑名单：无法给你发消息或打电话。这不是群组封禁。", "سيُضافون إلى قائمة حظرك الشخصية: لن يتمكنوا من مراسلتك أو الاتصال بك. هذا ليس حظرًا في المجموعة.") : alkuL("Участники этого чата будут убраны из вашего чёрного списка.", "This chat’s members will be removed from your block list.", "此聊天中的成员将从你的黑名单中移除。", "ستُزال أعضاء هذه المحادثة من قائمة الحظر.")
            self.controller?.present(textAlertController(context: context, title: title, text: text, actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: block ? .destructiveAction : .defaultAction, title: block ? alkuL("Заблокировать", "Block", "屏蔽", "حظر") : alkuL("Разблокировать", "Unblock", "取消屏蔽", "إلغاء الحظر"), action: { [weak self] in
                    self?.alkuGramRunMassBlock(targets: targets, block: block)
                })
            ]), in: .window(.root))
        }))
    }

    private func alkuGramRunMassBlock(targets: [EnginePeer], block: Bool) {
        let context = self.context
        // Runs on its own: leaving the profile doesn't stop it. One at a time with a pause, so Telegram doesn't answer with FLOOD_WAIT.
        AlkuGramBulkTask.run(context: context, title: block ? alkuL("Блокировка участников", "Blocking members", "封禁成员", "حظر الأعضاء") : alkuL("Разблокировка участников", "Unblocking members", "解除成员封禁", "إلغاء حظر الأعضاء"), count: targets.count, pause: 0.35, step: { index in
            return context.engine.privacy.requestUpdatePeerIsBlocked(peerId: targets[index].id, isBlocked: block)
            |> ignoreValues
        }, doneText: { done in
            return block ? alkuL("Заблокировано участников: \(done)", "Members blocked: \(done)", "已封禁成员：\(done)", "أعضاء محظورون: \(done)") : alkuL("Разблокировано участников: \(done)", "Members unblocked: \(done)", "已解除封禁成员：\(done)", "أعضاء أُلغي حظرهم: \(done)")
        })
    }
}
