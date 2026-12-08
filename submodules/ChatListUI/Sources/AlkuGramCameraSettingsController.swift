import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

/// AlkuGram: camera quality settings — per-camera resolution and frame rate, 0.5x and quality of round videos.
private final class AlkuGramCameraCardView: UIView {
    private let titleLabel = UILabel()
    private var rows: [(label: UILabel?, control: UIView)] = []
    private let footerLabel = UILabel()

    init(title: String, footer: String? = nil) {
        super.init(frame: .zero)
        self.layer.cornerRadius = 26.0
        self.layer.cornerCurve = .continuous
        self.titleLabel.text = title
        self.titleLabel.font = UIFont.systemFont(ofSize: 20.0, weight: .semibold)
        self.titleLabel.numberOfLines = 0
        self.addSubview(self.titleLabel)
        if let footer {
            self.footerLabel.text = footer
            self.footerLabel.font = UIFont.systemFont(ofSize: 15.0)
            self.footerLabel.numberOfLines = 0
            self.addSubview(self.footerLabel)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func addRow(label: String?, control: UIView) {
        var labelView: UILabel?
        if let label {
            let view = UILabel()
            view.text = label
            view.font = UIFont.systemFont(ofSize: 15.0)
            self.addSubview(view)
            labelView = view
        }
        self.addSubview(control)
        self.rows.append((labelView, control))
    }

    func apply(theme: PresentationTheme) {
        self.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.titleLabel.textColor = theme.list.itemPrimaryTextColor
        self.footerLabel.textColor = theme.list.itemSecondaryTextColor
        for row in self.rows {
            row.label?.textColor = theme.list.itemSecondaryTextColor
        }
    }

    /// Lays out the subviews for the given width and returns the resulting height.
    func layout(width: CGFloat, trailingAccessory: UIView? = nil) -> CGFloat {
        let inset: CGFloat = 20.0
        var y: CGFloat = 18.0
        var titleWidth = width - inset * 2.0
        if let trailingAccessory {
            let size = trailingAccessory.intrinsicContentSize
            titleWidth -= size.width + 12.0
            trailingAccessory.frame = CGRect(origin: CGPoint(x: width - inset - size.width, y: y - 2.0), size: size)
        }
        let titleSize = self.titleLabel.sizeThatFits(CGSize(width: titleWidth, height: .greatestFiniteMagnitude))
        self.titleLabel.frame = CGRect(x: inset, y: y, width: titleWidth, height: titleSize.height)
        y += titleSize.height
        for row in self.rows {
            if let label = row.label {
                y += 14.0
                let size = label.sizeThatFits(CGSize(width: width - inset * 2.0, height: .greatestFiniteMagnitude))
                label.frame = CGRect(x: inset, y: y, width: width - inset * 2.0, height: size.height)
                y += size.height
            }
            y += 10.0
            row.control.frame = CGRect(x: inset, y: y, width: width - inset * 2.0, height: 40.0)
            y += 40.0
        }
        if self.footerLabel.superview != nil {
            y += 8.0
            let size = self.footerLabel.sizeThatFits(CGSize(width: width - inset * 2.0, height: .greatestFiniteMagnitude))
            self.footerLabel.frame = CGRect(x: inset, y: y, width: width - inset * 2.0, height: size.height)
            y += size.height
        }
        return y + 18.0
    }
}

private func makeSegmentedControl(items: [String], selectedIndex: Int, changed: @escaping (Int) -> Void) -> UISegmentedControl {
    let control = UISegmentedControl(items: items)
    control.selectedSegmentIndex = selectedIndex
    control.addAction(UIAction { action in
        if let control = action.sender as? UISegmentedControl {
            changed(control.selectedSegmentIndex)
        }
    }, for: .valueChanged)
    return control
}

public final class AlkuGramCameraSettingsController: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let scrollView = UIScrollView()
    private var cards: [AlkuGramCameraCardView] = []
    private let ultraWideSwitch = UISwitch()
    private var segmentedControls: [UISegmentedControl] = []

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = alkuL("Управление камерой", "Camera Control", "相机控制", "التحكم بالكاميرا")
        self.navigationPresentation = .default

        self.presentationDataDisposable = (context.sharedContext.presentationData
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            guard let self, self.presentationData.theme !== presentationData.theme else {
                return
            }
            self.presentationData = presentationData
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: presentationData), transition: .immediate)
            self.applyTheme()
        })
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.presentationDataDisposable?.dispose()
    }

    override public func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNodeDidLoad()

        self.scrollView.alwaysBounceVertical = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.displayNode.view.addSubview(self.scrollView)

        let settings = AlkuGramSettingsStore.shared.current
        let update: ((inout AlkuGramSettings) -> Void) -> Void = { f in
            AlkuGramSettingsStore.shared.update { settings in
                var settings = settings
                f(&settings)
                return settings
            }
        }
        let resolutions = ["4K", "1080p", "720p"]
        let frameRates = ["30 FPS", "60 FPS"]

        let back = AlkuGramCameraCardView(title: alkuL("Задняя камера", "Back Camera", "后置摄像头", "الكاميرا الخلفية"))
        back.addRow(label: alkuL("Разрешение", "Resolution", "分辨率", "الدقة"), control: self.segmented(items: resolutions, selectedIndex: settings.cameraBackResolution, changed: { index in
            update { $0.cameraBackResolution = index }
        }))
        back.addRow(label: alkuL("Частота кадров", "Frame Rate", "帧率", "معدل الإطارات"), control: self.segmented(items: frameRates, selectedIndex: settings.cameraBackFps >= 60 ? 1 : 0, changed: { index in
            update { $0.cameraBackFps = index == 1 ? 60 : 30 }
        }))

        let front = AlkuGramCameraCardView(title: alkuL("Фронтальная камера", "Front Camera", "前置摄像头", "الكاميرا الأمامية"))
        front.addRow(label: alkuL("Разрешение", "Resolution", "分辨率", "الدقة"), control: self.segmented(items: resolutions, selectedIndex: settings.cameraFrontResolution, changed: { index in
            update { $0.cameraFrontResolution = index }
        }))
        front.addRow(label: alkuL("Частота кадров", "Frame Rate", "帧率", "معدل الإطارات"), control: self.segmented(items: frameRates, selectedIndex: settings.cameraFrontFps >= 60 ? 1 : 0, changed: { index in
            update { $0.cameraFrontFps = index == 1 ? 60 : 30 }
        }))


        let startBack = AlkuGramCameraCardView(title: alkuL("Кружки с задней камеры", "Video Messages from Back Camera", "后置摄像头视频消息", "رسائل فيديو من الكاميرا الخلفية"), footer: alkuL("Запись кружка сразу начинается с задней камеры. Переключить камеру во время записи можно как обычно.", "Video message recording starts with the back camera. You can still switch cameras while recording.", "视频消息录制默认从后置摄像头开始。录制中仍可照常切换摄像头。", "يبدأ تسجيل رسالة الفيديو بالكاميرا الخلفية. يمكنك تبديل الكاميرا أثناء التسجيل كالمعتاد."))
        self.ultraWideSwitch.isOn = settings.roundVideoStartBack
        self.ultraWideSwitch.addAction(UIAction { action in
            if let control = action.sender as? UISwitch {
                update { $0.roundVideoStartBack = control.isOn }
            }
        }, for: .valueChanged)
        startBack.addSubview(self.ultraWideSwitch)

        let quality = AlkuGramCameraCardView(title: alkuL("Битрейт записи", "Recording Bitrate", "录制比特率", "معدل بت التسجيل"), footer: alkuL("Низкий — как в Telegram: 400×400, 1 Мбит/с, до 60 с.\nСредний — 512×512, 2 Мбит/с, до \(Int(alkuGramRoundVideoMaxDuration(quality: 1))) с.\nВысокий — 640×640, 4 Мбит/с, до \(Int(alkuGramRoundVideoMaxDuration(quality: 2))) с.\nДлиннее Telegram превращает кружок в обычное видео, поэтому запись останавливается сама. Разрешение и частота кадров камер выше тоже относятся к кружкам.", "Low — as in Telegram: 400×400, 1 Mbps, up to 60 s.\nMedium — 512×512, 2 Mbps, up to \(Int(alkuGramRoundVideoMaxDuration(quality: 1))) s.\nHigh — 640×640, 4 Mbps, up to \(Int(alkuGramRoundVideoMaxDuration(quality: 2))) s.\nLonger ones are turned into regular videos by Telegram, so recording stops by itself. Camera resolution and frame rate above also apply to video messages.", "低 — 与 Telegram 相同：400×400，1 Mbps，最长 60 秒。\n中 — 512×512，2 Mbps，最长 \(Int(alkuGramRoundVideoMaxDuration(quality: 1))) 秒。\n高 — 640×640，4 Mbps，最长 \(Int(alkuGramRoundVideoMaxDuration(quality: 2))) 秒。\n超过 Telegram 限制会将视频消息转为普通视频，因此录制会自动停止。更高的相机分辨率和帧率同样适用于视频消息。", "منخفض — كما في Telegram: 400×400، 1 Mbps، حتى 60 ث.\nمتوسط — 512×512، 2 Mbps، حتى \(Int(alkuGramRoundVideoMaxDuration(quality: 1))) ث.\nعالٍ — 640×640، 4 Mbps، حتى \(Int(alkuGramRoundVideoMaxDuration(quality: 2))) ث.\nما يتجاوز ذلك يحوّله Telegram إلى فيديو عادي، لذا يتوقف التسجيل تلقائيًا. دقة الكاميرا ومعدل الإطارات الأعلى ينطبقان أيضًا على رسائل الفيديو."))
        quality.addRow(label: alkuL("Видео-кружки", "Video Messages", "视频消息", "رسائل فيديو"), control: self.segmented(items: [alkuL("Низкий", "Low", "低", "منخفض"), alkuL("Средний", "Medium", "中等", "متوسط"), alkuL("Высокий", "High", "高", "عالٍ")], selectedIndex: settings.roundVideoQuality, changed: { index in
            update { $0.roundVideoQuality = index }
        }))

        self.cards = [back, front, startBack, quality]
        for card in self.cards {
            self.scrollView.addSubview(card)
        }
        self.applyTheme()
    }

    private func segmented(items: [String], selectedIndex: Int, changed: @escaping (Int) -> Void) -> UISegmentedControl {
        let control = makeSegmentedControl(items: items, selectedIndex: max(0, min(items.count - 1, selectedIndex)), changed: changed)
        self.segmentedControls.append(control)
        return control
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        let style: UIUserInterfaceStyle = theme.overallDarkAppearance ? .dark : .light
        for card in self.cards {
            card.overrideUserInterfaceStyle = style
            card.apply(theme: theme)
        }
        self.ultraWideSwitch.onTintColor = theme.list.itemSwitchColors.positiveColor
        for control in self.segmentedControls {
            control.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 16.0, weight: .medium), .foregroundColor: theme.list.itemPrimaryTextColor], for: .normal)
        }
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        let navigationHeight = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.scrollView.frame = CGRect(origin: .zero, size: layout.size)

        let sideInset: CGFloat = max(16.0, layout.safeInsets.left + 16.0)
        let width = min(600.0, layout.size.width - sideInset * 2.0)
        let x = floor((layout.size.width - width) / 2.0)
        var y = navigationHeight + 16.0
        for card in self.cards {
            let height = card.layout(width: width, trailingAccessory: card.subviews.contains(self.ultraWideSwitch) ? self.ultraWideSwitch : nil)
            card.frame = CGRect(x: x, y: y, width: width, height: height)
            y += height + 16.0
        }
        self.scrollView.contentSize = CGSize(width: layout.size.width, height: y + layout.intrinsicInsets.bottom + 16.0)
    }
}

public func alkuGramCameraSettingsController(context: AccountContext) -> ViewController {
    return AlkuGramCameraSettingsController(context: context)
}
