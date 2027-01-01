import AVFoundation
import CoreGraphics
import Foundation
import VideoToolbox

/// Makes the file of a `RoundVideoAssembly`. Pictures are only copied into their slots, never drawn, so this needs no
/// GPU and keeps working in the background.
public final class RoundVideoAssemblyExport {
    public enum ExportError: Error {
        case cancelled
        case noPicture
        case writer(Error?)
    }

    private let assembly: RoundVideoAssembly
    private let outputPath: String
    private let queue = DispatchQueue(label: "RoundVideoAssemblyExport", qos: .userInitiated)
    private let lock = NSLock()
    private var isCancelledValue = false

    public init(assembly: RoundVideoAssembly, outputPath: String) {
        self.assembly = assembly
        self.outputPath = outputPath
    }

    public func cancel() {
        self.lock.lock()
        self.isCancelledValue = true
        self.lock.unlock()
    }

    private var isCancelled: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.isCancelledValue
    }

    /// Both closures run on a queue of the export.
    public func start(progress: @escaping (Float) -> Void, completion: @escaping (Result<Void, ExportError>) -> Void) {
        self.queue.async {
            do {
                try self.run(progress: progress)
                completion(.success(Void()))
            } catch let error as ExportError {
                completion(.failure(error))
            } catch let error {
                completion(.failure(.writer(error)))
            }
        }
    }

    private func run(progress: @escaping (Float) -> Void) throws {
        let assembly = self.assembly
        let format = assembly.format
        try? FileManager.default.removeItem(atPath: self.outputPath)
        let writer = try AVAssetWriter(url: URL(fileURLWithPath: self.outputPath), fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: format.width,
            AVVideoHeightKey: format.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: assembly.videoBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                AVVideoMaxKeyFrameIntervalDurationKey: 2.0,
                // The display changes are timed by the order the frames are shown in.
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any]
        ])
        videoInput.expectsMediaDataInRealTime = false
        videoInput.mediaTimeScale = RoundVideoAssembly.timescale
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: RoundVideoFrameReader.pixelFormat,
            kCVPixelBufferWidthKey as String: format.width,
            kCVPixelBufferHeightKey as String: format.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(videoInput) else {
            throw ExportError.writer(writer.error)
        }
        writer.add(videoInput)

        var audio: (reader: AVAssetReader, output: AVAssetReaderOutput, input: AVAssetWriterInput)?
        if let source = RoundVideoAssemblyExport.audioReader(assembly: assembly) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: source.sampleRate,
                AVNumberOfChannelsKey: source.channelCount,
                AVEncoderBitRateKey: 64000
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) && source.reader.startReading() {
                writer.add(input)
                audio = (source.reader, source.output, input)
            }
        }

        guard writer.startWriting() else {
            throw ExportError.writer(writer.error)
        }
        writer.startSession(atSourceTime: .zero)

        let frames = RoundVideoAssemblyFrames(assembly: assembly)
        let frameCount = assembly.frameCount
        var frameIndex = 0
        var isVideoFinished = false
        var isAudioFinished = audio == nil
        var pendingAudio: CMSampleBuffer?
        var lastProgress: Float = 0.0
        func fail(_ error: ExportError) -> ExportError {
            writer.cancelWriting()
            try? FileManager.default.removeItem(atPath: self.outputPath)
            return error
        }

        // One loop feeds both tracks: the writer asks for whichever it is short of.
        while !isVideoFinished || !isAudioFinished {
            if self.isCancelled {
                throw fail(.cancelled)
            }
            if writer.status != .writing {
                throw fail(.writer(writer.error))
            }
            var didWork = false
            if !isVideoFinished && videoInput.isReadyForMoreMediaData {
                didWork = true
                try autoreleasepool {
                    guard let source = frames.frame(index: frameIndex) else {
                        throw fail(.noPicture)
                    }
                    var output: CVPixelBuffer?
                    if let pool = adaptor.pixelBufferPool {
                        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
                    }
                    guard let output else {
                        throw fail(.writer(writer.error))
                    }
                    RoundVideoFrameReader.copy(source.pixelBuffer, to: output, margin: source.isWhole ? 0 : format.margin)
                    let time = CMTime(value: CMTimeValue(frameIndex) * CMTimeValue(RoundVideoAssembly.timescale / assembly.frameRate), timescale: RoundVideoAssembly.timescale)
                    if !adaptor.append(output, withPresentationTime: time) {
                        throw fail(.writer(writer.error))
                    }
                }
                frameIndex += 1
                let value = Float(frameIndex) / Float(frameCount)
                if value - lastProgress >= 0.02 {
                    lastProgress = value
                    progress(value)
                }
                if frameIndex >= frameCount {
                    isVideoFinished = true
                    videoInput.markAsFinished()
                }
            }
            if let audio, !isAudioFinished && audio.input.isReadyForMoreMediaData {
                didWork = true
                if let sampleBuffer = pendingAudio ?? audio.output.copyNextSampleBuffer() {
                    pendingAudio = nil
                    if !audio.input.append(sampleBuffer) {
                        throw fail(.writer(writer.error))
                    }
                } else {
                    isAudioFinished = true
                    audio.input.markAsFinished()
                }
            }
            if !didWork {
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        audio?.reader.cancelReading()

        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frameCount) * CMTimeValue(RoundVideoAssembly.timescale / assembly.frameRate), timescale: RoundVideoAssembly.timescale))
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting {
            semaphore.signal()
        }
        semaphore.wait()
        if writer.status != .completed {
            throw fail(.writer(writer.error))
        }
    }

    private static func audioReader(assembly: RoundVideoAssembly) -> (reader: AVAssetReader, output: AVAssetReaderOutput, sampleRate: Double, channelCount: Int)? {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return nil
        }
        // Tracks do not keep their assets.
        var assets: [AVAsset] = []
        var hasSound = false
        var channelCount = 1
        var offset = 0.0
        for segment in assembly.segments {
            let asset = AVURLAsset(url: URL(fileURLWithPath: segment.path))
            assets.append(asset)
            if let sound = asset.tracks(withMediaType: .audio).first {
                // In the segment's time, cut to the part that is sent.
                let from = max(0.0, assembly.start - offset, sound.timeRange.start.seconds)
                let to = min(segment.duration, assembly.end - offset, sound.timeRange.end.seconds)
                if to - from > 0.001 {
                    let range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), end: CMTime(seconds: to, preferredTimescale: 48000))
                    if (try? track.insertTimeRange(range, of: sound, at: CMTime(seconds: offset + from - assembly.start, preferredTimescale: 48000))) != nil {
                        hasSound = true
                        for description in sound.formatDescriptions {
                            if let format = CMAudioFormatDescriptionGetStreamBasicDescription(description as! CMAudioFormatDescription) {
                                channelCount = max(channelCount, min(2, Int(format.pointee.mChannelsPerFrame)))
                            }
                        }
                    }
                }
            }
            offset += segment.duration
        }
        withExtendedLifetime(assets) {}
        guard hasSound, let reader = try? AVAssetReader(asset: composition) else {
            return nil
        }
        let sampleRate = 48000.0
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else {
            return nil
        }
        reader.add(output)
        return (reader, output, sampleRate, channelCount)
    }

    /// The first frame of the file the assembly makes, for the message's thumbnail.
    public static func firstFrame(assembly: RoundVideoAssembly) -> CGImage? {
        let format = assembly.format
        guard let source = RoundVideoAssemblyFrames(assembly: assembly).frame(index: 0) else {
            return nil
        }
        var output: CVPixelBuffer?
        CVPixelBufferCreate(nil, format.width, format.height, RoundVideoFrameReader.pixelFormat, [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] as CFDictionary, &output)
        guard let output else {
            return nil
        }
        RoundVideoFrameReader.copy(source.pixelBuffer, to: output, margin: source.isWhole ? 0 : format.margin)
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(output, options: nil, imageOut: &image)
        return image
    }
}

