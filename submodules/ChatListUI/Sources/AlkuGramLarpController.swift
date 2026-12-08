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
import EmojiStatusSelectionComponent
import EntityKeyboard

/// AlkuGram "LARP": purely visual changes to your own profile on this device — badges and phone number.
/// Nothing is sent to the server; everyone else keeps seeing the real profile.
private final class LarpArguments {
    var set: ((AlkuGramSettings) -> AlkuGramSettings) -> Void = { _ in }
    var pickBadge: () -> Void = {}
}

private enum LarpSection: Int32 {
    case badges
    case phone
}

private enum LarpEntry: ItemListNodeEntry {
    case badgesHeader
    case official(Bool)
    case botBadge(Bool)
    case botBadgeOrganization(String)
    case badgesFooter
    case phoneHeader
    case phoneMode(Int, String, Bool)
    case phoneInput(String)
    case phoneFooter

    var section: ItemListSectionId {
        switch self {
        case .badgesHeader, .official, .botBadge, .botBadgeOrganization, .badgesFooter:
            return LarpSection.badges.rawValue
        case .phoneHeader, .phoneMode, .phoneInput, .phoneFooter:
            return LarpSection.phone.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .badgesHeader: return 0
        case .official: return 1
        case .botBadge: return 2
        case .botBadgeOrganization: return 3
        case .badgesFooter: return 4
        case .phoneHeader: return 10
        case let .phoneMode(mode, _, _): return 11 + Int32(mode)
        case .phoneInput: return 20
        case .phoneFooter: return 21
        }
    }

    static func <(lhs: LarpEntry, rhs: LarpEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! LarpArguments
        switch self {
        case .badgesHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ГАЛОЧКИ", "BADGES", "徽章", "الشارات"), sectionId: self.section)
        case let .official(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Официальная галочка Telegram", "Official Telegram Badge", "Telegram 官方认证", "شارة Telegram الرسمية"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                arguments.set { settings in
                    var settings = settings
                    settings.larpOfficialBadge = value
                    return settings
                }
            })
        case let .botBadge(isSet):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Галочка организации", "Organization Badge", "组织徽章", "شارة المؤسسة"), label: isSet ? alkuL("Выбрана", "Selected", "已选", "محدّد") : alkuL("Нет", "None", "无", "لا شيء"), sectionId: self.section, style: .blocks, action: {
                arguments.pickBadge()
            })
        case let .botBadgeOrganization(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Организация", "Organization", "组织", "المؤسسة"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: alkuL("Название", "Name", "名称", "الاسم"), spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.set { settings in
                    var settings = settings
                    settings.larpBotBadgeOrganization = value
                    return settings
                }
            }, action: {})
        case .badgesFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Галочка организации — любой премиум-эмодзи рядом с именем и подпись «verified by the organization» внизу профиля, как у верификации через ботов.", "The organization badge is any premium emoji next to your name plus the “verified by the organization” caption at the bottom of the profile, like bot verification.", "组织徽章是名字旁任意会员表情，加资料底部的“verified by the organization”说明，与机器人认证类似。", "شارة المنظمة أي رمز تعبيري مميز بجانب اسمك مع تسمية «verified by the organization» أسفل الملف، كتحقق البوتات.")), sectionId: self.section)
        case .phoneHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("НОМЕР ТЕЛЕФОНА", "PHONE NUMBER", "电话号码", "رقم الهاتف"), sectionId: self.section)
        case let .phoneMode(mode, title, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.set { settings in
                    var settings = settings
                    settings.larpPhoneMode = mode
                    return settings
                }
            })
        case let .phoneInput(text):
            return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(string: alkuL("Номер", "Number", "号码", "الرقم"), textColor: presentationData.theme.list.itemPrimaryTextColor), text: text, placeholder: "+7 900 000 00 00", type: .number, spacing: 10.0, sectionId: self.section, textUpdated: { value in
                arguments.set { settings in
                    var settings = settings
                    settings.larpPhone = value
                    return settings
                }
            }, action: {})
        case .phoneFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Всё это видно только вам на этом устройстве, в вашем профиле и настройках. Собеседники видят настоящий профиль. Удобно для скриншотов и стримов.", "All of this is visible only to you on this device, in your profile and settings. Others see your real profile. Handy for screenshots and streams.", "以上内容仅在本设备的你的资料和设置中对你可见。对方看到的是真实资料。便于截图和直播。", "كل هذا مرئي لك فقط على هذا الجهاز في ملفك وإعداداتك. يرى الآخرون ملفك الحقيقي. مفيد للقطات والبث.")), sectionId: self.section)
        }
    }
}

