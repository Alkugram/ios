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
            "lang": alkuGramLanguage.rawValue,
            "accounts": accounts
        ]
        self.pingDisposable.set(shopRequest("POST", "/v1/stats/ping", body: body).start(completed: {
            UserDefaults.standard.set(now, forKey: AlkuGramStatsPinger.lastPingKey)
        }))
    }
}


// The admin panel (developer accounts only) is not part of App Store builds.
#if !ALKUGRAM_APPSTORE
private let adminKeyDefaultsKey = "alkugram.adminKey"

/// The platforms the service publishes builds for (`RELEASE_PLATFORMS` there).
private enum AdminPlatform: String, CaseIterable {
    case ios
    case android
    case macos
    case linux

    var title: String {
        switch self {
        case .ios: return "iOS"
        case .android: return "Android"
        case .macos: return "macOS"
        case .linux: return "Linux"
        }
    }

    /// The files the service takes for the platform (`RELEASE_PLATFORM_EXTENSIONS` there).
    var fileExtensions: [String] {
        switch self {
        case .ios: return ["ipa", "tipa"]
        case .android: return ["apk"]
        case .macos: return ["zip", "dmg"]
        case .linux: return ["appimage", "gz", "deb", "flatpak"]
        }
    }
}

private func adminPlatformTitle(_ value: String) -> String {
    return AdminPlatform(rawValue: value.lowercased())?.title ?? value
}

private struct AdminState: Equatable {
    var keyInput: String = ""
    var hasKey: Bool = UserDefaults.standard.string(forKey: adminKeyDefaultsKey)?.isEmpty == false
    var loading: Bool = false
    var error: String?
    var summary: NSDictionary?
    var fragmentUsdt: Bool?
    #if !ALKUGRAM_APPSTORE
    var sendAsEnabled: Bool?
    var sendAsPriceInput: String = ""
    var sendAsSavedPrice: Int64 = 0
    var sendAsLinkReady: Bool = false
    var sendAsSaving: Bool = false
    #endif
    var releases: [AdminPlatform: NSDictionary] = [:]
    var releasePlatform: AdminPlatform = .ios
    var releaseBuild: String = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    var releaseVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    var releaseUrl: String = UserDefaults.standard.string(forKey: "alkugram.admin.releaseUrl") ?? ""
    var releaseNotes: String = ""
    var publishing: Bool = false
    var crashes: NSArray?
    var crashesTotalWeek: Int = 0
}

private final class AdminArguments {
    var updateKey: (String) -> Void = { _ in }
    var saveKey: () -> Void = {}
    var resetKey: () -> Void = {}
    var refresh: () -> Void = {}
    var setFragmentUsdt: (Bool) -> Void = { _ in }
    var setSendAsEnabled: (Bool) -> Void = { _ in }
    var updateSendAsPrice: (String) -> Void = { _ in }
    var saveSendAsPrice: () -> Void = {}
    var selectReleasePlatform: (AdminPlatform) -> Void = { _ in }
    var updateReleaseBuild: (String) -> Void = { _ in }
    var updateReleaseVersion: (String) -> Void = { _ in }
    var updateReleaseUrl: (String) -> Void = { _ in }
    var pickReleaseFile: () -> Void = {}
    var updateReleaseNotes: (String) -> Void = { _ in }
    var publishRelease: () -> Void = {}
    var openCrash: (Int) -> Void = { _ in }
    var openPage: (AdminPage) -> Void = { _ in }
}

/// The admin panel is one page; only the crash reports open on a page of their own.
private enum AdminPage: Int32 {
    case main
    case crashes

    var title: String {
        switch self {
        case .main:
            return alkuL("Админка", "Admin", "管理", "الإدارة")
        case .crashes:
            return alkuL("Краши", "Crashes", "崩溃", "الأعطال")
        }
    }
}

private enum AdminEntry: ItemListNodeEntry {
    case keyHeader
    case keyInput(String)
    case keySave(Bool)
    case keyFooter
    case header(Int32, String)
    case row(Int32, Int32, String, String)
    case chart(Int32, String)
    case footer(Int32, String)
    case fragmentHeader
    case fragmentSwitch(Bool)
    case fragmentFooter
    case sendAsHeader
    case sendAsSwitch(Bool)
    case sendAsPrice(String)
    case sendAsSave(Bool)
    case sendAsFooter(String)
    case releaseHeader
    case releasePlatform(AdminPlatform, String, Bool)
    case releaseBuild(String)
    case releaseVersion(String)
    case releaseUrl(String)
    case releaseFile
    case releaseNotes(String)
    case releasePublish(String, Bool)
    case releaseFooter
    case crashHeader
    case crash(Int32, String, String)
    case crashFooter(String)
    case refresh(Bool)
    case resetKey
    case page(Int32, AdminPage, String)

    var section: ItemListSectionId {
        switch self {
        case .keyHeader, .keyInput, .keySave, .keyFooter:
            return 0
        case .fragmentHeader, .fragmentSwitch, .fragmentFooter:
            return 1
        case .sendAsHeader, .sendAsSwitch, .sendAsPrice, .sendAsSave, .sendAsFooter:
            return 4
        case .releaseHeader, .releasePlatform, .releaseBuild, .releaseVersion, .releaseUrl, .releaseFile, .releaseNotes, .releasePublish, .releaseFooter:
            return 2
        case .crashHeader, .crash, .crashFooter:
            return 3
        case let .header(section, _), let .row(section, _, _, _), let .chart(section, _), let .footer(section, _):
            return 10 + section
        case .page:
            return 5
        case .refresh, .resetKey:
            return 100
        }
    }

    var stableId: Int32 {
        switch self {
        case .keyHeader: return 0
        case .keyInput: return 1
        case .keySave: return 2
        case .keyFooter: return 3
        case .fragmentHeader: return 10
        case .fragmentSwitch: return 11
        case .fragmentFooter: return 12
        case .sendAsHeader: return 13
        case .sendAsSwitch: return 14
        case .sendAsPrice: return 15
        case .sendAsSave: return 16
        case .sendAsFooter: return 17
        case .releaseHeader: return 20
        case let .releasePlatform(platform, _, _): return 21 + Int32(AdminPlatform.allCases.firstIndex(of: platform) ?? 0)
        case .releaseBuild: return 25
        case .releaseVersion: return 26
        case .releaseUrl: return 27
        case .releaseFile: return 28
        case .releaseNotes: return 29
        case .releasePublish: return 30
        case .releaseFooter: return 31
        case .crashHeader: return 40
        case let .crash(index, _, _): return 41 + index
        case .crashFooter: return 999
        // The error section (header/footer 0) comes first on the page, so it sorts before everything else: an
        // ItemList asserts its entries are in stableId order.
        case let .header(section, _): return section == 0 ? -2 : 1000 + section * 1000
        case let .chart(section, _): return 1000 + section * 1000 + 1
        case let .row(section, index, _, _): return 1000 + section * 1000 + 2 + index
        case let .footer(section, _): return section == 0 ? -1 : 1000 + section * 1000 + 999
        case let .page(index, _, _): return 5 + index
        case .refresh: return 100_000
        case .resetKey: return 100_001
        }
    }

