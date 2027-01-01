import Foundation
import TelegramUIPreferences
import UIKit
import JavaScriptCore
import UserNotifications
import SwiftSignalKit
import Postbox
import TelegramCore
import Display
import AccountContext
import UndoUI
import PresentationDataUtils
import PromptUI
import LoomCore

/// AlkuGram plugins: JavaScript files run in JavaScriptCore, one isolated context per plugin.
/// A plugin only reaches the app through the `AlkuGram` object defined here: no file system, no keys,
/// no other accounts. Metadata comes from header comments:
///
///     // @name Команды
///     // @id commands
///     // @version 1.0
///     // @description Короткие команды в поле ввода
///     // @author AlkuGram
///
/// API: `AlkuGram.onOutgoing(fn(text, chat) -> string | false | Promise, {timeout})` (a Promise is awaited:
/// the result is sent when it settles, and on failure or timeout the text goes back into the composer),
/// `fetch(url, {method, headers, body, timeout})`, `setTimeout` / `sleep(ms)`, `AlkuGram.getInputText()` (Promise),
/// `AlkuGram.setInputText(text)`, `AlkuGram.settings(rows | fn)`, `AlkuGram.getSetting(key, default)`,
/// `AlkuGram.ui.openMenu(title, rows | fn)`, `AlkuGram.ui.alert / confirm / prompt` (Promises),
/// `AlkuGram.settingsLoom(source, {state: obj | fn, onEvent(name, args)})` and
/// `AlkuGram.ui.openLoom(source, {title, state, onEvent(name, args, screen), onClose})` → `{set(name, value), close()}`:
/// screens written in Loom (AlkuGramLoom.swift); `emit("setting", key, value)` in a document saves the setting,
/// `AlkuGram.onIncoming(fn(message))`, `AlkuGram.keepAlive(enabled, {always, limitMinutes})`,
/// `AlkuGram.onOutgoingPhoto(fn(photo, chat) -> false | {caption, image, edit} | Promise, {timeout})`,
/// `AlkuGram.onIncomingPhoto(fn(message))`, `AlkuGram.getPhoto(message, {maxSide, quality})` (AlkuGramPluginPhotos.swift),
/// `AlkuGram.addMessageAction(title, fn(message))`, `sendMessage(chatId, text, replyToId?)`,
/// `sendRequest({_: "messages.sendMessage", peer, message, random_id}, fn(result, error))`,
/// `react(chatId, messageId, emoji)`, `setKeepReply(chatId, on)` (or `chat.keepReply = true` inside onOutgoing: the
/// reply bar stays after the send), `notify(title, text)`, `toast(text)`, `copy(text)`,
/// `storage.get(key)` / `storage.set(key, value)`, `console.log(...)`.
struct AlkuGramPluginInfo: Equatable {
    var id: String
    var name: String
    var version: String
    var description: String
    var author: String
    var isEnabled: Bool
    var lastError: String?
    /// An exteraGram-style `.plugin` (Python) rather than an AlkuGram JavaScript plugin.
    var isPython: Bool = false
}

private final class LoadedPlugin {
    let info: AlkuGramPluginInfo
    let context: JSContext
    /// Outgoing handlers with how long (seconds) the composer waits when one returns a Promise.
    var outgoing: [(handler: JSValue, timeout: Double)] = []
    var incoming: [JSValue] = []
    /// Photo handlers with how long (seconds) the photo waits when one returns a Promise.
    var outgoingPhoto: [(handler: JSValue, timeout: Double)] = []
    var incomingPhoto: [JSValue] = []
    var actions: [(title: String, handler: JSValue)] = []
    var nextTimerId = 0
    var activeTimers = Set<Int>()
    /// Settings page ("settings") and menus opened with `AlkuGram.ui.openMenu`: an array of rows or a
    /// function returning one. `lastRows` keeps the rows last shown, for their onChange / onClick.
    var screens: [String: JSValue] = [:]
    var lastRows: [String: [JSValue]] = [:]
    /// A settings page written in Loom (`AlkuGram.settingsLoom`), compiled when it was registered.
    var loomSettings: Document?
    var nextLoomScreen = 0

    init(info: AlkuGramPluginInfo, context: JSContext) {
        self.info = info
        self.context = context
    }
}

final class AlkuGramPluginManager {
    static let shared = AlkuGramPluginManager()

    /// All JavaScript runs here. Native calls made by plugins hop to the main queue asynchronously,
    /// so the synchronous outgoing hook (called from the main queue) can never deadlock.
    private let jsQueue = DispatchQueue(label: "AlkuGramPlugins")
    private var loaded: [String: LoadedPlugin] = [:]
    private var errors: [String: String] = [:]
    private weak var accountContext: AccountContext?
    private var incomingDisposable: Disposable?
    private var contextDisposable: Disposable?
    private var apiCallbacks: [Int: JSValue] = [:]
    private var nextApiToken = 0
    /// The composer of the chat on screen, for `getInputText` / `setInputText`. Main queue only.
    private var composer: (owner: Weak<AnyObject>, chatId: Int64, get: () -> String, set: (String) -> Void)?
    /// The chat's composer a plugin's Loom screen was opened over: the chat stops being on screen, but while that
    /// screen is open (a card opened from a message's menu) `setInputText` still means that chat. Main queue only.
    private var loomCoveredComposer: (screen: Weak<AnyObject>, composer: (owner: Weak<AnyObject>, chatId: Int64, get: () -> String, set: (String) -> Void))?

    let pluginsUpdated = ValuePipe<Void>()

    /// "Keep the reply" requests from plugins, by `PeerId.toInt64()`: `keepReplyChats` holds until turned off
    /// (`AlkuGram.setKeepReply`, `client_utils.set_keep_reply`), `keepReplyOnce` covers the message being sent now
    /// (`chat.keepReply = true` in `onOutgoing`, `params.keep_reply = True` in `on_send_message_hook`).
    private let keepReplyLock = NSLock()
    private var keepReplyChats = Set<Int64>()
    private var keepReplyOnce = Set<Int64>()

    func setKeepReply(chatId: Int64, enabled: Bool) {
        self.keepReplyLock.lock()
        if enabled {
            self.keepReplyChats.insert(chatId)
        } else {
            self.keepReplyChats.remove(chatId)
        }
        self.keepReplyLock.unlock()
    }

    func requestKeepReplyOnce(chatId: Int64) {
        self.keepReplyLock.lock()
        self.keepReplyOnce.insert(chatId)
        self.keepReplyLock.unlock()
    }

    /// Called when the composer is cleared after a send: true keeps the reply bar. Consumes a one-shot request.
    func takeKeepReply(chatId: Int64) -> Bool {
        self.keepReplyLock.lock()
        defer {
            self.keepReplyLock.unlock()
        }
        let once = self.keepReplyOnce.remove(chatId) != nil
        return once || self.keepReplyChats.contains(chatId)
    }

    private let enabledKey = "alkugram.plugins.enabled"
    private let storageKeyPrefix = "alkugram.plugins.storage."

    private init() {
    }

    // MARK: - Files

    private var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("alkugram-plugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func fileUrl(id: String) -> URL {
        let python = self.directory.appendingPathComponent("\(id).plugin")
        if FileManager.default.fileExists(atPath: python.path) {
            return python
        }
        return self.directory.appendingPathComponent("\(id).js")
    }

    private var enabledIds: Set<String> {
        get {
            return Set(UserDefaults.standard.stringArray(forKey: self.enabledKey) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: self.enabledKey)
        }
    }

