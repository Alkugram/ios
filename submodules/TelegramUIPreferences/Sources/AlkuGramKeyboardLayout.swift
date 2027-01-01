import Foundation

// AlkuGram: fixes text typed in the wrong keyboard layout ("Ghbdtn" → "Привет" and back), by key position on the
// standard English (QWERTY) and Russian (ЙЦУКЕН, PC) layouts.

private let alkuGramLatinKeys = Array("`qwertyuiop[]asdfghjkl;'zxcvbnm,./~QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>?@#$^&")
private let alkuGramCyrillicKeys = Array("ёйцукенгшщзхъфывапролджэячсмитьбю.ЁЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,\"№;:?")

private let alkuGramToCyrillic = Dictionary(zip(alkuGramLatinKeys, alkuGramCyrillicKeys), uniquingKeysWith: { first, _ in first })
private let alkuGramToLatin = Dictionary(zip(alkuGramCyrillicKeys, alkuGramLatinKeys), uniquingKeysWith: { first, _ in first })

/// `text` retyped in the other layout. The letters decide the direction: mostly Cyrillic goes to English, otherwise to
/// Russian. Every key maps to one character, so the length in UTF-16 is kept and formatting ranges stay valid.
/// iOS types curly quotes; they count as the straight ones. Nil when there is no letter to go by.
public func alkuGramSwitchedKeyboardLayout(_ text: String) -> String? {
    var cyrillic = 0
    var latin = 0
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x0400 ... 0x04FF:
            cyrillic += 1
        case 0x41 ... 0x5A, 0x61 ... 0x7A:
            latin += 1
        default:
            break
        }
    }
    guard cyrillic + latin > 0 else {
        return nil
    }
    let map = cyrillic > latin ? alkuGramToLatin : alkuGramToCyrillic
    return String(text.map { character -> Character in
        let key: Character
        switch character {
        case "’", "‘":
            key = "'"
        case "“", "”":
            key = "\""
        default:
            key = character
        }
        return map[key] ?? character
    })
}
