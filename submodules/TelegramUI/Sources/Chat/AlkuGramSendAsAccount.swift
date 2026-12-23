#if !ALKUGRAM_APPSTORE
import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import UndoUI
import TelegramUIPreferences

/// AlkuGram (paid): write to a chat as another account signed in to this app, without switching to it.
///
/// The chat screen stays the current ("host") account's: only the composer's messages are enqueued on the chosen
/// account's own `Account`, so they go out from it and come back into the host's history as an ordinary incoming
/// update. The choice is kept per host account and chat.
///
/// Scope: only groups for now. `AlkuGramSendAsAccountScope` names the kinds of chat the feature may grow to; a new
/// kind is added to `supportedScopes` once its membership check (`canPost`) and its id mapping (replies) are done.
/// What differs per kind is listed at `canPost(chat:)` and `mapReply(_:scope:)`.
///
/// It is a subscription for Stars (`AlkuGramSendAsSubscription`): without one the other accounts show in the menu
/// locked, with an offer to subscribe. The whole feature is compiled out of the App Store build.
enum AlkuGramSendAsAccountScope: Hashable {
    /// Supergroups and basic groups.
    case group
    /// One-to-one chats with users (not supported yet: every account sees the user's chat under its own id, and a
    /// reply's message id differs between accounts there).
    case privateChat
    /// Channels the other account may post to (not supported yet: posting needs admin rights, `canPost` must check
    /// them).
    case channel

    static let supportedScopes: Set<AlkuGramSendAsAccountScope> = [.group]

    static func of(_ peer: EnginePeer) -> AlkuGramSendAsAccountScope? {
        switch peer {
        case let .channel(channel):
            if channel.isMonoForum {
                return nil
            }
            switch channel.info {
            case .group:
                return .group
            case .broadcast:
                return .channel
            }
        case .legacyGroup:
            return .group
        case .user:
            return .privateChat
        case .secretChat:
            return nil
        default:
            return nil
        }
    }

    static func supported(for peer: EnginePeer) -> AlkuGramSendAsAccountScope? {
        guard let scope = AlkuGramSendAsAccountScope.of(peer), AlkuGramSendAsAccountScope.supportedScopes.contains(scope) else {
            return nil
        }
        return scope
    }
}

/// Another signed-in account that may write to the chat: its context, and its user as the host account sees it (so
/// the host can draw its avatar).
struct AlkuGramSendAsAccountCandidate: Equatable {
    let context: AccountContext
    let peer: EnginePeer

    static func ==(lhs: AlkuGramSendAsAccountCandidate, rhs: AlkuGramSendAsAccountCandidate) -> Bool {
        return lhs.context === rhs.context && lhs.peer == rhs.peer
    }
}

/// The chosen account per host account and chat, in UserDefaults.
enum AlkuGramSendAsAccountStore {
    private static let key = "alkugram.sendAsAccount.v1"

    private static func entryKey(hostAccountPeerId: EnginePeer.Id, chatPeerId: EnginePeer.Id) -> String {
        return "\(hostAccountPeerId.toInt64()):\(chatPeerId.toInt64())"
    }

    static func selectedAccountPeerId(hostAccountPeerId: EnginePeer.Id, chatPeerId: EnginePeer.Id) -> EnginePeer.Id? {
        let entries = UserDefaults.standard.dictionary(forKey: self.key) as? [String: NSNumber] ?? [:]
        guard let value = entries[self.entryKey(hostAccountPeerId: hostAccountPeerId, chatPeerId: chatPeerId)] else {
            return nil
        }
        return EnginePeer.Id(value.int64Value)
    }

    static func setSelectedAccountPeerId(_ accountPeerId: EnginePeer.Id?, hostAccountPeerId: EnginePeer.Id, chatPeerId: EnginePeer.Id) {
        var entries = UserDefaults.standard.dictionary(forKey: self.key) as? [String: NSNumber] ?? [:]
        let entryKey = self.entryKey(hostAccountPeerId: hostAccountPeerId, chatPeerId: chatPeerId)
        if let accountPeerId, accountPeerId != hostAccountPeerId {
            entries[entryKey] = NSNumber(value: accountPeerId.toInt64())
        } else {
            entries.removeValue(forKey: entryKey)
        }
        UserDefaults.standard.set(entries, forKey: self.key)
    }
}

