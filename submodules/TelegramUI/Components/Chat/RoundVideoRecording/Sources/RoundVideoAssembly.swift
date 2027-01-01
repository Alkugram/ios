import AVFoundation
import CoreGraphics
import Foundation
import RoundVideoShape

/// One stretch of recording, from a press to a pause.
public struct RoundVideoRecordingSegment: Codable, Equatable {
    /// Frames with both cameras, written only while both were on.
    public struct Packed: Codable, Equatable {
        public var path: String
        /// The moment of the segment its first frame belongs to; below zero when it began before the square file.
        public var start: Double

        public init(path: String, start: Double) {
            self.path = path
            self.start = start
        }
    }

    /// The square recording: the main picture and the sound.
    public var path: String
    public var duration: Double
    public var packed: Packed?
    /// Times count from the square file's beginning.
    public var changes: [RoundVideoDisplayChange]

    public init(path: String, duration: Double, packed: Packed?, changes: [RoundVideoDisplayChange]) {
        self.path = path
        self.duration = duration
        self.packed = packed
        self.changes = changes
    }

    /// The part of the files that has pictures: a sound track longer than that would leave black frames at a joint.
    public static func duration(path: String, packed: Packed?) -> Double {
        func end(_ path: String) -> Double? {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            // A track does not keep its asset.
            let end = withExtendedLifetime(asset) { (asset.tracks(withMediaType: .video).first?.timeRange.end ?? asset.duration).seconds }
            return end.isFinite && end > 0.0 ? end : nil
        }
        let duration = end(path) ?? 0.0
        if let packed, let packedEnd = end(packed.path) {
            return min(duration, packed.start + packedEnd)
        }
        return duration
    }

    /// The segment's picture rate, for a file made of it.
    public static func frameRate(path: String) -> Int32 {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        return withExtendedLifetime(asset) { (asset.tracks(withMediaType: .video).first?.nominalFrameRate ?? 30.0) > 45.0 ? 60 : 30 }
    }
}

/// A video message to be made of recorded segments: which part of them, in what frame. It travels with the message as
/// the adjustments of its video, so that the file is made when it is first needed.
public struct RoundVideoAssembly: Codable, Equatable {
    /// Ticks per second of the files made here. The times of the display changes are in the same unit.
    public static let timescale: Int32 = 600
    /// Times of frames come rounded to the ticks of their file.
    static let timeTolerance: Double = 0.001
    private static let marker = Data("alkugram-round-video-1\n".utf8)

    public var segments: [RoundVideoRecordingSegment]
    /// The part to send, in seconds of the segments put together.
    public var start: Double
    public var end: Double
    public var format: RoundVideoFrameFormat
    /// Bits per second.
    public var videoBitrate: Int
    /// Frames per second of the file made here.
    public var frameRate: Int32

    public init(segments: [RoundVideoRecordingSegment], start: Double, end: Double, format: RoundVideoFrameFormat, videoBitrate: Int, frameRate: Int32) {
        self.segments = segments
        self.start = start
        self.end = end
        self.format = format
        self.videoBitrate = videoBitrate
        self.frameRate = frameRate
    }

    public init?(encoded: Data) {
        guard encoded.starts(with: RoundVideoAssembly.marker), let value = try? JSONDecoder().decode(RoundVideoAssembly.self, from: encoded.dropFirst(RoundVideoAssembly.marker.count)) else {
            return nil
        }
        self = value
    }

    public var encoded: Data? {
        return (try? JSONEncoder().encode(self)).flatMap { RoundVideoAssembly.marker + $0 }
    }

    public var duration: Double {
        return max(0.0, self.end - self.start)
    }

    public var frameCount: Int {
        return max(1, Int((self.duration * Double(self.frameRate) - 0.01).rounded(.up)))
    }

    public static func duration(of segments: [RoundVideoRecordingSegment]) -> Double {
        return segments.reduce(0.0, { $0 + $1.duration })
    }

    /// The changes as a receiver needs them, nil when the message is a plain circle.
    public var displayEvents: [RoundVideoEvent]? {
        return roundVideoDisplayEvents(changes: RoundVideoAssembly.changes(of: self.segments, start: self.start, end: self.end), format: self.format, frameRate: self.frameRate, timescale: RoundVideoAssembly.timescale)
    }

