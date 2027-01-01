import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import Display
import AccountContext
import UndoUI
import TelegramUIPreferences
import AlkuGramFestive
import CryptoKit

/// AlkuGram: exteraGram-style `.plugin` files (Python), run by `AlkuGramPythonRuntime`. Each plugin is a module
/// `plugin_<id>` in one interpreter; the shared host module keeps the registered hooks, menu items and settings.
/// `AlkuGramPluginManager` owns the files and the enabled list and calls in here for `py-` plugins.
final class AlkuGramPythonPlugins {
    static let shared = AlkuGramPythonPlugins()

    weak var accountContext: AccountContext?

    private let runtime = AlkuGramPythonRuntime.shared
    /// Guarded by the runtime's queue.
    private var errors: [String: String] = [:]
    private var loadedIds = Set<String>()
    private var hasSendHooks = false
    private var hasPhotoHooksValue = false

    private let settingsKeyPrefix = "alkugram.plugins.storage."
    /// Which plugin turned each `alkugram_ui` effect on ("festive", "particles", "filter", "options"); runtime queue
    /// only. Unloading that plugin turns the effect off.
    private var uiOwners: [String: String] = [:]
    /// A plugin's send hook runs while the user waits for the message to go out.
    private let sendHookTimeoutMs: Int64 = 2000
    private let defaultTimeoutMs: Int64 = 5000

    private init() {
        self.runtime.logHandler = { text in
            Logger.shared.log("AlkuGramPython", text)
        }
        self.runtime.appHandler = { [weak self] command, payload in
            return self?.handle(command: command, payload: payload)
        }
    }

