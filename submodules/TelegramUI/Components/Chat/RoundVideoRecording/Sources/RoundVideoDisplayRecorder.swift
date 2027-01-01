import AVFoundation
import CoreImage
import Foundation

/// Follows a round video while it records. Every frame of both cameras passes through `append`; the square file is
/// written elsewhere, as ever. While both cameras are shown, and from then until the recording ends, the frames with both
/// pictures go to a file of their own.
public final class RoundVideoDisplayRecorder {
    public struct Colors {
        public let input: CGColorSpace
        public let output: CGColorSpace

        public init(input: CGColorSpace, output: CGColorSpace) {
            self.input = input
            self.output = output
        }
    }

    private struct Frame {
        let pixelBuffer: CVPixelBuffer
        let time: CMTime
        let orientation: CGImagePropertyOrientation
    }

    /// A camera that was silent for this long does not count as running.
    private static let staleInterval: Double = 0.5
    private static let maxPendingFrames = 3

    private let source: RoundVideoDisplaySource
    private let format: RoundVideoFrameFormat
    private let bitrate: Int
    private let ciContext: CIContext
    private let colors: Colors
    private let queue = DispatchQueue(label: "RoundVideoDisplayRecorder", qos: .userInitiated)

    private let lock = NSLock()
    private var pendingFrames = 0

    // Everything below belongs to the queue.
    private var latest: [RoundVideoCamera: Frame] = [:]
    private var tracker = RoundVideoDisplayTracker()
    private var writer: RoundVideoPackedWriter?
    private var hasFailedWriter = false
    private var lastTime: CMTime = .invalid
    private var isFinished = false

    public init(source: RoundVideoDisplaySource, side: Int, bitrate: Int, ciContext: CIContext, colors: Colors) {
        self.source = source
        self.format = RoundVideoFrameFormat(side: side, hasBothCameras: true)
        self.bitrate = bitrate
        self.ciContext = ciContext
        self.colors = colors
    }

    /// `main`: the camera of the big picture when the frame was taken.
    public func append(pixelBuffer: CVPixelBuffer, time: CMTime, camera: RoundVideoCamera, main: RoundVideoCamera, orientation: CGImagePropertyOrientation) {
        self.lock.lock()
        let isAccepted = self.pendingFrames < RoundVideoDisplayRecorder.maxPendingFrames
        if isAccepted {
            self.pendingFrames += 1
        }
        self.lock.unlock()
        if !isAccepted {
            return
        }
        let input = self.source.input
        let frame = Frame(pixelBuffer: pixelBuffer, time: time, orientation: orientation)
        self.queue.async {
            self.process(frame: frame, camera: camera, main: main, input: input)
            self.lock.lock()
            self.pendingFrames -= 1
            self.lock.unlock()
        }
    }

    private func process(frame: Frame, camera: RoundVideoCamera, main: RoundVideoCamera, input: RoundVideoDisplayInput) {
        if self.isFinished {
            return
        }
        if camera != main && !input.isDual && self.writer == nil {
            // One camera is enough: the other's frames go back to it at once.
            return
        }
        self.latest[camera] = frame
        if camera != self.tracker.clock(main: main) || (self.lastTime.isValid && frame.time <= self.lastTime) {
            return
        }
        self.lastTime = frame.time

        let other: RoundVideoCamera = camera == .back ? .front : .back
        let isCapable = !self.hasFailedWriter && self.latest[other].map({ abs((frame.time - $0.time).seconds) < RoundVideoDisplayRecorder.staleInterval }) == true
        let content = self.tracker.update(time: frame.time.seconds, input: input, main: main, isCapable: isCapable)

        switch content {
        case .single:
            if let writer = self.writer {
                self.write(to: writer, big: self.latest[main] ?? frame, small: nil, time: frame.time)
            }
        case let .both(big, small):
            let writer: RoundVideoPackedWriter
            if let current = self.writer {
                writer = current
            } else if let created = RoundVideoPackedWriter(format: self.format, bitrate: self.bitrate, start: frame.time) {
                writer = created
                self.writer = created
            } else {
                self.hasFailedWriter = true
                return
            }
            self.write(to: writer, big: self.latest[big] ?? frame, small: self.latest[small], time: frame.time)
        }
    }

    private func write(to writer: RoundVideoPackedWriter, big: Frame, small: Frame?, time: CMTime) {
        guard !self.hasFailedWriter, let output = writer.makePixelBuffer() else {
            return
        }
        let bounds = CGRect(origin: CGPoint(), size: self.format.size)
        var image = self.picture(big, slot: self.format.bigSlot, region: self.format.bigRegion)
        if let small {
            image = image.composited(over: self.picture(small, slot: self.format.smallSlot, region: self.format.smallRegion))
        }
        image = image.composited(over: CIImage(color: .white).cropped(to: bounds))
        CVBufferPropagateAttachments(big.pixelBuffer, output)
        self.ciContext.render(image, to: output, bounds: bounds, colorSpace: self.colors.output)
        if !writer.append(output, time: time) {
            self.hasFailedWriter = true
        }
    }

