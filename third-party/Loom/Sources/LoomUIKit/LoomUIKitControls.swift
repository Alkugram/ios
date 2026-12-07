#if canImport(UIKit)
import UIKit
import LoomCore

// Value controls drawn on layers: Slider, StepSlider, Segments, Spinner. Input comes from LoomUIKitView's
// gestures and goes back through the runtime (writeBinding, or the control's onChange / onTap).

enum LoomControls {
    static func sub(_ l: CALayer, _ name: String, _ make: () -> CALayer = { CALayer() }) -> CALayer {
        if let x = l.sublayers?.first(where: { $0.name == name }) { return x }
        let x = make()
        x.name = name
        x.contentsScale = UIScreen.main.scale
        l.addSublayer(x)
        return x
    }

    // MARK: Slider

    static func sliderFraction(_ e: Element) -> CGFloat {
        let s = e.style
        let span = s.maxValue > s.minValue ? s.maxValue - s.minValue : 1
        return CGFloat(max(0, min(1, (s.value - s.minValue) / span)))
    }

    static func renderSlider(_ e: Element, _ l: CALayer, _ theme: LoomUIKitTheme, live: CGFloat?) {
        let size = l.bounds.size
        let knobD = min(size.height, 22)
        let trackH: CGFloat = 4
        let f = live ?? sliderFraction(e)
        let usable = max(0, size.width - knobD)
        let track = sub(l, "track")
        track.frame = CGRect(x: knobD / 2, y: (size.height - trackH) / 2, width: usable, height: trackH)
        track.cornerRadius = trackH / 2
        track.backgroundColor = theme.color(e.style.background, "track")
        let fill = sub(l, "fill")
        fill.frame = CGRect(x: knobD / 2, y: (size.height - trackH) / 2, width: usable * f, height: trackH)
        fill.cornerRadius = trackH / 2
        fill.backgroundColor = theme.color(e.style.tint, "accent")
        let knob = sub(l, "knob")
        knob.bounds = CGRect(x: 0, y: 0, width: knobD, height: knobD)
        knob.position = CGPoint(x: knobD / 2 + usable * f, y: size.height / 2)
        knob.cornerRadius = knobD / 2
        knob.backgroundColor = UIColor.white.cgColor
        knob.shadowOpacity = 0.25; knob.shadowRadius = 3; knob.shadowOffset = CGSize(width: 0, height: 1.5)
        l.backgroundColor = nil
        l.opacity = e.style.disabled ? 0.5 : l.opacity
    }

    /// The slider value for a touch at `x` in the slider's layer, snapped to `step` when it has one.
    static func sliderValue(_ e: Element, x: CGFloat, width: CGFloat, height: CGFloat) -> (Double, CGFloat) {
        let knobD = min(height, 22)
        let usable = max(1, width - knobD)
        let f = max(0, min(1, (x - knobD / 2) / usable))
        let s = e.style
        var v = s.minValue + Double(f) * (s.maxValue - s.minValue)
        if let step = s.step, step > 0 { v = s.minValue + ((v - s.minValue) / step).rounded() * step }
        v = max(s.minValue, min(s.maxValue, v))
        return (v, f)
    }

    // MARK: StepSlider

    static func stepTitles(_ e: Element) -> [String] {
        (e.style.steps.asList ?? []).map { v in
            if case let .record(r) = v { return r["title"]?.asString ?? "" }
            return v.text
        }
    }

    static func renderStepSlider(_ e: Element, _ l: CALayer, _ theme: LoomUIKitTheme) {
        let d = sub(l, "draw") { LoomStepSliderLayer() } as! LoomStepSliderLayer
        d.frame = l.bounds
        d.titles = stepTitles(e)
        d.index = Int(e.style.value.rounded())
        d.markers = (e.style.markers.asList ?? []).compactMap { $0.asInt }
        d.theme = theme
        d.tint = theme.color(e.style.tint, "accent")
        d.key = [AnyHashable(d.titles), AnyHashable(d.index), AnyHashable(theme.isDark), AnyHashable(l.bounds.size.width)]
        l.opacity = e.style.disabled ? 0.5 : l.opacity
    }

    static func stepIndex(_ e: Element, x: CGFloat, width: CGFloat) -> Int {
        let n = max(1, e.style.stepCount)
        guard n > 1 else { return 0 }
        let inset: CGFloat = 14
        let f = (x - inset) / max(1, width - inset * 2)
        return max(0, min(n - 1, Int((f * CGFloat(n - 1)).rounded())))
    }

    // MARK: Segments

    struct Option { var title: String; var icon: String }

    static func segmentOptions(_ e: Element) -> [Option] {
        (e.style.steps.asList ?? []).map { v in
            if case let .record(r) = v { return Option(title: r["title"]?.asString ?? "", icon: r["icon"]?.asString ?? "") }
            return Option(title: v.text, icon: "")
        }
    }