    /// JS plugins (`AlkuGram.ui.setFestive` and friends) drive the same native effects through the same commands, so
    /// one owner table covers both: unloading the JS plugin (`plugin_unloaded`) turns its effects off too.
    func handleFromJS(command: String, request: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: request), let payload = String(data: data, encoding: .utf8) else {
            return
        }
        self.runtime.queue.async {
            _ = self.handle(command: command, payload: payload)
        }
    }

    func error(id: String) -> String? {
        return self.runtime.queue.sync { self.errors[id] }
    }

    func reload(id: String, source: String?, completion: @escaping () -> Void) {
        self.runtime.queue.async {
            self.runtime.ensureInitialized()
            if self.loadedIds.contains(id) {
                _ = self.runtime.call("unload_plugin", payload: id, timeoutMs: self.defaultTimeoutMs)
                self.loadedIds.remove(id)
            }
            self.errors.removeValue(forKey: id)
            if let initializationError = self.runtime.initializationError {
                self.errors[id] = initializationError
            } else if let source {
                let module = "plugin_" + id.replacingOccurrences(of: "-", with: "_")
                if let error = self.runtime.exec(module: module, source: AlkuGramPythonSources.prepare(source), timeoutMs: self.defaultTimeoutMs) {
                    self.errors[id] = self.explain(error, source: source)
                } else {
                    switch self.runtime.call("load_plugin", payload: alkuGramJSONString(["id": id, "module": module]), timeoutMs: self.defaultTimeoutMs) {
                    case .success:
                        self.loadedIds.insert(id)
                    case let .failure(error):
                        self.errors[id] = self.explain(error.text, source: source)
                        _ = self.runtime.call("unload_plugin", payload: id, timeoutMs: self.defaultTimeoutMs)
                    }
                }
            }
            if case let .success(value) = self.runtime.call("has_send_hooks", payload: "", timeoutMs: 1000) {
                self.hasSendHooks = !value.isEmpty
            }
            if case let .success(value) = self.runtime.call("has_photo_hooks", payload: "", timeoutMs: 1000) {
                self.hasPhotoHooksValue = !value.isEmpty
            }
            if let error = self.errors[id] {
                Logger.shared.log("AlkuGramPython", "\(id): \(error)")
            }
            DispatchQueue.main.async(execute: completion)
        }
    }

    /// Keeps the last lines of a traceback and names Android-only imports, which can't work on iOS.
    private func explain(_ error: String, source: String) -> String {
        let lines = error.split(separator: "\n").map(String.init)
        // A plugin built on Android views and hooks fails somewhere in its Android-only code (a nested Java
        // proxy class, a missing hook), and that failure says nothing useful; name the real reason.
        if let usage = AlkuGramPythonPlugins.androidUsage(source) {
            return alkuL("Плагин использует Android-API (\(usage)), на iPhone он не работает.", "The plugin uses an Android API (\(usage)) that doesn't exist on iPhone.", "该插件使用了 iPhone 上不存在的 Android API（\(usage)）。", "يستخدم المكوّن الإضافي واجهة Android API (\(usage)) غير الموجودة على iPhone.")
        }
        if let importLine = lines.last(where: { $0.hasPrefix("ImportError") }) {
            for prefix in AlkuGramPythonSources.androidOnlyPrefixes where importLine.contains("'\(prefix)") {
                return alkuL("Плагин использует Android-API (\(prefix)), на iPhone он не работает.", "The plugin uses an Android API (\(prefix)) that doesn't exist on iPhone.", "该插件使用了 iPhone 上不存在的 Android API（\(prefix)）。", "يستخدم المكوّن الإضافي واجهة Android API (\(prefix)) غير الموجودة على iPhone.")
            }
        }
        if lines.contains(where: { $0.contains("finally clause is not supported") }) {
            return alkuL("В плагине есть try/finally, его интерпретатор AlkuGram пока не поддерживает.", "The plugin uses try/finally, which AlkuGram's interpreter doesn't support yet.", "该插件使用了 try/finally，AlkuGram 的解释器尚不支持。", "يستخدم المكوّن الإضافي try/finally، وهو ما لا يدعمه مفسّر AlkuGram بعد.")
        }
        return lines.suffix(3).joined(separator: "\n")
    }

    /// The first Android-only module or Java bridge a plugin imports, if any.
    static func androidUsage(_ source: String) -> String? {
        for line in source.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("from ") || trimmed.hasPrefix("import ") else {
                continue
            }
            let module = trimmed.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            if module == "android" || module.hasPrefix("android.") || module.hasPrefix("androidx") || module == "hook_utils" || module.hasPrefix("com.exteragram") || module.hasPrefix("org.telegram.ui") || module.hasPrefix("org.telegram.messenger") {
                return module
            }
            if module == "java", trimmed.contains("jclass") || trimmed.contains("dynamic_proxy") {
                return "java"
            }
        }
        return nil
    }

    // MARK: - Hooks

    /// Returns nil when a plugin cancels sending. Called on the main queue.
    /// Runs the Python send hooks. Returns nil when a hook cancelled the send. `entities` in the result is non-nil
    /// only when a hook set them (offsets in UTF-16 units into the returned text).
    func processOutgoing(text: String, entities: [MessageTextEntity], peerValue: Int64, replyMessage: Message? = nil) -> (text: String, entities: [MessageTextEntity]?)? {
        let hasHooks = self.runtime.queue.sync { self.hasSendHooks }
        guard hasHooks else {
            return (text, nil)
        }
        var request: [String: Any] = ["account": 0, "peer": AlkuGramPythonPlugins.dialogId(PeerId(peerValue)), "text": text]
        if let replyMessage {
            request["reply"] = AlkuGramPythonPlugins.messageObject(replyMessage)
        }
        let entityObjects = entities.compactMap(AlkuGramPythonPlugins.entityObject)
        if !entityObjects.isEmpty {
            request["entities"] = entityObjects
        }
        let payload = alkuGramJSONString(request)
        let result = self.runtime.queue.sync { self.runtime.call("on_send", payload: payload, timeoutMs: self.sendHookTimeoutMs) }
        guard case let .success(value) = result, let reply = alkuGramJSONObject(value) else {
            return (text, nil)
        }
        if reply["action"] as? String == "cancel" {
            return nil
        }
        if reply["keep_reply"] as? Bool == true {
            AlkuGramPluginManager.shared.requestKeepReplyOnce(chatId: peerValue)
        }
        let updatedText = reply["text"] as? String ?? text
        var updatedEntities: [MessageTextEntity]?
        if let items = reply["entities"] as? [Any] {
            let length = (updatedText as NSString).length
            updatedEntities = items.compactMap { item in
                (item as? [String: Any]).flatMap { AlkuGramPythonPlugins.textEntity($0, textLength: length) }
            }
        }
        return (updatedText, updatedEntities)
    }

    var hasPhotoHooks: Bool {
        return self.runtime.queue.sync { self.hasPhotoHooksValue }
    }

    /// Runs the Python photo hooks. They choose edits, which are made natively; the pixels don't go into Python.
    /// Not on the main queue.
    func processOutgoingPhoto(_ photo: AlkuGramHookPhoto, peerValue: Int64) -> AlkuGramPhotoHookOutcome {
        guard self.hasPhotoHooks else {
            return .send(photo)
        }
        let payload = alkuGramJSONString([
            "account": 0,
            "peer": AlkuGramPythonPlugins.dialogId(PeerId(peerValue)),
            "caption": photo.caption,
            "width": Int(photo.image.size.width),
            "height": Int(photo.image.size.height),
            "index": photo.index,
            "count": photo.count
        ] as [String: Any])
        let value: String
        switch self.runtime.queue.sync(execute: { self.runtime.call("on_send_photo", payload: payload, timeoutMs: self.defaultTimeoutMs) }) {
        case let .success(result):
            value = result
        case let .failure(error):
            return .failure(error.text.split(separator: "\n").last.map(String.init) ?? error.text)
        }
        guard let reply = alkuGramJSONObject(value) else {
            return .send(photo)
        }
        let plugin = reply["plugin"] as? String ?? ""
        switch reply["action"] as? String {
        case "cancel":
            return .cancel
        case "error":
            return .failure("\(plugin): \(reply["error"] as? String ?? "")")
        case "modify":
            var photo = photo
            photo.caption = reply["caption"] as? String ?? photo.caption
            return AlkuGramPluginManager.applyPhotoEdits(reply["edits"] as? [Any], to: photo, pluginName: plugin)
        default:
            return .send(photo)
        }
    }

    private static func int64Value(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber {
            return number.int64Value
        }
        if let string = value as? String {
            return Int64(string)
        }
        return nil
    }

    /// A message entity as the TL JSON object plugins see (`messageEntityBold` and so on).
    static func entityObject(_ entity: MessageTextEntity) -> [String: Any]? {
        var object: [String: Any] = ["offset": entity.range.lowerBound, "length": entity.range.count]
        switch entity.type {
        case .Mention:
            object["_"] = "messageEntityMention"
        case .Hashtag:
            object["_"] = "messageEntityHashtag"
        case .BotCommand:
            object["_"] = "messageEntityBotCommand"
        case .Url:
            object["_"] = "messageEntityUrl"
        case .Email:
            object["_"] = "messageEntityEmail"
        case .Bold:
            object["_"] = "messageEntityBold"
        case .Italic:
            object["_"] = "messageEntityItalic"
        case .Code:
            object["_"] = "messageEntityCode"
        case let .Pre(language):
            object["_"] = "messageEntityPre"
            object["language"] = language ?? ""
        case let .TextUrl(url):
            object["_"] = "messageEntityTextUrl"
            object["url"] = url
        case let .TextMention(peerId):
            object["_"] = "messageEntityMentionName"
            object["user_id"] = String(peerId.id._internalGetInt64Value())
        case .PhoneNumber:
            object["_"] = "messageEntityPhone"
        case .Strikethrough:
            object["_"] = "messageEntityStrike"
        case let .BlockQuote(isCollapsed):
            object["_"] = "messageEntityBlockquote"
            object["collapsed"] = isCollapsed
        case .Underline:
            object["_"] = "messageEntityUnderline"
        case .BankCard:
            object["_"] = "messageEntityBankCard"
        case .Spoiler:
            object["_"] = "messageEntitySpoiler"
        case let .CustomEmoji(_, fileId):
            object["_"] = "messageEntityCustomEmoji"
            object["document_id"] = String(fileId)
        case .Unknown, .TonAddress, .FormattedDate, .Custom:
            return nil
        }
        return object
    }

    /// A TL JSON message entity from a plugin, clamped to the text; nil for kinds that cannot be sent.
    static func textEntity(_ object: [String: Any], textLength: Int) -> MessageTextEntity? {
        guard var name = object["_"] as? String, let offset = int64Value(object["offset"]), let length = int64Value(object["length"]) else {
            return nil
        }
        if name.hasPrefix("TL_") {
            name = String(name.dropFirst(3))
        }
        if name == "inputMessageEntityMentionName" {
            name = "messageEntityMentionName"
        }
        let lower = max(0, min(Int(offset), textLength))
        let upper = max(lower, min(Int(offset) + Int(length), textLength))
        guard upper > lower else {
            return nil
        }
        let type: MessageTextEntityType
        switch name {
        case "messageEntityMention":
            type = .Mention
        case "messageEntityHashtag":
            type = .Hashtag
        case "messageEntityBotCommand":
            type = .BotCommand
        case "messageEntityUrl":
            type = .Url
        case "messageEntityEmail":
            type = .Email
        case "messageEntityBold":
            type = .Bold
        case "messageEntityItalic":
            type = .Italic
        case "messageEntityCode":
            type = .Code
        case "messageEntityPre":
            let language = object["language"] as? String
            type = .Pre(language: (language?.isEmpty ?? true) ? nil : language)
        case "messageEntityTextUrl":
            guard let url = object["url"] as? String, !url.isEmpty else {
                return nil
            }
            type = .TextUrl(url: url)
        case "messageEntityMentionName":
            let userValue = (object["user_id"] as? [String: Any]).flatMap { int64Value($0["user_id"]) } ?? int64Value(object["user_id"])
            guard let userId = userValue, userId > 0 else {
                return nil
            }
            type = .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId)))
        case "messageEntityPhone":
            type = .PhoneNumber
        case "messageEntityStrike":
            type = .Strikethrough
        case "messageEntityBlockquote":
            type = .BlockQuote(isCollapsed: object["collapsed"] as? Bool ?? false)
        case "messageEntityUnderline":
            type = .Underline
        case "messageEntityBankCard":
            type = .BankCard
        case "messageEntitySpoiler":
            type = .Spoiler
        case "messageEntityCustomEmoji":
            guard let fileId = int64Value(object["document_id"]) else {
                return nil
            }
            type = .CustomEmoji(stickerPack: nil, fileId: fileId)
        default:
            return nil
        }
        return MessageTextEntity(range: lower ..< upper, type: type)
    }

    func messageActions() -> [(title: String, run: (Message) -> Void)] {
        let result = self.runtime.queue.sync { () -> String? in
            guard !self.loadedIds.isEmpty, case let .success(value) = self.runtime.call("menu_items", payload: "MESSAGE_CONTEXT_MENU", timeoutMs: 1000) else {
                return nil
            }
            return value
        }
        guard let result, let items = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [[String: Any]] else {
            return []
        }
        return items.compactMap { item in
            guard let id = item["id"] as? String, let text = item["text"] as? String else {
                return nil
            }
            return (text, { [weak self] message in
                guard let self else {
                    return
                }
                let payload = alkuGramJSONString(["id": id, "message": AlkuGramPythonPlugins.messageObject(message)])
                self.runtime.queue.async {
                    _ = self.runtime.call("menu_click", payload: payload, timeoutMs: self.defaultTimeoutMs)
                }
            })
        }
    }

    // MARK: - Settings pages

    func settingsRows(id: String) -> [[String: Any]] {
        let result = self.runtime.queue.sync { () -> String? in
            guard self.loadedIds.contains(id), case let .success(value) = self.runtime.call("settings", payload: id, timeoutMs: self.defaultTimeoutMs) else {
                return nil
            }
            return value
        }
        return result.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [[String: Any]] } ?? []
    }

    func setSetting(id: String, key: String, value: Any) {
        let payload = alkuGramJSONString(["id": id, "key": key, "value": value])
        self.runtime.queue.async {
            _ = self.runtime.call("settings_set", payload: payload, timeoutMs: self.defaultTimeoutMs)
        }
    }

    func clickSetting(id: String, index: Int) {
        let payload = alkuGramJSONString(["id": id, "index": index])
        self.runtime.queue.async {
            _ = self.runtime.call("settings_click", payload: payload, timeoutMs: self.defaultTimeoutMs)
        }
    }

    // MARK: - Commands from Python (on the runtime queue)

    private func setUIOwner(_ feature: String, _ owner: String?) {
        if let owner {
            self.uiOwners[feature] = owner
        } else {
            self.uiOwners.removeValue(forKey: feature)
        }
    }

    private func handle(command: String, payload: String) -> String? {
        let request = alkuGramJSONObject(payload) ?? [:]
        switch command {
        case "log":
            let id = request["id"] as? String ?? ""
            Logger.shared.log("AlkuGramPython", "\(id) [\(request["level"] as? String ?? "info")]: \(request["text"] as? String ?? "")")
            return nil
        case "festive":
            // alkugram_ui.set_festive / clear_festive: the NewYear Interface drawing is native (AlkuGramFestive).
            let values = request["values"] as? [String: Any] ?? [:]
            let enabled = request["enabled"] as? Bool ?? false
            self.setUIOwner("festive", enabled ? request["owner"] as? String : nil)
            DispatchQueue.main.async {
                AlkuGramFestive.settings = alkuGramFestiveSettings(enabled: enabled, values: values)
            }
            return nil
        case "ui_particles":
            let enabled = request["enabled"] as? Bool ?? false
            let values = request["values"] as? [String: Any] ?? [:]
            self.setUIOwner("particles", enabled ? request["owner"] as? String : nil)
            DispatchQueue.main.async {
                AlkuGramFestive.particles = alkuGramParticleSettings(enabled: enabled, values: values)
            }
            return nil
        case "ui_filter":
            let enabled = request["enabled"] as? Bool ?? false
            let values = request["values"] as? [String: Any] ?? [:]
            self.setUIOwner("filter", enabled ? request["owner"] as? String : nil)
            DispatchQueue.main.async {
                AlkuGramFestive.screenFilter = enabled ? alkuGramScreenFilter(values: values) : AlkuGramScreenFilter()
            }
            return nil
        case "ui_flow":
            // alkugram_ui.set_flow / clear_flow: a flowing gradient over the whole interface.
            let enabled = request["enabled"] as? Bool ?? false
            let values = request["values"] as? [String: Any] ?? [:]
            self.setUIOwner("flow", enabled ? request["owner"] as? String : nil)
            DispatchQueue.main.async {
                AlkuGramFestive.flow = enabled ? alkuGramFlowSettings(values: values) : AlkuGramFlowSettings()
            }
            return nil
        case "ui_options":
            let values = request["values"] as? [String: Any] ?? [:]
            let allowed = Set(AlkuGramSettingsStore.pluginOverridableKeys)
            let filtered = values.filter { allowed.contains($0.key) }
            self.setUIOwner("options", filtered.isEmpty ? nil : request["owner"] as? String)
            DispatchQueue.main.async {
                AlkuGramSettingsStore.shared.setPluginOverrides(filtered)
            }
            return nil
        case "keep_alive":
            // alkugram_ui.keep_alive: keeps the app running in the background (silent audio) while the plugin asks.
            guard let owner = request["owner"] as? String, !owner.isEmpty else {
                return nil
            }
            let enabled = request["enabled"] as? Bool ?? false
            let always = request["always"] as? Bool ?? false
            let limit = (request["limit_minutes"] as? NSNumber)?.intValue ?? 0
            AlkuGramBackgroundKeepAlive.shared.setPluginRequest(owner: owner, request: enabled ? AlkuGramBackgroundKeepAlive.PluginRequest(always: always, limitMinutes: max(0, limit)) : nil)
            return nil
        case "plugin_unloaded":
            // The look a plugin turned on goes away with it, even if its on_plugin_unload doesn't undo it.
            if let id = request["id"] as? String {
                AlkuGramBackgroundKeepAlive.shared.setPluginRequest(owner: id, request: nil)
                DispatchQueue.main.async {
                    AlkuGramPluginMusic.shared.removeAll(owner: id)
                }
                for (feature, owner) in self.uiOwners where owner == id {
                    self.uiOwners.removeValue(forKey: feature)
                    DispatchQueue.main.async {
                        switch feature {
                        case "festive":
                            AlkuGramFestive.settings = alkuGramFestiveSettings(enabled: false, values: [:])
                        case "particles":
                            AlkuGramFestive.particles = AlkuGramParticleSettings()
                        case "filter":
                            AlkuGramFestive.screenFilter = AlkuGramScreenFilter()
                        case "flow":
                            AlkuGramFestive.flow = AlkuGramFlowSettings()
                        case "options":
                            AlkuGramSettingsStore.shared.setPluginOverrides([:])
                        default:
                            break
                        }
                    }
                }
            }
            return nil
        case "hash":
            // hashlib: the digest of the bytes, as lowercase hex.
            let bytes = (request["bytes"] as? [NSNumber] ?? []).map { UInt8(truncatingIfNeeded: $0.intValue) }
            let data = Data(bytes)
            switch (request["algorithm"] as? String ?? "").lowercased() {
            case "md5":
                return Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
            case "sha1":
                return Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
            case "sha256":
                return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            case "sha512":
                return SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
            default:
                return ""
            }
        case "toast":
            let text = request["text"] as? String ?? ""
            DispatchQueue.main.async { [weak self] in
                self?.showToast(text)
            }
            return nil
        case "copy":
            let text = request["text"] as? String ?? ""
            DispatchQueue.main.async {
                UIPasteboard.general.string = text
            }
            return nil
        case "send":
            guard let peer = (request["peer"] as? NSNumber)?.int64Value, let text = request["text"] as? String, !text.isEmpty else {
                return nil
            }
            let reply = (request["reply"] as? NSNumber)?.int32Value
            DispatchQueue.main.async { [weak self] in
                self?.send(dialogId: peer, text: text, replyToId: reply)
            }
            return nil
        case "keep_reply":
            if let dialog = (request["peer"] as? NSNumber)?.int64Value, let peerId = AlkuGramPythonPlugins.peerId(dialogId: dialog) {
                let enabled = request["enabled"] as? Bool ?? true
                DispatchQueue.main.async {
                    AlkuGramPluginManager.shared.setKeepReply(chatId: peerId.toInt64(), enabled: enabled)
                }
            }
            return nil
        case "settings_load":
            let id = request["id"] as? String ?? ""
            let values = UserDefaults.standard.dictionary(forKey: self.settingsKeyPrefix + id) ?? [:]
            return alkuGramJSONString(values)
        case "settings_save":
            let id = request["id"] as? String ?? ""
            if let values = request["values"] as? [String: Any] {
                UserDefaults.standard.set(values, forKey: self.settingsKeyPrefix + id)
            }
            return nil
        case "api":
            let token = (request["token"] as? NSNumber)?.intValue ?? 0
            let body = request["request"] ?? ([String: Any]() as Any)
            let key = "py-\(token)"
            let holder = MetaDisposable()
            AlkuGramApi.store(key, holder)
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    holder.dispose()
                    return
                }
                holder.set(AlkuGramApi.invoke(context: self.accountContext, key: key, request: body, completion: { [weak self] result, error in
                    guard let self else {
                        return
                    }
                    var payload: [String: Any] = ["token": token]
                    if let error {
                        payload["error"] = error
                    } else {
                        payload["result"] = result ?? NSNull()
                    }
                    let text = alkuGramJSONString(payload)
                    self.runtime.queue.async {
                        _ = self.runtime.call("api_result", payload: text, timeoutMs: 20000)
                    }
                }))
            }
            return nil
        case "tl_info":
            return AlkuGramTL.androidClassInfo(request["java"] as? String ?? "").map(alkuGramJSONString)
        case "peer_info":
            return self.peerInfo(request).map(alkuGramJSONString)
        case "api_cancel":
            let token = (request["token"] as? NSNumber)?.intValue ?? 0
            AlkuGramApi.cancel("py-\(token)")
            return nil
        case "schedule":
            guard let token = request["token"] as? Int else {
                return nil
            }
            let delay = max(0, request["delay"] as? Int ?? 0)
            self.runtime.queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                _ = self.runtime.call("run_scheduled", payload: "\(token)", timeoutMs: 20000)
            }
            return nil
        case let command where command.hasPrefix("player."):
            // alkugram_player: the music player API, shared with JavaScript plugins.
            return AlkuGramPluginMusic.shared.handle(owner: request["owner"] as? String ?? "", command: command, request: request)
        default:
            Logger.shared.log("AlkuGramPython", "unknown command \(command)")
            return nil
        }
    }

    // MARK: - Android-style peer records for `MessagesController` / `UserConfig`

    /// Reads a user, basic group or channel from the local database, shaped like the Android `TLRPC` object a
    /// plugin expects (`access_hash`, `creator`, `admin_rights`, `megagroup`, …). Called on the runtime queue.
    private func peerInfo(_ request: [String: Any]) -> [String: Any]? {
        guard let context = self.accountContext else {
            return nil
        }
        let accountPeerId = context.account.peerId
        let semaphore = DispatchSemaphore(value: 0)
        var result: [String: Any]?
        let _ = context.account.postbox.transaction { transaction -> Void in
            defer {
                semaphore.signal()
            }
            var peer: Peer?
            if request["self"] as? Bool == true {
                peer = transaction.getPeer(accountPeerId)
            } else if let user = (request["user"] as? NSNumber)?.int64Value {
                peer = transaction.getPeer(PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(user)))
            } else if let chat = (request["chat"] as? NSNumber)?.int64Value {
                let id = PeerId.Id._internalFromInt64Value(chat)
                peer = transaction.getPeer(PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)) ?? transaction.getPeer(PeerId(namespace: Namespaces.Peer.CloudGroup, id: id))
            } else if let dialog = (request["dialog"] as? NSNumber)?.int64Value, let peerId = AlkuGramPythonPlugins.peerId(dialogId: dialog) {
                peer = transaction.getPeer(peerId)
            } else if let username = (request["username"] as? String)?.lowercased(), !username.isEmpty {
                for contactId in transaction.getContactPeerIds() {
                    if let contact = transaction.getPeer(contactId), contact.addressName?.lowercased() == username {
                        peer = contact
                        break
                    }
                }
            }
            if let peer {
                result = AlkuGramPythonPlugins.androidPeerObject(peer, accountPeerId: accountPeerId)
            }
        }.start()
        _ = semaphore.wait(timeout: .now() + 2.0)
        return result
    }

    private static let adminRightNames: [(Int32, String)] = [(0, "change_info"), (1, "post_messages"), (2, "edit_messages"), (3, "delete_messages"), (4, "ban_users"), (5, "invite_users"), (7, "pin_messages"), (9, "add_admins"), (10, "anonymous"), (11, "manage_call"), (12, "other"), (13, "manage_topics"), (14, "post_stories"), (15, "edit_stories"), (16, "delete_stories"), (17, "manage_direct_messages")]
    private static let bannedRightNames: [(Int32, String)] = [(0, "view_messages"), (1, "send_messages"), (2, "send_media"), (3, "send_stickers"), (4, "send_gifs"), (5, "send_games"), (6, "send_inline"), (7, "embed_links"), (8, "send_polls"), (10, "change_info"), (15, "invite_users"), (17, "pin_messages"), (18, "manage_topics"), (19, "send_photos"), (20, "send_videos"), (21, "send_roundvideos"), (22, "send_audios"), (23, "send_voices"), (24, "send_docs"), (25, "send_plain"), (27, "send_reactions")]

    // The flag bits of TelegramChatAdminRightsFlags / TelegramChatBannedRightsFlags are the TL flag bits.
    private static func rightsObject(_ type: String, raw: Int32, names: [(Int32, String)], untilDate: Int32? = nil) -> [String: Any] {
        var object: [String: Any] = ["_": type]
        for (bit, name) in names {
            object[name] = (raw & (1 << bit)) != 0
        }
        if let untilDate {
            object["until_date"] = Int(untilDate)
        }
        return object
    }

    private static func androidPeerObject(_ peer: Peer, accountPeerId: PeerId) -> [String: Any]? {
        let id = peer.id.id._internalGetInt64Value()
        if let user = peer as? TelegramUser {
            var object: [String: Any] = ["_": "user", "id": id, "access_hash": user.accessHash?.value ?? 0, "first_name": user.firstName ?? "", "last_name": user.lastName ?? "", "bot": user.botInfo != nil, "self": user.id == accountPeerId, "verified": user.flags.contains(.isVerified), "premium": user.flags.contains(.isPremium)]
            if let username = user.addressName {
                object["username"] = username
            }
            if let phone = user.phone, user.id == accountPeerId {
                object["phone"] = phone
            }
            return object
        }
        if let channel = peer as? TelegramChannel {
            var object: [String: Any] = ["_": "channel", "id": id, "access_hash": channel.accessHash?.value ?? 0, "title": channel.title, "creator": channel.flags.contains(.isCreator), "gigagroup": channel.flags.contains(.isGigagroup), "left": channel.participationStatus != .member]
            if case .group = channel.info {
                object["megagroup"] = true
            } else {
                object["broadcast"] = true
            }
            if let username = channel.addressName {
                object["username"] = username
            }
            if let rights = channel.adminRights {
                object["admin_rights"] = rightsObject("chatAdminRights", raw: rights.rights.rawValue, names: adminRightNames)
            }
            if let rights = channel.bannedRights {
                object["banned_rights"] = rightsObject("chatBannedRights", raw: rights.flags.rawValue, names: bannedRightNames, untilDate: rights.untilDate)
            }
            if let rights = channel.defaultBannedRights {
                object["default_banned_rights"] = rightsObject("chatBannedRights", raw: rights.flags.rawValue, names: bannedRightNames, untilDate: rights.untilDate)
            }
            return object
        }
        if let group = peer as? TelegramGroup {
            var object: [String: Any] = ["_": "chat", "id": id, "title": group.title, "participants_count": group.participantCount]
            switch group.role {
            case .creator:
                object["creator"] = true
            case let .admin(rights, _):
                object["admin_rights"] = rightsObject("chatAdminRights", raw: rights.rights.rawValue, names: adminRightNames)
            case .member:
                break
            }
            if let rights = group.defaultBannedRights {
                object["default_banned_rights"] = rightsObject("chatBannedRights", raw: rights.flags.rawValue, names: bannedRightNames, untilDate: rights.untilDate)
            }
            return object
        }
        return nil
    }

    private func send(dialogId: Int64, text: String, replyToId: Int32?) {
        guard let context = self.accountContext, let peerId = AlkuGramPythonPlugins.peerId(dialogId: dialogId) else {
            return
        }
        let reply = replyToId.flatMap { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0), quote: nil, innerSubject: nil) }
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    private func showToast(_ text: String) {
        guard let context = self.accountContext else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), on: .root)
    }

    // MARK: - Telegram API identifiers

    /// The dialog id the Telegram API (and so exteraGram plugins) uses: a user's id, a group's negated id, and
    /// -100… for channels and supergroups.
    static func dialogId(_ peerId: PeerId) -> Int64 {
        let id = peerId.id._internalGetInt64Value()
        switch peerId.namespace {
        case Namespaces.Peer.CloudGroup:
            return -id
        case Namespaces.Peer.CloudChannel:
            return -1000000000000 - id
        default:
            return id
        }
    }

    static func peerId(dialogId: Int64) -> PeerId? {
        if dialogId > 0 {
            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(dialogId))
        } else if dialogId <= -1000000000000 {
            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(-dialogId - 1000000000000))
        } else if dialogId < 0 {
            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(-dialogId))
        }
        return nil
    }

    static func messageObject(_ message: Message) -> [String: Any] {
        var text = message.text
        if text.isEmpty, let richText = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
            text = richText.instantPage.plainText
        }
        return [
            "id": Int(message.id.id),
            "text": text,
            "dialog_id": AlkuGramPythonPlugins.dialogId(message.id.peerId),
            "date": Int(message.timestamp),
            "outgoing": !message.flags.contains(.Incoming),
            "from_id": message.author.map { AlkuGramPythonPlugins.dialogId($0.id) } ?? 0
        ]
    }
}

