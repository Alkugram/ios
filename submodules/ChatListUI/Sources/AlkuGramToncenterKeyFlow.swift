import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import PresentationDataUtils
import AccountContext
import OverlayStatusController
import UndoUI
import PromptUI

/// AlkuGram: the one-time question about a toncenter.com API key, asked shortly after launch. "Later" leaves the same
/// action in Settings ▸ AlkuGram ▸ "Ключ toncenter".
public func alkuGramPresentToncenterKeyPromptIfNeeded(context: AccountContext, present: @escaping (ViewController) -> Void) {
    guard !AlkuGramToncenterKey.prompted, AlkuGramToncenterKey.apiKey == nil else {
        return
    }
    AlkuGramToncenterKey.prompted = true
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let text = alkuL("AlkuGram проверяет подарки и номера Fragment в блокчейне через toncenter.com: сдан ли подарок в аренду, выставлен ли на продажу, кому на самом деле принадлежит номер. Без ключа toncenter отвечает только на 1 запрос в секунду, поэтому проверки идут медленно.\n\nБесплатный личный ключ ускоряет их в 10 раз. AlkuGram сам получит его у официального бота @tonapibot: возьмёт уже активный ключ или создаст новый. Ключ хранится только на этом устройстве.", "AlkuGram checks gifts and Fragment numbers on the blockchain through toncenter.com: whether a gift is rented out or for sale, who really owns a number. Without a key toncenter answers only 1 request per second, so checks are slow.\n\nA free personal key makes them 10 times faster. AlkuGram gets it from the official @tonapibot by itself: it takes your active key or creates a new one. The key is kept only on this device.", "AlkuGram 通过 toncenter.com 在区块链上检查礼物和 Fragment 号码：礼物是否出租或出售、号码实际归属。没有密钥时 toncenter 每秒只响应 1 次请求，因此检查较慢。\n\n免费的个人密钥可将其加速 10 倍。AlkuGram 会自行从官方机器人 @tonapibot 获取：使用你已有的活跃密钥或创建新密钥。密钥仅保存在本设备上。", "يتحقق AlkuGram من الهدايا وأرقام Fragment على سلسلة الكتل عبر toncenter.com: هل الهدية مؤجرة أو معروضة للبيع، ومن يملك الرقم فعليًا. بدون مفتاح يجيب toncenter على طلب واحد في الثانية فقط، لذا التحقق بطيء.\n\nمفتاح شخصي مجاني يسرّعه 10 مرات. يحصل AlkuGram عليه من @tonapibot الرسمي بنفسه: يأخذ مفتاحك النشط أو ينشئ مفتاحًا جديدًا. يُحفظ المفتاح على هذا الجهاز فقط.")
    let alert = textAlertController(context: context, title: alkuL("Быстрая проверка подарков и номеров", "Faster Gift and Number Checks", "更快的礼物与号码检查", "فحوصات أسرع للهدايا والأرقام"), text: text, actions: [
        TextAlertAction(type: .genericAction, title: alkuL("Позже", "Later", "稍后", "لاحقاً"), action: {
            present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Ключ можно получить позже: Настройки ▸ AlkuGram ▸ Ключ toncenter", "You can get the key later: Settings ▸ AlkuGram ▸ toncenter Key", "稍后可在 设置 ▸ AlkuGram ▸ toncenter 密钥 中获取密钥", "يمكنك الحصول على المفتاح لاحقًا: الإعدادات ▸ AlkuGram ▸ مفتاح toncenter"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }))
        }),
        TextAlertAction(type: .defaultAction, title: alkuL("Получить ключ", "Get Key", "获取密钥", "الحصول على المفتاح"), action: {
            alkuGramProvisionToncenterKeyInteractively(context: context, present: present)
        })
    ], actionLayout: .vertical)
    present(alert)
}

