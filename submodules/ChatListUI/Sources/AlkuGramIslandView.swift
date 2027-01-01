import Foundation
import UIKit
import Display
import AppBundle
import TelegramUIPreferences

/// AlkuGram: what the Dynamic Island (or notch) decoration looks like. The raw values are stored in
/// `AlkuGramSettings.islandStyle`; 0 was "off" in old builds and is read as the picture, so `none` has its own.
public enum AlkuGramIslandStyle: Int {
    case anime = 1
    case black = 2
    case neon = 3
    case gradient = 4
    /// The user's own picture (`AlkuGramIslandPhoto`).
    case photo = 5
    case none = 6
}

/// Everything the decoration is drawn from, taken from the settings.
public struct AlkuGramIslandAppearance: Equatable {
    public var style: AlkuGramIslandStyle
    /// "AlkuGram" on the decoration itself, which only screenshots show.
    public var showsLabel: Bool
    /// "AlkuGram" in a strip below the cutout, which is seen live too.
    public var showsCaption: Bool
    /// RGB; nil picks a color that is readable on the decoration.
    public var textColor: UInt32?
    public var photoVersion: Int
    /// 1.0 fills the decoration; larger values zoom in.
    public var photoZoom: CGFloat
    /// The point of the picture (0 … 1 on both axes) kept at the center of the decoration.
    public var photoCenter: CGPoint

    public init(settings: AlkuGramSettings) {
        var style = AlkuGramIslandStyle(rawValue: settings.islandStyle) ?? .anime
        if style == .photo, settings.islandPhotoVersion == 0 {
            style = .anime
        }
        self.style = style
        self.showsLabel = settings.islandLabel
        self.showsCaption = settings.islandCaption
        self.textColor = settings.islandTextColor < 0 ? nil : UInt32(settings.islandTextColor & 0xffffff)
        self.photoVersion = settings.islandPhotoVersion
        self.photoZoom = CGFloat(settings.islandPhotoZoom) / 1000.0
        self.photoCenter = CGPoint(x: CGFloat(settings.islandPhotoX) / 1000.0, y: CGFloat(settings.islandPhotoY) / 1000.0)
    }
}

/// The user's own picture for the decoration: one file on this device, and the geometry of its crop.
public enum AlkuGramIslandPhoto {
    static let maxZoom: CGFloat = 5.0
    private static let maxSide: CGFloat = 1280.0

    private static var url: URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return directory.appendingPathComponent("alkugram-island-photo.jpg")
    }

    static func load() -> UIImage? {
        guard let data = try? Data(contentsOf: self.url) else {
            return nil
        }
        return UIImage(data: data)
    }

    /// Stores the picture upright and scaled down. Returns false when it could not be written.
    static func store(_ image: UIImage) -> Bool {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixelSize.width >= 1.0, pixelSize.height >= 1.0 else {
            return false
        }
        let factor = min(1.0, self.maxSide / max(pixelSize.width, pixelSize.height))
        let size = CGSize(width: max(1.0, floor(pixelSize.width * factor)), height: max(1.0, floor(pixelSize.height * factor)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(origin: CGPoint(), size: size))
            image.draw(in: CGRect(origin: CGPoint(), size: size))
        }
        guard let data = scaled.jpegData(compressionQuality: 0.9) else {
            return false
        }
        return (try? data.write(to: self.url, options: .atomic)) != nil
    }

    /// Where the whole picture goes in `bounds`: it always covers them, zoomed, with `center` as near their middle as
    /// the edges allow.
    static func imageFrame(imageSize: CGSize, in bounds: CGRect, zoom: CGFloat, center: CGPoint) -> CGRect {
        guard imageSize.width > 0.0, imageSize.height > 0.0 else {
            return bounds
        }
        let factor = max(bounds.width / imageSize.width, bounds.height / imageSize.height) * min(self.maxZoom, max(1.0, zoom))
        let size = CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
        let x = min(bounds.minX, max(bounds.maxX - size.width, bounds.midX - center.x * size.width))
        let y = min(bounds.minY, max(bounds.maxY - size.height, bounds.midY - center.y * size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// The point of the picture that is at the middle of `bounds` when the picture is at `imageFrame`.
    static func center(imageFrame: CGRect, in bounds: CGRect) -> CGPoint {
        guard imageFrame.width > 0.0, imageFrame.height > 0.0 else {
            return CGPoint(x: 0.5, y: 0.5)
        }
        return CGPoint(x: (bounds.midX - imageFrame.minX) / imageFrame.width, y: (bounds.midY - imageFrame.minY) / imageFrame.height)
    }

    /// How light the picture is under `rect` (0 black … 1 white), as the eye weighs colors.
    static func luminance(image: UIImage, imageFrame: CGRect, under rect: CGRect) -> CGFloat {
        let width = 16
        let height = 8
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let cgImage = image.cgImage, rect.width > 0.0, rect.height > 0.0 else {
                return false
            }
            context.interpolationQuality = .medium
            let scaleX = CGFloat(width) / rect.width
            let scaleY = CGFloat(height) / rect.height
            // Core Graphics counts from the bottom.
            context.draw(cgImage, in: CGRect(x: (imageFrame.minX - rect.minX) * scaleX, y: (rect.maxY - imageFrame.maxY) * scaleY, width: imageFrame.width * scaleX, height: imageFrame.height * scaleY))
            return true
        }
        guard drawn else {
            return 0.0
        }
        var total: CGFloat = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * CGFloat(pixels[index]) + 0.7152 * CGFloat(pixels[index + 1]) + 0.0722 * CGFloat(pixels[index + 2])
        }
        return total / CGFloat(width * height) / 255.0
    }
}

