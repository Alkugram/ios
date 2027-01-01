import Foundation
import UIKit
import Photos
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import ItemListUI
import PresentationDataUtils
import AccountContext
import MediaEditor
import DrawingUI

/// Dynamic Island decoration styles, by `AlkuGramIslandStyle` raw value.
private var alkuGramIslandStyles: [(value: AlkuGramIslandStyle, title: String, subtitle: String)] {
    return [
    (.photo, alkuL("Своё фото", "Your Photo", "自选照片", "صورتك"), alkuL("Любое фото из галереи", "Any photo from your library", "图库中的任意照片", "أي صورة من مكتبتك")),
    (.anime, alkuL("Картинка", "Picture", "图片", "صورة"), alkuL("Аниме-глаза", "Anime eyes", "动漫眼睛", "عيون أنمي")),
    (.black, alkuL("Чёрный", "Black", "黑色", "أسود"), alkuL("Просто чёрный фон", "Plain black background", "纯黑背景", "خلفية سوداء بسيطة")),
    (.neon, alkuL("Неон", "Neon", "霓虹", "نيون"), alkuL("Переливающаяся светящаяся обводка", "Shimmering glowing outline", "闪耀发光描边", "حد متلألئ مضيء")),
    (.gradient, alkuL("Градиент", "Gradient", "渐变", "تدرّج"), alkuL("Переливающийся синий фон", "Shimmering blue background", "闪耀蓝色背景", "خلفية زرقاء متلألئة")),
    (.none, alkuL("Выключено", "Off", "关闭", "إيقاف"), alkuL("Ни рисунка, ни надписи", "No picture and no caption", "无图片，无标题", "بلا صورة وبلا تسمية"))
    ]
}

private var alkuGramIslandFooterText: String {
    return alkuL("Рисунок спрятан под островком (или «чёлкой») и виден только на скриншотах, а подпись под островком видна и на экране. В горизонтальной ориентации не показывается.", "The picture is hidden under the Dynamic Island (or the notch) and is visible only on screenshots; the caption under the island is visible on screen too. Not shown in landscape.", "图片隐藏在灵动岛（或刘海）下方，仅在截图中可见；灵动岛下方的说明在屏幕上也可见。横屏不显示。", "الصورة مخفية تحت الجزيرة الديناميكية (أو الشق) وتظهر فقط في لقطات الشاشة، أما التسمية تحت الجزيرة فتظهر على الشاشة أيضًا. لا يُعرض في الوضع الأفقي.")
}

private func alkuGramUpdateIsland(_ f: @escaping (inout AlkuGramSettings) -> Void) {
    AlkuGramSettingsStore.shared.update { settings in
        var settings = settings
        f(&settings)
        return settings
    }
}

private final class IslandSettingsArguments {
    let selectStyle: (AlkuGramIslandStyle) -> Void
    let choosePhoto: () -> Void
    let pickColor: () -> Void
    let movePhoto: (CGFloat, CGPoint) -> Void

    init(selectStyle: @escaping (AlkuGramIslandStyle) -> Void, choosePhoto: @escaping () -> Void, pickColor: @escaping () -> Void, movePhoto: @escaping (CGFloat, CGPoint) -> Void) {
        self.selectStyle = selectStyle
        self.choosePhoto = choosePhoto
        self.pickColor = pickColor
        self.movePhoto = movePhoto
    }
}

private enum IslandSettingsSection: Int32 {
    case preview
    case style
    case text
}

private enum IslandSettingsEntry: ItemListNodeEntry {
    case preview(AlkuGramIslandAppearance)
    case previewFooter(String)
    case styleHeader
    case style(AlkuGramIslandStyle, String, String, Bool)
    case choosePhoto
    case styleFooter
    case textHeader
    case label(Bool)
    case caption(Bool)
    case automaticColor(Bool)
    case color(UInt32)
    case textFooter

    var section: ItemListSectionId {
        switch self {
        case .preview, .previewFooter:
            return IslandSettingsSection.preview.rawValue
        case .styleHeader, .style, .choosePhoto, .styleFooter:
            return IslandSettingsSection.style.rawValue
        case .textHeader, .label, .caption, .automaticColor, .color, .textFooter:
            return IslandSettingsSection.text.rawValue
        }
    }

    var stableId: Int32 {
        switch self {
        case .preview:
            return 0
        case .previewFooter:
            return 1
        case .styleHeader:
            return 10
        case let .style(style, _, _, _):
            return 20 + (Int32(alkuGramIslandStyles.firstIndex(where: { $0.value == style }) ?? 0)) * 2
        case .choosePhoto:
            // Right below "Your Photo".
            return 21
        case .styleFooter:
            return 50
        case .textHeader:
            return 60
        case .label:
            return 61
        case .caption:
            return 62
        case .automaticColor:
            return 63
        case .color:
            return 64
        case .textFooter:
            return 65
        }
    }