/// Whether the account may write to the chat, judged from its own copy of the chat.
private func alkuGramSendAsAccountCanPost(chat: EnginePeer?, scope: AlkuGramSendAsAccountScope) -> Bool {
    guard let chat else {
        return false
    }
    switch scope {
    case .group:
        switch chat {
        case let .channel(channel):
            // A member muted by the group is still offered: the send fails and is reported.
            guard case .group = channel.info, channel.participationStatus == .member else {
                return false
            }
            return true
        case let .legacyGroup(group):
            if case .Member = group.membership {
                return true
            }
            return false
        default:
            return false
        }
    case .privateChat, .channel:
        // Not supported yet (see `AlkuGramSendAsAccountScope`).
        return false
    }
}

/// The other signed-in accounts that are members of the chat, in the order the app lists them.
func alkuGramLoadSendAsAccountCandidates(context: AccountContext, chatPeerId: EnginePeer.Id) -> Signal<[AlkuGramSendAsAccountCandidate], NoError> {
    let hostAccountPeerId = context.account.peerId
    let chat = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: chatPeerId))
    return combineLatest(context.sharedContext.activeAccountContexts, chat)
    |> mapToSignal { accounts, chat -> Signal<[AlkuGramSendAsAccountCandidate], NoError> in
        guard let chat, let scope = AlkuGramSendAsAccountScope.supported(for: chat) else {
            return .single([])
        }
        let others = accounts.accounts.map { $0.1 }.filter { $0.account.peerId != hostAccountPeerId && !$0.account.testingEnvironment }
        if others.isEmpty {
            return .single([])
        }
        let signals: [Signal<AlkuGramSendAsAccountCandidate?, NoError>] = others.map { other in
            return combineLatest(
                other.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: chatPeerId)),
                other.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: other.account.peerId)),
                context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: other.account.peerId))
            )
            |> map { otherChat, ownPeer, hostView -> AlkuGramSendAsAccountCandidate? in
                guard alkuGramSendAsAccountCanPost(chat: otherChat, scope: scope) else {
                    return nil
                }
                // The host's copy of the user carries the access hash the host needs for the avatar.
                guard let peer = hostView ?? ownPeer else {
                    return nil
                }
                return AlkuGramSendAsAccountCandidate(context: other, peer: peer)
            }
        }
        return combineLatest(signals)
        |> map { values -> [AlkuGramSendAsAccountCandidate] in
            return values.compactMap { $0 }
        }
    }
    |> distinctUntilChanged
}

// MARK: - Sending

/// Media resources a message's media carries, so their data can be copied into the other account's media box.
private func alkuGramSendAsAccountResources(_ media: EngineMedia) -> [EngineMediaResource] {
    var result: [EngineMediaResource] = []
    switch media {
    case let .image(image):
        for representation in image.representations {
            result.append(EngineMediaResource(representation.resource))
        }
    case let .file(file):
        result.append(EngineMediaResource(file.resource))
        for representation in file.previewRepresentations {
            result.append(EngineMediaResource(representation.resource))
        }
        for thumbnail in file.videoThumbnails {
            result.append(EngineMediaResource(thumbnail.resource))
        }
    default:
        break
    }
    return result
}

