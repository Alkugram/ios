import UIKit
import SwiftUI
import Display

/// AlkuGram: paints a MyTonWallet card from the NFT's own traits. The preview image is a
/// poster that already contains a title, a sample balance and a badge, so it is never
/// the card face. On iOS 16+ the face is MyTonWallet's own renderer (recipes, texture,
/// spots, shine). Older systems get a local approximation of the same traits.
public enum AlkuGramMtwCardArtwork {
    private static var cache: [String: UIImage] = [:]

    public static func normalized(_ attributes: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in attributes where !value.isEmpty {
            result[key.lowercased()] = value
        }
        return result
    }

    public static func image(attributes: [String: String], cardType: String) -> UIImage {
        let traits = self.normalized(attributes)
        let key = cardType + "|" + traits.keys.sorted().map { "\($0)=\(traits[$0] ?? "")" }.joined(separator: ";")
        if let cached = self.cache[key] {
            return cached
        }
        if Thread.isMainThread, #available(iOS 16.0, *), let official = MainActor.assumeIsolated({ self.officialImage(attributes: traits, cardType: cardType) }) {
            if self.cache.count > 32 {
                self.cache.removeAll(keepingCapacity: true)
            }
            self.cache[key] = official
            return official
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400.0, height: 232.0), format: format)
        let image = renderer.image { rendererContext in
            self.draw(traits: traits, cardType: cardType, in: rendererContext.cgContext)
        }
        if self.cache.count > 32 {
            self.cache.removeAll(keepingCapacity: true)
        }
        self.cache[key] = image
        return image
    }

    /// MyTonWallet's renderer: the same recipe, texture paths, spots and border shine as their iOS card.
    @available(iOS 16.0, *)
    @MainActor
    private static func officialImage(attributes: [String: String], cardType: String) -> UIImage? {
        guard let library = try? CardBackgroundLibrary.shared.get() else {
            return nil
        }
        var chosen: [String: String] = [:]
        for attribute in library.attributes {
            let raw = attributes[attribute.name.lowercased()] ?? ""
            if let match = self.match(raw, options: attribute.options) {
                chosen[attribute.name] = match
            } else if attribute.name == "Card Type", let match = self.match(cardType, options: attribute.options) {
                chosen[attribute.name] = match
            } else if let fallback = self.fallback(attribute, chosen: chosen) {
                chosen[attribute.name] = fallback
            } else {
                return nil
            }
        }
        guard let seed = try? CardBackgroundSeed(traits: chosen, attributes: library.attributes),
              let base = try? CardBackgroundRenderer.shared.image(seed: seed, resolution: .full, showContrast: true) else {
            return nil
        }
        let shineRenderer = ImageRenderer(content: CardBackgroundShine(seed: seed, library: library).frame(width: 400.0, height: 232.0))
        shineRenderer.scale = base.scale
        shineRenderer.isOpaque = false
        guard let shine = shineRenderer.uiImage else {
            return base
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = base.scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: base.size, format: format).image { _ in
            base.draw(at: .zero)
            shine.draw(at: .zero)
        }
    }

    private static func match(_ raw: String, options: [String]) -> String? {
        if options.contains(raw) {
            return raw
        }
        let folded = raw.lowercased()
        if let option = options.first(where: { $0.lowercased() == folded }) {
            return option
        }
        let words = self.words(raw)
        guard !words.isEmpty else {
            return nil
        }
        return options.first { self.words($0) == words }
    }

    private static func fallback(_ attribute: CardBackgroundAttribute, chosen: [String: String]) -> String? {
        let options = attribute.options
        switch attribute.name {
        case "Background", "Shine":
            return options.first { !$0.contains("Premium") && !$0.contains("Radioactive") } ?? options.first
        case "Text":
            let type = chosen["Card Type"] ?? ""
            if type.contains("Silver") || type.contains("Gold") {
                return options.first { $0 == "Dark" } ?? options.first
            }
            return options.first { $0 == "Light" } ?? options.first
        case "Texture Color", "Texture Size", "Texture Rotation", "Texture Position X", "Texture Position Y":
            let texture = chosen["Texture Type"] ?? ""
            if texture.contains("Virgin") {
                return options.first { $0.contains("Virgin") } ?? options.first
            }
            return options.first { !$0.contains("Virgin") && !$0.contains("Premium") } ?? options.first
        default:
            if let virgin = options.first(where: { $0.contains("Virgin") }) {
                return virgin
            }
            if let absent = options.first(where: { $0 == "No" }) {
                return absent
            }
            return options.first { !$0.contains("Premium") } ?? options.first
        }
    }

    private static func draw(traits: [String: String], cardType: String, in context: CGContext) {
        let bounds = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 232.0)
        let type = self.words(self.trait("card type", traits)).isEmpty ? cardType : self.words(self.trait("card type", traits))
        let shine = self.words(self.trait("shine", traits))
        let radioactive = type == "radioactive" || shine == "radioactive" || cardType == "radioactive"
        let standard = type == "standard" || type.isEmpty || radioactive && type != "silver" && type != "gold" && type != "black" && type != "platinum"

        context.saveGState()
        context.addRect(bounds)
        context.clip()
        if standard {
            self.drawStandardBackground(traits: traits, radioactive: radioactive, in: context, bounds: bounds)
            self.drawSpots(traits: traits, in: context, bounds: bounds)
        } else {
            self.drawMetalBackground(type: type, in: context, bounds: bounds)
        }
        self.drawTexture(traits: traits, type: type, in: context, bounds: bounds)
        if !standard {
            self.drawHighlight(type: type, in: context, bounds: bounds)
        }
        self.drawBorder(type: standard ? (radioactive ? "radioactive" : "standard") : type, shine: shine, in: context, bounds: bounds)
        context.restoreGState()
    }

    private static func drawStandardBackground(traits: [String: String], radioactive: Bool, in context: CGContext, bounds: CGRect) {
        let name = self.words(self.trait("background", traits))
        let colors: [UIColor]
        if radioactive || name == "radioactive" {
            colors = [UIColor(rgb: 0xB6FF8A), UIColor(rgb: 0x21C45A)]
        } else {
            colors = self.backgroundColors[name] ?? [UIColor(rgb: 0xF4F1EA), UIColor(rgb: 0xD7D2C8)]
        }
        self.fillLinear(colors: colors, in: context, bounds: bounds, horizontal: name == "sea" || name == "rainbow")
    }

    private static func drawMetalBackground(type: String, in context: CGContext, bounds: CGRect) {
        switch type {
        case "gold":
            self.fillLinear(colors: [UIColor(rgb: 0xC4842B), UIColor(rgb: 0xFFE07A), UIColor(rgb: 0xE2B34A)], in: context, bounds: bounds, horizontal: false)
        case "black":
            context.setFillColor(UIColor(rgb: 0x050505).cgColor)
            context.fill(bounds)
            self.fillRadial(color: UIColor(rgb: 0x3A4060), center: CGPoint(x: 40.0, y: 250.0), radius: 220.0, in: context)
        case "platinum":
            context.setFillColor(UIColor(rgb: 0x393A3F).cgColor)
            context.fill(bounds)
            self.fillRadial(color: UIColor(rgb: 0x12141C), center: CGPoint(x: 20.0, y: 260.0), radius: 210.0, in: context)
        default:
            self.fillLinear(colors: [UIColor(rgb: 0xF7F7F8), UIColor(rgb: 0xC4C5C8), UIColor(rgb: 0xE6E7E9)], in: context, bounds: bounds, horizontal: false)
        }
    }

    private static func drawTexture(traits: [String: String], type: String, in context: CGContext, bounds: CGRect) {
        let texture = self.words(self.trait("texture type", traits))
        if texture.isEmpty || texture == "virgin" {
            return
        }
        let rotation = self.number(self.trait("texture rotation", traits)) * .pi / 180.0
        let scale = max(0.45, min(1.8, (self.number(self.trait("texture size", traits)) == 0.0 ? 900.0 : self.number(self.trait("texture size", traits))) / 900.0))
        let shiftX = self.number(self.trait("texture position x", traits)) / 100.0
        let shiftY = self.number(self.trait("texture position y", traits)) / 100.0
        let color = self.textureColor(traits: traits, type: type)
        context.saveGState()
        context.translateBy(x: bounds.midX + (shiftX - 0.5) * 80.0, y: bounds.midY + (shiftY - 0.5) * 40.0)
        context.rotate(by: -rotation)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        if type == "gold" {
            context.setAlpha(0.72)
        }
        let spacing: CGFloat
        let amplitude: CGFloat
        switch texture {
        case "intensive", "double":
            spacing = 7.0
            amplitude = 5.0
        case "desert", "moderate":
            spacing = 16.0
            amplitude = 10.0
        case "stretchy 1", "stretchy 2", "arched":
            spacing = 14.0
            amplitude = 12.0
        default:
            spacing = 9.0
            amplitude = 6.0
        }
        if texture == "desert" || texture == "moderate" {
            self.fillBands(color: color.withAlphaComponent(0.35), spacing: spacing, amplitude: amplitude, in: context, bounds: bounds.insetBy(dx: -40.0, dy: -40.0))
        } else {
            self.strokeWaves(color: color.withAlphaComponent(type == "black" || type == "platinum" ? 0.55 : 0.7), spacing: spacing, amplitude: amplitude, in: context, bounds: bounds.insetBy(dx: -40.0, dy: -40.0))
        }
        context.restoreGState()
    }

    private static func drawSpots(traits: [String: String], in context: CGContext, bounds: CGRect) {
        for ordinal in ["first", "second", "third"] {
            let colorName = self.words(self.trait("\(ordinal) spot color", traits))
            let position = self.words(self.trait("\(ordinal) spot position", traits))
            if colorName.isEmpty || colorName == "no" || position == "no" {
                continue
            }
            let color = self.spotColors[colorName] ?? UIColor(rgb: 0x7AA2FF)
            let center = self.spotCenter(position, bounds: bounds, ordinal: ordinal)
            self.fillRadial(color: color, center: center, radius: 110.0, in: context)
        }
    }

    private static func drawHighlight(type: String, in context: CGContext, bounds: CGRect) {
        let center = type == "black" ? CGPoint(x: 300.0, y: 8.0) : CGPoint(x: 270.0, y: 4.0)
        self.fillRadial(color: UIColor(white: 1.0, alpha: type == "black" ? 0.55 : 0.85), center: center, radius: type == "black" ? 90.0 : 70.0, in: context)
    }

    private static func drawBorder(type: String, shine: String, in context: CGContext, bounds: CGRect) {
        let colors: [UIColor]
        switch type {
        case "radioactive":
            colors = [UIColor(rgb: 0x97FF9B), UIColor(rgb: 0x97FF9B)]
        case "black":
            colors = [UIColor(white: 1.0, alpha: 0.08), UIColor(white: 1.0, alpha: 0.28)]
        case "platinum":
            colors = [UIColor(rgb: 0x77777F), UIColor.white]
        case "gold":
            colors = [UIColor(rgb: 0x4C3403), UIColor(rgb: 0xFFE7A3)]
        case "silver":
            colors = [UIColor(rgb: 0x6E6E6E), UIColor(rgb: 0xFFFFFF)]
        default:
            colors = [UIColor(rgb: 0x8C94B0).withAlphaComponent(0.45), UIColor.white.withAlphaComponent(0.8)]
        }
        let path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), cornerRadius: 26.0)
        context.saveGState()
        context.addPath(path.cgPath)
        context.setLineWidth(type == "black" ? 2.4 : 1.8)
        context.replacePathWithStrokedPath()
        context.clip()
        let horizontal = shine == "left" || shine == "right"
        self.fillLinear(colors: colors, in: context, bounds: bounds, horizontal: horizontal)
        context.restoreGState()
    }

    private static func strokeWaves(color: UIColor, spacing: CGFloat, amplitude: CGFloat, in context: CGContext, bounds: CGRect) {
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(0.7)
        context.setLineJoin(.round)
        var y = bounds.minY
        while y < bounds.maxY + amplitude {
            context.move(to: CGPoint(x: bounds.minX, y: y))
            var x = bounds.minX
            while x <= bounds.maxX {
                context.addLine(to: CGPoint(x: x, y: y + sin(x / 22.0 + y / 40.0) * amplitude))
                x += 4.0
            }
            y += spacing
        }
        context.strokePath()
    }

    private static func fillBands(color: UIColor, spacing: CGFloat, amplitude: CGFloat, in context: CGContext, bounds: CGRect) {
        context.setFillColor(color.cgColor)
        var y = bounds.minY
        while y < bounds.maxY {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: bounds.minX, y: y))
            var x = bounds.minX
            while x <= bounds.maxX {
                path.addLine(to: CGPoint(x: x, y: y + sin(x / 30.0) * amplitude))
                x += 6.0
            }
            path.addLine(to: CGPoint(x: bounds.maxX, y: y + spacing * 0.45))
            path.addLine(to: CGPoint(x: bounds.minX, y: y + spacing * 0.45))
            path.close()
            context.addPath(path.cgPath)
            y += spacing
        }
        context.fillPath()
    }

    private static func fillLinear(colors: [UIColor], in context: CGContext, bounds: CGRect, horizontal: Bool) {
        let locations = colors.enumerated().map { CGFloat($0.offset) / CGFloat(max(colors.count - 1, 1)) }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { $0.cgColor } as CFArray, locations: locations) else {
            return
        }
        let start = horizontal ? CGPoint(x: bounds.minX, y: bounds.midY) : CGPoint(x: bounds.midX, y: bounds.minY)
        let end = horizontal ? CGPoint(x: bounds.maxX, y: bounds.midY) : CGPoint(x: bounds.midX, y: bounds.maxY)
        context.saveGState()
        context.addRect(bounds)
        context.clip()
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
        context.restoreGState()
    }

    private static func fillRadial(color: UIColor, center: CGPoint, radius: CGFloat, in context: CGContext) {
        let colors = [color.cgColor, color.withAlphaComponent(0.0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) else {
            return
        }
        context.saveGState()
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: radius, options: [])
        context.restoreGState()
    }

    private static func textureColor(traits: [String: String], type: String) -> UIColor {
        if type == "platinum" {
            return UIColor(rgb: 0x0A0A10)
        }
        if type == "black" || type == "silver" || type == "gold" {
            return UIColor.white
        }
        let name = self.words(self.trait("texture color", traits))
        return self.textureColors[name] ?? UIColor.white
    }

    private static func spotCenter(_ position: String, bounds: CGRect, ordinal: String) -> CGPoint {
        switch position {
        case "i quarter":
            return CGPoint(x: bounds.width * 0.22, y: bounds.height * 0.28)
        case "ii quarter":
            return CGPoint(x: bounds.width * 0.78, y: bounds.height * 0.28)
        case "iii quarter":
            return CGPoint(x: bounds.width * 0.22, y: bounds.height * 0.74)
        case "iv quarter":
            return CGPoint(x: bounds.width * 0.78, y: bounds.height * 0.74)
        default:
            if ordinal == "second" {
                return CGPoint(x: bounds.midX, y: bounds.height * 0.3)
            }
            if ordinal == "third" {
                return CGPoint(x: bounds.width * 0.7, y: bounds.height * 0.72)
            }
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    private static func trait(_ name: String, _ traits: [String: String]) -> String {
        return traits[name] ?? ""
    }

    private static func words(_ value: String) -> String {
        var result = ""
        for scalar in value.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) || scalar == " " {
            result.unicodeScalars.append(scalar)
        }
        let collapsed = result.split(whereSeparator: { $0 == " " }).joined(separator: " ")
        return collapsed.lowercased()
    }

    private static func number(_ value: String) -> CGFloat {
        let digits = value.filter { $0.isNumber || $0 == "." || $0 == "-" }
        return CGFloat(Double(digits) ?? 0.0)
    }

    private static let backgroundColors: [String: [UIColor]] = [
        "sunset": [UIColor(rgb: 0xF7B267), UIColor(rgb: 0xE15B8D)],
        "sea": [UIColor(rgb: 0x1C6EAE), UIColor(rgb: 0x8FE3EF)],
        "rainbow": [UIColor(rgb: 0xFF8FAB), UIColor(rgb: 0xFFE66D), UIColor(rgb: 0x7BDFF2)],
        "pearl": [UIColor(rgb: 0xF6F3F8), UIColor(rgb: 0xD9D3E4)],
        "mint": [UIColor(rgb: 0xD8FFE8), UIColor(rgb: 0x5DCAA5)],
        "marshmallow": [UIColor(rgb: 0xFFE4F1), UIColor(rgb: 0xF7C8A4)],
        "indigo": [UIColor(rgb: 0x3A2E8C), UIColor(rgb: 0x8D7CFF)],
        "ice": [UIColor(rgb: 0xE7F7FF), UIColor(rgb: 0x8EC9F5)],
        "coral": [UIColor(rgb: 0xFF8A6A), UIColor(rgb: 0xFFD1C2)],
        "banana": [UIColor(rgb: 0xFFE98A), UIColor(rgb: 0xF5C542)]
    ]

    private static let textureColors: [String: UIColor] = [
        "white": .white,
        "dark": UIColor(rgb: 0x1A1A1A),
        "blue": UIColor(rgb: 0x5CB1FF),
        "purple": UIColor(rgb: 0x7A63FF),
        "purple yellow": UIColor(rgb: 0xC9A227)
    ]

    private static let spotColors: [String: UIColor] = [
        "fuchsia": UIColor(rgb: 0xFF04D7),
        "dust": UIColor(rgb: 0x6E7288),
        "white": UIColor(rgb: 0xF4F8FF),
        "toxic": UIColor(rgb: 0xB6F23A),
        "ocean": UIColor(rgb: 0x4BC7FD),
        "lemon": UIColor(rgb: 0xFFE60A),
        "mystical": UIColor(rgb: 0x7B5CFF),
        "emerald": UIColor(rgb: 0x1FCB8A),
        "gray cloud": UIColor(rgb: 0xC5CDD6),
        "golden": UIColor(rgb: 0xF0C14A)
    ]
}
