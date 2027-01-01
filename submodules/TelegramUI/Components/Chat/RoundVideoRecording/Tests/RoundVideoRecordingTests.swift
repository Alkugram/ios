import AVFoundation
import CoreGraphics
import CoreImage
import XCTest
import RoundVideoShape
@testable import RoundVideoRecording

final class RoundVideoRecordingTests: XCTestCase {
    private let fps = 30.0

    // MARK: Frames

    func testFramesAreLaidOutAsTelegramDoes() {
        // A circle recorded by Telegram for iOS 13.6.
        let telegrams = RoundVideoFrameFormat(side: 480, hasBothCameras: true)
        XCTAssertEqual(telegrams.size, CGSize(width: 848.0, height: 848.0))
        XCTAssertEqual(telegrams.track(telegrams.bigSlot), RoundVideoEvent.TrackRect(x: 480, y: 480, width: 4800, height: 4800))
        XCTAssertEqual(telegrams.track(telegrams.smallSlot), RoundVideoEvent.TrackRect(x: 5987, y: 227, width: 2267, height: 2267))
        for side in [384, 400, 480, 512, 640, 720] {
            let format = RoundVideoFrameFormat(side: side, hasBothCameras: true)
            XCTAssertEqual(format.width, format.height)
            XCTAssertEqual(format.width % 16, 0)
            XCTAssertEqual(format.margin % 2, 0)
            XCTAssertEqual(format.bigSlot.width, CGFloat(side))
            XCTAssertEqual(format.smallSlot.width / CGFloat(side), 0.472, accuracy: 0.02)
            XCTAssertEqual(format.bigRegion.maxX, format.smallRegion.minX)
            XCTAssertEqual(format.smallRegion.maxX, CGFloat(format.width))
        }
        XCTAssertEqual(RoundVideoFrameFormat(side: 512, hasBothCameras: false).size, CGSize(width: 512.0, height: 512.0))
    }

    // MARK: Changes

    /// Runs the tracker over frames of `duration` seconds; `look` tells what the screen shows and which camera is big.
    private func track(duration: Double, capableFrom: Double = 0.0, look: (Double) -> (RoundVideoDisplayInput, RoundVideoCamera)) -> (changes: [RoundVideoDisplayChange], frames: [RoundVideoDisplayTracker.Frame]) {
        var tracker = RoundVideoDisplayTracker()
        var frames: [RoundVideoDisplayTracker.Frame] = []
        for i in 0 ..< Int(duration * self.fps) {
            let time = Double(i) / self.fps
            let (input, main) = look(time)
            frames.append(tracker.update(time: time, input: input, main: main, isCapable: time >= capableFrom))
        }
        return (tracker.changes, frames)
    }

    private func segment(_ changes: [RoundVideoDisplayChange], duration: Double, packed: Bool) -> RoundVideoRecordingSegment {
        return RoundVideoRecordingSegment(path: "a", duration: duration, packed: packed ? RoundVideoRecordingSegment.Packed(path: "b", start: 0.0) : nil, changes: changes)
    }

    func testAnOrdinaryCircleHasNoDisplay() {
        let (changes, frames) = self.track(duration: 3.0) { time in
            (RoundVideoDisplayInput(), time < 1.5 ? .front : .back)
        }
        XCTAssertTrue(frames.allSatisfy { $0 == .single })
        XCTAssertNil(roundVideoDisplayEvents(changes: changes, format: RoundVideoFrameFormat(side: 480, hasBothCameras: false), frameRate: 30, timescale: 600))
        XCTAssertNil(roundVideoDisplayEvents(changes: changes, format: RoundVideoFrameFormat(side: 480, hasBothCameras: true), frameRate: 30, timescale: 600))
    }

