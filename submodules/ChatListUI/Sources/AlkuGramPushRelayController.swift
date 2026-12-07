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
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("РЕТРАНСЛЯТОР", "RELAY"), sectionId: self.section)
        case let .url(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: text, placeholder: "https://alkugram-push.….workers.dev", type: .regular(capitalization: false, autocorrection: false), clearType: .always, sectionId: self.section, textUpdated: { value in
                arguments.updateUrl(value)
            }, action: {})
        case let .connect(inProgress):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: inProgress ? alkuL("Переключение…", "Switching…") : alkuL("Через ретранслятор", "Through the relay"), kind: inProgress ? .disabled : .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.connect()
            })
        case .disconnect:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Напрямую от Telegram", "Directly from Telegram"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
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
        accountNames
    )
    |> map { presentationData, url, inProgress, _, accountNames -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var lines: [String] = []
        if !webPush.isEnabled {
            lines.append(alkuL("Сейчас: напрямую от Telegram (сертификат APNs на my.telegram.org).", "Now: directly from Telegram (APNs certificate on my.telegram.org)."))
        } else if webPush.lastApsToken == nil {
            lines.append(alkuL("Ждём токен Apple: разрешите уведомления для AlkuGram в настройках iPhone.", "Waiting for the Apple token: allow notifications for AlkuGram in iPhone Settings."))
        } else {
            let (results, date) = webPush.registrationResults
            for (id, name) in accountNames {
                if let result = results[id] {
                    if let error = result {
                        lines.append("• \(name): \(alkuL("ошибка", "error")) \(error)")
                    } else {
                        lines.append("• \(name): \(alkuL("подключено", "connected"))")
                    }
                } else {
                    lines.append("• \(name): \(alkuL("подключение…", "connecting…"))")
                }
            }
            if let date {
                let formatter = DateFormatter()
                formatter.dateFormat = "d MMM, HH:mm"
                lines.append(alkuL("Обновлено \(formatter.string(from: date)), сервер Apple: \(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")", "Updated \(formatter.string(from: date)), Apple server: \(AlkuGramWebPush.apsSandbox ? "sandbox" : "production")"))
            }
        }
        var footer = alkuL("Telegram не может слать пуши в AlkuGram напрямую: ключи Apple есть у него только для своих приложений. AlkuGram подписывается на веб-пуш, как web.telegram.org, а ретранслятор пересылает уведомления в Apple ключом AlkuGram. Содержимое зашифровано ключом, который хранится только на этом устройстве, — ретранслятор его прочитать не может.", "Telegram can’t push to AlkuGram directly: it only has Apple keys for its own apps. AlkuGram subscribes to Web Push like web.telegram.org, and the relay forwards notifications to Apple with AlkuGram’s key. The content is encrypted to a key stored only on this device — the relay can’t read it.")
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
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Пуш-уведомления", "Push Notifications")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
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
            showToast(alkuL("Введите адрес ретранслятора, начиная с https://", "Enter the relay address starting with https://"))
            return
        }
        webPush.isEnabled = true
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
            showToast(alkuL("Пуши теперь идут напрямую от Telegram", "Pushes now come directly from Telegram"))
        }))
    }
    return controller
}
