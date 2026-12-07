#if canImport(UIKit)
import UIKit
import LoomCore

// TimePicker, ColorPicker, CodeField and TokenField on iOS. The drawn parts are layers like the other controls;
// typing goes through a real UITextField (keyboard, one-time-code autofill, IME), and the time wheels through a
// UIPickerView in a sheet. Values go back the way LoomView's natives send them on macOS:
//   TimePicker   onChange(["hours", "minutes", "seconds"])
//   ColorPicker  onChange("#rrggbb")
//   CodeField    binding = code, onChange(["code", "kind"]), onTap(code) once every cell is filled
//   TokenField   binding = text, onChange(text), onRemove(id), onTap(text) on Return

// MARK: Time

struct LoomTime: Equatable {
    var hours = 0
    var minutes = 0
    var seconds: Int?

    init(hours: Int, minutes: Int, seconds: Int?) { self.hours = hours; self.minutes = minutes; self.seconds = seconds }

    init(_ v: Value) {
        guard case let .record(r) = v else { return }
        hours = max(0, min(23, r["hours"]?.asInt ?? 0))
        minutes = max(0, min(59, r["minutes"]?.asInt ?? 0))
        if let s = r["seconds"], s != .null { seconds = max(0, min(59, s.asInt ?? 0)) }
    }

    var value: Value { .record(["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds.map { .int($0) } ?? .null]) }
    var fields: [Int] { [hours, minutes] + (seconds.map { [$0] } ?? []) }
}

final class LoomTimePickerLayer: LoomKeyedDrawLayer {
    var time = LoomTime(hours: 0, minutes: 0, seconds: nil)
    var text: CGColor = UIColor.label.cgColor
    var secondary: CGColor = UIColor.secondaryLabel.cgColor
    var fill: CGColor = UIColor.secondarySystemFill.cgColor
    var active = false
    var accent: CGColor = UIColor.systemBlue.cgColor

    override func draw(in ctx: CGContext) {
        let fields = time.fields
        let n = CGFloat(fields.count)
        let colon: CGFloat = 10
        let w = max(1, (bounds.width - colon * (n - 1)) / n)
        let font = UIFont.monospacedDigitSystemFont(ofSize: min(17, bounds.height * 0.55), weight: .medium)
        UIGraphicsPushContext(ctx)
        for (i, v) in fields.enumerated() {
            let r = CGRect(x: CGFloat(i) * (w + colon), y: 0, width: w, height: bounds.height)
            ctx.setFillColor(fill)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: min(8, r.height / 3)).cgPath)
            ctx.fillPath()
            if active {
                ctx.setStrokeColor(accent); ctx.setLineWidth(1.5)
                ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: min(8, r.height / 3)).cgPath)
                ctx.strokePath()
            }
            let s = String(format: "%02d", v) as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: text)]
            let size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
            if i < fields.count - 1 {
                let c = ":" as NSString
                let ca: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: secondary)]
                let cs = c.size(withAttributes: ca)
                c.draw(at: CGPoint(x: r.maxX + (colon - cs.width) / 2, y: r.midY - cs.height / 2), withAttributes: ca)
            }
        }
        UIGraphicsPopContext()
    }
}

/// Hour, minute and second wheels in a sheet. Every turn reports the new time.
final class LoomTimeWheelController: UIViewController, UIPickerViewDataSource, UIPickerViewDelegate {
    private let picker = UIPickerView()
    private var time: LoomTime
    private let onChange: (LoomTime) -> Void
    private let titleText: String
    var onDismiss: (() -> Void)?

    init(time: LoomTime, title: String, onChange: @escaping (LoomTime) -> Void) {
        self.time = time
        self.onChange = onChange
        self.titleText = title
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let done = UIButton(type: .system)
        done.setTitle(UIKitLocalized.done, for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        let title = UILabel()
        title.text = titleText
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textAlignment = .center
        picker.dataSource = self
        picker.delegate = self
        for v in [picker, done, title] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 18),
            title.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            done.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            picker.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            picker.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            picker.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        for (i, v) in time.fields.enumerated() { picker.selectRow(v, inComponent: i, animated: false) }
    }

