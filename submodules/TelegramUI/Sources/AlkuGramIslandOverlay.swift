import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramUIPreferences
import ChatListUI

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
    private var appearance: AlkuGramIslandAppearance?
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
            |> map { settings -> AlkuGramIslandAppearance in
                return AlkuGramIslandAppearance(settings: settings)
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { [weak self] appearance in
                self?.appearance = appearance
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
        guard let appearance = self.appearance, appearance.style != .none, isPortrait, !statusBarHidden, let cutout = alkuGramScreenCutout(screenWidth: window.bounds.width, safeTop: safeTop) else {
            window.isHidden = true
            return
        }
        // The design stays fully inside the cutout (inset for model-to-model tolerance), so live it is hidden
        // and only screenshots show it. The optional caption strip below the cutout is visible live.
        let designFrame: CGRect
        if cutout.isNotch {
            // Skip the curved ears at the top corners of the notch.
            designFrame = CGRect(x: cutout.frame.minX + 14.0, y: 0.0, width: cutout.frame.width - 28.0, height: cutout.frame.height - 4.0)
        } else {
            designFrame = cutout.frame.insetBy(dx: 4.0, dy: 3.0)
        }
        let stripFrame = CGRect(x: designFrame.minX, y: cutout.frame.maxY + 2.0, width: designFrame.width, height: 15.0)
        window.islandView.frame = designFrame.union(stripFrame)
        let origin = window.islandView.frame.origin
        window.islandView.update(appearance: appearance, geometry: AlkuGramIslandView.Geometry(
            designRect: designFrame.offsetBy(dx: -origin.x, dy: -origin.y),
            stripRect: stripFrame.offsetBy(dx: -origin.x, dy: -origin.y),
            isNotch: cutout.isNotch,
            scale: 1.0
        ))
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