    static func renderSegments(_ e: Element, _ l: CALayer, _ theme: LoomUIKitTheme) {
        let options = segmentOptions(e)
        let size = l.bounds.size
        let n = max(1, options.count)
        let inset: CGFloat = 3
        let slot = (size.width - inset * 2) / CGFloat(n)
        let sel = e.style.value < 0 ? -1 : Int(e.style.value.rounded(.towardZero))
        l.backgroundColor = theme.resolve(e.style.background) ?? (theme.isDark ? LoomUIKitTheme.rgb(0x767680, 0.24) : LoomUIKitTheme.rgb(0x767680, 0.12))
        l.cornerRadius = size.height / 2
        let pill = sub(l, "pill")
        pill.isHidden = sel < 0 || sel >= n
        if !pill.isHidden {
            pill.frame = CGRect(x: inset + slot * CGFloat(sel), y: inset, width: slot, height: size.height - inset * 2)
        }
        pill.cornerRadius = (size.height - inset * 2) / 2
        pill.backgroundColor = theme.resolve(e.style.tint) ?? (theme.isDark ? LoomUIKitTheme.rgb(0x636366) : LoomUIKitTheme.rgb(0xffffff))
        pill.shadowOpacity = theme.isDark ? 0 : 0.12; pill.shadowRadius = 4; pill.shadowOffset = CGSize(width: 0, height: 2)
        let labels = sub(l, "labels") { LoomSegmentLabelsLayer() } as! LoomSegmentLabelsLayer
        labels.frame = l.bounds
        labels.options = options
        labels.selected = sel
        labels.color = theme.color(e.effectiveForeground, "text")
        labels.compact = e.style.compact
        labels.key = [AnyHashable(options.map(\.title)), AnyHashable(sel), AnyHashable(theme.isDark), AnyHashable(size.width), AnyHashable(size.height)]
        l.opacity = e.style.disabled ? 0.5 : l.opacity
    }

    static func segmentIndex(_ e: Element, x: CGFloat, width: CGFloat) -> Int? {
        let n = segmentOptions(e).count
        guard n > 0 else { return nil }
        let slot = (width - 6) / CGFloat(n)
        return max(0, min(n - 1, Int((x - 3) / slot)))
    }

    // MARK: Spinner

    static func renderSpinner(_ e: Element, _ l: CALayer, _ theme: LoomUIKitTheme) {
        let rep = sub(l, "fins") { CAReplicatorLayer() } as! CAReplicatorLayer
        let size = l.bounds.size
        let d = min(size.width, size.height)
        rep.frame = CGRect(x: (size.width - d) / 2, y: (size.height - d) / 2, width: d, height: d)
        rep.instanceCount = 12
        rep.instanceTransform = CATransform3DMakeRotation(.pi * 2 / 12, 0, 0, 1)
        rep.instanceDelay = 1.0 / 12
        let fin = sub(rep, "fin")
        fin.bounds = CGRect(x: 0, y: 0, width: max(1.5, d * 0.09), height: d * 0.28)
        fin.position = CGPoint(x: d / 2, y: d * 0.16)
        fin.cornerRadius = fin.bounds.width / 2
        fin.backgroundColor = theme.color(e.effectiveForeground, "secondary")
        if fin.animation(forKey: "fade") == nil {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.15; a.duration = 1; a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            fin.add(a, forKey: "fade")
        }
    }
}

final class LoomStepSliderLayer: LoomKeyedDrawLayer {
    var titles: [String] = []
    var index = 0
    var markers: [Int] = []
    var theme = LoomUIKitTheme.light
    var tint: CGColor = UIColor.systemBlue.cgColor

    override func draw(in ctx: CGContext) {
        let n = max(1, titles.count)
        let inset: CGFloat = 14
        let w = bounds.width - inset * 2
        let y: CGFloat = 20
        func x(_ i: Int) -> CGFloat { inset + (n > 1 ? CGFloat(i) / CGFloat(n - 1) : 0.5) * w }
        ctx.setFillColor(theme.colors["track"]!)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: inset, y: y - 2, width: w, height: 4), cornerRadius: 2).cgPath)
        ctx.fillPath()
        ctx.setFillColor(tint)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: inset, y: y - 2, width: x(index) - inset, height: 4), cornerRadius: 2).cgPath)
        ctx.fillPath()
        for i in 0..<n {
            ctx.setFillColor(i <= index ? tint : theme.colors["track"]!)
            ctx.fillEllipse(in: CGRect(x: x(i) - 4, y: y - 4, width: 8, height: 8))
            if i < titles.count, !titles[i].isEmpty {
                let on = i == index
                _ = LoomChartDraw.text(titles[i], .systemFont(ofSize: 13, weight: on ? .semibold : .regular), on ? tint : theme.colors["secondary"]!,
                                       at: CGPoint(x: min(max(x(i), inset + 16), bounds.width - inset - 16), y: y + 14), align: .center, in: ctx)
            }
        }
        let k = CGRect(x: x(index) - 11, y: y - 11, width: 22, height: 22)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: CGColor(gray: 0, alpha: 0.25))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: k)
        ctx.restoreGState()
    }
}

final class LoomSegmentLabelsLayer: LoomKeyedDrawLayer {
    var options: [LoomControls.Option] = []
    var selected = -1
    var color: CGColor = UIColor.label.cgColor
    var compact = false

    override func draw(in ctx: CGContext) {
        let n = max(1, options.count)
        let slot = (bounds.width - 6) / CGFloat(n)
        for (i, o) in options.enumerated() {
            let font = UIFont.systemFont(ofSize: compact ? 13 : 14, weight: i == selected ? .semibold : .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: color)]
            var title = o.title
            var size = (title as NSString).size(withAttributes: attrs)
            while size.width > slot - 8, title.count > 2 { title = String(title.dropLast(2)) + "…"; size = (title as NSString).size(withAttributes: attrs) }
            var iconW: CGFloat = 0
            var icon: UIImage?
            if !o.icon.isEmpty, let img = UIImage(systemName: o.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)) {
                icon = img.withTintColor(UIColor(cgColor: color), renderingMode: .alwaysOriginal)
                iconW = 20
            }
            let total = size.width + iconW
            let x0 = 3 + slot * CGFloat(i) + (slot - total) / 2
            UIGraphicsPushContext(ctx)
            (title as NSString).draw(at: CGPoint(x: x0, y: (bounds.height - size.height) / 2), withAttributes: attrs)
            icon?.draw(at: CGPoint(x: x0 + size.width + 4, y: (bounds.height - (icon?.size.height ?? 0)) / 2))
            UIGraphicsPopContext()
        }
    }
}
#endif
