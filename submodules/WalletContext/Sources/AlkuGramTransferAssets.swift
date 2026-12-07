import Foundation
import SwiftSignalKit
import WalletEngineFFI

// AlkuGram: every asset a transaction request moves, not only its GRAM.
//
// A request from a dApp or a bot is a list of internal messages. Each carries GRAM, and its body can tell the contract
// it is sent to to move something else: a jetton wallet `transfer` (USDT and other TEP-74 tokens) moves the user's
// tokens, an NFT item `transfer` (TEP-62) gives the item away. The confirmation screen used to show the GRAM total and
// label such a message "call contract", so a request could take the user's USDT or NFTs behind a small GRAM amount.
// The bodies are decoded here, on the device, so the warning does not depend on the emulation answering; the emulation's
// own actions add what a local decode cannot see.

/// One thing the request moves out of the wallet, besides the GRAM the card shows.
public struct AlkuGramTransferAsset: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A TEP-74 jetton `transfer`: `amount` base units from the jetton wallet the message is sent to.
        case jetton(amount: String, jettonWallet: String)
        /// A TEP-74 `burn`: the tokens are destroyed.
        case jettonBurn(amount: String, jettonWallet: String)
        /// A TEP-62 NFT `transfer`: the item the message is sent to gets a new owner.
        case nft(item: String)
        /// A body this decoder does not know: the contract may do anything with it.
        case contractCall(opcode: UInt32?)
        /// The message deploys a contract (it carries a state init).
        case deploy
        /// From the emulation only: a jetton moved, named by its master (`asset`) when the trace knows it.
        case emulatedJetton(amount: String, jettonMaster: String?, jettonWallet: String?)
        /// From the emulation only: an NFT moved.
        case emulatedNft(item: String)
    }

    public let kind: Kind
    /// Who gets it: the new owner of the jetton or NFT, or the contract called.
    public let recipient: String?

    public init(kind: Kind, recipient: String?) {
        self.kind = kind
        self.recipient = recipient
    }

    /// Whether it moves something of value out of the wallet (a jetton, a burn, an NFT).
    public var movesAsset: Bool {
        switch self.kind {
        case .jetton, .jettonBurn, .nft, .emulatedJetton, .emulatedNft:
            return true
        case .contractCall, .deploy:
            return false
        }
    }
}

/// TEP-74 `transfer#0f8a7ea5`.
let alkuGramJettonTransferOpcode: UInt32 = 0x0f8a7ea5
/// TEP-74 `burn#595f07bc`.
let alkuGramJettonBurnOpcode: UInt32 = 0x595f07bc
/// TEP-62 `transfer#5fcc3d14`.
let alkuGramNftTransferOpcode: UInt32 = 0x5fcc3d14

/// The assets the request's messages move, decoded from their bodies, then those of the emulation's actions that the
/// bodies did not show (`walletAddress` tells which actions start at this wallet).
@available(macOS 10.15, *)
public func alkuGramTransferAssets(request: WalletContext.TonConnectOperationRequest, walletAddress: String?) -> [AlkuGramTransferAsset] {
    var result: [AlkuGramTransferAsset] = []
    for message in request.messages {
        result.append(contentsOf: alkuGramTransferAssets(message: message))
    }
    result.append(contentsOf: alkuGramEmulatedAssets(actions: request.actions, walletAddress: walletAddress, decoded: result))
    return result
}

@available(macOS 10.15, *)
func alkuGramTransferAssets(message: WalletContext.TonConnectOperationRequest.Message) -> [AlkuGramTransferAsset] {
    var result: [AlkuGramTransferAsset] = []
    let contract = WalletContext.transferAddress(from: message.destination) ?? message.destination
    if case let .raw(boc) = message.payload {
        if let asset = alkuGramDecodeTransferBody(boc, destination: contract) {
            result.append(asset)
        }
    }
    if let stateInit = message.stateInit, !stateInit.isEmpty {
        result.append(AlkuGramTransferAsset(kind: .deploy, recipient: contract))
    }
    return result
}

