import CoreGraphics
import Foundation
import RoundVideoShape

/// AlkuGram: recording video messages with a shape of their own and with both cameras. An ordinary circle is recorded
/// as ever, into one square file. What this adds goes beside it: the changes of the look, each at the frame that first
/// shows it, and, only while both cameras are on, a second file whose frames hold both pictures.

public enum RoundVideoCamera: Int, Codable {
    case back = 0
    case front = 1
}

public struct RoundVideoCorner: Codable, Equatable {
    public var isLeft: Bool
    public var isBottom: Bool

    public init(isLeft: Bool, isBottom: Bool) {
        self.isLeft = isLeft
        self.isBottom = isBottom
    }
}

/// How the recording screen shows the message at the moment.
public struct RoundVideoDisplayInput: Equatable {
    public var shape: RoundVideoShapes.Shape
    /// Both cameras are shown, the other one in the small window.
    public var isDual: Bool
    public var corner: RoundVideoCorner
    /// Where the window's centre is while a finger moves it, in parts of the message's side.
    public var drag: CGPoint?

    public init(shape: RoundVideoShapes.Shape = .circle, isDual: Bool = false, corner: RoundVideoCorner = RoundVideoCorner(isLeft: false, isBottom: false), drag: CGPoint? = nil) {
        self.shape = shape
        self.isDual = isDual
        self.corner = corner
        self.drag = drag
    }

    public var isCircle: Bool {
        return self.shape == .circle
    }
}

/// What the recording screen and the camera share: the screen says how the message looks at the moment, the cameras'
/// queues read it for every frame, and a finished recording leaves its changes here under the path of its file.
public final class RoundVideoDisplaySource {
    public struct Recording {
        public let changes: [RoundVideoDisplayChange]
        public let packed: RoundVideoRecordingSegment.Packed?

        public init(changes: [RoundVideoDisplayChange], packed: RoundVideoRecordingSegment.Packed?) {
            self.changes = changes
            self.packed = packed
        }
    }

    private let lock = NSLock()
    private var value = RoundVideoDisplayInput()
    private var recordings: [String: Recording] = [:]

    public init() {
    }

    public var input: RoundVideoDisplayInput {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.value
        }
        set {
            self.lock.lock()
            self.value = newValue
            self.lock.unlock()
        }
    }

    public func store(_ recording: Recording, path: String) {
        self.lock.lock()
        self.recordings[path] = recording
        self.lock.unlock()
    }

    public func takeRecording(path: String) -> Recording? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.recordings.removeValue(forKey: path)
    }
}

/// A camera that can tell what it records apart from the picture itself.
public protocol RoundVideoDisplayCamera: AnyObject {
    /// From the next recording on. A finished one leaves its changes at the source before its result is delivered.
    func setRoundVideoDisplaySource(_ source: RoundVideoDisplaySource?)
}

public struct RoundVideoDisplayChange: Codable, Equatable {
    public enum Value: Codable, Equatable {
        /// Which slot of a frame with both cameras holds the primary one. Without a second camera there is one picture.
        case slots(isPrimaryBig: Bool, hasSecondary: Bool)
        case layout(isSwapped: Bool, isPip: Bool)
        case shape(Int)
        /// The window's centre in parts of the message's side.
        case move(x: Double, y: Double)
        case corner(RoundVideoCorner)

        /// Changes of one kind replace each other.
        var kind: Int {
            switch self {
            case .slots:
                return 0
            case .layout:
                return 1
            case .shape:
                return 2
            case .move, .corner:
                return 3
            }
        }
    }

    /// The time of the frame that first shows it, in seconds.
    public var time: Double
    public var isInstant: Bool
    public var value: Value

    public init(time: Double, isInstant: Bool, value: Value) {
        self.time = time
        self.isInstant = isInstant
        self.value = value
    }
}

/// Turns what the screen shows into the changes a receiver replays, frame by frame. The rules are Android's
/// (`RoundVideoGlProcessor.updateDisplay`).
public struct RoundVideoDisplayTracker {
    /// What a frame has to hold: both cameras, or just the main one.
    public enum Frame: Equatable {
        case single
        case both(big: RoundVideoCamera, small: RoundVideoCamera)
    }

    private static let moveInterval: Double = 0.1
    private static let moveStep: CGFloat = 0.01

    public private(set) var changes: [RoundVideoDisplayChange] = []

