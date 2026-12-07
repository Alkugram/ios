import Foundation
import SwiftSignalKit
import TelegramCore
import LocalAuthentication

/// AlkuGram: per-chat privacy rules, stored on this device only (UserDefaults).
public struct AlkuGramChatRule: OptionSet, Hashable {
    public var rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    /// Opening the chat asks for Face ID / the device passcode.
    public static let locked = AlkuGramChatRule(rawValue: 1 << 0)
    /// The chat is removed from the chat list; it's reachable from "Hidden Chats".
    public static let hidden = AlkuGramChatRule(rawValue: 1 << 1)
    /// Reading the chat doesn't send read receipts (spy mode for this chat only).
    public static let noRead = AlkuGramChatRule(rawValue: 1 << 2)
    /// "typing…" and other activity isn't sent to this chat.
    public static let noTyping = AlkuGramChatRule(rawValue: 1 << 3)
}

public final class AlkuGramChatRules {
    public static let shared = AlkuGramChatRules()

    private static let chatsKey = "alkugram.chatRules"
    private static let foldersKey = "alkugram.lockedFolders"

    private let rulesValue: Atomic<[Int64: AlkuGramChatRule]>
    private let lockedFoldersValue: Atomic<Set<Int32>>
    private let rulesPromise: ValuePromise<[Int64: AlkuGramChatRule]>
    private let lockedFoldersPromise: ValuePromise<Set<Int32>>

    /// Chats and folders unlocked during this app session (cleared when the app goes to the background).
    /// When each chat / folder was unlocked (seconds since 1970), for this app session.
    private let unlockedValue = Atomic<[Int64: Double]>(value: [:])
    private let unlockedFoldersValue = Atomic<[Int32: Double]>(value: [:])

    private static let lockIntervalKey = "alkugram.chatLockInterval"
    /// How long an unlock lasts: -1 — until the app leaves the foreground, 0 — every time the chat opens,
    /// otherwise seconds.
    public var lockInterval: Int {
        get {
            if UserDefaults.standard.object(forKey: AlkuGramChatRules.lockIntervalKey) == nil {
                return -1
            }
            return UserDefaults.standard.integer(forKey: AlkuGramChatRules.lockIntervalKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AlkuGramChatRules.lockIntervalKey)
        }
    }

    private func unlockStillValid(_ time: Double?) -> Bool {
        guard let time else {
            return false
        }
        let elapsed = Date().timeIntervalSince1970 - time
        switch self.lockInterval {
        case -1:
            return true
        case 0:
            // "Every time": a short grace so the screen that was just unlocked can open.
            return elapsed < 3.0
        case let seconds:
            return elapsed < Double(seconds)
        }
    }

    private init() {
        var rules: [Int64: AlkuGramChatRule] = [:]
        if let stored = UserDefaults.standard.dictionary(forKey: AlkuGramChatRules.chatsKey) as? [String: NSNumber] {
            for (key, value) in stored {
                if let id = Int64(key) {
                    rules[id] = AlkuGramChatRule(rawValue: value.int32Value)
                }
            }
        }
        let folders = Set((UserDefaults.standard.array(forKey: AlkuGramChatRules.foldersKey) as? [NSNumber] ?? []).map(\.int32Value))
        self.rulesValue = Atomic(value: rules)
        self.lockedFoldersValue = Atomic(value: folders)
        self.rulesPromise = ValuePromise(rules, ignoreRepeated: true)
        self.lockedFoldersPromise = ValuePromise(folders, ignoreRepeated: true)
    }

    public var rules: Signal<[Int64: AlkuGramChatRule], NoError> {
        return self.rulesPromise.get()
    }

    public var lockedFolders: Signal<Set<Int32>, NoError> {
        return self.lockedFoldersPromise.get()
    }

    public func rule(_ peerId: EnginePeer.Id) -> AlkuGramChatRule {
        return self.rulesValue.with { $0[peerId.toInt64()] } ?? []
    }

    public func has(_ rule: AlkuGramChatRule, _ peerId: EnginePeer.Id) -> Bool {
        return self.rule(peerId).contains(rule)
    }

    public func peerIds(with rule: AlkuGramChatRule) -> [EnginePeer.Id] {
        return self.rulesValue.with { rules in
            return rules.filter { $0.value.contains(rule) }.map { EnginePeer.Id($0.key) }
        }
    }

