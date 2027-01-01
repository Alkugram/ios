import Foundation
import UIKit
import AVFoundation
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ContextUI
import UndoUI
import GZip
import AnimatedStickerNode

// AlkuGram: a sticker or a custom emoji saved as a file, in the format the user picks.

public enum AlkuGramStickerFileFormat {
    case webp
    case png
    case tgs
    case json
    case webm
    case mp4

    public var title: String {
        switch self {
        case .webp: return "WEBP"
        case .png: return "PNG"
        case .tgs: return "TGS"
        case .json: return "JSON (Lottie)"
        case .webm: return "WEBM"
        case .mp4: return "MP4"
        }
    }

    fileprivate var fileExtension: String {
        switch self {
        case .webp: return "webp"
        case .png: return "png"
        case .tgs: return "tgs"
        case .json: return "json"
        case .webm: return "webm"
        case .mp4: return "mp4"
        }
    }
}

public func alkuGramStickerFileFormats(file: TelegramMediaFile) -> [AlkuGramStickerFileFormat] {
    if file.isAnimatedSticker || file.mimeType == "application/x-tgsticker" {
        return [.tgs, .json, .png, .mp4]
    } else if file.isVideoSticker || file.mimeType == "video/webm" {
        return [.webm, .mp4, .png]
    } else {
        return [.webp, .png]
    }
}

private func alkuGramStickerImage(frame: AnimatedStickerFrame) -> CGImage? {
    guard case .argb = frame.type, let provider = CGDataProvider(data: frame.data as CFData) else {
        return nil
    }
    let alphaInfo: CGImageAlphaInfo = frame.multiplyAlphaIsNeeded ? .first : .premultipliedFirst
    return CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frame.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: alphaInfo.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
}

/// The size an animated sticker is rendered at: its own proportions, 512 on the longer side, even numbers (H.264).
private func alkuGramStickerRenderSize(file: TelegramMediaFile) -> (width: Int, height: Int) {
    let dimensions = file.dimensions?.cgSize ?? CGSize(width: 512.0, height: 512.0)
    let fitted = (dimensions.width > 0.0 && dimensions.height > 0.0 ? dimensions : CGSize(width: 512.0, height: 512.0)).aspectFitted(CGSize(width: 512.0, height: 512.0))
    return (max(2, Int(fitted.width) / 2 * 2), max(2, Int(fitted.height) / 2 * 2))
}

private func alkuGramStickerFrameSource(queue: Queue, file: TelegramMediaFile, path: String, data: Data) -> AnimatedStickerFrameSource? {
    let size = alkuGramStickerRenderSize(file: file)
    if file.isVideoSticker || file.mimeType == "video/webm" {
        return makeVideoStickerDirectFrameSource(queue: queue, path: path, hintVP9: true, width: size.width, height: size.height, cachePathPrefix: nil, unpremultiplyAlpha: false)
    } else {
        return AnimatedStickerDirectFrameSource(queue: queue, data: data, width: size.width, height: size.height, cachePathPrefix: nil, fitzModifier: nil)
    }
}

/// One pass of the animation over white: MP4 has no transparency.
private func alkuGramWriteStickerVideo(source: AnimatedStickerFrameSource, size: (width: Int, height: Int), to url: URL) -> Bool {
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
        return false
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: size.width,
        AVVideoHeightKey: size.height
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size.width,
        kCVPixelBufferHeightKey as String: size.height,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ])
    writer.add(input)
    guard writer.startWriting() else {
        return false
    }
    writer.startSession(atSourceTime: .zero)

    let frameRate = Int32(max(1, source.frameRate))
    let bounds = CGRect(origin: CGPoint(), size: CGSize(width: size.width, height: size.height))
    var written: Int64 = 0
    // A sticker lasts a few seconds; the bound only stops a broken file from being read forever. A video source
    // returns nil at the end of its first pass, a Lottie one marks its last frame.
    while written < 1800 {
        guard let frame = source.takeFrame(draw: true) else {
            break
        }
        while !input.isReadyForMoreMediaData && writer.status == .writing {
            Thread.sleep(forTimeInterval: 0.005)
        }
        guard writer.status == .writing, let image = alkuGramStickerImage(frame: frame), let pool = adaptor.pixelBufferPool else {
            break
        }
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard let pixelBuffer else {
            break
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixelBuffer), width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(UIColor.white.cgColor)
            context.fill(bounds)
            context.draw(image, in: bounds)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        guard adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: written, timescale: frameRate)) else {
            break
        }
        written += 1
        if frame.isLastFrame {
            break
        }
    }
    guard written > 0, writer.status == .writing else {
        writer.cancelWriting()
        return false
    }
    writer.endSession(atSourceTime: CMTime(value: written, timescale: frameRate))
    input.markAsFinished()
    let semaphore = DispatchSemaphore(value: 0)
    writer.finishWriting {
        semaphore.signal()
    }
    semaphore.wait()
    return writer.status == .completed
}

