import Foundation
import UIKit
import AuthenticationServices
import WebKit
import SafariServices
import SwiftSignalKit
import TelegramCore
import Display
import AccountContext
import TelegramPresentationData
import TelegramUIPreferences
import UndoUI
import UniversalMediaPlayer
import TelegramAccountAuxiliaryMethods
import MusicAlbumArtResources

/// AlkuGram: the music player API for plugins — Python `alkugram_player` and JavaScript `AlkuGram.player`, which
/// reach it through the same commands (`handle(owner:command:request:)`).
///
/// A plugin can restyle the player, add buttons to it, follow what it plays, and bring tracks from a music service
/// (search, play them as a Telegram playlist, send one to a chat as audio, log in to the service). Everything is tied
/// to the plugin that asked (its owner id) and goes away with it: `removeAll(owner:)` runs when it is unloaded,
/// turned off, reloaded or deleted.
///
/// The music-service half is off in App Store builds (guideline 5.2.3: no downloading media from third-party sources).
final class AlkuGramPluginMusic {
    static let shared = AlkuGramPluginMusic()

    struct Button: Equatable {
        let owner: String
        let id: String
        let title: String
        let icon: String?
    }

    struct Provider: Equatable {
        let owner: String
        let id: String
        let name: String
        let icon: String?
        let hasResolve: Bool

        var key: String {
            return self.owner + "/" + self.id
        }
    }

    /// Posted on the main queue when the buttons or providers change.
    static let didChangeNotification = Notification.Name("AlkuGramPluginMusicDidChange")

    // Main queue.
    private(set) var buttons: [Button] = []
    private(set) var providers: [Provider] = []
    private var listeners: [String: Bool] = [:]
    private var authSessions: [String: [ASWebAuthenticationSession]] = [:]
    private var webLogins: [String: [AlkuGramWebLoginController]] = [:]
    private var downloads: [String: [URLSessionTask]] = [:]
    private var playlistCounter: Int64 = 0
    private weak var currentPlaylist: AlkuGramPluginPlaylist?

    private var stateDisposable: Disposable?
    /// Set by the first player command of any plugin; from then on the player state is followed.
    private var isObserving = false
    private weak var observedContext: AccountContext?
    private var positionTimer: SwiftSignalKit.Timer?
    private var lastTrackKey: String?
    private var lastPlaying: Bool?
    private var lastState: (track: [String: Any], playing: Bool, position: Double, duration: Double, rate: Double, generation: Double)?

    /// What `current()` returns; read from the plugins' queues, so behind a lock.
    private let snapshotLock = NSLock()
    private var snapshot: [String: Any]?

    private let authPresentation = AlkuGramAuthPresentation()

    private init() {
    }

    var accountContext: AccountContext? {
        #if ALKUGRAM_APPSTORE
        return nil
        #else
        return AlkuGramPythonPlugins.shared.accountContext
        #endif
    }