    func testShapesOnly() throws {
        let (changes, _) = self.track(duration: 3.0) { time in
            (RoundVideoDisplayInput(shape: time < 1.0 ? .heart : .hexagon), .front)
        }
        let format = RoundVideoFrameFormat(side: 480, hasBothCameras: false)
        let events = try XCTUnwrap(roundVideoDisplayEvents(changes: changes, format: format, frameRate: 30, timescale: 600))
        XCTAssertEqual(events.map { $0.change }, [
            .tracks(primary: RoundVideoEvent.TrackRect(x: 0, y: 0, width: 4800, height: 4800), secondary: nil),
            .layout(swapped: false, pip: false),
            .shape(.heart),
            .pipCorner(left: false, bottom: false),
            .shape(.hexagon)
        ])
        XCTAssertEqual(events.map { $0.isInstant }, [true, true, true, true, false])
        // Just before the frame at one second.
        XCTAssertEqual(events[4].pts, 595)
        let timeline = try XCTUnwrap(RoundVideoTimeline(events: events, frameSize: format.size, timescale: 600))
        XCTAssertEqual(timeline.state(at: 0.0).shape.singleShape, .heart)
        XCTAssertEqual(timeline.state(at: 2.0).shape.singleShape, .hexagon)
    }

    /// The second camera on at 1 s, swapped at 2 s, off at 4 s.
    func testBothCameras() throws {
        let (changes, frames) = self.track(duration: 6.0) { time in
            (RoundVideoDisplayInput(isDual: time >= 1.0 && time < 4.0, corner: RoundVideoCorner(isLeft: true, isBottom: true)), time < 2.0 ? .front : .back)
        }
        XCTAssertEqual(frames[29], .single)
        XCTAssertEqual(frames[30], .both(big: .front, small: .back))
        XCTAssertEqual(frames[60], .both(big: .front, small: .back))
        XCTAssertEqual(frames[74], .both(big: .back, small: .front))
        XCTAssertEqual(frames[121], .both(big: .back, small: .front))
        XCTAssertEqual(frames[140], .single)

        let format = RoundVideoFrameFormat(side: 480, hasBothCameras: true)
        let events = try XCTUnwrap(roundVideoDisplayEvents(changes: changes, format: format, frameRate: 30, timescale: 600))
        let timeline = try XCTUnwrap(RoundVideoTimeline(events: events, frameSize: format.size, timescale: 600))
        // Everything a receiver needs is there from the first moment, the other camera's slot too.
        XCTAssertEqual(events.prefix(4).map { $0.change }, [
            .tracks(primary: format.track(format.bigSlot), secondary: format.track(format.smallSlot)),
            .layout(swapped: false, pip: false),
            .shape(.circle),
            .pipCorner(left: true, bottom: true)
        ])
        XCTAssertTrue(events.prefix(4).allSatisfy { $0.isInstant && $0.pts == 0 })
        XCTAssertEqual(events[4].change, .layout(swapped: false, pip: true))
        XCTAssertFalse(events[4].isInstant)
        let big = CGRect(x: 48.0 / 848.0, y: 48.0 / 848.0, width: 480.0 / 848.0, height: 480.0 / 848.0)
        func assertClose(_ lhs: CGRect?, _ rhs: CGRect, line: UInt = #line) {
            guard let lhs else {
                return XCTFail("no layer", line: line)
            }
            for (a, b) in [(lhs.minX, rhs.minX), (lhs.minY, rhs.minY), (lhs.width, rhs.width), (lhs.height, rhs.height)] {
                XCTAssertEqual(a, b, accuracy: 0.001, line: line)
            }
        }
        // What the receiver takes as the big picture is always in the big slot, except while two cameras change places.
        assertClose(timeline.state(at: 0.5).primary.source, big)
        XCTAssertNil(self.window(timeline.state(at: 0.5)))
        let shown = timeline.state(at: 1.9)
        assertClose(shown.primary.source, big)
        XCTAssertEqual(shown.secondary?.size ?? 0.0, 0.36, accuracy: 0.001)
        XCTAssertLessThan(shown.secondary?.center.x ?? 1.0, 0.5)
        XCTAssertGreaterThan(shown.secondary?.center.y ?? 0.0, 0.5)
        let swapped = timeline.state(at: 3.0)
        XCTAssertEqual(swapped.secondary?.size, 1.0)
        assertClose(swapped.secondary?.source, big)
        XCTAssertEqual(swapped.primary.size, 0.36, accuracy: 0.001)
        let after = timeline.state(at: 5.5)
        XCTAssertNil(self.window(after))
        assertClose(after.primary.source, big)
        XCTAssertEqual(after.primary.size, 1.0)
    }

