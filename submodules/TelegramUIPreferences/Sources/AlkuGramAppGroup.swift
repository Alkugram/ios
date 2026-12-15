import Foundation

/// AlkuGram: an App Group for a re-signed install whose signing has no `group.<bundle id>`.
///
/// Telegram keeps its data in the App Group's container so the notification extension can read the account and decrypt
/// pushes. A re-signed build often gets other groups than `group.<bundle id>` (the signer's own), and then the app falls
/// back to its own Library, which the extension cannot reach: notifications arrive empty. This picks a group the signing
/// does grant, from the provisioning profiles in the bundle, and moves the app's data there once.
///
/// The notification extension only ever takes a group that already holds the app's data (`requireData`), so it never
/// creates an empty store that the app would then take for its own.
public enum AlkuGramAppGroup {
    private static let dataDirectoryName = "telegram-data"

    /// App groups named in this install's provisioning profiles: the running bundle's and, in an extension, the app's.
    static func profileGroups() -> [String] {
        var bundleUrls = [Bundle.main.bundleURL]
        if Bundle.main.bundleURL.pathExtension == "appex" {
            bundleUrls.append(Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent())
        }
        var result: [String] = []
        for bundleUrl in bundleUrls {
            let profileUrl = bundleUrl.appendingPathComponent("embedded.mobileprovision")
            guard let data = try? Data(contentsOf: profileUrl), let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex) else {
                continue
            }
            let plistData = data.subdata(in: start.lowerBound ..< end.upperBound)
            guard let plist = (try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)) as? [String: Any], let entitlements = plist["Entitlements"] as? [String: Any], let groups = entitlements["com.apple.security.application-groups"] as? [String] else {
                continue
            }
            for group in groups where !group.contains("*") && !result.contains(group) {
                result.append(group)
            }
        }
        return result
    }

    private static func hasData(_ url: URL) -> Bool {
        return FileManager.default.fileExists(atPath: url.appendingPathComponent(dataDirectoryName).appendingPathComponent("accounts-metadata").path)
    }

    /// The container of a group the signing grants other than `group.<baseBundleId>`: one already holding the app's
    /// data if there is one, otherwise (unless `requireData`) the first reachable one by name. Nil when there is none.
    public static func fallbackGroupUrl(baseBundleId: String, requireData: Bool) -> URL? {
        let own = "group.\(baseBundleId)"
        var reachable: [URL] = []
        for group in profileGroups().sorted() where group != own {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                if hasData(url) {
                    return url
                }
                reachable.append(url)
            }
        }
        if requireData {
            return nil
        }
        return reachable.first
    }

    /// Moves the app's data from `libraryUrl` (the fallback used without a group) into `groupUrl`. True when the data
    /// is in the group afterwards (or there was none to move), false when it stays where it was.
    public static func moveDataIfNeeded(from libraryUrl: URL, to groupUrl: URL) -> Bool {
        let fileManager = FileManager.default
        let source = libraryUrl.appendingPathComponent(dataDirectoryName)
        let destination = groupUrl.appendingPathComponent(dataDirectoryName)
        guard fileManager.fileExists(atPath: source.path) else {
            return true
        }
        if fileManager.fileExists(atPath: destination.path) {
            // Only this app writes there, and only after a move that removed the source: keep it aside, never lose it.
            let aside = groupUrl.appendingPathComponent("\(dataDirectoryName)-before-\(Int(Date().timeIntervalSince1970))")
            do {
                try fileManager.moveItem(at: destination, to: aside)
            } catch {
                NSLog("AlkuGramAppGroup: could not set the group's old data aside: \(error)")
                return false
            }
        }
        do {
            try fileManager.moveItem(at: source, to: destination)
            UserDefaults.standard.set("\(Int(Date().timeIntervalSince1970))", forKey: "diagnostics.appGroupMove")
            return true
        } catch {
            NSLog("AlkuGramAppGroup: could not move the data into the group: \(error)")
            UserDefaults.standard.set("FAILED \(error.localizedDescription)", forKey: "diagnostics.appGroupMove")
            return false
        }
    }

    private static let extensionRunFileName = "alkugram-extension-last-run"

    /// The group container holding the app's data, as the notification extension finds it: `group.<baseBundleId>`
    /// or a fallback group that already holds the data.
    public static func dataGroupUrl(baseBundleId: String) -> URL? {
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(baseBundleId)") ?? fallbackGroupUrl(baseBundleId: baseBundleId, requireData: true)
    }

    /// Called by the notification extension: what happened with the last push, kept in the data group so the app's
    /// diagnostics can show whether pushes arrive at all and how far the extension got. Nothing from the push itself.
    public static func noteExtensionRun(_ stage: String, groupUrl: URL) {
        let formatter = ISO8601DateFormatter()
        let line = "\(formatter.string(from: Date())) \(stage)"
        try? line.write(to: groupUrl.appendingPathComponent(extensionRunFileName), atomically: true, encoding: .utf8)
    }

    /// App groups in the notification extension's own provisioning profile (the app's bundle only).
    private static func extensionProfileGroups() -> [String]? {
        guard let plugins = Bundle.main.builtInPlugInsURL, let names = try? FileManager.default.contentsOfDirectory(atPath: plugins.path), let name = names.first(where: { $0.hasPrefix("NotificationService") }) else {
            return nil
        }
        let profileUrl = plugins.appendingPathComponent(name).appendingPathComponent("embedded.mobileprovision")
        guard let data = try? Data(contentsOf: profileUrl), let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex) else {
            return nil
        }
        guard let plist = (try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound ..< end.upperBound), options: [], format: nil)) as? [String: Any], let entitlements = plist["Entitlements"] as? [String: Any] else {
            return nil
        }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// Lines for the diagnostics report.
    public static func describe(baseBundleId: String) -> [String] {
        let own = "group.\(baseBundleId)"
        let groups = profileGroups().filter { $0 != own }
        let reachable = groups.filter { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
        let withData = reachable.filter { group in
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map(hasData) ?? false
        }
        let move = UserDefaults.standard.string(forKey: "diagnostics.appGroupMove") ?? "never"
        var lines = ["other groups \(groups.count), reachable \(reachable.count), with data \(withData.count), moved \(move)"]

        // Whether the extension's signing grants the group the data is in: without it the extension can't open the
        // account and the push is shown as it came (or not at all).
        let dataGroup: String? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: own) != nil ? own : withData.first
        if let extensionGroups = extensionProfileGroups() {
            let grants: String
            if let dataGroup {
                grants = extensionGroups.contains(dataGroup) ? "yes" : "NO"
            } else {
                grants = "no data group"
            }
            lines.append("extension profile groups \(extensionGroups.count), data group granted \(grants)")
        } else {
            lines.append("extension profile NONE")
        }

        // The extension's own record of the last push it handled. "never" while groups are fine means no push
        // reached the extension since this was added (none sent, or APNs didn't deliver).
        var lastRun = "never"
        if let dataGroup, let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: dataGroup), let text = try? String(contentsOf: url.appendingPathComponent(extensionRunFileName), encoding: .utf8) {
            lastRun = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        lines.append("extension last push \(lastRun)")
        return lines
    }
}
