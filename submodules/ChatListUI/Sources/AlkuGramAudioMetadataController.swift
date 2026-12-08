import Foundation
import TelegramUIPreferences
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext

/// AlkuGram: edit the title / performer of audio files before sending them as music.
private final class AlkuGramAudioMetadataArguments {
    let updateTitle: (String) -> Void
    let updatePerformer: (String) -> Void

    init(updateTitle: @escaping (String) -> Void, updatePerformer: @escaping (String) -> Void) {
        self.updateTitle = updateTitle
        self.updatePerformer = updatePerformer
    }
}

private struct AlkuGramAudioMetadataState: Equatable {
    var title: String
    var performer: String
}

private enum AlkuGramAudioMetadataEntry: ItemListNodeEntry {
    case header
    case title(String)
    case performer(String)
    case footer(String)

    var section: ItemListSectionId {
        return 0
    }

    var stableId: Int32 {
        switch self {
        case .header: return 0
        case .title: return 1
        case .performer: return 2
        case .footer: return 3
        }
    }

    static func <(lhs: AlkuGramAudioMetadataEntry, rhs: AlkuGramAudioMetadataEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramAudioMetadataArguments
        switch self {
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("АУДИО", "AUDIO", "音频", "الصوت"), sectionId: self.section)
        case let .title(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Название", "Title", "标题", "العنوان"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: alkuL("Без названия", "Untitled", "无标题", "بلا عنوان"), spacing: 10.0, clearType: .always, sectionId: self.section, textUpdated: { value in
                arguments.updateTitle(value)
            }, action: {})
        case let .performer(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Исполнитель", "Artist", "艺术家", "الفنان"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: alkuL("Неизвестен", "Unknown", "未知", "غير معروف"), spacing: 10.0, clearType: .always, sectionId: self.section, textUpdated: { value in
                arguments.updatePerformer(value)
            }, action: {})
        case let .footer(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

/// `fileCount` > 1 edits only the performer (applied to every file); the title field is hidden.
/// `completion` receives the trimmed values, nil for an empty field.
public func alkuGramAudioMetadataController(context: AccountContext, title: String?, performer: String?, fileCount: Int, completion: @escaping (_ title: String?, _ performer: String?) -> Void) -> ViewController {
    let initialState = AlkuGramAudioMetadataState(title: title ?? "", performer: performer ?? "")
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((AlkuGramAudioMetadataState) -> AlkuGramAudioMetadataState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }

    var dismissImpl: (() -> Void)?

    let arguments = AlkuGramAudioMetadataArguments(
        updateTitle: { value in
            updateState { state in
                var state = state
                state.title = value
                return state
            }
        },
        updatePerformer: { value in
            updateState { state in
                var state = state
                state.performer = value
                return state
            }
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get()
    )
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [AlkuGramAudioMetadataEntry] = [.header]
        if fileCount <= 1 {
            entries.append(.title(state.title))
        }
        entries.append(.performer(state.performer))
        entries.append(.footer(fileCount <= 1 ? alkuL("Так трек будет подписан в чате и в плеере.", "This is how the track will be labeled in the chat and in the player.", "曲目在聊天和播放器中的显示方式。", "هكذا سيُوسَم المقطع في الدردشة والمشغّل.") : alkuL("Исполнитель будет указан у всех \(fileCount) треков.", "The artist will be set for all \(fileCount) tracks.", "将为全部 \(fileCount) 首曲目设置艺术家。", "سيُعيَّن الفنان لجميع المسارات الـ \(fileCount).")))

        let leftButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Cancel), style: .regular, enabled: true, action: {
            dismissImpl?()
        })
        let rightButton = ItemListNavigationButton(content: .text(alkuL("Отправить", "Send", "发送", "إرسال")), style: .bold, enabled: true, action: {
            let state = stateValue.with { $0 }
            func normalized(_ value: String) -> String? {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            dismissImpl?()
            completion(normalized(state.title), normalized(state.performer))
        })

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Трек", "Track", "曲目", "المسار")), leftNavigationButton: leftButton, rightNavigationButton: rightButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .modal
    dismissImpl = { [weak controller] in
        controller?.view.endEditing(true)
        controller?.dismiss()
    }
    return controller
}