    static func parseInfo(source: String) -> AlkuGramPluginInfo? {
        if let info = AlkuGramPluginManager.parsePythonInfo(source: source) {
            return info
        }
        var fields: [String: String] = [:]
        for line in source.split(separator: "\n", omittingEmptySubsequences: false).prefix(40) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//") else {
                continue
            }
            let body = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("@"), let space = body.firstIndex(of: " ") else {
                continue
            }
            let key = String(body[body.index(after: body.startIndex) ..< space])
            fields[key] = body[space...].trimmingCharacters(in: .whitespaces)
        }
        guard let name = fields["name"], !name.isEmpty else {
            return nil
        }
        var id = fields["id"] ?? name
        id = id.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        if id.isEmpty {
            id = "plugin-\(abs(name.hashValue))"
        }
        return AlkuGramPluginInfo(id: id, name: name, version: fields["version"] ?? "1.0", description: fields["description"] ?? "", author: fields["author"] ?? "", isEnabled: false, lastError: nil)
    }

    /// exteraGram plugin metadata: top-level `__id__ = "…"`, `__name__ = "…"` and so on.
    static func parsePythonInfo(source: String) -> AlkuGramPluginInfo? {
        guard source.contains("BasePlugin") else {
            return nil
        }
        var fields: [String: String] = [:]
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("__"), let equals = trimmed.firstIndex(of: "=") else {
                continue
            }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            guard key.hasPrefix("__"), key.hasSuffix("__"), key.count > 4 else {
                continue
            }
            var value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if let quote = value.first, quote == "\"" || quote == "'", let close = value.dropFirst().firstIndex(of: quote) {
                value = String(value[value.index(after: value.startIndex) ..< close])
            } else {
                continue
            }
            fields[String(key.dropFirst(2).dropLast(2))] = value
        }
        guard let name = fields["name"], !name.isEmpty, let rawId = fields["id"], !rawId.isEmpty else {
            return nil
        }
        let id = "py-" + rawId.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        return AlkuGramPluginInfo(id: id, name: name, version: fields["version"] ?? "1.0", description: fields["description"] ?? "", author: fields["author"] ?? "", isEnabled: false, lastError: nil, isPython: true)
    }

    func installedPlugins() -> [AlkuGramPluginInfo] {
        let enabled = self.enabledIds
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        var result: [AlkuGramPluginInfo] = []
        for url in files where url.pathExtension == "js" || url.pathExtension == "plugin" {
            guard let source = try? String(contentsOf: url, encoding: .utf8), var info = AlkuGramPluginManager.parseInfo(source: source) else {
                continue
            }
            info.id = url.deletingPathExtension().lastPathComponent
            info.isEnabled = enabled.contains(info.id)
            info.lastError = info.isPython ? AlkuGramPythonPlugins.shared.error(id: info.id) : self.jsQueue.sync { self.errors[info.id] }
            result.append(info)
        }
        return result.sorted(by: { $0.name.lowercased() < $1.name.lowercased() })
    }

    /// Installs (or replaces) a plugin and enables it. Returns the parsed info, or nil for a file without `@name`.
    @discardableResult
    func install(source: String) -> AlkuGramPluginInfo? {
        guard let info = AlkuGramPluginManager.parseInfo(source: source) else {
            return nil
        }
        let target = self.directory.appendingPathComponent(info.id + (info.isPython ? ".plugin" : ".js"))
        do {
            try source.write(to: target, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        var enabled = self.enabledIds
        enabled.insert(info.id)
        self.enabledIds = enabled
        self.reload(id: info.id)
        return info
    }

    func remove(id: String) {
        try? FileManager.default.removeItem(at: self.fileUrl(id: id))
        var enabled = self.enabledIds
        enabled.remove(id)
        self.enabledIds = enabled
        UserDefaults.standard.removeObject(forKey: self.storageKeyPrefix + id)
        self.reload(id: id, completion: { [weak self] in
            guard let self else {
                return
            }
            // Again after the unload: a settings change still queued for the plugin may have saved them back.
            if !self.enabledIds.contains(id), self.source(id: id) == nil {
                UserDefaults.standard.removeObject(forKey: self.storageKeyPrefix + id)
            }
        })
    }

    func setEnabled(id: String, isEnabled: Bool) {
        var enabled = self.enabledIds
        if isEnabled {
            enabled.insert(id)
        } else {
            enabled.remove(id)
        }
        self.enabledIds = enabled
        self.reload(id: id)
    }

    func source(id: String) -> String? {
        return try? String(contentsOf: self.fileUrl(id: id), encoding: .utf8)
    }

    static let shareWatermark = "Shared via AlkuGram"

    /// The plugin as a file to share: `<name>_alkugram.plugin` (or `.js`) with an AlkuGram watermark comment on top.
    /// The comment does not touch the metadata: `// @…` / `__…__` lines are still read as before.
    func shareableFile(id: String) -> (fileName: String, data: Data, url: URL)? {
        guard var source = self.source(id: id), let info = AlkuGramPluginManager.parseInfo(source: source) else {
            return nil
        }
        if !source.contains(AlkuGramPluginManager.shareWatermark) {
            let comment = info.isPython ? "#" : "//"
            source = "\(comment) \(AlkuGramPluginManager.shareWatermark) — https://alkugram.lol\n\(comment) \(alkuL("Плагин для AlkuGram: откройте файл в чате → «Установить плагин».", "AlkuGram plugin: open the file in a chat → “Install Plugin”.", "AlkuGram 插件：在聊天中打开文件 →「安装插件」。", "إضافة AlkuGram: افتح الملف في الدردشة ← «تثبيت الإضافة»."))\n" + source
        }
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        var baseName = info.name.components(separatedBy: forbidden).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        baseName = baseName.replacingOccurrences(of: " ", with: "_")
        if baseName.isEmpty {
            baseName = "plugin"
        }
        let fileName = "\(baseName)_alkugram.\(info.isPython ? "plugin" : "js")"
        guard let data = source.data(using: .utf8) else {
            return nil
        }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("alkugram-share", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return (fileName, data, url)
    }

    // MARK: - Lifecycle

    func setup(primaryContext: Signal<AccountContext?, NoError>) {
        self.contextDisposable = (primaryContext |> deliverOnMainQueue).start(next: { [weak self] context in
            guard let self else {
                return
            }
            self.accountContext = context
            AlkuGramPythonPlugins.shared.accountContext = context
            AlkuGramPluginMusic.shared.accountContextUpdated()
            self.incomingDisposable?.dispose()
            self.incomingDisposable = nil
            if let context {
                // Every new incoming message, muted chats included: notificationMessages drops what would not notify.
                self.incomingDisposable = (context.account.stateManager.allIncomingMessages
                |> deliverOnMainQueue).start(next: { [weak self] messages in
                    guard let self else {
                        return
                    }
                    for message in messages where message.flags.contains(.Incoming) {
                        self.dispatchIncoming(message)
                    }
                })
            }
        })
        for info in self.installedPlugins() where info.isEnabled {
            self.reload(id: info.id)
        }
    }

    private func reload(id: String, completion: (() -> Void)? = nil) {
        // Whatever the plugin asked for is withdrawn; a reloaded plugin asks again on load.
        AlkuGramBackgroundKeepAlive.shared.setPluginRequest(owner: id, request: nil)
        // What the plugin set up in the music player goes away; a reloaded plugin sets it up again on load.
        if Thread.isMainThread {
            AlkuGramPluginMusic.shared.removeAll(owner: id)
            AlkuGramLoom.shared.closeAll(owner: id)
        } else {
            DispatchQueue.main.async {
                AlkuGramPluginMusic.shared.removeAll(owner: id)
                AlkuGramLoom.shared.closeAll(owner: id)
            }
        }
        let enabled = self.enabledIds.contains(id)
        let source = enabled ? self.source(id: id) : nil
        if id.hasPrefix("py-") {
            AlkuGramPythonPlugins.shared.reload(id: id, source: source, completion: { [weak self] in
                completion?()
                self?.pluginsUpdated.putNext(Void())
            })
            return
        }
        // The native effects the old instance turned on go away with it (the new one turns them on again on load).
        AlkuGramPythonPlugins.shared.handleFromJS(command: "plugin_unloaded", request: ["id": id])
        self.jsQueue.async {
            self.loaded[id]?.activeTimers.removeAll()
            self.loaded.removeValue(forKey: id)
            self.errors.removeValue(forKey: id)
            if let source, var info = AlkuGramPluginManager.parseInfo(source: source) {
                info.id = id
                info.isEnabled = true
                let plugin = LoadedPlugin(info: info, context: JSContext())
                self.installAPI(plugin: plugin)
                plugin.context.evaluateScript(source)
                if self.errors[id] == nil {
                    self.loaded[id] = plugin
                }
            }
            DispatchQueue.main.async {
                completion?()
                self.pluginsUpdated.putNext(Void())
            }
        }
    }

    // MARK: - API exposed to JavaScript

    private func installAPI(plugin: LoadedPlugin) {
        let context = plugin.context
        let id = plugin.info.id
        context.exceptionHandler = { [weak self] _, exception in
            let text = exception?.toString() ?? alkuL("Ошибка", "Error", "错误", "خطأ")
            self?.errors[id] = text
            Logger.shared.log("AlkuGramPlugins", "\(id): \(text)")
        }

        let api = JSValue(newObjectIn: context)!

        let onOutgoing: @convention(block) (JSValue, JSValue) -> Void = { [weak plugin] fn, options in
            var timeout = 15.0
            if options.isObject, let value = options.objectForKeyedSubscript("timeout"), value.isNumber {
                timeout = min(60.0, max(1.0, value.toDouble() / 1000.0))
            }
            plugin?.outgoing.append((fn, timeout))
        }
        let onIncoming: @convention(block) (JSValue) -> Void = { [weak plugin] fn in
            plugin?.incoming.append(fn)
        }
        let onOutgoingPhoto: @convention(block) (JSValue, JSValue) -> Void = { [weak plugin] fn, options in
            var timeout = 30.0
            if options.isObject, let value = options.objectForKeyedSubscript("timeout"), value.isNumber {
                timeout = min(120.0, max(1.0, value.toDouble() / 1000.0))
            }
            plugin?.outgoingPhoto.append((fn, timeout))
        }
        let onIncomingPhoto: @convention(block) (JSValue) -> Void = { [weak plugin] fn in
            plugin?.incomingPhoto.append(fn)
        }
        let nativeGetPhoto: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] message, options, callback in
            self?.getPhoto(message: message, options: options, callback: callback)
        }
        context.setObject(nativeGetPhoto, forKeyedSubscript: "__alkuGetPhoto" as NSString)
        let addMessageAction: @convention(block) (String, JSValue) -> Void = { [weak plugin] title, fn in
            plugin?.actions.append((title, fn))
        }
        let sendMessage: @convention(block) (JSValue, String, JSValue) -> Void = { [weak self] chatId, text, replyTo in
            let peerValue = chatId.toNumber().int64Value
            let replyValue = replyTo.isNumber ? replyTo.toInt32() : nil
            DispatchQueue.main.async {
                self?.sendMessage(peerValue: peerValue, text: text, replyToId: replyValue)
            }
        }
        // `setKeepReply(chatId, true)`: the reply bar in that chat stays after every sent message until turned off.
        let setKeepReply: @convention(block) (JSValue, JSValue) -> Void = { [weak self] chatId, enabled in
            let peerValue = chatId.toNumber().int64Value
            let isEnabled = enabled.isUndefined ? true : enabled.toBool()
            DispatchQueue.main.async {
                self?.setKeepReply(chatId: peerValue, enabled: isEnabled)
            }
        }
        let react: @convention(block) (JSValue, JSValue, String) -> Void = { [weak self] chatId, messageId, emoji in
            let peerValue = chatId.toNumber().int64Value
            let messageValue = messageId.toInt32()
            DispatchQueue.main.async {
                self?.react(peerValue: peerValue, messageId: messageValue, emoji: emoji)
            }
        }
        let notify: @convention(block) (String, String) -> Void = { title, text in
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = text
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "alkugram-plugin-\(UUID().uuidString)", content: content, trigger: nil))
        }
        let toast: @convention(block) (String) -> Void = { [weak self] text in
            DispatchQueue.main.async {
                self?.showToast(text)
            }
        }
        let copy: @convention(block) (String) -> Void = { text in
            DispatchQueue.main.async {
                UIPasteboard.general.string = text
            }
        }
        let sendRequest: @convention(block) (JSValue, JSValue, JSValue) -> Int32 = { [weak self, weak plugin] requestValue, second, third in
            guard let self, let plugin else {
                return 0
            }
            let request: Any
            let callback: JSValue
            if requestValue.isString, let name = requestValue.toString() {
                var object = AlkuGramTL.dictionary(second.toObject() ?? (NSDictionary() as Any)) ?? [:]
                object["_"] = name
                request = object
                callback = third
            } else {
                request = AlkuGramTL.dictionary(requestValue.toObject() ?? (NSDictionary() as Any)) ?? [:]
                callback = second.isUndefined ? third : second
            }
            self.nextApiToken += 1
            let token = self.nextApiToken
            if !callback.isUndefined && !callback.isNull {
                self.apiCallbacks[token] = callback
            }
            let context = plugin.context
            let key = "js-\(token)"
            let holder = MetaDisposable()
            AlkuGramApi.store(key, holder)
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    holder.dispose()
                    return
                }
                holder.set(AlkuGramApi.invoke(context: self.accountContext, key: key, request: request, internalPeerIds: true, completion: { [weak self] result, error in
                    self?.jsQueue.async {
                        guard let self, let callback = self.apiCallbacks.removeValue(forKey: token) else {
                            return
                        }
                        callback.call(withArguments: [self.jsJSON(result, in: context), self.jsJSON(error, in: context)])
                    }
                }))
            }
            return Int32(token)
        }
        let nativeFetch: @convention(block) (JSValue, JSValue) -> Void = { [weak self] request, callback in
            self?.performFetch(request: request, callback: callback)
        }
        context.setObject(nativeFetch, forKeyedSubscript: "__alkuNativeFetch" as NSString)
        let getInputText: @convention(block) (JSValue) -> Void = { [weak self] callback in
            DispatchQueue.main.async {
                let composer = self?.activeComposer()
                let text = composer?.get() ?? ""
                let chatId = composer?.chatId
                self?.jsQueue.async {
                    callback.call(withArguments: [text, chatId.map { NSNumber(value: $0) } ?? NSNull()])
                }
            }
        }
        context.setObject(getInputText, forKeyedSubscript: "__alkuGetInputText" as NSString)
        // setTimeout / clearTimeout: JavaScriptCore has no timers of its own.
        let setTimeout: @convention(block) (JSValue, JSValue) -> Int = { [weak self, weak plugin] fn, delay in
            guard let self, let plugin else {
                return 0
            }
            plugin.nextTimerId += 1
            let timerId = plugin.nextTimerId
            plugin.activeTimers.insert(timerId)
            let milliseconds = delay.isNumber ? max(0.0, delay.toDouble()) : 0.0
            let extra = Array((JSContext.currentArguments() ?? []).dropFirst(2))
            self.jsQueue.asyncAfter(deadline: .now() + milliseconds / 1000.0) { [weak plugin] in
                guard let plugin, plugin.activeTimers.remove(timerId) != nil else {
                    return
                }
                fn.call(withArguments: extra)
            }
            return timerId
        }
        let clearTimeout: @convention(block) (JSValue) -> Void = { [weak plugin] timerId in
            if timerId.isNumber {
                plugin?.activeTimers.remove(Int(timerId.toInt32()))
            }
        }
        context.setObject(setTimeout, forKeyedSubscript: "setTimeout" as NSString)
        context.setObject(clearTimeout, forKeyedSubscript: "clearTimeout" as NSString)
        let setInputText: @convention(block) (String, JSValue) -> Void = { [weak self] text, chatId in
            let target: Int64? = chatId.isNumber ? chatId.toNumber().int64Value : nil
            DispatchQueue.main.async {
                self?.setComposerText(text, chatId: target)
            }
        }
        api.setObject(setInputText, forKeyedSubscript: "setInputText" as NSString)

        // Settings page and plugin menus, built from rows like exteraGram's create_settings().
        let settings: @convention(block) (JSValue) -> Void = { [weak plugin] provider in
            plugin?.screens["settings"] = provider
            DispatchQueue.main.async { [weak self] in
                self?.pluginsUpdated.putNext(Void())
            }
        }
        api.setObject(settings, forKeyedSubscript: "settings" as NSString)
        let getSetting: @convention(block) (String, JSValue) -> Any? = { [weak self] key, fallback in
            guard let self else {
                return nil
            }
            if let value = (UserDefaults.standard.dictionary(forKey: self.storageKeyPrefix + id) ?? [:])[key] {
                return value
            }
            return fallback.isUndefined ? nil : fallback.toObject()
        }
        api.setObject(getSetting, forKeyedSubscript: "getSetting" as NSString)
        // AlkuGram.keepAlive(enabled, { always, limitMinutes }): keeps the app running in the background (silent audio).
        let keepAlive: @convention(block) (Bool, JSValue) -> Void = { enabled, options in
            let always = options.isObject ? options.forProperty("always").toBool() : false
            let limitValue = options.isObject ? options.forProperty("limitMinutes") : nil
            let limit = (limitValue?.isNumber ?? false) ? Int(limitValue!.toInt32()) : 0
            AlkuGramBackgroundKeepAlive.shared.setPluginRequest(owner: id, request: enabled ? AlkuGramBackgroundKeepAlive.PluginRequest(always: always, limitMinutes: max(0, limit)) : nil)
        }
        api.setObject(keepAlive, forKeyedSubscript: "keepAlive" as NSString)
        let ui = JSValue(newObjectIn: context)!
        let openMenu: @convention(block) (String, JSValue) -> Void = { [weak self, weak plugin] title, provider in
            guard let self, let plugin else {
                return
            }
            let screenId = "menu-\(UUID().uuidString)"
            plugin.screens[screenId] = provider
            DispatchQueue.main.async {
                self.openScreen(pluginId: id, screenId: screenId, title: title)
            }
        }
        ui.setObject(openMenu, forKeyedSubscript: "openMenu" as NSString)
        let openSettings: @convention(block) () -> Void = { [weak self, weak plugin] in
            guard let self, let plugin else {
                return
            }
            let title = plugin.info.name
            DispatchQueue.main.async {
                self.openScreen(pluginId: id, screenId: "settings", title: title)
            }
        }
        ui.setObject(openSettings, forKeyedSubscript: "openSettings" as NSString)
        let dialog: @convention(block) (String, String, String, JSValue, JSValue) -> Void = { [weak self] kind, title, text, initial, callback in
            DispatchQueue.main.async {
                self?.presentDialog(kind: kind, title: title, text: text, initial: initial.isString ? initial.toString() : nil, completion: { result in
                    self?.jsQueue.async {
                        callback.call(withArguments: [result ?? NSNull()])
                    }
                })
            }
        }
        context.setObject(dialog, forKeyedSubscript: "__alkuDialog" as NSString)
        // AlkuGram.ui.openLoom / AlkuGram.settingsLoom (wrapped in the prelude): screens written in Loom.
        let loom: @convention(block) (String, String) -> String = { [weak self, weak plugin] command, json in
            guard let self, let plugin else {
                return "{}"
            }
            return self.handleLoom(plugin: plugin, command: command, request: alkuGramJSONObject(json) ?? [:])
        }
        context.setObject(loom, forKeyedSubscript: "__alkuLoom" as NSString)
        // AlkuGram.ui.setFestive / setParticles / setFilter / setFlow (wrapped in the prelude): the native effects that
        // Python's alkugram_ui drives, owned by this plugin and turned off when it unloads.
        let nativeUI: @convention(block) (String, String) -> Void = { command, json in
            guard ["festive", "ui_particles", "ui_filter", "ui_flow"].contains(command) else {
                return
            }
            var request = alkuGramJSONObject(json) ?? [:]
            request["owner"] = id
            AlkuGramPythonPlugins.shared.handleFromJS(command: command, request: request)
        }
        context.setObject(nativeUI, forKeyedSubscript: "__alkuNativeUI" as NSString)
        // AlkuGram.player (built in the prelude): the music player API, shared with Python's alkugram_player.
        let player: @convention(block) (String, String) -> String? = { command, json in
            guard command.hasPrefix("player.") else {
                return nil
            }
            return AlkuGramPluginMusic.shared.handle(owner: id, command: command, request: alkuGramJSONObject(json) ?? [:])
        }
        context.setObject(player, forKeyedSubscript: "__alkuPlayer" as NSString)
        api.setObject(ui, forKeyedSubscript: "ui" as NSString)
        api.setObject(onOutgoing, forKeyedSubscript: "onOutgoing" as NSString)
        api.setObject(onIncoming, forKeyedSubscript: "onIncoming" as NSString)
        api.setObject(onOutgoingPhoto, forKeyedSubscript: "onOutgoingPhoto" as NSString)
        api.setObject(onIncomingPhoto, forKeyedSubscript: "onIncomingPhoto" as NSString)
        api.setObject(addMessageAction, forKeyedSubscript: "addMessageAction" as NSString)
        api.setObject(sendMessage, forKeyedSubscript: "sendMessage" as NSString)
        api.setObject(sendRequest, forKeyedSubscript: "sendRequest" as NSString)
        api.setObject(react, forKeyedSubscript: "react" as NSString)
        api.setObject(setKeepReply, forKeyedSubscript: "setKeepReply" as NSString)
        api.setObject(notify, forKeyedSubscript: "notify" as NSString)
        api.setObject(toast, forKeyedSubscript: "toast" as NSString)
        api.setObject(copy, forKeyedSubscript: "copy" as NSString)

        let storageKey = self.storageKeyPrefix + id
        let storage = JSValue(newObjectIn: context)!
        let storageGet: @convention(block) (String) -> Any? = { key in
            return (UserDefaults.standard.dictionary(forKey: storageKey) ?? [:])[key]
        }
        let storageSet: @convention(block) (String, JSValue) -> Void = { key, value in
            var dict = UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]
            if value.isUndefined || value.isNull {
                dict.removeValue(forKey: key)
            } else if let object = value.toObject() {
                dict[key] = object
            }
            UserDefaults.standard.set(dict, forKey: storageKey)
        }
        storage.setObject(storageGet, forKeyedSubscript: "get" as NSString)
        storage.setObject(storageSet, forKeyedSubscript: "set" as NSString)
        api.setObject(storage, forKeyedSubscript: "storage" as NSString)

        context.setObject(api, forKeyedSubscript: "AlkuGram" as NSString)
        context.evaluateScript(alkuGramPluginPrelude)

        let log: @convention(block) () -> Void = {
            let args = JSContext.currentArguments()?.compactMap { ($0 as? JSValue)?.toString() } ?? []
            Logger.shared.log("AlkuGramPlugins", "\(id): \(args.joined(separator: " "))")
        }
        let console = JSValue(newObjectIn: context)!
        console.setObject(log, forKeyedSubscript: "log" as NSString)
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }

    // MARK: - Hooks

    private func messageObject(_ message: Message, in context: JSContext) -> JSValue {
        let object = JSValue(newObjectIn: context)!
        object.setObject(NSNumber(value: message.id.id), forKeyedSubscript: "id" as NSString)
        object.setObject(NSNumber(value: message.id.peerId.toInt64()), forKeyedSubscript: "chatId" as NSString)
        var text = message.text
        if text.isEmpty, let richText = message.attributes.first(where: { $0 is RichTextMessageAttribute }) as? RichTextMessageAttribute {
            text = richText.instantPage.plainText
        }
        object.setObject(text, forKeyedSubscript: "text" as NSString)
        object.setObject(!message.flags.contains(.Incoming), forKeyedSubscript: "outgoing" as NSString)
        object.setObject(NSNumber(value: message.timestamp), forKeyedSubscript: "date" as NSString)
        if let peer = message.peers[message.id.peerId] {
            object.setObject(EnginePeer(peer).debugDisplayTitle, forKeyedSubscript: "chatTitle" as NSString)
            object.setObject(peer is TelegramUser, forKeyedSubscript: "isPrivate" as NSString)
        }
        if let author = message.author {
            object.setObject(NSNumber(value: author.id.toInt64()), forKeyedSubscript: "fromId" as NSString)
            object.setObject(EnginePeer(author).debugDisplayTitle, forKeyedSubscript: "fromName" as NSString)
        }
        if let image = alkuGramReadablePhoto(in: EngineMessage(message)), let dimensions = largestImageRepresentation(image.representations)?.dimensions {
            let photo = JSValue(newObjectIn: context)!
            photo.setObject(NSNumber(value: dimensions.width), forKeyedSubscript: "width" as NSString)
            photo.setObject(NSNumber(value: dimensions.height), forKeyedSubscript: "height" as NSString)
            object.setObject(photo, forKeyedSubscript: "photo" as NSString)
        }
        return object
    }

    /// Runs every enabled plugin's outgoing handler over the text. Returns nil when a plugin cancels sending, else
    /// the text to send and its entities: the given ones while no plugin changed the text, none once one did (their
    /// offsets point into the old text), or the ones a Python plugin set.
    func processOutgoing(text: String, entities: [MessageTextEntity], chatId: Int64, chatTitle: String, replyMessage: Message? = nil, replyToId: Int32? = nil) -> (text: String, entities: [MessageTextEntity])? {
        let replyToId = replyToId ?? replyMessage?.id.id
        self.keepReplyLock.lock()
        self.keepReplyOnce.remove(chatId)
        self.keepReplyLock.unlock()
        guard let afterJavaScript = self.processOutgoingJavaScript(text: text, chatId: chatId, chatTitle: chatTitle, replyToId: replyToId) else {
            return nil
        }
        let entitiesAfterJavaScript = afterJavaScript == text ? entities : []
        guard let result = AlkuGramPythonPlugins.shared.processOutgoing(text: afterJavaScript, entities: entitiesAfterJavaScript, peerValue: chatId, replyMessage: replyMessage) else {
            return nil
        }
        if let pluginEntities = result.entities {
            return (result.text, pluginEntities)
        }
        return (result.text, result.text == afterJavaScript ? entitiesAfterJavaScript : [])
    }

    private enum OutgoingStep {
        case done(String?)
        /// A handler returned a Promise; the chain continues when it settles.
        case pending
    }

    /// Runs the outgoing handlers. A handler may return a string (replace), `false` (cancel), anything else
    /// (keep), or a Promise of one of these. When a Promise comes back, this message is not sent now: the rest of
    /// the chain runs once it settles, the result is sent then, and if it fails or times out the original text
    /// goes back into the composer.
    private func processOutgoingJavaScript(text: String, chatId: Int64, chatTitle: String, replyToId: Int32?) -> String? {
        if self.jsQueue.sync(execute: { self.loaded.values.allSatisfy { $0.outgoing.isEmpty } }) {
            return text
        }
        let step = self.jsQueue.sync { () -> OutgoingStep in
            let handlers = self.loaded.values.sorted(by: { $0.info.id < $1.info.id }).flatMap { plugin in
                plugin.outgoing.map { (plugin, $0.handler, $0.timeout) }
            }
            return self.runOutgoing(handlers: handlers, index: 0, text: text, original: text, chatId: chatId, chatTitle: chatTitle, replyToId: replyToId)
        }
        switch step {
        case let .done(result):
            return result
        case .pending:
            return nil
        }
    }

    /// On the JS queue.
    private func runOutgoing(handlers: [(LoadedPlugin, JSValue, Double)], index: Int, text: String, original: String, chatId: Int64, chatTitle: String, replyToId: Int32?) -> OutgoingStep {
        var current = text
        var index = index
        while index < handlers.count {
            let (plugin, handler, timeout) = handlers[index]
            index += 1
            let chat = self.chatObject(chatId: chatId, chatTitle: chatTitle, in: plugin.context)
            if let replyToId {
                chat.setObject(NSNumber(value: replyToId), forKeyedSubscript: "replyToId" as NSString)
            }
            let result = handler.call(withArguments: [current, chat])
            if let keep = chat.objectForKeyedSubscript("keepReply"), keep.isBoolean, keep.toBool() {
                self.requestKeepReplyOnce(chatId: chatId)
            }
            guard let result else {
                continue
            }
            if result.isObject, let then = result.objectForKeyedSubscript("then"), !then.isUndefined, then.isObject {
                let nextIndex = index
                let snapshot = current
                self.awaitOutgoing(promise: result, plugin: plugin, timeout: timeout, completion: { [weak self] outcome in
                    guard let self else {
                        return
                    }
                    switch outcome {
                    case let .value(value):
                        var next = snapshot
                        if value.isBoolean && !value.toBool() {
                            return
                        }
                        if value.isString, let string = value.toString() {
                            next = string
                        }
                        if case let .done(final) = self.runOutgoing(handlers: handlers, index: nextIndex, text: next, original: original, chatId: chatId, chatTitle: chatTitle, replyToId: replyToId), let final, !final.isEmpty {
                            DispatchQueue.main.async {
                                self.sendMessage(peerValue: chatId, text: final, replyToId: replyToId)
                            }
                        }
                    case let .failure(reason):
                        DispatchQueue.main.async {
                            self.setComposerText(original, chatId: chatId, onlyIfEmpty: true)
                            self.showToast(reason)
                        }
                    }
                })
                return .pending
            }
            if result.isBoolean && !result.toBool() {
                return .done(nil)
            }
            if result.isString, let string = result.toString() {
                current = string
            }
        }
        return .done(current)
    }

    private func chatObject(chatId: Int64, chatTitle: String, in context: JSContext) -> JSValue {
        let chat = JSValue(newObjectIn: context)!
        chat.setObject(NSNumber(value: chatId), forKeyedSubscript: "id" as NSString)
        chat.setObject(chatTitle, forKeyedSubscript: "title" as NSString)
        let chatType: String
        switch PeerId(chatId).namespace {
        case Namespaces.Peer.CloudUser: chatType = "private"
        case Namespaces.Peer.CloudGroup: chatType = "group"
        case Namespaces.Peer.CloudChannel: chatType = "channel"
        case Namespaces.Peer.SecretChat: chatType = "secret"
        default: chatType = "other"
        }
        chat.setObject(chatType, forKeyedSubscript: "type" as NSString)
        return chat
    }

    // MARK: - Photo hooks

    var hasPhotoHooks: Bool {
        return self.jsQueue.sync { self.loaded.values.contains(where: { !$0.outgoingPhoto.isEmpty }) } || AlkuGramPythonPlugins.shared.hasPhotoHooks
    }

    func showPhotoProgress() {
        self.showToast(alkuL("Плагин обрабатывает фото…", "A plugin is processing the photo…", "插件正在处理照片…", "يعالج مكوّن إضافي الصورة…"))
    }

    /// Runs a photo through the JavaScript plugins (sorted by id), then the Python ones; each gets what the previous
    /// one made of it. Stops at the first that cancels or fails. Completes on the main queue.
    func processOutgoingPhoto(_ photo: AlkuGramHookPhoto, chatId: Int64, chatTitle: String, completion: @escaping (AlkuGramPhotoHookOutcome) -> Void) {
        self.jsQueue.async {
            let handlers = self.loaded.values.sorted(by: { $0.info.id < $1.info.id }).flatMap { plugin in
                plugin.outgoingPhoto.map { (plugin, $0.handler, $0.timeout) }
            }
            self.runOutgoingPhoto(handlers: handlers[...], photo: photo, chatId: chatId, chatTitle: chatTitle, completion: { outcome in
                guard case let .send(photo) = outcome else {
                    DispatchQueue.main.async {
                        completion(outcome)
                    }
                    return
                }
                // Not on the JS queue: a Python plugin may call back into this manager.
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome = AlkuGramPythonPlugins.shared.processOutgoingPhoto(photo, peerValue: chatId)
                    DispatchQueue.main.async {
                        completion(outcome)
                    }
                }
            })
        }
    }

    /// On the JS queue.
    private func runOutgoingPhoto(handlers: ArraySlice<(LoadedPlugin, JSValue, Double)>, photo: AlkuGramHookPhoto, chatId: Int64, chatTitle: String, completion: @escaping (AlkuGramPhotoHookOutcome) -> Void) {
        guard let (plugin, handler, timeout) = handlers.first else {
            completion(.send(photo))
            return
        }
        let finish: (JSValue?) -> Void = { value in
            let outcome = value.map { self.photoOutcome($0, photo: photo, plugin: plugin) } ?? .send(photo)
            guard case let .send(updated) = outcome else {
                completion(outcome)
                return
            }
            self.runOutgoingPhoto(handlers: handlers.dropFirst(), photo: updated, chatId: chatId, chatTitle: chatTitle, completion: completion)
        }
        let id = plugin.info.id
        let previousError = self.errors.removeValue(forKey: id)
        let result = handler.call(withArguments: [self.photoObject(photo, in: plugin.context), self.chatObject(chatId: chatId, chatTitle: chatTitle, in: plugin.context)])
        if let error = self.errors[id] {
            completion(.failure("\(plugin.info.name): \(error)"))
            return
        }
        self.errors[id] = previousError
        guard let result, result.isObject, let then = result.objectForKeyedSubscript("then"), then.isObject else {
            finish(result)
            return
        }
        self.awaitPhoto(promise: result, plugin: plugin, timeout: timeout, completion: { value, error in
            if let error {
                completion(.failure("\(plugin.info.name): \(error)"))
            } else {
                finish(value)
            }
        })
    }

    /// On the JS queue. Settles once: with the Promise's value, its rejection, or the timeout.
    private func awaitPhoto(promise: JSValue, plugin: LoadedPlugin, timeout: Double, completion: @escaping (JSValue?, String?) -> Void) {
        var settled = false
        let finish: (JSValue?, String?) -> Void = { value, error in
            if settled {
                return
            }
            settled = true
            completion(value, error)
        }
        let onValue: @convention(block) (JSValue) -> Void = { value in
            finish(value, nil)
        }
        let onError: @convention(block) (JSValue) -> Void = { error in
            let text = error.isUndefined ? "" : (error.objectForKeyedSubscript("message")?.toString() ?? error.toString() ?? "")
            finish(nil, text.isEmpty ? alkuL("ошибка", "error", "错误", "خطأ") : text)
        }
        promise.invokeMethod("then", withArguments: [JSValue(object: onValue, in: plugin.context) as Any, JSValue(object: onError, in: plugin.context) as Any])
        self.jsQueue.asyncAfter(deadline: .now() + timeout) {
            finish(nil, alkuL("нет ответа за \(Int(timeout)) с", "no answer in \(Int(timeout)) s", "\(Int(timeout)) 秒内未回复", "لا رد خلال \(Int(timeout)) ث"))
        }
    }

    private func photoObject(_ photo: AlkuGramHookPhoto, in context: JSContext) -> JSValue {
        let object = JSValue(newObjectIn: context)!
        object.setObject(NSNumber(value: Double(photo.image.size.width)), forKeyedSubscript: "width" as NSString)
        object.setObject(NSNumber(value: Double(photo.image.size.height)), forKeyedSubscript: "height" as NSString)
        object.setObject(photo.caption, forKeyedSubscript: "caption" as NSString)
        object.setObject(NSNumber(value: photo.index), forKeyedSubscript: "index" as NSString)
        object.setObject(NSNumber(value: photo.count), forKeyedSubscript: "count" as NSString)
        let image = photo.image
        let toBase64: @convention(block) (JSValue) -> String = { options in
            let (maxSide, quality) = AlkuGramPluginManager.photoOptions(options)
            return AlkuGramPhotoEdits.jpeg(image, maxSide: maxSide, quality: quality)?.base64EncodedString() ?? ""
        }
        object.setObject(toBase64, forKeyedSubscript: "toBase64" as NSString)
        return object
    }

    private static func photoOptions(_ options: JSValue) -> (maxSide: CGFloat?, quality: CGFloat) {
        guard options.isObject else {
            return (nil, 0.87)
        }
        var maxSide: CGFloat?
        if let value = options.objectForKeyedSubscript("maxSide"), value.isNumber, value.toDouble().isFinite {
            maxSide = CGFloat(value.toDouble())
        }
        var quality: CGFloat = 0.87
        if let value = options.objectForKeyedSubscript("quality"), value.isNumber, value.toDouble().isFinite {
            quality = CGFloat(value.toDouble())
        }
        return (maxSide, quality)
    }

    /// What a handler answered: `false` cancels, `{caption, image, edit}` changes the photo, anything else keeps it.
    private func photoOutcome(_ value: JSValue, photo: AlkuGramHookPhoto, plugin: LoadedPlugin) -> AlkuGramPhotoHookOutcome {
        if value.isBoolean && !value.toBool() {
            return .cancel
        }
        guard value.isObject else {
            return .send(photo)
        }
        var photo = photo
        if let caption = value.objectForKeyedSubscript("caption"), caption.isString {
            photo.caption = caption.toString()
        }
        if let base64 = value.objectForKeyedSubscript("image"), !base64.isUndefined, !base64.isNull {
            guard base64.isString, let image = AlkuGramPhotoEdits.image(base64: base64.toString()) else {
                return .failure("\(plugin.info.name): \(alkuL("вместо фото пришло что-то другое", "the new image is not a picture", "返回的不是图片", "ما أُعيد ليس صورة"))")
            }
            photo.image = image
            photo.isImageChanged = true
        }
        if let edit = value.objectForKeyedSubscript("edit"), edit.isObject {
            return AlkuGramPluginManager.applyPhotoEdits(edit.isArray ? edit.toArray() : [edit.toDictionary() ?? [:]], to: photo, pluginName: plugin.info.name)
        }
        return .send(photo)
    }

    static func applyPhotoEdits(_ edits: [Any]?, to photo: AlkuGramHookPhoto, pluginName: String) -> AlkuGramPhotoHookOutcome {
        let items = (edits ?? []).map { $0 as? [String: Any] ?? [:] }
        if items.isEmpty {
            return .send(photo)
        }
        var photo = photo
        do {
            photo.image = try AlkuGramPhotoEdits.apply(items, to: photo.image)
        } catch let error as AlkuGramPhotoEdits.EditError {
            return .failure("\(pluginName): \(error.text)")
        } catch {
            return .failure("\(pluginName): \(error.localizedDescription)")
        }
        photo.isImageChanged = true
        return .send(photo)
    }

    /// On the JS queue. The callback gets `(error, base64)`.
    private func getPhoto(message: JSValue, options: JSValue, callback: JSValue) {
        guard let chatId = message.objectForKeyedSubscript("chatId"), chatId.isNumber, let messageId = message.objectForKeyedSubscript("id"), messageId.isNumber else {
            callback.call(withArguments: ["getPhoto: pass the message object"])
            return
        }
        let id = MessageId(peerId: PeerId(chatId.toNumber().int64Value), namespace: Namespaces.Message.Cloud, id: messageId.toInt32())
        let (maxSide, quality) = AlkuGramPluginManager.photoOptions(options)
        let finish: (String?, String?) -> Void = { [weak self] error, base64 in
            self?.jsQueue.async {
                callback.call(withArguments: [error ?? NSNull(), base64 ?? NSNull()])
            }
        }
        DispatchQueue.main.async {
            guard let context = self.accountContext else {
                finish("getPhoto: no account", nil)
                return
            }
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: id))
            |> deliverOnMainQueue).start(next: { message in
                guard let message, let image = alkuGramReadablePhoto(in: message) else {
                    finish("getPhoto: the message has no photo that can be read", nil)
                    return
                }
                let reference = AnyMediaReference.message(message: MessageReference(message._asMessage()), media: image)
                let _ = (alkuGramLoadPhoto(context: context, reference: reference, image: image, seconds: 60.0)
                |> deliverOn(alkuGramPhotoQueue)).start(next: { loaded in
                    if let base64 = loaded.flatMap({ AlkuGramPhotoEdits.jpeg($0, maxSide: maxSide, quality: quality) })?.base64EncodedString() {
                        finish(nil, base64)
                    } else {
                        finish("getPhoto: the photo can't be loaded", nil)
                    }
                })
            })
        }
    }

    private enum PromiseOutcome {
        case value(JSValue)
        case failure(String)
    }

    /// On the JS queue. Settles once: with the Promise's value, its rejection, or the timeout.
    private func awaitOutgoing(promise: JSValue, plugin: LoadedPlugin, timeout: Double, completion: @escaping (PromiseOutcome) -> Void) {
        var settled = false
        let finish: (PromiseOutcome) -> Void = { outcome in
            if settled {
                return
            }
            settled = true
            completion(outcome)
        }
        let name = plugin.info.name
        let onValue: @convention(block) (JSValue) -> Void = { value in
            finish(.value(value))
        }
        let onError: @convention(block) (JSValue) -> Void = { error in
            let text = error.isUndefined ? "" : (error.objectForKeyedSubscript("message")?.toString() ?? error.toString() ?? "")
            finish(.failure(alkuL("\(name): ошибка — \(text). Текст возвращён в поле ввода.", "\(name): error — \(text). The text is back in the composer.", "\(name)：错误 — \(text)。文本已回到输入框。", "\(name): خطأ — \(text). عاد النص إلى حقل الإدخال.")))
        }
        promise.invokeMethod("then", withArguments: [JSValue(object: onValue, in: plugin.context) as Any, JSValue(object: onError, in: plugin.context) as Any])
        self.jsQueue.asyncAfter(deadline: .now() + timeout) {
            finish(.failure(alkuL("\(name) не ответил за \(Int(timeout)) с. Текст возвращён в поле ввода.", "\(name) did not answer in \(Int(timeout)) s. The text is back in the composer.", "\(name) 在 \(Int(timeout)) 秒内未回复。文本已回到输入框。", "لم يرد \(name) خلال \(Int(timeout)) ث. عاد النص إلى حقل الإدخال.")))
        }
    }

    // MARK: - Settings pages and plugin menus

    /// Whether a JavaScript plugin registered a settings page.
    func hasSettings(id: String) -> Bool {
        return self.jsQueue.sync { self.loaded[id].map { $0.screens["settings"] != nil || $0.loomSettings != nil } ?? false }
    }

    /// A JavaScript plugin's settings page, for the plugins list.
    func settingsController(id: String, title: String, footerActions: [(title: String, destructive: Bool, action: () -> Void)]) -> ViewController? {
        guard let context = self.accountContext else {
            return nil
        }
        if let loom = self.loomSettingsController(id: id, title: title, footerActions: footerActions) {
            return loom
        }
        return alkuGramPluginSettingsController(context: context, title: title, source: self.screenSource(pluginId: id, screenId: "settings", footerActions: footerActions))
    }

    // MARK: - Loom screens

    private static func loomResponse(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    /// JS queue. `open {source, title, state}` → `{id}` or `{error}`; `settings {source}` → `{}` or `{error}`;
    /// `set {id, name, value}`; `close {id}`.
    private func handleLoom(plugin: LoadedPlugin, command: String, request: [String: Any]) -> String {
        let id = plugin.info.id
        switch command {
        case "open", "settings":
            let source = request["source"] as? String ?? ""
            let document: Document
            switch AlkuGramLoom.compile(source) {
            case let .success(value):
                document = value
            case let .failure(failure):
                return AlkuGramPluginManager.loomResponse(["error": failure.message])
            }
            if command == "settings" {
                plugin.loomSettings = document
                DispatchQueue.main.async { [weak self] in
                    self?.pluginsUpdated.putNext(Void())
                }
                return "{}"
            }
            plugin.nextLoomScreen += 1
            let screenId = "\(id)#\(plugin.nextLoomScreen)"
            let title = request["title"] as? String ?? plugin.info.name
            let state = request["state"] as? [String: Any] ?? [:]
            DispatchQueue.main.async { [weak self] in
                guard let self, let context = self.accountContext, let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
                    return
                }
                let controller = self.makeLoomController(context: context, plugin: id, screenId: screenId, title: title, document: document, state: state)
                if let composer = self.composer, composer.owner.value != nil {
                    self.loomCoveredComposer = (Weak<AnyObject>(controller), composer)
                }
                navigationController.pushViewController(controller)
            }
            return AlkuGramPluginManager.loomResponse(["id": screenId])
        case "set":
            guard let screenId = request["id"] as? String, let name = request["name"] as? String, screenId.hasPrefix(id + "#") else {
                return "{}"
            }
            let value = request["value"] ?? NSNull()
            DispatchQueue.main.async {
                AlkuGramLoom.shared.set(screenId: screenId, name: name, value: value)
            }
            return "{}"
        case "close":
            guard let screenId = request["id"] as? String, screenId.hasPrefix(id + "#") else {
                return "{}"
            }
            DispatchQueue.main.async {
                AlkuGramLoom.shared.close(screenId: screenId)
            }
            return "{}"
        default:
            return AlkuGramPluginManager.loomResponse(["error": "Unknown Loom command \(command)"])
        }
    }

    /// Main queue. Events go to the plugin's `__alkuLoomEvent(screen, name, args)` (the prelude), if it is still the
    /// same plugin instance that opened the screen.
    private func makeLoomController(context: AccountContext, plugin id: String, screenId: String, title: String, document: Document, state: [String: Any]) -> AlkuGramLoomController {
        let instance = self.jsQueue.sync { self.loaded[id].map { ObjectIdentifier($0) } }
        let deliver: (String, [Any]) -> Void = { [weak self] name, args in
            self?.jsQueue.async {
                guard let self, let plugin = self.loaded[id], ObjectIdentifier(plugin) == instance else {
                    return
                }
                plugin.context.objectForKeyedSubscript("__alkuLoomEvent")?.call(withArguments: [screenId, name, args])
            }
        }
        return AlkuGramLoom.shared.makeController(context: context, owner: id, screenId: screenId, title: title, document: document, state: state, onEvent: { name, args in
            deliver(name, args)
        }, onClose: {
            deliver("close", [])
        })
    }

    /// Main queue. The state comes from the plugin's `state` option (an object or a function) at opening time.
    private func loomSettingsController(id: String, title: String, footerActions: [(title: String, destructive: Bool, action: () -> Void)]) -> ViewController? {
        guard let context = self.accountContext else {
            return nil
        }
        let found: (Document, [String: Any])? = self.jsQueue.sync {
            guard let plugin = self.loaded[id], let document = plugin.loomSettings else {
                return nil
            }
            let raw = plugin.context.objectForKeyedSubscript("__alkuLoomSettingsState")?.call(withArguments: [])?.toString() ?? "{}"
            return (document, alkuGramJSONObject(raw) ?? [:])
        }
        guard let (document, state) = found else {
            return nil
        }
        let controller = self.makeLoomController(context: context, plugin: id, screenId: "\(id)#settings", title: title, document: document, state: state)
        controller.footerActions = footerActions
        return controller
    }

    /// Main queue.
    private func openScreen(pluginId: String, screenId: String, title: String) {
        guard let context = self.accountContext, let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
            return
        }
        navigationController.pushViewController(alkuGramPluginSettingsController(context: context, title: title, source: self.screenSource(pluginId: pluginId, screenId: screenId, footerActions: [])))
    }

    private func screenSource(pluginId: String, screenId: String, footerActions: [(title: String, destructive: Bool, action: () -> Void)]) -> AlkuGramPluginSettingsSource {
        return AlkuGramPluginSettingsSource(
            rows: { [weak self] in
                return self?.screenRows(pluginId: pluginId, screenId: screenId) ?? []
            },
            setValue: { [weak self] key, value in
                self?.screenSetValue(pluginId: pluginId, screenId: screenId, key: key, value: value)
            },
            click: { [weak self] index in
                self?.screenClick(pluginId: pluginId, screenId: screenId, index: index)
            },
            footerActions: footerActions
        )
    }

    /// Main queue; runs the plugin's row function on the JS queue.
    private func screenRows(pluginId: String, screenId: String) -> [[String: Any]] {
        let storageKey = self.storageKeyPrefix + pluginId
        return self.jsQueue.sync { () -> [[String: Any]] in
            guard let plugin = self.loaded[pluginId], let provider = plugin.screens[screenId] else {
                return []
            }
            var list: JSValue? = provider
            if provider.isObject, !provider.isArray, provider.hasProperty("call") {
                list = provider.call(withArguments: [])
            }
            guard let list, list.isArray, let count = list.objectForKeyedSubscript("length")?.toInt32() else {
                return []
            }
            let stored = UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]
            var rowValues: [JSValue] = []
            var rows: [[String: Any]] = []
            for index in 0 ..< Int(count) {
                guard let row = list.atIndex(index), row.isObject else {
                    continue
                }
                rowValues.append(row)
                func string(_ name: String) -> String? {
                    guard let value = row.objectForKeyedSubscript(name), !value.isUndefined, !value.isNull else {
                        return nil
                    }
                    return value.toString()
                }
                var item: [String: Any] = ["type": string("type") ?? "text", "text": string("text") ?? string("title") ?? ""]
                if let subtext = string("subtext") {
                    item["subtext"] = subtext
                }
                if let key = string("key") {
                    item["key"] = key
                    if let value = stored[key] {
                        item["value"] = value
                    } else if let fallback = row.objectForKeyedSubscript("default"), !fallback.isUndefined, !fallback.isNull, let object = fallback.toObject() {
                        item["value"] = object
                    }
                }
                if let items = row.objectForKeyedSubscript("items"), items.isArray, let array = items.toArray() {
                    item["items"] = array.map { "\($0)" }
                }
                rows.append(item)
            }
            plugin.lastRows[screenId] = rowValues
            return rows
        }
    }

    private func screenSetValue(pluginId: String, screenId: String, key: String, value: Any) {
        let storageKey = self.storageKeyPrefix + pluginId
        var dict = UserDefaults.standard.dictionary(forKey: storageKey) ?? [:]
        dict[key] = value
        UserDefaults.standard.set(dict, forKey: storageKey)
        self.jsQueue.async {
            guard let plugin = self.loaded[pluginId], let rows = plugin.lastRows[screenId] else {
                return
            }
            for row in rows where row.objectForKeyedSubscript("key")?.toString() == key {
                if let onChange = row.objectForKeyedSubscript("onChange"), !onChange.isUndefined, !onChange.isNull {
                    onChange.call(withArguments: [value])
                }
            }
        }
    }

    private func screenClick(pluginId: String, screenId: String, index: Int) {
        self.jsQueue.async {
            guard let plugin = self.loaded[pluginId], let rows = plugin.lastRows[screenId], index < rows.count else {
                return
            }
            if let onClick = rows[index].objectForKeyedSubscript("onClick"), !onClick.isUndefined, !onClick.isNull {
                onClick.call(withArguments: [])
            }
        }
    }

    /// Main queue. `kind`: alert, confirm (completes with true/false), prompt (with the text or nil).
    private func presentDialog(kind: String, title: String, text: String, initial: String?, completion: @escaping (Any?) -> Void) {
        guard let context = self.accountContext, let window = context.sharedContext.mainWindow else {
            completion(nil)
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        switch kind {
        case "prompt":
            window.present(promptController(context: context, text: title, subtitle: text.isEmpty ? nil : text, value: initial, apply: { value in
                completion(value)
            }), on: .root)
        case "confirm":
            window.present(textAlertController(context: context, title: title.isEmpty ? nil : title, text: text, actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: { completion(false) }),
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: { completion(true) })
            ]), on: .root)
        default:
            window.present(textAlertController(context: context, title: title.isEmpty ? nil : title, text: text, actions: [
                TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: { completion(true) })
            ]), on: .root)
        }
    }

    // MARK: - Composer

    /// Called by the chat on screen. `owner` is the chat controller; only it can clear its registration.
    func setActiveComposer(owner: AnyObject, chatId: Int64, get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.composer = (Weak(owner), chatId, get, set)
    }

    func clearActiveComposer(owner: AnyObject) {
        if self.composer?.owner.value === owner {
            self.composer = nil
        }
    }

    private func activeComposer() -> (chatId: Int64, get: () -> String, set: (String) -> Void)? {
        if let composer = self.composer, composer.owner.value != nil {
            return (composer.chatId, composer.get, composer.set)
        }
        if let covered = self.loomCoveredComposer, covered.screen.value != nil, covered.composer.owner.value != nil {
            return (covered.composer.chatId, covered.composer.get, covered.composer.set)
        }
        return nil
    }

    /// Main queue. With a chat id, only that chat's composer is changed.
    private func setComposerText(_ text: String, chatId: Int64?, onlyIfEmpty: Bool = false) {
        guard let composer = self.activeComposer() else {
            if onlyIfEmpty {
                UIPasteboard.general.string = text
            }
            return
        }
        if let chatId, composer.chatId != chatId {
            if onlyIfEmpty {
                UIPasteboard.general.string = text
            }
            return
        }
        if onlyIfEmpty && !composer.get().isEmpty {
            UIPasteboard.general.string = text
            return
        }
        composer.set(text)
    }

    // MARK: - fetch

    /// On the JS queue. `request` is `{url, method, headers, body, timeout}`; the callback gets
    /// `(error, status, headers, body, url, base64)`; `base64` only when the body isn't text (a picture).
    private func performFetch(request: JSValue, callback: JSValue) {
        let urlString = request.objectForKeyedSubscript("url")?.toString() ?? ""
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            callback.call(withArguments: ["Invalid URL: \(urlString)"])
            return
        }
        var timeout = 20.0
        if let value = request.objectForKeyedSubscript("timeout"), value.isNumber {
            timeout = min(60.0, max(1.0, value.toDouble() / 1000.0))
        }
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        urlRequest.httpMethod = (request.objectForKeyedSubscript("method")?.toString() ?? "GET").uppercased()
        if let headers = request.objectForKeyedSubscript("headers")?.toDictionary() {
            for (key, value) in headers {
                urlRequest.setValue("\(value)", forHTTPHeaderField: "\(key)")
            }
        }
        if let body = request.objectForKeyedSubscript("body"), body.isString, let text = body.toString() {
            urlRequest.httpBody = text.data(using: .utf8)
        }
        let maxBytes = 8 * 1024 * 1024
        URLSession.shared.dataTask(with: urlRequest, completionHandler: { [weak self] data, response, error in
            guard let self else {
                return
            }
            self.jsQueue.async {
                if let error {
                    callback.call(withArguments: [error.localizedDescription])
                    return
                }
                let http = response as? HTTPURLResponse
                var headers: [String: String] = [:]
                for (key, value) in http?.allHeaderFields ?? [:] {
                    headers["\(key)".lowercased()] = "\(value)"
                }
                let bytes = data ?? Data()
                if bytes.count > maxBytes {
                    callback.call(withArguments: ["Response too large"])
                    return
                }
                let text = String(data: bytes, encoding: .utf8)
                let body = text ?? String(decoding: bytes, as: UTF8.self)
                let base64: Any = text == nil ? bytes.base64EncodedString() : NSNull()
                callback.call(withArguments: [NSNull(), http?.statusCode ?? 0, headers, body, http?.url?.absoluteString ?? urlString, base64])
            }
        }).resume()
    }

    private func dispatchIncoming(_ message: Message) {
        self.jsQueue.async {
            for plugin in self.loaded.values where !plugin.incoming.isEmpty || !plugin.incomingPhoto.isEmpty {
                let object = self.messageObject(message, in: plugin.context)
                for handler in plugin.incoming {
                    handler.call(withArguments: [object])
                }
                if let photo = object.objectForKeyedSubscript("photo"), photo.isObject {
                    for handler in plugin.incomingPhoto {
                        handler.call(withArguments: [object])
                    }
                }
            }
        }
    }

    func messageActions() -> [(title: String, run: (Message) -> Void)] {
        return self.javaScriptMessageActions() + AlkuGramPythonPlugins.shared.messageActions()
    }

    private func javaScriptMessageActions() -> [(title: String, run: (Message) -> Void)] {
        return self.jsQueue.sync {
            var result: [(title: String, run: (Message) -> Void)] = []
            for plugin in self.loaded.values.sorted(by: { $0.info.id < $1.info.id }) {
                for action in plugin.actions {
                    let handler = action.handler
                    result.append((action.title, { [weak self] message in
                        guard let self else {
                            return
                        }
                        self.jsQueue.async {
                            handler.call(withArguments: [self.messageObject(message, in: plugin.context)])
                        }
                    }))
                }
            }
            return result
        }
    }

    // MARK: - Native actions

    private func sendMessage(peerValue: Int64, text: String, replyToId: Int32?) {
        guard let context = self.accountContext, !text.isEmpty else {
            return
        }
        let peerId = PeerId(peerValue)
        let reply = replyToId.flatMap { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0), quote: nil, innerSubject: nil) }
        let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
    }

    private func react(peerValue: Int64, messageId: Int32, emoji: String) {
        guard let context = self.accountContext else {
            return
        }
        let id = MessageId(peerId: PeerId(peerValue), namespace: Namespaces.Message.Cloud, id: messageId)
        context.engine.messages.setMessageReactions(ids: [id], reactions: emoji.isEmpty ? [] : [.builtin(emoji)])
    }

    private func jsJSON(_ value: Any?, in context: JSContext) -> JSValue {
        guard let value else {
            return JSValue(nullIn: context)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]), let text = String(data: data, encoding: .utf8) else {
            return JSValue(nullIn: context)
        }
        return context.objectForKeyedSubscript("JSON")?.invokeMethod("parse", withArguments: [text]) ?? JSValue(nullIn: context)
    }

    private func showToast(_ text: String) {
        guard let context = self.accountContext else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), on: .root)
    }
}

