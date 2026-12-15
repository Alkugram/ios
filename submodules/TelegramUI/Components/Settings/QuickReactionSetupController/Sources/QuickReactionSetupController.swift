import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import ReactionImageComponent
import WebPBinding
import EmojiStatusSelectionComponent
import EntityKeyboard

#if !ALKUGRAM_APPSTORE
private func alkuGramTripleReactionTitle(_ index: Int) -> String {
    return alkuL("Реакция \(index + 1)", "Reaction \(index + 1)", "反应 \(index + 1)", "تفاعل \(index + 1)")
}
#endif

private final class QuickReactionSetupControllerArguments {
    let context: AccountContext
    let openQuickReaction: () -> Void
    let toggleReaction: () -> Void
    let openTripleReaction: (Int) -> Void
    
    init(
        context: AccountContext,
        openQuickReaction: @escaping () -> Void,
        toggleReaction: @escaping () -> Void,
        openTripleReaction: @escaping (Int) -> Void
    ) {
        self.context = context
        self.openQuickReaction = openQuickReaction
        self.toggleReaction = toggleReaction
        self.openTripleReaction = openTripleReaction
    }
}

private enum QuickReactionSetupControllerSection: Int32 {
    case demo
    case items
#if !ALKUGRAM_APPSTORE
    case triple
#endif
}

public enum QuickReactionSetupEntryTag: ItemListItemTag, Equatable {
    case choose
    
    public func isEqual(to other: ItemListItemTag) -> Bool {
        if let other = other as? QuickReactionSetupEntryTag, self == other {
            return true
        } else {
            return false
        }
    }
}

private enum QuickReactionSetupControllerEntry: ItemListNodeEntry {
    enum StableId: Hashable {
        case demoHeader
        case demoMessage
        case demoDescription
        case quickReaction
        case quickReactionDescription
#if !ALKUGRAM_APPSTORE
        case tripleHeader
        case tripleToggle
        case tripleReaction(Int)
        case tripleDescription
#endif
    }
    
    case demoHeader(String)
    case demoMessage(wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, bubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameDisplayOrder: PresentationPersonNameOrder, availableReactions: AvailableReactions?, reaction: MessageReaction.Reaction?, accountPeer: EnginePeer?)
    case demoDescription(String)
    case quickReaction(String, MessageReaction.Reaction, AvailableReactions)
    case quickReactionDescription(String)
#if !ALKUGRAM_APPSTORE
    case tripleHeader
    case tripleToggle(Bool)
    case tripleReaction(Int, MessageReaction.Reaction, AvailableReactions)
    case tripleDescription
#endif
    
    var section: ItemListSectionId {
        switch self {
        case .demoHeader, .demoMessage, .demoDescription:
            return QuickReactionSetupControllerSection.demo.rawValue
        case .quickReaction, .quickReactionDescription:
            return QuickReactionSetupControllerSection.items.rawValue
#if !ALKUGRAM_APPSTORE
        case .tripleHeader, .tripleToggle, .tripleReaction, .tripleDescription:
            return QuickReactionSetupControllerSection.triple.rawValue
#endif
        }
    }
    
    var stableId: StableId {
        switch self {
        case .demoHeader:
            return .demoHeader
        case .demoMessage:
            return .demoMessage
        case .demoDescription:
            return .demoDescription
        case .quickReaction:
            return .quickReaction
        case .quickReactionDescription:
            return .quickReactionDescription
#if !ALKUGRAM_APPSTORE
        case .tripleHeader:
            return .tripleHeader
        case .tripleToggle:
            return .tripleToggle
        case let .tripleReaction(index, _, _):
            return .tripleReaction(index)
        case .tripleDescription:
            return .tripleDescription
#endif
        }
    }
    
    var sortId: Int {
        switch self {
        case .demoHeader:
            return 0
        case .demoMessage:
            return 1
        case .demoDescription:
            return 2
        case .quickReaction:
            return 3
        case .quickReactionDescription:
            return 4
#if !ALKUGRAM_APPSTORE
        case .tripleHeader:
            return 5
        case .tripleToggle:
            return 6
        case let .tripleReaction(index, _, _):
            return 7 + index
        case .tripleDescription:
            return 20
#endif
        }
    }
    
