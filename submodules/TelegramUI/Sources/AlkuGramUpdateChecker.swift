import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import PresentationDataUtils

/// AlkuGram: asks the AlkuGram service which build is current (/v1/app/latest, published from the admin
/// panel) and offers the update when this install is older. Checked on launch and when the app comes to
/// the foreground, at most every few hours; "Later" hides the offer for that build for a day. A build
/// older than `min_build` gets the offer every time, without "Later".
final class AlkuGramUpdateChecker {
    static let shared = AlkuGramUpdateChecker()

    private static let lastCheckKey = "alkugram.update.lastCheck"
    private static let postponedBuildKey = "alkugram.update.postponedBuild"
    private static let postponedUntilKey = "alkugram.update.postponedUntil"
    private static let checkInterval: Double = 4 * 60 * 60

    private let disposable = MetaDisposable()
    private let requestDisposable = MetaDisposable()

    static var currentBuild: Int {
        return Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    func setup(primaryContext: Signal<AccountContext?, NoError>, inForeground: Signal<Bool, NoError>) {
        // App Store builds are updated by the App Store; offering an outside download is not allowed there.
        if AlkuGramSettingsStore.isAppStoreBuild {
            return
        }
        self.disposable.set((combineLatest(queue: .mainQueue(), primaryContext, inForeground |> distinctUntilChanged)
        |> filter { context, inForeground in
            return context != nil && inForeground
        }
        |> delay(3.0, queue: .mainQueue())).start(next: { [weak self] context, _ in
            if let context {
                self?.check(context: context, force: false)
            }
        }))
    }

    func check(context: AccountContext, force: Bool) {
        if AlkuGramSettingsStore.isAppStoreBuild {
            return
        }
        let now = Date().timeIntervalSince1970
        if !force && now - UserDefaults.standard.double(forKey: AlkuGramUpdateChecker.lastCheckKey) < AlkuGramUpdateChecker.checkInterval {
            return
        }
        self.requestDisposable.set((shopRequest("GET", "/v1/app/latest")
        |> deliverOnMainQueue).start(next: { [weak self] result in
            UserDefaults.standard.set(now, forKey: AlkuGramUpdateChecker.lastCheckKey)
            let build = (result["build"] as? NSNumber)?.intValue ?? 0
            let minBuild = (result["min_build"] as? NSNumber)?.intValue ?? 0
            let url = result["url"] as? String ?? ""
            let notes = result["notes"] as? String ?? ""
            // Remembered for the "Update available" row in AlkuGram settings.
            UserDefaults.standard.set(build, forKey: "alkugram.update.latestBuild")
            UserDefaults.standard.set(url, forKey: "alkugram.update.latestUrl")
            guard build > AlkuGramUpdateChecker.currentBuild, !url.isEmpty else {
                return
            }
            let required = AlkuGramUpdateChecker.currentBuild < minBuild
            if !required && !force {
                let postponedBuild = UserDefaults.standard.integer(forKey: AlkuGramUpdateChecker.postponedBuildKey)
                let postponedUntil = UserDefaults.standard.double(forKey: AlkuGramUpdateChecker.postponedUntilKey)
                if postponedBuild == build && now < postponedUntil {
                    return
                }
            }
            self?.present(context: context, build: build, url: url, notes: notes, required: required)
        }))
    }

    private func present(context: AccountContext, build: Int, url: String, notes: String, required: Bool) {
        var text = alkuL("Вышла сборка \(build), у вас \(AlkuGramUpdateChecker.currentBuild).", "Build \(build) is out, you have \(AlkuGramUpdateChecker.currentBuild).", "已发布构建 \(build)，你当前为 \(AlkuGramUpdateChecker.currentBuild)。", "البناء \(build) متاح، لديك \(AlkuGramUpdateChecker.currentBuild).")
        if !notes.isEmpty {
            text += "\n\n" + notes
        }
        if required {
            text += "\n\n" + alkuL("Эта версия больше не поддерживается — обновитесь.", "This version is no longer supported — please update.", "此版本已不再支持——请更新。", "هذا الإصدار لم يعد مدعومًا — يُرجى التحديث.")
        }
        var actions: [TextAlertAction] = []
        if !required {
            actions.append(TextAlertAction(type: .genericAction, title: alkuL("Позже", "Later", "稍后", "لاحقاً"), action: {
                UserDefaults.standard.set(build, forKey: AlkuGramUpdateChecker.postponedBuildKey)
                UserDefaults.standard.set(Date().timeIntervalSince1970 + 24 * 60 * 60, forKey: AlkuGramUpdateChecker.postponedUntilKey)
            }))
        }
        actions.append(TextAlertAction(type: .defaultAction, title: alkuL("Скачать", "Download", "下载", "تنزيل"), action: {
            context.sharedContext.applicationBindings.openUrl(url)
        }))
        let controller = textAlertController(context: context, title: alkuL("Доступно обновление", "Update available", "有可用更新", "يتوفر تحديث"), text: text, actions: actions, dismissOnOutsideTap: !required)
        context.sharedContext.mainWindow?.present(controller, on: .root)
    }
}