/// Reads a plugin's settings dictionary (`alkugram_ui.set_festive`) into the native renderer's settings; missing or
/// malformed keys keep their defaults.
private func alkuGramUIColor(_ raw: Any?) -> UIColor? {
    if let number = raw as? NSNumber {
        let value = number.int64Value
        if value > 0xFFFFFF {
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0, green: CGFloat((value >> 8) & 0xFF) / 255.0, blue: CGFloat(value & 0xFF) / 255.0, alpha: CGFloat((value >> 24) & 0xFF) / 255.0)
        }
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0, green: CGFloat((value >> 8) & 0xFF) / 255.0, blue: CGFloat(value & 0xFF) / 255.0, alpha: 1.0)
    }
    guard var text = (raw as? String)?.trimmingCharacters(in: .whitespaces) else {
        return nil
    }
    if text.hasPrefix("#") {
        text.removeFirst()
    }
    guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else {
        return nil
    }
    if text.count == 8 {
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0, green: CGFloat((value >> 8) & 0xFF) / 255.0, blue: CGFloat(value & 0xFF) / 255.0, alpha: CGFloat((value >> 24) & 0xFF) / 255.0)
    }
    return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0, green: CGFloat((value >> 8) & 0xFF) / 255.0, blue: CGFloat(value & 0xFF) / 255.0, alpha: 1.0)
}

