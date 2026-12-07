import Foundation
import UIKit
import Display
import AppBundle
import ComponentFlow
import SwiftSignalKit
import TelegramPresentationData
import MultilineTextComponent

/// AlkuGram: a token balance of the wallet other than GRAM (USDT and other jettons), read from tonapi.io.
struct AlkuGramJettonBalance: Equatable {
    let address: String
    let symbol: String
    let name: String
    let balance: String
    let usdValue: Double?
    let imageUrl: String?
    /// The wallet's own jetton wallet contract for this token, which a transfer is sent to.
    let walletAddress: String?
    let decimals: Int
    /// The balance in base units, as a decimal integer string.
    let rawBalance: String
}

func alkuGramWalletJettons(address: String) -> Signal<[AlkuGramJettonBalance], NoError> {
    return Signal { subscriber in
        guard let escaped = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "https://tonapi.io/v2/accounts/\(escaped)/jettons?currencies=usd") else {
            subscriber.putNext([])
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            var result: [AlkuGramJettonBalance] = []
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let balances = json["balances"] as? [[String: Any]] {
                for item in balances {
                    guard let jetton = item["jetton"] as? [String: Any], let rawBalance = item["balance"] as? String else {
                        continue
                    }
                    if (jetton["verification"] as? String) == "blacklist" {
                        continue
                    }
                    let decimals = jetton["decimals"] as? Int ?? 9
                    let amount = (Double(rawBalance) ?? 0.0) / pow(10.0, Double(decimals))
                    if amount <= 0.0 {
                        continue
                    }
                    var usdValue: Double?
                    if let price = item["price"] as? [String: Any], let prices = price["prices"] as? [String: Any], let usd = prices["USD"] as? Double {
                        usdValue = usd * amount
                    }
                    result.append(AlkuGramJettonBalance(
                        address: jetton["address"] as? String ?? "",
                        symbol: jetton["symbol"] as? String ?? "?",
                        name: jetton["name"] as? String ?? "",
                        balance: alkuGramFormatTokenAmount(amount),
                        usdValue: usdValue,
                        imageUrl: jetton["image"] as? String,
                        walletAddress: (item["wallet_address"] as? [String: Any])?["address"] as? String,
                        decimals: decimals,
                        rawBalance: rawBalance
                    ))
                }
            }
            result.sort { ($0.usdValue ?? 0.0) > ($1.usdValue ?? 0.0) }
            subscriber.putNext(result)
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

/// Up to 5 significant digits, like the GRAM amounts.
func alkuGramFormatTokenAmount(_ value: Double) -> String {
    let integerDigits = value >= 1.0 ? Int(log10(value)) + 1 : 0
    var decimals = max(0, 5 - integerDigits)
    if value > 0.0 && value < 1.0 {
        decimals = min(9, Int(-floor(log10(value))) - 1 + 5)
    }
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = decimals
    formatter.groupingSeparator = " "
    formatter.decimalSeparator = "."
    return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
}

private let alkuGramAssetImageCache = NSCache<NSString, UIImage>()

/// One row of the Assets tab: token icon, name, amount and its value.
final class AlkuGramAssetItemComponent: Component {
    let theme: PresentationTheme
    let icon: UIImage?
    let iconUrl: String?
    let title: String
    let subtitle: String
    let value: String
    let valueSubtitle: String?
    let iconCornerRadius: CGFloat

    init(theme: PresentationTheme, icon: UIImage?, iconUrl: String?, title: String, subtitle: String, value: String, valueSubtitle: String?, iconCornerRadius: CGFloat = 20.0) {
        self.iconCornerRadius = iconCornerRadius
        self.theme = theme
        self.icon = icon
        self.iconUrl = iconUrl
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.valueSubtitle = valueSubtitle
    }

    static func ==(lhs: AlkuGramAssetItemComponent, rhs: AlkuGramAssetItemComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.icon === rhs.icon && lhs.iconUrl == rhs.iconUrl && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.value == rhs.value && lhs.valueSubtitle == rhs.valueSubtitle && lhs.iconCornerRadius == rhs.iconCornerRadius
    }

    final class View: UIView {
        private let iconView = UIImageView()
        private let titleLabel = UILabel()
        private let subtitleLabel = UILabel()
        private let valueLabel = UILabel()
        private let valueSubtitleLabel = UILabel()
        private var iconTask: URLSessionDataTask?
        private var iconUrl: String?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.iconView.contentMode = .scaleAspectFill
            self.iconView.clipsToBounds = true
            self.iconView.layer.cornerRadius = 20.0
            for view in [self.iconView, self.titleLabel, self.subtitleLabel, self.valueLabel, self.valueSubtitleLabel] as [UIView] {
                self.addSubview(view)
            }
            self.titleLabel.font = Font.semibold(17.0)
            self.subtitleLabel.font = Font.regular(14.0)
            self.valueLabel.font = Font.semibold(17.0)
            self.valueLabel.textAlignment = .right
            self.valueSubtitleLabel.font = Font.regular(14.0)
            self.valueSubtitleLabel.textAlignment = .right
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(component: AlkuGramAssetItemComponent, availableSize: CGSize) -> CGSize {
            let theme = component.theme
            self.titleLabel.text = component.title
            self.titleLabel.textColor = theme.list.itemPrimaryTextColor
            self.subtitleLabel.text = component.subtitle
            self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
            self.valueLabel.text = component.value
            self.valueLabel.textColor = theme.list.itemPrimaryTextColor
            self.valueSubtitleLabel.text = component.valueSubtitle
            self.valueSubtitleLabel.textColor = theme.list.itemSecondaryTextColor
            self.iconView.backgroundColor = theme.list.mediaPlaceholderColor
            self.iconView.layer.cornerRadius = component.iconCornerRadius

            if let icon = component.icon {
                self.iconView.image = icon
                self.iconView.backgroundColor = .clear
            } else if let iconUrl = component.iconUrl, iconUrl != self.iconUrl {
                self.iconUrl = iconUrl
                self.iconTask?.cancel()
                if let cached = alkuGramAssetImageCache.object(forKey: iconUrl as NSString) {
                    self.iconView.image = cached
                } else if let url = URL(string: iconUrl) {
                    self.iconView.image = nil
                    let task = URLSession.shared.dataTask(with: url, completionHandler: { [weak self] data, _, _ in
                        guard let data, let image = UIImage(data: data) else {
                            return
                        }
                        alkuGramAssetImageCache.setObject(image, forKey: iconUrl as NSString)
                        DispatchQueue.main.async {
                            guard let self, self.iconUrl == iconUrl else {
                                return
                            }
                            self.iconView.image = image
                        }
                    })
                    self.iconTask = task
                    task.resume()
                }
            }

            let height: CGFloat = 40.0
            let iconFrame = CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0)
            self.iconView.frame = iconFrame
            let valueWidth = min(availableSize.width * 0.45, max(self.valueLabel.sizeThatFits(CGSize(width: 1000.0, height: 22.0)).width, self.valueSubtitleLabel.sizeThatFits(CGSize(width: 1000.0, height: 18.0)).width))
            self.valueLabel.frame = CGRect(x: availableSize.width - valueWidth, y: component.valueSubtitle == nil ? 9.0 : -1.0, width: valueWidth, height: 22.0)
            self.valueSubtitleLabel.frame = CGRect(x: availableSize.width - valueWidth, y: 21.0, width: valueWidth, height: 18.0)
            let textX = iconFrame.maxX + 12.0
            let textWidth = max(0.0, availableSize.width - textX - valueWidth - 8.0)
            self.titleLabel.frame = CGRect(x: textX, y: -1.0, width: textWidth, height: 22.0)
            self.subtitleLabel.frame = CGRect(x: textX, y: 21.0, width: textWidth, height: 18.0)
            return CGSize(width: availableSize.width, height: height)
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}


/// How an indexed item is shown. Gifts, usernames and anonymous numbers are NFTs on chain;
/// the kind is the same split Telegram uses (collection address and fragment URL), applied to every indexed item.
enum AlkuGramIndexedCollectibleKind: Equatable {
    case username
    case anonymousNumber
    case gift
    case nft
}

/// AlkuGram: an NFT of the wallet as tonapi.io sees it — used for the NFTs Telegram's own list leaves out.
struct AlkuGramTonapiNft: Equatable {
    let address: String
    let rawAddress: String
    let name: String
    let collectionName: String
    let collectionAddress: String?
    let imageUrl: String?
    /// The full-size image (for a card skin), as opposed to the small preview above.
    let artUrl: String?
    let attributes: [String: String]
    let kind: AlkuGramIndexedCollectibleKind
}

private let alkuGramTelegramUsernamesCollection = "0:80d78a35f955a14b679faa887ff4cd5bfc0f43b4a4eea2a7e6927f3701b273c2"
private let alkuGramTelegramAnonymousNumbersCollection = "0:0e41dc1dc3c9067ed24248580e12b3359818d83dee0304fabcf80845eafafdb2"

private func alkuGramIndexedKind(collectionAddress: String?, collectionName: String, name: String, metadata: [String: Any]?) -> AlkuGramIndexedCollectibleKind {
    let address = collectionAddress?.lowercased()
    if address == alkuGramTelegramUsernamesCollection {
        return .username
    }
    if address == alkuGramTelegramAnonymousNumbersCollection {
        return .anonymousNumber
    }
    var texts = [collectionName, name]
    if let metadata {
        for key in ["description", "uri", "external_url", "external_link", "content_uri"] {
            if let value = metadata[key] as? String {
                texts.append(value)
            }
        }
    }
    let blob = texts.joined(separator: " ").lowercased()
    if blob.contains("/username/") || blob.contains("username") {
        return .username
    }
    if blob.contains("/number/") || blob.contains("anonymous number") || blob.contains("аноним") {
        return .anonymousNumber
    }
    if blob.contains("/gift/") || blob.contains("t.me/nft/") || blob.contains("подарок") {
        return .gift
    }
    return .nft
}

func alkuGramIndexedSubtitle(_ nft: AlkuGramTonapiNft) -> String {
    let russian = Locale.preferredLanguages.first?.hasPrefix("ru") == true
    switch nft.kind {
    case .username:
        return russian ? "Юзернейм" : "Username"
    case .anonymousNumber:
        return russian ? "Анонимный номер" : "Anonymous Number"
    case .gift:
        return nft.collectionName.isEmpty ? (russian ? "Подарок" : "Gift") : nft.collectionName
    case .nft:
        return nft.collectionName.isEmpty ? "NFT" : nft.collectionName
    }
}

/// "EQ…"/"UQ…" user-friendly form to raw "0:hex" (raw input is returned lowercased as is).
func alkuGramRawTonAddress(_ address: String) -> String {
    if address.contains(":") {
        return address.lowercased()
    }
    var base64 = address.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 {
        base64.append("=")
    }
    guard let data = Data(base64Encoded: base64), data.count == 36 else {
        return address
    }
    let workchain = Int8(bitPattern: data[1])
    let hash = data[2 ..< 34].map { String(format: "%02x", $0) }.joined()
    return "\(workchain):\(hash)"
}

/// One `nft_items` entry of tonapi.io, or nil for a blacklisted or malformed one.
func alkuGramParseTonapiNft(_ item: [String: Any]) -> AlkuGramTonapiNft? {
    guard let rawAddress = item["address"] as? String else {
        return nil
    }
    if (item["trust"] as? String) == "blacklist" {
        return nil
    }
    let metadata = item["metadata"] as? [String: Any]
    let collection = item["collection"] as? [String: Any]
    var imageUrl: String?
    if let previews = item["previews"] as? [[String: Any]] {
        imageUrl = (previews.first(where: { ($0["resolution"] as? String) == "500x500" }) ?? previews.first(where: { ($0["resolution"] as? String) == "100x100" }) ?? previews.first)?["url"] as? String
    }
    if imageUrl == nil {
        imageUrl = metadata?["image"] as? String
    }
    var name = metadata?["name"] as? String ?? ""
    if name.isEmpty, let dns = item["dns"] as? String {
        name = dns
    }
    if name.isEmpty {
        name = "NFT"
    }
    var attributes: [String: String] = [:]
    if let items = metadata?["attributes"] as? [[String: Any]] {
        for attribute in items {
            if let key = attribute["trait_type"] as? String {
                attributes[key] = attribute["value"].map { "\($0)" } ?? ""
            }
        }
    }
    var artUrl = metadata?["image"] as? String
    if let previews = item["previews"] as? [[String: Any]], let largest = previews.first(where: { ($0["resolution"] as? String) == "1500x1500" })?["url"] as? String {
        artUrl = largest
    }
    let collectionName = collection?["name"] as? String ?? ""
    let collectionAddress = (collection?["address"] as? String)?.lowercased()
    return AlkuGramTonapiNft(
        address: rawAddress,
        rawAddress: rawAddress.lowercased(),
        name: name,
        collectionName: collectionName,
        collectionAddress: collectionAddress,
        imageUrl: imageUrl,
        artUrl: artUrl ?? imageUrl,
        attributes: attributes,
        kind: alkuGramIndexedKind(collectionAddress: collectionAddress, collectionName: collectionName, name: name, metadata: metadata)
    )
}

func alkuGramWalletTonapiNfts(address: String) -> Signal<[AlkuGramTonapiNft], NoError> {
    return Signal { subscriber in
        guard let escaped = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "https://tonapi.io/v2/accounts/\(escaped)/nfts?limit=1000&offset=0&indirect_ownership=false") else {
            subscriber.putNext([])
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let task = URLSession.shared.dataTask(with: url, completionHandler: { data, _, _ in
            var result: [AlkuGramTonapiNft] = []
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let items = json["nft_items"] as? [[String: Any]] {
                for item in items {
                    if let nft = alkuGramParseTonapiNft(item) {
                        result.append(nft)
                    }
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

/// The GRAM row's icon: Telegram's Gram diamond on a soft blue disc.
let alkuGramGramDiamondIcon: UIImage? = generateImage(CGSize(width: 40.0, height: 40.0), rotatedContext: { size, context in
    context.clear(CGRect(origin: .zero, size: size))
    context.setFillColor(UIColor(rgb: 0x1c8cf5).withAlphaComponent(0.16).cgColor)
    context.fillEllipse(in: CGRect(origin: .zero, size: size))
    if let diamond = UIImage(bundleImageName: "Wallet/TopGram") {
        let side: CGFloat = 24.0
        UIGraphicsPushContext(context)
        diamond.draw(in: CGRect(x: (size.width - side) / 2.0, y: (size.height - side) / 2.0, width: side, height: side))
        UIGraphicsPopContext()
    }
})

/// A token amount typed by the user ("1.5", "1,5") in base units, or nil when it has more
/// fraction digits than the token has.
func alkuGramRawTokenAmount(_ text: String, decimals: Int) -> String? {
    let normalized = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count <= 2 else {
        return nil
    }
    let integer = String(parts[0])
    let fraction = parts.count == 2 ? String(parts[1]) : ""
    guard !(integer.isEmpty && fraction.isEmpty), fraction.count <= decimals,
          (integer + fraction).allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
        return nil
    }
    var raw = integer + fraction + String(repeating: "0", count: decimals - fraction.count)
    while raw.count > 1 && raw.first == "0" {
        raw.removeFirst()
    }
    return raw.isEmpty ? "0" : raw
}

/// A base-unit amount as a decimal token amount, without trailing zeros.
func alkuGramDecimalAmountText(raw: String, decimals: Int) -> String {
    var digits = raw
    if digits.count <= decimals {
        digits = String(repeating: "0", count: decimals - digits.count + 1) + digits
    }
    let integer = String(digits.prefix(digits.count - decimals))
    var fraction = String(digits.suffix(decimals))
    while fraction.last == "0" {
        fraction.removeLast()
    }
    return fraction.isEmpty ? integer : "\(integer).\(fraction)"
}

/// Compares two non-negative decimal integer strings without leading zeros.
func alkuGramCompareDecimalStrings(_ lhs: String, _ rhs: String) -> Int {
    if lhs.count != rhs.count {
        return lhs.count < rhs.count ? -1 : 1
    }
    return lhs == rhs ? 0 : (lhs < rhs ? -1 : 1)
}
