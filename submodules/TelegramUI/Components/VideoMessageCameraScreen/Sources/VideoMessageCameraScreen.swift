import Foundation
import TelegramUIPreferences
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import SwiftSignalKit
import ViewControllerComponent
import ComponentDisplayAdapters
import TelegramPresentationData
import AccountContext
import TelegramCore
import PresentationDataUtils
import Camera
import CameraLegacy
import CameraNeo
import MultilineTextComponent
import BlurredBackgroundComponent
import PlainButtonComponent
import Photos
import TooltipUI
import BundleIconComponent
import CameraButtonComponent
import TelegramNotices
import DeviceAccess
import MediaEditor
import MediaResources
import LocalMediaResources
import ImageCompression
import LegacyMediaPickerUI
import TelegramAudio
import ChatSendMessageActionUI
import ChatControllerInteraction
import LottieComponent
import GlassBackgroundComponent
import RoundVideoShape
import RoundVideoRecording

private func storeUneditedVideoMessage(
    path: String,
    hasAdjustments: Bool,
    liveUploadId: Int64?,
    store: (Int64, Data) -> Bool
) -> Int64? {
    guard !hasAdjustments,
          let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
          !data.isEmpty else {
        return nil
    }
    let id = liveUploadId ?? Int64.random(in: Int64.min ... Int64.max)
    guard store(id, data) else {
        return nil
    }
    return id
}

struct CameraState: Equatable {
    enum Recording: Equatable {
        case none
        case holding
        case handsFree
    }
    enum FlashTint: Equatable {
        case white
        case yellow
        case blue
        
        var color: UIColor {
            switch self {
            case .white:
                return .white
            case .yellow:
                return UIColor(rgb: 0xffed8c)
            case .blue:
                return UIColor(rgb: 0x8cdfff)
            }
        }
    }
    
    let position: Camera.Position
    let flashMode: Camera.FlashMode
    let flashModeDidChange: Bool
    let flashTint: FlashTint
    let flashTintSize: CGFloat
    let recording: Recording
    let duration: Double
    let isDualCameraEnabled: Bool
    let isViewOnceEnabled: Bool
    
    func updatedPosition(_ position: Camera.Position) -> CameraState {
        return CameraState(position: position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashMode(_ flashMode: Camera.FlashMode) -> CameraState {
        return CameraState(position: self.position, flashMode: flashMode, flashModeDidChange: self.flashMode != flashMode, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashTint(_ flashTint: FlashTint) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedFlashTintSize(_ flashTintSize: CGFloat) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }

    func updatedRecording(_ recording: Recording) -> CameraState {
        var flashModeDidChange = self.flashModeDidChange
        if case .none = self.recording {
            flashModeDidChange = false
        }
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedDuration(_ duration: Double) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: self.isViewOnceEnabled)
    }
    
    func updatedIsViewOnceEnabled(_ isViewOnceEnabled: Bool) -> CameraState {
        return CameraState(position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isViewOnceEnabled: isViewOnceEnabled)
    }
}

struct PreviewState: Equatable {
    let composition: AVComposition
    let trimRange: Range<Double>?
    let isMuted: Bool
}

enum CameraScreenTransition {
    case animateIn
    case animateOut
    case finishedAnimateIn
}

private let viewOnceButtonTag = GenericComponentViewTag()

private final class VideoMessageCameraScreenComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let cameraState: CameraState
    let containerSize: CGSize
    let previewFrame: CGRect
    let safeInsets: UIEdgeInsets
    let layoutHeight: CGFloat
    let chatPaneMinX: CGFloat?
    let isPreviewing: Bool
    let isMuted: Bool
    let hasShape: Bool
    let totalDuration: Double
    /// AlkuGram: the buttons' places on a plain phone; nil keeps them where they always were.
    let controlRow: VideoMessageCameraControlRow?
    let effects: RoundVideoEffectsState
    let updateEffects: ((inout RoundVideoEffectsState) -> Void) -> Void
    let getController: () -> VideoMessageCameraScreen?
    let present: (ViewController) -> Void
    let push: (ViewController) -> Void
    let startRecording: ActionSlot<Void>
    let stopRecording: ActionSlot<Void>
    let cancelRecording: ActionSlot<Void>
    let completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
    
    init(
        context: AccountContext,
        cameraState: CameraState,
        containerSize: CGSize,
        previewFrame: CGRect,
        safeInsets: UIEdgeInsets,
        layoutHeight: CGFloat,
        chatPaneMinX: CGFloat?,
        isPreviewing: Bool,
        isMuted: Bool,
        hasShape: Bool,
        totalDuration: Double,
        controlRow: VideoMessageCameraControlRow?,
        effects: RoundVideoEffectsState,
        updateEffects: @escaping ((inout RoundVideoEffectsState) -> Void) -> Void,
        getController: @escaping () -> VideoMessageCameraScreen?,
        present: @escaping (ViewController) -> Void,
        push: @escaping (ViewController) -> Void,
        startRecording: ActionSlot<Void>,
        stopRecording: ActionSlot<Void>,
        cancelRecording: ActionSlot<Void>,
        completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
    ) {
        self.context = context
        self.cameraState = cameraState
        self.containerSize = containerSize
        self.previewFrame = previewFrame
        self.safeInsets = safeInsets
        self.layoutHeight = layoutHeight
        self.chatPaneMinX = chatPaneMinX
        self.isPreviewing = isPreviewing
        self.isMuted = isMuted
        self.hasShape = hasShape
        self.totalDuration = totalDuration
        self.controlRow = controlRow
        self.effects = effects
        self.updateEffects = updateEffects
        self.getController = getController
        self.present = present
        self.push = push
        self.startRecording = startRecording
        self.stopRecording = stopRecording
        self.cancelRecording = cancelRecording
        self.completion = completion
    }
    
    static func ==(lhs: VideoMessageCameraScreenComponent, rhs: VideoMessageCameraScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.previewFrame != rhs.previewFrame {
            return false
        }
        if lhs.safeInsets != rhs.safeInsets {
            return false
        }
        if lhs.layoutHeight != rhs.layoutHeight {
            return false
        }
        if lhs.chatPaneMinX != rhs.chatPaneMinX {
            return false
        }
        if lhs.cameraState != rhs.cameraState {
            return false
        }
        if lhs.containerSize != rhs.containerSize {
            return false
        }
        if lhs.isPreviewing != rhs.isPreviewing {
            return false
        }
        if lhs.isMuted != rhs.isMuted {
            return false
        }
        if lhs.hasShape != rhs.hasShape {
            return false
        }
        if lhs.totalDuration != rhs.totalDuration {
            return false
        }
        if lhs.controlRow != rhs.controlRow {
            return false
        }
        if lhs.effects != rhs.effects {
            return false
        }
        return true
    }
    
    final class State: ComponentState {
        enum ImageKey: Hashable {
            case flip
            case flipArrows
            case flash
            case flashImage
        }
        private var cachedImages: [ImageKey: UIImage] = [:]
        func image(_ key: ImageKey, theme: PresentationTheme) -> UIImage {
            if let image = self.cachedImages[key] {
                return image
            } else {
                var image: UIImage
                switch key {
                case .flip:
                    image = UIImage(bundleImageName: "Camera/VideoMessageFlip")!.withRenderingMode(.alwaysTemplate)
                case .flipArrows:
                    image = UIImage(bundleImageName: "Camera/FlipIcon")!.withRenderingMode(.alwaysTemplate)
                case .flash:
                    image = UIImage(bundleImageName: "Camera/VideoMessageFlash")!.withRenderingMode(.alwaysTemplate)
                case .flashImage:
                    image = generateImage(CGSize(width: 393.0, height: 852.0), rotatedContext: { size, context in
                        context.clear(CGRect(origin: .zero, size: size))
                        
                        var locations: [CGFloat] = [0.0, 0.2, 0.6, 1.0]
                        let colors: [CGColor] = [UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor]
                        let colorSpace = CGColorSpaceCreateDeviceRGB()
                        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                        
                        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0 - 10.0)
                        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: size.width, options: .drawsAfterEndLocation)
                    })!.withRenderingMode(.alwaysTemplate)
                }
                cachedImages[key] = image
                return image
            }
        }
                
        private let context: AccountContext
        private let present: (ViewController) -> Void
        private let startRecording: ActionSlot<Void>
        private let stopRecording: ActionSlot<Void>
        private let cancelRecording: ActionSlot<Void>
        private let completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>
        private let getController: () -> VideoMessageCameraScreen?
        
        private var resultDisposable = MetaDisposable()
        
        private var recordingSegmentDuration: Double = 0.0
        private var recordingSegmentId = 0
        private var recordingStartWatchdog: VideoMessageRecordingStartWatchdog?
        private var recordingStartWatchdogTimer: SwiftSignalKit.Timer?
                
        var cameraState: CameraState?
        
        var didDisplayViewOnce = false
        
        var displayingFlashTint = false
                    
        private let hapticFeedback = HapticFeedback()
        
        init(
            context: AccountContext,
            present: @escaping (ViewController) -> Void,
            startRecording: ActionSlot<Void>,
            stopRecording: ActionSlot<Void>,
            cancelRecording: ActionSlot<Void>,
            completion: ActionSlot<VideoMessageCameraScreen.CaptureResult>,
            getController: @escaping () -> VideoMessageCameraScreen? = {
                return nil
            }
        ) {
            self.context = context
            self.present = present
            self.startRecording = startRecording
            self.stopRecording = stopRecording
            self.cancelRecording = cancelRecording
            self.completion = completion
            self.getController = getController
            
            super.init()
            
            self.startRecording.connect({ [weak self] _ in
                if let self, let controller = getController() {
                    self.startVideoRecording(pressing: !controller.scheduledLock)
                    controller.scheduledLock = false
                    if controller.recordingStartTime == nil {
                        controller.recordingStartTime = CACurrentMediaTime()
                    }
                }
            })
            self.stopRecording.connect({ [weak self] _ in
                self?.stopVideoRecording()
            })
            
            self.cancelRecording.connect({ [weak self] _ in
                self?.cancelVideoRecording()
            })
            
            // AlkuGram: a tap on the other camera's window does what the flip button does.
            getController()?.node.flipCamera = { [weak self] in
                self?.togglePosition()
            }
        }
        
        deinit {
            self.resultDisposable.dispose()
            self.recordingStartWatchdogTimer?.invalidate()
        }
        
        func toggleViewOnce() {
            guard let controller = self.getController() else {
                return
            }
            controller.updateCameraState({ $0.updatedIsViewOnceEnabled(!$0.isViewOnceEnabled) }, transition: .easeInOut(duration: 0.2))
        }
        
        private var lastFlipTimestamp: Double?
        func togglePosition() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastFlipTimestamp = self.lastFlipTimestamp, currentTimestamp - lastFlipTimestamp < 1.0 {
                return
            }
            self.lastFlipTimestamp = currentTimestamp
            
            let isFrontCamera = controller.cameraState.position == .back
            camera.togglePosition()
                                    
            self.hapticFeedback.impact(.veryLight)
            
            self.updateScreenBrightness(isFrontCamera: isFrontCamera)
            
