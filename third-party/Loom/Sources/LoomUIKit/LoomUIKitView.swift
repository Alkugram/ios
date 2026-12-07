#if canImport(UIKit)
import UIKit
import LoomCore

// A UIKit host for Loom documents (prototype).
// LoomCore does the work: runtime, state, actions, layout. This file only measures text,
// maps elements to CALayers, routes taps / text input / scrolling back into the runtime.

public struct LoomUIKitTheme {
    public var colors: [String: CGColor]
    public var fonts: [String: (CGFloat, UIFont.Weight)]
    public var isDark: Bool

    static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    static let iosFonts: [String: (CGFloat, UIFont.Weight)] = [
        "largeTitle": (34, .bold), "title": (28, .bold), "title2": (22, .semibold), "title3": (20, .semibold),
        "headline": (17, .semibold), "body": (17, .regular), "callout": (16, .regular), "subheadline": (15, .regular),
        "footnote": (13, .regular), "caption": (12, .regular),
    ]

    public static let light = LoomUIKitTheme(colors: [
        "text": rgb(0x000000), "secondary": rgb(0x8e8e93), "muted": rgb(0x6e6e73), "accent": rgb(0x007aff), "accentText": rgb(0xffffff),
        "background": rgb(0xffffff), "groupedBackground": rgb(0xf2f2f7), "surface": rgb(0xffffff), "card": rgb(0xffffff), "separator": rgb(0xc6c6c8),
        "red": rgb(0xff3b30), "green": rgb(0x34c759), "orange": rgb(0xff9500), "blue": rgb(0x007aff), "yellow": rgb(0xffcc00),
        "purple": rgb(0xaf52de), "pink": rgb(0xff2d55), "gray": rgb(0x8e8e93), "teal": rgb(0x30b0c7), "indigo": rgb(0x5856d6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0xe9e9eb), "overlay": rgb(0, 0.4),
    ], fonts: iosFonts, isDark: false)

    public static let dark = LoomUIKitTheme(colors: [
        "text": rgb(0xffffff), "secondary": rgb(0x8e8e93), "muted": rgb(0x98989d), "accent": rgb(0x0a84ff), "accentText": rgb(0xffffff),
        "background": rgb(0x000000), "groupedBackground": rgb(0x000000), "surface": rgb(0x1c1c1e), "card": rgb(0x1c1c1e), "separator": rgb(0x38383a),
        "red": rgb(0xff453a), "green": rgb(0x30d158), "orange": rgb(0xff9f0a), "blue": rgb(0x0a84ff), "yellow": rgb(0xffd60a),
        "purple": rgb(0xbf5af2), "pink": rgb(0xff375f), "gray": rgb(0x8e8e93), "teal": rgb(0x40c8e0), "indigo": rgb(0x5e5ce6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0x39393d), "overlay": rgb(0, 0.6),
    ], fonts: iosFonts, isDark: true)

    public func resolve(_ ref: ColorRef?) -> CGColor? {
        guard let ref else { return nil }
        switch ref {
        case let .token(t): return colors[t]
        case let .rgba(v): return LoomUIKitTheme.rgb(v >> 8, CGFloat(v & 0xff) / 255)
        case let .themed(l, d): return resolve(isDark ? d : l)
        case let .alpha(base, o): return resolve(base).map { $0.copy(alpha: $0.alpha * CGFloat(o)) ?? $0 }
        }
    }

    public func color(_ ref: ColorRef?, _ fallback: String) -> CGColor {
        resolve(ref) ?? colors[fallback] ?? LoomUIKitTheme.rgb(0)
    }

    func font(_ spec: FontSpec) -> UIFont {
        let base = fonts[spec.style ?? "body"] ?? fonts["body"]!
        let size = spec.size ?? base.0
        let weight = spec.weight.map(LoomUIKitTheme.weight) ?? base.1
        if spec.monospaced == true || spec.designName == "monospaced" { return .monospacedSystemFont(ofSize: size, weight: weight) }
        let f = UIFont.systemFont(ofSize: size, weight: weight)
        if spec.digits == true { return .monospacedDigitSystemFont(ofSize: size, weight: weight) }
        if let design = spec.designName, design == "rounded" || design == "serif",
           let d = f.fontDescriptor.withDesign(design == "rounded" ? .rounded : .serif) {
            return UIFont(descriptor: d, size: size)
        }
        return f
    }

    static func weight(_ name: String) -> UIFont.Weight {
        switch name {
        case "ultraLight": return .ultraLight
        case "thin": return .thin
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        case "heavy": return .heavy
        case "black": return .black
        default: return .regular
        }
    }
}

/// Draws one text element with UIKit string drawing (CoreText underneath).
final class LoomTextLayer: CALayer {
    var text: NSAttributedString? { didSet { if text != oldValue { setNeedsDisplay() } } }
    var inset: UIEdgeInsets = .zero { didSet { if inset != oldValue { setNeedsDisplay() } } }
    /// Centre the text horizontally in a box wider than it (an explicit `.frame(width:)`).
    var centersHorizontally = false { didSet { if centersHorizontally != oldValue { setNeedsDisplay() } } }
    override init() { super.init(); needsDisplayOnBoundsChange = true }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(in ctx: CGContext) {
        guard let text else { return }
        UIGraphicsPushContext(ctx)
        var r = bounds.inset(by: inset)
        let used = text.boundingRect(with: CGSize(width: r.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil).size
        if used.height < r.height { r.origin.y += floor((r.height - used.height) / 2); r.size.height = ceil(used.height) }
        if centersHorizontally, used.width < r.width { r.origin.x += floor((r.width - used.width) / 2); r.size.width = ceil(used.width) + 1 }
        text.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        UIGraphicsPopContext()
    }
}

final class LoomMeasurer: TextMeasurer {
    weak var host: LoomUIKitView?

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
        guard let host, let s = host.attributedText(element) else { return .zero }
        let width = maxWidth.isFinite ? maxWidth : 10_000
        var r = s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], context: nil)
        let limit = element.style.lineLimit
        if limit > 0, let font = s.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
            r.size.height = min(r.height, font.lineHeight * CGFloat(limit))
        }
        return CGSize(width: ceil(min(r.width, width)), height: ceil(r.height))
    }

    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard element.kind == .tokenField else { return nil }
        let w = maxWidth.isFinite ? maxWidth : 200
        return LoomTokenLayout.size(LoomTokenLayout.tokens(element.style.steps), width: w)
    }

    func imageSize(_ element: Element) -> CGSize {
        let pt = host.map { $0.theme.font(element.effectiveFont).pointSize } ?? 17
        return CGSize(width: ceil(pt * 1.2), height: ceil(pt * 1.2))
    }
}

public final class LoomUIKitView: UIView, LoomRuntimeDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate {
    public let runtime: LoomRuntime
    public var theme: LoomUIKitTheme { didSet { renderAll() } }
    public var onEmit: ((String, [Value]) -> Void)?