/// Copies the data of every resource the host has complete into the target account's media box, waiting a little
/// for data still being written (a just-picked photo), so the target can upload local media itself. A resource the
/// host does not have is left to the target: cloud media goes out by reference, and photo-library or video resources
/// are fetched by the target's own fetcher.
private func alkuGramCopyResources(from source: AccountContext, to target: AccountContext, messages: [EnqueueMessage]) -> Signal<Void, NoError> {
    var resources: [EngineMediaResource] = []
    for message in messages {
        if case let .message(_, _, _, mediaReference, _, _, _, _, _, _) = message, let mediaReference {
            resources.append(contentsOf: alkuGramSendAsAccountResources(EngineMedia(mediaReference.media)))
        }
    }
    if resources.isEmpty {
        return .single(Void())
    }
    let copies: [Signal<Void, NoError>] = resources.map { resource in
        let id = resource.id
        return source.engine.resources.data(id: id)
        |> filter { data in
            // Only data the app itself is writing (a just-picked photo, a recording) is worth waiting for. Anything
            // else the target fetches by itself: waiting would only delay the message.
            return data.isComplete || !(resource._asResource() is LocalFileMediaResource)
        }
        |> take(1)
        |> timeout(5.0, queue: Queue.concurrentDefaultQueue(), alternate: .complete())
        |> map { data -> Void in
            guard data.isComplete else {
                return Void()
            }
            target.engine.resources.copyResourceData(id: id, fromTempPath: data.path)
            return Void()
        }
        |> then(.single(Void()))
        |> take(1)
    }
    return combineLatest(copies)
    |> map { _ -> Void in
        return Void()
    }
}

/// The last send to each target account and chat: the next one starts after it is enqueued, so a text cannot overtake
/// a video whose data is still being copied.
private let alkuGramSendAsAccountTails = Atomic<[String: Promise<Void>]>(value: [:])

private func alkuGramInSendOrder(target: AccountContext, peerId: EnginePeer.Id, _ signal: Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError> {
    return Signal { subscriber in
        let key = "\(target.account.peerId.toInt64()):\(peerId.toInt64())"
        let done = Promise<Void>()
        var previous: Promise<Void>?
        let _ = alkuGramSendAsAccountTails.modify { tails in
            var tails = tails
            previous = tails[key]
            tails[key] = done
            return tails
        }
        let start: Signal<Void, NoError> = previous.flatMap { previous in
            return previous.get()
            |> take(1)
            |> timeout(15.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(Void()))
        } ?? .single(Void())
        let disposable = (start
        |> mapToSignal { _ -> Signal<[EngineMessage.Id?], NoError> in
            return signal
        }).start(next: { ids in
            done.set(.single(Void()))
            subscriber.putNext(ids)
        }, completed: {
            done.set(.single(Void()))
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            done.set(.single(Void()))
        }
    }
}

/// A reply keeps its message id in groups that are channels (one id space for everyone); a basic group numbers its
/// messages per account, so a reply there is dropped rather than pointed at an unrelated message.
private func alkuGramSendAsAccountMapReply(_ reply: EngineMessageReplySubject?) -> EngineMessageReplySubject? {
    guard let reply else {
        return nil
    }
    if reply.messageId.peerId.namespace == Namespaces.Peer.CloudChannel {
        return reply
    }
    return nil
}

/// Sends `messages` (already through the chat's `transformEnqueueMessages`) from `target` instead of the host.
/// Forwards stay on the host: their source ids are the host's. `failed` is called with the messages the target
/// could not send.
func alkuGramEnqueueFromOtherAccount(host: AccountContext, target: AccountContext, peerId: EnginePeer.Id, messages: [EnqueueMessage], failed: @escaping () -> Void) -> Signal<[EngineMessage.Id?], NoError> {
    var otherMessages: [EnqueueMessage] = []
    var hostMessages: [EnqueueMessage] = []
    for message in messages {
        switch message {
        case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, _, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
            // The host's "send as" (a channel of the host's) means nothing to the other account.
            let attributes = attributes.filter { !($0 is SendAsMessageAttribute) }
            otherMessages.append(.message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: alkuGramSendAsAccountMapReply(replyToMessageId), replyToStoryId: nil, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
        case .forward:
            hostMessages.append(message)
        }
    }

    var signals: [Signal<[EngineMessage.Id?], NoError>] = []
    if !hostMessages.isEmpty {
        signals.append(enqueueMessages(account: host.account, peerId: peerId, messages: hostMessages))
    }
    if !otherMessages.isEmpty {
        let sent = alkuGramCopyResources(from: host, to: target, messages: otherMessages)
        |> mapToSignal { _ -> Signal<[EngineMessage.Id?], NoError> in
            return enqueueMessages(account: target.account, peerId: peerId, messages: otherMessages)
        }
        signals.append(alkuGramInSendOrder(target: target, peerId: peerId, sent)
        |> afterNext { ids in
            alkuGramWatchOtherAccountMessages(target: target, ids: ids.compactMap { $0 }, failed: failed)
        }
        // The ids are the target's: the host's chat must not treat them as its own.
        |> map { ids -> [EngineMessage.Id?] in
            return ids.map { _ in nil }
        })
    }
    if signals.isEmpty {
        return .single([])
    }
    return combineLatest(signals)
    |> map { results -> [EngineMessage.Id?] in
        return results.flatMap { $0 }
    }
}

/// Reports, once, when any of the target's just-enqueued messages fails to send (it sits failed in the target's own
/// chat, which the host's screen does not show).
private func alkuGramWatchOtherAccountMessages(target: AccountContext, ids: [EngineMessage.Id], failed: @escaping () -> Void) {
    if ids.isEmpty {
        return
    }
    let signal = target.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Messages.Message.init)))
    |> map { messages -> Bool? in
        var pending = false
        for message in messages.values {
            guard let message else {
                continue
            }
            if message.flags.contains(.Failed) {
                return true
            }
            if message.flags.contains(.Unsent) {
                pending = true
            }
        }
        return pending ? nil : false
    }
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(120.0, queue: Queue.concurrentDefaultQueue(), alternate: .complete())
    |> deliverOnMainQueue
    let _ = signal.startStandalone(next: { value in
        if value == true {
            failed()
        }
    })
}

