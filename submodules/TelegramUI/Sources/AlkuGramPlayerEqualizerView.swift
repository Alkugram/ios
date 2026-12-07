import Foundation
import UIKit
import Display
import TelegramPresentationData
import TelegramUIPreferences
import UniversalMediaPlayer

/// AlkuGram: the equalizer as a panel of the full-screen player, shown in place of the cover (like the queue).
/// The same settings as Settings ▸ AlkuGram ▸ Equalizer; changes reach the playing track at once.
final class AlkuGramPlayerEqualizerView: UIView {
    private let titleLabel = UILabel()
    private let enabledSwitch = UISwitch()
    private let presetsScroll = UIScrollView()
    private var presetButtons: [(id: String, button: UIButton)] = []
    private var sliders: [UISlider] = []
    private var frequencyLabels: [UILabel] = []
    private let zeroLine = UIView()
    private var textColor: UIColor = .white
    private var accentColor: UIColor = .systemBlue

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.titleLabel.text = alkuL("Эквалайзер", "Equalizer")
        self.titleLabel.font = Font.semibold(17.0)
        self.addSubview(self.titleLabel)

        self.enabledSwitch.addAction(UIAction { [weak self] action in
            guard let control = action.sender as? UISwitch else { return }
            AlkuGramEqualizer.shared.setEnabled(control.isOn)
            self?.updateState()
        }, for: .valueChanged)
        self.addSubview(self.enabledSwitch)

        self.presetsScroll.showsHorizontalScrollIndicator = false
        self.presetsScroll.alwaysBounceHorizontal = true
        self.addSubview(self.presetsScroll)
        let isRussian = alkuL("ru", "en") == "ru"
        for preset in AlkuGramEqualizer.presets {
            let button = UIButton(type: .system)
            button.setTitle(isRussian ? preset.titleRu : preset.titleEn, for: .normal)
            button.titleLabel?.font = Font.medium(13.0)
            button.layer.cornerRadius = 15.0
            button.layer.cornerCurve = .continuous
            let id = preset.id
            button.addAction(UIAction { [weak self] _ in
                guard let preset = AlkuGramEqualizer.presets.first(where: { $0.id == id }) else { return }
                AlkuGramEqualizer.shared.applyPreset(preset)
                if !AlkuGramEqualizer.shared.isEnabled {
                    AlkuGramEqualizer.shared.setEnabled(true)
                }
                self?.updateState()
            }, for: .touchUpInside)
            self.presetsScroll.addSubview(button)
            self.presetButtons.append((id, button))
        }

        self.zeroLine.isUserInteractionEnabled = false
        self.addSubview(self.zeroLine)

        for (index, frequency) in AlkuGramEqualizer.frequencies.enumerated() {
            let slider = UISlider()
            slider.minimumValue = AlkuGramEqualizer.gainRange.lowerBound
            slider.maximumValue = AlkuGramEqualizer.gainRange.upperBound
            slider.transform = CGAffineTransform(rotationAngle: -.pi / 2.0)
            slider.addAction(UIAction { [weak self] action in
                guard let slider = action.sender as? UISlider else { return }
                AlkuGramEqualizer.shared.setGain((slider.value * 2.0).rounded() / 2.0, band: index)
                if !AlkuGramEqualizer.shared.isEnabled {
                    AlkuGramEqualizer.shared.setEnabled(true)
                }
                self?.updateState(updateSliders: false)
            }, for: .valueChanged)
            self.addSubview(slider)
            self.sliders.append(slider)

            let label = UILabel()
            label.font = Font.medium(11.0)
            label.textAlignment = .center
            label.text = frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
            self.addSubview(label)
            self.frequencyLabels.append(label)
        }
        self.updateState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(theme: PresentationTheme) {
        self.textColor = theme.list.itemPrimaryTextColor
        self.accentColor = theme.list.itemAccentColor
        self.titleLabel.textColor = self.textColor
        self.enabledSwitch.onTintColor = theme.list.itemSwitchColors.positiveColor
        self.zeroLine.backgroundColor = self.textColor.withAlphaComponent(0.15)
        for slider in self.sliders {
            slider.minimumTrackTintColor = self.textColor
            slider.maximumTrackTintColor = self.textColor.withAlphaComponent(0.2)
        }
        for label in self.frequencyLabels {
            label.textColor = self.textColor.withAlphaComponent(0.7)
        }
        self.updateState()
    }

    /// Re-reads the settings (they may have changed in Settings ▸ AlkuGram).
    func updateState(updateSliders: Bool = true) {
        let equalizer = AlkuGramEqualizer.shared
        let gains = equalizer.gains
        if self.enabledSwitch.isOn != equalizer.isEnabled {
            self.enabledSwitch.setOn(equalizer.isEnabled, animated: true)
        }
        for (index, slider) in self.sliders.enumerated() {
            if updateSliders {
                slider.setValue(gains[index], animated: true)
            }
            slider.alpha = equalizer.isEnabled ? 1.0 : 0.45
        }
        let selectedId = equalizer.presetId
        for (id, button) in self.presetButtons {
            let selected = id == selectedId
            button.backgroundColor = selected ? self.textColor.withAlphaComponent(0.28) : self.textColor.withAlphaComponent(0.1)
            button.setTitleColor(self.textColor, for: .normal)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = self.bounds.width
        let height = self.bounds.height

        let switchSize = self.enabledSwitch.intrinsicContentSize
        self.enabledSwitch.frame = CGRect(origin: CGPoint(x: width - 8.0 - switchSize.width, y: 4.0), size: switchSize)
        self.titleLabel.frame = CGRect(x: 8.0, y: 4.0, width: width - 24.0 - switchSize.width, height: switchSize.height)

        let presetsY = 4.0 + switchSize.height + 12.0
        var x: CGFloat = 8.0
        for (_, button) in self.presetButtons {
            let buttonWidth = ceil(button.sizeThatFits(CGSize(width: 200.0, height: 30.0)).width) + 24.0
            button.frame = CGRect(x: x, y: 0.0, width: buttonWidth, height: 30.0)
            x += buttonWidth + 8.0
        }
        self.presetsScroll.frame = CGRect(x: 0.0, y: presetsY, width: width, height: 30.0)
        self.presetsScroll.contentSize = CGSize(width: x, height: 30.0)

        let slidersTop = presetsY + 30.0 + 16.0
        let labelsHeight: CGFloat = 18.0
        let sliderLength = max(60.0, height - slidersTop - labelsHeight - 6.0)
        let columnWidth = width / CGFloat(max(1, self.sliders.count))
        self.zeroLine.frame = CGRect(x: 8.0, y: slidersTop + floor(sliderLength / 2.0), width: width - 16.0, height: 1.0)
        for (index, slider) in self.sliders.enumerated() {
            let centerX = columnWidth * (CGFloat(index) + 0.5)
            slider.bounds = CGRect(x: 0.0, y: 0.0, width: sliderLength, height: 30.0)
            slider.center = CGPoint(x: centerX, y: slidersTop + sliderLength / 2.0)
            self.frequencyLabels[index].frame = CGRect(x: centerX - columnWidth / 2.0, y: slidersTop + sliderLength + 6.0, width: columnWidth, height: labelsHeight)
        }
    }
}
