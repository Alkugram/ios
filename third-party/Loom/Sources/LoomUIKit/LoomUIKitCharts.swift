#if canImport(UIKit)
import UIKit
import LoomCore

// Charts drawn with Core Graphics. The geometry (visible window, scales, ticks, pie slices, hit tests) is
// LoomCore's ChartMath, shared with the macOS renderer; changes go back through the runtime's own hooks:
// writeChartRange, writeChartVisible, performChartZoom, performChartZoomOut.

struct LoomChartPalette: Equatable {
    var text: CGColor
    var secondary: CGColor
    var grid: CGColor
    var card: CGColor
    var accent: CGColor
    var dim: CGColor
    var isDark: Bool

    init(_ t: LoomUIKitTheme) {
        text = t.colors["text"]!
        secondary = t.colors["secondary"]!
        grid = t.colors["separator"]!.copy(alpha: 0.5)!
        card = t.colors["card"]!
        accent = t.colors["accent"]!
        dim = t.isDark ? CGColor(gray: 0, alpha: 0.55) : CGColor(srgbRed: 0.89, green: 0.91, blue: 0.95, alpha: 0.75)
        isDark = t.isDark
    }
}

enum LoomChartDraw {
    static func text(_ s: String, _ font: UIFont, _ color: CGColor, at p: CGPoint, align: NSTextAlignment = .left, in ctx: CGContext) -> CGSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: color)]
        let size = (s as NSString).size(withAttributes: attrs)
        var o = p
        if align == .center { o.x -= size.width / 2 } else if align == .right { o.x -= size.width }
        UIGraphicsPushContext(ctx)
        (s as NSString).draw(at: o, withAttributes: attrs)
        UIGraphicsPopContext()
        return size
    }

    static func color(_ s: ChartSeries, _ theme: LoomUIKitTheme) -> CGColor {
        let ref = theme.isDark ? (s.darkColor ?? s.color) : s.color
        return theme.resolve(ref) ?? theme.colors["accent"]!
    }

    static func pieColor(_ v: Value?, _ theme: LoomUIKitTheme) -> CGColor {
        theme.resolve(v.flatMap { ColorRef($0) }) ?? theme.colors["accent"]!
    }
}

/// A layer that redraws only when its `key` changes.
class LoomKeyedDrawLayer: CALayer {
    var key: AnyHashable? { didSet { if key != oldValue { setNeedsDisplay() } } }
    override init() { super.init(); needsDisplayOnBoundsChange = true; contentsScale = UIScreen.main.scale }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    override func action(forKey event: String) -> CAAction? { event == "contents" ? NSNull() : super.action(forKey: event) }
}

// MARK: Chart

final class LoomChartLayer: LoomKeyedDrawLayer {
    var data = ChartData.empty
    var type: ChartType = .line
    var range: ClosedRange<Double> = 0...1
    var visible: [Bool] = []
    var options = ChartOptions()
    var theme = LoomUIKitTheme.light
    var selected: Int?
    private(set) var tooltipRect: CGRect = .null
    private(set) var backRect: CGRect = .null
    private(set) var plotRect: CGRect = .zero
    private(set) var pieSlices: [ChartPieSlice] = []
    private(set) var pieCenter: CGPoint = .zero
    private(set) var pieRadius: CGFloat = 0

    func configure(_ e: Element, theme: LoomUIKitTheme, cache: ChartDataCache) {
        let s = e.style
        self.theme = theme
        data = cache.resolve(x: s.axisX, series: s.series)
        type = ChartType.parse(s.chartType)
        options = ChartOptions.parse(s.chartOptions)
        range = ChartRange.parse(s.chartRange, minRange: options.minRange)
        visible = ChartVisibility.parse(s.chartVisible, series: data.series)
        if let i = selected, !data.x.indices.contains(i) { selected = nil }
        if type == .pie, let i = selected, !data.series.indices.contains(i) { selected = nil }
        var h = Hasher()
        h.combine(s.axisX); h.combine(s.series); h.combine(s.chartType); h.combine(s.chartOptions)
        h.combine(range.lowerBound); h.combine(range.upperBound); h.combine(visible); h.combine(selected); h.combine(theme.isDark)
        key = h.finalize()
    }

    private var leading: Double { type.usesTrailingBuckets ? data.stepInterval : 0 }

