import XCTest
import CryptoKit
@testable import AlkuGramHiddenCrypto

final class AlkuGramHiddenCryptoTests: XCTestCase {
    func testRoundTripForEveryRecipient() throws {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let bobSecond = Curve25519.KeyAgreement.PrivateKey()
        let text = try AlkuGramHiddenCrypto.compose(cover: "ок 👍", hiddenText: "встречаемся в 7, никому не говори", recipients: [alice.publicKey.rawRepresentation, bob.publicKey.rawRepresentation, bobSecond.publicKey.rawRepresentation])
        for key in [alice, bob, bobSecond] {
            let revealed = AlkuGramHiddenCrypto.reveal(text, privateKeys: [key])
            XCTAssertEqual(revealed?.cover, "ок 👍")
            XCTAssertEqual(revealed?.hidden, "встречаемся в 7, никому не говори")
        }
    }

    func testOutsiderCannotRead() throws {
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let eve = Curve25519.KeyAgreement.PrivateKey()
        let text = try AlkuGramHiddenCrypto.compose(cover: "ага", hiddenText: "секрет", recipients: [bob.publicKey.rawRepresentation])
        XCTAssertNil(AlkuGramHiddenCrypto.reveal(text, privateKeys: [eve]))
        XCTAssertTrue(AlkuGramHiddenCrypto.containsPayload(text))
        XCTAssertEqual(AlkuGramHiddenCrypto.coverOnly(text), "ага")
    }

    func testPayloadIsInvisibleAndCoverKeepsEmojiSelector() throws {
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let cover = "люблю ❤️"
        let text = try AlkuGramHiddenCrypto.compose(cover: cover, hiddenText: "x", recipients: [bob.publicKey.rawRepresentation])
        XCTAssertTrue(Array(text.unicodeScalars).starts(with: Array(cover.unicodeScalars)))
        XCTAssertEqual(AlkuGramHiddenCrypto.split(text)?.cover, cover)
        XCTAssertEqual(AlkuGramHiddenCrypto.reveal(text, privateKeys: [bob])?.hidden, "x")
        let suffix = text.unicodeScalars.dropFirst(cover.unicodeScalars.count)
        XCTAssertTrue(suffix.allSatisfy { (0xFE00 ... 0xFE0F).contains($0.value) || (0xE0100 ... 0xE01EF).contains($0.value) })
    }

    func testTamperingIsRejected() throws {
        let bob = Curve25519.KeyAgreement.PrivateKey()
        var payload = try AlkuGramHiddenCrypto.seal(text: "секрет", recipients: [bob.publicKey.rawRepresentation])
        payload[payload.count - 20] ^= 1
        XCTAssertNil(AlkuGramHiddenCrypto.open(payload: payload, privateKeys: [bob]))
    }

    func testLongTextIsCompressedAndFits() throws {
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let hidden = String(repeating: "очень длинное сообщение, ", count: 40)
        let text = try AlkuGramHiddenCrypto.compose(cover: "ок", hiddenText: hidden, recipients: [bob.publicKey.rawRepresentation])
        XCTAssertEqual(AlkuGramHiddenCrypto.reveal(text, privateKeys: [bob])?.hidden, hidden)
        XCTAssertLessThan((text as NSString).length, 4096)
        XCTAssertLessThanOrEqual((text as NSString).length, AlkuGramHiddenCrypto.composedLength(cover: "ок", hiddenText: hidden, recipientCount: 1))
    }

    func testPlainTextHasNoPayload() {
        XCTAssertNil(AlkuGramHiddenCrypto.split("привет ❤️"))
        XCTAssertNil(AlkuGramHiddenCrypto.split(""))
    }

    func testFingerprintIsSymmetric() {
        let a = [Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation]
        let b = [Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation, Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation]
        XCTAssertEqual(AlkuGramHiddenCrypto.fingerprint(a, b), AlkuGramHiddenCrypto.fingerprint(b, a))
        XCTAssertEqual(AlkuGramHiddenCrypto.fingerprint(a, b).count, 4)
    }
}
