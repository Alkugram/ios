import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
import Photos
import TelegramUIPreferences
import AccountContext

/// The "Telegram" album, made when it is missing. Nil when Photos doesn't let the app see or make albums ("Add Photos Only"
/// and "Limited Access"): media is then saved without one.
private func findAppSpecificAssetCollection() -> Signal<PHAssetCollection?, NoError> {
    return Signal { subscriber in
        let findOrCreate: () -> Void = {
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return
            }
            let albumName = "Telegram"
            let find: () -> PHAssetCollection? = {
                let options = PHFetchOptions()
                options.predicate = NSPredicate(format: "title == %@", albumName)
                return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
            }
            if let collection = find() {
                subscriber.putNext(collection)
                subscriber.putCompletion()
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
            }, completionHandler: { _, error in
                if let error {
                    Logger.shared.log("appSpecificAssetCollection", "error: \(error)")
                }
                subscriber.putNext(find())
                subscriber.putCompletion()
            })
        }
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined && PHPhotoLibrary.authorizationStatus(for: .addOnly) != .authorized {
            PHPhotoLibrary.requestAuthorization(for: .readWrite, handler: { _ in
                findOrCreate()
            })
        } else {
            findOrCreate()
        }
        
        return EmptyDisposable
    }
}

/// What automatic saving has put into Photos: asked before each save, since the album can't always be read.
private enum AutomaticallySavedMedia {
    private static let key = "alkugram.automaticallySavedMedia"
    private static let limit = 1000

    static func contains(_ filename: String) -> Bool {
        return (UserDefaults.standard.stringArray(forKey: self.key) ?? []).contains(filename)
    }

    static func add(_ filename: String) {
        var items = UserDefaults.standard.stringArray(forKey: self.key) ?? []
        items.append(filename)
        UserDefaults.standard.set(Array(items.suffix(self.limit)), forKey: self.key)
    }
}

private final class DownloadedMediaStoreContext {
    private let queue: Queue
    private var disposable: Disposable?
    