    private func visibleX() -> (lo: Double, hi: Double) {
        let start = (data.x.first ?? 0) - leading
        let span = max(1e-9, (data.x.last ?? 1) - start)
        return (start + range.lowerBound * span, start + range.upperBound * span)
    }

    override func draw(in ctx: CGContext) {
        let pal = LoomChartPalette(theme)
        let b = bounds
        tooltipRect = .null
        backRect = .null
        let headerH: CGFloat = options.header ? 34 : 0
        if options.header {
            if options.zoomed {
                let sz = LoomChartDraw.text("‹ " + options.strings.zoomOut, .systemFont(ofSize: 15, weight: .semibold), pal.accent, at: CGPoint(x: 0, y: 6), in: ctx)
                backRect = CGRect(x: -8, y: -4, width: sz.width + 24, height: headerH + 4)
            } else if !options.title.isEmpty {
                _ = LoomChartDraw.text(options.title, .systemFont(ofSize: 15, weight: .semibold), pal.text, at: CGPoint(x: 0, y: 6), in: ctx)
            }
            let right = type == .pie || options.zoomed
                ? (data.x.first.map { ChartMath.formatDayTitle(options.zoomed ? $0 : visibleX().hi) } ?? "")
                : ChartMath.formatRangeTitle(x: data.x, range: range, xFormat: options.xFormat, stepInterval: data.stepInterval, type: type, dualAxis: options.dualAxis)
            _ = LoomChartDraw.text(right, .systemFont(ofSize: 13, weight: .medium), pal.text, at: CGPoint(x: b.width, y: 8), align: .right, in: ctx)
        }
        if !options.error.isEmpty {
            _ = LoomChartDraw.text(options.error, .systemFont(ofSize: 14), pal.secondary, at: CGPoint(x: b.midX, y: b.midY - 8), align: .center, in: ctx)
            return
        }
        if options.loading || data.isEmpty {
            ctx.setFillColor(pal.grid)
            for i in 0..<5 { ctx.fill(CGRect(x: 0, y: headerH + 10 + CGFloat(i) * 40, width: b.width * (i % 2 == 0 ? 1 : 0.7), height: 10)) }
            return
        }
        let plot = CGRect(x: 0, y: headerH + 6, width: b.width, height: max(10, b.height - headerH - 6 - 22))
        plotRect = plot
        if type == .pie { drawPie(ctx, plot, pal); return }
        drawCartesian(ctx, plot, pal)
    }

    private func drawPie(_ ctx: CGContext, _ plot: CGRect, _ pal: LoomChartPalette) {
        pieSlices = ChartMath.pieSlices(data: data, visible: visible, range: range)
        let r = min(plot.width, plot.height + 22) / 2 - 6
        let c = CGPoint(x: plot.midX, y: plot.minY + r + 2)
        pieCenter = c; pieRadius = r
        for (k, sl) in pieSlices.enumerated() {
            let off: CGFloat = selected == sl.seriesIndex ? 8 : 0
            let mid = (sl.startAngle + sl.endAngle) / 2
            let cc = CGPoint(x: c.x + cos(CGFloat(mid)) * off, y: c.y + sin(CGFloat(mid)) * off)
            ctx.move(to: cc)
            ctx.addArc(center: cc, radius: r, startAngle: CGFloat(sl.startAngle), endAngle: CGFloat(sl.endAngle), clockwise: false)
            ctx.closePath()
            ctx.setFillColor(LoomChartDraw.color(data.series[sl.seriesIndex], theme))
            ctx.fillPath()
            if sl.fraction > 0.04 {
                let lp = CGPoint(x: cc.x + cos(CGFloat(mid)) * r * 0.65, y: cc.y + sin(CGFloat(mid)) * r * 0.65 - 9)
                _ = LoomChartDraw.text(sl.percentText, .systemFont(ofSize: max(11, min(22, 11 + CGFloat(sl.fraction) * 30)), weight: .bold), UIColor.white.cgColor, at: lp, align: .center, in: ctx)
            }
            _ = k
        }
        if let i = selected, let sl = pieSlices.first(where: { $0.seriesIndex == i }) {
            let s = data.series[i]
            let lines = [(s.name, LoomChartDraw.color(s, theme), ChartMath.formatDetailNumber(sl.sum))]
            drawTooltip(ctx, title: "", lines: lines, anchorX: c.x, plot: plot, pal: pal, chevron: false)
        }
    }