public func alkuGramLarpController(context: AccountContext) -> ViewController {
    let arguments = LarpArguments()
    arguments.set = { f in
        AlkuGramSettingsStore.shared.update(f)
    }

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        AlkuGramSettingsStore.shared.settings
    )
    |> map { presentationData, settings -> (ItemListControllerState, (ItemListNodeState, Any)) in
        var entries: [LarpEntry] = [
            .badgesHeader,
            .official(settings.larpOfficialBadge),
            .botBadge(settings.larpBotBadgeFileId != 0)
        ]
        if settings.larpBotBadgeFileId != 0 {
            entries.append(.botBadgeOrganization(settings.larpBotBadgeOrganization))
        }
        entries.append(.badgesFooter)
        entries.append(.phoneHeader)
        entries.append(.phoneMode(0, alkuL("Настоящий", "Real", "真实", "حقيقي"), settings.larpPhoneMode == 0))
        entries.append(.phoneMode(1, alkuL("Скрыть", "Hide", "隐藏", "إخفاء"), settings.larpPhoneMode == 1))
        entries.append(.phoneMode(2, alkuL("Свой номер", "Custom Number", "自定义号码", "رقم مخصص"), settings.larpPhoneMode == 2))
        if settings.larpPhoneMode == 2 {
            entries.append(.phoneInput(settings.larpPhone))
        }
        entries.append(.phoneFooter)
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text("LARP"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks)
        return (controllerState, (listState, arguments))
    }

    let controller = ItemListController(context: context, state: signal)
    arguments.pickBadge = { [weak controller] in
        guard let controller else {
            return
        }
        let current = AlkuGramSettingsStore.shared.current.larpBotBadgeFileId
        if current != 0 {
            // A second tap on a chosen badge removes it.
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let actionSheet = ActionSheetController(presentationData: presentationData)
            actionSheet.setItemGroups([ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: alkuL("Выбрать другую", "Choose Another", "选择其他", "اختر أخرى"), color: .accent, action: { [weak actionSheet, weak controller] in
                    actionSheet?.dismissAnimated()
                    if let controller {
                        alkuGramPresentBadgePicker(context: context, controller: controller)
                    }
                }),
                ActionSheetButtonItem(title: alkuL("Убрать галочку", "Remove Badge", "移除徽章", "إزالة الشارة"), color: .destructive, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                    AlkuGramSettingsStore.shared.update { settings in
                        var settings = settings
                        settings.larpBotBadgeFileId = 0
                        return settings
                    }
                })
            ]), ActionSheetItemGroup(items: [
                ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                    actionSheet?.dismissAnimated()
                })
            ])])
            controller.present(actionSheet, in: .window(.root))
        } else {
            alkuGramPresentBadgePicker(context: context, controller: controller)
        }
    }
    return controller
}

private func alkuGramPresentBadgePicker(context: AccountContext, controller: ViewController) {
    guard let sourceView = controller.view else {
        return
    }
    let picker = EmojiStatusSelectionController(
        context: context,
        mode: .customStatusSelection(completion: { file, _ in
            guard let file else {
                return
            }
            AlkuGramSettingsStore.shared.update { settings in
                var settings = settings
                settings.larpBotBadgeFileId = file.fileId.id
                return settings
            }
        }),
        sourceView: sourceView,
        emojiContent: EmojiPagerContentComponent.emojiInputData(
            context: context,
            animationCache: context.animationCache,
            animationRenderer: context.animationRenderer,
            isStandalone: false,
            subject: .channelStatus,
            hasTrending: false,
            topReactionItems: [],
            areUnicodeEmojiEnabled: false,
            areCustomEmojiEnabled: true,
            chatPeerId: context.account.peerId,
            selectedItems: Set(),
            topStatusTitle: nil,
            backgroundIconColor: nil
        ),
        currentSelection: nil,
        destinationItemView: { [weak sourceView] in
            return sourceView
        }
    )
    controller.present(picker, in: .window(.root))
}
