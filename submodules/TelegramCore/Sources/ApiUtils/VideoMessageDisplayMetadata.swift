import Foundation
internal import TelegramApi

extension VideoMessageDisplayMetadata {
    /// nil when there is nothing to apply: the message is then a plain circle.
    init?(apiMetadata: Api.VideoMessageDisplayMetadata) {
        guard case let .videoMessageDisplayMetadata(metadata) = apiMetadata else {
            return nil
        }
        let events = metadata.events.compactMap { event -> Event? in
            guard case let .videoMessageTrackEvent(eventData) = event else {
                return nil
            }
            let data: EventData
            switch eventData.data {
            case let .videoMessageTrackEventDataTrackMap(map):
                guard let primary = TrackRect(apiTrack: map.primary) else {
                    return nil
                }
                data = .trackMap(primary: primary, secondary: map.secondary.flatMap(TrackRect.init(apiTrack:)))
            case let .videoMessageTrackEventDataLayout(layout):
                data = .layout(isSwapped: (layout.flags & (1 << 0)) != 0, isPip: (layout.flags & (1 << 1)) != 0)
            case let .videoMessageTrackEventDataShape(shape):
                switch shape.shape {
                case .videoMessageShapeCircle:
                    data = .shape(.circle)
                case .videoMessageShapeHeart:
                    data = .shape(.heart)
                case .videoMessageShapeHexagon:
                    data = .shape(.hexagon)
                case .videoMessageShapeSquircle:
                    data = .shape(.squircle)
                }
            case let .videoMessageTrackEventDataPipMove(move):
                data = .pipMove(x: move.x, y: move.y)
            case let .videoMessageTrackEventDataPipCorner(corner):
                data = .pipCorner(isLeft: (corner.flags & (1 << 0)) != 0, isBottom: (corner.flags & (1 << 1)) != 0)
            }
            return Event(isInstant: (eventData.flags & (1 << 0)) != 0, pts: eventData.pts, data: data)
        }
        if events.isEmpty {
            return nil
        }
        self.init(events: events)
    }
}

extension VideoMessageDisplayMetadata {
    /// The same for a video message being sent.
    var apiMetadata: Api.VideoMessageDisplayMetadata {
        return .videoMessageDisplayMetadata(.init(events: self.events.map { event -> Api.VideoMessageTrackEvent in
            let data: Api.VideoMessageTrackEventData
            switch event.data {
            case let .trackMap(primary, secondary):
                data = .videoMessageTrackEventDataTrackMap(.init(flags: secondary != nil ? 1 << 0 : 0, primary: primary.apiTrack, secondary: secondary?.apiTrack))
            case let .layout(isSwapped, isPip):
                data = .videoMessageTrackEventDataLayout(.init(flags: (isSwapped ? 1 << 0 : 0) | (isPip ? 1 << 1 : 0)))
            case let .shape(shape):
                let apiShape: Api.VideoMessageShape
                switch shape {
                case .circle:
                    apiShape = .videoMessageShapeCircle
                case .heart:
                    apiShape = .videoMessageShapeHeart
                case .hexagon:
                    apiShape = .videoMessageShapeHexagon
                case .squircle:
                    apiShape = .videoMessageShapeSquircle
                }
                data = .videoMessageTrackEventDataShape(.init(shape: apiShape))
            case let .pipMove(x, y):
                data = .videoMessageTrackEventDataPipMove(.init(x: x, y: y))
            case let .pipCorner(isLeft, isBottom):
                data = .videoMessageTrackEventDataPipCorner(.init(flags: (isLeft ? 1 << 0 : 0) | (isBottom ? 1 << 1 : 0)))
            }
            return .videoMessageTrackEvent(.init(flags: event.isInstant ? 1 << 0 : 0, pts: event.pts, data: data))
        }))
    }
}

private extension VideoMessageDisplayMetadata.TrackRect {
    init?(apiTrack: Api.VideoMessageMappedTrack) {
        guard case let .videoMessageMappedTrack(track) = apiTrack, case let .rect(rect) = track.rect else {
            return nil
        }
        self.init(x: rect.x, y: rect.y, width: rect.w, height: rect.h)
    }
    
    var apiTrack: Api.VideoMessageMappedTrack {
        return .videoMessageMappedTrack(.init(rect: .rect(.init(x: self.x, y: self.y, w: self.width, h: self.height))))
    }
}
