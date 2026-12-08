import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import ItemListUI
import PresentationDataUtils
import AccountContext
import TelegramUIPreferences

/// AlkuGram: the settings page of a `.plugin`, built from what its `create_settings()` returns
/// (Header, Switch, Input / EditText, Selector, Text, Divider).
private final class PythonSettingsArguments {
    var setValue: (String, Any) -> Void = { _, _ in }
    var select: (Int) -> Void = { _ in }
    var click: (Int) -> Void = { _ in }
    var footer: (Int) -> Void = { _ in }
}

private enum PythonSettingsEntry: ItemListNodeEntry {
    case header(Int32, Int32, String)
    case footer(Int32, Int32, String)
    case toggle(Int32, Int32, String, String, String?, Bool)
    case input(Int32, Int32, String, String, String)
    case selector(Int32, Int32, String, String)
    case text(Int32, Int32, String, String?)
    case footerAction(Int32, Int32, String, Bool)

    var section: ItemListSectionId {
        switch self {
        case let .header(section, _, _), let .footer(section, _, _), let .toggle(section, _, _, _, _, _), let .input(section, _, _, _, _), let .selector(section, _, _, _), let .text(section, _, _, _), let .footerAction(section, _, _, _):
            return section
        }
    }

    var stableId: Int32 {
        switch self {
        case let .header(_, index, _), let .footer(_, index, _), let .toggle(_, index, _, _, _, _), let .input(_, index, _, _, _), let .selector(_, index, _, _), let .text(_, index, _, _), let .footerAction(_, index, _, _):
            return index
        }
    }

    static func <(lhs: PythonSettingsEntry, rhs: PythonSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PythonSettingsArguments
        switch self {
        case let .header(_, _, text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text.uppercased(), sectionId: self.section)
        case let .footer(_, _, text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .toggle(_, _, key, title, subtext, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, text: subtext, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { updated in
                arguments.setValue(key, updated)
            })
        case let .input(_, _, key, title, value):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: title), text: value, placeholder: title, sectionId: self.section, textUpdated: { updated in
                arguments.setValue(key, updated)
            }, action: {
            })
        case let .selector(_, index, title, value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: value, sectionId: self.section, style: .blocks, action: {
                arguments.select(Int(index))
            })
        case let .footerAction(_, index, title, destructive):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: destructive ? .destructive : .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.footer(Int(index) - 100000)
            })
        case let .text(_, index, title, subtext):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: subtext.map { title + "\n" + $0 } ?? title, kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.click(Int(index))
            })
        }
    }
}

/// Where a plugin settings page (or a plugin's own menu) gets its rows and sends changes. Rows are dictionaries:
/// `type` (header, divider, switch, input, selector, text), `text`, `subtext`, `key`, `value`, `items`.
struct AlkuGramPluginSettingsSource {
    var rows: () -> [[String: Any]]
    var setValue: (String, Any) -> Void
    var click: (Int) -> Void
    /// Buttons at the bottom of the page (copy code, delete plugin).
    var footerActions: [(title: String, destructive: Bool, action: () -> Void)] = []
}

func alkuGramPythonPluginSettingsController(context: AccountContext, pluginId: String, title: String, footerActions: [(title: String, destructive: Bool, action: () -> Void)] = []) -> ViewController {
    let plugins = AlkuGramPythonPlugins.shared
    return alkuGramPluginSettingsController(context: context, title: title, source: AlkuGramPluginSettingsSource(
        rows: { plugins.settingsRows(id: pluginId) },
        setValue: { key, value in plugins.setSetting(id: pluginId, key: key, value: value) },
        click: { index in plugins.clickSetting(id: pluginId, index: index) },
        footerActions: footerActions
    ))
}

func alkuGramPluginSettingsController(context: AccountContext, title: String, source: AlkuGramPluginSettingsSource) -> ViewController {
    let arguments = PythonSettingsArguments()
    let rowsPromise = Promise<[[String: Any]]>(source.rows())
    var rows = source.rows()
    let reload = {
        // A setting's on_change may change what create_settings() returns.
        Queue.mainQueue().after(0.15) {
            rows = source.rows()
            rowsPromise.set(.single(rows))
        }
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, rowsPromise.get())
    |> map { presentationData, rows -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let rows: [[String: Any]] = rows
        var entries: [PythonSettingsEntry] = []
        var section: Int32 = 0
        for (offset, row) in rows.enumerated() {
            let index = Int32(offset)
            let text = row["text"] as? String ?? ""
            let subtext = (row["subtext"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let key = row["key"] as? String ?? ""
            switch row["type"] as? String {
            case "header":
                section += 1
                entries.append(.header(section, index, text))
            case "divider":
                if !text.isEmpty {
                    entries.append(.footer(section, index, text))
                }
                section += 1
            case "switch":
                entries.append(.toggle(section, index, key, text, subtext, (row["value"] as? Bool) ?? ((row["value"] as? NSNumber)?.boolValue ?? false)))
            case "input":
                entries.append(.input(section, index, key, text, row["value"].map { "\($0)" } ?? ""))
            case "selector":
                let items = row["items"] as? [String] ?? []
                let selected = (row["value"] as? NSNumber)?.intValue ?? 0
                entries.append(.selector(section, index, text, selected >= 0 && selected < items.count ? items[selected] : ""))
            case "text":
                entries.append(.text(section, index, text, subtext))
            default:
                break
            }
        }
        if entries.isEmpty {
            entries.append(.footer(0, 0, alkuL("У этого плагина нет настроек.", "This plugin has no settings.", "此插件没有设置。", "لا توجد إعدادات لهذا المكوّن.")))
        }
        if !source.footerActions.isEmpty {
            section += 1
            for (offset, action) in source.footerActions.enumerated() {
                entries.append(.footerAction(section, Int32(100000 + offset), action.title, action.destructive))
            }
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)

    arguments.setValue = { key, value in
        source.setValue(key, value)
        if value is Bool {
            reload()
        }
    }
    arguments.click = { index in
        source.click(index)
        reload()
    }
    arguments.footer = { index in
        if index >= 0 && index < source.footerActions.count {
            source.footerActions[index].action()
        }
    }
    arguments.select = { [weak controller] index in
        guard index < rows.count, let key = rows[index]["key"] as? String, let items = rows[index]["items"] as? [String] else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let actionSheet = ActionSheetController(presentationData: presentationData)
        var sheetItems: [ActionSheetItem] = []
        for (itemIndex, item) in items.enumerated() {
            sheetItems.append(ActionSheetButtonItem(title: item, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                source.setValue(key, itemIndex)
                reload()
            }))
        }
        actionSheet.setItemGroups([ActionSheetItemGroup(items: sheetItems), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
            })
        ])])
        controller?.present(actionSheet, in: .window(.root))
    }
    return controller
}
