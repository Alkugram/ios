import Foundation
import UIKit

/// Particles a plugin lets fall (or rise) over the interface: `alkugram_ui.set_particles`. Not persisted.
public struct AlkuGramParticleSettings: Equatable {
    public enum Kind: String {
        case snow, hearts, stars, confetti, leaves, petals, bubbles, sparkles, emoji
    }

    public var enabled: Bool = false
    public var kind: Kind = .hearts
    /// Characters for `.emoji` (one is picked per particle); for other kinds unused.
    public var emoji: [String] = []
    public var count: Int = 40
    public var speed: CGFloat = 1.0
    public var size: CGFloat = 1.0
    public var opacity: CGFloat = 0.9
    /// Empty: the kind's own colours.
    public var colors: [UIColor] = []
    public var wind: CGFloat = 0.0
    /// Rise from the bottom instead of falling.
    public var rises: Bool = false
    public var spins: Bool = true
    /// 0 everywhere, 1 chats only, 2 chats and the chat list.
    public var area: Int = 0

    public init() {
    }
}

/// A tint, vignette and film grain over the whole interface: `alkugram_ui.set_screen_filter`. Not persisted.
public struct AlkuGramScreenFilter: Equatable {
    public var tint: UIColor?
    public var tintAlpha: CGFloat = 0.0
    public var vignette: CGFloat = 0.0
    public var grain: CGFloat = 0.0

    public var isActive: Bool {
        return (self.tint != nil && self.tintAlpha > 0.001) || self.vignette > 0.001 || self.grain > 0.001
    }

    public init() {
    }
}

private struct Particle {
    var x: CGFloat = 0.0
    var y: CGFloat = 0.0
    var size: CGFloat = 0.0
    var speed: CGFloat = 0.0
    var swayAmp: CGFloat = 0.0
    var swayFreq: CGFloat = 0.0
    var phase: CGFloat = 0.0
    var angle: CGFloat = 0.0
    var spin: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    var sprite: Int = 0
    /// Confetti flutters by squashing one axis.
    var flutter: CGFloat = 0.0
}

private final class ParticleLinkTarget: NSObject {
    private let f: (CADisplayLink) -> Void

    init(_ f: @escaping (CADisplayLink) -> Void) {
        self.f = f
    }

    @objc func tick(_ link: CADisplayLink) {
        self.f(link)
    }
}

public final class AlkuGramParticlesView: UIView {
    private var particles: [Particle] = []
    private var layers: [CALayer] = []
    private var sprites: [CGImage] = []
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0.0
    private var elapsed: CGFloat = 0.0
    private var settings = AlkuGramParticleSettings()
    private var lastSize: CGSize = .zero

    public var isRunning: Bool = false {
        didSet {
            if self.isRunning != oldValue {
                self.updateDisplayLink()
            }
        }
    }

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.backgroundColor = .clear
        NotificationCenter.default.addObserver(self, selector: #selector(self.powerChanged), name: AlkuGramFestivePower.didChangeNotification, object: nil)
    }

