import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import Photos
import Display
import UniformTypeIdentifiers
import DeviceAccess
import AccountContext
import LegacyComponents
import PresentationDataUtils
import TelegramUIPreferences

public enum FetchMediaDataState {
    case progress(Float)
    case data(EngineMediaResource.ResourceData)
}

public func fetchMediaData(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, forceVideo: Bool = false) -> Signal<(FetchMediaDataState, Bool), NoError> {
    var resource: TelegramMediaResource?
    var isImage = true
    var fileExtension: String?
    var userContentType: MediaResourceUserContentType = .other
    if let image = mediaReference.media as? TelegramMediaImage {
        userContentType = .image
        if let video = image.videoRepresentations.last, forceVideo {
            resource = video.resource
            isImage = false
        } else if let representation = largestImageRepresentation(image.representations) {
            resource = representation.resource
        }
    } else if let file = mediaReference.media as? TelegramMediaFile {
        userContentType = MediaResourceUserContentType(file: file)
        resource = file.resource
        if file.isVideo || file.mimeType.hasPrefix("video/") {
            isImage = false
        }
        let maybeExtension = ((file.fileName ?? "") as NSString).pathExtension
        if !maybeExtension.isEmpty {
            fileExtension = maybeExtension
        }
    } else if let webpage = mediaReference.media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        if let file = content.file {
            resource = file.resource
            if file.isVideo {
                isImage = false
            }
        } else if let image = content.image {
            if let representation = largestImageRepresentation(image.representations) {
                resource = representation.resource
            }
        }
    }
    if let customUserContentType {
        userContentType = customUserContentType
    }

    if let resource = resource {
        let engineResource = EngineMediaResource(resource)
        let fetchedData: Signal<FetchMediaDataState, NoError> = Signal { subscriber in
            let fetched = context.engine.resources.fetch(
                reference: mediaReference.resourceReference(resource),
                userLocation: userLocation,
                userContentType: userContentType
            ).start()
            let status = context.engine.resources.status(resource: engineResource).start(next: { status in
                switch status {
                    case .Local:
                        subscriber.putNext(.progress(1.0))
                    case .Remote:
                        subscriber.putNext(.progress(0.0))
                    case let .Fetching(_, progress):
                        subscriber.putNext(.progress(progress))
                    case let .Paused(progress):
                        subscriber.putNext(.progress(progress))
                }
            })
            let data = context.engine.resources.data(
                resource: engineResource,
                pathExtension: fileExtension,
                waitUntilFetchStatus: true
            ).start(next: { next in
                subscriber.putNext(.data(next))
            }, completed: {
                subscriber.putCompletion()
            })
            return ActionDisposable {
                fetched.dispose()
                status.dispose()
                data.dispose()
            }
        }
        return fetchedData
        |> map { data in
            return (data, isImage)
        }
    } else {
        return .complete()
    }
}

/// A save under way. Saving the same media once more joins it instead of starting over: a second tap while a video was
/// still on its way used to put a second copy into Photos. Main queue only.
private final class RunningSave {
    static var current: [String: RunningSave] = [:]

    let subscribers = Bag<(next: (Float) -> Void, completed: () -> Void)>()
    let disposable = MetaDisposable()
    var isStarted = false
    var progress: Float?
    /// Photos has been handed the file: too late to cancel.
    var isWriting = false
}

