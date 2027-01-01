import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
import TelegramApi
import TelegramCore
import AccountContext

/// AlkuGram: runs a plugin's Telegram API call on the signed-in account.
/// The request is a JSON object whose `_` is the method, for example
/// `{"_": "messages.sendMessage", "peer": 12345, "message": "hi"}`. A peer field may be a dialog id,
/// `@username`, `"self"`, or a full input object. The result is JSON; longs that do not fit in 53 bits are strings.
///
/// Python plugins name chats by Bot API-style dialog ids (`-100…` for channels). JS plugins get the client's internal
/// ids (`PeerId.toInt64()`, as `chat.id`, `message.chatId`, `fromId`), so their calls pass `internalPeerIds`: a
/// positive number is then first read as an internal id, and a dialog id still works when no such peer is known.
enum AlkuGramApi {
    private static let lock = NSLock()
    private static var calls: [String: Disposable] = [:]

    static func store(_ key: String, _ disposable: Disposable) {
        self.lock.lock()
        let previous = self.calls.updateValue(disposable, forKey: key)
        self.lock.unlock()
        previous?.dispose()
    }

    static func cancel(_ key: String) {
        self.lock.lock()
        let disposable = self.calls.removeValue(forKey: key)
        self.lock.unlock()
        disposable?.dispose()
    }

    private static func finish(_ key: String) {
        self.cancel(key)
    }

    static func invoke(context: AccountContext?, key: String, request: Any, internalPeerIds: Bool = false, completion: @escaping (Any?, [String: Any]?) -> Void) -> Disposable {
        guard let context else {
            DispatchQueue.global(qos: .userInitiated).async {
                completion(nil, ["code": 400, "text": "NO_ACCOUNT"])
            }
            return EmptyDisposable
        }
        let slots = AlkuGramTL.peerSlots(request)
        let signal: Signal<(Any?, [String: Any]?), NoError> = self.resolvedPeers(slots, internalPeerIds: internalPeerIds, context: context)
        |> mapToSignal { outcome -> Signal<(Any?, [String: Any]?), NoError> in
            switch outcome {
            case let .failure(text):
                return .single((nil, ["code": 400, "text": text]))
            case let .success(resolved):
                do {
                    let prepared = try AlkuGramTL.applyingPeers(request, resolved: resolved)
                    let built = try AlkuGramTL.invokeBuffer(prepared)
                    return context.account.network.alkuGramRawRequest(name: built.name, body: built.buffer.makeData(), parse: { data -> AlkuGramBoxed? in
                        guard let value = AlkuGramTL.readResult(Buffer(data: data), kind: built.result) else {
                            return nil
                        }
                        return AlkuGramBoxed(value)
                    })
                    |> mapToSignal { (boxed: AlkuGramBoxed) -> Signal<(Any?, [String: Any]?), MTRpcError> in
                        let answer: (Any?, [String: Any]?) = (boxed.value, nil)
                        guard let applied = self.applyDeletedHistory(request: prepared, result: boxed.value, context: context) else {
                            return .single(answer)
                        }
                        return applied
                        |> map { _ -> (Any?, [String: Any]?) in
                            return answer
                        }
                        |> castError(MTRpcError.self)
                    }
                    |> `catch` { error -> Signal<(Any?, [String: Any]?), NoError> in
                        return .single((nil, ["code": Int(error.errorCode), "text": error.errorDescription ?? ""]))
                    }
                } catch let error as AlkuGramTL.Failure {
                    return .single((nil, ["code": 400, "text": error.text]))
                } catch {
                    return .single((nil, ["code": 400, "text": "BAD_REQUEST"]))
                }
            }
        }
        return signal.start(next: { result, error in
            completion(result, error)
            DispatchQueue.global(qos: .userInitiated).async {
                self.finish(key)
            }
        })
    }