    @objc private func powerChanged() {
        // The particle count depends on the power level; the next frame rebuilds them.
        self.particles = []
        if let link = self.displayLink {
            link.invalidate()
            self.displayLink = nil
        }
        self.updateDisplayLink()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    public func update(settings: AlkuGramParticleSettings) {
        let spritesChanged = settings.kind != self.settings.kind || settings.emoji != self.settings.emoji || settings.colors != self.settings.colors || self.sprites.isEmpty
        let countChanged = settings.count != self.settings.count || settings.rises != self.settings.rises
        self.settings = settings
        if spritesChanged {
            self.sprites = AlkuGramParticlesView.makeSprites(settings)
            for layer in self.layers {
                layer.contents = nil
            }
        }
        if countChanged || spritesChanged {
            self.particles = []
        }
    }

    private func updateDisplayLink() {
        let power = AlkuGramFestivePower.shared
        if self.isRunning, power.level != .paused, self.displayLink == nil {
            let link = CADisplayLink(target: ParticleLinkTarget({ [weak self] link in
                self?.tick(link)
            }), selector: #selector(ParticleLinkTarget.tick(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = power.frameRateRange
            }
            link.add(to: .main, forMode: .common)
            self.displayLink = link
            self.lastTimestamp = 0.0
        } else if !self.isRunning || power.level == .paused, let link = self.displayLink {
            link.invalidate()
            self.displayLink = nil
        }
    }

    private func tick(_ link: CADisplayLink) {
        var dt: CGFloat = 0.0
        if self.lastTimestamp > 0.0 {
            dt = CGFloat(link.timestamp - self.lastTimestamp)
        }
        self.lastTimestamp = link.timestamp
        dt = max(0.0, min(0.05, dt))
        self.elapsed += dt
        self.step(dt: dt)
    }

    private func makeParticle(width: CGFloat, height: CGFloat, anywhere: Bool) -> Particle {
        let settings = self.settings
        var p = Particle()
        let depth = CGFloat.random(in: 0.0 ... 1.0)
        let base: CGFloat
        switch settings.kind {
        case .confetti:
            base = 9.0
        case .bubbles:
            base = 16.0
        case .emoji:
            base = 22.0
        case .snow, .sparkles:
            base = 9.0
        default:
            base = 18.0
        }
        p.size = base * (0.6 + 0.8 * depth) * settings.size
        p.speed = (34.0 + 70.0 * depth) * settings.speed
        p.swayAmp = .random(in: 6.0 ... 22.0)
        p.swayFreq = .random(in: 0.6 ... 1.6)
        p.phase = .random(in: 0.0 ... (.pi * 2.0))
        p.angle = .random(in: 0.0 ... (.pi * 2.0))
        p.spin = settings.spins ? .random(in: -2.2 ... 2.2) : 0.0
        p.alpha = (0.55 + 0.45 * depth) * settings.opacity
        p.sprite = self.sprites.isEmpty ? 0 : Int.random(in: 0 ..< self.sprites.count)
        p.flutter = .random(in: 2.0 ... 6.0)
        p.x = .random(in: -20.0 ... (width + 20.0))
        if anywhere {
            p.y = .random(in: 0.0 ... max(1.0, height))
        } else {
            p.y = settings.rises ? height + .random(in: 10.0 ... 40.0) : -.random(in: 10.0 ... 40.0)
        }
        return p
    }

    private func step(dt: CGFloat) {
        let width = self.bounds.width
        let height = self.bounds.height
        guard width > 10.0, height > 10.0, !self.sprites.isEmpty else {
            return
        }
        let settings = self.settings
        let target = Int((CGFloat(max(0, min(200, settings.count))) * AlkuGramFestivePower.shared.particleFactor).rounded())
        if self.particles.isEmpty || abs(width - self.lastSize.width) > 80.0 || abs(height - self.lastSize.height) > 80.0 {
            self.particles = (0 ..< target).map { _ in self.makeParticle(width: width, height: height, anywhere: true) }
        }
        self.lastSize = CGSize(width: width, height: height)
        while self.layers.count < self.particles.count {
            let layer = CALayer()
            layer.contentsGravity = .resizeAspect
            self.layer.addSublayer(layer)
            self.layers.append(layer)
        }
        while self.layers.count > self.particles.count {
            self.layers.removeLast().removeFromSuperlayer()
        }

        let t = self.elapsed
        let gust = settings.wind * (0.7 + 0.3 * sin(t * 0.5))
        let margin: CGFloat = 44.0
        let fade = height * 0.08
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0 ..< self.particles.count {
            var p = self.particles[i]
            let sway = sin(t * p.swayFreq + p.phase) * p.swayAmp
            p.y += (settings.rises ? -p.speed : p.speed) * dt
            p.x += (gust + sway * 0.5) * dt
            p.angle += p.spin * dt
            let gone = settings.rises ? p.y < -margin : p.y > height + margin
            if gone {
                p = self.makeParticle(width: width, height: height, anywhere: false)
            } else if p.x > width + margin {
                p.x = -margin
            } else if p.x < -margin {
                p.x = width + margin
            }
            self.particles[i] = p

            var edge: CGFloat = 1.0
            if p.y < fade {
                edge = max(0.0, p.y / fade)
            } else if p.y > height - fade {
                edge = max(0.0, (height - p.y) / fade)
            }
            var alpha = p.alpha * edge
            if settings.kind == .sparkles || settings.kind == .stars {
                alpha *= 0.65 + 0.35 * sin(t * 3.0 + p.phase)
            }
            let layer = self.layers[i]
            if alpha <= 0.01 {
                layer.isHidden = true
                continue
            }
            layer.isHidden = false
            let image = self.sprites[min(p.sprite, self.sprites.count - 1)]
            if (layer.contents as AnyObject?) !== image {
                layer.contents = image
            }
            let aspect = CGFloat(image.width) / max(1.0, CGFloat(image.height))
            layer.bounds = CGRect(x: 0.0, y: 0.0, width: p.size * aspect, height: p.size)
            layer.position = CGPoint(x: p.x, y: p.y)
            layer.opacity = Float(min(1.0, alpha))
            var transform = CATransform3DMakeRotation(p.angle, 0.0, 0.0, 1.0)
            if settings.kind == .confetti || settings.kind == .leaves || settings.kind == .petals {
                transform = CATransform3DScale(transform, 1.0, max(0.15, abs(cos(t * p.flutter + p.phase))), 1.0)
            }
            layer.transform = transform
        }
        CATransaction.commit()
    }

    // MARK: - Sprites

    private static func defaultColors(_ kind: AlkuGramParticleSettings.Kind) -> [UIColor] {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
            return UIColor(red: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: 1.0)
        }
        switch kind {
        case .hearts:
            return [rgb(255, 82, 120), rgb(255, 130, 170), rgb(235, 50, 80)]
        case .stars, .sparkles:
            return [rgb(255, 222, 120), rgb(255, 245, 200)]
        case .confetti:
            return [rgb(255, 92, 92), rgb(255, 200, 60), rgb(80, 210, 140), rgb(90, 170, 255), rgb(200, 120, 255)]
        case .leaves:
            return [rgb(230, 120, 40), rgb(205, 70, 40), rgb(240, 180, 50), rgb(160, 110, 50)]
        case .petals:
            return [rgb(255, 190, 210), rgb(255, 160, 190), rgb(255, 220, 230)]
        case .bubbles:
            return [rgb(180, 225, 255)]
        case .snow, .emoji:
            return [rgb(255, 255, 255)]
        }
    }

