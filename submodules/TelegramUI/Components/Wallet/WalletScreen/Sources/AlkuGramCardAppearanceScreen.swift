import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import TelegramPresentationData
import ComponentFlow
import WalletContext
import WalletCardComponent

/// AlkuGram: picks the wallet card's look — Telegram's card, an AlkuGram design or a MyTonWallet card
/// NFT the wallet holds — with a live, tilting preview of the real card.
final class AlkuGramCardAppearanceScreen: ViewController {
    private let context: AccountContext
    private let makeCard: (AlkuGramCardSkin, UIImage?) -> WalletCardComponent
    private let mtwCards: [AlkuGramMtwCardCandidate]
    private var presentationData: PresentationData

    private let scrollView = UIScrollView()
    private let preview = ComponentView<Empty>()
    private let applyButton = HighlightTrackingButton()
    private var tiles: [(skin: AlkuGramCardSkin, view: TileView)] = []
    private var sectionTitles: [UILabel] = []
    private let emptyMtwLabel = UILabel()
    private let coinsRow = UIView()
    private let coinsLabel = UILabel()
    private let coinsSwitch = UISwitch()

    private var selected: AlkuGramCardSkin
    private var selectedArt: UIImage?
    private var arts: [String: UIImage] = [:]

    init(context: AccountContext, collectibles: [WalletContext.Collectible], tonapiNfts: [AlkuGramTonapiNft], makeCard: @escaping (AlkuGramCardSkin, UIImage?) -> WalletCardComponent) {
        self.context = context
        self.makeCard = makeCard
        // MyTonWallet cards from Telegram's NFT list and from tonapi.io (Telegram's list often leaves them out).
        var candidates: [AlkuGramMtwCardCandidate] = []
        var seen = Set<String>()
        for collectible in collectibles where alkuGramIsMtwCard(collectionAddress: collectible.nft?.collectionAddress, collectionName: collectible.collectionName) {
            let raw = alkuGramRawTonAddress(collectible.address)
            if seen.insert(raw).inserted {
                candidates.append(AlkuGramMtwCardCandidate(address: collectible.address, name: collectible.name, attributes: collectible.attributes, file: collectible.image, artUrl: nil))
            }
        }
        for nft in tonapiNfts where alkuGramIsMtwCard(collectionAddress: nft.collectionAddress, collectionName: nft.collectionName) {
            if seen.insert(nft.rawAddress).inserted {
                candidates.append(AlkuGramMtwCardCandidate(address: nft.address, name: nft.name, attributes: nft.attributes, file: nil, artUrl: nft.artUrl))
            }
        }
        self.mtwCards = candidates
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        alkuGramAppearanceIsRussian = self.presentationData.strings.baseLanguageCode == "ru"
        alkuGramCardLanguageIsRussian = alkuGramAppearanceIsRussian
        self.selected = AlkuGramCardSkinStore.shared.current
        self.selectedArt = AlkuGramCardSkinStore.shared.nftArt

        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = alkuGramAppearanceString("Оформление", "Appearance")
        self.navigationPresentation = .modal
        self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: self.presentationData.strings.Common_Cancel, style: .plain, target: self, action: #selector(self.cancelPressed))
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Takes effect at once (not with Apply): it is a preference of this device, not part of the card's look.
    @objc private func coinsSwitchChanged() {
        AlkuGramGramCoinsSettings.isEnabled = self.coinsSwitch.isOn
    }

    @objc private func cancelPressed() {
        self.dismiss()
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        self.displayNodeDidLoad()

        let theme = self.presentationData.theme
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.displayNode.view.addSubview(self.scrollView)

        var skins: [(String, [AlkuGramCardSkin])] = [
            ("Telegram", [.standard]),
            ("AlkuGram", AlkuGramCardDesign.all.map { .design(id: $0.id) })
        ]
        skins.append(("MyTonWallet", self.mtwCards.map { collectible in
            .mtwCard(nftAddress: collectible.address, name: collectible.name, cardType: AlkuGramCardSkinStore.cardType(attributes: collectible.attributes), darkText: AlkuGramCardSkinStore.hasDarkText(attributes: collectible.attributes))
        }))
        for (title, sectionSkins) in skins {
            let label = UILabel()
            label.text = title.uppercased()
            label.font = Font.regular(13.0)
            label.textColor = theme.list.freeTextColor
            self.scrollView.addSubview(label)
            self.sectionTitles.append(label)
            for skin in sectionSkins {
                let tile = TileView(theme: theme)
                tile.addTarget(self, action: #selector(self.tilePressed(_:)), for: .touchUpInside)
                self.scrollView.addSubview(tile)
                self.tiles.append((skin, tile))
            }
        }
        self.emptyMtwLabel.text = alkuGramAppearanceString("На кошельке нет карточек MyTonWallet. Купленная карточка появится здесь автоматически.", "This wallet holds no MyTonWallet cards. A card you buy will appear here automatically.")
        self.emptyMtwLabel.font = Font.regular(13.0)
        self.emptyMtwLabel.textColor = theme.list.freeTextColor
        self.emptyMtwLabel.numberOfLines = 0
        self.emptyMtwLabel.isHidden = !self.mtwCards.isEmpty
        self.scrollView.addSubview(self.emptyMtwLabel)

        self.applyButton.backgroundColor = theme.list.itemCheckColors.fillColor
        self.applyButton.layer.cornerRadius = 26.0
        self.applyButton.setTitle(alkuGramAppearanceString("Применить", "Apply"), for: .normal)
        self.applyButton.setTitleColor(theme.list.itemCheckColors.foregroundColor, for: .normal)
        self.applyButton.titleLabel?.font = Font.semibold(17.0)
        self.applyButton.addTarget(self, action: #selector(self.applyPressed), for: .touchUpInside)
        self.displayNode.view.addSubview(self.applyButton)

        self.coinsRow.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.coinsRow.layer.cornerRadius = 12.0
        if #available(iOS 13.0, *) {
            self.coinsRow.layer.cornerCurve = .continuous
        }
        self.coinsLabel.text = alkuGramAppearanceString("Монеты GRAM на карточке", "GRAM coins on the card")
        self.coinsLabel.font = Font.regular(17.0)
        self.coinsLabel.textColor = theme.list.itemPrimaryTextColor
        self.coinsSwitch.onTintColor = theme.list.itemSwitchColors.positiveColor
        self.coinsSwitch.isOn = AlkuGramGramCoinsSettings.isEnabled
        self.coinsSwitch.addTarget(self, action: #selector(self.coinsSwitchChanged), for: .valueChanged)
        self.coinsRow.addSubview(self.coinsLabel)
        self.coinsRow.addSubview(self.coinsSwitch)
        self.scrollView.addSubview(self.coinsRow)

        self.updateTiles()
        self.applyPalette()
        self.loadArts()
    }

    private func applyPalette() {
        let theme = self.presentationData.theme
        let palette = self.selected.palette(art: self.selectedArt, isDark: theme.overallDarkAppearance)
        let background = palette.applies ? theme.list.blocksBackgroundColor.mixedWith(palette.wash, alpha: 0.78) : theme.list.blocksBackgroundColor
        self.displayNode.backgroundColor = background
        self.scrollView.backgroundColor = background
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        background.getRed(&red, green: &green, blue: &blue, alpha: nil)
        let lightBackground = 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.55
        let titleColor = lightBackground ? UIColor(rgb: 0x14161A) : theme.list.itemPrimaryTextColor
        let secondary = lightBackground ? UIColor(rgb: 0x3A3E46) : theme.list.freeTextColor
        for label in self.sectionTitles {
            label.textColor = secondary
        }
        self.emptyMtwLabel.textColor = secondary
        for (_, tile) in self.tiles {
            tile.setColors(title: titleColor, selection: palette.applies ? palette.accent : theme.list.itemAccentColor)
        }
        self.applyButton.backgroundColor = palette.applies ? palette.accent : theme.list.itemCheckColors.fillColor
        self.applyButton.setTitleColor(palette.applies ? palette.buttonText : theme.list.itemCheckColors.foregroundColor, for: .normal)
        let base = NavigationBarPresentationData(presentationData: self.presentationData)
        self.navigationBar?.updatePresentationData(NavigationBarPresentationData(
            theme: NavigationBarTheme(
                overallDarkAppearance: base.theme.overallDarkAppearance,
                buttonColor: palette.applies ? palette.accent : base.theme.buttonColor,
                disabledButtonColor: base.theme.disabledButtonColor,
                primaryTextColor: titleColor,
                badgeBackgroundColor: base.theme.badgeBackgroundColor,
                badgeTextColor: base.theme.badgeTextColor,
                edgeEffectColor: background,
                accentButtonColor: palette.applies ? palette.accent : base.theme.accentButtonColor,
                accentDisabledButtonColor: base.theme.accentDisabledButtonColor,
                accentForegroundColor: palette.applies ? palette.buttonText : base.theme.accentForegroundColor
            ),
            strings: base.strings
        ), transition: .immediate)
    }

    private func loadArts() {
        for collectible in self.mtwCards {
            let art = AlkuGramMtwCardArtwork.image(attributes: collectible.attributes, cardType: AlkuGramCardSkinStore.cardType(attributes: collectible.attributes))
            self.arts[collectible.address] = art
            if case let .mtwCard(selectedAddress, _, _, _) = self.selected, selectedAddress == collectible.address {
                self.selectedArt = art
            }
        }
    }

    private func artKey(_ skin: AlkuGramCardSkin) -> String? {
        if case let .mtwCard(address, _, _, _) = skin {
            return address
        }
        return nil
    }

    private func traits(for skin: AlkuGramCardSkin) -> [String: String]? {
        guard case let .mtwCard(address, _, _, _) = skin else {
            return nil
        }
        return self.mtwCards.first(where: { $0.address == address })?.attributes
    }

    private func updateTiles() {
        let tileSize = CGSize(width: 148.0, height: 88.0)
        for (skin, tile) in self.tiles {
            var image: UIImage?
            var title = ""
            var enabled = true
            switch skin {
            case .standard:
                title = "Telegram"
                image = generateImage(tileSize, rotatedContext: { size, context in
                    let colors = [UIColor(rgb: 0x0872fe).cgColor, UIColor(rgb: 0x1fa6ff).cgColor] as CFArray
                    var locations: [CGFloat] = [0.0, 1.0]
                    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
                        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                    }
                })
            case let .design(id):
                let design = AlkuGramCardDesign.all.first(where: { $0.id == id })
                title = design?.title ?? id
                image = design?.image(size: tileSize)
                enabled = design?.isAvailable ?? false
            case let .mtwCard(address, name, _, _):
                title = name
                image = self.arts[address]
            }
            tile.update(image: image, title: title, isSelected: skin == self.selected, isEnabled: enabled)
        }
        self.applyPalette()
    }

    @objc private func tilePressed(_ sender: TileView) {
        guard let entry = self.tiles.first(where: { $0.view === sender }), sender.isEnabledTile else {
            return
        }
        self.selected = entry.skin
        self.selectedArt = self.artKey(entry.skin).flatMap { self.arts[$0] }
        HapticFeedback().impact(.light)
        self.updateTiles()
        self.requestLayout()
    }

    @objc private func applyPressed() {
        if case .mtwCard = self.selected, self.selectedArt == nil {
            // The art has not loaded yet; keep the picker open until it has.
            HapticFeedback().error()
            return
        }
        let traits = self.traits(for: self.selected)
        AlkuGramCardSkinStore.shared.set(self.selected, art: self.selectedArt, traits: traits)
        HapticFeedback().success()
        self.dismiss()
    }

    private var lastLayout: ContainerViewLayout?

    private func requestLayout() {
        if let layout = self.lastLayout {
            self.layoutContent(layout)
        }
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.lastLayout = layout
        self.layoutContent(layout)
    }

    private func layoutContent(_ layout: ContainerViewLayout) {
        let navigationHeight = self.navigationLayout(layout: layout).navigationFrame.maxY
        let width = layout.size.width
        let sideInset: CGFloat = 16.0 + layout.safeInsets.left
        let bottomInset = max(layout.intrinsicInsets.bottom, 16.0)
        let buttonHeight: CGFloat = 52.0

        self.scrollView.frame = CGRect(x: 0.0, y: navigationHeight, width: width, height: layout.size.height - navigationHeight - buttonHeight - bottomInset - 12.0)
        self.applyButton.frame = CGRect(x: sideInset, y: layout.size.height - bottomInset - buttonHeight, width: width - sideInset * 2.0, height: buttonHeight)

        var y: CGFloat = 16.0
        let cardWidth = width - sideInset * 2.0
        let cardSize = self.preview.update(
            transition: .immediate,
            component: AnyComponent(self.makeCard(self.selected, self.selectedArt)),
            environment: {},
            containerSize: CGSize(width: cardWidth, height: 10000.0)
        )
        if let previewView = self.preview.view {
            if previewView.superview == nil {
                self.scrollView.addSubview(previewView)
            }
            previewView.frame = CGRect(origin: CGPoint(x: sideInset, y: y), size: cardSize)
        }
        y += cardSize.height + 20.0

        let rowHeight: CGFloat = 52.0
        self.coinsRow.frame = CGRect(x: sideInset, y: y, width: cardWidth, height: rowHeight)
        let switchSize = self.coinsSwitch.sizeThatFits(CGSize(width: 100.0, height: rowHeight))
        self.coinsSwitch.frame = CGRect(x: cardWidth - 16.0 - switchSize.width, y: floor((rowHeight - switchSize.height) * 0.5), width: switchSize.width, height: switchSize.height)
        self.coinsLabel.frame = CGRect(x: 16.0, y: 0.0, width: max(0.0, self.coinsSwitch.frame.minX - 24.0), height: rowHeight)
        y += rowHeight + 28.0

        let columns: CGFloat = 2.0
        let spacing: CGFloat = 12.0
        let tileWidth = floor((cardWidth - spacing * (columns - 1.0)) / columns)
        let tileHeight = floor(tileWidth * 220.0 / 370.0) + 26.0
        var tileIndex = 0
        let sectionSizes = [1, AlkuGramCardDesign.all.count, self.mtwCards.count]
        for (sectionIndex, label) in self.sectionTitles.enumerated() {
            label.frame = CGRect(x: sideInset + 4.0, y: y, width: cardWidth, height: 18.0)
            y += 26.0
            let count = sectionSizes[sectionIndex]
            if count == 0 {
                let textSize = self.emptyMtwLabel.sizeThatFits(CGSize(width: cardWidth - 8.0, height: 1000.0))
                self.emptyMtwLabel.frame = CGRect(x: sideInset + 4.0, y: y, width: cardWidth - 8.0, height: textSize.height)
                y += textSize.height + 20.0
                continue
            }
            for i in 0 ..< count {
                let column = CGFloat(i % Int(columns))
                let row = CGFloat(i / Int(columns))
                self.tiles[tileIndex].view.frame = CGRect(x: sideInset + column * (tileWidth + spacing), y: y + row * (tileHeight + spacing), width: tileWidth, height: tileHeight)
                tileIndex += 1
            }
            let rows = CGFloat((count + Int(columns) - 1) / Int(columns))
            y += rows * tileHeight + (rows - 1.0) * spacing + 24.0
        }
        self.scrollView.contentSize = CGSize(width: width, height: y)
    }
}

private var alkuGramAppearanceIsRussian = false

private func alkuGramAppearanceString(_ ru: String, _ en: String) -> String {
    return alkuGramAppearanceIsRussian ? ru : en
}

struct AlkuGramMtwCardCandidate {
    let address: String
    let name: String
    let attributes: [String: String]
    let file: WalletNftFile?
    let artUrl: String?
}

func alkuGramIsMtwCard(collectionAddress: String?, collectionName: String?) -> Bool {
    if let collectionAddress {
        let raw = alkuGramRawTonAddress(collectionAddress)
        if AlkuGramCardSkinStore.mtwCardsCollectionAddresses.contains(collectionAddress) || AlkuGramCardSkinStore.mtwCardsCollectionAddresses.contains(raw) {
            return true
        }
    }
    let name = (collectionName ?? "").lowercased()
    return name.contains("mytonwallet card") || name.contains("my wallet card")
}

private final class TileView: UIControl {
    private let imageView = UIImageView()
    private let titleLabel = UILabel()
    private let border = CAShapeLayer()
    private let theme: PresentationTheme
    private(set) var isEnabledTile = true
    private var isSelectedTile = false
    private var selectionColor: UIColor?

    init(theme: PresentationTheme) {
        self.theme = theme
        super.init(frame: .zero)
        self.imageView.contentMode = .scaleAspectFill
        self.imageView.clipsToBounds = true
        self.imageView.layer.cornerRadius = 12.0
        self.imageView.backgroundColor = theme.list.mediaPlaceholderColor
        if #available(iOS 13.0, *) {
            self.imageView.layer.cornerCurve = .continuous
        }
        self.addSubview(self.imageView)
        self.titleLabel.font = Font.medium(13.0)
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.titleLabel.textAlignment = .center
        self.addSubview(self.titleLabel)
        self.border.fillColor = nil
        self.border.lineWidth = 2.5
        self.layer.addSublayer(self.border)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(image: UIImage?, title: String, isSelected: Bool, isEnabled: Bool) {
        self.imageView.image = image
        self.titleLabel.text = title
        self.isSelectedTile = isSelected
        self.isEnabledTile = isEnabled
        self.alpha = isEnabled ? 1.0 : 0.55
        self.setNeedsLayout()
    }

    func setColors(title: UIColor, selection: UIColor) {
        self.titleLabel.textColor = title
        self.selectionColor = selection
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let imageFrame = CGRect(x: 0.0, y: 0.0, width: self.bounds.width, height: self.bounds.height - 24.0)
        self.imageView.frame = imageFrame
        self.titleLabel.frame = CGRect(x: 0.0, y: imageFrame.maxY + 5.0, width: self.bounds.width, height: 18.0)
        self.border.frame = self.bounds
        self.border.path = UIBezierPath(roundedRect: imageFrame.insetBy(dx: -3.0, dy: -3.0), cornerRadius: 15.0).cgPath
        self.border.strokeColor = self.isSelectedTile ? (self.selectionColor ?? self.theme.list.itemAccentColor).cgColor : UIColor.clear.cgColor
    }
}
