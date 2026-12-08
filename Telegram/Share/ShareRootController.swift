import UIKit
import PasscodeCore
import TelegramUI
import BuildConfig
import ShareExtensionContext
import SwiftSignalKit
import TelegramCore
import UniformTypeIdentifiers

@objc(ShareRootController)
class ShareRootController: UIViewController {
    private var impl: ShareRootControllerImpl?
    
    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        
        self.modalPresentationStyle = .fullScreen
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func loadView() {
        super.loadView()
        
        if self.impl == nil {
            let appBundleIdentifier = Bundle.main.bundleIdentifier!
            guard let lastDotRange = appBundleIdentifier.range(of: ".", options: [.backwards]) else {
                return
            }
            
            let baseAppBundleId = String(appBundleIdentifier[..<lastDotRange.lowerBound])
            
            let buildConfig = BuildConfig(baseAppBundleId: baseAppBundleId)
            
            let languagesCategory = "ios"
            
            let appGroupName = "group.\(baseAppBundleId)"
            try! PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: appGroupName, processRole: .appExtension))
            let maybeAppGroupUrl = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupName)
            
            guard let appGroupUrl = maybeAppGroupUrl else {
                return
            }
            
            let rootPath = appGroupUrl.path + "/telegram-data"
            
            let deviceSpecificEncryptionParameters = BuildConfig.deviceSpecificEncryptionParameters(rootPath, baseAppBundleId: baseAppBundleId)
            let encryptionParameters: (Data, Data) = (deviceSpecificEncryptionParameters.key, deviceSpecificEncryptionParameters.salt)
            
            let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown"
            
            self.impl = ShareRootControllerImpl(initializationData: ShareRootControllerInitializationData(appBundleId: baseAppBundleId, appBuildType: buildConfig.isAppStoreBuild ? .public : .internal, appGroupPath: appGroupUrl.path, apiId: buildConfig.apiId, apiHash: buildConfig.apiHash, languagesCategory: languagesCategory, encryptionParameters: encryptionParameters, appVersion: appVersion, bundleData: buildConfig.bundleData(withAppToken: nil, tokenType: nil, tokenEnvironment: nil, signatureDict: nil), useBetaFeatures: !buildConfig.isAppStoreBuild, makeTempContext: { accountManager, appLockContext, applicationBindings, InitialPresentationDataAndSettings, networkArguments in
                return makeTempContext(
                    sharedContainerPath: appGroupUrl.path,
                    rootPath: rootPath,
                    appGroupPath: appGroupUrl.path,
                    accountManager: accountManager,
                    appLockContext: appLockContext,
                    encryptionParameters: EngineValueBoxEncryptionParameters(
                        forceEncryptionIfNoSet: false,
                        key: EngineValueBoxEncryptionParameters.Key(data: encryptionParameters.0)!,
                        salt: EngineValueBoxEncryptionParameters.Salt(data: encryptionParameters.1)!
                    ),
                    applicationBindings: applicationBindings,
                    initialPresentationDataAndSettings: InitialPresentationDataAndSettings,
                    networkArguments: networkArguments,
                    buildConfig: buildConfig
                )
            }), getExtensionContext: { [weak self] in
                return self?.extensionContext
            })
            
            self.impl?.openUrl = { [weak self] url in
                guard let self, let url = URL(string: url) else {
                    return
                }
                let _ = self.openURL(alkuGramOwnSchemeUrl(url))
            }
        }
        
        self.impl?.loadView()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.impl?.viewWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.alkuGramOfferToOpenTelegramLink()
    }

    private var alkuGramDidCheckTelegramLink = false

    /// AlkuGram: iOS gives t.me links to the official app and lets either app take tg://, so a Telegram link
    /// shared to AlkuGram is the reliable way into it: offer to open the link here instead of sending it to a chat.
    private func alkuGramOfferToOpenTelegramLink() {
        guard alkuGramIsAlkuGramBundle, !self.alkuGramDidCheckTelegramLink else {
            return
        }
        self.alkuGramDidCheckTelegramLink = true
        guard let items = self.extensionContext?.inputItems as? [NSExtensionItem], items.count == 1, let attachments = items[0].attachments, attachments.count == 1 else {
            return
        }
        let attachment = attachments[0]
        guard attachment.hasItemConformingToTypeIdentifier(UTType.url.identifier), !attachment.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            return
        }
        attachment.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil, completionHandler: { [weak self] item, _ in
            guard let url = item as? URL, alkuGramIsTelegramLink(url) else {
                return
            }
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                let language = (Locale.preferredLanguages.first ?? "en").lowercased()
                func shareText(_ ru: String, _ en: String, _ zh: String, _ ar: String) -> String {
                    if language.hasPrefix("zh") {
                        return zh
                    }
                    if language.hasPrefix("ar") {
                        return ar
                    }
                    if language.hasPrefix("ru") {
                        return ru
                    }
                    return en
                }
                let alert = UIAlertController(title: shareText("Ссылка Telegram", "Telegram Link", "Telegram 链接", "رابط Telegram"), message: url.absoluteString, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: shareText("Открыть в AlkuGram", "Open in AlkuGram", "在 AlkuGram 中打开", "فتح في AlkuGram"), style: .default, handler: { [weak self] _ in
                    guard let self else {
                        return
                    }
                    var components = URLComponents()
                    components.scheme = "alkugram"
                    components.host = "open"
                    components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
                    if let target = components.url {
                        let _ = self.openURL(target)
                    }
                    self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
                }))
                alert.addAction(UIAlertAction(title: shareText("Отправить в чат", "Send to a Chat", "发送到聊天", "إرسال إلى دردشة"), style: .cancel, handler: nil))
                self.present(alert, animated: true)
            }
        })
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.impl?.viewWillDisappear()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.impl?.viewWillDisappear()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.impl?.viewDidLayoutSubviews(view: self.view, traitCollection: self.traitCollection)
    }
    
    @objc func openURL(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        while responder != nil {
            if let application = responder as? UIApplication {
                if #available(iOS 18.0, *) {
                    application.open(url, options: [:], completionHandler: nil)
                    return true
                } else {
                    return application.perform(#selector(openURL(_:)), with: url) != nil
                }
            }
            responder = responder?.next
        }
        return false
    }
}


