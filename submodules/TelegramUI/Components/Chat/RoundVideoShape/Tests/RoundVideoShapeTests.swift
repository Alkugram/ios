import CoreGraphics
import Foundation
import XCTest
import RoundVideoShape

final class RoundVideoShapeTests: XCTestCase {
    private let main = RoundVideoEvent.TrackRect(x: 0, y: 0, width: 4000, height: 4000)
    private let other = RoundVideoEvent.TrackRect(x: 4000, y: 0, width: 2400, height: 2400)

    private func timeline(_ events: [(Bool, Int64, RoundVideoEvent.Change)]) throws -> RoundVideoTimeline {
        return try XCTUnwrap(RoundVideoTimeline(events: events.map { RoundVideoEvent(isInstant: $0.0, pts: $0.1, change: $0.2) }, frameSize: CGSize(width: 640.0, height: 400.0), timescale: 1000))
    }

    func testNothingToApplyIsAPlainCircle() {
        XCTAssertNil(RoundVideoTimeline(events: [], frameSize: CGSize(width: 400.0, height: 400.0), timescale: nil))
        let events = Array(repeating: RoundVideoEvent(isInstant: true, pts: 0, change: .shape(.heart)), count: RoundVideoTimeline.maxEventCount + 1)
        XCTAssertNil(RoundVideoTimeline(events: events, frameSize: CGSize(width: 400.0, height: 400.0), timescale: nil))
    }

    func testShapeChangesOverTheTransition() throws {
        let timeline = try self.timeline([(true, 0, .shape(.heart)), (false, 1000, .shape(.hexagon))])
        XCTAssertEqual(timeline.state(at: 0.5).shape.singleShape, .heart)
        let middle = timeline.state(at: 1.15).shape
        XCTAssertNil(middle.singleShape)
        XCTAssertEqual(middle.heart + middle.hexagon, 1.0, accuracy: 0.0001)
        XCTAssertEqual(timeline.state(at: 1.31).shape.singleShape, .hexagon)
        XCTAssertGreaterThan(timeline.lastEventTime, 1.29)
    }

    func testWindowShowsTheOtherCameraInItsCorner() throws {
        let timeline = try self.timeline([(true, 0, .tracks(primary: self.main, secondary: self.other)), (true, 0, .layout(swapped: false, pip: true)), (true, 0, .pipCorner(left: true, bottom: true))])
        XCTAssertTrue(timeline.hasSecondaryTrack)
        let state = timeline.state(at: 0.0)
        let window = try XCTUnwrap(state.secondary)
        XCTAssertEqual(state.secondaryCover, 1.0)
        XCTAssertEqual(window.size, 0.36, accuracy: 0.0001)
        XCTAssertLessThan(window.center.x, 0.5)
        XCTAssertGreaterThan(window.center.y, 0.5)
        XCTAssertEqual(window.shape.singleShape, .circle)
        // The seams next to the other track and to nothing below are pulled in, the frame's own edges are not.
        let crop = window.crop(frameSize: timeline.frameSize)
        XCTAssertGreaterThanOrEqual(crop.minX, 402.0)
        XCTAssertLessThanOrEqual(crop.maxY, 238.0)
    }

    func testSwapEndsWithTheCamerasExchanged() throws {
        let timeline = try self.timeline([(true, 0, .tracks(primary: self.main, secondary: self.other)), (true, 0, .layout(swapped: false, pip: true)), (false, 1000, .layout(swapped: true, pip: true))])
        let state = timeline.state(at: 2.0)
        XCTAssertEqual(state.secondaryCover, 0.0)
        XCTAssertEqual(state.secondary?.size, 1.0)
        XCTAssertEqual(state.primary.size, 0.36, accuracy: 0.0001)
        // The values Android shows 150 and 170 ms into a swap.
        XCTAssertEqual(timeline.state(at: 1.15).secondaryCover, 0.344, accuracy: 0.001)
        XCTAssertEqual(timeline.state(at: 1.17).secondaryCover, 0.023, accuracy: 0.001)
        XCTAssertEqual(timeline.state(at: 1.17).primary.center.x, 0.5852, accuracy: 0.0001)
        // The look at an earlier time is unchanged by later events: seeking back shows it again.
        XCTAssertEqual(timeline.state(at: 0.5).primary.size, 1.0)
    }

    func testShapesFitTheSquareAndHeartIsSymmetric() {
        for shape in RoundVideoShapes.Shape.allCases {
            let radii = RoundVideoShapes.profile(shape)
            XCTAssertEqual(radii.count, RoundVideoShapes.sampleCount)
            XCTAssertLessThanOrEqual(radii.max() ?? 2.0, 1.0001)
            XCTAssertGreaterThan(radii.min() ?? 0.0, 0.3)
        }
        let heart = RoundVideoShapes.profile(.heart)
        for i in 0 ..< heart.count {
            XCTAssertEqual(heart[i], heart[(heart.count / 2 - i + heart.count) % heart.count], accuracy: 0.0001)
        }
    }

