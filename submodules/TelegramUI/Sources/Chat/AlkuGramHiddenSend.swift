import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import PresentationDataUtils
import UndoUI
import TelegramUIPreferences

/// AlkuGram hidden messages in a chat: turning the mode on and off from the Send button's menu, and sealing the
/// texts of everything sent while it is on.
enum AlkuGramHiddenRecipientsError {
    /// Secret chats, broadcast channels, bots: there is nobody to seal for, or no list of readers.
    case unsupportedChat
    /// Nobody else in the chat publishes a key (no AlkuGram, or an old one).
    case nobodyCanRead
    case tooManyRecipients
}

/// The Telegram user ids whose devices a hidden message in this chat is sealed for, the account itself included.
private func alkuGramHiddenMemberIds(context: AccountContext, peerId: EnginePeer.Id) -> Signal<[Int64]?, NoError> {
    let accountId = context.account.peerId.id._internalGetInt64Value()
    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
    |> mapToSignal { peer -> Signal<[Int64]?, NoError> in
        guard let peer else {
            return .single(nil)
        }
        switch peer {
        case let .user(user):
            if user.botInfo != nil {
                return .single(nil)
            }
            // Saved Messages: hidden notes, for the account's own devices only.
            if user.id == context.account.peerId {
                return .single([accountId])
            }
            return .single([accountId, user.id.id._internalGetInt64Value()])
        case .legacyGroup:
            return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.LegacyGroupParticipants(id: peerId))
            |> map { participants -> [Int64]? in
                guard case let .known(list) = participants else {
                    return nil
                }
                return [accountId] + list.map { $0.peerId.id._internalGetInt64Value() }
            }
        case let .channel(channel):
            if case .broadcast = channel.info {
                return .single(nil)
            }
            return context.engine.peers.channelMembers(peerId: peerId, category: .recent(.all), offset: 0, limit: 200)
            |> map { members -> [Int64]? in
                guard let members else {
                    return nil
                }
                return [accountId] + members.compactMap { member -> Int64? in
                    if case .user = member.peer {
                        return member.peer.id.id._internalGetInt64Value()
                    }
                    return nil
                }
            }
        default:
            return .single(nil)
        }
    }
}

/// The device keys to seal for, per user, and which of them are new since that user's keys were first seen.
struct AlkuGramHiddenRecipients {
    var keys: [Int64: [Data]]
    var changedUserIds: [Int64]

    var allKeys: [Data] {
        return self.keys.keys.sorted().flatMap { self.keys[$0] ?? [] }
    }
}

func alkuGramHiddenRecipients(context: AccountContext, peerId: EnginePeer.Id, force: Bool = false) -> Signal<AlkuGramHiddenRecipients, AlkuGramHiddenRecipientsError> {
    let accountPeerId = context.account.peerId
    let accountId = accountPeerId.id._internalGetInt64Value()
    return alkuGramHiddenMemberIds(context: context, peerId: peerId)
    |> take(1)
    |> castError(AlkuGramHiddenRecipientsError.self)
    |> mapToSignal { memberIds -> Signal<AlkuGramHiddenRecipients, AlkuGramHiddenRecipientsError> in
        guard let memberIds else {
            return .fail(.unsupportedChat)
        }
        // The own key goes up first, so the account's other devices are found too and can read what this one sends.
        return (AlkuGramHidden.shared.registerIfNeeded(engine: context.engine)
        |> take(1)
        |> mapToSignal { _ -> Signal<[Int64: [Data]], NoError> in
            return AlkuGramHidden.shared.lookup(userIds: memberIds, force: force)
        })
        |> castError(AlkuGramHiddenRecipientsError.self)
        |> mapToSignal { found -> Signal<AlkuGramHiddenRecipients, AlkuGramHiddenRecipientsError> in
            var keys = found
            if let identity = AlkuGramHidden.shared.identity(accountPeerId: accountPeerId) {
                var own = keys[accountId] ?? []
                if !own.contains(identity.publicKey.rawRepresentation) {
                    own.append(identity.publicKey.rawRepresentation)
                }
                keys[accountId] = own
            }
            if peerId != accountPeerId && !keys.keys.contains(where: { $0 != accountId }) {
                return .fail(.nobodyCanRead)
            }
            if keys.values.reduce(0, { $0 + $1.count }) > AlkuGramHidden.maxRecipients {
                return .fail(.tooManyRecipients)
            }
            var changed: [Int64] = []
            for (userId, userKeys) in keys where userId != accountId {
                if !AlkuGramHidden.shared.newKeys(userId: userId, keys: userKeys, accountPeerId: accountPeerId).isEmpty {
                    changed.append(userId)
                }
            }
            return .single(AlkuGramHiddenRecipients(keys: keys, changedUserIds: changed))
        }
    }
}