    init(queue: Queue) {
        self.queue = queue
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    func start(postbox: Postbox, collection: Signal<PHAssetCollection?, NoError>, peerId: EnginePeer.Id, timestamp: Int32, media: AnyMediaReference, completed: @escaping () -> Void) {
        var resource: TelegramMediaResource?
        if let image = media.media as? TelegramMediaImage {
            resource = largestImageRepresentation(image.representations)?.resource
        } else if let file = media.media as? TelegramMediaFile {
            resource = file.resource
        }
        if let resource = resource {
            let queue = self.queue
            var isStoring = false
            self.disposable = (postbox.transaction { transaction -> (MediaAutoSaveSettings, EnginePeer?, CachedPeerData?) in
                let peer = transaction.getPeer(peerId).flatMap(EnginePeer.init)
                let cachedData = transaction.getPeerCachedData(peerId: peerId)
                guard let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.mediaAutoSaveSettings)?.get(MediaAutoSaveSettings.self) else {
                    return (.default, peer, cachedData)
                }
                return (entry, peer, cachedData)
            }
            |> map { storeSettings, peer, cachedData -> Bool in
                guard let peer = peer else {
                    return false
                }
                
                let configuration: MediaAutoSaveConfiguration
                if let exception = storeSettings.exceptions.first(where: { $0.id == peerId }) {
                    configuration = exception.configuration
                } else {
                    let peerTypeValue: MediaAutoSaveSettings.PeerType
                    switch peer {
                    case .user:
                        if !alkuGramCopyProtectionLifted(for: peerId), let cachedUserData = cachedData as? CachedUserData, cachedUserData.flags.contains(.copyProtectionEnabled) || cachedUserData.flags.contains(.myCopyProtectionEnabled) {
                            return false
                        }
                        peerTypeValue = .users
                    case .secretChat, .community:
                        return false
                    case .legacyGroup:
                        peerTypeValue = .groups
                    case let .channel(channel):
                        if !alkuGramCopyProtectionLifted(for: peerId), channel.flags.contains(.copyProtectionEnabled) {
                            return false
                        }
                        
                        if case .broadcast = channel.info {
                            peerTypeValue = .channels
                        } else {
                            peerTypeValue = .groups
                        }
                    }
                    configuration = storeSettings.configurations[peerTypeValue] ?? .default
                }
                
                if let _ = media.media as? TelegramMediaImage {
                    if configuration.photo {
                        return true
                    } else {
                        return false
                    }
                } else if let file = media.media as? TelegramMediaFile {
                    if configuration.video, let fileSize = file.size, fileSize <= configuration.maximumVideoSize {
                        return true
                    } else {
                        return false
                    }
                } else {
                    return false
                }
            }
            |> take(1)
            |> mapToSignal { store -> Signal<(PHAssetCollection?, MediaResourceData), NoError> in
                if !store {
                    return .complete()
                }
                // One save per file, however often its data is reported.
                return postbox.mediaBox.resourceData(resource)
                |> filter { data in
                    return data.complete
                }
                |> take(1)
                |> mapToSignal { data -> Signal<(PHAssetCollection?, MediaResourceData), NoError> in
                    return collection
                    |> take(1)
                    |> map { collection in
                        return (collection, data)
                    }
                }
            }
            |> deliverOn(queue)).startStrict(next: { collection, data in
                isStoring = true
                // Until Photos has the file: saving the same media meanwhile must find this context.
                let finished: () -> Void = {
                    queue.async {
                        completed()
                    }
                }
                let filename: String
                let isVideo: Bool
                if let image = media.media as? TelegramMediaImage {
                    filename = "telegram-photo-\(image.imageId.namespace)-\(image.imageId.id).jpg"
                    isVideo = false
                } else if let file = media.media as? TelegramMediaFile, file.isVideo {
                    filename = "telegram-video-\(file.fileId.namespace)-\(file.fileId.id).mov"
                    isVideo = true
                } else {
                    finished()
                    return
                }
                let creationDate = Date(timeIntervalSince1970: TimeInterval(timestamp))
                
                if AutomaticallySavedMedia.contains(filename) {
                    finished()
                    return
                }
                if let collection {
                    // Media saved by earlier builds is known by its name in the album.
                    let options = PHFetchOptions()
                    options.predicate = NSPredicate(format: "creationDate == %@", creationDate as CVarArg)
                    var alreadyStored = false
                    PHAsset.fetchAssets(in: collection, options: options).enumerateObjects({ asset, _, done in
                        if PHAssetResource.assetResources(for: asset).contains(where: { $0.originalFilename == filename }) {
                            alreadyStored = true
                            done.pointee = true
                        }
                    })
                    if alreadyStored {
                        AutomaticallySavedMedia.add(filename)
                        finished()
                        return
                    }
                }
                
                let tempFile = TempBox.shared.tempFile(fileName: filename)
                do {
                    try FileManager.default.copyItem(atPath: data.path, toPath: tempFile.path)
                } catch let error {
                    Logger.shared.log("DownloadedMediaStore", "can't copy \(filename): \(error)")
                    TempBox.shared.dispose(tempFile)
                    finished()
                    return
                }
                let storeAsset: (PHAssetCollection?, @escaping (Bool, Error?) -> Void) -> Void = { collection, completion in
                    PHPhotoLibrary.shared().performChanges({
                        let creationRequest = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = filename
                        creationRequest.addResource(with: isVideo ? .video : .photo, fileURL: URL(fileURLWithPath: tempFile.path), options: options)
                        creationRequest.creationDate = creationDate
                        if let collection, let placeholderForCreatedAsset = creationRequest.placeholderForCreatedAsset {
                            PHAssetCollectionChangeRequest(for: collection)?.addAssets([placeholderForCreatedAsset] as NSArray)
                        }
                    }, completionHandler: completion)
                }
                let storeFinished: (Bool, Error?) -> Void = { success, error in
                    if success {
                        AutomaticallySavedMedia.add(filename)
                    } else {
                        Logger.shared.log("DownloadedMediaStore", "Photos refused \(filename): \(String(describing: error))")
                    }
                    TempBox.shared.dispose(tempFile)
                    finished()
                }
                storeAsset(collection, { success, error in
                    if !success && collection != nil {
                        // The album may be gone since it was found.
                        storeAsset(nil, storeFinished)
                    } else {
                        storeFinished(success, error)
                    }
                })
            }, completed: {
                // Nothing to save here, by the settings or because the file is not wanted any more.
                if !isStoring {
                    completed()
                }
            })
        } else {
            completed()
        }
    }
}