    private func drawCartesian(_ ctx: CGContext, _ plot: CGRect, _ pal: LoomChartPalette) {
        let window = ChartMath.visibleIndexWindow(x: data.x, range: range, bleed: 1, leadingInterval: leading)
        let yr = ChartMath.visibleYRange(data: data, type: type, visible: visible, window: window, dualAxis: options.dualAxis)
        var left = yr.left
        if type.startsAtZero { left = min(0, left.lowerBound)...max(left.upperBound, 1e-9) }
        let scale = ChartMath.verticalScale(range: left, plotHeight: plot.height, percent: type == .percent)
        let shown = type == .percent ? 0...100 : scale.range
        let ticks = ChartMath.verticalTicks(scale: scale, displayedRange: shown, currency: options.currency)
        var rightShown: ClosedRange<Double>?
        var rightTicks: [ChartYTick] = []
        if options.dualAxis, let r = yr.right, data.series.count > 1 {
            let rs = ChartMath.verticalScale(range: r, plotHeight: plot.height)
            rightShown = rs.range
            rightTicks = ChartMath.verticalTicks(scale: rs, displayedRange: rs.range)
        }
        let (vlo, vhi) = visibleX()
        let vspan = max(1e-9, vhi - vlo)
        func px(_ x: Double) -> CGFloat { plot.minX + CGFloat((x - vlo) / vspan) * plot.width }
        func py(_ v: Double, _ r: ClosedRange<Double>) -> CGFloat {
            let span = max(1e-9, r.upperBound - r.lowerBound)
            return plot.maxY - CGFloat((v - r.lowerBound) / span) * plot.height
        }
        // Grid and y labels.
        ctx.setLineWidth(1 / contentsScale)
        let small = UIFont.systemFont(ofSize: 11)
        for t in ticks {
            let y = py(t.value, shown)
            ctx.setStrokeColor(pal.grid)
            ctx.move(to: CGPoint(x: plot.minX, y: y)); ctx.addLine(to: CGPoint(x: plot.maxX, y: y)); ctx.strokePath()
            let color = options.dualAxis && data.series.count > 1 ? LoomChartDraw.color(data.series[0], theme) : pal.secondary
            _ = LoomChartDraw.text(t.label, small, color, at: CGPoint(x: plot.minX, y: y - 15), in: ctx)
        }
        if let rightShown {
            for t in rightTicks {
                _ = LoomChartDraw.text(t.label, small, LoomChartDraw.color(data.series[1], theme), at: CGPoint(x: plot.maxX, y: py(t.value, rightShown) - 15), align: .right, in: ctx)
            }
        }
        // Series.
        ctx.saveGState()
        ctx.clip(to: plot.insetBy(dx: 0, dy: -4))
        let idx = Array(window)
        let active = data.series.indices.filter { $0 < visible.count ? visible[$0] : true }
        let bucketW = CGFloat(data.stepInterval / vspan) * plot.width
        switch type {
        case .line, .area, .step:
            for si in active {
                let s = data.series[si]
                let r = (si == 1 && rightShown != nil) ? rightShown! : shown
                let path = CGMutablePath()
                for (k, i) in idx.enumerated() where i < s.values.count {
                    var x = px(data.x[i])
                    let y = py(s.values[i], r)
                    if type == .step {
                        x -= bucketW
                        if k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                        path.addLine(to: CGPoint(x: x + bucketW, y: y))
                    } else {
                        if k == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                let color = LoomChartDraw.color(s, theme)
                if type == .area, let first = idx.first, let last = idx.last {
                    let fillPath = path.mutableCopy()!
                    fillPath.addLine(to: CGPoint(x: px(data.x[last]), y: plot.maxY))
                    fillPath.addLine(to: CGPoint(x: px(data.x[first]), y: plot.maxY))
                    fillPath.closeSubpath()
                    ctx.addPath(fillPath)
                    ctx.setFillColor(color.copy(alpha: 0.18)!)
                    ctx.fillPath()
                }
                ctx.addPath(path)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(2)
                ctx.setLineJoin(.round)
                ctx.setLineCap(.round)
                ctx.strokePath()
            }
        case .bars:
            let n = CGFloat(max(1, active.count))
            for i in idx {
                let x0 = px(data.x[i]) - bucketW
                for (k, si) in active.enumerated() where i < data.series[si].values.count {
                    let v = data.series[si].values[i]
                    let w = bucketW / n
                    let rect = CGRect(x: x0 + CGFloat(k) * w, y: py(v, shown), width: max(1, w - 1), height: py(shown.lowerBound, shown) - py(v, shown))
                    ctx.setFillColor(LoomChartDraw.color(data.series[si], theme))
                    ctx.fill(rect)
                }
            }
        case .stackedBars:
            for i in idx {
                var acc = 0.0
                let x0 = px(data.x[i]) - bucketW
                for si in active where i < data.series[si].values.count {
                    let v = max(0, data.series[si].values[i])
                    let top = py(acc + v, shown), bottom = py(acc, shown)
                    ctx.setFillColor(LoomChartDraw.color(data.series[si], theme))
                    ctx.fill(CGRect(x: x0, y: top, width: max(1, bucketW - (selected == nil || selected == i ? 0 : 0)), height: bottom - top))
                    acc += v
                }
            }
            if let s = selected, window.contains(s) {
                ctx.setFillColor(pal.dim)
                ctx.fill(CGRect(x: plot.minX, y: plot.minY, width: px(data.x[s]) - bucketW - plot.minX, height: plot.height))
                ctx.fill(CGRect(x: px(data.x[s]), y: plot.minY, width: plot.maxX - px(data.x[s]), height: plot.height))
            }
        case .stackedArea, .percent:
            var lower = [Double](repeating: 0, count: idx.count)
            var totals = [Double](repeating: 0, count: idx.count)
            if type == .percent {
                for (k, i) in idx.enumerated() { totals[k] = active.reduce(0) { $0 + max(0, i < data.series[$1].values.count ? data.series[$1].values[i] : 0) } }
            }
            for si in active {
                let s = data.series[si]
                var upper = lower
                for (k, i) in idx.enumerated() {
                    var v = max(0, i < s.values.count ? s.values[i] : 0)
                    if type == .percent { v = totals[k] > 0 ? v / totals[k] * 100 : 0 }
                    upper[k] = lower[k] + v
                }
                let path = CGMutablePath()
                for (k, i) in idx.enumerated() {
                    let p = CGPoint(x: px(data.x[i]), y: py(upper[k], shown))
                    if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                for (k, i) in idx.enumerated().reversed() { path.addLine(to: CGPoint(x: px(data.x[i]), y: py(lower[k], shown))) }
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(LoomChartDraw.color(s, theme))
                ctx.fillPath()
                lower = upper
            }
        case .pie:
            break
        }
        ctx.restoreGState()
        // X labels.
        let xt = ChartMath.horizontalTicks(x: data.x, plotWidth: plot.width, xFormat: options.xFormat, stepInterval: data.stepInterval, range: range, type: type)
        for t in xt {
            let x = px(t.x) - (type.usesTrailingBuckets ? bucketW / 2 : 0)
            guard x >= plot.minX - 20, x <= plot.maxX + 20 else { continue }
            _ = LoomChartDraw.text(t.label, small, pal.secondary, at: CGPoint(x: min(max(x, plot.minX + 14), plot.maxX - 14), y: plot.maxY + 5), align: .center, in: ctx)
        }
        // Selection.
        if let i = selected, window.contains(i) {
            let x = px(data.x[i]) - (type.usesTrailingBuckets ? bucketW / 2 : 0)
            if type != .stackedBars {
                ctx.setStrokeColor(pal.grid.copy(alpha: 1)!)
                ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: x, y: plot.minY)); ctx.addLine(to: CGPoint(x: x, y: plot.maxY)); ctx.strokePath()
            }
            if type == .line || type == .area || type == .step {
                for si in active where i < data.series[si].values.count {
                    let r = (si == 1 && rightShown != nil) ? rightShown! : shown
                    let p = CGPoint(x: x, y: py(data.series[si].values[i], r))
                    ctx.setFillColor(pal.card)
                    ctx.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                    ctx.setStrokeColor(LoomChartDraw.color(data.series[si], theme))
                    ctx.setLineWidth(2)
                    ctx.strokeEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                }
            }
            let lines = active.compactMap { si -> (String, CGColor, String)? in
                guard i < data.series[si].values.count else { return nil }
                let v = data.series[si].values[i]
                let text = options.currency.isEmpty ? ChartMath.formatDetailNumber(v) : ChartMath.formatCurrencyDetail(v, currency: options.currency)
                return (data.series[si].name, LoomChartDraw.color(data.series[si], theme), text)
            }
            drawTooltip(ctx, title: ChartMath.formatDetailDate(data.x[i], zoomed: options.zoomed), lines: lines, anchorX: x, plot: plot, pal: pal, chevron: options.zoomable && !options.zoomed)
        }
    }

    private func drawTooltip(_ ctx: CGContext, title: String, lines: [(String, CGColor, String)], anchorX: CGFloat, plot: CGRect, pal: LoomChartPalette, chevron: Bool) {
        let bold = UIFont.systemFont(ofSize: 12, weight: .semibold)
        let reg = UIFont.systemFont(ofSize: 12)
        let a: [NSAttributedString.Key: Any] = [.font: bold]
        var w: CGFloat = title.isEmpty ? 0 : (title as NSString).size(withAttributes: a).width + (chevron ? 16 : 0)
        for l in lines {
            w = max(w, (l.0 as NSString).size(withAttributes: [.font: reg]).width + (l.2 as NSString).size(withAttributes: a).width + 16)
        }
        w += 20
        let h = CGFloat(lines.count) * 17 + (title.isEmpty ? 0 : 19) + 12
        var x = anchorX + 12
        if x + w > plot.maxX { x = anchorX - 12 - w }
        x = max(plot.minX, x)
        let rect = CGRect(x: x, y: plot.minY + 4, width: w, height: h)
        tooltipRect = rect
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 6, color: CGColor(gray: 0, alpha: 0.18))
        ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 10).cgPath)
        ctx.setFillColor(pal.card)
        ctx.fillPath()
        ctx.restoreGState()
        var y = rect.minY + 6
        if !title.isEmpty {
            _ = LoomChartDraw.text(title, bold, pal.text, at: CGPoint(x: rect.minX + 10, y: y), in: ctx)
            if chevron { _ = LoomChartDraw.text("›", .systemFont(ofSize: 16, weight: .semibold), pal.secondary, at: CGPoint(x: rect.maxX - 10, y: y - 3), align: .right, in: ctx) }
            y += 19
        }
        for l in lines {
            _ = LoomChartDraw.text(l.0, reg, pal.text, at: CGPoint(x: rect.minX + 10, y: y), in: ctx)
            _ = LoomChartDraw.text(l.2, bold, l.1, at: CGPoint(x: rect.maxX - 10, y: y), align: .right, in: ctx)
            y += 17
        }
    }

    /// The data index under a point in the layer, for taps and scrubbing.
    func index(at p: CGPoint) -> Int? {
        guard !data.isEmpty, plotRect.width > 0 else { return nil }
        if type == .pie {
            return ChartMath.hitTestPie(point: p, center: pieCenter, radius: pieRadius, slices: pieSlices)
        }
        let n = Double((p.x - plotRect.minX) / plotRect.width)
        return ChartMath.hitTestCartesian(x: data.x, range: range, normalizedX: n, stepInterval: data.stepInterval, stepMidpointOffset: type.usesTrailingBuckets, leadingInterval: leading)?.index
    }
}

