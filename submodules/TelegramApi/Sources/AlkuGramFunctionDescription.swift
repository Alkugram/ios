import Foundation

/// AlkuGram: a description for a raw TL request built by the plugin runtime (sent through
/// `Network.alkuGramRawRequest` in TelegramCore). FunctionDescription's initializers are internal since 13.1.
public extension FunctionDescription {
    static func alkuGramRawRequest(name: String) -> FunctionDescription {
        return FunctionDescription(name: name, parameters: [])
    }
}
