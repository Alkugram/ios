#if canImport(UIKit)
import UIKit
import ImageIO

// Images a document names by URL. This is the only network access a Loom document gets on iOS:
// `https://` only (an `http://` or any other scheme draws nothing), an ephemeral session without cookies,
// credentials or a URL cache, image MIME types only, at most 8 MB, decoded and downsampled off the main thread,
// then kept in a bounded in-memory cache. `data:image/…;base64,…` URIs are decoded locally (at most 2 MB).

final class LoomImageCache {
    static let shared = LoomImageCache()

    static let maxBytes = 8 << 20
    static let maxDataURIBytes = 2 << 20
    static let maxPixel: CGFloat = 1024

    private let cache: NSCache<NSString, CGImageBox> = {
        let c = NSCache<NSString, CGImageBox>()
        c.totalCostLimit = 64 << 20
        c.countLimit = 256
        return c
    }()
    private var waiting: [String: [(CGImage?) -> Void]] = [:]
    private var failed = Set<String>()
    private let decodeQueue = DispatchQueue(label: "loom.images", qos: .userInitiated, attributes: .concurrent)
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c, delegate: LoomImageSessionDelegate(), delegateQueue: nil)
    }()

    final class CGImageBox { let image: CGImage; init(_ i: CGImage) { image = i } }

    /// Whether `name` is an image a URL or data URI names (as opposed to an SF Symbol or a theme image).
    static func isRemote(_ name: String) -> Bool {
        let l = name.prefix(8).lowercased()
        return l.hasPrefix("https://") || l.hasPrefix("http://") || l.hasPrefix("data:")
    }

    /// The cached image, or nil; when nil and loadable, `completion` runs on the main queue once it has loaded.
    func image(_ name: String, completion: @escaping (CGImage?) -> Void) -> CGImage? {
        let key = name as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        guard !failed.contains(name) else { return nil }
        if name.lowercased().hasPrefix("data:") {
            guard let image = decodeDataURI(name) else { failed.insert(name); return nil }
            cache.setObject(CGImageBox(image), forKey: key, cost: image.bytesPerRow * image.height)
            return image
        }
        guard let url = URL(string: name), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else {
            failed.insert(name)
            return nil
        }
        if waiting[name] != nil { waiting[name]?.append(completion); return nil }
        waiting[name] = [completion]
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            var ok = false
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               (http.mimeType ?? "").lowercased().hasPrefix("image/"), let data, data.count <= LoomImageCache.maxBytes {
                ok = true
            }
            self.decodeQueue.async {
                let image = ok ? LoomImageCache.decode(data!) : nil
                DispatchQueue.main.async { self.finish(name, image) }
            }
        }.resume()
        return nil
    }

    private func finish(_ name: String, _ image: CGImage?) {
        if let image { cache.setObject(CGImageBox(image), forKey: name as NSString, cost: image.bytesPerRow * image.height) } else { failed.insert(name) }
        let w = waiting.removeValue(forKey: name) ?? []
        w.forEach { $0(image) }
    }

    private func decodeDataURI(_ s: String) -> CGImage? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let header = s[s.startIndex..<comma].lowercased()
        guard header.hasPrefix("data:image/"), header.hasSuffix(";base64") else { return nil }
        let payload = s[s.index(after: comma)...]
        guard payload.utf8.count <= LoomImageCache.maxDataURIBytes * 4 / 3 + 4, let data = Data(base64Encoded: String(payload), options: .ignoreUnknownCharacters) else { return nil }
        return LoomImageCache.decode(data)
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Refuses redirects to anything but https.
private final class LoomImageSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}
#endif
