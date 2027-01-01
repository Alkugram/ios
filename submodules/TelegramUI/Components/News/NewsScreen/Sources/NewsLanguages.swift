import Foundation
import UIKit
import NaturalLanguage
import SwiftSignalKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import TranslateUI

/// For You's translation is offered: with Telegram Premium or where the server gives it to everybody, and always with
/// AlkuGram's on-device translator, which asks no server.
func newsTranslationIsAvailable(context: AccountContext) -> Signal<Bool, NoError> {
    return combineLatest(
        context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.App()
        ),
        AlkuGramSettingsStore.shared.settings
        |> map(\.localTranslation)
        |> distinctUntilChanged
    )
    |> map { data, _ -> Bool in
        let (peer, appConfiguration) = data
        if alkuGramLocalTranslationEnabled() {
            return true
        }
        return (peer?.isPremium ?? false) || (appConfiguration.data?["feed_translations_mode_nopremium"] as? Bool ?? false)
    }
    |> distinctUntilChanged
}

/// The app's language, which For You is translated into until another one is picked.
func newsDefaultTranslationTarget(strings: PresentationStrings) -> String {
    return newsLanguageCode(strings.baseLanguageCode)
}

/// "pt-BR", "ru-raw" and "RU" as the bare language: what the posts' languages are compared as.
func newsLanguageCode(_ code: String) -> String {
    return normalizeTranslationLanguage(code.lowercased().replacingOccurrences(of: "_", with: "-"))
}

/// The languages not to translate until the user picks their own: the app's "Do Not Translate" list, when it was ever
/// changed.
func newsDefaultSkippedLanguages(settings: TranslationSettings) -> Set<String> {
    return Set((settings.ignoredLanguages ?? []).map(newsLanguageCode))
}

/// A language's name in the app's language.
func newsLanguageName(_ code: String, strings: PresentationStrings) -> String {
    if let value = strings.primaryComponent.dict["Translation.Language.\(code)"], !value.isEmpty {
        return value
    }
    guard let name = Locale(identifier: newsLanguageCode(strings.baseLanguageCode)).localizedString(forLanguageCode: code), let first = name.first else {
        return code.uppercased()
    }
    return first.uppercased() + name.dropFirst()
}

/// A post whose language was not recognised, though its letters are not the target language's: translated all the same.
let newsUnknownLanguage = "?"

private enum NewsScript {
    case cyrillic
    case arabic
    case han
    case latin

    init(language: String) {
        switch language {
        case "ru", "uk", "be", "bg", "sr", "mk", "kk", "ky", "tg", "mn":
            self = .cyrillic
        case "ar", "fa", "ur", "ps":
            self = .arabic
        case "zh", "ja":
            self = .han
        default:
            self = .latin
        }
    }

    func contains(_ scalar: Unicode.Scalar) -> Bool {
        switch self {
        case .cyrillic:
            return (0x0400 ... 0x052f).contains(scalar.value)
        case .arabic:
            return (0x0600 ... 0x06ff).contains(scalar.value) || (0x0750 ... 0x077f).contains(scalar.value)
        case .han:
            return (0x3040 ... 0x30ff).contains(scalar.value) || (0x3400 ... 0x9fff).contains(scalar.value)
        case .latin:
            return scalar.value < 0x0250
        }
    }
}

private let newsLinkExpression = try? NSRegularExpression(pattern: "https?://\\S+|\\S+\\.\\S+/\\S*|[@#$]\\w+", options: [])

/// The language of a post's text; nil when there is nothing to tell it from (links, numbers, a couple of words).
func newsDetectedLanguage(text: String, target: String) -> String? {
    var sample = String(text.prefix(600))
    if let newsLinkExpression {
        sample = newsLinkExpression.stringByReplacingMatches(in: sample, options: [], range: NSRange(location: 0, length: (sample as NSString).length), withTemplate: " ")
    }
    let letters = sample.unicodeScalars.filter { $0.properties.isAlphabetic }
    guard letters.count >= 3 else {
        return nil
    }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(sample)
    if let best = recognizer.languageHypotheses(withMaximum: 1).first, best.key != .undetermined, best.value >= (letters.count < 20 ? 0.75 : 0.5) {
        return newsLanguageCode(best.key.rawValue)
    }
    guard letters.count >= 8 else {
        return nil
    }
    let script = NewsScript(language: target)
    let foreign = letters.filter { !script.contains($0) }.count
    return foreign * 2 > letters.count ? newsUnknownLanguage : nil
}