    static func <(lhs: IslandSettingsEntry, rhs: IslandSettingsEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! IslandSettingsArguments
        switch self {
        case let .preview(appearance):
            return IslandPreviewItem(presentationData: presentationData, appearance: appearance, sectionId: self.section, movePhoto: arguments.movePhoto)
        case let .previewFooter(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case .styleHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("ОФОРМЛЕНИЕ ОСТРОВКА", "ISLAND STYLE", "灵动岛样式", "نمط الجزيرة"), sectionId: self.section)
        case let .style(style, title, subtitle, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, subtitle: subtitle, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.selectStyle(style)
            })
        case .choosePhoto:
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Выбрать другое фото", "Choose Another Photo", "选择其他照片", "اختيار صورة أخرى"), kind: .generic, alignment: .natural, sectionId: self.section, style: .blocks, action: {
                arguments.choosePhoto()
            })
        case .styleFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuGramIslandFooterText), sectionId: self.section)
        case .textHeader:
            return ItemListSectionHeaderItem(presentationData: presentationData, text: alkuL("НАДПИСЬ ALKUGRAM", "ALKUGRAM LABEL", "ALKUGRAM 标签", "تسمية ALKUGRAM"), sectionId: self.section)
        case let .label(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("На островке", "On the Island", "灵动岛上", "على الجزيرة"), text: alkuL("Видна только на скриншотах", "Visible only on screenshots", "仅在截图中可见", "تظهر فقط في لقطات الشاشة"), textColor: .primary, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                alkuGramUpdateIsland { $0.islandLabel = value }
            })
        case let .caption(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Под островком", "Under the Island", "灵动岛下方", "تحت الجزيرة"), text: alkuL("Видна и на экране, и на скриншотах", "Visible on screen and on screenshots", "在屏幕和截图中均可见", "تظهر على الشاشة وفي لقطات الشاشة"), textColor: .primary, value: value, maximumNumberOfLines: 3, sectionId: self.section, style: .blocks, updated: { value in
                alkuGramUpdateIsland { $0.islandCaption = value }
            })
        case let .automaticColor(value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Цвет автоматически", "Automatic Color", "自动颜色", "لون تلقائي"), textColor: .primary, value: value, sectionId: self.section, style: .blocks, updated: { value in
                if value {
                    alkuGramUpdateIsland { $0.islandTextColor = -1 }
                } else {
                    alkuGramUpdateIsland { $0.islandTextColor = 0xffffff }
                    arguments.pickColor()
                }
            })
        case let .color(value):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: alkuL("Цвет надписи", "Label Color", "标签颜色", "لون التسمية"), label: "", labelStyle: .color(UIColor(rgb: value)), sectionId: self.section, style: .blocks, action: {
                arguments.pickColor()
            })
        case .textFooter:
            return ItemListTextItem(presentationData: presentationData, text: .plain(alkuL("Автоматический цвет подбирается по фото так, чтобы надпись читалась: белый на тёмном, чёрный на светлом.", "The automatic color follows the photo so that the label stays readable: white on dark, black on light.", "自动颜色会根据照片选择，以确保标签清晰可读：深色背景用白色，浅色背景用黑色。", "يتبع اللون التلقائي الصورة لتبقى التسمية مقروءة: أبيض على الداكن وأسود على الفاتح.")), sectionId: self.section)
        }
    }
}

