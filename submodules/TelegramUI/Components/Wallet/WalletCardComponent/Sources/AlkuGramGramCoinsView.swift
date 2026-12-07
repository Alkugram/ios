import Foundation
import UIKit
import QuartzCore
import simd
import Display

/// AlkuGram: whether GRAM coins pour onto the account's own wallet card (the card appearance screen's switch).
public enum AlkuGramGramCoinsSettings {
    public static let didChangeNotification = Notification.Name("AlkuGramGramCoinsSettingsDidChange")
    private static let key = "alkugram.wallet.gramCoins"

    public static var isEnabled: Bool {
        get {
            return UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.key)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    /// Coins for an amount of GRAM: the pile on open shows the balance, a deposit pours its own share.
    static func coins(forNano amount: Int64) -> Int {
        let a = Double(amount) / 1_000_000_000.0
        if a <= 0.0 {
            return 0
        } else if a < 1.0 {
            return 1
        } else if a < 5.0 {
            return 3
        } else if a < 10.0 {
            return 5
        } else if a < 50.0 {
            return 8
        } else if a < 200.0 {
            return 12
        } else {
            return 16
        }
    }
}

/// AlkuGram: blue GRAM coins lying in the wallet card's plane, clipped to the card. They run their own 2D physics:
/// gravity is the device's gravity projected on the screen (so they roll where the phone leans), they bounce off the
/// card's edges and off each other and roll as they move. A pile for the balance pours in when the card appears with
/// a balance, an increase of the balance pours its own share, a decrease takes the oldest coins away.
///
/// Units: the physics runs in card units, the card being `cardUnitHeight` high (as the macOS prototype did), and is
/// scaled to points when laid out.
final class AlkuGramGramCoinsView: UIView {
    private static let cardUnitHeight: Double = 4.12
    private static let radius: Double = 0.34
    private static let maxCoins = 24
    private static let gravityStrength: Double = 14.0
    private static let wallRestitution: Double = 0.35
    private static let coinRestitution: Double = 0.3
    private static let spawnInterval: Double = 0.11

    private final class Coin {
        let id: Int
        var position: SIMD2<Double>
        var velocity: SIMD2<Double>
        var roll: Double
        let layer = CALayer()
        let tiltLayer = CALayer()
        let edgeLayer = CALayer()
        let faceLayer = CALayer()
        let markLayer = CALayer()
        var isRemoving = false

        init(id: Int, position: SIMD2<Double>, velocity: SIMD2<Double>, roll: Double) {
            self.id = id
            self.position = position
            self.velocity = velocity
            self.roll = roll
        }
    }

    private var coins: [Coin] = []
    private var pending = 0
    private var nextId = 0
    private var spawnTimer: Double = 0.0
    private var time: Double = 0.0
    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastGravityDirection = SIMD2<Double>(0.0, 1.0)

    private var unitSize = CGSize(width: 370.0 / 220.0 * 4.12, height: 4.12)
    private var pointsPerUnit: CGFloat = 1.0
    private var coinSide: CGFloat = 0.0
    private var images: (edge: CGImage, face: CGImage, mark: CGImage)?
    private var imagesPixelSide = 0

    private var knownBalance: Int64?
    /// The gravity in the screen's plane (UIKit axes, length up to 1), nil while there is no motion data.
    var gravityProvider: (() -> SIMD2<Double>?)?

    /// How far the card itself leans (a drag on it), -1…1 per axis in UIKit axes: the coins roll that way, on top of
    /// the device's gravity.
    var cardLean = SIMD2<Double>(0.0, 0.0)
    private static let leanStrength: Double = 2.2

    var isActive = false {
        didSet {
            if oldValue != self.isActive {
                self.updateDisplayLink()
            }
        }
    }

    var isEnabled = false {
        didSet {
            if oldValue != self.isEnabled {
                if !self.isEnabled {
                    self.removeAllCoins()
                    self.knownBalance = nil
                }
                self.isHidden = !self.isEnabled
                self.updateDisplayLink()
            }
        }
    }