    static func <(lhs: AdminEntry, rhs: AdminEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AdminArguments
        switch self {
        case .keyHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("КЛЮЧ АДМИНИСТРАТОРА", "ADMIN KEY", "管理员密钥", "مفتاح المشرف"), sectionId: self.section)
        case let .keyInput(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: "🔑", textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: alkuL("ALKUGRAM_ADMIN_KEY с сервера", "ALKUGRAM_ADMIN_KEY from the server", "来自服务器的 ALKUGRAM_ADMIN_KEY", "ALKUGRAM_ADMIN_KEY من الخادم"), type: .password, spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateKey(value)
            }, action: {
                arguments.saveKey()
            })
        case let .keySave(enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Войти", "Sign In", "登录", "تسجيل الدخول"), kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.saveKey()
            })
        case .keyFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Тот же ключ, что в переменной ALKUGRAM_ADMIN_KEY у сервиса магазина на сервере. Хранится только на этом устройстве.", "The same key as ALKUGRAM_ADMIN_KEY of the shop service on the server. Stored only on this device.", "与服务器商店服务中的 ALKUGRAM_ADMIN_KEY 相同。仅保存在本设备。", "نفس مفتاح ALKUGRAM_ADMIN_KEY لخدمة المتجر على الخادم. يُخزَّن على هذا الجهاز فقط.")), sectionId: self.section)
        case let .header(_, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .row(_, _, title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .chart(_, data):
            return StatsGraphItem(presentationData: presentationData, systemStyle: .glass, graph: .Loaded(token: nil, data: data), type: .lines, sectionId: self.section, style: .blocks)
        case let .footer(_, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .fragmentHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОПЛАТА FRAGMENT", "FRAGMENT PAYMENT", "Fragment 付款", "دفع Fragment"), sectionId: self.section)
        case let .fragmentSwitch(usdt):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: "USDT", text: alkuL("Выключено — звёзды уходят за TON", "Off — stars are paid in TON", "关闭 — 使用 TON 支付星星", "إيقاف — تُدفع النجوم بـ TON"), value: usdt, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setFragmentUsdt(value)
            })
        case .fragmentFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Чем магазин платит Fragment при выдаче звёзд. USDT — это jetton на TON: на кошельке должен быть USDT и немного TON на комиссию сети.", "How the shop pays Fragment when delivering stars. USDT is a jetton on TON: the wallet needs USDT plus a little TON for the network fee.", "商店发放星星时如何向 Fragment 付款。USDT 是 TON 上的 jetton：钱包需有 USDT 及少量 TON 作为网络手续费。", "كيف يدفع المتجر لـ Fragment عند تسليم النجوم. USDT jetton على TON: يحتاج المحفظة USDT وقليل TON لرسوم الشبكة.")), sectionId: self.section)
        case .sendAsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ПОДПИСКА: ПИСАТЬ ОТ АККАУНТОВ", "SUBSCRIPTION: WRITE AS ACCOUNTS", "订阅：以其他账号发言", "الاشتراك: الكتابة بالحسابات"), sectionId: self.section)
        case let .sendAsSwitch(enabled):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Продавать подписку", "Sell the subscription", "出售订阅", "بيع الاشتراك"), value: enabled, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setSendAsEnabled(value)
            })
        case let .sendAsPrice(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Цена, ⭐", "Price, ⭐", "价格，⭐", "السعر، ⭐"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "100", type: .number, spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateSendAsPrice(value)
            }, action: {
                arguments.saveSendAsPrice()
            })
        case let .sendAsSave(enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Сохранить цену", "Save the price", "保存价格", "حفظ السعر"), kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.saveSendAsPrice()
            })
        case let .sendAsFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .releaseHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОБНОВЛЕНИЕ", "UPDATE", "更新", "التحديث"), sectionId: self.section)
        case let .releasePlatform(platform, published, selected):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: platform.title, subtitle: published, style: .left, checked: selected, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.selectReleasePlatform(platform)
            })
        case let .releaseBuild(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Номер сборки", "Build", "构建号", "رقم البناء"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "42", type: .number, spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateReleaseBuild(value)
            }, action: {})
        case let .releaseVersion(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Версия", "Version", "版本", "الإصدار"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "13.5", type: .regular(capitalization: false, autocorrection: false), spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateReleaseVersion(value)
            }, action: {})
        case .releaseFile:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Выбрать загруженный файл", "Choose an Uploaded File", "选择已上传的文件", "اختيار ملف مرفوع"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.pickReleaseFile()
            })
        case let .releaseUrl(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Ссылка", "Link", "链接", "رابط"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "https://t.me/…", type: .regular(capitalization: false, autocorrection: false), spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateReleaseUrl(value)
            }, action: {})
        case let .releaseNotes(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Что нового", "What's new", "新功能", "ما الجديد"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: alkuL("Коротко, одной строкой", "Short, one line", "简短，一行", "قصير، سطر واحد"), spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.updateReleaseNotes(value)
            }, action: {})
        case let .releasePublish(title, enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: enabled ? .generic : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.publishRelease()
            })
        case .releaseFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("У кого стоит сборка старше опубликованной, AlkuGram покажет «Доступно обновление» с этой ссылкой и текстом. Файл можно загрузить на https://push.alkugram.lol/shop/admin, после этого он появится в «Выбрать загруженный файл».\n\nmacOS: отсюда меняется только запись о выпуске, само обновление внутри Mac-клиента выпускает release.sh — для него нужна подпись.", "Anyone on an older build sees “Update available” with this link and text. Upload the file at https://push.alkugram.lol/shop/admin, then it shows in “Choose an Uploaded File”.\n\nmacOS: this only changes the published record; the update inside the Mac client comes from release.sh, which signs it.", "使用较旧构建的用户会看到「有可用更新」及此链接与文案。可在 https://push.alkugram.lol/shop/admin 上传文件，之后会出现在「选择已上传的文件」中。\n\nmacOS：此处仅更改发布记录；Mac 客户端内的更新由 release.sh 签名发布。", "من على بناء أقدم يرى «يتوفر تحديث» مع هذا الرابط والنص. ارفع الملف على https://push.alkugram.lol/shop/admin ثم يظهر في «اختيار ملف مرفوع».\n\nmacOS: يغيّر هذا سجل النشر فقط؛ التحديث داخل عميل Mac يصدره release.sh الذي يوقّعه.")), sectionId: self.section)
        case .crashHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("КРАШИ (30 ДНЕЙ)", "CRASHES (30 DAYS)", "崩溃（30 天）", "الأعطال (30 يوماً)"), sectionId: self.section)
        case let .crash(index, title, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openCrash(Int(index))
            })
        case let .crashFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .refresh(loading):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: loading ? alkuL("Загрузка…", "Loading…", "加载中…", "جارٍ التحميل…") : alkuL("Обновить", "Refresh", "刷新", "تحديث"), kind: loading ? .disabled : .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.refresh()
            })
        case let .page(_, page, label):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: page.title, label: label, sectionId: self.section, style: .blocks, action: {
                arguments.openPage(page)
            })
        case .resetKey:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Сбросить ключ", "Reset Key", "重置密钥", "إعادة تعيين المفتاح"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.resetKey()
            })
        }
    }
}

