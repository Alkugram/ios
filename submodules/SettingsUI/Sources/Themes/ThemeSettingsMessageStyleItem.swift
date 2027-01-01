import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import TelegramPresentationData
import ItemListUI

/// AlkuGram: whether chats show messages in bubbles, as two pictures of a chat to choose from, like in Telegram for iOS 13.6.
final class ThemeSettingsMessageStyleItem: ListViewItem, ItemListItem {
    let theme: PresentationTheme
    let plainTitle: String
    let bubblesTitle: String
    let hasBubbles: Bool
    let sectionId: ItemListSectionId
    let updated: (Bool) -> Void
    let tag: ItemListItemTag?
    
    init(theme: PresentationTheme, plainTitle: String, bubblesTitle: String, hasBubbles: Bool, sectionId: ItemListSectionId, updated: @escaping (Bool) -> Void, tag: ItemListItemTag? = nil) {
        self.theme = theme
        self.plainTitle = plainTitle
        self.bubblesTitle = bubblesTitle
        self.hasBubbles = hasBubbles
        self.sectionId = sectionId
        self.updated = updated
        self.tag = tag
    }
    
    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = ThemeSettingsMessageStyleItemNode()
            let (layout, apply) = node.asyncLayout()(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
            
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            
            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply() })
                })
            }
        }
    }
    
    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            if let nodeValue = node() as? ThemeSettingsMessageStyleItemNode {
                let makeLayout = nodeValue.asyncLayout()
                
                async {
                    let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                    Queue.mainQueue().async {
                        completion(layout, { _ in
                            apply()
                        })
                    }
                }
            }
        }
    }
}

/// A chat drawn with lines: two messages, with their bubbles or without.
private final class MessageStyleCardView: UIView {
    static let size = CGSize(width: 106.5, height: 71.0)
    static let outlineInset: CGFloat = 4.0
    
    private struct Row {
        var avatarCenter: CGPoint
        var bubble: CGRect?
        /// The name, then the text.
        var lines: [CGRect]
    }
    
    private final class RowLayers {
        let avatar = SimpleLayer()
        let bubble = SimpleLayer()
        let lines: [SimpleLayer]
        
        init(lineCount: Int) {
            self.lines = (0 ..< lineCount).map { _ in SimpleLayer() }
        }
    }
    
    private let hasBubbles: Bool
    private let fillLayer = SimpleLayer()
    private let outlineLayer = SimpleLayer()
    private let rows: [Row]
    private var rowLayers: [RowLayers] = []
    
