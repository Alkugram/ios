import Foundation
import UIKit
import AVFoundation
import TelegramCore
import TelegramUIPreferences
import RoundVideoShape
import RoundVideoRecording

/// AlkuGram: a finished recording with a look of its own; an ordinary circle has none.
struct RoundVideoRecordedDisplay {
    let segments: [RoundVideoRecordingSegment]
    let side: Int
    let frameRate: Int32
    
    init?(results: [VideoMessageCameraScreen.CaptureResult]) {
        var segments: [RoundVideoRecordingSegment] = []
        var side: Int?
        for result in results {
            guard case let .video(video) = result, let segment = video.segment else {
                return nil
            }
            segments.append(segment)
            side = side ?? Int(video.dimensions.width)
        }
        guard let side, let first = segments.first else {
            return nil
        }
        self.segments = segments
        self.side = side
        self.frameRate = RoundVideoRecordingSegment.frameRate(path: first.path)
        if self.timeline == nil {
            return nil
        }
    }
    
    var duration: Double {
        return RoundVideoAssembly.duration(of: self.segments)
    }
    
    private func format(start: Double, end: Double) -> RoundVideoFrameFormat {
        return RoundVideoFrameFormat(side: self.side, hasBothCameras: RoundVideoAssembly.hasBothCameras(segments: self.segments, start: start, end: end))
    }
    
    private var wholeFormat: RoundVideoFrameFormat {
        return self.format(start: 0.0, end: self.duration)
    }
    
    var timeline: RoundVideoTimeline? {
        return RoundVideoPlayback.timeline(segments: self.segments, format: self.wholeFormat, frameRate: self.frameRate)
    }
    
    /// For looking at it before it is sent.
    func makePlayback() -> RoundVideoResultPlayback? {
        guard let timeline = self.timeline else {
            return nil
        }
        let format = self.wholeFormat
        let item = RoundVideoPlayback.item(segments: self.segments, format: format, frameRate: self.frameRate)
        return RoundVideoResultPlayback(composition: item.composition, videoComposition: item.videoComposition, timeline: timeline, frameSize: format.size)
    }
    
    /// The part between `start` and `end`, nil when it is an ordinary circle.
    func assembly(start: Double, end: Double, quality: Int) -> RoundVideoAssembly? {
        let end = min(end, self.duration)
        let format = self.format(start: start, end: end)
        var bitrateKbps = Double(alkuGramRoundVideoParameters(quality: quality).bitrateKbps)
        if format.hasBothCameras {
            // The frame is taller, but the file has to stay under the size the server keeps round.
            let budget = 60.0 * (1000.0 + 64.0) * 0.9
            bitrateKbps = max(400.0, min(bitrateKbps * 1.5, budget / max(1.0, end - start) - 64.0))
        }
        let assembly = RoundVideoAssembly(segments: self.segments, start: start, end: end, format: format, videoBitrate: Int(bitrateKbps * 1000.0), frameRate: self.frameRate)
        return assembly.displayEvents == nil ? nil : assembly
    }
}

struct RoundVideoResultPlayback {
    let composition: AVComposition
    let videoComposition: AVVideoComposition?
    let timeline: RoundVideoTimeline
    let frameSize: CGSize
}

extension VideoMessageDisplayMetadata {
    init(roundVideoEvents: [RoundVideoEvent]) {
        func rect(_ rect: RoundVideoEvent.TrackRect) -> TrackRect {
            return TrackRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        }
        self.init(events: roundVideoEvents.map { event in
            let data: EventData
            switch event.change {
            case let .tracks(primary, secondary):
                data = .trackMap(primary: rect(primary), secondary: secondary.map(rect))
            case let .layout(swapped, pip):
                data = .layout(isSwapped: swapped, isPip: pip)
            case let .shape(shape):
                switch shape {
                case .circle:
                    data = .shape(.circle)
                case .heart:
                    data = .shape(.heart)
                case .hexagon:
                    data = .shape(.hexagon)
                case .squircle:
                    data = .shape(.squircle)
                }
            case let .pipMove(x, y):
                data = .pipMove(x: x, y: y)
            case let .pipCorner(left, bottom):
                data = .pipCorner(isLeft: left, isBottom: bottom)
            }
            return Event(isInstant: event.isInstant, pts: event.pts, data: data)
        })
    }
}
