import Foundation
import UIKit
import Display
import AccountContext
import SwiftSignalKit
import TelegramCore
import PresentationDataUtils
import TelegramUIPreferences

extension PeerInfoScreenNode {
    /// AlkuGram hidden messages: four emoji from both people's keys. When both see the same four, no key in the
    /// directory was substituted, and the person's current keys are trusted from then on.
    func alkuGramVerifyHiddenKeys(peerId: EnginePeer.Id) {
        let context = self.context
        let accountPeerId = context.account.peerId
        let accountId = accountPeerId.id._internalGetInt64Value()
        let peerUserId = peerId.id._internalGetInt64Value()
        let presentationData = self.presentationData
        let _ = (AlkuGramHidden.shared.registerIfNeeded(engine: context.engine)
        |> take(1)
        |> mapToSignal { _ -> Signal<[Int64: [Data]], NoError> in
            return AlkuGramHidden.shared.lookup(userIds: [accountId, peerUserId], force: true)
        }
        |> deliverOnMainQueue).start(next: { [weak self] keys in
            guard let self else {
                return
            }
            guard let peerKeys = keys[peerUserId], !peerKeys.isEmpty else {
                self.controller?.present(textAlertController(context: context, title: alkuL("Нет ключа", "No Key"), text: alkuL("Собеседник не пользуется скрытыми сообщениями AlkuGram (или у него старая версия).", "This person doesn't use AlkuGram hidden messages (or has an old version)."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                return
            }
            let emoji = AlkuGramHidden.shared.fingerprint(accountPeerId: accountPeerId, ownKeys: keys[accountId] ?? [], peerKeys: peerKeys)
            let changed = !AlkuGramHidden.shared.newKeys(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId).isEmpty
            var text = alkuL("Попросите собеседника открыть у себя ваш профиль ▸ AlkuGram ▸ Сверить ключи. Если у обоих эти четыре эмодзи одинаковые, никто не подменил ключи и скрытые сообщения читаете только вы двое.", "Ask them to open your profile ▸ AlkuGram ▸ Verify Keys. If you both see the same four emoji, no key was substituted and only the two of you read your hidden messages.")
            text = emoji.joined(separator: "  ") + "\n\n" + text + "\n\n" + alkuL("Устройств собеседника: \(peerKeys.count).", "Their devices: \(peerKeys.count).")
            if changed {
                text += alkuL(" Ключи изменились с прошлого раза.", " The keys changed since last time.")
            }
            self.controller?.present(textAlertController(context: context, title: alkuL("Сверка ключей", "Verify Keys"), text: text, actions: [
                TextAlertAction(type: .genericAction, title: alkuL("Не совпали", "They Differ"), action: { [weak self] in
                    self?.controller?.present(textAlertController(context: context, title: nil, text: alkuL("Не отправляйте этому человеку скрытых сообщений: его ключ мог быть подменён. Попросите его переустановить AlkuGram или выключить и снова включить скрытые сообщения, затем сверьте ещё раз.", "Don't send this person hidden messages: their key may have been substituted. Ask them to reinstall AlkuGram or turn hidden messages off and on, then compare again."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                }),
                TextAlertAction(type: .defaultAction, title: alkuL("Совпали", "They Match"), action: {
                    AlkuGramHidden.shared.trust(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId)
                })
            ], actionLayout: .vertical), in: .window(.root))
        })
    }
}