    private var isReduceMotion: Bool {
        return UIAccessibility.isReduceMotionEnabled
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.isHidden = true
        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    // MARK: - Layout and balance

    func update(size: CGSize, cornerRadius: CGFloat) {
        self.layer.cornerRadius = cornerRadius
        guard size.width > 1.0, size.height > 1.0 else {
            return
        }
        let unitSize = CGSize(width: Self.cardUnitHeight * Double(size.width / size.height), height: Self.cardUnitHeight)
        let pointsPerUnit = size.height / CGFloat(Self.cardUnitHeight)
        if self.pointsPerUnit != pointsPerUnit || self.unitSize != unitSize {
            self.unitSize = unitSize
            self.pointsPerUnit = pointsPerUnit
            self.coinSide = CGFloat(2.0 * Self.radius * 1.04) * pointsPerUnit
            let scale = self.window?.screen.scale ?? UIScreen.main.scale
            let pixelSide = Int((self.coinSide * scale).rounded(.up))
            if pixelSide != self.imagesPixelSide, pixelSide > 0 {
                self.imagesPixelSide = pixelSide
                self.images = AlkuGramGramCoinArt.images(pixelSide: pixelSide)
                for coin in self.coins {
                    self.configureLayers(coin)
                }
            }
            for coin in self.coins {
                self.layoutLayers(coin)
            }
        }
    }

    /// The wallet's balance in nanoGRAM as the card shows it.
    func updateBalance(_ balance: Int64?) {
        guard self.isEnabled, let balance else {
            return
        }
        guard let knownBalance = self.knownBalance else {
            self.knownBalance = balance
            let count = AlkuGramGramCoinsSettings.coins(forNano: balance)
            if self.isReduceMotion {
                self.addSettledPile(count: count)
            } else {
                self.pending = max(0, count - self.coins.count)
            }
            self.updateDisplayLink()
            return
        }
        self.knownBalance = balance
        if balance > knownBalance {
            self.pour(count: AlkuGramGramCoinsSettings.coins(forNano: balance - knownBalance))
        } else if balance < knownBalance {
            let keep = AlkuGramGramCoinsSettings.coins(forNano: balance)
            self.pending = 0
            let live = self.coins.filter { !$0.isRemoving }
            if live.count > keep {
                for coin in live.prefix(live.count - keep) {
                    self.remove(coin)
                }
            }
        }
    }

    func pour(count: Int) {
        guard self.isEnabled, count > 0 else {
            return
        }
        if self.isReduceMotion {
            self.addSettledPile(count: count)
        } else {
            self.pending += count
            self.updateDisplayLink()
        }
    }

    // MARK: - Simulation

    private func updateDisplayLink() {
        let needsLink = self.isEnabled && self.isActive && !self.isReduceMotion && (!self.coins.isEmpty || self.pending > 0)
        if needsLink {
            if self.displayLink == nil {
                self.displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .fps(60)) { [weak self] frameDuration in
                    self?.step(frameDuration: frameDuration)
                }
            }
        } else {
            self.displayLink?.invalidate()
            self.displayLink = nil
        }
    }

    private func currentGravity() -> SIMD2<Double> {
        return self.deviceGravity() + self.cardLean * Self.leanStrength
    }

    private func deviceGravity() -> SIMD2<Double> {
        #if DEBUG
        if let override = AlkuGramGramCoinsDebug.gravityOverride() {
            return override
        }
        #endif
        if let gravity = self.gravityProvider?() {
            return gravity
        }
        // No motion data (the simulator, Reduce Motion): the coins lie at the bottom of the card.
        return SIMD2<Double>(0.0, 0.8)
    }

    private func step(frameDuration: Double) {
        #if DEBUG
        if let deposit = AlkuGramGramCoinsDebug.takeDeposit() {
            self.pour(count: AlkuGramGramCoinsSettings.coins(forNano: deposit))
        }
        #endif
        let dt = min(max(frameDuration, 1.0 / 120.0), 0.05)
        self.time += dt
        self.spawnTimer += dt
        let gravity = self.currentGravity()
        if self.pending > 0 && self.spawnTimer >= Self.spawnInterval {
            self.spawnTimer = 0.0
            self.pending -= 1
            self.spawn(gravity: gravity)
        }
        let substep = min(dt, 0.04) / 2.0
        self.simulate(substep, gravity: gravity)
        self.simulate(substep, gravity: gravity)
        self.render()
    }