    @objc private func close() { dismiss(animated: true) }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDismiss?()
    }

    func numberOfComponents(in pickerView: UIPickerView) -> Int { time.fields.count }
    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { component == 0 ? 24 : 60 }
    func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? { String(format: "%02d", row) }

    func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
        switch component {
        case 0: time.hours = row
        case 1: time.minutes = row
        default: time.seconds = row
        }
        onChange(time)
    }
}

enum UIKitLocalized {
    static var done: String { Bundle(identifier: "com.apple.UIKitCore")?.localizedString(forKey: "Done", value: "Done", table: nil) ?? "Done" }
    static var cancel: String { Bundle(identifier: "com.apple.UIKitCore")?.localizedString(forKey: "Cancel", value: "Cancel", table: nil) ?? "Cancel" }
    static var ok: String { Bundle(identifier: "com.apple.UIKitCore")?.localizedString(forKey: "OK", value: "OK", table: nil) ?? "OK" }
}

// MARK: Color

struct LoomHSV: Equatable {
    var h: CGFloat, s: CGFloat, v: CGFloat

    init(h: CGFloat, s: CGFloat, v: CGFloat) { self.h = h; self.s = s; self.v = v }

    init?(hex: String) {
        var body = Substring(hex)
        if body.hasPrefix("#") { body = body.dropFirst() }
        guard body.count >= 6, let rgb = UInt32(body.prefix(6), radix: 16) else { return nil }
        let r = CGFloat((rgb >> 16) & 0xff) / 255, g = CGFloat((rgb >> 8) & 0xff) / 255, b = CGFloat(rgb & 0xff) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var hue: CGFloat = 0
        if d > 0 {
            if mx == r { hue = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { hue = (b - r) / d + 2 }
            else { hue = (r - g) / d + 4 }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        self.init(h: hue, s: mx == 0 ? 0 : d / mx, v: mx)
    }

    var rgb: (CGFloat, CGFloat, CGFloat) {
        let i = floor(h * 6), f = h * 6 - i
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch Int(i) % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    var hex: String {
        let (r, g, b) = rgb
        func c(_ x: CGFloat) -> Int { Int((max(0, min(1, x)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }

    var cgColor: CGColor { let (r, g, b) = rgb; return CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
}

/// A hue (across) and saturation (down) plane at the colour's brightness, and a brightness bar under it.
final class LoomColorPickerLayer: LoomKeyedDrawLayer {
    static let barHeight: CGFloat = 24
    static let gap: CGFloat = 10
    var hsv = LoomHSV(h: 0, s: 1, v: 1)

    var planeRect: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: max(1, bounds.height - LoomColorPickerLayer.barHeight - LoomColorPickerLayer.gap)) }
    var barRect: CGRect { CGRect(x: 0, y: bounds.height - LoomColorPickerLayer.barHeight, width: bounds.width, height: LoomColorPickerLayer.barHeight) }

    private static var planeCache: (key: String, image: CGImage)?

    private static func plane(width: Int, height: Int, brightness: CGFloat) -> CGImage? {
        let key = "\(width)x\(height)@\(Int(brightness * 64))"
        if let c = planeCache, c.key == key { return c.image }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let s = 1 - CGFloat(y) / CGFloat(max(1, height - 1))
            for x in 0..<width {
                let (r, g, b) = LoomHSV(h: CGFloat(x) / CGFloat(max(1, width - 1)), s: s, v: brightness).rgb
                let o = (y * width + x) * 4
                bytes[o] = UInt8(r * 255); bytes[o + 1] = UInt8(g * 255); bytes[o + 2] = UInt8(b * 255)
            }
        }
        let image: CGImage? = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            return ctx.makeImage()
        }
        if let image { planeCache = (key, image) }
        return image
    }

    override func draw(in ctx: CGContext) {
        let pr = planeRect, br = barRect
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: pr, cornerRadius: 10).cgPath)
        ctx.clip()
        if let img = LoomColorPickerLayer.plane(width: max(2, Int(pr.width / 2)), height: max(2, Int(pr.height / 2)), brightness: max(0.15, hsv.v)) {
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: pr)
        }
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: br, cornerRadius: br.height / 2).cgPath)
        ctx.clip()
        let top = LoomHSV(h: hsv.h, s: hsv.s, v: 1).cgColor
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), top] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: br.minX, y: br.midY), end: CGPoint(x: br.maxX, y: br.midY), options: [])
        }
        ctx.restoreGState()
        func knob(_ c: CGPoint, _ d: CGFloat) {
            let r = CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: CGColor(gray: 0, alpha: 0.35))
            ctx.setFillColor(hsv.cgColor)
            ctx.fillEllipse(in: r)
            ctx.restoreGState()
            ctx.setStrokeColor(UIColor.white.cgColor); ctx.setLineWidth(3)
            ctx.strokeEllipse(in: r.insetBy(dx: 1.5, dy: 1.5))
        }
        knob(CGPoint(x: pr.minX + hsv.h * pr.width, y: pr.minY + (1 - hsv.s) * pr.height), 26)
        knob(CGPoint(x: br.minX + 12 + hsv.v * (br.width - 24), y: br.midY), 22)
    }

    /// The colour for a touch: in the plane it sets hue and saturation, in the bar brightness.
    func value(at p: CGPoint, inBar: Bool) -> LoomHSV {
        var c = hsv
        if inBar {
            c.v = max(0, min(1, (p.x - barRect.minX - 12) / max(1, barRect.width - 24)))
        } else {
            let pr = planeRect
            c.h = max(0, min(0.9999, (p.x - pr.minX) / max(1, pr.width)))
            c.s = max(0, min(1, 1 - (p.y - pr.minY) / max(1, pr.height)))
            if c.v < 0.15 { c.v = 1 }
        }
        return c
    }
}

