import Foundation
import CoreGraphics

/// The silhouettes of a video message as polar radius tables around its centre: one radius per ray, the same rays for
/// every shape, so any weighted mix of the tables is an outline too. That is how one shape turns into another.
/// Angle 0 points right, y goes down. Radii are in units of the message circle's radius. The tables match Android's
/// (`RoundVideoShapes`), so a receiver sees the shape the sender chose.
public enum RoundVideoShapes {
    public enum Shape: Int, CaseIterable {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }

    public static let sampleCount = 512

    static let cosines: [CGFloat] = (0 ..< sampleCount).map { CGFloat(cos(angle($0))) }
    static let sines: [CGFloat] = (0 ..< sampleCount).map { CGFloat(sin(angle($0))) }

    private static let circleProfile = [CGFloat](repeating: 1.0, count: sampleCount)
    private static let heartProfile = fitted(symmetrized(smoothed(heartDesign().map { 0.48 + 0.52 * $0 }, sigma: 0.12)), scale: 0.96)
    private static let hexagonProfile = fitted(symmetrized(smoothed(hexagonDesign(corner: 0.3), sigma: 0.04)), scale: 1.0)
    private static let squircleProfile = fitted((0 ..< sampleCount).map { i -> Double in
        let a = angle(i)
        return pow(pow(abs(cos(a)), 3.5) + pow(abs(sin(a)), 3.5), -1.0 / 3.5)
    }, scale: 1.0)

    public static func profile(_ shape: Shape) -> [CGFloat] {
        switch shape {
        case .circle:
            return self.circleProfile
        case .heart:
            return self.heartProfile
        case .hexagon:
            return self.hexagonProfile
        case .squircle:
            return self.squircleProfile
        }
    }

    /// The radii of a mix of the shapes; `weights` sum to 1.
    public static func radii(weights: RoundVideoShapeWeights) -> [CGFloat] {
        if let shape = weights.singleShape {
            return self.profile(shape)
        }
        var result = [CGFloat](repeating: 0.0, count: self.sampleCount)
        for shape in Shape.allCases {
            let weight = weights[shape]
            if weight == 0.0 {
                continue
            }
            let profile = self.profile(shape)
            for i in 0 ..< self.sampleCount {
                result[i] += weight * profile[i]
            }
        }
        return result
    }

    /// The outline of `radii` inside the square of `side` centred at `center`.
    public static func path(radii: [CGFloat], center: CGPoint, side: CGFloat) -> CGPath {
        return self.path(points: self.points(radii: radii, center: center, side: side))
    }

    public static func points(radii: [CGFloat], center: CGPoint, side: CGFloat) -> [CGPoint] {
        let scale = side * 0.5
        return (0 ..< self.sampleCount).map { i in
            return CGPoint(x: center.x + self.cosines[i] * radii[i] * scale, y: center.y + self.sines[i] * radii[i] * scale)
        }
    }

