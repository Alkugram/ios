import Foundation
import UIKit
import SwiftSignalKit
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI

private final class NewsSettingsArguments {
    let toggleInterest: (Int32) -> Void
    let setTranslates: (Bool) -> Void
    let openTarget: () -> Void
    let openSkipped: () -> Void
    let setIncludesArchive: (Bool) -> Void
    let toggleFolder: (Int32) -> Void
    let openHidden: () -> Void

    init(toggleInterest: @escaping (Int32) -> Void, setTranslates: @escaping (Bool) -> Void, openTarget: @escaping () -> Void, openSkipped: @escaping () -> Void, setIncludesArchive: @escaping (Bool) -> Void, toggleFolder: @escaping (Int32) -> Void, openHidden: @escaping () -> Void) {
        self.toggleInterest = toggleInterest
        self.setTranslates = setTranslates
        self.openTarget = openTarget
        self.openSkipped = openSkipped
        self.setIncludesArchive = setIncludesArchive
        self.toggleFolder = toggleFolder
        self.openHidden = openHidden
    }
}

private enum NewsSettingsSection: Int32 {
    case interests
    case translation
    case archive
    case folders
    case hidden
}

private enum NewsSettingsEntry: ItemListNodeEntry {
    case interestsHeader(String)
    case interest(index: Int32, id: Int32, title: String, isSelected: Bool)
    case interestsInfo(String)
    case translationHeader(String)
    case translates(String, Bool)
    case target(String, String)
    case skipped(String, String)
    case archive(String, Bool)
    case archiveInfo(String)
    case foldersHeader(String)
    case folder(index: Int32, id: Int32, title: String, isSelected: Bool, isLast: Bool)
    case foldersInfo(String)
    case hidden(String, String)
    case hiddenInfo(String)

    var section: ItemListSectionId {
        switch self {
        case .interestsHeader, .interest, .interestsInfo:
            return NewsSettingsSection.interests.rawValue
        case .translationHeader, .translates, .target, .skipped:
            return NewsSettingsSection.translation.rawValue
        case .archive, .archiveInfo:
            return NewsSettingsSection.archive.rawValue
        case .foldersHeader, .folder, .foldersInfo:
            return NewsSettingsSection.folders.rawValue
        case .hidden, .hiddenInfo:
            return NewsSettingsSection.hidden.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .interestsHeader:
            return 0
        case let .interest(index, _, _, _):
            return 1 + index
        case .interestsInfo:
            return 1000
        case .translationHeader:
            return 1001
        case .translates:
            return 1002
        case .target:
            return 1003
        case .skipped:
            return 1004
        case .archive:
            return 1005
        case .archiveInfo:
            return 1006
        case .foldersHeader:
            return 1007
        case let .folder(index, _, _, _, _):
            return 1008 + index
        case .foldersInfo:
            return 3000
        case .hidden:
            return 3001
        case .hiddenInfo:
            return 3002
        }
    }

    static func <(lhs: NewsSettingsEntry, rhs: NewsSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! NewsSettingsArguments
        switch self {
        case let .interestsHeader(text), let .translationHeader(text), let .foldersHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .interestsInfo(text), let .archiveInfo(text), let .foldersInfo(text), let .hiddenInfo(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .interest(_, id, title, isSelected):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: isSelected, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.toggleInterest(id)
            })
        case let .translates(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setTranslates(value)
            })
        case let .target(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openTarget()
            })
        case let .skipped(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openSkipped()
            })
        case let .archive(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setIncludesArchive(value)
            })
        case let .folder(_, id, title, isSelected, isLast):
            // The last folder left cannot be unpicked: News without any channel is not a choice.
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: isSelected, enabled: !isLast, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.toggleFolder(id)
            })
        case let .hidden(title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.openHidden()
            })
        }
    }
}

