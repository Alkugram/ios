import Foundation
import TelegramCore
import Postbox
import MediaResources
import PassportUI
import OpenInExternalAppUI
import MusicAlbumArtResources
import LocalMediaResources
import LocationResources
import ChatInterfaceState
import WallpaperResources
import AppBundle
import SwiftSignalKit
import ICloudResources
import FetchVideoMediaResource
import FetchAudioMediaResource
import Display
import UIKit
import RangeSet

private func videoPipelineSettings(transaction: Transaction) -> (useModernPipeline: Bool, useStreamingStoryVideoWriter: Bool, useStreamingChatVideoWriter: Bool) {
    let appConfig = currentAppConfiguration(transaction: transaction)
    var useModernPipeline = true
    var useStreamingStoryVideoWriter = true
    var useStreamingChatVideoWriter = true
    if let data = appConfig.data {
        if let _ = data["ios_killswitch_disable_modern_video_pipeline"] {
            useModernPipeline = false
        }
        if let _ = data["ios_killswitch_disable_story_streaming_video_writer"] {
            useStreamingStoryVideoWriter = false
        }
        if let _ = data["ios_killswitch_disable_chat_streaming_video_writer"] {
            useStreamingChatVideoWriter = false
        }
    }
    return (useModernPipeline, useStreamingStoryVideoWriter, useStreamingChatVideoWriter)
}

