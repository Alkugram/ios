import Foundation
import UIKit
import Display
import TelegramPresentationData

/// AlkuGram: a custom look for the wallet card — Telegram's own blue card, one of AlkuGram's designs,
/// or the art of a MyTonWallet card NFT the wallet holds.
public enum AlkuGramCardSkin: Codable, Equatable {
    case standard
    case design(id: String)
    case mtwCard(nftAddress: String, name: String, cardType: String, darkText: Bool)

    public var isStandard: Bool {
        if case .standard = self {
            return true
        }
        return false
    }
}

/// AlkuGram's own card designs. They are drawn in code, so they need no assets.
public struct AlkuGramCardDesign: Equatable {
    public let id: String
    public let title: String
    public let colors: [UIColor]
    public let accent: UIColor
    public let pattern: Pattern
    public let isAvailable: Bool

    public enum Pattern: Equatable {
        case lines
        case glow
        case waves
        case none
    }

    public static var all: [AlkuGramCardDesign] { return [
        AlkuGramCardDesign(id: "midnight", title: alkuGramCardString("Полночь", "Midnight", "午夜", "منتصف الليل"), colors: [UIColor(rgb: 0x0b1026), UIColor(rgb: 0x1b2450), UIColor(rgb: 0x06070f)], accent: UIColor(rgb: 0xe9c46a), pattern: .lines, isAvailable: true),
        AlkuGramCardDesign(id: "aurora", title: alkuGramCardString("Аврора", "Aurora", "极光", "الشفق"), colors: [UIColor(rgb: 0x0f9b8e), UIColor(rgb: 0x5b3cc4), UIColor(rgb: 0xd94f9b)], accent: UIColor(rgb: 0xffffff), pattern: .glow, isAvailable: true),
        AlkuGramCardDesign(id: "graphite", title: alkuGramCardString("Графит", "Graphite", "石墨", "غرافيت"), colors: [UIColor(rgb: 0x3a3d42), UIColor(rgb: 0x1d1f23), UIColor(rgb: 0x2c2f34)], accent: UIColor(rgb: 0xc0c4cc), pattern: .waves, isAvailable: true),
        AlkuGramCardDesign(id: "sunset", title: alkuGramCardString("Закат", "Sunset", "日落", "غروب"), colors: [UIColor(rgb: 0xff7a18), UIColor(rgb: 0xe0315f), UIColor(rgb: 0x7b2ff7)], accent: UIColor(rgb: 0xffffff), pattern: .glow, isAvailable: true),
        AlkuGramCardDesign(id: "kurumi", title: alkuGramCardString("Куруми", "Kurumi", "库鲁米", "كورومي"), colors: [UIColor(rgb: 0xffb3d9), UIColor(rgb: 0xff6fae), UIColor(rgb: 0xd63d86)], accent: UIColor(rgb: 0xffffff), pattern: .glow, isAvailable: true),
        AlkuGramCardDesign(id: "soon", title: alkuGramCardString("Скоро", "Soon", "即将推出", "قريبًا"), colors: [UIColor(rgb: 0x2a2f38), UIColor(rgb: 0x2a2f38)], accent: UIColor(rgb: 0x8a93a3), pattern: .none, isAvailable: false)
    ] }

    public static func with(id: String) -> AlkuGramCardDesign? {
        return self.all.first(where: { $0.id == id && $0.isAvailable })
    }

    /// The design drawn at the given size (the card is 370x220 at reference scale).
    public func image(size: CGSize) -> UIImage? {
        guard size.width > 0.0, size.height > 0.0 else {
            return nil
        }
        return generateImage(size, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let cgColors = self.colors.map { $0.cgColor } as CFArray
            var locations: [CGFloat] = []
            for i in 0 ..< self.colors.count {
                locations.append(self.colors.count == 1 ? 0.0 : CGFloat(i) / CGFloat(self.colors.count - 1))
            }
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: &locations) {
                context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size.width, y: size.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            let unit = size.width / 370.0
            switch self.pattern {
            case .lines:
                context.setStrokeColor(self.accent.withAlphaComponent(0.22).cgColor)
                context.setLineWidth(1.0 * unit)
                var x: CGFloat = -size.height
                while x < size.width {
                    context.move(to: CGPoint(x: x, y: size.height))
                    context.addLine(to: CGPoint(x: x + size.height, y: 0.0))
                    x += 18.0 * unit
                }
                context.strokePath()
                context.setStrokeColor(self.accent.withAlphaComponent(0.55).cgColor)
                context.setLineWidth(1.5 * unit)
                context.addEllipse(in: CGRect(x: size.width - 150.0 * unit, y: -60.0 * unit, width: 220.0 * unit, height: 220.0 * unit))
                context.strokePath()
            case .glow:
                for (index, center) in [CGPoint(x: 0.2, y: 0.25), CGPoint(x: 0.85, y: 0.8), CGPoint(x: 0.6, y: 0.1)].enumerated() {
                    let color = self.colors[min(index, self.colors.count - 1)].withAlphaComponent(0.85)
                    if let glow = CGGradient(colorsSpace: colorSpace, colors: [color.cgColor, color.withAlphaComponent(0.0).cgColor] as CFArray, locations: [0.0, 1.0]) {
                        let point = CGPoint(x: center.x * size.width, y: center.y * size.height)
                        context.drawRadialGradient(glow, startCenter: point, startRadius: 0.0, endCenter: point, endRadius: 170.0 * unit, options: [])
                    }
                }
            case .waves:
                context.setStrokeColor(self.accent.withAlphaComponent(0.12).cgColor)
                context.setLineWidth(1.0 * unit)
                var y: CGFloat = 0.0
                while y < size.height + 20.0 * unit {
                    context.move(to: CGPoint(x: 0.0, y: y))
                    var x: CGFloat = 0.0
                    while x <= size.width {
                        context.addLine(to: CGPoint(x: x, y: y + sin(x / (34.0 * unit)) * 6.0 * unit))
                        x += 4.0 * unit
                    }
                    y += 9.0 * unit
                }
                context.strokePath()
            case .none:
                context.setStrokeColor(self.accent.withAlphaComponent(0.4).cgColor)
                context.setLineWidth(2.0 * unit)
                context.setLineDash(phase: 0.0, lengths: [8.0 * unit, 6.0 * unit])
                context.addPath(UIBezierPath(roundedRect: bounds.insetBy(dx: 10.0 * unit, dy: 10.0 * unit), cornerRadius: 14.0 * unit).cgPath)
                context.strokePath()
            }
            // The pink card carries a character sticker whose outstretched hands frame the balance row:
            // the upper hand above "N GRAM", the lower one under the fiat value.
            if self.id == "kurumi", let path = Bundle.main.path(forResource: "AlkuGramCardKurumi", ofType: "png"), let sticker = UIImage(contentsOfFile: path) {
                // Positions are in the 512x493 art's pixels: hand tips at (3, 102) and (19, 202).
                // k maps art pixels to card points; the hands land just above the balance (y ~74)
                // and just below the fiat value (y ~140), with the tips 40pt in from the left edge.
                let k: CGFloat = 0.66 * unit
                let stickerSize = CGSize(width: 512.0 * k, height: 512.0 * k * sticker.size.height / max(1.0, sticker.size.width))
                let origin = CGPoint(x: 40.0 * unit - 3.0 * k, y: 74.0 * unit - 102.0 * k)
                UIGraphicsPushContext(context)
                sticker.draw(in: CGRect(origin: origin, size: stickerSize))
                UIGraphicsPopContext()
            }
        })
    }
}

