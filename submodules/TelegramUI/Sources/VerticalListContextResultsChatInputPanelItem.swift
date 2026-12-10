import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import RadialStatusNode
import PhotoResources
import StickerResources
import UniversalMediaPlayer
import TelegramAudio

final class VerticalListContextResultsChatInputPanelItem: ListViewItem {
    var neighborDescriptor: AnyEquatable {
        return AnyEquatable.noNeighborInfluence
    }

    fileprivate let engine: TelegramEngine
    fileprivate let theme: PresentationTheme
    fileprivate let result: ChatContextResult
    fileprivate let resultSelected: (ChatContextResult, ASDisplayNode, CGRect) -> Bool
    /// AlkuGram: plays an audio result in place, as the macOS client does; nil leaves every row as it was.
    fileprivate let audioPreview: ContextResultAudioPreview?

    let selectable: Bool = true

    public init(engine: TelegramEngine, theme: PresentationTheme, result: ChatContextResult, audioPreview: ContextResultAudioPreview? = nil, resultSelected: @escaping (ChatContextResult, ASDisplayNode, CGRect) -> Bool) {
        self.engine = engine
        self.theme = theme
        self.result = result
        self.audioPreview = audioPreview
        self.resultSelected = resultSelected
    }
    
    public func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let configure = { () -> Void in
            let node = VerticalListContextResultsChatInputPanelItemNode()
            
            let nodeLayout = node.asyncLayout()
            let (top, bottom) = (neighbors.previous != nil, neighbors.next != nil)
            let (layout, apply) = nodeLayout(self, params, top, bottom)
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(.None) })
                })
            }
        }
        if Thread.isMainThread {
            async {
                configure()
            }
        } else {
            configure()
        }
    }
    
    public func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? VerticalListContextResultsChatInputPanelItemNode {
                let nodeLayout = nodeValue.asyncLayout()
                
                async {
                    let (top, bottom) = (neighbors.previous != nil, neighbors.next != nil)
                    
                    let (layout, apply) = nodeLayout(self, params, top, bottom)
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply(animation)
                        })
                    }
                }
            } else {
                assertionFailure()
            }
        }
    }
}

private let titleFont = Font.medium(16.0)
private let textFont = Font.regular(15.0)
private let iconFont = Font.medium(25.0)
private let iconTextBackgroundImage = generateStretchableFilledCircleImage(radius: 2.0, color: UIColor(rgb: 0xdfdfdf))

final class VerticalListContextResultsChatInputPanelItemNode: ListViewItemNode {
    static let itemHeight: CGFloat = 75.0
    
    private let iconTextBackgroundNode: ASImageNode
    private let iconTextNode: TextNode
    private let iconImageNode: TransformImageNode
    private let titleNode: TextNode
    private let textNode: TextNode
    private let separatorNode: ASDisplayNode
    private let highlightedBackgroundNode: ASDisplayNode
    private var statusDisposable = MetaDisposable()
    private let statusNode: RadialStatusNode = RadialStatusNode(backgroundNodeColor: UIColor(white: 0.0, alpha: 0.5))
    private var resourceStatus: EngineMediaResource.FetchStatus?

    private var currentIconImageResource: TelegramMediaResource?
    
    private var item: VerticalListContextResultsChatInputPanelItem?
    
    /// AlkuGram: the play / pause button an audio result shows in place of its picture.
    private var playButton: HighlightableButtonNode?
    private var playButtonIsPlaying = false
    private let playingDisposable = MetaDisposable()
    
