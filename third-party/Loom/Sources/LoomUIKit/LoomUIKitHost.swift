#if canImport(UIKit)
import UIKit
import LoomCore

// The host side of a Loom document on iOS: the `ui` library (native confirmations and menus, shaking and focusing
// a field) and `scroll.to` / `scroll.toOffset`. Documents compiled against `LoomUIKitView.libraries` may call them;
// a view created with those libraries carries them out. None of them reaches the network or the host's data:
// a confirmation and a menu only show text the document passes and send back which button was chosen.

public enum LoomUIKitLibraries {
    public static let ui = LoomLibrary(name: "ui", summary: "Native dialogs and menus of the host.", functions: [
        LoomFunction("confirm", ["event", "title", "text", "ok", "destructive"], parameterTypes: ["string", "string", "string", "string", "bool"], optional: 3, kind: .action,
                     example: "ui.confirm(\"reset\", \"Reset?\", \"This clears the list\")", summary: "Shows a confirmation alert; OK runs `on event()`."),
        LoomFunction("confirm", ["title", "text", "ok", "destructive"], parameterTypes: ["string", "string", "string", "bool"], optional: 3, kind: .async, returnType: "bool",
                     example: "if await ui.confirm(\"Reset?\") { … }", summary: "Shows a confirmation alert and resolves to whether OK was chosen."),
        LoomFunction("menu", ["event", "items", "title"], parameterTypes: ["string", "any", "string"], optional: 1, kind: .action,
                     example: "ui.menu(\"picked\", [\"Copy\", \"Delete\"])", summary: "Shows a native menu (an action sheet) of items: strings or [\"id\", \"title\", \"destructive\"] records. A choice runs `on event(id)` (a string item's id is its title)."),
        LoomFunction("menu", ["items", "title"], parameterTypes: ["any", "string"], optional: 1, kind: .async, returnType: "any",
                     example: "let id = await ui.menu([\"Copy\", \"Delete\"])", summary: "Shows a native menu and resolves to the chosen item's id, or null when dismissed."),
        LoomFunction("shake", ["id", "silent"], parameterTypes: ["string", "bool"], optional: 1, kind: .action,
                     example: "ui.shake(\"code\")", summary: "Shakes the view with that id (a wrong code), with a haptic unless silent."),
        LoomFunction("focus", ["id"], parameterTypes: ["string"], kind: .action,
                     example: "ui.focus(\"name\")", summary: "Gives the keyboard to the text, code or token field with that id."),
        LoomFunction("pass", [], kind: .action, example: "ui.pass()", summary: "Lets the host handle the key the screen did not take (nothing on iOS)."),
    ])
}

extension LoomUIKitView {
    /// The standard libraries plus `ui`. Compile documents with these and create the view with them.
    public static let libraries: LoomLibraries = {
        _ = installScrollLibrary
        let ui = LoomLibraries([LoomUIKitLibraries.ui])
        func view(_ call: LoomCall) -> LoomUIKitView? { call.origin as? LoomUIKitView }
        ui.implementAction("ui.confirm") { args, call in
            guard let v = view(call), let event = args.first?.asString else { return }
            v.presentConfirm(title: args.count > 1 ? args[1].text : "", text: args.count > 2 ? args[2].text : "", ok: args.count > 3 ? args[3].text : "",
                             destructive: args.count > 4 && args[4].isTruthy) { ok in if ok { call.send(event, []) } }
        }
        ui.implementAsync("ui.confirm") { args, call in
            guard let v = view(call) else { call.reply(.bool(false)); return }
            v.presentConfirm(title: args.first?.text ?? "", text: args.count > 1 ? args[1].text : "", ok: args.count > 2 ? args[2].text : "",
                             destructive: args.count > 3 && args[3].isTruthy) { ok in call.reply(.bool(ok)) }
        }
        ui.implementAction("ui.menu") { args, call in
            guard let v = view(call), let event = args.first?.asString, args.count > 1 else { return }
            v.presentMenu(items: args[1], title: args.count > 2 ? args[2].text : "") { id in if let id { call.send(event, [id]) } }
        }
        ui.implementAsync("ui.menu") { args, call in
            guard let v = view(call), let items = args.first else { call.reply(.null); return }
            v.presentMenu(items: items, title: args.count > 1 ? args[1].text : "") { id in call.reply(id ?? .null) }
        }
        ui.implementAction("ui.shake") { args, call in
            guard let v = view(call), let id = args.first?.asString else { return }
            v.shakeElement(id: id, silent: args.count > 1 && args[1].isTruthy)
        }
        ui.implementAction("ui.focus") { args, call in
            guard let v = view(call), let id = args.first?.asString else { return }
            v.focusElement(id: id)
        }
        ui.implementAction("ui.pass") { _, _ in }
        return LoomLibraries.standard.merged(with: ui)
    }()

