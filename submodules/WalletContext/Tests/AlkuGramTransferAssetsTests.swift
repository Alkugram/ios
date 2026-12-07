import Foundation
import XCTest
import WalletEngineFFI
@testable import WalletContext

/// AlkuGram: a request that sends a little GRAM but also moves a jetton (USDT) and an NFT must list both, so the
/// confirmation cannot hide them behind its GRAM total. The jetton and NFT bodies are real mainnet messages, the test
/// vectors of the vendored `ton` crate (`tep/jetton/jetton_transfer_msg.rs`, `tep/nft/nft_transfer_msg.rs`).
final class AlkuGramTransferAssetsTests: XCTestCase {
    /// `transfer` of 2 500 000 000 000 base units (2 500 000 USDT at 6 decimals) to 0:7a92…580f.
    static let jettonTransferHex = "b5ee9c720101020100650001b40f8a7ea55ecf57d735066d2460246139ca800800f52547902494daa24c332ecb41067ee9b6bae7b244a68ce0c5007ddc22f4b01f001f5d9cc275e5514e8386836ef59caa82e043c006d404f512ab7ee893e38f5f8d8847868c0101000be8e8e46c0020"
    /// NFT `transfer` to the new owner 0:7105…9510.
    static let nftTransferHex = "b5ee9c7201010101006f0000d95fcc3d140000000000000000800e20aaf07ad251d1800fe45e3af334769b7b2069d3ab2ea6c9ee0f73dfd072a21000a1b4b24b6a66313f3e0b49d095f3e8f4294af504b3a0f7b99290129f3aaafcc47312d0040544f4e506c616e65747320676966742077697468206c6f76658"
    /// One cell, 32 bits: an opcode nobody knows (0xdeadbeef).
    static let unknownCallHex = "b5ee9c72010101010006000008deadbeef"

    private static func base64(hex: String) -> String {
        return alkuGramBocData(hex)!.base64EncodedString()
    }

    private static func address(_ byte: String, bounceable: Bool) -> String {
        return try! convertTonAddress(value: "0:" + String(repeating: byte, count: 32), format: .userFriendly(bounceable: bounceable, testnet: false))
    }

    private static func friendly(_ raw: String) -> String {
        return try! convertTonAddress(value: raw, format: .userFriendly(bounceable: false, testnet: false))
    }

    /// The example: 0.05 GRAM to the user's USDT jetton wallet carrying a USDT transfer, 0.05 GRAM to an NFT item
    /// carrying its transfer, a plain 1 GRAM transfer with a comment, and an unknown call.
    static func exampleRequest(actions: [WalletContext.TonConnectOperationRequest.Action] = []) -> WalletContext.TonConnectOperationRequest {
        typealias Message = WalletContext.TonConnectOperationRequest.Message
        return WalletContext.TonConnectOperationRequest(
            id: "example",
            applicationName: "Example dApp",
            domain: "example.com",
            icon: nil,
            method: .sendTransaction,
            messages: [
                Message(id: "example:0", destination: address("11", bounceable: true), amountNanograms: "50000000", payload: .raw(base64(hex: jettonTransferHex)), stateInit: nil),
                Message(id: "example:1", destination: address("22", bounceable: true), amountNanograms: "50000000", payload: .raw(base64(hex: nftTransferHex)), stateInit: nil),
                Message(id: "example:2", destination: address("33", bounceable: false), amountNanograms: "1000000000", payload: .comment("hello"), stateInit: nil),
                Message(id: "example:3", destination: address("44", bounceable: true), amountNanograms: "10000000", payload: .raw(unknownCallHex), stateInit: nil),
            ],
            feeNanograms: "3000000",
            validUntil: nil,
            relayerWillSubmit: false,
            needsWalletStateInit: false,
            warnings: [],
            actions: actions
        )
    }