/// AlkuGram: the app's own language (`ru` / `en` / `zh` / `ar`), set by the wallet screen. Nil uses the system language.
public var alkuGramCardLanguageCode: String?

func alkuGramCardString(_ ru: String, _ en: String, _ zh: String, _ ar: String) -> String {
    let code = alkuGramCardLanguageCode ?? {
        let language = (Locale.preferredLanguages.first ?? "en").lowercased()
        if language.hasPrefix("zh") {
            return "zh"
        }
        if language.hasPrefix("ar") {
            return "ar"
        }
        if language.hasPrefix("ru") {
            return "ru"
        }
        return "en"
    }()
    switch code {
    case "zh":
        return zh
    case "ar":
        return ar
    case "ru":
        return ru
    default:
        return en
    }
}

/// The selected card look, kept on the device. The art of an NFT skin is stored next to it as an image,
/// because the card itself has no access to the account's media pipeline.
public final class AlkuGramCardSkinStore {
    public static let shared = AlkuGramCardSkinStore()
    public static let didChangeNotification = Notification.Name("AlkuGramCardSkinStoreDidChange")

    /// MyTonWallet card collection, in friendly and raw form.
    public static let mtwCardsCollectionAddresses: Set<String> = [
        "EQCQE2L9hfwx1V8sgmF9keraHx1rNK9VmgR1ctVvINBGykyM",
        "0:901362fd85fc31d55f2c82617d91eada1f1d6b34af559a047572d56f20d046ca"
    ]

    private let defaultsKey = "alkugram.walletCardSkin"
    private let giftBackdropKey = "alkugram.walletCardGiftBackdrop"
    /// Colours of the Telegram gift chosen as the card's backdrop, set by the wallet screen for the current account.
    /// While set, it decides the palette the wallet's screens are tinted with.
    public private(set) var giftBackdrop: AlkuGramGiftBackdrop?
    private let traitsKey = "alkugram.walletCardTraits"
    public private(set) var current: AlkuGramCardSkin
    /// Trait values of the selected MyTonWallet card. The face is painted from these, not from the NFT poster.
    public private(set) var traits: [String: String]