private func alkuGramNumber(_ raw: Any?) -> CGFloat? {
    return (raw as? NSNumber).map { CGFloat($0.doubleValue) }
}

private func alkuGramParticleSettings(enabled: Bool, values: [String: Any]) -> AlkuGramParticleSettings {
    var result = AlkuGramParticleSettings()
    result.enabled = enabled
    guard enabled else {
        return result
    }
    if let kind = (values["kind"] as? String).flatMap({ AlkuGramParticleSettings.Kind(rawValue: $0.lowercased()) }) {
        result.kind = kind
    }
    if let emoji = values["emoji"] as? String {
        result.emoji = emoji.map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if values["kind"] == nil {
            result.kind = .emoji
        }
    } else if let emoji = values["emoji"] as? [String] {
        result.emoji = emoji
        if values["kind"] == nil {
            result.kind = .emoji
        }
    }
    if let count = (values["count"] as? NSNumber)?.intValue {
        result.count = max(1, min(200, count))
    }
    if let speed = alkuGramNumber(values["speed"]) {
        result.speed = max(0.05, min(5.0, speed))
    }
    if let size = alkuGramNumber(values["size"]) {
        result.size = max(0.2, min(5.0, size))
    }
    if let opacity = alkuGramNumber(values["opacity"]) {
        result.opacity = max(0.0, min(1.0, opacity))
    }
    if let wind = alkuGramNumber(values["wind"]) {
        result.wind = max(-200.0, min(200.0, wind))
    }
    if let rises = values["rise"] as? Bool {
        result.rises = rises
    }
    if let spins = values["spin"] as? Bool {
        result.spins = spins
    }
    if let area = (values["area"] as? NSNumber)?.intValue {
        result.area = max(0, min(2, area))
    }
    if let colors = values["colors"] as? [Any] {
        result.colors = colors.compactMap(alkuGramUIColor)
    } else if let color = alkuGramUIColor(values["color"]) {
        result.colors = [color]
    }
    return result
}

