import Foundation
import Camera
import UIKit
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Metal
import Display
import TelegramCore

/// AlkuGram: decorations baked into round videos (Telegram 13.0 has the same idea in CameraNeo, switched off):
/// a sticker in the bottom-left corner and an "ALKUGRAM" arc in the bottom-right one, over a blurred backdrop.
/// They sit outside the circle, so they only show when the video is saved or shared as a file.
enum AlkuGramRoundVideoDecoration {
    static let isEnabled = true

    static let sticker: CIImage? = {
        guard let path = Bundle.main.path(forResource: "AlkuGramRoundVideoSticker", ofType: "png"), let image = UIImage(contentsOfFile: path) else {
            return nil
        }
        return CIImage(image: image)
    }()

    static let corner: CIImage? = {
        guard let path = Bundle.main.path(forResource: "AlkuGramRoundVideoCorner", ofType: "png"), let image = UIImage(contentsOfFile: path) else {
            return nil
        }
        return CIImage(image: image)
    }()

    /// `image` scaled to `width` and moved so its bottom-left corner is at `origin` (Core Image coordinates).
    static func placed(_ image: CIImage, width: CGFloat, origin: CGPoint) -> CIImage {
        let scale = width / max(1.0, image.extent.width)
        return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).transformed(by: CGAffineTransform(translationX: origin.x - image.extent.minX * scale, y: origin.y - image.extent.minY * scale))
    }
}

/// How a camera's frame turns upright; the front camera's is mirrored too.
func cameraRoundVideoSourceOrientation(captureOrientation: AVCaptureVideoOrientation, front: Bool) -> CGImagePropertyOrientation {
    switch captureOrientation {
    case .portrait:
        return front ? .leftMirrored : .right
    case .landscapeLeft:
        return front ? .upMirrored : .down
    case .landscapeRight:
        return front ? .downMirrored : .up
    case .portraitUpsideDown:
        return front ? .rightMirrored : .left
    @unknown default:
        return front ? .leftMirrored : .right
    }
}

final class CameraRoundLegacyVideoFilter {
    private let ciContext: CIContext
    /// AlkuGram: nothing is drawn over the picture outside the circle, for a message whose shape reaches there.
    var fillsSquare = false
    private let colorSpace: CGColorSpace
    private let simple: Bool
    
    private var resizeFilter: CIFilter?
    private var overlayFilter: CIFilter?
    private var compositeFilter: CIFilter?
    private var borderFilter: CIFilter?
    private var alkuGramCircleMask: CIImage?
    
    private var outputColorSpace: CGColorSpace?
    private var outputPixelBufferPool: CVPixelBufferPool?
    private(set) var outputFormatDescription: CMFormatDescription?
    private(set) var inputFormatDescription: CMFormatDescription?
    
    private(set) var isPrepared = false
    
    init(ciContext: CIContext, colorSpace: CGColorSpace, simple: Bool) {
        self.ciContext = ciContext
        self.colorSpace = colorSpace
        self.simple = simple
    }
    
    func prepare(with formatDescription: CMFormatDescription, outputRetainedBufferCountHint: Int) {
        self.reset()
        
        (self.outputPixelBufferPool, self.outputColorSpace, self.outputFormatDescription) = allocateOutputBufferPool(with: formatDescription, outputRetainedBufferCountHint: outputRetainedBufferCountHint)
        if self.outputPixelBufferPool == nil {
            return
        }
        self.inputFormatDescription = formatDescription
        
        let circleImage = generateImage(videoMessageDimensions.cgSize, opaque: false, scale: 1.0, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            context.setFillColor(UIColor.white.cgColor)
            context.fill(bounds)
            context.setBlendMode(.clear)
            context.fillEllipse(in: bounds.insetBy(dx: -2.0, dy: -2.0))
        })!
                
        self.resizeFilter = CIFilter(name: "CILanczosScaleTransform")
        self.overlayFilter = CIFilter(name: "CIColorMatrix")
        self.compositeFilter = CIFilter(name: "CISourceOverCompositing")
        
        self.borderFilter = CIFilter(name: "CISourceOverCompositing")
        self.borderFilter?.setValue(CIImage(image: circleImage), forKey: kCIInputImageKey)
        