    private init() {
        if let data = UserDefaults.standard.data(forKey: self.defaultsKey), let skin = try? JSONDecoder().decode(AlkuGramCardSkin.self, from: data) {
            self.current = skin
        } else {
            self.current = .standard
        }
        self.traits = UserDefaults.standard.dictionary(forKey: self.traitsKey) as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: self.giftBackdropKey) {
            self.giftBackdrop = try? JSONDecoder().decode(AlkuGramGiftBackdrop.self, from: data)
        }
    }

    public func setGiftBackdrop(_ backdrop: AlkuGramGiftBackdrop?) {
        guard self.giftBackdrop != backdrop else {
            return
        }
        self.giftBackdrop = backdrop
        if let backdrop, let data = try? JSONEncoder().encode(backdrop) {
            UserDefaults.standard.set(data, forKey: self.giftBackdropKey)
        } else {
            UserDefaults.standard.removeObject(forKey: self.giftBackdropKey)
        }
        NotificationCenter.default.post(name: AlkuGramCardSkinStore.didChangeNotification, object: nil)
    }

    private var artPath: String {
        let directory = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first ?? NSTemporaryDirectory()
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        return directory + "/alkugram-card-skin-art.png"
    }

    /// Painted background of the current MyTonWallet card. The stored poster is not used:
    /// it already contains a title, a sample balance and a badge.
    public var nftArt: UIImage? {
        guard case let .mtwCard(_, _, cardType, _) = self.current else {
            return nil
        }
        return AlkuGramMtwCardArtwork.image(attributes: self.traits, cardType: cardType)
    }

    public func set(_ skin: AlkuGramCardSkin, art: UIImage? = nil, traits: [String: String]? = nil) {
        if case let .mtwCard(address, _, _, _) = skin {
            if let traits {
                self.traits = AlkuGramMtwCardArtwork.normalized(traits)
                UserDefaults.standard.set(self.traits, forKey: self.traitsKey)
            } else if case let .mtwCard(previous, _, _, _) = self.current, previous != address {
                self.traits = [:]
                UserDefaults.standard.removeObject(forKey: self.traitsKey)
            }
            if let art, let data = art.pngData() {
                try? data.write(to: URL(fileURLWithPath: self.artPath), options: .atomic)
            }
        } else {
            self.traits = [:]
            UserDefaults.standard.removeObject(forKey: self.traitsKey)
            try? FileManager.default.removeItem(atPath: self.artPath)
        }
        self.current = skin
        if let data = try? JSONEncoder().encode(skin) {
            UserDefaults.standard.set(data, forKey: self.defaultsKey)
        }
        NotificationCenter.default.post(name: AlkuGramCardSkinStore.didChangeNotification, object: nil)
    }

    public static func cardType(attributes: [String: String]) -> String {
        for (key, value) in attributes {
            let name = key.lowercased()
            if name.contains("shine") || name.contains("border"), value.lowercased().contains("radioactive") {
                return "radioactive"
            }
        }
        for (key, value) in attributes where key.lowercased() == "card type" {
            return value.unicodeScalars.filter { $0.isASCII }.map(String.init).joined().trimmingCharacters(in: .whitespaces).lowercased()
        }
        return "standard"
    }

    public static func hasDarkText(attributes: [String: String]) -> Bool {
        if self.cardType(attributes: attributes) == "silver" {
            return true
        }
        for (key, value) in attributes where key.lowercased() == "text" {
            return value.lowercased() == "dark"
        }
        return false
    }
}

/// Accent taken from the selected card, the same way MyTonWallet paints the rest of the app:
/// gold, silver, black and a radioactive border are fixed, a pictured card is matched to their palette.
public struct AlkuGramCardPalette: Equatable {
    public let accent: UIColor
    public let wash: UIColor
    public let buttonText: UIColor
    public let applies: Bool

    public static let telegram = AlkuGramCardPalette(accent: UIColor(rgb: 0x0872fe), wash: .clear, buttonText: .white, applies: false)

    public static func current(isDark: Bool) -> AlkuGramCardPalette {
        if let backdrop = AlkuGramCardSkinStore.shared.giftBackdrop {
            return backdrop.palette(isDark: isDark)
        }
        return AlkuGramCardSkinStore.shared.current.palette(art: AlkuGramCardSkinStore.shared.nftArt, isDark: isDark)
    }
}

/// AlkuGram: the backdrop of a collectible Telegram gift, as the card wears it.
public struct AlkuGramGiftBackdrop: Codable, Equatable {
    public let innerColor: Int32
    public let outerColor: Int32
    public let patternColor: Int32

    public init(innerColor: Int32, outerColor: Int32, patternColor: Int32) {
        self.innerColor = innerColor
        self.outerColor = outerColor
        self.patternColor = patternColor
    }

    public var inner: UIColor {
        return UIColor(rgb: UInt32(bitPattern: self.innerColor))
    }

    public var outer: UIColor {
        return UIColor(rgb: UInt32(bitPattern: self.outerColor))
    }

    public func palette(isDark: Bool) -> AlkuGramCardPalette {
        var accent = self.inner.alkuGramChroma >= self.outer.alkuGramChroma ? self.inner : self.outer
        // A gift's backdrop is often deep; buttons and links need a lighter shade of it to read on dark rows.
        var steps = 0
        while isDark && !accent.alkuGramIsLight && steps < 3 && alkuGramContrast(accent, UIColor(white: 0.1, alpha: 1.0)) < 3.0 {
            accent = accent.withMultipliedBrightnessBy(1.25)
            steps += 1
        }
        let buttonText = alkuGramContrast(accent, .white) >= 3.0 ? UIColor.white : UIColor(rgb: 0x14161A)
        return AlkuGramCardPalette(accent: accent, wash: self.outer, buttonText: buttonText, applies: true)
    }
}

private var alkuGramTransferCardImageCache: (key: String, image: UIImage)?

