import Foundation
import UIKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import ContextUI
import EmojiTextAttachmentView
import GiftItemComponent
import PeerInfoCoverComponent
import WalletCardComponent
import TelegramUIPreferences

/// AlkuGram: a collectible Telegram gift as the wallet card uses it. Only ids and colours are kept;
/// the files are resolved again from their ids.
struct AlkuGramCardGift: Codable, Equatable {
    let id: Int64
    let modelFileId: Int64
    let patternFileId: Int64?
    let innerColor: Int32
    let outerColor: Int32
    let patternColor: Int32

    init?(gift: StarGift.UniqueGift) {
        var modelFileId: Int64?
        var patternFileId: Int64?
        var colors: (Int32, Int32, Int32)?
        for attribute in gift.attributes {
            switch attribute {
            case let .model(_, file, _, _):
                modelFileId = file.fileId.id
            case let .pattern(_, file, _):
                patternFileId = file.fileId.id
            case let .backdrop(_, _, innerColor, outerColor, patternColor, _, _):
                colors = (innerColor, outerColor, patternColor)
            default:
                break
            }
        }
        guard let modelFileId, let colors else {
            return nil
        }
        self.id = gift.id
        self.modelFileId = modelFileId
        self.patternFileId = patternFileId
        self.innerColor = colors.0
        self.outerColor = colors.1
        self.patternColor = colors.2
    }

    var fileIds: [Int64] {
        return [self.modelFileId] + (self.patternFileId.map { [$0] } ?? [])
    }

    var backdrop: AlkuGramGiftBackdrop {
        return AlkuGramGiftBackdrop(innerColor: self.innerColor, outerColor: self.outerColor, patternColor: self.patternColor)
    }
}

/// A gift standing on the card; its centre is kept as a fraction of the card's size.
struct AlkuGramCardGiftPlacement: Codable, Equatable {
    var gift: AlkuGramCardGift
    var x: CGFloat
    var y: CGFloat
}

/// What the card wears: the gift whose backdrop paints it, and the gifts standing on it. The two are independent.
struct AlkuGramCardGiftLayout: Codable, Equatable {
    var backdrop: AlkuGramCardGift?
    var stickers: [AlkuGramCardGiftPlacement]
}

enum AlkuGramCardGiftStore {
    static let maxCount = 4

    private static func suffix(_ accountPeerId: EnginePeer.Id) -> String {
        return "\(accountPeerId.namespace._internalGetInt32Value()).\(accountPeerId.id._internalGetInt64Value())"
    }

    static func load(accountPeerId: EnginePeer.Id) -> AlkuGramCardGiftLayout {
        let suffix = self.suffix(accountPeerId)
        if let data = UserDefaults.standard.data(forKey: "alkugram.walletCardGiftLayout.\(suffix)"),
           let layout = try? JSONDecoder().decode(AlkuGramCardGiftLayout.self, from: data) {
            return layout
        }
        // Build 130 kept a plain list: the first gift was the backdrop, all of them stood in fixed places.
        if let data = UserDefaults.standard.data(forKey: "alkugram.walletCardGifts.\(suffix)"),
           let gifts = try? JSONDecoder().decode([AlkuGramCardGift].self, from: data) {
            let places: [CGPoint] = [CGPoint(x: 0.6, y: 0.66), CGPoint(x: 0.8, y: 0.17), CGPoint(x: 0.6, y: 0.17)]
            let stickers = gifts.prefix(places.count).enumerated().map { index, gift in
                return AlkuGramCardGiftPlacement(gift: gift, x: places[index].x, y: places[index].y)
            }
            return AlkuGramCardGiftLayout(backdrop: gifts.first, stickers: stickers)
        }
        return AlkuGramCardGiftLayout(backdrop: nil, stickers: [])
    }

    static func save(_ layout: AlkuGramCardGiftLayout, accountPeerId: EnginePeer.Id) {
        if let data = try? JSONEncoder().encode(layout) {
            UserDefaults.standard.set(data, forKey: "alkugram.walletCardGiftLayout.\(self.suffix(accountPeerId))")
        }
    }
}

func alkuGramGiftFiles(_ gift: StarGift.UniqueGift) -> [Int64: TelegramMediaFile] {
    var files: [Int64: TelegramMediaFile] = [:]
    for attribute in gift.attributes {
        switch attribute {
        case let .model(_, file, _, _):
            files[file.fileId.id] = file
        case let .pattern(_, file, _):
            files[file.fileId.id] = file
        default:
            break
        }
    }
    return files
}

