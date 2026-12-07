import Foundation
import UIKit

/// White sprites (tinted on demand) shared by the snow and the decorations, drawn once as in the plugin.
final class AlkuGramFestiveSprites {
    static let shared = AlkuGramFestiveSprites()

    let bokeh: CGImage
    let grain: CGImage
    /// Three crystal variants.
    let crystals: [CGImage]
    let sparkle: CGImage

    private var tinted: [TintKey: CGImage] = [:]
    private var bulbs: [RGB: CGImage] = [:]

    private struct TintKey: Hashable {
        let image: ObjectIdentifier
        let color: RGB
    }

    private init() {
        self.bokeh = AlkuGramFestiveSprites.radial(size: 96, stops: [(255, 0.00), (230, 0.14), (155, 0.30), (78, 0.50), (28, 0.70), (7, 0.87), (0, 1.00)])
        self.grain = AlkuGramFestiveSprites.radial(size: 64, stops: [(255, 0.00), (245, 0.24), (180, 0.44), (72, 0.66), (16, 0.84), (0, 1.00)])
        self.crystals = (0 ..< 3).map { AlkuGramFestiveSprites.crystal(size: 128, variant: $0) }
        self.sparkle = AlkuGramFestiveSprites.makeSparkle(size: 32)
    }

    /// The sprite with its white replaced by `color` (the plugin's LightingColorFilter(mul, 0)).
    func tinted(_ image: CGImage, _ color: RGB) -> CGImage {
        if color == RGB(255, 255, 255) {
            return image
        }
        let key = TintKey(image: ObjectIdentifier(image), color: color)
        if let current = self.tinted[key] {
            return current
        }
        let result = AlkuGramFestiveSprites.draw(width: image.width, height: image.height) { c, size in
            c.draw(image, in: CGRect(origin: .zero, size: size))
            c.setBlendMode(.sourceIn)
            c.setFillColor(color.cgColor(255))
            c.fill(CGRect(origin: .zero, size: size))
        }
        self.tinted[key] = result
        return result
    }

    /// A garland bulb: a tinted bokeh aura, a coloured core and a white highlight.
    func bulb(_ color: RGB) -> CGImage {
        if let current = self.bulbs[color] {
            return current
        }
        let aura = self.tinted(self.bokeh, color)
        let result = AlkuGramFestiveSprites.draw(width: 64, height: 64) { c, size in
            let half = size.width * 0.5
            let coreR = half * 0.275
            c.setAlpha(185.0 / 255.0)
            c.draw(aura, in: CGRect(origin: .zero, size: size))
            c.setAlpha(1.0)
            c.setFillColor(color.cgColor(235))
            c.fillEllipse(in: CGRect(x: half - coreR, y: half - coreR, width: coreR * 2.0, height: coreR * 2.0))
            let hi = coreR * 0.45
            c.setFillColor(UIColor(white: 1.0, alpha: 220.0 / 255.0).cgColor)
            c.fillEllipse(in: CGRect(x: half - hi, y: half - hi, width: hi * 2.0, height: hi * 2.0))
        }
        self.bulbs[color] = result
        return result
    }

