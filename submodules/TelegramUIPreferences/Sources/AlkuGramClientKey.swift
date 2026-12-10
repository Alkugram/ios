import Foundation

/// AlkuGram: the key AlkuGram signs its "Alk" registry requests with (`X-Alk-Sig`, see the relay's presence.mjs).
/// Not published: official AlkuGram builds carry the real key. Without it the registry answers with an empty list.
enum AlkuGramClientKey {
    static var bytes: [UInt8] {
        return [UInt8](repeating: 0, count: 32)
    }
}
