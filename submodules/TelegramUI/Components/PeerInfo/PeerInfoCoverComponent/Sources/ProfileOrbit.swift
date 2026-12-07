import Foundation
import UIKit

/// What the profile's track does at a moment, for the gifts to move with it. `on` fades the whole effect in and out.
struct ProfileOrbitPulse {
    struct Hit {
        var since: Double
        var accent: Double
    }

    var on: Double
    var beat: Double
    var bass: Double
    var energy: Double
    var recent: [Hit]

    static let silence = ProfileOrbitPulse(on: 0.0, beat: 0.0, bass: 0.0, energy: 0.0, recent: [])

    /// A ring that runs out from the avatar on every hit: its strength `delay` seconds after the hit.
    func ripple(delay: Double) -> Double {
        var value = 0.0
        for hit in self.recent {
            let t = hit.since - delay
            if t >= 0.0 {
                value = max(value, hit.accent * exp(-t * 7.0))
            }
        }
        return value * self.on
    }
}

/// One gift on the orbit at one frame, in orbit units: the avatar's center is the origin, and `z` runs from -100 (the
/// far side, behind the avatar) to 100 (the near side, in front of it).
struct ProfileOrbitMoment {
    var id: String
    var position: CGPoint
    var z: CGFloat
    var radius: CGFloat
    /// The drop's stretch: toward where it is being pulled, opposite to where it is going.
    var pull: CGSize
    var squash: CGSize
    /// 0...1 while the gift is held: the drop swells and its symbols come out.
    var grow: CGFloat
    var glow: CGFloat
    /// How much the surface ripples.
    var liquid: CGFloat
    var beat: CGFloat
    var isPlaying: Bool
}

/// The gifts' carousel around the avatar. The rings are tilted circles seen from slightly above, so a gift on the
/// near half passes in front of the avatar and on the far half behind it. The carousel cruises slowly; a drag on empty
/// space spins it, a drag on a gift pulls that gift off its place, and letting go throws it: it springs back.
final class ProfileOrbit {
    struct Satellite {
        let id: String
        var ringIndex: Int = 0
        var angle: CGFloat = 0.0
        var targetAngle: CGFloat = 0.0
        var presence: CGFloat = 0.0
        var presenceVelocity: CGFloat = 0.0
        var leaving = false
        var offset: CGPoint = .zero
        var offsetVelocity: CGPoint = .zero
        var grow: CGFloat = 0.0
        var growVelocity: CGFloat = 0.0
        var pull: CGSize = .zero
        var pullVelocity: CGSize = .zero
        var jelly: CGFloat = 0.0
        var jellyVelocity: CGFloat = 0.0
        var held = false
        var lastPosition: CGPoint = .zero
        var lastZ: CGFloat = 0.0
        var lastRadius: CGFloat = 0.0
        var crowd: CGPoint = .zero
        /// The gift's own speed along its ring after a throw, rad/s; friction brings it back to the carousel's.
        var spin: CGFloat = 0.0
        /// While positive the gift glides to its laid-out slot (gifts were added or removed); otherwise it stays wherever
        /// it was thrown, kept apart from its neighbours.
        var settle: CGFloat = 1.0
    }

    enum Outcome {
        case tapped(String)
        case thrown(String)
        case spun
    }

    private enum Touch {
        case spin(startPhase: CGFloat)
        case grab(id: String, grabOffset: CGPoint)
    }

    static let baseRadius: CGFloat = 27.5

    private(set) var satellites: [Satellite] = []
    private let keepsHeldGiftCentered: Bool

    var reduceMotion = false
    /// The carousel's own speed, rad/s.
    var cruise: CGFloat = 0.35
    var direction: CGFloat = 1.0
    var maxSpeed: CGFloat = 14.0
    var bounds: CGRect = .zero
    var center: CGPoint = .zero
    var avatarRadius: CGFloat = 60.0

    private var phase: CGFloat = 0.0
    private var angularVelocity: CGFloat = 0.35
    private var touch: Touch?
    private var touchPoint: CGPoint = .zero
    private var touchStart: CGPoint = .zero
    private var groove: CGFloat = 0.0
    private var throb: CGFloat = 0.0

    init(ids: [String], keepsHeldGiftCentered: Bool) {
        self.keepsHeldGiftCentered = keepsHeldGiftCentered
        self.setIds(ids)
    }

    var hasTouch: Bool {
        return self.touch != nil
    }

