import Foundation
import Security
import UIKit

/// AlkuGram: a file copy of AlkuGram's own `UserDefaults` keys (every key starting with "alkugram").
///
/// Some re-signing tools install the IPA so that the app's preferences are never written to disk: `UserDefaults`
/// keeps what the app sets in memory only, and the next launch, after iOS has unloaded the app in the background,
/// starts from nothing. Every AlkuGram setting resets and the welcome sheet shows again, while the account itself
/// stays signed in, since the database lives in plain files. Files in the app's own container are written in such
/// an install, so the keys are copied to one, and restored from it at launch when `UserDefaults` has lost them.
public enum AlkuGramDefaultsBackup {
    /// Set once in `UserDefaults` beside the copy. Missing at launch while the file exists: `UserDefaults` was lost.
    private static let markerKey = "alkugram.defaultsBackupMarker"
    private static let queue = DispatchQueue(label: "alkugram.defaultsBackup")
    private static var started = false
    private static var pendingSave = false
    private static var lastSaved: NSDictionary?

    /// Every place the copy is kept: the App Group container (where the account's database lives when the signing
    /// grants it, so it outlives whatever loses the app's own container), the app's Library and its Documents. A
    /// re-signed install may keep some of them and not others; the newest readable copy is restored.
    private static var fileUrls: [URL] {
        var result: [URL] = []
        if let bundleId = Bundle.main.bundleIdentifier, let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)") {
            // Under "Library": `performAppGroupUpgrades` deletes every other folder in the group's root at launch.
            result.append(group.appendingPathComponent("Library", isDirectory: true).appendingPathComponent("AlkuGram", isDirectory: true).appendingPathComponent("defaults-backup.plist"))
        }
        if let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first {
            result.append(library.appendingPathComponent("AlkuGram", isDirectory: true).appendingPathComponent("defaults-backup.plist"))
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            result.append(documents.appendingPathComponent(".alkugram", isDirectory: true).appendingPathComponent("defaults-backup.plist"))
        }
        return result
    }

    private static func isBackedUp(_ key: String) -> Bool {
        return key.lowercased().hasPrefix("alkugram")
    }

    /// What is set now: the app domain, plus every value the process holds that differs from its registered
    /// default. The second part matters in the installs this exists for: there the app domain on disk can read back
    /// empty while the process still holds what was set.
    private static func currentValues() -> [String: Any] {
        let defaults = UserDefaults.standard
        var result: [String: Any] = [:]
        if let bundleId = Bundle.main.bundleIdentifier, let domain = defaults.persistentDomain(forName: bundleId) {
            for (key, value) in domain where isBackedUp(key) {
                result[key] = value
            }
        }
        let registered = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        for (key, value) in defaults.dictionaryRepresentation() where isBackedUp(key) && result[key] == nil {
            if let registeredValue = registered[key] as? NSObject, let current = value as? NSObject, registeredValue.isEqual(current) {
                continue
            }
            result[key] = value
        }
        return result
    }

    /// Restores the copy when `UserDefaults` lost it. Call first thing at launch, before anything reads a setting.
    /// Also records this launch in the launch log (`diagnosticsReport`). Returns whether anything was restored.
    @discardableResult
    public static func restoreIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        let markerPresent = defaults.object(forKey: markerKey) != nil
        let bundleId = Bundle.main.bundleIdentifier ?? ""
        let domainKeys = (defaults.persistentDomain(forName: bundleId) ?? [:]).keys.filter(isBackedUp).count
        let welcomeShown = defaults.bool(forKey: "alkugram.welcomeShown")

        var copies: [String] = []
        var newest: (date: Date, values: [String: Any], place: String)?
        for url in fileUrls {
            let place = placeName(url)
            guard let data = try? Data(contentsOf: url) else {
                copies.append("\(place)=none")
                continue
            }
            guard let values = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any], !values.isEmpty else {
                copies.append("\(place)=unreadable")
                continue
            }
            let date = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
            copies.append("\(place)=\(values.count)k/\(Int(-date.timeIntervalSinceNow))s")
            if newest == nil || date > newest!.date {
                newest = (date, values, place)
            }
        }

        var restored: String?
        if !markerPresent, let newest {
            for (key, value) in newest.values where isBackedUp(key) {
                defaults.set(value, forKey: key)
            }
            queue.sync {
                lastSaved = newest.values as NSDictionary
            }
            restored = newest.place
            NSLog("[AlkuGram] restored %d settings from the file copy: UserDefaults had lost them", newest.values.count)
        }

        let keychain = keychainProbe()
        let line = [
            "launch \(isoNow())",
            "build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")",
            "marker \(markerPresent ? "yes" : "NO")",
            "prefs \(domainKeys)k",
            "welcome \(welcomeShown ? "shown" : "NOT shown")",
            "copies [\(copies.joined(separator: ", "))]",
            "restored \(restored ?? "-")",
            "keychain \(keychain)",
            "home \(shortHash(NSHomeDirectory()))",
            "group \(groupAvailable ? "yes" : "no")",
            "launches \(launchCounter())"
        ].joined(separator: " | ")
        appendLaunchLog(line)
        return restored != nil
    }

    // MARK: - Launch log

    private static let launchLogName = "launch-log.txt"
    private static let launchLogLimit = 40

    private static var groupAvailable: Bool {
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return false
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(bundleId)") != nil
    }

    private static func placeName(_ url: URL) -> String {
        let path = url.path
        if path.contains("/Shared/AppGroup/") || path.contains("/Group Containers/") {
            return "group"
        } else if path.contains("/Documents/") {
            return "documents"
        } else {
            return "library"
        }
    }

    private static func isoNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date())
    }

    /// FNV-1a of a string, 8 hex characters: shows whether the app's container moved between launches without
    /// putting the path itself in a report.
    private static func shortHash(_ string: String) -> String {
        var hash: UInt32 = 2166136261
        for byte in string.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16777619
        }
        return String(format: "%08x", hash)
    }

    /// How many launches each place remembers ("group/library/documents/defaults"), counted up by one now. A place
    /// whose count falls back to 1 lost what it kept.
    private static func launchCounter() -> String {
        var parts: [String] = []
        for url in fileUrls {
            let counterUrl = url.deletingLastPathComponent().appendingPathComponent("launch-count")
            let previous = (try? String(contentsOf: counterUrl, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            try? FileManager.default.createDirectory(at: counterUrl.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "\(previous + 1)".write(to: counterUrl, atomically: true, encoding: .utf8)
            parts.append("\(placeName(url)):\(previous + 1)")
        }
        let key = "diagnostics.launchCount" // not "alkugram…": the copy must not restore it
        let count = UserDefaults.standard.integer(forKey: key) + 1
        UserDefaults.standard.set(count, forKey: key)
        parts.append("defaults:\(count)")
        return parts.joined(separator: "/")
    }

    /// Whether a keychain item written at the previous launch is still there, then writes this launch's.
    /// "kept" — the keychain survives; "lost" — it was emptied since; an OSStatus — the signing gives no keychain.
    private static func keychainProbe() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "alkugram.diagnostics",
            kSecAttrAccount as String: "launch"
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let readStatus = SecItemCopyMatching(lookup as CFDictionary, &result)
        let stamp = Data(isoNow().utf8)
        var verdict: String
        switch readStatus {
        case errSecSuccess:
            verdict = "kept"
            let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: stamp] as CFDictionary)
            if updateStatus != errSecSuccess {
                verdict += " (update \(updateStatus))"
            }
        case errSecItemNotFound:
            var add = query
            add[kSecValueData as String] = stamp
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            verdict = addStatus == errSecSuccess ? "lost/new" : "lost, write \(addStatus)"
        default:
            verdict = "read \(readStatus)"
        }
        return verdict
    }

    private static func launchLogUrls() -> [URL] {
        return fileUrls.map { $0.deletingLastPathComponent().appendingPathComponent(launchLogName) }
    }

    private static func appendLaunchLog(_ line: String) {
        var longest: [String] = []
        for url in launchLogUrls() {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let lines = text.split(separator: "\n").map(String.init)
                if lines.count > longest.count {
                    longest = lines
                }
            }
        }
        longest.append(line)
        if longest.count > launchLogLimit {
            longest.removeFirst(longest.count - launchLogLimit)
        }
        let text = longest.joined(separator: "\n") + "\n"
        for url in launchLogUrls() {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static let pushRegistrationKey = "diagnostics.pushRegistration"

    /// Records how the last APNs registration ended, for the report.
    public static func notePushRegistration(_ result: String) {
        UserDefaults.standard.set("\(isoNow()) \(result)", forKey: pushRegistrationKey)
    }

    /// What the signing gave this install, read from its provisioning profile, and whether the notification
    /// extension is in the bundle: an install without `aps-environment` gets no pushes at all, and one without the
    /// App Group in the app and the extension gets pushes it cannot decrypt.
    private static func signingLines() -> [String] {
        var lines: [String] = []
        let profileUrl = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        if let data = try? Data(contentsOf: profileUrl), let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex) {
            let plistData = data.subdata(in: start.lowerBound ..< end.upperBound)
            if let plist = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any] {
                let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
                let appId = entitlements["application-identifier"] as? String ?? "?"
                let wildcard = appId.hasSuffix("*")
                lines.append("profile \(plist["Name"] as? String ?? "?"), app id \(wildcard ? "WILDCARD" : "explicit"), expires \((plist["ExpirationDate"] as? Date).map { ISO8601DateFormatter().string(from: $0) } ?? "?")")
                lines.append("aps-environment \(entitlements["aps-environment"] as? String ?? "MISSING")")
                let groups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
                lines.append("profile app groups \(groups.isEmpty ? "NONE" : groups.map { $0 == "group.\(Bundle.main.bundleIdentifier ?? "")" ? "matching" : "other" }.joined(separator: ","))")
            } else {
                lines.append("profile unreadable")
            }
        } else {
            lines.append("profile NONE (not in the bundle)")
        }
        let plugins = Bundle.main.builtInPlugInsURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        lines.append("extensions [\(plugins.sorted().joined(separator: ", "))]")
        if let name = plugins.first(where: { $0.hasPrefix("NotificationService") }) {
            if let appex = Bundle.main.builtInPlugInsURL?.appendingPathComponent(name), let bundle = Bundle(url: appex) {
                let id = bundle.bundleIdentifier ?? "?"
                lines.append("notification extension id \(id.hasPrefix((Bundle.main.bundleIdentifier ?? "") + ".") ? "matching" : "MISMATCHED")")
            }
        } else {
            lines.append("notification extension MISSING")
        }
        lines.append("apns \(UserDefaults.standard.string(forKey: pushRegistrationKey) ?? "no result yet")")
        lines.append(contentsOf: AlkuGramAppGroup.describe(baseBundleId: Bundle.main.bundleIdentifier ?? ""))
        return lines
    }

    /// A text report for the developer: device, iOS, build, where the copies are now and the last launches, each
    /// with what survived from the launch before. No messages, contacts, settings values or paths.
    public static func diagnosticsReport() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let model = withUnsafeBytes(of: &systemInfo.machine) { raw -> String in
            return String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let info = Bundle.main.infoDictionary ?? [:]
        var lines: [String] = [
            "AlkuGram diagnostics",
            "app \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?")), bundle \(Bundle.main.bundleIdentifier ?? "?")",
            "device \(model), iOS \(UIDevice.current.systemVersion)",
            "app group \(groupAvailable ? "available" : "NOT available")",
            "prefs now \((UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]).keys.filter(isBackedUp).count) keys, marker \(UserDefaults.standard.object(forKey: markerKey) != nil ? "yes" : "NO")"
        ]
        lines.append(contentsOf: signingLines())
        lines += [
            "",
            "Launches (oldest first):"
        ]
        var longest: [String] = []
        for url in launchLogUrls() {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let log = text.split(separator: "\n").map(String.init)
                if log.count > longest.count {
                    longest = log
                }
            }
        }
        lines.append(contentsOf: longest.isEmpty ? ["(none recorded)"] : longest)
        return lines.joined(separator: "\n") + "\n"
    }

    /// Keeps the file copy current: after each change of `UserDefaults` (a second later, coalesced) and at once when
    /// the app goes to the background, where iOS may unload it.
    public static func start() {
        let alreadyStarted: Bool = queue.sync {
            let value = started
            started = true
            return value
        }
        if alreadyStarted {
            return
        }
        if UserDefaults.standard.object(forKey: markerKey) == nil {
            UserDefaults.standard.set(true, forKey: markerKey)
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil, using: { _ in
            scheduleSave()
        })
        for name in ["UIApplicationDidEnterBackgroundNotification", "UIApplicationWillTerminateNotification"] {
            NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: nil, using: { _ in
                saveNow()
            })
        }
        saveNow()
    }

    private static func scheduleSave() {
        queue.async {
            if pendingSave {
                return
            }
            pendingSave = true
            queue.asyncAfter(deadline: .now() + 1.0) {
                pendingSave = false
                save(currentValues())
            }
        }
    }

    private static func saveNow() {
        let values = currentValues()
        queue.sync {
            save(values)
        }
    }

    /// On `queue`.
    private static func save(_ values: [String: Any]) {
        guard !values.isEmpty else {
            return
        }
        let dictionary = values as NSDictionary
        if let lastSaved, lastSaved.isEqual(dictionary) {
            return
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0) else {
            return
        }
        var written = false
        for url in fileUrls {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
                written = true
            } catch {
                NSLog("[AlkuGram] could not write the settings copy to %@: %@", url.path, "\(error)")
            }
        }
        if written {
            lastSaved = dictionary
        }
    }
}
