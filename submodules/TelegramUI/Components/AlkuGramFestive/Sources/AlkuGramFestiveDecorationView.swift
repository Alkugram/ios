import Foundation
import UIKit

/// Which part of the interface a decoration sits on; each is switched separately in the plugin's settings.
public enum AlkuGramFestiveRole {
    /// Not decorated.
    case none
    /// A glass button or field (back, search, menu, the message field, folders).
    case pill
    /// The tab bar.
    case navbar
    /// The big action buttons in a profile.
    case profileButton
    /// The avatar in a profile (a ring around it).
    case avatar
}

/// Festive decoration over a rounded shape: a frost rim, a puffy snow cap, a garland with bulbs, icicles and
/// twinkling sparkles, depending on the style. The owner sets this view's frame to the decorated shape's frame; the
/// drawing reaches outside it (the cap above, the icicles below), so the view does not clip.
public final class AlkuGramFestiveDecorationView: UIView, AlkuGramFestiveHost {
    public let role: AlkuGramFestiveRole

    private let imageLayer = CALayer()
    private var sparkleLayers: [CALayer] = []

    private var shapeSize: CGSize = .zero
    private var cornerRadius: CGFloat?
    private var isDark: Bool = false
    private var renderedKey: RenderKey?
    private var renderedSparkleShift: CGFloat = 0.0

    private static var cache: [RenderKey: (image: CGImage, sparkles: [Sparkle])] = [:]
    private static var cacheOrder: [RenderKey] = []

    struct Sparkle: Equatable {
        var center: CGPoint
        var size: CGFloat
        var baseAlpha: CGFloat
    }

    struct RenderKey: Hashable {
        var role: Int
        var width: Int
        var height: Int
        var cornerRadius: Int
        var isDark: Bool
        var style: Int
        var palette: Int
        var sparkles: Bool
    }

    static let padX: CGFloat = 10.0
    static let padTop: CGFloat = 10.0
    static let padBottom: CGFloat = 14.0