    var isMoving: Bool {
        if self.satellites.isEmpty {
            return false
        }
        if !self.reduceMotion {
            return true
        }
        if self.touch != nil {
            return true
        }
        for satellite in self.satellites {
            if satellite.leaving || abs(satellite.presence - 1.0) > 0.001 || abs(satellite.presenceVelocity) > 0.001 {
                return true
            }
            if hypot(satellite.offset.x, satellite.offset.y) > 0.05 || hypot(satellite.offsetVelocity.x, satellite.offsetVelocity.y) > 0.5 {
                return true
            }
            if satellite.grow > 0.001 || abs(satellite.jelly) > 0.001 || abs(satellite.spin) > 0.001 || satellite.settle > 0.0 {
                return true
            }
        }
        return false
    }

    func setIds(_ ids: [String]) {
        var existing: [String: Satellite] = [:]
        for satellite in self.satellites {
            existing[satellite.id] = satellite
        }
        var result: [Satellite] = []
        let count = ids.count
        let relayout = count != self.satellites.filter({ !$0.leaving }).count
        let layout = ProfileOrbit.ringLayout(count: count)
        for (index, id) in ids.enumerated() {
            let previous = existing.removeValue(forKey: id)
            var satellite = previous ?? Satellite(id: id)
            let slot = layout[index]
            satellite.ringIndex = slot.ring
            satellite.targetAngle = slot.angle
            if previous == nil {
                satellite.angle = slot.angle
            }
            if relayout {
                satellite.settle = 1.2
            }
            satellite.leaving = false
            result.append(satellite)
        }
        for (_, var satellite) in existing {
            satellite.leaving = true
            satellite.held = false
            result.append(satellite)
        }
        self.satellites = result
        if case let .grab(id, _)? = self.touch, !ids.contains(id) {
            self.touch = nil
        }
    }

    /// Up to five gifts on the inner ring and the rest on the outer one, alternating, spread evenly on each.
    private static func ringLayout(count: Int) -> [(ring: Int, angle: CGFloat)] {
        if count == 0 {
            return []
        }
        let innerCount = count <= 3 ? count : max(2, min(5, (count + 1) / 2))
        let outerCount = count - innerCount
        var result: [(ring: Int, angle: CGFloat)] = []
        var inner = 0
        var outer = 0
        for index in 0 ..< count {
            let useInner: Bool
            if outer >= outerCount {
                useInner = true
            } else if inner >= innerCount {
                useInner = false
            } else {
                useInner = index % 2 == 0
            }
            if useInner {
                let angle = -CGFloat.pi / 2.0 + CGFloat(inner) / CGFloat(innerCount) * 2.0 * .pi + 0.35
                result.append((0, angle))
                inner += 1
            } else {
                let angle = -CGFloat.pi / 2.0 + (CGFloat(outer) + 0.5) / CGFloat(max(1, outerCount)) * 2.0 * .pi - 0.2
                result.append((1, angle))
                outer += 1
            }
        }
        return result
    }

    /// A ring's shape: its horizontal radius, how flat it is seen, and its tilt.
    private func ringGeometry(_ ringIndex: Int) -> (rx: CGFloat, ry: CGFloat, tilt: CGFloat, lift: CGFloat) {
        let r = self.avatarRadius
        let base: CGFloat = ringIndex == 0 ? r + 46.0 : r + 96.0
        var maxHorizontal = base
        if self.bounds.width > 0.0 {
            maxHorizontal = min(self.center.x - self.bounds.minX, self.bounds.maxX - self.center.x) - ProfileOrbit.baseRadius * 1.15 - 6.0
        }
        let rx = max(r + 20.0, min(base, maxHorizontal))
        let tilt: CGFloat = ringIndex == 0 ? 0.12 : -0.11
        // The near point stays above the name under the avatar, the far point clear of the status bar.
        let maxDown = r + 10.0 - ProfileOrbit.baseRadius * 0.55
        let ry = max(rx * 0.1, min(rx * 0.34, (maxDown - abs(sin(tilt)) * rx) / max(0.5, cos(tilt))))
        let lift: CGFloat = ringIndex == 0 ? -2.0 : -6.0
        return (rx, ry, tilt, lift)
    }

