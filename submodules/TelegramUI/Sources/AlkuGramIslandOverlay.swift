import Foundation
import UIKit
import SwiftSignalKit
import Display
import AppBundle
import TelegramUIPreferences

/// AlkuGram: decorates the camera cutout (Dynamic Island or notch, iPhone X and later). The design is
/// drawn strictly inside the cutout, so live it is hidden by the hardware, while screenshots (which contain
/// the pixels under the cutout) show it with the "AlkuGram" label, marking where they were taken. An
/// optional caption strip below the cutout is visible live.
final class AlkuGramIslandOverlay {
    static let shared = AlkuGramIslandOverlay()

    private var window: AlkuGramIslandOverlayWindow?
    private weak var mainWindow: UIWindow?
    private var settingsDisposable: Disposable?
    private var orientationObserver: NSObjectProtocol?
    private var statusBarObserver: NSObjectProtocol?
    private var style: AlkuGramIslandStyle = .off
    private var showsCaption: Bool = false
    private var rotationGeneration: Int = 0

    private init() {
    }

    func attach(scene: UIWindowScene, mainWindow: UIWindow) {
        self.mainWindow = mainWindow
        if self.window == nil {
            let window = AlkuGramIslandOverlayWindow(windowScene: scene)
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.statusBar.rawValue + 1.0)
            window.backgroundColor = .clear
            window.isUserInteractionEnabled = false
            window.isHidden = true
            self.window = window

            self.settingsDisposable = (AlkuGramSettingsStore.shared.settings
            |> map { settings -> (AlkuGramIslandStyle, Bool) in
                // 0 ("off") is no longer offered; older stored values fall back to the picture style.
                return (AlkuGramIslandStyle(rawValue: settings.islandStyle == 0 ? 1 : settings.islandStyle) ?? .anime, settings.islandCaption)
            }
            |> distinctUntilChanged(isEqual: { $0 == $1 })
            |> deliverOnMainQueue).start(next: { [weak self] style, showsCaption in
                self?.style = style
                self?.showsCaption = showsCaption
                self?.update()
            })
            // The overlay is a separate window, so UIKit rotates it together with the interface. Hide it as
            // soon as a rotation can start (the device turned, or the window was resized for the new
            // orientation) and decide again only once the rotation animation has finished; otherwise the
            // label is seen spinning around the screen.
            window.boundsSizeChanged = { [weak self] in
                self?.hideUntilRotationSettles()
            }
            self.statusBarObserver = NotificationCenter.default.addObserver(forName: statusBarHiddenDidChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
                self?.update()
            })
            self.orientationObserver = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
                // Lying flat (face up / face down) never rotates the interface.
                guard UIDevice.current.orientation.isValidInterfaceOrientation else {
                    return
                }
                self?.hideUntilRotationSettles()
            })
        } else {
            self.window?.windowScene = scene
        }
        self.update()
        // The main window gets its safe area only after the first layout pass.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: { [weak self] in
            self?.update()
        })
    }

    private func hideUntilRotationSettles() {
        guard let window = self.window else {
            return
        }
        window.isHidden = true
        self.rotationGeneration += 1
        let generation = self.rotationGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: { [weak self] in
            guard let self, self.rotationGeneration == generation else {
                return
            }
            self.update()
        })
    }

    private func update() {
        guard let window = self.window else {
            return
        }
        // The overlay window itself is not rotated by every rotation path (full-screen video turns only the main
        // window), so the main window decides; with the status bar hidden (full-screen media) there is nothing
        // to decorate either.
        let mainBounds = self.mainWindow?.bounds ?? window.bounds
        let isPortrait = (window.windowScene.flatMap { !$0.interfaceOrientation.isLandscape } ?? true) && window.bounds.width <= window.bounds.height && mainBounds.width <= mainBounds.height
        let statusBarHidden = window.windowScene?.statusBarManager?.isStatusBarHidden ?? false
        let safeTop = self.mainWindow?.safeAreaInsets.top ?? 0.0
        guard self.style != .off, isPortrait, !statusBarHidden, let cutout = alkuGramScreenCutout(screenWidth: window.bounds.width, safeTop: safeTop) else {
            window.isHidden = true
            return
        }
        window.islandView.update(style: self.style, cutout: cutout, showsCaption: self.showsCaption)
        window.isHidden = false
    }
}

