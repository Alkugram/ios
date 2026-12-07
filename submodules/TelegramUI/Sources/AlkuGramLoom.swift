import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramPresentationData
import LoomCore
import LoomCompiler
import LoomUIKit

/// AlkuGram: plugin screens written in Loom (Telegram's declarative UI language), rendered natively by LoomUIKit.
/// A plugin hands over Loom source; the document runs at `user` trust with the standard libraries only, so it can
/// change its own state and `emit(name, …)` events back to the plugin, nothing else. Screens belong to their plugin
/// and close when it is reloaded, disabled or removed.
final class AlkuGramLoom {
    static let shared = AlkuGramLoom()

    struct Failure: Error {
        let message: String
    }

    private final class Entry {
        let owner: String
        weak var controller: AlkuGramLoomController?
        init(owner: String, controller: AlkuGramLoomController) {
            self.owner = owner
            self.controller = controller
        }
    }

    /// Main queue only.
    private var entries: [String: Entry] = [:]

    /// Any queue. Compiles plugin source; the message is shown to the plugin developer as is.
    static func compile(_ source: String) -> Result<Document, Failure> {
        guard source.utf8.count <= 512 * 1024 else {
            return .failure(Failure(message: "Loom source is larger than 512 KB"))
        }
        // The compiler recurses deeply (nested views); dispatch queue threads have 512 KB of stack, which overflows
        // at -Onone. It runs on its own thread with a large stack while the caller waits.
        var result: Result<Document, Failure> = .failure(Failure(message: "Loom compiler did not run"))
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do {
                result = .success(try LoomCompiler.compile(source, libraries: LoomUIKitView.libraries, trust: .user))
            } catch {
                result = .failure(Failure(message: String(describing: error)))
            }
            done.signal()
        }
        thread.name = "AlkuGramLoomCompiler"
        thread.stackSize = 16 * 1024 * 1024
        thread.start()
        done.wait()
        return result
    }

    /// Main queue.
    func makeController(context: AccountContext, owner: String, screenId: String, title: String, document: Document, state: [String: Any], onEvent: @escaping (String, [Any]) -> Void, onClose: @escaping () -> Void) -> AlkuGramLoomController {
        self.entries[screenId]?.controller?.dismiss()
        var initial: [String: Value] = [:]
        for (key, value) in state {
            initial[key] = AlkuGramLoom.value(value)
        }
        let controller = AlkuGramLoomController(context: context, title: title, document: document, state: initial, onEvent: onEvent, onClose: { [weak self] in
            self?.entries[screenId] = nil
            onClose()
        })
        self.entries[screenId] = Entry(owner: owner, controller: controller)
        return controller
    }

    /// Main queue. Sets a state slot of an open screen.
    func set(screenId: String, name: String, value: Any) {
        self.entries[screenId]?.controller?.set(name, AlkuGramLoom.value(value))
    }

    /// Main queue.
    func close(screenId: String) {
        self.entries[screenId]?.controller?.dismiss()
    }

    /// Main queue. The plugin went away: its screens go too.
    func closeAll(owner: String) {
        for (_, entry) in self.entries where entry.owner == owner {
            entry.controller?.dismiss()
        }
    }

    // MARK: - JSON values ↔ Loom values

    static func value(_ any: Any?) -> Value {
        switch any {
        case nil, is NSNull:
            return .null
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return .bool(n.boolValue)
            }
            let d = n.doubleValue
            if d.rounded() == d, abs(d) < 9.0e15 {
                return .int(Int(d))
            }
            return .double(d)
        case let s as String:
            return .string(s)
        case let a as [Any]:
            return .list(a.map { value($0) })
        case let d as [String: Any]:
            var fields: [String: Value] = [:]
            for (k, v) in d {
                fields[k] = value(v)
            }
            return .record(fields)
        default:
            return .string(String(describing: any!))
        }
    }

    static func json(_ value: Value) -> Any {
        switch value {
        case .null:
            return NSNull()
        case let .bool(b):
            return b
        case let .int(i):
            return i
        case let .double(d):
            return d.isFinite ? d : NSNull()
        case let .string(s):
            return s
        case let .list(l):
            return l.map { json($0) }
        case let .record(r):
            var d: [String: Any] = [:]
            for (k, v) in r.dictionary {
                d[k] = json(v)
            }
            return d
        default:
            return String(describing: value)
        }
    }
}