/// AlkuGram: true in AlkuGram's share extension, false in a Telegram build.
private let alkuGramIsAlkuGramBundle: Bool = {
    let identifier = Bundle.main.bundleIdentifier ?? ""
    if identifier.hasPrefix("com.alkugram.ios.") || identifier.hasPrefix("com.alkury.alkugram.") {
        return true
    }
    // A build re-signed under another bundle id: the containing app still declares the alkugram:// scheme.
    let appUrl = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    guard let urlTypes = Bundle(url: appUrl)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
        return false
    }
    return urlTypes.contains(where: { (($0["CFBundleURLSchemes"] as? [String]) ?? []).contains(where: { $0.lowercased() == "alkugram" }) })
}()

/// AlkuGram: tg:// is declared by Telegram too, so the extension opens AlkuGram through its own scheme.
private func alkuGramOwnSchemeUrl(_ url: URL) -> URL {
    guard alkuGramIsAlkuGramBundle, url.scheme?.lowercased() == "tg", var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return url
    }
    components.scheme = "alkugram"
    return components.url ?? url
}

private func alkuGramIsTelegramLink(_ url: URL) -> Bool {
    if url.scheme?.lowercased() == "tg" {
        return true
    }
    guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host?.lowercased() else {
        return false
    }
    for domain in ["t.me", "telegram.me", "telegram.dog"] {
        if host == domain || host == "www." + domain || host.hasSuffix("." + domain) {
            return true
        }
    }
    return false
}
