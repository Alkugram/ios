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
                self.controller?.present(textAlertController(context: context, title: alkuL("Нет ключа", "No Key", "无密钥", "لا مفتاح"), text: alkuL("Собеседник не пользуется скрытыми сообщениями AlkuGram (или у него старая версия).", "This person doesn't use AlkuGram hidden messages (or has an old version).", "对方未使用 AlkuGram 隐藏消息（或版本过旧）。", "هذا الشخص لا يستخدم رسائل AlkuGram المخفية (أو لديه إصدار قديم)."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                return
            }
            let emoji = AlkuGramHidden.shared.fingerprint(accountPeerId: accountPeerId, ownKeys: keys[accountId] ?? [], peerKeys: peerKeys)
            let changed = !AlkuGramHidden.shared.newKeys(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId).isEmpty
            var text = alkuL("Попросите собеседника открыть у себя ваш профиль ▸ AlkuGram ▸ Сверить ключи. Если у обоих эти четыре эмодзи одинаковые, никто не подменил ключи и скрытые сообщения читаете только вы двое.", "Ask them to open your profile ▸ AlkuGram ▸ Verify Keys. If you both see the same four emoji, no key was substituted and only the two of you read your hidden messages.", "请对方打开你的资料 ▸ AlkuGram ▸ 验证密钥。若双方看到相同的四个表情，则无人篡改密钥，隐藏消息仅你们两人可读。", "اطلب منه فتح ملفك ▸ AlkuGram ▸ التحقق من المفاتيح. إن رأيتما نفس الأربعة رموز تعبيرية، لم يُستبدل مفتاح وتقرآن الرسائل المخفية أنتما فقط.")
            text = emoji.joined(separator: "  ") + "\n\n" + text + "\n\n" + alkuL("Устройств собеседника: \(peerKeys.count).", "Their devices: \(peerKeys.count).", "对方设备：\(peerKeys.count)。", "أجهزتهم: \(peerKeys.count).")
            if changed {
                text += alkuL(" Ключи изменились с прошлого раза.", " The keys changed since last time.", " 密钥自上次以来已更改。", " تغيّرت المفاتيح منذ المرة الماضية.")
            }
            self.controller?.present(textAlertController(context: context, title: alkuL("Сверка ключей", "Verify Keys", "验证密钥", "التحقق من المفاتيح"), text: text, actions: [
                TextAlertAction(type: .genericAction, title: alkuL("Не совпали", "They Differ", "不一致", "لا يتطابقان"), action: { [weak self] in
                    self?.controller?.present(textAlertController(context: context, title: nil, text: alkuL("Не отправляйте этому человеку скрытых сообщений: его ключ мог быть подменён. Попросите его переустановить AlkuGram или выключить и снова включить скрытые сообщения, затем сверьте ещё раз.", "Don't send this person hidden messages: their key may have been substituted. Ask them to reinstall AlkuGram or turn hidden messages off and on, then compare again.", "请勿向此人发送隐藏消息：其密钥可能已被替换。请对方重新安装 AlkuGram 或关闭再开启隐藏消息，然后再次比对。", "لا ترسل له رسائل مخفية: قد يكون مفتاحه مُستبدَلاً. اطلب إعادة تثبيت AlkuGram أو إيقاف الرسائل المخفية وتشغيلها، ثم قارن مجددًا."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                }),
                TextAlertAction(type: .defaultAction, title: alkuL("Совпали", "They Match", "匹配", "متطابقان"), action: {
                    AlkuGramHidden.shared.trust(userId: peerUserId, keys: peerKeys, accountPeerId: accountPeerId)
                })
            ], actionLayout: .vertical), in: .window(.root))
        })
    }
}