            if isFrontCamera {
                camera.setTorchActive(false)
            } else {
                camera.setTorchActive(controller.cameraState.flashMode == .on)
            }
        }
        
        func toggleFlashMode() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            var isFlashOn = false
            switch controller.cameraState.flashMode {
            case .off:
                isFlashOn = true
                camera.setFlashMode(.on)
            case .on:
                camera.setFlashMode(.off)
            default:
                camera.setFlashMode(.off)
            }
            self.hapticFeedback.impact(.light)
            
            self.updateScreenBrightness(isFlashOn: isFlashOn)
            
            if controller.cameraState.position == .back {
                camera.setTorchActive(isFlashOn)
            }
        }
        
        private var initialBrightness: CGFloat?
        private var brightnessArguments: (Double, Double, CGFloat, CGFloat)?
        private var brightnessAnimator: ConstantDisplayLinkAnimator?
        
        func updateScreenBrightness(isFrontCamera: Bool? = nil, isFlashOn: Bool? = nil) {
            guard let controller = self.getController() else {
                return
            }
            let isFrontCamera = isFrontCamera ?? (controller.cameraState.position == .front)
            let isFlashOn = isFlashOn ?? (controller.cameraState.flashMode == .on)
            
            if isFrontCamera && isFlashOn {
                if self.initialBrightness == nil {
                    self.initialBrightness = mainWindowScreen.brightness
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, 1.0)
                    self.animateBrightnessChange()
                }
            } else {
                if let initialBrightness = self.initialBrightness {
                    self.initialBrightness = nil
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                    self.animateBrightnessChange()
                }
            }
        }
        
        private func animateBrightnessChange() {
            if self.brightnessAnimator == nil {
                self.brightnessAnimator = ConstantDisplayLinkAnimator(update: { [weak self] in
                    self?.animateBrightnessChange()
                })
                self.brightnessAnimator?.isPaused = true
            }
            
            if let (startTime, duration, initial, target) = self.brightnessArguments {
                self.brightnessAnimator?.isPaused = false
                
                let t = CGFloat(max(0.0, min(1.0, (CACurrentMediaTime() - startTime) / duration)))
                let value = initial + (target - initial) * t
                
                mainWindowScreen.brightness = value
                
                if t >= 1.0 {
                    self.brightnessArguments = nil
                    self.brightnessAnimator?.isPaused = true
                    self.brightnessAnimator?.invalidate()
                    self.brightnessAnimator = nil
                }
            } else {
                self.brightnessAnimator?.isPaused = true
                self.brightnessAnimator?.invalidate()
                self.brightnessAnimator = nil
            }
        }
        
        func startVideoRecording(pressing: Bool) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            guard case .none = controller.cameraState.recording else {
                return
            }
            
            let currentTimestamp = CACurrentMediaTime()
            if let lastActionTimestamp = controller.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
                return
            }
            controller.lastActionTimestamp = currentTimestamp
        
            let initialDuration = controller.node.previewState?.composition.duration.seconds ?? 0.0
            let isFirstRecording = initialDuration.isZero
            controller.node.resumeCameraCapture()
            
            controller.node.dismissAllTooltips()
            controller.updateCameraState({ $0.updatedRecording(pressing ? .holding : .handsFree).updatedDuration(initialDuration) }, transition: .spring(duration: 0.4))
        
            controller.updatePreviewState({ _ in return nil }, transition: .spring(duration: 0.4))
            
            controller.isAwaitingFirstRecordedFrame = true
            self.startRecordingStartWatchdog(isResumedSegment: !controller.node.results.isEmpty)
            self.recordingSegmentId += 1
            let recordingSegmentId = self.recordingSegmentId
            controller.node.withReadyCamera(isFirstTime: !controller.node.cameraIsActive) { [weak self] in
                Queue.mainQueue().after(0.15) {
                    // A segment that ended before its preview was ready must not start a recorder in a later one.
                    guard let self, self.recordingSegmentId == recordingSegmentId, let controller = self.getController() else {
                        return
                    }
                    if case .none = controller.cameraState.recording {
                        return
                    }
                    self.recordingStartWatchdog?.recorderRequested(timestamp: CACurrentMediaTime())
                    self.resultDisposable.set((camera.startRecording()
                    |> deliverOnMainQueue).startStrict(next: { [weak self] recordingData in
                        let duration = initialDuration + recordingData.duration
                        self?.recordingSegmentDuration = recordingData.duration
                        if let self, let controller = self.getController() {
                            if recordingData.duration > 0.0 {
                                controller.isAwaitingFirstRecordedFrame = false
                            }
                            controller.updateCameraState({ $0.updatedDuration(duration) }, transition: .easeInOut(duration: 0.1))
                            if isFirstRecording {
                                controller.node.setupLiveUpload(filePath: recordingData.filePath)
                            }
                            let alkuGramSettings = AlkuGramSettingsStore.shared.current
                            let alkuGramLimit = alkuGramSettings.longRoundVideos ? alkuGramLongRoundVideoLimit : alkuGramRoundVideoMaxDuration(quality: alkuGramSettings.roundVideoQuality)
                            if duration > alkuGramLimit - 0.5 {
                                controller.onStop()
                            }
                        }
                    }, error: { [weak self] _ in
                        self?.stopRecordingStartWatchdog()
                        if let self, let controller = self.getController() {
                            controller.isAwaitingFirstRecordedFrame = false
                            controller.completion(nil, nil, nil, nil)
                        }
                    }))
                }
            }
            
            if initialDuration > 0.0 {
                controller.onResume()
            }
            
            if controller.cameraState.position == .front && controller.cameraState.flashMode == .on {
                self.updateScreenBrightness()
            }
        }
        
        func stopVideoRecording() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastActionTimestamp = controller.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
                return
            }
            controller.lastActionTimestamp = currentTimestamp
            
            self.stopRecordingStartWatchdog()
            if controller.isAwaitingFirstRecordedFrame {
                // The segment recorded nothing, and its recorder would deliver no result to wait for (#256). (Up to the
                // first duration report it may have written a few frames: under half a second, too short to send.)
                Logger.shared.log("VideoMessageCamera", "stopping a segment that recorded nothing")
                controller.isAwaitingFirstRecordedFrame = false
                self.resultDisposable.set(nil)
                camera.stopRecording().startStandalone().dispose()
                controller.updateCameraState({ $0.updatedRecording(.none) }, transition: .spring(duration: 0.4))
                controller.node.restoreRecordedSegments()
            } else {
                self.resultDisposable.set((camera.stopRecording()
                |> deliverOnMainQueue).startStrict(next: { [weak self] result in
                    if let self, let controller = self.getController(), case let .finished(mainResult, _, duration, _, _) = result {
                        self.completion.invoke(
                            .video(VideoMessageCameraScreen.CaptureResult.Video(
                                videoPath: mainResult.path,
                                dimensions: PixelDimensions(mainResult.dimensions),
                                duration: duration,
                                thumbnail: mainResult.thumbnail,
                                segment: controller.node.takeRecordedSegment(path: mainResult.path)
                            ))
                        )
                        controller.updateCameraState({ $0.updatedRecording(.none) }, transition: .spring(duration: 0.4))
                    }
                }))
            }
            
            if let initialBrightness = self.initialBrightness {
                self.initialBrightness = nil
                self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                self.animateBrightnessChange()
            }
        }
        
        func lockVideoRecording() {
            guard let controller = self.getController() else {
                return
            }
            controller.updateCameraState({ $0.updatedRecording(.handsFree) }, transition: .spring(duration: 0.4))
        }
        
        func cancelVideoRecording() {
            self.stopRecordingStartWatchdog()
            if let initialBrightness = self.initialBrightness {
                self.initialBrightness = nil
                self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                self.animateBrightnessChange()
            }
        }
        
        /// The recorders write nothing until the microphone delivers, so a silent microphone left the camera
        /// previewing with the timer at 0:00 for good (#256). See `VideoMessageRecordingStartWatchdog`.
        private func startRecordingStartWatchdog(isResumedSegment: Bool) {
            self.recordingStartWatchdogTimer?.invalidate()
            self.recordingSegmentDuration = 0.0
            self.recordingStartWatchdog = VideoMessageRecordingStartWatchdog(startTimestamp: CACurrentMediaTime(), isResumedSegment: isResumedSegment)
            
            let timer = SwiftSignalKit.Timer(timeout: 0.25, repeat: true, completion: { [weak self] in
                self?.checkRecordingStart()
            }, queue: Queue.mainQueue())
            self.recordingStartWatchdogTimer = timer
            timer.start()
        }
        
        private func stopRecordingStartWatchdog() {
            self.recordingStartWatchdogTimer?.invalidate()
            self.recordingStartWatchdogTimer = nil
            self.recordingStartWatchdog = nil
        }
        
        private func checkRecordingStart() {
            guard var watchdog = self.recordingStartWatchdog, let controller = self.getController() else {
                self.stopRecordingStartWatchdog()
                return
            }
            let timestamp = CACurrentMediaTime()
            let action = watchdog.update(timestamp: timestamp, duration: self.recordingSegmentDuration)
            self.recordingStartWatchdog = watchdog
            if watchdog.isFinished {
                self.stopRecordingStartWatchdog()
            }
            
            let elapsed = String(format: "%.2f", timestamp - watchdog.startTimestamp)
            let stage = watchdog.recorderRequestTimestamp.flatMap { String(format: "recorder requested %.2fs ago", timestamp - $0) } ?? "recorder not requested (no camera preview)"
            switch action {
            case .none:
                break
            case .reacquireAudioSession:
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): no microphone samples? reacquiring the audio session")
                controller.reacquireAudioSession()
            case .giveUp:
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): giving the recording up")
                controller.completion(nil, nil, nil, nil)
            case .stopWatching:
                // The chat's pause, as at the length limit: the segment ends without a result, back to the earlier ones.
                Logger.shared.log("VideoMessageCamera", "nothing recorded \(elapsed)s after the press, \(stage): back to the segments recorded before the pause")
                controller.onStop()
            }
        }
        
        func updateZoom(fraction: CGFloat) {
            guard let camera = self.getController()?.camera else {
                return
            }
            camera.setZoomLevel(fraction)
        }
    }
    
    func makeState() -> State {
        return State(context: self.context, present: self.present, startRecording: self.startRecording, stopRecording: self.stopRecording, cancelRecording: self.cancelRecording, completion: self.completion, getController: self.getController)
    }
    
    static var body: Body {
        let frontFlash = Child(Image.self)
        let flipButtonBackground = Child(GlassBackgroundComponent.self)
        let flipButton = Child(CameraButton.self)
        let flashButtonBackground = Child(GlassBackgroundComponent.self)
        let flashButton = Child(CameraButton.self)
        let shapePicker = Child(RoundVideoShapePickerComponent.self)
        let dualButtonBackground = Child(GlassBackgroundComponent.self)
        let dualButton = Child(CameraButton.self)
        
        let viewOnceButton = Child(PlainButtonComponent.self)
        let recordMoreButton = Child(PlainButtonComponent.self)
        
        let muteIcon = Child(ZStack<Empty>.self)
        
        let flashAction = ActionSlot<Void>()
                        
        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let state = context.state
            let availableSize = context.component.containerSize
            
            var sideInset: CGFloat = 8.0
            if component.safeInsets.bottom <= 32.0 && environment.inputHeight == 0.0 {
                sideInset += 18.0
            }
            
            state.cameraState = component.cameraState
            
            // AlkuGram: one row of larger buttons where there is room for it.
            let controlRow = component.controlRow
            let buttonSide = controlRow != nil ? VideoMessageCameraControlRow.buttonSide : 40.0
            let buttonSize = CGSize(width: buttonSide, height: buttonSide)
            
            var viewOnceOffset: CGFloat = controlRow.flatMap { availableSize.height - 8.0 - buttonSide * 0.5 - $0.viewOnceY } ?? 102.0
            
            var showViewOnce = false
            var showRecordMore = false
            if component.isPreviewing {
                showViewOnce = true
                if component.totalDuration < (AlkuGramSettingsStore.shared.current.longRoundVideos ? alkuGramLongRoundVideoLimit - 1.0 : 59.0) {
                    showRecordMore = true
                    viewOnceOffset = controlRow != nil ? 76.0 : 67.0
                } else {
                    viewOnceOffset = 14.0
                }
            } else if case .handsFree = component.cameraState.recording {
                showViewOnce = true
            }
            
            if let controller = component.getController() {
                if controller.scheduledLock {
                    showViewOnce = true
                }
                if !controller.viewOnceAvailable {
                    showViewOnce = false
                }
            }
            
            if state.didDisplayViewOnce {
                showViewOnce = true
            } else if showViewOnce {
                state.didDisplayViewOnce = true
            }
            
            if !component.isPreviewing {
                if case .on = component.cameraState.flashMode, case .front = component.cameraState.position {
                    let frontFlashPosition = CGPoint(x: component.previewFrame.midX, y: component.previewFrame.midY)
                    let frontFlashSize = CGSize(
                        width: max(abs(frontFlashPosition.x), abs(context.availableSize.width - frontFlashPosition.x)) * 2.0,
                        height: max(abs(frontFlashPosition.y), abs(context.availableSize.height - frontFlashPosition.y)) * 2.0
                    )
                    let frontFlash = frontFlash.update(
                        component: Image(image: state.image(.flashImage, theme: environment.theme), tintColor: component.cameraState.flashTint.color, contentMode: .scaleAspectFill),
                        availableSize: frontFlashSize,
                        transition: .easeInOut(duration: 0.2)
                    )
                    context.add(frontFlash
                        .position(frontFlashPosition)
                        .scale(1.5 - component.cameraState.flashTintSize * 0.5)
                        .appear(.default(alpha: true))
                        .disappear(ComponentTransition.Disappear({ view, transition, completion in
                            view.superview?.sendSubviewToBack(view)
                            transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                                completion()
                            })
                        }))
                    )
                }
                
                let flipButtonBackground = flipButtonBackground.update(
                    component: GlassBackgroundComponent(
                        size: buttonSize,
                        cornerRadius: buttonSide * 0.5,
                        isDark: environment.theme.overallDarkAppearance,
                        tintColor: .init(kind: .panel)
                    ),
                    availableSize: buttonSize,
                    transition: .immediate
                )
                
                let flipButton = flipButton.update(
                    component: CameraButton(
                        content: AnyComponentWithIdentity(
                            id: "flip",
                            component: AnyComponent(
                                Image(
                                    image: state.image(controlRow != nil ? .flipArrows : .flip, theme: environment.theme),
                                    tintColor: environment.theme.chat.inputPanel.panelControlColor,
                                    size: controlRow != nil ? CGSize(width: 44.0, height: 44.0) : CGSize(width: 30.0, height: 30.0)
                                )
                            )
                        ),
                        minSize: buttonSize,
                        isExclusive: false,
                        action: { [weak state] in
                            if let state {
                                state.togglePosition()
                            }
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                
                // iPhone Duo's unfolded screen is regular-width too, but it is a phone with a flash.
                var showFlash = !environment.metrics.isTablet
                if case .iPhoneDuo = environment.deviceMetrics {
                    showFlash = true
                }
                
                // On iPhone Duo's unfolded landscape, beside the chat list, the buttons keep to the chat's pane.
                let leadingControlsWidth = sideInset + flipButton.size.width + (showFlash ? 11.0 + 40.0 : 0.0) + roundVideoEffectControlsWidth(component.effects)
                let leadingInset = videoMessageCameraLeadingControlInset(deviceMetrics: environment.deviceMetrics, isRegularWidth: environment.metrics.isTablet, chatPaneMinX: component.chatPaneMinX, minY: availableSize.height - 8.0 - flipButton.size.height, maxY: availableSize.height - 8.0, containerWidth: availableSize.width, containerHeight: component.layoutHeight, safeInsets: component.safeInsets, reservedCorners: environment.reservedCorners, previewFrame: component.previewFrame, controlsWidth: leadingControlsWidth)
                var flipFrame = videoMessageCameraLeadingControlFrames(containerHeight: availableSize.height, leadingInset: leadingInset, sideInset: sideInset, flipSize: flipButton.size, flashSize: flipButton.size).flip
                if let controlRow {
                    flipFrame = CGRect(origin: CGPoint(x: controlRow.flip.x - buttonSide * 0.5, y: controlRow.flip.y - buttonSide * 0.5), size: buttonSize)
                }
                
                context.add(flipButtonBackground
                    .position(flipFrame.center)
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
                context.add(flipButton
                    .position(flipFrame.center)
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
                
                let flashContentComponent: AnyComponentWithIdentity<Empty>
                if "".isEmpty {
                    let flashIconName: String
                    switch component.cameraState.flashMode {
                    case .off:
                        flashIconName = "roundFlash_off"
                    case .on:
                        flashIconName = "roundFlash_on"
                    default:
                        flashIconName = "roundFlash_off"
                    }
                    
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "animatedIcon",
                        component: AnyComponent(
                            LottieComponent(
                                content: LottieComponent.AppBundleContent(name: flashIconName),
                                color: environment.theme.chat.inputPanel.panelControlColor,
                                startingPosition: !component.cameraState.flashModeDidChange ? .end : .begin,
                                size: controlRow != nil ? CGSize(width: 37.0, height: 37.0) : buttonSize,
                                loop: false,
                                playOnce: flashAction
                            )
                        )
                    )
                } else {
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "staticIcon",
                        component: AnyComponent(
                            Image(
                                image: state.image(.flash, theme: environment.theme),
                                tintColor: environment.theme.chat.inputPanel.panelControlColor,
                                size: CGSize(width: 30.0, height: 30.0)
                            )
                        )
                    )
                }
                
                if showFlash {
                    let flashButton = flashButton.update(
                        component: CameraButton(
                            content: flashContentComponent,
                            minSize: buttonSize,
                            isExclusive: false,
                            action: { [weak state] in
                                if let state {
                                    state.toggleFlashMode()
                                    Queue.mainQueue().justDispatch {
                                        flashAction.invoke(Void())
                                    }
                                }
                            }
                        ),
                        availableSize: availableSize,
                        transition: context.transition
                    )
                    
                    let flashButtonBackground = flashButtonBackground.update(
                        component: GlassBackgroundComponent(
                            size: buttonSize,
                            cornerRadius: buttonSide * 0.5,
                            isDark: environment.theme.overallDarkAppearance,
                            tintColor: .init(kind: .panel)
                        ),
                        availableSize: buttonSize,
                        transition: .immediate
                    )
                    
                    var flashFrame = videoMessageCameraLeadingControlFrames(containerHeight: availableSize.height, leadingInset: leadingInset, sideInset: sideInset, flipSize: flipButton.size, flashSize: flashButton.size).flash
                    if let controlRow {
                        flashFrame = CGRect(origin: CGPoint(x: controlRow.flash.x - buttonSide * 0.5, y: controlRow.flash.y - buttonSide * 0.5), size: buttonSize)
                    }
                    
                    context.add(flashButtonBackground
                        .position(flashFrame.center)
                        .appear(.default(scale: true, alpha: true))
                        .disappear(.default(scale: true, alpha: true))
                    )
                    
                    context.add(flashButton
                        .position(flashFrame.center)
                        .appear(.default(scale: true, alpha: true))
                        .disappear(.default(scale: true, alpha: true))
                    )
                }
                
                // AlkuGram: a shape for the round video and the second camera.
                if component.effects.isAvailable {
                    let spacing = roundVideoEffectButtonSpacing
                    let effects = component.effects
                    let updateEffects = component.updateEffects
                    let effectsMinX = flipFrame.maxX + (showFlash ? spacing + 40.0 : 0.0) + spacing
                    
                    let shapePicker = shapePicker.update(
                        component: RoundVideoShapePickerComponent(
                            theme: environment.theme,
                            side: buttonSide,
                            shape: effects.shape,
                            isOpen: effects.isShapePickerOpen,
                            action: { shape in
                                updateEffects { effects in
                                    if let shape, shape != effects.shape {
                                        effects.shape = shape
                                    } else {
                                        effects.isShapePickerOpen = !effects.isShapePickerOpen
                                    }
                                }
                            }
                        ),
                        availableSize: availableSize,
                        transition: context.transition
                    )
                    context.add(shapePicker
                        .position(controlRow?.shape.center ?? CGPoint(x: effectsMinX + shapePicker.size.width * 0.5, y: flipFrame.midY))
                        .appear(.default(scale: true, alpha: true))
                        .disappear(.default(scale: true, alpha: true))
                    )
                    
                    if effects.hasSecondCamera && (controlRow != nil || !effects.isShapePickerOpen) {
                        let itemCheckColors = environment.theme.list.itemCheckColors
                        let dualButtonBackground = dualButtonBackground.update(
                            component: GlassBackgroundComponent(
                                size: buttonSize,
                                cornerRadius: buttonSide * 0.5,
                                isDark: environment.theme.overallDarkAppearance,
                                tintColor: effects.isDual ? .init(kind: .custom(style: .default, color: itemCheckColors.fillColor)) : .init(kind: .panel)
                            ),
                            availableSize: buttonSize,
                            transition: context.transition
                        )
                        let dualButton = dualButton.update(
                            component: CameraButton(
                                content: AnyComponentWithIdentity(
                                    id: "dual",
                                    component: AnyComponent(
                                        RoundVideoDualIconComponent(
                                            color: effects.isDual ? itemCheckColors.foregroundColor : environment.theme.chat.inputPanel.panelControlColor,
                                            shape: effects.shape,
                                            side: buttonSide
                                        )
                                    )
                                ),
                                minSize: buttonSize,
                                isExclusive: false,
                                action: {
                                    updateEffects { $0.isDual = !$0.isDual }
                                },
                                accessibility: ComponentAccessibility(label: alkuL("Вторая камера", "Second camera"), traits: effects.isDual ? .selected : [])
                            ),
                            availableSize: availableSize,
                            transition: context.transition
                        )
                        let dualCenter = controlRow?.dual ?? CGPoint(x: effectsMinX + 40.0 + spacing + 20.0, y: flipFrame.midY)
                        context.add(dualButtonBackground
                            .position(dualCenter)
                            .appear(.default(scale: true, alpha: true))
                            .disappear(.default(scale: true, alpha: true))
                        )
                        context.add(dualButton
                            .position(dualCenter)
                            .appear(.default(scale: true, alpha: true))
                            .disappear(.default(scale: true, alpha: true))
                        )
                    }
                }
            }
            
            // The view-once and record-more buttons share one column, which keeps clear of a corner
            // block that reaches either of them.
            let trailingButtonSize: CGFloat = buttonSide
            var trailingColumnRows: (minY: CGFloat, maxY: CGFloat)?
            if showViewOnce {
                trailingColumnRows = (availableSize.height - 8.0 - viewOnceOffset - trailingButtonSize, availableSize.height - 8.0 - viewOnceOffset)
            }
            if showRecordMore {
                let recordMoreRows: (minY: CGFloat, maxY: CGFloat) = (availableSize.height - 22.0 - trailingButtonSize, availableSize.height - 22.0)
                trailingColumnRows = trailingColumnRows.map { (min($0.minY, recordMoreRows.minY), max($0.maxY, recordMoreRows.maxY)) } ?? recordMoreRows
            }
            let trailingColumnInset = trailingColumnRows.map { videoMessageCameraTrailingControlInset(minY: $0.minY, maxY: $0.maxY, containerHeight: component.layoutHeight, safeInsets: component.safeInsets, reservedCorners: environment.reservedCorners) } ?? 0.0
            
            if showViewOnce {
                let viewOnceButton = viewOnceButton.update(
                    component: PlainButtonComponent(
                        content: AnyComponent(
                            ZStack([
                                AnyComponentWithIdentity(
                                    id: "background",
                                    component: AnyComponent(
                                        GlassBackgroundComponent(
                                            size: buttonSize,
                                            cornerRadius: buttonSide * 0.5,
                                            isDark: environment.theme.overallDarkAppearance,
                                            tintColor: .init(kind: .panel)
                                        )
                                    )
                                ),
                                AnyComponentWithIdentity(
                                    id: "icon",
                                    component: AnyComponent(
                                        BundleIconComponent(
                                            name: component.cameraState.isViewOnceEnabled ? "Media Gallery/ViewOnceEnabled" : "Media Gallery/ViewOnce",
                                            tintColor: environment.theme.chat.inputPanel.panelControlColor
                                        )
                                    )
                                )
                            ])
                        ),
                        effectAlignment: .center,
                        action: { [weak state] in
                            if let state {
                                state.toggleViewOnce()
                            }
                        },
                        animateAlpha: false,
                        tag: viewOnceButtonTag
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(viewOnceButton
                    .position(CGPoint(x: availableSize.width - trailingColumnInset - viewOnceButton.size.width / 2.0 - sideInset, y: availableSize.height - viewOnceButton.size.height / 2.0 - 8.0 - viewOnceOffset))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            if showRecordMore {
                let recordMoreButton = recordMoreButton.update(
                    component: PlainButtonComponent(
                        content: AnyComponent(
                            ZStack([
                                AnyComponentWithIdentity(
                                    id: "background",
                                    component: AnyComponent(GlassBackgroundComponent(
                                        size: buttonSize,
                                        cornerRadius: buttonSide * 0.5,
                                        isDark: environment.theme.overallDarkAppearance,
                                        tintColor: .init(kind: .panel)
                                    ))
                                ),
                                AnyComponentWithIdentity(
                                    id: "icon",
                                    component: AnyComponent(
                                        BundleIconComponent(
                                            name: "Chat/Input/Text/IconVideo",
                                            tintColor: environment.theme.chat.inputPanel.panelControlColor
                                        )
                                    )
                                )
                            ])
                        ),
                        effectAlignment: .center,
                        action: { [weak state] in
                            state?.startVideoRecording(pressing: false)
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(recordMoreButton
                    .position(CGPoint(x: availableSize.width - trailingColumnInset - recordMoreButton.size.width / 2.0 - sideInset, y: availableSize.height - recordMoreButton.size.height / 2.0 - 22.0))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            if component.isPreviewing && component.isMuted {
                let muteIcon = muteIcon.update(
                    component: ZStack([
                        AnyComponentWithIdentity(
                            id: "background",
                            component: AnyComponent(
                                RoundedRectangle(color: UIColor(rgb: 0x000000, alpha: 0.3), cornerRadius: 24.0)
                            )
                        ),
                        AnyComponentWithIdentity(
                            id: "icon",
                            component: AnyComponent(
                                BundleIconComponent(
                                    name: "Chat/Message/InstantVideoMute",
                                    tintColor: .white
                                )
                            )
                        )
                    ]),
                    availableSize: CGSize(width: 24.0, height: 24.0),
                    transition: context.transition
                )
                // AlkuGram: the other shapes end above the circle's lowest point.
                let shapeInset = component.hasShape ? floor(component.previewFrame.height * 0.07) : 0.0
                context.add(muteIcon
                    .position(CGPoint(x: component.previewFrame.midX, y: component.previewFrame.maxY - 24.0 - shapeInset))
                    .appear(.default(scale: true, alpha: true))
                    .disappear(.default(scale: true, alpha: true))
                )
            }
            
            return context.availableSize
        }
    }
}

public class VideoMessageCameraScreen: ViewController {
    public enum CaptureResult {
        public struct Video {
            public let videoPath: String
            public let dimensions: PixelDimensions
            public let duration: Double
            public let thumbnail: UIImage
            /// AlkuGram: with the changes of its look, when the screen offers any.
            let segment: RoundVideoRecordingSegment?
        }
        
        case video(Video)
    }
    
    fileprivate final class Node: ViewControllerTracingNode, ASGestureRecognizerDelegate {
        private weak var controller: VideoMessageCameraScreen?
        private let context: AccountContext
        private let cameraImpl: CameraImpl
        fileprivate var camera: CameraProtocol?
        private var pinchStartTimestamp: Double?
        private let updateState: ActionSlot<CameraState>
        
        fileprivate var liveUploadInterface: LegacyLiveUploadInterface?
        private var currentLiveUploadPath: String?
        fileprivate var currentLiveUploadData: LegacyLiveUploadInterfaceResult?
                
        fileprivate let backgroundView: UIVisualEffectView
        fileprivate let containerView: UIView
        fileprivate let componentHost: ComponentView<ViewControllerComponentContainer.Environment>
        fileprivate let previewContainerView: UIView
        fileprivate let previewContainerContentView: UIView
        private var previewSnapshotView: UIView?
        private var previewBlurView: BlurView
        
        fileprivate var mainPreviewView: CameraSimplePreviewView
        fileprivate var additionalPreviewView: CameraSimplePreviewView
        private let loadingView: LoadingEffectView
        
        /// AlkuGram: the cameras' pictures, shaped, with the ring. Beside it lies what covers it for a while, cut to the
        /// same shape; the other camera's window reaches past the shape, so nothing cuts the two together.
        private let stageView: RoundVideoLiveStageView
        private let coverView = UIView()
        private let coverMaskLayer = SimpleShapeLayer()
        /// nil where a look of its own is not offered: the camera then records as ever.
        fileprivate let displaySource: RoundVideoDisplaySource?
        private var effects: RoundVideoEffectsState
        private var shapePickerTimer: SwiftSignalKit.Timer?
        private var resultPlayback: RoundVideoResultPlayback?
        fileprivate var flipCamera: () -> Void = {}
        
        private var resultPreviewView: ResultPreviewView?
        
        private var cameraStateDisposable: Disposable?
                
        private let idleTimerExtensionDisposable = MetaDisposable()
        
        fileprivate var cameraIsActive = true {
            didSet {
                if self.cameraIsActive {
                    self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
                } else {
                    self.idleTimerExtensionDisposable.set(nil)
                }
            }
        }
        
        private var presentationData: PresentationData
        private var validLayout: ContainerViewLayout?
        
        fileprivate var didAppear: () -> Void = {}
        
        fileprivate let startRecording = ActionSlot<Void>()
        fileprivate let stopRecording = ActionSlot<Void>()
        fileprivate let cancelRecording = ActionSlot<Void>()
        private let completion = ActionSlot<VideoMessageCameraScreen.CaptureResult>()
                
        var cameraState: CameraState {
            didSet {
                if self.cameraState.isViewOnceEnabled != oldValue.isViewOnceEnabled {
                    if self.cameraState.isViewOnceEnabled {
                        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                        self.displayViewOnceTooltip(text: presentationData.strings.Chat_PlayVideoMessageOnceTooltip, hasIcon: true)
                        
                        let _ = ApplicationSpecificNotice.incrementVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager, count: 3).startStandalone()
                    } else {
                        self.dismissAllTooltips()
                    }
                }
            }
        }
        var previewState: PreviewState? {
            didSet {
                self.previewStatePromise.set(.single(self.previewState))
                self.resultPreviewView?.isMuted = self.previewState?.isMuted ?? true
            }
        }
        var previewStatePromise = Promise<PreviewState?>()
        
        var transitioningToPreview = false
        
        /// Back to the base zoom after a pinch: 0.5x on the back camera, 1x on the front.
        private func alkuGramRampZoomToBase() {
            if let camera = self.camera as? AlkuGramZoomableCamera {
                camera.rampZoomToNeutral(rate: 8.0)
            } else {
                self.camera?.rampZoom(1.0, rate: 8.0)
            }
        }

        init(controller: VideoMessageCameraScreen) {
            self.controller = controller
            self.context = controller.context
            
            // AlkuGram: round videos keep the legacy camera — it carries AlkuGram's quality, resolution,
            // start-with-back-camera and 0.5x zoom; 13.0's new pipeline records noticeably worse here.
            self.cameraImpl = LegacyCameraImpl.shared
            self.updateState = ActionSlot<CameraState>()
            
            self.presentationData = controller.updatedPresentationData?.initial ?? self.context.sharedContext.currentPresentationData.with { $0 }
            
            self.backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: self.presentationData.theme.overallDarkAppearance ? .dark : .light))
            
            self.containerView = UIView()
            
            self.componentHost = ComponentView<ViewControllerComponentContainer.Environment>()
            
            self.previewContainerView = UIView()
            
            self.previewContainerContentView = UIView()
            self.coverView.clipsToBounds = true
            self.coverView.isUserInteractionEnabled = false
            self.coverMaskLayer.fillColor = UIColor.black.cgColor
            self.previewContainerView.addSubview(self.previewContainerContentView)
                        
            let isDualCameraEnabled = cameraImpl.isDualCameraSupported(forRoundVideo: true)
            // AlkuGram: optionally start with the back camera.
            let isFrontPosition = !AlkuGramSettingsStore.shared.current.roundVideoStartBack
            
            self.mainPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: true, roundVideo: true)
            self.additionalPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: false, roundVideo: true)
            
            self.effects = RoundVideoEffectsState(
                isAvailable: controller.effectsAvailable,
                hasSecondCamera: isDualCameraEnabled,
                shape: controller.effectsAvailable ? RoundVideoLastShape.value : .circle,
                isDual: false,
                isShapePickerOpen: false
            )
            self.stageView = RoundVideoLiveStageView(look: RoundVideoLiveLook(shape: self.effects.shape, isFrontMain: isFrontPosition, hasBothCameras: isDualCameraEnabled, corner: RoundVideoLiveLook.Corner(isLeft: false, isBottom: false)))
            self.displaySource = controller.effectsAvailable ? RoundVideoDisplaySource() : nil
            
            self.loadingView = LoadingEffectView(effectAlpha: 0.1, borderAlpha: 0.25, duration: 1.0)
            
            self.previewBlurView = BlurView()
            self.previewBlurView.isUserInteractionEnabled = false
            
            if isDualCameraEnabled {
                self.mainPreviewView.resetPlaceholder(front: false)
                self.additionalPreviewView.resetPlaceholder(front: true)
            } else {
                self.mainPreviewView.resetPlaceholder(front: isFrontPosition)
            }
            
            self.cameraState = CameraState(
                position: isFrontPosition ? .front : .back,
                flashMode: .off,
                flashModeDidChange: false,
                flashTint: .white,
                flashTintSize: 1.0,
                recording: .none,
                duration: 0.0,
                isDualCameraEnabled: isDualCameraEnabled,
                isViewOnceEnabled: false
            )
            
            self.previewState = nil
            
            super.init()
            
            self.backgroundColor = .clear
            
            self.view.addSubview(self.containerView)
            
            self.containerView.addSubview(self.previewContainerView)

            self.previewContainerContentView.addSubview(self.stageView)
            self.stageView.mainContentView.addSubview(self.mainPreviewView)
            if isDualCameraEnabled {
                self.stageView.additionalContentView.addSubview(self.additionalPreviewView)
            }
            self.previewContainerContentView.addSubview(self.coverView)
            self.coverView.addSubview(self.previewBlurView)
            self.coverView.addSubview(self.loadingView)
            
            self.stageView.lookUpdated = { [weak self] look in
                self?.updateDisplaySource(look: look)
            }
            self.stageView.shapeUpdated = { [weak self] shape in
                self?.updateCoverShape(shape)
            }
            self.stageView.windowTapped = { [weak self] in
                self?.flipCamera()
            }
            self.updateDisplaySource(look: self.stageView.look)
            
            self.completion.connect { [weak self] result in
                if let self {
                    self.addCaptureResult(result)
                }
            }
            if isDualCameraEnabled {
                self.mainPreviewView.removePlaceholder(delay: 0.0)
            }
            self.withReadyCamera(isFirstTime: true, { [weak self] in
                guard let self else {
                    return
                }
                if !isDualCameraEnabled {
                    self.mainPreviewView.removePlaceholder(delay: 0.0)
                }
                self.loadingView.alpha = 0.0
                self.additionalPreviewView.removePlaceholder(delay: 0.0)
            })
                        
            self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
        }
        
        deinit {
            self.cameraStateDisposable?.dispose()
            self.shapePickerTimer?.invalidate()
            self.idleTimerExtensionDisposable.dispose()
            self.backgroundView.removeFromSuperview()
        }
        
        func withReadyCamera(isFirstTime: Bool = false, _ f: @escaping () -> Void) {
            let previewReady: Signal<Bool, NoError>
            if #available(iOS 13.0, *) {
                previewReady = self.cameraState.isDualCameraEnabled ? self.additionalPreviewView.isPreviewing : self.mainPreviewView.isPreviewing |> delay(0.3, queue: Queue.mainQueue())
            } else {
                previewReady = .single(true) |> delay(0.35, queue: Queue.mainQueue())
            }
            
            let _ = (previewReady
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { _ in
                f()
            })
        }
        
        func setupLiveUpload(filePath: String) {
            guard let controller = self.controller, controller.allowLiveUpload, self.liveUploadInterface == nil else {
                return
            }
            let liveUploadInterface = LegacyLiveUploadInterface(context: self.context)
            Queue.mainQueue().after(1.5, {
                liveUploadInterface.setup(withFileURL: URL(fileURLWithPath: filePath))
            })
            self.liveUploadInterface = liveUploadInterface
        }
        
        override func didLoad() {
            super.didLoad()
            
            self.view.disablesInteractiveModalDismiss = true
            self.view.disablesInteractiveKeyboardGestureRecognizer = true
            
            let pinchGestureRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.handlePinch(_:)))
            self.view.addGestureRecognizer(pinchGestureRecognizer)
        }
                
        fileprivate func setupCamera() {
            guard self.camera == nil else {
                return
            }
            
            let camera = self.cameraImpl.makeCamera(
                configuration: Camera.Configuration(
                    preset: .hd1920x1080,
                    position: self.cameraState.position,
                    isDualEnabled: self.cameraState.isDualCameraEnabled,
                    audio: true,
                    photo: false,
                    metadata: false,
                    isRoundVideo: true
                ),
                previewView: self.mainPreviewView,
                secondaryPreviewView: self.additionalPreviewView
            )
            (camera as? RoundVideoDisplayCamera)?.setRoundVideoDisplaySource(self.displaySource)
            
            self.cameraStateDisposable = combineLatest(
                queue: Queue.mainQueue(),
                camera.flashMode,
                camera.position
            ).startStrict(next: { [weak self] flashMode, position in
                guard let self else {
                    return
                }
                self.cameraState = self.cameraState.updatedPosition(position).updatedFlashMode(flashMode)
                self.stageView.setFrontMain(position == .front)
                
                if !self.cameraState.isDualCameraEnabled {
                    self.animatePositionChange()
                }
                
                self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
            })
            
            camera.focus(at: CGPoint(x: 0.5, y: 0.5), autoFocus: true)
            camera.startCapture()
            
            self.camera = camera
            
            Queue.mainQueue().justDispatch {
                self.startRecording.invoke(Void())
            }
        }
        
        @objc private func handlePinch(_ gestureRecognizer: UIPinchGestureRecognizer) {
            switch gestureRecognizer.state {
            case .began:
                self.pinchStartTimestamp = CACurrentMediaTime()
            case .changed:
                guard let camera = self.camera else {
                    return
                }
                let scale = gestureRecognizer.scale
                camera.setZoomDelta(scale)
                gestureRecognizer.scale = 1.0
            case .ended:
                let pinchStartTimestamp = self.pinchStartTimestamp
                self.pinchStartTimestamp = nil
                if let pinchStartTimestamp, CACurrentMediaTime() - pinchStartTimestamp <= 0.5 {
                    return
                }
                self.alkuGramRampZoomToBase()
            case .cancelled:
                self.pinchStartTimestamp = nil
                self.alkuGramRampZoomToBase()
            case .failed:
                self.pinchStartTimestamp = nil
            default:
                break
            }
        }
                
        private var animatingIn = false
        func animateIn() {
            self.animatingIn = true
            
            self.backgroundView.alpha = 0.0
            UIView.animate(withDuration: 0.4, animations: {
                self.backgroundView.alpha = 1.0
            })
            
            let targetPosition = self.previewContainerView.center
            self.previewContainerView.center = CGPoint(x: targetPosition.x, y: self.frame.height + self.previewContainerView.frame.height / 2.0)
            
            UIView.animate(withDuration: 0.5, delay: 0.0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0.2, animations: {
                self.previewContainerView.center = targetPosition
            }, completion: { [weak self] _ in
                self?.animatingIn = false
            })
            
            if let view = self.componentHost.view {
                view.layer.animateAlpha(from: 0.1, to: 1.0, duration: 0.25)
            }
        }

        func animateOut(completion: @escaping () -> Void) {
            self.camera?.stopCapture(invalidate: true)
                                    
            UIView.animate(withDuration: 0.25, animations: {
                self.backgroundView.alpha = 0.0
            }, completion: { [weak self] _ in
                self?.backgroundView.removeFromSuperview()
                completion()
            })
            
            self.componentHost.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
            self.previewContainerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
        }
        
        private func animatePositionChange() {
            if let snapshotView = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                self.stageView.mainContentView.addSubview(snapshotView)
                self.previewSnapshotView = snapshotView
                
                let action = { [weak self] in
                    guard let self else {
                        return
                    }
                    UIView.animate(withDuration: 0.2, animations: {
                        self.previewSnapshotView?.alpha = 0.0
                    }, completion: { [weak self] _ in
                        self?.previewSnapshotView?.removeFromSuperview()
                        self?.previewSnapshotView = nil
                    })
                }
                
                Queue.mainQueue().after(1.0) {
                    action()
                }
                
                self.requestUpdateLayout(transition: .immediate)
            }
        }
        
        func pauseCameraCapture() {
            self.mainPreviewView.isEnabled = false
            self.additionalPreviewView.isEnabled = false
            self.camera?.stopCapture()
            
            self.cameraIsActive = false
            self.requestUpdateLayout(transition: .immediate)
        }
        
        func resumeCameraCapture() {
            if !self.mainPreviewView.isEnabled {
                if let snapshotView = self.resultPreviewView?.snapshotView(afterScreenUpdates: false) {
                    self.coverView.insertSubview(snapshotView, belowSubview: self.previewBlurView)
                    self.previewSnapshotView = snapshotView
                }
                self.mainPreviewView.isEnabled = true
                self.additionalPreviewView.isEnabled = true
                self.camera?.startCapture()
                
                UIView.animate(withDuration: 0.25, animations: {
                    self.loadingView.alpha = 1.0
                    self.previewBlurView.effect = UIBlurEffect(style: .dark)
                })
                
                let action = { [weak self] in
                    guard let self else {
                        return
                    }
                    UIView.animate(withDuration: 0.4, animations: {
                        self.previewBlurView.effect = nil
                        self.loadingView.alpha = 0.0
                        self.previewSnapshotView?.alpha = 0.0
                    }, completion: { [weak self] _ in
                        self?.previewSnapshotView?.removeFromSuperview()
                        self?.previewSnapshotView = nil
                    })
                }
                let _ = (self.mainPreviewView.isPreviewing
                |> filter { $0 }
                |> take(1)).startStandalone(next: { _ in
                    action()
                })
                
                self.cameraIsActive = true
                self.requestUpdateLayout(transition: .immediate)
            }
        }
        
        // MARK: AlkuGram: shapes and the second camera
        
        private func updateEffects(_ f: (inout RoundVideoEffectsState) -> Void) {
            let previous = self.effects
            f(&self.effects)
            if self.effects == previous {
                return
            }
            if self.effects.shape != previous.shape {
                RoundVideoLastShape.value = self.effects.shape
                self.stageView.setShape(self.effects.shape)
            }
            if self.effects.isDual != previous.isDual {
                self.stageView.setDual(self.effects.isDual)
            }
            self.controller?.hapticFeedback.impact(.light)
            
            // The capsule closes by itself: soon after a choice, a little later without one.
            self.shapePickerTimer?.invalidate()
            self.shapePickerTimer = nil
            if self.effects.isShapePickerOpen {
                let timer = SwiftSignalKit.Timer(timeout: self.effects.shape != previous.shape ? 2.8 : 4.0, repeat: false, completion: { [weak self] in
                    guard let self, self.effects.isShapePickerOpen else {
                        return
                    }
                    self.effects.isShapePickerOpen = false
                    self.requestUpdateLayout(transition: .spring(duration: 0.4))
                }, queue: Queue.mainQueue())
                self.shapePickerTimer = timer
                timer.start()
            }
            self.requestUpdateLayout(transition: .spring(duration: 0.4))
        }
        
        private func updateDisplaySource(look: RoundVideoLiveLook) {
            self.displaySource?.input = RoundVideoDisplayInput(
                shape: look.shape,
                isDual: look.isDual,
                corner: RoundVideoCorner(isLeft: look.corner.isLeft, isBottom: look.corner.isBottom),
                drag: look.drag
            )
        }
        
        private func updateCoverShape(_ shape: RoundVideoShapeWeights) {
            let side = self.coverView.bounds.width
            if side <= 0.0 {
                return
            }
            let path: CGPath
            if shape.singleShape == .circle {
                self.coverView.layer.mask = nil
                self.coverView.layer.cornerRadius = side * 0.5
                path = UIBezierPath(ovalIn: CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))).cgPath
            } else {
                path = RoundVideoShapes.path(radii: RoundVideoShapes.radii(weights: shape), center: CGPoint(x: side * 0.5, y: side * 0.5), side: side)
                self.coverMaskLayer.path = path
                self.coverView.layer.mask = self.coverMaskLayer
                self.coverView.layer.cornerRadius = 0.0
            }
            self.loadingView.borderMaskLayer.path = path
        }
        
        fileprivate func takeRecordedSegment(path: String) -> RoundVideoRecordingSegment? {
            guard let recording = self.displaySource?.takeRecording(path: path) else {
                return nil
            }
            return RoundVideoRecordingSegment(path: path, duration: RoundVideoRecordingSegment.duration(path: path, packed: recording.packed), packed: recording.packed, changes: recording.changes)
        }
        
        /// The recorded segments for the result preview, played as they will be seen.
        private func resultComposition() -> AVComposition {
            self.resultPlayback = RoundVideoRecordedDisplay(results: self.results)?.makePlayback()
            return self.resultPlayback?.composition ?? composition(with: self.results)
        }
        
        fileprivate var results: [VideoMessageCameraScreen.CaptureResult] = []
        fileprivate var resultsPipe = ValuePipe<VideoMessageCameraScreen.CaptureResult>()
        
        func addCaptureResult(_ result: VideoMessageCameraScreen.CaptureResult) {
            guard let controller = self.controller else {
                return
            }
            
            if self.results.isEmpty {
                if let liveUploadData = self.liveUploadInterface?.fileUpdated(true) as? LegacyLiveUploadInterfaceResult {
                    self.currentLiveUploadData = liveUploadData
                }
            } else {
                self.currentLiveUploadData = nil
            }
            
            let _ = ApplicationSpecificNotice.incrementVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager, count: 3).startStandalone()
            
            self.pauseCameraCapture()
            
            self.results.append(result)
            self.resultsPipe.putNext(result)
            
            self.transitioningToPreview = false
            
            if !controller.isSendingImmediately {
                let composition = self.resultComposition()
                controller.updatePreviewState({ _ in
                    return PreviewState(composition: composition, trimRange: nil, isMuted: true)
                }, transition: .spring(duration: 0.4))
            }
        }
        
        /// A segment that recorded nothing ends without a result (#256): the screen goes back to the segments recorded
        /// before it, and a send or the chat's pause takes those. With none it closes, as a recording too short to send does.
        func restoreRecordedSegments() {
            guard let controller = self.controller else {
                return
            }
            controller.waitingForNextResult = false
            self.transitioningToPreview = false
            if self.results.isEmpty {
                controller.completion(nil, nil, nil, nil)
                return
            }
            
            self.pauseCameraCapture()
            if !controller.isSendingImmediately {
                let composition = self.resultComposition()
                controller.updatePreviewState({ _ in
                    return PreviewState(composition: composition, trimRange: nil, isMuted: true)
                }, transition: .spring(duration: 0.4))
            }
        }
        
        private func debugSaveResult(path: String) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
                return
            }
            let id = Int64.random(in: Int64.min ... Int64.max)
            let fileResource = LocalFileReferenceMediaResource(localFilePath: path, randomId: id)
            
            let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: fileResource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: Int64(data.count), attributes: [.FileName(fileName: "video.mp4")], alternativeRepresentations: [])
            let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

            let _ = enqueueMessages(account: self.context.engine.account, peerId: self.context.engine.account.peerId, messages: [message]).startStandalone()
        }
        
        /// Whether `view` is a control the component host put on screen (the record-more, view-once,
        /// flip and flash buttons are all `UIButton`s; the mute badge and the front-flash image are not).
        private func isComponentControl(_ view: UIView?) -> Bool {
            guard let view, let componentView = self.componentHost.view, view.isDescendant(of: componentView) else {
                return false
            }
            if view is UIControl {
                return true
            }
            if let gestureRecognizers = view.gestureRecognizers, !gestureRecognizers.isEmpty {
                return true
            }
            return false
        }
        
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let result = super.hitTest(point, with: event)
            
            // The preview is claimed by its *bounding square*, while only the inscribed circle is
            // visible - `previewContainerContentView` clips to a corner radius. The component host is a
            // full-screen sibling above `previewContainerView`, and when the keyboard is up the container
            // is only as tall as the input panel's top edge, so on a small screen the controls pinned to
            // its bottom edge sit inside that square's bottom corners while remaining outside the circle.
            // `super.hitTest` has already resolved which of the two the touch really landed on, so only
            // fall back to the preview when it did not land on a control. Over the input panel's rows the
            // square's corners cover the panel's trash and send, so there only the circle is the preview's.
            var passesToInputPanel = false
            if let controller = self.controller, let layout = self.validLayout {
                let insets = layout.insets(options: .input)
                passesToInputPanel = videoMessageCameraPassesTouchToInputPanel(y: point.y, layoutHeight: layout.size.height, bottomInset: max(insets.bottom, layout.additionalInsets.bottom), inputPanelFrame: controller.inputPanelFrame.0, hasInputNode: controller.inputPanelFrame.1)
            }
            
            if let resultPreviewView = self.resultPreviewView, !self.isComponentControl(result) {
                if videoMessageCameraPreviewClaimsTouch(point: self.view.convert(point, to: resultPreviewView), bounds: resultPreviewView.bounds, overInputPanel: passesToInputPanel) {
                    return resultPreviewView
                }
            }
            
            if self.resultPreviewView == nil, !passesToInputPanel, !self.isComponentControl(result), self.stageView.windowContains(self.view.convert(point, to: self.stageView)) {
                return self.stageView
            }
            
            if passesToInputPanel, let layout = self.validLayout {
                if layout.metrics.isTablet {
                    if point.x < layout.size.width * 0.33 {
                        return result
                    }
                }
                return nil
            }
            
            return result
        }
        
        fileprivate func maybePresentTooltips() {
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            let _ = (ApplicationSpecificNotice.getVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).startStandalone(next: { [weak self] pauseCounter in
                guard let self else {
                    return
                }
                
                if pauseCounter >= 3 {
                    let _ = (ApplicationSpecificNotice.getVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager)
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] counter in
                        guard let self else {
                            return
                        }
                        if counter >= 3 {
                            return
                        }
                        Queue.mainQueue().after(0.3) {
                            self.displayViewOnceTooltip(text: presentationData.strings.Chat_TapToPlayVideoMessageOnceTooltip, hasIcon: true)
                        }
                        let _ = ApplicationSpecificNotice.incrementVideoMessagesPlayOnceSuggestion(accountManager: self.context.sharedContext.accountManager).startStandalone()
                    })
                } else {
                    Queue.mainQueue().after(0.3) {
                        self.displayPauseTooltip(text: presentationData.strings.Chat_PauseVideoMessageTooltip)
                    }
                    let _ = ApplicationSpecificNotice.incrementVideoMessagesPauseSuggestion(accountManager: self.context.sharedContext.accountManager).startStandalone()
                }
            })
        }
        
        private func displayViewOnceTooltip(text: String, hasIcon: Bool) {
            guard let controller = self.controller, let sourceView = self.componentHost.findTaggedView(tag: viewOnceButtonTag) else {
                return
            }
            
            self.dismissAllTooltips()
            
            let absoluteFrame = sourceView.convert(sourceView.bounds, to: self.view)
            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX - 20.0, y: absoluteFrame.midY), size: CGSize())
            
            let tooltipController = TooltipScreen(
                account: context.account,
                sharedContext: context.sharedContext,
                text: .markdown(text: text),
                balancedTextLayout: true,
                constrainWidth: 240.0,
                style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
                arrowStyle: .small,
                icon: hasIcon ? .animation(name: "anim_autoremove_on", delay: 0.1, tintColor: nil) : nil,
                location: .point(location, .right),
                displayDuration: .default,
                inset: 8.0,
                cornerRadius: 8.0,
                shouldDismissOnTouch: { _, _ in
                    return .ignore
                }
            )
            controller.present(tooltipController, in: .window(.root))
        }
        
        private func displayPauseTooltip(text: String) {
            guard let controller = self.controller, let sourceView = self.componentHost.findTaggedView(tag: viewOnceButtonTag) else {
                return
            }
            
            self.dismissAllTooltips()
            
            let absoluteFrame = sourceView.convert(sourceView.bounds, to: self.view)
            // The tooltip points at the chat's pause button, under the view-once button unless that one keeps clear of
            // iPhone Duo's status corner (the pause button stays in the input panel's column).
            var columnInset: CGFloat = 0.0
            if let layout = self.validLayout {
                columnInset = videoMessageCameraTrailingControlInset(minY: absoluteFrame.minY, maxY: absoluteFrame.maxY, containerHeight: layout.size.height, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners)
            }
            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX + columnInset - 20.0, y: absoluteFrame.midY + 53.0), size: CGSize())
            
            let tooltipController = TooltipScreen(
                account: context.account,
                sharedContext: context.sharedContext,
                text: .markdown(text: text),
                balancedTextLayout: true,
                constrainWidth: 240.0,
                style: .customBlur(UIColor(rgb: 0x18181a), 0.0),
                arrowStyle: .small,
                icon: nil,
                location: .point(location, .right),
                displayDuration: .default,
                inset: 8.0,
                cornerRadius: 8.0,
                shouldDismissOnTouch: { _, _ in
                    return .ignore
                }
            )
            controller.present(tooltipController, in: .window(.root))
        }

        fileprivate func dismissAllTooltips() {
            guard let controller = self.controller else {
                return
            }
            controller.window?.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
            })
            controller.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
                return true
            })
        }
        
        func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
            guard let controller = self.controller else {
                return
            }
            self.resultPreviewView?.updateTrimRange(start: start, end: end, updatedEnd: updatedEnd, apply: apply)
            controller.updatePreviewState({ state in
                if let state {
                    return PreviewState(composition: state.composition, trimRange: start..<end, isMuted: state.isMuted)
                } else {
                    return nil
                }
            }, transition: .immediate)
        }
        
        @objc func resultTapped() {
            guard let controller = self.controller else {
                return
            }
            controller.updatePreviewState({ state in
                if let state {
                    return PreviewState(composition: state.composition, trimRange: state.trimRange, isMuted: !state.isMuted)
                } else {
                    return nil
                }
            }, transition: .easeInOut(duration: 0.2))
        }
        
        func requestUpdateLayout(transition: ComponentTransition) {
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout: layout, forceUpdate: true, transition: transition)
            }
        }

        func containerLayoutUpdated(layout: ContainerViewLayout, forceUpdate: Bool = false, transition: ComponentTransition) {
            guard let controller = self.controller else {
                return
            }
            let isFirstTime = self.validLayout == nil
            self.validLayout = layout
            
            let environment = ViewControllerComponentContainer.Environment(
                statusBarHeight: layout.statusBarHeight ?? 0.0,
                navigationHeight: 0.0,
                safeInsets: UIEdgeInsets(
                    top: (layout.statusBarHeight ?? 0.0) + 5.0,
                    left: layout.safeInsets.left,
                    bottom: 44.0,
                    right: layout.safeInsets.right
                ),
                reservedCorners: layout.reservedCorners,
                additionalInsets: layout.additionalInsets,
                inputHeight: layout.inputHeight ?? 0.0,
                metrics: layout.metrics,
                deviceMetrics: layout.deviceMetrics,
                orientation: nil,
                isVisible: true,
                theme: self.presentationData.theme,
                strings: self.presentationData.strings,
                dateTimeFormat: self.presentationData.dateTimeFormat,
                controller: { [weak self] in
                    return self?.controller
                }
            )

            if isFirstTime {
                self.didAppear()
            }

            var backgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: controller.inputPanelFrame.0.minY))
            let actualBackgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: layout.size.height))
            if backgroundFrame.maxY < layout.size.height - 100.0 && (layout.inputHeight ?? 0.0).isZero && !controller.inputPanelFrame.1 && layout.additionalInsets.bottom.isZero {
                backgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: layout.size.height - layout.intrinsicInsets.bottom - controller.inputPanelFrame.0.height - 8.0))
            }
                        
            transition.setPosition(view: self.backgroundView, position: actualBackgroundFrame.center)
            transition.setBounds(view: self.backgroundView, bounds: CGRect(origin: .zero, size: actualBackgroundFrame.size))
            
            transition.setPosition(view: self.containerView, position: backgroundFrame.center)
            transition.setBounds(view: self.containerView, bounds: CGRect(origin: .zero, size: backgroundFrame.size))
                        
            let availableHeight = layout.size.height - (layout.inputHeight ?? 0.0)
            // iPhone Duo: the circle keeps to the band beside the side strip (folded portrait: clear of the status
            // corner at the strip's top). Equal insets keep it centred on the full width.
            let previewBandInsets: (left: CGFloat, right: CGFloat) = layout.safeInsets.left != layout.safeInsets.right ? (layout.safeInsets.left, layout.safeInsets.right) : (0.0, 0.0)
            let previewBandWidth = layout.size.width - previewBandInsets.left - previewBandInsets.right
            let previewSide = min(369.0, previewBandWidth - 24.0)
            let previewFrame: CGRect
            if layout.metrics.isTablet {
                // Use the scene this view actually lives in; `connectedScenes` is unordered and a
                // tablet can have several window scenes. The first layout comes before the view is in a window.
                let statusBarOrientation = videoMessageCameraInterfaceOrientation(windowScene: self.containerView.window?.windowScene?.interfaceOrientation, layout: layout.metrics.orientation)
                
                // The side the circle sits at keeps that side's strip inset too (iPhone Duo's unfolded screen in landscape).
                if statusBarOrientation == .landscapeLeft {
                    previewFrame = CGRect(origin: CGPoint(x: layout.size.width - previewBandInsets.right - 44.0 - previewSide, y: floorToScreenPixels((layout.size.height - previewSide) / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                } else if statusBarOrientation == .landscapeRight {
                    previewFrame = CGRect(origin: CGPoint(x: previewBandInsets.left + 44.0, y: floorToScreenPixels((layout.size.height - previewSide) / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                } else {
                    previewFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((layout.size.width - previewSide) / 2.0), y: max(layout.statusBarHeight ?? 0.0 + 24.0, availableHeight * 0.2 - previewSide / 2.0)), size: CGSize(width: previewSide, height: previewSide))
                }
            } else {
                // iPhone Duo: the folded screen is too short for the phone placement above a keyboard.
                previewFrame = videoMessageCameraPhonePreviewFrame(size: layout.size, safeInsets: layout.safeInsets, statusBarHeight: layout.statusBarHeight, inputHeight: layout.inputHeight ?? 0.0, panelTop: backgroundFrame.maxY, fitsAbovePanel: videoMessageCameraPreviewFitsAbovePanel(deviceMetrics: layout.deviceMetrics, reservedCorners: layout.reservedCorners))
            }
            if !self.animatingIn {
                transition.setFrame(view: self.previewContainerView, frame: previewFrame)
                transition.setFrame(view: self.previewContainerContentView, frame: CGRect(origin: CGPoint(), size: previewFrame.size))
            }
            let previewBounds = CGRect(origin: .zero, size: previewFrame.size)
            self.stageView.frame = previewBounds
            self.stageView.update(side: previewBounds.width)
            
            var controlRow: VideoMessageCameraControlRow?
            if videoMessageCameraHasControlRow(isRegularWidth: layout.metrics.isTablet, safeInsets: layout.safeInsets, reservedCorners: layout.reservedCorners) {
                controlRow = videoMessageCameraControlRow(
                    size: backgroundFrame.size,
                    sideInset: layout.safeInsets.bottom <= 32.0 && (layout.inputHeight ?? 0.0).isZero ? 26.0 : 8.0,
                    previewFrame: previewFrame,
                    hasSecondCamera: self.effects.hasSecondCamera,
                    shapeWidth: RoundVideoShapePickerComponent.size(isOpen: self.effects.isShapePickerOpen, side: VideoMessageCameraControlRow.buttonSide).width
                )
            }
            var isOverLight = !self.presentationData.theme.overallDarkAppearance
            if case .on = self.cameraState.flashMode, case .front = self.cameraState.position {
                isOverLight = true
            }
            self.stageView.updateProgress(style: controlRow?.hasProgressLine == true ? .line : .ring, isOverLight: isOverLight, isRecording: self.cameraState.recording != .none)
            self.coverView.frame = previewBounds
           
            let previewInnerSize: CGSize
            let additionalPreviewInnerSize: CGSize
            
            if self.cameraState.isDualCameraEnabled {
                // AlkuGram: both cameras give 4:3 pictures here. In a taller view the back one looked closer than it was recorded.
                previewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
                additionalPreviewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
            } else {
                previewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
                additionalPreviewInnerSize = CGSize(width: previewFrame.size.width, height: previewFrame.size.width / 3.0 * 4.0)
            }
            
            let previewInnerFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((previewFrame.height - previewInnerSize.height) / 2.0)), size: previewInnerSize)
            
            let additionalPreviewInnerFrame = CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((previewFrame.height - additionalPreviewInnerSize.height) / 2.0)), size: additionalPreviewInnerSize)
            if self.cameraState.isDualCameraEnabled {
                self.mainPreviewView.frame = previewInnerFrame
                self.additionalPreviewView.frame = additionalPreviewInnerFrame
            } else {
                self.mainPreviewView.frame = self.cameraState.position == .front ? additionalPreviewInnerFrame : previewInnerFrame
            }
            
            // AlkuGram: a long round video fills the ring once per part it will be sent as.
            let alkuGramSettings = AlkuGramSettingsStore.shared.current
            if alkuGramSettings.longRoundVideos {
                let part = alkuGramRoundVideoChunkDuration(quality: alkuGramSettings.roundVideoQuality)
                self.stageView.progressView.value = CGFloat(self.cameraState.duration.truncatingRemainder(dividingBy: part) / part)
            } else {
                self.stageView.progressView.value = CGFloat(self.cameraState.duration / alkuGramRoundVideoMaxDuration(quality: alkuGramSettings.roundVideoQuality))
            }
            
            self.previewBlurView.frame = previewBounds
            self.previewSnapshotView?.center = previewBounds.center
            self.loadingView.update(size: previewBounds.size, transition: .immediate)
            self.updateCoverShape(self.stageView.shape)
            
            // Where the chat sits: beside the chat list on iPhone Duo's unfolded landscape (nil elsewhere, unused there).
            var chatPaneMinX: CGFloat?
            if videoMessageCameraLeadingButtonsKeepToChatPane(deviceMetrics: layout.deviceMetrics, isRegularWidth: layout.metrics.isTablet), let chatNode = controller.chatNode, chatNode.isNodeLoaded {
                chatPaneMinX = videoMessageCameraChatPaneMinX(chatView: chatNode.view, screenView: self.view)
            }
            
            let componentSize = self.componentHost.update(
                transition: transition,
                component: AnyComponent(
                    VideoMessageCameraScreenComponent(
                        context: self.context,
                        cameraState: self.cameraState,
                        containerSize: backgroundFrame.size,
                        previewFrame: previewFrame,
                        safeInsets: layout.safeInsets,
                        layoutHeight: layout.size.height,
                        chatPaneMinX: chatPaneMinX,
                        isPreviewing: self.previewState != nil || self.transitioningToPreview,
                        isMuted: self.previewState?.isMuted ?? true,
                        hasShape: self.previewState != nil ? self.resultPlayback?.timeline.hasOtherShapes == true : self.effects.shape != .circle,
                        totalDuration: self.previewState?.composition.duration.seconds ?? 0.0,
                        controlRow: controlRow,
                        effects: self.effects,
                        updateEffects: { [weak self] f in
                            self?.updateEffects(f)
                        },
                        getController: { [weak self] in
                            return self?.controller
                        },
                        present: { [weak self] c in
                            self?.controller?.present(c, in: .window(.root))
                        },
                        push: { [weak self] c in
                            self?.controller?.push(c)
                        },
                        startRecording: self.startRecording,
                        stopRecording: self.stopRecording,
                        cancelRecording: self.cancelRecording,
                        completion: self.completion
                    )
                ),
                environment: {
                    environment
                },
                forceUpdate: forceUpdate,
                containerSize: actualBackgroundFrame.size
            )
            if let componentView = self.componentHost.view {
                if componentView.superview == nil {
                    self.containerView.addSubview(componentView)
                }
            
                let componentFrame = CGRect(origin: .zero, size: componentSize)
                transition.setFrame(view: componentView, frame: componentFrame)
            }
            
            if let previewState = self.previewState {
                if previewState.composition !== self.resultPreviewView?.composition {
                    self.resultPreviewView?.removeFromSuperview()
                    self.resultPreviewView = nil
                }
                
                let resultPreviewView: ResultPreviewView
                if let current = self.resultPreviewView {
                    resultPreviewView = current
                } else {
                    let playback = self.resultPlayback?.composition === previewState.composition ? self.resultPlayback : nil
                    resultPreviewView = ResultPreviewView(composition: previewState.composition, playback: playback)
                    resultPreviewView.onReady = { [weak self] in
                        // Its shape changes, and the last picture of the recording would show past it.
                        Queue.mainQueue().after(0.2) {
                            if let self, self.resultPreviewView != nil {
                                self.stageView.isHidden = true
                                self.coverView.isHidden = true
                            }
                        }
                    }
                    resultPreviewView.onLoop = { [weak self] in
                        if let self, let controller = self.controller {
                            controller.updatePreviewState({ state in
                                if let state {
                                    return PreviewState(composition: state.composition, trimRange: state.trimRange, isMuted: true)
                                }
                                return nil
                            }, transition: .easeInOut(duration: 0.2))
                        }
                    }
                    self.previewContainerContentView.addSubview(resultPreviewView)
                    
                    self.resultPreviewView = resultPreviewView
                    resultPreviewView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    
                    resultPreviewView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.resultTapped)))
                }
                resultPreviewView.frame = previewBounds
            } else if let resultPreviewView = self.resultPreviewView {
                self.resultPreviewView = nil
                resultPreviewView.removeFromSuperview()
                self.stageView.isHidden = false
                self.coverView.isHidden = false
            }
            
            if isFirstTime {
                self.animateIn()
            }
        }
    }

    fileprivate var node: Node {
        return self.displayNode as! Node
    }

    private let context: AccountContext
    private let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    private let inputPanelFrame: (CGRect, Bool)
    fileprivate var allowLiveUpload: Bool
    fileprivate var viewOnceAvailable: Bool
    /// AlkuGram: shapes and the second camera.
    fileprivate let effectsAvailable: Bool
    
    fileprivate let completion: (EnqueueMessage?, Bool?, Int32?, Int32?) -> Void
    
    private var audioSessionDisposable: Disposable?
    private var audioSessionType: ManagedAudioSessionType?
    
    fileprivate let hapticFeedback = HapticFeedback()
    
    private var validLayout: ContainerViewLayout?
    
    fileprivate var camera: CameraProtocol? {
        return self.node.camera
    }
    
    fileprivate var cameraState: CameraState {
        return self.node.cameraState
    }
    
    fileprivate func updateCameraState(_ f: (CameraState) -> CameraState, transition: ComponentTransition) {
        self.node.cameraState = f(self.node.cameraState)
        self.node.requestUpdateLayout(transition: transition)
        self.durationValue.set(self.cameraState.duration)
    }
    
    fileprivate func updatePreviewState(_ f: (PreviewState?) -> PreviewState?, transition: ComponentTransition) {
        self.node.previewState = f(self.node.previewState)
        self.node.requestUpdateLayout(transition: transition)
    }
    
    public final class RecordingStatus {
        public let micLevel: Signal<Float, NoError>
        public let duration: Signal<TimeInterval, NoError>
        
        public init(micLevel: Signal<Float, NoError>, duration: Signal<TimeInterval, NoError>) {
            self.micLevel = micLevel
            self.duration = duration
        }
    }
    
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let durationValue = ValuePromise<TimeInterval>(0.0)
    public let recordingStatus: RecordingStatus

    public var onStop: () -> Void = {
    }
    
    public var onResume: () -> Void = {
    }
    
    public var backgroundView: UIVisualEffectView {
        return self.node.backgroundView
    }
    
    public struct RecordedVideoData {
        public let duration: Double
        public let frames: [UIImage]
        public let framesUpdateTimestamp: Double
        public let trimRange: Range<Double>?
    }
    
    private var currentResults: Signal<[VideoMessageCameraScreen.CaptureResult], NoError> {
        var results: Signal<[VideoMessageCameraScreen.CaptureResult], NoError> = .single(self.node.results)
        if self.waitingForNextResult {
            results = results
            |> mapToSignal { initial in
                return self.node.resultsPipe.signal()
                |> take(1)
                |> map { next in
                    var updatedResults = initial
                    updatedResults.append(next)
                    return updatedResults
                }
            }
        }
        self.waitingForNextResult = false
        return results
    }
        
    public func takenRecordedData() -> Signal<RecordedVideoData?, NoError> {
        let previewState = self.node.previewStatePromise.get()
        let count = 13
        
        let initialPlaceholder: Signal<UIImage?, NoError>
        if let firstResult = self.node.results.first {
            if case let .video(video) = firstResult {
                initialPlaceholder = .single(video.thumbnail)
            } else {
                initialPlaceholder = .single(nil)
            }
        } else {
            initialPlaceholder = self.camera?.transitionImage ?? .single(nil)
        }
        
        var approximateDuration: Double
        if let recordingStartTime = self.recordingStartTime {
            approximateDuration = CACurrentMediaTime() - recordingStartTime
        } else {
            approximateDuration = 1.0
        }
        
        let immediateResult: Signal<RecordedVideoData?, NoError> = initialPlaceholder
        |> take(1)
        |> mapToSignal { initialPlaceholder in
            return videoFrames(asset: nil, count: count, initialPlaceholder: initialPlaceholder)
            |> map { framesAndUpdateTimestamp in
                return RecordedVideoData(
                    duration: approximateDuration,
                    frames: framesAndUpdateTimestamp.0,
                    framesUpdateTimestamp: framesAndUpdateTimestamp.1,
                    trimRange: nil
                )
            }
        }
        
        return immediateResult
        |> mapToSignal { immediateResult in
            return .single(immediateResult)
            |> then(
                self.currentResults
                |> take(1)
                |> mapToSignal { results in
                    var totalDuration: Double = 0.0
                    for result in results {
                        if case let .video(video) = result {
                            totalDuration += video.duration
                        }
                    }
                    let composition = RoundVideoRecordedDisplay(results: results).map { RoundVideoPlayback.composition(segments: $0.segments) } ?? composition(with: results)
                    return combineLatest(
                        queue: Queue.mainQueue(),
                        videoFrames(asset: composition, count: count, initialTimestamp: immediateResult?.framesUpdateTimestamp),
                        previewState
                    )
                    |> map { framesAndUpdateTimestamp, previewState in
                        return RecordedVideoData(
                            duration: totalDuration,
                            frames: framesAndUpdateTimestamp.0,
                            framesUpdateTimestamp: framesAndUpdateTimestamp.1,
                            trimRange: previewState?.trimRange
                        )
                    }
                }
            )
        }
    }
    
    fileprivate weak var chatNode: ASDisplayNode?
    
    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
        allowLiveUpload: Bool,
        viewOnceAvailable: Bool,
        effectsAvailable: Bool,
        inputPanelFrame: (CGRect, Bool),
        chatNode: ASDisplayNode?,
        completion: @escaping (EnqueueMessage?, Bool?, Int32?, Int32?) -> Void
    ) {
        self.context = context
        self.updatedPresentationData = updatedPresentationData
        self.allowLiveUpload = allowLiveUpload
        self.viewOnceAvailable = viewOnceAvailable
        self.effectsAvailable = effectsAvailable
        self.inputPanelFrame = inputPanelFrame
        self.chatNode = chatNode
        self.completion = completion
        
        self.recordingStatus = RecordingStatus(micLevel: self.micLevelValue.get(), duration: self.durationValue.get())

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = .Ignore
        // AlkuGram: a large iPhone in landscape reports a regular width, which let the recorder rotate; only an iPad may.
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait, compactSize: .portrait)
        
        self.navigationPresentation = .flatModal
        
        self.requestAudioSession()
    }

    required public init(coder: NSCoder) {
        preconditionFailure()
    }
    
    deinit {
        self.audioSessionDisposable?.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self)

        super.displayNodeDidLoad()
    }
        
    fileprivate var didSend = false
    fileprivate var lastActionTimestamp: Double?
    fileprivate var isSendingImmediately = false
    public func sendVideoRecording(silentPosting: Bool? = nil, scheduleTime: Int32? = nil, repeatPeriod: Int32? = nil, messageEffect: ChatSendMessageEffect? = nil) {
        guard !self.didSend else {
            return
        }
        
        var skipAction = false
        let currentTimestamp = CACurrentMediaTime()
        if let lastActionTimestamp = self.lastActionTimestamp, currentTimestamp - lastActionTimestamp < 0.5 {
            skipAction = true
        }
        
        if case .none = self.cameraState.recording, self.node.results.isEmpty {
            self.completion(nil, nil, nil, nil)
            return
        }
        
        if case .none = self.cameraState.recording {
        } else {
            if self.cameraState.duration > 0.5 {
                if skipAction {
                    return
                }
                self.isSendingImmediately = true
                self.waitingForNextResult = true
                self.node.stopRecording.invoke(Void())
            } else {
                self.completion(nil, nil, nil, nil)
                return
            }
        }
        
        guard !skipAction else {
            return
        }
        
        self.didSend = true
        
        let _ = (self.currentResults
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak self] results in
            guard let self, let firstResult = results.first, case let .video(video) = firstResult else {
                return
            }

            var videoPaths: [String] = []
            var duration: Double = 0.0
            
            var hasAdjustments = results.count > 1
            for result in results {
                if case let .video(video) = result {
                    videoPaths.append(video.videoPath)
                    duration += video.duration
                }
            }
            
            if duration < 1.0 {
                self.completion(nil, nil, nil, nil)
                return
            }
            
            var startTime: Double = 0.0
            let finalDuration: Double
            if let trimRange = self.node.previewState?.trimRange {
                startTime = trimRange.lowerBound
                finalDuration = trimRange.upperBound - trimRange.lowerBound
                if finalDuration != duration {
                    hasAdjustments = true
                }
            } else {
                finalDuration = duration
            }
            
            // AlkuGram: round videos are recorded at the size chosen in camera settings (Telegram: 400px).
            let dimensions = video.dimensions
            // AlkuGram: with a shape of its own or both cameras.
            let recordedDisplay = RoundVideoRecordedDisplay(results: results)
            
            let thumbnailImage: Signal<UIImage, NoError>
            if startTime > 0.0 {
                thumbnailImage = Signal { subscriber in
                    let composition = composition(with: results)
                    let imageGenerator = AVAssetImageGenerator(asset: composition)
                    imageGenerator.maximumSize = dimensions.cgSize
                    imageGenerator.appliesPreferredTrackTransform = true
                    
                    imageGenerator.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: startTime, preferredTimescale: composition.duration.timescale))], completionHandler: { _, image, _, _, _ in
                        if let image {
                            subscriber.putNext(UIImage(cgImage: image))
                        } else {
                            subscriber.putNext(video.thumbnail)
                        }
                        subscriber.putCompletion()
                    })
                    
                    return ActionDisposable {
                        imageGenerator.cancelAllCGImageGeneration()
                    }
                }
            } else {
                thumbnailImage = .single(video.thumbnail)
            }
            
            let _ = (thumbnailImage
            |> deliverOnMainQueue).startStandalone(next: { [weak self] thumbnailImage in
                guard let self else {
                    return
                }
                let values = MediaEditorValues(
                    peerId: self.context.account.peerId,
                    originalDimensions: dimensions,
                    cropOffset: .zero,
                    cropRect: CGRect(origin: .zero, size: dimensions.cgSize),
                    cropScale: 1.0,
                    cropRotation: 0.0,
                    cropMirroring: false,
                    cropOrientation: nil,
                    cropPerspective: .zero,
                    gradientColors: nil,
                    videoTrimRange: self.node.previewState?.trimRange,
                    videoBounce: false,
                    videoIsMuted: false,
                    videoIsFullHd: false,
                    videoIsMirrored: false,
                    videoVolume: nil,
                    additionalVideoPath: nil,
                    additionalVideoIsDual: false,
                    additionalVideoMirroringChanges: [],
                    additionalVideoPosition: nil,
                    additionalVideoScale: nil,
                    additionalVideoRotation: nil,
                    additionalVideoPositionChanges: [],
                    additionalVideoTrimRange: nil,
                    additionalVideoOffset: nil,
                    additionalVideoVolume: nil,
                    collage: [],
                    nightTheme: false,
                    drawing: nil,
                    maskDrawing: nil,
                    entities: [],
                    toolValues: [:],
                    audioTrack: nil,
                    audioTrackTrimRange: nil,
                    audioTrackOffset: nil,
                    audioTrackVolume: nil,
                    audioTrackSamples: nil,
                    collageTrackSamples: nil,
                    coverImageTimestamp: nil,
                    coverDimensions: nil,
                    qualityPreset: .videoMessage
                )
                
                // AlkuGram: a long recording goes as several round videos of the length the camera settings allow.
                let alkuGramSettings = AlkuGramSettingsStore.shared.current
                if alkuGramSettings.longRoundVideos && finalDuration > alkuGramRoundVideoMaxDuration(quality: alkuGramSettings.roundVideoQuality) - 0.5 {
                    self.alkuGramSendInParts(values: values, results: results, videoPaths: videoPaths, dimensions: dimensions, fallbackThumbnail: thumbnailImage, startTime: startTime, duration: finalDuration, partDuration: alkuGramRoundVideoChunkDuration(quality: alkuGramSettings.roundVideoQuality), silentPosting: silentPosting, scheduleTime: scheduleTime, repeatPeriod: repeatPeriod, messageEffect: messageEffect, recordedDisplay: recordedDisplay)
                    return
                }
                
                // AlkuGram: a file is made of the recording when it was cut or shows both cameras; else it goes as it is.
                let assembly = recordedDisplay?.assembly(start: startTime, end: self.node.previewState?.trimRange?.upperBound ?? .greatestFiniteMagnitude, quality: alkuGramSettings.roundVideoQuality)
                if let assembly, assembly.format.hasBothCameras || hasAdjustments {
                    Queue.concurrentDefaultQueue().async {
                        let frame = assembly.format.hasBothCameras ? RoundVideoAssemblyExport.firstFrame(assembly: assembly) : nil
                        Queue.mainQueue().async {
                            self.completion(self.alkuGramPartMessage(values: values, videoPaths: videoPaths, dimensions: dimensions, thumbnail: frame.flatMap { UIImage(cgImage: $0) } ?? thumbnailImage, duration: assembly.duration, messageEffect: messageEffect, assembly: assembly), silentPosting, scheduleTime, repeatPeriod)
                        }
                    }
                    return
                }
                
                var resourceAdjustments: VideoMediaResourceAdjustments? = nil
                if let valuesData = try? JSONEncoder().encode(values) {
                    let data = EngineMemoryBuffer(data: valuesData)
                    let digest = EngineMemoryBuffer(data: data.md5Digest())
                    resourceAdjustments = VideoMediaResourceAdjustments(data: data, digest: digest, isStory: false)
                }
     
                let resource: TelegramMediaResource
                let liveUploadData: LegacyLiveUploadInterfaceResult?
                if let current = self.node.currentLiveUploadData {
                    liveUploadData = current
                } else {
                    liveUploadData = self.node.liveUploadInterface?.fileUpdated(true) as? LegacyLiveUploadInterfaceResult
                }
                let outputDimensions: PixelDimensions
                let storedFileId = storeUneditedVideoMessage(
                    path: video.videoPath,
                    hasAdjustments: hasAdjustments,
                    liveUploadId: liveUploadData?.id,
                    store: { id, data in
                        let resourceId = EngineMediaResource.Id(LocalFileMediaResource(fileId: id).id)
                        self.context.engine.resources.storeResourceData(id: resourceId, data: data, synchronous: true)
                        guard let path = self.context.engine.resources.completedResourcePath(id: resourceId),
                              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                              let size = attributes[.size] as? NSNumber else {
                            return false
                        }
                        return size.int64Value == Int64(data.count)
                    }
                )
                if let storedFileId {
                    resource = LocalFileMediaResource(fileId: storedFileId)
                    outputDimensions = video.dimensions
                } else {
                    resource = LocalFileVideoMediaResource(randomId: Int64.random(in: Int64.min ... Int64.max), paths: videoPaths, adjustments: resourceAdjustments)
                    let exportConfiguration = recommendedVideoExportConfiguration(values: values, duration: duration, frameRate: 30.0)
                    outputDimensions = PixelDimensions(
                        width: Int32(exportConfiguration.videoSettings[AVVideoWidthKey] as? Int ?? Int(video.dimensions.width)),
                        height: Int32(exportConfiguration.videoSettings[AVVideoHeightKey] as? Int ?? Int(video.dimensions.height))
                    )
                }
                
                var previewRepresentations: [TelegramMediaImageRepresentation] = []
                            
                let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                let thumbnailSize = video.dimensions.cgSize.aspectFitted(CGSize(width: 320.0, height: 320.0))
                if let thumbnailData = scaleImageToPixelSize(image: thumbnailImage, size: thumbnailSize)?.jpegData(compressionQuality: 0.4) {
                    self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
                    previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(thumbnailSize), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                
                let tempFile = EngineTempBox.shared.tempFile(fileName: "file")
                defer {
                    EngineTempBox.shared.dispose(tempFile)
                }
                if let data = compressImageToJPEG(thumbnailImage, quality: 0.7, tempFilePath: tempFile.path) {
                    context.engine.resources.storeCachedRepresentation(resource: EngineMediaResource(resource), representation: CachedVideoFirstFrameRepresentation(), data: data)
                }

                let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.FileName(fileName: "video.mp4"), .Video(duration: finalDuration, size: outputDimensions, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [], videoMessageDisplay: assembly?.keptFileDisplayEvents.map { VideoMessageDisplayMetadata(roundVideoEvents: $0) })
                
                var attributes: [EngineMessage.Attribute] = []
                if self.cameraState.isViewOnceEnabled {
                    attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil))
                }
                if let messageEffect {
                    attributes.append(EffectMessageAttribute(id: messageEffect.id))
                }
        
                self.completion(.message(
                    text: "",
                    attributes: attributes,
                    inlineStickers: [:],
                    mediaReference: .standalone(media: media),
                    threadId: nil,
                    replyToMessageId: nil,
                    replyToStoryId: nil,
                    localGroupingKey: nil,
                    correlationId: nil,
                    bubbleUpEmojiOrStickersets: []
                ), silentPosting, scheduleTime, repeatPeriod)
            })
        })
    }
    
    /// AlkuGram: sends the parts of a long round video after the first, which goes through `completion` (it closes the
    /// camera and animates the send). Set by the chat; without it the parts after the first are not sent.
    public var alkuGramSendAdditionalMessages: (([EnqueueMessage], Bool?, Int32?, Int32?) -> Void)?

    /// AlkuGram: cuts the recording into round videos of `partDuration` (a last piece under a second joins the one
    /// before it), each exported from the recorded segments with its own trim range, and sends them in order.
    private func alkuGramSendInParts(values: MediaEditorValues, results: [VideoMessageCameraScreen.CaptureResult], videoPaths: [String], dimensions: PixelDimensions, fallbackThumbnail: UIImage, startTime: Double, duration: Double, partDuration: Double, silentPosting: Bool?, scheduleTime: Int32?, repeatPeriod: Int32?, messageEffect: ChatSendMessageEffect?, recordedDisplay: RoundVideoRecordedDisplay?) {
        let end = startTime + duration
        var ranges: [Range<Double>] = []
        var position = startTime
        while position < end - 0.001 {
            let partEnd = min(end, position + partDuration)
            ranges.append(position ..< partEnd)
            position = partEnd
        }
        if ranges.count > 1, let last = ranges.last, last.upperBound - last.lowerBound < 1.0 {
            ranges.removeLast()
            let previous = ranges.removeLast()
            ranges.append(previous.lowerBound ..< last.upperBound)
        }
        Logger.shared.log("VideoMessageCamera", "long round video \(Int(duration))s sent as \(ranges.count) parts of up to \(Int(partDuration))s")

        let asset = recordedDisplay.map { RoundVideoPlayback.composition(segments: $0.segments) } ?? composition(with: results)
        let quality = AlkuGramSettingsStore.shared.current.roundVideoQuality
        let assemblies = ranges.map { recordedDisplay?.assembly(start: $0.lowerBound, end: $0.upperBound, quality: quality) }
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.maximumSize = dimensions.cgSize
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.requestedTimeToleranceBefore = .zero
        imageGenerator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let times = ranges.map { NSValue(time: CMTime(seconds: $0.lowerBound, preferredTimescale: 600)) }
        var thumbnails: [Int: UIImage] = [:]
        var remaining = times.count
        let lock = NSLock()
        imageGenerator.generateCGImagesAsynchronously(forTimes: times, completionHandler: { [weak self] requestedTime, image, _, _, _ in
            lock.lock()
            if let image, let index = times.firstIndex(where: { CMTimeCompare($0.timeValue, requestedTime) == 0 }) {
                thumbnails[index] = UIImage(cgImage: image)
            }
            remaining -= 1
            let isLast = remaining == 0
            var collected = thumbnails
            lock.unlock()
            guard isLast else {
                return
            }
            for (index, assembly) in assemblies.enumerated() {
                if let assembly, assembly.format.hasBothCameras, let frame = RoundVideoAssemblyExport.firstFrame(assembly: assembly) {
                    collected[index] = UIImage(cgImage: frame)
                }
            }
            let partThumbnails = collected
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                var messages: [EnqueueMessage] = []
                for (index, range) in ranges.enumerated() {
                    messages.append(self.alkuGramPartMessage(values: values.withUpdatedVideoTrimRange(range), videoPaths: videoPaths, dimensions: dimensions, thumbnail: partThumbnails[index] ?? fallbackThumbnail, duration: range.upperBound - range.lowerBound, messageEffect: index == 0 ? messageEffect : nil, assembly: assemblies[index]))
                }
                guard let first = messages.first else {
                    self.completion(nil, nil, nil, nil)
                    return
                }
                let rest = Array(messages.dropFirst())
                self.completion(first, silentPosting, scheduleTime, repeatPeriod)
                if !rest.isEmpty {
                    self.alkuGramSendAdditionalMessages?(rest, silentPosting, scheduleTime, repeatPeriod)
                }
            }
        })
    }

    private func alkuGramPartMessage(values: MediaEditorValues, videoPaths: [String], dimensions: PixelDimensions, thumbnail: UIImage, duration: Double, messageEffect: ChatSendMessageEffect?, assembly: RoundVideoAssembly? = nil) -> EnqueueMessage {
        var resourceAdjustments: VideoMediaResourceAdjustments?
        if let valuesData = assembly?.encoded ?? (try? JSONEncoder().encode(values)) {
            let data = EngineMemoryBuffer(data: valuesData)
            let digest = EngineMemoryBuffer(data: data.md5Digest())
            resourceAdjustments = VideoMediaResourceAdjustments(data: data, digest: digest, isStory: false)
        }
        // AlkuGram: also where the frames with both cameras are.
        let videoPaths = videoPaths + (assembly?.segments.compactMap { $0.packed?.path } ?? [])
        let resource = LocalFileVideoMediaResource(randomId: Int64.random(in: Int64.min ... Int64.max), paths: videoPaths, adjustments: resourceAdjustments)
        let exportConfiguration = recommendedVideoExportConfiguration(values: values, duration: duration, frameRate: 30.0)
        let outputDimensions = assembly.map { PixelDimensions($0.format.size) } ?? PixelDimensions(
            width: Int32(exportConfiguration.videoSettings[AVVideoWidthKey] as? Int ?? Int(dimensions.width)),
            height: Int32(exportConfiguration.videoSettings[AVVideoHeightKey] as? Int ?? Int(dimensions.height))
        )

        var previewRepresentations: [TelegramMediaImageRepresentation] = []
        let thumbnailResource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
        let thumbnailSize = (assembly?.format.size ?? dimensions.cgSize).aspectFitted(CGSize(width: 320.0, height: 320.0))
        if let thumbnailData = scaleImageToPixelSize(image: thumbnail, size: thumbnailSize)?.jpegData(compressionQuality: 0.4) {
            self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(thumbnailResource.id), data: thumbnailData)
            previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(thumbnailSize), resource: thumbnailResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
        }
        let tempFile = EngineTempBox.shared.tempFile(fileName: "file")
        defer {
            EngineTempBox.shared.dispose(tempFile)
        }
        if let data = compressImageToJPEG(thumbnail, quality: 0.7, tempFilePath: tempFile.path) {
            self.context.engine.resources.storeCachedRepresentation(resource: EngineMediaResource(resource), representation: CachedVideoFirstFrameRepresentation(), data: data)
        }

        let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.FileName(fileName: "video.mp4"), .Video(duration: duration, size: outputDimensions, flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [], videoMessageDisplay: assembly?.displayEvents.map { VideoMessageDisplayMetadata(roundVideoEvents: $0) })

        var attributes: [EngineMessage.Attribute] = []
        if self.cameraState.isViewOnceEnabled {
            attributes.append(AutoremoveTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil))
        }
        if let messageEffect {
            attributes.append(EffectMessageAttribute(id: messageEffect.id))
        }
        return .message(
            text: "",
            attributes: attributes,
            inlineStickers: [:],
            mediaReference: .standalone(media: media),
            threadId: nil,
            replyToMessageId: nil,
            replyToStoryId: nil,
            localGroupingKey: nil,
            correlationId: nil,
            bubbleUpEmojiOrStickersets: []
        )
    }

    fileprivate var waitingForNextResult = false
    /// From a press until its segment's recorder has written something.
    fileprivate var isAwaitingFirstRecordedFrame = false
    public func stopVideoRecording() -> Bool {
        guard !self.didSend else {
            return false
        }
        
        if self.isAwaitingFirstRecordedFrame && self.node.results.isEmpty {
            // Nothing recorded, and its recorder would deliver no result (#256): it closes, as a send of under half a
            // second does, and the chat waits for no recorded data.
            Logger.shared.log("VideoMessageCamera", "stopped before anything was recorded, closing")
            self.completion(nil, nil, nil, nil)
            return false
        }
        
        self.node.dismissAllTooltips()
        
        self.waitingForNextResult = true
        self.node.transitioningToPreview = true
        self.node.requestUpdateLayout(transition: .spring(duration: 0.4))
        
        self.node.stopRecording.invoke(Void())
        
        return true
    }

    fileprivate var recordingStartTime: Double?
    fileprivate var scheduledLock = false
    public func lockVideoRecording() {
        guard !self.didSend else {
            return
        }
        
        if case .none = self.cameraState.recording {
            self.scheduledLock = true
            self.node.requestUpdateLayout(transition: .spring(duration: 0.4))
        } else {
            self.updateCameraState({ $0.updatedRecording(.handsFree) }, transition: .spring(duration: 0.4))
        }
        
        self.node.maybePresentTooltips()
    }
    
    public func discardVideo() {
        self.node.cancelRecording.invoke(Void())
        
        self.requestDismiss(animated: true)
    }
    
    public func extractVideoSnapshot() -> UIView? {
        if let snapshotView = self.node.previewContainerView.snapshotView(afterScreenUpdates: false) {
            snapshotView.frame = self.node.previewContainerView.convert(self.node.previewContainerView.bounds, to: nil)
            return snapshotView
        }
        return nil
    }

    public func hideVideoSnapshot() {
        self.node.previewContainerView.isHidden = true
    }
    
    public func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
        self.node.updateTrimRange(start: start, end: end, updatedEnd: updatedEnd, apply: apply)
    }
    
    private func requestAudioSession() {
        let audioSessionType: ManagedAudioSessionType
        if let current = self.audioSessionType {
            // A reacquired session keeps the type the screen opened with, so the capture's category does not change.
            audioSessionType = current
        } else {
            // AlkuGram: the session is taken as soon as the camera opens, so "pause music while recording" used to
            // stop music just by opening it. Keep music playing, and record in video mode: it allows Bluetooth A2DP
            // and avoids the voice-call audio path that made music sound bad while recording.
            audioSessionType = .record(speaker: false, video: true, withOthers: true)
        }
        self.audioSessionType = audioSessionType
      
        self.audioSessionDisposable = self.context.sharedContext.mediaManager.audioSession.push(audioSessionType: audioSessionType, activate: { [weak self] _ in
            Logger.shared.log("VideoMessageCamera", "audio session activated")
            if let self {
                Queue.mainQueue().after(0.05) {
                    self.node.setupCamera()
                }
            }
        }, deactivate: { temporary in
            // The microphone delivers nothing without the session, and the recorders start writing only once it has.
            Logger.shared.log("VideoMessageCamera", "audio session deactivated, temporary: \(temporary)")
            return .single(Void())
        })
    }
    
    /// Pushes the audio session again: on top of a holder that took it, and with another `setActive(true)` where the last
    /// one failed (the category is set again only if another type took the session). The new holder is queued before the
    /// old one goes, so the session is never left with none; the old one logs a deactivation.
    fileprivate func reacquireAudioSession() {
        let previousAudioSessionDisposable = self.audioSessionDisposable
        self.requestAudioSession()
        previousAudioSessionDisposable?.dispose()
    }
            
    private var isDismissed = false
    fileprivate func requestDismiss(animated: Bool) {
        guard !self.isDismissed else {
            return
        }
        
        self.node.dismissAllTooltips()
        
        self.node.camera?.stopCapture(invalidate: true)
        self.isDismissed = true
        if animated {
            self.node.animateOut(completion: {
                self.dismiss(animated: false)
            })
        } else {
            self.dismiss(animated: false)
        }
    }
        
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout
        
        super.containerLayoutUpdated(layout, transition: transition)

        if !self.isDismissed {
            (self.displayNode as! Node).containerLayoutUpdated(layout: layout, transition: ComponentTransition(transition))
        }
    }
    
    public func makeSendMessageContextPreview() -> ChatSendMessageContextScreenMediaPreview? {
        return VideoMessageSendMessageContextPreview(node: self.node)
    }
}