    private func slotPosition(ringIndex: Int, angle: CGFloat) -> (point: CGPoint, z: CGFloat) {
        let geometry = self.ringGeometry(ringIndex)
        let x = geometry.rx * cos(angle)
        let y = geometry.ry * sin(angle)
        let rotatedX = x * cos(geometry.tilt) - y * sin(geometry.tilt)
        let rotatedY = x * sin(geometry.tilt) + y * cos(geometry.tilt) + geometry.lift
        return (CGPoint(x: self.center.x + rotatedX, y: self.center.y + rotatedY), 100.0 * sin(angle))
    }

    private func ringFactor(_ ringIndex: Int) -> CGFloat {
        return ringIndex == 0 ? 1.0 : 0.82
    }

    /// Where a point lies relative to a ring: the ring angle it projects to, and how far it is from the ring.
    private func projectOnRing(_ ringIndex: Int, point: CGPoint) -> (angle: CGFloat, distance: CGFloat) {
        let geometry = self.ringGeometry(ringIndex)
        let px = point.x - self.center.x
        let py = point.y - self.center.y - geometry.lift
        let x = px * cos(geometry.tilt) + py * sin(geometry.tilt)
        let y = -px * sin(geometry.tilt) + py * cos(geometry.tilt)
        let angle = atan2(y / max(1.0, geometry.ry), x / max(1.0, geometry.rx))
        let onRing = self.slotPosition(ringIndex: ringIndex, angle: angle).point
        return (angle, hypot(point.x - onRing.x, point.y - onRing.y))
    }

    /// The ring's direction of travel at an angle, in points per radian.
    private func ringTangent(_ ringIndex: Int, angle: CGFloat) -> CGPoint {
        let geometry = self.ringGeometry(ringIndex)
        let x = -geometry.rx * sin(angle)
        let y = geometry.ry * cos(angle)
        return CGPoint(x: x * cos(geometry.tilt) - y * sin(geometry.tilt), y: x * sin(geometry.tilt) + y * cos(geometry.tilt))
    }

    func hitTest(_ point: CGPoint) -> String? {
        var result: (id: String, z: CGFloat)?
        for satellite in self.satellites where !satellite.leaving && satellite.presence > 0.3 {
            let distance = hypot(point.x - satellite.lastPosition.x, point.y - satellite.lastPosition.y)
            if distance <= max(satellite.lastRadius, ProfileOrbit.baseRadius * 0.6) * 1.15 {
                if let current = result, current.z >= satellite.lastZ {
                    continue
                }
                result = (satellite.id, satellite.lastZ)
            }
        }
        return result?.id
    }

    /// A touch: the first call (zero translation) picks what it moves, a gift under `from` or the carousel.
    func drag(translation: CGSize, from: CGPoint, now: Double) -> Bool {
        if self.touch == nil {
            self.touchStart = from
            if let id = self.hitTest(from), let index = self.satellites.firstIndex(where: { $0.id == id }) {
                let grabOffset = CGPoint(x: self.satellites[index].lastPosition.x - from.x, y: self.satellites[index].lastPosition.y - from.y)
                self.touch = .grab(id: id, grabOffset: grabOffset)
                self.satellites[index].held = true
                self.satellites[index].jellyVelocity += 5.0
            } else {
                self.touch = .spin(startPhase: self.phase)
            }
        }
        self.touchPoint = CGPoint(x: from.x + translation.width, y: from.y + translation.height)
        switch self.touch {
        case let .spin(startPhase)?:
            let effectiveRadius = self.avatarRadius + 70.0
            self.phase = startPhase - translation.width / effectiveRadius
            self.angularVelocity = 0.0
            return false
        case .grab?:
            return true
        case .none:
            return false
        }
    }

