import Foundation
import TelegramCore

/// AlkuGram: how a sale venue reads in the profile, the gift list and a collectible's info sheet.
public extension AlkuGramNftSaleVenue {
    /// A short label for a gift's ribbon.
    var alkuShortTitle: String {
        switch self {
        case .getgems, .getgemsAuction:
            return "GetGems"
        case .fragmentSale, .fragmentAuction:
            return "Fragment"
        case .marketplace:
            return alkuL("маркет", "market", "市场", "السوق")
        }
    }

    /// Where and how it is sold, e.g. "на продаже на GetGems".
    var alkuTitle: String {
        switch self {
        case .getgems:
            return alkuL("на продаже на GetGems", "for sale on GetGems", "在 GetGems 出售", "معروض للبيع على GetGems")
        case .getgemsAuction:
            return alkuL("на аукционе GetGems", "at auction on GetGems", "在 GetGems 拍卖", "في مزاد على GetGems")
        case .fragmentSale:
            return alkuL("на продаже на Fragment", "for sale on Fragment", "在 Fragment 出售", "معروض للبيع على Fragment")
        case .fragmentAuction:
            return alkuL("на аукционе Fragment", "at auction on Fragment", "在 Fragment 拍卖", "في مزاد على Fragment")
        case .marketplace:
            return alkuL("на продаже на маркетплейсе", "for sale on a marketplace", "在市场出售", "معروض للبيع في سوق")
        }
    }

    /// A sentence for the collectible's info sheet.
    var alkuNote: String {
        switch self {
        case .getgems:
            return alkuL("🏷 На продаже на GetGems: лежит на контракте продажи, это не аренда", "🏷 For sale on GetGems: held by a sale contract, not a rental", "🏷 在 GetGems 出售中：由售卖合约持有，非租用", "🏷 معروض للبيع على GetGems: محفوظ في عقد البيع، وليس تأجيرًا")
        case .getgemsAuction:
            return alkuL("🏷 На аукционе GetGems: лежит на контракте аукциона, это не аренда", "🏷 At auction on GetGems: held by an auction contract, not a rental", "🏷 在 GetGems 拍卖中：由拍卖合约持有，非租用", "🏷 في مزاد على GetGems: محفوظ في عقد المزاد، وليس تأجيرًا")
        case .fragmentSale:
            return alkuL("🏷 На продаже на Fragment по фиксированной цене, это не аренда", "🏷 For sale on Fragment at a fixed price, not a rental", "🏷 在 Fragment 以固定价格出售，非租用", "🏷 معروض للبيع على Fragment بسعر ثابت، وليس تأجيرًا")
        case .fragmentAuction:
            return alkuL("🏷 На аукционе Fragment, это не аренда", "🏷 At auction on Fragment, not a rental", "🏷 在 Fragment 拍卖，非租用", "🏷 في المزاد على Fragment، ليس إيجارًا")
        case .marketplace:
            return alkuL("🏷 На продаже: лежит на контракте продажи маркетплейса, это не аренда", "🏷 For sale: held by a marketplace's sale contract, not a rental", "🏷 出售中：由市场售卖合约持有，非租用", "🏷 للبيع: محفوظ في عقد بيع السوق، وليس تأجيرًا")
        }
    }
}

/// AlkuGram: the info-sheet sentence for an NFT on its Marketapp listing contract, offered there but not rented out
/// right now.
public func alkuGramMarketappListingNote() -> String {
    return alkuL("🏷 Выставлен на Marketapp: лежит на контракте-витрине, сейчас никому не сдан", "🏷 Listed on Marketapp: held by its listing contract, not rented out right now", "🏷 已在 Marketapp 上架：由挂牌合约持有，目前未出租", "🏷 معروض على Marketapp: محفوظ في عقد العرض، غير مؤجر حاليًا")
}