// MARK: - Subscription

/// The subscription that unlocks the feature: a monthly Stars subscription to @AlkuHelperbot, offered by the
/// AlkuGram service (`GET /v1/sendas/config`, set by the admin in Settings ▸ AlkuGram ▸ Admin) as an invoice link.
/// It is checked on the device: any signed-in account with a live subscription to the bot (Telegram's own list of
/// the account's Stars subscriptions) unlocks the feature for the whole app; a cancelled one still runs to its end.
final class AlkuGramSendAsSubscription {
    struct Config: Equatable {
        var enabled: Bool
        var priceStars: Int64
        var periodDays: Int
        var link: String?
    }

    static let shared = AlkuGramSendAsSubscription()

    /// @AlkuHelperbot, which issues the invoices and answers their checkout.
    static let botPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(8923785049))

    private static let untilKey = "alkugram.sendAsAccount.subscriptionUntil"
    #if DEBUG
    /// Debug builds only: `simctl spawn <udid> defaults write ph.telegra.Telegraph alkugram.sendAsAccount.debugUnlock -bool YES`.
    private static let debugUnlockKey = "alkugram.sendAsAccount.debugUnlock"
    #endif

    private let configPromise = Promise<Config?>(nil)
    private var configLoaded = false
    private let configDisposable = MetaDisposable()
    private let checkDisposable = MetaDisposable()
    private var subscriptionContexts: [StarsSubscriptionsContext] = []

    private let unlockedValue: ValuePromise<Bool>

    private init() {
        self.unlockedValue = ValuePromise(AlkuGramSendAsSubscription.cachedUnlocked(), ignoreRepeated: true)
    }

    private static func cachedUnlocked() -> Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: self.debugUnlockKey) {
            return true
        }
        #endif
        let until = UserDefaults.standard.double(forKey: self.untilKey)
        return until > Date().timeIntervalSince1970
    }

    var config: Signal<Config?, NoError> {
        return self.configPromise.get()
    }

    var isUnlocked: Signal<Bool, NoError> {
        return self.unlockedValue.get()
    }

    /// Telegram user ids of AlkuGram's owner (@alkury).
    static let ownerUserIds: Set<Int64> = [1075370548]

    func refreshConfig() {
        self.configDisposable.set((shopRequest("GET", "/v1/sendas/config")
        |> deliverOnMainQueue).start(next: { [weak self] result in
            let enabled = (result["enabled"] as? Bool) ?? false
            let price = (result["price"] as? NSNumber)?.int64Value ?? 0
            let periodDays = (result["period_days"] as? NSNumber)?.intValue ?? 30
            let link = result["link"] as? String
            self?.configPromise.set(.single(Config(enabled: enabled && price > 0, priceStars: price, periodDays: periodDays, link: link)))
        }, error: { [weak self] _ in
            self?.configPromise.set(.single(nil))
        }))
    }

    /// Re-reads every signed-in account's Stars subscriptions.
    func refresh(sharedContext: SharedAccountContext) {
        let botPeerId = AlkuGramSendAsSubscription.botPeerId
        let signal = sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { [weak self] accounts -> Signal<Int32, NoError> in
            let contexts = accounts.accounts.map { $0.1 }.filter { !$0.account.testingEnvironment }
            // AlkuGram's owner gets the feature without paying: any device signed in to one of these accounts.
            if contexts.contains(where: { AlkuGramSendAsSubscription.ownerUserIds.contains($0.account.peerId.id._internalGetInt64Value()) }) {
                return .single(Int32.max)
            }
            let subscriptionContexts = contexts.map { $0.engine.payments.peerStarsSubscriptionsContext(starsContext: nil) }
            self?.subscriptionContexts = subscriptionContexts
            if subscriptionContexts.isEmpty {
                return .single(0)
            }
            return combineLatest(subscriptionContexts.map { subscriptionContext in
                // The context first publishes its empty starting state, not loading, and only then starts the
                // request: wait for a state that finished a load, or the empty start reads as "no subscription".
                let sawLoading = Atomic<Bool>(value: false)
                return subscriptionContext.state
                |> filter { state in
                    if state.isLoading {
                        let _ = sawLoading.swap(true)
                        return false
                    }
                    return sawLoading.with { $0 }
                }
                |> take(1)
                |> map { state -> Int32 in
                    var until: Int32 = 0
                    for subscription in state.subscriptions where subscription.peer.id == botPeerId {
                        until = max(until, subscription.untilDate)
                    }
                    return until
                }
            })
            |> map { values -> Int32 in
                return values.max() ?? 0
            }
        }
        |> timeout(20.0, queue: Queue.mainQueue(), alternate: .complete())
        |> deliverOnMainQueue
        self.checkDisposable.set(signal.start(next: { [weak self] until in
            guard let self else {
                return
            }
            self.subscriptionContexts = []
            UserDefaults.standard.set(Double(until), forKey: AlkuGramSendAsSubscription.untilKey)
            self.unlockedValue.set(AlkuGramSendAsSubscription.cachedUnlocked())
        }))
    }

    func ensureLoaded(sharedContext: SharedAccountContext) {
        if !self.configLoaded {
            self.configLoaded = true
            self.refreshConfig()
            self.refresh(sharedContext: sharedContext)
        }
    }
}

