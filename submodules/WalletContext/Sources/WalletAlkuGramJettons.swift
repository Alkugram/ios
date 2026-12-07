import Foundation
import SwiftSignalKit
import TelegramCore
import WalletEngineFFI

// AlkuGram: sending jettons (USDT and other TEP-74 tokens).
//
// A jetton transfer is an ordinary internal message from the wallet to the sender's own jetton
// wallet contract, carrying a TEP-74 `transfer` body. The engine signs and sends any caller-built
// body (`SendMessageBody.rawPayload`), so the transfer goes through the same prepare, authorize and
// submit pipeline as a Gram transfer; only the body is built here.

/// The Gram attached to a jetton transfer to pay for the jetton wallets' gas. What is not spent
/// comes back to the sender through the response destination.
public let alkuGramJettonTransferAttachedNanograms: Int64 = 50_000_000

@available(macOS 10.15, *)
public extension WalletContext {
    /// Prepares a transfer of `amount` base units of a jetton, held by the jetton wallet
    /// `jettonWalletAddress`, to the owner `address`.
    func alkuGramPrepareJettonTransfer(
        jettonWalletAddress: String,
        address: String,
        amount: String,
        comment: String?
    ) -> Signal<PreparedTransfer, WalletError> {
        self.signal(
            name: "preparing_transfer",
            discardResult: { [impl = self.impl] prepared in
                Task { await impl.discardPreparedTransfer(prepared) }
            }
        ) { impl, operationId in
            try await impl.alkuGramPrepareJettonTransfer(
                jettonWalletAddress: jettonWalletAddress,
                address: address,
                amount: amount,
                comment: comment,
                operationId: operationId
            )
        }
    }
}

@available(macOS 10.15, *)
extension WalletContextImpl {
    func alkuGramPrepareJettonTransfer(
        jettonWalletAddress: String,
        address: String,
        amount: String,
        comment: String?,
        operationId: UUID
    ) async throws -> WalletContext.PreparedTransfer {
        return try await self.performOperation(.preparingTransfer, operationId: operationId) {
            guard case let .wallet(info) = self.currentState.phase, info.canSign else {
                throw WalletContext.WalletError.unavailable
            }
            guard let recipient = WalletContext.transferAddress(from: address) else {
                throw WalletContext.WalletError.invalidAddress
            }
            guard let jettonAmount = alkuGramBigEndianBytes(decimal: amount), !jettonAmount.isEmpty else {
                throw WalletContext.WalletError.invalidAmount
            }
            let normalizedComment = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = try alkuGramJettonTransferBody(
                amount: jettonAmount,
                destination: recipient,
                responseDestination: info.address,
                comment: normalizedComment?.isEmpty == false ? normalizedComment : nil
            )
            // A jetton wallet is a contract: send bounceable so a failed transfer returns the Gram.
            let jettonWallet = try convertTonAddress(value: jettonWalletAddress, format: .userFriendly(bounceable: true, testnet: false))
            let destination = try WalletTransferDestination(jettonWallet)
            let attached = alkuGramJettonTransferAttachedNanograms
            let intent = SendIntent(
                expiration: .engineDefault,
                messages: [destination.message(amount: .exact(nanograms: String(attached)), body: .rawPayload(boc: body.base64EncodedString()))]
            )
            let preview = try await self.runtime.previewSend(intent: intent)
            try Task.checkCancellation()
            guard !preview.emulation.isIncomplete else { throw WalletContext.WalletError.previewIncomplete }
            guard let fee = Int64(preview.emulation.walletFeesNanograms) else { throw WalletContext.WalletError.previewFailed }
            if let balance = self.currentState.balance.currentValue, attached > balance || fee > balance - attached {
                let (required, overflow) = attached.addingReportingOverflow(fee)
                throw WalletContext.WalletError.insufficientBalance(required: overflow ? Int64.max : required)
            }
            let transfer = WalletContext.PreparedTransfer(
                id: UUID().uuidString.lowercased(),
                recipient: recipient,
                amount: attached,
                comment: normalizedComment?.isEmpty == false ? normalizedComment : nil,
                fee: fee,
                expiresAt: Int32(clamping: preview.validUntil)
            )
            self.preparedTransfers[transfer.id] = PreparedEngineTransferRecord(
                walletAddress: info.address,
                transfer: transfer,
                request: .send(intent),
                allowsGasless: false
            )
            self.removeExpiredPreparedTransfers()
            return transfer
        }
    }
}

/// The TEP-74 `transfer` message body as a BOC:
/// `transfer#0f8a7ea5 query_id:uint64 amount:(VarUInteger 16) destination:MsgAddress
/// response_destination:MsgAddress custom_payload:(Maybe ^Cell) forward_ton_amount:(VarUInteger 16)
/// forward_payload:(Either Cell ^Cell)`.
func alkuGramJettonTransferBody(amount: [UInt8], destination: String, responseDestination: String, comment: String?) throws -> Data {
    guard amount.count <= 15 else {
        throw WalletContext.WalletError.invalidAmount
    }
    var root = AlkuGramCellBuilder()
    root.store(0x0f8a7ea5, bits: 32)
    root.store(UInt64(Date().timeIntervalSince1970 * 1000), bits: 64)
    root.storeVarUInteger16(amount)
    try root.storeAddress(destination)
    try root.storeAddress(responseDestination)
    root.store(0, bits: 1)
    // One nanogram forwarded makes the recipient's jetton wallet notify the recipient, which is
    // how the comment reaches them.
    root.storeVarUInteger16([1])
    if let comment {
        root.store(1, bits: 1)
        root.refs.append(alkuGramCommentCell(comment))
    } else {
        root.store(0, bits: 1)
    }
    return root.boc()
}