    init(hasBubbles: Bool) {
        self.hasBubbles = hasBubbles
        
        func line(_ y: CGFloat, _ width: CGFloat) -> CGRect {
            return CGRect(x: 30.5, y: y, width: width, height: 3.0)
        }
        if hasBubbles {
            self.rows = [
                Row(avatarCenter: CGPoint(x: 16.0, y: 25.5), bubble: CGRect(x: 25.5, y: 10.0, width: 71.0, height: 21.5), lines: [line(13.0, 20.0), line(19.0, 60.5), line(25.0, 40.0)]),
                Row(avatarCenter: CGPoint(x: 16.0, y: 55.5), bubble: CGRect(x: 25.5, y: 40.0, width: 63.0, height: 21.5), lines: [line(43.0, 15.5), line(49.0, 53.0), line(55.0, 34.5)])
            ]
        } else {
            self.rows = [
                Row(avatarCenter: CGPoint(x: 16.0, y: 20.5), bubble: nil, lines: [line(14.5, 20.5), line(20.5, 65.5), line(26.0, 45.0)]),
                Row(avatarCenter: CGPoint(x: 16.0, y: 47.5), bubble: nil, lines: [line(42.0, 15.5), line(47.5, 58.0), line(53.0, 39.0)])
            ]
        }
        
        super.init(frame: CGRect(origin: CGPoint(), size: MessageStyleCardView.size))
        
        self.isUserInteractionEnabled = false
        
        self.fillLayer.frame = self.bounds
        self.fillLayer.cornerRadius = 17.0
        self.fillLayer.cornerCurve = .continuous
        self.layer.addSublayer(self.fillLayer)
        
        let outset = MessageStyleCardView.outlineInset
        self.outlineLayer.frame = self.bounds.insetBy(dx: -outset, dy: -outset)
        self.outlineLayer.cornerRadius = 17.0 + outset
        self.outlineLayer.cornerCurve = .continuous
        self.outlineLayer.borderWidth = 2.0
        self.layer.addSublayer(self.outlineLayer)
        
        for row in self.rows {
            let layers = RowLayers(lineCount: row.lines.count)
            layers.avatar.frame = CGRect(x: row.avatarCenter.x - 5.75, y: row.avatarCenter.y - 5.75, width: 11.5, height: 11.5)
            layers.avatar.cornerRadius = 5.75
            self.layer.addSublayer(layers.avatar)
            if let bubble = row.bubble {
                // They grow from the avatar's side.
                layers.bubble.anchorPoint = CGPoint(x: 0.0, y: 1.0)
                layers.bubble.frame = bubble
                layers.bubble.cornerRadius = 5.5
                self.layer.addSublayer(layers.bubble)
            }
            for (i, line) in row.lines.enumerated() {
                layers.lines[i].anchorPoint = CGPoint(x: 0.0, y: 0.5)
                layers.lines[i].frame = line
                layers.lines[i].cornerRadius = 1.5
                self.layer.addSublayer(layers.lines[i])
            }
            self.rowLayers.append(layers)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(theme: PresentationTheme, isSelected: Bool, transition: ComponentTransition) {
        let neutral = theme.list.itemPrimaryTextColor
        let accent = theme.list.itemAccentColor
        let background = theme.list.itemBlocksBackgroundColor
        
        let fill: UIColor
        if self.hasBubbles {
            fill = isSelected ? accent.withMultipliedAlpha(0.2) : neutral.withMultipliedAlpha(0.1)
        } else {
            fill = isSelected ? accent.withMultipliedAlpha(0.07) : neutral.withMultipliedAlpha(0.03)
        }
        let content = isSelected ? accent.withMultipliedAlpha(0.6) : neutral.withMultipliedAlpha(0.3)
        
        transition.setBackgroundColor(layer: self.fillLayer, color: fill)
        self.outlineLayer.borderColor = accent.cgColor
        transition.setAlpha(layer: self.outlineLayer, alpha: isSelected ? 1.0 : 0.0)
        for layers in self.rowLayers {
            transition.setBackgroundColor(layer: layers.avatar, color: self.hasBubbles ? background : content)
            transition.setBackgroundColor(layer: layers.bubble, color: background)
            for line in layers.lines {
                transition.setBackgroundColor(layer: line, color: content)
            }
        }
    }
    
    /// The messages come in one after the other.
    func animateSelection() {
        for (i, layers) in self.rowLayers.enumerated() {
            let delay = Double(i) * 0.1
            if let bubble = self.rows[i].bubble {
                layers.bubble.animateSpring(from: NSValue(cgSize: CGSize(width: bubble.width * 0.35, height: 9.0)), to: NSValue(cgSize: bubble.size), keyPath: "bounds.size", duration: 0.55, delay: delay, damping: 110.0)
            }
            for (j, line) in layers.lines.enumerated() {
                let width = self.rows[i].lines[j].width
                let lineDelay = delay + (self.hasBubbles ? 0.14 : 0.0) + Double(j) * 0.05
                line.animateSpring(from: NSValue(cgSize: CGSize(width: 0.0, height: 3.0)), to: NSValue(cgSize: CGSize(width: width, height: 3.0)), keyPath: "bounds.size", duration: 0.5, delay: lineDelay, damping: 110.0)
            }
        }
    }
}

final class ThemeSettingsMessageStyleItemNode: ListViewItemNode, ItemListItemNode {
    private let backgroundNode: ASDisplayNode
    private let topStripeNode: ASDisplayNode
    private let bottomStripeNode: ASDisplayNode
    private let maskNode: ASImageNode
    private let containerNode: ASDisplayNode
    
    private var cards: [MessageStyleCardView] = []
    private var titleLabels: [UILabel] = []
    /// The chosen title's pill, over the titles; its own titles stay in place while it slides.
    private var pillView: UIView?
    private var pillContentView: UIView?
    private var pillLabels: [UILabel] = []
    private var areaNodes: [AccessibilityAreaNode] = []
    
    private var item: ThemeSettingsMessageStyleItem?
    private var width: CGFloat?
    
    var tag: ItemListItemTag? {
        return self.item?.tag
    }
    
    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.topStripeNode = ASDisplayNode()
        self.topStripeNode.isLayerBacked = true
        self.bottomStripeNode = ASDisplayNode()
        self.bottomStripeNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.containerNode = ASDisplayNode()
        
        super.init(layerBacked: false)
        
        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.topStripeNode)
        self.addSubnode(self.bottomStripeNode)
        self.addSubnode(self.maskNode)
        self.addSubnode(self.containerNode)
        
        for i in 0 ..< 2 {
            let areaNode = AccessibilityAreaNode()
            areaNode.activate = { [weak self] in
                self?.select(hasBubbles: i == 1)
                return true
            }
            self.areaNodes.append(areaNode)
            self.addSubnode(areaNode)
        }
    }
    