private func composition(with results: [VideoMessageCameraScreen.CaptureResult]) -> AVComposition {
    let composition = AVMutableComposition()
    var currentTime = CMTime.zero
    
    for result in results {
        guard case let .video(video) = result else {
            continue
        }
        let asset = AVAsset(url: URL(fileURLWithPath: video.videoPath))
        let duration = asset.duration
        do {
            try composition.insertTimeRange(
                CMTimeRangeMake(start: .zero, duration: duration),
                of: asset,
                at: currentTime
            )
            currentTime = CMTimeAdd(currentTime, duration)
        } catch {
        }
    }
    return composition
}

private class BlurView: UIVisualEffectView {
    private func setup() {
        for subview in self.subviews {
            if subview.description.contains("VisualEffectSubview") {
                subview.isHidden = true
            }
        }
        
        if let sublayer = self.layer.sublayers?[0], let filters = sublayer.filters {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false
            let allowedKeys: [String] = [
                "gaussianBlur"
            ]
            sublayer.filters = filters.filter { filter in
                guard let filter = filter as? NSObject else {
                    return true
                }
                let filterName = String(describing: filter)
                if !allowedKeys.contains(filterName) {
                    return false
                }
                return true
            }
        }
    }
    
    override var effect: UIVisualEffect? {
        get {
            return super.effect
        }
        set {
            super.effect = newValue
            self.setup()
        }
    }
    
    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        self.setup()
    }
}