/// The asset one message body moves; `destination` is the contract the message is sent to (the user's jetton wallet,
/// or the NFT item). Nil for a plain transfer (an empty body or a text comment); a body that is not a BOC is a contract
/// call of unknown kind.
@available(macOS 10.15, *)
func alkuGramDecodeTransferBody(_ boc: String, destination: String) -> AlkuGramTransferAsset? {
    guard let data = alkuGramBocData(boc), let parsed = try? WalletBoc(data) else {
        return AlkuGramTransferAsset(kind: .contractCall(opcode: nil), recipient: destination)
    }
    var reader = AlkuGramBocReader(boc: parsed)
    guard let opcode = try? reader.uint(32) else {
        // An empty body: a plain transfer, nothing else moves.
        return reader.isEmpty ? nil : AlkuGramTransferAsset(kind: .contractCall(opcode: nil), recipient: destination)
    }
    let op = UInt32(truncatingIfNeeded: opcode)
    do {
        switch op {
        case 0:
            // A text comment: a plain transfer.
            return nil
        case alkuGramJettonTransferOpcode:
            try reader.skip(64)
            let amount = try reader.coins()
            let owner = try reader.address()
            return AlkuGramTransferAsset(kind: .jetton(amount: amount, jettonWallet: destination), recipient: owner)
        case alkuGramJettonBurnOpcode:
            try reader.skip(64)
            let amount = try reader.coins()
            return AlkuGramTransferAsset(kind: .jettonBurn(amount: amount, jettonWallet: destination), recipient: nil)
        case alkuGramNftTransferOpcode:
            try reader.skip(64)
            let owner = try reader.address()
            return AlkuGramTransferAsset(kind: .nft(item: destination), recipient: owner)
        default:
            return AlkuGramTransferAsset(kind: .contractCall(opcode: op), recipient: destination)
        }
    } catch {
        // A known opcode with a body that does not parse still goes to the contract: say so rather than hide it.
        return AlkuGramTransferAsset(kind: .contractCall(opcode: op), recipient: destination)
    }
}

/// The emulation's jetton and NFT actions that start at this wallet and that no decoded body already shows.
@available(macOS 10.15, *)
func alkuGramEmulatedAssets(actions: [WalletContext.TonConnectOperationRequest.Action], walletAddress: String?, decoded: [AlkuGramTransferAsset]) -> [AlkuGramTransferAsset] {
    let wallet = walletAddress.flatMap(alkuGramRawAddress)
    var knownJettonWallets = Set<String>()
    var knownItems = Set<String>()
    for asset in decoded {
        switch asset.kind {
        case let .jetton(_, jettonWallet), let .jettonBurn(_, jettonWallet):
            if let raw = alkuGramRawAddress(jettonWallet) { knownJettonWallets.insert(raw) }
        case let .nft(item):
            if let raw = alkuGramRawAddress(item) { knownItems.insert(raw) }
        default:
            break
        }
    }
    var result: [AlkuGramTransferAsset] = []
    for action in actions {
        let details = (try? JSONSerialization.jsonObject(with: Data(action.detailsJson.utf8))) as? [String: Any] ?? [:]
        func string(_ key: String) -> String? {
            if let value = details[key] as? String { return value }
            if let value = details[key] as? NSNumber { return value.stringValue }
            return nil
        }
        switch action.kind {
        case "jetton_transfer", "jetton_burn":
            let sender = string("sender").flatMap(alkuGramRawAddress)
            if let wallet, let sender, sender != wallet {
                continue
            }
            let jettonWallet = string("sender_jetton_wallet") ?? string("jetton_wallet")
            if let raw = jettonWallet.flatMap(alkuGramRawAddress), knownJettonWallets.contains(raw) {
                continue
            }
            let amount = string("amount") ?? "0"
            let receiver = string("receiver").flatMap { WalletContext.transferAddress(from: $0) ?? $0 }
            result.append(AlkuGramTransferAsset(kind: .emulatedJetton(amount: amount, jettonMaster: string("asset"), jettonWallet: jettonWallet), recipient: action.kind == "jetton_burn" ? nil : receiver))
        case "nft_transfer", "nft_item_transfer":
            let oldOwner = (string("old_owner") ?? string("sender")).flatMap(alkuGramRawAddress)
            if let wallet, let oldOwner, oldOwner != wallet {
                continue
            }
            guard let item = string("nft_item") ?? string("nft_address") else {
                continue
            }
            if let raw = alkuGramRawAddress(item), knownItems.contains(raw) {
                continue
            }
            let newOwner = string("new_owner").flatMap { WalletContext.transferAddress(from: $0) ?? $0 }
            result.append(AlkuGramTransferAsset(kind: .emulatedNft(item: item), recipient: newOwner))
        default:
            break
        }
    }
    return result
}