/// AlkuGram: JavaScript side of the plugin API — `fetch` (a Promise like the web one, text/JSON bodies) and
/// `AlkuGram.getInputText()` as a Promise. Evaluated in every plugin's context before the plugin.
private let alkuGramPluginPrelude = """
(function () {
  var nativeFetch = __alkuNativeFetch;
  var nativeGetInput = __alkuGetInputText;
  function makeHeaders(map) {
    return {
      get: function (name) { var v = map[String(name).toLowerCase()]; return v === undefined ? null : v; },
      has: function (name) { return map[String(name).toLowerCase()] !== undefined; },
      forEach: function (fn) { Object.keys(map).forEach(function (k) { fn(map[k], k); }); },
      raw: map
    };
  }
  globalThis.fetch = function (input, init) {
    init = init || {};
    var url = typeof input === "string" ? input : (input && input.url);
    var body = init.body;
    var headers = Object.assign({}, init.headers || {});
    if (body !== undefined && body !== null && typeof body !== "string") {
      body = JSON.stringify(body);
      if (!Object.keys(headers).some(function (k) { return k.toLowerCase() === "content-type"; })) {
        headers["Content-Type"] = "application/json";
      }
    }
    return new Promise(function (resolve, reject) {
      nativeFetch({ url: url, method: init.method || "GET", headers: headers, body: body, timeout: init.timeout }, function (error, status, responseHeaders, text, finalUrl, base64) {
        if (error) { reject(new TypeError(String(error))); return; }
        resolve({
          status: status, ok: status >= 200 && status < 300, url: finalUrl,
          headers: makeHeaders(responseHeaders || {}),
          text: function () { return Promise.resolve(text); },
          base64: function () { return base64 ? Promise.resolve(base64) : Promise.reject(new TypeError("The response is text")); },
          json: function () { return new Promise(function (ok, fail) { try { ok(JSON.parse(text)); } catch (e) { fail(e); } }); }
        });
      });
    });
  };
  AlkuGram.fetch = globalThis.fetch;
  AlkuGram.getInputText = function () {
    return new Promise(function (resolve) { nativeGetInput(function (text, chatId) { resolve(text); }); });
  };
  var nativeGetPhoto = __alkuGetPhoto;
  AlkuGram.getPhoto = function (message, options) {
    return new Promise(function (resolve, reject) {
      nativeGetPhoto(message, options || {}, function (error, data) { if (error) { reject(new Error(String(error))); } else { resolve(data); } });
    });
  };
  var nativeDialog = __alkuDialog;
  function dialog(kind, title, text, initial) {
    return new Promise(function (resolve) { nativeDialog(kind, String(title || ""), String(text || ""), initial, resolve); });
  }
  AlkuGram.ui.alert = function (title, text) { return dialog("alert", title, text); };
  AlkuGram.ui.confirm = function (title, text) { return dialog("confirm", title, text); };
  AlkuGram.ui.prompt = function (title, text, initial) { return dialog("prompt", title, text, initial === undefined ? undefined : String(initial)); };
  AlkuGram.setSetting = function (key, value) { AlkuGram.storage.set(key, value); };
  // Loom screens: Loom source rendered natively. The document talks back with emit(name, …): the event goes to
  // options.onEvent(name, args, screen); emit("setting", key, value) also saves the plugin setting.
  var nativeLoom = __alkuLoom;
  var loomScreens = {};
  var loomSettingsOptions = null;
  function loomCall(command, payload) {
    var reply = JSON.parse(nativeLoom(command, JSON.stringify(payload)) || "{}");
    if (reply.error) { throw new Error("Loom: " + reply.error); }
    return reply;
  }
  function loomHandle(id) {
    return {
      id: id,
      set: function (name, value) { loomCall("set", { id: id, name: String(name), value: value === undefined ? null : value }); },
      close: function () { loomCall("close", { id: id }); }
    };
  }
  globalThis.__alkuLoomEvent = function (id, name, args) {
    var options = loomScreens[id] || (/#settings$/.test(id) ? loomSettingsOptions : null);
    if (!options) { return; }
    if (name === "setting" && args.length >= 2) { AlkuGram.storage.set(String(args[0]), args[1]); }
    if (name === "close") {
      delete loomScreens[id];
      if (options.onClose) { options.onClose(); }
      return;
    }
    if (options.onEvent) { options.onEvent(name, args, loomHandle(id)); }
  };
  globalThis.__alkuLoomSettingsState = function () {
    var state = loomSettingsOptions && loomSettingsOptions.state;
    if (typeof state === "function") { state = state(); }
    return JSON.stringify(state || {});
  };
  AlkuGram.ui.openLoom = function (source, options) {
    options = options || {};
    var state = typeof options.state === "function" ? options.state() : (options.state || {});
    var reply = loomCall("open", { source: String(source), title: options.title, state: state });
    loomScreens[reply.id] = options;
    return loomHandle(reply.id);
  };
  function nativeUI(command, enabled, values) {
    __alkuNativeUI(command, JSON.stringify({ enabled: enabled, values: values || {} }));
  }
  AlkuGram.ui.setFestive = function (values) { nativeUI("festive", true, values); };
  AlkuGram.ui.clearFestive = function () { nativeUI("festive", false); };
  AlkuGram.ui.setParticles = function (values) { nativeUI("ui_particles", true, values); };
  AlkuGram.ui.clearParticles = function () { nativeUI("ui_particles", false); };
  AlkuGram.ui.setFilter = function (values) { nativeUI("ui_filter", true, values); };
  AlkuGram.ui.clearFilter = function () { nativeUI("ui_filter", false); };
  AlkuGram.ui.setFlow = function (values) { nativeUI("ui_flow", true, values); };
  AlkuGram.ui.clearFlow = function () { nativeUI("ui_flow", false); };
  AlkuGram.settingsLoom = function (source, options) {
    loomCall("settings", { source: String(source) });
    loomSettingsOptions = options || {};
  };
  var nativePlayer = __alkuPlayer;
  var playerHandlers = { buttons: {}, providers: {}, listener: null, callbacks: {}, next: 0 };
  function playerCall(command, payload) {
    var raw = nativePlayer("player." + command, JSON.stringify(payload || {}));
    return raw ? JSON.parse(raw) : null;
  }
  function playerAwait(command, payload) {
    return new Promise(function (resolve) {
      playerHandlers.next += 1;
      payload.token = playerHandlers.next;
      playerHandlers.callbacks[payload.token] = resolve;
      playerCall(command, payload);
    });
  }
  function control(action, value) { playerCall("control", { action: action, value: value }); }
  AlkuGram.player = {
    setStyle: function (style) {
      var values = {};
      Object.keys(style || {}).forEach(function (key) {
        var snake = key.replace(/[A-Z]/g, function (c) { return "_" + c.toLowerCase(); });
        values[snake] = style[key];
      });
      if (Object.keys(values).length === 0) { values.background = "cover"; }
      playerCall("style", { values: values });
    },
    clearStyle: function () { playerCall("style", { values: {} }); },
    addButton: function (id, title, onClick, options) {
      playerHandlers.buttons[String(id)] = onClick;
      playerCall("add_button", { id: String(id), title: String(title), icon: options && options.icon });
    },
    removeButton: function (id) {
      delete playerHandlers.buttons[String(id)];
      playerCall("remove_button", { id: String(id) });
    },
    on: function (fn, options) {
      playerHandlers.listener = fn;
      playerCall("listen", { enabled: true, position: !!(options && options.position) });
    },
    off: function () { playerHandlers.listener = null; playerCall("listen", { enabled: false }); },
    current: function () { var data = playerCall("current"); return data && data.track ? data : null; },
    info: function () { return playerCall("info"); },
    play: function () { control("play"); },
    pause: function () { control("pause"); },
    toggle: function () { control("toggle"); },
    next: function () { control("next"); },
    previous: function () { control("previous"); },
    seek: function (seconds) { control("seek", Number(seconds)); },
    stop: function () { control("stop"); },
    registerProvider: function (provider) {
      var id = String(provider.id);
      playerHandlers.providers[id] = provider;
      playerCall("register_provider", { id: id, name: String(provider.name || id), icon: provider.icon, resolve: typeof provider.resolve === "function" });
    },
    unregisterProvider: function (id) {
      delete playerHandlers.providers[String(id)];
      playerCall("unregister_provider", { id: String(id) });
    },
    openSearch: function (providerId, query) { playerCall("open_search", { provider: providerId, query: query }); },
    addTab: function (providerId) { playerCall("add_tab", { provider: providerId }); },
    removeTab: function (providerId) { playerCall("remove_tab", { provider: providerId }); },
    playTracks: function (tracks, options) {
      options = options || {};
      playerCall("play", { tracks: tracks, start: options.start || 0, provider: options.provider, open: options.open !== false });
    },
    sendTrack: function (track, options) {
      options = options || {};
      return playerAwait("send", { track: track, peer: options.peer, provider: options.provider });
    },
    openAuth: function (url, callbackScheme, options) {
      return playerAwait("auth", { url: String(url), scheme: callbackScheme, ephemeral: !!(options && options.ephemeral) }).then(function (result) {
        if (result && result.url) { return result.url; }
        throw new Error((result && result.error) || "failed");
      });
    },
    openUrl: function (url) { playerCall("open_url", { url: String(url) }); }
  };
  // Called by the app: runs the plugin's own function for the player and reports what it returned.
  globalThis.__alkuPlayerInvoke = function (json, done) {
    var data = JSON.parse(json);
    function finish(value) { done(value === undefined || value === null ? "" : JSON.stringify(value)); }
    function fail(error) { done(JSON.stringify({ error: String((error && error.message) || error) })); }
    try {
      if (data.kind === "search" || data.kind === "resolve") {
        var provider = playerHandlers.providers[data.provider];
        if (!provider) { fail("no such service"); return; }
        var result = data.kind === "search" ? provider.search(data.query, data.page) : (provider.resolve ? provider.resolve(data.track) : null);
        Promise.resolve(result).then(function (value) { finish(data.kind === "search" ? (value || []) : value); }, fail);
        return;
      }
      if (data.kind === "button") {
        var onClick = playerHandlers.buttons[data.id];
        if (onClick) { onClick(data.track); }
      } else if (data.kind === "event") {
        if (playerHandlers.listener) { playerHandlers.listener(data.event, data.data); }
      } else if (data.kind === "callback") {
        var callback = playerHandlers.callbacks[data.token];
        delete playerHandlers.callbacks[data.token];
        if (callback) { callback(data.result); }
      }
    } catch (e) {
      console.log("player " + data.kind + ": " + e);
    }
    finish(null);
  };
  globalThis.sleep = function (ms) {
    return new Promise(function (resolve) { setTimeout(resolve, ms); });
  };
})();
"""