    private static func render(width: CGFloat, height: CGFloat, _ f: (CGContext, CGSize) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            f(context.cgContext, size)
        }.cgImage
    }

    private static func makeSprites(_ settings: AlkuGramParticleSettings) -> [CGImage] {
        if settings.kind == .emoji {
            let characters = settings.emoji.isEmpty ? ["✨"] : Array(settings.emoji.prefix(12))
            return characters.compactMap { text in
                let font = UIFont.systemFont(ofSize: 44.0)
                let attributed = NSAttributedString(string: text, attributes: [.font: font])
                let bounds = attributed.boundingRect(with: CGSize(width: 200.0, height: 200.0), options: [.usesLineFragmentOrigin], context: nil)
                let side = ceil(max(bounds.width, bounds.height, 10.0))
                return render(width: side, height: side) { _, size in
                    attributed.draw(at: CGPoint(x: (size.width - bounds.width) * 0.5, y: (size.height - bounds.height) * 0.5))
                }
            }
        }
        let colors = settings.colors.isEmpty ? defaultColors(settings.kind) : settings.colors
        var result: [CGImage] = []
        for color in colors.prefix(8) {
            let image: CGImage?
            switch settings.kind {
            case .hearts:
                image = render(width: 48.0, height: 44.0) { c, s in
                    let path = UIBezierPath()
                    let w = s.width
                    let h = s.height
                    path.move(to: CGPoint(x: w * 0.5, y: h * 0.95))
                    path.addCurve(to: CGPoint(x: w * 0.02, y: h * 0.32), controlPoint1: CGPoint(x: w * 0.18, y: h * 0.75), controlPoint2: CGPoint(x: w * 0.02, y: h * 0.55))
                    path.addArc(withCenter: CGPoint(x: w * 0.26, y: h * 0.28), radius: w * 0.245, startAngle: .pi, endAngle: 0.0, clockwise: true)
                    path.addArc(withCenter: CGPoint(x: w * 0.74, y: h * 0.28), radius: w * 0.245, startAngle: .pi, endAngle: 0.0, clockwise: true)
                    path.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.95), controlPoint1: CGPoint(x: w * 0.98, y: h * 0.55), controlPoint2: CGPoint(x: w * 0.82, y: h * 0.75))
                    path.close()
                    c.setFillColor(color.cgColor)
                    c.addPath(path.cgPath)
                    c.fillPath()
                }
            case .stars:
                image = render(width: 48.0, height: 48.0) { c, s in
                    let center = CGPoint(x: s.width * 0.5, y: s.height * 0.52)
                    let outer = s.width * 0.48
                    let inner = outer * 0.45
                    for k in 0 ..< 10 {
                        let r = k % 2 == 0 ? outer : inner
                        let a = -CGFloat.pi / 2.0 + CGFloat(k) * .pi / 5.0
                        let point = CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
                        if k == 0 {
                            c.move(to: point)
                        } else {
                            c.addLine(to: point)
                        }
                    }
                    c.closePath()
                    c.setFillColor(color.cgColor)
                    c.fillPath()
                }
            case .sparkles:
                image = render(width: 40.0, height: 40.0) { c, s in
                    let m = s.width * 0.5
                    c.move(to: CGPoint(x: m, y: 0.0))
                    c.addQuadCurve(to: CGPoint(x: s.width, y: m), control: CGPoint(x: m, y: m))
                    c.addQuadCurve(to: CGPoint(x: m, y: s.height), control: CGPoint(x: m, y: m))
                    c.addQuadCurve(to: CGPoint(x: 0.0, y: m), control: CGPoint(x: m, y: m))
                    c.addQuadCurve(to: CGPoint(x: m, y: 0.0), control: CGPoint(x: m, y: m))
                    c.setFillColor(color.cgColor)
                    c.fillPath()
                }
            case .confetti:
                image = render(width: 24.0, height: 12.0) { c, s in
                    c.setFillColor(color.cgColor)
                    c.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: 2.0).cgPath)
                    c.fillPath()
                }
            case .leaves:
                image = render(width: 44.0, height: 30.0) { c, s in
                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: 0.0, y: s.height * 0.5))
                    path.addQuadCurve(to: CGPoint(x: s.width, y: s.height * 0.5), controlPoint: CGPoint(x: s.width * 0.5, y: -s.height * 0.35))
                    path.addQuadCurve(to: CGPoint(x: 0.0, y: s.height * 0.5), controlPoint: CGPoint(x: s.width * 0.5, y: s.height * 1.35))
                    c.setFillColor(color.cgColor)
                    c.addPath(path.cgPath)
                    c.fillPath()
                    c.setStrokeColor(UIColor(white: 0.0, alpha: 0.18).cgColor)
                    c.setLineWidth(1.2)
                    c.move(to: CGPoint(x: 2.0, y: s.height * 0.5))
                    c.addLine(to: CGPoint(x: s.width - 2.0, y: s.height * 0.5))
                    c.strokePath()
                }
            case .petals:
                image = render(width: 34.0, height: 26.0) { c, s in
                    c.setFillColor(color.cgColor)
                    c.fillEllipse(in: CGRect(origin: .zero, size: s))
                    c.setFillColor(UIColor(white: 1.0, alpha: 0.35).cgColor)
                    c.fillEllipse(in: CGRect(x: s.width * 0.2, y: s.height * 0.15, width: s.width * 0.35, height: s.height * 0.3))
                }
            case .bubbles:
                image = render(width: 48.0, height: 48.0) { c, s in
                    let rect = CGRect(origin: .zero, size: s).insetBy(dx: 2.0, dy: 2.0)
                    c.setFillColor(color.withAlphaComponent(0.18).cgColor)
                    c.fillEllipse(in: rect)
                    c.setStrokeColor(color.withAlphaComponent(0.85).cgColor)
                    c.setLineWidth(2.0)
                    c.strokeEllipse(in: rect)
                    c.setFillColor(UIColor(white: 1.0, alpha: 0.75).cgColor)
                    c.fillEllipse(in: CGRect(x: s.width * 0.26, y: s.height * 0.2, width: s.width * 0.2, height: s.height * 0.14))
                }
            case .snow, .emoji:
                image = render(width: 32.0, height: 32.0) { c, s in
                    let colorsArray = [color.cgColor, color.withAlphaComponent(0.0).cgColor] as CFArray
                    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colorsArray, locations: [0.35, 1.0]) {
                        let center = CGPoint(x: s.width * 0.5, y: s.height * 0.5)
                        c.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: s.width * 0.5, options: [])
                    }
                }
            }
            if let image {
                result.append(image)
            }
        }
        return result
    }
}

