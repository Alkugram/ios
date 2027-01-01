import Foundation
import UIKit
import AVFoundation
import Display
import RoundVideoShape

final class ResultPreviewView: UIView {
    let composition: AVComposition
    
    let player: AVPlayer
    let playerLayer: AVPlayerLayer
    
    /// AlkuGram: a recording with a look of its own is shown as its receivers will see it.
    private final class ShapedContent {
        let playback: RoundVideoResultPlayback
        let stage: RoundVideoStage
        let secondaryPlayerLayer: AVPlayerLayer
        var link: SharedDisplayLinkDriver.Link?
        var readyObservation: NSKeyValueObservation?
        
        init(playback: RoundVideoResultPlayback, stage: RoundVideoStage, secondaryPlayerLayer: AVPlayerLayer) {
            self.playback = playback
            self.stage = stage
            self.secondaryPlayerLayer = secondaryPlayerLayer
        }
        
        deinit {
            self.link?.invalidate()
        }
    }
    private var display: ShapedContent?
    /// Its picture is there: what it covers can go. Only for a recording with a look of its own.
    var onReady: () -> Void = {}
    
    var didPlayToEndTimeObserver: NSObjectProtocol?
    
    var trimRange: Range<Double>? {
        didSet {
            if let trimRange = self.trimRange {
                self.player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: trimRange.upperBound, preferredTimescale: CMTimeScale(1000))
            } else {
                self.player.currentItem?.forwardPlaybackEndTime = .invalid
            }
        }
    }
    
    var onLoop: () -> Void = {}
    var isMuted = true {
        didSet {
            self.player.isMuted = self.isMuted
        }
    }
    
    init(composition: AVComposition, playback: RoundVideoResultPlayback?) {
        self.composition = composition
        
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = playback?.videoComposition
        self.player = AVPlayer(playerItem: item)
        self.player.isMuted = true
        
        self.playerLayer = AVPlayerLayer(player: self.player)
        
        super.init(frame: .zero)
        
        if let playback {
            self.setupDisplay(playback: playback)
        } else {
            self.clipsToBounds = true
            self.layer.addSublayer(self.playerLayer)
        }
        
        self.didPlayToEndTimeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name.AVPlayerItemDidPlayToEndTime, object: self.player.currentItem, queue: nil, using: { [weak self] notification in
            guard let self else {
                return
            }
            var start: Double = 0.0
            if let trimRange = self.trimRange {
                start = trimRange.lowerBound
            }
            self.player.pause()
            self.seek(to: start, andPlay: true)
            
            self.onLoop()
        })
        
        self.player.play()
    }
    
    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        if let didPlayToEndTimeObserver = self.didPlayToEndTimeObserver {
            NotificationCenter.default.removeObserver(didPlayToEndTimeObserver)
        }
    }
    
    func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
        if !apply {
            self.player.pause()
        } else {
            self.trimRange = start..<end
        }
        let seekTo: Double
        if updatedEnd && !apply {
            seekTo = end
        } else {
            seekTo = start
        }
        self.seek(to: seekTo, andPlay: apply)
    }
    
    func play() {
        self.player.play()
    }
    
    func pause() {
        self.player.pause()
    }
    
    private var targetTimePosition: (CMTime, Bool)?
    private var updatingTimePosition = false
    func seek(to seconds: Double, andPlay play: Bool) {
        let position = CMTime(seconds: seconds, preferredTimescale: CMTimeScale(1000.0))
        self.targetTimePosition = (position, play)
        
        if !self.updatingTimePosition {
            self.updateVideoTimePosition()
        }
    }
    
    private func updateVideoTimePosition() {
        guard let (targetPosition, _) = self.targetTimePosition else {
            return
        }
        self.updatingTimePosition = true
        
        self.player.seek(to: targetPosition, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { [weak self] _ in
            if let self {
                if let (currentTargetPosition, play) = self.targetTimePosition, currentTargetPosition == targetPosition {
                    self.updatingTimePosition = false
                    self.targetTimePosition = nil
                    
                    if play {
                        self.player.play()
                    }
                } else {
                    self.updateVideoTimePosition()
                }
            }
        })
    }
    
    private func setupDisplay(playback: RoundVideoResultPlayback) {
        let layers = (0 ..< 4).map { _ in SimpleLayer() }
        for contentLayer in [layers[1], layers[3]] {
            contentLayer.anchorPoint = CGPoint()
        }
        let secondaryPlayerLayer = AVPlayerLayer(player: self.player)
        for playerLayer in [self.playerLayer, secondaryPlayerLayer] {
            playerLayer.videoGravity = .resize
        }
        layers[0].addSublayer(layers[1])
        layers[1].addSublayer(self.playerLayer)
        layers[2].addSublayer(layers[3])
        layers[3].addSublayer(secondaryPlayerLayer)
        let stage = RoundVideoStage(primaryLayer: layers[0], primaryContentLayer: layers[1], secondaryLayer: layers[2], secondaryContentLayer: layers[3])
        for layer in [layers[0], layers[2]] + stage.decorationLayers {
            self.layer.addSublayer(layer)
        }
        
        let display = ShapedContent(playback: playback, stage: stage, secondaryPlayerLayer: secondaryPlayerLayer)
        self.display = display
        display.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
            self?.updateDisplay()
        })
        display.readyObservation = self.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new], changeHandler: { [weak self] layer, _ in
            if layer.isReadyForDisplay {
                DispatchQueue.main.async {
                    self?.onReady()
                }
            }
        })
    }
    
    private func updateDisplay() {
        guard let display = self.display else {
            return
        }
        let time = self.player.currentTime().seconds
        let state = display.playback.timeline.state(at: time.isFinite ? time : 0.0)
        display.stage.update(state: state, frameSize: display.playback.frameSize, side: self.bounds.width, contentSizeUpdated: { contentSize in
            self.playerLayer.frame = CGRect(origin: CGPoint(), size: contentSize)
            display.secondaryPlayerLayer.frame = CGRect(origin: CGPoint(), size: contentSize)
        })
    }
    
    override func layoutSubviews() {
        if self.display != nil {
            self.updateDisplay()
        } else {
            self.playerLayer.frame = self.bounds
            self.layer.cornerRadius = self.bounds.width * 0.5
        }
    }
}