    private static func jsonString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Dialog id the plugin API uses: a user's id, a group's negated id, and -100… for channels and supergroups.
    static func dialogId(_ peerId: EnginePeer.Id) -> Int64 {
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

    static func peerId(dialogId: Int64) -> EnginePeer.Id? {
        if dialogId > 0 {
            return EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(dialogId))
        } else if dialogId <= -1000000000000 {
            return EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(-dialogId - 1000000000000))
        } else if dialogId < 0 {
            return EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(-dialogId))
        }
        return nil
    }

    static var providersAllowed: Bool {
        return !AlkuGramSettingsStore.isAppStoreBuild
    }

    // MARK: - Commands (any queue)

    /// `request` is the command's JSON payload. Returns the command's JSON result, if it has one. Never waits for
    /// the main queue, so it is safe from the plugins' own queues.
    func handle(owner: String, command: String, request: [String: Any]) -> String? {
        switch command {
        case "player.current":
            self.snapshotLock.lock()
            let snapshot = self.snapshot
            self.snapshotLock.unlock()
            if snapshot == nil {
                // The first call may come before anything else started following the player.
                DispatchQueue.main.async {
                    if !self.isObserving {
                        self.isObserving = true
                        self.updateObserving()
                    }
                }
            }
            return AlkuGramPluginMusic.jsonString(snapshot.map(AlkuGramPluginMusic.withLivePosition) ?? [:])
        case "player.info":
            return AlkuGramPluginMusic.jsonString(["providers": AlkuGramPluginMusic.providersAllowed, "app_store": AlkuGramSettingsStore.isAppStoreBuild])
        default:
            break
        }
        DispatchQueue.main.async {
            self.perform(owner: owner, command: command, request: request)
        }
        return nil
    }

    private func perform(owner: String, command: String, request: [String: Any]) {
        guard !owner.isEmpty else {
            return
        }
        if !self.isObserving {
            self.isObserving = true
            self.updateObserving()
        }
        switch command {
        case "player.style":
            let values = request["values"] as? [String: Any]
            AlkuGramPlayerStyleStore.shared.set(owner: owner, style: values.flatMap(AlkuGramPluginMusic.parseStyle))
        case "player.add_button":
            guard let id = request["id"] as? String, !id.isEmpty else {
                return
            }
            let button = Button(owner: owner, id: id, title: request["title"] as? String ?? id, icon: request["icon"] as? String)
            if let index = self.buttons.firstIndex(where: { $0.owner == owner && $0.id == id }) {
                self.buttons[index] = button
            } else {
                self.buttons.append(button)
            }
            self.notifyChanged()
        case "player.remove_button":
            let id = request["id"] as? String
            self.buttons.removeAll(where: { $0.owner == owner && (id == nil || $0.id == id) })
            self.notifyChanged()
        case "player.listen":
            if request["enabled"] as? Bool ?? true {
                self.listeners[owner] = request["position"] as? Bool ?? false
            } else {
                self.listeners.removeValue(forKey: owner)
            }
            self.updateObserving()
        case "player.control":
            self.control(action: request["action"] as? String ?? "", value: (request["value"] as? NSNumber)?.doubleValue)
        case "player.register_provider":
            guard AlkuGramPluginMusic.providersAllowed, let id = request["id"] as? String, !id.isEmpty else {
                return
            }
            let provider = Provider(owner: owner, id: id, name: request["name"] as? String ?? id, icon: request["icon"] as? String, hasResolve: request["resolve"] as? Bool ?? false)
            if let index = self.providers.firstIndex(where: { $0.key == provider.key }) {
                self.providers[index] = provider
            } else {
                self.providers.append(provider)
            }
            self.notifyChanged()
        case "player.unregister_provider":
            let id = request["id"] as? String
            self.providers.removeAll(where: { $0.owner == owner && (id == nil || $0.id == id) })
            self.notifyChanged()
        case "player.add_tab", "player.remove_tab":
            let id = request["provider"] as? String
            guard AlkuGramPluginMusic.providersAllowed, let provider = self.providers.first(where: { $0.owner == owner && (id == nil || $0.id == id) }) else {
                self.showToast(alkuL("Сервис не найден", "No such music service", "无此音乐服务", "لا توجد خدمة موسيقى كهذه"))
                return
            }
            if command == "player.add_tab" {
                self.addTab(provider: provider)
            } else {
                self.removeTab(provider: provider)
            }
        case "player.open_search":
            let id = request["provider"] as? String
            let provider = self.providers.first(where: { $0.owner == owner && (id == nil || $0.id == id) })
            if let provider {
                self.openSearch(provider: provider, query: request["query"] as? String)
            } else {
                self.showToast(alkuL("Сервис не найден", "No such music service", "无此音乐服务", "لا توجد خدمة موسيقى كهذه"))
            }
        case "player.play":
            guard AlkuGramPluginMusic.providersAllowed else {
                self.showToast(alkuL("В этой версии AlkuGram недоступно", "Not available in this AlkuGram version", "此 AlkuGram 版本不可用", "غير متاح في إصدار AlkuGram هذا"))
                return
            }
            let tracks = (request["tracks"] as? [[String: Any]] ?? []).compactMap { AlkuGramPluginTrack(raw: $0) }
            let start = (request["start"] as? NSNumber)?.intValue ?? 0
            self.play(owner: owner, providerId: request["provider"] as? String, tracks: tracks, start: start, openPlayer: request["open"] as? Bool ?? true)
        case "player.send":
            let token = request["token"]
            guard AlkuGramPluginMusic.providersAllowed else {
                self.callback(owner: owner, token: token, result: ["error": "unavailable"])
                return
            }
            guard let raw = request["track"] as? [String: Any], let track = AlkuGramPluginTrack(raw: raw) else {
                self.callback(owner: owner, token: token, result: ["error": "invalid track"])
                return
            }
            let peer = (request["peer"] as? NSNumber)?.int64Value
            self.send(owner: owner, providerId: request["provider"] as? String, track: track, dialogId: peer, completion: { [weak self] result in
                self?.callback(owner: owner, token: token, result: result)
            })
        case "player.auth":
            let token = request["token"]
            guard let urlString = request["url"] as? String, let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
                self.callback(owner: owner, token: token, result: ["error": "invalid url"])
                return
            }
            let callbackScheme = (request["scheme"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            self.authenticate(owner: owner, url: url, callbackScheme: callbackScheme, ephemeral: request["ephemeral"] as? Bool ?? false, completion: { [weak self] result in
                self?.callback(owner: owner, token: token, result: result)
            })
        case "player.open_url":
            if let urlString = request["url"] as? String, let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                self.accountContext?.sharedContext.mainWindow?.presentNative(SFSafariViewController(url: url))
            }
        default:
            Logger.shared.log("AlkuGramPlayer", "unknown command \(command)")
        }
    }

    /// Main queue. Everything the plugin set up goes away.
    func removeAll(owner: String) {
        AlkuGramPlayerStyleStore.shared.set(owner: owner, style: nil)
        let hadUI = self.buttons.contains(where: { $0.owner == owner }) || self.providers.contains(where: { $0.owner == owner })
        self.buttons.removeAll(where: { $0.owner == owner })
        self.providers.removeAll(where: { $0.owner == owner })
        if self.listeners.removeValue(forKey: owner) != nil {
            self.updateObserving()
        }
        for login in self.webLogins.removeValue(forKey: owner) ?? [] {
            login.finish(nil)
        }
        for session in self.authSessions.removeValue(forKey: owner) ?? [] {
            session.cancel()
        }
        for task in self.downloads.removeValue(forKey: owner) ?? [] {
            task.cancel()
        }
        if let playlist = self.currentPlaylist, playlist.owner == owner, let context = self.accountContext {
            // The tracks came from the plugin's service; they stop with it.
            context.sharedContext.mediaManager.setPlaylist(nil, type: .music, control: .playback(.pause))
            self.currentPlaylist = nil
        }
        if hadUI {
            self.notifyChanged()
        }
    }

    private func notifyChanged() {
        // The bottom bar can hold a service as a tab (its settings and the root controller read this list).
        AlkuGramTabBar.musicServices = AlkuGramPluginMusic.providersAllowed ? self.providers.map { AlkuGramTabBar.MusicService(key: $0.key, name: $0.name) } : []
        NotificationCenter.default.post(name: AlkuGramPluginMusic.didChangeNotification, object: nil)
    }

    /// `alkugram_player.add_tab`: puts the service on the bottom bar (before Settings), if there is room.
    private func addTab(provider: Provider) {
        let token = AlkuGramTabBar.MusicService(key: provider.key, name: provider.name).token
        var items = AlkuGramTabBar.barItems(settings: AlkuGramSettingsStore.shared.current)
        if items.contains(token) {
            self.showToast(alkuL("«\(provider.name)» уже на нижней панели", "\(provider.name) is already on the bottom bar", "「\(provider.name)」已在底部栏", "«\(provider.name)» موجود بالفعل على الشريط السفلي"))
            return
        }
        if AlkuGramTabBar.optionalCount(items) >= AlkuGramTabBar.extraLimit {
            self.showToast(alkuL("В панели уже 5 вкладок: уберите одну в «Нижней панели»", "The bar already has 5 tabs: remove one in Bottom Bar", "栏上已有 5 个标签页：请在「底部栏」中移除一个", "الشريط يحتوي بالفعل 5 علامات تبويب: أزل واحدة في الشريط السفلي"))
            return
        }
        if let settingsIndex = items.lastIndex(of: AlkuGramTabBar.settings), settingsIndex == items.count - 1 {
            items.insert(token, at: settingsIndex)
        } else {
            items.append(token)
        }
        let normalized = AlkuGramTabBar.normalize(items)
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings.tabBarItemsConfigured = true
            settings.tabBarItems = normalized
            return settings
        }
        self.showToast(alkuL("«\(provider.name)» добавлена на нижнюю панель", "\(provider.name) added to the bottom bar", "「\(provider.name)」已添加到底部栏", "تمت إضافة «\(provider.name)» إلى الشريط السفلي"))
    }

    private func removeTab(provider: Provider) {
        let token = AlkuGramTabBar.MusicService(key: provider.key, name: provider.name).token
        let settings = AlkuGramSettingsStore.shared.current
        guard settings.tabBarItems.contains(token) else {
            return
        }
        AlkuGramSettingsStore.shared.update { settings in
            var settings = settings
            settings.tabBarItems.removeAll(where: { $0 == token })
            return settings
        }
    }

    // MARK: - Calling into plugins

    private func runtime(owner: String) -> AlkuGramPluginMusicRuntime {
        #if ALKUGRAM_APPSTORE
        return AlkuGramPluginMusicNoRuntime.shared
        #else
        if owner.hasPrefix("py-") {
            return AlkuGramPythonPlugins.shared
        } else {
            return AlkuGramPluginManager.shared
        }
        #endif
    }

    /// `completion` runs on the main queue with the plugin's result (nil when it failed or returned nothing).
    private func invoke(owner: String, _ payload: [String: Any], completion: ((Any?) -> Void)? = nil) {
        self.runtime(owner: owner).invokePlayerCallback(owner: owner, payload: payload, completion: completion)
    }

    private func callback(owner: String, token: Any?, result: [String: Any]) {
        guard let token, !(token is NSNull) else {
            return
        }
        self.invoke(owner: owner, ["kind": "callback", "token": token, "result": result])
    }

    /// A tap on a plugin's button in the full-screen player.
    func buttonPressed(_ button: Button) {
        self.snapshotLock.lock()
        let track = self.snapshot?["track"] ?? NSNull()
        self.snapshotLock.unlock()
        self.invoke(owner: button.owner, ["kind": "button", "id": button.id, "track": track])
    }

    // MARK: - Player events

    /// Follows the music player once any plugin has used the player API (so `current()` has data even without a
    /// listener); events go only to plugins that listen. Restarted when the account changes.
    private func updateObserving() {
        if self.isObserving, self.stateDisposable == nil, let context = self.accountContext {
            self.observedContext = context
            self.stateDisposable = (context.sharedContext.mediaManager.musicMediaPlayerState
            |> deliverOnMainQueue).start(next: { [weak self] value in
                self?.stateUpdated(value)
            })
        }
        self.updatePositionTimer()
    }

    /// The plugins' account context was set or changed (`AlkuGramPluginManager.setup`). Main queue.
    func accountContextUpdated() {
        if let observedContext = self.observedContext, observedContext === self.accountContext {
            return
        }
        self.stateDisposable?.dispose()
        self.stateDisposable = nil
        self.observedContext = nil
        self.lastTrackKey = nil
        self.lastPlaying = nil
        self.lastState = nil
        self.setSnapshot(nil)
        self.updateObserving()
    }

    private func stateUpdated(_ value: (Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?) {
        guard let (_, stateOrLoading, _) = value, case let .state(state) = stateOrLoading else {
            if self.lastTrackKey != nil {
                self.lastTrackKey = nil
                self.lastPlaying = nil
                self.lastState = nil
                self.setSnapshot(nil)
                self.broadcast(event: "stop", data: [:])
            }
            self.updatePositionTimer()
            return
        }
        let track = AlkuGramPluginMusic.trackObject(item: state.item)
        let status = state.status
        var playing = false
        switch status.status {
        case .playing:
            playing = true
        case let .buffering(_, whilePlaying, _, _):
            playing = whilePlaying
        case .paused:
            playing = false
        }
        self.lastState = (track, playing, status.timestamp, status.duration, status.baseRate, status.generationTimestamp)
        self.setSnapshot(self.stateObject())
        let key = "\(state.item.stableId)"
        if key != self.lastTrackKey {
            self.lastTrackKey = key
            self.lastPlaying = playing
            self.broadcast(event: "track", data: self.stateObject() ?? [:])
        } else if playing != self.lastPlaying {
            self.lastPlaying = playing
            self.broadcast(event: playing ? "play" : "pause", data: self.stateObject() ?? [:])
        }
        self.updatePositionTimer()
    }

    private func stateObject() -> [String: Any]? {
        guard let state = self.lastState else {
            return nil
        }
        return AlkuGramPluginMusic.withLivePosition(["track": state.track, "playing": state.playing, "position": state.position, "duration": state.duration, "rate": state.rate, "_generation": state.generation])
    }

    /// The player reports its position as of a moment; a playing track has moved on since.
    private static func withLivePosition(_ object: [String: Any]) -> [String: Any] {
        var object = object
        if let generation = object.removeValue(forKey: "_generation") as? Double, object["playing"] as? Bool == true, let position = object["position"] as? Double {
            let rate = object["rate"] as? Double ?? 1.0
            var live = position + max(0.0, CACurrentMediaTime() - generation) * rate
            if let duration = object["duration"] as? Double, duration > 0.0 {
                live = min(live, duration)
            }
            object["position"] = live
        }
        return object
    }

    private func setSnapshot(_ value: [String: Any]?) {
        var stored = value
        if let state = self.lastState, stored != nil {
            stored?["_generation"] = state.generation
            stored?["position"] = state.position
        }
        self.snapshotLock.lock()
        self.snapshot = stored
        self.snapshotLock.unlock()
    }

    private func updatePositionTimer() {
        let wantsPosition = self.listeners.values.contains(true) && self.lastPlaying == true
        if wantsPosition {
            if self.positionTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: true, completion: { [weak self] in
                    guard let self, let object = self.stateObject() else {
                        return
                    }
                    for (owner, position) in self.listeners where position {
                        self.invoke(owner: owner, ["kind": "event", "event": "position", "data": object])
                    }
                }, queue: Queue.mainQueue())
                self.positionTimer = timer
                timer.start()
            }
        } else {
            self.positionTimer?.invalidate()
            self.positionTimer = nil
        }
    }

    private func broadcast(event: String, data: [String: Any]) {
        for owner in self.listeners.keys {
            self.invoke(owner: owner, ["kind": "event", "event": event, "data": data])
        }
    }

    static func trackObject(item: SharedMediaPlaylistItem) -> [String: Any] {
        if let item = item as? AlkuGramPluginPlaylistItem {
            var object = item.track.raw
            object["source"] = "plugin"
            object["plugin"] = item.owner
            if let provider = item.providerId {
                object["provider"] = provider
            }
            return object
        }
        var object: [String: Any] = ["source": "telegram"]
        if let displayData = item.displayData, case let .music(title, performer, _, _, _) = displayData {
            object["title"] = title ?? ""
            object["performer"] = performer ?? ""
        }
        if let data = item.playbackData, case let .telegramFile(fileReference, _, _) = data.source {
            object["duration"] = fileReference.media.duration ?? 0
            object["file_id"] = "\(fileReference.media.fileId.id)"
            if let fileName = fileReference.media.fileName {
                object["file_name"] = fileName
            }
        }
        if let id = item.id as? PeerMessagesMediaPlaylistItemId {
            object["chat_id"] = AlkuGramPluginMusic.dialogId(id.messageId.peerId)
            object["message_id"] = id.messageId.id
        }
        return object
    }

    // MARK: - Control

    private func control(action: String, value: Double?) {
        guard let mediaManager = self.accountContext?.sharedContext.mediaManager else {
            return
        }
        switch action {
        case "play":
            mediaManager.playlistControl(.playback(.play), type: .music)
        case "pause":
            mediaManager.playlistControl(.playback(.pause), type: .music)
        case "toggle":
            mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
        case "next":
            mediaManager.playlistControl(.next, type: .music)
        case "previous":
            mediaManager.playlistControl(.previous, type: .music)
        case "seek":
            if let value {
                mediaManager.playlistControl(.seek(max(0.0, value)), type: .music)
            }
        case "stop":
            mediaManager.setPlaylist(nil, type: .music, control: .playback(.pause))
        default:
            break
        }
    }

    // MARK: - Music services

    /// Main queue. `completion` gets the tracks, or an error text.
    func search(provider: Provider, query: String, page: Int, completion: @escaping ([AlkuGramPluginTrack]?, String?) -> Void) {
        self.invoke(owner: provider.owner, ["kind": "search", "provider": provider.id, "query": query, "page": page], completion: { result in
            if let error = (result as? [String: Any])?["error"] as? String {
                completion(nil, error)
            } else if let items = result as? [[String: Any]] {
                completion(items.compactMap { AlkuGramPluginTrack(raw: $0) }, nil)
            } else {
                completion(nil, alkuL("Плагин не ответил", "The plugin didn't answer", "插件无响应", "لم ترد الإضافة"))
            }
        })
    }

    /// Main queue. Asks the plugin for the stream URL of a track that came without one.
    func resolve(owner: String, providerId: String?, track: AlkuGramPluginTrack, completion: @escaping (AlkuGramPluginTrack?) -> Void) {
        guard track.url == nil else {
            completion(track)
            return
        }
        guard let providerId, self.providers.contains(where: { $0.owner == owner && $0.id == providerId && $0.hasResolve }) else {
            completion(nil)
            return
        }
        self.invoke(owner: owner, ["kind": "resolve", "provider": providerId, "track": track.raw], completion: { result in
            guard let raw = result as? [String: Any] else {
                completion(nil)
                return
            }
            var merged = track.raw
            for (key, value) in raw {
                merged[key] = value
            }
            completion(AlkuGramPluginTrack(raw: merged))
        })
    }

    func play(owner: String, providerId: String?, tracks: [AlkuGramPluginTrack], start: Int, openPlayer: Bool) {
        guard let context = self.accountContext, !tracks.isEmpty else {
            return
        }
        self.playlistCounter += 1
        let playlist = AlkuGramPluginPlaylist(playlistId: self.playlistCounter, owner: owner, providerId: providerId, tracks: tracks, startIndex: max(0, min(start, tracks.count - 1)), music: self)
        self.currentPlaylist = playlist
        context.sharedContext.mediaManager.setPlaylist((context, playlist), type: .music, control: .playback(.play))
        if openPlayer {
            self.openPlayer(playlist: playlist)
        }
    }

    /// Main queue. Restarts the plugin playlist that is playing at `index` (a tap in the player's queue).
    func jump(playlistId: Int64, index: Int) {
        guard let playlist = self.currentPlaylist, playlist.playlistId == playlistId else {
            Logger.shared.log("AlkuGramPlayer", "jump \(index): playlist \(playlistId) is not playing")
            return
        }
        playlist.jump(to: index)
        // The playlist switched the item itself, so the player would open the new track paused (a "next" schedules
        // playback first). Played once the switch has reached the player: at once if the track was ready, or
        // scheduled for when it is while it is still loading.
        if let context = self.accountContext {
            DispatchQueue.main.async {
                context.sharedContext.mediaManager.playlistControl(.playback(.play), type: .music)
            }
        }
    }

    private func openPlayer(playlist: AlkuGramPluginPlaylist) {
        guard let context = self.accountContext, let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
            return
        }
        if navigationController.viewControllers.contains(where: { $0 is OverlayAudioPlayerControllerImpl }) {
            return
        }
        let initialMessageId = EngineMessage.Id(peerId: context.account.peerId, namespace: Namespaces.Message.Local, id: Int32(clamping: playlist.startIndex + 1))
        let controller = context.sharedContext.makeOverlayAudioPlayerController(context: context, chatLocation: .peer(id: context.account.peerId), type: .music, initialMessageId: initialMessageId, initialOrder: .regular, playlistLocation: playlist.location, parentNavigationController: navigationController)
        controller.navigationPresentation = .flatModal
        navigationController.pushViewController(controller)
    }

    func openSearch(provider: Provider, query: String? = nil) {
        guard AlkuGramPluginMusic.providersAllowed, let context = self.accountContext, let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
            return
        }
        navigationController.pushViewController(AlkuGramPluginMusicSearchController(context: context, provider: provider, initialQuery: query))
    }

    /// From the full-screen player: one service opens at once, several are offered in a menu.
    func presentServices(from controller: ViewController?) {
        let providers = self.providers
        guard let first = providers.first else {
            return
        }
        if providers.count == 1 {
            self.openSearch(provider: first)
            return
        }
        guard let context = self.accountContext else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var items: [ActionSheetItem] = []
        for provider in providers {
            items.append(ActionSheetButtonItem(title: provider.name, action: { [weak actionSheet, weak self] in
                actionSheet?.dismissAnimated()
                self?.openSearch(provider: provider)
            }))
        }
        actionSheet.setItemGroups([
            ActionSheetItemGroup(items: items),
            ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })])
        ])
        if let controller {
            controller.present(actionSheet, in: .window(.root))
        } else {
            context.sharedContext.mainWindow?.present(actionSheet, on: .root)
        }
    }

    // MARK: - Sending to a chat

    /// Sends the playing plugin track (the share button of the full-screen player).
    func sendCurrentTrack() {
        guard let playlist = self.currentPlaylist, let track = playlist.currentTrack else {
            return
        }
        self.send(owner: playlist.owner, providerId: playlist.providerId, track: track, dialogId: nil, completion: { _ in })
    }

    /// Downloads the track and sends it as audio (title, performer, cover). Without `dialogId` the user picks the chat;
    /// nothing goes out until they do.
    func send(owner: String, providerId: String?, track: AlkuGramPluginTrack, dialogId: Int64?, completion: @escaping ([String: Any]) -> Void) {
        guard let context = self.accountContext else {
            completion(["error": "no account"])
            return
        }
        let deliver: (EnginePeer.Id) -> Void = { [weak self] peerId in
            guard let self else {
                return
            }
            self.showToast(alkuL("Загружаю «\(track.title)»…", "Downloading “\(track.title)”…", "正在下载「\(track.title)」…", "جارٍ تنزيل «\(track.title)»…"))
            self.resolve(owner: owner, providerId: providerId, track: track, completion: { [weak self] resolved in
                guard let self else {
                    return
                }
                guard let resolved, resolved.url != nil else {
                    self.showToast(alkuL("Нет ссылки на трек", "The track has no link", "该曲目没有链接", "المقطع ليس له رابط"))
                    completion(["error": "no url"])
                    return
                }
                self.download(owner: owner, track: resolved, completion: { [weak self] file in
                    guard let self else {
                        return
                    }
                    guard let file else {
                        self.showToast(alkuL("Не удалось скачать трек", "Couldn't download the track", "无法下载曲目", "تعذّر تنزيل المقطع"))
                        completion(["error": "download failed"])
                        return
                    }
                    let _ = enqueueMessages(account: context.account, peerId: peerId, messages: [.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]).start()
                    self.showToast(alkuL("Трек отправлен", "Track sent", "曲目已发送", "تم إرسال المقطع"))
                    completion(["ok": true, "chat_id": AlkuGramPluginMusic.dialogId(peerId)])
                })
            })
        }
        if let dialogId {
            guard let peerId = AlkuGramPluginMusic.peerId(dialogId: dialogId) else {
                completion(["error": "invalid peer"])
                return
            }
            deliver(peerId)
            return
        }
        guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
            completion(["error": "no window"])
            return
        }
        let controller = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.onlyWriteable, .excludeDisabled, .doNotSearchMessages], hasContactSelector: false, title: alkuL("Отправить трек", "Send track", "发送曲目", "إرسال المقطع")))
        controller.peerSelected = { [weak controller] peer, _ in
            controller?.dismiss()
            deliver(peer.id)
        }
        controller.navigationPresentation = .modal
        navigationController.pushViewController(controller)
    }

    /// The whole file, with the plugin's headers, as a local audio file ready to send.
    private func download(owner: String, track: AlkuGramPluginTrack, completion: @escaping (TelegramMediaFile?) -> Void) {
        guard let context = self.accountContext, let urlString = track.url, let url = URL(string: urlString) else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60.0)
        for (key, value) in track.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let task = URLSession.shared.downloadTask(with: request, completionHandler: { location, response, _ in
            var tempPath: String?
            if let location, let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) {
                let path = NSTemporaryDirectory() + "alkugram-track-\(Int64.random(in: 1 ... Int64.max))"
                if (try? FileManager.default.moveItem(atPath: location.path, toPath: path)) != nil {
                    tempPath = path
                }
            }
            let mimeType = (response as? HTTPURLResponse)?.mimeType
            var artworkData: Data?
            if tempPath != nil, let artwork = track.artwork, let artworkUrl = URL(string: artwork) {
                artworkData = try? Data(contentsOf: artworkUrl)
            }
            DispatchQueue.main.async {
                guard let tempPath, let size = (try? FileManager.default.attributesOfItem(atPath: tempPath)[.size] as? NSNumber)?.int64Value else {
                    completion(nil)
                    return
                }
                let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                context.engine.resources.moveResourceData(id: EngineMediaResource.Id(resource.id), fromTempPath: tempPath)
                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                if let artworkData, let image = UIImage(data: artworkData) {
                    let side = min(320.0, max(image.size.width, image.size.height))
                    let fitted = image.size.fitted(CGSize(width: side, height: side))
                    if let scaled = generateScaledImage(image: image, size: fitted, scale: 1.0), let jpeg = scaled.jpegData(compressionQuality: 0.8) {
                        let thumbnail = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                        context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnail.id), data: jpeg, synchronous: true)
                        previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(fitted), resource: thumbnail, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                    }
                }
                let ext = track.fileExtension(mimeType: mimeType)
                let fileName = track.performer.isEmpty ? "\(track.title).\(ext)" : "\(track.performer) - \(track.title).\(ext)"
                let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: track.mimeType ?? mimeType ?? "audio/mpeg", size: size, attributes: [.Audio(isVoice: false, duration: track.duration, title: track.title, performer: track.performer.isEmpty ? nil : track.performer, waveform: nil), .FileName(fileName: fileName)], alternativeRepresentations: [])
                completion(file)
            }
        })
        self.downloads[owner, default: []].append(task)
        task.resume()
    }

    // MARK: - Logging in to a service

    private func authenticate(owner: String, url: URL, callbackScheme: String?, ephemeral: Bool, completion: @escaping ([String: Any]) -> Void) {
        if let callbackScheme, callbackScheme.contains("://") {
            // A service that sends the login back to an https page (not an app scheme): an in-app web view that
            // stops at the first page starting with that address and hands it to the plugin.
            let login = AlkuGramWebLoginController(url: url, callbackPrefix: callbackScheme, ephemeral: ephemeral)
            login.completion = { [weak self, weak login] callbackUrl in
                if let self, let login {
                    self.webLogins[owner]?.removeAll(where: { $0 === login })
                }
                if let callbackUrl {
                    completion(["url": callbackUrl.absoluteString])
                } else {
                    completion(["error": "cancelled"])
                }
            }
            self.webLogins[owner, default: []].append(login)
            let navigation = UINavigationController(rootViewController: login)
            navigation.modalPresentationStyle = .pageSheet
            self.accountContext?.sharedContext.applicationBindings.presentNativeController(navigation)
            return
        }
        guard let window = self.accountContext?.sharedContext.mainWindow?.hostView.containerView.window else {
            completion(["error": "no window"])
            return
        }
        var sessionRef: ASWebAuthenticationSession?
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme, completionHandler: { [weak self] callbackUrl, error in
            DispatchQueue.main.async {
                if let self, let sessionRef {
                    self.authSessions[owner]?.removeAll(where: { $0 === sessionRef })
                }
                if let callbackUrl {
                    completion(["url": callbackUrl.absoluteString])
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    completion(["error": "cancelled"])
                } else {
                    completion(["error": error?.localizedDescription ?? "failed"])
                }
            }
        })
        sessionRef = session
        self.authPresentation.window = window
        session.presentationContextProvider = self.authPresentation
        session.prefersEphemeralWebBrowserSession = ephemeral
        self.authSessions[owner, default: []].append(session)
        if !session.start() {
            self.authSessions[owner]?.removeAll(where: { $0 === session })
            completion(["error": "failed to start"])
        }
    }

    // MARK: - Helpers

    private func showToast(_ text: String) {
        guard let context = self.accountContext else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        context.sharedContext.mainWindow?.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: 3.0, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), on: .root)
    }

    static func parseStyle(_ values: [String: Any]) -> AlkuGramPlayerStyle? {
        if values.isEmpty {
            return nil
        }
        var style = AlkuGramPlayerStyle()
        style.accent = alkuGramPlayerColor(values["accent"])
        style.textColor = alkuGramPlayerColor(values["text_color"] ?? values["textColor"])
        if let background = values["background"] as? String {
            switch background.lowercased() {
            case "cover":
                style.background = .cover
            case "theme", "none":
                style.background = .theme
            case "flow", "animated", "gradient":
                style.background = .flow
            default:
                if let color = alkuGramPlayerColor(background) {
                    style.background = .color(color)
                }
            }
        } else if let color = alkuGramPlayerColor(values["background"]) {
            style.background = .color(color)
        }
        if let alpha = (values["background_alpha"] ?? values["backgroundAlpha"]) as? NSNumber {
            style.backgroundAlpha = max(0.0, min(1.0, CGFloat(alpha.doubleValue)))
        }
        if let buttonStyle = (values["button_style"] ?? values["buttonStyle"]) as? String, let value = AlkuGramPlayerStyle.ButtonStyle(rawValue: buttonStyle.lowercased()) {
            style.buttonStyle = value
        }
        if let radius = (values["cover_radius"] ?? values["coverRadius"]) as? NSNumber {
            style.coverRadius = max(0.0, min(200.0, CGFloat(radius.doubleValue)))
        }
        if let gradient = values["gradient"] as? [Any] {
            style.gradient = Array(gradient.compactMap(alkuGramPlayerColor).prefix(6))
        }
        if let speed = (values["flow_speed"] ?? values["flowSpeed"]) as? NSNumber {
            style.flowSpeed = max(0.1, min(5.0, CGFloat(speed.doubleValue)))
        }
        if let animation = (values["cover_animation"] ?? values["coverAnimation"]) as? String, let value = AlkuGramPlayerStyle.CoverAnimation(rawValue: animation.lowercased()) {
            style.coverAnimation = value
        }
        return style
    }
}

