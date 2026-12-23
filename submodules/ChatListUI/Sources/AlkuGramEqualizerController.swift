import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import TelegramUIPreferences
import UniversalMediaPlayer

/// AlkuGram: the music equalizer — on/off, presets and ten bands. Changes reach the playing track at once.
public final class AlkuGramEqualizerController: ViewController {
    private let context: AccountContext
    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?

    private let scrollView = UIScrollView()

    private let switchCard = UIView()
    private let switchTitle = UILabel()
    private let switchSubtitle = UILabel()
    private let enabledSwitch = UISwitch()

    private let presetsTitle = UILabel()
    private let presetsScroll = UIScrollView()
    private var presetButtons: [(id: String, button: UIButton)] = []

    private let bandsCard = UIView()
    private var sliders: [UISlider] = []
    private var frequencyLabels: [UILabel] = []
    private var gainLabels: [UILabel] = []
    private let topScaleLabel = UILabel()
    private let middleScaleLabel = UILabel()
    private let bottomScaleLabel = UILabel()

    private let footerLabel = UILabel()

    public init(context: AccountContext) {
        self.context = context
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = alkuL("Эквалайзер", "Equalizer", "均衡器", "المعادل")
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
        self.scrollView.delaysContentTouches = false
        self.displayNode.view.addSubview(self.scrollView)

        let equalizer = AlkuGramEqualizer.shared

        for card in [self.switchCard, self.bandsCard] {
            card.layer.cornerRadius = 26.0
            card.layer.cornerCurve = .continuous
            self.scrollView.addSubview(card)
        }

        self.switchTitle.text = alkuL("Эквалайзер", "Equalizer", "均衡器", "المعادل")
        self.switchTitle.font = UIFont.systemFont(ofSize: 17.0)
        self.switchSubtitle.text = alkuL("Для музыки и видео. Голосовые и кружки не меняются", "For music and video. Voice and video messages are not changed", "适用于音乐和视频。语音消息和圆形视频不变", "للموسيقى والفيديو. لا تتغير الرسائل الصوتية والفيديو الدائرية")
        self.switchSubtitle.font = UIFont.systemFont(ofSize: 13.0)
        self.switchSubtitle.numberOfLines = 0
        self.enabledSwitch.isOn = equalizer.isEnabled
        self.enabledSwitch.addAction(UIAction { [weak self] action in
            guard let control = action.sender as? UISwitch else { return }
            AlkuGramEqualizer.shared.setEnabled(control.isOn)
            self?.updateState()
        }, for: .valueChanged)
        self.switchCard.addSubview(self.switchTitle)
        self.switchCard.addSubview(self.switchSubtitle)
        self.switchCard.addSubview(self.enabledSwitch)

        self.presetsTitle.text = alkuL("ПРЕСЕТЫ", "PRESETS", "预设", "الإعدادات المسبقة")
        self.presetsTitle.font = UIFont.systemFont(ofSize: 13.0)
        self.scrollView.addSubview(self.presetsTitle)
        self.presetsScroll.showsHorizontalScrollIndicator = false
        self.presetsScroll.alwaysBounceHorizontal = true
        self.scrollView.addSubview(self.presetsScroll)
        var presetItems: [(String, String)] = AlkuGramEqualizer.presets.map { ($0.id, alkuL($0.titleRu, $0.titleEn, $0.titleZh, $0.titleAr)) }
        presetItems.append((AlkuGramEqualizer.customPresetId, alkuL("Свой", "Custom", "自定义", "مخصص")))
        for (id, title) in presetItems {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = UIFont.systemFont(ofSize: 15.0, weight: .medium)
            button.layer.cornerRadius = 17.0
            button.layer.cornerCurve = .continuous
            button.addAction(UIAction { [weak self] _ in
                if let preset = AlkuGramEqualizer.presets.first(where: { $0.id == id }) {
                    AlkuGramEqualizer.shared.applyPreset(preset)
                    if !AlkuGramEqualizer.shared.isEnabled {
                        AlkuGramEqualizer.shared.setEnabled(true)
                        self?.enabledSwitch.setOn(true, animated: true)
                    }
                } else if id == AlkuGramEqualizer.customPresetId, let gain = AlkuGramEqualizer.shared.gains.first {
                    // "Custom" keeps the bands as they are, to be changed from there.
                    AlkuGramEqualizer.shared.setGain(gain, band: 0)
                }
                self?.updateState()
            }, for: .touchUpInside)
            self.presetsScroll.addSubview(button)
            self.presetButtons.append((id, button))
        }

        for label in [self.topScaleLabel, self.middleScaleLabel, self.bottomScaleLabel] {
            label.font = UIFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
            label.textAlignment = .right
            self.bandsCard.addSubview(label)
        }
        self.topScaleLabel.text = "+12"
        self.middleScaleLabel.text = "0"
        self.bottomScaleLabel.text = "−12"

        for (index, frequency) in AlkuGramEqualizer.frequencies.enumerated() {
            let slider = UISlider()
            slider.minimumValue = AlkuGramEqualizer.gainRange.lowerBound
            slider.maximumValue = AlkuGramEqualizer.gainRange.upperBound
            slider.transform = CGAffineTransform(rotationAngle: -.pi / 2.0)
            slider.addAction(UIAction { [weak self] action in
                guard let slider = action.sender as? UISlider else { return }
                let value = (slider.value * 2.0).rounded() / 2.0
                AlkuGramEqualizer.shared.setGain(value, band: index)
                if !AlkuGramEqualizer.shared.isEnabled {
                    AlkuGramEqualizer.shared.setEnabled(true)
                    self?.enabledSwitch.setOn(true, animated: true)
                }
                self?.updateState(updateSliders: false)
            }, for: .valueChanged)
            self.bandsCard.addSubview(slider)
            self.sliders.append(slider)

            let frequencyLabel = UILabel()
            frequencyLabel.font = UIFont.systemFont(ofSize: 11.0, weight: .medium)
            frequencyLabel.textAlignment = .center
            frequencyLabel.text = frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
            self.bandsCard.addSubview(frequencyLabel)
            self.frequencyLabels.append(frequencyLabel)

            let gainLabel = UILabel()
            gainLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .regular)
            gainLabel.textAlignment = .center
            gainLabel.adjustsFontSizeToFitWidth = true
            gainLabel.minimumScaleFactor = 0.7
            self.bandsCard.addSubview(gainLabel)
            self.gainLabels.append(gainLabel)
        }

