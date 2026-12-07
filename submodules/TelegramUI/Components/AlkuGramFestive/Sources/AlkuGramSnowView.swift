import Foundation
import UIKit

private final class DisplayLinkTarget: NSObject {
    private let f: (CADisplayLink) -> Void

    init(_ f: @escaping (CADisplayLink) -> Void) {
        self.f = f
    }

    @objc func tick(_ link: CADisplayLink) {
        self.f(link)
    }
}

private struct Snowflake {
    var x: CGFloat = 0.0
    var y: CGFloat = 0.0
    var layer: Int = 0
    var radius: CGFloat = 0.0
    var speedY: CGFloat = 0.0
    var swayAmp: CGFloat = 0.0
    var swayFreq: CGFloat = 0.0
    var phase: CGFloat = 0.0
    var phase2: CGFloat = 0.0
    var alpha: CGFloat = 0.0
    var angle: CGFloat = 0.0
    var spin: CGFloat = 0.0
    var twinklePhase: CGFloat = 0.0
    var twinkleSpeed: CGFloat = 0.0
    var variant: Int = 0
    var isCrystal: Bool = false

    init(width: CGFloat, height: CGFloat, randomY: Bool) {
        self.reset(width: width, height: height, randomY: randomY)
    }

    mutating func reset(width: CGFloat, height: CGFloat, randomY: Bool) {
        let roll = CGFloat.random(in: 0.0 ..< 1.0)
        if roll < 0.48 {
            self.layer = 0
            self.radius = .random(in: 2.2 ... 4.0)
            self.speedY = .random(in: 20.0 ... 36.0)
            self.swayAmp = .random(in: 5.0 ... 11.0)
            self.swayFreq = .random(in: 0.6 ... 1.2)
            self.alpha = CGFloat(Int.random(in: 85 ... 145))
            self.isCrystal = false
        } else if roll < 0.82 {
            self.layer = 1
            self.radius = .random(in: 4.2 ... 6.8)
            self.speedY = .random(in: 40.0 ... 66.0)
            self.swayAmp = .random(in: 10.0 ... 19.0)
            self.swayFreq = .random(in: 0.8 ... 1.55)
            self.alpha = CGFloat(Int.random(in: 135 ... 200))
            self.isCrystal = Bool.random()
        } else {
            self.layer = 2
            self.radius = .random(in: 7.5 ... 12.0)
            self.speedY = .random(in: 68.0 ... 102.0)
            self.swayAmp = .random(in: 15.0 ... 28.0)
            self.swayFreq = .random(in: 1.0 ... 1.8)
            self.alpha = CGFloat(Int.random(in: 170 ... 235))
            self.isCrystal = true
        }
        self.x = .random(in: -28.0 ... (width + 28.0))
        self.y = randomY ? .random(in: 0.0 ... max(1.0, height)) : .random(in: -32.0 ... -6.0)
        self.phase = .random(in: 0.0 ... (.pi * 2.0))
        self.phase2 = .random(in: 0.0 ... (.pi * 2.0))
        self.angle = .random(in: 0.0 ... 360.0)
        self.spin = .random(in: -38.0 ... 38.0)
        self.twinklePhase = .random(in: 0.0 ... (.pi * 2.0))
        self.twinkleSpeed = .random(in: 1.5 ... 3.2)
        self.variant = Int.random(in: 0 ... 2)
    }
}

/// Falling snow, one layer per flake, moved by a display link with the plugin's physics (three depth layers, sway,
/// gusting wind, fade at the top and bottom edges, twinkling crystals).
public final class AlkuGramSnowView: UIView {
    private var flakes: [Snowflake] = []
    private var flakeLayers: [CALayer] = []
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0.0
    private var elapsed: CGFloat = 0.0
    private var lastSize: CGSize = .zero
    private var settings = AlkuGramFestiveSettings()
    private var snowColor = RGB(255, 255, 255)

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

    public func update(settings: AlkuGramFestiveSettings, isDark: Bool) {
        self.settings = settings
        let color = AlkuGramFestivePresets.value(AlkuGramFestivePresets.colorPresets, settings.snowColor) ?? (isDark ? AlkuGramFestivePresets.colorDarkAuto : AlkuGramFestivePresets.colorLightAuto)
        if color != self.snowColor {
            self.snowColor = color
            // Sprites are re-picked for every flake on the next frame.
            for layer in self.flakeLayers {
                layer.contents = nil
            }
        }
    }