    /// The same for the only segment's square file sent as it was recorded: its frames stay where they were, and the times
    /// are in the ticks of its own video track.
    public var keptFileDisplayEvents: [RoundVideoEvent]? {
        guard self.segments.count == 1, !self.format.hasBothCameras else {
            return nil
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: self.segments[0].path))
        let timescale = withExtendedLifetime(asset) { asset.tracks(withMediaType: .video).first?.naturalTimeScale ?? 0 }
        guard timescale > 0 else {
            return nil
        }
        return roundVideoDisplayEvents(changes: RoundVideoAssembly.changes(of: self.segments, start: self.start, end: self.end), format: self.format, frameRate: nil, timescale: timescale)
    }

    /// Whether the other camera's window is seen anywhere between `start` and `end`.
    public static func hasBothCameras(segments: [RoundVideoRecordingSegment], start: Double, end: Double) -> Bool {
        var hasPackedFile = false
        var offset = 0.0
        for segment in segments {
            if segment.packed != nil && offset < end && offset + segment.duration > start {
                hasPackedFile = true
            }
            offset += segment.duration
        }
        return hasPackedFile && self.changes(of: segments, start: start, end: end).contains(where: { change in
            if case .slots(_, true) = change.value {
                return true
            }
            return false
        })
    }

    /// The changes of `segments` put together and cut: the state at the start becomes instant changes at zero.
    static func changes(of segments: [RoundVideoRecordingSegment], start: Double, end: Double) -> [RoundVideoDisplayChange] {
        var all: [RoundVideoDisplayChange] = []
        var offset = 0.0
        for segment in segments {
            var initial: [Int: RoundVideoDisplayChange] = [:]
            var later: [RoundVideoDisplayChange] = []
            for change in segment.changes {
                if change.time <= 0.0 {
                    initial[change.value.kind] = change
                } else if change.time < segment.duration {
                    var change = change
                    change.time += offset
                    later.append(change)
                }
            }
            for kind in initial.keys.sorted() {
                if var change = initial[kind] {
                    change.time = offset
                    change.isInstant = true
                    all.append(change)
                }
            }
            all.append(contentsOf: later)
            offset += segment.duration
        }

        var initial: [Int: RoundVideoDisplayChange] = [:]
        var result: [RoundVideoDisplayChange] = []
        for var change in all {
            if change.time <= start + RoundVideoAssembly.timeTolerance {
                initial[change.value.kind] = change
            } else if change.time < end {
                change.time -= start
                result.append(change)
            }
        }
        return initial.keys.sorted().compactMap { kind in
            guard var change = initial[kind] else {
                return nil
            }
            change.time = 0.0
            change.isInstant = true
            return change
        } + result
    }

    /// The first output frame that shows what a recorded frame of `time` shows.
    static func outputFrame(time: Double, frameRate: Int32) -> Int {
        return max(0, Int(((time - RoundVideoAssembly.timeTolerance) * Double(frameRate)).rounded(.up)))
    }
}

