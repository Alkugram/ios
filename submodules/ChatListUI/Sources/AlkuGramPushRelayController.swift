import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import UndoUI

/// AlkuGram: push notifications through AlkuGram's relay (Web Push → APNs), see AlkuGramWebPush.
private final class PushRelayArguments {
    var updateUrl: (String) -> Void = { _ in }
    var connect: () -> Void = {}
    var disconnect: () -> Void = {}
}

private enum PushRelayEntry: ItemListNodeEntry {
    case header
    case url(String)
    case connect(Bool)
    case disconnect
    case status(String)

    var section: ItemListSectionId {
        return 0
    }

    var stableId: Int32 {
        switch self {
        case .header: return 0
        case .url: return 1
        case .connect: return 2
        case .disconnect: return 3
        case .status: return 4
        }
    }

    static func <(lhs: PushRelayEntry, rhs: PushRelayEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PushRelayArguments
        switch self {
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("РЕТРАНСЛЯТОР", "RELAY", "中继", "ترحيل"), sectionId: self.section)
        case let .url(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: text, placeholder: "https://alkugram-push.….workers.dev", type: .regular(capitalization: false, autocorrection: false), clearType: .always, sectionId: self.section, textUpdated: { value in
                arguments.updateUrl(value)
            }, action: {})
        case let .connect(inProgress):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: inProgress ? alkuL("Переключение…", "Switching…", "正在切换…", "جارٍ التبديل…") : alkuL("Через ретранслятор", "Through the relay", "通过中继", "عبر الترحيل"), kind: inProgress ? .disabled : .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.connect()
            })
        case .disconnect:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Напрямую от Telegram", "Directly from Telegram", "直接来自 Telegram", "مباشرة من Telegram"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.disconnect()
            })
        case let .status(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

public func alkuGramPushRelayController(context: AccountContext) -> ViewController {
    let arguments = PushRelayArguments()
    let webPush = AlkuGramWebPush.shared
    let urlValue = ValuePromise<String>(webPush.relayUrl, ignoreRepeated: true)
    let inProgress = ValuePromise<Bool>(false, ignoreRepeated: true)
    // A re-signed build (another bundle id) gets pushes only if the relay holds its signer's APNs key.
    let topicSupport = Promise<Bool?>(nil)
    let checkTopicSupport: () -> Void = {
        if AlkuGramWebPush.isResigned {
            topicSupport.set(.single(nil) |> then(webPush.relaySupportsThisBuild()))
        }
    }
    checkTopicSupport()
    // Registration runs in SharedAccountContext; poll its per-account results while the screen is open.
    let refresh = ValuePromise<Int>(0, ignoreRepeated: false)
    var refreshCount = 0
    let refreshTimer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: {
        refreshCount += 1
        refresh.set(refreshCount)
    }, queue: Queue.mainQueue())
    refreshTimer.start()

    let accountNames = context.sharedContext.activeAccountContexts
    |> mapToSignal { accounts -> Signal<[(Int64, String)], NoError> in
        let contexts = accounts.accounts.map { $0.1 }
        return combineLatest(contexts.map { accountContext -> Signal<(Int64, String), NoError> in
            return accountContext.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: accountContext.account.peerId))
            |> map { peer -> (Int64, String) in
                return (accountContext.account.id.int64, peer?.compactDisplayTitle ?? "\(accountContext.account.peerId.id._internalGetInt64Value())")
            }
        })
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        urlValue.get(),
        inProgress.get(),
        refresh.get(),
        accountNames,
        topicSupport.get()
    )
    |> map { presentationData, url, inProgress, _, accountNames, topicSupport -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var lines: [String] = []
        if AlkuGramWebPush.isResigned {
            let bundleId = AlkuGramWebPush.appBundleId
            switch topicSupport {
            case .some(true):
                lines.append(alkuL("Подпись \(bundleId): у ретранслятора есть её ключ APNs.", "Signature \(bundleId): the relay has its APNs key.", "签名 \(bundleId)：中继拥有其 APNs 密钥。", "التوقيع \(bundleId): لدى المُرحّل مفتاح APNs الخاص به."))
            case .some(false):
                lines.append(alkuL("Подпись \(bundleId): у ретранслятора нет её ключа APNs — пуши через него не придут. Тот, кто подписал сборку, должен передать ключ владельцу ретранслятора.", "Signature \(bundleId): the relay has no APNs key for it — pushes through it won’t arrive. Whoever signed this build has to give the key to the relay’s owner.", "签名 \(bundleId)：中继没有它的 APNs 密钥——通过中继的推送不会到达。签名此版本的人需要把密钥交给中继的所有者。", "التوقيع \(bundleId): لا يملك المُرحّل مفتاح APNs له — لن تصل الإشعارات عبره. على من وقّع هذا الإصدار تسليم المفتاح لمالك المُرحّل."))
            case .none:
                lines.append(alkuL("Подпись \(bundleId): проверяем ретранслятор…", "Signature \(bundleId): checking the relay…", "签名 \(bundleId)：正在检查中继…", "التوقيع \(bundleId): جارٍ فحص المُرحّل…"))
            }
        }
        if !webPush.isEnabled {
            lines.append(alkuL("Сейчас: напрямую от Telegram (сертификат APNs на my.telegram.org).", "Now: directly from Telegram (APNs certificate on my.telegram.org).", "当前：直接来自 Telegram（在 my.telegram.org 上的 APNs 证书）。", "الآن: مباشرة من Telegram (شهادة APNs على my.telegram.org)."))
        } else if webPush.lastApsToken == nil {
            lines.append(alkuL("Ждём токен Apple: разрешите уведомления для AlkuGram в настройках iPhone.", "Waiting for the Apple token: allow notifications for AlkuGram in iPhone Settings.", "正在等待 Apple 令牌：请在 iPhone 设置中允许 AlkuGram 的通知。", "في انتظار رمز Apple: اسمح بالإعلامات لـ AlkuGram في إعدادات iPhone."))
        } else {
            let (results, date) = webPush.registrationResults
            for (id, name) in accountNames {
                if let result = results[id] {
                    if let error = result {
                        lines.append("• \(name): \(alkuL("ошибка", "error", "错误", "خطأ")) \(error)")
                    } else {
                        lines.append("• \(name): \(alkuL("подключено", "connected", "已连接", "متصل"))")
                    }
                } else {
                    lines.append("• \(name): \(alkuL("подключение…", "connecting…", "正在连接…", "جارٍ الاتصال…"))")
                }
            }
            if let date {
                let formatter = DateFormatter()
                formatter.dateFormat = "d MMM, HH:mm"
                lines.append(alkuL("Обновлено \(formatter.string(from: date)), сервер Apple: \(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")", "Updated \(formatter.string(from: date)), Apple server: \(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")", "更新于 \(formatter.string(from: date))，Apple 服务器：\(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")", "تم التحديث \(formatter.string(from: date))، خادم Apple: \(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")"))
            }
        }
        var footer = alkuL("Telegram не может слать пуши в AlkuGram напрямую: ключи Apple есть у него только для своих приложений. AlkuGram подписывается на веб-пуш, как web.telegram.org, а ретранслятор пересылает уведомления в Apple ключом AlkuGram. Содержимое зашифровано ключом, который хранится только на этом устройстве, — ретранслятор его прочитать не может.", "Telegram can’t push to AlkuGram directly: it only has Apple keys for its own apps. AlkuGram subscribes to Web Push like web.telegram.org, and the relay forwards notifications to Apple with AlkuGram’s key. The content is encrypted to a key stored only on this device — the relay can’t read it.", "Telegram 无法直接向 AlkuGram 推送：Apple 密钥仅用于其自有应用。AlkuGram 像 web.telegram.org 一样订阅 Web Push，中继服务器使用 AlkuGram 的密钥将通知转发给 Apple。内容使用仅存储在本设备上的密钥加密——中继无法读取。", "لا يمكن لـ Telegram الدفع إلى AlkuGram مباشرة: مفاتيح Apple لديه لتطبيقاته فقط. يشترك AlkuGram في Web Push مثل web.telegram.org، ويُعيد المُرحّل الإشعارات إلى Apple بمفتاح AlkuGram. المحتوى مُشفَّر بمفتاح يُخزَّن على هذا الجهاز فقط — ولا يستطيع المُرحّل قراءته.")
        if AlkuGramWebPush.isResigned {
            footer = alkuL("Telegram не может слать пуши в AlkuGram напрямую. AlkuGram подписывается на веб-пуш, как web.telegram.org, а ретранслятор пересылает уведомления в Apple ключом того, кто подписал эту сборку. Содержимое зашифровано ключом, который хранится только на этом устройстве, — ретранслятор его прочитать не может.", "Telegram can’t push to AlkuGram directly. AlkuGram subscribes to Web Push like web.telegram.org, and the relay forwards notifications to Apple with the key of whoever signed this build. The content is encrypted to a key stored only on this device — the relay can’t read it.", "Telegram 无法直接向 AlkuGram 推送。AlkuGram 像 web.telegram.org 一样订阅 Web Push，中继使用签名此版本者的密钥将通知转发给 Apple。内容使用仅存储在本设备上的密钥加密——中继无法读取。", "لا يمكن لـ Telegram الدفع إلى AlkuGram مباشرة. يشترك AlkuGram في Web Push مثل web.telegram.org، ويُعيد المُرحّل الإشعارات إلى Apple بمفتاح من وقّع هذا الإصدار. المحتوى مُشفَّر بمفتاح يُخزَّن على هذا الجهاز فقط — ولا يستطيع المُرحّل قراءته.")
        }
        if !lines.isEmpty {
            footer = lines.joined(separator: "\n") + "\n\n" + footer
        }
        let entries: [PushRelayEntry] = [
            .header,
            .url(url),
            .connect(inProgress),
            .disconnect,
            .status(footer)
        ]
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Пуш-уведомления", "Push Notifications", "推送通知", "الإشعارات الفورية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        refreshTimer.invalidate()
    }

    let controller = ItemListController(context: context, state: signal)
    let actionDisposable = MetaDisposable()

    let showToast: (String) -> Void = { [weak controller] text in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        controller?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }

    arguments.updateUrl = { value in
        webPush.relayUrl = value
        urlValue.set(value)
    }
    arguments.connect = {
        let url = webPush.relayUrl
        guard url.hasPrefix("https://"), URL(string: url) != nil else {
            showToast(alkuL("Введите адрес ретранслятора, начиная с https://", "Enter the relay address starting with https://", "请输入以 https:// 开头的中继地址", "أدخل عنوان المرحّل بدءًا من https://"))
            return
        }
        webPush.isEnabled = true
        checkTopicSupport()
        webPush.clearRegistrationResults()
        context.sharedContext.updateNotificationTokensRegistration()
        refresh.set(0)
    }
    arguments.disconnect = {
        // Also works when already direct: it removes a relay subscription an earlier attempt left behind.
        inProgress.set(true)
        let token = webPush.lastApsToken
        let signal = context.sharedContext.activeAccountContexts
        |> take(1)
        |> mapToSignal { accounts -> Signal<Never, NoError> in
            guard let token else {
                return .complete()
            }
            let contexts = accounts.accounts.map { $0.1 }
            let signals = contexts.compactMap { accountContext -> Signal<Never, NoError>? in
                guard let subscription = webPush.subscription(apsToken: token, sandbox: AlkuGramWebPush.apsSandbox, accountRecordId: accountContext.account.id.int64, ignoringEnabled: true) else {
                    return nil
                }
                let others = contexts.filter { $0.account.peerId != accountContext.account.peerId }.map { $0.account.peerId.id }
                let revoke = webPush.setRelayEndpointRevoked(true, apsToken: token, sandbox: AlkuGramWebPush.apsSandbox, accountRecordId: accountContext.account.id.int64)
                return combineLatest(
                    accountContext.engine.accountData.alkuGramUnregisterWebPush(endpoint: subscription.endpoint, p256dh: subscription.p256dh, auth: subscription.auth, otherAccountUserIds: others) |> map { _ -> Void in } |> then(Signal<Void, NoError>.single(Void())),
                    revoke |> map { _ -> Void in } |> then(Signal<Void, NoError>.single(Void()))
                )
                |> ignoreValues
            }
            return combineLatest(signals) |> ignoreValues
        }
        |> timeout(20.0, queue: Queue.mainQueue(), alternate: .complete())
        |> deliverOnMainQueue
        actionDisposable.set(signal.start(completed: {
            inProgress.set(false)
            webPush.isEnabled = false
            webPush.clearRegistrationResults()
            context.sharedContext.updateNotificationTokensRegistration()
            refresh.set(0)
            showToast(alkuL("Пуши теперь идут напрямую от Telegram", "Pushes now come directly from Telegram", "推送现由 Telegram 直接发送", "الإشعارات الآن مباشرة من Telegram"))
        }))
    }
    return controller
}
