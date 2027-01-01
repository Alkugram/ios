import Foundation
import UIKit
import Display
import ComponentFlow
import RoundVideoShape

/// AlkuGram: the round video while it is being recorded, as its receivers will see it: the cameras' pictures cut to the
/// chosen shape, the other camera's window, which a finger moves and swaps with the main picture, and the ring.
final class RoundVideoLiveStageView: UIView {
    /// The back camera's picture, or the only one; in the coordinates of the message's square.
    let mainContentView = UIView()
    /// The front camera's, when both run all the time.
    let additionalContentView = UIView()
    let progressView: RecordingProgressView
    
    private(set) var look: RoundVideoLiveLook
    /// The look changed for good, or the window is somewhere else.
    var lookUpdated: ((RoundVideoLiveLook) -> Void)?
    var shapeUpdated: ((RoundVideoShapeWeights) -> Void)?
    var windowTapped: (() -> Void)?
    
    private let mainWindowView = UIView()
    private let additionalWindowView = UIView()
    private let stage: RoundVideoStage
    private var link: SharedDisplayLinkDriver.Link?
    private var side: CGFloat = 0.0
    private var dragStart = CGPoint()
    private var shownShape: RoundVideoShapeWeights?
    
    init(look: RoundVideoLiveLook) {
        self.look = look
        self.progressView = RecordingProgressView(frame: .zero)
        
        for contentView in [self.mainContentView, self.additionalContentView] {
            contentView.layer.anchorPoint = CGPoint()
        }
        self.mainWindowView.addSubview(self.mainContentView)
        self.additionalWindowView.addSubview(self.additionalContentView)
        self.stage = RoundVideoStage(primaryLayer: self.mainWindowView.layer, primaryContentLayer: self.mainContentView.layer, secondaryLayer: self.additionalWindowView.layer, secondaryContentLayer: self.additionalContentView.layer)
        
        super.init(frame: .zero)
        
        self.stage.hasOutline = true
        self.addSubview(self.mainWindowView)
        self.addSubview(self.additionalWindowView)
        for layer in self.stage.decorationLayers {
            self.layer.addSublayer(layer)
        }
        self.progressView.isUserInteractionEnabled = false
        self.addSubview(self.progressView)
        
        self.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:))))
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.link?.invalidate()
    }
    
    var shape: RoundVideoShapeWeights {
        return self.shownShape ?? RoundVideoShapeWeights(self.look.shape)
    }
    
    func setShape(_ shape: RoundVideoShapes.Shape) {
        self.updateLook { $0.setShape(shape, time: $1) }
    }
    
    func setDual(_ isDual: Bool) {
        self.updateLook { $0.setDual(isDual, time: $1) }
    }
    
    func setFrontMain(_ isFrontMain: Bool) {
        self.updateLook { $0.setFrontMain(isFrontMain, time: $1) }
    }
    
    func windowContains(_ point: CGPoint) -> Bool {
        if self.side <= 0.0 {
            return false
        }
        return self.look.windowContains(CGPoint(x: point.x / self.side, y: point.y / self.side), time: CACurrentMediaTime())
    }
    
    func update(side: CGFloat) {
        self.side = side
        self.progressView.frame = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
        self.apply()
    }
    
    /// Without a recording the line under the video has nothing to show; in flight to the chat it would trail along.
    func updateProgress(style: RecordingProgressView.Style, isOverLight: Bool, isRecording: Bool) {
        self.progressView.isOverLight = isOverLight
        if self.progressView.style != style {
            self.progressView.style = style
            self.apply()
        }
        let alpha: CGFloat = isRecording ? 1.0 : 0.0
        if case .line = style, self.progressView.alpha != alpha {
            ComponentTransition.easeInOut(duration: 0.2).setAlpha(view: self.progressView, alpha: alpha)
        }
    }
    
    private func updateLook(_ f: (inout RoundVideoLiveLook, Double) -> Void) {
        f(&self.look, CACurrentMediaTime())
        self.lookUpdated?(self.look)
        self.apply()
        self.updateLink()
    }
    
    private func apply() {
        if self.side <= 0.0 {
            return
        }
        let state = self.look.state(at: CACurrentMediaTime())
        // The pictures are squares already: any frame of that form will do.
        self.stage.update(state: state, frameSize: CGSize(width: 1000.0, height: 1000.0), side: self.side)
        // Over the big picture, whichever camera's it is, and under the window.
        let hasWindow = state.primary.windowness * state.primary.alpha > 0.0 || (state.secondary.map { $0.windowness * $0.alpha > 0.0 } ?? false)
        // While the cameras change places no picture fills the outline the ring lies on.
        let mainSize = max(state.primary.size * (state.primary.alpha > 0.0 ? 1.0 : 0.0), state.secondary.map { $0.alpha > 0.0 ? $0.size : 0.0 } ?? 0.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.progressView.layer.zPosition = RoundVideoStage.windowZPosition + (hasWindow ? -0.5 : RoundVideoStage.windowZPosition)
        if case .ring = self.progressView.style {
            self.progressView.layer.opacity = Float(max(0.0, min(1.0, (mainSize - 0.92) / 0.08)))
        }
        CATransaction.commit()
        if self.shownShape != state.shape {
            self.shownShape = state.shape
            self.progressView.shape = state.shape
            self.shapeUpdated?(state.shape)
        }
    }
    
    private func updateLink() {
        if self.look.isMoving(at: CACurrentMediaTime()) {
            if self.link == nil {
                self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    guard let self else {
                        return
                    }
                    // Whether it still moves is asked first, so that the last frame is the resting one.
                    self.updateLink()
                    self.apply()
                })
            }
        } else if let link = self.link {
            self.link = nil
            link.invalidate()
        }
    }
    
    @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
        if self.side <= 0.0 {
            return
        }
        switch recognizer.state {
        case .began:
            if !self.look.isDual {
                return
            }
            self.dragStart = self.look.windowCenter(at: CACurrentMediaTime())
            recognizer.setTranslation(CGPoint(), in: self)
            self.updateLook { $0.startDrag(time: $1) }
        case .changed:
            let translation = recognizer.translation(in: self)
            let position = CGPoint(x: self.dragStart.x + translation.x / self.side, y: self.dragStart.y + translation.y / self.side)
            self.updateLook { look, _ in look.updateDrag(position) }
        case .ended, .cancelled:
            let velocity = recognizer.velocity(in: self)
            let side = self.side
            self.updateLook { $0.endDrag(velocity: CGPoint(x: velocity.x / side, y: velocity.y / side), time: $1) }
        default:
            break
        }
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state, self.windowContains(recognizer.location(in: self)) {
            self.windowTapped?()
        }
    }
}