private func alkuGramHiddenErrorText(_ error: AlkuGramHiddenRecipientsError, isGroup: Bool) -> String {
    switch error {
    case .unsupportedChat:
        return alkuL("Скрытые сообщения работают в личных чатах и группах (не в каналах, секретных чатах и с ботами).", "Hidden messages work in private chats and groups (not in channels, secret chats or with bots).", "隐藏消息可用于私聊和群组（不可用于频道、秘密聊天和机器人）。", "تعمل الرسائل المخفية في المحادثات الخاصة والمجموعات (وليس في القنوات أو السرية أو مع البوتات).")
    case .nobodyCanRead:
        return isGroup ? alkuL("В этой группе нет других пользователей AlkuGram со скрытыми сообщениями. Их никто не смог бы прочитать.", "Nobody else in this group uses AlkuGram hidden messages, so nobody could read them.", "本群组没有其他用户使用 AlkuGram 隐藏消息，因此无人能阅读它们。", "لا أحد آخر في هذه المجموعة يستخدم رسائل AlkuGram المخفية، فلا أحد كان ليقرأها.") : alkuL("Собеседник не пользуется AlkuGram (или у него старая версия либо скрытые сообщения выключены). Он увидел бы только текст-прикрытие.", "This person doesn't use AlkuGram (or has an old version, or hidden messages turned off). They would see only the cover text.", "对方未使用 AlkuGram（或版本过旧，或已关闭隐藏消息）。他们只能看到掩盖文字。", "هذا الشخص لا يستخدم AlkuGram (أو لديه إصدار قديم، أو الرسائل المخفية معطلة). سيرى نص التغطية فقط.")
    case .tooManyRecipients:
        return alkuL("В группе слишком много устройств с AlkuGram (больше \(AlkuGramHidden.maxRecipients)) для одного скрытого сообщения.", "The group has too many AlkuGram devices (over \(AlkuGramHidden.maxRecipients)) for one hidden message.", "群组中 AlkuGram 设备过多（超过 \(AlkuGramHidden.maxRecipients)），无法发送一条隐藏消息。", "المجموعة فيها أجهزة AlkuGram كثيرة (أكثر من \(AlkuGramHidden.maxRecipients)) لرسالة مخفية واحدة.")
    }
}