    func testTheWindowFollowsAFinger() throws {
        let (changes, _) = self.track(duration: 4.0) { time in
            var input = RoundVideoDisplayInput(isDual: true, corner: RoundVideoCorner(isLeft: time >= 2.0, isBottom: false))
            if time >= 1.0 && time < 2.0 {
                input.drag = CGPoint(x: 0.8 - 0.6 * (time - 1.0), y: 0.2)
            }
            return (input, .front)
        }
        let moves = changes.filter { change in
            if case .move = change.value {
                return true
            }
            return false
        }
        XCTAssertGreaterThan(moves.count, 5)
        XCTAssertLessThanOrEqual(moves.count, 11)
        let format = RoundVideoFrameFormat(side: 480, hasBothCameras: true)
        let events = try XCTUnwrap(roundVideoDisplayEvents(changes: changes, format: format, frameRate: 30, timescale: 600))
        let timeline = try XCTUnwrap(RoundVideoTimeline(events: events, frameSize: format.size, timescale: 600))
        XCTAssertEqual(timeline.state(at: 0.0).secondary?.size ?? 0.0, 0.36, accuracy: 0.001)
        XCTAssertGreaterThan(timeline.state(at: 0.5).secondary?.center.x ?? 0.0, 0.7)
        XCTAssertEqual(timeline.state(at: 1.6).secondary?.center.x ?? 0.0, 0.5, accuracy: 0.12)
        XCTAssertLessThan(timeline.state(at: 3.0).secondary?.center.x ?? 1.0, 0.25)
    }

    func testTheOtherCameraArrivesLate() {
        // It was on before the recording began: the window is there at once, not rolled out.
        let (changes, frames) = self.track(duration: 1.0, capableFrom: 0.3) { _ in
            (RoundVideoDisplayInput(isDual: true), .front)
        }
        XCTAssertEqual(frames[8], .single)
        XCTAssertEqual(frames[9], .both(big: .front, small: .back))
        XCTAssertTrue(changes.contains(RoundVideoDisplayChange(time: 0.3, isInstant: true, value: .layout(isSwapped: false, isPip: true))))
        XCTAssertFalse(changes.contains(where: { !$0.isInstant && $0.value == .layout(isSwapped: false, isPip: true) }))
    }

    func testCuttingKeepsTheLookAtTheCut() throws {
        let (changes, _) = self.track(duration: 6.0) { time in
            (RoundVideoDisplayInput(shape: time < 1.0 ? .circle : .heart, isDual: time >= 2.0 && time < 3.0), .front)
        }
        let segments = [self.segment(changes, duration: 6.0, packed: true)]
        XCTAssertFalse(RoundVideoAssembly.hasBothCameras(segments: segments, start: 0.0, end: 1.5))
        XCTAssertTrue(RoundVideoAssembly.hasBothCameras(segments: segments, start: 1.5, end: 2.5))
        XCTAssertFalse(RoundVideoAssembly.hasBothCameras(segments: segments, start: 4.0, end: 6.0))
        let tail = RoundVideoAssembly(segments: segments, start: 4.0, end: 6.0, format: RoundVideoFrameFormat(side: 480, hasBothCameras: false), videoBitrate: 1, frameRate: 30)
        XCTAssertEqual(try XCTUnwrap(tail.displayEvents).map { $0.change }, [
            .tracks(primary: RoundVideoEvent.TrackRect(x: 0, y: 0, width: 4800, height: 4800), secondary: nil),
            .layout(swapped: false, pip: false),
            .shape(.heart),
            .pipCorner(left: false, bottom: false)
        ])
        let head = RoundVideoAssembly(segments: segments, start: 0.0, end: 0.9, format: RoundVideoFrameFormat(side: 480, hasBothCameras: false), videoBitrate: 1, frameRate: 30)
        XCTAssertNil(head.displayEvents)
    }