// MARK: Code

final class LoomCodeCellsLayer: LoomKeyedDrawLayer {
    var count = 5
    var code = ""
    var focused: Int?
    var locked = false
    var text: CGColor = UIColor.label.cgColor
    var fill: CGColor = UIColor.secondarySystemFill.cgColor
    var accent: CGColor = UIColor.systemBlue.cgColor
    var muted: CGColor = UIColor.secondaryLabel.cgColor

    static let gap: CGFloat = 8

    func cell(_ i: Int) -> CGRect {
        let n = CGFloat(max(1, count))
        let w = min(48, (bounds.width - LoomCodeCellsLayer.gap * (n - 1)) / n)
        let total = w * n + LoomCodeCellsLayer.gap * (n - 1)
        let x0 = (bounds.width - total) / 2
        return CGRect(x: x0 + CGFloat(i) * (w + LoomCodeCellsLayer.gap), y: 0, width: w, height: bounds.height)
    }

    override func draw(in ctx: CGContext) {
        let digits = Array(code)
        let font = UIFont.monospacedDigitSystemFont(ofSize: min(24, bounds.height * 0.6), weight: .medium)
        UIGraphicsPushContext(ctx)
        for i in 0..<max(1, count) {
            let r = cell(i)
            let path = UIBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 10).cgPath
            ctx.setFillColor(fill)
            ctx.addPath(path); ctx.fillPath()
            if focused == i && !locked {
                ctx.setStrokeColor(accent); ctx.setLineWidth(1.5)
                ctx.addPath(path); ctx.strokePath()
            }
            if i < digits.count {
                let s = String(digits[i]) as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: locked ? muted : text)]
                let size = s.size(withAttributes: attrs)
                s.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: attrs)
            }
        }
        UIGraphicsPopContext()
    }
}

// MARK: Tokens

struct LoomToken: Equatable { var id: Int; var title: String }

enum LoomTokenLayout {
    static let height: CGFloat = 28
    static let gap: CGFloat = 6
    static let font = UIFont.systemFont(ofSize: 14, weight: .medium)
    static let minField: CGFloat = 80