/// The screen filter's layers: a flat tint, a radial vignette and a static grain texture.
public final class AlkuGramScreenFilterView: UIView {
    private let tintView = UIView()
    private let vignetteLayer = CAGradientLayer()
    private let grainLayer = CALayer()
    private var filter = AlkuGramScreenFilter()
    private static var grainImage: CGImage?

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.addSubview(self.tintView)
        self.vignetteLayer.type = .radial
        self.vignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.vignetteLayer.endPoint = CGPoint(x: 1.15, y: 1.15)
        self.layer.addSublayer(self.vignetteLayer)
        self.grainLayer.contentsGravity = .resize
        self.layer.addSublayer(self.grainLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(filter: AlkuGramScreenFilter) {
        self.filter = filter
        self.tintView.backgroundColor = filter.tint
        self.tintView.alpha = max(0.0, min(0.8, filter.tintAlpha))
        let vignette = max(0.0, min(1.0, filter.vignette))
        self.vignetteLayer.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor, UIColor(white: 0.0, alpha: 0.75 * vignette).cgColor]
        self.vignetteLayer.locations = [0.0, 0.55, 1.0]
        self.vignetteLayer.isHidden = vignette < 0.001
        let grain = max(0.0, min(1.0, filter.grain))
        if grain > 0.001 && AlkuGramScreenFilterView.grainImage == nil {
            AlkuGramScreenFilterView.grainImage = AlkuGramScreenFilterView.makeGrain()
        }
        self.grainLayer.contents = grain > 0.001 ? AlkuGramScreenFilterView.grainImage : nil
        self.grainLayer.opacity = Float(0.35 * grain)
        self.setNeedsLayout()
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.tintView.frame = self.bounds
        self.vignetteLayer.frame = self.bounds
        self.grainLayer.frame = self.bounds
        CATransaction.commit()
    }

    private static func makeGrain() -> CGImage? {
        let side = 256
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0 ..< side * side {
            let v = UInt8.random(in: 0 ... 255)
            let a = UInt8.random(in: 0 ... 120)
            // Premultiplied grey.
            let premultiplied = UInt8((Int(v) * Int(a)) / 255)
            bytes[i * 4] = premultiplied
            bytes[i * 4 + 1] = premultiplied
            bytes[i * 4 + 2] = premultiplied
            bytes[i * 4 + 3] = a
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else {
            return nil
        }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