    /// A closed path of quadratic curves through the midpoints of `points`.
    public static func path(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let last = points.last, let first = points.first else {
            return path
        }
        path.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
        for i in 0 ..< points.count {
            let current = points[i]
            let next = points[(i + 1) % points.count]
            path.addQuadCurve(to: CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5), control: current)
        }
        path.closeSubpath()
        return path
    }

    public static func openPath(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let last = points.last else {
            return path
        }
        path.move(to: first)
        if points.count > 2 {
            for i in 1 ..< points.count - 1 {
                let next = points[i + 1]
                path.addQuadCurve(to: CGPoint(x: (points[i].x + next.x) * 0.5, y: (points[i].y + next.y) * 0.5), control: points[i])
            }
        }
        path.addLine(to: last)
        return path
    }

    /// A line `gap` under the outline's lower edge, from left to right, as far as `halfAngle` to both sides of straight
    /// down as seen from the center.
    public static func lowerLinePoints(radii: [CGFloat], center: CGPoint, side: CGFloat, gap: CGFloat, halfAngle: CGFloat) -> [CGPoint] {
        let count = radii.count
        if side <= 0.0 || count < 8 {
            return []
        }
        let edge = self.points(radii: radii, center: center, side: side)
        // Rays run clockwise from the right, y down: from the lower left to the lower right is backwards.
        let bottom = count / 4
        let reach = count / 8
        var moved: [(point: CGPoint, angle: CGFloat)] = []
        for i in stride(from: bottom + reach, through: bottom - reach, by: -1) {
            let previous = edge[i - 1]
            let next = edge[i + 1]
            let dx = next.x - previous.x
            let dy = next.y - previous.y
            let length = hypot(dx, dy)
            if length <= 0.0 {
                continue
            }
            let point = CGPoint(x: edge[i].x + dy / length * gap, y: edge[i].y - dx / length * gap)
            moved.append((point, atan2(point.x - center.x, point.y - center.y)))
        }
        var result: [CGPoint] = []
        for i in 0 ..< moved.count {
            let current = moved[i]
            if i > 0 {
                let previous = moved[i - 1]
                for limit in [-halfAngle, halfAngle] where (previous.angle < limit) != (current.angle < limit) {
                    let t = (limit - previous.angle) / (current.angle - previous.angle)
                    result.append(CGPoint(x: previous.point.x + (current.point.x - previous.point.x) * t, y: previous.point.y + (current.point.y - previous.point.y) * t))
                }
            }
            if abs(current.angle) < halfAngle {
                result.append(current.point)
            }
        }
        return result
    }

    /// The outline with an opening where a circle with a margin lies over it, in `count` points.
    public static func openOutlinePoints(radii: [CGFloat], center: CGPoint, side: CGFloat, hole: CGPoint, holeRadius: CGFloat, count: Int) -> [CGPoint] {
        let edge = self.points(radii: radii, center: center, side: side)
        func isOpen(_ point: CGPoint) -> Bool {
            return hypot(point.x - hole.x, point.y - hole.y) > holeRadius
        }
        guard count > 1, let start = edge.indices.first(where: { isOpen(edge[$0]) && !isOpen(edge[($0 + edge.count - 1) % edge.count]) }) else {
            return edge
        }
        var kept: [CGPoint] = []
        for i in 0 ..< edge.count {
            let point = edge[(start + i) % edge.count]
            if !isOpen(point) {
                break
            }
            kept.append(point)
        }
        if kept.count < 2 {
            return edge
        }
        return (0 ..< count).map { i in
            let position = CGFloat(i) / CGFloat(count - 1) * CGFloat(kept.count - 1)
            let index = min(kept.count - 2, Int(position))
            let t = position - CGFloat(index)
            return CGPoint(x: kept[index].x + (kept[index + 1].x - kept[index].x) * t, y: kept[index].y + (kept[index + 1].y - kept[index].y) * t)
        }
    }

    /// The outline moved `inset` inwards on every side, so that a notch and a tip keep the same gap to it. Point `i` stays
    /// on ray `i`, so a playback progress keeps mapping to the ray's angle.
    public static func insetPoints(radii: [CGFloat], center: CGPoint, side: CGFloat, inset: CGFloat) -> [CGPoint] {
        if inset <= 0.0 || side <= inset * 2.0 {
            return self.points(radii: radii, center: center, side: max(0.0, side - inset * 2.0))
        }
        let edge = self.points(radii: radii, center: center, side: side)
        let count = edge.count
        var moved = edge
        for i in 0 ..< count {
            let previous = edge[(i + count - 1) % count]
            let next = edge[(i + 1) % count]
            var normal = CGPoint(x: -(next.y - previous.y), y: next.x - previous.x)
            let length = hypot(normal.x, normal.y)
            if length > 0.0 {
                normal.x /= length
                normal.y /= length
            }
            if normal.x * (center.x - edge[i].x) + normal.y * (center.y - edge[i].y) < 0.0 {
                normal.x = -normal.x
                normal.y = -normal.y
            }
            moved[i] = CGPoint(x: edge[i].x + normal.x * inset, y: edge[i].y + normal.y * inset)
        }

        // Past a corner sharper than the inset the moved points cross over: the nearest crossing with the ray is the
        // corner of the inset outline.
        let reach = count / 8
        var result = edge
        for i in 0 ..< count {
            let dx = edge[i].x - center.x
            let dy = edge[i].y - center.y
            let radius = hypot(dx, dy)
            if radius <= inset {
                result[i] = center
                continue
            }
            let ux = dx / radius
            let uy = dy / radius
            var nearest = CGFloat.greatestFiniteMagnitude
            for w in -reach ..< reach {
                let j = ((i + w) % count + count) % count
                let k = (j + 1) % count
                let ax = moved[j].x - center.x
                let ay = moved[j].y - center.y
                let ex = moved[k].x - moved[j].x
                let ey = moved[k].y - moved[j].y
                let denominator = ux * ey - uy * ex
                if abs(denominator) < 1e-9 {
                    continue
                }
                let t = (ax * ey - ay * ex) / denominator
                let s = (ax * uy - ay * ux) / denominator
                if t > 0.0 && s >= 0.0 && s <= 1.0 && t < nearest {
                    nearest = t
                }
            }
            let distance = nearest == CGFloat.greatestFiniteMagnitude ? radius - inset : min(nearest, radius - inset * 0.5)
            result[i] = CGPoint(x: center.x + ux * distance, y: center.y + uy * distance)
        }
        return result
    }

    private static func angle(_ i: Int) -> Double {
        return 2.0 * Double.pi * Double(i) / Double(sampleCount)
    }

    private static func fitted(_ design: [Double], scale: Double) -> [CGFloat] {
        let largest = design.max() ?? 1.0
        return design.map { CGFloat($0 / largest * scale) }
    }

    /// The parametric heart from its centre of area.
    private static func heartDesign() -> [Double] {
        let steps = 20000
        var xs = [Double](repeating: 0.0, count: steps)
        var ys = [Double](repeating: 0.0, count: steps)
        for k in 0 ..< steps {
            let t = 2.0 * Double.pi * Double(k) / Double(steps)
            let s = sin(t)
            xs[k] = 16.0 * s * s * s
            ys[k] = -(13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t))
        }
        var area = 0.0
        var cx = 0.0
        var cy = 0.0
        for k in 0 ..< steps {
            let j = (k + 1) % steps
            let cross = xs[k] * ys[j] - xs[j] * ys[k]
            area += cross
            cx += (xs[k] + xs[j]) * cross
            cy += (ys[k] + ys[j]) * cross
        }
        area *= 0.5
        cx /= 6.0 * area
        cy /= 6.0 * area
        for k in 0 ..< steps {
            xs[k] -= cx
            ys[k] -= cy
        }
        let radii = polar(xs, ys)
        let largest = radii.max() ?? 1.0
        return radii.map { $0 / largest }
    }

    /// A hexagon standing on a corner, its corners rounded by arcs of `corner`.
    private static func hexagonDesign(corner: Double) -> [Double] {
        struct Corner {
            var entry: (x: Double, y: Double)
            var center: (x: Double, y: Double)
            var from: Double
            var to: Double
            var exit: (x: Double, y: Double)
        }
        let count = 6
        let steps = 240
        let vertices = (0 ..< count).map { k -> (x: Double, y: Double) in
            let a = -Double.pi / 2.0 + Double.pi / 3.0 * Double(k)
            return (cos(a), sin(a))
        }
        var corners: [Corner] = []
        for k in 0 ..< count {
            let vertex = vertices[k]
            let previous = vertices[(k - 1 + count) % count]
            let next = vertices[(k + 1) % count]
            let l1 = hypot(previous.x - vertex.x, previous.y - vertex.y)
            let l2 = hypot(next.x - vertex.x, next.y - vertex.y)
            let u1 = (x: (previous.x - vertex.x) / l1, y: (previous.y - vertex.y) / l1)
            let u2 = (x: (next.x - vertex.x) / l2, y: (next.y - vertex.y) / l2)
            let half = acos(max(-1.0, min(1.0, u1.x * u2.x + u1.y * u2.y))) / 2.0
            let reach = corner / tan(half)
            let bx = u1.x + u2.x
            let by = u1.y + u2.y
            let bl = hypot(bx, by)
            let center = (x: vertex.x + bx / bl * corner / sin(half), y: vertex.y + by / bl * corner / sin(half))
            let entry = (x: vertex.x + u1.x * reach, y: vertex.y + u1.y * reach)
            let exit = (x: vertex.x + u2.x * reach, y: vertex.y + u2.y * reach)
            let from = atan2(entry.y - center.y, entry.x - center.x)
            var sweep = atan2(exit.y - center.y, exit.x - center.x) - from
            while sweep > Double.pi {
                sweep -= 2.0 * Double.pi
            }
            while sweep < -Double.pi {
                sweep += 2.0 * Double.pi
            }
            corners.append(Corner(entry: entry, center: center, from: from, to: from + sweep, exit: exit))
        }
        var xs: [Double] = []
        var ys: [Double] = []
        xs.reserveCapacity(count * steps * 2)
        ys.reserveCapacity(count * steps * 2)
        for k in 0 ..< count {
            let start = corners[(k - 1 + count) % count].exit
            let current = corners[k]
            for j in 0 ..< steps {
                let s = Double(j) / Double(steps)
                xs.append(start.x + (current.entry.x - start.x) * s)
                ys.append(start.y + (current.entry.y - start.y) * s)
            }
            for j in 0 ..< steps {
                let a = current.from + (current.to - current.from) * Double(j) / Double(steps)
                xs.append(current.center.x + corner * cos(a))
                ys.append(current.center.y + corner * sin(a))
            }
        }
        return polar(xs, ys)
    }

    /// A closed polyline as the farthest crossing along each ray from the origin.
    private static func polar(_ xs: [Double], _ ys: [Double]) -> [Double] {
        let n = sampleCount
        let count = xs.count
        var radii = [Double](repeating: 0.0, count: n)
        for k in 0 ..< count {
            let ax = xs[k]
            let ay = ys[k]
            let bx = xs[(k + 1) % count]
            let by = ys[(k + 1) % count]
            let fromAngle = atan2(ay, ax)
            var span = atan2(by, bx) - fromAngle
            if span > Double.pi {
                span -= 2.0 * Double.pi
            }
            if span < -Double.pi {
                span += 2.0 * Double.pi
            }
            let low = span >= 0.0 ? fromAngle : fromAngle + span
            let high = span >= 0.0 ? fromAngle + span : fromAngle
            let first = Int(ceil(low / (2.0 * Double.pi) * Double(n)))
            let last = Int(floor(high / (2.0 * Double.pi) * Double(n)))
            if first > last {
                continue
            }
            for i in first ... last {
                let a = 2.0 * Double.pi * Double(i) / Double(n)
                let ux = cos(a)
                let uy = sin(a)
                let ex = bx - ax
                let ey = by - ay
                let denominator = ux * ey - uy * ex
                if abs(denominator) < 1e-12 {
                    continue
                }
                let s = (ax * uy - ay * ux) / denominator
                if s < -1e-9 || s > 1.0 + 1e-9 {
                    continue
                }
                let distance = (ax + s * ex) * ux + (ay + s * ey) * uy
                let index = ((i % n) + n) % n
                if distance > 0.0 {
                    radii[index] = max(radii[index], distance)
                }
            }
        }
        return radii
    }

    private static func smoothed(_ values: [Double], sigma: Double) -> [Double] {
        let n = values.count
        let step = 2.0 * Double.pi / Double(n)
        let reach = Int(ceil(sigma / step * 3.0))
        if reach <= 0 {
            return values
        }
        var weights: [Double] = []
        for k in -reach ... reach {
            let x = Double(k) * step
            weights.append(exp(-x * x / (2.0 * sigma * sigma)))
        }
        let total = weights.reduce(0.0, +)
        return (0 ..< n).map { i -> Double in
            var sum = 0.0
            for k in -reach ... reach {
                sum += values[((i + k) % n + n) % n] * weights[k + reach]
            }
            return sum / total
        }
    }

    /// Mirror-symmetric about the vertical axis.
    private static func symmetrized(_ values: [Double]) -> [Double] {
        let n = values.count
        return (0 ..< n).map { i in
            return (values[i] + values[((n / 2 - i) % n + n) % n]) / 2.0
        }
    }
}