/// The frames of an assembly in order: for each the picture the recording showed at its time.
final class RoundVideoAssemblyFrames {
    private let assembly: RoundVideoAssembly
    private var reader: (path: String, segment: Int, reader: RoundVideoFrameReader)?

    init(assembly: RoundVideoAssembly) {
        self.assembly = assembly
    }

    /// `isWhole`: it is a complete frame already, not just the main picture.
    func frame(index: Int) -> (pixelBuffer: CVPixelBuffer, isWhole: Bool)? {
        let assembly = self.assembly
        let time = assembly.start + Double(index) / Double(assembly.frameRate)
        var segmentIndex = 0
        var offset = 0.0
        while segmentIndex < assembly.segments.count - 1 && time >= offset + assembly.segments[segmentIndex].duration {
            offset += assembly.segments[segmentIndex].duration
            segmentIndex += 1
        }
        guard segmentIndex < assembly.segments.count else {
            return nil
        }
        let segment = assembly.segments[segmentIndex]
        var localTime = time - offset
        var path = segment.path
        var isWhole = !assembly.format.hasBothCameras
        if assembly.format.hasBothCameras, let packed = segment.packed, localTime + RoundVideoAssembly.timeTolerance >= packed.start {
            path = packed.path
            localTime -= packed.start
            isWhole = true
        }
        if self.reader?.path != path || self.reader?.segment != segmentIndex {
            self.reader = RoundVideoFrameReader(path: path, time: localTime).map { (path, segmentIndex, $0) }
        }
        return self.reader?.reader.frame(at: localTime).map { ($0, isWhole) }
    }
}

