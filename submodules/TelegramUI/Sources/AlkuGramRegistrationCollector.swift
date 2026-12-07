import Foundation
import CryptoKit
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences

/// AlkuGram: anonymously collects the registration months Telegram shows for users (peer settings of new chats with
/// non-contacts and of a non-contact's full info) to refine the ID → date estimate in profiles, and pulls back the
/// aggregate the AlkuGram service builds from everyone's reports (`/v1/regdates`, alkugram_shop.py).
///
/// What leaves the device: the user ID rounded down to 100 000 and "YYYY-MM", plus a hash of this install's random id
/// (so one device cannot inflate a month). Never the account's own ID, names, usernames or phone numbers. Each
/// (bucket, month) pair is sent once. Off with Settings ▸ AlkuGram ▸ Privacy ▸ "Refine Registration Dates".
final class AlkuGramRegistrationCollector {
    static let shared = AlkuGramRegistrationCollector()

    private static let bucketSize: Int64 = 100_000
    private static let sentKey = "alkugram.regdates.sent"
    private static let maxSent = 5000
    private static let maxPending = 500
    private static let flushBatch = 25
    private static let flushDelay: Double = 60.0
    private static let anchorsRefreshInterval: Double = 12 * 60 * 60
    private static let anchorsCheckKey = "alkugram.regdates.anchorsChecked"

    private let queue = Queue(name: "org.alkugram.regdates")
    private var pending: [String: (bucket: Int64, month: String)] = [:]
    private var sent: [String]
    private var sentSet: Set<String>
    private var sending = false
    private var flushTimer: SwiftSignalKit.Timer?
    private let sendDisposable = MetaDisposable()
    private let anchorsDisposable = MetaDisposable()

    private init() {
        self.sent = UserDefaults.standard.stringArray(forKey: AlkuGramRegistrationCollector.sentKey) ?? []
        self.sentSet = Set(self.sent)
    }

    func setup() {
        alkuGramRegistrationMonthSeen = { userId, month in
            AlkuGramRegistrationCollector.shared.record(userId: userId, month: month)
        }
        self.refreshAnchorsIfNeeded()
    }

    private static var reporter: String {
        let digest = SHA256.hash(data: Data(("alkugram-regdates:" + AlkuGramStatsPinger.installId).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// "MM.YYYY" → "YYYY-MM".
    private static func normalizedMonth(_ value: String) -> String? {
        let components = value.components(separatedBy: ".")
        guard components.count == 2, let month = Int(components[0]), let year = Int(components[1]), month >= 1, month <= 12, year >= 2013, year <= 2100 else {
            return nil
        }
        return String(format: "%04d-%02d", year, month)
    }

    private func record(userId: Int64, month: String) {
        self.queue.async {
            guard userId > 0, AlkuGramSettingsStore.shared.current.shareRegistrationDates, let normalized = AlkuGramRegistrationCollector.normalizedMonth(month) else {
                return
            }
            let bucket = userId / AlkuGramRegistrationCollector.bucketSize * AlkuGramRegistrationCollector.bucketSize
            let key = "\(bucket)|\(normalized)"
            if self.sentSet.contains(key) || self.pending[key] != nil || self.pending.count >= AlkuGramRegistrationCollector.maxPending {
                return
            }
            self.pending[key] = (bucket, normalized)
            if self.pending.count >= AlkuGramRegistrationCollector.flushBatch {
                self.flush()
            } else if self.flushTimer == nil {
                let timer = SwiftSignalKit.Timer(timeout: AlkuGramRegistrationCollector.flushDelay, repeat: false, completion: { [weak self] in
                    self?.flushTimer = nil
                    self?.flush()
                }, queue: self.queue)
                self.flushTimer = timer
                timer.start()
            }
        }
    }

    private func flush() {
        guard !self.sending, !self.pending.isEmpty else {
            return
        }
        self.flushTimer?.invalidate()
        self.flushTimer = nil
        let batch = Array(self.pending.prefix(100))
        self.sending = true
        let body: [String: Any] = [
            "reporter": AlkuGramRegistrationCollector.reporter,
            "samples": batch.map { ["id": $0.value.bucket, "month": $0.value.month] as [String: Any] }
        ]
        self.sendDisposable.set((shopRequest("POST", "/v1/regdates", body: body)
        |> deliverOn(self.queue)).start(error: { [weak self] _ in
            guard let self else {
                return
            }
            // Keep them for the next report.
            self.sending = false
        }, completed: { [weak self] in
            guard let self else {
                return
            }
            self.sending = false
            for (key, _) in batch {
                self.pending.removeValue(forKey: key)
                if self.sentSet.insert(key).inserted {
                    self.sent.append(key)
                }
            }
            if self.sent.count > AlkuGramRegistrationCollector.maxSent {
                let removed = self.sent.prefix(self.sent.count - AlkuGramRegistrationCollector.maxSent)
                self.sentSet.subtract(removed)
                self.sent.removeFirst(removed.count)
            }
            UserDefaults.standard.set(self.sent, forKey: AlkuGramRegistrationCollector.sentKey)
            if self.pending.count >= AlkuGramRegistrationCollector.flushBatch {
                self.flush()
            }
        }))
    }

    /// Downloads the collected anchors at most every 12 hours; `AlkuGramRegistrationEstimate` merges them.
    func refreshAnchorsIfNeeded() {
        let now = Date().timeIntervalSince1970
        if now - UserDefaults.standard.double(forKey: AlkuGramRegistrationCollector.anchorsCheckKey) < AlkuGramRegistrationCollector.anchorsRefreshInterval {
            return
        }
        self.anchorsDisposable.set(shopRequest("GET", "/v1/regdates/anchors").start(next: { result in
            UserDefaults.standard.set(now, forKey: AlkuGramRegistrationCollector.anchorsCheckKey)
            guard let items = result["anchors"] as? [[Any]] else {
                return
            }
            var anchors: [[NSNumber]] = []
            for item in items where item.count >= 3 {
                guard let id = (item[0] as? NSNumber)?.int64Value, let day = (item[1] as? NSNumber)?.intValue, let count = (item[2] as? NSNumber)?.intValue else {
                    continue
                }
                anchors.append([NSNumber(value: id), NSNumber(value: day), NSNumber(value: count)])
            }
            // Same keys as AlkuGramRegistrationEstimate (PeerInfoScreen), which re-reads when the stamp changes.
            UserDefaults.standard.set(anchors, forKey: "alkugram.regdates.anchors")
            UserDefaults.standard.set(now, forKey: "alkugram.regdates.anchorsStamp")
        }))
    }
}