private final class VideoMessageSendMessageContextPreview: UIView, ChatSendMessageContextScreenMediaPreview {
    var isReady: Signal<Bool, NoError> {
        return .single(true)
    }
    
    var view: UIView {
        return self
    }
    
    var globalClippingRect: CGRect? {
        return nil
    }
    
    var layoutType: ChatSendMessageContextScreenMediaPreviewLayoutType {
        return .videoMessage
    }
    
    private weak var previewContainerContentParentView: UIView?
    private let previewContainerContentView: UIView
    
    init(node: VideoMessageCameraScreen.Node) {
        self.previewContainerContentParentView = node.previewContainerView
        self.previewContainerContentView = node.previewContainerContentView
        
        super.init(frame: CGRect())
    }
    
    required init(coder: NSCoder) {
        preconditionFailure()
    }
    
    func animateIn(transition: ComponentTransition) {
        self.addSubview(self.previewContainerContentView)
        
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        let fromFrame = previewContainerContentParentView.convert(CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size), to: self)
        let toFrame = self.previewContainerContentView.frame
        
        transition.animatePosition(view: self.previewContainerContentView, from: CGPoint(x: fromFrame.midX - toFrame.midX, y: fromFrame.midY - toFrame.midY), to: CGPoint(), additive: true)
    }
    
    func animateOut(transition: ComponentTransition) {
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        let toFrame = previewContainerContentParentView.convert(CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size), to: self)
        
        let previewContainerContentView = self.previewContainerContentView
        transition.setPosition(view: self.previewContainerContentView, position: toFrame.center, completion: { [weak previewContainerContentParentView, weak previewContainerContentView] _ in
            guard let previewContainerContentParentView, let previewContainerContentView else {
                return
            }
            
            previewContainerContentView.frame = CGRect(origin: CGPoint(), size: previewContainerContentView.bounds.size)
            previewContainerContentParentView.addSubview(previewContainerContentView)
        })
    }
    
    func animateOutOnSend(transition: ComponentTransition) {
        guard let previewContainerContentParentView = self.previewContainerContentParentView else {
            return
        }
        
        if let snapshotView = self.previewContainerContentView.snapshotView(afterScreenUpdates: false) {
            self.addSubview(snapshotView)
            transition.setAlpha(view: snapshotView, alpha: 0.0)
        }
        
        self.previewContainerContentView.frame = CGRect(origin: CGPoint(), size: self.previewContainerContentView.bounds.size)
        previewContainerContentParentView.addSubview(self.previewContainerContentView)
    }
    
    func update(containerSize: CGSize, transition: ComponentTransition) -> CGSize {
        return self.previewContainerContentView.bounds.size
    }
}