    func testSegmentsJoin() throws {
        let first = self.track(duration: 2.0) { _ in (RoundVideoDisplayInput(shape: .heart), .front) }.changes
        let second = self.track(duration: 2.0) { time in (RoundVideoDisplayInput(shape: time < 1.0 ? .heart : .squircle), .front) }.changes
        let segments = [self.segment(first, duration: 2.0, packed: false), self.segment(second, duration: 2.0, packed: false)]
        let assembly = RoundVideoAssembly(segments: segments, start: 0.0, end: 4.0, format: RoundVideoFrameFormat(side: 480, hasBothCameras: false), videoBitrate: 1, frameRate: 30)
        let events = try XCTUnwrap(assembly.displayEvents)
        XCTAssertEqual(events.compactMap { event -> RoundVideoShapes.Shape? in
            if case let .shape(shape) = event.change {
                return shape
            }
            return nil
        }, [.heart, .squircle])
        XCTAssertEqual(events.last?.pts, 1795)
        XCTAssertEqual(RoundVideoAssembly(encoded: try XCTUnwrap(assembly.encoded)), assembly)
        XCTAssertNil(RoundVideoAssembly(encoded: Data("{}".utf8)))
    }

    func testTooManyMovesAreThinned() throws {
        var changes: [RoundVideoDisplayChange] = [
            RoundVideoDisplayChange(time: 0.0, isInstant: true, value: .slots(isPrimaryBig: true, hasSecondary: true)),
            RoundVideoDisplayChange(time: 0.0, isInstant: true, value: .layout(isSwapped: false, isPip: true))
        ]
        for i in 1 ... 3000 {
            changes.append(RoundVideoDisplayChange(time: Double(i) * 0.1, isInstant: false, value: .move(x: 0.2 + Double(i % 50) * 0.01, y: 0.2)))
        }
        changes.append(RoundVideoDisplayChange(time: 301.0, isInstant: false, value: .shape(RoundVideoShapes.Shape.heart.rawValue)))
        let events = try XCTUnwrap(roundVideoDisplayEvents(changes: changes, format: RoundVideoFrameFormat(side: 480, hasBothCameras: true), frameRate: 30, timescale: 600))
        XCTAssertLessThanOrEqual(events.count, RoundVideoTimeline.maxEventCount)
        XCTAssertEqual(events.last?.change, .shape(.heart))
    }

    // MARK: Files

    private let side = 480