    override func didLoad() {
        super.didLoad()
        
        let container = self.containerNode.view
        for i in 0 ..< 2 {
            let card = MessageStyleCardView(hasBubbles: i == 1)
            container.addSubview(card)
            self.cards.append(card)
            let label = UILabel()
            container.addSubview(label)
            self.titleLabels.append(label)
        }
        let pillView = UIView()
        pillView.clipsToBounds = true
        pillView.layer.cornerRadius = 14.0
        container.addSubview(pillView)
        let pillContentView = UIView()
        pillView.addSubview(pillContentView)
        for _ in 0 ..< 2 {
            let label = UILabel()
            pillContentView.addSubview(label)
            self.pillLabels.append(label)
        }
        self.pillView = pillView
        self.pillContentView = pillContentView
        
        container.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.select(hasBubbles: recognizer.location(in: recognizer.view).x > self.containerNode.bounds.width * 0.5)
        }
    }
    
    private func select(hasBubbles: Bool) {
        guard let item = self.item, item.hasBubbles != hasBubbles else {
            return
        }
        item.updated(hasBubbles)
    }
    
    private func updateContent(item: ThemeSettingsMessageStyleItem, previousItem: ThemeSettingsMessageStyleItem?, size: CGSize, isNewWidth: Bool) {
        let _ = self.view
        let isSwitched = previousItem.map { $0.hasBubbles != item.hasBubbles } ?? false
        let transition: ComponentTransition = isSwitched && !isNewWidth ? .spring(duration: 0.4) : .immediate
        let colorTransition: ComponentTransition = isSwitched ? .easeInOut(duration: 0.2) : .immediate
        
        let colors = item.theme.list.itemCheckColors
        let centerOffset = min(79.5, floor(size.width * 0.25))
        var titleFrames: [CGRect] = []
        for i in 0 ..< 2 {
            let centerX = floorToScreenPixels(size.width * 0.5 + (i == 0 ? -centerOffset : centerOffset))
            let isSelected = (i == 1) == item.hasBubbles
            let card = self.cards[i]
            card.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(centerX - MessageStyleCardView.size.width * 0.5), y: 12.0), size: MessageStyleCardView.size)
            card.update(theme: item.theme, isSelected: isSelected, transition: colorTransition)
            
            let title = i == 0 ? item.plainTitle : item.bubblesTitle
            for label in [self.titleLabels[i], self.pillLabels[i]] {
                label.font = Font.medium(14.0)
                label.text = title
            }
            self.titleLabels[i].textColor = item.theme.list.itemPrimaryTextColor
            self.pillLabels[i].textColor = colors.foregroundColor
            let titleSize = self.titleLabels[i].sizeThatFits(CGSize(width: centerOffset * 2.0 - 24.0, height: 28.0))
            let titleFrame = CGRect(x: floorToScreenPixels(centerX - titleSize.width * 0.5), y: floorToScreenPixels(109.0 - titleSize.height * 0.5), width: ceil(titleSize.width), height: ceil(titleSize.height))
            self.titleLabels[i].frame = titleFrame
            titleFrames.append(titleFrame)
            
            self.areaNodes[i].frame = CGRect(x: self.containerNode.frame.minX + (i == 0 ? 0.0 : size.width * 0.5), y: 0.0, width: size.width * 0.5, height: size.height)
            self.areaNodes[i].accessibilityLabel = title
            self.areaNodes[i].accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
        
        if let pillView = self.pillView, let pillContentView = self.pillContentView {
            let titleFrame = titleFrames[item.hasBubbles ? 1 : 0]
            let pillFrame = CGRect(x: titleFrame.minX - 10.0, y: 95.0, width: titleFrame.width + 20.0, height: 28.0)
            pillView.backgroundColor = colors.fillColor
            transition.setFrame(view: pillView, frame: pillFrame)
            transition.setFrame(view: pillContentView, frame: CGRect(origin: CGPoint(x: -pillFrame.minX, y: -pillFrame.minY), size: size))
            for i in 0 ..< 2 {
                self.pillLabels[i].frame = titleFrames[i]
            }
        }
        if isSwitched {
            self.cards[item.hasBubbles ? 1 : 0].animateSelection()
        }
    }
    
    func asyncLayout() -> (_ item: ThemeSettingsMessageStyleItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { [weak self] item, params, neighbors in
            let separatorHeight = UIScreenPixel
            let contentSize = CGSize(width: params.width, height: 131.0)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let layout = ListViewItemNodeLayout(contentSize: contentSize, insets: insets)
            
            return (layout, { [weak self] in
                guard let self else {
                    return
                }
                let previousItem = self.item
                self.item = item
                
                self.backgroundNode.backgroundColor = item.theme.list.itemBlocksBackgroundColor
                self.topStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                self.bottomStripeNode.backgroundColor = item.theme.list.itemBlocksSeparatorColor
                
                let hasCorners = itemListHasRoundedBlockLayout(params)
                var hasTopCorners = false
                var hasBottomCorners = false
                switch neighbors.top {
                case .sameSection(false):
                    self.topStripeNode.isHidden = true
                default:
                    hasTopCorners = true
                    self.topStripeNode.isHidden = hasCorners
                }
                switch neighbors.bottom {
                case .sameSection(false):
                    self.bottomStripeNode.isHidden = false
                default:
                    hasBottomCorners = true
                    self.bottomStripeNode.isHidden = hasCorners
                }
                self.maskNode.image = hasCorners ? PresentationResourcesItemList.cornersImage(item.theme, top: hasTopCorners, bottom: hasBottomCorners, glass: true) : nil
                
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))
                self.topStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: separatorHeight))
                self.bottomStripeNode.frame = CGRect(origin: CGPoint(x: 0.0, y: contentSize.height - separatorHeight), size: CGSize(width: params.width, height: separatorHeight))
                
                let containerSize = CGSize(width: params.width - params.leftInset - params.rightInset, height: contentSize.height)
                self.containerNode.frame = CGRect(origin: CGPoint(x: params.leftInset, y: 0.0), size: containerSize)
                let isNewWidth = self.width != containerSize.width
                self.width = containerSize.width
                self.updateContent(item: item, previousItem: previousItem, size: containerSize, isNewWidth: isNewWidth)
            })
        }
    }
    
    override func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
    }
    
    override func animateRemoved(_ currentTimestamp: Double, duration: Double) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
    }
}