private func joiningRunningSave(key: String, save: @escaping (_ writing: @escaping () -> Void) -> Signal<Float, NoError>) -> Signal<Float, NoError> {
    return Signal { subscriber in
        let running: RunningSave
        if let current = RunningSave.current[key] {
            running = current
        } else {
            running = RunningSave()
            RunningSave.current[key] = running
        }
        let index = running.subscribers.add((next: { value in
            subscriber.putNext(value)
        }, completed: {
            subscriber.putCompletion()
        }))
        if running.isStarted {
            if let progress = running.progress {
                subscriber.putNext(progress)
            }
        } else {
            running.isStarted = true
            running.disposable.set((save({ [weak running] in
                running?.isWriting = true
            })
            |> deliverOnMainQueue).start(next: { [weak running] value in
                guard let running else {
                    return
                }
                running.progress = value
                for item in running.subscribers.copyItems() {
                    item.next(value)
                }
            }, completed: { [weak running] in
                guard let running else {
                    return
                }
                if RunningSave.current[key] === running {
                    RunningSave.current.removeValue(forKey: key)
                }
                for item in running.subscribers.copyItems() {
                    item.completed()
                }
            }))
        }
        return ActionDisposable {
            Queue.mainQueue().async {
                running.subscribers.remove(index)
                if running.subscribers.isEmpty && !running.isWriting && RunningSave.current[key] === running {
                    RunningSave.current.removeValue(forKey: key)
                    running.disposable.dispose()
                }
            }
        }
    }
    |> runOn(Queue.mainQueue())
}

/// Progress up to 0.99 while the media downloads and is written; 1.0 once it is in Photos. A signal that completes without
/// 1.0 saved nothing, and the user has been told why (no access to Photos, or Photos refused the file).
public func saveToCameraRoll(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType? = nil, mediaReference: AnyMediaReference, video: AnyMediaReference? = nil) -> Signal<Float, NoError> {
    guard let mediaId = mediaReference.media.id else {
        return performSaveToCameraRoll(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference, video: video, writing: {})
    }
    var key = "\(mediaId.namespace):\(mediaId.id)"
    if let videoId = video?.media.id {
        key += "+\(videoId.namespace):\(videoId.id)"
    }
    return joiningRunningSave(key: key, save: { writing in
        return performSaveToCameraRoll(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference, video: video, writing: writing)
    })
}

private func performSaveToCameraRoll(context: AccountContext, userLocation: MediaResourceUserLocation, customUserContentType: MediaResourceUserContentType?, mediaReference: AnyMediaReference, video: AnyMediaReference?, writing: @escaping () -> Void) -> Signal<Float, NoError> {
    // The status and the data of a file are separate signals, and "downloaded" may come after the data itself. Past the
    // complete data nothing more is wanted: a later value would replace the save it started, whose result would be lost.
    let untilComplete: (FetchMediaDataState) -> SignalTakeAction = { state in
        if case let .data(data) = state, data.isComplete {
            return SignalTakeAction(passthrough: true, complete: true)
        }
        return SignalTakeAction(passthrough: true, complete: false)
    }
    let mediaData: Signal<(FetchMediaDataState, Bool), NoError> = fetchMediaData(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: mediaReference)
    |> take(until: { state, _ in
        return untilComplete(state)
    })
    let videoData: Signal<FetchMediaDataState?, NoError>
    if let video {
        videoData = fetchMediaData(context: context, userLocation: userLocation, customUserContentType: customUserContentType, mediaReference: video)
        |> map { state, _ in
            return state
        }
        |> take(until: untilComplete)
        |> map(Optional.init)
    } else {
        videoData = .single(nil)
    }

    return combineLatest(
        queue: Queue.mainQueue(),
        mediaData,
        videoData
    )
    |> mapToSignal { stateAndIsImage, videoState -> Signal<Float, NoError> in
        let isImage = stateAndIsImage.1
        var livePhotoVideo: EngineMediaResource.ResourceData?
        var progressStart: Float = 0.0
        if let videoState {
            switch videoState {
            case let .progress(value):
                return .single(min(0.99, value * 0.95))
            case let .data(data):
                guard data.isComplete else {
                    return .complete()
                }
                livePhotoVideo = data
                progressStart = 0.95
            }
        }
        switch stateAndIsImage.0 {
        case let .progress(value):
            return .single(min(0.99, progressStart + (1.0 - progressStart) * value))
        case let .data(data):
            guard data.isComplete else {
                return .complete()
            }
            return writeToPhotos(context: context, data: data, isImage: isImage, livePhotoVideo: livePhotoVideo, writing: writing)
        }
    }
}

