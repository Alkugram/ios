import Foundation
import UIKit
import AVFoundation
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences

/// AlkuGram: keeps the app running in the background while something needs it — messages still being
/// sent (file uploads), a kept-alive chat activity ("typing…"), or "always online" — by playing silence
/// through a mixable audio session (the app has the `audio` background mode). iOS otherwise suspends the
/// app within seconds to minutes, stopping uploads and activities.
final class AlkuGramBackgroundKeepAlive {
    static let shared = AlkuGramBackgroundKeepAlive()

    /// A plugin's request (`alkugram_ui.keep_alive` / `AlkuGram.keepAlive`). The user's own "Stay Awake" setting is
    /// off by default; a plugin the user installed can turn the keep-alive on instead (not in App Store builds).
    struct PluginRequest: Equatable {
        /// Keep running for as long as the app is in the background, not only while something needs it.
        var always: Bool
        /// Stop after this many minutes in the background; 0 means no limit.
        var limitMinutes: Int
    }

    private struct PluginState: Equatable {
        var active = false
        var always = false
        var limitMinutes = 0
    }

    /// Main queue only. Keyed by plugin id; unloading a plugin removes its request.
    private var pluginRequests: [String: PluginRequest] = [:]
    private let pluginState = ValuePromise<PluginState>(PluginState(), ignoreRepeated: true)
    private let pluginLimitExpired = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var pluginLimitTimer: SwiftSignalKit.Timer?
    private var pluginLimitDisposable: Disposable?

    /// True while the silent player keeps the app alive; the wakeup manager treats it like active audio
    /// and keeps the network connection running.
    let isActive = ValuePromise<Bool>(false, ignoreRepeated: true)

    private var neededDisposable: Disposable?
    private var isNeeded = false
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observers: [NSObjectProtocol] = []
    /// Set once the background time limit (settings) has run out; cleared when the app is opened.
    private let limitExpired = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var limitTimer: SwiftSignalKit.Timer?
    private var limitDisposable: Disposable?
    private var windDownTask: UIBackgroundTaskIdentifier = .invalid
    private var windDownTimer: SwiftSignalKit.Timer?

    private init() {
    }

    /// Any queue. `request == nil` withdraws the plugin's request. App Store builds ship without the keep-alive, so
    /// a plugin cannot turn it on there either: nothing in that build may be switched on beyond what review saw.
    func setPluginRequest(owner: String, request: PluginRequest?) {
        if request != nil && AlkuGramSettingsStore.isAppStoreBuild {
            return
        }
        DispatchQueue.main.async {
            if let request {
                self.pluginRequests[owner] = request
            } else if self.pluginRequests.removeValue(forKey: owner) == nil {
                return
            }
            let requests = Array(self.pluginRequests.values)
            var state = PluginState()
            state.active = !requests.isEmpty
            state.always = requests.contains(where: { $0.always })
            // The most generous request wins: no limit if any plugin asks for none.
            state.limitMinutes = requests.contains(where: { $0.limitMinutes <= 0 }) ? 0 : (requests.map { $0.limitMinutes }.max() ?? 0)
            self.pluginState.set(state)
            Logger.shared.log("AlkuGram", "Background keep-alive plugin requests: \(self.pluginRequests.keys.sorted())")
        }
    }