private func alkuGramStickerLayer(context: AccountContext, file: TelegramMediaFile, size: CGSize) -> InlineStickerItemLayer {
    return InlineStickerItemLayer(
        context: context,
        userLocation: .other,
        attemptSynchronousLoad: true,
        emoji: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: file.fileId.id, file: file),
        file: file,
        cache: context.animationCache,
        renderer: context.animationRenderer,
        // Shared with the grid tile showing the same gift, so its frames are already decoded.
        unique: false,
        placeholderColor: .clear,
        pointSize: CGSize(width: size.width * 2.0, height: size.height * 2.0)
    )
}

/// Draws the card's gift backdrop and the gifts standing on it, and lets them be dragged around the card.
final class AlkuGramCardGiftDecorator: NSObject, UIGestureRecognizerDelegate {
    private let context: AccountContext
    private weak var cardView: WalletCardComponent.View?
    private(set) var layout: AlkuGramCardGiftLayout
    private var files: [Int64: TelegramMediaFile] = [:]
    private var requestedFileIds = Set<Int64>()
    private let filesDisposable = DisposableSet()

    private var backdrop: ComponentView<Empty>?
    private var backdropGiftId: Int64?
    private var stickerLayers: [Int64: InlineStickerItemLayer] = [:]
    /// Gifts still flying to the card: their place is laid out but not shown yet.
    private var arrivingIds = Set<Int64>()
    private var size = CGSize()

    /// Off while the card is scrolled away or the wallet is not on screen.
    var animationsEnabled = true {
        didSet {
            if oldValue != self.animationsEnabled {
                for layer in self.stickerLayers.values {
                    layer.isVisibleForAnimations = self.animationsEnabled
                }
            }
        }
    }

    private var dragGesture: UILongPressGestureRecognizer?
    private var dragging: (id: Int64, startCenter: CGPoint, startLocation: CGPoint)?
    var layoutChanged: (() -> Void)?

    /// Someone else's card in the wallet viewer: shown as published, never saved, never dragged, and it does not
    /// touch this device's palette.
    private let isReadOnly: Bool

    convenience init(context: AccountContext) {
        self.init(context: context, layout: AlkuGramCardGiftStore.load(accountPeerId: context.account.peerId), isReadOnly: false)
    }

    init(context: AccountContext, layout: AlkuGramCardGiftLayout, isReadOnly: Bool) {
        self.context = context
        self.layout = layout
        self.isReadOnly = isReadOnly
        super.init()
        if !isReadOnly {
            AlkuGramCardSkinStore.shared.setGiftBackdrop(self.layout.backdrop?.backdrop)
        }
        self.resolveMissingFiles()
    }

    deinit {
        self.filesDisposable.dispose()
    }

    var stickerCount: Int {
        return self.layout.stickers.count
    }

    var stickerIds: Set<Int64> {
        return Set(self.layout.stickers.map(\.gift.id))
    }

    var backdropId: Int64? {
        return self.layout.backdrop?.id
    }

    func isOnCard(_ giftId: Int64) -> Bool {
        return self.layout.stickers.contains(where: { $0.gift.id == giftId })
    }

    static func stickerSide(size: CGSize) -> CGFloat {
        return floor(size.width * 0.2)
    }

    private func stickerFrame(_ placement: AlkuGramCardGiftPlacement, size: CGSize) -> CGRect {
        let side = Self.stickerSide(size: size)
        return CGRect(x: floor(placement.x * size.width - side / 2.0), y: floor(placement.y * size.height - side / 2.0), width: side, height: side)
    }

