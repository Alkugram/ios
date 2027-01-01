import Foundation

/// What a translated For You post says about its translation: a word beside the time in a compact row, a line above the
/// text in an expanded one.
public struct NewsPostTranslationLabel: Equatable {
    public enum State: Equatable {
        case translating
        /// The text shown is the translation.
        case translated
        /// The text shown is the original, at the user's wish.
        case original
    }

    public let state: State
    /// The compact row's word; nil shows none.
    public let shortText: String?
    /// The expanded row's line, and the link after it (or the link alone).
    public let text: String?
    public let linkText: String?

    public init(state: State, shortText: String?, text: String?, linkText: String?) {
        self.state = state
        self.shortText = shortText
        self.text = text
        self.linkText = linkText
    }
}