    static func ==(lhs: QuickReactionSetupControllerEntry, rhs: QuickReactionSetupControllerEntry) -> Bool {
        switch lhs {
        case let .demoHeader(text):
            if case .demoHeader(text) = rhs {
                return true
            } else {
                return false
            }
        case let .demoMessage(lhsWallpaper, lhsFontSize, lhsBubbleCorners, lhsDateTimeFormat, lhsNameDisplayOrder, lhsAvailableReactions, lhsReaction, lhsAccountPeer):
            if case let .demoMessage(rhsWallpaper, rhsFontSize, rhsBubbleCorners, rhsDateTimeFormat, rhsNameDisplayOrder, rhsAvailableReactions, rhsReaction, rhsAccountPeer) = rhs, lhsWallpaper == rhsWallpaper, lhsFontSize == rhsFontSize, lhsBubbleCorners == rhsBubbleCorners, lhsDateTimeFormat == rhsDateTimeFormat, lhsNameDisplayOrder == rhsNameDisplayOrder, lhsAvailableReactions == rhsAvailableReactions, lhsReaction == rhsReaction, lhsAccountPeer?.id == rhsAccountPeer?.id {
                return true
            } else {
                return false
            }
        case let .demoDescription(text):
            if case .demoDescription(text) = rhs {
                return true
            } else {
                return false
            }
        case let .quickReaction(lhsText, lhsReaction, lhsAvailableReactions):
            if case let .quickReaction(rhsText, rhsReaction, rhsAvailableReactions) = rhs, lhsText == rhsText, lhsReaction == rhsReaction, lhsAvailableReactions == rhsAvailableReactions {
                return true
            } else {
                return false
            }
#if !ALKUGRAM_APPSTORE
        case .tripleHeader, .tripleDescription:
            return lhs.stableId == rhs.stableId
        case let .tripleToggle(value):
            if case .tripleToggle(value) = rhs {
                return true
            } else {
                return false
            }
        case let .tripleReaction(index, reaction, availableReactions):
            if case .tripleReaction(index, reaction, availableReactions) = rhs {
                return true
            } else {
                return false
            }
#endif
        case let .quickReactionDescription(text):
            if case .quickReactionDescription(text) = rhs {
                return true
            } else {
                return false
            }
        }
    }
    
    static func <(lhs: QuickReactionSetupControllerEntry, rhs: QuickReactionSetupControllerEntry) -> Bool {
        return lhs.sortId < rhs.sortId
    }
    
    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! QuickReactionSetupControllerArguments
        switch self {
        case let .demoHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .demoMessage(wallpaper, fontSize, chatBubbleCorners, dateTimeFormat, nameDisplayOrder, availableReactions, reaction, accountPeer):
            return ReactionChatPreviewItem(
                context: arguments.context,
                theme: presentationData.theme,
                strings: presentationData.strings,
                systemStyle: .glass,
                sectionId: self.section,
                fontSize: fontSize,
                chatBubbleCorners: chatBubbleCorners,
                wallpaper: wallpaper,
                dateTimeFormat: dateTimeFormat,
                nameDisplayOrder: nameDisplayOrder,
                availableReactions: availableReactions,
                reaction: reaction,
                accountPeer: accountPeer?._asPeer(),
                toggleReaction: {
                    arguments.toggleReaction()
                }
            )
        case let .demoDescription(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .quickReaction(title, reaction, availableReactions):
            return ItemListReactionItem(context: arguments.context, presentationData: presentationData, systemStyle: .glass, title: title, reaction: reaction, availableReactions: availableReactions, sectionId: self.section, style: .blocks, action: {
                arguments.openQuickReaction()
            })
        case let .quickReactionDescription(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
#if !ALKUGRAM_APPSTORE
        case .tripleHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ТРОЙНОЕ НАЖАТИЕ", "TRIPLE TAP", "三击", "النقر ثلاث مرات"), sectionId: self.section)
        case let .tripleToggle(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Три реакции тройным нажатием", "Three Reactions on Triple Tap", "三击发送三种反应", "ثلاث تفاعلات بالنقر ثلاث مرات"), value: value, sectionId: self.section, style: .blocks, updated: { value in
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    settings.tripleTapEnabled = value
                    return settings
                }
            })
        case let .tripleReaction(index, reaction, availableReactions):
            return ItemListReactionItem(context: arguments.context, presentationData: presentationData, systemStyle: .glass, title: alkuGramTripleReactionTitle(index), reaction: reaction, availableReactions: availableReactions, sectionId: self.section, style: .blocks, action: {
                arguments.openTripleReaction(index)
            })
        case .tripleDescription:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Быстро нажмите на сообщение три раза, чтобы поставить все три реакции сразу. Несколько реакций на одно сообщение доступны с Telegram Premium.", "Quickly tap a message three times to add all three reactions at once. Several reactions on one message require Telegram Premium.", "快速点按消息三次可一次添加全部三种反应。一条消息多个反应需要 Telegram Premium。", "انقر الرسالة ثلاث مرات بسرعة لإضافة الثلاث تفاعلات دفعة واحدة. عدة تفاعلات على رسالة واحدة تتطلب Telegram Premium.")), sectionId: self.section)
#endif
        }
    }
}

