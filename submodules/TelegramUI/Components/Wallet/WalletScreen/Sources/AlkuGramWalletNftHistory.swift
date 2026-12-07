import Foundation
import SwiftSignalKit
import TelegramCore
import WalletContext

/// AlkuGram: one NFT transfer of the wallet as tonapi.io lists it. Telegram's own history only carries the
/// collectibles it knows (usernames, numbers, gifts); these fill in every other NFT.
struct AlkuGramNftTransfer: Equatable {
    let transactionHash: String
    let logicalTime: Int64
    let timestamp: Int32
    let incoming: Bool
    /// Raw form ("0:…") of the other side.
    let counterpartyAddress: String
    /// A name tonapi.io has for the other side ("8007.ton"), if any.
    let counterpartyName: String?
    let nft: AlkuGramTonapiNft
}

let alkuGramNftTransactionIdPrefix = "alkugram-nft-"

func alkuGramWalletNftHistory(address: String) -> Signal<[AlkuGramNftTransfer], NoError> {
    return Signal { subscriber in
        guard let escaped = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "https://tonapi.io/v2/accounts/\(escaped)/nfts/history?limit=100") else {
            subscriber.putNext([])
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let ownAddress = alkuGramRawTonAddress(address)
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            var result: [AlkuGramNftTransfer] = []
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let operations = json["operations"] as? [[String: Any]] {
                for operation in operations {
                    guard let hash = operation["transaction_hash"] as? String, let item = operation["item"] as? [String: Any], let nft = alkuGramParseTonapiNft(item) else {
                        continue
                    }
                    let source = operation["source"] as? [String: Any]
                    let destination = operation["destination"] as? [String: Any]
                    let sourceAddress = (source?["address"] as? String)?.lowercased()
                    let destinationAddress = (destination?["address"] as? String)?.lowercased()
                    let incoming: Bool
                    let counterparty: [String: Any]?
                    if destinationAddress == ownAddress, sourceAddress != ownAddress {
                        incoming = true
                        counterparty = source
                    } else if sourceAddress == ownAddress, destinationAddress != nil {
                        incoming = false
                        counterparty = destination
                    } else {
                        continue
                    }
                    // A mint has no sender: the collection stands in for it.
                    let counterpartyAddress = (counterparty?["address"] as? String)?.lowercased() ?? nft.collectionAddress ?? ""
                    var counterpartyName = counterparty?["name"] as? String
                    if counterparty == nil, !nft.collectionName.isEmpty {
                        counterpartyName = nft.collectionName
                    }
                    result.append(AlkuGramNftTransfer(
                        transactionHash: hash,
                        logicalTime: (operation["lt"] as? NSNumber)?.int64Value ?? 0,
                        timestamp: Int32(clamping: (operation["utime"] as? NSNumber)?.int64Value ?? 0),
                        incoming: incoming,
                        counterpartyAddress: counterpartyAddress,
                        counterpartyName: counterpartyName,
                        nft: nft
                    ))
                }
            }
            subscriber.putNext(result)
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

/// The user-friendly form (non-bounceable, mainnet) of a raw "workchain:hex" address; other input comes back as is.
func alkuGramFriendlyTonAddress(_ raw: String) -> String {
    let parts = raw.split(separator: ":")
    guard parts.count == 2, let workchain = Int8(parts[0]), parts[1].count == 64 else {
        return raw
    }
    var bytes: [UInt8] = [0x51, UInt8(bitPattern: workchain)]
    var index = parts[1].startIndex
    while index < parts[1].endIndex {
        let next = parts[1].index(index, offsetBy: 2)
        guard let byte = UInt8(parts[1][index ..< next], radix: 16) else {
            return raw
        }
        bytes.append(byte)
        index = next
    }
    // CRC16-XMODEM over the 34 bytes, big-endian.
    var crc: UInt16 = 0
    for byte in bytes {
        crc ^= UInt16(byte) << 8
        for _ in 0 ..< 8 {
            crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1
        }
    }
    bytes.append(UInt8(crc >> 8))
    bytes.append(UInt8(crc & 0xff))
    return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
}

/// The history row for a tonapi.io NFT transfer: the same collectible row Telegram's own transfers get.
func alkuGramNftTransaction(_ transfer: AlkuGramNftTransfer, ownerAddress: String) -> WalletContext.Transaction {
    let collectible = alkuGramCollectible(transfer.nft, ownerAddress: ownerAddress)
    var domain: String?
    if let name = transfer.counterpartyName, !name.isEmpty {
        domain = name
    }
    return WalletContext.Transaction(
        id: "\(alkuGramNftTransactionIdPrefix)\(transfer.transactionHash)-\(transfer.nft.rawAddress)",
        transactionHash: transfer.transactionHash,
        logicalTime: "\(transfer.logicalTime)",
        timestamp: transfer.timestamp,
        direction: transfer.incoming ? .incoming : .outgoing,
        amount: 0,
        fee: 0,
        peer: .address(alkuGramFriendlyTonAddress(transfer.counterpartyAddress), domain: domain),
        comment: nil,
        collectible: WalletContext.Transaction.CollectibleTransfer(
            address: collectible.address,
            name: collectible.name,
            image: collectible.nft?.image,
            thumbnail: collectible.nft?.imageSmall,
            collectionName: collectible.collectionName,
            collectionUrl: collectible.collectionUrl,
            kind: WalletContext.Transaction.CollectibleTransfer.Kind(rawValue: collectible.kind.rawValue) ?? .other,
            nft: collectible.nft
        )
    )
}

/// Telegram's history with the NFT transfers it leaves out. A transfer Telegram already lists (the same NFT within
/// a few minutes) is not repeated, and while older pages are still to load, nothing older than the loaded part is
/// added, so the list stays in order.
func alkuGramMergeNftHistory(transactions: [WalletContext.Transaction], transfers: [AlkuGramNftTransfer], ownerAddress: String, canLoadMore: Bool) -> [WalletContext.Transaction] {
    if transfers.isEmpty {
        return transactions
    }
    var known: [String: [Int32]] = [:]
    for transaction in transactions {
        if let collectible = transaction.collectible {
            known[alkuGramRawTonAddress(collectible.address), default: []].append(transaction.timestamp)
        }
    }
    let oldestLoaded = transactions.map(\.timestamp).min()
    var extra: [WalletContext.Transaction] = []
    for transfer in transfers {
        if let timestamps = known[transfer.nft.rawAddress], timestamps.contains(where: { abs(Int64($0) - Int64(transfer.timestamp)) < 600 }) {
            continue
        }
        if canLoadMore, let oldestLoaded, transfer.timestamp < oldestLoaded {
            continue
        }
        extra.append(alkuGramNftTransaction(transfer, ownerAddress: ownerAddress))
    }
    if extra.isEmpty {
        return transactions
    }
    extra.sort(by: { $0.timestamp > $1.timestamp })
    var result: [WalletContext.Transaction] = []
    var extraIndex = 0
    for transaction in transactions {
        // Pending transfers stay on top, where Telegram puts them.
        if transaction.status != .pending {
            while extraIndex < extra.count, extra[extraIndex].timestamp > transaction.timestamp {
                result.append(extra[extraIndex])
                extraIndex += 1
            }
        }
        result.append(transaction)
    }
    result.append(contentsOf: extra[extraIndex...])
    return result
}