    /// A camera's picture, the square in its middle in `slot` and what is around it in the rest of `region`.
    private func picture(_ frame: Frame, slot: CGRect, region: CGRect) -> CIImage {
        // Core Image counts from the bottom.
        func flipped(_ rect: CGRect) -> CGRect {
            return CGRect(x: rect.minX, y: self.format.size.height - rect.maxY, width: rect.width, height: rect.height)
        }
        let target = flipped(slot)
        let side = slot.width
        var image = CIImage(cvImageBuffer: frame.pixelBuffer, options: [.colorSpace: self.colors.input]).oriented(frame.orientation)
        let scale = side / max(1.0, min(image.extent.width, image.extent.height))
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
        image = image.transformed(by: CGAffineTransform(translationX: target.midX - image.extent.midX, y: target.midY - image.extent.midY))
        return image.clampedToExtent().cropped(to: flipped(region))
    }

    /// The recording failed.
    public func cancel() {
        self.queue.async {
            self.isFinished = true
            self.latest = [:]
            self.writer?.cancel()
            self.writer = nil
        }
    }

    /// `start` is the time of the square file's first frame. `completion` runs on a queue of its own.
    public func finish(start: CMTime, completion: @escaping (RoundVideoDisplaySource.Recording) -> Void) {
        self.queue.async {
            self.isFinished = true
            self.latest = [:]
            let writer = self.writer
            self.writer = nil
            let changes = self.tracker.changes.map { change -> RoundVideoDisplayChange in
                var change = change
                change.time -= start.seconds
                return change
            }
            guard let writer, !self.hasFailedWriter else {
                writer?.cancel()
                completion(RoundVideoDisplaySource.Recording(changes: RoundVideoDisplayRecorder.withoutSecondCamera(changes), packed: nil))
                return
            }
            writer.finish(completion: { path in
                if let path {
                    completion(RoundVideoDisplaySource.Recording(changes: changes, packed: RoundVideoRecordingSegment.Packed(path: path, start: (writer.start - start).seconds)))
                } else {
                    completion(RoundVideoDisplaySource.Recording(changes: RoundVideoDisplayRecorder.withoutSecondCamera(changes), packed: nil))
                }
            })
        }
    }

    /// Without the file with both pictures only the shapes are left to show. It still says that there is one picture: the
    /// recording may be joined with one that has two, on either side.
    static func withoutSecondCamera(_ changes: [RoundVideoDisplayChange]) -> [RoundVideoDisplayChange] {
        let start = changes.first?.time ?? 0.0
        return [
            RoundVideoDisplayChange(time: start, isInstant: true, value: .slots(isPrimaryBig: true, hasSecondary: false)),
            RoundVideoDisplayChange(time: start, isInstant: true, value: .layout(isSwapped: false, isPip: false))
        ] + changes.filter { change in
            if case .shape = change.value {
                return true
            }
            return false
        }
    }
}

/// Writes frames of a known size as they come.
final class RoundVideoPackedWriter {
    let start: CMTime
    private let path: String
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor

    init?(format: RoundVideoFrameFormat, bitrate: Int, start: CMTime) {
        self.start = start
        self.path = NSTemporaryDirectory() + UUID().uuidString + "-both.mp4"
        guard let writer = try? AVAssetWriter(url: URL(fileURLWithPath: self.path), fileType: .mp4) else {
            return nil
        }
        self.writer = writer
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: format.width,
            AVVideoHeightKey: format.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any]
        ]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            return nil
        }
        self.input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        self.input.expectsMediaDataInRealTime = true
        self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: self.input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: format.width,
            kCVPixelBufferHeightKey as String: format.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(self.input) else {
            return nil
        }
        writer.add(self.input)
        guard writer.startWriting() else {
            return nil
        }
        writer.startSession(atSourceTime: start)
    }

    func makePixelBuffer() -> CVPixelBuffer? {
        guard let pool = self.adaptor.pixelBufferPool else {
            return nil
        }
        var result: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &result)
        return result
    }

    /// False when nothing more can be written.
    func append(_ pixelBuffer: CVPixelBuffer, time: CMTime) -> Bool {
        var attempts = 0
        while !self.input.isReadyForMoreMediaData {
            attempts += 1
            if attempts > 100 || self.writer.status != .writing {
                return false
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return self.adaptor.append(pixelBuffer, withPresentationTime: time)
    }

    func cancel() {
        self.writer.cancelWriting()
        try? FileManager.default.removeItem(atPath: self.path)
    }

    func finish(completion: @escaping (String?) -> Void) {
        guard self.writer.status == .writing else {
            self.cancel()
            completion(nil)
            return
        }
        self.input.markAsFinished()
        self.writer.finishWriting {
            if self.writer.status == .completed {
                completion(self.path)
            } else {
                try? FileManager.default.removeItem(atPath: self.path)
                completion(nil)
            }
        }
    }
}