    /// A finished `messages.deleteHistory` of a private chat, applied to this device. Nil for any other request, and
    /// while the server still has a part to delete (`offset`): the plugin repeats the call then.
    private static func applyDeletedHistory(request: Any, result: Any, context: AccountContext) -> Signal<Void, NoError>? {
        #if ALKUGRAM_APPSTORE
        return nil
        #else
        guard let request = AlkuGramTL.dictionary(request), request["_"] as? String == "messages.deleteHistory", let result = AlkuGramTL.dictionary(result) else {
            return nil
        }
        func integer(_ value: Any?) -> Int64? {
            return value.flatMap { AlkuGramTL.integer($0) }
        }
        guard let peer = request["peer"].flatMap({ AlkuGramTL.dictionary($0) }), peer["_"] as? String == "inputPeerUser", let userId = integer(peer["user_id"]) else {
            return nil
        }
        guard integer(request["min_date"]) == nil, integer(request["max_date"]) == nil, integer(result["offset"]) == 0, let pts = integer(result["pts"]), let ptsCount = integer(result["pts_count"]) else {
            return nil
        }
        let justClear = (request["just_clear"] as? NSNumber)?.boolValue ?? false
        let maxId = Int32(clamping: integer(request["max_id"]) ?? 0)
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
        return alkuGramApplyPluginDeletedHistory(account: context.account, peerId: peerId, maxId: maxId, justClear: justClear, pts: Int32(clamping: pts), ptsCount: Int32(clamping: ptsCount))
        #endif
    }

    private enum PeerOutcome {
        case success([String: Any])
        case failure(String)
    }

    /// The peers a number may name, most likely first: the internal id (JS only), then the Bot API-style dialog id.
    private static func candidatePeerIds(_ number: Int64, internalPeerIds: Bool) -> [PeerId] {
        var result: [PeerId] = []
        if internalPeerIds, number > 0 {
            // `PeerId.toInt64()`: bits 32–34 hold the namespace, the bits above them the id's high part.
            let value = UInt64(bitPattern: number)
            let namespace = Int32((value >> 32) & 0x7)
            let id = Int64(bitPattern: ((value >> 35) << 32) | (value & 0xffffffff))
            let candidate = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
            if candidate.namespace == Namespaces.Peer.CloudUser || candidate.namespace == Namespaces.Peer.CloudGroup || candidate.namespace == Namespaces.Peer.CloudChannel {
                result.append(candidate)
            }
        }
        if let dialogPeerId = AlkuGramPythonPlugins.peerId(dialogId: number), !result.contains(dialogPeerId) {
            result.append(dialogPeerId)
        }
        return result
    }

    private static func resolvedPeers(_ slots: [(kind: String, raw: Any)], internalPeerIds: Bool, context: AccountContext) -> Signal<PeerOutcome, NoError> {
        var ids: [PeerId] = []
        var names: [String] = []
        for slot in slots {
            if let text = slot.raw as? String {
                let normalized = text.hasPrefix("@") ? String(text.dropFirst()) : text
                if normalized.caseInsensitiveCompare("self") == .orderedSame || normalized == "me" {
                    continue
                }
                if AlkuGramTL.integer(text) == nil, !normalized.isEmpty {
                    names.append(normalized)
                    continue
                }
            }
            if let number = AlkuGramTL.integer(slot.raw) {
                ids.append(contentsOf: self.candidatePeerIds(number, internalPeerIds: internalPeerIds))
            }
        }
        return context.account.postbox.transaction { transaction -> [PeerId: Peer] in
            var peers: [PeerId: Peer] = [:]
            for id in ids {
                if let peer = transaction.getPeer(id) {
                    peers[id] = peer
                }
            }
            return peers
        }
        |> mapToSignal { peers -> Signal<PeerOutcome, NoError> in
            return self.resolveNames(Array(Set(names)), context: context)
            |> map { named -> PeerOutcome in
                var resolved: [String: Any] = [:]
                for slot in slots {
                    let key = AlkuGramTL.peerKey(slot.kind, slot.raw)
                    if resolved[key] != nil {
                        continue
                    }
                    let wasName = slot.raw is String && AlkuGramTL.integer(slot.raw) == nil
                    guard let object = self.peerObject(slot.kind, raw: slot.raw, internalPeerIds: internalPeerIds, peers: peers, names: named, accountPeerId: context.account.peerId) else {
                        return .failure(wasName ? "USERNAME_NOT_FOUND" : "PEER_NOT_FOUND")
                    }
                    resolved[key] = object
                }
                return .success(resolved)
            }
        }
    }

    private static func resolveNames(_ names: [String], context: AccountContext) -> Signal<[String: Peer], NoError> {
        var signal: Signal<[String: Peer], NoError> = .single([:])
        for name in names {
            signal = signal
            |> mapToSignal { found -> Signal<[String: Peer], NoError> in
                return context.engine.peers.resolvePeerByName(name: name, referrer: nil)
                |> filter { result in
                    if case .result = result {
                        return true
                    }
                    return false
                }
                |> take(1)
                |> map { result -> [String: Peer] in
                    var found = found
                    if case let .result(.some(peer)) = result {
                        let raw = self.enginePeer(peer)
                        found[name] = raw
                        found["@" + name] = raw
                    }
                    return found
                }
            }
        }
        return signal
    }