private func adminNumber(_ value: Any?) -> String {
    return "\((value as? NSNumber)?.intValue ?? 0)"
}

private func adminDeviceName(_ identifier: String) -> String {
    let names: [String: String] = [
        "iPhone19,2": "iPhone 18 Pro", "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max", "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,5": "iPhone 13", "iPhone14,4": "iPhone 13 mini",
        "arm64": alkuL("Симулятор", "Simulator", "模拟器", "المحاكي"), "x86_64": alkuL("Симулятор", "Simulator", "模拟器", "المحاكي")
    ]
    return names[identifier] ?? identifier
}

private func adminInt(_ value: Any?) -> Int {
    return (value as? NSNumber)?.intValue ?? 0
}

/// "12%" of `part` in `whole`, or nil when there is nothing to divide by.
private func adminPercent(_ part: Int, of whole: Int) -> String? {
    guard whole > 0 else {
        return nil
    }
    let value = Double(part) * 100.0 / Double(whole)
    return value >= 10.0 || value == 0.0 ? "\(Int(value.rounded()))%" : String(format: "%.1f%%", value)
}

private let adminDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
}()

/// One day of activity, oldest first, with days nobody opened the app filled in as zeros.
private struct AdminDay {
    var date: Date
    var active: Int
    var new: Int
    var platforms: [String: Int]
}

/// The days of `series` (a longer history, from a server that has it) or else `daily` (the last 14 days).
private func adminDays(_ summary: NSDictionary) -> [AdminDay] {
    let raw = (summary["series"] as? [[String: Any]]).flatMap { $0.isEmpty ? nil : $0 } ?? (summary["daily"] as? [[String: Any]]) ?? []
    var byDate: [Date: AdminDay] = [:]
    for item in raw {
        guard let day = item["day"] as? String, let date = adminDayFormatter.date(from: day) else {
            continue
        }
        var platforms: [String: Int] = [:]
        for (key, value) in (item["platforms"] as? [String: Any]) ?? [:] {
            platforms[key] = adminInt(value)
        }
        byDate[date] = AdminDay(date: date, active: adminInt(item["active"]), new: adminInt(item["new"]), platforms: platforms)
    }
    guard let first = byDate.keys.min(), let last = byDate.keys.max() else {
        return []
    }
    var result: [AdminDay] = []
    var date = first
    while date <= last {
        result.append(byDate[date] ?? AdminDay(date: date, active: 0, new: 0, platforms: [:]))
        date = date.addingTimeInterval(86400.0)
    }
    return result
}

/// Telegram's statistics chart data (the format channel stats graphs come in): a line per series over the days.
private func adminChartJson(days: [AdminDay], lines: [(name: String, color: String, value: (AdminDay) -> Int)]) -> String? {
    guard days.count >= 2, !lines.isEmpty else {
        return nil
    }
    var columns: [[Any]] = [["x"] + days.map { Int64($0.date.timeIntervalSince1970 * 1000.0) }]
    var types: [String: String] = ["x": "x"]
    var names: [String: String] = [:]
    var colors: [String: String] = [:]
    for (index, line) in lines.enumerated() {
        let id = "y\(index)"
        columns.append([id] + days.map { line.value($0) })
        types[id] = "line"
        names[id] = line.name
        colors[id] = line.color
    }
    let object: [String: Any] = ["columns": columns, "types": types, "names": names, "colors": colors]
    guard let data = try? JSONSerialization.data(withJSONObject: object), let string = String(data: data, encoding: .utf8) else {
        return nil
    }
    return string
}

