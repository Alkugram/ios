#if !ALKUGRAM_APPSTORE
import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext
import PhotoResources
import GalleryUI
import ChatMessageBubbleContentNode

/// The photos the message had before it was edited, oldest first: empty where its edit history is not shown.
func alkuGramPreviousPhotos(item: ChatMessageBubbleContentItem) -> [TelegramMediaImage] {
    guard !item.presentationData.isPreview, let editHistory = item.message.attributes.first(where: { $0 is EditHistoryMessageAttribute }) as? EditHistoryMessageAttribute, !editHistory.previousPhotos.isEmpty else {
        return []
    }
    let settings = AlkuGramSettingsStore.shared.current
    let isBot = (item.message.author as? TelegramUser)?.botInfo != nil || (item.message.peers[item.message.id.peerId] as? TelegramUser)?.botInfo != nil
    guard settings.showEditHistory && (settings.trackBotMessages || !isBot) else {
        return []
    }
    return editHistory.previousPhotos
}

/// A small card in the corner of an edited photo with the photo it replaced. A tap opens the earlier photos and the present
/// one side by side in the viewer. The bubble calls `pressed` (`tapActionAtPoint`): the chat's tap recognizers cancel the
/// touches of a control that is not a `UIButton`.
final class AlkuGramPreviousPhotoView: UIControl {
    var pressed: (() -> Void)?

    private let imageNode = TransformImageNode()
    private let badgeView = UIImageView()
    private var photoId: EngineMedia.Id?

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.layer.shadowColor = UIColor.black.cgColor
        self.layer.shadowOpacity = 0.35
        self.layer.shadowRadius = 4.0
        self.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)

        self.imageNode.isUserInteractionEnabled = false
        self.imageNode.clipsToBounds = true
        self.imageNode.borderColor = UIColor.white.cgColor
        self.imageNode.borderWidth = 1.5
        self.imageNode.backgroundColor = UIColor(white: 0.5, alpha: 1.0)
        self.addSubview(self.imageNode.view)

        self.badgeView.image = UIImage(systemName: "clock.arrow.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.0, weight: .bold))
        self.badgeView.tintColor = .white
        self.badgeView.backgroundColor = UIColor(white: 0.0, alpha: 0.55)
        self.badgeView.contentMode = .center
        self.badgeView.clipsToBounds = true
        self.addSubview(self.badgeView)

        self.isAccessibilityElement = true
        self.accessibilityTraits = [.button, .image]
        self.accessibilityLabel = alkuL("Прежнее фото", "Previous photo", "之前的照片", "الصورة السابقة")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityActivate() -> Bool {
        self.pressed?()
        return true
    }

    override var isHighlighted: Bool {
        didSet {
            self.imageNode.alpha = self.isHighlighted ? 0.7 : 1.0
        }
    }

    /// The card's side for a photo of this size: small tiles of an album get a smaller one.
    static func side(imageSize: CGSize) -> CGFloat {
        return max(28.0, min(60.0, floor(min(imageSize.width, imageSize.height) * 0.32)))
    }

    func update(item: ChatMessageBubbleContentItem, photo: TelegramMediaImage) {
        let size = self.bounds.size
        let cornerRadius = floor(size.width * 0.2)
        self.imageNode.frame = self.bounds
        self.imageNode.cornerRadius = cornerRadius
        self.layer.shadowPath = UIBezierPath(roundedRect: self.bounds, cornerRadius: cornerRadius).cgPath

        let badgeSide: CGFloat = 16.0
        self.badgeView.isHidden = size.width < 40.0
        self.badgeView.frame = CGRect(x: 4.0, y: size.height - badgeSide - 4.0, width: badgeSide, height: badgeSide)
        self.badgeView.layer.cornerRadius = badgeSide / 2.0

        if self.photoId != photo.imageId {
            self.photoId = photo.imageId
            self.imageNode.setSignal(mediaGridMessagePhoto(account: item.context.account, userLocation: .peer(item.message.id.peerId), photoReference: .message(message: MessageReference(item.message), media: photo)))
        }
        let dimensions = largestImageRepresentation(photo.representations)?.dimensions.cgSize ?? size
        self.imageNode.asyncLayout()(TransformImageArguments(corners: ImageCorners(), imageSize: dimensions.aspectFilled(size), boundingSize: size, intrinsicInsets: UIEdgeInsets()))()
    }
}

/// The viewer with the earlier photos, oldest first, then the present one; it opens at the latest earlier one.
func alkuGramOpenPreviousPhotos(item: ChatMessageBubbleContentItem, previousPhotos: [TelegramMediaImage], currentPhoto: TelegramMediaImage?) {
    var photos = previousPhotos.map { photo in
        return (photo, alkuL("Фото до изменения", "Photo before the edit", "编辑前的照片", "الصورة قبل التعديل"))
    }
    let initialIndex = photos.count - 1
    if let currentPhoto {
        photos.append((currentPhoto, alkuL("Фото сейчас", "Current photo", "当前照片", "الصورة الحالية")))
    }
    var flags = item.message.flags
    flags.formIntersection([.Incoming, .CopyProtected])
    if item.message.isCopyProtected() {
        flags.insert(.CopyProtected)
    }
    // Not messages of the chat: with a local id and no peer the viewer offers neither deleting nor forwarding them.
    let messages = photos.enumerated().map { index, photo -> EngineRawMessage in
        return EngineRawMessage(
            stableId: UInt32(index + 1),
            stableVersion: 0,
            id: EngineMessage.Id(peerId: item.message.id.peerId, namespace: Namespaces.Message.Local, id: Int32(index + 1)),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: item.message.timestamp,
            flags: flags,
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: item.message.author,
            text: photo.1,
            attributes: [],
            media: [photo.0],
            peers: EngineSimpleDictionary(),
            associatedMessages: EngineSimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }
    // The viewer takes the newest first, as a chat's history comes.
    let gallery = GalleryController(context: item.context, source: .custom(messages: .single((messages.reversed(), Int32(messages.count), false)), messageId: messages[initialIndex].id, loadMore: nil), replaceRootController: { _, _ in
    }, baseNavigationController: item.controllerInteraction.navigationController())
    item.controllerInteraction.presentController(gallery, GalleryControllerPresentationArguments(transitionArguments: { _, _ in
        return nil
    }))
}
#endif