private let alkuGramStickerSaveQueue = Queue(name: "AlkuGramStickerSave", qos: .userInitiated)

private func alkuGramConvertSticker(file: TelegramMediaFile, path: String, format: AlkuGramStickerFileFormat) -> Signal<URL?, NoError> {
    return Signal { subscriber in
        let result: URL? = {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else {
                return nil
            }
            let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("alkugram-stickers", isDirectory: true)
            // Only the file being shared is kept.
            let _ = try? FileManager.default.removeItem(at: directory)
            guard let _ = try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) else {
                return nil
            }
            let url = directory.appendingPathComponent("sticker-\(file.fileId.id).\(format.fileExtension)")

            var output: Data?
            switch format {
            case .webp, .tgs, .webm:
                output = data
            case .json:
                output = TGGUnzipData(data, 8 * 1024 * 1024) ?? data
            case .png:
                if case .webp? = alkuGramStickerFileFormats(file: file).first {
                    output = UIImage(data: data)?.pngData()
                } else if let source = alkuGramStickerFrameSource(queue: alkuGramStickerSaveQueue, file: file, path: path, data: data), let frame = source.takeFrame(draw: true) {
                    output = alkuGramStickerImage(frame: frame).flatMap { UIImage(cgImage: $0).pngData() }
                }
            case .mp4:
                guard let source = alkuGramStickerFrameSource(queue: alkuGramStickerSaveQueue, file: file, path: path, data: data) else {
                    return nil
                }
                return alkuGramWriteStickerVideo(source: source, size: alkuGramStickerRenderSize(file: file), to: url) ? url : nil
            }
            guard let output, let _ = try? output.write(to: url, options: .atomic) else {
                return nil
            }
            return url
        }()
        subscriber.putNext(result)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(alkuGramStickerSaveQueue)
}

/// Asks for a format, then opens the system share sheet with the file.
public func alkuGramSaveSticker(context: AccountContext, file: TelegramMediaFile) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let actionSheet = ActionSheetController(presentationData: presentationData)
    let save: (AlkuGramStickerFileFormat) -> Void = { format in
        let resource = EngineMediaResource(file.resource)
        let fetch = context.engine.resources.fetch(reference: stickerPackFileReference(file).resourceReference(file.resource), userLocation: .other, userContentType: .sticker, ranges: nil).startStrict()
        let _ = (context.engine.resources.data(resource: resource)
        |> filter { $0.isComplete }
        |> take(1)
        |> mapToSignal { data -> Signal<URL?, NoError> in
            return alkuGramConvertSticker(file: file, path: data.storagePath, format: format)
        }
        |> timeout(60.0, queue: Queue.mainQueue(), alternate: .single(nil))
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { url in
            fetch.dispose()
            guard let url else {
                context.sharedContext.presentGlobalController(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: alkuL("Не удалось сохранить стикер", "Couldn’t save the sticker", "无法保存贴纸", "تعذّر حفظ الملصق"), timeout: nil, customUndoText: nil), elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), nil)
                return
            }
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let window = context.sharedContext.mainWindow?.hostView.containerView {
                activity.popoverPresentationController?.sourceView = window
                activity.popoverPresentationController?.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.height - 1.0, width: 1.0, height: 1.0)
            }
            context.sharedContext.applicationBindings.presentNativeController(activity)
        })
    }
    actionSheet.setItemGroups([
        ActionSheetItemGroup(items: [ActionSheetTextItem(title: alkuL("В каком формате сохранить?", "Which format?", "选择保存格式", "بأي صيغة؟"))] + alkuGramStickerFileFormats(file: file).map { format in
            return ActionSheetButtonItem(title: format.title, color: .accent, action: { [weak actionSheet] in
                actionSheet?.dismissAnimated()
                save(format)
            })
        }),
        ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
            actionSheet?.dismissAnimated()
        })])
    ])
    context.sharedContext.presentGlobalController(actionSheet, nil)
}

/// The "Save as File" item of a sticker's or an emoji's menu.
public func alkuGramSaveStickerMenuItem(context: AccountContext, file: TelegramMediaFile) -> ContextMenuItem {
    return .action(ContextMenuActionItem(text: alkuL("Сохранить файлом", "Save as File", "另存为文件", "حفظ كملف"), icon: { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Download"), color: theme.actionSheet.primaryTextColor)
    }, action: { _, f in
        f(.default)
        alkuGramSaveSticker(context: context, file: file)
    }))
}