    func attach(cardView: WalletCardComponent.View) {
        guard self.cardView !== cardView else {
            return
        }
        if let dragGesture = self.dragGesture {
            dragGesture.view?.removeGestureRecognizer(dragGesture)
        }
        self.cardView = cardView
        cardView.alkuGramGiftLayoutUpdated = { [weak self] size in
            self?.update(size: size, animated: false)
        }
        if self.isReadOnly {
            let size = cardView.alkuGramGiftBackdropView.bounds.size
            if size.width > 0.0 {
                self.update(size: size, animated: false)
            }
            return
        }
        let dragGesture = UILongPressGestureRecognizer(target: self, action: #selector(self.handleDrag(_:)))
        dragGesture.minimumPressDuration = 0.3
        dragGesture.delegate = self
        cardView.addGestureRecognizer(dragGesture)
        self.dragGesture = dragGesture

        let size = cardView.alkuGramGiftBackdropView.bounds.size
        if size.width > 0.0 {
            self.update(size: size, animated: false)
        }
    }

    private func addFiles(_ files: [Int64: TelegramMediaFile]) {
        var updated = false
        for (id, file) in files where self.files[id] == nil {
            self.files[id] = file
            updated = true
        }
        if updated {
            self.update(size: self.size, animated: false)
        }
    }

    private func resolveMissingFiles() {
        var ids = Set(self.layout.stickers.flatMap { $0.gift.fileIds })
        if let backdrop = self.layout.backdrop {
            ids.formUnion(backdrop.fileIds)
        }
        let missing = ids.subtracting(self.files.keys).subtracting(self.requestedFileIds)
        guard !missing.isEmpty else {
            return
        }
        self.requestedFileIds.formUnion(missing)
        self.filesDisposable.add((self.context.engine.stickers.resolveInlineStickers(fileIds: Array(missing))
        |> deliverOnMainQueue).start(next: { [weak self] files in
            self?.addFiles(files)
        }))
    }

    private func setLayout(_ layout: AlkuGramCardGiftLayout) {
        self.layout = layout
        if !self.isReadOnly {
            AlkuGramCardGiftStore.save(layout, accountPeerId: self.context.account.peerId)
            AlkuGramCardSkinStore.shared.setGiftBackdrop(layout.backdrop?.backdrop)
            AlkuGramCardAppearanceSync.shared.ownAppearanceChanged()
        }
        self.resolveMissingFiles()
        self.layoutChanged?()
    }

    func setBackdrop(_ gift: AlkuGramCardGift?, files: [Int64: TelegramMediaFile]) {
        for (id, file) in files where self.files[id] == nil {
            self.files[id] = file
        }
        var layout = self.layout
        layout.backdrop = gift
        self.setLayout(layout)
        self.update(size: self.size, animated: true)
    }

    // MARK: - Placement

    /// The card's text, as rects a gift may not cover.
    private func exclusionRects() -> [CGRect] {
        return self.cardView?.alkuGramGiftExclusionRects().map { $0.insetBy(dx: -3.0, dy: -3.0) } ?? []
    }

    private func fits(center: CGPoint, side: CGFloat, size: CGSize, exclusions: [CGRect]) -> Bool {
        let rect = CGRect(x: center.x - side / 2.0, y: center.y - side / 2.0, width: side, height: side)
        guard CGRect(origin: .zero, size: size).insetBy(dx: 2.0, dy: 2.0).contains(rect) else {
            return false
        }
        // The gift's picture does not fill its square; let the transparent margin overlap text.
        let body = rect.insetBy(dx: side * 0.12, dy: side * 0.12)
        return !exclusions.contains(where: { $0.intersects(body) })
    }

    /// The nearest place to `center` where the gift covers no text.
    private func resolvedCenter(_ center: CGPoint, side: CGFloat, size: CGSize, exclusions: [CGRect]) -> CGPoint {
        let clamped = CGPoint(x: min(max(center.x, side / 2.0 + 2.0), size.width - side / 2.0 - 2.0), y: min(max(center.y, side / 2.0 + 2.0), size.height - side / 2.0 - 2.0))
        if self.fits(center: clamped, side: side, size: size, exclusions: exclusions) {
            return clamped
        }
        let maxRadius = max(size.width, size.height)
        var radius: CGFloat = 4.0
        while radius < maxRadius {
            let steps = max(12, Int(radius / 3.0))
            for step in 0 ..< steps {
                let angle = CGFloat(step) / CGFloat(steps) * 2.0 * .pi
                let candidate = CGPoint(x: clamped.x + cos(angle) * radius, y: clamped.y + sin(angle) * radius)
                if self.fits(center: candidate, side: side, size: size, exclusions: exclusions) {
                    return candidate
                }
            }
            radius += 4.0
        }
        return clamped
    }

    private func freeCenter(size: CGSize) -> CGPoint {
        let side = Self.stickerSide(size: size)
        let exclusions = self.exclusionRects()
        let taken = self.layout.stickers.map { self.stickerFrame($0, size: size).insetBy(dx: side * 0.15, dy: side * 0.15) }
        let preferred: [CGPoint] = [CGPoint(x: 0.6, y: 0.66), CGPoint(x: 0.8, y: 0.17), CGPoint(x: 0.6, y: 0.17), CGPoint(x: 0.42, y: 0.66), CGPoint(x: 0.42, y: 0.17)]
        for point in preferred {
            let center = CGPoint(x: point.x * size.width, y: point.y * size.height)
            let rect = CGRect(x: center.x - side / 2.0, y: center.y - side / 2.0, width: side, height: side)
            if self.fits(center: center, side: side, size: size, exclusions: exclusions) && !taken.contains(where: { $0.intersects(rect) }) {
                return center
            }
        }
        return self.resolvedCenter(CGPoint(x: size.width * 0.6, y: size.height * 0.5), side: side, size: size, exclusions: exclusions)
    }

    // MARK: - Adding and removing

    /// Puts a gift on the card. It flies there from `sourceRect` in `container` when one is given.
    func add(_ gift: AlkuGramCardGift, files: [Int64: TelegramMediaFile], sourceRect: CGRect?, container: UIView?) {
        guard !self.isOnCard(gift.id), self.layout.stickers.count < AlkuGramCardGiftStore.maxCount else {
            return
        }
        for (id, file) in files where self.files[id] == nil {
            self.files[id] = file
        }
        let size = self.size.width > 0.0 ? self.size : CGSize(width: 370.0, height: 220.0)
        let center = self.freeCenter(size: size)
        let placement = AlkuGramCardGiftPlacement(gift: gift, x: center.x / size.width, y: center.y / size.height)
        var layout = self.layout
        layout.stickers.append(placement)
        self.setLayout(layout)

        if let sourceRect, let container, let file = self.files[gift.modelFileId], let cardView = self.cardView, self.size.width > 0.0 {
            self.arrivingIds.insert(gift.id)
            self.update(size: self.size, animated: true)
            let targetRect = cardView.alkuGramGiftStickersView.convert(self.stickerFrame(placement, size: self.size), to: container)
            self.fly(file: file, from: sourceRect, to: targetRect, container: container, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.arrivingIds.remove(gift.id)
                if let layer = self.stickerLayers[gift.id] {
                    layer.opacity = 1.0
                    layer.animateScale(from: 0.85, to: 1.0, duration: 0.25)
                }
            })
        } else {
            self.update(size: self.size, animated: true)
        }
    }