    static let symbolCache: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 512; return c }()
    private let measurer = LoomMeasurer()
    private let layoutEngine: LayoutEngine
    private let content = CALayer()
    private var layers: [ObjectIdentifier: CALayer] = [:]
    private var fields: [ObjectIdentifier: UITextField] = [:]
    private var fieldElements: [ObjectIdentifier: Element] = [:]
    private var chartCaches: [ObjectIdentifier: ChartDataCache] = [:]
    private var shaders: [ObjectIdentifier: LoomShaderState] = [:]
    private var shaderLink: CADisplayLink?
    private var contentGeneration = 0
    private var scheduled = false
    private var renderScheduled = false
    private var lastSize: CGSize = .zero
    private var forceAnimation: Double = 0

    private enum Drag {
        case scroll(Element)
        case slider(Element)
        case stepSlider(Element)
        case chartScrub(Element)
        case preview(Element, mode: Int, start: ClosedRange<Double>, x0: CGFloat)
        case color(Element, bar: Bool)
    }
    private var drag: Drag?
    private var previewLive: [ObjectIdentifier: ClosedRange<Double>] = [:]
    private var sliderLive: [ObjectIdentifier: CGFloat] = [:]
    private var inertia: (scroll: Element, velocity: CGPoint, last: CFTimeInterval)?
    private var inertiaLink: CADisplayLink?

    private struct Reorder {
        let list: Element
        let row: Element
        let from: Int
        let base: Int
        let startY: CGFloat
        var dy: CGFloat
    }
    private var reorder: Reorder?
    /// The last touch in view coordinates: native menus open there.
    var lastTouch: CGPoint?
    private var scrollRequests: [ScrollRequest] = []
    private var scrollAnimation: (scroll: Element, from: CGPoint, to: CGPoint, start: CFTimeInterval, duration: Double)?
    private var scrollAnimationLink: CADisplayLink?
    private var tokenSelection: [ObjectIdentifier: Int] = [:]

    /// Lays the document out inside the safe area; the root's background still fills the whole view.
    public var respectsSafeArea = true { didSet { setNeedsLayout() } }
    /// Extra insets from the host (a navigation bar, the keyboard), on top of the safe area when that is respected.
    public var contentInsets: UIEdgeInsets = .zero { didSet { if contentInsets != oldValue { setNeedsLayout() } } }
    private var contentRect: CGRect {
        let safe = respectsSafeArea ? safeAreaInsets : .zero
        return bounds.inset(by: UIEdgeInsets(top: safe.top + contentInsets.top, left: safe.left + contentInsets.left, bottom: safe.bottom + contentInsets.bottom, right: safe.right + contentInsets.right))
    }

    public init(document: Document, theme: LoomUIKitTheme = LoomUIKitTheme.light, initialState: [String: Value] = [:], libraries: LoomLibraries? = LoomUIKitView.libraries, trust: LoomTrust = .untrusted) {
        _ = LoomUIKitView.installScrollLibrary
        self.theme = theme
        // Lists are virtualised: List / LazyGrid rows exist only near the viewport (realizeLazyRows).
        self.runtime = LoomRuntime(document: document, initialState: initialState, lazy: true, libraries: libraries, trust: trust)
        self.layoutEngine = LayoutEngine(measurer: measurer)
        super.init(frame: .zero)
        measurer.host = self
        runtime.delegate = self
        layer.addSublayer(content)
        // Effects (particles) stay inside the area the document is laid out in, below a host's bars.
        content.masksToBounds = true
        clipsToBounds = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)
        let long = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        long.minimumPressDuration = 0.4
        long.delegate = self
        addGestureRecognizer(long)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        shaderLink?.invalidate()
        inertiaLink?.invalidate()
        scrollAnimationLink?.invalidate()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        updateShaderLink()
        if window == nil { stopInertia() }
    }

    // MARK: Runtime

    public func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { onEmit?(name, args) }
    public func loomRuntimeWillScheduleActions(_ runtime: LoomRuntime) {}
    public func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in self?.update() }
    }

    /// Applies pending state changes: flush the runtime, lay out, update layers (animated when the action asked).
    public func update() {
        scheduled = false
        let result = runtime.flush()
        layoutEngine.layout(runtime.root, in: content.bounds.size)
        settleLazyRows()
        contentGeneration &+= 1
        CATransaction.begin()
        let animation = max(result.animation, forceAnimation)
        forceAnimation = 0
        if animation > 0 {
            CATransaction.setAnimationDuration(animation)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        renderAll()
        CATransaction.commit()
        if !scrollRequests.isEmpty { performScrollRequests() }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.frame = contentRect
        CATransaction.commit()
        guard contentRect.size != lastSize else { renderAll(); return }
        lastSize = contentRect.size
        layoutEngine.scale = window?.screen.scale ?? UIScreen.main.scale
        runtime.invalidateAllLayout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        _ = runtime.flush()
        layoutEngine.layout(runtime.root, in: content.bounds.size)
        settleLazyRows()
        contentGeneration &+= 1
        renderAll()
        CATransaction.commit()
    }

    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderScheduled = false
            self.renderAll()
        }
    }

    // MARK: Lazy lists

    /// Creates the rows of every lazy list that come within 1.5 viewports of its scroll view's visible area and
    /// releases those more than 4 viewports away, as LoomView does on macOS. Returns whether any row changed.
    private func realizeLazyRows() -> Bool {
        var changed = false
        for fe in runtime.lazyForEaches {
            guard let list = fe.layoutParent, fe.rowCount > 0, fe.rowOffsets.count == fe.rowCount, !list.isInactiveAlternative else { continue }
            let horizontal = list.kind == .hlist
            var offset = horizontal ? list.style.padding.leading : list.style.padding.top
            var node = list
            var scroller: Element?
            while true {
                offset += horizontal ? node.frame.minX : node.frame.minY
                guard let parent = node.layoutParent else { break }
                if parent.kind == (horizontal ? .hscroll : .scroll) { scroller = parent; break }
                node = parent
            }
            let viewport = max(1, horizontal ? (scroller?.frame.width ?? bounds.width) : (scroller?.frame.height ?? bounds.height))
            let top = (horizontal ? (scroller?.scrollOffset.x ?? 0) : (scroller?.scrollOffset.y ?? 0)) - offset
            let offsets = fe.rowOffsets
            let needLo = top - viewport * 1.5, needHi = top + viewport * 2.5
            let keepLo = top - viewport * 4, keepHi = top + viewport * 5
            var a = 0, b = offsets.count
            while a < b { let m = (a + b) / 2; if offsets[m] < needLo { a = m + 1 } else { b = m } }
            var i = fe.isLazyGrid ? fe.gridRowStart(max(0, a - 1)) : max(0, a - 1)
            var budget = 120
            while i < offsets.count, offsets[i] <= needHi, budget > 0 {
                if !fe.isLazyRowRealized(i) {
                    if runtime.realize(fe, row: i) != nil { changed = true }
                    budget -= 1
                }
                i += 1
            }
            if let span = fe.realizedSpan {
                var stale: [Int] = []
                for k in span where k < offsets.count && fe.isLazyRowRealized(k) && (offsets[k] < keepLo || offsets[k] > keepHi) {
                    if let r = reorder, r.list === fe, r.from == k { continue }
                    stale.append(k)
                }
                for k in stale { runtime.unrealize(fe, row: k); changed = true }
            }
        }
        return changed
    }

    private func settleLazyRows() {
        for _ in 0..<6 {
            guard realizeLazyRows() else { return }
            _ = runtime.flush()
            layoutEngine.layout(runtime.root, in: content.bounds.size)
        }
    }

    // MARK: Rendering

    private var visited = Set<ObjectIdentifier>()

    private func renderAll() {
        guard let root = runtime.root else { return }
        visited.removeAll(keepingCapacity: true)
        render(root, in: content, origin: .zero)
        layer.backgroundColor = theme.resolve(root.style.background) ?? theme.colors["background"]
        for (id, l) in layers where !visited.contains(id) { l.removeFromSuperlayer(); layers[id] = nil; chartCaches[id] = nil }
        for (id, f) in fields where !visited.contains(id) { f.removeFromSuperview(); fields[id] = nil; fieldElements[id] = nil; fieldSent[id] = nil; codeLive[id] = nil }
        for (id, s) in shaders where !visited.contains(id) { s.metal.removeFromSuperlayer(); shaders[id] = nil }
        updateShaderLink()
    }

    private func layerFor(_ e: Element) -> CALayer {
        let id = ObjectIdentifier(e)
        if let l = layers[id] { return l }
        let l: CALayer
        switch e.kind {
        case .text: l = LoomTextLayer()
        case .particles: l = CAEmitterLayer()
        case .chart: l = LoomChartLayer()
        case .chartPreview: l = LoomChartPreviewLayer()
        case .chartLegend: l = LoomChartLegendLayer()
        case .pieChart: l = LoomPieLayer()
        case .timePicker: l = LoomTimePickerLayer()
        case .colorPicker: l = LoomColorPickerLayer()
        case .codeField: l = LoomCodeCellsLayer()
        case .tokenField: l = LoomTokensLayer()
        default: l = CALayer()
        }
        l.contentsScale = UIScreen.main.scale
        layers[id] = l
        return l
    }

    /// `.padding` on a control insets the drawn part: the control draws into a "body" sublayer.
    private func body(_ e: Element, _ l: CALayer) -> CALayer {
        let p = e.style.padding
        guard p != Insets() else { return l }
        let b = LoomControls.sub(l, "body")
        b.frame = CGRect(x: p.leading, y: p.top, width: max(0, l.bounds.width - p.leading - p.trailing), height: max(0, l.bounds.height - p.vertical))
        if b.superlayer === l, l.sublayers?.first !== b { b.removeFromSuperlayer(); l.insertSublayer(b, at: 0) }
        return b
    }

    /// The layer a control draws into (its body when padded).
    private func controlLayer(_ e: Element) -> CALayer? {
        guard let l = layers[ObjectIdentifier(e)] else { return nil }
        return l.sublayers?.first(where: { $0.name == "body" }) ?? l
    }

    private func chartCache(_ e: Element) -> ChartDataCache {
        let id = ObjectIdentifier(e)
        if let c = chartCaches[id] { return c }
        let c = ChartDataCache()
        chartCaches[id] = c
        return c
    }

    private func render(_ e: Element, in parent: CALayer, origin: CGPoint) {
        let id = ObjectIdentifier(e)
        visited.insert(id)
        let l = layerFor(e)
        if l.superlayer !== parent { parent.addSublayer(l) }
        let s = e.style
        let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
        l.bounds = CGRect(origin: .zero, size: frame.size)
        var dragDY: CGFloat = 0
        if let r = reorder, r.row === e { dragDY = r.dy }
        l.position = CGPoint(x: frame.midX + s.offsetX, y: frame.midY + s.offsetY + dragDY)
        var t = CATransform3DIdentity
        if s.rotation != 0 { t = CATransform3DRotate(t, s.rotation * .pi / 180, 0, 0, 1) }
        if s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 { t = CATransform3DScale(t, s.scale * s.scaleX, s.scale * s.scaleY, 1) }
        if reorder?.row === e { t = CATransform3DScale(t, 1.03, 1.03, 1) }
        l.transform = t
        l.zPosition = reorder?.row === e ? 10 : 0
        l.shadowOpacity = reorder?.row === e ? 0.25 : 0
        l.shadowRadius = 10
        l.shadowOffset = CGSize(width: 0, height: 4)
        l.opacity = Float(s.opacity)
        l.isHidden = s.hidden
        l.backgroundColor = theme.resolve(s.background)
        l.cornerRadius = e.kind == .circle ? min(frame.width, frame.height) / 2 : s.cornerRadius
        l.cornerCurve = .continuous
        l.borderWidth = s.borderWidth
        l.borderColor = theme.resolve(s.borderColor)
        l.masksToBounds = s.clip || e.kind == .scroll || e.kind == .hscroll

        switch e.kind {
        case .text:
            let tl = l as? LoomTextLayer
            tl?.inset = UIEdgeInsets(top: s.padding.top, left: s.padding.leading, bottom: s.padding.bottom, right: s.padding.trailing)
            tl?.centersHorizontally = s.width != nil && s.textAlign != .end
            tl?.text = attributedText(e)
        case .rect, .circle:
            if s.background == nil { l.backgroundColor = theme.resolve(s.foreground) }
        case .divider:
            l.backgroundColor = theme.color(s.background ?? e.effectiveForeground, "separator")
        case .image:
            renderImage(e, l)
        case .toggle:
            renderToggle(e, l)
        case .progress:
            renderProgress(e, l)
        case .slider:
            LoomControls.renderSlider(e, body(e, l), theme, live: sliderLive[id])
        case .stepSlider:
            LoomControls.renderStepSlider(e, body(e, l), theme)
        case .segments:
            LoomControls.renderSegments(e, body(e, l), theme)
        case .spinner:
            LoomControls.renderSpinner(e, l, theme)
        case .chart:
            (l as? LoomChartLayer)?.configure(e, theme: theme, cache: chartCache(e))
        case .chartPreview:
            (l as? LoomChartPreviewLayer)?.configure(e, theme: theme, cache: chartCache(e), liveRange: previewLive[id])
        case .chartLegend:
            (l as? LoomChartLegendLayer)?.configure(e, theme: theme, cache: chartCache(e))
        case .pieChart:
            (l as? LoomPieLayer)?.configure(e, theme: theme)
        case .textField, .searchField:
            renderField(e, frame)
        case .timePicker:
            if let tl = l as? LoomTimePickerLayer {
                tl.time = LoomTime(s.markers)
                tl.text = theme.color(e.effectiveForeground, "text")
                tl.secondary = theme.color(nil, "secondary")
                tl.fill = theme.resolve(s.background) ?? (theme.isDark ? LoomUIKitTheme.rgb(0x767680, 0.24) : LoomUIKitTheme.rgb(0x767680, 0.12))
                tl.accent = theme.color(s.tint, "accent")
                tl.backgroundColor = nil
                tl.key = [AnyHashable(tl.time.fields), AnyHashable(tl.active), AnyHashable(theme.isDark), AnyHashable(frame.size.width), AnyHashable(frame.size.height)]
            }
        case .colorPicker:
            if let cl = l as? LoomColorPickerLayer {
                if let hex = s.markers.asString, let c = LoomHSV(hex: hex), c.hex != cl.hsv.hex { cl.hsv = c }
                cl.key = [AnyHashable(cl.hsv.hex), AnyHashable(frame.size.width), AnyHashable(frame.size.height)]
            }
        case .codeField:
            renderCodeField(e, l as? LoomCodeCellsLayer)
        case .tokenField:
            renderTokenField(e, l as? LoomTokensLayer)
        case .particles:
            renderParticles(e, l as? CAEmitterLayer, frame.size)
        default:
            break
        }
        if s.particles != .null, e.kind != .particles { renderAttachedParticles(e, l, frame.size) }

        // Children are positioned in the parent's coordinates; scrolls shift them by their offset.
        var childOrigin = CGPoint.zero
        if e.kind == .scroll || e.kind == .hscroll { childOrigin = CGPoint(x: -e.scrollOffset.x, y: -e.scrollOffset.y) }
        for c in e.layoutChildren { render(c, in: l, origin: childOrigin) }

        if s.shader != .null { applyShader(e, l, parent) } else if let st = shaders[id] { st.metal.removeFromSuperlayer(); shaders[id] = nil }
    }

    func attributedText(_ e: Element) -> NSAttributedString? {
        let s = e.style
        guard !s.text.isEmpty else { return nil }
        var fallback = "text"
        var p = e.parent
        while let x = p { if x.kind == .button { fallback = "accent"; break }; p = x.parent }
        let para = NSMutableParagraphStyle()
        switch s.textAlign {
        case .center: para.alignment = .center
        case .end: para.alignment = .right
        default: para.alignment = .natural
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: theme.font(e.effectiveFont),
            .foregroundColor: UIColor(cgColor: theme.color(e.effectiveForeground, fallback)),
            .paragraphStyle: para,
        ]
        if s.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if s.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return NSAttributedString(string: s.text, attributes: attrs)
    }

    private func renderImage(_ e: Element, _ l: CALayer) {
        let name = e.style.image
        if LoomImageCache.isRemote(name) {
            switch e.style.contentMode {
            case "fit": l.contentsGravity = .resizeAspect
            case "center": l.contentsGravity = .center; l.masksToBounds = true
            case "stretch": l.contentsGravity = .resize
            default: l.contentsGravity = .resizeAspectFill; l.masksToBounds = true
            }
            let image = LoomImageCache.shared.image(name) { [weak self] loaded in
                if loaded != nil { self?.scheduleRender() }
            }
            if (l.contents as AnyObject?) !== image { l.contents = image }
            return
        }
        let font = theme.font(e.effectiveFont)
        let tintColor = theme.color(e.style.tint ?? e.effectiveForeground, "text")
        // A tinted symbol's `cgImage` is its untinted template, so the tinted symbol is rasterised (and cached).
        let key = "\(name)|\(font.pointSize)|\(font.fontName)|\(tintColor)" as NSString
        if let cached = LoomUIKitView.symbolCache.object(forKey: key) {
            if (l.contents as AnyObject?) !== cached { l.contents = cached }
        } else {
            let config = UIImage.SymbolConfiguration(font: font)
            let img = UIImage(systemName: name, withConfiguration: config)?.withTintColor(UIColor(cgColor: tintColor), renderingMode: .alwaysOriginal) ?? UIImage(named: name)
            let format = UIGraphicsImageRendererFormat()
            format.scale = window?.screen.scale ?? UIScreen.main.scale
            let raster = img.map { i in UIGraphicsImageRenderer(size: i.size, format: format).image { _ in i.draw(at: .zero) }.cgImage }
            if let r = raster ?? nil { LoomUIKitView.symbolCache.setObject(r, forKey: key) }
            l.contents = raster ?? nil
        }
        switch e.style.contentMode {
        case "fill": l.contentsGravity = .resizeAspectFill; l.masksToBounds = true
        case "stretch": l.contentsGravity = .resize
        case "center": l.contentsGravity = .center
        default: l.contentsGravity = .resizeAspect
        }
    }

    private func renderToggle(_ e: Element, _ l: CALayer) {
        let on = e.style.value != 0
        let size = l.bounds.size
        l.cornerRadius = size.height / 2
        l.backgroundColor = on ? theme.color(e.style.tint, "green") : theme.color(e.style.offTint, "track")
        let knob: CALayer
        if let k = l.sublayers?.first(where: { $0.name == "knob" }) { knob = k } else {
            knob = CALayer(); knob.name = "knob"; knob.backgroundColor = UIColor.white.cgColor
            knob.shadowOpacity = 0.2; knob.shadowRadius = 2; knob.shadowOffset = CGSize(width: 0, height: 1)
            l.addSublayer(knob)
        }
        let d = size.height - 4
        knob.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        knob.cornerRadius = d / 2
        knob.position = CGPoint(x: on ? size.width - 2 - d / 2 : 2 + d / 2, y: size.height / 2)
        l.opacity = e.style.disabled ? 0.5 : l.opacity
    }

    private func renderProgress(_ e: Element, _ l: CALayer) {
        let s = e.style
        let range = s.maxValue > s.minValue ? s.maxValue - s.minValue : 1
        let f = max(0, min(1, (s.value - s.minValue) / range))
        l.backgroundColor = theme.color(s.background, "track")
        l.cornerRadius = l.bounds.height / 2
        let bar: CALayer
        if let b = l.sublayers?.first(where: { $0.name == "bar" }) { bar = b } else { bar = CALayer(); bar.name = "bar"; l.addSublayer(bar) }
        bar.backgroundColor = theme.color(s.tint, "accent")
        bar.cornerRadius = l.bounds.height / 2
        bar.frame = CGRect(x: 0, y: 0, width: l.bounds.width * CGFloat(f), height: l.bounds.height)
    }

    // MARK: Shaders

    private func applyShader(_ e: Element, _ l: CALayer, _ parent: CALayer) {
        let id = ObjectIdentifier(e)
        let lib = LoomShaderLibrary.shared
        var name = "", values: [Value] = [], animated = false, fill = false
        switch e.style.shader {
        case let .string(x): name = x
        case let .record(r):
            name = r["value"]?.text ?? ""
            values = r["args"]?.asList ?? []
            animated = r["animated"]?.isTruthy ?? false
            fill = r["fill"]?.isTruthy ?? false
        default: break
        }
        let document = documentShaders
        let ready = lib.pipeline(name, document: document, ready: { [weak self] in self?.scheduleRender() }) != nil
        guard lib.isAvailable, ready, !e.kind.isScroll, e.kind != .textField, e.kind != .searchField, l.bounds.width > 0, l.bounds.height > 0 else {
            if let st = shaders[id] { st.metal.removeFromSuperlayer(); shaders[id] = nil }
            return
        }
        let st = shaders[id] ?? LoomShaderState()
        shaders[id] = st
        if st.disabled {
            st.metal.removeFromSuperlayer()
            return
        }
        let packed = LoomShaderState.pack(values, theme: theme, bounded: runtime.trust != .app)
        var dirty = st.name != name || st.args != packed || st.fill != fill
        if st.document != document { st.document = document; dirty = true }
        st.name = name; st.args = packed; st.animated = animated; st.fill = fill
        st.budget = runtime.trust == .app ? 0.008 : 0.002
        st.owner = l
        let scale = window?.screen.scale ?? UIScreen.main.scale
        if fill {
            if st.metal.superlayer !== l { l.insertSublayer(st.metal, at: 0) }
            if st.metal.frame != l.bounds { st.metal.frame = l.bounds; dirty = true }
            st.metal.cornerRadius = l.cornerRadius
            st.metal.cornerCurve = .continuous
            st.metal.masksToBounds = l.cornerRadius > 0
        } else {
            // The effect replaces the element's pixels: capture the element, hide it, draw the shader beside it.
            if st.metal.superlayer !== parent { parent.insertSublayer(st.metal, above: l) }
            st.metal.bounds = l.bounds
            st.metal.position = l.position
            st.metal.transform = l.transform
            st.metal.isHidden = l.isHidden
            let key: AnyHashable = [AnyHashable(l.bounds.size.width), AnyHashable(l.bounds.size.height), AnyHashable(contentGeneration), AnyHashable(theme.isDark)]
            if st.captureKey != key || st.texture == nil {
                st.captureKey = key
                l.opacity = Float(e.style.opacity)
                st.texture = capture(l, scale: scale).flatMap { lib.texture(from: $0) }
                dirty = true
            }
            st.metal.opacity = Float(e.style.opacity)
            if st.texture == nil { st.metal.isHidden = true; return }
            l.opacity = 0
        }
        if dirty || !animated { if !st.draw(size: l.bounds.size, scale: scale), !fill { l.opacity = Float(e.style.opacity); st.metal.isHidden = true } }
    }

    private func capture(_ l: CALayer, scale: CGFloat) -> CGImage? {
        func display(_ x: CALayer) { x.displayIfNeeded(); x.sublayers?.forEach(display) }
        display(l)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let size = l.bounds.size
        guard size.width * scale <= 4096, size.height * scale <= 4096 else { return nil }
        let saved = l.transform
        l.transform = CATransform3DIdentity
        defer { l.transform = saved }
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in l.render(in: ctx.cgContext) }.cgImage
    }

    private func updateShaderLink() {
        let needs = window != nil && shaders.values.contains { $0.animated && !$0.disabled && $0.metal.superlayer != nil }
        if needs, shaderLink == nil {
            let link = CADisplayLink(target: LoomWeakTarget(self), selector: #selector(LoomWeakTarget.shaderTick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            shaderLink = link
        } else if !needs, let link = shaderLink {
            link.invalidate()
            shaderLink = nil
        }
    }

    fileprivate func shaderTick() {
        guard !UIAccessibility.isReduceMotionEnabled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        for st in shaders.values where st.animated && !st.disabled {
            guard let owner = st.owner, st.metal.superlayer != nil, !st.metal.isHidden else { continue }
            st.draw(size: owner.bounds.size, scale: scale)
        }
        if shaders.values.contains(where: { $0.disabled && $0.metal.superlayer != nil }) { scheduleRender() }
    }

    // Text input uses a real UITextField laid over the element (keyboard, IME, selection come from UIKit).
    private func renderField(_ e: Element, _ frame: CGRect) {
        let id = ObjectIdentifier(e)
        let f: UITextField
        if let x = fields[id] { f = x } else {
            f = UITextField()
            f.borderStyle = .roundedRect
            f.delegate = self
            f.addTarget(self, action: #selector(fieldChanged(_:)), for: .editingChanged)
            addSubview(f)
            fields[id] = f
        }
        fieldElements[id] = e
        f.tag = Int(truncatingIfNeeded: id.hashValue)
        f.frame = layerFrameInView(e)
        f.placeholder = e.style.placeholder
        f.font = theme.font(e.effectiveFont)
        f.isEnabled = !e.style.disabled
        syncFieldText(e, f)
    }

    private func layerFrameInView(_ e: Element) -> CGRect {
        guard let l = layers[ObjectIdentifier(e)] else { return .zero }
        return layer.convert(l.frame, from: l.superlayer)
    }

    @objc private func fieldChanged(_ f: UITextField) {
        guard let e = fieldElements.first(where: { fields[$0.key] === f })?.value else { return }
        switch e.kind {
        case .codeField:
            let n = max(1, e.style.columns)
            let old = codeText(e)
            let digits = String((f.text ?? "").filter(\.isNumber).prefix(n))
            if f.text != digits { f.text = digits }
            guard digits != old else { return }
            let kind = digits.count < old.count ? "delete" : (digits.count - old.count > 1 ? "paste" : "type")
            codeLive[ObjectIdentifier(e)] = digits
            let record = Value.record(["code": .string(digits), "kind": .string(kind)])
            if e.style.binding != nil { runtime.writeBinding(e, .string(digits), newValue: record) }
            else if let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [record], directInput: true) }
            renderAll()
            if digits.count == n, let a = e.style.onTap { runtime.perform(action: a, on: e, arguments: [.string(digits)], directInput: true) }
        case .tokenField:
            tokenSelection[ObjectIdentifier(e)] = nil
            fieldSent[ObjectIdentifier(e)] = f.text ?? ""
            let text = Value.string(f.text ?? "")
            if e.style.binding != nil { runtime.writeBinding(e, text) }
            else if let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [text], directInput: true) }
        default:
            fieldSent[ObjectIdentifier(e)] = f.text ?? ""
            let text = Value.string(f.text ?? "")
            if e.style.binding != nil { runtime.writeBinding(e, text) }
            else if let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [text]) }
        }
    }

    public func textFieldShouldReturn(_ f: UITextField) -> Bool {
        guard let e = fieldElements.first(where: { fields[$0.key] === f })?.value else { f.resignFirstResponder(); return true }
        if e.kind != .tokenField { f.resignFirstResponder() }
        if let a = e.style.onTap {
            runtime.perform(action: a, on: e, arguments: [.string(e.kind == .codeField ? codeText(e) : f.text ?? "")])
        }
        return true
    }

    public func textFieldDidBeginEditing(_ f: UITextField) { renderAll() }
    public func textFieldDidEndEditing(_ f: UITextField) {
        if let e = fieldElements.first(where: { fields[$0.key] === f })?.value, e.kind == .codeField { codeLive[ObjectIdentifier(e)] = nil }
        renderAll()
    }

    // MARK: Code and token fields

    private var codeLive: [ObjectIdentifier: String] = [:]
    /// The text each field last wrote to the document: a different text in the document is the document's own
    /// change (a cleared composer, a correction in onChange), and replaces the field's text even while editing.
    private var fieldSent: [ObjectIdentifier: String] = [:]

    private func syncFieldText(_ e: Element, _ f: UITextField) {
        let id = ObjectIdentifier(e), want = e.style.text
        guard f.text != want, !f.isEditing || fieldSent[id] != want else { return }
        f.text = want
        fieldSent[id] = want
    }

    /// The key of this document's own shader library: only at app trust, and only when it has `shader` blocks.
    private lazy var documentShaders: Int? = {
        guard runtime.trust == .app else { return nil }
        return LoomShaderLibrary.shared.documentLibrary(meta: runtime.document.meta) { [weak self] in self?.scheduleRender() }
    }()

    /// The code a field shows: what was typed while it has the keyboard, otherwise its binding's text.
    private func codeText(_ e: Element) -> String {
        if let live = codeLive[ObjectIdentifier(e)] { return live }
        return String(e.style.text.filter(\.isNumber).prefix(max(1, e.style.columns)))
    }

    private func inputField(_ e: Element, make: () -> UITextField) -> UITextField {
        let id = ObjectIdentifier(e)
        let f: UITextField
        if let x = fields[id] { f = x } else {
            f = make()
            f.delegate = self
            f.addTarget(self, action: #selector(fieldChanged(_:)), for: .editingChanged)
            addSubview(f)
            fields[id] = f
        }
        fieldElements[id] = e
        return f
    }

    private func renderCodeField(_ e: Element, _ cl: LoomCodeCellsLayer?) {
        guard let cl else { return }
        let f = inputField(e) {
            let f = UITextField()
            f.keyboardType = .numberPad
            f.textContentType = .oneTimeCode
            f.textColor = .clear
            f.tintColor = .clear
            f.borderStyle = .none
            f.autocorrectionType = .no
            return f
        }
        let code = codeText(e)
        f.frame = layerFrameInView(e)
        f.isEnabled = !e.style.disabled
        if f.text != code { f.text = code }
        let n = max(1, e.style.columns)
        cl.count = n
        cl.code = code
        cl.locked = e.style.disabled
        cl.focused = f.isFirstResponder ? min(code.count, n - 1) : nil
        cl.text = theme.color(e.effectiveForeground, "text")
        cl.muted = theme.color(nil, "secondary")
        cl.fill = theme.resolve(e.style.background) ?? (theme.isDark ? LoomUIKitTheme.rgb(0x767680, 0.24) : LoomUIKitTheme.rgb(0x767680, 0.12))
        cl.accent = theme.color(e.style.tint, "accent")
        cl.backgroundColor = nil
        cl.key = [AnyHashable(code), AnyHashable(n), AnyHashable(cl.focused), AnyHashable(cl.locked), AnyHashable(theme.isDark), AnyHashable(cl.bounds.size.width)]
    }

    private func renderTokenField(_ e: Element, _ tl: LoomTokensLayer?) {
        guard let tl else { return }
        let id = ObjectIdentifier(e)
        let tokens = LoomTokenLayout.tokens(e.style.steps)
        let failed = Set((e.style.markers.asList ?? []).compactMap { $0.asInt })
        if let sel = tokenSelection[id], !tokens.contains(where: { $0.id == sel }) { tokenSelection[id] = nil }
        tl.tokens = tokens
        tl.failed = failed
        tl.selected = tokenSelection[id]
        tl.accent = theme.color(e.style.tint, "accent")
        tl.red = theme.color(nil, "red")
        tl.onAccent = theme.color(nil, "accentText")
        if e.style.background == nil { tl.backgroundColor = theme.color(nil, "card") }
        if e.style.cornerRadius == 0 { tl.cornerRadius = 10 }
        tl.key = [AnyHashable(tokens.map(\.title)), AnyHashable(tokens.map(\.id)), AnyHashable(failed), AnyHashable(tl.selected), AnyHashable(theme.isDark), AnyHashable(tl.bounds.size.width)]
        let f = inputField(e) {
            let f = LoomBackspaceField()
            f.borderStyle = .none
            f.returnKeyType = .done
            f.autocorrectionType = .no
            f.spellCheckingType = .no
            f.autocapitalizationType = .words
            f.onEmptyBackspace = { [weak self, weak e] in
                guard let self, let e else { return }
                self.removeToken(e, selectedFirst: true)
            }
            return f
        }
        let frames = LoomTokenLayout.frames(tokens, width: tl.bounds.width)
        let base = layerFrameInView(e)
        f.frame = frames.field.offsetBy(dx: base.minX, dy: base.minY)
        f.placeholder = tokens.isEmpty ? e.style.placeholder : nil
        f.font = theme.font(e.effectiveFont)
        f.textColor = UIColor(cgColor: theme.color(e.effectiveForeground, "text"))
        f.isEnabled = !e.style.disabled
        syncFieldText(e, f)
    }

    private func tokenTap(_ e: Element, _ p: CGPoint) {
        let id = ObjectIdentifier(e)
        guard let tl = layers[id] as? LoomTokensLayer, let (token, clear) = tl.token(at: p) else {
            tokenSelection[id] = nil
            fields[id]?.becomeFirstResponder()
            renderAll()
            return
        }
        if clear || tokenSelection[id] == token.id {
            tokenSelection[id] = nil
            if let a = e.style.onRemove { runtime.perform(action: a, on: e, arguments: [.int(token.id)], directInput: true) }
        } else {
            tokenSelection[id] = token.id
            renderAll()
        }
    }

    /// Backspace in an empty token field: the first press selects the last token, the second removes it.
    private func removeToken(_ e: Element, selectedFirst: Bool) {
        let id = ObjectIdentifier(e)
        let tokens = LoomTokenLayout.tokens(e.style.steps)
        guard let last = tokens.last else { return }
        if let sel = tokenSelection[id] {
            tokenSelection[id] = nil
            if let a = e.style.onRemove { runtime.perform(action: a, on: e, arguments: [.int(sel)], directInput: true) }
        } else if selectedFirst {
            tokenSelection[id] = last.id
            renderAll()
        } else if let a = e.style.onRemove {
            runtime.perform(action: a, on: e, arguments: [.int(last.id)], directInput: true)
        }
    }

    // MARK: Time and colour

    private func presentTimePicker(_ e: Element) {
        guard let vc = presenter else { return }
        let id = ObjectIdentifier(e)
        let picker = LoomTimeWheelController(time: LoomTime(e.style.markers), title: e.style.accessibilityLabel) { [weak self, weak e] t in
            guard let self, let e else { return }
            if e.style.binding != nil { self.runtime.writeBinding(e, t.value) }
            else if let a = e.style.onChange { self.runtime.perform(action: a, on: e, arguments: [t.value], directInput: true) }
        }
        if let sheet = picker.sheetPresentationController {
            if #available(iOS 16.0, *) { sheet.detents = [.custom { _ in 300 }] } else { sheet.detents = [.medium()] }
            sheet.prefersGrabberVisible = true
        }
        (layers[id] as? LoomTimePickerLayer)?.active = true
        renderAll()
        picker.onDismiss = { [weak self] in
            (self?.layers[id] as? LoomTimePickerLayer)?.active = false
            (self?.layers[id] as? LoomTimePickerLayer)?.setNeedsDisplay()
        }
        vc.present(picker, animated: true)
    }

    private func setColor(_ e: Element, _ c: LoomHSV) {
        guard let cl = layers[ObjectIdentifier(e)] as? LoomColorPickerLayer, c != cl.hsv else { return }
        let before = cl.hsv.hex
        cl.hsv = c
        CATransaction.begin(); CATransaction.setDisableActions(true)
        cl.key = [AnyHashable(c.hex), AnyHashable(cl.bounds.size.width), AnyHashable(cl.bounds.size.height), AnyHashable(c.h), AnyHashable(c.s), AnyHashable(c.v)]
        CATransaction.commit()
        guard c.hex != before else { return }
        if e.style.binding != nil { runtime.writeBinding(e, .string(c.hex)) }
        else if let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [.string(c.hex)], directInput: true) }
    }

    // MARK: Host calls (ui.shake, ui.focus, scroll.to)

    /// The element with that `.id`, among the laid-out ones; a lazy row that is not created yet is created.
    func element(id: String) -> Element? {
        guard let root = runtime.root else { return nil }
        func find(_ e: Element) -> Element? {
            if e.style.id == id { return e }
            for c in e.layoutChildren { if let x = find(c) { return x } }
            return nil
        }
        if let e = find(root) { return e }
        guard runtime.realizeRow(withId: id) != nil else { return nil }
        _ = runtime.flush()
        layoutEngine.layout(root, in: content.bounds.size)
        return find(root)
    }

    func shakeElement(id: String, silent: Bool) {
        guard let e = element(id: id), let l = layers[ObjectIdentifier(e)] else { return }
        let a = CAKeyframeAnimation(keyPath: "position.x")
        a.values = [0, -10, 10, -7, 7, -3, 3, 0].map { l.position.x + $0 }
        a.duration = 0.4
        l.add(a, forKey: "shake")
        if let f = fields[ObjectIdentifier(e)] {
            let b = CAKeyframeAnimation(keyPath: "position.x")
            b.values = [0, -10, 10, -7, 7, -3, 3, 0].map { f.layer.position.x + $0 }
            b.duration = 0.4
            f.layer.add(b, forKey: "shake")
        }
        if !silent { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    }

    func focusElement(id: String) {
        guard let e = element(id: id) else { return }
        var found: UITextField?
        func visit(_ x: Element) {
            if found == nil, let f = fields[ObjectIdentifier(x)] { found = f }
            for c in x.layoutChildren where found == nil { visit(c) }
        }
        visit(e)
        found?.becomeFirstResponder()
    }

    func requestScroll(_ r: ScrollRequest) {
        scrollRequests.append(r)
        loomRuntimeNeedsFlush(runtime)
    }

    private func performScrollRequests() {
        let requests = scrollRequests
        scrollRequests.removeAll()
        for r in requests {
            guard let target = element(id: r.id), !target.style.hidden else { continue }
            if let o = r.offset {
                guard target.kind.isScroll else { continue }
                scrollTo(target, target.kind == .hscroll ? CGPoint(x: o, y: 0) : CGPoint(x: 0, y: o), animated: r.animated)
            } else if target.kind.isScroll {
                let end = ["bottom", "trailing", "end"].contains(r.anchor)
                if target.kind == .hscroll {
                    scrollTo(target, CGPoint(x: end ? max(0, target.contentSize.width - target.frame.width) : 0, y: 0), animated: r.animated)
                } else {
                    scrollTo(target, CGPoint(x: 0, y: end ? target.maxScrollOffset : 0), animated: r.animated)
                    if end { target.sticksToBottom = true }
                }
            } else {
                scrollToElement(target, anchor: r.anchor, animated: r.animated)
            }
        }
    }

    private func absoluteFrame(_ e: Element) -> CGRect {
        var f = e.frame
        var p = e.layoutParent
        while let x = p {
            f = f.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { f = f.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return f
    }

    private func scrollToElement(_ e: Element, anchor: String, animated: Bool) {
        var p = e.layoutParent
        while let x = p, !x.kind.isScroll { p = x.layoutParent }
        guard let s = p else { return }
        let frame = absoluteFrame(e), viewport = absoluteFrame(s)
        let horizontal = s.kind == .hscroll
        let start = horizontal ? frame.minX - viewport.minX + s.scrollOffset.x : frame.minY - viewport.minY + s.scrollOffset.y
        let length = horizontal ? frame.width : frame.height
        let visible = horizontal ? s.frame.width : s.frame.height
        let current = horizontal ? s.scrollOffset.x : s.scrollOffset.y
        let target: CGFloat
        switch anchor {
        case "top", "leading", "start": target = start
        case "center": target = start - (visible - length) / 2
        case "bottom", "trailing", "end": target = start + length - visible
        default:
            if start < current { target = start }
            else if start + length > current + visible { target = min(start, start + length - visible) }
            else { return }
        }
        scrollTo(s, horizontal ? CGPoint(x: target, y: 0) : CGPoint(x: 0, y: target), animated: animated)
    }

    /// Scrolls to an offset (clamped), easing over 0.35 s when animated. A long jump in a lazy list is made in one
    /// step: rows between the two ends are never created.
    private func scrollTo(_ s: Element, _ to: CGPoint, animated: Bool) {
        stopInertia()
        let maxX = max(0, s.contentSize.width - s.frame.width)
        let target = s.kind == .hscroll ? CGPoint(x: max(0, min(maxX, to.x)), y: 0) : CGPoint(x: 0, y: max(0, min(s.maxScrollOffset, to.y)))
        let from = s.scrollOffset
        let distance = abs(target.x - from.x) + abs(target.y - from.y)
        guard distance > 0.5 else { return }
        guard animated, distance < max(bounds.height, bounds.width) * 6 else {
            scroll(s, by: CGPoint(x: target.x - from.x, y: target.y - from.y))
            return
        }
        scrollAnimation = (s, from, target, CACurrentMediaTime(), 0.35)
        if scrollAnimationLink == nil {
            let link = CADisplayLink(target: LoomWeakTarget(self), selector: #selector(LoomWeakTarget.scrollAnimationTick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            scrollAnimationLink = link
        }
    }

    fileprivate func scrollAnimationTick() {
        guard let a = scrollAnimation else { scrollAnimationLink?.invalidate(); scrollAnimationLink = nil; return }
        let t = min(1, (CACurrentMediaTime() - a.start) / a.duration)
        let k = CGFloat(1 - pow(1 - t, 3))
        let p = CGPoint(x: a.from.x + (a.to.x - a.from.x) * k, y: a.from.y + (a.to.y - a.from.y) * k)
        scroll(a.scroll, by: CGPoint(x: p.x - a.scroll.scrollOffset.x, y: p.y - a.scroll.scrollOffset.y))
        if t >= 1 {
            scrollAnimation = nil
            scrollAnimationLink?.invalidate()
            scrollAnimationLink = nil
        }
    }

    private func emitterCell(_ r: LoomRecord, _ size: CGSize) -> CAEmitterCell {
        func d(_ k: String, _ def: Double) -> CGFloat { CGFloat(r[k]?.asDouble ?? def) }
        let c = CAEmitterCell()
        c.birthRate = Float(d("birthRate", 10))
        c.lifetime = Float(d("lifetime", 5))
        c.lifetimeRange = Float(d("lifetimeRange", 0))
        c.velocity = d("velocity", 40)
        c.velocityRange = d("velocityRange", 0)
        c.emissionLongitude = d("direction", -90) * .pi / 180
        c.emissionRange = d("emissionRange", 0) * .pi / 180
        c.scale = d("scale", 1); c.scaleRange = d("scaleRange", 0); c.scaleSpeed = d("scaleSpeed", 0)
        c.alphaSpeed = Float(d("alphaSpeed", 0)); c.alphaRange = Float(d("alphaRange", 0))
        c.spin = d("spin", 0); c.spinRange = d("spinRange", 0)
        c.xAcceleration = d("xAcceleration", 0); c.yAcceleration = d("yAcceleration", 0)
        c.color = theme.resolve(r["color"].flatMap(ColorRef.init)) ?? UIColor.white.cgColor
        let dot = d("size", 8)
        if let name = r["image"]?.asString, let sym = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 24))?.withTintColor(.white, renderingMode: .alwaysOriginal) {
            c.contents = UIGraphicsImageRenderer(size: sym.size).image { _ in sym.draw(at: .zero) }.cgImage
        } else {
            c.contents = UIGraphicsImageRenderer(size: CGSize(width: dot, height: dot)).image { ctx in
                UIColor.white.setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: dot, height: dot))
            }.cgImage
        }
        return c
    }

    private func configure(_ em: CAEmitterLayer, _ v: Value, _ size: CGSize) {
        guard case let .record(r) = v else { return }
        em.frame = CGRect(origin: .zero, size: size)
        em.emitterPosition = CGPoint(x: size.width * CGFloat(r["x"]?.asDouble ?? 0.5), y: size.height * CGFloat(r["y"]?.asDouble ?? 0.5))
        em.emitterSize = CGSize(width: size.width, height: 1)
        switch r["shape"]?.asString ?? "point" {
        case "line": em.emitterShape = .line
        case "rectangle": em.emitterShape = .rectangle; em.emitterSize = size
        case "circle": em.emitterShape = .circle
        default: em.emitterShape = .point
        }
        let signature = "\(v)|\(size)"
        guard em.name != signature else { return }
        em.name = signature
        if case let .list(cells) = r["cells"] ?? .null {
            em.emitterCells = cells.compactMap { if case let .record(cr) = $0 { return emitterCell(cr, size) } else { return nil } }
        } else {
            em.emitterCells = [emitterCell(r, size)]
        }
    }

    private func renderParticles(_ e: Element, _ em: CAEmitterLayer?, _ size: CGSize) {
        guard let em else { return }
        configure(em, e.style.particles, size)
    }

    private func renderAttachedParticles(_ e: Element, _ l: CALayer, _ size: CGSize) {
        let em: CAEmitterLayer
        if let x = l.sublayers?.first(where: { $0 is CAEmitterLayer }) as? CAEmitterLayer { em = x } else { em = CAEmitterLayer(); l.addSublayer(em) }
        configure(em, e.style.particles, size)
    }

    // MARK: Input

    /// Touches on native controls (text fields) belong to them.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }

    public override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        lastTouch = g.location(in: self)
        if g is UILongPressGestureRecognizer {
            guard let root = runtime.root else { return false }
            var cur = hit(root, contentPoint(g.location(in: self)), .zero)
            while let e = cur {
                if e.style.onLongPress != nil || e.style.onMenu != nil { return true }
                if e.parent?.kind == .forEach, e.parent?.style.onMove != nil, !e.style.moveDisabled { return true }
                cur = e.parent
            }
            return false
        }
        return true
    }

    private func contentPoint(_ p: CGPoint) -> CGPoint { p.applying(.init(translationX: -content.frame.minX, y: -content.frame.minY)) }

    /// A point in view coordinates, in the coordinates of the element's layer.
    private func local(_ e: Element, _ p: CGPoint) -> CGPoint {
        guard let l = (e.kind == .slider || e.kind == .stepSlider || e.kind == .segments) ? controlLayer(e) : layers[ObjectIdentifier(e)] else { return .zero }
        return l.convert(p, from: layer)
    }

    /// Whether a horizontal drag starting at `p` (view coordinates) belongs to the document: a slider, a chart, a
    /// horizontal scroll. A host with its own horizontal gesture (an interactive back swipe) should yield there.
    public func wantsHorizontalPan(at p: CGPoint) -> Bool {
        guard let root = runtime.root else { return false }
        var cur = hit(root, contentPoint(p), .zero)
        while let e = cur {
            if !e.style.disabled {
                switch e.kind {
                case .slider, .stepSlider, .chart, .chartPreview, .hscroll, .colorPicker: return true
                default: break
                }
            }
            cur = e.parent
        }
        return false
    }

    /// The deepest element under `p` (view coordinates), with its frame in view coordinates.
    private func hit(_ e: Element, _ p: CGPoint, _ origin: CGPoint) -> Element? {
        let f = e.frame.offsetBy(dx: origin.x, dy: origin.y)
        guard f.contains(p), !e.style.hidden, !e.style.hitThrough else { return nil }
        var o = f.origin
        if e.kind == .scroll || e.kind == .hscroll { o.x -= e.scrollOffset.x; o.y -= e.scrollOffset.y }
        for c in e.layoutChildren.reversed() { if let h = hit(c, p, o) { return h } }
        return e
    }

    private func writeValue(_ e: Element, _ v: Value) {
        if e.style.binding != nil { runtime.writeBinding(e, v) }
        else if let a = e.style.onChange { runtime.perform(action: a, on: e, arguments: [v], directInput: true) }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        endEditing(true)
        if inertia != nil { stopInertia(); return }
        guard let root = runtime.root else { return }
        let viewPoint = g.location(in: self)
        var cur = hit(root, contentPoint(viewPoint), .zero)
        while let e = cur {
            let s = e.style
            if s.disabled { return }
            switch e.kind {
            case .toggle:
                let v = Value.bool(s.value == 0)
                if s.binding != nil { runtime.writeBinding(e, v) }
                else if let a = s.onChange { runtime.perform(action: a, on: e, arguments: [v], directInput: true) }
                if let a = s.onTap { runtime.perform(action: a, on: e, arguments: [], directInput: true) }
                return
            case .segments:
                let p = local(e, viewPoint)
                guard let i = LoomControls.segmentIndex(e, x: p.x, width: controlLayer(e)?.bounds.width ?? 1) else { return }
                if i != Int(s.value.rounded(.towardZero)) { writeValue(e, .int(i)) }
                if let a = s.onTap { runtime.perform(action: a, on: e, arguments: [.int(i)], directInput: true) }
                return
            case .slider:
                guard s.binding != nil || s.onChange != nil, let l = controlLayer(e) else { return }
                let (v, _) = LoomControls.sliderValue(e, x: local(e, viewPoint).x, width: l.bounds.width, height: l.bounds.height)
                writeValue(e, .double(v))
                return
            case .stepSlider:
                guard let l = controlLayer(e) else { return }
                let i = LoomControls.stepIndex(e, x: local(e, viewPoint).x, width: l.bounds.width)
                if i != Int(s.value.rounded()) { writeValue(e, .int(i)) }
                return
            case .chart:
                chartTap(e, local(e, viewPoint))
                return
            case .chartLegend:
                legendTap(e, local(e, viewPoint), solo: false)
                return
            case .chartPreview:
                return
            case .timePicker:
                presentTimePicker(e)
                return
            case .colorPicker:
                guard let cl = layers[ObjectIdentifier(e)] as? LoomColorPickerLayer else { return }
                let p = local(e, viewPoint)
                setColor(e, cl.value(at: p, inBar: p.y > cl.planeRect.maxY + LoomColorPickerLayer.gap / 2))
                return
            case .tokenField:
                tokenTap(e, local(e, viewPoint))
                return
            case .codeField:
                fields[ObjectIdentifier(e)]?.becomeFirstResponder()
                return
            case .pieChart:
                guard let l = layers[ObjectIdentifier(e)] as? LoomPieLayer, let i = l.index(at: local(e, viewPoint)), i < l.items.count else { return }
                l.selected = l.selected == i ? nil : i
                if let a = s.onChange { runtime.perform(action: a, on: e, arguments: [l.items[i].id], directInput: true) }
                renderAll()
                return
            default:
                break
            }
            if let a = s.onTap {
                if e.kind == .button { flashPress(e) }
                runtime.perform(action: a, on: e, arguments: [], directInput: true)
                return
            }
            cur = e.parent
        }
    }

    private func chartTap(_ e: Element, _ p: CGPoint) {
        guard let cl = layers[ObjectIdentifier(e)] as? LoomChartLayer else { return }
        if cl.options.zoomed, cl.backRect.contains(p) {
            cl.selected = nil
            forceAnimation = 0.25
            runtime.performChartZoomOut(e)
            return
        }
        if cl.options.zoomable, !cl.options.zoomed, let i = cl.selected, cl.type != .pie, cl.tooltipRect.contains(p), i < cl.data.x.count {
            cl.selected = nil
            forceAnimation = 0.25
            runtime.performChartZoom(e, x: cl.data.x[i], index: i)
            return
        }
        let i = cl.plotRect.insetBy(dx: -4, dy: -4).contains(p) ? cl.index(at: p) : nil
        cl.selected = (i == cl.selected) ? nil : i
        renderAll()
    }

    private func legendTap(_ e: Element, _ p: CGPoint, solo: Bool) {
        guard let l = layers[ObjectIdentifier(e)] as? LoomChartLegendLayer, let i = l.index(at: p), i < l.series.count else { return }
        var mask = l.visible.count == l.series.count ? l.visible : [Bool](repeating: true, count: l.series.count)
        if solo {
            let alone = mask.enumerated().allSatisfy { $0.offset == i ? $0.element : !$0.element }
            mask = alone ? [Bool](repeating: true, count: mask.count) : mask.indices.map { $0 == i }
        } else {
            mask[i].toggle()
            if !mask.contains(true) {
                let a = CAKeyframeAnimation(keyPath: "position.x")
                a.values = [0, -6, 6, -4, 4, 0].map { l.position.x + $0 }
                a.duration = 0.3
                l.add(a, forKey: "shake")
                return
            }
        }
        forceAnimation = 0.2
        runtime.writeChartVisible(e, ChartVisibility.visibleIds(series: l.series, mask: mask))
    }

    private func flashPress(_ e: Element) {
        guard let l = layers[ObjectIdentifier(e)] else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0.4; a.toValue = l.opacity; a.duration = 0.25
        l.add(a, forKey: "press")
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard let root = runtime.root else { return }
        let viewPoint = g.location(in: self)
        if g.state == .began {
            stopInertia()
            scrollAnimation = nil
            drag = nil
            let v = g.velocity(in: self)
            let horizontal = abs(v.x) > abs(v.y)
            let start = CGPoint(x: viewPoint.x - g.translation(in: self).x, y: viewPoint.y - g.translation(in: self).y)
            var cur = hit(root, contentPoint(start), .zero)
            var fallback: Element?
            while let e = cur, drag == nil {
                let enabled = !e.style.disabled
                switch e.kind {
                case .slider where enabled && (e.style.binding != nil || e.style.onChange != nil) && horizontal:
                    drag = .slider(e)
                case .stepSlider where enabled && horizontal:
                    drag = .stepSlider(e)
                case .chartPreview where enabled:
                    if let l = layers[ObjectIdentifier(e)] as? LoomChartPreviewLayer {
                        let x = local(e, start).x, w = max(1, l.bounds.width)
                        let lo = CGFloat(l.range.lowerBound) * w, hi = CGFloat(l.range.upperBound) * w
                        let mode = abs(x - lo) < 24 && x < (lo + hi) / 2 ? 0 : abs(x - hi) < 24 ? 1 : (x > lo && x < hi ? 2 : 3)
                        if mode != 3 || horizontal { drag = .preview(e, mode: mode, start: l.range, x0: x) }
                    }
                case .chart where horizontal && enabled:
                    drag = .chartScrub(e)
                case .colorPicker where enabled:
                    if let cl = layers[ObjectIdentifier(e)] as? LoomColorPickerLayer {
                        drag = .color(e, bar: local(e, start).y > cl.planeRect.maxY + LoomColorPickerLayer.gap / 2)
                    }
                case .scroll where !horizontal:
                    drag = .scroll(e)
                case .hscroll where horizontal:
                    drag = .scroll(e)
                case .scroll, .hscroll:
                    if fallback == nil { fallback = e }
                default:
                    break
                }
                cur = e.parent
            }
            if drag == nil, let fallback { drag = .scroll(fallback) }
        }
        guard let d = drag else { return }
        switch d {
        case let .scroll(s):
            let t = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            scroll(s, by: CGPoint(x: -t.x, y: -t.y))
            if g.state == .ended {
                let v = g.velocity(in: self)
                startInertia(s, velocity: CGPoint(x: s.kind == .hscroll ? -v.x : 0, y: s.kind == .hscroll ? 0 : -v.y))
            }
        case let .slider(e):
            guard let l = controlLayer(e) else { return }
            let (v, f) = LoomControls.sliderValue(e, x: local(e, viewPoint).x, width: l.bounds.width, height: l.bounds.height)
            sliderLive[ObjectIdentifier(e)] = g.state == .ended || g.state == .cancelled ? nil : f
            if v != e.style.value { writeValue(e, .double(v)) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            LoomControls.renderSlider(e, l, theme, live: sliderLive[ObjectIdentifier(e)])
            CATransaction.commit()
        case let .stepSlider(e):
            guard let l = controlLayer(e) else { return }
            let i = LoomControls.stepIndex(e, x: local(e, viewPoint).x, width: l.bounds.width)
            if i != Int(e.style.value.rounded()) { writeValue(e, .int(i)) }
        case let .color(e, bar):
            guard let cl = layers[ObjectIdentifier(e)] as? LoomColorPickerLayer else { return }
            setColor(e, cl.value(at: local(e, viewPoint), inBar: bar))
        case let .chartScrub(e):
            guard let cl = layers[ObjectIdentifier(e)] as? LoomChartLayer else { return }
            let i = cl.index(at: local(e, viewPoint))
            if i != cl.selected { cl.selected = i; renderAll() }
        case let .preview(e, mode, start, x0):
            guard let l = layers[ObjectIdentifier(e)] as? LoomChartPreviewLayer else { return }
            let w = max(1, l.bounds.width)
            let dx = Double((local(e, viewPoint).x - x0) / w)
            let minSpan = max(0.02, l.options.minRange)
            var lo = start.lowerBound, hi = start.upperBound
            switch mode {
            case 0: lo = max(0, min(hi - minSpan, lo + dx))
            case 1: hi = min(1, max(lo + minSpan, hi + dx))
            case 2:
                let span = hi - lo
                lo = max(0, min(1 - span, lo + dx)); hi = lo + span
            default:
                let span = hi - lo, c = Double(x0 / w) + dx
                lo = max(0, min(1 - span, c - span / 2)); hi = lo + span
            }
            let r = lo...hi
            let id = ObjectIdentifier(e)
            previewLive[id] = g.state == .ended || g.state == .cancelled ? nil : r
            if r != l.range { runtime.writeChartRange(e, r) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            l.configure(e, theme: theme, cache: chartCache(e), liveRange: previewLive[id] ?? r)
            CATransaction.commit()
        }
        if g.state == .ended || g.state == .cancelled || g.state == .failed { drag = nil }
    }

    private static let traces = ProcessInfo.processInfo.environment["LOOM_TRACE"] != nil
    private var traceFrames: [Double] = []

    private func scroll(_ s: Element, by delta: CGPoint) {
        let t0 = LoomUIKitView.traces ? CACurrentMediaTime() : 0
        defer {
            if LoomUIKitView.traces {
                traceFrames.append((CACurrentMediaTime() - t0) * 1000)
                if traceFrames.count >= 240 || inertia == nil && traceFrames.count >= 30 && drag == nil {
                    let sorted = traceFrames.sorted()
                    NSLog("LOOM scroll frames=%d median=%.2fms p95=%.2fms max=%.2fms layers=%d", sorted.count, sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], sorted.last!, layers.count)
                    traceFrames.removeAll()
                }
            }
        }
        var o = s.scrollOffset
        if s.kind == .hscroll {
            o.x = max(0, min(max(0, s.contentSize.width - s.frame.width), o.x + delta.x))
        } else {
            o.y = max(0, min(s.maxScrollOffset, o.y + delta.y))
        }
        guard o != s.scrollOffset else { return }
        s.scrollOffset = o
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if realizeLazyRows() {
            _ = runtime.flush()
            layoutEngine.layout(runtime.root, in: content.bounds.size)
            settleLazyRows()
        }
        renderAll()
        CATransaction.commit()
    }

    private func startInertia(_ s: Element, velocity: CGPoint) {
        guard abs(velocity.x) + abs(velocity.y) > 60 else { return }
        inertia = (s, velocity, CACurrentMediaTime())
        if inertiaLink == nil {
            let link = CADisplayLink(target: LoomWeakTarget(self), selector: #selector(LoomWeakTarget.inertiaTick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            inertiaLink = link
        }
    }

    private func stopInertia() {
        if LoomUIKitView.traces, traceFrames.count > 10 {
            let sorted = traceFrames.sorted()
            NSLog("LOOM scroll frames=%d median=%.2fms p95=%.2fms max=%.2fms layers=%d", sorted.count, sorted[sorted.count / 2], sorted[sorted.count * 95 / 100], sorted.last!, layers.count)
            traceFrames.removeAll()
        }
        inertia = nil
        inertiaLink?.invalidate()
        inertiaLink = nil
    }

    /// Deceleration like UIScrollView's normal rate (0.998 per millisecond).
    fileprivate func inertiaTick() {
        guard var st = inertia else { stopInertia(); return }
        let now = CACurrentMediaTime()
        let dt = min(0.05, now - st.last)
        st.last = now
        let before = st.scroll.scrollOffset
        scroll(st.scroll, by: CGPoint(x: st.velocity.x * dt, y: st.velocity.y * dt))
        let decay = pow(0.998, dt * 1000)
        st.velocity = CGPoint(x: st.velocity.x * decay, y: st.velocity.y * decay)
        if st.scroll.scrollOffset == before || abs(st.velocity.x) + abs(st.velocity.y) < 12 { stopInertia(); return }
        inertia = st
    }

    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        guard let root = runtime.root else { return }
        let viewPoint = g.location(in: self)
        switch g.state {
        case .began:
            stopInertia()
            var cur = hit(root, contentPoint(viewPoint), .zero)
            while let e = cur {
                if e.kind == .chartLegend { legendTap(e, local(e, viewPoint), solo: true); return }
                if let fe = e.parent, fe.kind == .forEach, fe.style.onMove != nil, !e.style.moveDisabled {
                    startReorder(fe, e, viewPoint)
                    return
                }
                if let a = e.style.onLongPress { runtime.perform(action: a, on: e, arguments: [], directInput: true); return }
                if let a = e.style.onMenu {
                    let p = local(e, viewPoint), r = contentPoint(viewPoint)
                    runtime.perform(action: a, on: e, arguments: [.double(Double(p.x)), .double(Double(p.y)), .double(Double(r.x)), .double(Double(r.y))], directInput: true)
                    return
                }
                cur = e.parent
            }
        case .changed:
            guard var r = reorder else { return }
            r.dy = viewPoint.y - r.startY
            reorder = r
            CATransaction.begin(); CATransaction.setDisableActions(true)
            renderAll()
            CATransaction.commit()
        case .ended, .cancelled, .failed:
            guard let r = reorder else { return }
            let rows = orderedRows(r.list)
            let center = r.row.frame.midY + r.dy
            let to = r.base + rows.filter { $0 !== r.row && $0.frame.midY < center }.count
            reorder = nil
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if to != r.from {
                forceAnimation = 0.25
                runtime.performMove(r.list, from: r.from, to: to)
                update()
            } else {
                CATransaction.begin(); CATransaction.setAnimationDuration(0.2)
                renderAll()
                CATransaction.commit()
            }
        default:
            break
        }
    }

    /// The loop's rows on screen, top to bottom.
    private func orderedRows(_ fe: Element) -> [Element] {
        fe.children.filter { !$0.style.hidden }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func startReorder(_ fe: Element, _ row: Element, _ p: CGPoint) {
        let rows = orderedRows(fe)
        guard let pos = rows.firstIndex(where: { $0 === row }) else { return }
        let base = fe.realizedSpan?.lowerBound ?? 0
        let from = fe.lazyRows != nil ? (row.locals.last?.asInt ?? base + pos) : pos
        reorder = Reorder(list: fe, row: row, from: from, base: fe.lazyRows != nil ? base : 0, startY: p.y, dy: 0)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        CATransaction.begin(); CATransaction.setAnimationDuration(0.15)
        renderAll()
        CATransaction.commit()
    }
}

/// Display links retain their target; this one forwards to the view weakly.
private final class LoomWeakTarget: NSObject {
    weak var view: LoomUIKitView?
    init(_ v: LoomUIKitView) { view = v }
    @objc func shaderTick() { view?.shaderTick() }
    @objc func inertiaTick() { view?.inertiaTick() }
    @objc func scrollAnimationTick() { view?.scrollAnimationTick() }
}
#endif