    private func simulate(_ d: Double, gravity: SIMD2<Double>) {
        let r = Self.radius
        let low = SIMD2<Double>(r, r)
        let high = SIMD2<Double>(Double(self.unitSize.width) - r, Double(self.unitSize.height) - r)
        let acceleration = gravity * Self.gravityStrength
        let damping = max(0.0, 1.0 - 0.8 * d)
        if simd_length(gravity) > 0.05 {
            self.lastGravityDirection = simd_normalize(gravity)
        }
        let down = self.lastGravityDirection
        for coin in self.coins where !coin.isRemoving {
            var velocity = (coin.velocity + acceleration * d) * damping
            var position = coin.position + velocity * d
            if position.x < low.x || position.x > high.x {
                position.x = min(max(position.x, low.x), high.x)
                velocity.x = -velocity.x * Self.wallRestitution
            }
            if position.y < low.y || position.y > high.y {
                position.y = min(max(position.y, low.y), high.y)
                velocity.y = -velocity.y * Self.wallRestitution
            }
            coin.position = position
            coin.velocity = velocity
            // Rolling on the surface that gravity presses it against.
            coin.roll += (velocity.x * down.y - velocity.y * down.x) / r * d
        }
        // Pairwise: push overlapping coins apart and cancel the speed with which they approach each other.
        let live = self.coins.filter { !$0.isRemoving }
        let minDistance = 2.0 * r
        for i in 0 ..< live.count {
            for j in (i + 1) ..< max(i + 1, live.count) {
                let a = live[i]
                let b = live[j]
                var delta = a.position - b.position
                var distance = simd_length(delta)
                if distance >= minDistance {
                    continue
                }
                if distance < 0.0001 {
                    delta = SIMD2<Double>(Double((a.id * 7919) % 13) - 6.0, 1.0)
                    distance = simd_length(delta)
                }
                let normal = delta / distance
                let overlap = minDistance - distance
                a.position += normal * (overlap * 0.5)
                b.position -= normal * (overlap * 0.5)
                let approach = simd_dot(a.velocity - b.velocity, normal)
                if approach < 0.0 {
                    let impulse = -(1.0 + Self.coinRestitution) * approach * 0.5
                    a.velocity += normal * impulse
                    b.velocity -= normal * impulse
                }
            }
        }
        for coin in live {
            coin.position = simd_clamp(coin.position, low, high)
        }
    }

    private func spawn(gravity: SIMD2<Double>) {
        let r = Self.radius
        let size = SIMD2<Double>(Double(self.unitSize.width), Double(self.unitSize.height))
        let down = simd_length(gravity) > 0.05 ? simd_normalize(gravity) : self.lastGravityDirection
        let id = self.nextId
        self.nextId += 1
        // From the edge opposite to gravity (the top of the card while the phone is held upright), across its width.
        let side = SIMD2<Double>(-down.y, down.x)
        let center = size * 0.5
        let reach = abs(side.x) * (size.x * 0.5 - r) + abs(side.y) * (size.y * 0.5 - r)
        let depth = abs(down.x) * (size.x * 0.5 - r) + abs(down.y) * (size.y * 0.5 - r)
        let spread = Double.random(in: -1.0 ... 1.0) * reach
        let position = simd_clamp(center - down * depth + side * spread, SIMD2<Double>(r, r), size - SIMD2<Double>(r, r))
        let velocity = down * 2.0 + side * Double.random(in: -1.5 ... 1.5)
        let coin = Coin(id: id, position: position, velocity: velocity, roll: Double.random(in: 0.0 ..< 2.0 * Double.pi))
        self.insert(coin, animated: true)
    }

    /// Reduce Motion: the coins appear where they would have come to rest, and nothing moves afterwards.
    private func addSettledPile(count: Int) {
        guard count > 0 else {
            return
        }
        let gravity = SIMD2<Double>(0.0, 1.0)
        for _ in 0 ..< count {
            self.spawn(gravity: gravity)
            for _ in 0 ..< 12 {
                self.simulate(1.0 / 120.0, gravity: gravity)
            }
        }
        for _ in 0 ..< 360 {
            self.simulate(1.0 / 120.0, gravity: gravity)
        }
        for coin in self.coins {
            coin.velocity = .zero
        }
        self.render()
    }