    /// Takes a gift off the card, flying it back to `targetRect` in `container` when one is given.
    func remove(giftId: Int64, targetRect: CGRect?, container: UIView?) {
        guard let index = self.layout.stickers.firstIndex(where: { $0.gift.id == giftId }) else {
            return
        }
        let gift = self.layout.stickers[index].gift
        if let targetRect, let container, let file = self.files[gift.modelFileId], let cardView = self.cardView, let layer = self.stickerLayers[giftId], layer.opacity > 0.0 {
            let sourceRect = cardView.alkuGramGiftStickersView.convert(layer.frame, to: container)
            layer.opacity = 0.0
            self.fly(file: file, from: sourceRect, to: targetRect, container: container, completion: {})
        }
        var layout = self.layout
        layout.stickers.remove(at: index)
        self.arrivingIds.remove(giftId)
        self.setLayout(layout)
        self.update(size: self.size, animated: true)
    }

    private func fly(file: TelegramMediaFile, from sourceRect: CGRect, to targetRect: CGRect, container: UIView, completion: @escaping () -> Void) {
        let layer = alkuGramStickerLayer(context: self.context, file: file, size: targetRect.size)
        layer.isVisibleForAnimations = true
        layer.zPosition = 1000.0
        layer.bounds = CGRect(origin: .zero, size: targetRect.size)
        layer.position = CGPoint(x: targetRect.midX, y: targetRect.midY)
        container.layer.addSublayer(layer)

        let duration: Double = 0.5
        let start = CGPoint(x: sourceRect.midX, y: sourceRect.midY)
        let end = CGPoint(x: targetRect.midX, y: targetRect.midY)
        let control = CGPoint(x: (start.x + end.x) / 2.0 + (end.x > start.x ? -40.0 : 40.0), y: min(start.y, end.y) - 60.0)
        let path = UIBezierPath()
        path.move(to: start)
        path.addQuadCurve(to: end, controlPoint: control)

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            layer.removeFromSuperlayer()
            completion()
        }
        let position = CAKeyframeAnimation(keyPath: "position")
        position.path = path.cgPath
        position.duration = duration
        position.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(position, forKey: "position")

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = sourceRect.width / max(1.0, targetRect.width)
        scale.toValue = 1.0
        scale.duration = duration
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(scale, forKey: "scale")

