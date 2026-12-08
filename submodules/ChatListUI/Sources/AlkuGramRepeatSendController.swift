import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

/// AlkuGram: "send several times" dialog — how many copies to send and the delay between them.
private let maxRepeatCount = 500

private final class AlkuGramRepeatSendArguments {
    let updateCount: (String) -> Void
    let updateInterval: (String) -> Void
    let setIntervalInMs: (Bool) -> Void

    init(updateCount: @escaping (String) -> Void, updateInterval: @escaping (String) -> Void, setIntervalInMs: @escaping (Bool) -> Void) {
        self.updateCount = updateCount
        self.updateInterval = updateInterval
        self.setIntervalInMs = setIntervalInMs
    }
}

private struct AlkuGramRepeatSendState: Equatable {
    var countText: String
    var intervalText: String
    var intervalInMs: Bool

    var count: Int? {
        guard let value = Int(self.countText), value >= 1, value <= maxRepeatCount else {
            return nil
        }
        return value
    }

    var intervalMs: Int? {
        let normalized = self.intervalText.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value >= 0.0 else {
            return nil
        }
        let ms = self.intervalInMs ? value : value * 1000.0
        guard ms <= 24.0 * 60.0 * 60.0 * 1000.0 else {
            return nil
        }
        return Int(ms.rounded())
    }
}

private enum AlkuGramRepeatSendSection: Int32 {
    case count
    case interval
}

private enum AlkuGramRepeatSendEntry: ItemListNodeEntry {
    case countHeader
    case count(String)
    case countFooter
    case intervalHeader
    case interval(String, Bool)
    case unitSeconds(Bool)
    case unitMilliseconds(Bool)
    case intervalFooter(String)

    var section: ItemListSectionId {
        switch self {
        case .countHeader, .count, .countFooter:
            return AlkuGramRepeatSendSection.count.rawValue
        case .intervalHeader, .interval, .unitSeconds, .unitMilliseconds, .intervalFooter:
            return AlkuGramRepeatSendSection.interval.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .countHeader: return 0
        case .count: return 1
        case .countFooter: return 2
        case .intervalHeader: return 3
        case .interval: return 4
        case .unitSeconds: return 5
        case .unitMilliseconds: return 6
        case .intervalFooter: return 7
        }
    }

    static func <(lhs: AlkuGramRepeatSendEntry, rhs: AlkuGramRepeatSendEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! AlkuGramRepeatSendArguments
        switch self {
        case .countHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("СКОЛЬКО РАЗ ОТПРАВИТЬ", "HOW MANY TIMES", "发送次数", "عدد المرات"), sectionId: self.section)
        case let .count(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Раз", "Times", "次", "مرات"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "5", type: .number, spacing: 10.0, maxLength: 3, sectionId: self.section, textUpdated: { value in
                arguments.updateCount(value)
            }, action: {})
        case .countFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("От 1 до \(maxRepeatCount). Первое сообщение уходит сразу, остальные — с интервалом.", "From 1 to \(maxRepeatCount). The first message is sent immediately, the rest with the interval.", "1 至 \(maxRepeatCount)。第一条立即发送，其余按间隔发送。", "من 1 إلى \(maxRepeatCount). تُرسل الأولى فورًا والباقي بالفاصل.")), sectionId: self.section)
        case .intervalHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ИНТЕРВАЛ", "INTERVAL", "间隔", "الفاصل"), sectionId: self.section)
        case let .interval(text, inMs):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: inMs ? alkuL("мс", "ms", "ms", "ms") : alkuL("сек", "sec", "秒", "ث"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: inMs ? "500" : "1", type: .decimal, spacing: 10.0, maxLength: 8, sectionId: self.section, textUpdated: { value in
                arguments.updateInterval(value)
            }, action: {})
        case let .unitSeconds(checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Секунды", "Seconds", "秒", "ثوانٍ"), style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.setIntervalInMs(false)
            })
        case let .unitMilliseconds(checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Миллисекунды", "Milliseconds", "毫秒", "ميلي ثانية"), style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.setIntervalInMs(true)
            })
        case let .intervalFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        }
    }
}