    private func insert(_ coin: Coin, animated: Bool) {
        self.configureLayers(coin)
        self.layoutLayers(coin)
        self.coins.append(coin)
        self.layer.addSublayer(coin.layer)
        self.applyPosition(coin)
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = 0.15
            coin.layer.add(fade, forKey: "appear")
        }
        if !self.isReduceMotion {
            self.addSway(coin)
        }
        let live = self.coins.filter { !$0.isRemoving }
        if live.count > Self.maxCoins {
            for oldest in live.prefix(live.count - Self.maxCoins) {
                self.remove(oldest)
            }
        }
    }

    private func remove(_ coin: Coin) {
        guard !coin.isRemoving else {
            return
        }
        coin.isRemoving = true
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            coin.layer.removeFromSuperlayer()
            self?.coins.removeAll(where: { $0 === coin })
            self?.updateDisplayLink()
        }
        coin.layer.opacity = 0.0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        fade.duration = 0.25
        coin.layer.add(fade, forKey: "disappear")
        CATransaction.commit()
    }

    private func removeAllCoins() {
        for coin in self.coins {
            coin.layer.removeFromSuperlayer()
        }
        self.coins.removeAll()
        self.pending = 0
    }

    // MARK: - Layers

    private func configureLayers(_ coin: Coin) {
        guard let images = self.images else {
            return
        }
        coin.edgeLayer.contents = images.edge
        coin.faceLayer.contents = images.face
        coin.markLayer.contents = images.mark
        if coin.tiltLayer.superlayer == nil {
            coin.layer.addSublayer(coin.tiltLayer)
            coin.tiltLayer.addSublayer(coin.edgeLayer)
            coin.tiltLayer.addSublayer(coin.faceLayer)
            coin.tiltLayer.addSublayer(coin.markLayer)
            coin.layer.shadowColor = UIColor(rgb: 0x06264f).cgColor
            coin.layer.shadowOpacity = 0.35
        }
    }

    private func layoutLayers(_ coin: Coin) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = self.coinSide
        let bounds = CGRect(origin: .zero, size: CGSize(width: side, height: side))
        let k = self.pointsPerUnit / (220.0 / CGFloat(Self.cardUnitHeight))
        coin.layer.bounds = bounds
        coin.layer.shadowPath = CGPath(ellipseIn: bounds.insetBy(dx: side * 0.02, dy: side * 0.02), transform: nil)
        coin.layer.shadowRadius = 3.0 * k
        coin.layer.shadowOffset = CGSize(width: 0.0, height: 2.0 * k)
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / max(1.0, side * 8.0)
        coin.layer.sublayerTransform = perspective
        coin.tiltLayer.frame = bounds
        coin.edgeLayer.bounds = bounds
        coin.edgeLayer.position = CGPoint(x: side * 0.5, y: side * 0.55)
        coin.faceLayer.frame = bounds
        coin.markLayer.bounds = bounds
        coin.markLayer.position = CGPoint(x: side * 0.5, y: side * 0.5)
        CATransaction.commit()
        if coin.tiltLayer.animation(forKey: "sway") != nil {
            self.addSway(coin)
        }
    }

    /// A slow idle turn around the vertical axis (±22°) with the darker edge sliding out from under the face, so
    /// the coin reads as a thick disc.
    private func addSway(_ coin: Coin) {
        let samples = 32
        let period = 2.0 * Double.pi / 0.8
        let phase = Double(coin.id) * 1.7
        var angles: [NSNumber] = []
        var edgeX: [NSNumber] = []
        let side = Double(self.coinSide)
        for i in 0 ... samples {
            let angle = sin(Double(i) / Double(samples) * 2.0 * Double.pi + phase) * 22.0 * Double.pi / 180.0
            angles.append(NSNumber(value: angle))
            edgeX.append(NSNumber(value: side * 0.5 + sin(angle) * side * 0.09))
        }
        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.y")
        sway.values = angles
        sway.duration = period
        sway.repeatCount = .infinity
        sway.isRemovedOnCompletion = false
        coin.tiltLayer.add(sway, forKey: "sway")
        let edge = CAKeyframeAnimation(keyPath: "position.x")
        edge.values = edgeX
        edge.duration = period
        edge.repeatCount = .infinity
        edge.isRemovedOnCompletion = false
        coin.edgeLayer.add(edge, forKey: "sway")
    }

    private func applyPosition(_ coin: Coin) {
        coin.layer.position = CGPoint(x: CGFloat(coin.position.x) * self.pointsPerUnit, y: CGFloat(coin.position.y) * self.pointsPerUnit)
        coin.markLayer.transform = CATransform3DMakeRotation(CGFloat(coin.roll), 0.0, 0.0, 1.0)
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for coin in self.coins where !coin.isRemoving {
            self.applyPosition(coin)
        }
        CATransaction.commit()
    }
}

