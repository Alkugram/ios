import Foundation
import UIKit
import CoreImage

/// AlkuGram: the edits a plugin can ask for in a photo hook (`AlkuGram.onOutgoingPhoto`, `on_send_photo_hook`), done
/// natively. Lengths and positions are fractions of the photo (0…1), so one plugin works on every size; angles are in
/// degrees, clockwise. An edit that is unknown or lacks a value is an error: the plugin's author has to see it.
enum AlkuGramPhotoEdits {
    struct EditError: Error {
        var text: String
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private static let maxSide: CGFloat = 5120.0

    // MARK: - Data

    static func image(base64: String) -> UIImage? {
        var string = base64[...]
        if string.hasPrefix("data:"), let comma = string.firstIndex(of: ",") {
            string = string[string.index(after: comma)...]
        }
        guard let data = Data(base64Encoded: String(string), options: .ignoreUnknownCharacters) else {
            return nil
        }
        return self.image(data: data)
    }

    /// Upright, one pixel per point.
    static func image(data: Data) -> UIImage? {
        guard let image = UIImage(data: data), image.size.width >= 1.0, image.size.height >= 1.0 else {
            return nil
        }
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let size = self.fitted(pixelSize, maxSide: self.maxSide)
        if image.imageOrientation == .up, image.scale == 1.0, size == pixelSize {
            return image
        }
        return self.render(size: size, opaque: self.isOpaque(image)) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func jpeg(_ image: UIImage, maxSide: CGFloat?, quality: CGFloat) -> Data? {
        var image = image
        if let maxSide {
            image = self.resized(image, maxSide: maxSide)
        }
        return image.jpegData(compressionQuality: min(1.0, max(0.1, quality)))
    }

    static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = self.fitted(image.size, maxSide: max(16.0, maxSide))
        if size == image.size {
            return image
        }
        return self.render(size: size, opaque: self.isOpaque(image)) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - Edits

    static func apply(_ edits: [[String: Any]], to image: UIImage) throws -> UIImage {
        var image = image
        for edit in edits {
            image = try self.apply(edit, to: image)
        }
        return image
    }

    private static func apply(_ edit: [String: Any], to image: UIImage) throws -> UIImage {
        guard let op = edit["op"] as? String else {
            throw EditError(text: "an edit has no \"op\"")
        }
        let size = image.size
        switch op {
        case "resize":
            return self.resized(image, maxSide: try self.required("maxSide", in: edit, op: op))
        case "rotate":
            let degrees = try self.required("degrees", in: edit, op: op)
            let turns = ((Int((degrees / 90.0).rounded()) % 4) + 4) % 4
            guard abs(degrees - (degrees / 90.0).rounded() * 90.0) < 0.01 else {
                throw EditError(text: "rotate: degrees must be 90, 180 or 270")
            }
            if turns == 0 {
                return image
            }
            let target = turns == 2 ? size : CGSize(width: size.height, height: size.width)
            return self.render(size: target, opaque: self.isOpaque(image)) { context in
                context.translateBy(x: target.width / 2.0, y: target.height / 2.0)
                context.rotate(by: CGFloat(turns) * .pi / 2.0)
                image.draw(in: CGRect(x: -size.width / 2.0, y: -size.height / 2.0, width: size.width, height: size.height))
            }
        case "flip":
            let axis = edit["axis"] as? String ?? "horizontal"
            guard axis == "horizontal" || axis == "vertical" else {
                throw EditError(text: "flip: axis must be \"horizontal\" or \"vertical\"")
            }
            return self.render(size: size, opaque: self.isOpaque(image)) { context in
                if axis == "horizontal" {
                    context.translateBy(x: size.width, y: 0.0)
                    context.scaleBy(x: -1.0, y: 1.0)
                } else {
                    context.translateBy(x: 0.0, y: size.height)
                    context.scaleBy(x: 1.0, y: -1.0)
                }
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        case "crop":
            guard let rect = try self.rect(in: edit, op: op, size: size) else {
                throw EditError(text: "crop: x, y, width and height are needed")
            }
            return self.render(size: rect.size, opaque: self.isOpaque(image)) { _ in
                image.draw(in: CGRect(x: -rect.minX, y: -rect.minY, width: size.width, height: size.height))
            }
        case "filter":
            return try self.filtered(image, edit: edit)
        case "adjust":
            guard let input = CIImage(image: image), let filter = CIFilter(name: "CIColorControls") else {
                throw EditError(text: "adjust: the photo can't be read")
            }
            filter.setValue(input, forKey: kCIInputImageKey)
            filter.setValue(min(1.0, max(-1.0, self.number("brightness", in: edit) ?? 0.0)), forKey: kCIInputBrightnessKey)
            filter.setValue(min(4.0, max(0.0, self.number("contrast", in: edit) ?? 1.0)), forKey: kCIInputContrastKey)
            filter.setValue(min(3.0, max(0.0, self.number("saturation", in: edit) ?? 1.0)), forKey: kCIInputSaturationKey)
            return try self.output(filter.outputImage, over: input, rect: nil, op: op)
        case "text":
            return try self.text(on: image, edit: edit)
        case "image":
            guard let base64 = edit["image"] as? String, let overlay = self.image(base64: base64) else {
                throw EditError(text: "image: \"image\" must be a picture in base64")
            }
            let width = max(1.0, min(4.0, self.number("width", in: edit) ?? 0.25) * size.width)
            let overlaySize = CGSize(width: width, height: width * overlay.size.height / overlay.size.width)
            return self.render(size: size, opaque: self.isOpaque(image)) { context in
                image.draw(in: CGRect(origin: .zero, size: size))
                context.translateBy(x: (self.number("x", in: edit) ?? 0.5) * size.width, y: (self.number("y", in: edit) ?? 0.5) * size.height)
                context.rotate(by: (self.number("angle", in: edit) ?? 0.0) * .pi / 180.0)
                overlay.draw(in: CGRect(x: -overlaySize.width / 2.0, y: -overlaySize.height / 2.0, width: overlaySize.width, height: overlaySize.height), blendMode: .normal, alpha: self.opacity(in: edit))
            }
        default:
            throw EditError(text: "unknown edit \"\(op)\"")
        }
    }

    private static let photoEffects: [String: String] = [
        "mono": "CIPhotoEffectMono",
        "noir": "CIPhotoEffectNoir",
        "tonal": "CIPhotoEffectTonal",
        "fade": "CIPhotoEffectFade",
        "chrome": "CIPhotoEffectChrome",
        "instant": "CIPhotoEffectInstant",
        "process": "CIPhotoEffectProcess",
        "transfer": "CIPhotoEffectTransfer",
        "invert": "CIColorInvert"
    ]

    /// With x, y, width and height only that part of the photo is filtered (to blur a face or a number).
    private static func filtered(_ image: UIImage, edit: [String: Any]) throws -> UIImage {
        guard let name = edit["name"] as? String else {
            throw EditError(text: "filter: \"name\" is needed")
        }
        guard let input = CIImage(image: image) else {
            throw EditError(text: "filter: the photo can't be read")
        }
        let amount = min(1.0, max(0.0, self.number("amount", in: edit) ?? 0.5))
        let side = min(image.size.width, image.size.height)
        let filter: CIFilter?
        if let effect = self.photoEffects[name] {
            filter = CIFilter(name: effect)
            filter?.setValue(input, forKey: kCIInputImageKey)
        } else if name == "sepia" {
            filter = CIFilter(name: "CISepiaTone")
            filter?.setValue(input, forKey: kCIInputImageKey)
            filter?.setValue(amount, forKey: kCIInputIntensityKey)
        } else if name == "blur" {
            filter = CIFilter(name: "CIGaussianBlur")
            filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(max(1.0, amount * side * 0.08), forKey: kCIInputRadiusKey)
        } else if name == "pixelate" {
            filter = CIFilter(name: "CIPixellate")
            filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
            filter?.setValue(max(2.0, (amount * side * 0.1).rounded()), forKey: kCIInputScaleKey)
            filter?.setValue(CIVector(x: 0.0, y: 0.0), forKey: kCIInputCenterKey)
        } else {
            throw EditError(text: "unknown filter \"\(name)\"")
        }
        return try self.output(filter?.outputImage, over: input, rect: try self.rect(in: edit, op: "filter", size: image.size), op: "filter")
    }

    private static func output(_ output: CIImage?, over input: CIImage, rect: CGRect?, op: String) throws -> UIImage {
        guard var result = output?.cropped(to: input.extent) else {
            throw EditError(text: "\(op): failed")
        }
        if let rect {
            // Core Image counts from the bottom.
            let flipped = CGRect(x: rect.minX, y: input.extent.height - rect.maxY, width: rect.width, height: rect.height)
            result = result.cropped(to: flipped).composited(over: input)
        }
        guard let image = self.ciContext.createCGImage(result, from: input.extent) else {
            throw EditError(text: "\(op): failed")
        }
        return UIImage(cgImage: image, scale: 1.0, orientation: .up)
    }

    private static func text(on image: UIImage, edit: [String: Any]) throws -> UIImage {
        guard let text = edit["text"] as? String, !text.isEmpty else {
            throw EditError(text: "text: \"text\" is needed")
        }
        let size = image.size
        let fontSize = max(4.0, min(1.0, self.number("size", in: edit) ?? 0.05) * min(size.width, size.height))
        let alignment = edit["align"] as? String ?? "center"
        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case "left":
            paragraph.alignment = .left
        case "right":
            paragraph.alignment = .right
        case "center":
            paragraph.alignment = .center
        default:
            throw EditError(text: "text: align must be \"left\", \"center\" or \"right\"")
        }
        let isBold = edit["bold"] as? Bool ?? true
        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: isBold ? .semibold : .regular),
            .foregroundColor: try self.color(edit["color"], default: .white),
            .paragraphStyle: paragraph
        ]
        if edit["shadow"] as? Bool ?? true {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(white: 0.0, alpha: 0.5)
            shadow.shadowBlurRadius = fontSize * 0.2
            shadow.shadowOffset = .zero
            attributes[.shadow] = shadow
        }
        let string = NSAttributedString(string: text, attributes: attributes)
        let bounds = string.boundingRect(with: CGSize(width: size.width * 0.94, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let textSize = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        let originX: CGFloat
        switch alignment {
        case "left":
            originX = 0.0
        case "right":
            originX = -textSize.width
        default:
            originX = -textSize.width / 2.0
        }
        let background = try edit["background"].map { try self.color($0, default: .black) }
        return self.render(size: size, opaque: self.isOpaque(image)) { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            context.setAlpha(self.opacity(in: edit))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.translateBy(x: (self.number("x", in: edit) ?? 0.5) * size.width, y: (self.number("y", in: edit) ?? 0.9) * size.height)
            context.rotate(by: (self.number("angle", in: edit) ?? 0.0) * .pi / 180.0)
            let rect = CGRect(x: originX, y: -textSize.height / 2.0, width: textSize.width, height: textSize.height)
            if let background {
                background.setFill()
                UIBezierPath(roundedRect: rect.insetBy(dx: -fontSize * 0.4, dy: -fontSize * 0.2), cornerRadius: fontSize * 0.4).fill()
            }
            string.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            context.endTransparencyLayer()
        }
    }

    // MARK: - Values

    private static func number(_ key: String, in edit: [String: Any]) -> CGFloat? {
        guard let number = edit[key] as? NSNumber, number.doubleValue.isFinite else {
            return nil
        }
        return CGFloat(number.doubleValue)
    }

    private static func required(_ key: String, in edit: [String: Any], op: String) throws -> CGFloat {
        guard let value = self.number(key, in: edit) else {
            throw EditError(text: "\(op): \"\(key)\" is needed")
        }
        return value
    }

    private static func opacity(in edit: [String: Any]) -> CGFloat {
        return min(1.0, max(0.0, self.number("opacity", in: edit) ?? 1.0))
    }

    /// Whole pixels inside the photo; nil when none of the four values is given.
    private static func rect(in edit: [String: Any], op: String, size: CGSize) throws -> CGRect? {
        let keys = ["x", "y", "width", "height"]
        let values = keys.compactMap { self.number($0, in: edit) }
        if values.isEmpty {
            return nil
        }
        guard values.count == keys.count else {
            throw EditError(text: "\(op): x, y, width and height go together")
        }
        let rect = CGRect(x: values[0] * size.width, y: values[1] * size.height, width: values[2] * size.width, height: values[3] * size.height)
            .integral.intersection(CGRect(origin: .zero, size: size))
        guard !rect.isNull, rect.width >= 1.0, rect.height >= 1.0 else {
            throw EditError(text: "\(op): the area is outside the photo")
        }
        return rect
    }

    /// `#rgb`, `#rrggbb` or `#rrggbbaa`.
    private static func color(_ value: Any?, default defaultColor: UIColor) throws -> UIColor {
        guard let value else {
            return defaultColor
        }
        var hex = (value as? String ?? "").trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") {
            hex.removeFirst()
        }
        if hex.count == 3 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }
        if hex.count == 6 {
            hex += "ff"
        }
        guard hex.count == 8, hex.allSatisfy(\.isHexDigit), let number = UInt32(hex, radix: 16) else {
            throw EditError(text: "a color must look like #ff8800")
        }
        return UIColor(
            red: CGFloat((number >> 24) & 0xff) / 255.0,
            green: CGFloat((number >> 16) & 0xff) / 255.0,
            blue: CGFloat((number >> 8) & 0xff) / 255.0,
            alpha: CGFloat(number & 0xff) / 255.0
        )
    }

    private static func fitted(_ size: CGSize, maxSide: CGFloat) -> CGSize {
        let side = max(size.width, size.height)
        if side <= maxSide {
            return size
        }
        let scale = maxSide / side
        return CGSize(width: max(1.0, (size.width * scale).rounded()), height: max(1.0, (size.height * scale).rounded()))
    }

    private static func isOpaque(_ image: UIImage) -> Bool {
        switch image.cgImage?.alphaInfo {
        case .some(.none), .noneSkipFirst, .noneSkipLast:
            return true
        default:
            return false
        }
    }

    private static func render(size: CGSize, opaque: Bool, _ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = opaque
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(context.cgContext)
        }
    }
}