final class AlkuGramLoomController: ViewController {
    private let context: AccountContext
    private let document: Document
    private let initialState: [String: Value]
    private let onEvent: (String, [Any]) -> Void
    private let onClose: () -> Void
    private var presentationData: PresentationData
    private var loomView: LoomUIKitView?
    /// The plugins list's actions for this plugin (disable, delete), behind a "…" button.
    var footerActions: [(title: String, destructive: Bool, action: () -> Void)] = [] {
        didSet {
            self.navigationItem.rightBarButtonItem = self.footerActions.isEmpty ? nil : UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), style: .plain, target: self, action: #selector(self.morePressed))
        }
    }

    init(context: AccountContext, title: String, document: Document, state: [String: Value], onEvent: @escaping (String, [Any]) -> Void, onClose: @escaping () -> Void) {
        self.context = context
        self.document = document
        self.initialState = state
        self.onEvent = onEvent
        self.onClose = onClose
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.title = title
        self.statusBar.statusBarStyle = self.presentationData.theme.rootController.statusBarStyle.style
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        let onClose = self.onClose
        DispatchQueue.main.async {
            onClose()
        }
    }

    static func theme(_ presentationData: PresentationData) -> LoomUIKitTheme {
        let theme = presentationData.theme
        var t = theme.overallDarkAppearance ? LoomUIKitTheme.dark : LoomUIKitTheme.light
        t.isDark = theme.overallDarkAppearance
        let list = theme.list
        // Plugin screens sit where the settings lists do: on the grouped background, with cards on top.
        t.colors["background"] = list.blocksBackgroundColor.cgColor
        t.colors["groupedBackground"] = list.blocksBackgroundColor.cgColor
        t.colors["card"] = list.itemBlocksBackgroundColor.cgColor
        t.colors["surface"] = list.itemBlocksBackgroundColor.cgColor
        t.colors["text"] = list.itemPrimaryTextColor.cgColor
        t.colors["secondary"] = list.itemSecondaryTextColor.cgColor
        t.colors["muted"] = list.itemSecondaryTextColor.cgColor
        t.colors["accent"] = list.itemAccentColor.cgColor
        t.colors["accentText"] = list.itemCheckColors.foregroundColor.cgColor
        t.colors["separator"] = list.itemBlocksSeparatorColor.cgColor
        t.colors["red"] = list.itemDestructiveColor.cgColor
        t.colors["green"] = list.itemSwitchColors.positiveColor.cgColor
        t.colors["track"] = list.itemSwitchColors.frameColor.cgColor
        return t
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        let view = LoomUIKitView(document: self.document, theme: AlkuGramLoomController.theme(self.presentationData), initialState: self.initialState, libraries: LoomUIKitView.libraries, trust: .user)
        view.respectsSafeArea = false
        view.onEmit = { [weak self] name, args in
            self?.onEvent(name, args.map { AlkuGramLoom.json($0) })
        }
        // The back swipe works anywhere on the screen; leave horizontal drags on sliders and charts to the document.
        view.interactiveTransitionGestureRecognizerTest = { [weak view] point in
            return view?.wantsHorizontalPan(at: point) ?? false
        }
        self.displayNode.view.addSubview(view)
        self.loomView = view
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        guard let view = self.loomView else {
            return
        }
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let bottom = max(layout.insets(options: [.input]).bottom, layout.intrinsicInsets.bottom)
        view.frame = CGRect(origin: .zero, size: layout.size)
        view.contentInsets = UIEdgeInsets(top: top, left: layout.safeInsets.left, bottom: bottom, right: layout.safeInsets.right)
    }

    @objc private func morePressed() {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        for item in self.footerActions {
            sheet.addAction(UIAlertAction(title: item.title, style: item.destructive ? .destructive : .default, handler: { _ in item.action() }))
        }
        sheet.addAction(UIAlertAction(title: self.presentationData.strings.Common_Cancel, style: .cancel))
        self.present(sheet, animated: true)
    }

    func set(_ name: String, _ value: Value) {
        guard let view = self.loomView else {
            return
        }
        view.runtime.set(name, value)
    }
}