    func testInsetKeepsPointsOnTheirRays() {
        let center = CGPoint(x: 100.0, y: 100.0)
        let points = RoundVideoShapes.insetPoints(radii: RoundVideoShapes.profile(.heart), center: center, side: 200.0, inset: 8.0)
        for i in stride(from: 0, to: points.count, by: 16) {
            let angle = atan2(points[i].y - center.y, points[i].x - center.x)
            let expected = 2.0 * CGFloat.pi * CGFloat(i) / CGFloat(points.count)
            XCTAssertEqual(cos(angle), cos(expected), accuracy: 0.001)
            XCTAssertEqual(sin(angle), sin(expected), accuracy: 0.001)
        }
    }

    private func box(_ name: String, _ payload: [UInt8]) -> [UInt8] {
        let size = UInt32(payload.count + 8)
        return [UInt8(size >> 24), UInt8(size >> 16 & 0xff), UInt8(size >> 8 & 0xff), UInt8(size & 0xff)] + Array(name.utf8) + payload
    }

    private func track(_ handler: String, timescale: UInt8) -> [UInt8] {
        let header = self.box("mdhd", [UInt8](repeating: 0, count: 12) + [0, 0, timescale, 0] + [UInt8](repeating: 0, count: 8))
        return self.box("trak", self.box("mdia", header + self.box("hdlr", [UInt8](repeating: 0, count: 8) + Array(handler.utf8) + [0])))
    }

    private func timescale(_ bytes: [UInt8]) -> Int32? {
        return roundVideoTimescale(size: UInt64(bytes.count), readBytes: { offset, count in
            return Array(bytes[Int(offset) ..< Int(offset) + count])
        })
    }

    func testTimescaleIsTheVideoTracks() {
        let file = self.box("ftyp", [1, 2, 3, 4]) + self.box("moov", self.box("mvhd", [0, 0]) + self.track("soun", timescale: 1) + self.track("vide", timescale: 60))
        XCTAssertEqual(self.timescale(file), 60 * 256)
        XCTAssertNil(self.timescale(self.box("moov", self.track("soun", timescale: 1))))
    }

    func testTimescaleOfABrokenFileIsUnknown() {
        XCTAssertNil(self.timescale([]))
        XCTAssertNil(self.timescale([0, 0, 0, 24, 0x6d, 0x6f, 0x6f, 0x76, 0xff, 0xff, 0xff, 0xff, 0x74, 0x72, 0x61, 0x6b]))
        let file = self.box("moov", self.track("vide", timescale: 60))
        for count in 0 ..< file.count {
            XCTAssertNil(self.timescale(Array(file[0 ..< count])))
        }
    }

    // MARK: While recording

    private func look(front: Bool = true) -> RoundVideoLiveLook {
        return RoundVideoLiveLook(shape: .circle, isFrontMain: front, hasBothCameras: true, corner: RoundVideoLiveLook.Corner(isLeft: false, isBottom: false))
    }

    func testFlippingOneCameraDissolves() {
        var look = self.look()
        XCTAssertEqual(look.state(at: 0.0).secondary?.alpha, 1.0)
        XCTAssertEqual(look.state(at: 0.0).primary.alpha, 0.0)
        look.setFrontMain(false, time: 1.0)
        let middle = look.state(at: 1.1)
        XCTAssertEqual(middle.primary.alpha, 1.0)
        XCTAssertGreaterThan(middle.secondary?.alpha ?? 0.0, 0.0)
        XCTAssertLessThan(middle.secondary?.alpha ?? 1.0, 1.0)
        XCTAssertEqual(middle.secondary?.size, 1.0)
        XCTAssertEqual(look.state(at: 1.3).secondary?.alpha, 0.0)
        XCTAssertFalse(look.isMoving(at: 1.3))
    }

    func testTheOtherCamerasWindowAndSwap() {
        var look = self.look()
        look.setDual(true, time: 1.0)
        let shown = look.state(at: 2.0)
        // The front camera stays big, the back one is in the window at the top right.
        XCTAssertEqual(shown.secondary?.size, 1.0)
        XCTAssertEqual(shown.primary.size, 0.36, accuracy: 0.0001)
        XCTAssertGreaterThan(shown.primary.center.x, 0.5)
        XCTAssertLessThan(shown.primary.center.y, 0.5)
        XCTAssertEqual(shown.secondaryCover, 0.0)
        look.setFrontMain(false, time: 2.0)
        let swapped = look.state(at: 3.0)
        XCTAssertEqual(swapped.primary.size, 1.0)
        XCTAssertEqual(swapped.secondary?.size ?? 0.0, 0.36, accuracy: 0.0001)
        XCTAssertEqual(swapped.secondaryCover, 1.0)
        look.setDual(false, time: 3.0)
        let after = look.state(at: 4.0)
        XCTAssertEqual(after.primary.alpha, 1.0)
        XCTAssertEqual(after.primary.size, 1.0)
        XCTAssertEqual(after.secondary?.alpha, 0.0)
    }