    private var isStarted = false
    /// Both cameras were on when the recording began: the window is already out, it does not roll out.
    private var packsOnArrival = false
    private var isPacked = false
    private var primary: RoundVideoCamera = .back
    private var big: RoundVideoCamera = .back
    private var shownPip = false
    private var shownSwapped = false
    private var shownShape: RoundVideoShapes.Shape = .circle
    private var shownCorner = RoundVideoCorner(isLeft: false, isBottom: false)
    private var isShownAtCorner = false
    private var lastMove: (time: Double, position: CGPoint)?
    private var unpackTime: Double?
    private var swapEndTime: Double = -.greatestFiniteMagnitude

    public init() {
    }

    /// The camera whose frames set the pace.
    public func clock(main: RoundVideoCamera) -> RoundVideoCamera {
        return self.isPacked ? self.big : main
    }

    /// `main` is the camera of the big picture; `isCapable`: both cameras deliver.
    public mutating func update(time: Double, input: RoundVideoDisplayInput, main: RoundVideoCamera, isCapable: Bool) -> Frame {
        let isDual = input.isDual && isCapable
        let isFirst = !self.isStarted
        self.isStarted = true
        if isFirst {
            self.packsOnArrival = input.isDual
        }
        var slotsChanged = isFirst

        if isDual {
            self.unpackTime = nil
            if !self.isPacked {
                self.isPacked = true
                self.primary = main
                self.big = main
                slotsChanged = true
            }
        } else if self.isPacked {
            if !isCapable || self.unpackTime.map({ time >= $0 }) == true {
                self.isPacked = false
                self.unpackTime = nil
                slotsChanged = true
            } else if self.unpackTime == nil {
                // The window is still on its way out at the receiver.
                self.unpackTime = time + max(RoundVideoTimeline.transitionDuration, RoundVideoTimeline.swapDuration) + 0.1
            }
        }
        let isSwapped = self.isPacked && main != self.primary
        if self.isPacked && self.big != main && isSwapped == self.shownSwapped && time >= self.swapEndTime {
            // The cameras have changed places at the receiver: the big picture gets the big slot.
            self.big = main
            slotsChanged = true
        }
        if slotsChanged {
            self.add(time: time, isInstant: true, value: .slots(isPrimaryBig: !self.isPacked || self.big == self.primary, hasSecondary: self.isPacked))
        }

        let isPip = self.isPacked && isDual
        if isFirst || isPip != self.shownPip || isSwapped != self.shownSwapped {
            if isSwapped != self.shownSwapped {
                self.swapEndTime = time + RoundVideoTimeline.swapDuration
                if let unpackTime = self.unpackTime {
                    self.unpackTime = max(unpackTime, self.swapEndTime + 0.1)
                }
            }
            self.shownPip = isPip
            self.shownSwapped = isSwapped
            self.add(time: time, isInstant: isFirst || !self.isPacked || self.packsOnArrival, value: .layout(isSwapped: isSwapped, isPip: isPip))
        }
        if !input.isDual || self.isPacked {
            self.packsOnArrival = false
        }

        if isFirst || input.shape != self.shownShape {
            self.shownShape = input.shape
            self.add(time: time, isInstant: isFirst, value: .shape(input.shape.rawValue))
        }

        if let drag = input.drag, self.isPacked {
            let isDue: Bool
            if let lastMove = self.lastMove {
                isDue = time - lastMove.time >= RoundVideoDisplayTracker.moveInterval && abs(drag.x - lastMove.position.x) + abs(drag.y - lastMove.position.y) > RoundVideoDisplayTracker.moveStep
            } else {
                isDue = true
            }
            if isDue {
                self.lastMove = (time, drag)
                self.isShownAtCorner = false
                self.add(time: time, isInstant: false, value: .move(x: Double(drag.x), y: Double(drag.y)))
            }
        } else if isFirst || !self.isShownAtCorner || input.corner != self.shownCorner {
            self.isShownAtCorner = true
            self.shownCorner = input.corner
            self.lastMove = nil
            self.add(time: time, isInstant: isFirst, value: .corner(input.corner))
        }

        if self.isPacked {
            return .both(big: self.big, small: self.big == .back ? .front : .back)
        } else {
            return .single
        }
    }

    private mutating func add(time: Double, isInstant: Bool, value: RoundVideoDisplayChange.Value) {
        self.changes.append(RoundVideoDisplayChange(time: time, isInstant: isInstant, value: value))
    }
}