/// The menu's subtitle of another account's row.
func alkuGramSendAsAccountSubtitle(locked: Bool) -> String {
    if locked {
        return alkuL("другой аккаунт · по подписке", "another account · subscription", "其他账号 · 订阅", "حساب آخر · اشتراك")
    }
    return alkuL("другой аккаунт", "another account", "其他账号", "حساب آخر")
}

// MARK: - Chat screen

extension ChatControllerImpl {
    /// The chosen other account, while it is still in the chat and the subscription is live.
    var alkuGramActiveSendAsAccount: AlkuGramSendAsAccountCandidate? {
        guard self.alkuGramSendAsAccountUnlocked, let accountPeerId = self.alkuGramSendAsAccountPeerId else {
            return nil
        }
        return self.alkuGramSendAsAccountCandidates.first(where: { $0.peer.id == accountPeerId })
    }

    func alkuGramSelectSendAsAccount(_ accountPeerId: EnginePeer.Id?, chatPeerId: EnginePeer.Id) {
        self.alkuGramSendAsAccountPeerId = accountPeerId
        AlkuGramSendAsAccountStore.setSelectedAccountPeerId(accountPeerId, hostAccountPeerId: self.context.account.peerId, chatPeerId: chatPeerId)
        let current = self.alkuGramSendAsAccountOverride ?? self.contentData?.state.currentSendAsPeerId
        self.updateChatPresentationInterfaceState(animated: true, interactive: true, {
            return $0.updatedCurrentSendAsPeerId(current)
        })
    }

