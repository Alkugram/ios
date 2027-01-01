import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

private final class CollectiblePriceEntry {
    let promise = Promise<TelegramCollectibleItemInfo?>()
    /// Nil until the server answers.
    let hasInfo = Atomic<Bool?>(value: nil)
    private let startTime = CFAbsoluteTimeGetCurrent()
    
    /// A price is kept for ten minutes; no answer (an error, a flood wait) is asked again after one.
    var isCurrent: Bool {
        let lifetime = self.hasInfo.with({ $0 }) == false ? 60.0 : 600.0
        return CFAbsoluteTimeGetCurrent() - self.startTime < lifetime
    }
}

private let collectiblePriceEntries = Atomic<[String: CollectiblePriceEntry]>(value: [:])

/// AlkuGram: the last purchase of a number or a username sold on Fragment, for the profile.
///
/// The profile's data is put together again on every change of its peer, and an answer changes one itself (it brings the
/// owner). So answers are kept and a question that is on its way is not sent again: without that an open profile asks in
/// a loop.
func alkuGramCollectiblePrice(context: AccountContext, subject: TelegramCollectibleItemInfo.Subject) -> Signal<TelegramCollectibleItemInfo?, NoError> {
    let key: String
    let request: Signal<TelegramCollectibleItemInfo?, NoError>
    switch subject {
    case let .username(username):
        key = "\(context.account.peerId.toInt64())/username/\(username.lowercased())"
        request = context.engine.peers.getCollectibleUsernameInfo(username: username)
    case let .phoneNumber(phoneNumber):
        key = "\(context.account.peerId.toInt64())/phone/\(phoneNumber)"
        request = context.engine.peers.getCollectiblePhoneNumberInfo(phoneNumber: phoneNumber)
    }
    
    var added: CollectiblePriceEntry?
    let entries = collectiblePriceEntries.modify { entries in
        if let entry = entries[key], entry.isCurrent {
            return entries
        }
        var entries = entries.filter { $0.value.isCurrent }
        let entry = CollectiblePriceEntry()
        entries[key] = entry
        added = entry
        return entries
    }
    guard let entry = entries[key] else {
        return .single(nil)
    }
    if let added {
        let hasInfo = added.hasInfo
        added.promise.set(request
        |> map { info -> TelegramCollectibleItemInfo? in
            let _ = hasInfo.swap(info != nil)
            return info
        })
    }
    return entry.promise.get()
    |> take(1)
}