/// AlkuGram: the chat's transfer card face recoloured to the card's colours, keeping its light and shade.
/// Nil while the card is Telegram's own blue one.
public func alkuGramTintedTransferCardImage(_ base: UIImage?) -> UIImage? {
    guard let base, let cgImage = base.cgImage else {
        return nil
    }
    let dark: UIColor
    let light: UIColor
    if let backdrop = AlkuGramCardSkinStore.shared.giftBackdrop {
        dark = backdrop.outer
        light = backdrop.inner
    } else {
        let palette = AlkuGramCardPalette.current(isDark: true)
        guard palette.applies else {
            return nil
        }
        dark = palette.wash
        light = palette.accent
    }
    let key = "\(dark.argb)-\(light.argb)-\(base.size.width)x\(base.size.height)"
    if let cached = alkuGramTransferCardImageCache, cached.key == key {
        return cached.image
    }
    let size = base.size
    let image = generateImage(size, contextGenerator: { size, context in
        let bounds = CGRect(origin: .zero, size: size)
        // The hues come from the card, the light and shade from Telegram's gradient.
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [dark.cgColor, light.cgColor, dark.cgColor] as CFArray, locations: [0.0, 0.5, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: size.height), end: CGPoint(x: size.width, y: 0.0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        context.saveGState()
        context.setBlendMode(.luminosity)
        context.setAlpha(0.85)
        context.draw(cgImage, in: bounds)
        context.restoreGState()
    }, opaque: true, scale: base.scale)
    if let image {
        alkuGramTransferCardImageCache = (key, image)
    }
    return image
}

/// AlkuGram: the chat transfer card's two coloured texts (the currency and the name, and the address)
/// in the card's colours. Nil while the card is Telegram's own blue one.
public func alkuGramTransferCardTextColors() -> (accent: UIColor, address: UIColor)? {
    let dark: UIColor
    let light: UIColor
    if let backdrop = AlkuGramCardSkinStore.shared.giftBackdrop {
        dark = backdrop.outer
        light = backdrop.inner
    } else {
        let palette = AlkuGramCardPalette.current(isDark: true)
        guard palette.applies else {
            return nil
        }
        dark = palette.wash
        light = palette.accent
    }
    return (light.mixedWith(.white, alpha: 0.55), dark.withMultipliedBrightnessBy(0.45))
}

/// AlkuGram: polished-metal light over a gift backdrop — bands that slide as the card tilts, a brushed grain,
/// a moving highlight and a bright rim — so the card reads as chrome tinted in the gift's colours.
public final class AlkuGramChromeOverlayView: UIView {
    private let bandsLayer = CAGradientLayer()
    private let grainLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private let edgeLayer = CAGradientLayer()
    private let edgeMaskLayer = CAShapeLayer()
    private var tiltX: Double = 0.0
    private var tiltY: Double = 0.0
    private var rotation: Double = 0.0

    private static let grainImage: UIImage? = {
        var seed: UInt32 = 0x9e3779b9
        func next() -> CGFloat {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return CGFloat(seed % 1000) / 1000.0
        }
        return generateImage(CGSize(width: 256.0, height: 128.0), contextGenerator: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            var y: CGFloat = 0.0
            while y < size.height {
                var x: CGFloat = 0.0
                while x < size.width {
                    let length = 20.0 + next() * 90.0
                    let value = next()
                    context.setFillColor(UIColor(white: value > 0.5 ? 1.0 : 0.0, alpha: 0.12 + 0.3 * abs(value - 0.5)).cgColor)
                    context.fill(CGRect(x: x, y: y, width: length, height: 0.5))
                    x += length + next() * 12.0
                }
                y += 0.5 + floor(next() * 2.0) * 0.5
            }
        }, opaque: false, scale: 2.0)
    }()

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }

        self.bandsLayer.startPoint = CGPoint(x: 0.0, y: 0.15)
        self.bandsLayer.endPoint = CGPoint(x: 1.0, y: 0.85)
        self.bandsLayer.colors = [
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.55).cgColor,
            UIColor(white: 0.0, alpha: 0.35).cgColor,
            UIColor(white: 1.0, alpha: 0.18).cgColor,
            UIColor(white: 0.0, alpha: 0.45).cgColor,
            UIColor(white: 1.0, alpha: 0.6).cgColor,
            UIColor(white: 0.0, alpha: 0.3).cgColor,
            UIColor(white: 1.0, alpha: 0.1).cgColor
        ]
        self.bandsLayer.locations = [0.0, 0.16, 0.3, 0.42, 0.56, 0.7, 0.85, 1.0]
        self.bandsLayer.compositingFilter = "softLightBlendMode"
        self.layer.addSublayer(self.bandsLayer)

        self.grainLayer.contents = Self.grainImage?.cgImage
        self.grainLayer.contentsGravity = .resize
        // Plain blending: a blend filter here would cost an extra offscreen pass every frame the card tilts.
        self.grainLayer.opacity = 0.18
        self.layer.addSublayer(self.grainLayer)

        self.sheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.sheenLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.sheenLayer.colors = [
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.22).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor
        ]
        self.sheenLayer.locations = [0.0, 0.42, 0.5, 0.58, 1.0]
        self.layer.addSublayer(self.sheenLayer)

        self.edgeLayer.type = .conic
        self.edgeLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.edgeLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        let edgeColor = UIColor(white: 1.0, alpha: 0.75)
        self.edgeLayer.colors = [
            edgeColor.withAlphaComponent(0.1).cgColor,
            edgeColor.cgColor,
            edgeColor.withAlphaComponent(0.1).cgColor,
            edgeColor.withAlphaComponent(0.1).cgColor,
            edgeColor.cgColor,
            edgeColor.withAlphaComponent(0.1).cgColor
        ]
        self.edgeLayer.locations = [0.0, 0.12, 0.25, 0.5, 0.62, 0.75]
        self.edgeMaskLayer.fillColor = nil
        self.edgeMaskLayer.strokeColor = UIColor.white.cgColor
        self.edgeLayer.mask = self.edgeMaskLayer
        self.layer.addSublayer(self.edgeLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(size: CGSize, cornerRadius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layer.cornerRadius = cornerRadius
        let bounds = CGRect(origin: .zero, size: size)
        self.grainLayer.frame = bounds
        self.edgeLayer.frame = bounds
        self.edgeMaskLayer.frame = bounds
        let unit = size.width / 370.0
        self.edgeMaskLayer.lineWidth = 1.5 * unit
        self.edgeMaskLayer.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.75 * unit, dy: 0.75 * unit), cornerRadius: max(0.0, cornerRadius - 0.75 * unit)).cgPath
        CATransaction.commit()
        self.layoutLight(rotation: 0.0)
    }

    /// Called from the card's render loop with the tilt it gives its own reflection.
    public func updateTilt(highlightTiltX: Double, highlightTiltY: Double, reflectionRotation: Double) {
        guard !self.isHidden, self.window != nil else {
            return
        }
        // The render loop calls this every frame; at rest nothing moves, so nothing is laid out.
        if abs(highlightTiltX - self.tiltX) < 0.001 && abs(highlightTiltY - self.tiltY) < 0.001 && abs(reflectionRotation - self.rotation) < 0.002 {
            return
        }
        self.tiltX = highlightTiltX
        self.tiltY = highlightTiltY
        self.rotation = reflectionRotation
        self.layoutLight(rotation: reflectionRotation)
    }

    private func layoutLight(rotation: Double) {
        let size = self.bounds.size
        guard size.width > 0.0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shiftX = CGFloat(self.tiltY / 0.3)
        let shiftY = CGFloat(self.tiltX / 0.2)
        self.bandsLayer.frame = CGRect(x: -size.width * 0.5 + shiftX * size.width * 0.35, y: -size.height * 0.5 + shiftY * size.height * 0.3, width: size.width * 2.0, height: size.height * 2.0)
        self.sheenLayer.frame = CGRect(x: -size.width * 0.5 + shiftX * size.width * 0.7, y: -size.height * 0.5 + shiftY * size.height * 0.6, width: size.width * 2.0, height: size.height * 2.0)
        self.edgeLayer.endPoint = CGPoint(x: 0.5 + 0.5 * cos(CGFloat(rotation)), y: 0.5 + 0.5 * sin(CGFloat(rotation)))
        CATransaction.commit()
    }
}