        let circleMaskImage = generateImage(videoMessageDimensions.cgSize, opaque: false, scale: 1.0, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.setFillColor(UIColor.black.cgColor)
            context.fill(bounds)
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: bounds.insetBy(dx: -2.0, dy: -2.0))
        })
        self.alkuGramCircleMask = circleMaskImage.flatMap { CIImage(image: $0) }
        
        self.isPrepared = true
    }
    
    func reset() {
        self.resizeFilter = nil
        self.overlayFilter = nil
        self.compositeFilter = nil
        self.borderFilter = nil
        self.outputColorSpace = nil
        self.outputPixelBufferPool = nil
        self.outputFormatDescription = nil
        self.inputFormatDescription = nil
        self.isPrepared = false
        self.lastMainSourceImage = nil
        self.lastAdditionalSourceImage = nil
    }
    
    private var lastMainSourceImage: CIImage?
    private var lastAdditionalSourceImage: CIImage?
    
    func render(pixelBuffer: CVPixelBuffer, additional: Bool, captureOrientation: AVCaptureVideoOrientation, transitionFactor: CGFloat) -> CVPixelBuffer? {
        guard let resizeFilter = self.resizeFilter, let overlayFilter = self.overlayFilter, let compositeFilter = self.compositeFilter, let borderFilter = self.borderFilter, self.isPrepared else {
            return nil
        }
        
        var sourceImage = CIImage(cvImageBuffer: pixelBuffer, options: [.colorSpace: self.colorSpace])
        let sourceOrientation = cameraRoundVideoSourceOrientation(captureOrientation: captureOrientation, front: additional)
        let sourceIsLandscape = captureOrientation == .landscapeLeft || captureOrientation == .landscapeRight
        sourceImage = sourceImage.oriented(sourceOrientation)
        let scale = CGFloat(videoMessageDimensions.width) / min(sourceImage.extent.width, sourceImage.extent.height)
        
        if !self.simple {
            resizeFilter.setValue(sourceImage, forKey: kCIInputImageKey)
            resizeFilter.setValue(scale, forKey: kCIInputScaleKey)
            
            if let resizedImage = resizeFilter.outputImage {
                sourceImage = resizedImage
            } else {
                sourceImage = sourceImage.transformed(by: CGAffineTransformMakeScale(scale, scale), highQualityDownsample: true)
            }
        } else {
            sourceImage = sourceImage.transformed(by: CGAffineTransformMakeScale(scale, scale), highQualityDownsample: true)
        }
        
        if sourceIsLandscape {
            sourceImage = sourceImage.transformed(by: CGAffineTransformMakeTranslation(-(sourceImage.extent.width - sourceImage.extent.height) / 2.0, 0.0))
            sourceImage = sourceImage.cropped(to: CGRect(x: 0.0, y: 0.0, width: sourceImage.extent.height, height: sourceImage.extent.height))
        } else {
            sourceImage = sourceImage.transformed(by: CGAffineTransformMakeTranslation(0.0, -(sourceImage.extent.height - sourceImage.extent.width) / 2.0))
            sourceImage = sourceImage.cropped(to: CGRect(x: 0.0, y: 0.0, width: sourceImage.extent.width, height: sourceImage.extent.width))
        }
        
        if additional {
            self.lastAdditionalSourceImage = sourceImage
        } else {
            self.lastMainSourceImage = sourceImage
        }
        
        var effectiveSourceImage: CIImage
        if transitionFactor == 0.0 {
            effectiveSourceImage = !additional ? sourceImage : (self.lastMainSourceImage ?? sourceImage)
        } else if transitionFactor == 1.0 {
            effectiveSourceImage = additional ? sourceImage : (self.lastAdditionalSourceImage ?? sourceImage)
        } else {
            if let mainSourceImage = self.lastMainSourceImage, let additionalSourceImage = self.lastAdditionalSourceImage {
                let overlayRgba: [CGFloat] = [0, 0, 0, transitionFactor]
                let alphaVector: CIVector = CIVector(values: overlayRgba, count: 4)
                overlayFilter.setValue(additionalSourceImage, forKey: kCIInputImageKey)
                overlayFilter.setValue(alphaVector, forKey: "inputAVector")
                
                compositeFilter.setValue(mainSourceImage, forKey: kCIInputBackgroundImageKey)
                compositeFilter.setValue(overlayFilter.outputImage, forKey: kCIInputImageKey)
                effectiveSourceImage = compositeFilter.outputImage ?? sourceImage
            } else {
                effectiveSourceImage = sourceImage
            }
        }
        
        var finalImage: CIImage?
        if self.fillsSquare {
            finalImage = effectiveSourceImage
        } else if AlkuGramRoundVideoDecoration.isEnabled, let circleMask = self.alkuGramCircleMask {
            // Outside the circle: the blurred, darkened video instead of white; then the two corner pieces.
            let side = CGFloat(videoMessageDimensions.width)
            let backdrop = effectiveSourceImage.clampedToExtent()
                .applyingGaussianBlur(sigma: 18.0)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12, kCIInputSaturationKey: 1.1])
                .cropped(to: effectiveSourceImage.extent)
            var image = effectiveSourceImage.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: backdrop,
                kCIInputMaskImageKey: circleMask
            ])
            if let sticker = AlkuGramRoundVideoDecoration.sticker {
                image = AlkuGramRoundVideoDecoration.placed(sticker, width: side * 68.0 / 480.0, origin: CGPoint(x: 0.0, y: 0.0)).composited(over: image)
            }
            if let corner = AlkuGramRoundVideoDecoration.corner {
                let width = side * 100.0 / 480.0
                image = AlkuGramRoundVideoDecoration.placed(corner, width: width, origin: CGPoint(x: side - width, y: 0.0)).composited(over: image)
            }
            finalImage = image.cropped(to: CGRect(origin: .zero, size: videoMessageDimensions.cgSize))
        } else {
            borderFilter.setValue(effectiveSourceImage, forKey: kCIInputBackgroundImageKey)
            finalImage = borderFilter.outputImage
        }
        guard let finalImage else {
            return nil
        }
                
        var pbuf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, outputPixelBufferPool!, &pbuf)
        guard let outputPixelBuffer = pbuf else {
            return nil
        }
        
        self.ciContext.render(finalImage, to: outputPixelBuffer, bounds: CGRect(origin: .zero, size: videoMessageDimensions.cgSize), colorSpace: outputColorSpace)
        
        return outputPixelBuffer
    }
}