/// "#RRGGBB", "#AARRGGBB" or 0xRRGGBB.
func alkuGramPlayerColor(_ raw: Any?) -> UIColor? {
    var value: UInt64?
    var hasAlpha = false
    if let number = raw as? NSNumber, !(raw is Bool) {
        value = number.uint64Value
        hasAlpha = value! > 0xFFFFFF
    } else if let text = raw as? String {
        var hex = text.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        } else if hex.lowercased().hasPrefix("0x") {
            hex.removeFirst(2)
        }
        guard hex.count == 6 || hex.count == 8, let parsed = UInt64(hex, radix: 16) else {
            return nil
        }
        value = parsed
        hasAlpha = hex.count == 8
    }
    guard let value else {
        return nil
    }
    let alpha = hasAlpha ? CGFloat((value >> 24) & 0xFF) / 255.0 : 1.0
    return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0, green: CGFloat((value >> 8) & 0xFF) / 255.0, blue: CGFloat(value & 0xFF) / 255.0, alpha: alpha)
}

/// A plugin's runtime, which runs the plugin's own code for the player.
#if ALKUGRAM_APPSTORE
private final class AlkuGramPluginMusicNoRuntime: AlkuGramPluginMusicRuntime {
    static let shared = AlkuGramPluginMusicNoRuntime()

