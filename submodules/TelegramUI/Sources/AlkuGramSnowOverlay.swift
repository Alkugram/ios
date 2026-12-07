import Foundation
import UIKit
import Display
import AccountContext
import AlkuGramFestive

/// AlkuGram: effects plugins draw over the interface (`alkugram_ui`): the NewYear Interface snow, particles and the
/// screen filter, in a window of its own. The window takes
/// no touches, and the snow stops while the app is in the background or the plugin is off.
final class AlkuGramSnowOverlay: AlkuGramFestiveHost {
    static let shared = AlkuGramSnowOverlay()

    private var window: AlkuGramSnowOverlayWindow?
    private weak var mainWindow: Window1?
    private var isAppActive = true
    private var areaTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    private init() {
    }

    func attach(scene: UIWindowScene, hostWindow: UIWindow, mainWindow: Window1) {
        self.mainWindow = mainWindow
        if let window = self.window {
            window.windowScene = scene
        } else {
            let window = AlkuGramSnowOverlayWindow(windowScene: scene)
            // Above the app's own windows, below the status bar and the island decoration.
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 5.0)
            window.backgroundColor = .clear
            window.isUserInteractionEnabled = false
            window.isHidden = true
            self.window = window
            AlkuGramFestive.register(self)
            let center = NotificationCenter.default
            self.observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
                self?.isAppActive = true
                self?.update()
            }))
            self.observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { [weak self] _ in
                self?.isAppActive = false
                self?.update()
            }))
        }
        self.update()
    }

    func alkuGramFestiveDidChange() {
        self.update()
    }

    /// 0 another screen, 1 a chat, 2 the chat list.
    private func currentScreen() -> Int {
        guard let navigationController = self.mainWindow?.viewController as? NavigationController else {
            return 0
        }
        var top = navigationController.topViewController
        if let tabBarController = top as? TabBarController {
            top = tabBarController.currentController
        }
        if top is ChatController {
            return 1
        }
        if top is ChatListController {
            return 2
        }
        return 0
    }

    private func update() {
        guard let window = self.window else {
            return
        }
        let settings = AlkuGramFestive.settings
        let particles = AlkuGramFestive.particles
        let filter = AlkuGramFestive.screenFilter
        let needsScreen = (settings.showsSnow && settings.snowArea != 0) || (particles.enabled && particles.area != 0)
        let screen = needsScreen ? self.currentScreen() : 0
        func inArea(_ area: Int) -> Bool {
            switch area {
            case 1:
                return screen == 1
            case 2:
                return screen == 1 || screen == 2
            default:
                return true
            }
        }
        let snowVisible = settings.showsSnow && self.isAppActive && inArea(settings.snowArea)
        let particlesVisible = particles.enabled && self.isAppActive && inArea(particles.area)
        let filterVisible = filter.isActive
        let flow = AlkuGramFestive.flow
        let flowVisible = flow.isActive && self.isAppActive
        if flowVisible {
            window.flowView.update(colors: flow.colors ?? [], speed: flow.speed)
        }
        window.flowView.alpha = max(0.0, min(0.6, flow.alpha))
        window.flowView.isHidden = !flowVisible
        window.snowView.update(settings: settings, isDark: AlkuGramFestive.isDarkTheme)
        window.snowView.isRunning = snowVisible
        window.snowView.isHidden = !snowVisible
        window.particlesView.update(settings: particles)
        window.particlesView.isRunning = particlesVisible
        window.particlesView.isHidden = !particlesVisible
        window.filterView.update(filter: filter)
        window.filterView.isHidden = !filterVisible
        window.isHidden = !(snowVisible || particlesVisible || filterVisible || flowVisible)

        // Which screen is open is polled, as the plugin does, only while an area is limited.
        let needsTimer = needsScreen && self.isAppActive
        if needsTimer && self.areaTimer == nil {
            self.areaTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true, block: { [weak self] _ in
                self?.update()
            })
        } else if !needsTimer, let timer = self.areaTimer {
            timer.invalidate()
            self.areaTimer = nil
        }
    }
}

private final class AlkuGramSnowOverlayWindow: UIWindow {
    let flowView = AlkuGramFlowingGradientView()
    let filterView = AlkuGramScreenFilterView()
    let snowView = AlkuGramSnowView()
    let particlesView = AlkuGramParticlesView()

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        self.addSubview(self.flowView)
        self.addSubview(self.filterView)
        self.addSubview(self.snowView)
        self.addSubview(self.particlesView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.flowView.frame = self.bounds
        self.filterView.frame = self.bounds
        self.snowView.frame = self.bounds
        self.particlesView.frame = self.bounds
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        return nil
    }
}