// MARK: ChartPreview

final class LoomChartPreviewLayer: LoomKeyedDrawLayer {
    var data = ChartData.empty
    var type: ChartType = .line
    var range: ClosedRange<Double> = 0...1
    var visible: [Bool] = []
    var options = ChartOptions()
    var theme = LoomUIKitTheme.light
    static let handle: CGFloat = 11

    func configure(_ e: Element, theme: LoomUIKitTheme, cache: ChartDataCache, liveRange: ClosedRange<Double>?) {
        let s = e.style
        self.theme = theme
        data = cache.resolve(x: s.axisX, series: s.series)
        type = ChartType.parse(s.chartType)
        options = ChartOptions.parse(s.chartOptions)
        range = liveRange ?? ChartRange.parse(s.chartRange, minRange: options.minRange)
        visible = ChartVisibility.parse(s.chartVisible, series: data.series)
        var h = Hasher()
        h.combine(s.axisX); h.combine(s.series); h.combine(s.chartType); h.combine(range.lowerBound); h.combine(range.upperBound); h.combine(visible); h.combine(theme.isDark)
        key = h.finalize()
    }

    override func draw(in ctx: CGContext) {
        let pal = LoomChartPalette(theme)
        let b = bounds.insetBy(dx: 0, dy: 1)
        guard !data.isEmpty, data.count > 1 else { return }
        let plot = b.insetBy(dx: 0, dy: 3)
        let all = 0..<data.count
        let active = data.series.indices.filter { $0 < visible.count ? visible[$0] : true }
        let yr = ChartMath.visibleYRange(data: data, type: type == .pie ? .percent : type, visible: visible, window: all, dualAxis: false).left
        let lo = type.startsAtZero ? min(0, yr.lowerBound) : yr.lowerBound
        let span = max(1e-9, yr.upperBound - lo)
        let x0 = data.x[0], xs = max(1e-9, data.x[data.count - 1] - x0)
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: b, cornerRadius: 8).cgPath)
        ctx.clip()
        for si in active {
            let s = data.series[si]
            let path = CGMutablePath()
            for i in all where i < s.values.count {
                let p = CGPoint(x: plot.minX + CGFloat((data.x[i] - x0) / xs) * plot.width, y: plot.maxY - CGFloat((s.values[i] - lo) / span) * plot.height)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            ctx.addPath(path)
            ctx.setStrokeColor(LoomChartDraw.color(s, theme))
            ctx.setLineWidth(1.2)
            ctx.strokePath()
        }
        let l = b.minX + CGFloat(range.lowerBound) * b.width, r = b.minX + CGFloat(range.upperBound) * b.width
        ctx.setFillColor(pal.dim)
        ctx.fill(CGRect(x: b.minX, y: b.minY, width: l - b.minX, height: b.height))
        ctx.fill(CGRect(x: r, y: b.minY, width: b.maxX - r, height: b.height))
        ctx.restoreGState()
        // The selection frame with its two handles.
        let frame = CGRect(x: l, y: b.minY, width: r - l, height: b.height)
        let hc = pal.isDark ? CGColor(gray: 0.45, alpha: 1) : CGColor(srgbRed: 0.79, green: 0.83, blue: 0.89, alpha: 1)
        let outer = UIBezierPath(roundedRect: frame, cornerRadius: 8)
        let inner = UIBezierPath(rect: frame.insetBy(dx: LoomChartPreviewLayer.handle, dy: 1))
        outer.append(inner)
        outer.usesEvenOddFillRule = true
        ctx.addPath(outer.cgPath)
        ctx.setFillColor(hc)
        ctx.fillPath(using: .evenOdd)
        ctx.setFillColor(UIColor.white.cgColor)
        for x in [frame.minX + LoomChartPreviewLayer.handle / 2, frame.maxX - LoomChartPreviewLayer.handle / 2] {
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x - 1, y: frame.midY - 5, width: 2, height: 10), cornerRadius: 1).cgPath)
            ctx.fillPath()
        }
    }
}