/// How much of each shape is in a silhouette; the weights sum to 1.
public struct RoundVideoShapeWeights: Equatable {
    public var circle: CGFloat
    public var heart: CGFloat
    public var hexagon: CGFloat
    public var squircle: CGFloat

    public init(_ shape: RoundVideoShapes.Shape) {
        self.circle = shape == .circle ? 1.0 : 0.0
        self.heart = shape == .heart ? 1.0 : 0.0
        self.hexagon = shape == .hexagon ? 1.0 : 0.0
        self.squircle = shape == .squircle ? 1.0 : 0.0
    }

    init(values: [CGFloat]) {
        self.circle = values[0]
        self.heart = values[1]
        self.hexagon = values[2]
        self.squircle = values[3]
    }

    var values: [CGFloat] {
        return [self.circle, self.heart, self.hexagon, self.squircle]
    }

    public subscript(_ shape: RoundVideoShapes.Shape) -> CGFloat {
        switch shape {
        case .circle:
            return self.circle
        case .heart:
            return self.heart
        case .hexagon:
            return self.hexagon
        case .squircle:
            return self.squircle
        }
    }

    public var singleShape: RoundVideoShapes.Shape? {
        return RoundVideoShapes.Shape.allCases.first(where: { self[$0] == 1.0 })
    }

    /// A circle turned `amount` of the way into this silhouette.
    func fromCircle(amount: CGFloat) -> RoundVideoShapeWeights {
        var result = RoundVideoShapeWeights(values: self.values.map { $0 * amount })
        result.circle += 1.0 - amount
        return result
    }
}