    func setup(accounts: Signal<[Account], NoError>, inForeground: Signal<Bool, NoError>, hasTelegramAudio: Signal<Bool, NoError>) {
        let pendingMessages: Signal<Int, NoError> = accounts
        |> mapToSignal { accounts -> Signal<Int, NoError> in
            if accounts.isEmpty {
                return .single(0)
            }
            return combineLatest(accounts.map { account in
                return account.pendingMessageManager.pendingMessageCount
                |> map { counts -> Int in
                    return counts.values.reduce(0, +)
                }
            })
            |> map { counts -> Int in
                return counts.reduce(0, +)
            }
        }

        // Waiting for messages is the only reason that never ends, so it gets an optional time limit.
        self.limitDisposable?.dispose()
        self.limitDisposable = (combineLatest(queue: .mainQueue(), inForeground, AlkuGramSettingsStore.shared.settings |> map { $0.backgroundLimitMinutes } |> distinctUntilChanged)).start(next: { [weak self] inForeground, minutes in
            guard let self else {
                return
            }
            self.limitTimer?.invalidate()
            self.limitTimer = nil
            self.limitExpired.set(false)
            if !inForeground && minutes > 0 {
                let timer = SwiftSignalKit.Timer(timeout: Double(minutes) * 60.0, repeat: false, completion: { [weak self] in
                    self?.limitExpired.set(true)
                }, queue: .mainQueue())
                self.limitTimer = timer
                timer.start()
            }
        })

        self.pluginLimitDisposable?.dispose()
        self.pluginLimitDisposable = (combineLatest(queue: .mainQueue(), inForeground, self.pluginState.get() |> map { $0.limitMinutes } |> distinctUntilChanged)).start(next: { [weak self] inForeground, minutes in
            guard let self else {
                return
            }
            self.pluginLimitTimer?.invalidate()
            self.pluginLimitTimer = nil
            self.pluginLimitExpired.set(false)
            if !inForeground && minutes > 0 {
                let timer = SwiftSignalKit.Timer(timeout: Double(minutes) * 60.0, repeat: false, completion: { [weak self] in
                    self?.pluginLimitExpired.set(true)
                }, queue: .mainQueue())
                self.pluginLimitTimer = timer
                timer.start()
            }
        })

        let needed = combineLatest(queue: .mainQueue(),
            inForeground,
            hasTelegramAudio,
            pendingMessages,
            AlkuGramFakeActivityManager.shared.activeCount.get(),
            AlkuGramSettingsStore.shared.settings,
            self.limitExpired.get(),
            alkuGramBulkTasksRunning.get(),
            self.pluginState.get(),
            self.pluginLimitExpired.get()
        )
        |> map { inForeground, hasTelegramAudio, pendingMessages, activityCount, settings, limitExpired, bulkTasks, plugin, pluginLimitExpired -> Bool in
            if inForeground || hasTelegramAudio || !settings.backgroundActivityEnabled {
                return false
            }
            let pluginOn = plugin.active && !pluginLimitExpired
            if !settings.keepAliveInBackground && !pluginOn {
                return false
            }
            if pluginOn && plugin.always {
                return true
            }
            let alwaysOnline = settings.alwaysOnline && !settings.ghostMode
            // Messages in the Dynamic Island need the app running to receive them.
            let islandMessages = settings.liveActivityEnabled && settings.liveActivityMessages && !limitExpired
            return pendingMessages > 0 || activityCount > 0 || bulkTasks > 0 || alwaysOnline || islandMessages
        }
        |> distinctUntilChanged

        self.neededDisposable?.dispose()
        self.neededDisposable = (needed
        |> deliverOnMainQueue).start(next: { [weak self] needed in
            guard let self else {
                return
            }
            self.isNeeded = needed
            if needed {
                self.start()
            } else {
                self.stop()
            }
        })

        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: { [weak self] notification in
            guard let self, let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
                return
            }
            if type == .began {
                // A call, Siri, an alarm or another app's audio has silenced us: iOS will suspend the app as soon
                // as nothing keeps it running. Stop counting as active audio (so the wakeup manager stops new
                // database transactions) and hold a short task while the running ones finish.
                self.stop()
            } else if type == .ended && self.isNeeded {
                self.stop()
                self.start()
            }
        }))
        self.observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self else {
                return
            }
            self.stop()
            if self.isNeeded {
                self.start()
            }
        }))
        self.observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main, using: { [weak self] _ in
            guard let self, self.isNeeded else {
                return
            }
            self.stop()
            self.start()
        }))
    }

    private func start() {
        if self.engine != nil {
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            // Mixable, so music and other apps keep playing normally.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            // The largest I/O buffer: the silent stream wakes the CPU about 10 times a second instead of ~200.
            try? session.setPreferredIOBufferDuration(0.093)
            try session.setActive(true)

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 22050.0, channels: 1), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22050) else {
                return
            }
            buffer.frameLength = buffer.frameCapacity // zero-filled: silence
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.0
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            player.play()

            self.engine = engine
            self.player = player
            self.isActive.set(true)
            Logger.shared.log("AlkuGram", "Background keep-alive started")
        } catch let e {
            Logger.shared.log("AlkuGram", "Background keep-alive failed: \(e)")
            self.stop()
        }
    }

    private func stop() {
        guard let engine = self.engine else {
            return
        }
        // Crash 0xdead10cc (RUNNINGBOARD): while the silence plays, the app counts as playing audio and Postbox
        // keeps writing. The moment it stops, iOS may suspend the app at once, in the middle of a transaction that
        // holds the database lock in the shared container, and kills it for that. A short background task lets the
        // wakeup manager see `isActive == false`, refuse new transactions and finish the running one first.
        self.beginWindDown()
        self.player?.stop()
        engine.stop()
        self.engine = nil
        self.player = nil
        // The session is left active on purpose: deactivating it here could cut off Telegram's own playback,
        // which is exactly one of the moments the keep-alive steps aside.
        self.isActive.set(false)
        Logger.shared.log("AlkuGram", "Background keep-alive stopped")
    }

    private func beginWindDown() {
        if UIApplication.shared.applicationState != .background {
            return
        }
        self.endWindDown()
        self.windDownTask = UIApplication.shared.beginBackgroundTask(withName: "alkugram-keepalive-wind-down", expirationHandler: { [weak self] in
            self?.endWindDown()
        })
        let timer = SwiftSignalKit.Timer(timeout: 10.0, repeat: false, completion: { [weak self] in
            self?.endWindDown()
        }, queue: .mainQueue())
        self.windDownTimer = timer
        timer.start()
    }

    private func endWindDown() {
        self.windDownTimer?.invalidate()
        self.windDownTimer = nil
        if self.windDownTask != .invalid {
            UIApplication.shared.endBackgroundTask(self.windDownTask)
            self.windDownTask = .invalid
        }
    }
}