/// The decoration itself, drawn the same over the cutout (`AlkuGramIslandOverlay`) and in its settings.
public final class AlkuGramIslandView: UIView {
    /// The view's parts in its own coordinates.
    public struct Geometry: Equatable {
        public var designRect: CGRect
        /// The strip below the cutout, used while the caption is on.
        public var stripRect: CGRect
        public var isNotch: Bool
        /// 1.0 at the cutout's real size; the settings show it larger.
        public var scale: CGFloat

        public init(designRect: CGRect, stripRect: CGRect, isNotch: Bool, scale: CGFloat) {
            self.designRect = designRect
            self.stripRect = stripRect
            self.isNotch = isNotch
            self.scale = scale
        }
    }

    private let contentView = UIView()
    private let maskLayer = CAShapeLayer()
    private let imageView = UIImageView()
    private let gradientLayer = CAGradientLayer()
    private let ringGradientLayer = CAGradientLayer()
    private let ringMaskLayer = CAShapeLayer()
    private let label = OutlinedLabel()
    private let captionLabel = OutlinedLabel()

    private var currentAppearance: AlkuGramIslandAppearance?
    private var currentGeometry: Geometry?
    private var animeImage: UIImage?
    private var photo: (version: Int, image: UIImage)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false

        self.contentView.layer.mask = self.maskLayer
        self.addSubview(self.contentView)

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

    private func photoImage(version: Int) -> UIImage? {
        if let photo = self.photo, photo.version == version {
            return photo.image
        }
        guard let image = AlkuGramIslandPhoto.load() else {
            self.photo = nil
            return nil
        }
        self.photo = (version, image)
        return image
    }

    /// The picture's size, when the decoration shows the user's own.
    var photoSize: CGSize? {
        return self.currentAppearance?.style == .photo ? self.photo?.image.size : nil
    }

    /// The area the picture fills: the design, and the caption strip with it.
    var pictureBounds: CGRect {
        guard let geometry = self.currentGeometry else {
            return CGRect()
        }
        return self.currentAppearance?.showsCaption == true ? geometry.designRect.union(geometry.stripRect) : geometry.designRect
    }

    public func update(appearance: AlkuGramIslandAppearance, geometry: Geometry) {
        if self.currentAppearance == appearance && self.currentGeometry == geometry {
            return
        }
        let animationsAreCurrent = self.currentAppearance?.style == appearance.style && self.currentGeometry == geometry && self.currentAppearance?.showsCaption == appearance.showsCaption
        self.currentAppearance = appearance
        self.currentGeometry = geometry

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }

        let designRect = geometry.designRect
        let stripRect = geometry.stripRect
        let bounds = self.pictureBounds
        let scale = geometry.scale
        self.contentView.frame = CGRect(origin: CGPoint(), size: CGSize(width: bounds.maxX, height: bounds.maxY))