    func release(translation: CGSize, velocity: CGSize, now: Double, wasDragged: Bool) -> Outcome? {
        guard let touch = self.touch else {
            return nil
        }
        self.touch = nil
        switch touch {
        case .spin:
            if !wasDragged {
                return nil
            }
            let effectiveRadius = self.avatarRadius + 70.0
            var speed = -velocity.width / effectiveRadius
            speed = max(-self.maxSpeed, min(self.maxSpeed, speed))
            self.angularVelocity = speed
            if abs(speed) > 0.05 {
                self.direction = speed > 0.0 ? 1.0 : -1.0
            }
            return .spun
        case let .grab(id, _):
            guard let index = self.satellites.firstIndex(where: { $0.id == id }) else {
                return nil
            }
            self.satellites[index].held = false
            if !wasDragged {
                self.satellites[index].jellyVelocity -= 4.0
                return .tapped(id)
            }
            var throwVelocity = CGPoint(x: velocity.width, y: velocity.height)
            let speed = hypot(throwVelocity.x, throwVelocity.y)
            let maxThrow: CGFloat = 2200.0
            if speed > maxThrow {
                throwVelocity = CGPoint(x: throwVelocity.x / speed * maxThrow, y: throwVelocity.y / speed * maxThrow)
            }
            // The gift joins whichever ring it was let go nearest to, where it was let go, and travels along it in the
            // direction of the throw; only the part of the throw across the ring springs back.
            var satellite = self.satellites[index]
            let position = satellite.lastPosition
            let inner = self.projectOnRing(0, point: position)
            let outer = self.projectOnRing(1, point: position)
            let ringIndex = outer.distance < inner.distance * 0.8 ? 1 : 0
            let projected = ringIndex == 0 ? inner : outer
            let factor = self.ringFactor(ringIndex)
            satellite.ringIndex = ringIndex
            satellite.angle = projected.angle - self.phase * factor
            satellite.settle = 0.0
            let slot = self.slotPosition(ringIndex: ringIndex, angle: projected.angle).point
            satellite.offset = CGPoint(x: position.x - slot.x, y: position.y - slot.y)
            satellite.crowd = .zero
            let tangent = self.ringTangent(ringIndex, angle: projected.angle)
            let tangentLengthSquared = max(1.0, tangent.x * tangent.x + tangent.y * tangent.y)
            var spin = (throwVelocity.x * tangent.x + throwVelocity.y * tangent.y) / tangentLengthSquared
            // A throw sends the gift gliding, not racing: a fraction of the flick, capped well below a spin's speed.
            spin *= 0.55
            spin = max(-4.5, min(4.5, spin))
            // The ring's own motion is already under the gift.
            spin -= self.angularVelocity * factor
            satellite.spin = spin
            let along = spin + self.angularVelocity * factor
            satellite.offsetVelocity = CGPoint(x: (throwVelocity.x - tangent.x * along) * 0.6, y: (throwVelocity.y - tangent.y * along) * 0.6)
            satellite.jellyVelocity -= 6.0
            self.satellites[index] = satellite
            return .thrown(id)
        }
    }

    func cancelTouch() {
        if case let .grab(id, _)? = self.touch, let index = self.satellites.firstIndex(where: { $0.id == id }) {
            self.satellites[index].held = false
        }
        self.touch = nil
    }

