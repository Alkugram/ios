import Foundation

/// AlkuGram: RNNoise noise suppression switches for voice messages. Recording cleans what is sent; playback cleans
/// incoming voice and video messages on this device only.
public enum AlkuGramVoiceDenoise {
    public static let didChangeNotification = Notification.Name("AlkuGramVoiceDenoiseDidChange")

    private static let recordKey = "alkugram.voiceDenoise.record"
    private static let playbackKey = "alkugram.voiceDenoise.playback"

    public static var recordEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.recordKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.recordKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    public static var playbackEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.playbackKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.playbackKey)
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }
}