struct AlkuGramScreenCutout: Equatable {
    var frame: CGRect
    var isNotch: Bool
}

private func alkuGramModelIdentifier() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
        return simulated
    }
    var systemInfo = utsname()
    uname(&systemInfo)
    return withUnsafeBytes(of: &systemInfo.machine) { buffer in
        String(decoding: buffer.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
}

/// Camera cutout per iPhone model, in points. Notch outlines (iPhone X … 17e) come from the simulator's
/// screen masks; they include the curved "ears" where the notch meets the top edge.
private func alkuGramScreenCutout(screenWidth: CGFloat, safeTop: CGFloat) -> AlkuGramScreenCutout? {
    let model = alkuGramModelIdentifier()
    let notch: (x: CGFloat, width: CGFloat, height: CGFloat)?
    switch model {
    case "iPhone10,3", "iPhone10,6", "iPhone11,2", "iPhone12,3":
        notch = (79.0, 218.0, 30.0) // X, XS, 11 Pro
    case "iPhone11,4", "iPhone11,6", "iPhone12,5":
        notch = (97.7, 218.7, 30.0) // XS Max, 11 Pro Max
    case "iPhone11,8", "iPhone12,1":
        notch = (87.0, 240.0, 33.0) // XR, 11
    case "iPhone13,1":
        notch = (75.0, 225.0, 34.3) // 12 mini
    case "iPhone13,2", "iPhone13,3":
        notch = (85.0, 220.0, 32.0) // 12, 12 Pro
    case "iPhone13,4":
        notch = (104.3, 219.3, 32.0) // 12 Pro Max
    case "iPhone14,4":
        notch = (95.3, 184.3, 37.3) // 13 mini
    case "iPhone14,2", "iPhone14,5", "iPhone14,7", "iPhone17,5", "iPhone18,5":
        notch = (109.3, 171.3, 33.7) // 13, 13 Pro, 14, 16e, 17e
    case "iPhone14,3", "iPhone14,8":
        notch = (128.7, 170.7, 33.7) // 13 Pro Max, 14 Plus
    default:
        notch = nil
    }
    if let notch {
        // Scale the table by the actual screen width, in case of display zoom.
        let referenceWidth: CGFloat
        switch model {
        case "iPhone11,4", "iPhone11,6", "iPhone12,5", "iPhone11,8", "iPhone12,1":
            referenceWidth = 414.0
        case "iPhone13,4", "iPhone14,3", "iPhone14,8":
            referenceWidth = 428.0
        case "iPhone13,2", "iPhone13,3", "iPhone14,2", "iPhone14,5", "iPhone14,7", "iPhone17,5", "iPhone18,5":
            referenceWidth = 390.0
        default:
            referenceWidth = 375.0
        }
        let factor = screenWidth / referenceWidth
        return AlkuGramScreenCutout(frame: CGRect(x: notch.x * factor, y: 0.0, width: notch.width * factor, height: notch.height * factor), isNotch: true)
    }
    // Dynamic Island models: top safe area 59pt (island at 11pt) or 62pt and more (island at 14pt).
    // The iPhone 18 Pro / Pro Max island is narrower (~100pt, measured on the Xcode 27 simulators).
    if safeTop >= 55.0 {
        let islandWidth: CGFloat
        switch model {
        case "iPhone19,2", "iPhone19,3":
            islandWidth = 100.0
        default:
            islandWidth = 126.0
        }
        let size = CGSize(width: islandWidth, height: 37.33)
        return AlkuGramScreenCutout(frame: CGRect(x: floor((screenWidth - size.width) / 2.0), y: safeTop - 48.0, width: size.width, height: size.height), isNotch: false)
    }
    return nil
}

enum AlkuGramIslandStyle: Int {
    case off = 0
    case anime = 1
    case black = 2
    case neon = 3
    case gradient = 4
}

private final class AlkuGramIslandOverlayWindow: UIWindow {
    let islandView = AlkuGramIslandView()
    var boundsSizeChanged: (() -> Void)?
    private var previousBoundsSize: CGSize?

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        self.addSubview(self.islandView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        if let previousBoundsSize = self.previousBoundsSize, previousBoundsSize != size {
            self.previousBoundsSize = size
            self.boundsSizeChanged?()
        } else {
            self.previousBoundsSize = size
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        return nil
    }
}

private final class AlkuGramIslandView: UIView {
    private let contentView = UIView()
    private let maskLayer = CAShapeLayer()
    private let imageView = UIImageView()
    private let gradientLayer = CAGradientLayer()
    private let ringGradientLayer = CAGradientLayer()
    private let ringMaskLayer = CAShapeLayer()
    private let label = UILabel()
    private let captionLabel = UILabel()

    private var currentStyle: AlkuGramIslandStyle?
    private var currentCutout: AlkuGramScreenCutout?
    private var currentShowsCaption: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false

        self.contentView.layer.mask = self.maskLayer
        self.addSubview(self.contentView)

        self.imageView.contentMode = .scaleAspectFill
        self.imageView.clipsToBounds = true
        self.contentView.addSubview(self.imageView)
        self.contentView.layer.addSublayer(self.gradientLayer)

        self.ringGradientLayer.type = .conic
        self.ringGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.ringGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        self.ringGradientLayer.mask = self.ringMaskLayer
        self.ringMaskLayer.fillColor = UIColor.clear.cgColor
        self.ringMaskLayer.strokeColor = UIColor.white.cgColor
        self.layer.addSublayer(self.ringGradientLayer)

        self.label.textAlignment = .center
        self.addSubview(self.label)
        self.captionLabel.textAlignment = .center
        self.addSubview(self.captionLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(style: AlkuGramIslandStyle, cutout: AlkuGramScreenCutout, showsCaption: Bool) {
        if self.currentStyle == style && self.currentCutout == cutout && self.currentShowsCaption == showsCaption {
            return
        }
        self.currentStyle = style
        self.currentCutout = cutout
        self.currentShowsCaption = showsCaption

        // The design stays fully inside the cutout (inset for model-to-model tolerance), so live it is hidden
        // and only screenshots show it. The optional caption strip below the cutout is visible live.
        let designFrame: CGRect
        if cutout.isNotch {
            // Skip the curved ears at the top corners of the notch.
            designFrame = CGRect(x: cutout.frame.minX + 14.0, y: 0.0, width: cutout.frame.width - 28.0, height: cutout.frame.height - 4.0)
        } else {
            designFrame = cutout.frame.insetBy(dx: 4.0, dy: 3.0)
        }
        let stripHeight: CGFloat = 15.0
        let stripFrame = CGRect(x: designFrame.minX, y: cutout.frame.maxY + 2.0, width: designFrame.width, height: stripHeight)
        let frame = showsCaption ? designFrame.union(stripFrame) : designFrame
        self.frame = frame
        let bounds = CGRect(origin: CGPoint(), size: frame.size)
        self.contentView.frame = bounds

        let designRect = designFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let stripRect = stripFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        let designPath: UIBezierPath
        if cutout.isNotch {
            designPath = UIBezierPath(roundedRect: designRect, byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 12.0, height: 12.0))
        } else {
            designPath = UIBezierPath(roundedRect: designRect, cornerRadius: designRect.height / 2.0)
        }
        let path = UIBezierPath()
        path.append(designPath)
        if showsCaption {
            path.append(UIBezierPath(roundedRect: stripRect, cornerRadius: stripRect.height / 2.0))
        }
        self.maskLayer.path = path.cgPath

        self.imageView.isHidden = true
        self.gradientLayer.isHidden = true
        self.ringGradientLayer.isHidden = true
        self.gradientLayer.removeAllAnimations()
        self.ringGradientLayer.removeAllAnimations()

        var textColor: UIColor = .white
        var strokeColor: UIColor?
        var glowColor: UIColor?

        switch style {
        case .off:
            break
        case .anime:
            // The eye band fills the island (both eyes around the label in screenshots); with the caption
            // strip it is stretched down so the eyes stay visible below the cutout too.
            self.contentView.backgroundColor = UIColor(rgb: 0x16101a)
            if self.imageView.image == nil {
                self.imageView.image = UIImage(bundleImageName: "AlkuGram/IslandAnime")
            }
            self.imageView.frame = bounds
            self.imageView.isHidden = false
            strokeColor = .black
            glowColor = .black
        case .black:
            // Looks like the island itself grew a line of text.
            self.contentView.backgroundColor = .black
        case .neon:
            self.contentView.backgroundColor = .black
            self.ringGradientLayer.isHidden = false
            self.ringGradientLayer.frame = bounds
            self.ringGradientLayer.colors = [0x2a7bff, 0x9f5bff, 0x4fe0ff, 0x2a7bff].map { UIColor(rgb: $0).cgColor }
            self.ringMaskLayer.frame = bounds
            self.ringMaskLayer.lineWidth = 2.0
            self.ringMaskLayer.path = path.cgPath
            let rotation = CABasicAnimation(keyPath: "colors")
            rotation.fromValue = [0x2a7bff, 0x9f5bff, 0x4fe0ff, 0x2a7bff].map { UIColor(rgb: $0).cgColor }
            rotation.toValue = [0x4fe0ff, 0x2a7bff, 0x9f5bff, 0x4fe0ff].map { UIColor(rgb: $0).cgColor }
            rotation.duration = 2.0
            rotation.autoreverses = true
            rotation.repeatCount = .infinity
            // Hidden under the island live (seen only on screenshots): a slow frame rate is enough and lets
            // the display drop its refresh rate.
            if #available(iOS 15.0, *) {
                rotation.preferredFrameRateRange = CAFrameRateRange(minimum: 8.0, maximum: 15.0, preferred: 10.0)
            }
            self.ringGradientLayer.add(rotation, forKey: "colors")
            textColor = UIColor(rgb: 0x9fd4ff)
            glowColor = UIColor(rgb: 0x2a7bff)
        case .gradient:
            self.contentView.backgroundColor = .black
            self.gradientLayer.isHidden = false
            self.gradientLayer.frame = bounds
            self.gradientLayer.colors = [0x1f5bff, 0x7a4bff, 0x2ab6ff].map { UIColor(rgb: $0).cgColor }
            self.gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            let shift = CABasicAnimation(keyPath: "locations")
            shift.fromValue = [-0.5, 0.25, 1.0]
            shift.toValue = [0.0, 0.75, 1.5]
            shift.duration = 3.0
            shift.autoreverses = true
            shift.repeatCount = .infinity
            if #available(iOS 15.0, *) {
                shift.preferredFrameRateRange = CAFrameRateRange(minimum: 8.0, maximum: 15.0, preferred: 10.0)
            }
            self.gradientLayer.add(shift, forKey: "locations")
            glowColor = UIColor(white: 0.0, alpha: 0.6)
        }

        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5, weight: .heavy),
            .foregroundColor: textColor,
            .kern: 0.6
        ]
        if let strokeColor {
            // Negative width strokes and fills, keeping the letters readable on the bright parts of the picture.
            attributes[.strokeColor] = strokeColor
            attributes[.strokeWidth] = -4.0
        }
        var designAttributes = attributes
        designAttributes[.font] = UIFont.systemFont(ofSize: min(15.0, designRect.height * 0.5), weight: .heavy)
        self.label.attributedText = NSAttributedString(string: "AlkuGram", attributes: designAttributes)
        self.label.frame = designRect
        self.captionLabel.attributedText = NSAttributedString(string: "AlkuGram", attributes: attributes)
        self.captionLabel.frame = stripRect.offsetBy(dx: 0.0, dy: -0.5)
        self.captionLabel.isHidden = !showsCaption
        for label in [self.label, self.captionLabel] {
            if let glowColor {
                label.layer.shadowColor = glowColor.cgColor
                label.layer.shadowOpacity = 1.0
                label.layer.shadowRadius = 3.0
                label.layer.shadowOffset = CGSize()
            } else {
                label.layer.shadowOpacity = 0.0
            }
        }
    }
}
