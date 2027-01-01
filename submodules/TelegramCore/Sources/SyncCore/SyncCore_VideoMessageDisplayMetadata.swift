import Foundation
import Postbox

/// How a video message is to be shown (layer 237, `videoMessageDisplayMetadata`): its silhouette, where the frame holds
/// each camera's picture, and the layout of the two, changing along the video. Positions and times are the sender's, as
/// received; the player gives them meaning.
public struct VideoMessageDisplayMetadata: Equatable {
    public enum Shape: Int32 {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }
    
    /// In tenths of a pixel of the video frame.
    public struct TrackRect: Equatable {
        public let x: Int32
        public let y: Int32
        public let width: Int32
        public let height: Int32
        
        public init(x: Int32, y: Int32, width: Int32, height: Int32) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }
    
    public enum EventData: Equatable {
        case trackMap(primary: TrackRect, secondary: TrackRect?)
        case layout(isSwapped: Bool, isPip: Bool)
        case shape(Shape)
        case pipMove(x: Int32, y: Int32)
        case pipCorner(isLeft: Bool, isBottom: Bool)
    }
    
    public struct Event: Equatable {
        public let isInstant: Bool
        /// In ticks of the video track.
        public let pts: Int64
        public let data: EventData
        
        public init(isInstant: Bool, pts: Int64, data: EventData) {
            self.isInstant = isInstant
            self.pts = pts
            self.data = data
        }
    }
    
    public let events: [Event]
    
    public init(events: [Event]) {
        self.events = events
    }
    
    private static let storageVersion: Int32 = 1
    
    /// The stored form: a version, then per event its kind, its flags, its time and its four values.
    init?(storedData: Data) {
        let recordSize = 4 + 4 + 8 + 8 * 4
        guard storedData.count >= 8, (storedData.count - 8) % recordSize == 0 else {
            return nil
        }
        let data = Data(storedData)
        func int32(_ offset: Int) -> Int32 {
            return data.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: Int32.self)) }
        }
        func int64(_ offset: Int) -> Int64 {
            return data.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: Int64.self)) }
        }
        guard int32(0) == VideoMessageDisplayMetadata.storageVersion, Int(int32(4)) == (data.count - 8) / recordSize else {
            return nil
        }
        var events: [Event] = []
        for i in 0 ..< (data.count - 8) / recordSize {
            let offset = 8 + i * recordSize
            let flags = int32(offset + 4)
            let values = (0 ..< 8).map { int32(offset + 16 + $0 * 4) }
            let eventData: EventData
            switch int32(offset) {
            case 0:
                let primary = TrackRect(x: values[0], y: values[1], width: values[2], height: values[3])
                let secondary = TrackRect(x: values[4], y: values[5], width: values[6], height: values[7])
                eventData = .trackMap(primary: primary, secondary: (flags & (1 << 1)) != 0 ? secondary : nil)
            case 1:
                eventData = .layout(isSwapped: (flags & (1 << 1)) != 0, isPip: (flags & (1 << 2)) != 0)
            case 2:
                guard let shape = Shape(rawValue: values[0]) else {
                    continue
                }
                eventData = .shape(shape)
            case 3:
                eventData = .pipMove(x: values[0], y: values[1])
            case 4:
                eventData = .pipCorner(isLeft: (flags & (1 << 1)) != 0, isBottom: (flags & (1 << 2)) != 0)
            default:
                continue
            }
            events.append(Event(isInstant: (flags & (1 << 0)) != 0, pts: int64(offset + 8), data: eventData))
        }
        self.events = events
    }
    
    var storedData: Data {
        var data = Data()
        func append(_ value: Int32) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(VideoMessageDisplayMetadata.storageVersion)
        append(Int32(self.events.count))
        for event in self.events {
            var kind: Int32
            var flags: Int32 = event.isInstant ? 1 << 0 : 0
            var values = [Int32](repeating: 0, count: 8)
            switch event.data {
            case let .trackMap(primary, secondary):
                kind = 0
                values.replaceSubrange(0 ..< 4, with: [primary.x, primary.y, primary.width, primary.height])
                if let secondary {
                    flags |= 1 << 1
                    values.replaceSubrange(4 ..< 8, with: [secondary.x, secondary.y, secondary.width, secondary.height])
                }
            case let .layout(isSwapped, isPip):
                kind = 1
                flags |= (isSwapped ? 1 << 1 : 0) | (isPip ? 1 << 2 : 0)
            case let .shape(shape):
                kind = 2
                values[0] = shape.rawValue
            case let .pipMove(x, y):
                kind = 3
                values[0] = x
                values[1] = y
            case let .pipCorner(isLeft, isBottom):
                kind = 4
                flags |= (isLeft ? 1 << 1 : 0) | (isBottom ? 1 << 2 : 0)
            }
            append(kind)
            append(flags)
            withUnsafeBytes(of: event.pts.littleEndian) { data.append(contentsOf: $0) }
            values.forEach(append)
        }
        return data
    }
}