    func alkuGramEnqueueFromSendAsAccount(_ account: AlkuGramSendAsAccountCandidate, peerId: EnginePeer.Id, messages: [EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError> {
        let title = account.peer.compactDisplayTitle
        // The composer empties when the sent message shows up in this chat's history (the send transition's
        // view-update action). A message sent as another account is in that account's history, so this chat may get
        // it late or never: empty the composer now, as a normal send would.
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.chatDisplayNode.messageTransitionNode.alkuGramCancelPendingItems()
            if let action = self.layoutActionOnViewTransitionAction {
                self.layoutActionOnViewTransitionAction = nil
                self.chatDisplayNode.historyNode.layoutActionOnViewTransition = nil
                action()
            }
        }
        return alkuGramEnqueueFromOtherAccount(host: self.context, target: account.context, peerId: peerId, messages: messages, failed: { [weak self] in
            guard let self else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let text = alkuL("Не удалось отправить от \(title)", "Could not send as \(title)", "无法以 \(title) 身份发送", "تعذّر الإرسال باسم \(title)")
            self.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: 3.0, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
        })
    }

    /// Offers the subscription: its price from the AlkuGram service, paid through the invoice link Telegram opens as a
    /// Stars subscription sheet.
    func alkuGramPresentSendAsSubscriptionOffer() {
        let _ = (AlkuGramSendAsSubscription.shared.config
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] config in
            guard let self else {
                return
            }
            let title = alkuL("Писать от других аккаунтов", "Write as other accounts", "以其他账号发言", "الكتابة بحسابات أخرى")
            guard let config, config.enabled, let link = config.link, !link.isEmpty else {
                let text = alkuL("Подписка сейчас недоступна. Попробуйте позже.", "The subscription is not available right now. Try again later.", "订阅暂不可用，请稍后再试。", "الاشتراك غير متاح الآن. حاول لاحقاً.")
                self.present(textAlertController(context: self.context, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                AlkuGramSendAsSubscription.shared.refreshConfig()
                return
            }
            let text = alkuL(
                "Пишите в группы от любого аккаунта, в который вошли в AlkuGram, не переключаясь на него.\n\nПодписка: \(config.priceStars) ⭐ за \(config.periodDays) дней, продлевается сама. Отменить можно в Настройках ▸ Мои звёзды.",
                "Write to groups as any account signed in to AlkuGram, without switching to it.\n\nSubscription: \(config.priceStars) ⭐ per \(config.periodDays) days, renews automatically. Cancel it in Settings ▸ My Stars.",
                "无需切换，即可以 AlkuGram 中登录的任意账号在群组中发言。\n\n订阅：每 \(config.periodDays) 天 \(config.priceStars) ⭐，自动续订。可在 设置 ▸ 我的星星 中取消。",
                "اكتب في المجموعات بأي حساب مسجّل في AlkuGram دون التبديل إليه.\n\nالاشتراك: \(config.priceStars) ⭐ لكل \(config.periodDays) يوماً، يتجدد تلقائياً. يمكن إلغاؤه من الإعدادات ▸ نجومي."
            )
            let subscribe = alkuL("Оформить", "Subscribe", "订阅", "اشترك")
            self.present(textAlertController(context: self.context, title: title, text: text, actions: [
                TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: subscribe, action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.openUrl(link, concealed: false)
                    self.alkuGramWatchSendAsSubscription()
                })
            ]), in: .window(.root))
        })
    }

    /// After the payment sheet opens: re-checks the subscription a few times, so the menu unlocks once it is paid.
    private func alkuGramWatchSendAsSubscription() {
        let sharedContext = self.context.sharedContext
        for delay in [10.0, 30.0, 90.0] {
            Queue.mainQueue().after(delay, {
                AlkuGramSendAsSubscription.shared.refresh(sharedContext: sharedContext)
            })
        }
    }
}
#endif
