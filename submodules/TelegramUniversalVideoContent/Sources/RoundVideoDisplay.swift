import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import UniversalMediaPlayer
import AccountContext
import RoundVideoShape

#if DEBUG
/// Launched with `TG_ROUND_VIDEO_DEMO=heart` (or `hexagon`, `squircle`, `circle`), a build shows every plain circle in that
/// shape and then plays all shapes and layouts of two cameras on it, one a second: such messages are rare. The second
/// camera's picture is the middle of the frame.
private func roundVideoDemoMetadata(dimensions: PixelDimensions) -> VideoMessageDisplayMetadata? {
    let shapes: [String: VideoMessageDisplayMetadata.Shape] = ["circle": .circle, "heart": .heart, "hexagon": .hexagon, "squircle": .squircle]
    guard let shape = ProcessInfo.processInfo.environment["TG_ROUND_VIDEO_DEMO"].flatMap({ shapes[$0] }) else {
        return nil
    }
    let width = dimensions.width * 10
    let height = dimensions.height * 10
    let primary = VideoMessageDisplayMetadata.TrackRect(x: 0, y: 0, width: width, height: height)
    let secondary = VideoMessageDisplayMetadata.TrackRect(x: width * 3 / 10, y: height * 3 / 10, width: width * 4 / 10, height: height * 4 / 10)
    let changes: [(Int64, VideoMessageDisplayMetadata.EventData)] = [
        (0, .shape(shape)),
        (1, .trackMap(primary: primary, secondary: secondary)),
        (1, .layout(isSwapped: false, isPip: true)),
        (2, .shape(.hexagon)),
        (3, .layout(isSwapped: true, isPip: true)),
        (4, .shape(.squircle)),
        (4, .pipCorner(isLeft: true, isBottom: true)),
        (5, .shape(.heart)),
        (6, .layout(isSwapped: false, isPip: false)),
        (7, .shape(.circle))
    ]
    return VideoMessageDisplayMetadata(events: changes.map { second, data in
        return VideoMessageDisplayMetadata.Event(isInstant: second == 0, pts: second * roundVideoDemoTimescale, data: data)
    })
}

private let roundVideoDemoTimescale: Int64 = 1000
#endif

public extension TelegramMediaFile {
    /// How a video message is to be shown, nil for a plain circle.
    var roundVideoDisplay: VideoMessageDisplayMetadata? {
        guard self.isInstantVideo else {
            return nil
        }
        #if DEBUG
        if self.videoMessageDisplay == nil, let dimensions = self.dimensions {
            return roundVideoDemoMetadata(dimensions: dimensions)
        }
        #endif
        return self.videoMessageDisplay
    }

    /// Whether the message is ever anything but a circle.
    var roundVideoHasOtherShapes: Bool {
        return self.roundVideoDisplay?.events.contains(where: { event in
            if case let .shape(shape) = event.data {
                return shape != .circle
            }
            return false
        }) ?? false
    }
}

public extension RoundVideoTimeline {
    /// How `file` is to be shown over time, nil for a plain circle. `timescale` is the video track's, once known.
    convenience init?(file: TelegramMediaFile, timescale: Int32?) {
        guard let metadata = file.roundVideoDisplay, let dimensions = file.dimensions else {
            return nil
        }
        #if DEBUG
        let timescale = file.videoMessageDisplay == nil ? Int32(roundVideoDemoTimescale) : timescale
        #endif
        func rect(_ rect: VideoMessageDisplayMetadata.TrackRect) -> RoundVideoEvent.TrackRect {
            return RoundVideoEvent.TrackRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        }
        let events = metadata.events.map { event -> RoundVideoEvent in
            let change: RoundVideoEvent.Change
            switch event.data {
            case let .trackMap(primary, secondary):
                change = .tracks(primary: rect(primary), secondary: secondary.flatMap(rect))
            case let .layout(isSwapped, isPip):
                change = .layout(swapped: isSwapped, pip: isPip)
            case let .shape(shape):
                switch shape {
                case .circle:
                    change = .shape(.circle)
                case .heart:
                    change = .shape(.heart)
                case .hexagon:
                    change = .shape(.hexagon)
                case .squircle:
                    change = .shape(.squircle)
                }
            case let .pipMove(x, y):
                change = .pipMove(x: x, y: y)
            case let .pipCorner(isLeft, isBottom):
                change = .pipCorner(left: isLeft, bottom: isBottom)
            }
            return RoundVideoEvent(isInstant: event.isInstant, pts: event.pts, change: change)
        }
        self.init(events: events, frameSize: dimensions.cgSize, timescale: timescale)
    }
}

private let knownTimescales = Atomic<[EngineMedia.Id: Int32]>(value: [:])