extension AlkuGramCardSkin {
    public func palette(art: UIImage?, isDark: Bool) -> AlkuGramCardPalette {
        let accent: UIColor
        switch self {
        case .standard:
            return .telegram
        case let .design(id):
            guard let design = AlkuGramCardDesign.with(id: id) else {
                return .telegram
            }
            let vivid = design.colors.max(by: { $0.alkuGramChroma < $1.alkuGramChroma }) ?? design.accent
            accent = vivid.alkuGramChroma > 0.12 ? vivid : design.accent
            let body = design.colors.first ?? accent
            let buttonText = alkuGramContrast(accent, .white) >= 3.0 ? UIColor.white : UIColor(rgb: 0x14161A)
            return AlkuGramCardPalette(accent: accent, wash: body, buttonText: buttonText, applies: true)
        case let .mtwCard(_, _, cardType, _):
            let wash: UIColor
            switch cardType {
            case "radioactive":
                accent = UIColor(rgb: isDark ? 0x2cd36f : 0x1fc863)
                wash = UIColor(rgb: 0x123d28)
            case "silver":
                accent = UIColor(rgb: isDark ? 0xc3c5c6 : 0x929395)
                wash = UIColor(rgb: 0x3e434a)
            case "gold":
                accent = UIColor(rgb: isDark ? 0xddba00 : 0xe4b102)
                wash = UIColor(rgb: 0x4a3810)
            case "black", "platinum":
                accent = isDark ? .white : .black
                wash = UIColor(rgb: 0x16181c)
            default:
                accent = AlkuGramCardPaletteMatcher.accent(from: art, isDark: isDark)
                wash = accent
            }
            return AlkuGramCardPalette(accent: accent, wash: wash, buttonText: accent.alkuGramIsLight ? .black : .white, applies: true)
        }
    }
}

extension PresentationTheme {
    /// List, context menu and action sheet recolored from the selected card, with text chosen so it stays readable.
    public func alkuGramCardTinted() -> PresentationTheme {
        let palette = AlkuGramCardPalette.current(isDark: self.overallDarkAppearance)
        guard palette.applies else {
            return self
        }
        // The card's own color, not one shared pale wash. Text flips to dark only when the tinted row
        // would otherwise hide the theme's light text.
        let tintAmount: CGFloat = 0.62
        let row = self.list.itemBlocksBackgroundColor.mixedWith(palette.wash, alpha: tintAmount)
        var primary = self.list.itemPrimaryTextColor
        var secondary = self.list.itemSecondaryTextColor
        if alkuGramContrast(primary, row) < 4.5 {
            primary = UIColor(rgb: 0x14161A)
            secondary = UIColor(rgb: 0x3A3E46)
        }
        // Keep the accent legible on the tinted rows; a pale accent on a light theme falls back to text color.
        let accent = alkuGramContrast(palette.accent, row) >= 2.6 ? palette.accent : primary
        let onAccent = alkuGramContrast(accent, .white) >= 3.0 ? UIColor.white : UIColor(rgb: 0x14161A)
        let separator = primary.withAlphaComponent(0.14)
        let list = self.list.withUpdated(
            blocksBackgroundColor: self.list.blocksBackgroundColor.mixedWith(palette.wash, alpha: tintAmount),
            modalBlocksBackgroundColor: self.list.modalBlocksBackgroundColor.mixedWith(palette.wash, alpha: tintAmount),
            plainBackgroundColor: self.list.plainBackgroundColor.mixedWith(palette.wash, alpha: tintAmount),
            modalPlainBackgroundColor: self.list.modalPlainBackgroundColor.mixedWith(palette.wash, alpha: tintAmount),
            itemPrimaryTextColor: primary,
            itemSecondaryTextColor: secondary,
            itemAccentColor: accent,
            itemHighlightedColor: accent,
            itemBlocksBackgroundColor: row,
            itemModalBlocksBackgroundColor: row,
            itemHighlightedBackgroundColor: row.mixedWith(primary, alpha: 0.08),
            itemBlocksSeparatorColor: separator,
            itemPlainSeparatorColor: separator,
            sectionHeaderTextColor: secondary,
            freeTextColor: secondary,
            itemCheckColors: self.list.itemCheckColors.withUpdated(fillColor: accent, foregroundColor: onAccent)
        )
        let menu = self.contextMenu.withUpdated(
            backgroundColor: row,
            itemBackgroundColor: row,
            itemHighlightedBackgroundColor: row.mixedWith(primary, alpha: 0.08),
            primaryColor: primary,
            secondaryColor: secondary
        )
        let sheet = self.actionSheet.withUpdated(
            opaqueItemBackgroundColor: row,
            itemBackgroundColor: row,
            standardActionTextColor: primary,
            primaryTextColor: primary,
            secondaryTextColor: secondary
        )
        return PresentationTheme(
            name: self.name,
            index: self.index,
            referenceTheme: self.referenceTheme,
            overallDarkAppearance: self.overallDarkAppearance,
            intro: self.intro,
            passcode: self.passcode,
            rootController: self.rootController,
            list: list,
            chatList: self.chatList,
            chat: self.chat,
            actionSheet: sheet,
            contextMenu: menu,
            inAppNotification: self.inAppNotification,
            chart: self.chart,
            preview: self.preview
        )
    }
}