    public init(role: AlkuGramFestiveRole) {
        self.role = role
        super.init(frame: CGRect())
        self.isUserInteractionEnabled = false
        self.imageLayer.contentsGravity = .resize
        self.layer.addSublayer(self.imageLayer)
        AlkuGramFestive.register(self)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Whether this role is turned on in the current settings.
    public static func isActive(role: AlkuGramFestiveRole) -> Bool {
        let settings = AlkuGramFestive.settings
        guard settings.enabled else {
            return false
        }
        switch role {
        case .none:
            return false
        case .pill:
            return settings.glassPillsEnabled
        case .navbar:
            return settings.navbarEnabled
        case .profileButton, .avatar:
            return settings.profileEnabled
        }
    }

    /// - Parameter cornerRadius: nil for a capsule (half the height).
    public func update(size: CGSize, cornerRadius: CGFloat?, isDark: Bool) {
        self.shapeSize = size
        self.cornerRadius = cornerRadius
        self.isDark = isDark
        self.redraw()
    }

    public func alkuGramFestiveDidChange() {
        self.redraw()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        // Core Animation drops the twinkle animations of layers that leave the window.
        if self.window != nil {
            self.renderedKey = nil
            self.redraw()
        }
    }

    private func redraw() {
        let settings = AlkuGramFestive.settings
        let size = self.shapeSize
        guard AlkuGramFestiveDecorationView.isActive(role: self.role), size.width >= 16.0, size.height >= 16.0 else {
            self.isHidden = true
            return
        }
        self.isHidden = false

        let roleIndex: Int
        let drawSparkles: Bool
        switch self.role {
        case .navbar:
            roleIndex = 1
            drawSparkles = settings.decorStyle == 3
        case .pill:
            roleIndex = 2
            drawSparkles = settings.decorStyle == 3 || settings.activeGlow
        case .profileButton:
            roleIndex = 3
            drawSparkles = settings.decorStyle == 3 || settings.activeGlow
        case .avatar:
            roleIndex = 4
            drawSparkles = settings.decorStyle == 3
        case .none:
            return
        }
        // A tall rounded rect (a profile card, the message field with several lines) is drawn once at the height of
        // its two corners and stretched in the middle, where only the straight sides of the rim are: the image stays
        // small, and growing or shrinking the shape never redraws it.
        var renderSize = size
        var stretch: (from: CGFloat, length: CGFloat)?
        if let cornerRadius = self.cornerRadius, cornerRadius >= 8.0 {
            let radius = min(cornerRadius, size.width * 0.5, size.height * 0.5)
            let compactHeight = (radius * 2.0 + 8.0).rounded(.up)
            if size.height > compactHeight + 32.0 {
                renderSize = CGSize(width: size.width, height: compactHeight)
                stretch = (radius, compactHeight - radius * 2.0)
            }
        }
        let key = RenderKey(
            role: roleIndex,
            width: Int((renderSize.width * 2.0).rounded()),
            height: Int((renderSize.height * 2.0).rounded()),
            cornerRadius: self.cornerRadius.flatMap { Int(($0 * 2.0).rounded()) } ?? -1,
            isDark: self.isDark,
            style: max(0, min(3, settings.decorStyle)),
            palette: max(0, min(2, settings.garlandPalette)),
            sparkles: drawSparkles
        )

        let imageFrame = CGRect(x: -AlkuGramFestiveDecorationView.padX, y: -AlkuGramFestiveDecorationView.padTop, width: size.width + AlkuGramFestiveDecorationView.padX * 2.0, height: size.height + AlkuGramFestiveDecorationView.padTop + AlkuGramFestiveDecorationView.padBottom)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.imageLayer.frame = imageFrame
        let imageHeight = renderSize.height + AlkuGramFestiveDecorationView.padTop + AlkuGramFestiveDecorationView.padBottom
        if let stretch {
            self.imageLayer.contentsCenter = CGRect(x: 0.0, y: (AlkuGramFestiveDecorationView.padTop + stretch.from) / imageHeight, width: 1.0, height: stretch.length / imageHeight)
        } else {
            self.imageLayer.contentsCenter = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        }
        let sparkleShift = size.height - renderSize.height
        if key != self.renderedKey || sparkleShift != self.renderedSparkleShift {
            self.renderedSparkleShift = sparkleShift
            self.renderedKey = key
            let rendered: (image: CGImage, sparkles: [Sparkle])
            if let current = AlkuGramFestiveDecorationView.cache[key] {
                rendered = current
            } else {
                rendered = AlkuGramFestiveDecorationView.render(role: self.role, size: renderSize, cornerRadius: self.cornerRadius, isDark: self.isDark, style: key.style, palette: AlkuGramFestivePresets.garlandPalettes[key.palette], drawSparkles: drawSparkles)
                AlkuGramFestiveDecorationView.cache[key] = rendered
                AlkuGramFestiveDecorationView.cacheOrder.append(key)
                if AlkuGramFestiveDecorationView.cacheOrder.count > 48 {
                    AlkuGramFestiveDecorationView.cache.removeValue(forKey: AlkuGramFestiveDecorationView.cacheOrder.removeFirst())
                }
            }
            self.imageLayer.contents = rendered.image
            // The caps of a stretched (contentsCenter) image keep their size only at the image's own scale.
            self.imageLayer.contentsScale = CGFloat(rendered.image.height) / max(1.0, renderSize.height + AlkuGramFestiveDecorationView.padTop + AlkuGramFestiveDecorationView.padBottom)
            // Sparkles on the lower half follow the bottom edge of the stretched shape.
            self.updateSparkles(rendered.sparkles.map { sparkle in
                var sparkle = sparkle
                if sparkle.center.y > renderSize.height * 0.5 {
                    sparkle.center.y += sparkleShift
                }
                return sparkle
            })
        }
        CATransaction.commit()
    }

    private func updateSparkles(_ sparkles: [Sparkle]) {
        while self.sparkleLayers.count > sparkles.count {
            self.sparkleLayers.removeLast().removeFromSuperlayer()
        }
        let image = AlkuGramFestiveSprites.shared.tinted(AlkuGramFestiveSprites.shared.sparkle, RGB(220, 244, 255))
        for (index, sparkle) in sparkles.enumerated() {
            let layer: CALayer
            if index < self.sparkleLayers.count {
                layer = self.sparkleLayers[index]
            } else {
                layer = CALayer()
                layer.contentsGravity = .resize
                self.layer.addSublayer(layer)
                self.sparkleLayers.append(layer)
            }
            layer.contents = image
            let half = sparkle.size * 1.19
            layer.frame = CGRect(x: sparkle.center.x - half, y: sparkle.center.y - half, width: half * 2.0, height: half * 2.0)
            layer.opacity = Float(sparkle.baseAlpha)
            // The plugin's twinkle: 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 2.5 + i * 2.1)).
            layer.removeAnimation(forKey: "twinkle")
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = Float(sparkle.baseAlpha * 0.35)
            animation.toValue = Float(sparkle.baseAlpha)
            animation.duration = .pi / 2.5
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.beginTime = CACurrentMediaTime() - Double(index) * 2.1 / 2.5
            animation.isRemovedOnCompletion = false
            AlkuGramFestivePower.throttle(animation)
            layer.add(animation, forKey: "twinkle")
        }
    }

    // MARK: - Drawing

    private static func render(role: AlkuGramFestiveRole, size: CGSize, cornerRadius: CGFloat?, isDark: Bool, style: Int, palette: [RGB], drawSparkles: Bool) -> (image: CGImage, sparkles: [Sparkle]) {
        let canvasSize = CGSize(width: size.width + AlkuGramFestiveDecorationView.padX * 2.0, height: size.height + AlkuGramFestiveDecorationView.padTop + AlkuGramFestiveDecorationView.padBottom)
        var sparkles: [Sparkle] = []
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = UIScreen.main.scale
        let image = UIGraphicsImageRenderer(size: canvasSize, format: format).image { context in
            let c = context.cgContext
            c.translateBy(x: AlkuGramFestiveDecorationView.padX, y: AlkuGramFestiveDecorationView.padTop)
            if case .avatar = role {
                sparkles = AlkuGramFestiveDecorationView.drawAvatar(c, size: size, style: style, palette: palette, drawSparkles: drawSparkles)
            } else {
                sparkles = AlkuGramFestiveDecorationView.drawPill(c, size: size, cornerRadius: cornerRadius, isNavbar: role == .navbar, isDark: isDark, style: style, palette: palette, drawSparkles: drawSparkles)
            }
        }
        return (image.cgImage!, sparkles)
    }

    private static func white(_ alpha: Int) -> CGColor {
        return UIColor(white: 1.0, alpha: CGFloat(max(0, min(255, alpha))) / 255.0).cgColor
    }

    private static func fillGradient(_ c: CGContext, path: CGPath, from: CGFloat, to: CGFloat, colors: [CGColor], locations: [CGFloat]) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else {
            return
        }
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: from), end: CGPoint(x: 0.0, y: to), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }

    private static func strokeGradient(_ c: CGContext, path: CGPath, width: CGFloat, from: CGFloat, to: CGFloat, colors: [CGColor]) {
        c.saveGState()
        c.addPath(path)
        c.setLineWidth(width)
        c.replacePathWithStrokedPath()
        let stroked = c.path
        c.restoreGState()
        if let stroked {
            AlkuGramFestiveDecorationView.fillGradient(c, path: stroked, from: from, to: to, colors: colors, locations: [0.0, 1.0])
        }
    }

    private static func stroke(_ c: CGContext, path: CGPath, color: CGColor, width: CGFloat) {
        c.saveGState()
        c.addPath(path)
        c.setStrokeColor(color)
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.strokePath()
        c.restoreGState()
    }

    private static func drawBulbs(_ c: CGContext, wire: CGPath?, bulbs: [CGPoint], auraRadius: CGFloat, palette: [RGB], wireWidth: CGFloat) {
        if let wire {
            AlkuGramFestiveDecorationView.stroke(c, path: wire, color: RGB(62, 92, 118).cgColor(120), width: wireWidth)
        }
        c.saveGState()
        c.setAlpha(225.0 / 255.0)
        for (index, bulb) in bulbs.enumerated() {
            let sprite = AlkuGramFestiveSprites.shared.bulb(palette[index % palette.count])
            c.draw(sprite, in: CGRect(x: bulb.x - auraRadius, y: bulb.y - auraRadius, width: auraRadius * 2.0, height: auraRadius * 2.0))
        }
        c.restoreGState()
    }

    private static func pillTopY(_ x: CGFloat, width: CGFloat, radius: CGFloat) -> CGFloat {
        if x < radius {
            let dx = radius - x
            return radius - sqrt(max(0.0, radius * radius - dx * dx))
        }
        if x > width - radius {
            let dx = x - (width - radius)
            return radius - sqrt(max(0.0, radius * radius - dx * dx))
        }
        return 0.0
    }

    /// `_build_pill_geometry` + `_draw_pill_festive_overlay` of the plugin, with the pill at (0, 0, w, h).
    private static func drawPill(_ c: CGContext, size: CGSize, cornerRadius: CGFloat?, isNavbar: Bool, isDark: Bool, style: Int, palette: [RGB], drawSparkles: Bool) -> [Sparkle] {
        let pw = max(10.0, size.width)
        let ph = max(10.0, size.height)
        var rad: CGFloat
        if let cornerRadius {
            rad = max(0.0, min(pw * 0.5, ph * 0.5, cornerRadius))
        } else {
            rad = min(pw, ph) * 0.5
        }
        let isCircle = !isNavbar && cornerRadius == nil && pw <= ph * 1.28 && pw < 110.0
        let isCompact = !isNavbar && !isCircle && pw < 145.0

        var edgeInset: CGFloat = 0.24
        var steps = 40
        var puffScale: CGFloat = 0.74
        var thickScale: CGFloat = 0.74
        var bulbCount = 5
        var gxInset: CGFloat = 0.34
        var sag: CGFloat = 1.75
        var wireY: CGFloat = 0.75
        var bulbY: CGFloat = 1.35
        var auraR: CGFloat = 5.4
        var icicleSpecs: [CGFloat] = []
        var icicleLengths: [CGFloat] = []
        var icicleInset: CGFloat = 0.65
        var icicleHalfWidth: CGFloat = 1.10
        if isNavbar {
            edgeInset = 0.22; steps = 44; puffScale = 1.0; thickScale = 1.0; bulbCount = 11; gxInset = 0.36
            sag = 2.3; wireY = 0.6; bulbY = 1.4; auraR = 7.2
            icicleSpecs = [0.04, 0.12, 0.21, 0.31, 0.40, 0.50, 0.60, 0.69, 0.78, 0.87, 0.96]
            icicleLengths = [4.2, 6.8, 3.6, 7.6, 4.8, 8.2, 4.4, 7.2, 3.9, 6.4, 4.5]
            icicleInset = 0.65; icicleHalfWidth = 1.35
        } else if isCircle {
            edgeInset = 0.22; steps = 24; puffScale = 0.50; thickScale = 0.58; bulbCount = 3; gxInset = 0.30
            sag = 1.0; wireY = 0.8; bulbY = 1.25; auraR = 4.6
            icicleSpecs = [0.28, 0.50, 0.72]
            icicleLengths = [2.2, 3.0, 2.2]
            icicleInset = 0.62; icicleHalfWidth = 0.95
        } else if isCompact {
            edgeInset = 0.24; steps = 28; puffScale = 0.65; thickScale = 0.68
            bulbCount = max(3, min(5, Int(pw / 26.0))); gxInset = 0.34
            sag = 1.45; wireY = 0.75; bulbY = 1.3; auraR = 5.2
            icicleSpecs = [0.14, 0.38, 0.62, 0.86]
            icicleLengths = [2.6, 3.9, 3.2, 2.7]
            icicleInset = 0.60; icicleHalfWidth = 1.05
        } else {
            bulbCount = max(5, min(10, Int(pw / 36.0) + 1))
            let count = max(5, min(11, Int(pw / 24.0)))
            icicleSpecs = (0 ..< count).map { (CGFloat($0) + 0.5) / CGFloat(count) }
            let baseLengths: [CGFloat] = [2.8, 4.4, 3.1, 4.9, 3.4, 4.1]
            icicleLengths = (0 ..< count).map { baseLengths[$0 % baseLengths.count] }
        }

        let needSnow = style == 0 || style == 1
        let needWire = style == 0 || style == 2
        let needIcicles = style == 1
        let needRim = style == 0 || style == 1 || style == 3
        let pillPath = UIBezierPath(roundedRect: CGRect(x: 0.0, y: 0.0, width: pw, height: ph), cornerRadius: rad).cgPath

        // 0. A faint frost wash inside the tab bar.
        if isNavbar {
            let washTop = RGB(165, 218, 255).cgColor(isDark ? 30 : 38)
            AlkuGramFestiveDecorationView.fillGradient(c, path: pillPath, from: 0.0, to: ph * 0.65, colors: [washTop, RGB(180, 225, 255).cgColor(0)], locations: [0.0, 1.0])
        }

        // 1. Frost rim.
        if needRim {
            let rimTop = isDark ? RGB(210, 236, 255).cgColor(145) : RGB(130, 195, 245).cgColor(170)
            let rimBottom = isDark ? RGB(130, 185, 235).cgColor(45) : RGB(100, 165, 225).cgColor(60)
            AlkuGramFestiveDecorationView.strokeGradient(c, path: pillPath, width: 1.15, from: 0.0, to: ph, colors: [rimTop, rimBottom])
        }

        // 2. Icicles along the bottom edge.
        if needIcicles {
            let ix0 = rad * icicleInset
            let ix1 = pw - rad * icicleInset
            if ix1 > ix0 + 4.0 {
                let icicles = CGMutablePath()
                let highlights = CGMutablePath()
                var maxLength: CGFloat = 0.0
                for (pos, length) in zip(icicleSpecs, icicleLengths) {
                    maxLength = max(maxLength, length)
                    let cx = ix0 + (ix1 - ix0) * pos
                    let topY = ph - 0.8
                    let tipY = ph + length
                    let hw = icicleHalfWidth + length * 0.09
                    icicles.move(to: CGPoint(x: cx - hw, y: topY))
                    icicles.addQuadCurve(to: CGPoint(x: cx, y: tipY), control: CGPoint(x: cx - hw * 0.35, y: (topY + tipY) * 0.55))
                    icicles.addQuadCurve(to: CGPoint(x: cx + hw, y: topY), control: CGPoint(x: cx + hw * 0.35, y: (topY + tipY) * 0.55))
                    icicles.closeSubpath()
                    highlights.move(to: CGPoint(x: cx - hw * 0.35, y: topY + 0.7))
                    highlights.addLine(to: CGPoint(x: cx - hw * 0.08, y: tipY - 1.0))
                }
                AlkuGramFestiveDecorationView.fillGradient(c, path: icicles, from: ph - 1.0, to: ph + maxLength + 0.5, colors: [RGB(235, 248, 255).cgColor(195), RGB(175, 220, 255).cgColor(115)], locations: [0.0, 1.0])
                AlkuGramFestiveDecorationView.stroke(c, path: highlights, color: AlkuGramFestiveDecorationView.white(145), width: 0.7)
            }
        }

        // 3. Puffy snow cap on top.
        if needSnow {
            var x0 = rad * edgeInset
            var x1 = pw - rad * edgeInset
            if x1 <= x0 + 4.0 {
                x0 = rad * 0.15
                x1 = pw - rad * 0.15
            }
            var top: [CGPoint] = []
            var bottom: [CGPoint] = []
            for i in 0 ... steps {
                let u = CGFloat(i) / CGFloat(steps)
                let x = x0 + (x1 - x0) * u
                let baseY = AlkuGramFestiveDecorationView.pillTopY(x, width: pw, radius: rad)
                let taper = pow(sin(.pi * u), 0.55)
                let puff = (0.75 + 0.55 * sin(u * .pi * 5.0 + 0.4) + 0.30 * cos(u * .pi * 9.0)) * taper * puffScale
                let thick = (3.1 + 1.35 * sin(u * .pi * 6.0 - 0.3) + 0.65 * cos(u * .pi * 11.0)) * taper * thickScale
                top.append(CGPoint(x: x, y: baseY - puff * 0.55))
                bottom.append(CGPoint(x: x, y: baseY + thick))
            }
            let snow = CGMutablePath()
            snow.addLines(between: top)
            for point in bottom.reversed() {
                snow.addLine(to: point)
            }
            snow.closeSubpath()
            let crest = CGMutablePath()
            crest.addLines(between: top)
            AlkuGramFestiveDecorationView.fillGradient(c, path: snow, from: -1.8, to: 5.8 * thickScale, colors: [AlkuGramFestiveDecorationView.white(242), RGB(232, 245, 255).cgColor(215), RGB(185, 218, 250).cgColor(145)], locations: [0.0, 0.58, 1.0])
            AlkuGramFestiveDecorationView.stroke(c, path: crest, color: AlkuGramFestiveDecorationView.white(190), width: 0.85)
        }

        // 4. Garland.
        if needWire {
            let gx0 = rad * gxInset
            let gx1 = pw - rad * gxInset
            if gx1 > gx0 + 4.0 {
                let wireSteps = pw > 120.0 ? 54 : 28
                let wire = CGMutablePath()
                let waves = CGFloat(max(1, bulbCount - 1)) * 0.5
                for i in 0 ... wireSteps {
                    let u = CGFloat(i) / CGFloat(wireSteps)
                    let x = gx0 + (gx1 - gx0) * u
                    let y = AlkuGramFestiveDecorationView.pillTopY(x, width: pw, radius: rad) + wireY + abs(sin(u * .pi * waves)) * sag
                    if i == 0 {
                        wire.move(to: CGPoint(x: x, y: y))
                    } else {
                        wire.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                var bulbs: [CGPoint] = []
                for i in 0 ..< bulbCount {
                    let u = bulbCount == 1 ? 0.5 : CGFloat(i) / CGFloat(bulbCount - 1)
                    let x = gx0 + (gx1 - gx0) * u
                    bulbs.append(CGPoint(x: x, y: AlkuGramFestiveDecorationView.pillTopY(x, width: pw, radius: rad) + bulbY + abs(sin(u * .pi * waves)) * sag))
                }
                AlkuGramFestiveDecorationView.drawBulbs(c, wire: wire, bulbs: bulbs, auraRadius: auraR, palette: palette, wireWidth: 0.95)
            }
        }

        // 5. Sparkles (northern lights style, or the glow option on buttons).
        guard drawSparkles else {
            return []
        }
        let baseAlpha: CGFloat = style == 3 ? 215.0 / 255.0 : 155.0 / 255.0
        let points: [(CGFloat, CGFloat, CGFloat)]
        if isCircle {
            points = [(pw * 0.80, ph * 0.22, 2.3), (pw * 0.20, ph * 0.78, 1.9)]
        } else {
            points = [(rad * 0.62, 7.5, isNavbar ? 2.8 : 2.2), (pw - rad * 0.62, 8.0, isNavbar ? 2.8 : 2.2), (pw * 0.5, ph - (isNavbar ? 5.5 : 4.2), isNavbar ? 2.9 : 2.1)]
        }
        return points.map { Sparkle(center: CGPoint(x: $0.0, y: $0.1), size: $0.2, baseAlpha: baseAlpha) }
    }

    /// `_get_avatar_geometry` + `_draw_avatar_festive_ring` of the plugin: a frost ring, a snow crescent on the top
    /// arc, garland bulbs around the ring.
    private static func drawAvatar(_ c: CGContext, size: CGSize, style: Int, palette: [RGB], drawSparkles: Bool) -> [Sparkle] {
        // The plugin draws at a 96 dp reference and scales; the strokes keep that proportion.
        let side = min(size.width, size.height)
        let k = side / 96.0
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let outerR = side * 0.5
        let rimR = max(12.0 * k, outerR - 1.35 * k)

        c.saveGState()
        c.setStrokeColor(RGB(170, 224, 255).cgColor(85))
        c.setLineWidth(3.4 * k)
        c.strokeEllipse(in: CGRect(x: cx - rimR, y: cy - rimR, width: rimR * 2.0, height: rimR * 2.0))
        c.restoreGState()
        let ring = UIBezierPath(ovalIn: CGRect(x: cx - rimR, y: cy - rimR, width: rimR * 2.0, height: rimR * 2.0)).cgPath
        AlkuGramFestiveDecorationView.strokeGradient(c, path: ring, width: 1.65 * k, from: cy - rimR, to: cy + rimR, colors: [RGB(224, 244, 255).cgColor(235), RGB(145, 206, 250).cgColor(120)])

        if style == 0 || style == 1 || style == 3 {
            let arcR = rimR - 1.2 * k
            let arc = UIBezierPath(arcCenter: CGPoint(x: cx, y: cy), radius: arcR, startAngle: -162.0 * .pi / 180.0, endAngle: -18.0 * .pi / 180.0, clockwise: true).cgPath
            AlkuGramFestiveDecorationView.stroke(c, path: arc, color: RGB(245, 252, 255).cgColor(175), width: 0.9 * k)
        }
        if style == 0 || style == 1 {
            let start: CGFloat = -142.0
            let end: CGFloat = -38.0
            let steps = 28
            let snowOuterR = outerR - 0.5 * k
            var outer: [CGPoint] = []
            var inner: [CGPoint] = []
            for i in 0 ... steps {
                let u = CGFloat(i) / CGFloat(steps)
                let angle = (start + (end - start) * u) * .pi / 180.0
                let taper = pow(sin(.pi * u), 0.55)
                let thick = (2.1 + 0.85 * sin(u * .pi * 5.0 + 0.3)) * k * taper
                outer.append(CGPoint(x: cx + cos(angle) * snowOuterR, y: cy + sin(angle) * snowOuterR))
                let innerR = max(8.0 * k, snowOuterR - thick)
                inner.append(CGPoint(x: cx + cos(angle) * innerR, y: cy + sin(angle) * innerR))
            }
            let snow = CGMutablePath()
            snow.addLines(between: outer)
            for point in inner.reversed() {
                snow.addLine(to: point)
            }
            snow.closeSubpath()
            let crest = CGMutablePath()
            crest.addLines(between: outer)
            AlkuGramFestiveDecorationView.fillGradient(c, path: snow, from: cy - outerR, to: cy - outerR * 0.45, colors: [AlkuGramFestiveDecorationView.white(245), RGB(214, 238, 255).cgColor(175)], locations: [0.0, 1.0])
            AlkuGramFestiveDecorationView.stroke(c, path: crest, color: AlkuGramFestiveDecorationView.white(195), width: 0.75 * k)
        }
        if style == 0 || style == 2 {
            let bulbCount = outerR >= 44.0 ? 14 : 10
            let wireR = rimR - 2.3 * k
            let fullSteps = bulbCount * 5
            let wire = CGMutablePath()
            for i in 0 ..< fullSteps {
                let u = CGFloat(i) / CGFloat(fullSteps)
                let angle = .pi * 2.0 * u - .pi * 0.5
                let r = wireR - abs(sin(u * .pi * CGFloat(bulbCount))) * 1.25 * k
                let point = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
                if i == 0 {
                    wire.move(to: point)
                } else {
                    wire.addLine(to: point)
                }
            }
            wire.closeSubpath()
            var bulbs: [CGPoint] = []
            for i in 0 ..< bulbCount {
                let u = (CGFloat(i) + 0.5) / CGFloat(bulbCount)
                let angle = .pi * 2.0 * u - .pi * 0.5
                let r = wireR - 1.8 * k
                bulbs.append(CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r))
            }
            AlkuGramFestiveDecorationView.drawBulbs(c, wire: wire, bulbs: bulbs, auraRadius: 4.2 * k, palette: palette, wireWidth: 0.85 * k)
        }
        guard drawSparkles else {
            return []
        }
        let sparkleR = rimR - 1.6 * k
        return [(-138.0, 2.3), (-42.0, 2.3), (48.0, 2.1), (138.0, 2.1)].map { angle, size in
            let a = CGFloat(angle) * .pi / 180.0
            return Sparkle(center: CGPoint(x: cx + cos(a) * sparkleR, y: cy + sin(a) * sparkleR), size: CGFloat(size) * k, baseAlpha: 225.0 / 255.0)
        }
    }
}
