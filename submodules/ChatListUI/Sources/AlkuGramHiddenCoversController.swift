import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import PromptUI

/// AlkuGram hidden messages: the words everyone else sees instead of a hidden text, one pool per rough meaning.
private final class HiddenCoversArguments {
    var setMatch: (Bool) -> Void = { _ in }
    var edit: (AlkuGramHidden.CoverMood) -> Void = { _ in }
    var reset: () -> Void = {}
}

private enum HiddenCoversEntry: ItemListNodeEntry {
    case match(Bool)
    case matchFooter
    case wordsHeader
    case pool(Int32, AlkuGramHidden.CoverMood, [String], Bool)
    case wordsFooter
    case reset

    var section: ItemListSectionId {
        switch self {
        case .match, .matchFooter:
            return 0
        case .wordsHeader, .pool, .wordsFooter:
            return 1
        case .reset:
            return 2
        }
    }

    var stableId: Int32 {
        switch self {
        case .match: return 0
        case .matchFooter: return 1
        case .wordsHeader: return 2
        case let .pool(index, _, _, _): return 10 + index
        case .wordsFooter: return 100
        case .reset: return 101
        }
    }

    static func <(lhs: HiddenCoversEntry, rhs: HiddenCoversEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! HiddenCoversArguments
        switch self {
        case let .match(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Подбирать по смыслу", "Match the Meaning"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.setMatch(value)
            })
        case .matchFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("На вопрос в чате появится «хм» или «🤔», на «привет» — «привет», на шутку — «😂». Подсказка о смысле при этом немного видна всем. Выключите, чтобы слово выбиралось из всех групп случайно. Одно и то же слово два раза подряд в чате не повторяется.", "A question shows as “hmm” or “🤔”, a “hi” as “hi”, a joke as “😂”. Everyone sees that hint of meaning. Turn off to pick a word from all groups at random. The same word never appears twice in a row in a chat.")), sectionId: self.section)
        case .wordsHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("СЛОВА-ПРИКРЫТИЯ", "COVER WORDS"), sectionId: self.section)
        case let .pool(_, mood, words, isCustom):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: mood.title, label: isCustom ? alkuL("Свои", "Custom") : "", additionalDetailLabel: words.joined(separator: ", "), sectionId: self.section, style: .blocks, action: {
                arguments.edit(mood)
            })
        case .wordsFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Нажмите на группу, чтобы изменить слова: через запятую. Пустое поле вернёт стандартные.", "Tap a group to change its words, separated by commas. An empty field restores the defaults.")), sectionId: self.section)
        case .reset:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Вернуть стандартные слова", "Restore Default Words"), kind: .destructive, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.reset()
            })
        }
    }
}

public func alkuGramHiddenCoversController(context: AccountContext) -> ViewController {
    let arguments = HiddenCoversArguments()
    let version = ValuePromise<Int>(0, ignoreRepeated: false)
    var counter = 0
    let bump = {
        counter += 1
        version.set(counter)
    }
    var presentImpl: ((ViewController) -> Void)?

    arguments.setMatch = { value in
        AlkuGramHidden.shared.matchCovers = value
        bump()
    }
    arguments.edit = { mood in
        let current = AlkuGramHidden.shared.coverWords(mood).joined(separator: ", ")
        let controller = promptController(context: context, text: mood.title, value: current, placeholder: mood.defaultWords.joined(separator: ", "), apply: { value in
            guard let value else {
                return
            }
            let words = value.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            AlkuGramHidden.shared.setCoverWords(mood, words)
            bump()
        })
        presentImpl?(controller)
    }
    arguments.reset = {
        AlkuGramHidden.shared.resetCoverWords()
        bump()
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, version.get())
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let hidden = AlkuGramHidden.shared
        var entries: [HiddenCoversEntry] = [.match(hidden.matchCovers), .matchFooter, .wordsHeader]
        for (index, mood) in AlkuGramHidden.CoverMood.allCases.enumerated() {
            entries.append(.pool(Int32(index), mood, hidden.coverWords(mood), hidden.isCustomCoverWords(mood)))
        }
        entries.append(.wordsFooter)
        if AlkuGramHidden.CoverMood.allCases.contains(where: { hidden.isCustomCoverWords($0) }) {
            entries.append(.reset)
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Прикрытие", "Cover Text")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, focusItemTag: nil, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    return controller
}
