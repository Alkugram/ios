import Foundation
import TelegramCore
import WalletContext

/// AlkuGram: an NFT that only tonapi.io lists, shaped as Telegram's own collectible so it opens the official
/// collectible screen (preview, attributes, Transfer) instead of the explorer. Its images are plain URLs; an
/// `accessHash` of 0 tells `WalletCollectibleImageComponent` to fetch them over HTTP.
func alkuGramCollectible(_ nft: AlkuGramTonapiNft, ownerAddress: String) -> WalletContext.Collectible {
    func file(_ url: String?) -> WalletNftFile? {
        guard let url, url.hasPrefix("https://") || url.hasPrefix("http://") else {
            return nil
        }
        return WalletNftFile(url: url, accessHash: 0, size: 0, mimeType: "image/jpeg")
    }
    let small = file(nft.imageUrl)
    let large = file(nft.artUrl) ?? small
    let kind: WalletContext.Collectible.Kind
    switch nft.kind {
    case .username:
        kind = .username
    case .anonymousNumber:
        kind = .anonymousNumber
    case .gift, .nft:
        // A gift NFT here has no slug, which the gift layout of the screen needs.
        kind = .other
    }
    let attributes = nft.attributes.sorted(by: { $0.key < $1.key }).map { WalletNftAttribute(traitType: $0.key, value: $0.value) }
    let item = WalletNftItem(
        collectionAddress: nft.collectionAddress,
        address: nft.address,
        ownerAddress: ownerAddress,
        index: "0",
        name: nft.name,
        description: nil,
        image: large,
        imageSmall: small,
        contentUrl: nil,
        lottie: nil,
        attributes: attributes.isEmpty ? nil : attributes,
        extra: nil
    )
    return WalletContext.Collectible(
        address: nft.address,
        name: nft.name,
        subtitle: nft.collectionName.isEmpty ? "NFT" : nft.collectionName,
        kind: kind,
        description: nil,
        collectionName: nft.collectionName.isEmpty ? nil : nft.collectionName,
        collectionUrl: nft.collectionAddress.map { "https://getgems.io/collection/\($0)" },
        attributes: nft.attributes,
        giftSlug: nil,
        nft: item
    )
}

func alkuGramShortAddress(_ address: String) -> String {
    return address.count > 12 ? "\(address.prefix(6))…\(address.suffix(6))" : address
}