    private func updateDisplayLink() {
        let power = AlkuGramFestivePower.shared
        if self.isRunning, power.level != .paused, self.displayLink == nil {
            let link = CADisplayLink(target: DisplayLinkTarget({ [weak self] link in
                self?.tick(link)
            }), selector: #selector(DisplayLinkTarget.tick(_:)))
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

    private func syncFlakes(width: CGFloat, height: CGFloat) {
        let target = Int((CGFloat(AlkuGramFestivePresets.value(AlkuGramFestivePresets.densityCounts, self.settings.density)) * AlkuGramFestivePower.shared.particleFactor).rounded())
        if self.flakes.isEmpty || abs(width - self.lastSize.width) > 80.0 || abs(height - self.lastSize.height) > 80.0 {
            self.flakes = (0 ..< target).map { _ in Snowflake(width: width, height: height, randomY: true) }
        } else if self.flakes.count < target {
            for _ in self.flakes.count ..< target {
                self.flakes.append(Snowflake(width: width, height: height, randomY: true))
            }
        } else if self.flakes.count > target {
            self.flakes.removeLast(self.flakes.count - target)
        }
        self.lastSize = CGSize(width: width, height: height)
        while self.flakeLayers.count < self.flakes.count {
            let layer = CALayer()
            layer.contentsGravity = .resize
            self.layer.addSublayer(layer)
            self.flakeLayers.append(layer)
        }
        while self.flakeLayers.count > self.flakes.count {
            self.flakeLayers.removeLast().removeFromSuperlayer()
        }
    }

    private func step(dt: CGFloat) {
        let width = self.bounds.width
        let height = self.bounds.height
        guard width > 10.0, height > 10.0 else {
            return
        }
        self.syncFlakes(width: width, height: height)

        let settings = self.settings
        let styleIndex = settings.snowStyle
        let sizeMul = AlkuGramFestivePresets.value(AlkuGramFestivePresets.sizeMultipliers, settings.snowSize)
        let opacityMul = AlkuGramFestivePresets.value(AlkuGramFestivePresets.opacityMultipliers, settings.snowOpacity)
        let speedMul = AlkuGramFestivePresets.value(AlkuGramFestivePresets.speedMultipliers, settings.speed)
        let windBase = AlkuGramFestivePresets.value(AlkuGramFestivePresets.windStrengths, settings.wind)
        let t = self.elapsed
        var windGust: CGFloat = 0.0
        if windBase > 0.0 {
            windGust = windBase * (0.65 + 0.35 * sin(t * 0.45) + 0.15 * sin(t * 1.15))
        }
        let topFade = height * 0.07
        let bottomFadeStart = height * 0.88
        let bottomFadeLength = max(1.0, height - bottomFadeStart)
        let margin: CGFloat = 30.0
        let hasCrystals = styleIndex == 1 || styleIndex == 2

        let sprites = AlkuGramFestiveSprites.shared
        let color = self.snowColor
        let bokeh = sprites.tinted(sprites.bokeh, color)
        let grain = sprites.tinted(sprites.grain, color)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0 ..< self.flakes.count {
            var flake = self.flakes[i]
            let layerWind = windGust * (0.42 + 0.34 * CGFloat(flake.layer))
            let sway = (sin(t * flake.swayFreq + flake.phase) + 0.42 * sin(t * flake.swayFreq * 1.7 + flake.phase2)) * flake.swayAmp
            flake.y += flake.speedY * speedMul * dt
            flake.x += (layerWind + sway * 0.45) * dt
            if hasCrystals {
                flake.angle = (flake.angle + flake.spin * dt).truncatingRemainder(dividingBy: 60.0)
            }
            if flake.y > height + margin {
                flake.reset(width: width, height: height, randomY: false)
            } else if flake.x > width + margin {
                flake.x = -margin
            } else if flake.x < -margin {
                flake.x = width + margin
            }

            var edgeFactor: CGFloat = 1.0
            if flake.y < topFade {
                edgeFactor = flake.y > 0.0 ? flake.y / topFade : 0.0
            } else if flake.y > bottomFadeStart {
                edgeFactor = max(0.0, 1.0 - (flake.y - bottomFadeStart) / bottomFadeLength)
            }
            var alpha = flake.alpha * edgeFactor * opacityMul
            if flake.layer > 0 {
                alpha *= 0.86 + 0.14 * sin(t * flake.twinkleSpeed + flake.twinklePhase)
            }
            alpha = min(255.0, alpha)
            self.flakes[i] = flake

            let layer = self.flakeLayers[i]
            if alpha <= 3.0 {
                layer.isHidden = true
                continue
            }
            layer.isHidden = false

            let drawCrystal = hasCrystals && ((styleIndex == 1 && flake.layer >= 1) || (styleIndex == 2 && flake.isCrystal))
            let image: CGImage
            let radius: CGFloat
            if drawCrystal {
                radius = flake.radius * 1.35 * sizeMul
                image = sprites.tinted(sprites.crystals[flake.variant], color)
            } else if styleIndex == 0 && flake.layer >= 1 {
                radius = flake.radius * 1.25 * sizeMul
                image = bokeh
            } else {
                radius = flake.radius * 0.95 * sizeMul
                image = grain
            }
            if (layer.contents as AnyObject?) !== image {
                layer.contents = image
            }
            layer.bounds = CGRect(x: 0.0, y: 0.0, width: radius * 2.0, height: radius * 2.0)
            layer.position = CGPoint(x: flake.x, y: flake.y)
            layer.opacity = Float(alpha / 255.0)
            if drawCrystal {
                layer.setAffineTransform(CGAffineTransform(rotationAngle: flake.angle * .pi / 180.0))
            } else {
                layer.setAffineTransform(.identity)
            }
        }
        CATransaction.commit()
    }
}