        let rotation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        rotation.values = [0.0, end.x > start.x ? 0.25 : -0.25, 0.0]
        rotation.keyTimes = [0.0, 0.5, 1.0]
        rotation.duration = duration
        layer.add(rotation, forKey: "rotation")
        CATransaction.commit()
    }

    // MARK: - Dragging

    private func stickerId(at point: CGPoint) -> Int64? {
        for placement in self.layout.stickers.reversed() {
            if let layer = self.stickerLayers[placement.gift.id], layer.opacity > 0.0 {
                let frame = CGRect(x: layer.position.x - layer.bounds.width / 2.0, y: layer.position.y - layer.bounds.height / 2.0, width: layer.bounds.width, height: layer.bounds.height)
                if frame.insetBy(dx: frame.width * 0.08, dy: frame.height * 0.08).contains(point) {
                    return placement.gift.id
                }
            }
        }
        return nil
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.dragGesture, let cardView = self.cardView else {
            return true
        }
        return self.stickerId(at: gestureRecognizer.location(in: cardView.alkuGramGiftStickersView)) != nil
    }

    @objc private func handleDrag(_ gesture: UILongPressGestureRecognizer) {
        guard let cardView = self.cardView else {
            return
        }
        let location = gesture.location(in: cardView.alkuGramGiftStickersView)
        switch gesture.state {
        case .began:
            guard let id = self.stickerId(at: location), let layer = self.stickerLayers[id] else {
                return
            }
            self.dragging = (id, layer.position, location)
            layer.zPosition = 10.0
            layer.removeAnimation(forKey: "lift")
            layer.transform = CATransform3DMakeScale(1.18, 1.18, 1.0)
            layer.animateScale(from: 1.0, to: 1.18, duration: 0.2)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .changed:
            guard let dragging = self.dragging, let layer = self.stickerLayers[dragging.id] else {
                return
            }
            let size = self.size
            let side = Self.stickerSide(size: size)
            var center = CGPoint(x: dragging.startCenter.x + location.x - dragging.startLocation.x, y: dragging.startCenter.y + location.y - dragging.startLocation.y)
            center.x = min(max(center.x, side / 2.0), size.width - side / 2.0)
            center.y = min(max(center.y, side / 2.0), size.height - side / 2.0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = center
            // Over text the gift turns translucent: it will not stay there.
            layer.opacity = self.fits(center: center, side: side, size: size, exclusions: self.exclusionRects()) ? 1.0 : 0.5
            CATransaction.commit()
        case .ended, .cancelled, .failed:
            guard let dragging = self.dragging, let layer = self.stickerLayers[dragging.id] else {
                self.dragging = nil
                return
            }
            self.dragging = nil
            let size = self.size
            let side = Self.stickerSide(size: size)
            let target = self.resolvedCenter(layer.position, side: side, size: size, exclusions: self.exclusionRects())
            let previousPosition = layer.position
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = target
            layer.opacity = 1.0
            layer.transform = CATransform3DIdentity
            layer.zPosition = 0.0
            CATransaction.commit()
            layer.animatePosition(from: previousPosition, to: target, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
            layer.animateScale(from: 1.18, to: 1.0, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)

            if let index = self.layout.stickers.firstIndex(where: { $0.gift.id == dragging.id }), size.width > 0.0 {
                var layout = self.layout
                layout.stickers[index].x = target.x / size.width
                layout.stickers[index].y = target.y / size.height
                // The moved gift goes on top of the others.
                let placement = layout.stickers.remove(at: index)
                layout.stickers.append(placement)
                self.setLayout(layout)
            }
        default:
            break
        }
    }

    // MARK: - Layout

    private func update(size: CGSize, animated: Bool) {
        self.size = size
        guard let cardView = self.cardView, size.width > 0.0 else {
            return
        }

        if let backdropGift = self.layout.backdrop {
            cardView.alkuGramGiftBackdropActive = true
            let backdrop: ComponentView<Empty>
            if let current = self.backdrop, self.backdropGiftId == backdropGift.id {
                backdrop = current
            } else {
                if let previousView = self.backdrop?.view {
                    if animated {
                        previousView.layer.zPosition = 1.0
                        previousView.alpha = 0.0
                        previousView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, completion: { _ in
                            previousView.removeFromSuperview()
                        })
                    } else {
                        previousView.removeFromSuperview()
                    }
                }
                backdrop = ComponentView<Empty>()
                self.backdrop = backdrop
                self.backdropGiftId = backdropGift.id
            }
            var patternFiles: [Int64: TelegramMediaFile] = [:]
            if let patternFileId = backdropGift.patternFileId, let file = self.files[patternFileId] {
                patternFiles[patternFileId] = file
            }
            let side = Self.stickerSide(size: size) * 1.2
            let _ = backdrop.update(
                transition: .immediate,
                component: AnyComponent(PeerInfoCoverComponent(
                    context: self.context,
                    subject: .custom(
                        UIColor(rgb: UInt32(bitPattern: backdropGift.outerColor)),
                        UIColor(rgb: UInt32(bitPattern: backdropGift.innerColor)),
                        UIColor(rgb: UInt32(bitPattern: backdropGift.patternColor)),
                        backdropGift.patternFileId
                    ),
                    files: patternFiles,
                    isDark: false,
                    avatarCenter: CGPoint(x: size.width * 0.62, y: size.height * 0.5),
                    avatarSize: CGSize(width: side, height: side),
                    avatarScale: 1.0,
                    defaultHeight: size.height,
                    avatarTransitionFraction: 0.0,
                    patternTransitionFraction: 0.0
                )),
                environment: {},
                containerSize: size
            )
            if let view = backdrop.view {
                if view.superview == nil {
                    cardView.alkuGramGiftBackdropView.addSubview(view)
                    if animated {
                        view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
                    }
                }
                view.frame = CGRect(origin: .zero, size: size)
            }
        } else {
            cardView.alkuGramGiftBackdropActive = false
            if let view = self.backdrop?.view {
                if animated {
                    view.alpha = 0.0
                    view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, completion: { _ in
                        view.removeFromSuperview()
                    })
                } else {
                    view.removeFromSuperview()
                }
            }
            self.backdrop = nil
            self.backdropGiftId = nil
        }

        var validIds = Set<Int64>()
        for placement in self.layout.stickers {
            let gift = placement.gift
            validIds.insert(gift.id)
            let frame = self.stickerFrame(placement, size: size)
            if let layer = self.stickerLayers[gift.id] {
                if self.dragging?.id != gift.id {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    layer.bounds = CGRect(origin: .zero, size: frame.size)
                    layer.position = CGPoint(x: frame.midX, y: frame.midY)
                    CATransaction.commit()
                }
            } else if let file = self.files[gift.modelFileId] {
                let layer = alkuGramStickerLayer(context: self.context, file: file, size: frame.size)
                layer.isVisibleForAnimations = self.animationsEnabled
                layer.frame = frame
                layer.opacity = self.arrivingIds.contains(gift.id) ? 0.0 : 1.0
                cardView.alkuGramGiftStickersView.layer.addSublayer(layer)
                self.stickerLayers[gift.id] = layer
            }
        }
        for (id, layer) in self.stickerLayers where !validIds.contains(id) {
            self.stickerLayers[id] = nil
            if animated && layer.opacity > 0.0 {
                layer.animateAlpha(from: CGFloat(layer.opacity), to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    layer.removeFromSuperlayer()
                })
            } else {
                layer.removeFromSuperlayer()
            }
        }
        // Stacking follows the saved order, so the last one moved stays on top.
        for placement in self.layout.stickers {
            if let layer = self.stickerLayers[placement.gift.id], layer.superlayer != nil, self.dragging?.id != placement.gift.id {
                layer.removeFromSuperlayer()
                cardView.alkuGramGiftStickersView.layer.addSublayer(layer)
            }
        }
    }
}