        let path = UIBezierPath()
        if geometry.isNotch {
            path.append(UIBezierPath(roundedRect: designRect, byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 12.0 * scale, height: 12.0 * scale)))
        } else {
            path.append(UIBezierPath(roundedRect: designRect, cornerRadius: designRect.height / 2.0))
        }
        if appearance.showsCaption {
            path.append(UIBezierPath(roundedRect: stripRect, cornerRadius: stripRect.height / 2.0))
        }
        self.maskLayer.path = path.cgPath

        self.isHidden = appearance.style == .none
        if appearance.style != .anime && appearance.style != .photo {
            self.imageView.isHidden = true
            self.imageView.image = nil
        }
        if appearance.style != .gradient {
            self.gradientLayer.isHidden = true
            self.gradientLayer.removeAllAnimations()
        }
        if appearance.style != .neon {
            self.ringGradientLayer.isHidden = true
            self.ringGradientLayer.removeAllAnimations()
        }

        var textColor: UIColor = .white
        var captionColor: UIColor?
        var strokeColor: UIColor?
        var glowColor: UIColor?

        switch appearance.style {
        case .none:
            break
        case .anime:
            // The eye band fills the island (both eyes around the label in screenshots); with the caption
            // strip it is stretched down so the eyes stay visible below the cutout too.
            self.contentView.backgroundColor = UIColor(rgb: 0x16101a)
            if self.animeImage == nil {
                self.animeImage = UIImage(bundleImageName: "AlkuGram/IslandAnime")
            }
            self.imageView.image = self.animeImage
            self.imageView.contentMode = .scaleAspectFill
            self.imageView.frame = bounds
            self.imageView.isHidden = false
            strokeColor = .black
            glowColor = .black
        case .photo:
            self.contentView.backgroundColor = .black
            if let image = self.photoImage(version: appearance.photoVersion) {
                let imageFrame = AlkuGramIslandPhoto.imageFrame(imageSize: image.size, in: bounds, zoom: appearance.photoZoom, center: appearance.photoCenter)
                self.imageView.image = image
                self.imageView.contentMode = .scaleToFill
                self.imageView.frame = imageFrame
                self.imageView.isHidden = false
                textColor = alkuGramReadableColor(luminance: AlkuGramIslandPhoto.luminance(image: image, imageFrame: imageFrame, under: designRect.insetBy(dx: designRect.width * 0.2, dy: designRect.height * 0.2)))
                captionColor = alkuGramReadableColor(luminance: AlkuGramIslandPhoto.luminance(image: image, imageFrame: imageFrame, under: stripRect))
            } else {
                self.imageView.isHidden = true
            }
        case .black:
            // Looks like the island itself grew a line of text.
            self.contentView.backgroundColor = .black
        case .neon:
            self.contentView.backgroundColor = .black
            self.ringGradientLayer.isHidden = false
            self.ringGradientLayer.frame = bounds
            self.ringGradientLayer.colors = [0x2a7bff, 0x9f5bff, 0x4fe0ff, 0x2a7bff].map { UIColor(rgb: $0).cgColor }
            self.ringMaskLayer.frame = CGRect(origin: CGPoint(), size: bounds.size)
            self.ringMaskLayer.lineWidth = 2.0 * scale
            let ringPath = UIBezierPath(cgPath: path.cgPath)
            ringPath.apply(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            self.ringMaskLayer.path = ringPath.cgPath
            if !animationsAreCurrent || self.ringGradientLayer.animation(forKey: "colors") == nil {
                let rotation = CABasicAnimation(keyPath: "colors")
                rotation.fromValue = [0x2a7bff, 0x9f5bff, 0x4fe0ff, 0x2a7bff].map { UIColor(rgb: $0).cgColor }
                rotation.toValue = [0x4fe0ff, 0x2a7bff, 0x9f5bff, 0x4fe0ff].map { UIColor(rgb: $0).cgColor }
                rotation.duration = 2.0
                rotation.autoreverses = true
                rotation.repeatCount = .infinity
                // Hidden under the island live (seen only on screenshots): a slow frame rate is enough and lets
                // the display drop its refresh rate.
                rotation.preferredFrameRateRange = CAFrameRateRange(minimum: 8.0, maximum: 15.0, preferred: 10.0)
                self.ringGradientLayer.add(rotation, forKey: "colors")
            }
            textColor = UIColor(rgb: 0x9fd4ff)
            glowColor = UIColor(rgb: 0x2a7bff)
        case .gradient:
            self.contentView.backgroundColor = .black
            self.gradientLayer.isHidden = false
            self.gradientLayer.frame = bounds
            self.gradientLayer.colors = [0x1f5bff, 0x7a4bff, 0x2ab6ff].map { UIColor(rgb: $0).cgColor }
            self.gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            self.gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            if !animationsAreCurrent || self.gradientLayer.animation(forKey: "locations") == nil {
                let shift = CABasicAnimation(keyPath: "locations")
                shift.fromValue = [-0.5, 0.25, 1.0]
                shift.toValue = [0.0, 0.75, 1.5]
                shift.duration = 3.0
                shift.autoreverses = true
                shift.repeatCount = .infinity
                shift.preferredFrameRateRange = CAFrameRateRange(minimum: 8.0, maximum: 15.0, preferred: 10.0)
                self.gradientLayer.add(shift, forKey: "locations")
            }
            glowColor = UIColor(white: 0.0, alpha: 0.6)
        }

        if let customColor = appearance.textColor {
            textColor = UIColor(rgb: customColor)
            captionColor = nil
            if appearance.style == .anime {
                strokeColor = textColor.alkuGramLuminance > 0.5 ? .black : .white
                glowColor = strokeColor
            }
        }

        let label: (OutlinedLabel, UIColor, UIFont) = (self.label, textColor, UIFont.systemFont(ofSize: min(15.0 * scale, designRect.height * 0.5), weight: .heavy))
        let caption: (OutlinedLabel, UIColor, UIFont) = (self.captionLabel, captionColor ?? textColor, UIFont.systemFont(ofSize: 10.5 * scale, weight: .heavy))
        for (view, color, font) in [label, caption] {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .kern: 0.6 * scale
            ]
            view.attributedText = NSAttributedString(string: "AlkuGram", attributes: attributes)
            // Keeps the letters readable on the bright parts of the picture.
            view.outlineColor = strokeColor
            // On the user's picture the letters stand on a soft shade of the opposite tone.
            let shadowColor = appearance.style == .photo ? (color.alkuGramLuminance > 0.5 ? UIColor.black : UIColor.white) : glowColor
            if let shadowColor {
                view.layer.shadowColor = shadowColor.cgColor
                view.layer.shadowOpacity = 1.0
                view.layer.shadowRadius = 3.0 * scale
                view.layer.shadowOffset = CGSize()
            } else {
                view.layer.shadowOpacity = 0.0
            }
        }
        self.label.frame = designRect
        self.label.isHidden = !appearance.showsLabel
        self.captionLabel.frame = stripRect.offsetBy(dx: 0.0, dy: -0.5 * scale)
        self.captionLabel.isHidden = !appearance.showsCaption
    }
}

