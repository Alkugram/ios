import Foundation
import TelegramPresentationData
import TelegramStringFormatting

/// A profit is small: two decimals from 0.01 on, below that as many as it needs, so that it does not show as 0.
public func walletStakingProfitText(_ amount: Int64, isSigned: Bool, dateTimeFormat: PresentationDateTimeFormat) -> String {
    let magnitude = Int64(clamping: amount.magnitude)
    let text = formatTonAmountText(magnitude, dateTimeFormat: dateTimeFormat, maxDecimalPositions: magnitude >= 10_000_000 ? 2 : nil)
    if amount < 0 {
        return "−" + text
    }
    return isSigned && amount > 0 ? "+" + text : text
}

public extension WalletCardComponent.Staking {
    /// nil while nothing is staked.
    init?(staked: Int64?, monthlyProfit: Int64?, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat) {
        guard let staked, staked > 0 else {
            return nil
        }
        self.init(
            stakedText: strings.Wallet_Staking_StakedAmount(formatTonAmountText(staked, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2)).string,
            profitText: monthlyProfit.flatMap { $0 > 0 ? strings.Wallet_Staking_CardPerMonth(walletStakingProfitText($0, isSigned: true, dateTimeFormat: dateTimeFormat)).string : nil }
        )
    }
}