/// The grid of the account's collectible Telegram gifts under Collections. A gift on the card shows as a silhouette,
/// the backdrop gift is outlined. Only tiles near the visible part of the screen exist.
final class AlkuGramWalletGiftsGridView: UIView {
    private final class Tile {
        let item = ComponentView<Empty>()
        let silhouette = UIView()
        var silhouetteFileId: Int64?
        var stateKey: String?
    }

    private struct Params {
        let context: AccountContext
        let theme: PresentationTheme
        let strings: PresentationStrings
        let gifts: [StarGift.UniqueGift]
        let onCardIds: Set<Int64>
        let backdropId: Int64?
        let itemWidth: CGFloat
    }

    private var params: Params?
    private var tiles: [Int64: Tile] = [:]
    private var itemFrames: [Int64: CGRect] = [:]
    private var visibleRect: CGRect?
    private let hintText = ComponentView<Empty>()
    private let emptyText = ComponentView<Empty>()
    var tapped: ((StarGift.UniqueGift) -> Void)?
    var contextAction: ((StarGift.UniqueGift, UIView, ContextGesture) -> Void)?

    static let columns = 3
    static let spacing: CGFloat = 10.0

    /// Where a tile draws its gift, in this view's coordinates.
    func modelRect(giftId: Int64) -> CGRect? {
        guard let frame = self.itemFrames[giftId] else {
            return nil
        }
        let side = floor(frame.width * 0.7)
        return CGRect(x: frame.minX + floor((frame.width - side) / 2.0), y: frame.minY + floor((frame.height - side) / 2.0), width: side, height: side)
    }