private struct QuickReactionSetupControllerState: Equatable {
    var hasReaction: Bool = false
}

private func quickReactionSetupControllerEntries(
    presentationData: PresentationData,
    availableReactions: AvailableReactions?,
    reactionSettings: ReactionSettings,
    state: QuickReactionSetupControllerState,
    isPremium: Bool,
    accountPeer: EnginePeer?,
    alkuGramSettings: AlkuGramSettings
) -> [QuickReactionSetupControllerEntry] {
    var entries: [QuickReactionSetupControllerEntry] = []
    
    if let availableReactions = availableReactions {
        entries.append(.demoHeader(presentationData.strings.Settings_QuickReactionSetup_DemoHeader))
        entries.append(.demoMessage(
            wallpaper: presentationData.chatWallpaper,
            fontSize: presentationData.chatFontSize,
            bubbleCorners: presentationData.chatBubbleCorners,
            dateTimeFormat: presentationData.dateTimeFormat,
            nameDisplayOrder: presentationData.nameDisplayOrder,
            availableReactions: availableReactions,
            reaction: state.hasReaction ? reactionSettings.effectiveQuickReaction(hasPremium: isPremium) : nil,
            accountPeer: accountPeer
        ))
        entries.append(.demoDescription(presentationData.strings.Settings_QuickReactionSetup_DemoInfo))
        
        entries.append(.quickReaction(presentationData.strings.Settings_QuickReactionSetup_ChooseQuickReaction, reactionSettings.quickReaction, availableReactions))
        
        entries.append(.quickReactionDescription(presentationData.strings.Settings_QuickReactionSetup_ChooseQuickReactionInfo))
        
#if !ALKUGRAM_APPSTORE
        entries.append(.tripleHeader)
        entries.append(.tripleToggle(alkuGramSettings.tripleTapEnabled))
        if alkuGramSettings.tripleTapEnabled {
            for index in 0 ..< 3 {
                let reaction = index < alkuGramSettings.tripleTapReactions.count ? alkuGramDecodeReaction(alkuGramSettings.tripleTapReactions[index]) : nil
                entries.append(.tripleReaction(index, reaction ?? .builtin("👍"), availableReactions))
            }
        }
        entries.append(.tripleDescription)
#endif
    }
    
    return entries
}