private func writeToPhotos(context: AccountContext, data mainData: EngineMediaResource.ResourceData, isImage: Bool, livePhotoVideo: EngineMediaResource.ResourceData?, writing: @escaping () -> Void) -> Signal<Float, NoError> {
    return Signal<Float, NoError> { subscriber in
        let isCancelled = Atomic<Bool>(value: false)

        let finish: (Error?, [String]) -> Void = { error, temporaryPaths in
            for path in temporaryPaths {
                let _ = try? FileManager.default.removeItem(atPath: path)
            }
            Queue.mainQueue().async {
                if let error {
                    Logger.shared.log("SaveToCameraRoll", "Photos refused the \(isImage ? "image" : "video"): \(error)")
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                    let text: String
                    if isImage {
                        text = alkuL("Не удалось сохранить фото: приложение «Фото» его не приняло.", "The photo wasn’t saved: Photos didn’t accept it.", "照片未保存：「照片」未接受该文件。", "لم تُحفظ الصورة: لم يقبلها تطبيق الصور.")
                    } else {
                        text = alkuL("Не удалось сохранить видео: приложение «Фото» его не приняло. Возможно, не хватает места или формат не поддерживается.", "The video wasn’t saved: Photos didn’t accept it. There may be no free space, or the format isn’t supported.", "视频未保存：「照片」未接受该文件。可能是空间不足或格式不受支持。", "لم يُحفظ الفيديو: لم يقبله تطبيق الصور. قد لا توجد مساحة كافية أو أن الصيغة غير مدعومة.")
                    }
                    context.sharedContext.presentGlobalController(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), nil)
                } else {
                    subscriber.putNext(1.0)
                }
                subscriber.putCompletion()
            }
        }
        let saveImage: () -> Void = {
            guard let imageData = try? Data(contentsOf: URL(fileURLWithPath: mainData.path)) else {
                finish(CocoaError(.fileReadUnknown), [])
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: imageData, options: nil)
            }, completionHandler: { success, error in
                finish(success ? nil : (error ?? CocoaError(.fileWriteUnknown)), [])
            })
        }

        DeviceAccess.authorizeAccess(to: .mediaLibrary(.save), presentationData: context.sharedContext.currentPresentationData.with { $0 }, present: { c, a in
            context.sharedContext.presentGlobalController(c, a)
        }, openSettings: context.sharedContext.applicationBindings.openSettings, { authorized in
            Queue.mainQueue().async {
                if isCancelled.with({ $0 }) {
                    return
                }
                if !authorized {
                    subscriber.putCompletion()
                    return
                }
                writing()

                let tempVideoPath = NSTemporaryDirectory() + "\(Int64.random(in: Int64.min ... Int64.max)).mp4"
                if isImage, let livePhotoVideo {
                    let id = UUID().uuidString
                    let outputVideoPath = NSTemporaryDirectory() + "\(id).mov"
                    guard let imageData = try? Data(contentsOf: URL(fileURLWithPath: mainData.path)), let jpegWithID = addAssetIdentifierToJPEG(imageData, assetIdentifier: id), let _ = try? FileManager.default.copyItem(atPath: livePhotoVideo.path, toPath: tempVideoPath) else {
                        saveImage()
                        return
                    }
                    addAssetIdentifierToVideo(inputURL: URL(fileURLWithPath: tempVideoPath), outputURL: URL(fileURLWithPath: outputVideoPath), assetIdentifier: id) { success in
                        guard success else {
                            // Without its video a live photo is still a photo.
                            let _ = try? FileManager.default.removeItem(atPath: tempVideoPath)
                            saveImage()
                            return
                        }
                        PHPhotoLibrary.shared().performChanges({
                            let request = PHAssetCreationRequest.forAsset()
                            request.addResource(with: .photo, data: jpegWithID, options: nil)
                            request.addResource(with: .pairedVideo, fileURL: URL(fileURLWithPath: outputVideoPath), options: nil)
                        }, completionHandler: { success, error in
                            finish(success ? nil : (error ?? CocoaError(.fileWriteUnknown)), [tempVideoPath, outputVideoPath])
                        })
                    }
                } else if isImage {
                    saveImage()
                } else {
                    // A long video is copied off the main thread.
                    Queue.concurrentDefaultQueue().async {
                        do {
                            try FileManager.default.copyItem(atPath: mainData.path, toPath: tempVideoPath)
                        } catch let error {
                            finish(error, [tempVideoPath])
                            return
                        }
                        PHPhotoLibrary.shared().performChanges({
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: URL(fileURLWithPath: tempVideoPath))
                        }, completionHandler: { success, error in
                            finish(success ? nil : (error ?? CocoaError(.fileWriteUnknown)), [tempVideoPath])
                        })
                    }
                }
            }
        })

        return ActionDisposable {
            let _ = isCancelled.swap(true)
        }
    }
}

