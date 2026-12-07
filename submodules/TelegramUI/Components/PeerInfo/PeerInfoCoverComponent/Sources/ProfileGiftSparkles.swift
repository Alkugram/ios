import Foundation
import UIKit
import simd

/// The sparkles inside a gift's drop: points on a slowly turning globe, which slosh when the drop moves. While the
/// drop is held they grow into the gift's pattern symbols. `packed` gives 8 floats per sparkle, as the drop's shader
/// reads them: x, y (points from the drop's center), size, cos and sin of its rotation, symbol opacity, glow, and
/// whether it is on the near half (> 0.5).
final class ProfileGiftSparkles {
    private struct Star {
        var point: SIMD3<Float>
        var phase: Float
        var frequency: Float
        var size: Float
        var rotation: Float
    }

    private let stars: [Star]
    private var spin: Float = 0.0
    private var lastCenter: CGPoint?
    private var slosh: SIMD2<Float> = .zero
    private var sloshVelocity: SIMD2<Float> = .zero

    init(count: Int, seed: UInt64) {
        var state = seed &+ 0x9E3779B97F4A7C15
        func next() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float((state >> 33) & 0xFFFFFF) / Float(0xFFFFFF)
        }
        var stars: [Star] = []
        let golden = Float.pi * (3.0 - sqrt(5.0))
        for index in 0 ..< count {
            let y = 1.0 - (Float(index) + 0.5) / Float(count) * 2.0
            let r = sqrt(max(0.0, 1.0 - y * y))
            let theta = golden * Float(index) + next() * 0.6
            let point = SIMD3<Float>(cos(theta) * r, y * 0.92, sin(theta) * r)
            stars.append(Star(point: point * (0.55 + 0.35 * next()), phase: next() * 6.28, frequency: 1.2 + next() * 2.2, size: 0.7 + next() * 0.6, rotation: next() * 6.28))
        }
        self.stars = stars
    }

    func step(dt: Double, center: CGPoint, radius: CGFloat, grow: CGFloat) {
        let dt = Float(min(max(dt, 0.0), 0.05))
        self.spin += dt * (0.45 + 0.5 * Float(grow))
        if let lastCenter = self.lastCenter, dt > 0.0 {
            // The contents lag the drop: kicked against its motion, they swing back.
            let velocity = SIMD2<Float>(Float(center.x - lastCenter.x), Float(center.y - lastCenter.y)) / dt
            self.sloshVelocity -= velocity * 0.0009
        }
        self.lastCenter = center
        let omega: Float = 9.0
        self.sloshVelocity += (-omega * omega * self.slosh - 2.0 * 0.35 * omega * self.sloshVelocity) * dt
        self.slosh += self.sloshVelocity * dt
        let length = simd_length(self.slosh)
        if length > 0.45 {
            self.slosh *= 0.45 / length
        }
    }

    func packed(radius: CGFloat, time: Double, grow: CGFloat, beat: CGFloat) -> [Float] {
        let radius = Float(radius)
        let grow = max(0.0, min(1.0, Float(grow)))
        let beat = Float(beat)
        let time = Float(time.truncatingRemainder(dividingBy: 3600.0))
        let tilt: Float = 0.38
        let c = cos(self.spin)
        let s = sin(self.spin)
        var result: [Float] = []
        result.reserveCapacity(self.stars.count * 8)
        for star in self.stars {
            var p = star.point * (1.0 + 0.25 * grow)
            p = SIMD3<Float>(p.x * c + p.z * s, p.y, -p.x * s + p.z * c)
            p = SIMD3<Float>(p.x, p.y * cos(tilt) - p.z * sin(tilt), p.y * sin(tilt) + p.z * cos(tilt))
            let depth = (p.z + 1.0) * 0.5
            var x = p.x * radius * 0.82 + self.slosh.x * radius * (0.4 + 0.6 * depth)
            var y = p.y * radius * 0.82 + self.slosh.y * radius * (0.4 + 0.6 * depth)
            let distance = sqrt(x * x + y * y)
            let limit = radius * 0.86
            if distance > limit {
                x *= limit / distance
                y *= limit / distance
            }
            let front = p.z > 0.0
            let twinkle = 0.5 + 0.5 * sin(time * star.frequency + star.phase)
            let starSize = radius * 0.1 * star.size * (0.8 + 0.4 * twinkle) * (1.0 + 0.5 * beat)
            let symbolSize = radius * 0.34 * (0.75 + 0.25 * star.size) * (0.85 + 0.3 * depth)
            let size = starSize + (symbolSize - starSize) * grow
            let rotation = star.rotation + time * 0.3
            let symbol = grow * (front ? 0.95 : 0.5)
            let glow = (0.35 + 0.65 * twinkle) * (1.0 - 0.75 * grow) * (front ? 1.0 : 0.55) * (1.0 + beat)
            result.append(contentsOf: [x, y, size, cos(rotation), sin(rotation), symbol, glow, front ? 1.0 : 0.0])
        }
        return result
    }
}