public func makeTelegramAccountAuxiliaryMethods(uploadInBackground: ((Postbox, MediaResource) -> Signal<String?, NoError>)?) -> AccountAuxiliaryMethods {
    alkuGramRegisterStreamAudioResource()
    return AccountAuxiliaryMethods(fetchResource: { postbox, resource, ranges, _ in
        if let resource = resource as? AlkuGramStreamAudioResource {
            return fetchAlkuGramStreamAudioResource(resource: resource, ranges: ranges)
        } else if let resource = resource as? VideoLibraryMediaResource {
            return postbox.transaction { transaction -> (useModernPipeline: Bool, useStreamingStoryVideoWriter: Bool, useStreamingChatVideoWriter: Bool) in
                return videoPipelineSettings(transaction: transaction)
            }
            |> castError(MediaResourceDataFetchError.self)
            |> mapToSignal { settings -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> in
                return fetchVideoLibraryMediaResource(postbox: postbox, resource: resource, alwaysUseModernPipeline: settings.useModernPipeline, useStreamingStoryVideoWriter: settings.useStreamingStoryVideoWriter, useStreamingChatVideoWriter: settings.useStreamingChatVideoWriter)
            }
        } else if let resource = resource as? LocalFileVideoMediaResource {
            return postbox.transaction { transaction -> (useModernPipeline: Bool, useStreamingStoryVideoWriter: Bool, useStreamingChatVideoWriter: Bool) in
                return videoPipelineSettings(transaction: transaction)
            }
            |> castError(MediaResourceDataFetchError.self)
            |> mapToSignal { settings -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> in
                return fetchLocalFileVideoMediaResource(postbox: postbox, resource: resource, alwaysUseModernPipeline: settings.useModernPipeline, useStreamingStoryVideoWriter: settings.useStreamingStoryVideoWriter, useStreamingChatVideoWriter: settings.useStreamingChatVideoWriter)
            }
        } else if let resource = resource as? LocalFileAudioMediaResource {
            return fetchLocalFileAudioMediaResource(resource: resource)
        } else if let resource = resource as? LocalFileGifMediaResource {
            return fetchLocalFileGifMediaResource(resource: resource)
        } else if let photoLibraryResource = resource as? PhotoLibraryMediaResource {
            return postbox.transaction { transaction -> Bool in
                var useExif = true
                let appConfig = currentAppConfiguration(transaction: transaction)
                if let data = appConfig.data, let _ = data["ios_killswitch_disable_use_photo_exif"] {
                    useExif = false
                }
                return useExif
            }
            |> castError(MediaResourceDataFetchError.self)
            |> mapToSignal { useExif -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> in
                return fetchPhotoLibraryResource(localIdentifier: photoLibraryResource.localIdentifier, width: photoLibraryResource.width, height: photoLibraryResource.height, format: photoLibraryResource.format, quality: photoLibraryResource.quality, hd: photoLibraryResource.forceHd, useExif: useExif)
            }
        } else if let resource = resource as? ICloudFileResource {
            return fetchICloudFileResource(resource: resource)
        } else if let resource = resource as? SecureIdLocalImageResource {
            return fetchSecureIdLocalImageResource(postbox: postbox, resource: resource)
        } else if let resource = resource as? BundleResource {
            return Signal { subscriber in
                subscriber.putNext(.reset)
                if let data = try? Data(contentsOf: URL(fileURLWithPath: resource.path), options: .mappedRead) {
                    subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                }
                return EmptyDisposable
            }
        } else if let wallpaperResource = resource as? WallpaperDataResource {
            let builtinWallpapers: [String] = [
                "fqv01SQemVIBAAAApND8LDRUhRU",
                "Ye7DfT2kCVIKAAAAhzXfrkdOjxs"
            ]
            if builtinWallpapers.contains(wallpaperResource.slug) {
                if let url = getAppBundle().url(forResource: wallpaperResource.slug, withExtension: "tgv") {
                    return Signal { subscriber in
                        subscriber.putNext(.reset)
                        if let data = try? Data(contentsOf: url, options: .mappedRead) {
                            subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                        }
                        
                        return EmptyDisposable
                    }
                } else {
                    return nil
                }
            }
            return nil
        } else if let cloudDocumentMediaResource = resource as? CloudDocumentMediaResource {
            if cloudDocumentMediaResource.fileId == 5789658100176783156 {
                if let url = getAppBundle().url(forResource: "fqv01SQemVIBAAAApND8LDRUhRU", withExtension: "tgv") {
                    return Signal { subscriber in
                        subscriber.putNext(.reset)
                        if let data = try? Data(contentsOf: url, options: .mappedRead) {
                            subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                        }
                        
                        return EmptyDisposable
                    }
                } else {
                    return nil
                }
            } else if cloudDocumentMediaResource.fileId == 5911315028815907420 {
                if let url = getAppBundle().url(forResource: "Ye7DfT2kCVIKAAAAhzXfrkdOjxs", withExtension: "tgv") {
                    return Signal { subscriber in
                        subscriber.putNext(.reset)
                        if let data = try? Data(contentsOf: url, options: .mappedRead) {
                            subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                        }
                        
                        return EmptyDisposable
                    }
                } else {
                    return nil
                }
            }
        } else if let cloudDocumentSizeMediaResource = resource as? CloudDocumentSizeMediaResource {
            if cloudDocumentSizeMediaResource.documentId == 5789658100176783156 && cloudDocumentSizeMediaResource.sizeSpec == "m" {
                if let url = getAppBundle().url(forResource: "5789658100176783156-m", withExtension: "resource") {
                    return Signal { subscriber in
                        subscriber.putNext(.reset)
                        if let data = try? Data(contentsOf: url, options: .mappedRead) {
                            subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                        }
                        
                        return EmptyDisposable
                    }
                } else {
                    return nil
                }
            }
            return nil
        }
        return nil
    }, fetchResourceMediaReferenceHash: { resource in
        if let resource = resource as? VideoLibraryMediaResource {
            return fetchVideoLibraryMediaResourceHash(resource: resource)
        }
        return .single(nil)
    }, prepareSecretThumbnailData: { data in
        return prepareSecretThumbnailData(EngineMediaResource.ResourceData(data)).flatMap { size, data in
            return (PixelDimensions(size), data)
        }
    }, backgroundUpload: { postbox, _, resource in
        if let uploadInBackground {
            return uploadInBackground(postbox, resource)
        }
        return .single(nil)
    })
}