/// The timeline of `file`: at once with the assumed time unit, then with the video's own when its file is here.
/// nil for a plain circle.
public func roundVideoDisplayTimeline(context: AccountContext, file: TelegramMediaFile) -> Signal<RoundVideoTimeline?, NoError> {
    let known = knownTimescales.with { $0[file.fileId] }
    guard let timeline = RoundVideoTimeline(file: file, timescale: known) else {
        return .single(nil)
    }
    if known != nil || timeline.lastEventTime <= 0.0 {
        return .single(timeline)
    }
    return .single(timeline)
    |> then(context.engine.resources.data(resource: EngineMediaResource(file.resource))
    |> filter { $0.isComplete }
    |> take(1)
    |> mapToSignal { data -> Signal<RoundVideoTimeline?, NoError> in
        // Not deliverOn: on a concurrent queue the completion overtakes the value while the file is being read, and the
        // value is lost.
        return Signal { subscriber in
            // The cached file may be encrypted: it is read through its reader.
            if let reader = data.reader() {
                let timescale = roundVideoTimescale(size: UInt64(max(0, reader.contentSize)), readBytes: { offset, count in
                    return [UInt8](reader.readData(offset: Int64(offset), count: count))
                })
                if let timescale {
                    let _ = knownTimescales.modify { current in
                        var current = current
                        current[file.fileId] = timescale
                        return current
                    }
                    subscriber.putNext(RoundVideoTimeline(file: file, timescale: timescale))
                }
            }
            subscriber.putCompletion()
            return EmptyDisposable
        }
        |> runOn(Queue.concurrentDefaultQueue())
    }
    |> deliverOnMainQueue)
}

/// The picture of a video message with a shape of its own, see `RoundVideoStage`.
final class RoundVideoStageNode: ASDisplayNode {
    private let primaryNode = ASDisplayNode()
    /// Goes under the main picture, over the whole video frame (`contentSize`).
    let contentNode = ASDisplayNode()
    private let secondaryNode = ASDisplayNode()
    private let secondaryContentNode = ASDisplayNode()
    private let stage: RoundVideoStage
    private let secondaryImageLayer = SimpleLayer()
    private weak var mirrorVideoLayer: CALayer?
    
    var contentSize: CGSize {
        return self.stage.contentSize
    }
    
    init(mirrorVideoLayer: CALayer?) {
        self.mirrorVideoLayer = mirrorVideoLayer
        
        self.contentNode.anchorPoint = CGPoint()
        self.primaryNode.addSubnode(self.contentNode)
        self.secondaryContentNode.anchorPoint = CGPoint()
        self.secondaryNode.addSubnode(self.secondaryContentNode)
        self.stage = RoundVideoStage(primaryLayer: self.primaryNode.layer, primaryContentLayer: self.contentNode.layer, secondaryLayer: self.secondaryNode.layer, secondaryContentLayer: self.secondaryContentNode.layer)
        
        super.init()
        
        self.secondaryImageLayer.contentsGravity = .resize
        self.secondaryContentNode.layer.addSublayer(self.secondaryImageLayer)
        if let mirrorVideoLayer {
            mirrorVideoLayer.isHidden = true
            self.secondaryContentNode.layer.addSublayer(mirrorVideoLayer)
        }
        
        self.addSubnode(self.primaryNode)
        self.addSubnode(self.secondaryNode)
        for layer in self.stage.decorationLayers {
            self.layer.addSublayer(layer)
        }
    }
    
    func updateImage(_ contents: Any?) {
        self.secondaryImageLayer.contents = contents
    }
    
    /// `side` is the message's square; `frameSize` the video's, in pixels.
    func update(state: RoundVideoState, frameSize: CGSize, side: CGFloat) {
        self.stage.update(state: state, frameSize: frameSize, side: side, contentSizeUpdated: { contentSize in
            let contentFrame = CGRect(origin: CGPoint(), size: contentSize)
            self.secondaryImageLayer.frame = contentFrame
            if let mirrorVideoLayer = self.mirrorVideoLayer {
                mirrorVideoLayer.position = CGPoint(x: contentFrame.midX, y: contentFrame.midY)
                mirrorVideoLayer.bounds = contentFrame
            }
        })
    }
}

/// Follows a player's status and reports its playback time: on every status, and on every frame while the look of the
/// message is changing.
final class RoundVideoClock {
    var isActive: Bool = false {
        didSet {
            if self.isActive != oldValue {
                self.updateLink()
            }
        }
    }
    
    /// The moment after which nothing changes.
    var lastEventTime: Double = 0.0 {
        didSet {
            self.updateLink()
        }
    }
    
    private let update: (Double) -> Void
    private var status: MediaPlayerStatus?
    private var statusDisposable: Disposable?
    private var link: SharedDisplayLinkDriver.Link?
    
    var time: Double {
        guard let status = self.status else {
            return 0.0
        }
        var time = status.timestamp
        if case .playing = status.status, !status.generationTimestamp.isZero {
            time += max(0.0, CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
        }
        return max(0.0, time)
    }
    
    init(status: Signal<MediaPlayerStatus, NoError>, update: @escaping (Double) -> Void) {
        self.update = update
        self.statusDisposable = (status
        |> deliverOnMainQueue).startStrict(next: { [weak self] status in
            guard let self else {
                return
            }
            self.status = status
            self.update(self.time)
            self.updateLink()
        })
    }
    
    deinit {
        self.statusDisposable?.dispose()
        self.link?.invalidate()
    }
    
    private func updateLink() {
        var isRunning = false
        if self.isActive, let status = self.status, case .playing = status.status, self.time < self.lastEventTime {
            isRunning = true
        }
        if isRunning {
            if self.link == nil {
                self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    guard let self else {
                        return
                    }
                    self.update(self.time)
                    if self.time >= self.lastEventTime {
                        self.updateLink()
                    }
                })
            }
        } else if let link = self.link {
            self.link = nil
            link.invalidate()
        }
    }
}