public func quickReactionSetupController(
    context: AccountContext,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
    focusOnItemTag: QuickReactionSetupEntryTag? = nil
) -> ViewController {
    let statePromise = ValuePromise(QuickReactionSetupControllerState(), ignoreRepeated: true)
    let stateValue = Atomic(value: QuickReactionSetupControllerState())
    let updateState: ((QuickReactionSetupControllerState) -> QuickReactionSetupControllerState) -> Void = { f in
        statePromise.set(stateValue.modify { f($0) })
    }
    
    var dismissImpl: (() -> Void)?
    let _ = dismissImpl
    
    var openQuickReactionImpl: (() -> Void)?
    #if ALKUGRAM_APPSTORE
    let openTripleReaction: (Int) -> Void = { _ in }
    #else
    var openTripleReactionImpl: ((Int) -> Void)?
    let openTripleReaction: (Int) -> Void = { index in
        openTripleReactionImpl?(index)
    }
    #endif
    
    let actionsDisposable = DisposableSet()
    
    let arguments = QuickReactionSetupControllerArguments(
        context: context,
        openQuickReaction: {
            openQuickReactionImpl?()
        },
        toggleReaction: {
            updateState { state in
                var state = state
                state.hasReaction = !state.hasReaction
                return state
            }
        },
        openTripleReaction: openTripleReaction
    )
    
    let settings = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.reactionSettings))
    |> map { preferencesView -> ReactionSettings in
        let reactionSettings: ReactionSettings
        if let entry = preferencesView, let value = entry.get(ReactionSettings.self) {
            reactionSettings = value
        } else {
            reactionSettings = .default
        }
        return reactionSettings
    }
    
    let presentationData = updatedPresentationData?.signal ?? context.sharedContext.presentationData
    let signal = combineLatest(queue: .mainQueue(),
        presentationData,
        statePromise.get(),
        context.engine.stickers.availableReactions(),
        settings,
        context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId)),
        AlkuGramSettingsStore.shared.settings
    )
    |> deliverOnMainQueue
    |> map { presentationData, state, availableReactions, settings, accountPeer, alkuGramSettings -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let isPremium = accountPeer?.isPremium ?? false
        let title: String = presentationData.strings.Settings_QuickReactionSetup_Title
        
        let entries = quickReactionSetupControllerEntries(
            presentationData: presentationData,
            availableReactions: availableReactions,
            reactionSettings: settings,
            state: state,
            isPremium: isPremium,
            accountPeer: accountPeer,
            alkuGramSettings: alkuGramSettings
        )
        
        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(title),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back),
            animateChanges: false
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            animateChanges: true
        )
        
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        actionsDisposable.dispose()
    }
    
    let controller = ItemListController(context: context, state: signal)
    
    controller.alwaysSynchronous = true
    
    openQuickReactionImpl = { [weak controller] in
        let _ = (combineLatest(queue: .mainQueue(),
            settings,
            context.engine.stickers.availableReactions()
        )
        |> take(1)
        |> deliverOnMainQueue).start(next: { settings, availableReactions in
            var currentSelectedFileId: EngineMedia.Id?
            switch settings.quickReaction {
            case .builtin:
                if let availableReactions = availableReactions {
                    if let reaction = availableReactions.reactions.first(where: { $0.value == settings.quickReaction }) {
                        currentSelectedFileId = reaction.selectAnimation.fileId
                        break
                    }
                }
            case let .custom(fileId):
                currentSelectedFileId = EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: fileId)
            case .stars:
                if let availableReactions = availableReactions {
                    if let reaction = availableReactions.reactions.first(where: { $0.value == settings.quickReaction }) {
                        currentSelectedFileId = reaction.selectAnimation.fileId
                        break
                    }
                }
            }
            
            var selectedItems = Set<EngineMedia.Id>()
            if let currentSelectedFileId = currentSelectedFileId {
                selectedItems.insert(currentSelectedFileId)
            }
            
            guard let controller = controller else {
                return
            }
            var sourceItemNode: ItemListReactionItemNode?
            controller.forEachItemNode { itemNode in
                if let itemNode = itemNode as? ItemListReactionItemNode, !(itemNode.itemTitle ?? "").hasPrefix("Реакция ") && !(itemNode.itemTitle ?? "").hasPrefix("Reaction ") {
                    sourceItemNode = itemNode
                }
            }
            
            if let sourceItemNode = sourceItemNode {
                controller.present(EmojiStatusSelectionController(
                    context: context,
                    mode: .quickReactionSelection(completion: {
                        updateState { state in
                            var state = state
                            state.hasReaction = false
                            return state
                        }
                    }),
                    sourceView: sourceItemNode.iconView,
                    emojiContent: EmojiPagerContentComponent.emojiInputData(
                        context: context,
                        animationCache: context.animationCache,
                        animationRenderer: context.animationRenderer,
                        isStandalone: false,
                        subject: .quickReaction,
                        hasTrending: false,
                        topReactionItems: [],
                        areUnicodeEmojiEnabled: false,
                        areCustomEmojiEnabled: true,
                        chatPeerId: context.account.peerId,
                        selectedItems: selectedItems
                    ),
                    currentSelection: nil,
                    destinationItemView: { [weak sourceItemNode] in
                        return sourceItemNode?.iconView
                    }
                ), in: .window(.root))
            }
        })
    }
    
#if !ALKUGRAM_APPSTORE
    openTripleReactionImpl = { [weak controller] index in
        guard let controller else {
            return
        }
        var sourceItemNode: ItemListReactionItemNode?
        controller.forEachItemNode { itemNode in
            if let itemNode = itemNode as? ItemListReactionItemNode, itemNode.itemTitle == alkuGramTripleReactionTitle(index) {
                sourceItemNode = itemNode
            }
        }
        guard let sourceItemNode else {
            return
        }
        controller.present(EmojiStatusSelectionController(
            context: context,
            mode: .quickReactionSelection(completion: {}, onSelected: { reaction in
                AlkuGramSettingsStore.shared.update { settings in
                    var settings = settings
                    var reactions = settings.tripleTapReactions
                    while reactions.count < 3 {
                        reactions.append("b:👍")
                    }
                    reactions[index] = alkuGramEncodeReaction(reaction)
                    settings.tripleTapReactions = reactions
                    return settings
                }
            }),
            sourceView: sourceItemNode.iconView,
            emojiContent: EmojiPagerContentComponent.emojiInputData(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                isStandalone: false,
                subject: .quickReaction,
                hasTrending: false,
                topReactionItems: [],
                areUnicodeEmojiEnabled: false,
                areCustomEmojiEnabled: true,
                chatPeerId: context.account.peerId,
                selectedItems: Set()
            ),
            currentSelection: nil,
            destinationItemView: { [weak sourceItemNode] in
                return sourceItemNode?.iconView
            }
        ), in: .window(.root))
    }
#endif
    
    dismissImpl = { [weak controller] in
        guard let controller = controller else {
            return
        }
        controller.dismiss()
    }
    
    if focusOnItemTag == .choose {
        Queue.mainQueue().after(0.1) {
            arguments.openQuickReaction()
        }
    }
    
    return controller
}

