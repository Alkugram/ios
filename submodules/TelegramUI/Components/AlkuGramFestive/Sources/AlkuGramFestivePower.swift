import Foundation
import UIKit

/// AlkuGram: how much animation the festive effects may spend, so snow and particles do not heat the phone.
///
/// - `full`: the normal look, at 30 fps (falling snow needs no more).
/// - `reduced` (Low Power Mode, or the device is warm): 20 fps and half the particles.
/// - `paused` (the app is not active, or the device is hot): no frames at all; what is on screen stays still.
public final class AlkuGramFestivePower {
    public enum Level: Int {
        case full
        case reduced
        case paused
    }

    public static let shared = AlkuGramFestivePower()
    public static let didChangeNotification = Notification.Name("AlkuGramFestivePowerDidChange")

    public private(set) var level: Level = .full
    private var isAppActive = true

    private init() {
        self.isAppActive = UIApplication.shared.applicationState != .background
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(self.recompute), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(self.recompute), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)
        center.addObserver(self, selector: #selector(self.appBecameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(self.appResignedActive), name: UIApplication.willResignActiveNotification, object: nil)
        self.level = self.computeLevel()
    }

    @objc private func appBecameActive() {
        self.isAppActive = true
        self.recompute()
    }

    @objc private func appResignedActive() {
        self.isAppActive = false
        self.recompute()
    }

    private func computeLevel() -> Level {
        if !self.isAppActive {
            return .paused
        }
        let info = ProcessInfo.processInfo
        switch info.thermalState {
        case .serious, .critical:
            return .paused
        case .fair:
            return .reduced
        default:
            break
        }
        return info.isLowPowerModeEnabled ? .reduced : .full
    }

    @objc private func recompute() {
        let apply = { [weak self] in
            guard let self else {
                return
            }
            let level = self.computeLevel()
            if level != self.level {
                self.level = level
                NotificationCenter.default.post(name: AlkuGramFestivePower.didChangeNotification, object: self)
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// The share of particles kept at this level.
    public var particleFactor: CGFloat {
        return self.level == .full ? 1.0 : 0.5
    }

    @available(iOS 15.0, *)
    public var frameRateRange: CAFrameRateRange {
        switch self.level {
        case .full:
            return CAFrameRateRange(minimum: 24.0, maximum: 30.0, preferred: 30.0)
        case .reduced, .paused:
            return CAFrameRateRange(minimum: 15.0, maximum: 20.0, preferred: 20.0)
        }
    }

    /// For slow decorative CA animations (twinkle, flowing gradient): they look the same at 15 fps.
    public static func throttle(_ animation: CAAnimation) {
        if #available(iOS 15.0, *) {
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8.0, maximum: 15.0, preferred: 15.0)
        }
    }
}