private func alkuGramContrast(_ first: UIColor, _ second: UIColor) -> CGFloat {
    let left = alkuGramLuminance(first)
    let right = alkuGramLuminance(second)
    return (max(left, right) + 0.05) / (min(left, right) + 0.05)
}

private func alkuGramLuminance(_ color: UIColor) -> CGFloat {
    var red: CGFloat = 0.0
    var green: CGFloat = 0.0
    var blue: CGFloat = 0.0
    let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
    resolved.getRed(&red, green: &green, blue: &blue, alpha: nil)
    func channel(_ value: CGFloat) -> CGFloat {
        return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
}

private enum AlkuGramCardPaletteMatcher {
    private static let dark: [UIColor] = [UInt32(0x3ab5cc), 0x32d74b, 0xff9f0b, 0xff325a, 0xbf5af2, 0x7977ff, 0x73aaed, 0xffb07a, 0xb76c78, 0x9689d1, 0xe572cc, 0x6ba07a, 0x338fcc].map { UIColor(rgb: $0) }
    private static let light: [UIColor] = [UInt32(0x31afc7), 0x35c759, 0xff9500, 0xff2c55, 0xaf52de, 0x5856d7, 0x73aaed, 0xffb07a, 0xb76c78, 0x9689d1, 0xe572cc, 0x6ba07a, 0x338fcc].map { UIColor(rgb: $0) }

    static func accent(from image: UIImage?, isDark: Bool) -> UIColor {
        let palette = isDark ? self.dark : self.light
        guard let sample = image?.alkuGramMostVividColor() else {
            return palette[0]
        }
        return palette.min(by: { $0.alkuGramDistance(to: sample) < $1.alkuGramDistance(to: sample) }) ?? palette[0]
    }
}

private extension UIColor {
    var alkuGramChroma: CGFloat {
        var hue: CGFloat = 0.0
        var saturation: CGFloat = 0.0
        var brightness: CGFloat = 0.0
        self.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return saturation * brightness
    }

    var alkuGramIsLight: Bool {
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        self.getRed(&red, green: &green, blue: &blue, alpha: nil)
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.72
    }

    func alkuGramDistance(to other: UIColor) -> CGFloat {
        var left = (red: CGFloat(0.0), green: CGFloat(0.0), blue: CGFloat(0.0), alpha: CGFloat(0.0))
        var right = left
        self.getRed(&left.red, green: &left.green, blue: &left.blue, alpha: &left.alpha)
        other.getRed(&right.red, green: &right.green, blue: &right.blue, alpha: &right.alpha)
        let red = left.red - right.red
        let green = left.green - right.green
        let blue = left.blue - right.blue
        return red * red + green * green + blue * blue
    }
}

private extension UIImage {
    func alkuGramMostVividColor() -> UIColor? {
        let width = 12
        let height = 12
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = self.cgImage else {
            return nil
        }
        context.interpolationQuality = .low
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else {
            return nil
        }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var best: (score: CGFloat, color: UIColor)?
        for index in 0 ..< (width * height) {
            let offset = index * 4
            let red = CGFloat(pixels[offset]) / 255.0
            let green = CGFloat(pixels[offset + 1]) / 255.0
            let blue = CGFloat(pixels[offset + 2]) / 255.0
            let alpha = CGFloat(pixels[offset + 3]) / 255.0
            guard alpha > 0.5 else {
                continue
            }
            let maxChannel = max(red, green, blue)
            let minChannel = min(red, green, blue)
            let saturation = maxChannel == 0.0 ? 0.0 : (maxChannel - minChannel) / maxChannel
            let score = saturation * maxChannel
            if score > (best?.score ?? -1.0) {
                best = (score, UIColor(red: red, green: green, blue: blue, alpha: 1.0))
            }
        }
        return best?.color
    }
}

/// The slow liquid motion of a MyTonWallet card: the artwork shifts inside a fixed outline.
private final class AlkuGramCardMotionView: UIView {
    var image: UIImage?
    var time: Double = 0.0
    var seed: Double = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.backgroundColor = .clear
        self.isOpaque = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let image = self.image else {
            return
        }
        let size = self.bounds.size
        guard size.width > 1.0, size.height > 1.0 else {
            return
        }
        // One strip per point. Twenty-eight wide bands read as cut steps; a point-tall band follows the wave.
        let strips = min(180, max(96, Int(ceil(size.height))))
        let phase = self.seed * 2.0 * Double.pi
        let amount = 15.0 * size.width / 400.0
        // The wave shifts each strip by up to 2 * amount; draw the art that much larger so a shifted
        // strip never uncovers its edge (that showed the card face behind as a blue staircase).
        let overscan = CGFloat(amount) * 2.0 + 1.0
        let artRect = CGRect(x: -overscan, y: -overscan, width: size.width + overscan * 2.0, height: size.height + overscan * 2.0)
        for index in 0 ..< strips {
            let y0 = size.height * CGFloat(index) / CGFloat(strips)
            let y1 = size.height * CGFloat(index + 1) / CGFloat(strips)
            let uvY = (Double(index) + 0.5) / Double(strips)
            let envelope = sin(.pi * uvY)
            let waveX = sin(self.time * 0.7 + uvY * 5.0 + phase) - sin(uvY * 5.0 + phase)
            let waveY = sin(self.time * 0.53 + 0.5 * 4.0 + phase) - sin(0.5 * 4.0 + phase)
            let dx = CGFloat(waveX * envelope) * amount
            let dy = CGFloat(waveY * envelope) * amount
            UIGraphicsGetCurrentContext()?.saveGState()
            UIBezierPath(rect: CGRect(x: 0.0, y: y0, width: size.width, height: y1 - y0 + 0.5)).addClip()
            image.draw(in: artRect.offsetBy(dx: dx, dy: dy))
            UIGraphicsGetCurrentContext()?.restoreGState()
        }
    }
}

