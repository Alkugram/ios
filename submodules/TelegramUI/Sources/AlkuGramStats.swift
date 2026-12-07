import Foundation
import Security
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import StatisticsUI
import GraphUI

/// AlkuGram: anonymous usage pings for the admin panel (BotBuyStars/alkugram_shop.py, /v1/stats/*).
/// Sends only a random install id generated on this device plus build/iOS/device model/language and
/// the number of logged-in accounts — never Telegram ids, usernames or phone numbers.
final class AlkuGramStatsPinger {
    static let shared = AlkuGramStatsPinger()

    private static let installIdKey = "alkugram.installId"
    private static let lastPingKey = "alkugram.statsLastPing"
    private static let pingInterval: Double = 3 * 60 * 60

    private let disposable = MetaDisposable()
    private let pingDisposable = MetaDisposable()

    /// One id per device: kept in the Keychain, which survives app updates and reinstalls, so a reinstall
    /// doesn't show up as a new user. An id from older builds (UserDefaults) is moved there as is.
    static var installId: String {
        if let cached = cachedInstallId {
            return cached
        }
        let value: String
        if let stored = AlkuGramStatsPinger.keychainInstallId() {
            value = stored
        } else {
            value = UserDefaults.standard.string(forKey: installIdKey) ?? UUID().uuidString.lowercased()
            AlkuGramStatsPinger.storeKeychainInstallId(value)
        }
        UserDefaults.standard.set(value, forKey: installIdKey)
        cachedInstallId = value
        return value
    }
    private static var cachedInstallId: String?

    private static let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "alkugram",
        kSecAttrAccount as String: "installId"
    ]

    private static func keychainInstallId() -> String? {
        var query = keychainQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func storeKeychainInstallId(_ value: String) {
        SecItemDelete(keychainQuery as CFDictionary)
        var attributes = keychainQuery
        attributes[kSecValueData as String] = value.data(using: .utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func setup(accountCount: Signal<Int, NoError>, inForeground: Signal<Bool, NoError>) {
        self.disposable.set((combineLatest(queue: .mainQueue(), accountCount, inForeground |> distinctUntilChanged)
        |> filter { count, inForeground in
            return inForeground && count > 0
        }).start(next: { [weak self] count, _ in
            self?.pingIfNeeded(accounts: count)
        }))
    }

    private func pingIfNeeded(accounts: Int) {
        let now = Date().timeIntervalSince1970
        let last = UserDefaults.standard.double(forKey: AlkuGramStatsPinger.lastPingKey)
        if now - last < AlkuGramStatsPinger.pingInterval {
            return
        }
        let info = Bundle.main.infoDictionary
        var systemInfo = utsname()
        uname(&systemInfo)
        let device = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        let body: [String: Any] = [
            "install_id": AlkuGramStatsPinger.installId,
            "version": info?["CFBundleShortVersionString"] as? String ?? "",
            "build": info?["CFBundleVersion"] as? String ?? "",
            "os": "iOS \(UIDevice.current.systemVersion)",
            "device": device,
            "lang": alkuGramIsEnglish ? "en" : "ru",
            "accounts": accounts
        ]
        self.pingDisposable.set(shopRequest("POST", "/v1/stats/ping", body: body).start(completed: {
            UserDefaults.standard.set(now, forKey: AlkuGramStatsPinger.lastPingKey)
        }))
    }
}
