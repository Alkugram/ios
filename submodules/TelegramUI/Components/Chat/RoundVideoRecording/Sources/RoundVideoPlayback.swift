import AVFoundation
import CoreGraphics
import Foundation
import RoundVideoShape

/// Recorded segments put together for looking at them before they are sent.
public enum RoundVideoPlayback {
    /// The square files alone: the main picture and the sound.
    public static func composition(segments: [RoundVideoRecordingSegment]) -> AVComposition {
        let composition = AVMutableComposition()
        var offset = CMTime.zero
        for segment in segments {
            let duration = CMTime(seconds: segment.duration, preferredTimescale: 600)
            try? composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: AVURLAsset(url: URL(fileURLWithPath: segment.path)), at: offset)
            offset = offset + duration
        }
        return composition
    }

    /// The same with the frames a receiver gets when both cameras are shown somewhere.
    public static func item(segments: [RoundVideoRecordingSegment], format: RoundVideoFrameFormat, frameRate: Int32) -> (composition: AVComposition, videoComposition: AVVideoComposition?) {
        guard format.hasBothCameras else {
            return (self.composition(segments: segments), nil)
        }
        let composition = AVMutableComposition()
        guard let squareTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid), let packedTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return (self.composition(segments: segments), nil)
        }
        let soundTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        // Tracks do not keep their assets.
        var assets: [AVAsset] = []
        func sourceTrack(_ path: String, _ mediaType: AVMediaType) -> AVAssetTrack? {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            assets.append(asset)
            return asset.tracks(withMediaType: mediaType).first
        }
        var offset = CMTime.zero

        func insert(_ track: AVMutableCompositionTrack, path: String, from: CMTime, to: CMTime, fileStart: CMTime, transform: CGAffineTransform) {
            guard to > from, let source = sourceTrack(path, .video) else {
                return
            }
            try? track.insertTimeRange(CMTimeRange(start: from - fileStart, end: to - fileStart), of: source, at: offset + from)
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layerInstruction.setTransform(transform, at: .zero)
            // A frame that needs no drawing is handed over as it was decoded, and Core Animation may not take that pixel
            // format: the player then stops at the segment ("image queue does not support this pixel format").
            layerInstruction.setOpacity(0.9999, at: .zero)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: offset + from, end: offset + to)
            instruction.layerInstructions = [layerInstruction]
            instructions.append(instruction)
        }

        for segment in segments {
            let duration = CMTime(seconds: segment.duration, preferredTimescale: 600)
            let packedStart = segment.packed.map { CMTime(seconds: $0.start, preferredTimescale: 600) }
            let split = max(.zero, min(duration, packedStart ?? duration))
            insert(squareTrack, path: segment.path, from: .zero, to: split, fileStart: .zero, transform: CGAffineTransform(translationX: format.bigSlot.minX, y: format.bigSlot.minY))
            if let packed = segment.packed, let packedStart {
                insert(packedTrack, path: packed.path, from: split, to: duration, fileStart: packedStart, transform: .identity)
            }
            if let soundTrack, let sound = sourceTrack(segment.path, .audio) {
                let range = CMTimeRange(start: .zero, duration: duration).intersection(sound.timeRange)
                if range.duration > .zero {
                    try? soundTrack.insertTimeRange(range, of: sound, at: offset + range.start)
                }
            }
            offset = offset + duration
        }

        withExtendedLifetime(assets) {}

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = format.size
        videoComposition.frameDuration = CMTime(value: 1, timescale: frameRate)
        videoComposition.instructions = instructions
        return (composition, videoComposition)
    }

    /// The look over the time of the segments put together, nil for a plain circle.
    public static func timeline(segments: [RoundVideoRecordingSegment], format: RoundVideoFrameFormat, frameRate: Int32) -> RoundVideoTimeline? {
        let duration = RoundVideoAssembly.duration(of: segments)
        let events = roundVideoDisplayEvents(changes: RoundVideoAssembly.changes(of: segments, start: 0.0, end: duration), format: format, frameRate: format.hasBothCameras ? frameRate : nil, timescale: RoundVideoAssembly.timescale)
        return events.flatMap { RoundVideoTimeline(events: $0, frameSize: format.size, timescale: RoundVideoAssembly.timescale) }
    }
}
