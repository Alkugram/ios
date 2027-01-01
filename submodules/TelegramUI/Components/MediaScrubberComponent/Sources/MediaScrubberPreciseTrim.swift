import Foundation

/// Trimming to the frame: a finger resting on a trim handle makes the handle follow it `factor` times slower from there
/// on, until it is let go. The longer the video, the slower.
public struct MediaScrubberPreciseTrim {
    /// How long the finger rests before the handle slows down.
    public static let holdDelay: Double = 0.4
    /// How far a resting finger may still wander.
    static let holdTolerance: CGFloat = 4.0

    /// Where the finger went down, or last moved to.
    private var restX: CGFloat = 0.0
    private var startX: CGFloat = 0.0
    private var currentX: CGFloat = 0.0
    private var anchorX: CGFloat?
    private var factor: CGFloat = 1.0
    public private(set) var didDrag = false

    public init() {
    }

    public var wasPrecise: Bool {
        return self.anchorX != nil
    }

    public mutating func begin(at x: CGFloat) {
        self = MediaScrubberPreciseTrim()
        self.restX = x
        self.startX = x
        self.currentX = x
    }

    /// Returns whether the finger left where it rested, so that the wait starts anew.
    public mutating func move(to x: CGFloat) -> Bool {
        self.currentX = x
        if abs(x - self.startX) > Self.holdTolerance {
            self.didDrag = true
        }
        if self.anchorX == nil, abs(x - self.restX) > Self.holdTolerance {
            self.restX = x
            return true
        }
        return false
    }

    public mutating func activate(duration: Double) -> Bool {
        guard self.anchorX == nil else {
            return false
        }
        let factor = Self.factor(duration: duration)
        guard factor > 1.0 else {
            return false
        }
        self.anchorX = self.currentX
        self.factor = factor
        return true
    }

    public func handleX(for x: CGFloat) -> CGFloat {
        guard let anchorX = self.anchorX else {
            return x
        }
        return anchorX + (x - anchorX) / self.factor
    }

    /// 2 for a video of 5 s, 12 from 30 s on.
    public static func factor(duration: Double) -> CGFloat {
        guard duration > 0.0, duration.isFinite else {
            return 1.0
        }
        return CGFloat(min(12.0, max(2.0, duration / 2.5)).rounded())
    }
}

/// Whether the tip about the precise trimming is to be shown now: true once per install, over all the editors.
public func takeTrimPrecisionTip() -> Bool {
    let key = "alkugram.trimPrecisionTipShown"
    guard !UserDefaults.standard.bool(forKey: key) else {
        return false
    }
    UserDefaults.standard.set(true, forKey: key)
    return true
}