    func step(dt: Double, now: Double, pulse: ProfileOrbitPulse) -> [ProfileOrbitMoment] {
        let dt = CGFloat(min(max(dt, 0.0), 0.05))
        let beat = CGFloat(pulse.on * pulse.beat)
        let bass = CGFloat(pulse.on * pulse.bass)
        self.groove += (CGFloat(pulse.on) - self.groove) * (1.0 - exp(-dt / 0.4))
        self.throb = beat

        if self.reduceMotion {
            self.angularVelocity = 0.0
        } else if case .spin? = self.touch {
        } else {
            // A flick keeps the carousel turning for a few revolutions, either way, and friction slows it to the cruise.
            let target = self.direction * self.cruise * (1.0 + 0.6 * self.groove)
            let difference = target - self.angularVelocity
            let friction: CGFloat = 2.4 * dt
            if abs(difference) > friction {
                self.angularVelocity += difference > 0.0 ? friction : -friction
            } else {
                self.angularVelocity = target
            }
            self.phase += self.angularVelocity * dt
        }

        var grabbed: (id: String, grabOffset: CGPoint)?
        if case let .grab(id, grabOffset)? = self.touch {
            grabbed = (id, grabOffset)
        }

        // Neighbours that would cover each other part a little (from the last frame's positions).
        var crowdTargets: [CGPoint] = Array(repeating: .zero, count: self.satellites.count)
        for i in self.satellites.indices where !self.satellites[i].leaving && !self.satellites[i].held {
            for j in self.satellites.indices where j != i && !self.satellites[j].leaving {
                let a = self.satellites[i]
                let b = self.satellites[j]
                let dx = a.lastPosition.x - b.lastPosition.x
                let dy = a.lastPosition.y - b.lastPosition.y
                let distance = max(0.001, hypot(dx, dy))
                let minimum = (a.lastRadius + b.lastRadius) * 1.1
                if distance < minimum && minimum > 0.0 {
                    let push = (minimum - distance) * 0.5
                    crowdTargets[i].x += dx / distance * push
                    crowdTargets[i].y += dy / distance * push
                }
            }
        }

        // Gifts on one ring keep some room between them, so thrown ones end up spread out rather than in a clump.
        var spacingPush: [CGFloat] = Array(repeating: 0.0, count: self.satellites.count)
        for ringIndex in 0 ..< 2 {
            let members = self.satellites.indices.filter { self.satellites[$0].ringIndex == ringIndex && !self.satellites[$0].leaving }
            if members.count < 2 {
                continue
            }
            let minimumGap = 2.0 * CGFloat.pi / CGFloat(members.count) * 0.7
            for i in members {
                for j in members where j != i {
                    var delta = self.satellites[i].angle - self.satellites[j].angle
                    while delta > .pi { delta -= 2.0 * .pi }
                    while delta < -.pi { delta += 2.0 * .pi }
                    if abs(delta) < minimumGap {
                        spacingPush[i] += (delta >= 0.0 ? 1.0 : -1.0) * (minimumGap - abs(delta)) * 1.6
                    }
                }
            }
        }

        var moments: [ProfileOrbitMoment] = []
        var removed: [String] = []
        for index in self.satellites.indices {
            var satellite = self.satellites[index]
            let crowdTarget = crowdTargets[index]
            satellite.crowd.x += (crowdTarget.x - satellite.crowd.x) * (1.0 - exp(-dt / 0.3))
            satellite.crowd.y += (crowdTarget.y - satellite.crowd.y) * (1.0 - exp(-dt / 0.3))

            // Presence: out of the avatar with an overshoot, back into it when leaving.
            let presenceTarget: CGFloat = satellite.leaving ? 0.0 : 1.0
            let presenceOmega: CGFloat = satellite.leaving ? 14.0 : 9.0
            satellite.presenceVelocity += (presenceOmega * presenceOmega * (presenceTarget - satellite.presence) - 2.0 * 0.55 * presenceOmega * satellite.presenceVelocity) * dt
            satellite.presence += satellite.presenceVelocity * dt
            if self.reduceMotion {
                satellite.presence = presenceTarget
                satellite.presenceVelocity = 0.0
            }
            if satellite.leaving && satellite.presence < 0.02 {
                removed.append(satellite.id)
                continue
            }

            if satellite.settle > 0.0 {
                // A slot that moved (gifts added or removed) is reached along the ring.
                var delta = satellite.targetAngle - satellite.angle
                while delta > .pi { delta -= 2.0 * .pi }
                while delta < -.pi { delta += 2.0 * .pi }
                satellite.angle += delta * (1.0 - exp(-dt / 0.35))
                satellite.settle -= dt
            } else if !satellite.held {
                // A thrown gift coasts along its ring, and friction gives it back to the carousel.
                satellite.angle += satellite.spin * dt
                satellite.spin *= exp(-dt / 1.1)
                let friction: CGFloat = 0.3 * dt
                satellite.spin = abs(satellite.spin) > friction ? satellite.spin - (satellite.spin > 0.0 ? friction : -friction) : 0.0
                satellite.angle += spacingPush[index] * dt
            }

            let angle = satellite.angle + self.phase * self.ringFactor(satellite.ringIndex)
            let slot = self.slotPosition(ringIndex: satellite.ringIndex, angle: angle)
            let presence = max(0.0, satellite.presence)
            let slotPoint = CGPoint(x: self.center.x + (slot.point.x - self.center.x) * min(1.0, presence), y: self.center.y + (slot.point.y - self.center.y) * min(1.0, presence))

            let isHeld = grabbed?.id == satellite.id && satellite.held
            if isHeld, let grabbed {
                var target = self.touchPoint
                if !self.keepsHeldGiftCentered {
                    target.x += grabbed.grabOffset.x
                    target.y += grabbed.grabOffset.y
                } else {
                    // The gift slides under the finger over the first moments of the hold.
                    let settle = min(1.0, satellite.grow * 1.4)
                    target.x += grabbed.grabOffset.x * (1.0 - settle)
                    target.y += grabbed.grabOffset.y * (1.0 - settle)
                }
                let desired = CGPoint(x: target.x - slotPoint.x, y: target.y - slotPoint.y)
                // A stiff critically damped spring: the drop trails the finger a little.
                let omega: CGFloat = 32.0
                satellite.offsetVelocity.x += (omega * omega * (desired.x - satellite.offset.x) - 2.0 * omega * satellite.offsetVelocity.x) * dt
                satellite.offsetVelocity.y += (omega * omega * (desired.y - satellite.offset.y) - 2.0 * omega * satellite.offsetVelocity.y) * dt
            } else {
                // Back to the slot: an underdamped spring, so a throw overshoots once.
                let omega: CGFloat = 6.5
                let zeta: CGFloat = 0.62
                satellite.offsetVelocity.x += (-omega * omega * satellite.offset.x - 2.0 * zeta * omega * satellite.offsetVelocity.x) * dt
                satellite.offsetVelocity.y += (-omega * omega * satellite.offset.y - 2.0 * zeta * omega * satellite.offsetVelocity.y) * dt
            }
            satellite.offset.x += satellite.offsetVelocity.x * dt
            satellite.offset.y += satellite.offsetVelocity.y * dt
            if !isHeld && hypot(satellite.offset.x, satellite.offset.y) < 0.05 && hypot(satellite.offsetVelocity.x, satellite.offsetVelocity.y) < 0.5 {
                satellite.offset = .zero
                satellite.offsetVelocity = .zero
            }

            // Swell while held.
            let growTarget: CGFloat = isHeld ? 1.0 : 0.0
            let growOmega: CGFloat = isHeld ? 11.0 : 8.0
            satellite.growVelocity += (growOmega * growOmega * (growTarget - satellite.grow) - 2.0 * 0.6 * growOmega * satellite.growVelocity) * dt
            satellite.grow += satellite.growVelocity * dt
            if !isHeld && satellite.grow < 0.001 && abs(satellite.growVelocity) < 0.001 {
                satellite.grow = 0.0
                satellite.growVelocity = 0.0
            }

            // The drop stretches against its motion and lags behind it.
            let pullTarget = CGSize(width: -satellite.offsetVelocity.x * 0.045, height: -satellite.offsetVelocity.y * 0.045)
            let pullOmega: CGFloat = 22.0
            satellite.pullVelocity.width += (pullOmega * pullOmega * (pullTarget.width - satellite.pull.width) - 2.0 * 0.5 * pullOmega * satellite.pullVelocity.width) * dt
            satellite.pullVelocity.height += (pullOmega * pullOmega * (pullTarget.height - satellite.pull.height) - 2.0 * 0.5 * pullOmega * satellite.pullVelocity.height) * dt
            satellite.pull.width += satellite.pullVelocity.width * dt
            satellite.pull.height += satellite.pullVelocity.height * dt

            // Jelly: kicked by grabs, throws and the beat.
            let jellyTarget = beat * 0.35
            satellite.jellyVelocity += (-170.0 * (satellite.jelly - jellyTarget) - 7.0 * satellite.jellyVelocity) * dt
            satellite.jelly = max(-1.2, min(1.2, satellite.jelly + satellite.jellyVelocity * dt))

            let crowdWeight = 1.0 - max(0.0, min(1.0, satellite.grow))
            let position = CGPoint(x: slotPoint.x + satellite.offset.x + satellite.crowd.x * crowdWeight, y: slotPoint.y + satellite.offset.y + satellite.crowd.y * crowdWeight)
            // A held gift comes to the front.
            let z = slot.z + (100.0 + 40.0 - slot.z) * max(0.0, min(1.0, satellite.grow))
            let perspective = 1.0 + 0.16 * slot.z / 100.0
            // A held gift swells to about the avatar's size.
            let restingRadius = ProfileOrbit.baseRadius * perspective
            let heldRadius = max(restingRadius * 1.22, self.avatarRadius * 0.95)
            let radius = (restingRadius + (heldRadius - restingRadius) * satellite.grow) * (1.0 + 0.06 * beat) * max(0.0, presence)

            satellite.lastPosition = position
            satellite.lastZ = z
            satellite.lastRadius = radius
            self.satellites[index] = satellite

            let speed = hypot(satellite.offsetVelocity.x, satellite.offsetVelocity.y)
            moments.append(ProfileOrbitMoment(
                id: satellite.id,
                position: position,
                z: z,
                radius: radius,
                pull: satellite.pull,
                squash: CGSize(width: satellite.jelly, height: -satellite.jelly),
                grow: satellite.grow,
                glow: 0.35 + 0.45 * satellite.grow + 0.9 * beat,
                liquid: 0.35 + 0.65 * min(1.0, speed / 700.0) + 0.6 * bass,
                beat: beat,
                isPlaying: isHeld
            ))
        }
        if !removed.isEmpty {
            self.satellites.removeAll(where: { removed.contains($0.id) })
        }
        return moments
    }
}