    func invokePlayerCallback(owner: String, payload: [String: Any], completion: ((Any?) -> Void)?) {
        completion?(nil)
    }
}
#endif

protocol AlkuGramPluginMusicRuntime: AnyObject {
    /// `payload["kind"]`: "button", "event", "search", "resolve", "callback". `completion` runs on the main queue
    /// with what the plugin's function returned (JSON-decoded), or nil.
    func invokePlayerCallback(owner: String, payload: [String: Any], completion: ((Any?) -> Void)?)
}

private final class AlkuGramAuthPresentation: NSObject, ASWebAuthenticationPresentationContextProviding {
    weak var window: UIWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        return self.window ?? ASPresentationAnchor()
    }
}

// MARK: - Tracks

/// One track a plugin gave: `{id, title, performer, duration, artwork, url, headers, mime_type}`, plus anything else
/// the plugin keeps in it (it gets the same dictionary back in events and button taps).
struct AlkuGramPluginTrack {
    let raw: [String: Any]
    let id: String
    let title: String
    let performer: String
    let duration: Int
    let artwork: String?
    let url: String?
    let headers: [String: String]
    let mimeType: String?

    init?(raw: [String: Any]) {
        let title = (raw["title"] as? String) ?? ""
        let url = (raw["url"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let id = (raw["id"] as? String) ?? (raw["id"] as? NSNumber)?.stringValue ?? url ?? title
        if id.isEmpty && title.isEmpty {
            return nil
        }
        var raw = raw
        raw["id"] = id
        self.raw = raw
        self.id = id
        self.title = title.isEmpty ? alkuL("Без названия", "Untitled", "无标题", "بلا عنوان") : title
        self.performer = (raw["performer"] as? String) ?? (raw["artist"] as? String) ?? ""
        self.duration = max(0, (raw["duration"] as? NSNumber)?.intValue ?? 0)
        self.artwork = (raw["artwork"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let url, let scheme = URL(string: url)?.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            self.url = url
        } else {
            self.url = nil
        }
        var headers: [String: String] = [:]
        for (key, value) in raw["headers"] as? [String: Any] ?? [:] {
            headers[key] = "\(value)"
        }
        self.headers = headers
        self.mimeType = (raw["mime_type"] as? String) ?? (raw["mimeType"] as? String)
    }

    func fileExtension(mimeType: String?) -> String {
        if let ext = self.raw["ext"] as? String, !ext.isEmpty {
            return ext
        }
        switch (self.mimeType ?? mimeType ?? "").lowercased() {
        case "audio/mp4", "audio/m4a", "audio/x-m4a", "audio/aac":
            return "m4a"
        case "audio/ogg", "audio/opus":
            return "ogg"
        case "audio/flac", "audio/x-flac":
            return "flac"
        case "audio/wav", "audio/x-wav":
            return "wav"
        default:
            if let url = self.url.flatMap(URL.init(string:)), !url.pathExtension.isEmpty, url.pathExtension.count <= 4 {
                return url.pathExtension.lowercased()
            }
            return "mp3"
        }
    }
}

// MARK: - Playlist

struct AlkuGramPluginPlaylistId: SharedMediaPlaylistId {
    let value: Int64

    func isEqual(to: SharedMediaPlaylistId) -> Bool {
        return (to as? AlkuGramPluginPlaylistId)?.value == self.value
    }
}

struct AlkuGramPluginPlaylistItemId: SharedMediaPlaylistItemId {
    let playlistId: Int64
    let index: Int

    func isEqual(to: SharedMediaPlaylistItemId) -> Bool {
        guard let to = to as? AlkuGramPluginPlaylistItemId else {
            return false
        }
        return self.playlistId == to.playlistId && self.index == to.index
    }
}

final class AlkuGramPluginPlaylistItem: SharedMediaPlaylistItem {
    let id: SharedMediaPlaylistItemId
    let playlistId: Int64
    let index: Int
    let track: AlkuGramPluginTrack
    let owner: String
    let providerId: String?
    let file: TelegramMediaFile

    init(playlistId: Int64, index: Int, track: AlkuGramPluginTrack, owner: String, providerId: String?, file: TelegramMediaFile) {
        self.id = AlkuGramPluginPlaylistItemId(playlistId: playlistId, index: index)
        self.playlistId = playlistId
        self.index = index
        self.track = track
        self.owner = owner
        self.providerId = providerId
        self.file = file
    }

    var stableId: AnyHashable {
        return "alku-\(self.playlistId)-\(self.index)-\(self.file.resource.id.stringRepresentation)"
    }

    var playbackData: SharedMediaPlaybackData? {
        return SharedMediaPlaybackData(type: .music, source: .telegramFile(reference: .standalone(media: self.file), isCopyProtected: false, isViewOnce: false))
    }

    var displayData: SharedMediaPlaybackDisplayData? {
        // The album art differs per track, which is also what moves the full-screen player on to the next cover; the
        // plugin's own artwork (the file's preview) comes before a search by title and performer.
        let reference: FileMediaReference = .standalone(media: self.file)
        let albumArt = SharedMediaPlaybackAlbumArt(thumbnailResource: ExternalMusicAlbumArtResource(file: reference, title: self.track.title, performer: self.track.performer, isThumbnail: true), fullSizeResource: ExternalMusicAlbumArtResource(file: reference, title: self.track.title, performer: self.track.performer, isThumbnail: false))
        return .music(title: self.track.title, performer: self.track.performer.isEmpty ? nil : self.track.performer, albumArt: albumArt, long: self.track.duration > 10 * 60, caption: nil)
    }
}

/// Tracks from a plugin's music service as a Telegram playlist. A track is prepared before it plays: its stream URL
/// asked from the plugin if it came without one, its size read with a HEAD request (the player streams by ranges and
/// needs it). The files it plays are `AlkuGramStreamAudioResource`s.
final class AlkuGramPluginPlaylist: SharedMediaPlaylist {
    let playlistId: Int64
    let owner: String
    let providerId: String?
    let startIndex: Int
    private var tracks: [AlkuGramPluginTrack]
    /// Stable file ids per track, shared by the queue's files and the played ones.
    private let fileIds: [Int64]
    private var preparedFiles: [Int: TelegramMediaFile] = [:]
    /// When each prepared file got its link. A link the plugin resolved can expire, so an old one is asked again.
    private var preparedAt: [Int: Double] = [:]
    /// Tracks that came without a stream URL: the plugin's `resolve` gives one, and it may expire.
    private let resolvesLink: [Bool]
    /// The tracks as the plugin gave them, before `resolve`.
    private let originalTracks: [AlkuGramPluginTrack]
    private var refreshTimer: SwiftSignalKit.Timer?
    /// A resolved link older than this is asked again before it plays.
    private static let linkLifetime: Double = 4.0 * 60.0
    private var currentIndex: Int?
    private var preparingIndex: Int?
    private var playedToEnd = false
    private var order: MusicPlaybackSettingsOrder = .regular
    private(set) var looping: MusicPlaybackSettingsLooping = .none
    private weak var music: AlkuGramPluginMusic?
    private var failures = 0

    let id: SharedMediaPlaylistId
    var currentItemDisappeared: (() -> Void)?

    private let stateValue = Promise<SharedMediaPlaylistState>()
    var state: Signal<SharedMediaPlaylistState, NoError> {
        return self.stateValue.get()
    }

    var location: SharedMediaPlaylistLocation {
        let playlistId = self.playlistId
        let files = self.tracks.enumerated().map { index, track in
            return self.preparedFiles[index] ?? self.displayFile(index: index, track: track)
        }
        return AlkuGramPluginPlaylistLocation(playlistId: playlistId, tracks: files, currentIndex: self.currentIndex ?? self.startIndex, play: { index in
            AlkuGramPluginMusic.shared.jump(playlistId: playlistId, index: index)
        })
    }

    var currentTrack: AlkuGramPluginTrack? {
        return self.currentIndex.map { self.tracks[$0] }
    }

    init(playlistId: Int64, owner: String, providerId: String?, tracks: [AlkuGramPluginTrack], startIndex: Int, music: AlkuGramPluginMusic) {
        self.playlistId = playlistId
        self.id = AlkuGramPluginPlaylistId(value: playlistId)
        self.owner = owner
        self.providerId = providerId
        self.tracks = tracks
        self.startIndex = startIndex
        self.fileIds = tracks.map { _ in Int64.random(in: 1 ... Int64.max) }
        self.resolvesLink = tracks.map { $0.url == nil }
        self.originalTracks = tracks
        self.music = music
        self.select(startIndex)
        // Keeps the next track's link fresh while a long track plays, so the switch has nothing to wait for.
        let refreshTimer = SwiftSignalKit.Timer(timeout: 30.0, repeat: true, completion: { [weak self] in
            self?.refreshNextLink()
        }, queue: Queue.mainQueue())
        self.refreshTimer = refreshTimer
        refreshTimer.start()
    }

    deinit {
        self.refreshTimer?.invalidate()
    }

    private func isStale(_ index: Int) -> Bool {
        guard self.resolvesLink[index], let preparedAt = self.preparedAt[index] else {
            return false
        }
        return CFAbsoluteTimeGetCurrent() - preparedAt > AlkuGramPluginPlaylist.linkLifetime
    }

    private func dropPrepared(_ index: Int) {
        self.preparedFiles[index] = nil
        self.preparedAt[index] = nil
        // Asks the plugin again: the track's old link is no use.
        if self.resolvesLink[index] {
            self.tracks[index] = self.originalTracks[index]
        }
    }

    private func refreshNextLink() {
        guard let nextIndex = self.nextIndex(), self.isStale(nextIndex), !self.quietlyPreparing.contains(nextIndex) else {
            return
        }
        self.dropPrepared(nextIndex)
        self.updateState()
    }

    func control(_ action: SharedMediaPlaylistControlAction) {
        guard let currentIndex = self.currentIndex else {
            self.select(self.startIndex)
            return
        }
        let count = self.tracks.count
        var next: Int?
        switch self.order {
        case .random:
            next = count > 1 ? (currentIndex + Int.random(in: 1 ..< count)) % count : currentIndex
        case .regular, .reversed:
            let forward: Bool
            if case .next = action {
                forward = self.order == .regular
            } else {
                forward = self.order != .regular
            }
            let candidate = currentIndex + (forward ? 1 : -1)
            if candidate >= 0 && candidate < count {
                next = candidate
            } else if self.looping == .all {
                next = (candidate + count) % count
            } else if case .previous = action {
                next = currentIndex
            }
        }
        if let next {
            self.select(next)
        } else {
            self.currentIndex = nil
            self.playedToEnd = true
            self.updateState()
        }
    }

    func jump(to index: Int) {
        guard index >= 0 && index < self.tracks.count else {
            return
        }
        self.select(index)
    }

    func setOrder(_ order: MusicPlaybackSettingsOrder) {
        if self.order != order {
            self.order = order
            self.updateState()
        }
    }

    func setLooping(_ looping: MusicPlaybackSettingsLooping) {
        if self.looping != looping {
            self.looping = looping
            self.updateState()
        }
    }

    func onItemPlaybackStarted(_ item: SharedMediaPlaylistItem) {
    }

    private func select(_ index: Int) {
        self.currentIndex = index
        self.playedToEnd = false
        if self.preparedFiles[index] != nil && self.isStale(index) {
            self.dropPrepared(index)
        }
        if self.preparedFiles[index] != nil {
            self.preparingIndex = nil
            self.updateState()
        } else {
            self.preparingIndex = index
            self.stateValue.set(.single(SharedMediaPlaylistState(loading: true, playedToEnd: false, item: nil, nextItem: nil, previousItem: nil, order: self.order, looping: self.looping)))
            self.prepare(index)
        }
    }

    private func prepare(_ index: Int) {
        let track = self.tracks[index]
        let finish: (AlkuGramPluginTrack?) -> Void = { [weak self] resolved in
            guard let self else {
                return
            }
            guard let resolved, let urlString = resolved.url, let url = URL(string: urlString) else {
                self.failed(index)
                return
            }
            self.tracks[index] = resolved
            alkuGramProbeAudio(url: url, headers: resolved.headers, completion: { [weak self] size, mimeType in
                guard let self else {
                    return
                }
                self.preparedFiles[index] = self.playableFile(index: index, track: resolved, size: size, mimeType: mimeType)
                self.preparedAt[index] = CFAbsoluteTimeGetCurrent()
                self.failures = 0
                if self.preparingIndex == index {
                    self.preparingIndex = nil
                    self.updateState()
                }
            })
        }
        if track.url != nil {
            finish(track)
        } else if let music = self.music {
            music.resolve(owner: self.owner, providerId: self.providerId, track: track, completion: finish)
        } else {
            finish(nil)
        }
    }

    private func failed(_ index: Int) {
        guard self.preparingIndex == index else {
            return
        }
        self.failures += 1
        Logger.shared.log("AlkuGramPlayer", "no stream for track \(index) of \(self.owner)")
        // Skips a track the service won't play, but stops rather than run through a whole list of them.
        if self.failures < 3 && index + 1 < self.tracks.count {
            self.select(index + 1)
        } else {
            self.preparingIndex = nil
            self.currentIndex = nil
            self.playedToEnd = true
            self.updateState()
        }
    }

    private func displayFile(index: Int, track: AlkuGramPluginTrack) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: self.fileIds[index]), partialReference: nil, resource: AlkuGramStreamAudioResource(url: track.url ?? "", headers: [:], size: nil, key: "display-\(self.fileIds[index])"), previewRepresentations: self.artworkRepresentations(track), videoThumbnails: [], immediateThumbnailData: nil, mimeType: track.mimeType ?? "audio/mpeg", size: nil, attributes: [.Audio(isVoice: false, duration: track.duration, title: track.title, performer: track.performer.isEmpty ? nil : track.performer, waveform: nil)], alternativeRepresentations: [])
    }