/// What was changed on the page; nil where the server's value stands. Kept apart from the stored settings: an answer
/// arriving while the page is open must not undo a choice made on it.
private struct NewsSettingsDraft: Equatable {
    var interests: Set<Int32>?
    var translates: Bool?
    var target: String?
    var skipped: Set<String>?
    var includesArchive: Bool?
    var folders: Set<Int32>?
}

private struct NewsSettingsFolder: Equatable {
    let id: Int32
    let title: String
}

/// The folders News can take channels from: the user's own, of picked chats only, with at least one channel. All such
/// folders when none has a channel.
private func newsSettingsFolders(context: AccountContext) -> Signal<[NewsSettingsFolder], NoError> {
    return context.engine.peers.updatedChatListFilters()
    |> mapToSignal { filters -> Signal<[NewsSettingsFolder], NoError> in
        var folders: [(folder: NewsSettingsFolder, peerIds: [EnginePeer.Id])] = []
        for filter in filters {
            guard case let .filter(id, title, _, data) = filter, data.alkuGramKind == nil else {
                continue
            }
            if data.categories.isEmpty && !data.excludeMuted && !data.excludeRead {
                folders.append((NewsSettingsFolder(id: id, title: title.text), data.includePeers.peers.filter { $0.namespace == Namespaces.Peer.CloudChannel }))
            }
        }
        let peerIds = Set(folders.flatMap(\.peerIds))
        guard !peerIds.isEmpty else {
            return .single(folders.map(\.folder))
        }
        return context.engine.data.get(EngineDataMap(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        |> map { peers -> [NewsSettingsFolder] in
            let withChannels = folders.filter { _, peerIds in
                return peerIds.contains(where: { id in
                    if let peer = peers[id].flatMap({ $0 }), case let .channel(channel) = peer, case .broadcast = channel.info {
                        return true
                    }
                    return false
                })
            }
            return (withChannels.isEmpty ? folders : withChannels).map(\.folder)
        }
    }
    |> distinctUntilChanged
}

/// News Settings: the interests and the translation of For You, the channels Added takes, and the hidden channels. The
/// choices are saved together when the page is left; `saved` is told then, once the server has them all.
func newsSettingsController(context: AccountContext, saved: @escaping (_ sourcesChanged: Bool) -> Void) -> ViewController {
    let draft = ValuePromise<NewsSettingsDraft>(NewsSettingsDraft(), ignoreRepeated: true)
    let draftValue = Atomic<NewsSettingsDraft>(value: NewsSettingsDraft())
    let updateDraft: ((inout NewsSettingsDraft) -> Void) -> Void = { f in
        draft.set(draftValue.modify { current in
            var current = current
            f(&current)
            return current
        })
    }

    /// What the page last showed, for the actions and the save.
    struct Values {
        var settings: EngineFeedSettings
        var interests: EngineInterestCategories?
        var folders: [NewsSettingsFolder]
        var defaultTarget: String
        var defaultSkipped: Set<String>

        func selectedFolders(_ draft: NewsSettingsDraft) -> Set<Int32> {
            if let folders = draft.folders {
                return folders
            }
            let known = Set(self.folders.map(\.id))
            return self.settings.filterIds.isEmpty ? known : known.intersection(self.settings.filterIds)
        }

        func target(_ draft: NewsSettingsDraft) -> String {
            return draft.target ?? self.settings.translateToLang.map(newsLanguageCode) ?? self.defaultTarget
        }

        func skipped(_ draft: NewsSettingsDraft) -> Set<String> {
            var result = draft.skipped ?? self.settings.doNotTranslateLangs.map { Set($0.map(newsLanguageCode)) } ?? self.defaultSkipped
            result.remove(self.target(draft))
            return result
        }
    }
    let values = Atomic<Values?>(value: nil)
    let hiddenCount = ValuePromise<Int32>(0, ignoreRepeated: true)
    let actionsDisposable = DisposableSet()

    var pushControllerImpl: ((ViewController) -> Void)?

    let refreshHiddenCount: () -> Void = {
        actionsDisposable.add((context.engine.feed.hiddenChannels(query: nil, offset: "", limit: 1)
        |> deliverOnMainQueue).startStrict(next: { result in
            if let result {
                hiddenCount.set(result.count)
            }
        }))
    }

    let arguments = NewsSettingsArguments(toggleInterest: { id in
        let current = values.with { $0?.interests?.selectedIds } ?? []
        updateDraft { draft in
            var interests = draft.interests ?? Set(current)
            if interests.contains(id) {
                interests.remove(id)
            } else {
                interests.insert(id)
            }
            draft.interests = interests
        }
    }, setTranslates: { value in
        updateDraft { $0.translates = value }
    }, openTarget: {
        guard let current = values.with({ $0 }) else {
            return
        }
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        pushControllerImpl?(newsLanguageListController(context: context, title: strings.News_Settings_TranslateTo, selected: [current.target(draftValue.with { $0 })], fixed: nil, isMultiple: false, updated: { selected in
            if let target = selected.first {
                updateDraft { $0.target = target }
            }
        }))
    }, openSkipped: {
        guard let current = values.with({ $0 }) else {
            return
        }
        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
        let currentDraft = draftValue.with { $0 }
        pushControllerImpl?(newsLanguageListController(context: context, title: strings.News_Settings_Skip, selected: current.skipped(currentDraft), fixed: current.target(currentDraft), isMultiple: true, updated: { selected in
            updateDraft { $0.skipped = selected }
        }))
    }, setIncludesArchive: { value in
        updateDraft { $0.includesArchive = value }
    }, toggleFolder: { id in
        guard let current = values.with({ $0 }) else {
            return
        }
        updateDraft { draft in
            var folders = current.selectedFolders(draft)
            if !folders.contains(id) {
                folders.insert(id)
            } else if folders.count > 1 {
                folders.remove(id)
            }
            draft.folders = folders
        }
    }, openHidden: {
        pushControllerImpl?(newsHiddenChannelsController(context: context, countUpdated: { count in
            hiddenCount.set(count)
        }))
    })

    actionsDisposable.add(context.engine.feed.refreshSettings().startStrict())
    actionsDisposable.add(context.engine.feed.refreshInterestCategories().startStrict())
    refreshHiddenCount()

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        draft.get(),
        context.engine.feed.settings(),
        context.engine.feed.interestCategories(),
        newsSettingsFolders(context: context),
        combineLatest(newsTranslationIsAvailable(context: context), context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])),
        hiddenCount.get()
    )
    |> map { presentationData, draft, settings, interests, folders, translation, hiddenCount -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let strings = presentationData.strings
        let translationSettings = translation.1.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? .defaultSettings
        let current = Values(settings: settings ?? .initial, interests: interests, folders: folders, defaultTarget: newsDefaultTranslationTarget(strings: strings), defaultSkipped: newsDefaultSkippedLanguages(settings: translationSettings))
        let _ = values.swap(current)

        var entries: [NewsSettingsEntry] = []
        if let interests, !interests.categories.isEmpty {
            let selected = draft.interests ?? Set(interests.selectedIds)
            entries.append(.interestsHeader(strings.News_Settings_Interests.uppercased()))
            for (index, category) in interests.categories.enumerated() {
                var title = category.title
                if let emoji = category.emoji, !emoji.isEmpty {
                    title = "\(emoji) \(title)"
                }
                entries.append(.interest(index: Int32(index), id: category.id, title: title, isSelected: selected.contains(category.id)))
            }
            entries.append(.interestsInfo(strings.News_Settings_InterestsInfo))
        }
        if translation.0 {
            let translates = draft.translates ?? (current.settings.translateToLang != nil)
            entries.append(.translationHeader(strings.News_Settings_Translation.uppercased()))
            entries.append(.translates(strings.News_Settings_TranslatePosts, translates))
            if translates {
                let target = current.target(draft)
                entries.append(.target(strings.News_Settings_TranslateTo, newsLanguageName(target, strings: strings)))
                let skipped = current.skipped(draft).union([target])
                let skippedText = skipped.count > 2 ? "\(skipped.count)" : ([target] + skipped.subtracting([target]).sorted()).map { newsLanguageName($0, strings: strings) }.joined(separator: ", ")
                entries.append(.skipped(strings.News_Settings_Skip, skippedText))
            }
        }
        entries.append(.archive(strings.News_Settings_IncludeArchive, draft.includesArchive ?? current.settings.includesArchive))
        entries.append(.archiveInfo(strings.News_Settings_IncludeArchiveInfo))
        if !folders.isEmpty {
            let selected = current.selectedFolders(draft)
            entries.append(.foldersHeader(strings.News_Settings_Folders.uppercased()))
            for (index, folder) in folders.enumerated() {
                let isSelected = selected.contains(folder.id)
                entries.append(.folder(index: Int32(index), id: folder.id, title: folder.title, isSelected: isSelected, isLast: isSelected && selected.count == 1))
            }
            entries.append(.foldersInfo(strings.News_Settings_FoldersInfo))
        }
        if hiddenCount > 0 {
            entries.append(.hidden(strings.News_Settings_Hidden, "\(hiddenCount)"))
            entries.append(.hiddenInfo(strings.News_Settings_HiddenInfo))
        }

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(strings.News_Settings_Title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: strings.Common_Back))
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        actionsDisposable.dispose()
    }

    let save: () -> Void = {
        let changes = draftValue.swap(NewsSettingsDraft())
        guard changes != NewsSettingsDraft(), let current = values.with({ $0 }) else {
            return
        }
        var requests: [Signal<Bool, NoError>] = []
        var sourcesChanged = false
        if let interests = changes.interests, let categories = current.interests, interests != Set(categories.selectedIds) {
            requests.append((context.engine.feed.setInterestCategories(ids: categories.categories.map(\.id).filter { interests.contains($0) })
            |> map { _ -> Bool in })
            |> then(.single(true)))
        }
        let includesArchive = changes.includesArchive ?? current.settings.includesArchive
        var filterIds = current.settings.filterIds
        if let folders = changes.folders {
            let known = current.folders.map(\.id)
            // Folders the page does not list keep the server's choice.
            let unlisted = current.settings.filterIds.filter { !known.contains($0) }
            filterIds = unlisted.isEmpty && Set(known) == folders ? [] : known.filter { folders.contains($0) } + unlisted
        }
        if includesArchive != current.settings.includesArchive || Set(filterIds) != Set(current.settings.filterIds) {
            sourcesChanged = true
            requests.append(context.engine.feed.setAddedSources(includesArchive: includesArchive, filterIds: filterIds))
        }
        if changes.translates != nil || changes.target != nil || changes.skipped != nil {
            let translates = changes.translates ?? (current.settings.translateToLang != nil)
            let target: String? = translates ? current.target(changes) : nil
            let skipped = current.skipped(changes).sorted()
            if target != current.settings.translateToLang.map(newsLanguageCode) || current.settings.doNotTranslateLangs.map({ Set($0.map(newsLanguageCode)) }) != Set(skipped) {
                requests.append(context.engine.feed.setForYouTranslation(toLang: target, doNotTranslateLangs: skipped))
            }
        }
        guard !requests.isEmpty else {
            return
        }
        let _ = (combineLatest(queue: .mainQueue(), requests)
        |> take(1)).start(next: { results in
            if !results.contains(false) {
                saved(sourcesChanged)
            }
        })
    }

    let controller = ItemListController(context: context, state: signal)
    pushControllerImpl = { [weak controller] next in
        controller?.push(next)
    }
    controller.didDisappear = { [weak controller] _ in
        // Left for good, not covered by a page of its own.
        if let controller, let navigationController = controller.navigationController as? NavigationController, navigationController.viewControllers.contains(where: { $0 === controller }) {
            return
        }
        save()
    }
    return controller
}