    static let installScrollLibrary: Void = {
        LoomStandardLibrary.pluginActions["scroll.to"] = { args, call in
            guard let v = call.origin as? LoomUIKitView, let id = args.first?.asString else { return }
            let anchor = args.count > 1 ? args[1].asString ?? "" : ""
            let animated = args.count > 2 ? args[2].isTruthy : true
            v.requestScroll(.init(id: id, offset: nil, anchor: anchor, animated: animated))
        }
        LoomStandardLibrary.pluginActions["scroll.toOffset"] = { args, call in
            guard let v = call.origin as? LoomUIKitView, let id = args.first?.asString, args.count > 1, let o = args[1].asDouble, o.isFinite else { return }
            let animated = args.count > 2 ? args[2].isTruthy : true
            v.requestScroll(.init(id: id, offset: CGFloat(o), anchor: "", animated: animated))
        }
    }()

    struct ScrollRequest {
        var id: String
        var offset: CGFloat?
        var anchor: String
        var animated: Bool
    }

    /// The view controller to present native dialogs from.
    var presenter: UIViewController? {
        var r: UIResponder? = self
        while let x = r {
            if let vc = x as? UIViewController {
                var top = vc
                while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
                return top
            }
            r = x.next
        }
        return window?.rootViewController
    }

    func presentConfirm(title: String, text: String, ok: String, destructive: Bool, done: @escaping (Bool) -> Void) {
        guard let vc = presenter else { done(false); return }
        let a = UIAlertController(title: title.isEmpty ? nil : title, message: text.isEmpty ? nil : text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: UIKitLocalized.cancel, style: .cancel) { _ in done(false) })
        a.addAction(UIAlertAction(title: ok.isEmpty ? UIKitLocalized.ok : ok, style: destructive ? .destructive : .default) { _ in done(true) })
        present(a, from: vc) { done(false) }
    }

    /// Presents a dialog once whatever `vc` shows is gone: a dialog asked for while the previous one is still closing
    /// would otherwise be dropped by UIKit, and an awaiting document would never get its answer.
    private func present(_ a: UIAlertController, from vc: UIViewController, failed: @escaping () -> Void, attempt: Int = 0) {
        if let p = vc.presentedViewController {
            guard p.isBeingDismissed || p.isBeingPresented, attempt < 20 else { failed(); return }
            if let c = p.transitionCoordinator {
                c.animate(alongsideTransition: nil) { [weak self] _ in
                    DispatchQueue.main.async { self?.present(a, from: self?.presenter ?? vc, failed: failed, attempt: attempt + 1) ?? failed() }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.present(a, from: self?.presenter ?? vc, failed: failed, attempt: attempt + 1) ?? failed()
                }
            }
            return
        }
        vc.present(a, animated: true)
    }

    func presentMenu(items: Value, title: String, done: @escaping (Value?) -> Void) {
        guard let vc = presenter else { done(nil); return }
        let a = UIAlertController(title: title.isEmpty ? nil : title, message: nil, preferredStyle: .actionSheet)
        for item in (items.asList ?? []).prefix(24) {
            var label = item.text, id = item, destructive = false
            if case let .record(r) = item {
                label = r["title"]?.text ?? r["label"]?.text ?? ""
                id = r["id"] ?? .string(label)
                destructive = r["destructive"]?.isTruthy ?? false
            }
            guard !label.isEmpty else { continue }
            a.addAction(UIAlertAction(title: label, style: destructive ? .destructive : .default) { _ in done(id) })
        }
        a.addAction(UIAlertAction(title: UIKitLocalized.cancel, style: .cancel) { _ in done(nil) })
        if let pop = a.popoverPresentationController {
            pop.sourceView = self
            let p = lastTouch ?? CGPoint(x: bounds.midX, y: bounds.midY)
            pop.sourceRect = CGRect(origin: p, size: .zero)
        }
        present(a, from: vc) { done(nil) }
    }
}
#endif
