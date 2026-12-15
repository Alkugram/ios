import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import MtProtoKit

private typealias SignalKitTimer = SwiftSignalKit.Timer

#if !ALKUGRAM_APPSTORE
/// AlkuGram ghost mode, set by the app: while it returns true the account must never look online.
public var alkuGramGhostModeEnabled: (() -> Bool)?

/// Fired when something the account did can make Telegram show it online for a moment (a message sent).
let alkuGramOnlineRevealingActionPipe = ValuePipe<Void>()

private func alkuGramGhostMode() -> Bool {
    return alkuGramGhostModeEnabled?() ?? false
}
#endif


private final class AccountPresenceManagerImpl {
    private let queue: Queue
    private let network: Network
    let isPerformingUpdate = ValuePromise<Bool>(false, ignoreRepeated: true)
    
    private var shouldKeepOnlinePresenceDisposable: Disposable?
    private let currentRequestDisposable = MetaDisposable()
    private var onlineTimer: SignalKitTimer?
    
    // nil until the first value: the first one is always sent, so an account that starts offline (ghost mode, a
    // secondary account) tells the server so instead of leaving whatever the connection implied.
    private var wasOnline: Bool?
    #if !ALKUGRAM_APPSTORE
    private var alkuGramActionDisposable: Disposable?
    private var alkuGramOfflineTimers: [SignalKitTimer] = []
    private var alkuGramReassertTimer: SignalKitTimer?
    #endif
    
    init(queue: Queue, shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        self.queue = queue
        self.network = network
        
        self.shouldKeepOnlinePresenceDisposable = (shouldKeepOnlinePresence
        |> distinctUntilChanged
        |> deliverOn(self.queue)).start(next: { [weak self] value in
            guard let `self` = self else {
                return
            }
            if self.wasOnline != value {
                self.wasOnline = value
                self.updatePresence(value)
            }
        })

        #if !ALKUGRAM_APPSTORE
        // AlkuGram ghost mode: Telegram shows an account online for a moment after it sends a message, whatever its
        // status was. Saying "offline" right after (and once more, after the server has processed the send) ends
        // that moment; a slow periodic reassertion covers anything else the server counts as activity.
        self.alkuGramActionDisposable = (alkuGramOnlineRevealingActionPipe.signal()
        |> deliverOn(self.queue)).start(next: { [weak self] _ in
            self?.alkuGramScheduleOffline(delays: [0.5, 4.0])
        })
        let reassertTimer = SignalKitTimer(timeout: 60.0, repeat: true, completion: { [weak self] in
            self?.alkuGramScheduleOffline(delays: [0.0])
        }, queue: self.queue)
        self.alkuGramReassertTimer = reassertTimer
        reassertTimer.start()
        #endif
    }

    #if !ALKUGRAM_APPSTORE
    private func alkuGramScheduleOffline(delays: [Double]) {
        guard alkuGramGhostMode(), self.wasOnline != true else {
            return
        }
        self.alkuGramOfflineTimers.forEach { $0.invalidate() }
        self.alkuGramOfflineTimers = delays.map { delay in
            let timer = SignalKitTimer(timeout: max(0.01, delay), repeat: false, completion: { [weak self] in
                guard let self, alkuGramGhostMode(), self.wasOnline != true else {
                    return
                }
                self.updatePresence(false)
            }, queue: self.queue)
            timer.start()
            return timer
        }
    }
    #endif
    
    deinit {
        assert(self.queue.isCurrent())
        self.shouldKeepOnlinePresenceDisposable?.dispose()
        self.currentRequestDisposable.dispose()
        self.onlineTimer?.invalidate()
        #if !ALKUGRAM_APPSTORE
        self.alkuGramActionDisposable?.dispose()
        self.alkuGramOfflineTimers.forEach { $0.invalidate() }
        self.alkuGramReassertTimer?.invalidate()
        #endif
    }
    
    private func updatePresence(_ isOnline: Bool) {
        let request: Signal<Api.Bool, MTRpcError>
        if isOnline {
            let timer = SignalKitTimer(timeout: 30.0, repeat: false, completion: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.updatePresence(true)
            }, queue: self.queue)
            self.onlineTimer = timer
            timer.start()
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolFalse))
        } else {
            self.onlineTimer?.invalidate()
            self.onlineTimer = nil
            request = self.network.request(Api.functions.account.updateStatus(offline: .boolTrue))
        }
        self.isPerformingUpdate.set(true)
        self.currentRequestDisposable.set((request
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .single(.boolFalse)
        }
        |> deliverOn(self.queue)).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isPerformingUpdate.set(false)
        }))
    }
}

final class AccountPresenceManager {
    private let queue = Queue()
    private let impl: QueueLocalObject<AccountPresenceManagerImpl>
    
    init(shouldKeepOnlinePresence: Signal<Bool, NoError>, network: Network) {
        let queue = self.queue
        self.impl = QueueLocalObject(queue: self.queue, generate: {
            return AccountPresenceManagerImpl(queue: queue, shouldKeepOnlinePresence: shouldKeepOnlinePresence, network: network)
        })
    }
    
    func isPerformingUpdate() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            self.impl.with { impl in
                disposable.set(impl.isPerformingUpdate.get().start(next: { value in
                    subscriber.putNext(value)
                }))
            }
            return disposable
        }
    }
}
