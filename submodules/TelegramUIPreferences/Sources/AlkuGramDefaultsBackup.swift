import Foundation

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

    private static var fileUrl: URL? {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return nil
        }
        return library.appendingPathComponent("AlkuGram", isDirectory: true).appendingPathComponent("defaults-backup.plist")
    }

    private static func isBackedUp(_ key: String) -> Bool {
        return key.lowercased().hasPrefix("alkugram")
    }

    /// What is set now, without registered defaults: the app domain, or every value when it cannot be read.
    private static func currentValues() -> [String: Any] {
        let defaults = UserDefaults.standard
        let all: [String: Any]
        if let bundleId = Bundle.main.bundleIdentifier, let domain = defaults.persistentDomain(forName: bundleId) {
            all = domain
        } else {
            all = defaults.dictionaryRepresentation()
        }
        return all.filter { isBackedUp($0.key) }
    }

    /// Restores the copy when `UserDefaults` lost it. Call first thing at launch, before anything reads a setting.
    /// Returns whether anything was restored.
    @discardableResult
    public static func restoreIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: markerKey) == nil, let url = fileUrl, let data = try? Data(contentsOf: url) else {
            return false
        }
        guard let values = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any], !values.isEmpty else {
            return false
        }
        for (key, value) in values where isBackedUp(key) {
            defaults.set(value, forKey: key)
        }
        queue.sync {
            lastSaved = values as NSDictionary
        }
        NSLog("[AlkuGram] restored %d settings from the file copy: UserDefaults had lost them", values.count)
        return true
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
        guard let url = fileUrl, !values.isEmpty else {
            return
        }
        let dictionary = values as NSDictionary
        if let lastSaved, lastSaved.isEqual(dictionary) {
            return
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0) else {
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
            lastSaved = dictionary
        } catch {
            NSLog("[AlkuGram] could not write the settings copy: %@", "\(error)")
        }
    }
}