    init() {
        self.titleNode = TextNode()
        self.textNode = TextNode()
        
        self.separatorNode = ASDisplayNode()
        self.separatorNode.isLayerBacked = true
        
        self.highlightedBackgroundNode = ASDisplayNode()
        self.highlightedBackgroundNode.isLayerBacked = true
        
        self.iconTextBackgroundNode = ASImageNode()
        self.iconTextBackgroundNode.isLayerBacked = true
        self.iconTextBackgroundNode.displaysAsynchronously = false
        self.iconTextBackgroundNode.displayWithoutProcessing = true
        
        self.iconTextNode = TextNode()
        self.iconTextNode.isUserInteractionEnabled = false
        
        self.iconImageNode = TransformImageNode()
        self.iconImageNode.contentAnimations = [.subsequentUpdates]
        self.iconImageNode.isLayerBacked = !smartInvertColorsEnabled()
        self.iconImageNode.displaysAsynchronously = false
        
        super.init(layerBacked: false)
        
        self.addSubnode(self.separatorNode)
        
        self.addSubnode(self.iconImageNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.textNode)
        self.addSubnode(self.statusNode)
    }
    
    deinit {
        statusDisposable.dispose()
        playingDisposable.dispose()
    }
    
    override public func layoutForParams(_ params: ListViewItemLayoutParams, item: ListViewItem, neighbors: ListViewItemNeighbors) {
        if let item = item as? VerticalListContextResultsChatInputPanelItem {
            let doLayout = self.asyncLayout()
            let merged = (top: neighbors.previous != nil, bottom: neighbors.next != nil)
            let (layout, apply) = doLayout(item, params, merged.top, merged.bottom)
            self.contentSize = layout.contentSize
            self.insets = layout.insets
            apply(.None)
        }
    }
    