/// `0:<hex>` lowercased, the form addresses are compared in.
@available(macOS 10.15, *)
func alkuGramRawAddress(_ address: String) -> String? {
    return (try? convertTonAddress(value: address, format: .raw))?.lowercased()
}

/// A body is base64 (TON Connect), base64url, or hex.
func alkuGramBocData(_ value: String) -> Data? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.count % 2 == 0, trimmed.hasPrefix("b5ee9c72") || trimmed.hasPrefix("B5EE9C72") {
        var data = Data(capacity: trimmed.count / 2)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let next = trimmed.index(index, offsetBy: 2)
            guard let byte = UInt8(trimmed[index ..< next], radix: 16) else {
                return nil
            }
            data.append(byte)
            index = next
        }
        return data
    }
    var base64 = trimmed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 {
        base64.append("=")
    }
    return Data(base64Encoded: base64)
}

/// Reads the root cell of a BOC bit by bit (only the root: the fields decoded here are all in it).
@available(macOS 10.15, *)
struct AlkuGramBocReader {
    enum ReadError: Error {
        case truncated
        case unsupportedAddress
    }

    private let cell: WalletBocCell
    private var offset = 0

    init(boc: WalletBoc) {
        self.cell = boc.cells[boc.root]
    }

    var isEmpty: Bool {
        return self.cell.bitCount == 0 && self.cell.refs.isEmpty
    }

    mutating func bit() throws -> Bool {
        guard self.offset < self.cell.bitCount else {
            throw ReadError.truncated
        }
        let byte = self.cell.bytes[self.offset / 8]
        let value = (byte >> (7 - UInt8(self.offset % 8))) & 1
        self.offset += 1
        return value != 0
    }

    mutating func uint(_ count: Int) throws -> UInt64 {
        var value: UInt64 = 0
        for _ in 0 ..< count {
            value = (value << 1) | (try self.bit() ? 1 : 0)
        }
        return value
    }

    mutating func skip(_ count: Int) throws {
        guard self.offset + count <= self.cell.bitCount else {
            throw ReadError.truncated
        }
        self.offset += count
    }

    /// `VarUInteger 16` (`Coins`) as a decimal string: up to 120 bits, beyond UInt64.
    mutating func coins() throws -> String {
        let length = Int(try self.uint(4))
        var bytes: [UInt8] = []
        for _ in 0 ..< length {
            bytes.append(UInt8(try self.uint(8)))
        }
        return alkuGramDecimalString(bigEndian: bytes)
    }

    /// `MsgAddress`: a user-friendly non-bounceable address for `addr_std`, nil for `addr_none`.
    mutating func address() throws -> String? {
        let tag = try self.uint(2)
        switch tag {
        case 0:
            return nil
        case 2:
            if try self.bit() {
                // An anycast address: not used by wallets.
                throw ReadError.unsupportedAddress
            }
            let workchain = Int8(truncatingIfNeeded: try self.uint(8))
            var hash = ""
            for _ in 0 ..< 4 {
                hash += String(format: "%016llx", try self.uint(64))
            }
            let raw = "\(workchain):\(hash)"
            return (try? convertTonAddress(value: raw, format: .userFriendly(bounceable: false, testnet: false))) ?? raw
        default:
            throw ReadError.unsupportedAddress
        }
    }
}

/// A big-endian unsigned integer of any length as a decimal string.
func alkuGramDecimalString(bigEndian bytes: [UInt8]) -> String {
    var digits = bytes.drop(while: { $0 == 0 }).map { $0 }
    if digits.isEmpty {
        return "0"
    }
    var result: [Character] = []
    while !digits.isEmpty {
        var remainder = 0
        var quotient: [UInt8] = []
        for byte in digits {
            let value = remainder * 256 + Int(byte)
            let q = value / 10
            remainder = value % 10
            if !quotient.isEmpty || q != 0 {
                quotient.append(UInt8(q))
            }
        }
        result.append(Character(String(remainder)))
        digits = quotient
    }
    return String(result.reversed())
}

/// `amount` base units with `decimals` decimals, as "1 234.5": the integer part grouped by spaces, trailing zeros dropped.
public func alkuGramFormatTokenUnits(_ amount: String, decimals: Int) -> String {
    let digits = String(amount.drop(while: { $0 == "0" }))
    if digits.isEmpty {
        return "0"
    }
    let padded = digits.count <= decimals ? String(repeating: "0", count: decimals - digits.count + 1) + digits : digits
    let split = padded.index(padded.endIndex, offsetBy: -decimals)
    let integer = String(padded[..<split])
    let fraction = String(padded[split...].reversed().drop(while: { $0 == "0" }).reversed())
    var grouped = ""
    for (index, character) in integer.reversed().enumerated() {
        if index > 0 && index % 3 == 0 {
            grouped.append(" ")
        }
        grouped.append(character)
    }
    grouped = String(grouped.reversed())
    return fraction.isEmpty ? grouped : "\(grouped).\(fraction)"
}