/// "Dynamic Island" screen, opened from Settings ▸ Appearance and from the AlkuGram settings.
public func alkuGramIslandSettingsController(context: AccountContext) -> ViewController {
    var presentImpl: ((ViewController) -> Void)?
    var pushImpl: ((ViewController) -> Void)?
    let photoDisposable = MetaDisposable()

    let applyPhoto: (UIImage) -> Void = { image in
        guard AlkuGramIslandPhoto.store(image) else {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            presentImpl?(textAlertController(context: context, title: nil, text: alkuL("Не удалось сохранить фото.", "The photo could not be saved.", "无法保存照片。", "تعذّر حفظ الصورة."), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]))
            return
        }
        alkuGramUpdateIsland { settings in
            settings.islandPhotoVersion += 1
            settings.islandPhotoZoom = 1000
            settings.islandPhotoX = 500
            settings.islandPhotoY = 500
            settings.islandStyle = AlkuGramIslandStyle.photo.rawValue
        }
    }
    let choosePhoto: () -> Void = {
        let picker = context.sharedContext.makeMediaPickerScreen(context: context, hasSearch: false, completion: { result in
            if let image = result as? UIImage {
                applyPhoto(image)
            } else if let asset = result as? PHAsset {
                photoDisposable.set((alkuGramIslandAssetImage(asset)
                |> deliverOnMainQueue).start(next: { image in
                    applyPhoto(image)
                }))
            }
        })
        pushImpl?(picker)
    }

    let arguments = IslandSettingsArguments(selectStyle: { style in
        if style == .photo && AlkuGramSettingsStore.shared.current.islandPhotoVersion == 0 {
            choosePhoto()
            return
        }
        alkuGramUpdateIsland { $0.islandStyle = style.rawValue }
    }, choosePhoto: choosePhoto, pickColor: {
        let current = AlkuGramSettingsStore.shared.current.islandTextColor
        // The picker reports every move of the finger; each save writes all settings.
        var pendingColor: Int?
        let picker = ColorPickerScreen(context: context, initialColor: DrawingColor(color: UIColor(rgb: UInt32(max(0, current) & 0xffffff))), updated: { color in
            let isScheduled = pendingColor != nil
            pendingColor = Int(color.toUIColor().withAlphaComponent(1.0).rgb)
            if isScheduled {
                return
            }
            Queue.mainQueue().after(0.06, {
                guard let color = pendingColor else {
                    return
                }
                pendingColor = nil
                alkuGramUpdateIsland { $0.islandTextColor = color }
            })
        }, openEyedropper: nil, hasOpacity: false)
        presentImpl?(picker)
    }, movePhoto: { zoom, center in
        alkuGramUpdateIsland { settings in
            settings.islandPhotoZoom = Int((zoom * 1000.0).rounded())
            settings.islandPhotoX = Int((center.x * 1000.0).rounded())
            settings.islandPhotoY = Int((center.y * 1000.0).rounded())
        }
    })

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        AlkuGramSettingsStore.shared.settings
    )
    |> map { presentationData, settings -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let appearance = AlkuGramIslandAppearance(settings: settings)
        var entries: [IslandSettingsEntry] = [.preview(appearance)]
        if appearance.style == .photo {
            entries.append(.previewFooter(alkuL("Двигайте фото пальцем, двумя — приближайте.", "Drag the photo to move it, pinch to zoom.", "拖动照片以移动，双指缩放。", "اسحب الصورة لتحريكها، واقرصها للتكبير.")))
        }
        entries.append(.styleHeader)
        for style in alkuGramIslandStyles {
            entries.append(.style(style.value, style.title, style.subtitle, style.value == appearance.style))
            // The list needs its rows in the order of their ids.
            if style.value == .photo && appearance.style == .photo {
                entries.append(.choosePhoto)
            }
        }
        entries.append(.styleFooter)
        if appearance.style != .none {
            entries.append(.textHeader)
            entries.append(.label(appearance.showsLabel))
            entries.append(.caption(appearance.showsCaption))
            entries.append(.automaticColor(appearance.textColor == nil))
            if let textColor = appearance.textColor {
                entries.append(.color(textColor))
            }
            entries.append(.textFooter)
        }
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(alkuL("Островок", "Dynamic Island", "灵动岛", "الجزيرة الديناميكية")), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        photoDisposable.dispose()
    }
    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] c in
        controller?.present(c, in: .window(.root))
    }
    pushImpl = { [weak controller] c in
        controller?.push(c)
    }
    return controller
}

/// The picked photo, large enough for the decoration at any zoom.
private func alkuGramIslandAssetImage(_ asset: PHAsset) -> Signal<UIImage, NoError> {
    return Signal { subscriber in
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        let request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1280.0, height: 1280.0), contentMode: .aspectFit, options: options, resultHandler: { image, info in
            if let isDegraded = info?[PHImageResultIsDegradedKey] as? Bool, isDegraded {
                return
            }
            if let image {
                subscriber.putNext(image)
            }
            subscriber.putCompletion()
        })
        return ActionDisposable {
            PHImageManager.default().cancelImageRequest(request)
        }
    }
}

/// The top of a phone's screen with the decoration on it, as a screenshot shows it. The user's own photo is moved with
/// a finger and zoomed with two.
private final class IslandPreviewItem: ListViewItem, ItemListItem {
    let presentationData: ItemListPresentationData
    let appearance: AlkuGramIslandAppearance
    let sectionId: ItemListSectionId
    let movePhoto: (CGFloat, CGPoint) -> Void
    let tag: ItemListItemTag? = nil

