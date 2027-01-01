import Foundation
import SwiftSignalKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TranslateUI
import NewsFeedComponents

/// A post as its row shows it: translated or not, with the label saying so.
struct NewsPostTranslation {
    let messages: [EngineMessage]
    let label: NewsPostTranslationLabel?
    /// The post's language; nil while it is not known or stays as it is.
    let language: String?
    let toggle: (() -> Void)?
}

/// Translates For You's posts as they come on screen, when News Settings ask for it. The translation is kept with the
/// message (`TranslationMessageAttribute`), so a post is translated once per target language.
final class NewsForYouTranslator {
    private struct Configuration: Equatable {
        let target: String
        let skipped: Set<String>
        /// AlkuGram's on-device translator: no text goes to a server.
        let isLocal: Bool
    }

    private struct Input: Equatable {
        let configuration: Configuration?
        let canOffer: Bool
        let defaultSkipped: Set<String>
    }

    private struct Request {
        let id: EngineMessage.Id
        let length: Int
        let language: String
    }

    /// One request's limits, and how long posts coming on screen together are waited for.
    private static let maximumPosts = 20
    private static let maximumLength = 32000
    private static let delay = 0.08

    private let context: AccountContext
    private var configuration: Configuration?
    private var defaultSkipped = Set<String>()
    private let offerAnsweredKey: String
    private var languages: [EngineMessage.Id: (text: String, language: String?)] = [:]
    /// The text message of every post the rows were last built from, by the row's identity.
    private var messagesByRow: [AnyHashable: EngineMessage] = [:]
    /// The posts that show a translation, or could: what a post's menu offers.
    private var translationsByRow: [AnyHashable: NewsPostTranslation] = [:]
    private var pending: [Request] = []
    private var translating = Set<EngineMessage.Id>()
    /// Asked for once already with the current settings: without a result, a post stays as it is.
    private var requested = Set<EngineMessage.Id>()
    private var showsOriginal = Set<EngineMessage.Id>()
    /// The server takes no more in this session.
    private var isRefused = false
    private var isFlushScheduled = false
    private var isUpdateScheduled = false
    private var configurationDisposable: Disposable?
    private var requestDisposables = DisposableSet()

    /// The question whether to translate stands among the posts: the server knows no choice yet, and it was not
    /// answered here.
    private(set) var isOffered = false
    /// The rows are to be built again.
    var updated: (() -> Void)?
    /// "Translate" or "Not now" was chosen, and saved.
    var offerAnswered: (() -> Void)?

