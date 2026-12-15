import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi


public enum NotificationTokenType {
    case aps(encrypt: Bool)
    case voip
}

func _internal_unregisterNotificationToken(account: Account, token: Data, type: NotificationTokenType, otherAccountUserIds: [PeerId.Id]) -> Signal<Never, NoError> {
    let mappedType: Int32
    switch type {
        case .aps:
            mappedType = 1
        case .voip:
            mappedType = 9
    }
    return account.network.request(Api.functions.account.unregisterDevice(tokenType: mappedType, token: hexString(token), otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })))
    |> retryRequest
    |> ignoreValues
}

func _internal_registerNotificationToken(account: Account, token: Data, type: NotificationTokenType, sandbox: Bool, otherAccountUserIds: [PeerId.Id], excludeMutedChats: Bool) -> Signal<Bool, NoError> {
    return masterNotificationsKey(account: account, ignoreDisabled: false)
    |> mapToSignal { masterKey -> Signal<Bool, NoError> in
        let mappedType: Int32
        var keyData = Data()
        switch type {
            case let .aps(encrypt):
                mappedType = 1
                if encrypt {
                    keyData = masterKey.data
                }
            case .voip:
                mappedType = 9
                keyData = masterKey.data
        }
        var flags: Int32 = 0
        if excludeMutedChats {
            flags |= 1 << 0
        }
        return account.network.request(Api.functions.account.registerDevice(flags: flags, tokenType: mappedType, token: hexString(token), appSandbox: sandbox ? .boolTrue : .boolFalse, secret: Buffer(data: keyData), otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })))
        |> map { _ -> Bool in
            return true
        }
        |> `catch` { error -> Signal<Bool, NoError> in
            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {
                return .single(false)
            } else {
                return .single(true)
            }
        }
    }
}

#if !ALKUGRAM_APPSTORE
/// AlkuGram: the token strings for a Web Push subscription. Telegram identifies a subscription by the exact
/// string, and JSONSerialization orders a dictionary's keys by its per-launch hash seed, so builds that used it
/// registered one of four orderings. The first string is the canonical one registered from now on; unregistering
/// sends all four so a subscription made by any earlier launch is removed too.
private func alkuGramWebPushTokens(endpoint: String, p256dh: String, auth: String) -> [String]? {
    for value in [endpoint, p256dh, auth] {
        if value.contains("\"") || value.contains("\\") {
            return nil
        }
    }
    let endpointPart = "\"endpoint\":\"\(endpoint)\""
    let p256dhPart = "\"p256dh\":\"\(p256dh)\""
    let authPart = "\"auth\":\"\(auth)\""
    var result: [String] = []
    for keys in ["{\(p256dhPart),\(authPart)}", "{\(authPart),\(p256dhPart)}"] {
        result.append("{\(endpointPart),\"keys\":\(keys)}")
    }
    for keys in ["{\(p256dhPart),\(authPart)}", "{\(authPart),\(p256dhPart)}"] {
        result.append("{\"keys\":\(keys),\(endpointPart)}")
    }
    return result
}

/// AlkuGram: registers a Web Push subscription (token_type 10, as web.telegram.org does). Telegram then sends
/// encrypted pushes to `endpoint` — AlkuGram's relay — which forwards them to APNs with the app's own key.
/// Returns nil on success or the server's error text.
func _internal_alkuGramRegisterWebPush(account: Account, endpoint: String, p256dh: String, auth: String, otherAccountUserIds: [PeerId.Id]) -> Signal<String?, NoError> {
    guard let token = alkuGramWebPushTokens(endpoint: endpoint, p256dh: p256dh, auth: auth)?.first else {
        return .single("JSON")
    }
    return account.network.request(Api.functions.account.registerDevice(flags: 0, tokenType: 10, token: token, appSandbox: .boolFalse, secret: Buffer(data: Data()), otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })))
    |> map { _ -> String? in
        return nil
    }
    |> `catch` { error -> Signal<String?, NoError> in
        return .single(error.errorDescription)
    }
}

func _internal_alkuGramUnregisterWebPush(account: Account, endpoint: String, p256dh: String, auth: String, otherAccountUserIds: [PeerId.Id]) -> Signal<Never, NoError> {
    guard let tokens = alkuGramWebPushTokens(endpoint: endpoint, p256dh: p256dh, auth: auth) else {
        return .complete()
    }
    let otherUids = otherAccountUserIds.map({ $0._internalGetInt64Value() })
    return combineLatest(tokens.map { token -> Signal<Api.Bool?, NoError> in
        return account.network.request(Api.functions.account.unregisterDevice(tokenType: 10, token: token, otherUids: otherUids))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Bool?, NoError> in
            return .single(nil)
        }
    })
    |> ignoreValues
}
#endif