    func testExampleListsEveryAsset() {
        let assets = alkuGramTransferAssets(request: Self.exampleRequest(), walletAddress: nil)
        XCTAssertEqual(assets.count, 3)

        guard case let .jetton(amount, jettonWallet) = assets[0].kind else {
            return XCTFail("the USDT transfer is missing: \(assets)")
        }
        XCTAssertEqual(amount, "2500000000000")
        XCTAssertEqual(alkuGramRawAddress(jettonWallet), "0:" + String(repeating: "11", count: 32))
        XCTAssertEqual(assets[0].recipient, Self.friendly("0:7a92a3c8124a6d5126199765a0833f74db5d73d92253467062803eee117a580f"))
        XCTAssertTrue(assets[0].movesAsset)

        guard case let .nft(item) = assets[1].kind else {
            return XCTFail("the NFT transfer is missing: \(assets)")
        }
        XCTAssertEqual(alkuGramRawAddress(item), "0:" + String(repeating: "22", count: 32))
        XCTAssertEqual(assets[1].recipient, Self.friendly("0:71055783d6928e8c007f22f1d799a3b4dbd9034e9d5975364f707b9efe839510"))
        XCTAssertTrue(assets[1].movesAsset)

        // The comment transfer moves only GRAM: no row. The unknown body is said to be a contract call.
        XCTAssertEqual(assets[2].kind, .contractCall(opcode: 0xdeadbeef))
        XCTAssertFalse(assets[2].movesAsset)
    }

    func testEmulationAddsOnlyWhatTheBodiesDidNotShow() {
        let wallet = Self.address("aa", bounceable: false)
        let actions: [WalletContext.TonConnectOperationRequest.Action] = [
            // The same USDT transfer, seen by the emulation: already listed.
            .init(id: "a", kind: "jetton_transfer", succeeded: true, accounts: [], detailsJson: "{\"sender\":\"\(wallet)\",\"sender_jetton_wallet\":\"\(Self.address("11", bounceable: true))\",\"amount\":\"2500000000000\"}"),
            // A second NFT leaving the wallet further down the trace: added.
            .init(id: "b", kind: "nft_transfer", succeeded: true, accounts: [], detailsJson: "{\"old_owner\":\"\(wallet)\",\"nft_item\":\"\(Self.address("55", bounceable: true))\",\"new_owner\":\"\(Self.address("66", bounceable: false))\"}"),
            // Someone else's jetton moving in the trace: not the user's, not listed.
            .init(id: "c", kind: "jetton_transfer", succeeded: true, accounts: [], detailsJson: "{\"sender\":\"\(Self.address("77", bounceable: false))\",\"amount\":\"1\"}"),
        ]
        let assets = alkuGramTransferAssets(request: Self.exampleRequest(actions: actions), walletAddress: wallet)
        XCTAssertEqual(assets.count, 4)
        guard case let .emulatedNft(item) = assets[3].kind else {
            return XCTFail("the emulated NFT is missing: \(assets)")
        }
        XCTAssertEqual(alkuGramRawAddress(item), "0:" + String(repeating: "55", count: 32))
    }

    func testPlainTransfersListNothing() {
        typealias Message = WalletContext.TonConnectOperationRequest.Message
        let message = Message(id: "m", destination: Self.address("33", bounceable: false), amountNanograms: "1", payload: .comment("hi"), stateInit: nil)
        XCTAssertTrue(alkuGramTransferAssets(message: message).isEmpty)
        let empty = Message(id: "m", destination: Self.address("33", bounceable: false), amountNanograms: "1", payload: .empty, stateInit: nil)
        XCTAssertTrue(alkuGramTransferAssets(message: empty).isEmpty)
    }

    func testFormatting() {
        XCTAssertEqual(alkuGramFormatTokenUnits("2500000000000", decimals: 6), "2 500 000")
        XCTAssertEqual(alkuGramFormatTokenUnits("1234500", decimals: 6), "1.2345")
        XCTAssertEqual(alkuGramFormatTokenUnits("5", decimals: 6), "0.000005")
        XCTAssertEqual(alkuGramFormatTokenUnits("0", decimals: 9), "0")
        XCTAssertEqual(alkuGramDecimalString(bigEndian: [0x02, 0x46, 0x13, 0x9c, 0xa8, 0x00]), "2500000000000")
    }
}