    private func playableFile(index: Int, track: AlkuGramPluginTrack, size: Int64?, mimeType: String?) -> TelegramMediaFile {
        let headersKey = track.headers.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let resource = AlkuGramStreamAudioResource(url: track.url ?? "", headers: track.headers, size: size, key: "\(headersKey.hashValue)")
        let ext = track.fileExtension(mimeType: mimeType)
        return TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: self.fileIds[index]), partialReference: nil, resource: resource, previewRepresentations: self.artworkRepresentations(track), videoThumbnails: [], immediateThumbnailData: nil, mimeType: track.mimeType ?? mimeType ?? "audio/mpeg", size: size, attributes: [.Audio(isVoice: false, duration: track.duration, title: track.title, performer: track.performer.isEmpty ? nil : track.performer, waveform: nil), .FileName(fileName: "\(track.title).\(ext)")], alternativeRepresentations: [])
    }

    private func artworkRepresentations(_ track: AlkuGramPluginTrack) -> [TelegramMediaImageRepresentation] {
        guard let artwork = track.artwork else {
            return []
        }
        return [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 600, height: 600), resource: HttpReferenceMediaResource(url: artwork, size: nil), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    }

    private func item(_ index: Int?) -> AlkuGramPluginPlaylistItem? {
        guard let index, let file = self.preparedFiles[index] else {
            return nil
        }
        return AlkuGramPluginPlaylistItem(playlistId: self.playlistId, index: index, track: self.tracks[index], owner: self.owner, providerId: self.providerId, file: file)
    }

    private func nextIndex() -> Int? {
        guard let currentIndex = self.currentIndex, self.order != .random else {
            return nil
        }
        let next = currentIndex + (self.order == .regular ? 1 : -1)
        if next >= 0 && next < self.tracks.count {
            return next
        } else if self.looping == .all && self.tracks.count > 1 {
            return (next + self.tracks.count) % self.tracks.count
        }
        return nil
    }

    private func updateState() {
        var previousIndex: Int?
        let nextIndex = self.nextIndex()
        if let currentIndex = self.currentIndex, self.order != .random {
            let previous = currentIndex - (self.order == .regular ? 1 : -1)
            previousIndex = previous >= 0 && previous < self.tracks.count ? previous : nil
        }
        // The next track gets ready while this one plays (its link asked from the plugin too), so it starts without
        // a pause.
        if let nextIndex, self.preparedFiles[nextIndex] == nil, self.preparingIndex == nil {
            self.prepareQuietly(nextIndex)
        }
        self.stateValue.set(.single(SharedMediaPlaylistState(loading: false, playedToEnd: self.playedToEnd, item: self.item(self.currentIndex), nextItem: self.item(nextIndex), previousItem: self.item(previousIndex), order: self.order, looping: self.looping)))
    }

    private var quietlyPreparing = Set<Int>()

    private func prepareQuietly(_ index: Int) {
        guard !self.quietlyPreparing.contains(index) else {
            return
        }
        self.quietlyPreparing.insert(index)
        let probe: (AlkuGramPluginTrack?) -> Void = { [weak self] track in
            guard let self else {
                return
            }
            guard let track, let urlString = track.url, let url = URL(string: urlString) else {
                // Tried again when this track is selected.
                self.quietlyPreparing.remove(index)
                return
            }
            self.tracks[index] = track
            alkuGramProbeAudio(url: url, headers: track.headers, completion: { [weak self] size, mimeType in
                guard let self else {
                    return
                }
                self.quietlyPreparing.remove(index)
                guard self.preparedFiles[index] == nil else {
                    return
                }
                self.preparedFiles[index] = self.playableFile(index: index, track: track, size: size, mimeType: mimeType)
                self.preparedAt[index] = CFAbsoluteTimeGetCurrent()
                if self.preparingIndex == index {
                    self.preparingIndex = nil
                }
                self.updateState()
            })
        }
        let track = self.tracks[index]
        if track.url != nil {
            probe(track)
        } else if let music = self.music {
            music.resolve(owner: self.owner, providerId: self.providerId, track: track, completion: probe)
        } else {
            probe(nil)
        }
    }
}