private final class DownloadedMediaStoreManagerPrivateImpl {
    private let queue: Queue
    private let postbox: Postbox
    
    private var nextId: Int32 = 1
    private var storeContexts: [MediaId: DownloadedMediaStoreContext] = [:]
    
    /// One search (or creation) of the album at a time; asked again after it found none.
    private var appSpecificAssetCollectionValue: Promise<PHAssetCollection?>?
    private let storeSettings = Promise<MediaAutoDownloadSettings>()
    
    init(queue: Queue, postbox: Postbox, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.queue = queue
        self.postbox = postbox
        
        self.storeSettings.set(accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings])
        |> map { sharedData -> MediaAutoDownloadSettings in
            if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) {
                return settings
            } else {
                return .defaultSettings
            }
        })
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }
    
    private func takeNextId() -> Int32 {
        let nextId = self.nextId
        self.nextId += 1
        return nextId
    }
    
    private func appSpecificAssetCollection() -> Signal<PHAssetCollection?, NoError> {
        let promise: Promise<PHAssetCollection?>
        if let current = self.appSpecificAssetCollectionValue {
            promise = current
        } else {
            promise = Promise(initializeOnFirstAccess: findAppSpecificAssetCollection())
            self.appSpecificAssetCollectionValue = promise
        }
        return promise.get()
        |> take(1)
        |> deliverOn(self.queue)
        |> afterNext { [weak self] collection in
            if collection == nil, let self, self.appSpecificAssetCollectionValue === promise {
                self.appSpecificAssetCollectionValue = nil
            }
        }
    }
    
    func store(_ media: AnyMediaReference, timestamp: Int32, peerId: EnginePeer.Id) {
        guard let id = media.media.id else {
            return
        }
        if self.storeContexts[id] == nil {
            let context = DownloadedMediaStoreContext(queue: self.queue)
            self.storeContexts[id] = context
            let queue = self.queue
            let collection: Signal<PHAssetCollection?, NoError> = deferred { [weak self] () -> Signal<PHAssetCollection?, NoError> in
                return self?.appSpecificAssetCollection() ?? .single(nil)
            }
            |> runOn(queue)
            context.start(postbox: self.postbox, collection: collection, peerId: peerId, timestamp: timestamp, media: media, completed: { [weak self, weak context] in
                guard let strongSelf = self, let context = context else {
                    return
                }
                assert(strongSelf.queue.isCurrent())
                if strongSelf.storeContexts[id] === context {
                    strongSelf.storeContexts.removeValue(forKey: id)
                }
            })
        }
    }
}

final class DownloadedMediaStoreManagerImpl: DownloadedMediaStoreManager {
    private let queue = Queue()
    private let postbox: Postbox
    private let impl: QueueLocalObject<DownloadedMediaStoreManagerPrivateImpl>
    
    init(postbox: Postbox, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        let queue = self.queue
        self.postbox = postbox
        self.impl = QueueLocalObject(queue: queue, generate: {
            return DownloadedMediaStoreManagerPrivateImpl(queue: queue, postbox: postbox, accountManager: accountManager)
        })
    }
    
    func store(_ media: AnyMediaReference, timestamp: Int32, peerId: EnginePeer.Id) {
        self.impl.with { impl in
            impl.store(media, timestamp: timestamp, peerId: peerId)
        }
    }
    
    func runTasks() {
        let _ = (self.postbox.transaction({ transaction -> [(index: Int32, message: Message, mediaId: MediaId)] in
            return _internal_getSynchronizeAutosaveItemOperations(transaction: transaction)
        })
        |> deliverOnMainQueue).startStandalone(next: { [weak self] items in
            guard let self else {
                return
            }
            for item in items {
                if item.message.containsSecretMedia {
                    continue
                }
                for media in item.message.effectiveMedia {
                    if let id = media.id, id == item.mediaId {
                        self.store(.standalone(media: media), timestamp: item.message.timestamp, peerId: item.message.id.peerId)
                        break
                    }
                }
            }
            
            let _ = self.postbox.transaction({ transaction -> Void in
                return _internal_removeSyncrhonizeAutosaveItemOperations(transaction: transaction, indices: items.map(\.index))
            }).startStandalone()
        })
    }
}