    func asyncLayout() -> (_ item: VerticalListContextResultsChatInputPanelItem, _ params: ListViewItemLayoutParams, _ mergedTop: Bool, _ mergedBottom: Bool) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation) -> Void) {
        let makeTitleLayout = TextNode.asyncLayout(self.titleNode)
        let makeTextLayout = TextNode.asyncLayout(self.textNode)
        let iconTextMakeLayout = TextNode.asyncLayout(self.iconTextNode)
        let iconImageLayout = self.iconImageNode.asyncLayout()
        let currentIconImageResource = self.currentIconImageResource
        
        return { [weak self] item, params, mergedTop, mergedBottom in
            let leftInset: CGFloat = 80.0 + params.leftInset
            let rightInset: CGFloat = 10.0 + params.rightInset
            
            let applyIconTextBackgroundImage = iconTextBackgroundImage
            
            var titleString: NSAttributedString?
            var textString: NSAttributedString?
            var iconText: NSAttributedString?
            
            var updateIconImageSignal: Signal<(TransformImageArguments) -> DrawingContext?, NoError>?
            var updatedStatusSignal: Signal<EngineMediaResource.FetchStatus, NoError>?

            if let title = item.result.title {
                titleString = NSAttributedString(string: title, font: titleFont, textColor: item.theme.list.itemPrimaryTextColor)
            }
            
            if let text = item.result.description {
                textString = NSAttributedString(string: text, font: textFont, textColor: item.theme.list.itemSecondaryTextColor)
            }
            
            var imageResource: TelegramMediaResource?
            var stickerFile: TelegramMediaFile?
            switch item.result {
                case let .externalReference(externalReference):
                    if let thumbnail = externalReference.thumbnail {
                        imageResource = thumbnail.resource
                    }
                    var selectedUrl: String?
                    if let url = externalReference.url {
                        selectedUrl = url
                    } else if let content = externalReference.content {
                        if let resource = content.resource as? HttpReferenceMediaResource {
                            selectedUrl = resource.url
                        } else if let resource = content.resource as? WebFileReferenceMediaResource {
                            selectedUrl = resource.url
                        }
                    }
                    if let selectedUrl = selectedUrl, let parsedUrl = URL(string: selectedUrl) {
                        if let host = parsedUrl.host, !host.isEmpty {
                            iconText = NSAttributedString(string: String(host[..<host.index(after: host.startIndex)].uppercased()), font: iconFont, textColor: UIColor.white)
                        }
                    }
                case let .internalReference(internalReference):
                    if let image = internalReference.image {
                        imageResource = imageRepresentationLargerThan(image.representations, size: PixelDimensions(width: 200, height: 200))?.resource
                    } else if let file = internalReference.file {
                        if file.isSticker {
                            stickerFile = file
                            imageResource = file.resource
                        } else {
                            imageResource = smallestImageRepresentation(file.previewRepresentations)?.resource
                        }
                    }
            }
            
            if iconText == nil {
                if let title = item.result.title, !title.isEmpty {
                    let titleText = String(title[..<title.index(after: title.startIndex)].uppercased())
                    iconText = NSAttributedString(string: titleText, font: iconFont, textColor: UIColor.white)
                }
            }
            
            let audioReference = item.audioPreview != nil ? contextResultAudioReference(item.result) : nil
            if audioReference != nil {
                imageResource = nil
                stickerFile = nil
                iconText = nil
            }
            
            var iconImageApply: (() -> Void)?
            if let imageResource = imageResource {
                let boundingSize = CGSize(width: 55.0, height: 55.0)
                let iconSize: CGSize
                if let stickerFile = stickerFile, let dimensions = stickerFile.dimensions {
                    iconSize = dimensions.cgSize.fitted(boundingSize)
                } else {
                    iconSize = boundingSize
                }
                let imageCorners = ImageCorners(topLeft: .Corner(2.0), topRight: .Corner(2.0), bottomLeft: .Corner(2.0), bottomRight: .Corner(2.0))
                let arguments = TransformImageArguments(corners: imageCorners, imageSize: iconSize, boundingSize: boundingSize, intrinsicInsets: UIEdgeInsets())
                iconImageApply = iconImageLayout(arguments)
                
                updatedStatusSignal = item.engine.resources.status(resource: EngineMediaResource(imageResource))
            }
            
            var updatedIconImageResource = false
            if let currentIconImageResource = currentIconImageResource, let imageResource = imageResource {
                if !currentIconImageResource.isEqual(to: imageResource) {
                    updatedIconImageResource = true
                }
            } else if (currentIconImageResource != nil) != (imageResource != nil) {
                updatedIconImageResource = true
            }
            
            if updatedIconImageResource {
                if let imageResource = imageResource {
                    if let stickerFile = stickerFile {
                        updateIconImageSignal = chatMessageSticker(account: item.engine.account, userLocation: .other, file: stickerFile, small: false, fetched: true)
                    } else {
                        let tmpRepresentation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 55, height: 55), resource: imageResource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
                        let tmpImage = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 0), representations: [tmpRepresentation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                        updateIconImageSignal = chatWebpageSnippetPhoto(account: item.engine.account, userLocation: .other, photoReference: .standalone(media: tmpImage))
                    }
                } else {
                    updateIconImageSignal = .complete()
                }
            }
            
            let (titleLayout, titleApply) = makeTitleLayout(TextNodeLayoutArguments(attributedString: titleString, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset, height: 100.0), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            let (textLayout, textApply) = makeTextLayout(TextNodeLayoutArguments(attributedString: textString, backgroundColor: nil, maximumNumberOfLines: 2, truncationType: .end, constrainedSize: CGSize(width: params.width - leftInset - rightInset, height: 100.0), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            let (iconTextLayout, iconTextApply) = iconTextMakeLayout(TextNodeLayoutArguments(attributedString: iconText, backgroundColor: nil, maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: 38.0, height: CGFloat.infinity), alignment: .natural, cutout: nil, insets: UIEdgeInsets()))
            
            var titleFrame: CGRect?
            if let _ = titleString {
                titleFrame = CGRect(origin: CGPoint(x: leftInset, y: 9.0), size: titleLayout.size)
            }
            
            var textFrame: CGRect?
            if let _ = textString {
                var topOffset: CGFloat = 9.0
                if let titleFrame = titleFrame {
                    topOffset = titleFrame.maxY + 1.0
                }
                textFrame = CGRect(origin: CGPoint(x: leftInset, y: topOffset), size: textLayout.size)
            }
            
            let nodeLayout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: VerticalListContextResultsChatInputPanelItemNode.itemHeight), insets: UIEdgeInsets())
            
            return (nodeLayout, { animation in
                if let strongSelf = self {
                    strongSelf.item = item
                    
                    strongSelf.separatorNode.backgroundColor = item.theme.list.itemPlainSeparatorColor
                    strongSelf.highlightedBackgroundNode.backgroundColor = item.theme.list.itemHighlightedBackgroundColor
                    
                    let _ = titleApply()
                    let _ = textApply()
                    
                    if let titleFrame = titleFrame {
                        strongSelf.titleNode.frame = titleFrame
                    }
                    if let textFrame = textFrame {
                        strongSelf.textNode.frame = textFrame
                    }
                    
                    let iconFrame = CGRect(origin: CGPoint(x: params.leftInset + 12.0, y: 11.0), size: CGSize(width: 55.0, height: 55.0))
                    strongSelf.iconTextNode.frame = CGRect(origin: CGPoint(x: iconFrame.minX + floor((55.0 - iconTextLayout.size.width) / 2.0), y: iconFrame.minY + floor((55.0 - iconTextLayout.size.height) / 2.0) + 2.0), size: iconTextLayout.size)
                    
                    let _ = iconTextApply()
                    
                    strongSelf.currentIconImageResource = imageResource
                    
                    if let iconImageApply = iconImageApply {
                        if let updateImageSignal = updateIconImageSignal {
                            strongSelf.iconImageNode.setSignal(updateImageSignal)
                        }
                        
                        if strongSelf.iconImageNode.supernode == nil {
                            strongSelf.addSubnode(strongSelf.iconImageNode)
                        }
                        
                        strongSelf.iconImageNode.frame = iconFrame
                        
                        iconImageApply()
                        
                        if strongSelf.iconTextBackgroundNode.supernode != nil {
                            strongSelf.iconTextBackgroundNode.removeFromSupernode()
                        }
                        if strongSelf.iconTextNode.supernode != nil {
                            strongSelf.iconTextNode.removeFromSupernode()
                        }
                    } else if audioReference != nil {
                        strongSelf.iconImageNode.removeFromSupernode()
                        strongSelf.iconTextBackgroundNode.removeFromSupernode()
                        strongSelf.iconTextNode.removeFromSupernode()
                    } else if strongSelf.iconImageNode.supernode != nil {
                        strongSelf.iconImageNode.removeFromSupernode()
                        
                        if strongSelf.iconTextBackgroundNode.supernode == nil {
                            strongSelf.iconTextBackgroundNode.image = applyIconTextBackgroundImage
                            strongSelf.addSubnode(strongSelf.iconTextBackgroundNode)
                        }
                        strongSelf.iconTextBackgroundNode.frame = iconFrame
                        if strongSelf.iconTextNode.supernode == nil {
                            strongSelf.addSubnode(strongSelf.iconTextNode)
                        }
                    }
                    
                    strongSelf.updatePlayButton(item: item, audioReference: audioReference, iconFrame: iconFrame)
                    
                    strongSelf.separatorNode.isHidden = !mergedBottom
                    
                    animation.animator.updateFrame(layer: strongSelf.separatorNode.layer, frame: CGRect(origin: CGPoint(x: leftInset, y: nodeLayout.contentSize.height - UIScreenPixel), size: CGSize(width: params.width - leftInset, height: UIScreenPixel)), completion: nil)
                    
                    strongSelf.highlightedBackgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: params.width, height: nodeLayout.size.height + UIScreenPixel))
                    
                    let progressSize = CGSize(width: 24.0, height: 24.0)
                    let progressFrame = CGRect(origin: CGPoint(x: iconFrame.minX + floorToScreenPixels((iconFrame.width - progressSize.width) / 2.0), y: iconFrame.minY + floorToScreenPixels((iconFrame.height - progressSize.height) / 2.0)), size: progressSize)
                    
                    if let updatedStatusSignal = updatedStatusSignal {
                        strongSelf.statusDisposable.set((updatedStatusSignal |> deliverOnMainQueue).startStrict(next: { [weak strongSelf] status in
                            displayLinkDispatcher.dispatch {
                                if let strongSelf = strongSelf {
                                    strongSelf.resourceStatus = status
                                    
                                    strongSelf.statusNode.frame = progressFrame
                                    
                                    let state: RadialStatusNodeState
                                    let statusForegroundColor: UIColor = .white
                                    
                                    switch status {
                                    case let .Fetching(_, progress):
                                        state = RadialStatusNodeState.progress(color: statusForegroundColor, lineWidth: nil, value: CGFloat(max(progress, 0.2)), cancelEnabled: false, animateRotation: true)
                                    case .Remote, .Paused:
                                        state = .download(statusForegroundColor)
                                    case .Local:
                                        state = .none
                                    }
                                    
                                    
                                    strongSelf.statusNode.transitionToState(state, completion: { })
                                }
                            }
                        }))
                    } else {
                        strongSelf.statusNode.transitionToState(.none, completion: { })
                    }
                }
            })
        }
    }
    
    private func updatePlayButton(item: VerticalListContextResultsChatInputPanelItem, audioReference: MediaResourceReference?, iconFrame: CGRect) {
        guard let audioPreview = item.audioPreview, audioReference != nil else {
            self.playButton?.removeFromSupernode()
            self.playButton = nil
            self.playingDisposable.set(nil)
            return
        }
        let playButton: HighlightableButtonNode
        if let current = self.playButton {
            playButton = current
        } else {
            playButton = HighlightableButtonNode()
            playButton.addTarget(self, action: #selector(self.playPressed), forControlEvents: .touchUpInside)
            self.addSubnode(playButton)
            self.playButton = playButton
        }
        let buttonSize: CGFloat = 50.0
        playButton.frame = CGRect(x: iconFrame.midX - buttonSize / 2.0, y: iconFrame.midY - buttonSize / 2.0, width: buttonSize, height: buttonSize)
        let color = item.theme.list.itemCheckColors.fillColor
        let foreground = item.theme.list.itemCheckColors.foregroundColor
        let update: (Bool) -> Void = { [weak self, weak playButton] isPlaying in
            guard let self, let playButton else {
                return
            }
            self.playButtonIsPlaying = isPlaying
            playButton.setImage(contextResultPlayButtonImage(color: color, foreground: foreground, isPlaying: isPlaying, size: buttonSize), for: .normal)
        }
        update(false)
        let resultId = item.result.id
        self.playingDisposable.set((audioPreview.playingResultId
        |> map { $0 == resultId }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { isPlaying in
            update(isPlaying)
        }))
    }
    
    @objc private func playPressed() {
        guard let item = self.item, let audioPreview = item.audioPreview, let reference = contextResultAudioReference(item.result) else {
            return
        }
        audioPreview.toggle(resultId: item.result.id, resourceReference: reference)
    }
    
    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        
        if highlighted {
            self.highlightedBackgroundNode.alpha = 1.0
            if self.highlightedBackgroundNode.supernode == nil {
                //self.insertSubnode(self.highlightedBackgroundNode, aboveSubnode: self.separatorNode)
            }
        } else {
            if self.highlightedBackgroundNode.supernode != nil {
                if animated {
                    self.highlightedBackgroundNode.layer.animateAlpha(from: self.highlightedBackgroundNode.alpha, to: 0.0, duration: 0.4, completion: { [weak self] completed in
                        if let strongSelf = self {
                            if completed {
                                strongSelf.highlightedBackgroundNode.removeFromSupernode()
                            }
                        }
                    })
                    self.highlightedBackgroundNode.alpha = 0.0
                } else {
                    self.highlightedBackgroundNode.removeFromSupernode()
                }
            }
        }
    }
    
    override func selected() {
        guard let item = self.item else {
            return
        }
        let _ = item.resultSelected(item.result, self, self.bounds)
    }
}