/// The file's size and type, from a one-byte Range request (`HEAD` often carries no length, or is refused). The player
/// streams by ranges and needs the size. `completion` runs on the main queue.
private func alkuGramProbeAudio(url: URL, headers: [String: String], completion: @escaping (Int64?, String?) -> Void) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
    for (key, value) in headers {
        request.setValue(value, forHTTPHeaderField: key)
    }
    request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
    URLSession.shared.dataTask(with: request, completionHandler: { _, response, _ in
        var size: Int64?
        let http = response as? HTTPURLResponse
        if let http {
            if http.statusCode == 206, let contentRange = http.value(forHTTPHeaderField: "Content-Range"), let slash = contentRange.lastIndex(of: "/") {
                size = Int64(contentRange[contentRange.index(after: slash)...])
            } else if http.statusCode == 200, http.expectedContentLength > 0 {
                size = http.expectedContentLength
            }
        }
        let mimeType = http?.mimeType
        DispatchQueue.main.async {
            completion(size, mimeType)
        }
    }).resume()
}

/// AlkuGram: a plugin's login page in a web view (`open_auth` with an https callback address). The user signs in on
/// the service's own page; the first navigation to an address starting with `callbackPrefix` ends it.
final class AlkuGramWebLoginController: UIViewController, WKNavigationDelegate {
    private let url: URL
    private let callbackPrefix: String
    private let ephemeral: Bool
    private var webView: WKWebView?
    private var isFinished = false
    var completion: ((URL?) -> Void)?