// MARK: ChartLegend

final class LoomChartLegendLayer: LoomKeyedDrawLayer {
    var series: [ChartSeries] = []
    var visible: [Bool] = []
    var theme = LoomUIKitTheme.light
    private(set) var frames: [CGRect] = []

    func configure(_ e: Element, theme: LoomUIKitTheme, cache: ChartDataCache) {
        let s = e.style
        self.theme = theme
        series = cache.resolve(x: .null, series: s.series).series
        visible = ChartVisibility.parse(s.chartVisible, series: series)
        var h = Hasher()
        h.combine(s.series); h.combine(visible); h.combine(theme.isDark); h.combine(bounds.width)
        key = h.finalize()
    }

    override func draw(in ctx: CGContext) {
        frames = ChartLegendLayout.frames(width: bounds.width, titles: series.map(\.name)).frames
        let font = UIFont.systemFont(ofSize: 13, weight: .medium)
        for (i, f) in frames.enumerated() where i < series.count {
            let on = i < visible.count ? visible[i] : true
            let c = LoomChartDraw.color(series[i], theme)
            let path = UIBezierPath(roundedRect: f.insetBy(dx: 0.5, dy: 0.5), cornerRadius: f.height / 2).cgPath
            if on {
                ctx.addPath(path); ctx.setFillColor(c); ctx.fillPath()
                _ = LoomChartDraw.text("✓", .systemFont(ofSize: 12, weight: .bold), UIColor.white.cgColor, at: CGPoint(x: f.minX + 10, y: f.minY + 6), in: ctx)
                _ = LoomChartDraw.text(series[i].name, font, UIColor.white.cgColor, at: CGPoint(x: f.minX + 26, y: f.minY + 6), in: ctx)
            } else {
                ctx.addPath(path); ctx.setStrokeColor(c); ctx.setLineWidth(1); ctx.strokePath()
                _ = LoomChartDraw.text(series[i].name, font, c, at: CGPoint(x: f.midX, y: f.minY + 6), align: .center, in: ctx)
            }
        }
    }