private func adminEntries(_ state: AdminState, page: AdminPage) -> [AdminEntry] {
    if !state.hasKey {
        return page == .main ? [.keyHeader, .keyInput(state.keyInput), .keySave(!state.keyInput.isEmpty), .keyFooter] : []
    }
    var entries: [AdminEntry] = []
    if let error = state.error {
        entries.append(.header(0, alkuL("ОШИБКА", "ERROR", "错误", "خطأ")))
        entries.append(.footer(0, "❌ " + error))
    }
    if page == .main, let crashes = state.crashes {
        // Crash reports are the one part on a page of their own: the list is long and read only now and then.
        entries.append(.page(0, .crashes, crashes.count == 0 ? "0" : alkuL("\(state.crashesTotalWeek) за 7 дн.", "\(state.crashesTotalWeek) in 7 days", "7 天内 \(state.crashesTotalWeek)", "\(state.crashesTotalWeek) خلال 7 أيام")))
    }
    if page == .main, let usdt = state.fragmentUsdt {
        entries.append(.fragmentHeader)
        entries.append(.fragmentSwitch(usdt))
        entries.append(.fragmentFooter)
    }
    #if !ALKUGRAM_APPSTORE
    if page == .main, let enabled = state.sendAsEnabled {
        entries.append(.sendAsHeader)
        entries.append(.sendAsSwitch(enabled))
        entries.append(.sendAsPrice(state.sendAsPriceInput))
        let price = Int64(state.sendAsPriceInput) ?? 0
        entries.append(.sendAsSave(!state.sendAsSaving && price >= 1 && price <= 10000 && price != state.sendAsSavedPrice))
        let status: String
        if !enabled {
            status = alkuL("Выключено: в меню «Написать от имени…» другие аккаунты с замком, подписку не купить.", "Off: other accounts show locked in “Send message as…”, and the subscription cannot be bought.", "关闭：其他账号在「以…身份发送」中显示为锁定，无法购买订阅。", "إيقاف: تظهر الحسابات الأخرى مقفلة ولا يمكن شراء الاشتراك.")
        } else if state.sendAsLinkReady {
            status = alkuL("Продаётся: \(state.sendAsSavedPrice) ⭐ за 30 дней.", "On sale: \(state.sendAsSavedPrice) ⭐ per 30 days.", "在售：每 30 天 \(state.sendAsSavedPrice) ⭐。", "معروض: \(state.sendAsSavedPrice) ⭐ لكل 30 يوماً.")
        } else {
            status = alkuL("Ссылка на оплату не создана: проверьте токен бота у сервиса.", "No payment link: check the bot token of the service.", "未生成付款链接：请检查服务的机器人令牌。", "لا يوجد رابط دفع: تحقق من رمز البوت.")
        }
        entries.append(.sendAsFooter(status + "\n\n" + alkuL("Подписка за звёзды через @AlkuHelperbot, продлевается сама каждые 30 дней (другой период Telegram не разрешает), от 1 до 10 000 ⭐. Новая цена действует для новых подписок, старые продлеваются по своей.", "A Stars subscription through @AlkuHelperbot, renewed every 30 days (Telegram allows no other period), 1 to 10,000 ⭐. A new price applies to new subscriptions; existing ones renew at theirs.", "通过 @AlkuHelperbot 的星星订阅，每 30 天自动续订（Telegram 不允许其他周期），1 至 10000 ⭐。新价格仅适用于新订阅。", "اشتراك بالنجوم عبر @AlkuHelperbot يتجدد كل 30 يوماً (لا يسمح Telegram بمدة أخرى)، من 1 إلى 10000 ⭐. السعر الجديد للاشتراكات الجديدة فقط.")))
    }
    #endif
    if page == .main {
    entries.append(.releaseHeader)
    for platform in AdminPlatform.allCases {
        let published: String
        if let release = state.releases[platform] {
            let build = adminInt(release["build"])
            let version = release["version"] as? String ?? ""
            published = build > 0 ? alkuL("Опубликована сборка \(build)", "Build \(build) is published", "已发布构建 \(build)", "البناء \(build) منشور") + (version.isEmpty ? "" : " · \(version)") : alkuL("Ничего не опубликовано", "Nothing published", "未发布", "لا شيء منشور")
        } else {
            published = alkuL("Нет данных", "No data", "无数据", "لا بيانات")
        }
        entries.append(.releasePlatform(platform, published, platform == state.releasePlatform))
    }
    entries.append(.releaseBuild(state.releaseBuild))
    entries.append(.releaseVersion(state.releaseVersion))
    entries.append(.releaseUrl(state.releaseUrl))
    entries.append(.releaseFile)
    entries.append(.releaseNotes(state.releaseNotes))
    let releaseName = "\(state.releasePlatform.title) \(state.releaseBuild)"
    entries.append(.releasePublish(state.publishing ? alkuL("Публикуем…", "Publishing…", "正在发布…", "جارٍ النشر…") : alkuL("Опубликовать \(releaseName)", "Publish \(releaseName)", "发布 \(releaseName)", "نشر \(releaseName)"), !state.publishing && state.releaseUrl.hasPrefix("http") && (Int(state.releaseBuild) ?? 0) > 0))
    entries.append(.releaseFooter)
    }

    if page == .crashes, let crashes = state.crashes {
        entries.append(.crashHeader)
        for (index, item) in crashes.enumerated() {
            guard let item = item as? [String: Any] else {
                continue
            }
            let kind = item["kind"] as? String ?? "?"
            let reason = (item["reason"] as? String ?? "").components(separatedBy: "\n").first ?? ""
            let title = reason.isEmpty ? kind : "\(kind) · \(reason)"
            entries.append(.crash(Int32(index), String(title.prefix(60)), alkuL("×\(adminNumber(item["count"])) · \(adminNumber(item["installs"])) уст.", "×\(adminNumber(item["count"])) · \(adminNumber(item["installs"])) dev.", "×\(adminNumber(item["count"])) · \(adminNumber(item["installs"])) 台设备", "×\(adminNumber(item["count"])) · \(adminNumber(item["installs"])) جهاز")))
        }
        entries.append(.crashFooter(crashes.count == 0 ? alkuL("Крашей нет 🎉", "No crashes 🎉", "无崩溃 🎉", "لا أعطال 🎉") : alkuL("За 7 дней: \(state.crashesTotalWeek). Одинаковые падения собраны в одну строку; нажмите, чтобы посмотреть стек.", "Last 7 days: \(state.crashesTotalWeek). Identical crashes are grouped; tap one to see the stack.", "过去 7 天：\(state.crashesTotalWeek)。相同崩溃已合并为一行；点按可查看堆栈。", "آخر 7 أيام: \(state.crashesTotalWeek). التعطلات المتطابقة مجمّعة؛ انقر واحدة لرؤية المكدس.")))
    }

    if let summary = state.summary {
        let total = adminInt(summary["total"])
        let activeDay = adminInt(summary["active_day"])
        let activeWeek = adminInt(summary["active_week"])
        let activeMonth = adminInt(summary["active_month"])
        let days = adminDays(summary)

        if page == .main {
        entries.append(.header(1, alkuL("ПОЛЬЗОВАТЕЛИ", "USERS", "用户", "المستخدمون")))
        func withShare(_ value: Int, of whole: Int) -> String {
            if let percent = adminPercent(value, of: whole), value != whole {
                return alkuL("\(value) · \(percent) от всех", "\(value) · \(percent) of all", "\(value) · 占全部 \(percent)", "\(value) · \(percent) من الكل")
            }
            return "\(value)"
        }
        var overview: [(String, String)] = [
            (alkuL("Всего установок", "Total Installs", "总安装量", "إجمالي التثبيتات"), "\(total)"),
            (alkuL("Активны за 24 часа", "Active in 24 Hours", "24 小时内活跃", "نشط خلال 24 ساعة"), withShare(activeDay, of: total)),
            (alkuL("Активны за 7 дней", "Active in 7 Days", "7 日内活跃", "نشط خلال 7 أيام"), withShare(activeWeek, of: total)),
            (alkuL("Активны за 30 дней", "Active in 30 Days", "30 天内活跃", "نشط خلال 30 يومًا"), withShare(activeMonth, of: total)),
            (alkuL("Новые за 24 часа", "New in 24 Hours", "24 小时内新增", "جديد خلال 24 ساعة"), "+\(adminInt(summary["new_today"]))"),
            (alkuL("Новые за 7 дней", "New in 7 Days", "7 日内新增", "جديد خلال 7 أيام"), "+\(adminInt(summary["new_week"]))"),
            (alkuL("Аккаунтов у активных за 7 дней", "Accounts of Users Active in 7 Days", "7 天内活跃用户数", "حسابات المستخدمين النشطين خلال 7 أيام"), activeWeek > 0 ? alkuL("\(adminInt(summary["accounts_week"])) · ~\(String(format: "%.1f", Double(adminInt(summary["accounts_week"])) / Double(activeWeek))) на устройство", "\(adminInt(summary["accounts_week"])) · ~\(String(format: "%.1f", Double(adminInt(summary["accounts_week"])) / Double(activeWeek))) per device", "\(adminInt(summary["accounts_week"])) · ~\(String(format: "%.1f", Double(adminInt(summary["accounts_week"])) / Double(activeWeek))) 每台设备", "\(adminInt(summary["accounts_week"])) · ~\(String(format: "%.1f", Double(adminInt(summary["accounts_week"])) / Double(activeWeek))) لكل جهاز") : adminNumber(summary["accounts_week"]))
        ]
        if let stickiness = adminPercent(activeDay, of: activeMonth) {
            overview.append((alkuL("Возвращаются каждый день (DAU/MAU)", "Come Back Daily (DAU/MAU)", "每日回访（DAU/MAU）", "العودة يوميًا (DAU/MAU)"), stickiness))
        }
        if days.count >= 2 {
            let today = days[days.count - 1]
            let yesterday = days[days.count - 2]
            let delta = today.active - yesterday.active
            overview.append((alkuL("Сегодня против вчера (UTC)", "Today vs Yesterday (UTC)", "今日与昨日对比 (UTC)", "اليوم مقابل أمس (UTC)"), "\(today.active) / \(yesterday.active) · \(delta >= 0 ? "▲ +" : "▼ ")\(delta)"))
        }
        for (index, row) in overview.enumerated() {
            entries.append(.row(1, Int32(index), row.0, row.1))
        }
        entries.append(.footer(1, alkuL("Установка — одно устройство с AlkuGram (переустановка — та же установка, id хранится в связке ключей). Активный — открыл приложение; отметка уходит не чаще раза в 3 часа. DAU/MAU — какая доля тех, кто заходил за месяц, заходит каждый день.", "An install is one device with AlkuGram (a reinstall keeps it: the id lives in the Keychain). Active means the app was opened; a check-in is sent at most once every 3 hours. DAU/MAU is the share of the month's users who open the app daily.", "一次安装即一台装有 AlkuGram 的设备（重新安装仍算同一安装，id 存在钥匙串中）。活跃指打开了应用；签到最多每 3 小时发送一次。DAU/MAU 是当月用户中每天打开应用的比例。", "التثبيت جهاز واحد مع AlkuGram (إعادة التثبيت تحافظ عليه: المعرّف في Keychain). نشط يعني فُتح التطبيق؛ تُرسل علامة الحضور مرة كل 3 ساعات كحد أقصى. DAU/MAU حصة مستخدمي الشهر الذين يفتحون التطبيق يوميًا.")))

        if let json = adminChartJson(days: days, lines: [
            (alkuL("Активные", "Active", "活跃", "نشط"), "#3497ED", { $0.active }),
            (alkuL("Новые", "New", "新", "جديد"), "#4BD964", { $0.new })
        ]) {
            entries.append(.header(2, alkuL("АКТИВНОСТЬ ПО ДНЯМ (UTC)", "ACTIVITY BY DAY (UTC)", "按日活跃度 (UTC)", "النشاط حسب اليوم (UTC)")))
            entries.append(.chart(2, json))
            let peak = days.max(by: { $0.active < $1.active })
            let newTotal = days.reduce(0, { $0 + $1.new })
            var footer = alkuL("Активные — сколько устройств открыли AlkuGram за день, новые — сколько поставили его впервые. Внизу — весь период: потяните рамку, чтобы выбрать отрезок; нажмите на график, чтобы увидеть день.", "Active is how many devices opened AlkuGram that day, new is how many installed it for the first time. Below is the whole period: drag the frame to pick a range; tap the chart to see a day.", "活跃为当日打开 AlkuGram 的设备数，新增为首次安装数。下方为整个时段：拖动框选范围；点按图表查看某一天。", "النشط عدد الأجهزة التي فتحت AlkuGram ذلك اليوم، والجديد من ثبّت لأول مرة. أدناه الفترة كاملة: اسحب الإطار لاختيار نطاق؛ انقر الرسم ليوم.")
            if let peak, peak.active > 0 {
                footer += alkuL("\n\nЗа \(days.count) дн.: пик \(peak.active) активных (\(adminDayFormatter.string(from: peak.date))), новых всего +\(newTotal).", "\n\nOver \(days.count) days: peak of \(peak.active) active (\(adminDayFormatter.string(from: peak.date))), +\(newTotal) new in all.", "\n\n\(days.count) 天内：活跃峰值 \(peak.active)（\(adminDayFormatter.string(from: peak.date))），新增合计 +\(newTotal)。", "\n\nخلال \(days.count) أيام: ذروة \(peak.active) نشط (\(adminDayFormatter.string(from: peak.date)))، +\(newTotal) جديد إجمالًا.")
            }
            entries.append(.footer(2, footer))
        }
        }

        if page == .main, let regdates = summary["regdates"] as? [String: Any] {
            entries.append(.header(7, alkuL("ДАТЫ РЕГИСТРАЦИИ ПО ID", "REGISTRATION DATES BY ID", "按 ID 的注册日期", "تواريخ التسجيل حسب المعرّف")))
            var rows: [(String, String)] = [
                (alkuL("Собрано пар", "Pairs Collected", "已收集的对", "الأزواج المجمَّعة"), "\(adminInt(regdates["samples"]))"),
                (alkuL("Новых за 24 часа", "New in 24 Hours", "24 小时内新增", "جديد خلال 24 ساعة"), "+\(adminInt(regdates["samples_day"]))"),
                (alkuL("Новых за 7 дней", "New in 7 Days", "7 日内新增", "جديد خلال 7 أيام"), "+\(adminInt(regdates["samples_week"]))"),
                (alkuL("Диапазонов ID (по 100 000)", "ID Ranges (100,000 each)", "ID 区间（每段 100,000）", "نطاقات المعرّف (100,000 لكل نطاق)"), "\(adminInt(regdates["buckets"]))"),
                (alkuL("Месяцев покрыто", "Months Covered", "覆盖月数", "الأشهر المشمولة"), "\(adminInt(regdates["months"]))"),
                (alkuL("Устройств прислали", "Devices Reporting", "上报的设备", "الأجهزة المُبلّغة"), "\(adminInt(regdates["reporters"]))"),
                (alkuL("Точек в шкале", "Anchors Served", "锚点服务数", "نقاط الربط المقدَّمة"), "\(adminInt(regdates["anchors"]))")
            ]
            if let first = regdates["first_month"] as? String, let last = regdates["last_month"] as? String {
                rows.append((alkuL("Период", "Range", "范围", "النطاق"), "\(first) … \(last)"))
            }
            if let maxId = regdates["max_id"] as? NSNumber, maxId.int64Value > 0 {
                rows.append((alkuL("Самый новый ID", "Newest ID", "最新 ID", "أحدث معرّف"), "\(maxId.int64Value)"))
            }
            for (index, row) in rows.enumerated() {
                entries.append(.row(7, Int32(index), row.0, row.1))
            }
            entries.append(.footer(7, alkuL("Пары «ID, округлённый до 100 000 → месяц», которые Telegram показывает в новых чатах и профилях не из контактов. Приходят анонимно, у каждой пары один голос от устройства. Раз в 12 часов клиенты скачивают медиану ID каждого месяца и уточняют по ней оценку в профилях.", "(ID rounded to 100,000 → month) pairs that Telegram shows in new chats and non-contact profiles. They arrive anonymously, one vote per device per pair. Every 12 hours clients download each month's median ID and refine the profile estimate with it.", "Telegram 在新聊天和非联系人资料中显示的（ID 四舍五入到 100,000 → 月份）配对。匿名送达，每对每设备一票。每 12 小时客户端下载各月 ID 中位数并据此细化资料中的估计。", "أزواج (المعرّف مقرّب إلى 100,000 ← الشهر) التي يعرضها Telegram في محادثات جديدة وملفات غير جهات الاتصال. تصل مجهولة المصدر، صوت واحد لكل جهاز لكل زوج. كل 12 ساعة تنزّل العملاء وسيط معرّف كل شهر وتُحسّن التقدير في الملفات.")))
        }

        let breakdowns: [(Int32, String, String, (String) -> String)] = [
            (3, "versions", alkuL("СБОРКИ (АКТИВНЫЕ ЗА 7 ДНЕЙ)", "BUILDS (ACTIVE IN 7 DAYS)", "构建版本（7 天内活跃）", "البناءات (نشطة خلال 7 أيام)"), { alkuL("Сборка \($0)", "Build \($0)", "构建 \($0)", "البناء \($0)") }),
            (4, "devices", alkuL("УСТРОЙСТВА (АКТИВНЫЕ ЗА 7 ДНЕЙ)", "DEVICES (ACTIVE IN 7 DAYS)", "设备（7 天内活跃）", "الأجهزة (نشطة خلال 7 أيام)"), adminDeviceName),
            (5, "os", alkuL("ВЕРСИИ СИСТЕМЫ (АКТИВНЫЕ ЗА 7 ДНЕЙ)", "OS VERSIONS (ACTIVE IN 7 DAYS)", "系统版本（7 天内活跃）", "إصدارات النظام (نشطة خلال 7 أيام)"), { $0 }),
            (6, "langs", alkuL("ЯЗЫК", "LANGUAGE", "语言", "اللغة"), { $0 == "en" ? "English" : ($0 == "ru" ? "Русский" : $0) }),
            (8, "platforms", alkuL("ПЛАТФОРМЫ (АКТИВНЫЕ ЗА 7 ДНЕЙ)", "PLATFORMS (ACTIVE IN 7 DAYS)", "平台（7 天内活跃）", "المنصات (نشطة خلال 7 أيام)"), adminPlatformTitle)
        ]
        if page == .main {
        for (section, key, title, format) in breakdowns {
            guard let items = summary[key] as? [[String: Any]], !items.isEmpty else {
                continue
            }
            entries.append(.header(section, title))
            for (index, item) in items.enumerated() {
                let count = adminInt(item["count"])
                let label = adminPercent(count, of: activeWeek).map { "\(count) · \($0)" } ?? "\(count)"
                entries.append(.row(section, Int32(index), format(item["value"] as? String ?? "?"), label))
            }
        }
        let platformNames = Array(Set(days.flatMap { $0.platforms.keys })).sorted()
        if platformNames.count >= 2, let json = adminChartJson(days: days, lines: platformNames.enumerated().map { index, name -> (name: String, color: String, value: (AdminDay) -> Int) in
            let colors = ["#3497ED", "#4BD964", "#F5A623", "#FE3C30"]
            let title = adminPlatformTitle(name)
            return (title, colors[index % colors.count], { $0.platforms[name] ?? 0 })
        }) {
            entries.append(.header(9, alkuL("АКТИВНЫЕ ПО ПЛАТФОРМАМ", "ACTIVE BY PLATFORM", "按平台统计活跃", "النشط حسب المنصة")))
            entries.append(.chart(9, json))
        }
        }
    }
    entries.append(.refresh(state.loading))
    if page == .main {
        entries.append(.resetKey)
    }
    return entries
}