private func formatInterval(ms: Int, inMs: Bool) -> String {
    if inMs {
        return "\(ms)"
    }
    let seconds = Double(ms) / 1000.0
    if seconds == seconds.rounded() {
        return "\(Int(seconds))"
    }
    return String(format: "%g", seconds)
}

/// Presents the dialog; `completion` receives the total number of sends and the interval in milliseconds.
public func alkuGramRepeatSendController(context: AccountContext, completion: @escaping (Int, Int) -> Void) -> ViewController {
    let stored = AlkuGramSettingsStore.shared.current
    let initialState = AlkuGramRepeatSendState(
        countText: "\(max(1, min(maxRepeatCount, stored.repeatSendCount)))",
        intervalText: formatInterval(ms: max(0, stored.repeatSendIntervalMs), inMs: stored.repeatSendIntervalInMs),
        intervalInMs: stored.repeatSendIntervalInMs
    )
    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((AlkuGramRepeatSendState) -> AlkuGramRepeatSendState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }

    var dismissImpl: (() -> Void)?

    let arguments = AlkuGramRepeatSendArguments(
        updateCount: { value in
            updateState { state in
                var state = state
                state.countText = value
                return state
            }
        },
        updateInterval: { value in
            updateState { state in
                var state = state
                state.intervalText = value
                return state
            }
        },
        setIntervalInMs: { inMs in
            updateState { state in
                guard state.intervalInMs != inMs else {
                    return state
                }
                var state = state
                // Keep the same duration when switching units.
                let currentMs = state.intervalMs
                state.intervalInMs = inMs
                if let currentMs {
                    state.intervalText = formatInterval(ms: currentMs, inMs: inMs)
                }
                return state
            }
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        statePromise.get()
    )
    |> map { presentationData, state -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let isValid = state.count != nil && state.intervalMs != nil

        var footer = alkuL("Интервал 0 — отправить всё сразу.", "Interval 0 sends everything at once.", "间隔 0 表示一次性全部发送。", "الفاصل 0 يرسل كل شيء دفعة واحدة.")
        if let count = state.count, let intervalMs = state.intervalMs, count > 1 {
            let totalSeconds = Double((count - 1) * intervalMs) / 1000.0
            footer = String(format: alkuL("Всего %d сообщ., займёт около %@ с. Telegram может притормозить частую отправку.", "Total %d messages, takes about %@ s. Telegram may slow down frequent sending.", "共 %d 条消息，约需 %@ 秒。Telegram 可能会减慢频繁发送。", "إجمالي %d رسالة، يستغرق نحو %@ ث. قد يبطّئ Telegram الإرسال المتكرر."), count, String(format: "%g", (totalSeconds * 10.0).rounded() / 10.0))
        }

        let entries: [AlkuGramRepeatSendEntry] = [
            .countHeader,
            .count(state.countText),
            .countFooter,
            .intervalHeader,
            .interval(state.intervalText, state.intervalInMs),
            .unitSeconds(!state.intervalInMs),
            .unitMilliseconds(state.intervalInMs),
            .intervalFooter(footer)
        ]

        let leftButton = ItemListNavigationButton(content: .text(presentationData.strings.Common_Cancel), style: .regular, enabled: true, action: {
            dismissImpl?()
        })
        let rightButton = ItemListNavigationButton(content: .text(alkuL("Отправить", "Send", "发送", "إرسال")), style: .bold, enabled: isValid, action: {
            let state = stateValue.with { $0 }
            guard let count = state.count, let intervalMs = state.intervalMs else {
                return
            }
            AlkuGramSettingsStore.shared.update { settings in
                var settings = settings
                settings.repeatSendCount = count
                settings.repeatSendIntervalMs = intervalMs
                settings.repeatSendIntervalInMs = state.intervalInMs
                return settings
            }
            dismissImpl?()
            completion(count, intervalMs)
        })

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Повтор", "Repeat", "重复", "تكرار")), leftNavigationButton: leftButton, rightNavigationButton: rightButton, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, focusItemTag: nil, animateChanges: false)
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