    init(url: URL, callbackPrefix: String, ephemeral: Bool) {
        self.url = url
        self.callbackPrefix = callbackPrefix
        self.ephemeral = ephemeral
        super.init(nibName: nil, bundle: nil)
        self.title = url.host
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = self.ephemeral ? .nonPersistent() : .default()
        let webView = WKWebView(frame: self.view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        self.view.addSubview(webView)
        self.webView = webView
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(self.cancelPressed))
        webView.load(URLRequest(url: self.url))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Swiped down: the login was cancelled.
        if self.navigationController?.isBeingDismissed ?? self.isBeingDismissed {
            self.finish(nil)
        }
    }

    @objc private func cancelPressed() {
        self.finish(nil)
    }

    func finish(_ result: URL?) {
        if self.isFinished {
            return
        }
        self.isFinished = true
        self.webView?.stopLoading()
        let completion = self.completion
        self.completion = nil
        (self.navigationController ?? self).dismiss(animated: true)
        completion?(result)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let target = navigationAction.request.url, target.absoluteString.hasPrefix(self.callbackPrefix) {
            decisionHandler(.cancel)
            self.finish(target)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // A fragment-only redirect (…#access_token=…) may not ask for a policy decision.
        if let current = webView.url, current.absoluteString.hasPrefix(self.callbackPrefix) {
            self.finish(current)
        }
    }
}