/// What tonapi says about the assets: a jetton's symbol and decimals by its jetton wallet or master, an NFT's name.
public struct AlkuGramTransferAssetNames: Equatable {
    public struct Jetton: Equatable {
        public let symbol: String
        public let decimals: Int
        public let isVerified: Bool
    }

    /// By the raw address (`0:hex`) of the user's jetton wallet, and of the jetton's master.
    public var jettons: [String: Jetton] = [:]
    /// By the raw address of the item.
    public var nfts: [String: String] = [:]

    public init() {
    }

    public func jetton(_ address: String?) -> Jetton? {
        guard let address, let raw = alkuGramRawAddress(address) else {
            return nil
        }
        return self.jettons[raw]
    }

    public func nft(_ address: String) -> String? {
        guard let raw = alkuGramRawAddress(address) else {
            return nil
        }
        return self.nfts[raw]
    }
}

/// Names the assets from tonapi: the wallet's jettons (its jetton wallets map to their symbols), then each NFT item.
/// Delivers what is known so far, then the names as they arrive; never fails (unnamed assets show their addresses).
@available(macOS 10.15, *)
public func alkuGramResolveTransferAssetNames(walletAddress: String, assets: [AlkuGramTransferAsset]) -> Signal<AlkuGramTransferAssetNames, NoError> {
    let needsJettons = assets.contains(where: {
        switch $0.kind {
        case .jetton, .jettonBurn, .emulatedJetton: return true
        default: return false
        }
    })
    var items: [String] = []
    for asset in assets {
        switch asset.kind {
        case let .nft(item), let .emulatedNft(item):
            items.append(item)
        default:
            break
        }
    }
    if !needsJettons && items.isEmpty {
        return .single(AlkuGramTransferAssetNames())
    }
    var requests: [Signal<(String, [String: Any]?), NoError>] = []
    if needsJettons, let escaped = walletAddress.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
        requests.append(alkuGramTonapiJson("https://tonapi.io/v2/accounts/\(escaped)/jettons") |> map { ("jettons", $0) })
    }
    for item in Set(items) {
        if let escaped = item.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            requests.append(alkuGramTonapiJson("https://tonapi.io/v2/nfts/\(escaped)") |> map { (item, $0) })
        }
    }
    return combineLatest(requests)
    |> map { answers -> AlkuGramTransferAssetNames in
        var names = AlkuGramTransferAssetNames()
        for (key, json) in answers {
            guard let json else {
                continue
            }
            if key == "jettons" {
                for balance in json["balances"] as? [[String: Any]] ?? [] {
                    guard let jetton = balance["jetton"] as? [String: Any] else {
                        continue
                    }
                    let entry = AlkuGramTransferAssetNames.Jetton(
                        symbol: jetton["symbol"] as? String ?? "?",
                        decimals: jetton["decimals"] as? Int ?? 9,
                        isVerified: (jetton["verification"] as? String) == "whitelist"
                    )
                    if let master = (jetton["address"] as? String).flatMap(alkuGramRawAddress) {
                        names.jettons[master] = entry
                    }
                    if let wallet = ((balance["wallet_address"] as? [String: Any])?["address"] as? String).flatMap(alkuGramRawAddress) {
                        names.jettons[wallet] = entry
                    }
                }
            } else if let raw = alkuGramRawAddress(key) {
                let metadata = json["metadata"] as? [String: Any]
                let collection = (json["collection"] as? [String: Any])?["name"] as? String
                if let name = metadata?["name"] as? String, !name.isEmpty {
                    names.nfts[raw] = collection.map { "\(name) · \($0)" } ?? name
                } else if let collection {
                    names.nfts[raw] = collection
                }
            }
        }
        return names
    }
}

private func alkuGramTonapiJson(_ urlString: String) -> Signal<[String: Any]?, NoError> {
    return Signal { subscriber in
        guard let url = URL(string: urlString) else {
            subscriber.putNext(nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10.0
        let task = URLSession.shared.dataTask(with: request, completionHandler: { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            subscriber.putNext(json)
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}