/// Decodes a file's pictures in order.
final class RoundVideoFrameReader {
    static let pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private var current: CVPixelBuffer?
    private var next: (pixelBuffer: CVPixelBuffer, time: Double)?

    init?(path: String, time: Double) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        self.reader = reader
        self.output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: RoundVideoFrameReader.pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        self.output.alwaysCopiesSampleData = false
        guard reader.canAdd(self.output) else {
            return nil
        }
        reader.add(self.output)
        // Some earlier frames too: the one shown at `time` may have begun before it.
        if time > 0.5 {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: time - 0.5, preferredTimescale: 600), end: .positiveInfinity)
        }
        guard reader.startReading() else {
            return nil
        }
        self.advance()
    }

    deinit {
        self.reader.cancelReading()
    }

    private func advance() {
        self.next = nil
        while let sampleBuffer = self.output.copyNextSampleBuffer() {
            if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                self.next = (pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
                return
            }
        }
    }

    /// The latest picture at `time`; past the end the last one stays.
    func frame(at time: Double) -> CVPixelBuffer? {
        while let next = self.next, next.time <= time + RoundVideoAssembly.timeTolerance || self.current == nil {
            self.current = next.pixelBuffer
            self.advance()
        }
        return self.current
    }

    /// Copies `source` to the top left of `target`, `margin` from both edges; its edges go on around it for as far, and the
    /// rest is white.
    static func copy(_ source: CVPixelBuffer, to target: CVPixelBuffer, margin: Int) {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        for plane in 0 ..< 2 {
            guard let fromBase = CVPixelBufferGetBaseAddressOfPlane(source, plane), let toBase = CVPixelBufferGetBaseAddressOfPlane(target, plane) else {
                continue
            }
            let fromStride = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
            let toStride = CVPixelBufferGetBytesPerRowOfPlane(target, plane)
            let from = fromBase.assumingMemoryBound(to: UInt8.self)
            let to = toBase.assumingMemoryBound(to: UInt8.self)
            // The chroma plane has half the lines, and two bytes per sample.
            let pixelBytes = plane == 0 ? 1 : 2
            let inset = plane == 0 ? margin : margin / 2
            let height = CVPixelBufferGetHeightOfPlane(target, plane)
            let width = CVPixelBufferGetWidthOfPlane(target, plane)
            let rows = min(CVPixelBufferGetHeightOfPlane(source, plane), height - inset)
            let columns = min(CVPixelBufferGetWidthOfPlane(source, plane), width - inset)
            let white: Int32 = plane == 0 ? 235 : 128
            if rows <= 0 || columns <= 0 {
                memset(to, white, toStride * height)
                continue
            }
            let rightMargin = min(inset, width - inset - columns)
            let filled = (inset + columns + rightMargin) * pixelBytes
            for y in 0 ..< height {
                let line = to + y * toStride
                if y >= inset + rows + inset {
                    memset(line, white, toStride)
                    continue
                }
                let sourceLine = from + min(rows - 1, max(0, y - inset)) * fromStride
                memcpy(line + inset * pixelBytes, sourceLine, columns * pixelBytes)
                for x in 0 ..< inset {
                    memcpy(line + x * pixelBytes, sourceLine, pixelBytes)
                }
                for x in 0 ..< max(0, rightMargin) {
                    memcpy(line + (inset + columns + x) * pixelBytes, sourceLine + (columns - 1) * pixelBytes, pixelBytes)
                }
                if filled < toStride {
                    memset(line + filled, white, toStride - filled)
                }
            }
        }
        CVBufferPropagateAttachments(source, target)
    }
}