    init(presentationData: ItemListPresentationData, appearance: AlkuGramIslandAppearance, sectionId: ItemListSectionId, movePhoto: @escaping (CGFloat, CGPoint) -> Void) {
        self.presentationData = presentationData
        self.appearance = appearance
        self.sectionId = sectionId
        self.movePhoto = movePhoto
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = IslandPreviewItemNode()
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
            guard let nodeValue = node() as? IslandPreviewItemNode else {
                return
            }
            let makeLayout = nodeValue.asyncLayout()
            async {
                let (layout, apply) = makeLayout(self, params, itemListNeighbors(item: self, topFacet: neighbors.previous?.base(ItemListNeighborFacet.self), bottomFacet: neighbors.next?.base(ItemListNeighborFacet.self)))
                Queue.mainQueue().async {
                    completion(layout, { _ in apply() })
                }
            }
        }
    }

    let selectable = false
}

private final class IslandPreviewItemNode: ListViewItemNode, ItemListItemNode, ASGestureRecognizerDelegate {
    private let backgroundNode: ASDisplayNode
    private let maskNode: ASImageNode
    private var item: IslandPreviewItem?

    private let islandView = AlkuGramIslandView()
    /// Takes the touches: a little larger than the decoration.
    private let touchView = UIView()
    private let emptyView = UIView()
    private var gestureStart: (frame: CGRect, zoom: CGFloat)?
    private var gestureAppearance: AlkuGramIslandAppearance?

    var tag: ItemListItemTag? {
        return self.item?.tag
    }

    override var canBeSelected: Bool {
        return false
    }

    init() {
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.isLayerBacked = true
        self.maskNode = ASImageNode()
        self.maskNode.isUserInteractionEnabled = false

        super.init(layerBacked: false)
    }

