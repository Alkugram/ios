import CoreGraphics
import Foundation
import RoundVideoShape

/// The frame of a sent video message. With one camera it is the picture, a square. With two it is as wide and taller
/// (480 x 720 for 480), as Android packs it: a small slot at the top left for the window's camera, a gap, and the big
/// slot at the bottom.
public struct RoundVideoFrameFormat: Codable, Equatable {
    public let side: Int
    public let hasBothCameras: Bool

    public init(side: Int, hasBothCameras: Bool) {
        self.side = side
        self.hasBothCameras = hasBothCameras
    }

    public var width: Int {
        return self.side
    }

    /// With two cameras a multiple of 16, for encoders.
    public var height: Int {
        if !self.hasBothCameras {
            return self.side
        }
        let gap = Int((16.0 * Double(self.side) / 480.0).rounded())
        return (self.side + gap + self.smallSide + 15) / 16 * 16
    }

    public var smallSide: Int {
        return Int((224.0 * Double(self.side) / 480.0).rounded())
    }

    public var size: CGSize {
        return CGSize(width: self.width, height: self.height)
    }

    /// y down.
    public var bigSlot: CGRect {
        return CGRect(x: 0, y: self.height - self.side, width: self.side, height: self.side)
    }

    /// y down.
    public var smallSlot: CGRect {
        return CGRect(x: 0, y: 0, width: self.smallSide, height: self.smallSide)
    }

    func track(_ rect: CGRect) -> RoundVideoEvent.TrackRect {
        return RoundVideoEvent.TrackRect(x: Int32(rect.minX * 10.0), y: Int32(rect.minY * 10.0), width: Int32(rect.width * 10.0), height: Int32(rect.height * 10.0))
    }
}