    public func set(_ rule: AlkuGramChatRule, _ enabled: Bool, peerId: EnginePeer.Id) {
        let updated = self.rulesValue.modify { rules in
            var rules = rules
            var value = rules[peerId.toInt64()] ?? []
            if enabled {
                value.insert(rule)
            } else {
                value.remove(rule)
            }
            rules[peerId.toInt64()] = value.isEmpty ? nil : value
            return rules
        }
        var stored: [String: NSNumber] = [:]
        for (key, value) in updated {
            stored["\(key)"] = NSNumber(value: value.rawValue)
        }
        UserDefaults.standard.set(stored, forKey: AlkuGramChatRules.chatsKey)
        self.rulesPromise.set(updated)
    }

    public func isFolderLocked(_ id: Int32) -> Bool {
        return self.lockedFoldersValue.with { $0.contains(id) }
    }

    public func setFolderLocked(_ id: Int32, _ locked: Bool) {
        let updated = self.lockedFoldersValue.modify { folders in
            var folders = folders
            if locked {
                folders.insert(id)
            } else {
                folders.remove(id)
            }
            return folders
        }
        UserDefaults.standard.set(updated.map { NSNumber(value: $0) }, forKey: AlkuGramChatRules.foldersKey)
        self.lockedFoldersPromise.set(updated)
    }

    public func isUnlocked(_ peerId: EnginePeer.Id) -> Bool {
        let time = self.unlockedValue.with { $0[peerId.toInt64()] }
        return self.unlockStillValid(time)
    }

    public func markUnlocked(_ peerId: EnginePeer.Id) {
        let now = Date().timeIntervalSince1970
        let _ = self.unlockedValue.modify { value in
            var value = value
            value[peerId.toInt64()] = now
            return value
        }
    }

    public func isFolderUnlocked(_ id: Int32) -> Bool {
        let time = self.unlockedFoldersValue.with { $0[id] }
        return self.unlockStillValid(time)
    }

    public func markFolderUnlocked(_ id: Int32) {
        let now = Date().timeIntervalSince1970
        let _ = self.unlockedFoldersValue.modify { value in
            var value = value
            value[id] = now
            return value
        }
    }

    /// Locked chats and folders lock again once the app leaves the foreground.
    public func lockAll() {
        // Timed unlocks keep their timer; "until the app is closed" ends here.
        if self.lockInterval == -1 || self.lockInterval == 0 {
            let _ = self.unlockedValue.swap([:])
            let _ = self.unlockedFoldersValue.swap([:])
        }
        self.lockGenerationPromise.set(self.lockGenerationValue.modify { $0 + 1 })
    }

    private let lockGenerationValue = Atomic<Int>(value: 0)
    private let lockGenerationPromise = ValuePromise<Int>(0, ignoreRepeated: true)
    /// Changes every time everything locks again, so open screens can cover themselves.
    public var lockGeneration: Signal<Int, NoError> {
        return self.lockGenerationPromise.get()
    }
}


/// Face ID / Touch ID with the device passcode as a fallback. `completion` runs on the main queue.
public func alkuGramAuthenticate(reason: String, completion: @escaping (Bool) -> Void) {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
        // No passcode set on the device: nothing to check against.
        DispatchQueue.main.async {
            completion(true)
        }
        return
    }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
        DispatchQueue.main.async {
            completion(success)
        }
    }
}

private let alkuGramEditHistoryToggledValue = Atomic<Set<EngineMessage.Id>>(value: Set())

/// AlkuGram: messages where the edit history is shown in the other format (smart ↔ all versions) by the
/// side button. Kept for the app session only.
public func alkuGramEditHistoryToggled(_ id: EngineMessage.Id) -> Bool {
    return alkuGramEditHistoryToggledValue.with { $0.contains(id) }
}

public func alkuGramToggleEditHistory(_ id: EngineMessage.Id) {
    let _ = alkuGramEditHistoryToggledValue.modify { ids in
        var ids = ids
        if ids.contains(id) {
            ids.remove(id)
        } else {
            ids.insert(id)
        }
        return ids
    }
}

/// Smart (word diff) or all versions for this message right now.
public func alkuGramEditHistoryIsSmart(_ id: EngineMessage.Id, settings: AlkuGramSettings) -> Bool {
    return settings.smartEditHistory != alkuGramEditHistoryToggled(id)
}