    override func didLoad() {
        super.didLoad()

        self.emptyView.backgroundColor = .black
        self.view.addSubview(self.emptyView)
        self.view.addSubview(self.islandView)
        self.view.addSubview(self.touchView)
        let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        panRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        self.touchView.addGestureRecognizer(panRecognizer)
        let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.pinchGesture(_:)))
        pinchRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        self.touchView.addGestureRecognizer(pinchRecognizer)
        // The list must not scroll under a drag that moves the photo, nor the screen be swiped away.
        self.touchView.disablesInteractiveTransitionGestureRecognizer = true
        self.touchView.isAccessibilityElement = false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return otherGestureRecognizer.view === self.touchView
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return otherGestureRecognizer.view !== self.touchView && otherGestureRecognizer is UIPanGestureRecognizer
    }

    private func beginPhotoGesture() {
        guard self.gestureStart == nil, let item = self.item, let imageSize = self.islandView.photoSize else {
            return
        }
        let bounds = self.islandView.pictureBounds
        self.gestureAppearance = item.appearance
        self.gestureStart = (AlkuGramIslandPhoto.imageFrame(imageSize: imageSize, in: bounds, zoom: item.appearance.photoZoom, center: item.appearance.photoCenter), min(AlkuGramIslandPhoto.maxZoom, max(1.0, item.appearance.photoZoom)))
    }

    private func updatePhotoGesture() {
        guard let gestureStart = self.gestureStart, var appearance = self.gestureAppearance, let imageSize = self.islandView.photoSize, let geometry = self.geometry else {
            return
        }
        var translation = CGPoint()
        var pinch: CGFloat = 1.0
        for recognizer in self.touchView.gestureRecognizers ?? [] {
            guard recognizer.state == .began || recognizer.state == .changed || recognizer.state == .ended else {
                continue
            }
            if let recognizer = recognizer as? UIPanGestureRecognizer {
                translation = recognizer.translation(in: self.touchView)
            } else if let recognizer = recognizer as? UIPinchGestureRecognizer {
                pinch = recognizer.scale
            }
        }
        let bounds = self.islandView.pictureBounds
        let zoom = min(AlkuGramIslandPhoto.maxZoom, max(1.0, gestureStart.zoom * pinch))
        let startCenter = AlkuGramIslandPhoto.center(imageFrame: gestureStart.frame, in: bounds)
        let size = AlkuGramIslandPhoto.imageFrame(imageSize: imageSize, in: bounds, zoom: zoom, center: startCenter).size
        let wanted = CGPoint(x: startCenter.x - translation.x / size.width, y: startCenter.y - translation.y / size.height)
        // What is stored is what the edges allowed, so the next drag starts from the picture on screen.
        let frame = AlkuGramIslandPhoto.imageFrame(imageSize: imageSize, in: bounds, zoom: zoom, center: wanted)
        appearance.photoZoom = zoom
        appearance.photoCenter = AlkuGramIslandPhoto.center(imageFrame: frame, in: bounds)
        self.gestureAppearance = appearance
        self.islandView.update(appearance: appearance, geometry: geometry)
    }

    private func endPhotoGesture() {
        for recognizer in self.touchView.gestureRecognizers ?? [] where recognizer.state == .began || recognizer.state == .changed {
            return
        }
        guard self.gestureStart != nil, let appearance = self.gestureAppearance else {
            return
        }
        self.gestureStart = nil
        self.gestureAppearance = nil
        self.item?.movePhoto(appearance.photoZoom, appearance.photoCenter)
    }

    @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
        self.handleGesture(recognizer.state)
    }

    @objc private func pinchGesture(_ recognizer: UIPinchGestureRecognizer) {
        self.handleGesture(recognizer.state)
    }

    private func handleGesture(_ state: UIGestureRecognizer.State) {
        switch state {
        case .began:
            self.beginPhotoGesture()
            self.updatePhotoGesture()
        case .changed:
            self.updatePhotoGesture()
        case .ended:
            self.updatePhotoGesture()
            self.endPhotoGesture()
        case .cancelled, .failed:
            self.endPhotoGesture()
        default:
            break
        }
    }

    private var geometry: AlkuGramIslandView.Geometry?

    func asyncLayout() -> (_ item: IslandPreviewItem, _ params: ListViewItemLayoutParams, _ neighbors: ItemListNeighbors) -> (ListViewItemNodeLayout, () -> Void) {
        return { [weak self] item, params, neighbors in
            let contentSize = CGSize(width: params.width, height: 148.0)
            let insets = itemListNeighborsGroupedInsets(neighbors, params)
            let separatorHeight = UIScreenPixel
            return (ListViewItemNodeLayout(contentSize: contentSize, insets: insets), { [weak self] in
                guard let self else {
                    return
                }
                self.item = item
                let theme = item.presentationData.theme
                self.backgroundNode.backgroundColor = theme.list.itemBlocksBackgroundColor
                if self.backgroundNode.supernode == nil {
                    self.insertSubnode(self.backgroundNode, at: 0)
                }
                if self.maskNode.supernode == nil {
                    self.insertSubnode(self.maskNode, aboveSubnode: self.backgroundNode)
                }
                self.maskNode.image = itemListHasRoundedBlockLayout(params) ? PresentationResourcesItemList.cornersImage(theme, top: true, bottom: true, glass: true) : nil
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: -min(insets.top, separatorHeight)), size: CGSize(width: params.width, height: contentSize.height + min(insets.top, separatorHeight) + min(insets.bottom, separatorHeight)))
                self.maskNode.frame = self.backgroundNode.frame.inset(by: UIEdgeInsets(top: 0.0, left: params.leftInset, bottom: 0.0, right: params.rightInset))

                // Twice the island's size, with the caption strip's place below it.
                let scale: CGFloat = 2.0
                let islandSize = CGSize(width: 118.0 * scale, height: 31.0 * scale)
                let stripSize = CGSize(width: islandSize.width, height: 15.0 * scale)
                let gap: CGFloat = 5.0 * scale
                let showsCaption = item.appearance.showsCaption && item.appearance.style != .none
                let height = islandSize.height + (showsCaption ? gap + stripSize.height : 0.0)
                let bandWidth = params.width - params.leftInset - params.rightInset
                let frame = CGRect(x: params.leftInset + floor((bandWidth - islandSize.width) / 2.0), y: floor((contentSize.height - height) / 2.0), width: islandSize.width, height: islandSize.height + gap + stripSize.height)
                let geometry = AlkuGramIslandView.Geometry(
                    designRect: CGRect(origin: CGPoint(), size: islandSize),
                    stripRect: CGRect(origin: CGPoint(x: 0.0, y: islandSize.height + gap), size: stripSize),
                    isNotch: false,
                    scale: scale
                )
                self.geometry = geometry
                self.islandView.frame = frame
                // A change that arrives while a finger moves the photo must not take it back.
                if self.gestureStart == nil {
                    self.islandView.update(appearance: item.appearance, geometry: geometry)
                }
                self.emptyView.frame = CGRect(origin: frame.origin, size: islandSize)
                self.emptyView.layer.cornerRadius = islandSize.height / 2.0
                self.emptyView.isHidden = item.appearance.style != .none
                self.touchView.frame = CGRect(origin: frame.origin, size: CGSize(width: islandSize.width, height: height)).insetBy(dx: -16.0, dy: -16.0)
                self.touchView.isUserInteractionEnabled = item.appearance.style == .photo
            })
        }
    }
}