#if DEBUG
/// Debug-only stand-ins for what the simulator cannot do: tilt (`defaults write <bundle> alkugram.debug.coinsGravity
/// "-0.7,0.7"`, empty to clear) and an incoming transfer (`alkugram.debug.coinsDeposit -int <GRAM>`, poured when the value changes).
enum AlkuGramGramCoinsDebug {
    private static var lastRead: CFTimeInterval = 0.0
    private static var cachedGravity: SIMD2<Double>?
    private static var cachedDeposit: Int = 0
    private static var lastDeposit: Int?

    private static func refresh() {
        let now = CACurrentMediaTime()
        guard now - Self.lastRead > 0.25 else {
            return
        }
        Self.lastRead = now
        let defaults = UserDefaults.standard
        if let string = defaults.string(forKey: "alkugram.debug.coinsGravity") {
            let parts = string.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            Self.cachedGravity = parts.count == 2 ? SIMD2<Double>(parts[0], parts[1]) : nil
        } else {
            Self.cachedGravity = nil
        }
        // The app cannot clear a value written from outside (`simctl spawn … defaults write`), so a deposit is a
        // change of the value: write another number (e.g. 20, then 21) to pour again.
        let deposit = defaults.integer(forKey: "alkugram.debug.coinsDeposit")
        if let lastDeposit = Self.lastDeposit, deposit != lastDeposit, deposit > 0 {
            Self.cachedDeposit += deposit
        }
        Self.lastDeposit = deposit
    }

    static func gravityOverride() -> SIMD2<Double>? {
        Self.refresh()
        return Self.cachedGravity
    }

    static func takeDeposit() -> Int64? {
        Self.refresh()
        guard Self.cachedDeposit > 0 else {
            return nil
        }
        let value = Int64(Self.cachedDeposit) * 1_000_000_000
        Self.cachedDeposit = 0
        return value
    }
}
#endif

/// The coin's three images, drawn in 0…100 SVG-style coordinates: the darker edge disc (offset under the face to
/// fake thickness), the domed face with its rim and highlight (stays upright) and the white gem with the sparkle
/// (turns as the coin rolls).
enum AlkuGramGramCoinArt {
    private static var cache: [Int: (edge: CGImage, face: CGImage, mark: CGImage)] = [:]

    static func images(pixelSide: Int) -> (edge: CGImage, face: CGImage, mark: CGImage)? {
        if let cached = Self.cache[pixelSide] {
            return cached
        }
        guard let edge = Self.render(pixelSide, Self.drawEdge),
              let face = Self.render(pixelSide, Self.drawFace),
              let mark = Self.render(pixelSide, Self.drawMark) else {
            return nil
        }
        let result = (edge, face, mark)
        Self.cache[pixelSide] = result
        return result
    }

