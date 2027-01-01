import CoreGraphics
import Foundation
import RoundVideoShape

/// The frame of a sent video message. With one camera it is the picture, a square. With two it is a larger square, laid
/// out as Telegram for iOS 13.6 does it (848 x 848 for a side of 480): the big slot at the top left, the small one at the
/// top right, each with a margin of a tenth of its side where the picture goes on, the rest white. Android's frame
/// (480 x 720, the slots one above the other) is understood by receivers too, but is not what iOS sends.
public struct RoundVideoFrameFormat: Codable, Equatable {
    public let side: Int
    public let hasBothCameras: Bool

    public init(side: Int, hasBothCameras: Bool) {
        self.side = side
        self.hasBothCameras = hasBothCameras
    }

    /// How far the big picture goes on around its slot. Even, as chroma samples cover two pixels.
    public var margin: Int {
        return self.hasBothCameras ? self.side / 20 * 2 : 0
    }

    private var bigRegionSide: Int {
        return self.side + self.margin * 2
    }

    /// With two cameras a multiple of 16, for encoders.
    private var frameSide: Int {
        if !self.hasBothCameras {
            return self.side
        }
        let smallRegionSide = 272.0 * Double(self.side) / 480.0
        return Int(((Double(self.bigRegionSide) + smallRegionSide) / 16.0).rounded()) * 16
    }

    public var width: Int {
        return self.frameSide
    }

    public var height: Int {
        return self.frameSide
    }

    public var size: CGSize {
        return CGSize(width: self.width, height: self.height)
    }

    /// The big slot with its margin, y down.
    public var bigRegion: CGRect {
        return CGRect(x: 0, y: 0, width: self.bigRegionSide, height: self.bigRegionSide)
    }

    /// The small slot with its margin, y down.
    public var smallRegion: CGRect {
        let side = self.frameSide - self.bigRegionSide
        return CGRect(x: self.bigRegionSide, y: 0, width: side, height: side)
    }

    /// y down.
    public var bigSlot: CGRect {
        return self.bigRegion.insetBy(dx: CGFloat(self.margin), dy: CGFloat(self.margin))
    }

    /// y down.
    public var smallSlot: CGRect {
        let region = self.smallRegion
        return region.insetBy(dx: region.width / 12.0, dy: region.height / 12.0)
    }

    func track(_ rect: CGRect) -> RoundVideoEvent.TrackRect {
        func tenths(_ value: CGFloat) -> Int32 {
            return Int32((value * 10.0).rounded())
        }
        return RoundVideoEvent.TrackRect(x: tenths(rect.minX), y: tenths(rect.minY), width: tenths(rect.width), height: tenths(rect.height))
    }
}