    /// The part of the grid on screen, in this view's coordinates.
    func setVisibleRect(_ rect: CGRect) {
        if let current = self.visibleRect, abs(current.minY - rect.minY) < 24.0, current.height == rect.height {
            return
        }
        self.visibleRect = rect
        self.updateTiles()
    }

    func update(context: AccountContext, theme: PresentationTheme, strings: PresentationStrings, gifts: [StarGift.UniqueGift], onCardIds: Set<Int64>, backdropId: Int64?, isLoading: Bool, width: CGFloat) -> CGFloat {
        let itemWidth = floor((width - Self.spacing * CGFloat(Self.columns - 1)) / CGFloat(Self.columns))

        if gifts.isEmpty {
            self.params = nil
            for (_, tile) in self.tiles {
                tile.item.view?.removeFromSuperview()
            }
            self.tiles.removeAll()
            self.itemFrames.removeAll()
            self.hintText.view?.removeFromSuperview()
            let text: String
            if isLoading {
                text = alkuL("Загрузка подарков…", "Loading gifts…", "正在加载礼物…", "جارٍ تحميل الهدايا…")
            } else {
                text = alkuL("Здесь появятся ваши уникальные подарки Telegram. Их можно поместить на карту.", "Your collectible Telegram gifts will appear here. You can put them on the card.", "你的 Telegram 收藏礼物会显示在这里，可以放到卡片上。", "ستظهر هدايا Telegram المميزة هنا. يمكنك وضعها على البطاقة.")
            }
            let textSize = self.emptyText.update(
                transition: .immediate,
                component: AnyComponent(Text(text: text, font: Font.regular(15.0), color: theme.list.itemSecondaryTextColor)),
                environment: {},
                containerSize: CGSize(width: width - 32.0, height: 200.0)
            )
            if let view = self.emptyText.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                view.frame = CGRect(origin: CGPoint(x: floor((width - textSize.width) / 2.0), y: 24.0), size: textSize)
            }
            return textSize.height + 48.0
        }
        self.emptyText.view?.removeFromSuperview()