public func copyToPasteboard(context: AccountContext, userLocation: MediaResourceUserLocation, mediaReference: AnyMediaReference) -> Signal<Void, NoError> {
    return fetchMediaData(context: context, userLocation: userLocation, mediaReference: mediaReference)
    |> mapToSignal { state, isImage -> Signal<Void, NoError> in
        if case let .data(data) = state, data.isComplete {
            return Signal<Void, NoError> { subscriber in
                let pasteboard = UIPasteboard.general

                if mediaReference.media is TelegramMediaImage {
                    if let fileData = try? Data(contentsOf: URL(fileURLWithPath: data.path), options: .mappedIfSafe) {
                        pasteboard.setData(fileData, forPasteboardType: UTType.jpeg.identifier)
                    }
                }
                subscriber.putNext(Void())
                subscriber.putCompletion()

                return EmptyDisposable
            }
        } else {
            return .complete()
        }
    }
    |> mapToSignal { _ -> Signal<Void, NoError> in return .complete() }
}

private func addAssetIdentifierToJPEG(_ imageData: Data, assetIdentifier: String) -> Data? {
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil), let uti = CGImageSourceGetType(source), let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        return nil
    }

    let mutableData = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(mutableData, uti, 1, nil) else {
        return nil
    }

    var metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]

    var maker = metadata[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any] ?? [:]
    maker["17"] = assetIdentifier
    metadata[kCGImagePropertyMakerAppleDictionary as String] = maker

    CGImageDestinationAddImage(destination, cgImage, metadata as CFDictionary)
    CGImageDestinationFinalize(destination)

    return mutableData as Data
}

private func addAssetIdentifierToVideo(inputURL: URL, outputURL: URL, assetIdentifier: String, completion: @escaping (Bool) -> Void) {
    let asset = AVAsset(url: inputURL)

    guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
        completion(false)
        return
    }

    let identifierItem = AVMutableMetadataItem()
    identifierItem.keySpace = .quickTimeMetadata
    identifierItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
    identifierItem.value = assetIdentifier as NSString

    let stillImageTimeItem = AVMutableMetadataItem()
    let keyStillImageTime = "com.apple.quicktime.still-image-time"
    let keySpaceQuickTimeMetadata = "mdta"
    stillImageTimeItem.key = keyStillImageTime as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.keySpace = AVMetadataKeySpace(rawValue: keySpaceQuickTimeMetadata)
    stillImageTimeItem.value = 0 as (NSCopying & NSObjectProtocol)?
    stillImageTimeItem.dataType = "com.apple.metadata.datatype.int8"

    exportSession.outputURL = outputURL
    exportSession.outputFileType = .mov
    exportSession.metadata = [identifierItem, stillImageTimeItem]
    exportSession.shouldOptimizeForNetworkUse = true

    exportSession.exportAsynchronously {
        completion(exportSession.status == .completed)
    }
}