/// Draws a skin over the card face. The artwork breathes with MyTonWallet's wave, and a tilt
/// sends a shine across the face the way their card does.
public final class AlkuGramCardSkinView: UIView {
    private let artView = UIImageView()
    private let motionView = AlkuGramCardMotionView()
    private let legibilityLayer = CALayer()
    private let sheenLayer = CAGradientLayer()
    private let edgeLayer = CAGradientLayer()
    private let edgeMaskLayer = CAShapeLayer()

    public private(set) var skin: AlkuGramCardSkin = .standard
    private var cornerRadius: CGFloat = 0.0
    private var tiltX: Double = 0.0
    private var tiltY: Double = 0.0
    private var rotation: Double = 0.0
    private var motionTime: Double = 0.0
    private var shinePosition: CGFloat = 1.0
    private var shineProgress: CGFloat = 0.0
    private var shineDirection: CGFloat = 1.0
    private var shineAnimating = false
    private var tiltTravel: Double = 0.0
    private var previousTiltX: Double = 0.0

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }
        self.artView.contentMode = .scaleAspectFill
        self.artView.clipsToBounds = true
        self.addSubview(self.artView)
        self.addSubview(self.motionView)

        self.legibilityLayer.backgroundColor = UIColor(white: 0.0, alpha: 0.24).cgColor
        self.layer.addSublayer(self.legibilityLayer)

        self.sheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.sheenLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.sheenLayer.colors = [
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.32).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor
        ]
        self.sheenLayer.locations = [0.0, 0.38, 0.5, 0.62, 1.0]
        self.sheenLayer.compositingFilter = "overlayBlendMode"
        self.layer.addSublayer(self.sheenLayer)

        self.edgeLayer.type = .conic
        self.edgeLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.edgeLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.edgeMaskLayer.fillColor = nil
        self.edgeMaskLayer.strokeColor = UIColor.white.cgColor
        self.edgeLayer.mask = self.edgeMaskLayer
        self.layer.addSublayer(self.edgeLayer)

        self.isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(skin: AlkuGramCardSkin, nftArt: UIImage?, size: CGSize, cornerRadius: CGFloat) {
        self.skin = skin
        self.cornerRadius = cornerRadius
        self.layer.cornerRadius = cornerRadius

        var edgeColor: UIColor = UIColor(white: 1.0, alpha: 0.55)
        switch skin {
        case .standard:
            self.isHidden = true
            self.artView.image = nil
            self.motionView.image = nil
            return
        case let .design(id):
            guard let design = AlkuGramCardDesign.with(id: id) else {
                self.isHidden = true
                return
            }
            if self.artView.image == nil || self.artView.bounds.size != size || self.accessibilityIdentifier != id {
                self.artView.image = design.image(size: size)
                self.accessibilityIdentifier = id
            }
            self.legibilityLayer.isHidden = true
            edgeColor = design.accent.withAlphaComponent(0.7)
        case let .mtwCard(nftAddress, _, cardType, _):
            self.artView.image = nftArt ?? AlkuGramMtwCardArtwork.image(attributes: AlkuGramCardSkinStore.shared.traits, cardType: cardType)
            self.accessibilityIdentifier = nftAddress
            self.legibilityLayer.isHidden = true
            switch cardType {
            case "gold":
                edgeColor = UIColor(rgb: 0xffd67a)
            case "platinum":
                edgeColor = UIColor(rgb: 0xe8eef7)
            case "silver":
                edgeColor = UIColor(rgb: 0xf5f5f5)
            case "black":
                edgeColor = UIColor(rgb: 0x9aa3b2)
            case "radioactive":
                edgeColor = UIColor(rgb: 0x5ce850)
            default:
                edgeColor = UIColor(white: 1.0, alpha: 0.6)
            }
        }
        self.isHidden = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bounds = CGRect(origin: .zero, size: size)
        self.artView.frame = bounds
        self.motionView.frame = bounds
        self.motionView.image = self.artView.image
        self.edgeLayer.isHidden = false
        self.motionView.seed = self.motionSeed(self.accessibilityIdentifier ?? "")
        self.motionView.setNeedsDisplay()
        self.legibilityLayer.frame = bounds
        self.edgeLayer.frame = bounds
        self.edgeLayer.colors = [
            edgeColor.withAlphaComponent(0.0).cgColor,
            edgeColor.cgColor,
            edgeColor.withAlphaComponent(0.0).cgColor,
            edgeColor.withAlphaComponent(0.0).cgColor,
            edgeColor.cgColor,
            edgeColor.withAlphaComponent(0.0).cgColor
        ]
        self.edgeLayer.locations = [0.0, 0.12, 0.25, 0.5, 0.62, 0.75]
        let unit = size.width / 370.0
        self.edgeMaskLayer.lineWidth = 1.5 * unit
        self.edgeMaskLayer.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.75 * unit, dy: 0.75 * unit), cornerRadius: max(0.0, cornerRadius - 0.75 * unit)).cgPath
        self.edgeMaskLayer.frame = bounds
        CATransaction.commit()
        self.layoutSheen()
    }

    /// Called every frame from the card's render loop with the same tilt it gives the Metal reflection.
    /// `motionTime` is the card's own clock; zero means the wave stays still.
    public func updateTilt(highlightTiltX: Double, highlightTiltY: Double, reflectionRotation: Double, motionTime: Double) {
        guard !self.isHidden else {
            return
        }
        let dt = min(0.05, max(0.0, motionTime - self.motionTime))
        self.motionTime = motionTime
        self.tiltX = highlightTiltX
        self.tiltY = highlightTiltY
        self.rotation = reflectionRotation
        // The sticker card stays still: the wave would bend the character.
        var isStillSkin = false
        if case .design(id: "kurumi") = self.skin {
            isStillSkin = true
        }
        if motionTime == 0.0 || self.motionView.image == nil || isStillSkin {
            self.motionView.isHidden = true
            self.artView.isHidden = false
            if case .mtwCard = self.skin, motionTime != 0.0 {
                self.advanceShine(dt: dt, tiltX: highlightTiltX)
            }
        } else {
            self.motionView.isHidden = false
            // The still art stays underneath, so nothing behind the skin can show through the wave.
            self.artView.isHidden = false
            if abs(motionTime - self.motionView.time) >= 1.0 / 30.0 {
                self.motionView.time = motionTime
                self.motionView.setNeedsDisplay()
            }
            self.advanceShine(dt: dt, tiltX: highlightTiltX)
        }
        self.layoutSheen()
    }

    private func advanceShine(dt: Double, tiltX: Double) {
        let delta = tiltX - self.previousTiltX
        self.previousTiltX = tiltX
        if self.shineAnimating {
            self.shineProgress += CGFloat(dt) / 0.9
            if self.shineProgress >= 1.0 {
                self.shinePosition = -self.shineDirection
                self.shineAnimating = false
                self.tiltTravel = 0.0
            } else {
                let progress = self.shineProgress
                let eased = progress * progress * (3.0 - 2.0 * progress)
                self.shinePosition = self.shineDirection * (1.0 - 2.0 * eased)
            }
            return
        }
        self.tiltTravel += delta
        guard abs(self.tiltTravel) > 0.12 else {
            return
        }
        self.shineDirection = self.tiltTravel > 0.0 ? 1.0 : -1.0
        self.shinePosition = self.shineDirection
        self.shineProgress = 0.0
        self.shineAnimating = true
        self.tiltTravel = 0.0
    }

    private func motionSeed(_ text: String) -> Double {
        var hash: UInt32 = 2166136261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash &*= 16777619
        }
        return Double(hash % 65536) / 65536.0
    }

    private func layoutSheen() {
        let size = self.bounds.size
        guard size.width > 0.0 else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let travel = self.shineAnimating ? self.shinePosition : CGFloat(self.tiltY / 0.3)
        let offsetX = travel * size.width * 0.7
        let offsetY = (self.shineAnimating ? self.shinePosition * 0.35 : CGFloat(self.tiltX / 0.2)) * size.height * 0.6
        self.sheenLayer.frame = CGRect(x: -size.width * 0.5 + offsetX, y: -size.height * 0.5 + offsetY, width: size.width * 2.0, height: size.height * 2.0)
        self.edgeLayer.endPoint = CGPoint(x: 0.5 + 0.5 * cos(CGFloat(self.rotation)), y: 0.5 + 0.5 * sin(CGFloat(self.rotation)))
        CATransaction.commit()
    }
}

/// AlkuGram: what the account's own card carries on its face. 13.1's gift stickers (placed from the Collections
/// grid, published with the card, so others see them) or AlkuGram's animated Telegram gifts (placed from the
/// Telegram Gifts tab).
public enum AlkuGramCardDecoration: String {
    case stickers
    case animatedGifts
}

public final class AlkuGramCardDecorationStore {
    public static let shared = AlkuGramCardDecorationStore()
    public static let didChangeNotification = Notification.Name("AlkuGramCardDecorationStoreDidChange")

    private let defaultsKey = "alkugram.walletCardDecoration"

    public var current: AlkuGramCardDecoration {
        get {
            return UserDefaults.standard.string(forKey: self.defaultsKey).flatMap(AlkuGramCardDecoration.init(rawValue:)) ?? .stickers
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: self.defaultsKey)
            NotificationCenter.default.post(name: AlkuGramCardDecorationStore.didChangeNotification, object: nil)
        }
    }
}