    func testADraggedWindowLandsInTheCornerItIsThrownTo() {
        var look = self.look()
        look.setDual(true, time: 0.0)
        XCTAssertTrue(look.windowContains(CGPoint(x: 0.8, y: 0.2), time: 1.0))
        XCTAssertFalse(look.windowContains(CGPoint(x: 0.3, y: 0.7), time: 1.0))
        look.startDrag(time: 1.0)
        look.updateDrag(CGPoint(x: 0.6, y: 0.4))
        XCTAssertEqual(look.state(at: 1.0).primary.center, CGPoint(x: 0.6, y: 0.4))
        // Past the edge it gives only a little.
        look.updateDrag(CGPoint(x: 2.0, y: 0.4))
        XCTAssertLessThan(look.windowCenter(at: 1.0).x, 0.83)
        look.updateDrag(CGPoint(x: 0.6, y: 0.4))
        look.endDrag(velocity: CGPoint(x: -2.0, y: 2.0), time: 1.0)
        XCTAssertEqual(look.corner, RoundVideoLiveLook.Corner(isLeft: true, isBottom: true))
        XCTAssertEqual(look.windowCenter(at: 1.0).x, 0.6, accuracy: 0.0001)
        XCTAssertTrue(look.isMoving(at: 1.5))
        let center = look.windowCenter(at: 2.0)
        XCTAssertEqual(center.x, 0.5 - 0.44 * 0.70710677, accuracy: 0.0001)
        XCTAssertEqual(center.y, 0.5 + 0.44 * 0.70710677, accuracy: 0.0001)
    }

    func testOneCameraOnlyChangesShape() {
        var look = RoundVideoLiveLook(shape: .heart, isFrontMain: true, hasBothCameras: false, corner: RoundVideoLiveLook.Corner(isLeft: false, isBottom: false))
        look.setDual(true, time: 0.0)
        XCTAssertFalse(look.isDual)
        XCTAssertNil(look.state(at: 0.0).secondary)
        XCTAssertEqual(look.state(at: 0.0).shape.singleShape, .heart)
        look.setShape(.circle, time: 1.0)
        XCTAssertNil(look.state(at: 1.1).shape.singleShape)
        XCTAssertEqual(look.state(at: 1.4).shape.singleShape, .circle)
    }

    // MARK: - The line under the video

    func testTheLineUnderTheOutlineKeepsItsGap() {
        let center = CGPoint(x: 184.5, y: 184.5)
        let half = 17.25 * CGFloat.pi / 180.0
        for shape in RoundVideoShapes.Shape.allCases {
            let radii = RoundVideoShapes.profile(shape)
            let points = RoundVideoShapes.lowerLinePoints(radii: radii, center: center, side: 369.0, gap: 20.0, halfAngle: half)
            let edge = RoundVideoShapes.points(radii: radii, center: center, side: 369.0)
            XCTAssertGreaterThan(points.count, 10, "\(shape)")
            // From left to right, the same on both sides, ending on the two rays.
            for (previous, next) in zip(points, points.dropFirst()) {
                XCTAssertGreaterThanOrEqual(next.x, previous.x - 0.01, "\(shape)")
            }
            XCTAssertEqual(center.x - points.first!.x, points.last!.x - center.x, accuracy: 0.5, "\(shape)")
            XCTAssertEqual(atan2(points.last!.x - center.x, points.last!.y - center.y), half, accuracy: 0.001, "\(shape)")
            for point in points {
                let distance = edge.map { hypot($0.x - point.x, $0.y - point.y) }.min()!
                XCTAssertEqual(distance, 20.0, accuracy: 1.0, "\(shape)")
            }
        }
    }

    func testTheSecondCamerasIconLeavesAGapForTheSmallCircle() {
        let hole = CGPoint(x: 26.5, y: 13.5)
        for shape in RoundVideoShapes.Shape.allCases {
            let points = RoundVideoShapes.openOutlinePoints(radii: RoundVideoShapes.profile(shape), center: CGPoint(x: 18.8, y: 21.2), side: 18.0, hole: hole, holeRadius: 6.8, count: 64)
            XCTAssertEqual(points.count, 64, "\(shape)")
            XCTAssertTrue(points.allSatisfy { hypot($0.x - hole.x, $0.y - hole.y) > 6.7 }, "\(shape)")
            XCTAssertGreaterThan(hypot(points.first!.x - points.last!.x, points.first!.y - points.last!.y), 5.0, "\(shape)")
        }
    }
}