/// A text comment: a zero opcode followed by the UTF-8 text as snake data.
private func alkuGramCommentCell(_ text: String) -> AlkuGramCellBuilder {
    var bytes = Array(text.utf8)
    var cell = AlkuGramCellBuilder()
    cell.store(0, bits: 32)
    let first = min(bytes.count, 123)
    cell.store(bytes: Array(bytes[0 ..< first]))
    bytes.removeFirst(first)
    var chunks: [[UInt8]] = []
    while !bytes.isEmpty {
        let count = min(bytes.count, 127)
        chunks.append(Array(bytes[0 ..< count]))
        bytes.removeFirst(count)
    }
    var tail: AlkuGramCellBuilder?
    for chunk in chunks.reversed() {
        var next = AlkuGramCellBuilder()
        next.store(bytes: chunk)
        if let tail {
            next.refs.append(tail)
        }
        tail = next
    }
    if let tail {
        cell.refs.append(tail)
    }
    return cell
}

/// A decimal integer string as minimal big-endian bytes (empty for zero, nil when not a number).
func alkuGramBigEndianBytes(decimal: String) -> [UInt8]? {
    let digits = decimal.trimmingCharacters(in: .whitespaces)
    guard !digits.isEmpty, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
        return nil
    }
    var result: [UInt8] = []
    for digit in digits {
        var carry = Int(digit.asciiValue! - 48)
        for index in stride(from: result.count - 1, through: 0, by: -1) {
            let value = Int(result[index]) * 10 + carry
            result[index] = UInt8(value & 0xff)
            carry = value >> 8
        }
        while carry > 0 {
            result.insert(UInt8(carry & 0xff), at: 0)
            carry >>= 8
        }
    }
    while result.first == 0 {
        result.removeFirst()
    }
    return result
}

struct AlkuGramCellBuilder {
    private(set) var bits: [Bool] = []
    var refs: [AlkuGramCellBuilder] = []

    mutating func store(_ value: UInt64, bits count: Int) {
        for index in stride(from: count - 1, through: 0, by: -1) {
            self.bits.append((value >> UInt64(index)) & 1 == 1)
        }
    }

    mutating func store(bytes: [UInt8]) {
        for byte in bytes {
            self.store(UInt64(byte), bits: 8)
        }
    }

    mutating func storeVarUInteger16(_ bytes: [UInt8]) {
        self.store(UInt64(bytes.count), bits: 4)
        self.store(bytes: bytes)
    }

    /// `addr_std$10 anycast:(Maybe Anycast) workchain_id:int8 address:bits256`.
    mutating func storeAddress(_ address: String) throws {
        let raw = try convertTonAddress(value: address, format: .raw)
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let workchain = Int8(parts[0]), parts[1].count == 64 else {
            throw WalletContext.WalletError.invalidAddress
        }
        var hash: [UInt8] = []
        var index = parts[1].startIndex
        while index < parts[1].endIndex {
            let next = parts[1].index(index, offsetBy: 2)
            guard let byte = UInt8(parts[1][index ..< next], radix: 16) else {
                throw WalletContext.WalletError.invalidAddress
            }
            hash.append(byte)
            index = next
        }
        self.store(0b10, bits: 2)
        self.store(0, bits: 1)
        self.store(UInt64(UInt8(bitPattern: workchain)), bits: 8)
        self.store(bytes: hash)
    }

    /// A single-root bag of cells without index or checksum.
    func boc() -> Data {
        var order: [AlkuGramCellBuilder] = []
        var refIndices: [[Int]] = []
        func visit(_ cell: AlkuGramCellBuilder) -> Int {
            let index = order.count
            order.append(cell)
            refIndices.append([])
            var children: [Int] = []
            for ref in cell.refs {
                children.append(visit(ref))
            }
            refIndices[index] = children
            return index
        }
        _ = visit(self)

        var serializedCells: [[UInt8]] = []
        for (index, cell) in order.enumerated() {
            let bitCount = cell.bits.count
            var bytes = [UInt8](repeating: 0, count: (bitCount + 7) / 8)
            for (bit, isSet) in cell.bits.enumerated() where isSet {
                bytes[bit / 8] |= UInt8(0x80 >> (bit % 8))
            }
            if bitCount % 8 != 0 {
                bytes[bitCount / 8] |= UInt8(0x80 >> (bitCount % 8))
            }
            var serialized: [UInt8] = [UInt8(cell.refs.count), UInt8(bitCount / 8 + (bitCount + 7) / 8)]
            serialized.append(contentsOf: bytes)
            serialized.append(contentsOf: refIndices[index].map { UInt8($0) })
            serializedCells.append(serialized)
        }
        let totalSize = serializedCells.reduce(0) { $0 + $1.count }
        let offsetBytes = totalSize <= 0xff ? 1 : (totalSize <= 0xffff ? 2 : 3)

        var data = Data([0xb5, 0xee, 0x9c, 0x72])
        data.append(1)
        data.append(UInt8(offsetBytes))
        data.append(UInt8(order.count))
        data.append(1)
        data.append(0)
        for shift in stride(from: offsetBytes - 1, through: 0, by: -1) {
            data.append(UInt8((totalSize >> (shift * 8)) & 0xff))
        }
        data.append(0)
        for serialized in serializedCells {
            data.append(contentsOf: serialized)
        }
        return data
    }
}
