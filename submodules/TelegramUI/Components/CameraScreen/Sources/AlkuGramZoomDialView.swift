import Foundation
import UIKit

/// AlkuGram: semicircular zoom dial, like the one in the system Camera app. It appears while zooming (pinch or
/// dragging the dial), shows the current zoom and the lens focal length, and fades out after a pause.
final class AlkuGramZoomDialView: UIView {
    /// Called with the new zoom (in displayed units) while the dial is dragged.
    var valueChanged: ((CGFloat) -> Void)?

    private(set) var value: CGFloat = 1.0
    private var minimumValue: CGFloat = 1.0
    private var maximumValue: CGFloat = 10.0
    private var presets: [CGFloat] = [1.0, 2.0]

    private var hideTimer: Timer?
    private var panStartValue: CGFloat = 1.0

    /// Degrees of arc per doubling of the zoom.
    private let degreesPerDoubling: CGFloat = 24.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.contentMode = .redraw
        self.alpha = 0.0
        self.isUserInteractionEnabled = false

        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
        self.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(value: CGFloat, minimum: CGFloat, maximum: CGFloat, presets: [CGFloat]) {
        self.value = value
        self.minimumValue = minimum
        self.maximumValue = max(minimum + 0.1, maximum)
        var presets = presets.filter { $0 >= minimum - 0.01 && $0 <= self.maximumValue + 0.01 }
        if let last = presets.last, self.maximumValue > last * 1.5 {
            presets.append(self.maximumValue.rounded())
        }
        self.presets = presets
        self.setNeedsDisplay()
    }

    /// Shows the dial; it hides by itself after a pause unless `show` is called again.
    func show() {
        self.hideTimer?.invalidate()
        self.isUserInteractionEnabled = true
        if self.alpha < 1.0 {
            UIView.animate(withDuration: 0.2, animations: {
                self.alpha = 1.0
            })
        }
        self.hideTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false, block: { [weak self] _ in
            self?.hide()
        })
    }

    private func hide() {
        self.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.3, animations: {
            self.alpha = 0.0
        })
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            self.panStartValue = self.value
            self.show()
        case .changed:
            let radius = self.dialRadius
            let angle = -gesture.translation(in: self).x / radius * 180.0 / .pi
            let doublings = angle / self.degreesPerDoubling
            let target = min(self.maximumValue, max(self.minimumValue, self.panStartValue * pow(2.0, doublings)))
            self.value = target
            self.setNeedsDisplay()
            self.valueChanged?(target)
            self.show()
        default:
            self.show()
        }
    }

    private var dialRadius: CGFloat {
        return self.bounds.width * 0.78
    }

    /// Focal length (35mm equivalent) for the lens presets, as the Camera app labels them.
    private func focalLength(for value: CGFloat) -> Int? {
        let known: [(CGFloat, Int)] = [(0.5, 13), (1.0, 24), (2.0, 48), (3.0, 77), (4.0, 100), (5.0, 120), (8.0, 200)]
        for (zoom, millimeters) in known where abs(value - zoom) < 0.05 {
            return millimeters
        }
        return nil
    }

    private func format(_ value: CGFloat) -> String {
        if value < 1.0 {
            return String(format: "%.1f", value).replacingOccurrences(of: "0.", with: ".")
        }
        if abs(value - value.rounded()) < 0.05 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else {
            return
        }
        let radius = self.dialRadius
        let center = CGPoint(x: self.bounds.midX, y: 22.0 + radius)

        // Dark translucent disc.
        context.setFillColor(UIColor(white: 0.0, alpha: 0.45).cgColor)
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2.0, height: radius * 2.0))

        let current = log2(max(self.value, 0.01))
        func angle(for value: CGFloat) -> CGFloat {
            // 0 is straight up; positive to the right.
            return (log2(value) - current) * self.degreesPerDoubling * .pi / 180.0
        }
        func point(_ angle: CGFloat, _ distance: CGFloat) -> CGPoint {
            return CGPoint(x: center.x + sin(angle) * distance, y: center.y - cos(angle) * distance)
        }
        let visible: CGFloat = asin(min(1.0, (self.bounds.width / 2.0 + 20.0) / radius))

        // Minor ticks: ten per doubling.
        let lower = log2(self.minimumValue)
        let upper = log2(self.maximumValue)
        var step = lower
        while step <= upper + 0.0001 {
            let tickValue = pow(2.0, step)
            let tickAngle = angle(for: tickValue)
            if abs(tickAngle) <= visible {
                let isPreset = self.presets.contains(where: { abs($0 - tickValue) < 0.02 })
                let length: CGFloat = isPreset ? 12.0 : 7.0
                context.setStrokeColor(UIColor(white: 1.0, alpha: isPreset ? 0.95 : 0.55).cgColor)
                context.setLineWidth(isPreset ? 1.5 : 1.0)
                context.move(to: point(tickAngle, radius - 4.0))
                context.addLine(to: point(tickAngle, radius - 4.0 - length))
                context.strokePath()
            }
            step += 0.1
        }

        // Preset labels (0.5, 1, 2, 4, 8, max) with focal lengths under the lens ones.
        let labelFont = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        let smallFont = UIFont.systemFont(ofSize: 9.0, weight: .medium)
        for preset in self.presets {
            let presetAngle = angle(for: preset)
            // The current value is labelled in yellow at the top instead.
            if abs(presetAngle) > visible || abs(presetAngle) < 0.09 {
                continue
            }
            let text = self.format(preset) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: labelFont, .foregroundColor: UIColor.white]
            let size = text.size(withAttributes: attributes)
            let position = point(presetAngle, radius - 32.0)
            text.draw(at: CGPoint(x: position.x - size.width / 2.0, y: position.y - size.height / 2.0), withAttributes: attributes)
            if let millimeters = self.focalLength(for: preset) {
                let mm = "\(millimeters)MM" as NSString
                let mmAttributes: [NSAttributedString.Key: Any] = [.font: smallFont, .foregroundColor: UIColor(white: 1.0, alpha: 0.5)]
                let mmSize = mm.size(withAttributes: mmAttributes)
                let mmPosition = point(presetAngle, radius - 48.0)
                mm.draw(at: CGPoint(x: mmPosition.x - mmSize.width / 2.0, y: mmPosition.y - mmSize.height / 2.0), withAttributes: mmAttributes)
            }
        }

        // Yellow marker and current value at the top.
        let yellow = UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1.0)
        context.setFillColor(yellow.cgColor)
        let top = CGPoint(x: center.x, y: center.y - radius)
        context.move(to: CGPoint(x: top.x - 4.0, y: top.y + 2.0))
        context.addLine(to: CGPoint(x: top.x + 4.0, y: top.y + 2.0))
        context.addLine(to: CGPoint(x: top.x, y: top.y + 9.0))
        context.closePath()
        context.fillPath()

        let valueText = (self.format(self.value) + "×") as NSString
        let valueAttributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15.0, weight: .semibold), .foregroundColor: yellow]
        let valueSize = valueText.size(withAttributes: valueAttributes)
        valueText.draw(at: CGPoint(x: top.x - valueSize.width / 2.0, y: top.y + 22.0), withAttributes: valueAttributes)
        if let millimeters = self.focalLength(for: self.value) {
            let mm = "\(millimeters)MM" as NSString
            let mmAttributes: [NSAttributedString.Key: Any] = [.font: smallFont, .foregroundColor: yellow]
            let mmSize = mm.size(withAttributes: mmAttributes)
            mm.draw(at: CGPoint(x: top.x - mmSize.width / 2.0, y: top.y + 22.0 + valueSize.height), withAttributes: mmAttributes)
        }
    }
}