/// `changes` in the units of a file: an event lands just before the frame that first shows it, so a player applies it from
/// that frame on. `frameRate` is nil for a file kept as it was recorded, whose frames stay where they were.
/// The whole look is there from the first moment, the second camera's slot included: Telegram for iOS 13.6 shows a plain
/// circle when the slot, or anything else, only comes later.
/// nil when they would show nothing but a circle with one picture.
public func roundVideoDisplayEvents(changes: [RoundVideoDisplayChange], format: RoundVideoFrameFormat, frameRate: Int32?, timescale: Int32) -> [RoundVideoEvent]? {
    let lead = 0.008
    var targets: [Int: RoundVideoDisplayChange] = [:]
    var isPlain = true
    var isPrimaryBig = true
    var isSwapped = false
    // Cut where the second camera is the big picture: the receiver is told about the two the other way round, so that the
    // first one it learns of is the big one.
    var isRenamed = false
    var result: [RoundVideoEvent] = []

    var initial: [Int: RoundVideoDisplayChange] = [:]
    for value in [
        RoundVideoDisplayChange.Value.slots(isPrimaryBig: true, hasSecondary: false),
        .layout(isSwapped: false, isPip: false),
        .shape(RoundVideoShapes.Shape.circle.rawValue),
        .corner(RoundVideoCorner(isLeft: false, isBottom: false))
    ] {
        initial[value.kind] = RoundVideoDisplayChange(time: 0.0, isInstant: true, value: value)
    }
    for change in changes where change.time <= 0.0 {
        initial[change.value.kind] = change
    }
    if case .slots(false, true) = initial[0]?.value {
        isRenamed = true
    }

    for var change in initial.keys.sorted().compactMap({ initial[$0] }) + changes.filter({ $0.time > 0.0 }) {
        switch change.value {
        case let .slots(isPrimaryBigValue, hasSecondary):
            if !format.hasBothCameras {
                if change.time > 0.0 {
                    continue
                }
                change.value = .slots(isPrimaryBig: true, hasSecondary: false)
            } else if hasSecondary {
                isPlain = false
                change.value = .slots(isPrimaryBig: isPrimaryBigValue != isRenamed, hasSecondary: true)
            } else {
                // The small slot stays where it is, empty.
                isRenamed = false
                change.value = .slots(isPrimaryBig: true, hasSecondary: true)
            }
        case let .layout(isSwappedValue, isPip):
            if !format.hasBothCameras {
                if change.time > 0.0 {
                    continue
                }
                change.value = .layout(isSwapped: false, isPip: false)
            } else if isRenamed {
                change.value = .layout(isSwapped: !isSwappedValue, isPip: isPip)
            }
        case .move, .corner:
            if !format.hasBothCameras {
                if change.time > 0.0 {
                    continue
                }
                change.value = .corner(RoundVideoCorner(isLeft: false, isBottom: false))
            }
        case .shape:
            break
        }
        let kind = change.value.kind
        // An instant change to where an animated one is heading still cuts that animation short.
        if let target = targets[kind], target.value == change.value && (!change.isInstant || target.isInstant) {
            continue
        }
        targets[kind] = change

        let eventChange: RoundVideoEvent.Change
        switch change.value {
        case let .slots(isPrimaryBigValue, hasSecondary):
            isPrimaryBig = isPrimaryBigValue
            if hasSecondary {
                eventChange = .tracks(primary: format.track(isPrimaryBig ? format.bigSlot : format.smallSlot), secondary: format.track(isPrimaryBig ? format.smallSlot : format.bigSlot))
            } else {
                eventChange = .tracks(primary: format.track(format.bigSlot), secondary: nil)
            }
        case let .layout(isSwappedValue, isPip):
            isSwapped = isSwappedValue
            eventChange = .layout(swapped: isSwapped, pip: isPip)
        case let .shape(rawValue):
            let shape = RoundVideoShapes.Shape(rawValue: rawValue) ?? .circle
            if shape != .circle {
                isPlain = false
            }
            eventChange = .shape(shape)
        case let .move(x, y):
            // In pixels of the slot the main picture is in.
            let isMainBig = isPrimaryBig != isSwapped
            let side = Double(isMainBig ? format.bigSlot.width : format.smallSlot.width)
            eventChange = .pipMove(x: Int32((x * side * 10.0).rounded()), y: Int32((y * side * 10.0).rounded()))
        case let .corner(corner):
            eventChange = .pipCorner(left: corner.isLeft, bottom: corner.isBottom)
        }

        var time = change.time
        if let frameRate {
            time = Double(RoundVideoAssembly.outputFrame(time: time, frameRate: frameRate)) / Double(frameRate)
        }
        let pts = time > 0.0 ? Int64((max(0.0, time - lead) * Double(timescale)).rounded(.down)) : 0
        result.append(RoundVideoEvent(isInstant: change.isInstant, pts: pts, change: eventChange))
    }
    if isPlain {
        return nil
    }

    // Past the limit every other step of a drag goes: the window still follows the finger, more coarsely.
    while result.count > RoundVideoTimeline.maxEventCount {
        var isSkipped = false
        let count = result.count
        result = result.filter { event in
            guard case .pipMove = event.change else {
                return true
            }
            isSkipped.toggle()
            return isSkipped
        }
        if result.count == count {
            result.removeLast(result.count - RoundVideoTimeline.maxEventCount)
        }
    }
    return result
}
