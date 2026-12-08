import Foundation
import AudioToolbox

/// AlkuGram: a 10-band music equalizer. Settings persist in UserDefaults; `MediaPlayerAudioRenderer` applies them to the
/// NBandEQ unit of every music/video graph (voice and video messages keep Telegram's own loudness gain) and follows
/// changes live through `didChangeNotification`.
public final class AlkuGramEqualizer {
    public static let shared = AlkuGramEqualizer()
    public static let didChangeNotification = Notification.Name("AlkuGramEqualizerDidChange")

    public static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let gainRange: ClosedRange<Float> = -12.0 ... 12.0

    public struct Preset {
        public let id: String
        public let titleRu: String
        public let titleEn: String
        public let titleZh: String
        public let titleAr: String
        public let gains: [Float]
    }

    public static let presets: [Preset] = [
        Preset(id: "flat", titleRu: "Ровный", titleEn: "Flat", titleZh: "平坦", titleAr: "مستوٍ", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(id: "bass", titleRu: "Бас", titleEn: "Bass Boost", titleZh: "低音增强", titleAr: "تعزيز الباس", gains: [7, 6, 5, 3, 1, 0, 0, 0, 0, 0]),
        Preset(id: "superbass", titleRu: "Супербас", titleEn: "Super Bass", titleZh: "超重低音", titleAr: "باس فائق", gains: [10, 9, 7, 4, 1, 0, -1, -1, 0, 0]),
        Preset(id: "rock", titleRu: "Рок", titleEn: "Rock", titleZh: "摇滚", titleAr: "روك", gains: [5, 4, 3, 1, -1, -1, 1, 3, 4, 5]),
        Preset(id: "pop", titleRu: "Поп", titleEn: "Pop", titleZh: "流行", titleAr: "بوب", gains: [-1, 0, 2, 4, 5, 4, 2, 0, -1, -1]),
        Preset(id: "electronic", titleRu: "Электроника", titleEn: "Electronic", titleZh: "电子", titleAr: "إلكتروني", gains: [6, 5, 2, 0, -2, 1, 1, 2, 5, 6]),
        Preset(id: "hiphop", titleRu: "Хип-хоп", titleEn: "Hip-Hop", titleZh: "嘻哈", titleAr: "هيب هوب", gains: [6, 5, 2, 3, -1, -1, 1, -1, 2, 3]),
        Preset(id: "vocal", titleRu: "Вокал", titleEn: "Vocal", titleZh: "人声", titleAr: "صوت", gains: [-2, -3, -2, 1, 4, 5, 4, 2, 0, -1]),
        Preset(id: "treble", titleRu: "Высокие", titleEn: "Treble Boost", titleZh: "高音增强", titleAr: "تعزيز الحدة", gains: [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        Preset(id: "acoustic", titleRu: "Акустика", titleEn: "Acoustic", titleZh: "原声", titleAr: "صوتي", gains: [4, 4, 3, 1, 2, 2, 3, 3, 3, 2]),
        Preset(id: "loudness", titleRu: "Громкость", titleEn: "Loudness", titleZh: "响度", titleAr: "جهارة", gains: [6, 4, 0, 0, -2, 0, -1, -4, 5, 1])
    ]
    public static let customPresetId = "custom"

    private let lock = NSLock()
    private var _isEnabled: Bool
    private var _gains: [Float]
    private var _presetId: String

    private static let enabledKey = "alkugram.equalizer.enabled"
    private static let gainsKey = "alkugram.equalizer.gains"
    private static let presetKey = "alkugram.equalizer.preset"

    private init() {
        let defaults = UserDefaults.standard
        self._isEnabled = defaults.bool(forKey: Self.enabledKey)
        if let stored = defaults.array(forKey: Self.gainsKey) as? [NSNumber], stored.count == Self.frequencies.count {
            self._gains = stored.map { min(max($0.floatValue, Self.gainRange.lowerBound), Self.gainRange.upperBound) }
        } else {
            self._gains = Array(repeating: 0.0, count: Self.frequencies.count)
        }
        self._presetId = defaults.string(forKey: Self.presetKey) ?? "flat"
    }

    public var isEnabled: Bool {
        self.lock.lock(); defer { self.lock.unlock() }
        return self._isEnabled
    }

    public var gains: [Float] {
        self.lock.lock(); defer { self.lock.unlock() }
        return self._gains
    }

    public var presetId: String {
        self.lock.lock(); defer { self.lock.unlock() }
        return self._presetId
    }

    public func setEnabled(_ value: Bool) {
        self.lock.lock()
        self._isEnabled = value
        self.lock.unlock()
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        self.notify()
    }

    public func applyPreset(_ preset: Preset) {
        self.lock.lock()
        self._gains = preset.gains
        self._presetId = preset.id
        self.lock.unlock()
        self.persistGains()
        self.notify()
    }

    public func setGain(_ gain: Float, band: Int) {
        guard band >= 0 && band < Self.frequencies.count else { return }
        self.lock.lock()
        self._gains[band] = min(max(gain, Self.gainRange.lowerBound), Self.gainRange.upperBound)
        self._presetId = Self.customPresetId
        self.lock.unlock()
        self.persistGains()
        self.notify()
    }

    private func persistGains() {
        let (gains, presetId) = { () -> ([Float], String) in
            self.lock.lock(); defer { self.lock.unlock() }
            return (self._gains, self._presetId)
        }()
        UserDefaults.standard.set(gains.map { NSNumber(value: $0) }, forKey: Self.gainsKey)
        UserDefaults.standard.set(presetId, forKey: Self.presetKey)
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    /// Sets the band count; only valid before the unit is initialized.
    static func prepare(_ unit: AudioUnit) {
        var count = UInt32(Self.frequencies.count)
        AudioUnitSetProperty(unit, kAUNBandEQProperty_NumberOfBands, kAudioUnitScope_Global, 0, &count, UInt32(MemoryLayout<UInt32>.size))
        for (index, frequency) in Self.frequencies.enumerated() {
            let band = AudioUnitParameterID(index)
            AudioUnitSetParameter(unit, kAUNBandEQParam_FilterType + band, kAudioUnitScope_Global, 0, AudioUnitParameterValue(kAUNBandEQFilterType_Parametric), 0)
            AudioUnitSetParameter(unit, kAUNBandEQParam_Frequency + band, kAudioUnitScope_Global, 0, frequency, 0)
            AudioUnitSetParameter(unit, kAUNBandEQParam_Bandwidth + band, kAudioUnitScope_Global, 0, 1.0, 0)
        }
    }

    /// Writes the current gains (or bypasses every band when off). The global gain is lowered by part of the largest
    /// boost so boosted bands do not clip.
    func apply(to unit: AudioUnit, muted: Bool) {
        let isEnabled = self.isEnabled
        let gains = self.gains
        for index in 0 ..< Self.frequencies.count {
            let band = AudioUnitParameterID(index)
            AudioUnitSetParameter(unit, kAUNBandEQParam_BypassBand + band, kAudioUnitScope_Global, 0, isEnabled ? 0.0 : 1.0, 0)
            AudioUnitSetParameter(unit, kAUNBandEQParam_Gain + band, kAudioUnitScope_Global, 0, isEnabled ? gains[index] : 0.0, 0)
        }
        let maxBoost = isEnabled ? max(0.0, gains.max() ?? 0.0) : 0.0
        AudioUnitSetParameter(unit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, muted ? 0.0 : -maxBoost * 0.6, 0)
    }
}