private func prepareSecretThumbnailData(_ data: EngineMediaResource.ResourceData) -> (CGSize, Data)? {
    if data.isComplete, let image = UIImage(contentsOfFile: data.path) {
        if image.size.width < 100 && image.size.height < 100 {
            if let resultData = try? Data(contentsOf: URL(fileURLWithPath: data.path)) {
                return (image.size, resultData)
            }
        }
        let scaledSize = image.size.fitted(CGSize(width: 90.0, height: 90.0))
        if let scaledImage = generateScaledImage(image: image, size: scaledSize, scale: 1.0), let scaledData = scaledImage.jpegData(compressionQuality: 0.4) {
            return (scaledSize, scaledData)
        }
    }
    return nil
}

// MARK: - AlkuGram: audio streamed from a plugin's music service

/// An audio file at an http(s) URL that a plugin gave (`alkugram_player.play_tracks`), with the headers the service
/// wants. Streamed into the media box with Range requests, so the music player starts at once and can seek.
public final class AlkuGramStreamAudioResource: TelegramMediaResource {
    public let url: String
    public let headers: [String: String]
    public let size: Int64?
    /// Tells apart two plays of one URL whose headers (a token) differ; part of the id.
    public let key: String

    public init(url: String, headers: [String: String], size: Int64?, key: String) {
        self.url = url
        self.headers = headers
        self.size = size
        self.key = key
    }

    public required init(decoder: PostboxDecoder) {
        self.url = decoder.decodeStringForKey("u", orElse: "")
        let headersText = decoder.decodeStringForKey("h", orElse: "{}")
        self.headers = ((try? JSONSerialization.jsonObject(with: Data(headersText.utf8))) as? [String: String]) ?? [:]
        self.size = decoder.decodeOptionalInt64ForKey("s")
        self.key = decoder.decodeStringForKey("k", orElse: "")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.url, forKey: "u")
        let headersData = (try? JSONSerialization.data(withJSONObject: self.headers)) ?? Data("{}".utf8)
        encoder.encodeString(String(decoding: headersData, as: UTF8.self), forKey: "h")
        if let size = self.size {
            encoder.encodeInt64(size, forKey: "s")
        } else {
            encoder.encodeNil(forKey: "s")
        }
        encoder.encodeString(self.key, forKey: "k")
    }

    public var id: MediaResourceId {
        return MediaResourceId("alkustream-\(persistentHash32(self.url + "|" + self.key))")
    }

    public func isEqual(to: MediaResource) -> Bool {
        guard let to = to as? AlkuGramStreamAudioResource else {
            return false
        }
        return self.url == to.url && self.key == to.key && self.size == to.size
    }
}

private var alkuGramStreamAudioResourceRegistered = false

private func alkuGramRegisterStreamAudioResource() {
    if !alkuGramStreamAudioResourceRegistered {
        alkuGramStreamAudioResourceRegistered = true
        declareEncodable(AlkuGramStreamAudioResource.self, f: { AlkuGramStreamAudioResource(decoder: $0) })
    }
}

/// One Range request at a time, from the first byte the player asks for. A request far from where the running one is
/// (a seek) restarts it there. The resource completes once every byte has arrived.
private final class AlkuGramStreamAudioFetch: NSObject, URLSessionDataDelegate {
    private let resource: AlkuGramStreamAudioResource
    private let subscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>
    private let queue = Queue()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var taskStart: Int64 = 0
    private var position: Int64 = 0
    private var size: Int64?
    private var received = RangeSet<Int64>()
    private var pending = Data()
    private var failures = 0

