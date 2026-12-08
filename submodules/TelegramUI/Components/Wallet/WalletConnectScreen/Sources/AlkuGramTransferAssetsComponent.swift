import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import MultilineTextComponent
import WalletContext

// AlkuGram: the confirmation's list of everything the request moves besides its GRAM (`alkuGramTransferAssets`):
// jettons such as USDT, NFTs, burns, unknown contract calls and deployments. Shown under the GRAM card, red when an
// asset leaves the wallet, so a request cannot take tokens or NFTs behind a small GRAM amount.

final class AlkuGramTransferAssetsComponent: Component {
    let theme: PresentationTheme
    let assets: [AlkuGramTransferAsset]
    let walletAddress: String?

    init(theme: PresentationTheme, assets: [AlkuGramTransferAsset], walletAddress: String?) {
        self.theme = theme
        self.assets = assets
        self.walletAddress = walletAddress
    }

    static func ==(lhs: AlkuGramTransferAssetsComponent, rhs: AlkuGramTransferAssetsComponent) -> Bool {
        return lhs.theme === rhs.theme && lhs.assets == rhs.assets && lhs.walletAddress == rhs.walletAddress
    }

    final class View: UIView {
        private let background = UIView()
        private let text = ComponentView<Empty>()
        private var names = AlkuGramTransferAssetNames()
        private var namesKey: [AlkuGramTransferAsset]?
        private var namesDisposable: Disposable?
        private weak var state: EmptyComponentState?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.background.layer.cornerRadius = 16.0
            self.background.layer.cornerCurve = .continuous
            self.background.layer.borderWidth = 1.0
            self.addSubview(self.background)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.namesDisposable?.dispose()
        }

        func update(component: AlkuGramTransferAssetsComponent, availableSize: CGSize, state: EmptyComponentState, transition: ComponentTransition) -> CGSize {
            self.state = state
            if self.namesKey != component.assets {
                self.namesKey = component.assets
                self.names = AlkuGramTransferAssetNames()
                self.namesDisposable?.dispose()
                if let walletAddress = component.walletAddress {
                    self.namesDisposable = (alkuGramResolveTransferAssetNames(walletAddress: walletAddress, assets: component.assets)
                    |> deliverOnMainQueue).start(next: { [weak self] names in
                        guard let self, self.names != names else {
                            return
                        }
                        self.names = names
                        self.state?.updated(transition: .immediate)
                    })
                }
            }
            if component.assets.isEmpty {
                return CGSize(width: availableSize.width, height: 0.0)
            }
            let theme = component.theme
            let isDangerous = component.assets.contains(where: { $0.movesAsset })
            let warningColor = theme.list.itemDestructiveColor
            let primaryColor = theme.actionSheet.primaryTextColor
            let secondaryColor = theme.actionSheet.secondaryTextColor

            let string = NSMutableAttributedString()
            let title = isDangerous
                ? alkuL("⚠️ Помимо GRAM будет отправлено", "⚠️ Besides GRAM, this sends", "⚠️ 除 GRAM 外还将发送", "⚠️ إلى جانب GRAM، سيُرسل")
                : alkuL("Вызов контракта", "Contract call", "合约调用", "استدعاء العقد")
            string.append(NSAttributedString(string: title, font: Font.semibold(15.0), textColor: isDangerous ? warningColor : primaryColor))
            for asset in component.assets {
                string.append(NSAttributedString(string: "\n"))
                let (line, isAsset) = self.line(for: asset)
                string.append(NSAttributedString(string: line, font: isAsset ? Font.semibold(15.0) : Font.regular(15.0), textColor: isAsset ? primaryColor : secondaryColor))
                if let recipient = asset.recipient {
                    string.append(NSAttributedString(string: "\n" + alkuL("кому: ", "to: ", "收件人： ", "إلى: ") + recipient, font: Font.monospace(12.0), textColor: secondaryColor))
                }
            }
            if isDangerous {
                string.append(NSAttributedString(string: "\n" + alkuL("Подтверждайте, только если вы сами хотите это отправить.", "Confirm only if you mean to send all of it.", "仅在确实要全部发送时才确认。", "أكّد فقط إذا كنت تنوي إرسال الكل."), font: Font.regular(13.0), textColor: secondaryColor))
            }

            let insets = UIEdgeInsets(top: 12.0, left: 16.0, bottom: 12.0, right: 16.0)
            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(string),
                    maximumNumberOfLines: 0,
                    lineSpacing: 0.2
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - insets.left - insets.right), height: .greatestFiniteMagnitude)
            )
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.addSubview(textView)
                }
                textView.frame = CGRect(origin: CGPoint(x: insets.left, y: insets.top), size: textSize)
            }
            let size = CGSize(width: availableSize.width, height: textSize.height + insets.top + insets.bottom)
            self.background.backgroundColor = isDangerous ? warningColor.withAlphaComponent(0.08) : theme.list.itemBlocksBackgroundColor
            self.background.layer.borderColor = (isDangerous ? warningColor.withAlphaComponent(0.5) : UIColor.clear).cgColor
            transition.setFrame(view: self.background, frame: CGRect(origin: CGPoint(), size: size))
            return size
        }

        private func line(for asset: AlkuGramTransferAsset) -> (String, Bool) {
            switch asset.kind {
            case let .jetton(amount, jettonWallet):
                return (self.jettonText(amount: amount, jetton: self.names.jetton(jettonWallet), fallbackAddress: jettonWallet), true)
            case let .jettonBurn(amount, jettonWallet):
                return (alkuL("🔥 Сжечь ", "🔥 Burn ", "🔥 销毁 ", "🔥 حرق ") + self.jettonText(amount: amount, jetton: self.names.jetton(jettonWallet), fallbackAddress: jettonWallet), true)
            case let .emulatedJetton(amount, jettonMaster, jettonWallet):
                let jetton = self.names.jetton(jettonWallet) ?? self.names.jetton(jettonMaster)
                return (self.jettonText(amount: amount, jetton: jetton, fallbackAddress: jettonMaster ?? jettonWallet ?? ""), true)
            case let .nft(item), let .emulatedNft(item):
                let name = self.names.nft(item).map { "«\($0)»" } ?? alkuGramShortAddress(item)
                return ("🖼 NFT " + name, true)
            case let .contractCall(opcode):
                let op = opcode.map { String(format: " (op 0x%08x)", $0) } ?? ""
                return (alkuL("Неизвестная операция", "Unknown operation", "未知操作", "عملية غير معروفة") + op, false)
            case .deploy:
                return (alkuL("Развёртывание контракта", "Contract deployment", "合约部署", "نشر العقد"), false)
            }
        }

        private func jettonText(amount: String, jetton: AlkuGramTransferAssetNames.Jetton?, fallbackAddress: String) -> String {
            if let jetton {
                let verified = jetton.isVerified ? "" : alkuL(" (не проверен)", " (unverified)", " (未验证)", " (غير موثّق)")
                return "💸 −\(alkuGramFormatTokenUnits(amount, decimals: jetton.decimals)) \(jetton.symbol)\(verified)"
            }
            return "💸 −\(amount) " + alkuL("ед. жетона ", "units of jetton ", "units of jetton ", "units of jetton ") + alkuGramShortAddress(fallbackAddress)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, transition: transition)
    }
}

private func alkuGramShortAddress(_ address: String) -> String {
    guard address.count > 12 else {
        return address
    }
    return "\(address.prefix(6))…\(address.suffix(6))"
}