/// Plugin examples shown in the plugins menu.
var alkuGramPluginExamples: [(title: String, source: String)] {
    return [
    (alkuL("Исправление текста (.rdc)", "Text fixer (.rdc)", "文本修正 (.rdc)", "تصحيح النص (.rdc)"), """
    // @name Исправление текста
    // @id text-fixer
    // @version 1.0
    // @description .rdc текст — отправляет текст во внешний API и подставляет исправленный вариант
    // @author AlkuGram

    AlkuGram.settings([
      { type: "header", text: "API" },
      { type: "input", key: "api_url", text: "Адрес API", default: "https://httpbin.org/post" },
      { type: "input", key: "api_key", text: "Ключ (если нужен)", default: "" },
      { type: "divider", text: "Плагин отправляет {\\"text\\": ...} POST-запросом и берёт поле text из ответа." }
    ]);

    AlkuGram.onOutgoing(async function (text) {
      if (!text.startsWith(".rdc ")) return text;
      var source = text.slice(5);
      var headers = {};
      var key = AlkuGram.getSetting("api_key", "");
      if (key) headers["Authorization"] = "Bearer " + key;
      var response = await fetch(AlkuGram.getSetting("api_url", "https://httpbin.org/post"), {
        method: "POST", headers: headers, body: { text: source }
      });
      if (!response.ok) throw new Error("HTTP " + response.status);
      var data = await response.json();
      // httpbin echoes the request; a real API returns { text: "..." }.
      var fixed = data.text || (data.json && data.json.text);
      if (!fixed) throw new Error("в ответе нет text");
      return fixed;
    }, { timeout: 20000 });
    """),
    (alkuL("Команды", "Commands", "命令", "الأوامر"), """
    // @name Команды
    // @id commands
    // @version 1.0
    // @description .shrug, .calc 2+2, .upper текст, .rev текст в поле ввода
    // @author AlkuGram

    AlkuGram.onOutgoing(function (text) {
      if (text === ".shrug") return "¯\\\\_(ツ)_/¯";
      if (text.startsWith(".calc ")) {
        var expr = text.slice(6);
        if (!/^[0-9+\\-*/(). ,%]+$/.test(expr)) return text;
        try { return expr + " = " + Function("return (" + expr + ")")(); } catch (e) { return text; }
      }
      if (text.startsWith(".upper ")) return text.slice(7).toUpperCase();
      if (text.startsWith(".rev ")) return text.slice(5).split("").reverse().join("");
      return text;
    });
    """),
    (alkuL("Ключевые слова", "Keywords", "关键词", "الكلمات المفتاحية"), """
    // @name Ключевые слова
    // @id keywords
    // @version 1.0
    // @description Уведомление, если во входящем есть «срочно» или ваше имя; пункт «Сколько символов»
    // @author AlkuGram

    var words = ["срочно", "urgent"];

    AlkuGram.onIncoming(function (m) {
      var text = (m.text || "").toLowerCase();
      for (var i = 0; i < words.length; i++) {
        if (text.indexOf(words[i]) !== -1) {
          AlkuGram.notify("⚡️ " + (m.chatTitle || "Сообщение"), (m.fromName ? m.fromName + ": " : "") + m.text);
          return;
        }
      }
    });

    AlkuGram.addMessageAction("Сколько символов", function (m) {
      var text = m.text || "";
      var words = text.trim() ? text.trim().split(/\\s+/).length : 0;
      AlkuGram.toast(text.length + " символов, " + words + " слов");
    });
    """),
    (alkuL("exteraGram .plugin", "exteraGram .plugin", "exteraGram .plugin", "exteraGram .plugin"), #"""
    __id__ = "alkugram_text_tools"
    __name__ = "Text Tools (.plugin)"
    __description__ = ".up текст, .rev текст, .cancel; пункт «Посчитать слова»"
    __author__ = "AlkuGram"
    __version__ = "1.0.0"

    import re
    from base_plugin import BasePlugin, HookResult, HookStrategy, MenuItemData, MenuItemType
    from ui.settings import Header, Switch, Input
    from ui.bulletin import BulletinHelper

    class TextToolsPlugin(BasePlugin):
        def on_plugin_load(self):
            self.add_on_send_message_hook()
            self.add_menu_item(MenuItemData(menu_type=MenuItemType.MESSAGE_CONTEXT_MENU, text="Посчитать слова", on_click=self.count_words))

        def create_settings(self):
            return [
                Header(text="Команды"),
                Switch(key="enabled", text="Обрабатывать команды", default=True),
                Input(key="prefix", text="Префикс", default="."),
            ]

        def count_words(self, context):
            text = context.get("message").messageOwner.message
            BulletinHelper.show_info(str(len(re.findall(r"\w+", text))) + " слов")

        def on_send_message_hook(self, account, params):
            if not self.get_setting("enabled", True) or not isinstance(params.message, str):
                return HookResult()
            prefix = self.get_setting("prefix", ".")
            text = params.message
            if text == prefix + "cancel":
                BulletinHelper.show_info("Отправка отменена плагином")
                return HookResult(strategy=HookStrategy.CANCEL)
            if text.startswith(prefix + "up "):
                params.message = text[len(prefix) + 3:].upper()
            elif text.startswith(prefix + "rev "):
                params.message = text[len(prefix) + 4:][::-1]
            else:
                return HookResult()
            return HookResult(strategy=HookStrategy.MODIFY, params=params)
    """#)
    ]
}

extension AlkuGramPluginManager: AlkuGramPluginMusicRuntime {
    /// Runs `__alkuPlayerInvoke` (the prelude) in the plugin's context, which calls the plugin's own function for the
    /// player and settles its Promise. A function that never settles is given up on after 30 seconds.
    func invokePlayerCallback(owner: String, payload: [String: Any], completion: ((Any?) -> Void)?) {
        let text = alkuGramJSONString(payload)
        self.jsQueue.async {
            guard let plugin = self.loaded[owner], let invoke = plugin.context.objectForKeyedSubscript("__alkuPlayerInvoke"), invoke.isObject else {
                if let completion {
                    DispatchQueue.main.async {
                        completion(nil)
                    }
                }
                return
            }
            var finished = false
            let finish: (Any?) -> Void = { value in
                guard !finished else {
                    return
                }
                finished = true
                if let completion {
                    DispatchQueue.main.async {
                        completion(value)
                    }
                }
            }
            let done: @convention(block) (String) -> Void = { result in
                finish(result.isEmpty ? nil : try? JSONSerialization.jsonObject(with: Data(result.utf8), options: [.fragmentsAllowed]))
            }
            invoke.call(withArguments: [text, JSValue(object: done, in: plugin.context) as Any])
            self.jsQueue.asyncAfter(deadline: .now() + 30.0) {
                finish(["error": "timeout"])
            }
        }
    }
}