/// Copies the active key from @tonapibot or creates one, with a progress overlay and a result message.
public func alkuGramProvisionToncenterKeyInteractively(context: AccountContext, present: @escaping (ViewController) -> Void, completion: (() -> Void)? = nil) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let progress = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
    present(progress)
    let _ = (alkuGramProvisionToncenterKey(engine: context.engine)
    |> deliverOnMainQueue).start(next: { result in
        progress.dismiss()
        let text: String
        switch result {
        case let .existing(key):
            text = alkuL("Взят ваш активный ключ \(AlkuGramToncenterKey.masked(key)). Подарки и номера теперь проверяются до 10 раз быстрее.", "Using your active key \(AlkuGramToncenterKey.masked(key)). Gifts and numbers are now checked up to 10 times faster.", "已使用你的活跃密钥 \(AlkuGramToncenterKey.masked(key))。礼物和号码现最多可快 10 倍检查。", "يُستخدم مفتاحك النشط \(AlkuGramToncenterKey.masked(key)). تُفحص الهدايا والأرقام أسرع حتى 10 مرات الآن.")
        case let .created(key):
            text = alkuL("Создан ключ \(AlkuGramToncenterKey.masked(key)) (бесплатный тариф, 10 запросов в секунду). Подарки и номера теперь проверяются до 10 раз быстрее.", "Created key \(AlkuGramToncenterKey.masked(key)) (free plan, 10 requests per second). Gifts and numbers are now checked up to 10 times faster.", "已创建密钥 \(AlkuGramToncenterKey.masked(key))（免费方案，每秒 10 次请求）。礼物和号码现最多可快 10 倍检查。", "تم إنشاء المفتاح \(AlkuGramToncenterKey.masked(key)) (الخطة المجانية، 10 طلبات في الثانية). تُفحص الهدايا والأرقام أسرع حتى 10 مرات الآن.")
        }
        present(UndoOverlayController(presentationData: presentationData, content: .info(title: alkuL("Ключ toncenter подключён", "toncenter Key Connected", "toncenter 密钥已连接", "مفتاح toncenter متصل"), text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }))
        completion?()
    }, error: { error in
        progress.dismiss()
        let text: String
        switch error {
        case .botUnavailable:
            text = alkuL("Не удалось найти бота @tonapibot.", "Couldn't find @tonapibot.", "找不到机器人 @tonapibot。", "تعذّر العثور على @tonapibot.")
        case .webViewFailed:
            text = alkuL("Telegram не открыл мини-приложение @tonapibot. Попробуйте позже.", "Telegram didn't open @tonapibot's mini app. Try again later.", "Telegram 未能打开 @tonapibot 的小程序。请稍后再试。", "لم يفتح Telegram التطبيق المصغر لـ @tonapibot. حاول لاحقًا.")
        case .unauthorized:
            text = alkuL("toncenter не принял вход через Telegram. Откройте @tonapibot один раз вручную и повторите.", "toncenter didn't accept the Telegram sign-in. Open @tonapibot once by hand and try again.", "toncenter 未接受 Telegram 登录。请手动打开 @tonapibot 一次后重试。", "لم يقبل toncenter تسجيل الدخول عبر Telegram. افتح @tonapibot يدويًا مرة وحاول مجددًا.")
        case .noFreeSlot:
            text = alkuL("Все ключи mainnet на вашем тарифе заморожены. Разморозьте или удалите ключ в @tonapibot либо вставьте ключ вручную.", "All mainnet keys of your plan are frozen. Unfreeze or delete one in @tonapibot, or paste a key by hand.", "你套餐下所有 mainnet 密钥已冻结。请在 @tonapibot 中解冻或删除密钥，或手动粘贴密钥。", "كل مفاتيح mainnet في خطتك مجمدة. ألغِ التجميد أو احذف مفتاحًا في @tonapibot، أو الصق مفتاحًا يدويًا.")
        case let .network(description):
            text = alkuL("Ошибка toncenter: \(description)", "toncenter error: \(description)", "toncenter 错误：\(description)", "خطأ toncenter: \(description)")
        }
        present(textAlertController(context: context, title: alkuL("Ключ не получен", "No Key", "无密钥", "لا يوجد مفتاح"), text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
        completion?()
    })
}

/// Settings ▸ AlkuGram ▸ "Ключ toncenter": get or refresh the key automatically, paste one, or remove it.
func alkuGramOpenToncenterKeyMenu(context: AccountContext, present: @escaping (ViewController) -> Void) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let actionSheet = ActionSheetController(presentationData: presentationData)
    let current = AlkuGramToncenterKey.apiKey
    var items: [ActionSheetItem] = [ActionSheetTextItem(title: alkuL("С личным ключом toncenter.com подарки и номера Fragment проверяются до 10 раз быстрее (10 запросов в секунду вместо 1). Ключ бесплатный, его выдаёт официальный бот @tonapibot.", "With a personal toncenter.com key, gifts and Fragment numbers are checked up to 10 times faster (10 requests per second instead of 1). The key is free and comes from the official @tonapibot.", "使用个人 toncenter.com 密钥，礼物和 Fragment 号码检查最多快 10 倍（每秒 10 次请求而非 1 次）。密钥免费，由官方机器人 @tonapibot 提供。", "بمفتاح toncenter.com شخصي، تُفحص الهدايا وأرقام Fragment أسرع حتى 10 مرات (10 طلبات في الثانية بدل 1). المفتاح مجاني من @tonapibot الرسمي."))]
    items.append(ActionSheetButtonItem(title: current == nil ? alkuL("Получить автоматически", "Get Automatically", "自动获取", "الحصول تلقائيًا") : alkuL("Получить заново", "Get Again", "重新获取", "الحصول مجدداً"), color: .accent, action: { [weak actionSheet] in
        actionSheet?.dismissAnimated()
        alkuGramProvisionToncenterKeyInteractively(context: context, present: present)
    }))
    items.append(ActionSheetButtonItem(title: alkuL("Вставить свой ключ", "Paste My Key", "粘贴我的密钥", "لصق مفتاحي"), color: .accent, action: { [weak actionSheet] in
        actionSheet?.dismissAnimated()
        let controller = promptController(context: context, text: alkuL("Ключ toncenter.com (64 символа, из @tonapibot)", "toncenter.com key (64 characters, from @tonapibot)", "toncenter.com 密钥（64 个字符，来自 @tonapibot）", "مفتاح toncenter.com (64 حرفًا، من @tonapibot)"), value: UIPasteboard.general.string.flatMap(alkuGramToncenterKeyCandidate) ?? current, placeholder: "b0085d…", apply: { value in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return
            }
            AlkuGramToncenterKey.apiKey = value
            present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Ключ \(AlkuGramToncenterKey.masked(value)) сохранён", "Key \(AlkuGramToncenterKey.masked(value)) saved", "密钥 \(AlkuGramToncenterKey.masked(value)) 已保存", "المفتاح \(AlkuGramToncenterKey.masked(value)) محفوظ"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }))
        })
        present(controller)
    }))
    if let current {
        items.append(ActionSheetButtonItem(title: alkuL("Скопировать ключ", "Copy Key", "复制密钥", "نسخ المفتاح"), color: .accent, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            UIPasteboard.general.string = current
            present(UndoOverlayController(presentationData: presentationData, content: .copy(text: alkuL("Ключ скопирован", "Key copied", "密钥已复制", "تم نسخ المفتاح")), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }))
        }))
        items.append(ActionSheetButtonItem(title: alkuL("Удалить с устройства", "Remove from Device", "从设备移除", "إزالة من الجهاز"), color: .destructive, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
            AlkuGramToncenterKey.apiKey = nil
        }))
    }
    actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
        ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
        })
    ])])
    present(actionSheet)
}

/// A 64-hex-character string on the clipboard looks like a toncenter key and is offered as the default.
private func alkuGramToncenterKeyCandidate(_ string: String) -> String? {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count == 64, trimmed.allSatisfy({ $0.isHexDigit }) else {
        return nil
    }
    return trimmed
}