        let hint = alkuL("Нажмите — на карту, удерживайте — выбрать фон.\nНа карте подарок можно перетащить, удерживая его.", "Tap to put on the card, hold to choose the background.\nOn the card, hold a gift to move it.", "点按放到卡片上，长按选择背景。\n在卡片上长按礼物可以移动它。", "اضغط للوضع على البطاقة، وأبقِ الضغط لاختيار الخلفية.\nعلى البطاقة، أبقِ الضغط على الهدية لتحريكها.")
        let hintSize = self.hintText.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponentShim(text: hint, color: theme.list.freeTextColor, width: width - 16.0)),
            environment: {},
            containerSize: CGSize(width: width - 16.0, height: 100.0)
        )
        if let view = self.hintText.view {
            if view.superview == nil {
                self.addSubview(view)
            }
            view.frame = CGRect(origin: CGPoint(x: floor((width - hintSize.width) / 2.0), y: 0.0), size: hintSize)
        }
        let gridTop = hintSize.height + 12.0

        var itemFrames: [Int64: CGRect] = [:]
        for (index, gift) in gifts.enumerated() {
            let column = index % Self.columns
            let row = index / Self.columns
            itemFrames[gift.id] = CGRect(x: CGFloat(column) * (itemWidth + Self.spacing), y: gridTop + CGFloat(row) * (itemWidth + Self.spacing), width: itemWidth, height: itemWidth)
        }
        self.itemFrames = itemFrames
        self.params = Params(context: context, theme: theme, strings: strings, gifts: gifts, onCardIds: onCardIds, backdropId: backdropId, itemWidth: itemWidth)
        self.updateTiles()

        let rows = (gifts.count + Self.columns - 1) / Self.columns
        return gridTop + CGFloat(rows) * itemWidth + CGFloat(max(0, rows - 1)) * Self.spacing
    }

    private func updateTiles() {
        guard let params = self.params else {
            return
        }
        let itemWidth = params.itemWidth
        let visibleRect = (self.visibleRect ?? CGRect(x: 0.0, y: 0.0, width: self.bounds.width, height: 800.0)).insetBy(dx: 0.0, dy: -itemWidth * 1.5)

        var validIds = Set<Int64>()
        for gift in params.gifts {
            guard let frame = self.itemFrames[gift.id], frame.intersects(visibleRect) else {
                continue
            }
            validIds.insert(gift.id)

            let tile: Tile
            if let current = self.tiles[gift.id] {
                tile = current
            } else {
                tile = Tile()
                tile.silhouette.isUserInteractionEnabled = false
                self.tiles[gift.id] = tile
            }
            let isOnCard = params.onCardIds.contains(gift.id)
            let isBackdrop = params.backdropId == gift.id

            let stateKey = "\(isOnCard)-\(isBackdrop)-\(ObjectIdentifier(params.theme).hashValue)-\(itemWidth)"
            if tile.stateKey != stateKey {
                tile.stateKey = stateKey
                var ribbonColor: GiftItemComponent.Ribbon.Color = .blue
                var silhouetteColor = UIColor(white: 0.0, alpha: 0.3)
                for attribute in gift.attributes {
                    if case let .backdrop(_, _, innerColor, outerColor, _, _, _) = attribute {
                        ribbonColor = .custom(outerColor, innerColor)
                        silhouetteColor = UIColor(rgb: UInt32(bitPattern: outerColor)).withMultipliedBrightnessBy(0.75)
                        break
                    }
                }
                let ribbonText: String
                if isOnCard {
                    ribbonText = alkuL("на карте", "on card", "在卡片上", "على البطاقة")
                } else if isBackdrop {
                    ribbonText = alkuL("фон", "background", "背景", "خلفية")
                } else {
                    ribbonText = "#\(gift.number)"
                }
                let _ = tile.item.update(
                    transition: .immediate,
                    component: AnyComponent(GiftItemComponent(
                        context: params.context,
                        style: .glass,
                        theme: params.theme,
                        strings: params.strings,
                        subject: .uniqueGift(gift: gift, price: nil),
                        ribbon: GiftItemComponent.Ribbon(text: ribbonText, font: (isOnCard || isBackdrop) ? .generic : .monospaced, color: ribbonColor),
                        isSelected: isBackdrop,
                        mode: .grid,
                        allowAnimations: !isOnCard,
                        action: { [weak self] in
                            self?.tapped?(gift)
                        },
                        contextAction: { [weak self] view, gesture in
                            self?.contextAction?(gift, view, gesture)
                        }
                    )),
                    environment: {},
                    containerSize: frame.size
                )

                // The silhouette is a solid colour cut out by the gift's own first frame, laid exactly over it.
                let side = floor(itemWidth * 0.7)
                tile.silhouette.frame = CGRect(x: floor((itemWidth - side) / 2.0), y: floor((itemWidth - side) / 2.0), width: side, height: side)
                tile.silhouette.backgroundColor = silhouetteColor
                tile.silhouette.isHidden = !isOnCard
                if isOnCard {
                    var modelFile: TelegramMediaFile?
                    for attribute in gift.attributes {
                        if case let .model(_, file, _, _) = attribute {
                            modelFile = file
                        }
                    }
                    if let modelFile, tile.silhouetteFileId != modelFile.fileId.id {
                        tile.silhouetteFileId = modelFile.fileId.id
                        let mask = alkuGramStickerLayer(context: params.context, file: modelFile, size: CGSize(width: side, height: side))
                        mask.isVisibleForAnimations = false
                        tile.silhouette.layer.mask = mask
                    }
                    tile.silhouette.layer.mask?.frame = CGRect(origin: .zero, size: CGSize(width: side, height: side))
                }
            }
            if let view = tile.item.view {
                if view.superview == nil {
                    self.addSubview(view)
                }
                if view.frame != frame {
                    view.frame = frame
                }
                if tile.silhouette.superview !== view {
                    view.addSubview(tile.silhouette)
                }
            }
        }
        for (id, tile) in self.tiles where !validIds.contains(id) {
            tile.item.view?.removeFromSuperview()
            self.tiles[id] = nil
        }
    }
}

/// Centered, wrapping secondary text.
private final class MultilineTextComponentShim: Component {
    let text: String
    let color: UIColor
    let width: CGFloat

    init(text: String, color: UIColor, width: CGFloat) {
        self.text = text
        self.color = color
        self.width = width
    }

    static func ==(lhs: MultilineTextComponentShim, rhs: MultilineTextComponentShim) -> Bool {
        return lhs.text == rhs.text && lhs.color == rhs.color && lhs.width == rhs.width
    }

    final class View: UILabel {
        func update(component: MultilineTextComponentShim, availableSize: CGSize) -> CGSize {
            self.numberOfLines = 0
            self.textAlignment = .center
            self.font = Font.regular(13.0)
            self.textColor = component.color
            self.text = component.text
            let size = self.sizeThatFits(CGSize(width: availableSize.width, height: .greatestFiniteMagnitude))
            return CGSize(width: min(availableSize.width, ceil(size.width)), height: ceil(size.height))
        }
    }

    func makeView() -> View {
        return View()
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}
