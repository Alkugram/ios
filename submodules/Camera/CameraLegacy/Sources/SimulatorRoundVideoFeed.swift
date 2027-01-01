#if targetEnvironment(simulator)
import Foundation
import AVFoundation
import UIKit
import CoreImage
import SwiftSignalKit
import Camera

/// AlkuGram: the simulator has no cameras, so round videos there are recorded from two drawn ones and a tone. Their
/// frames take the same way through `CameraOutput` as real ones.
final class SimulatorRoundVideoFeed {
    private let queue = DispatchQueue(label: "SimulatorRoundVideoFeed", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    private weak var mainOutput: CameraOutput?
    private weak var additionalOutput: CameraOutput?
    private weak var mainPreview: UIView?
    private weak var additionalPreview: UIView?
    private let previewLayers = [CALayer(), CALayer()]
    private let ciContext: CIContext
    private var pools: [CVPixelBufferPool] = []
    private var index = 0
    private var soundSample: Int64 = 0
    private let start = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 1_000_000_000)

    init(mainOutput: CameraOutput, additionalOutput: CameraOutput, mainPreview: UIView?, additionalPreview: UIView?, ciContext: CIContext) {
        self.mainOutput = mainOutput
        self.additionalOutput = additionalOutput
        self.mainPreview = mainPreview
        self.additionalPreview = additionalPreview
        self.ciContext = ciContext
        self.timer = DispatchSource.makeTimerSource(queue: self.queue)
        mainOutput.hasAudio = true
        
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 640,
            kCVPixelBufferHeightKey as String: 480,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ] as CFDictionary, &pool)
        if let pool {
            self.pools = [pool]
        }
        
        Queue.mainQueue().async {
            for (layer, preview) in zip(self.previewLayers, [mainPreview, additionalPreview]) {
                layer.contentsGravity = .resizeAspectFill
                layer.zPosition = 1.0
                preview?.layer.addSublayer(layer)
            }
        }
        self.timer.schedule(deadline: .now(), repeating: 1.0 / 30.0, leeway: .milliseconds(1))
        self.timer.setEventHandler { [weak self] in
            self?.tick()
        }
        self.timer.resume()
    }
    
    deinit {
        self.timer.cancel()
        let layers = self.previewLayers
        Queue.mainQueue().async {
            for layer in layers {
                layer.removeFromSuperlayer()
            }
        }
    }
    
    private func tick() {
        let time = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 1_000_000_000)
        self.index += 1
        for front in [false, true] {
            guard let picture = self.picture(front: front) else {
                continue
            }
            Queue.mainQueue().async {
                let layer = self.previewLayers[front ? 1 : 0]
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.frame = layer.superlayer?.bounds ?? CGRect()
                layer.contents = picture
                CATransaction.commit()
            }
            let sampleTime = front ? time + CMTime(value: 3_000_000, timescale: 1_000_000_000) : time
            if let sampleBuffer = self.sampleBuffer(picture, front: front, time: sampleTime) {
                self.mainOutput?.processVideoRecording(sampleBuffer, fromAdditionalOutput: front)
            }
        }
        // As much sound as time has passed.
        let target = Int64((time - self.start).seconds * 48000.0)
        while self.soundSample + 1024 <= target {
            if let sampleBuffer = self.sound(from: self.soundSample) {
                self.mainOutput?.processVideoRecording(sampleBuffer, fromAdditionalOutput: false)
            }
            self.soundSample += 1024
        }
    }
    
    /// Upright, as the screen shows it: the front camera's is a mirror image already.
    private func picture(front: Bool) -> CGImage? {
        let size = CGSize(width: 480.0, height: 640.0)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.setFillColor((front ? UIColor(rgbValue: 0x2f6fd6) : UIColor(rgbValue: 0xc8643c)).cgColor)
        context.fill(CGRect(origin: CGPoint(), size: size))
        context.setFillColor((front ? UIColor(rgbValue: 0x1c4c9c) : UIColor(rgbValue: 0x8c3f22)).cgColor)
        for i in stride(from: 0, to: 16, by: 2) {
            context.fill(CGRect(x: 0.0, y: CGFloat(i) * 40.0, width: size.width, height: 40.0))
        }
        let phase = CGFloat(self.index % 60) / 60.0 * 2.0 * CGFloat.pi
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: CGRect(x: 240.0 + cos(phase) * 130.0 - 24.0, y: 320.0 + sin(phase) * 130.0 - 24.0, width: 48.0, height: 48.0))
        UIGraphicsPushContext(context)
        context.translateBy(x: 0.0, y: size.height)
        context.scaleBy(x: 1.0, y: -1.0)
        let text = (front ? "FRONT\n\(self.index)" : "BACK\n\(self.index)") as NSString
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        text.draw(in: CGRect(x: 0.0, y: 240.0, width: size.width, height: 200.0), withAttributes: [.font: UIFont.systemFont(ofSize: 64.0, weight: .bold), .foregroundColor: UIColor.white, .paragraphStyle: paragraph])
        UIGraphicsPopContext()
        return context.makeImage()
    }
    
    private func sampleBuffer(_ picture: CGImage, front: Bool, time: CMTime) -> CMSampleBuffer? {
        guard let pool = self.pools.first else {
            return nil
        }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
        guard let output else {
            return nil
        }
        // A camera's own picture lies on its side.
        let sideways = CIImage(cgImage: picture).oriented(front ? .leftMirrored : .left)
        self.ciContext.render(sideways, to: output, bounds: CGRect(x: 0.0, y: 0.0, width: 640.0, height: 480.0), colorSpace: CGColorSpaceCreateDeviceRGB())
        // As a camera marks its own.
        for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            CVBufferSetAttachment(output, key, value, .shouldPropagate)
        }
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: output, formatDescriptionOut: &format)
        guard let format else {
            return nil
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: output, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result)
        return result
    }
    
    private func sound(from sample: Int64) -> CMSampleBuffer? {
        var description = AudioStreamBasicDescription(mSampleRate: 48000.0, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 2048, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 2048, flags: 0, blockBufferOut: &block)
        guard let format, let block else {
            return nil
        }
        let samples = (0 ..< 1024).map { Int16(3000.0 * sin(Double(sample + Int64($0)) * 2.0 * Double.pi * 330.0 / 48000.0)) }
        samples.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                let _ = CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: 2048)
            }
        }
        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1024, presentationTimeStamp: self.start + CMTime(value: sample, timescale: 48000), packetDescriptions: nil, sampleBufferOut: &result)
        return result
    }
}

private extension UIColor {
    convenience init(rgbValue: UInt32) {
        self.init(red: CGFloat((rgbValue >> 16) & 0xff) / 255.0, green: CGFloat((rgbValue >> 8) & 0xff) / 255.0, blue: CGFloat(rgbValue & 0xff) / 255.0, alpha: 1.0)
    }
}
#endif
