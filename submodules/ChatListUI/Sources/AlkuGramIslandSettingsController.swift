import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext

/// Dynamic Island decoration styles, matching `AlkuGramIslandStyle` raw values in TelegramUI.
var alkuGramIslandStyles: [(value: Int, title: String, subtitle: String)] {
    return [
    (1, alkuL("Картинка", "Picture", "图片", "صورة"), alkuL("Аниме-глаза и надпись AlkuGram", "Anime eyes and the AlkuGram caption", "动漫眼睛与 AlkuGram 标题", "عيون أنمي وتسمية AlkuGram")),
    (2, alkuL("Чёрный", "Black", "黑色", "أسود"), alkuL("Белая надпись на чёрном", "White caption on black", "黑底白字标题", "تسمية بيضاء على أسود")),
    (3, alkuL("Неон", "Neon", "霓虹", "نيون"), alkuL("Переливающаяся светящаяся обводка", "Shimmering glowing outline", "闪耀发光描边", "حد متلألئ مضيء")),
    (4, alkuL("Градиент", "Gradient", "渐变", "تدرّج"), alkuL("Переливающийся синий фон с надписью", "Shimmering blue background with a caption", "带标题的闪耀蓝色背景", "خلفية زرقاء متلألئة مع تسمية"))
    ]
}

var alkuGramIslandFooterText: String {
    return alkuL("Рисунок спрятан под островком (или «чёлкой») и виден только на скриншотах — с надписью AlkuGram, так понятно, где сделан скрин. Размер подобран под каждую модель от iPhone X до iPhone 17. В горизонтальной ориентации не показывается.", "The picture is hidden under the Dynamic Island (or the notch) and is visible only on screenshots — with the AlkuGram caption, so it’s clear where the screenshot was taken. The size is fitted to every model from iPhone X to iPhone 17. Not shown in landscape.", "图片隐藏在灵动岛（或刘海）下方，仅在截图中可见——带有 AlkuGram 标注，便于识别截图来源。尺寸适配从 iPhone X 到 iPhone 17 的各机型。横屏不显示。", "الصورة مخفية تحت الجزيرة الديناميكية (أو الشق) وتظهر فقط في لقطات الشاشة — مع تسمية AlkuGram لمعرفة مصدر اللقطة. الحجم مضبوط لكل طراز من iPhone X إلى iPhone 17. لا يُعرض في الوضع الأفقي.")
}

/// The style actually in effect (older builds could store 0, "off", which is no longer offered).
func alkuGramEffectiveIslandStyle(_ settings: AlkuGramSettings) -> Int {
    return settings.islandStyle == 0 ? 1 : settings.islandStyle
}

func alkuGramSetIslandStyle(_ value: Int) {
    AlkuGramSettingsStore.shared.update { settings in
        var settings = settings
        settings.islandStyle = value
        return settings
    }
}

func alkuGramSetIslandCaption(_ value: Bool) {
    AlkuGramSettingsStore.shared.update { settings in
        var settings = settings
        settings.islandCaption = value
        return settings
    }
}

private enum IslandSettingsEntry: ItemListNodeEntry {
    case header
    case style(Int, String, String, Bool)
    case caption(Bool)
    case footer

    var section: ItemListSectionId {
        return 0
    }

    var stableId: Int32 {
        switch self {
        case .header:
            return 0
        case let .style(value, _, _, _):
            return 1 + Int32(value)
        case .caption:
            return 50
        case .footer:
            return 51
        }
    }

    static func <(lhs: IslandSettingsEntry, rhs: IslandSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        switch self {
        case .header:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОФОРМЛЕНИЕ ОСТРОВКА", "ISLAND STYLE", "灵动岛样式", "نمط الجزيرة"), sectionId: self.section)
        case let .style(value, title, subtitle, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, subtitle: subtitle, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                alkuGramSetIslandStyle(value)
            })
        case let .caption(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Подпись под островком", "Caption Under the Island", "灵动岛下方说明", "التسمية تحت الجزيرة"), text: alkuL("Надпись AlkuGram видна и на экране, а не только на скриншотах", "The AlkuGram caption is visible on screen too, not only on screenshots", "AlkuGram 水印在屏幕上可见，不仅出现在截图中", "تعليق AlkuGram مرئي على الشاشة أيضًا، وليس في لقطات الشاشة فقط"), textColor: .primary, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                alkuGramSetIslandCaption(value)
            })
        case .footer:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuGramIslandFooterText), sectionId: self.section)
        }
    }
}

/// alkuL("Островок", "Dynamic Island", "灵动岛", "الجزيرة الديناميكية") screen, opened from Settings ▸ Appearance.
public func alkuGramIslandSettingsController(context: AccountContext) -> ViewController {
    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        AlkuGramSettingsStore.shared.settings
    )
    |> map { presentationData, settings -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [IslandSettingsEntry] = [.header]
        let current = alkuGramEffectiveIslandStyle(settings)
        for style in alkuGramIslandStyles {
            entries.append(.style(style.value, style.title, style.subtitle, style.value == current))
        }
        entries.append(.caption(settings.islandCaption))
        entries.append(.footer)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Островок", "Dynamic Island", "灵动岛", "الجزيرة الديناميكية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, ()))
    }
    return ItemListController(context: context, state: signal)
}