func alkuGramAdminController(context: AccountContext) -> ViewController {
    let arguments = AdminArguments()
    let initialState = AdminState()
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((inout AdminState) -> Void) -> Void = { f in
        statePromise.set(stateValue.modify { state in
            var state = state
            f(&state)
            return state
        })
    }
    let loadDisposable = MetaDisposable()
    let settingsDisposable = MetaDisposable()
    let extraDisposable = MetaDisposable()
    let publishDisposable = MetaDisposable()
    let filesDisposable = MetaDisposable()
    var presentImpl: ((ViewController) -> Void)?

    arguments.refresh = {
        guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), !key.isEmpty else {
            return
        }
        updateState { state in
            state.loading = true
            state.error = nil
        }
        let headers = ["X-Admin-Key": key]
        loadDisposable.set((combineLatest(
            shopRequest("GET", "/v1/stats/summary", headers: headers),
            shopRequest("GET", "/v1/admin/settings", headers: headers)
        )
        |> deliverOnMainQueue).start(next: { summary, settings in
            updateState { state in
                state.loading = false
                state.summary = summary as NSDictionary
                state.fragmentUsdt = (settings["fragment_currency"] as? String) != "ton"
                #if !ALKUGRAM_APPSTORE
                applySendAsSettings(&state, settings)
                #endif
            }
        }, error: { error in
            updateState { state in
                state.loading = false
                state.error = error == "forbidden" ? alkuL("Неверный ключ", "Wrong key", "密钥错误", "مفتاح خاطئ") : error
            }
        }))
        // Optional parts: an older server without these endpoints just leaves the sections out.
        let optional: (Signal<[String: Any], String>) -> Signal<[String: Any]?, NoError> = { signal in
            return signal
            |> map { value -> [String: Any]? in value }
            |> `catch` { _ -> Signal<[String: Any]?, NoError> in .single(nil) }
        }
        extraDisposable.set((combineLatest(
            combineLatest(AdminPlatform.allCases.map { optional(shopRequest("GET", "/v1/app/latest?platform=\($0.rawValue)")) }),
            optional(shopRequest("GET", "/v1/admin/crashes", headers: headers))
        )
        |> deliverOnMainQueue).start(next: { releases, crashes in
            updateState { state in
                for (platform, release) in zip(AdminPlatform.allCases, releases) {
                    if let release {
                        state.releases[platform] = release as NSDictionary
                    }
                }
                if let crashes {
                    state.crashes = (crashes["groups"] as? [[String: Any]] ?? []) as NSArray
                    state.crashesTotalWeek = adminInt(crashes["total_week"])
                }
            }
        }))
    }
    arguments.selectReleasePlatform = { platform in
        updateState { state in
            guard state.releasePlatform != platform else {
                return
            }
            state.releasePlatform = platform
            state.releaseNotes = ""
            if platform == .ios {
                let initial = AdminState()
                state.releaseBuild = initial.releaseBuild
                state.releaseVersion = initial.releaseVersion
                state.releaseUrl = initial.releaseUrl
            } else {
                // Another platform's build number and link are not this app's: they are typed in or picked.
                state.releaseBuild = ""
                state.releaseVersion = state.releases[platform]?["version"] as? String ?? ""
                state.releaseUrl = ""
            }
        }
    }
    arguments.updateReleaseBuild = { value in
        updateState { $0.releaseBuild = value.filter { $0.isASCII && $0.isNumber } }
    }
    arguments.updateReleaseVersion = { value in
        updateState { $0.releaseVersion = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    arguments.pickReleaseFile = {
        guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), !key.isEmpty else {
            return
        }
        filesDisposable.set((shopRequest("GET", "/v1/admin/uploads", headers: ["X-Admin-Key": key])
        |> deliverOnMainQueue).start(next: { result in
            let platform = stateValue.with { $0.releasePlatform }
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let files = (result["files"] as? [[String: Any]] ?? []).filter { file in
                return platform.fileExtensions.contains(((file["name"] as? String ?? "") as NSString).pathExtension.lowercased())
            }
            let actionSheet = ActionSheetController(presentationData: presentationData)
            var items: [ActionSheetItem] = [ActionSheetTextItem(title: files.isEmpty ? alkuL("Для \(platform.title) файлов на сервере нет. Загрузите файл на https://push.alkugram.lol/shop/admin.", "No files for \(platform.title) on the server. Upload one at https://push.alkugram.lol/shop/admin.", "服务器上没有 \(platform.title) 的文件。请在 https://push.alkugram.lol/shop/admin 上传。", "لا توجد ملفات لـ \(platform.title) على الخادم. ارفع ملفًا على https://push.alkugram.lol/shop/admin.") : alkuL("Файлы для \(platform.title), новые сверху", "Files for \(platform.title), newest first", "\(platform.title) 的文件，最新在前", "ملفات \(platform.title)، الأحدث أولًا"))]
            for file in files.prefix(8) {
                guard let name = file["name"] as? String, let url = file["url"] as? String else {
                    continue
                }
                let megabytes = String(format: "%.1f", Double((file["bytes"] as? NSNumber)?.int64Value ?? 0) / 1048576.0)
                let shortName = name.count > 24 ? "\(name.prefix(8))….\((name as NSString).pathExtension)" : name
                items.append(ActionSheetButtonItem(title: "\(shortName) · \(megabytes) MB", color: .accent, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    updateState { $0.releaseUrl = url }
                }))
            }
            actionSheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])])
            presentImpl?(actionSheet)
        }, error: { error in
            updateState { $0.error = error == "forbidden" ? alkuL("Неверный ключ", "Wrong key", "密钥错误", "مفتاح خاطئ") : error }
        }))
    }
    arguments.updateReleaseUrl = { value in
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if stateValue.with({ $0.releasePlatform }) == .ios {
            UserDefaults.standard.set(value, forKey: "alkugram.admin.releaseUrl")
        }
        updateState { $0.releaseUrl = value }
    }
    arguments.updateReleaseNotes = { value in
        updateState { $0.releaseNotes = value }
    }
    arguments.publishRelease = {
        guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), !key.isEmpty else {
            return
        }
        let state = stateValue.with { $0 }
        guard let build = Int(state.releaseBuild), build > 0, !state.publishing else {
            return
        }
        let platform = state.releasePlatform
        let publish: () -> Void = {
            updateState { $0.publishing = true }
            publishDisposable.set((shopRequest("POST", "/v1/admin/release", body: ["platform": platform.rawValue, "build": build, "version": state.releaseVersion, "url": state.releaseUrl, "notes": state.releaseNotes], headers: ["X-Admin-Key": key])
            |> deliverOnMainQueue).start(next: { result in
                updateState { state in
                    state.publishing = false
                    state.releases[platform] = result as NSDictionary
                    state.error = nil
                }
            }, error: { error in
                updateState { state in
                    state.publishing = false
                    state.error = error == "forbidden" ? alkuL("Неверный ключ", "Wrong key", "密钥错误", "مفتاح خاطئ") : error
                }
            }))
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        presentImpl?(textAlertController(context: context, title: alkuL("Опубликовать \(platform.title) \(build)?", "Publish \(platform.title) \(build)?", "发布 \(platform.title) \(build)？", "نشر \(platform.title) \(build)؟"), text: alkuL("Все, у кого сборка старше, увидят уведомление об обновлении с этой ссылкой:\n\(state.releaseUrl)", "Everyone on an older build will see an update notice with this link:\n\(state.releaseUrl)", "使用较旧构建的所有人都会看到带有此链接的更新通知：\n\(state.releaseUrl)", "سيرى كل من لديه بناء أقدم إشعار تحديث بهذا الرابط:\n\(state.releaseUrl)"), actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: alkuL("Опубликовать", "Publish", "发布", "نشر"), action: publish)
        ]))
    }
    arguments.openCrash = { index in
        guard let crashes = stateValue.with({ $0.crashes }), index < crashes.count, let item = crashes[index] as? [String: Any] else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let kind = item["kind"] as? String ?? "?"
        let reason = item["reason"] as? String ?? ""
        let stack = item["stack"] as? String ?? ""
        let device = adminDeviceName(item["device"] as? String ?? "")
        let lastBuild = adminNumber(item["last_build"])
        let full = "\(kind)\n\(reason)\nbuild \(lastBuild) · \(device) · \(item["os"] as? String ?? "")\n\n\(stack)"
        let preview = stack.components(separatedBy: "\n").prefix(12).joined(separator: "\n")
        let text = "\(reason)\n\(alkuL("Сборка", "Build", "构建", "البناء")) \(lastBuild) · \(device)\n\n\(preview)"
        presentImpl?(textAlertController(context: context, title: kind, text: text, actions: [
            TextAlertAction(type: .genericAction, title: alkuL("Скопировать", "Copy", "复制", "نسخ"), action: {
                UIPasteboard.general.string = full
            }),
            TextAlertAction(type: .genericAction, title: alkuL("Исправлено", "Resolved", "已解决", "تم الحل"), action: {
                guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), let signature = item["signature"] as? String else {
                    return
                }
                let _ = (shopRequest("POST", "/v1/admin/crashes/resolve", body: ["signature": signature], headers: ["X-Admin-Key": key])
                |> deliverOnMainQueue).start(completed: {
                    arguments.refresh()
                })
            }),
            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Close, action: {})
        ], actionLayout: .vertical))
    }
    arguments.setFragmentUsdt = { usdt in
        guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), !key.isEmpty else {
            return
        }
        let previous = stateValue.with { $0.fragmentUsdt }
        updateState { $0.fragmentUsdt = usdt }
        settingsDisposable.set((shopRequest("POST", "/v1/admin/settings", body: ["fragment_currency": usdt ? "usdt_ton" : "ton"], headers: ["X-Admin-Key": key])
        |> deliverOnMainQueue).start(next: { result in
            updateState { $0.fragmentUsdt = (result["fragment_currency"] as? String) != "ton" }
        }, error: { error in
            updateState { state in
                state.fragmentUsdt = previous
                state.error = error == "forbidden" ? alkuL("Неверный ключ", "Wrong key", "密钥错误", "مفتاح خاطئ") : error
            }
        }))
    }
    #if !ALKUGRAM_APPSTORE
    func postSendAsSettings(_ body: [String: Any]) {
        guard let key = UserDefaults.standard.string(forKey: adminKeyDefaultsKey), !key.isEmpty else {
            return
        }
        updateState { $0.sendAsSaving = true }
        settingsDisposable.set((shopRequest("POST", "/v1/admin/settings", body: body, headers: ["X-Admin-Key": key])
        |> deliverOnMainQueue).start(next: { result in
            updateState { state in
                state.sendAsSaving = false
                state.error = nil
                applySendAsSettings(&state, result)
            }
        }, error: { error in
            updateState { state in
                state.sendAsSaving = false
                state.error = error == "forbidden" ? alkuL("Неверный ключ", "Wrong key", "密钥错误", "مفتاح خاطئ") : error
            }
            arguments.refresh()
        }))
    }
    arguments.setSendAsEnabled = { enabled in
        updateState { $0.sendAsEnabled = enabled }
        postSendAsSettings(["sendas_enabled": enabled])
    }
    arguments.updateSendAsPrice = { value in
        updateState { $0.sendAsPriceInput = value.filter { $0.isNumber } }
    }
    arguments.saveSendAsPrice = {
        guard let price = Int64(stateValue.with { $0.sendAsPriceInput }), price >= 1, price <= 10000 else {
            return
        }
        postSendAsSettings(["sendas_price": price])
    }
    #endif
    arguments.updateKey = { value in
        updateState { $0.keyInput = value.trimmingCharacters(in: .whitespacesAndNewlines) }
    }
    arguments.saveKey = {
        let key = stateValue.with { $0.keyInput }
        guard !key.isEmpty else {
            return
        }
        UserDefaults.standard.set(key, forKey: adminKeyDefaultsKey)
        updateState { state in
            state.hasKey = true
            state.keyInput = ""
        }
        arguments.refresh()
    }
    arguments.resetKey = {
        UserDefaults.standard.removeObject(forKey: adminKeyDefaultsKey)
        loadDisposable.set(nil)
        settingsDisposable.set(nil)
        updateState { state in
            state = AdminState()
        }
    }

    // Every page shows the same state, so a refresh or a publish on one is seen on the others.
    func makePageController(_ page: AdminPage) -> ItemListController {
        var signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, statePromise.get())
        |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
            let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(page.title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
            let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: adminEntries(state, page: page), style: .blocks)
            return (controllerState, (listState, arguments))
        }
        if page == .main {
            signal = signal
            |> afterDisposed {
                loadDisposable.dispose()
                settingsDisposable.dispose()
                extraDisposable.dispose()
                publishDisposable.dispose()
                filesDisposable.dispose()
            }
        }
        return ItemListController(context: context, state: signal)
    }

    arguments.refresh()
    let controller = makePageController(.main)
    presentImpl = { [weak controller] c in
        // From the page on screen: the main one is covered while the crash reports are open, and presents nothing then.
        let top = (controller?.navigationController as? NavigationController)?.topViewController as? ViewController
        (top ?? controller)?.present(c, in: .window(.root))
    }
    arguments.openPage = { [weak controller] page in
        controller?.push(makePageController(page))
    }
    return controller
}
#endif

#if !ALKUGRAM_APPSTORE
/// The send-as-account subscription's part of `/v1/admin/settings` (absent on a service without it: the section stays
/// hidden).
private func applySendAsSettings(_ state: inout AdminState, _ settings: [String: Any]) {
    guard let enabled = settings["sendas_enabled"] as? Bool else {
        return
    }
    let price = (settings["sendas_price"] as? NSNumber)?.int64Value ?? 0
    state.sendAsEnabled = enabled
    state.sendAsSavedPrice = price
    state.sendAsPriceInput = price > 0 ? "\(price)" : ""
    state.sendAsLinkReady = ((settings["sendas_link"] as? String) ?? "").isEmpty == false
}
#endif
