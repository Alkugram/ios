import Foundation
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

/// AlkuGram: the time with the edited mark and the message ID before it, for a bubble's date line and for the header of a
/// message without a bubble alike.
func alkuGramDateText(_ dateText: String, editedLabel: String?, messageId: Int32?) -> String {
    var result = dateText
    if let editedLabel {
        result = "\(editedLabel) \(result)"
    }
    if let messageId {
        result = "#\(messageId) · " + result
    }
    return result
}

/// AlkuGram: a post's views with the day's gain and the forwards after them.
func alkuGramViewsText(_ views: Int, extras: AlkuGramStatusExtras?, format: (Int) -> String) -> String {
    var result = format(views)
    if let viewsGain = extras?.viewsGain {
        result += " (+\(format(viewsGain)))"
    }
    if let forwardCount = extras?.forwardCount {
        // A plain arrow, not the emoji.
        result += " ↗\u{FE0E}\(format(forwardCount))"
    }
    return result
}

/// AlkuGram: what stands after the author's name when a message has no bubble. Telegram leaves the edited mark out there
/// (it is in the context menu) and shortens the views; AlkuGram's marks are the same with and without bubbles.
public struct AlkuGramBubblelessHeaderText {
    public let date: String
    /// Whether the date carries more than the time, so that it may take more of the line.
    public let isDateMarked: Bool
    public let views: String?
    /// For a line too short for `views`.
    public let shortViews: String?
}

private func alkuGramIsMarkedEdited(context: AccountContext, messages: [EngineMessage]) -> Bool {
    guard AlkuGramSettingsStore.shared.current.showEditedMark else {
        return false
    }
    if let useEditedTimestamp = context.getAppConfigValue("message_primary_edited_date") as? Bool, useEditedTimestamp {
        // The time is the edit's own.
        return false
    }
    return messages.contains(where: { message in
        return message.attributes.contains(where: { ($0 as? EditedMessageAttribute)?.isHidden == false })
    })
}

/// `messages` are the row's: one, or an album's.
public func alkuGramBubblelessHeaderText(context: AccountContext, presentationData: ChatPresentationData, messages: [EngineMessage], dateText: String) -> AlkuGramBubblelessHeaderText {
    let decimalSeparator = presentationData.dateTimeFormat.decimalSeparator
    let views = (messages.first?.attributes.first(where: { $0 is ViewCountMessageAttribute }) as? ViewCountMessageAttribute)?.count
    guard let message = messages.first, !presentationData.isPreview else {
        let viewsText = views.map { compactNumericCountString($0, decimalSeparator: decimalSeparator) }
        return AlkuGramBubblelessHeaderText(date: dateText, isDateMarked: false, views: viewsText, shortViews: viewsText)
    }
    let extras = alkuGramStatusExtras(message: message, views: views)
    let editedLabel = alkuGramIsMarkedEdited(context: context, messages: messages) ? "✏️\u{2009}\(presentationData.strings.Conversation_MessageEditedLabel)" : nil
    return AlkuGramBubblelessHeaderText(
        date: alkuGramDateText(dateText, editedLabel: editedLabel, messageId: extras?.messageId),
        isDateMarked: editedLabel != nil || extras?.messageId != nil,
        views: views.map { alkuGramViewsText($0, extras: extras, format: alkuGramFullCountString) },
        shortViews: views.map { alkuGramViewsText($0, extras: extras, format: { compactNumericCountString($0, decimalSeparator: decimalSeparator) }) }
    )
}

/// AlkuGram: without bubbles only the first message of a run has a line with its time, so a mark on a later one would be
/// nowhere. Such a message gets a line of its own, without the name: deleted by the other side and kept here, edited, or
/// any message while message IDs are shown.
public func alkuGramBubblelessNeedsTimeLine(context: AccountContext, presentationData: ChatPresentationData, messages: [EngineMessage]) -> Bool {
    guard let message = messages.first, !presentationData.isPreview else {
        return false
    }
    #if !ALKUGRAM_APPSTORE
    if AlkuGramSettingsStore.shared.current.showDeletedMark, message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute }) {
        return true
    }
    #endif
    if alkuGramIsMarkedEdited(context: context, messages: messages) {
        return true
    }
    return AlkuGramSettingsStore.shared.current.showMessageIds && message.id.namespace == Namespaces.Message.Cloud
}