// MARK: The language list

private final class NewsLanguageListArguments {
    let toggle: (String) -> Void

    init(toggle: @escaping (String) -> Void) {
        self.toggle = toggle
    }
}

private struct NewsLanguageListEntry: ItemListNodeEntry {
    let index: Int32
    let code: String
    let title: String
    let subtitle: String
    let isChecked: Bool
    let isEnabled: Bool
    /// The languages picked when the page opened stand apart, above the rest.
    let isPicked: Bool

    var section: ItemListSectionId {
        return self.isPicked ? 0 : 1
    }

    var stableId: Int32 {
        return self.index
    }

    static func <(lhs: NewsLanguageListEntry, rhs: NewsLanguageListEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NewsLanguageListArguments
        let code = self.code
        return LocalizationListItem(presentationData: presentationData, systemStyle: .glass, id: code, title: self.title, subtitle: self.subtitle, checked: self.isChecked, activity: false, loading: false, editing: LocalizationListItemEditing(editable: false, editing: false, revealed: false, reorderable: false), enabled: self.isEnabled, sectionId: self.section, alwaysPlain: false, action: {
            arguments.toggle(code)
        }, setItemWithRevealedOptions: { _, _ in }, removeItem: { _ in })
    }
}

/// The languages For You is translated into (one, `isMultiple` false: a tap picks it and leaves) or not from (several).
/// `fixed` is always checked and cannot be unchecked: posts in the target language are never translated.
func newsLanguageListController(context: AccountContext, title: String, selected: Set<String>, fixed: String?, isMultiple: Bool, updated: @escaping (Set<String>) -> Void) -> ViewController {
    let state = ValuePromise<Set<String>>(selected, ignoreRepeated: true)
    let stateValue = Atomic<Set<String>>(value: selected)
    var dismissImpl: (() -> Void)?

    let arguments = NewsLanguageListArguments(toggle: { code in
        guard code != fixed else {
            return
        }
        let value = stateValue.modify { current in
            guard isMultiple else {
                return [code]
            }
            var current = current
            if current.contains(code) {
                current.remove(code)
            } else {
                current.insert(code)
            }
            return current
        }
        state.set(value)
        updated(value)
        if !isMultiple {
            dismissImpl?()
        }
    })

    var picked = selected
    if let fixed {
        picked.insert(fixed)
    }
    var codes: [String] = []
    for code in (popularTranslationLanguages + supportedTranslationLanguages).map(newsLanguageCode) + picked.sorted() where !codes.contains(code) {
        codes.append(code)
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, state.get())
    |> map { presentationData, selected -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentationData.strings
        let appLanguage = newsDefaultTranslationTarget(strings: strings)
        var entries: [NewsLanguageListEntry] = []
        func append(_ code: String, isPicked: Bool) {
            let native = Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized ?? ""
            entries.append(NewsLanguageListEntry(index: Int32(entries.count), code: code, title: newsLanguageName(code, strings: strings), subtitle: native, isChecked: code == fixed || selected.contains(code), isEnabled: code != fixed, isPicked: isPicked))
        }
        var pickedCodes = codes.filter { picked.contains($0) }
        if let index = pickedCodes.firstIndex(where: { $0 == (fixed ?? appLanguage) }) {
            pickedCodes.insert(pickedCodes.remove(at: index), at: 0)
        }
        for code in pickedCodes {
            append(code, isPicked: true)
        }
        var otherCodes = codes.filter { !picked.contains($0) }
        if let index = otherCodes.firstIndex(of: appLanguage) {
            otherCodes.insert(otherCodes.remove(at: index), at: 0)
        }
        for code in otherCodes {
            append(code, isPicked: false)
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.alwaysSynchronous = true
    dismissImpl = { [weak controller] in
        controller?.dismiss()
    }
    return controller
}