    private static func color(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
        return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [CGFloat((hex >> 16) & 255) / 255.0, CGFloat((hex >> 8) & 255) / 255.0, CGFloat(hex & 255) / 255.0, alpha])!
    }

    private static func render(_ pixelSide: Int, _ draw: (CGContext, CGFloat) -> Void) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelSide, height: pixelSide, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let side = CGFloat(pixelSide)
        context.translateBy(x: 0.0, y: side)
        context.scaleBy(x: side / 100.0, y: -side / 100.0)
        draw(context, side / 192.0)
        return context.makeImage()
    }

    private static func circle(_ r: CGFloat) -> CGPath {
        return CGPath(ellipseIn: CGRect(x: 50.0 - r, y: 50.0 - r, width: 2.0 * r, height: 2.0 * r), transform: nil)
    }

    private static func linear(_ context: CGContext, _ path: CGPath, _ colors: [CGColor], _ locations: [CGFloat], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations) else {
            return
        }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private static func radial(_ context: CGContext, _ path: CGPath, _ colors: [CGColor], _ locations: [CGFloat], center: CGPoint, radius: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations) else {
            return
        }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: radius, options: [.drawsAfterEndLocation])
        context.restoreGState()
    }

    private static func drawEdge(_ context: CGContext, _ pixelScale: CGFloat) {
        Self.linear(context, Self.circle(49.0), [Self.color(0x2f7fd6), Self.color(0x0b3f86)], [0.0, 1.0], from: CGPoint(x: 0.0, y: 0.0), to: CGPoint(x: 100.0, y: 100.0))
    }

    private static func drawFace(_ context: CGContext, _ pixelScale: CGFloat) {
        Self.linear(context, Self.circle(49.0), [Self.color(0xa8dcff), Self.color(0x4aa6f5), Self.color(0x0f55ad)], [0.0, 0.5, 1.0], from: CGPoint(x: 50.0, y: 0.0), to: CGPoint(x: 50.0, y: 100.0))
        Self.radial(context, Self.circle(43.0), [Self.color(0x6fc6ff), Self.color(0x2b8ff0), Self.color(0x1663c4)], [0.0, 0.55, 1.0], center: CGPoint(x: 38.0, y: 32.0), radius: 70.0)
        context.addPath(Self.circle(39.5))
        context.setStrokeColor(Self.color(0xffffff, 0.22))
        context.setLineWidth(1.5)
        context.strokePath()
        Self.radial(context, Self.circle(43.0), [Self.color(0xffffff, 0.5), Self.color(0xffffff, 0.0)], [0.0, 1.0], center: CGPoint(x: 32.0, y: 24.0), radius: 34.0)
    }

    private static func drawMark(_ context: CGContext, _ pixelScale: CGFloat) {
        let gem = CGMutablePath()
        gem.move(to: CGPoint(x: 38, y: 30))
        gem.addLine(to: CGPoint(x: 62, y: 30))
        gem.addQuadCurve(to: CGPoint(x: 67, y: 32), control: CGPoint(x: 65, y: 30))
        gem.addLine(to: CGPoint(x: 75, y: 40))
        gem.addQuadCurve(to: CGPoint(x: 75, y: 46), control: CGPoint(x: 77, y: 43))
        gem.addLine(to: CGPoint(x: 52.5, y: 74))
        gem.addQuadCurve(to: CGPoint(x: 47.5, y: 74), control: CGPoint(x: 50, y: 77))
        gem.addLine(to: CGPoint(x: 25, y: 46))
        gem.addQuadCurve(to: CGPoint(x: 25, y: 40), control: CGPoint(x: 23, y: 43))
        gem.addLine(to: CGPoint(x: 33, y: 32))
        gem.addQuadCurve(to: CGPoint(x: 38, y: 30), control: CGPoint(x: 35, y: 30))
        gem.closeSubpath()
        // Shadow offsets and blur are in device pixels, not in the 0…100 space; the prototype drew at 192 px.
        context.setShadow(offset: CGSize(width: 0.0, height: -1.2 * pixelScale), blur: 2.0 * pixelScale, color: Self.color(0x06315f, 0.45))
        context.addPath(gem)
        context.setFillColor(Self.color(0xffffff))
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0.0, color: nil)
        let star = CGMutablePath()
        star.move(to: CGPoint(x: 59, y: 37))
        star.addQuadCurve(to: CGPoint(x: 68, y: 46), control: CGPoint(x: 60.5, y: 44.5))
        star.addQuadCurve(to: CGPoint(x: 59, y: 55), control: CGPoint(x: 60.5, y: 47.5))
        star.addQuadCurve(to: CGPoint(x: 50, y: 46), control: CGPoint(x: 57.5, y: 47.5))
        star.addQuadCurve(to: CGPoint(x: 59, y: 37), control: CGPoint(x: 57.5, y: 44.5))
        star.closeSubpath()
        context.addPath(star)
        context.setFillColor(Self.color(0x2b8ff0))
        context.fillPath()
    }
}