/// AlkuGram: the audio a result carries, when it is one: a bot's voice or music file, or a web file of an audio type
/// (`@sounds` answers with those).
private func contextResultAudioReference(_ result: ChatContextResult) -> MediaResourceReference? {
    switch result {
    case let .internalReference(internalReference):
        if let file = internalReference.file, file.isVoice || file.isMusic || file.isInstantVideo == false && file.mimeType.hasPrefix("audio/") {
            return AnyMediaReference.standalone(media: file).resourceReference(file.resource)
        }
    case let .externalReference(externalReference):
        if let content = externalReference.content, externalReference.type == "audio" || externalReference.type == "voice" || content.mimeType.hasPrefix("audio/") {
            return .standalone(resource: content.resource)
        }
    }
    return nil
}

private func contextResultPlayButtonImage(color: UIColor, foreground: UIColor, isPlaying: Bool, size: CGFloat) -> UIImage? {
    return generateImage(CGSize(width: size, height: size), rotatedContext: { canvasSize, context in
        context.clear(CGRect(origin: CGPoint(), size: canvasSize))
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: CGRect(origin: CGPoint(), size: canvasSize))
        context.setFillColor(foreground.cgColor)
        let center = CGPoint(x: canvasSize.width / 2.0, y: canvasSize.height / 2.0)
        if isPlaying {
            let barWidth: CGFloat = 5.0
            let barHeight: CGFloat = 18.0
            let gap: CGFloat = 5.0
            let left = UIBezierPath(roundedRect: CGRect(x: center.x - gap / 2.0 - barWidth, y: center.y - barHeight / 2.0, width: barWidth, height: barHeight), cornerRadius: 1.5)
            let right = UIBezierPath(roundedRect: CGRect(x: center.x + gap / 2.0, y: center.y - barHeight / 2.0, width: barWidth, height: barHeight), cornerRadius: 1.5)
            context.addPath(left.cgPath)
            context.addPath(right.cgPath)
            context.fillPath()
        } else {
            let height: CGFloat = 20.0
            let width: CGFloat = 17.0
            let originX = center.x - width / 2.0 + 2.0
            context.move(to: CGPoint(x: originX, y: center.y - height / 2.0))
            context.addLine(to: CGPoint(x: originX + width, y: center.y))
            context.addLine(to: CGPoint(x: originX, y: center.y + height / 2.0))
            context.closePath()
            context.fillPath()
        }
    })
}