private func alkuGramFlowSettings(values: [String: Any]) -> AlkuGramFlowSettings {
    var result = AlkuGramFlowSettings()
    if let colors = values["colors"] as? [Any] {
        result.colors = colors.compactMap(alkuGramUIColor)
    } else {
        result.colors = []
    }
    result.alpha = max(0.0, min(0.6, alkuGramNumber(values["alpha"]) ?? 0.18))
    result.speed = max(0.1, min(5.0, alkuGramNumber(values["speed"]) ?? 1.0))
    return result
}

private func alkuGramScreenFilter(values: [String: Any]) -> AlkuGramScreenFilter {
    var result = AlkuGramScreenFilter()
    result.tint = alkuGramUIColor(values["tint"])
    result.tintAlpha = max(0.0, min(0.8, alkuGramNumber(values["tint_alpha"]) ?? (result.tint != nil ? 0.15 : 0.0)))
    result.vignette = max(0.0, min(1.0, alkuGramNumber(values["vignette"]) ?? 0.0))
    result.grain = max(0.0, min(1.0, alkuGramNumber(values["grain"]) ?? 0.0))
    return result
}

private func alkuGramFestiveSettings(enabled: Bool, values: [String: Any]) -> AlkuGramFestiveSettings {
    var s = AlkuGramFestiveSettings()
    s.enabled = enabled
    func bool(_ key: String, _ value: inout Bool) {
        if let v = values[key] as? Bool {
            value = v
        } else if let v = values[key] as? NSNumber {
            value = v.boolValue
        }
    }
    func int(_ key: String, _ value: inout Int) {
        if let v = values[key] as? NSNumber {
            value = v.intValue
        }
    }
    bool("snow_enabled", &s.snowEnabled)
    int("snow_area", &s.snowArea)
    bool("navbar_enabled", &s.navbarEnabled)
    bool("glass_pills_enabled", &s.glassPillsEnabled)
    bool("profile_enabled", &s.profileEnabled)
    int("decor_style", &s.decorStyle)
    int("garland_palette", &s.garlandPalette)
    bool("active_glow", &s.activeGlow)
    int("density", &s.density)
    int("speed", &s.speed)
    int("wind", &s.wind)
    int("snow_style", &s.snowStyle)
    int("snow_size", &s.snowSize)
    int("snow_opacity", &s.snowOpacity)
    int("snow_color", &s.snowColor)
    return s
}

extension AlkuGramPythonPlugins: AlkuGramPluginMusicRuntime {
    /// Runs `player_invoke` in the host module, which calls the plugin's own function (a button's on_click, its
    /// event listener, a service's search / resolve, a result callback) as that plugin.
    func invokePlayerCallback(owner: String, payload: [String: Any], completion: ((Any?) -> Void)?) {
        var payload = payload
        payload["owner"] = owner
        let text = alkuGramJSONString(payload)
        self.runtime.queue.async {
            var result: Any?
            switch self.runtime.call("player_invoke", payload: text, timeoutMs: 30000) {
            case let .success(value):
                if !value.isEmpty {
                    result = try? JSONSerialization.jsonObject(with: Data(value.utf8), options: [.fragmentsAllowed])
                }
            case let .failure(error):
                Logger.shared.log("AlkuGramPython", "\(owner) player: \(error.text)")
                result = ["error": error.text.split(separator: "\n").last.map(String.init) ?? error.text]
            }
            if let completion {
                DispatchQueue.main.async {
                    completion(result)
                }
            }
        }
    }
}
