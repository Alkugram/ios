import Foundation
import UIKit

/// AlkuGram "New Year Interface": falling snow over the whole app and festive decorations (snow caps, garlands,
/// icicles, frost rims, sparkles) on the tab bar, the glass buttons and fields, and the profile. A port of the
/// "NewYear Interface" exteraGram plugin by @coshize; the presets below are the plugin's.
///
/// The drawing is native; the plugin only turns it on and passes its settings. Everything here runs on the main thread.
public struct AlkuGramFestiveSettings: Equatable {
    /// Master switch (the plugin being installed and enabled).
    public var enabled: Bool = false

    public var snowEnabled: Bool = true
    /// 0 everywhere, 1 only in chats, 2 chat list and chats.
    public var snowArea: Int = 0

    /// Tab bar: snow cap, garland and frost.
    public var navbarEnabled: Bool = true
    /// Glass buttons (back, search, menu), the message field, folders.
    public var glassPillsEnabled: Bool = true
    /// Profile: avatar ring and the big action buttons.
    public var profileEnabled: Bool = true
    /// 0 snow cap + garland, 1 frosty (ice and icicles), 2 warm garland, 3 northern lights and sparkles.
    public var decorStyle: Int = 0
    /// 0 assorted, 1 warm gold, 2 ice neon.
    public var garlandPalette: Int = 0
    /// Sparkles on the buttons and the glow of the selected tab.
    public var activeGlow: Bool = true

    /// Indices into the presets below.
    public var density: Int = 1
    public var speed: Int = 1
    public var wind: Int = 1
    /// 0 bokeh, 1 snowflakes, 2 mixed.
    public var snowStyle: Int = 2
    public var snowSize: Int = 0
    public var snowOpacity: Int = 4
    /// 0 auto (by theme), 1 white, 2 ice blue, 3 warm.
    public var snowColor: Int = 0

    public init() {
    }

    public var showsSnow: Bool {
        return self.enabled && self.snowEnabled
    }
}

public enum AlkuGramFestivePresets {
    public static let densityCounts: [Int] = [26, 50, 82]
    public static let speedMultipliers: [CGFloat] = [0.6, 1.0, 1.55]
    public static let windStrengths: [CGFloat] = [0.0, 18.0, 48.0]
    public static let sizeMultipliers: [CGFloat] = [0.45, 0.70, 1.0, 1.35, 1.75]
    public static let opacityMultipliers: [CGFloat] = [0.25, 0.50, 0.75, 1.0, 1.35]

    static let colorDarkAuto = RGB(240, 247, 255)
    static let colorLightAuto = RGB(118, 165, 214)
    static let colorPresets: [RGB?] = [nil, RGB(255, 255, 255), RGB(188, 226, 255), RGB(255, 241, 204)]

    static let garlandPalettes: [[RGB]] = [
        [RGB(255, 208, 88), RGB(255, 86, 98), RGB(82, 232, 152), RGB(110, 204, 255)],
        [RGB(255, 214, 102), RGB(255, 236, 168), RGB(255, 184, 78)],
        [RGB(128, 214, 255), RGB(235, 248, 255), RGB(98, 238, 224)]
    ]

    static func value<T>(_ array: [T], _ index: Int) -> T {
        return array[max(0, min(array.count - 1, index))]
    }
}

struct RGB: Hashable {
    var r: UInt8
    var g: UInt8
    var b: UInt8

    init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    func color(alpha: CGFloat) -> UIColor {
        return UIColor(red: CGFloat(self.r) / 255.0, green: CGFloat(self.g) / 255.0, blue: CGFloat(self.b) / 255.0, alpha: alpha)
    }

    func cgColor(_ alpha: Int) -> CGColor {
        return self.color(alpha: CGFloat(max(0, min(255, alpha))) / 255.0).cgColor
    }
}

/// Something that draws festive decorations and has to redraw when the settings or the theme change.
public protocol AlkuGramFestiveHost: AnyObject {
    func alkuGramFestiveDidChange()
}

public final class AlkuGramFestive {
    public static let didChangeNotification = Notification.Name("AlkuGramFestiveDidChange")

    private static let hosts = NSHashTable<AnyObject>.weakObjects()

    /// Set by the "NewYear Interface" plugin (`alkugram_ui.set_festive`); not persisted, so removing or disabling
    /// the plugin, or a plugin that fails to load, leaves the interface plain.
    public static var settings = AlkuGramFestiveSettings() {
        didSet {
            if settings != oldValue {
                AlkuGramFestive.notify()
            }
        }
    }

    /// `alkugram_ui.set_particles`: hearts, stars, confetti, emoji… over the interface. Not persisted.
    public static var particles = AlkuGramParticleSettings() {
        didSet {
            if particles != oldValue {
                AlkuGramFestive.notify()
            }
        }
    }

    /// `alkugram_ui.set_screen_filter`: tint, vignette and grain over the interface. Not persisted.
    public static var screenFilter = AlkuGramScreenFilter() {
        didSet {
            if screenFilter != oldValue {
                AlkuGramFestive.notify()
            }
        }
    }

    /// `alkugram_ui.set_flow`: a flowing gradient over the interface. Not persisted.
    public static var flow = AlkuGramFlowSettings() {
        didSet {
            if flow != oldValue {
                AlkuGramFestive.notify()
            }
        }
    }

    /// Whether the app's (Telegram) theme is dark; set by the app from its presentation data.
    public static var isDarkTheme: Bool = false {
        didSet {
            if isDarkTheme != oldValue {
                AlkuGramFestive.notify()
            }
        }
    }

    public static func update(_ f: (inout AlkuGramFestiveSettings) -> Void) {
        var value = AlkuGramFestive.settings
        f(&value)
        AlkuGramFestive.settings = value
    }

    /// Hosts are held weakly; registering twice is harmless.
    public static func register(_ host: AlkuGramFestiveHost) {
        AlkuGramFestive.hosts.add(host)
    }

    private static func notify() {
        for host in AlkuGramFestive.hosts.allObjects {
            (host as? AlkuGramFestiveHost)?.alkuGramFestiveDidChange()
        }
        NotificationCenter.default.post(name: AlkuGramFestive.didChangeNotification, object: nil)
    }
}