    func index(at p: CGPoint) -> Int? { frames.firstIndex { $0.insetBy(dx: -3, dy: -3).contains(p) } }
}

// MARK: PieChart

final class LoomPieLayer: LoomKeyedDrawLayer {
    struct Item { var id: Value; var count: Double; var color: CGColor }
    var items: [Item] = []
    var centerText = ""
    var theme = LoomUIKitTheme.light
    var selected: Int?
    private var angles: [(Double, Double)] = []
    private var center: CGPoint = .zero
    private var radius: CGFloat = 0

    func configure(_ e: Element, theme: LoomUIKitTheme) {
        self.theme = theme
        let list = e.style.steps.asList ?? []
        items = list.compactMap {
            guard case let .record(r) = $0 else { return nil }
            return Item(id: r["id"] ?? .null, count: max(0, r["count"]?.asDouble ?? 0), color: LoomChartDraw.pieColor(r["color"], theme))
        }
        centerText = e.style.text
        var h = Hasher()
        h.combine(e.style.steps); h.combine(centerText); h.combine(theme.isDark); h.combine(selected)
        key = h.finalize()
    }

    override func draw(in ctx: CGContext) {
        let total = items.reduce(0) { $0 + $1.count }
        angles = []
        guard total > 0 else { return }
        radius = min(bounds.width, bounds.height) / 2 - 10
        center = CGPoint(x: bounds.midX, y: bounds.midY)
        let inner = radius * 0.55
        var a = Double.pi / 3
        let stroke = theme.colors["card"] ?? UIColor.white.cgColor
        for (i, it) in items.enumerated() {
            let sweep = it.count / total * .pi * 2
            angles.append((a, a + sweep))
            let r = selected == i ? radius + 5 : radius
            let path = UIBezierPath(arcCenter: center, radius: r, startAngle: CGFloat(a), endAngle: CGFloat(a + sweep), clockwise: true)
            path.addArc(withCenter: center, radius: inner, startAngle: CGFloat(a + sweep), endAngle: CGFloat(a), clockwise: false)
            path.close()
            ctx.addPath(path.cgPath)
            ctx.setFillColor(it.color)
            ctx.fillPath()
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(1)
            ctx.strokePath()
            if it.count / total >= 0.04 {
                let mid = CGFloat(a + sweep / 2)
                let lr = (r + inner) / 2
                _ = LoomChartDraw.text("\(Int((it.count / total * 100).rounded()))%", .systemFont(ofSize: 12, weight: .bold), UIColor.white.cgColor,
                                       at: CGPoint(x: center.x + cos(mid) * lr, y: center.y + sin(mid) * lr - 8), align: .center, in: ctx)
            }
            a += sweep
        }
        if !centerText.isEmpty {
            var font = UIFont.systemFont(ofSize: 15, weight: .bold)
            if let d = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: d, size: 15) }
            _ = LoomChartDraw.text(centerText, font, theme.colors["text"]!, at: CGPoint(x: center.x, y: center.y - 9), align: .center, in: ctx)
        }
    }

    func index(at p: CGPoint) -> Int? {
        let dx = p.x - center.x, dy = p.y - center.y
        let d = sqrt(dx * dx + dy * dy)
        guard d <= radius + 6, d >= radius * 0.5 else { return nil }
        var ang = Double(atan2(dy, dx))
        for (i, (lo, hi)) in angles.enumerated() {
            while ang < lo { ang += 2 * .pi }
            while ang >= lo + 2 * .pi { ang -= 2 * .pi }
            if ang >= lo && ang < hi { return i }
        }
        return nil
    }
}
#endif