    static func tokens(_ v: Value) -> [LoomToken] {
        (v.asList ?? []).enumerated().map { i, item in
            if case let .record(r) = item { return LoomToken(id: r["id"]?.asInt ?? i, title: r["title"]?.text ?? r["name"]?.text ?? "") }
            return LoomToken(id: i, title: item.text)
        }
    }

    /// Token frames, flowing in rows, and the frame left for the text field after them.
    static func frames(_ tokens: [LoomToken], width: CGFloat) -> (tokens: [CGRect], field: CGRect) {
        var out: [CGRect] = []
        var x: CGFloat = 6, y: CGFloat = 4
        let maxW = max(40, width - 12)
        for t in tokens {
            let w = min(maxW, ceil((t.title as NSString).size(withAttributes: [.font: font]).width) + 12 + 24)
            if x > 6, x + w > width - 6 { x = 6; y += height + gap }
            out.append(CGRect(x: x, y: y, width: w, height: height))
            x += w + gap
        }
        if x > 6, x + minField > width - 6 { x = 6; y += height + gap }
        return (out, CGRect(x: x, y: y, width: max(minField, width - 6 - x), height: height))
    }

    static func size(_ tokens: [LoomToken], width: CGFloat) -> CGSize {
        let f = frames(tokens, width: width)
        return CGSize(width: width, height: max(36, f.field.maxY + 4))
    }
}

final class LoomTokensLayer: LoomKeyedDrawLayer {
    var tokens: [LoomToken] = []
    var failed = Set<Int>()
    var selected: Int?
    var accent: CGColor = UIColor.systemBlue.cgColor
    var red: CGColor = UIColor.systemRed.cgColor
    var onAccent: CGColor = UIColor.white.cgColor
    var frames: [CGRect] = []

    override func draw(in ctx: CGContext) {
        frames = LoomTokenLayout.frames(tokens, width: bounds.width).tokens
        UIGraphicsPushContext(ctx)
        for (i, t) in tokens.enumerated() where i < frames.count {
            let r = frames[i]
            let bad = failed.contains(t.id)
            let base = bad ? red : accent
            ctx.setFillColor(selected == t.id ? base : base.copy(alpha: 0.16) ?? base)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).cgPath)
            ctx.fillPath()
            let fg = UIColor(cgColor: selected == t.id ? onAccent : base)
            let attrs: [NSAttributedString.Key: Any] = [.font: LoomTokenLayout.font, .foregroundColor: fg]
            let s = t.title as NSString
            let size = s.size(withAttributes: attrs)
            s.draw(with: CGRect(x: r.minX + 12, y: r.midY - size.height / 2, width: r.width - 36, height: size.height), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: attrs, context: nil)
            let c = CGPoint(x: r.maxX - 14, y: r.midY)
            ctx.setStrokeColor(fg.withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1.6); ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: c.x - 3.5, y: c.y - 3.5)); ctx.addLine(to: CGPoint(x: c.x + 3.5, y: c.y + 3.5))
            ctx.move(to: CGPoint(x: c.x + 3.5, y: c.y - 3.5)); ctx.addLine(to: CGPoint(x: c.x - 3.5, y: c.y + 3.5))
            ctx.strokePath()
        }
        UIGraphicsPopContext()
    }

    /// The token under `p`, and whether the touch is on its clear glyph.
    func token(at p: CGPoint) -> (LoomToken, clear: Bool)? {
        let fs = LoomTokenLayout.frames(tokens, width: bounds.width).tokens
        for (i, r) in fs.enumerated() where r.insetBy(dx: -2, dy: -3).contains(p) && i < tokens.count {
            return (tokens[i], p.x > r.maxX - 28)
        }
        return nil
    }
}

/// A text field that reports Backspace in an empty field (a token field removes its last token then).
final class LoomBackspaceField: UITextField {
    var onEmptyBackspace: (() -> Void)?
    override func deleteBackward() {
        if (text ?? "").isEmpty { onEmptyBackspace?() }
        super.deleteBackward()
    }
}
#endif