    static func draw(width: Int, height: Int, _ f: (CGContext, CGSize) -> Void) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            f(context.cgContext, size)
        }
        return image.cgImage!
    }

    private static func radial(size: Int, stops: [(Int, CGFloat)]) -> CGImage {
        return AlkuGramFestiveSprites.draw(width: size, height: size) { c, s in
            let colors = stops.map { UIColor(white: 1.0, alpha: CGFloat($0.0) / 255.0).cgColor } as CFArray
            let locations = stops.map { $0.1 }
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) else {
                return
            }
            let center = CGPoint(x: s.width * 0.5, y: s.height * 0.5)
            c.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: s.width * 0.5, options: [])
        }
    }

    private static func crystalArm(_ c: CGContext, cx: CGFloat, cy: CGFloat, angle: CGFloat, armLength: CGFloat, variant: Int) {
        let ca = cos(angle)
        let sa = sin(angle)
        c.move(to: CGPoint(x: cx, y: cy))
        c.addLine(to: CGPoint(x: cx + ca * armLength, y: cy + sa * armLength))
        let branches: [(CGFloat, CGFloat, CGFloat)]
        switch variant {
        case 0:
            branches = [(0.38, 0.24, 0.92), (0.64, 0.21, 0.90), (0.84, 0.11, 0.85)]
        case 1:
            branches = [(0.30, 0.16, 1.00), (0.50, 0.27, 0.92), (0.70, 0.19, 0.88), (0.87, 0.10, 0.82)]
        default:
            branches = [(0.44, 0.23, 1.02), (0.76, 0.18, 0.86)]
        }
        for (pos, len, branchAngle) in branches {
            let bx = cx + ca * armLength * pos
            let by = cy + sa * armLength * pos
            let bl = armLength * len
            for sign: CGFloat in [-1.0, 1.0] {
                let a = angle + sign * branchAngle
                c.move(to: CGPoint(x: bx, y: by))
                c.addLine(to: CGPoint(x: bx + cos(a) * bl, y: by + sin(a) * bl))
            }
        }
    }

    private static func crystal(size: Int, variant: Int) -> CGImage {
        return AlkuGramFestiveSprites.draw(width: size, height: size) { c, s in
            let half = s.width * 0.5
            let glow = [UIColor(white: 1.0, alpha: 58.0 / 255.0).cgColor, UIColor(white: 1.0, alpha: 26.0 / 255.0).cgColor, UIColor(white: 1.0, alpha: 7.0 / 255.0).cgColor, UIColor(white: 1.0, alpha: 0.0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glow, locations: [0.0, 0.35, 0.72, 1.0]) {
                let center = CGPoint(x: half, y: half)
                c.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: half, options: [])
            }
            let armLength = s.width * 0.40
            c.setLineCap(.round)
            for (alpha, width) in [(65, s.width * 0.062), (245, s.width * 0.025)] {
                c.setStrokeColor(UIColor(white: 1.0, alpha: CGFloat(alpha) / 255.0).cgColor)
                c.setLineWidth(width)
                for i in 0 ..< 6 {
                    AlkuGramFestiveSprites.crystalArm(c, cx: half, cy: half, angle: CGFloat(i) * .pi / 3.0, armLength: armLength, variant: variant)
                }
                let ringR = armLength * (variant != 2 ? 0.26 : 0.34)
                for i in 0 ..< 6 {
                    let a1 = CGFloat(i) * .pi / 3.0
                    let a2 = CGFloat(i + 1) * .pi / 3.0
                    c.move(to: CGPoint(x: half + cos(a1) * ringR, y: half + sin(a1) * ringR))
                    c.addLine(to: CGPoint(x: half + cos(a2) * ringR, y: half + sin(a2) * ringR))
                }
                c.strokePath()
            }
            let r = s.width * 0.026
            c.setFillColor(UIColor.white.cgColor)
            c.fillEllipse(in: CGRect(x: half - r, y: half - r, width: r * 2.0, height: r * 2.0))
        }
    }

    private static func makeSparkle(size: Int) -> CGImage {
        return AlkuGramFestiveSprites.draw(width: size, height: size) { c, s in
            let half = s.width * 0.5
            let arm = s.width * 0.42
            let d = arm * 0.55
            c.setLineCap(.round)
            c.setLineWidth(max(1.0, arm * 0.22))
            c.setStrokeColor(UIColor.white.cgColor)
            c.move(to: CGPoint(x: half - arm, y: half))
            c.addLine(to: CGPoint(x: half + arm, y: half))
            c.move(to: CGPoint(x: half, y: half - arm))
            c.addLine(to: CGPoint(x: half, y: half + arm))
            c.strokePath()
            c.setStrokeColor(UIColor(white: 1.0, alpha: 166.0 / 255.0).cgColor)
            c.move(to: CGPoint(x: half - d, y: half - d))
            c.addLine(to: CGPoint(x: half + d, y: half + d))
            c.move(to: CGPoint(x: half - d, y: half + d))
            c.addLine(to: CGPoint(x: half + d, y: half - d))
            c.strokePath()
        }
    }
}