/// AlkuGram: plays one inline result's audio at a time, in the results panel, as the macOS client does. A second tap
/// on the same row pauses it; another row's tap moves to that row; the audio ending, the panel closing or a result
/// being sent stops it.
final class ContextResultAudioPreview {
    private let engine: TelegramEngine
    private let audioSession: ManagedAudioSession
    private var player: MediaPlayer?
    private var currentResultId: String?
    private var isPaused = false
    private let playingResultIdValue = ValuePromise<String?>(nil, ignoreRepeated: true)
    
    var playingResultId: Signal<String?, NoError> {
        return self.playingResultIdValue.get()
    }
    
    init(engine: TelegramEngine, audioSession: ManagedAudioSession) {
        self.engine = engine
        self.audioSession = audioSession
    }
    
    deinit {
        self.player?.pause()
    }
    
    func toggle(resultId: String, resourceReference: MediaResourceReference) {
        if let player = self.player, self.currentResultId == resultId {
            if self.isPaused {
                self.isPaused = false
                player.play()
                self.playingResultIdValue.set(resultId)
            } else {
                self.isPaused = true
                player.pause()
                self.playingResultIdValue.set(nil)
            }
            return
        }
        self.stop()
        let player = MediaPlayer(audioSessionManager: self.audioSession, postbox: self.engine.account.postbox, userLocation: .other, userContentType: .audio, resourceReference: resourceReference, streamable: .conservative, video: false, preferSoftwareDecoding: false, enableSound: true, fetchAutomatically: true)
        player.actionAtEnd = .action({ [weak self] in
            Queue.mainQueue().async {
                guard let self, self.currentResultId == resultId else {
                    return
                }
                self.stop()
            }
        })
        self.player = player
        self.currentResultId = resultId
        self.isPaused = false
        player.play()
        self.playingResultIdValue.set(resultId)
    }
    
    func stop() {
        self.player?.pause()
        self.player = nil
        self.currentResultId = nil
        self.isPaused = false
        self.playingResultIdValue.set(nil)
    }
}