extension ChatControllerImpl {
    /// Send button menu ▸ "Скрытое сообщение": the mode stays on for the chat until turned off the same way.
    func alkuGramToggleHiddenMode() {
        guard let peerId = self.chatLocation.peerId else {
            return
        }
        let accountPeerId = self.context.account.peerId
        let presentationData = self.presentationData
        if AlkuGramHidden.shared.isHiddenMode(accountPeerId: accountPeerId, peerId: peerId) {
            AlkuGramHidden.shared.setHiddenMode(false, accountPeerId: accountPeerId, peerId: peerId)
            self.alkuGramHiddenModeUpdated()
            self.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Скрытый режим выключен", "Hidden mode is off", "隐藏模式已关闭", "الوضع المخفي مُوقَف"), timeout: 2.0, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
            return
        }
        if !AlkuGramHidden.shared.isEnabled {
            self.present(textAlertController(context: self.context, title: nil, text: alkuL("Скрытые сообщения выключены: Настройки ▸ AlkuGram ▸ Скрытые сообщения.", "Hidden messages are off: Settings ▸ AlkuGram ▸ Hidden Messages.", "隐藏消息已关闭：设置 ▸ AlkuGram ▸ 隐藏消息。", "الرسائل المخفية معطّلة: الإعدادات ▸ AlkuGram ▸ الرسائل المخفية."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            return
        }
        let isGroup = peerId.namespace != Namespaces.Peer.CloudUser
        let _ = (alkuGramHiddenRecipients(context: self.context, peerId: peerId, force: true)
        |> deliverOnMainQueue).start(next: { [weak self] recipients in
            guard let self else {
                return
            }
            AlkuGramHidden.shared.setHiddenMode(true, accountPeerId: accountPeerId, peerId: peerId)
            self.alkuGramHiddenModeUpdated()
            let readers = recipients.keys.keys.filter { $0 != accountPeerId.id._internalGetInt64Value() }.count
            let text: String
            if isGroup {
                text = alkuL("Скрытый режим включён. Прочитать смогут \(readers) участн. с AlkuGram, остальные увидят «\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "», «"))»…", "Hidden mode is on. \(readers) member(s) with AlkuGram can read; others see “\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))”…", "隐藏模式已开启。\(readers) 名装有 AlkuGram 的成员可读；其他人看到“\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))”…", "الوضع المخفي مفعّل. \(readers) عضوًا مع AlkuGram يمكنهم القراءة؛ الآخرون يرون «\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))»…")
            } else {
                text = alkuL("Скрытый режим включён. Остальные увидят «\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "», «"))»… Выключить: снова зажмите «Отправить».", "Hidden mode is on. Others see “\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))”… To turn it off, hold Send again.", "隐藏模式已开启。其他人看到“\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))”… 要关闭，再次按住发送。", "الوضع المخفي مفعّل. الآخرون يرون «\(AlkuGramHidden.shared.coverWords(.neutral).prefix(3).joined(separator: "”, “"))»… لإيقافه، اضغط مطولًا إرسال مجددًا.")
            }
            self.present(UndoOverlayController(presentationData: presentationData, content: .info(title: alkuL("🤫 Скрытые сообщения", "🤫 Hidden Messages", "🤫 隐藏消息", "🤫 رسائل مخفية"), text: text, timeout: 4.0, customUndoText: nil), elevatedLayout: false, action: { _ in return false }), in: .current)
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            self.present(textAlertController(context: self.context, title: alkuL("Нельзя включить скрытый режим", "Can't Turn On Hidden Mode", "无法开启隐藏模式", "تعذّر تشغيل الوضع المخفي"), text: alkuGramHiddenErrorText(error, isGroup: isGroup), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
        })
    }

    /// Redraws the input panel's hidden-mode look.
    func alkuGramHiddenModeUpdated() {
        self.updateChatPresentationInterfaceState(transition: .animated(duration: 0.2, curve: .easeInOut), interactive: false, force: true, { $0 })
    }

    /// While the chat is in hidden mode: seals every text and caption, then hands the messages to `enqueue`. On any
    /// failure nothing is sent and the texts go back into the input field: a hidden text must never go out in clear.
    func alkuGramHiddenEnqueue(peerId: EnginePeer.Id, messages: [EnqueueMessage], enqueue: @escaping ([EnqueueMessage]) -> Signal<[EngineMessage.Id?], NoError>) -> Signal<[EngineMessage.Id?], NoError> {
        let context = self.context
        let accountPeerId = context.account.peerId
        let isGroup = peerId.namespace != Namespaces.Peer.CloudUser
        var hiddenTexts: [String] = []
        var hasUnsealableText = false
        for message in messages {
            if case let .message(text, attributes, _, _, _, _, _, _, _, _) = message {
                if !text.isEmpty {
                    hiddenTexts.append(text)
                }
                if attributes.contains(where: { $0 is RichTextMessageAttribute }) {
                    hasUnsealableText = true
                }
            }
        }
        // The composer empties when the sent message shows up; when nothing is sent, that must not happen later, on
        // somebody else's message.
        let cancelComposerUpdate: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            self.layoutActionOnViewTransitionAction = nil
            self.chatDisplayNode.historyNode.layoutActionOnViewTransition = nil
            self.chatDisplayNode.messageTransitionNode.alkuGramCancelPendingItems()
        }
        if hasUnsealableText {
            cancelComposerUpdate()
            self.present(textAlertController(context: context, title: alkuL("Скрытое сообщение не отправлено", "Hidden Message Not Sent", "隐藏消息未发送", "لم تُرسل الرسالة المخفية"), text: alkuL("Таблицы, заголовки и другое сложное оформление нельзя зашифровать. Уберите оформление и отправьте ещё раз.", "Tables, headings and other rich formatting can't be encrypted. Remove the formatting and send again.", "表格、标题等富文本格式无法加密。请移除格式后重新发送。", "لا يمكن تشفير الجداول والعناوين والتنسيقات الغنية الأخرى. أزل التنسيق وأرسل مجددًا."), actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            return .single([])
        }
        if hiddenTexts.isEmpty {
            return enqueue(messages)
        }
        if self.alkuGramHiddenSealingTexts == hiddenTexts {
            // A second tap on Send while the same text is still being sealed.
            self.chatDisplayNode.messageTransitionNode.alkuGramCancelPendingItems()
            return .single([])
        }
        self.alkuGramHiddenSealingTexts = hiddenTexts
        let finishSealing: () -> Void = { [weak self] in
            self?.alkuGramHiddenSealingTexts = nil
        }
        let restore: (String) -> Void = { [weak self] errorText in
            guard let self else {
                return
            }
            finishSealing()
            cancelComposerUpdate()
            let restored = hiddenTexts.joined(separator: "\n")
            self.updateChatPresentationInterfaceState(animated: true, interactive: false, { state in
                return state.updatedInterfaceState { $0.withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: restored))) }
            })
            self.present(textAlertController(context: context, title: alkuL("Скрытое сообщение не отправлено", "Hidden Message Not Sent", "隐藏消息未发送", "لم تُرسل الرسالة المخفية"), text: errorText, actions: [TextAlertAction(type: .defaultAction, title: self.presentationData.strings.Common_OK, action: {})]), in: .window(.root))
        }
        let seal: (AlkuGramHiddenRecipients) -> [EnqueueMessage]? = { recipients in
            let keys = recipients.allKeys
            var result: [EnqueueMessage] = []
            for message in messages {
                switch message {
                case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, replyToStoryId, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
                    if text.isEmpty {
                        result.append(message)
                        continue
                    }
                    // A link's preview would show everyone what the hidden text links to.
                    var mediaReference = mediaReference
                    if mediaReference?.media is TelegramMediaWebpage {
                        mediaReference = nil
                    }
                    // A caption gets no cover: the media is what everyone sees.
                    let cover = mediaReference == nil ? AlkuGramHidden.shared.cover(for: text, peerId: peerId) : ""
                    guard let sealed = AlkuGramHidden.shared.compose(cover: cover, hiddenText: text, recipients: keys) else {
                        return nil
                    }
                    var updatedAttributes = attributes.filter { !($0 is TextEntitiesMessageAttribute) && !($0 is WebpagePreviewMessageAttribute) && !($0 is OutgoingContentInfoMessageAttribute) }
                    updatedAttributes.append(OutgoingContentInfoMessageAttribute(flags: [.disableLinkPreviews]))
                    result.append(.message(text: sealed, attributes: updatedAttributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets))
                case .forward:
                    result.append(message)
                }
            }
            return result
        }
        return Signal { subscriber in
            let disposable = (alkuGramHiddenRecipients(context: context, peerId: peerId)
            |> timeout(20.0, queue: .mainQueue(), alternate: .fail(.unsupportedChat))
            |> deliverOnMainQueue).start(next: { [weak self] recipients in
                guard let self else {
                    subscriber.putCompletion()
                    return
                }
                let send: () -> Void = {
                    guard let sealed = seal(recipients) else {
                        restore(alkuL("Слишком длинный текст для скрытого сообщения. Разбейте его на части.", "The text is too long for a hidden message. Split it into parts.", "隐藏消息文本过长。请分成多部分。", "النص طويل جدًا لرسالة مخفية. قسّمه إلى أجزاء."))
                        subscriber.putNext([])
                        subscriber.putCompletion()
                        return
                    }
                    finishSealing()
                    let _ = enqueue(sealed).start(next: { ids in
                        subscriber.putNext(ids)
                    }, completed: {
                        subscriber.putCompletion()
                    })
                }
                if recipients.changedUserIds.isEmpty {
                    send()
                    return
                }
                let _ = (context.engine.data.get(EngineDataMap(recipients.changedUserIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value($0))) }))
                |> deliverOnMainQueue).start(next: { [weak self] peers in
                    guard let self else {
                        return
                    }
                    // The question can be closed without an answer, and the text must stay sendable then.
                    finishSealing()
                    let names = peers.values.compactMap { $0?.compactDisplayTitle }.joined(separator: ", ")
                    let text = alkuL("У \(names) появился новый ключ: новое устройство или переустановка AlkuGram. Если вы этого не ожидали, сверьте ключи в профиле (🤫 Сверить ключи).", "\(names) has a new key: a new device or a reinstalled AlkuGram. If you didn't expect this, compare keys in their profile (🤫 Verify Keys).", "\(names) 有了新的密钥：新设备或重新安装了 AlkuGram。若未预料到此情况，请在对方资料中比对密钥（🤫 验证密钥）。", "لدى \(names) مفتاح جديد: جهاز جديد أو AlkuGram أُعيد تثبيته. إن لم تتوقع ذلك، قارن المفاتيح في ملفه (🤫 التحقق من المفاتيح).")
                    self.present(textAlertController(context: context, title: alkuL("Новый ключ", "New Key", "新密钥", "مفتاح جديد"), text: text, actions: [
                        TextAlertAction(type: .genericAction, title: self.presentationData.strings.Common_Cancel, action: {
                            restore(alkuL("Отправка отменена.", "Sending cancelled.", "发送已取消。", "تم إلغاء الإرسال."))
                            subscriber.putNext([])
                            subscriber.putCompletion()
                        }),
                        TextAlertAction(type: .defaultAction, title: alkuL("Отправить", "Send", "发送", "إرسال"), action: {
                            for userId in recipients.changedUserIds {
                                AlkuGramHidden.shared.trust(userId: userId, keys: recipients.keys[userId] ?? [], accountPeerId: accountPeerId)
                            }
                            send()
                        })
                    ], actionLayout: .vertical), in: .window(.root))
                })
            }, error: { error in
                restore(alkuGramHiddenErrorText(error, isGroup: isGroup))
                subscriber.putNext([])
                subscriber.putCompletion()
            })
            return disposable
        }
    }
}