    /// A camera's sideways picture of one colour, with a brighter half where its top is.
    private func cameraPicture(_ camera: RoundVideoCamera, level: UInt8) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1280, 720, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &result)
        let buffer = try XCTUnwrap(result)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, [])
        }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0 ..< 720 {
            for x in 0 ..< 1280 {
                let pixel = base + y * stride + x * 4
                // The back camera is red, the front one blue; `level` in green tells the frames apart.
                pixel[0] = camera == .front ? 220 : 20
                pixel[1] = level
                pixel[2] = camera == .back ? 220 : 20
                pixel[3] = 255
            }
        }
        return buffer
    }

    private struct Recorded {
        let segment: RoundVideoRecordingSegment
        let frameCount: Int
    }

    /// Records `duration` seconds from two drawn cameras the way the app does: the square file and its companion.
    private func record(duration: Double, look: (Double) -> (RoundVideoDisplayInput, RoundVideoCamera)) throws -> Recorded {
        let source = RoundVideoDisplaySource()
        let context = CIContext()
        let space = CGColorSpaceCreateDeviceRGB()
        let recorder = RoundVideoDisplayRecorder(source: source, side: self.side, bitrate: 4_000_000, ciContext: context, colors: RoundVideoDisplayRecorder.Colors(input: space, output: space))
        let begin = CMTime(value: 1_000_000_000_000, timescale: 1_000_000_000)
        let path = NSTemporaryDirectory() + UUID().uuidString + ".mp4"

        let writer = try AVAssetWriter(url: URL(fileURLWithPath: path), fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: self.side, AVVideoHeightKey: self.side, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: self.side, kCVPixelBufferHeightKey as String: self.side])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000])
        audioInput.expectsMediaDataInRealTime = true
        writer.add(audioInput)
        XCTAssertTrue(writer.startWriting())
        // The square file begins with the third frame, as it does while the microphone wakes up.
        let skipped = 2
        let frontDelay = CMTime(value: 4_000_000, timescale: 1_000_000_000)
        let start = begin + CMTime(value: CMTimeValue(skipped) * 33_333_333, timescale: 1_000_000_000) + (look(0.0).1 == .front ? frontDelay : .zero)
        writer.startSession(atSourceTime: start)

        let count = Int(duration * self.fps) + skipped
        for i in 0 ..< count {
            let time = begin + CMTime(value: CMTimeValue(i) * 33_333_333, timescale: 1_000_000_000)
            let (displayInput, main) = look((time - start).seconds)
            source.input = displayInput
            let level = UInt8(20 + abs((i * 3) % 400 - 200))
            let back = try self.cameraPicture(.back, level: level)
            let front = try self.cameraPicture(.front, level: level)
            recorder.append(pixelBuffer: back, time: time, camera: .back, main: main, orientation: .right)
            recorder.append(pixelBuffer: front, time: time + frontDelay, camera: .front, main: main, orientation: .leftMirrored)
            if i >= skipped {
                while !input.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.002)
                }
                var output: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &output)
                let square = try XCTUnwrap(output)
                context.render(CIImage(cvImageBuffer: main == .back ? back : front, options: [.colorSpace: space]), to: square, bounds: CGRect(x: 0, y: 0, width: self.side, height: self.side), colorSpace: space)
                XCTAssertTrue(adaptor.append(square, withPresentationTime: main == .back ? time : time + frontDelay))
                while !audioInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.002)
                }
                XCTAssertTrue(audioInput.append(try self.sound(time: start + CMTime(value: CMTimeValue(i - skipped) * 1600, timescale: 48000))))
            }
            // The recorder drops what it cannot keep up with, as it should; here every frame counts.
            Thread.sleep(forTimeInterval: 0.012)
        }
        input.markAsFinished()
        audioInput.markAsFinished()
        let written = self.expectation(description: "square file")
        writer.finishWriting {
            written.fulfill()
        }
        let finished = self.expectation(description: "companion")
        var recording: RoundVideoDisplaySource.Recording?
        recorder.finish(start: start, completion: { value in
            recording = value
            finished.fulfill()
        })
        self.wait(for: [written, finished], timeout: 20.0)
        XCTAssertEqual(writer.status, .completed)
        let result = try XCTUnwrap(recording)
        return Recorded(segment: RoundVideoRecordingSegment(path: path, duration: RoundVideoRecordingSegment.duration(path: path, packed: result.packed), packed: result.packed, changes: result.changes), frameCount: count - skipped)
    }

    private func sound(time: CMTime) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(mSampleRate: 48000.0, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        let samples = (0 ..< 1600).map { Int16(8000.0 * sin(Double($0) * 2.0 * Double.pi * 440.0 / 48000.0)) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 3200, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 3200, flags: 0, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: data, offsetIntoDestination: 0, dataLength: 3200) }
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: 1600, presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &result)
        return try XCTUnwrap(result)
    }

    private func export(_ assembly: RoundVideoAssembly) throws -> String {
        let path = NSTemporaryDirectory() + UUID().uuidString + "-out.mp4"
        let finished = self.expectation(description: "export")
        var outcome: Result<Void, RoundVideoAssemblyExport.ExportError>?
        RoundVideoAssemblyExport(assembly: assembly, outputPath: path).start(progress: { _ in }, completion: { value in
            outcome = value
            finished.fulfill()
        })
        self.wait(for: [finished], timeout: 40.0)
        try XCTUnwrap(outcome).get()
        return path
    }

    /// Colours in the middle of a rect of every frame, with the frames' times.
    private func colors(path: String, rects: [CGRect]) throws -> [(time: Double, colors: [(red: Int, green: Int, blue: Int)])] {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var result: [(time: Double, colors: [(red: Int, green: Int, blue: Int)])] = []
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                continue
            }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            result.append((CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds, rects.map { rect in
                let pixel = base + Int(rect.midY) * stride + Int(rect.midX) * 4
                return (Int(pixel[2]), Int(pixel[1]), Int(pixel[0]))
            }))
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        return result
    }

    private func isRed(_ color: (red: Int, green: Int, blue: Int)) -> Bool {
        return color.red > 150 && color.blue < 110
    }

    private func isBlue(_ color: (red: Int, green: Int, blue: Int)) -> Bool {
        return color.blue > 150 && color.red < 110
    }

    /// The whole way: cameras, files, the sent file. The second camera on at 1 s, swapped at 2 s, off at 3 s, a heart from 3.5 s.
    func testTheSentFileMatchesItsDisplay() throws {
        let recorded = try self.record(duration: 5.0) { time in
            (RoundVideoDisplayInput(shape: time < 3.5 ? .circle : .heart, isDual: time >= 1.0 && time < 3.0), time < 2.0 ? .front : .back)
        }
        let packed = try XCTUnwrap(recorded.segment.packed)
        XCTAssertEqual(packed.start, 1.0, accuracy: 0.05)
        XCTAssertEqual(recorded.segment.duration, 5.0, accuracy: 0.1)

        for (start, end) in [(0.0, recorded.segment.duration), (1.5, 4.2)] {
            let format = RoundVideoFrameFormat(side: self.side, hasBothCameras: true)
            XCTAssertTrue(RoundVideoAssembly.hasBothCameras(segments: [recorded.segment], start: start, end: end))
            let assembly = RoundVideoAssembly(segments: [recorded.segment], start: start, end: end, format: format, videoBitrate: 3_000_000, frameRate: 30)
            let path = try self.export(assembly)
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
            XCTAssertEqual(track.naturalSize, format.size)
            XCTAssertEqual(track.naturalTimeScale, RoundVideoAssembly.timescale)
            XCTAssertEqual(asset.duration.seconds, end - start, accuracy: 0.1)
            let sound = try XCTUnwrap(asset.tracks(withMediaType: .audio).first)
            XCTAssertEqual(sound.timeRange.duration.seconds, end - start, accuracy: 0.12)

            let events = try XCTUnwrap(assembly.displayEvents)
            let timeline = try XCTUnwrap(RoundVideoTimeline(events: events, frameSize: format.size, timescale: RoundVideoAssembly.timescale))
            let frames = try self.colors(path: path, rects: [format.bigSlot, format.smallSlot])
            XCTAssertEqual(frames.count, assembly.frameCount)
            var sawBoth = 0
            for (time, colors) in frames {
                let state = timeline.state(at: time)
                let recordedTime = time + start
                // At a swap the cameras' own frames are a few milliseconds apart.
                if abs(recordedTime - 2.0) < 0.05 {
                    continue
                }
                func color(_ source: CGRect) -> (red: Int, green: Int, blue: Int) {
                    return source.minX < 0.5 ? colors[0] : colors[1]
                }
                // While the two change places the one on its way out is still the larger.
                let isChanging = recordedTime >= 2.0 && recordedTime < 2.0 + RoundVideoTimeline.swapDuration
                let isSwapped = isChanging || state.secondary.map { $0.size > state.primary.size } ?? false
                let mainLayer = isSwapped ? state.secondary! : state.primary
                XCTAssertTrue(recordedTime < 2.0 ? self.isBlue(color(mainLayer.source)) : self.isRed(color(mainLayer.source)), "main picture at \(recordedTime): \(colors)")
                if let windowLayer = isChanging ? state.primary : self.window(state) {
                    sawBoth += 1
                    XCTAssertTrue(recordedTime < 2.0 ? self.isRed(color(windowLayer.source)) : self.isBlue(color(windowLayer.source)), "window at \(recordedTime): \(colors)")
                    XCTAssertEqual(colors[0].green, colors[1].green, accuracy: 24)
                } else if recordedTime < 1.0 - 0.05 || recordedTime > 4.0 {
                    XCTAssertGreaterThan(colors[1].red + colors[1].green + colors[1].blue, 700, "small slot at \(recordedTime)")
                }
            }
            XCTAssertGreaterThan(sawBoth, 30)
            XCTAssertEqual(timeline.state(at: end - start).shape.singleShape, .heart)
            XCTAssertNotNil(RoundVideoAssemblyExport.firstFrame(assembly: assembly))
        }

        // A recording sent as it is: the heart begins with the frame the camera first took in it.
        var onlyShapes = recorded.segment
        onlyShapes.packed = nil
        let kept = RoundVideoAssembly(segments: [onlyShapes], start: 0.0, end: onlyShapes.duration, format: RoundVideoFrameFormat(side: self.side, hasBothCameras: false), videoBitrate: 2_000_000, frameRate: 30)
        let keptAsset = AVURLAsset(url: URL(fileURLWithPath: onlyShapes.path))
        let keptTimescale = try XCTUnwrap(keptAsset.tracks(withMediaType: .video).first).naturalTimeScale
        let keptEvents = try XCTUnwrap(kept.keptFileDisplayEvents)
        XCTAssertEqual(keptEvents.count, 5)
        XCTAssertEqual(Double(keptEvents[4].pts) / Double(keptTimescale), 3.5, accuracy: 0.05)

        // The part after the second camera was off is an ordinary square file with a shape.
        let format = RoundVideoFrameFormat(side: self.side, hasBothCameras: false)
        let tail = RoundVideoAssembly(segments: [recorded.segment], start: 4.0, end: 4.8, format: format, videoBitrate: 2_000_000, frameRate: 30)
        let path = try self.export(tail)
        let frames = try self.colors(path: path, rects: [format.bigSlot])
        XCTAssertEqual(frames.count, 24)
        XCTAssertTrue(frames.allSatisfy { self.isRed($0.colors[0]) })
        XCTAssertEqual(try XCTUnwrap(tail.displayEvents).count, 4)
    }

    /// The small window, nil while only one picture is shown.
    private func window(_ state: RoundVideoState) -> RoundVideoState.Layer? {
        guard let secondary = state.secondary else {
            return nil
        }
        let layer = secondary.size < state.primary.size ? secondary : state.primary
        return layer.alpha > 0.0 ? layer : nil
    }

    /// One picture at `single`, in the big slot; the other camera's window at `both`.
    private func checkPictures(_ timeline: RoundVideoTimeline, format: RoundVideoFrameFormat, single: Double, both: Double, line: UInt = #line) {
        let one = timeline.state(at: single)
        XCTAssertNil(self.window(one), line: line)
        XCTAssertEqual(one.primary.source.minY * format.size.height, format.bigSlot.minY, accuracy: 0.5, line: line)
        XCTAssertEqual(one.primary.source.height * format.size.height, format.bigSlot.height, accuracy: 0.5, line: line)
        XCTAssertNotNil(self.window(timeline.state(at: both)), line: line)
    }

    func testTwoSegmentsAndTheirPreview() throws {
        let first = try self.record(duration: 2.0) { _ in (RoundVideoDisplayInput(shape: .heart), .front) }
        let second = try self.record(duration: 2.0) { _ in (RoundVideoDisplayInput(shape: .heart, isDual: true), .back) }
        XCTAssertNil(first.segment.packed)
        XCTAssertLessThanOrEqual(try XCTUnwrap(second.segment.packed).start, 0.0)
        let segments = [first.segment, second.segment]
        let duration = RoundVideoAssembly.duration(of: segments)
        let format = RoundVideoFrameFormat(side: self.side, hasBothCameras: true)
        let assembly = RoundVideoAssembly(segments: segments, start: 0.0, end: duration, format: format, videoBitrate: 3_000_000, frameRate: 30)
        let path = try self.export(assembly)
        let frames = try self.colors(path: path, rects: [format.bigSlot, format.smallSlot])
        for (time, colors) in frames where abs(time - first.segment.duration) > 0.04 {
            if time < first.segment.duration {
                XCTAssertTrue(self.isBlue(colors[0]), "\(time) \(colors)")
            } else {
                XCTAssertTrue(self.isRed(colors[0]) && self.isBlue(colors[1]), "\(time) \(colors)")
            }
        }

        // The preview on the recording screen shows the same frames.
        let item = RoundVideoPlayback.item(segments: segments, format: format, frameRate: 30)
        XCTAssertEqual(item.composition.duration.seconds, duration, accuracy: 0.05)
        let reader = try AVAssetReader(asset: item.composition)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: item.composition.tracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = try XCTUnwrap(item.videoComposition)
        reader.add(output)
        XCTAssertTrue(reader.startReading(), "\(String(describing: reader.error))")
        var count = 0
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                continue
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let pixel = base + Int(format.bigSlot.midY) * CVPixelBufferGetBytesPerRow(buffer) + Int(format.bigSlot.midX) * 4
            let color = (Int(pixel[2]), Int(pixel[1]), Int(pixel[0]))
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer), format.height)
            if abs(time - first.segment.duration) > 0.04 && time < duration - 0.05 {
                XCTAssertTrue(time < first.segment.duration ? self.isBlue(color) : self.isRed(color), "preview \(time) \(color)")
            }
            count += 1
        }
        XCTAssertGreaterThan(count, 100)
        let timeline = try XCTUnwrap(RoundVideoPlayback.timeline(segments: segments, format: format, frameRate: 30))
        self.checkPictures(timeline, format: format, single: first.segment.duration * 0.5, both: first.segment.duration + 1.0)

        // The other way round the window goes with the segment that has it, in the preview and in the file sent.
        let reversed = [second.segment, first.segment]
        let reversedTimeline = try XCTUnwrap(RoundVideoPlayback.timeline(segments: reversed, format: format, frameRate: 30))
        self.checkPictures(reversedTimeline, format: format, single: second.segment.duration + 1.0, both: second.segment.duration * 0.5)
        for (segments, single, both) in [(segments, 1.0, first.segment.duration + 1.0), (reversed, second.segment.duration + 1.0, 1.0)] {
            let events = try XCTUnwrap(RoundVideoAssembly(segments: segments, start: 0.0, end: duration, format: format, videoBitrate: 3_000_000, frameRate: 30).displayEvents)
            self.checkPictures(try XCTUnwrap(RoundVideoTimeline(events: events, frameSize: format.size, timescale: RoundVideoAssembly.timescale)), format: format, single: single, both: both)
        }
    }
}