        self.footerLabel.text = alkuL("Полосы, Гц. Двигайте ползунки, чтобы сделать свой звук — изменения слышны сразу. Эквалайзер работает в плеере AlkuGram, наушники и динамик — любые.", "Bands, Hz. Move the sliders to shape your own sound; changes are heard at once. The equalizer works in AlkuGram's player with any headphones or speaker.", "频段，Hz。拖动滑块自定义音效，更改立即可听。均衡器适用于 AlkuGram 播放器，耳机或扬声器均可。", "نطاقات، Hz. حرّك المنزلقات لتشكيل صوتك؛ التغييرات تُسمع فورًا. يعمل المعادل في مشغل AlkuGram مع أي سماعات أو مكبّر.")
        self.footerLabel.font = UIFont.systemFont(ofSize: 13.0)
        self.footerLabel.numberOfLines = 0
        self.scrollView.addSubview(self.footerLabel)

        self.applyTheme()
        self.updateState()
    }

    private func updateState(updateSliders: Bool = true) {
        let equalizer = AlkuGramEqualizer.shared
        let gains = equalizer.gains
        let isEnabled = equalizer.isEnabled
        for (index, slider) in self.sliders.enumerated() {
            if updateSliders {
                slider.setValue(gains[index], animated: true)
            }
            slider.alpha = isEnabled ? 1.0 : 0.5
            let gain = gains[index]
            self.gainLabels[index].text = gain == 0 ? "0" : String(format: gain > 0 ? "+%.1f" : "%.1f", gain).replacingOccurrences(of: ".0", with: "")
        }
        self.applyPresetColors()
    }

    private func applyPresetColors() {
        let theme = self.presentationData.theme
        let selectedId = AlkuGramEqualizer.shared.presetId
        for (id, button) in self.presetButtons {
            let selected = id == selectedId
            button.backgroundColor = selected ? theme.list.itemAccentColor : theme.list.itemBlocksBackgroundColor
            button.setTitleColor(selected ? theme.list.itemCheckColors.foregroundColor : theme.list.itemPrimaryTextColor, for: .normal)
        }
    }

    private func applyTheme() {
        guard self.isNodeLoaded else {
            return
        }
        let theme = self.presentationData.theme
        self.statusBar.statusBarStyle = theme.rootController.statusBarStyle.style
        self.displayNode.backgroundColor = theme.list.blocksBackgroundColor
        self.switchCard.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.bandsCard.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.switchTitle.textColor = theme.list.itemPrimaryTextColor
        self.switchSubtitle.textColor = theme.list.itemSecondaryTextColor
        self.enabledSwitch.onTintColor = theme.list.itemSwitchColors.positiveColor
        self.presetsTitle.textColor = theme.list.freeTextColor
        self.footerLabel.textColor = theme.list.freeTextColor
        for label in [self.topScaleLabel, self.middleScaleLabel, self.bottomScaleLabel] {
            label.textColor = theme.list.itemSecondaryTextColor
        }
        for slider in self.sliders {
            slider.minimumTrackTintColor = theme.list.itemAccentColor
            slider.maximumTrackTintColor = theme.list.itemPlainSeparatorColor
        }
        for label in self.frequencyLabels {
            label.textColor = theme.list.itemPrimaryTextColor
        }
        for label in self.gainLabels {
            label.textColor = theme.list.itemSecondaryTextColor
        }
        self.applyPresetColors()
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)

        let navigationHeight = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.scrollView.frame = CGRect(origin: .zero, size: layout.size)

        let sideInset: CGFloat = max(16.0, max(layout.safeInsets.left, layout.safeInsets.right) + 16.0)
        let width = min(600.0, layout.size.width - sideInset * 2.0)
        let x = floor((layout.size.width - width) / 2.0)
        var y = navigationHeight + 16.0

        // On/off card.
        let switchSize = self.enabledSwitch.intrinsicContentSize
        let textWidth = width - 16.0 * 2.0 - switchSize.width - 12.0
        let subtitleHeight = ceil(self.switchSubtitle.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height)
        let switchCardHeight = 14.0 + 22.0 + 2.0 + subtitleHeight + 14.0
        self.switchCard.frame = CGRect(x: x, y: y, width: width, height: switchCardHeight)
        self.switchTitle.frame = CGRect(x: 16.0, y: 14.0, width: textWidth, height: 22.0)
        self.switchSubtitle.frame = CGRect(x: 16.0, y: 38.0, width: textWidth, height: subtitleHeight)
        self.enabledSwitch.frame = CGRect(origin: CGPoint(x: width - 16.0 - switchSize.width, y: floor((switchCardHeight - switchSize.height) / 2.0)), size: switchSize)
        y += switchCardHeight + 24.0

        // Presets.
        self.presetsTitle.frame = CGRect(x: x + 16.0, y: y, width: width - 32.0, height: 18.0)
        y += 26.0
        var presetX: CGFloat = sideInset
        for (_, button) in self.presetButtons {
            let size = button.sizeThatFits(CGSize(width: 300.0, height: 34.0))
            let buttonWidth = ceil(size.width) + 28.0
            button.frame = CGRect(x: presetX, y: 0.0, width: buttonWidth, height: 34.0)
            presetX += buttonWidth + 8.0
        }
        self.presetsScroll.frame = CGRect(x: 0.0, y: y, width: layout.size.width, height: 34.0)
        self.presetsScroll.contentSize = CGSize(width: presetX - 8.0 + sideInset, height: 34.0)
        y += 34.0 + 20.0

        // Bands.
        let bandsHeight: CGFloat = 280.0
        self.bandsCard.frame = CGRect(x: x, y: y, width: width, height: bandsHeight)
        let scaleWidth: CGFloat = 28.0
        let sliderTop: CGFloat = 22.0
        let sliderLength: CGFloat = bandsHeight - sliderTop - 50.0
        self.topScaleLabel.frame = CGRect(x: 6.0, y: sliderTop, width: scaleWidth - 4.0, height: 14.0)
        self.middleScaleLabel.frame = CGRect(x: 6.0, y: sliderTop + sliderLength / 2.0 - 7.0, width: scaleWidth - 4.0, height: 14.0)
        self.bottomScaleLabel.frame = CGRect(x: 6.0, y: sliderTop + sliderLength - 14.0, width: scaleWidth - 4.0, height: 14.0)
        let columnsX = scaleWidth + 8.0
        let columnWidth = (width - columnsX - 8.0) / CGFloat(self.sliders.count)
        for (index, slider) in self.sliders.enumerated() {
            let centerX = columnsX + columnWidth * (CGFloat(index) + 0.5)
            slider.bounds = CGRect(x: 0.0, y: 0.0, width: sliderLength, height: 30.0)
            slider.center = CGPoint(x: centerX, y: sliderTop + sliderLength / 2.0)
            self.gainLabels[index].frame = CGRect(x: centerX - columnWidth / 2.0, y: sliderTop + sliderLength + 6.0, width: columnWidth, height: 14.0)
            self.frequencyLabels[index].frame = CGRect(x: centerX - columnWidth / 2.0, y: sliderTop + sliderLength + 22.0, width: columnWidth, height: 16.0)
        }
        y += bandsHeight + 10.0

        let footerHeight = ceil(self.footerLabel.sizeThatFits(CGSize(width: width - 32.0, height: .greatestFiniteMagnitude)).height)
        self.footerLabel.frame = CGRect(x: x + 16.0, y: y, width: width - 32.0, height: footerHeight)
        y += footerHeight + 16.0

        self.scrollView.contentSize = CGSize(width: layout.size.width, height: y + layout.intrinsicInsets.bottom + 16.0)
    }
}