    init(context: AccountContext) {
        self.context = context
        self.offerAnsweredKey = "alkugram.newsTranslateAnswered.\(context.account.peerId.toInt64())"
        let translationSettings = context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
        |> map { sharedData -> TranslationSettings in
            return sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? .defaultSettings
        }
        self.configurationDisposable = (combineLatest(queue: .mainQueue(),
            context.engine.feed.settings(),
            newsTranslationIsAvailable(context: context),
            translationSettings,
            AlkuGramSettingsStore.shared.settings |> map(\.localTranslation) |> distinctUntilChanged
        )
        |> map { settings, isAvailable, translationSettings, _ -> Input in
            let defaultSkipped = newsDefaultSkippedLanguages(settings: translationSettings)
            guard isAvailable, let settings else {
                return Input(configuration: nil, canOffer: false, defaultSkipped: defaultSkipped)
            }
            guard let target = settings.translateToLang.map(newsLanguageCode) else {
                return Input(configuration: nil, canOffer: settings.doNotTranslateLangs == nil, defaultSkipped: defaultSkipped)
            }
            var skipped = settings.doNotTranslateLangs.map { Set($0.map(newsLanguageCode)) } ?? defaultSkipped
            skipped.remove(target)
            return Input(configuration: Configuration(target: target, skipped: skipped, isLocal: alkuGramLocalTranslationEnabled()), canOffer: false, defaultSkipped: defaultSkipped)
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] input in
            guard let self else {
                return
            }
            self.defaultSkipped = input.defaultSkipped
            self.isOffered = input.canOffer && !UserDefaults.standard.bool(forKey: self.offerAnsweredKey)
            guard input.configuration != self.configuration else {
                self.scheduleUpdate()
                return
            }
            self.configuration = input.configuration
            self.pending.removeAll()
            self.translating.removeAll()
            self.requested.removeAll()
            self.requestDisposables.dispose()
            self.requestDisposables = DisposableSet()
            self.scheduleUpdate()
        })
    }

    deinit {
        self.configurationDisposable?.dispose()
        self.requestDisposables.dispose()
    }

    private func language(of message: EngineMessage, target: String) -> String? {
        if let known = self.languages[message.id], known.text == message.text {
            return known.language
        }
        let language = newsDetectedLanguage(text: message.text, target: target)
        self.languages[message.id] = (message.text, language)
        return language
    }

    /// The post's row content now. Called for every row as the list is built.
    func translation(messages: [EngineMessage], row: AnyHashable, strings: PresentationStrings) -> NewsPostTranslation {
        let result = self.makeTranslation(messages: messages, row: row, strings: strings)
        if result.toggle != nil {
            self.translationsByRow[row] = result
        }
        return result
    }

    func shownTranslation(row: AnyHashable) -> NewsPostTranslation? {
        return self.translationsByRow[row]
    }

    private func makeTranslation(messages: [EngineMessage], row: AnyHashable, strings: PresentationStrings) -> NewsPostTranslation {
        let unchanged = NewsPostTranslation(messages: messages, label: nil, language: nil, toggle: nil)
        guard let index = messages.firstIndex(where: { !$0.text.isEmpty }) else {
            return unchanged
        }
        let message = messages[index]
        self.messagesByRow[row] = message
        guard let configuration = self.configuration else {
            return unchanged
        }
        let attribute = message.attributes.lazy.compactMap({ $0 as? TranslationMessageAttribute }).first(where: { newsLanguageCode($0.toLang) == configuration.target && !$0.text.isEmpty })
        guard let attribute, attribute.text != message.text else {
            guard self.translating.contains(message.id) else {
                return unchanged
            }
            return NewsPostTranslation(messages: messages, label: NewsPostTranslationLabel(state: .translating, shortText: strings.News_Translate_TranslatingShort, text: strings.News_Translate_Translating, linkText: nil), language: nil, toggle: nil)
        }
        self.translating.remove(message.id)
        // Its translation may be here from the chat: a language that is not to be translated stays as it is.
        guard let language = self.language(of: message, target: configuration.target), language != configuration.target, !configuration.skipped.contains(language) else {
            return unchanged
        }
        let id = message.id
        let toggle: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            if self.showsOriginal.contains(id) {
                self.showsOriginal.remove(id)
            } else {
                self.showsOriginal.insert(id)
            }
            self.updated?()
        }
        let knownLanguage = language == newsUnknownLanguage ? nil : language
        if self.showsOriginal.contains(id) {
            return NewsPostTranslation(messages: messages, label: NewsPostTranslationLabel(state: .original, shortText: nil, text: nil, linkText: strings.News_Translate_ShowTranslation), language: knownLanguage, toggle: toggle)
        }
        let text: String
        if let knownLanguage {
            text = strings.News_Translate_From(newsLanguageName(knownLanguage, strings: strings)).string
        } else {
            text = strings.News_Translate_Translated
        }
        var attributes = message.attributes.filter { !($0 is TextEntitiesMessageAttribute) }
        attributes.append(TextEntitiesMessageAttribute(entities: attribute.entities))
        let raw = message._asMessage()
        // Another version of the message for the views that compare versions: the same post with another text.
        let translated = EngineMessage(raw.withUpdatedText(attribute.text).withUpdatedAttributes(attributes).withUpdatedStableVersion(stableVersion: raw.stableVersion &+ (1 << 30)))
        var result = messages
        result[index] = translated
        return NewsPostTranslation(messages: result, label: NewsPostTranslationLabel(state: .translated, shortText: knownLanguage.map { newsLanguageName($0, strings: strings) } ?? strings.News_Translate_TranslatedShort, text: text, linkText: strings.Conversation_Translation_ShowOriginal), language: knownLanguage, toggle: toggle)
    }

    /// The rows are about to be built anew.
    func beginRows() {
        self.messagesByRow.removeAll(keepingCapacity: true)
        self.translationsByRow.removeAll(keepingCapacity: true)
    }

    /// The rows on screen: those in a language to translate are asked for.
    func noteVisible(rows: [AnyHashable]) {
        guard let configuration = self.configuration, !self.isRefused else {
            return
        }
        var isAdded = false
        for row in rows {
            guard let message = self.messagesByRow[row], message.id.namespace == Namespaces.Message.Cloud, !self.requested.contains(message.id) else {
                continue
            }
            if message.attributes.contains(where: { ($0 as? TranslationMessageAttribute).flatMap({ newsLanguageCode($0.toLang) == configuration.target && !$0.text.isEmpty }) ?? false }) {
                continue
            }
            guard let language = self.language(of: message, target: configuration.target), language != configuration.target, !configuration.skipped.contains(language) else {
                continue
            }
            if configuration.isLocal && language == newsUnknownLanguage {
                continue
            }
            self.requested.insert(message.id)
            self.translating.insert(message.id)
            self.pending.append(Request(id: message.id, length: message.text.utf16.count, language: language))
            isAdded = true
        }
        guard isAdded else {
            return
        }
        self.scheduleUpdate()
        if self.pending.count >= NewsForYouTranslator.maximumPosts || self.pending.reduce(0, { $0 + $1.length }) >= NewsForYouTranslator.maximumLength {
            self.flush()
        } else if !self.isFlushScheduled {
            self.isFlushScheduled = true
            Queue.mainQueue().after(NewsForYouTranslator.delay, { [weak self] in
                self?.isFlushScheduled = false
                self?.flush()
            })
        }
    }

    /// On a later turn: a row pass asks for posts, and must not start another pass inside itself.
    private func scheduleUpdate() {
        guard !self.isUpdateScheduled else {
            return
        }
        self.isUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.isUpdateScheduled = false
            self?.updated?()
        }
    }

    private func flush() {
        guard let configuration = self.configuration else {
            return
        }
        while !self.pending.isEmpty {
            var batch: [Request] = []
            var length = 0
            // On the device a request has one source language.
            let language = configuration.isLocal ? self.pending[0].language : nil
            self.pending.removeAll(where: { request in
                if let language, request.language != language {
                    return false
                }
                guard batch.count < NewsForYouTranslator.maximumPosts, batch.isEmpty || length + request.length <= NewsForYouTranslator.maximumLength else {
                    return false
                }
                batch.append(request)
                length += request.length
                return true
            })
            self.request(batch.map(\.id), language: language, configuration: configuration)
        }
    }

    private func request(_ ids: [EngineMessage.Id], language: String?, configuration: Configuration) {
        let finish: (Set<EngineMessage.Id>) -> Void = { [weak self] translated in
            guard let self, self.configuration == configuration else {
                return
            }
            // A translated post keeps its label until its message arrives with the translation.
            for id in ids where !translated.contains(id) {
                self.translating.remove(id)
            }
            self.scheduleUpdate()
        }
        if configuration.isLocal {
            guard engineExperimentalInternalTranslationService != nil else {
                finish([])
                return
            }
            self.requestDisposables.add((self.context.engine.messages.translateMessages(messageIds: ids, fromLang: language, toLang: configuration.target, enableLocalIfPossible: true)
            |> deliverOnMainQueue).startStrict(error: { _ in
                finish([])
            }, completed: {
                finish(Set(ids))
                // What came back unchanged has no translation to wait for.
                Queue.mainQueue().after(0.5, {
                    finish([])
                })
            }))
            return
        }
        self.requestDisposables.add((self.context.engine.feed.translatePosts(ids: ids, toLang: configuration.target)
        |> deliverOnMainQueue).startStrict(next: { translated in
            finish(translated)
        }, error: { [weak self] error in
            if case .refused = error {
                self?.isRefused = true
            }
            finish([])
        }))
    }

    /// The question's answer. "Not now" stays on this device: the server is told of a choice, not of the lack of one.
    func answerOffer(translates: Bool) {
        UserDefaults.standard.set(true, forKey: self.offerAnsweredKey)
        self.isOffered = false
        self.updated?()
        guard translates else {
            self.offerAnswered?()
            return
        }
        let target = newsDefaultTranslationTarget(strings: self.context.sharedContext.currentPresentationData.with { $0 }.strings)
        let _ = (self.context.engine.feed.setForYouTranslation(toLang: target, doNotTranslateLangs: self.defaultSkipped.subtracting([target]).sorted())
        |> deliverOnMainQueue).start(next: { [weak self] isSaved in
            if isSaved {
                self?.offerAnswered?()
            }
        })
    }

    /// "Do Not Translate …" in a post's menu.
    func skip(language: String) {
        guard let configuration = self.configuration else {
            return
        }
        let _ = self.context.engine.feed.setForYouTranslation(toLang: configuration.target, doNotTranslateLangs: configuration.skipped.union([language]).sorted()).start()
    }
}