    private static func enginePeer(_ peer: EnginePeer) -> Peer {
        switch peer {
        case let .user(user):
            return user
        case let .legacyGroup(group):
            return group
        case let .channel(channel):
            return channel
        case let .community(community):
            return community
        case let .secretChat(secretChat):
            return secretChat
        }
    }

    private static func peerObject(_ kind: String, raw: Any, internalPeerIds: Bool, peers: [PeerId: Peer], names: [String: Peer], accountPeerId: PeerId) -> [String: Any]? {
        if let text = raw as? String {
            let normalized = text.hasPrefix("@") ? String(text.dropFirst()) : text
            if normalized.caseInsensitiveCompare("self") == .orderedSame || normalized == "me" {
                return self.wrap(kind, peer: nil, selfPeer: true)
            }
            if let peer = names[text] ?? names[normalized] {
                return self.wrap(kind, peer: peer, selfPeer: peer.id == accountPeerId)
            }
        }
        if let number = AlkuGramTL.integer(raw) {
            for peerId in self.candidatePeerIds(number, internalPeerIds: internalPeerIds) {
                if peerId == accountPeerId, let object = self.wrap(kind, peer: nil, selfPeer: true) {
                    return object
                }
                if let peer = peers[peerId], let object = self.wrap(kind, peer: peer, selfPeer: false) {
                    return object
                }
            }
        }
        return nil
    }

    private static func wrap(_ kind: String, peer: Peer?, selfPeer: Bool) -> [String: Any]? {
        if selfPeer {
            switch kind {
            case "InputUser":
                return ["_": "inputUserSelf"]
            case "InputPeer":
                return ["_": "inputPeerSelf"]
            case "InputDialogPeer":
                return ["_": "inputDialogPeer", "peer": ["_": "inputPeerSelf"]]
            case "InputNotifyPeer":
                return ["_": "inputNotifyPeer", "peer": ["_": "inputPeerSelf"]]
            default:
                break
            }
        }
        guard let peer else {
            return nil
        }
        switch kind {
        case "InputPeer":
            return self.inputPeer(peer)
        case "InputUser":
            return self.inputUser(peer)
        case "InputChannel":
            return self.inputChannel(peer)
        case "InputDialogPeer":
            guard let input = self.inputPeer(peer) else {
                return nil
            }
            return ["_": "inputDialogPeer", "peer": input]
        case "InputNotifyPeer":
            guard let input = self.inputPeer(peer) else {
                return nil
            }
            return ["_": "inputNotifyPeer", "peer": input]
        default:
            return nil
        }
    }

    private static func inputPeer(_ peer: Peer) -> [String: Any]? {
        if let user = peer as? TelegramUser, let hash = user.accessHash?.value {
            return ["_": "inputPeerUser", "user_id": String(user.id.id._internalGetInt64Value()), "access_hash": String(hash)]
        }
        if peer is TelegramGroup {
            return ["_": "inputPeerChat", "chat_id": String(peer.id.id._internalGetInt64Value())]
        }
        if let channel = peer as? TelegramChannel, let hash = channel.accessHash?.value {
            return ["_": "inputPeerChannel", "channel_id": String(channel.id.id._internalGetInt64Value()), "access_hash": String(hash)]
        }
        if let community = peer as? TelegramCommunity, let hash = community.accessHash?.value {
            return ["_": "inputPeerChannel", "channel_id": String(community.id.id._internalGetInt64Value()), "access_hash": String(hash)]
        }
        return nil
    }

    private static func inputUser(_ peer: Peer) -> [String: Any]? {
        guard let user = peer as? TelegramUser, let hash = user.accessHash?.value else {
            return nil
        }
        return ["_": "inputUser", "user_id": String(user.id.id._internalGetInt64Value()), "access_hash": String(hash)]
    }

    private static func inputChannel(_ peer: Peer) -> [String: Any]? {
        if let channel = peer as? TelegramChannel, let hash = channel.accessHash?.value {
            return ["_": "inputChannel", "channel_id": String(channel.id.id._internalGetInt64Value()), "access_hash": String(hash)]
        }
        if let community = peer as? TelegramCommunity, let hash = community.accessHash?.value {
            return ["_": "inputChannel", "channel_id": String(community.id.id._internalGetInt64Value()), "access_hash": String(hash)]
        }
        return nil
    }
}

private final class AlkuGramBoxed {
    let value: Any
    init(_ value: Any) {
        self.value = value
    }
}