/// Letters with an outline around them. The outline is drawn first and the letters over it: the system font's letters are
/// made of overlapping parts, and an outline drawn with the fill shows the seams between them.
private final class OutlinedLabel: UILabel {
    var outlineColor: UIColor? {
        didSet {
            if self.outlineColor != oldValue {
                self.setNeedsDisplay()
            }
        }
    }

    override func drawText(in rect: CGRect) {
        guard let outlineColor = self.outlineColor, let text = self.attributedText else {
            super.drawText(in: rect)
            return
        }
        let outline = NSMutableAttributedString(attributedString: text)
        outline.addAttributes([.strokeColor: outlineColor, .strokeWidth: 5.0], range: NSRange(location: 0, length: outline.length))
        let size = text.size()
        let origin = CGPoint(x: rect.midX - size.width / 2.0, y: rect.midY - size.height / 2.0)
        UIGraphicsGetCurrentContext()?.setLineJoin(.round)
        outline.draw(at: origin)
        text.draw(at: origin)
    }
}

/// White on dark and middling pictures, near-black on light ones.
private func alkuGramReadableColor(luminance: CGFloat) -> UIColor {
    return luminance > 0.62 ? UIColor(rgb: 0x111111) : .white
}

private extension UIColor {
    var alkuGramLuminance: CGFloat {
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        var alpha: CGFloat = 0.0
        guard self.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return 1.0
        }
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}