    init(resource: AlkuGramStreamAudioResource, subscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>) {
        self.resource = resource
        self.subscriber = subscriber
        self.size = resource.size
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30.0
        let operationQueue = OperationQueue()
        operationQueue.maxConcurrentOperationCount = 1
        operationQueue.underlyingQueue = self.queue.queue
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: operationQueue)
    }

    func update(ranges: [(Range<Int64>, MediaBoxFetchPriority)]) {
        self.queue.async {
            // The player's own reads come with a raised priority; a whole-file read (the cover inside the file)
            // must not hold a seek back.
            let topPriority = ranges.map({ $0.1.rawValue }).max() ?? 0
            guard let first = ranges.filter({ $0.1.rawValue == topPriority }).map({ $0.0 }).min(by: { $0.lowerBound < $1.lowerBound }) else {
                return
            }
            var start = first.lowerBound
            // Skip what has already arrived.
            while let covered = self.received.ranges.first(where: { $0.contains(start) }) {
                start = covered.upperBound
                if let size = self.size, start >= size {
                    return
                }
            }
            if self.task != nil, start >= self.taskStart, start <= self.position + 512 * 1024 {
                return
            }
            self.start(at: start)
        }
    }

    private func start(at offset: Int64) {
        self.flush()
        self.task?.cancel()
        guard let url = URL(string: self.resource.url) else {
            self.subscriber.putError(.generic)
            return
        }
        var request = URLRequest(url: url)
        for (key, value) in self.resource.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
        self.taskStart = offset
        self.position = offset
        let task = self.session?.dataTask(with: request)
        self.task = task
        task?.resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard dataTask === self.task, let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode) else {
            completionHandler(.cancel)
            return
        }
        var total: Int64?
        if http.statusCode == 206, let contentRange = http.value(forHTTPHeaderField: "Content-Range"), let slash = contentRange.lastIndex(of: "/") {
            total = Int64(contentRange[contentRange.index(after: slash)...])
        } else if http.statusCode == 200 {
            // The server ignored the range: the body starts at 0.
            self.taskStart = 0
            self.position = 0
            if http.expectedContentLength > 0 {
                total = http.expectedContentLength
            }
        }
        if let total, self.size == nil {
            self.size = total
            self.subscriber.putNext(.resourceSizeUpdated(total))
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === self.task else {
            return
        }
        self.failures = 0
        self.pending.append(data)
        if self.pending.count >= 64 * 1024 {
            self.flush()
        }
    }

    private func flush() {
        guard !self.pending.isEmpty else {
            return
        }
        let data = self.pending
        self.pending = Data()
        let offset = self.position
        self.position += Int64(data.count)
        self.received.insert(contentsOf: offset ..< self.position)
        var complete = false
        if let size = self.size, self.received.ranges.count == 1, let only = self.received.ranges.first, only.lowerBound == 0, only.upperBound >= size {
            complete = true
        }
        self.subscriber.putNext(.dataPart(resourceOffset: offset, data: data, range: 0 ..< Int64(data.count), complete: complete))
        if complete {
            self.subscriber.putCompletion()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task else {
            return
        }
        self.flush()
        self.task = nil
        if let error = error as NSError?, error.code == NSURLErrorCancelled {
            return
        }
        if error != nil {
            self.failures += 1
            if self.failures <= 3 {
                let resumeAt = self.position
                self.queue.after(Double(self.failures), {
                    if self.task == nil {
                        self.start(at: resumeAt)
                    }
                })
            } else {
                self.subscriber.putError(.generic)
            }
        } else if self.size == nil {
            // No length was ever given: what arrived is the whole file.
            self.size = self.position
            self.subscriber.putNext(.resourceSizeUpdated(self.position))
            self.subscriber.putNext(.dataPart(resourceOffset: self.position, data: Data(), range: 0 ..< 0, complete: true))
            self.subscriber.putCompletion()
        }
    }

    func cancel() {
        self.queue.async {
            self.task?.cancel()
            self.task = nil
            self.session?.invalidateAndCancel()
            self.session = nil
        }
    }
}

private func fetchAlkuGramStreamAudioResource(resource: AlkuGramStreamAudioResource, ranges: Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    return Signal { subscriber in
        let fetch = AlkuGramStreamAudioFetch(resource: resource, subscriber: subscriber)
        let disposable = ranges.start(next: { ranges in
            fetch.update(ranges: ranges)
        })
        return ActionDisposable {
            disposable.dispose()
            fetch.cancel()
        }
    }
}
