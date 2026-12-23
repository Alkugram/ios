import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

// AlkuGram: "Restore Chats". Three sources of old conversations, none of which sends anything about them anywhere:
// - the local database: every chat that ever stored a message, listed or not (a chat deleted on the server, one that
//   left the chat list after a reset), with the messages AlkuGram kept after the server deleted them;
// - the saved copy: chats written out of the database into `<accounts root>/alkugram-archive/<account id>/`, beside the
//   `account-…` folders, which logging out deletes and this survives (logging back into the same account finds it);
// - the server: the full history of listed chats, read into the database, and the groups and channels the user left,
//   read through a takeout session (as Telegram Desktop's export does) into the saved copy.

public extension LocalMessageTags {
    /// AlkuGram: a message the server deleted and this device keeps (`RetainedDeletedMessageAttribute`). An index of
    /// them, so Data and Storage can count and free them without reading every message.
    static let AlkuGramRetainedDeleted = LocalMessageTags(rawValue: 1 << 8)
}

// MARK: - Models

public struct AlkuGramArchiveCopyInfo: Codable, Equatable {
    public enum Source: Int32, Codable {
        case local = 0
        case server = 1
    }

    public var peerId: Int64
    public var title: String
    public var messageCount: Int
    public var deletedCount: Int
    public var topTimestamp: Int32
    public var savedAt: Int32
    public var source: Source
    public var mediaFiles: Int
    public var mediaBytes: Int64
}

public struct AlkuGramArchivedChat: Equatable {
    public let peerId: EnginePeer.Id
    public let peer: EnginePeer?
    public let title: String
    /// Shown in a chat list now (main or archive).
    public let isListed: Bool
    /// The database still holds messages of this chat.
    public let hasLocalMessages: Bool
    public let localTopTimestamp: Int32?
    /// Messages of this chat the server deleted and this device keeps.
    public let deletedCount: Int
    public let copy: AlkuGramArchiveCopyInfo?

    public var topTimestamp: Int32 {
        return max(self.localTopTimestamp ?? 0, self.copy?.topTimestamp ?? 0)
    }
}

public struct AlkuGramArchiveProgress: Equatable {
    public var title: String
    public var chatIndex: Int
    public var chatCount: Int
    public var messages: Int
    public var finished: Bool
    public var error: String?
    public var failedChats: Int

    public init(title: String, chatIndex: Int, chatCount: Int, messages: Int, finished: Bool, error: String?, failedChats: Int) {
        self.title = title
        self.chatIndex = chatIndex
        self.chatCount = chatCount
        self.messages = messages
        self.finished = finished
        self.error = error
        self.failedChats = failedChats
    }
}

public enum AlkuGramDeletedCategory: Int32, CaseIterable {
    case photos
    case videos
    case roundVideos
    case voice
    case music
    case files
    case stickersAndGifs
    case text
    case other
}

public struct AlkuGramDeletedUsage: Equatable {
    public var count: Int
    public var bytes: Int64

    public init(count: Int, bytes: Int64) {
        self.count = count
        self.bytes = bytes
    }
}

public struct AlkuGramDeletedStats: Equatable {
    public var byCategory: [AlkuGramDeletedCategory: AlkuGramDeletedUsage]
    public var byPeer: [EnginePeer.Id: [AlkuGramDeletedCategory: AlkuGramDeletedUsage]]
    public var peers: [EnginePeer.Id: EnginePeer]

    public var total: AlkuGramDeletedUsage {
        var result = AlkuGramDeletedUsage(count: 0, bytes: 0)
        for (_, usage) in self.byCategory {
            result.count += usage.count
            result.bytes += usage.bytes
        }
        return result
    }
}

// MARK: - Files

private let alkuGramArchiveQueue = Queue(name: "AlkuGramChatArchive")

private func alkuGramArchiveDirectory(account: Account) -> String {
    let root = (account.basePath as NSString).deletingLastPathComponent
    return root + "/alkugram-archive/\(account.peerId.toInt64())"
}

private func alkuGramArchiveChatsDirectory(account: Account) -> String {
    return alkuGramArchiveDirectory(account: account) + "/chats"
}

private func alkuGramArchiveMediaDirectory(account: Account) -> String {
    return alkuGramArchiveDirectory(account: account) + "/media"
}

private func alkuGramArchiveMediaName(_ id: MediaResourceId) -> String {
    let encoded = Data(id.stringRepresentation.utf8).base64EncodedString()
    return encoded.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
}

private func alkuGramEnsureDirectory(_ path: String) {
    let _ = try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [FileAttributeKey.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
}

private enum AlkuGramArchiveRecordKind: UInt8 {
    case message = 1
    case peer = 2
}

private let alkuGramArchiveMagic = Data("AGA1".utf8)

/// One chat's copy, written record by record to a temporary file and moved over the old copy when complete.
private final class AlkuGramArchiveChatWriter {
    let finalPath: String
    let infoPath: String
    let peerPath: String
    private let chatPeerId: PeerId
    private var chatPeer: Peer?
    private let temporaryPath: String
    private var handle: FileHandle?
    private var buffer = Data()
    private(set) var messageCount = 0
    private(set) var deletedCount = 0
    private(set) var topTimestamp: Int32 = 0
    private(set) var mediaFiles = 0
    private(set) var mediaBytes: Int64 = 0
    private var writtenPeerIds = Set<PeerId>()
    private var writtenMessageIds = Set<MessageId>()

    init?(account: Account, peerId: PeerId) {
        let directory = alkuGramArchiveChatsDirectory(account: account)
        alkuGramEnsureDirectory(directory)
        self.finalPath = directory + "/\(peerId.toInt64()).bin"
        self.infoPath = directory + "/\(peerId.toInt64()).json"
        self.peerPath = directory + "/\(peerId.toInt64()).peer"
        self.chatPeerId = peerId
        self.temporaryPath = directory + "/\(peerId.toInt64()).tmp"
        let _ = try? FileManager.default.removeItem(atPath: self.temporaryPath)
        guard FileManager.default.createFile(atPath: self.temporaryPath, contents: alkuGramArchiveMagic, attributes: [FileAttributeKey.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else {
            return nil
        }
        guard let handle = FileHandle(forWritingAtPath: self.temporaryPath) else {
            return nil
        }
        handle.seekToEndOfFile()
        self.handle = handle
    }

    private func appendRecord(_ kind: AlkuGramArchiveRecordKind, _ data: Data) {
        var length = UInt32(data.count).littleEndian
        self.buffer.append(kind.rawValue)
        withUnsafeBytes(of: &length, { self.buffer.append(contentsOf: $0) })
        self.buffer.append(data)
        if self.buffer.count > 1024 * 1024 {
            self.flush()
        }
    }

    private func flush() {
        if !self.buffer.isEmpty {
            self.handle?.write(self.buffer)
            self.buffer.removeAll(keepingCapacity: true)
        }
    }

    func add(message: StoreMessage) {
        guard case let .Id(id) = message.id, !self.writtenMessageIds.contains(id) else {
            return
        }
        guard let data = alkuGramEncodeArchivedMessage(message) else {
            return
        }
        self.writtenMessageIds.insert(id)
        self.appendRecord(.message, data)
        self.messageCount += 1
        if message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute }) {
            self.deletedCount += 1
        }
        self.topTimestamp = max(self.topTimestamp, message.timestamp)
    }

    func add(peer: Peer) {
        if self.writtenPeerIds.contains(peer.id) {
            return
        }
        self.writtenPeerIds.insert(peer.id)
        if peer.id == self.chatPeerId {
            self.chatPeer = peer
        }
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(peer)
        self.appendRecord(.peer, encoder.makeData())
    }

    func addMediaFile(bytes: Int64) {
        self.mediaFiles += 1
        self.mediaBytes += bytes
    }

    /// What only the earlier copy has goes into this one: after logging out and back in the database holds few of the
    /// chat's messages, and a download can stop halfway. A message in both keeps its new version.
    private func addEarlierCopy() {
        guard let (messages, peers) = alkuGramReadArchiveFile(path: self.finalPath) else {
            return
        }
        for message in messages {
            self.add(message: message)
        }
        for peer in peers.values {
            self.add(peer: peer)
        }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: self.infoPath)), let info = try? JSONDecoder().decode(AlkuGramArchiveCopyInfo.self, from: data) {
            self.mediaFiles = max(self.mediaFiles, info.mediaFiles)
            self.mediaBytes = max(self.mediaBytes, info.mediaBytes)
        }
    }

    func complete(title: String, peerId: PeerId, source: AlkuGramArchiveCopyInfo.Source) -> AlkuGramArchiveCopyInfo? {
        if self.messageCount != 0 {
            self.addEarlierCopy()
        }
        self.flush()
        self.handle?.closeFile()
        self.handle = nil
        if self.messageCount == 0 {
            let _ = try? FileManager.default.removeItem(atPath: self.temporaryPath)
            return nil
        }
        // `rename` replaces the old copy in one step, so a failure leaves it in place.
        if rename(self.temporaryPath, self.finalPath) != 0 {
            let _ = try? FileManager.default.removeItem(atPath: self.temporaryPath)
            return nil
        }
        let info = AlkuGramArchiveCopyInfo(peerId: peerId.toInt64(), title: title, messageCount: self.messageCount, deletedCount: self.deletedCount, topTimestamp: self.topTimestamp, savedAt: Int32(Date().timeIntervalSince1970), source: source, mediaFiles: self.mediaFiles, mediaBytes: self.mediaBytes)
        if let chatPeer = self.chatPeer {
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(chatPeer)
            let _ = try? encoder.makeData().write(to: URL(fileURLWithPath: self.peerPath), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if let data = try? JSONEncoder().encode(info) {
            let _ = try? data.write(to: URL(fileURLWithPath: self.infoPath), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return info
    }

    func cancel() {
        self.handle?.closeFile()
        self.handle = nil
        let _ = try? FileManager.default.removeItem(atPath: self.temporaryPath)
    }
}

private func alkuGramEncodeArchivedMessage(_ message: StoreMessage) -> Data? {
    guard case let .Id(id) = message.id else {
        return nil
    }
    let encoder = PostboxEncoder()
    encoder.encodeInt64(id.peerId.toInt64(), forKey: "p")
    encoder.encodeInt32(id.namespace, forKey: "n")
    encoder.encodeInt32(id.id, forKey: "i")
    encoder.encodeInt32(message.timestamp, forKey: "t")
    encoder.encodeInt32(Int32(bitPattern: message.flags.rawValue), forKey: "f")
    encoder.encodeInt32(Int32(bitPattern: message.tags.rawValue), forKey: "g")
    if let value = message.globallyUniqueId {
        encoder.encodeInt64(value, forKey: "u")
    }
    if let value = message.groupingKey {
        encoder.encodeInt64(value, forKey: "k")
    }
    if let value = message.threadId {
        encoder.encodeInt64(value, forKey: "th")
    }
    if let value = message.authorId {
        encoder.encodeInt64(value.toInt64(), forKey: "a")
    }
    encoder.encodeString(message.text, forKey: "x")
    encoder.encodeGenericObjectArray(message.attributes.map { $0 as PostboxCoding }, forKey: "at")
    encoder.encodeGenericObjectArray(message.media.map { $0 as PostboxCoding }, forKey: "m")
    if let forwardInfo = message.forwardInfo {
        encoder.encodeInt32(1, forKey: "fw")
        if let value = forwardInfo.authorId {
            encoder.encodeInt64(value.toInt64(), forKey: "fa")
        }
        if let value = forwardInfo.sourceId {
            encoder.encodeInt64(value.toInt64(), forKey: "fs")
        }
        if let value = forwardInfo.sourceMessageId {
            encoder.encodeInt64(value.peerId.toInt64(), forKey: "fmp")
            encoder.encodeInt32(value.namespace, forKey: "fmn")
            encoder.encodeInt32(value.id, forKey: "fmi")
        }
        encoder.encodeInt32(forwardInfo.date, forKey: "fd")
        if let value = forwardInfo.authorSignature {
            encoder.encodeString(value, forKey: "fsg")
        }
        if let value = forwardInfo.psaType {
            encoder.encodeString(value, forKey: "fps")
        }
        encoder.encodeInt32(forwardInfo.flags.rawValue, forKey: "ff")
    }
    return encoder.makeData()
}

private func alkuGramDecodeArchivedMessage(_ data: Data) -> StoreMessage? {
    let decoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
    guard let peerIdValue = decoder.decodeOptionalInt64ForKey("p"), let namespace = decoder.decodeOptionalInt32ForKey("n"), let idValue = decoder.decodeOptionalInt32ForKey("i") else {
        return nil
    }
    let id = MessageId(peerId: PeerId(peerIdValue), namespace: namespace, id: idValue)
    let attributes = decoder.decodeObjectArrayForKey("at").compactMap { $0 as? MessageAttribute }
    let media = decoder.decodeObjectArrayForKey("m").compactMap { $0 as? Media }
    var forwardInfo: StoreMessageForwardInfo?
    if decoder.decodeOptionalInt32ForKey("fw") != nil {
        var sourceMessageId: MessageId?
        if let peer = decoder.decodeOptionalInt64ForKey("fmp"), let namespace = decoder.decodeOptionalInt32ForKey("fmn"), let id = decoder.decodeOptionalInt32ForKey("fmi") {
            sourceMessageId = MessageId(peerId: PeerId(peer), namespace: namespace, id: id)
        }
        forwardInfo = StoreMessageForwardInfo(authorId: decoder.decodeOptionalInt64ForKey("fa").flatMap(PeerId.init), sourceId: decoder.decodeOptionalInt64ForKey("fs").flatMap(PeerId.init), sourceMessageId: sourceMessageId, date: decoder.decodeInt32ForKey("fd", orElse: 0), authorSignature: decoder.decodeOptionalStringForKey("fsg"), psaType: decoder.decodeOptionalStringForKey("fps"), flags: MessageForwardInfo.Flags(rawValue: decoder.decodeInt32ForKey("ff", orElse: 0)))
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: decoder.decodeOptionalInt64ForKey("u"), groupingKey: decoder.decodeOptionalInt64ForKey("k"), threadId: decoder.decodeOptionalInt64ForKey("th"), timestamp: decoder.decodeInt32ForKey("t", orElse: 0), flags: StoreMessageFlags(rawValue: UInt32(bitPattern: decoder.decodeInt32ForKey("f", orElse: 0))), tags: MessageTags(rawValue: UInt32(bitPattern: decoder.decodeInt32ForKey("g", orElse: 0))), globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: decoder.decodeOptionalInt64ForKey("a").flatMap(PeerId.init), text: decoder.decodeStringForKey("x", orElse: ""), attributes: attributes, media: media)
}

private func alkuGramReadArchiveFile(path: String) -> (messages: [StoreMessage], peers: [PeerId: Peer])? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: [.mappedIfSafe]), data.count >= alkuGramArchiveMagic.count, data.prefix(alkuGramArchiveMagic.count) == alkuGramArchiveMagic else {
        return nil
    }
    var messages: [StoreMessage] = []
    var peers: [PeerId: Peer] = [:]
    var offset = alkuGramArchiveMagic.count
    let count = data.count
    data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Void in
        while offset + 5 <= count {
            let kind = bytes[offset]
            var length: UInt32 = 0
            withUnsafeMutableBytes(of: &length, { target in
                for i in 0 ..< 4 {
                    target[i] = bytes[offset + 1 + i]
                }
            })
            length = UInt32(littleEndian: length)
            let start = offset + 5
            let end = start + Int(length)
            if end > count {
                break
            }
            let record = Data(bytes[start ..< end])
            if kind == AlkuGramArchiveRecordKind.message.rawValue {
                if let message = alkuGramDecodeArchivedMessage(record) {
                    messages.append(message)
                }
            } else if kind == AlkuGramArchiveRecordKind.peer.rawValue {
                if let peer = PostboxDecoder(buffer: MemoryBuffer(data: record)).decodeRootObject() as? Peer {
                    peers[peer.id] = peer
                }
            }
            offset = end
        }
    }
    return (messages, peers)
}

private func alkuGramReadCopyInfos(account: Account) -> [PeerId: AlkuGramArchiveCopyInfo] {
    let directory = alkuGramArchiveChatsDirectory(account: account)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
        return [:]
    }
    var result: [PeerId: AlkuGramArchiveCopyInfo] = [:]
    let decoder = JSONDecoder()
    for name in names where name.hasSuffix(".json") {
        let path = directory + "/" + name
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), let info = try? decoder.decode(AlkuGramArchiveCopyInfo.self, from: data) else {
            continue
        }
        guard FileManager.default.fileExists(atPath: directory + "/\(info.peerId).bin") else {
            continue
        }
        result[PeerId(info.peerId)] = info
    }
    return result
}

private func alkuGramStoreMessage(_ message: Message) -> StoreMessage {
    return StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: message.tags, globalTags: message.globalTags, localTags: [], forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: message.attributes, media: message.media)
}

private func alkuGramPeerIds(of message: StoreMessage) -> [PeerId] {
    var result: [PeerId] = []
    if case let .Id(id) = message.id {
        result.append(id.peerId)
    }
    if let authorId = message.authorId {
        result.append(authorId)
    }
    if let forwardInfo = message.forwardInfo {
        if let authorId = forwardInfo.authorId {
            result.append(authorId)
        }
        if let sourceId = forwardInfo.sourceId {
            result.append(sourceId)
        }
    }
    for media in message.media {
        result.append(contentsOf: media.peerIds)
    }
    for attribute in message.attributes {
        result.append(contentsOf: attribute.associatedPeerIds)
    }
    return result
}

/// The resources a copy keeps of a medium: every size of a photo, a file's thumbnails and the file itself.
private func alkuGramArchiveResources(_ media: Media) -> [(resource: MediaResource, isMain: Bool)] {
    var result: [(MediaResource, Bool)] = []
    if let image = media as? TelegramMediaImage {
        for representation in image.representations {
            result.append((representation.resource, true))
        }
    } else if let file = media as? TelegramMediaFile {
        for representation in file.previewRepresentations {
            result.append((representation.resource, false))
        }
        result.append((file.resource, true))
    } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
        if let image = content.image {
            result.append(contentsOf: alkuGramArchiveResources(image))
        }
        if let file = content.file {
            result.append(contentsOf: alkuGramArchiveResources(file))
        }
    }
    return result
}

private func alkuGramFileSize(_ path: String) -> Int64 {
    return ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
}

// MARK: - Listing

private func alkuGramIsArchivablePeer(_ peerId: PeerId) -> Bool {
    switch peerId.namespace {
    case Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel, Namespaces.Peer.SecretChat:
        return true
    default:
        return false
    }
}

private func alkuGramMessageNamespaces(_ peerId: PeerId) -> [MessageId.Namespace] {
    if peerId.namespace == Namespaces.Peer.SecretChat {
        return [Namespaces.Message.Local, Namespaces.Message.SecretIncoming]
    } else {
        return [Namespaces.Message.Cloud]
    }
}

/// Every chat the database or the saved copy holds messages of, newest first.
public func alkuGramArchivedChats(account: Account) -> Signal<[AlkuGramArchivedChat], NoError> {
    let copies = Signal<[PeerId: AlkuGramArchiveCopyInfo], NoError> { subscriber in
        subscriber.putNext(alkuGramReadCopyInfos(account: account))
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(alkuGramArchiveQueue)

    return copies
    |> mapToSignal { copies -> Signal<[AlkuGramArchivedChat], NoError> in
        return account.postbox.transaction { transaction -> [AlkuGramArchivedChat] in
            var deletedCounts: [PeerId: Int] = [:]
            for id in transaction.getMessageIdsWithLocalTag(.AlkuGramRetainedDeleted) {
                deletedCounts[id.peerId, default: 0] += 1
            }
            var peerIds = Set<PeerId>()
            for peerId in transaction.alkuGramAllIndexedPeerIds() {
                peerIds.insert(peerId)
            }
            for peerId in transaction.chatListGetAllPeerIds() {
                peerIds.insert(peerId)
            }
            for peerId in copies.keys {
                peerIds.insert(peerId)
            }
            var result: [AlkuGramArchivedChat] = []
            for peerId in peerIds where alkuGramIsArchivablePeer(peerId) {
                var localTop: Int32?
                for namespace in alkuGramMessageNamespaces(peerId) {
                    if let index = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace) {
                        localTop = max(localTop ?? 0, index.timestamp)
                    }
                }
                let copy = copies[peerId]
                if localTop == nil && copy == nil {
                    continue
                }
                var peer = transaction.getPeer(peerId)
                if peer == nil, copy != nil {
                    let path = alkuGramArchiveChatsDirectory(account: account) + "/\(peerId.toInt64()).peer"
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                        peer = PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject() as? Peer
                    }
                }
                let title: String
                if let peer = peer {
                    title = EnginePeer(peer).debugDisplayTitle
                } else {
                    title = copy?.title ?? ""
                }
                result.append(AlkuGramArchivedChat(peerId: peerId, peer: peer.flatMap(EnginePeer.init), title: title, isListed: transaction.getPeerChatListIndex(peerId) != nil, hasLocalMessages: localTop != nil, localTopTimestamp: localTop, deletedCount: deletedCounts[peerId] ?? 0, copy: copy))
            }
            result.sort(by: { lhs, rhs in
                if lhs.topTimestamp != rhs.topTimestamp {
                    return lhs.topTimestamp > rhs.topTimestamp
                }
                return lhs.peerId.toInt64() < rhs.peerId.toInt64()
            })
            return result
        }
    }
}

// MARK: - Reading for the viewer

/// A page of the database's messages of a chat, newest first: the messages before `beforeId` (all when nil), and the
/// id to ask for next, nil once the oldest was returned. Reads only: no request, no read receipt.
public func alkuGramArchiveLocalMessages(account: Account, peerId: EnginePeer.Id, beforeId: Int32?, limit: Int) -> Signal<(messages: [EngineMessage], nextBeforeId: Int32?), NoError> {
    return account.postbox.transaction { transaction -> (messages: [EngineMessage], nextBeforeId: Int32?) in
        if peerId.namespace == Namespaces.Peer.SecretChat {
            var messages: [EngineMessage] = []
            for namespace in alkuGramMessageNamespaces(peerId) {
                transaction.withAllMessages(peerId: peerId, namespace: namespace, { message in
                    messages.append(EngineMessage(message))
                    return true
                })
            }
            return (messages, nil)
        }
        let upper = (beforeId ?? Int32.max) - 1
        if upper < 1 {
            return ([], nil)
        }
        let ids = transaction.messageIdsInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... upper, limit: limit, fromUpperBound: true)
        let messages = ids.compactMap { transaction.getMessage($0) }.map(EngineMessage.init)
        let minId = ids.map(\.id).min()
        return (messages, ids.count >= limit ? minId : nil)
    }
}

/// The saved copy of a chat, oldest first. Media the copy kept and the database lacks (after logging out and back in)
/// is put back into the media cache first, so the viewer shows it.
public func alkuGramArchiveCopyMessages(account: Account, peerId: EnginePeer.Id) -> Signal<[EngineMessage], NoError> {
    return Signal<[EngineMessage], NoError> { subscriber in
        let path = alkuGramArchiveChatsDirectory(account: account) + "/\(peerId.toInt64()).bin"
        guard let (storeMessages, archivedPeers) = alkuGramReadArchiveFile(path: path) else {
            subscriber.putNext([])
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let mediaDirectory = alkuGramArchiveMediaDirectory(account: account)
        let mediaBox = account.postbox.mediaBox
        var messages: [EngineMessage] = []
        for storeMessage in storeMessages {
            for media in storeMessage.media {
                for (resource, _) in alkuGramArchiveResources(media) {
                    if mediaBox.completedResourcePath(resource) == nil {
                        let source = mediaDirectory + "/" + alkuGramArchiveMediaName(resource.id)
                        if let data = try? Data(contentsOf: URL(fileURLWithPath: source)) {
                            mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
                        }
                    }
                }
            }
            if let message = locallyRenderedMessage(message: storeMessage, peers: archivedPeers) {
                messages.append(EngineMessage(message))
            }
        }
        messages.sort(by: { $0.index < $1.index })
        subscriber.putNext(messages)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(alkuGramArchiveQueue)
}

/// Deletes the archive's media files no remaining copy refers to. Every copy anywhere in the archive counts, and nothing
/// is deleted while one is being written or cannot be read.
private func alkuGramArchiveRemoveUnusedMedia(account: Account) {
    let root = alkuGramArchiveDirectory(account: account)
    let mediaDirectory = alkuGramArchiveMediaDirectory(account: account)
    guard let mediaNames = try? FileManager.default.contentsOfDirectory(atPath: mediaDirectory), !mediaNames.isEmpty, let enumerator = FileManager.default.enumerator(atPath: root) else {
        return
    }
    var used = Set<String>()
    while let name = enumerator.nextObject() as? String {
        if name.hasPrefix("media/") {
            continue
        }
        if name.hasSuffix(".tmp") {
            return
        }
        guard name.hasSuffix(".bin") else {
            continue
        }
        guard let (messages, _) = alkuGramReadArchiveFile(path: root + "/" + name) else {
            return
        }
        for message in messages {
            for media in message.media {
                for (resource, _) in alkuGramArchiveResources(media) {
                    used.insert(alkuGramArchiveMediaName(resource.id))
                }
            }
        }
    }
    for name in mediaNames where !used.contains(name) {
        let _ = try? FileManager.default.removeItem(atPath: mediaDirectory + "/" + name)
    }
}

public func alkuGramArchiveDeleteCopy(account: Account, peerId: EnginePeer.Id) -> Signal<Never, NoError> {
    return Signal<Never, NoError> { subscriber in
        let directory = alkuGramArchiveChatsDirectory(account: account)
        let _ = try? FileManager.default.removeItem(atPath: directory + "/\(peerId.toInt64()).bin")
        let _ = try? FileManager.default.removeItem(atPath: directory + "/\(peerId.toInt64()).json")
        let _ = try? FileManager.default.removeItem(atPath: directory + "/\(peerId.toInt64()).peer")
        alkuGramArchiveRemoveUnusedMedia(account: account)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(alkuGramArchiveQueue)
}

/// The size of the saved copy on disk (chats and media).
public func alkuGramArchiveCopySize(account: Account) -> Signal<Int64, NoError> {
    return Signal<Int64, NoError> { subscriber in
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(atPath: alkuGramArchiveDirectory(account: account)) {
            let base = alkuGramArchiveDirectory(account: account)
            while let name = enumerator.nextObject() as? String {
                total += alkuGramFileSize(base + "/" + name)
            }
        }
        subscriber.putNext(total)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    |> runOn(alkuGramArchiveQueue)
}

// MARK: - Saving a copy from the database

private final class AlkuGramArchiveTaskState {
    var progress: AlkuGramArchiveProgress
    var cancelled = false

    init(chatCount: Int) {
        self.progress = AlkuGramArchiveProgress(title: "", chatIndex: 0, chatCount: chatCount, messages: 0, finished: false, error: nil, failedChats: 0)
    }
}

/// Copies chats out of the database into the saved copy, `peerIds` or (nil) every chat that has messages. With
/// `maxMediaFileSize` > 0, downloaded media up to that size goes with them.
public func alkuGramArchiveSaveLocalChats(account: Account, peerIds requestedPeerIds: [EnginePeer.Id]?, maxMediaFileSize: Int64) -> Signal<AlkuGramArchiveProgress, NoError> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        let peerIdsSignal: Signal<[PeerId], NoError>
        if let requestedPeerIds = requestedPeerIds {
            peerIdsSignal = .single(requestedPeerIds)
        } else {
            peerIdsSignal = account.postbox.transaction { transaction -> [PeerId] in
                var result = Set<PeerId>()
                for peerId in transaction.alkuGramAllIndexedPeerIds() + transaction.chatListGetAllPeerIds() where alkuGramIsArchivablePeer(peerId) {
                    for namespace in alkuGramMessageNamespaces(peerId) {
                        if transaction.getTopPeerMessageIndex(peerId: peerId, namespace: namespace) != nil {
                            result.insert(peerId)
                        }
                    }
                }
                return Array(result)
            }
        }
        disposable.set((peerIdsSignal |> deliverOn(alkuGramArchiveQueue)).start(next: { peerIds in
            let state = AlkuGramArchiveTaskState(chatCount: peerIds.count)
            let mediaDirectory = alkuGramArchiveMediaDirectory(account: account)
            if maxMediaFileSize > 0 {
                alkuGramEnsureDirectory(mediaDirectory)
            }

            func saveChat(_ index: Int) {
                if state.cancelled {
                    return
                }
                if index >= peerIds.count {
                    state.progress.finished = true
                    subscriber.putNext(state.progress)
                    subscriber.putCompletion()
                    return
                }
                let peerId = peerIds[index]
                guard let writer = AlkuGramArchiveChatWriter(account: account, peerId: peerId) else {
                    state.progress.failedChats += 1
                    saveChat(index + 1)
                    return
                }
                state.progress.chatIndex = index
                var title = ""
                var pendingPeerIds = Set<PeerId>()

                func readChunk(namespaceIndex: Int, upper: Int32) {
                    if state.cancelled {
                        writer.cancel()
                        return
                    }
                    let namespaces = alkuGramMessageNamespaces(peerId)
                    if namespaceIndex >= namespaces.count {
                        let finish = account.postbox.transaction { transaction -> [Peer] in
                            return pendingPeerIds.compactMap { transaction.getPeer($0) }
                        }
                        |> deliverOn(alkuGramArchiveQueue)
                        disposable.set(finish.start(next: { peers in
                            for peer in peers {
                                writer.add(peer: peer)
                            }
                            let _ = writer.complete(title: title, peerId: peerId, source: .local)
                            saveChat(index + 1)
                        }))
                        return
                    }
                    let namespace = namespaces[namespaceIndex]
                    let chunk = account.postbox.transaction { transaction -> (messages: [StoreMessage], minId: Int32?, count: Int, title: String) in
                        let ids = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... max(1, upper), limit: 400, fromUpperBound: true)
                        let messages = ids.compactMap { transaction.getMessage($0) }.map(alkuGramStoreMessage)
                        let peerTitle = transaction.getPeer(peerId).flatMap { EnginePeer($0).debugDisplayTitle } ?? ""
                        return (messages, ids.map(\.id).min(), ids.count, peerTitle)
                    }
                    |> deliverOn(alkuGramArchiveQueue)
                    disposable.set(chunk.start(next: { result in
                        title = result.title
                        state.progress.title = result.title
                        for message in result.messages {
                            writer.add(message: message)
                            pendingPeerIds.formUnion(alkuGramPeerIds(of: message))
                            if maxMediaFileSize > 0 {
                                for media in message.media {
                                    for (resource, isMain) in alkuGramArchiveResources(media) {
                                        guard let path = account.postbox.mediaBox.completedResourcePath(resource) else {
                                            continue
                                        }
                                        let size = alkuGramFileSize(path)
                                        if isMain && size > maxMediaFileSize {
                                            continue
                                        }
                                        let target = mediaDirectory + "/" + alkuGramArchiveMediaName(resource.id)
                                        if FileManager.default.fileExists(atPath: target) {
                                            continue
                                        }
                                        if (try? FileManager.default.copyItem(atPath: path, toPath: target)) != nil {
                                            writer.addMediaFile(bytes: size)
                                        }
                                    }
                                }
                            }
                        }
                        state.progress.messages += result.messages.count
                        subscriber.putNext(state.progress)
                        if let minId = result.minId, result.count >= 400, minId > 1 {
                            readChunk(namespaceIndex: namespaceIndex, upper: minId - 1)
                        } else {
                            readChunk(namespaceIndex: namespaceIndex + 1, upper: Int32.max - 1)
                        }
                    }))
                }
                readChunk(namespaceIndex: 0, upper: Int32.max - 1)
            }
            saveChat(0)
        }))
        return ActionDisposable {
            disposable.dispose()
        }
    }
}

// MARK: - Reading the full history of listed chats from the server

/// The listed chats, for "download everything": private chats, groups and supergroups, and channels if asked.
public func alkuGramArchiveListedPeerIds(account: Account, includeChannels: Bool) -> Signal<[EnginePeer.Id], NoError> {
    return account.postbox.transaction { transaction -> [EnginePeer.Id] in
        var result: [PeerId] = []
        for peerId in transaction.chatListGetAllPeerIds() {
            switch peerId.namespace {
            case Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup:
                result.append(peerId)
            case Namespaces.Peer.CloudChannel:
                if let channel = transaction.getPeer(peerId) as? TelegramChannel {
                    if case .broadcast = channel.info, !includeChannels {
                        continue
                    }
                    result.append(peerId)
                }
            default:
                break
            }
        }
        return result
    }
}

/// Reads the whole history of each chat into the database through the history views (the requests any scrolling
/// makes), oldest page last, `maxMessagesPerChat` at most per chat when set. Nothing is sent or marked read.
public func alkuGramArchiveDownloadHistory(account: Account, peerIds: [EnginePeer.Id], maxMessagesPerChat: Int?) -> Signal<AlkuGramArchiveProgress, NoError> {
    return Signal { subscriber in
        let state = AlkuGramArchiveTaskState(chatCount: peerIds.count)
        let disposable = MetaDisposable()

        func downloadChat(_ index: Int) {
            if state.cancelled {
                return
            }
            if index >= peerIds.count {
                state.progress.finished = true
                subscriber.putNext(state.progress)
                subscriber.putCompletion()
                return
            }
            let peerId = peerIds[index]
            state.progress.chatIndex = index
            let titleSignal = account.postbox.transaction { transaction -> String in
                return transaction.getPeer(peerId).flatMap { EnginePeer($0).debugDisplayTitle } ?? ""
            }
            |> deliverOn(alkuGramArchiveQueue)
            disposable.set(titleSignal.start(next: { title in
                state.progress.title = title
                subscriber.putNext(state.progress)
                var loaded = 0

                func page(anchor: MessageHistoryAnchorIndex, before: MessageIndex?) {
                    if state.cancelled {
                        return
                    }
                    let view = account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: anchor, anchorIndex: anchor, count: 100, fixedCombinedReadStates: nil)
                    |> map { view, _, _ -> MessageHistoryView in
                        return view
                    }
                    |> filter { view -> Bool in
                        if view.isLoading {
                            return false
                        }
                        let hasMoreEarlier = view.earlierId != nil || view.holeEarlier
                        let newCount: Int
                        if let before = before {
                            newCount = view.entries.reduce(0, { $0 + ($1.index < before ? 1 : 0) })
                        } else {
                            newCount = view.entries.count
                        }
                        return newCount > 0 || !hasMoreEarlier
                    }
                    |> map(Optional.init)
                    |> take(1)
                    |> timeout(90.0, queue: alkuGramArchiveQueue, alternate: .single(nil))
                    |> deliverOn(alkuGramArchiveQueue)
                    disposable.set(view.start(next: { view in
                        guard let view = view else {
                            state.progress.failedChats += 1
                            downloadChat(index + 1)
                            return
                        }
                        let newEntries: [MessageHistoryEntry]
                        if let before = before {
                            newEntries = view.entries.filter { $0.index < before }
                        } else {
                            newEntries = view.entries
                        }
                        loaded += newEntries.count
                        state.progress.messages += newEntries.count
                        subscriber.putNext(state.progress)
                        let hasMoreEarlier = view.earlierId != nil || view.holeEarlier
                        if let earliest = view.entries.first?.index, hasMoreEarlier, !newEntries.isEmpty, maxMessagesPerChat.flatMap({ loaded < $0 }) ?? true {
                            page(anchor: .message(earliest), before: earliest)
                        } else {
                            downloadChat(index + 1)
                        }
                    }))
                }
                page(anchor: .upperBound, before: nil)
            }))
        }
        alkuGramArchiveQueue.async {
            downloadChat(0)
        }
        return ActionDisposable {
            alkuGramArchiveQueue.async {
                state.cancelled = true
                disposable.dispose()
            }
        }
    }
}

// MARK: - Left groups and channels, through a takeout session

private enum AlkuGramTakeoutError {
    case delay(Int32)
    case generic(String)
}

/// The groups and channels the user left, with their history, into the saved copy. Telegram returns them only inside a
/// takeout session, the one Telegram Desktop's export opens; it may ask to wait (`TAKEOUT_INIT_DELAY_…`) or for the
/// request to be allowed in Telegram's service notifications.
public func alkuGramArchiveDownloadLeftChannels(account: Account, maxMessagesPerChat: Int?) -> Signal<AlkuGramArchiveProgress, NoError> {
    return Signal { subscriber in
        let state = AlkuGramArchiveTaskState(chatCount: 0)
        let disposable = MetaDisposable()
        var takeoutId: Int64?

        func fail(_ text: String) {
            state.progress.error = text
            state.progress.finished = true
            subscriber.putNext(state.progress)
            subscriber.putCompletion()
        }

        func finish() {
            if let takeoutId = takeoutId {
                let _ = account.network.request(Api.functions.invokeWithTakeout(takeoutId: takeoutId, query: Api.functions.account.finishTakeoutSession(flags: 1 << 0))).start()
            }
            state.progress.finished = true
            subscriber.putNext(state.progress)
            subscriber.putCompletion()
        }

        func downloadChannels(_ channels: [Peer], index: Int, takeoutId: Int64) {
            if state.cancelled {
                return
            }
            if index >= channels.count {
                finish()
                return
            }
            let channel = channels[index]
            state.progress.chatIndex = index
            state.progress.title = EnginePeer(channel).debugDisplayTitle
            subscriber.putNext(state.progress)
            guard let inputPeer = apiInputPeer(channel), let writer = AlkuGramArchiveChatWriter(account: account, peerId: channel.id) else {
                state.progress.failedChats += 1
                downloadChannels(channels, index: index + 1, takeoutId: takeoutId)
                return
            }
            writer.add(peer: channel)
            var loaded = 0

            func page(offsetId: Int32) {
                if state.cancelled {
                    writer.cancel()
                    return
                }
                let request = account.network.request(Api.functions.invokeWithTakeout(takeoutId: takeoutId, query: Api.functions.messages.getHistory(peer: inputPeer, offsetId: offsetId, offsetDate: 0, addOffset: 0, limit: 100, maxId: 0, minId: 0, hash: 0)))
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.messages.Messages?, NoError> in
                    return .single(nil)
                }
                |> deliverOn(alkuGramArchiveQueue)
                disposable.set(request.start(next: { result in
                    guard let result = result else {
                        if writer.complete(title: EnginePeer(channel).debugDisplayTitle, peerId: channel.id, source: .server) == nil {
                            state.progress.failedChats += 1
                        }
                        downloadChannels(channels, index: index + 1, takeoutId: takeoutId)
                        return
                    }
                    let apiMessages: [Api.Message]
                    let apiChats: [Api.Chat]
                    let apiUsers: [Api.User]
                    switch result {
                    case let .messages(data):
                        (apiMessages, apiChats, apiUsers) = (data.messages, data.chats, data.users)
                    case let .messagesSlice(data):
                        (apiMessages, apiChats, apiUsers) = (data.messages, data.chats, data.users)
                    case let .channelMessages(data):
                        (apiMessages, apiChats, apiUsers) = (data.messages, data.chats, data.users)
                    case .messagesNotModified:
                        (apiMessages, apiChats, apiUsers) = ([], [], [])
                    }
                    for chat in apiChats {
                        if let peer = parseTelegramGroupOrChannel(chat: chat) {
                            writer.add(peer: peer)
                        }
                    }
                    for user in apiUsers {
                        writer.add(peer: TelegramUser(user: user))
                    }
                    var minId: Int32?
                    for apiMessage in apiMessages {
                        if let message = StoreMessage(apiMessage: apiMessage, accountPeerId: account.peerId, peerIsForum: channel.isForum), case let .Id(id) = message.id {
                            writer.add(message: message)
                            minId = min(minId ?? id.id, id.id)
                        }
                    }
                    loaded += apiMessages.count
                    state.progress.messages += apiMessages.count
                    subscriber.putNext(state.progress)
                    if let minId = minId, apiMessages.count >= 100, minId > 1, maxMessagesPerChat.flatMap({ loaded < $0 }) ?? true {
                        page(offsetId: minId)
                    } else {
                        if writer.complete(title: EnginePeer(channel).debugDisplayTitle, peerId: channel.id, source: .server) == nil {
                            state.progress.failedChats += 1
                        }
                        downloadChannels(channels, index: index + 1, takeoutId: takeoutId)
                    }
                }))
            }
            page(offsetId: 0)
        }

        func listChannels(offset: Int32, collected: [Peer], takeoutId: Int64) {
            let request = account.network.request(Api.functions.invokeWithTakeout(takeoutId: takeoutId, query: Api.functions.channels.getLeftChannels(offset: offset)))
            |> map(Optional.init)
            |> `catch` { _ -> Signal<Api.messages.Chats?, NoError> in
                return .single(nil)
            }
            |> deliverOn(alkuGramArchiveQueue)
            disposable.set(request.start(next: { result in
                guard let result = result else {
                    if collected.isEmpty {
                        fail("LEFT_CHANNELS_FAILED")
                    } else {
                        state.progress.chatCount = collected.count
                        downloadChannels(collected, index: 0, takeoutId: takeoutId)
                    }
                    return
                }
                let chats: [Api.Chat]
                var total: Int32?
                switch result {
                case let .chats(data):
                    chats = data.chats
                case let .chatsSlice(data):
                    chats = data.chats
                    total = data.count
                }
                var updated = collected
                for chat in chats {
                    if let peer = parseTelegramGroupOrChannel(chat: chat) {
                        updated.append(peer)
                    }
                }
                let nextOffset = offset + Int32(chats.count)
                if !chats.isEmpty, let total = total, nextOffset < total {
                    listChannels(offset: nextOffset, collected: updated, takeoutId: takeoutId)
                } else {
                    state.progress.chatCount = updated.count
                    subscriber.putNext(state.progress)
                    downloadChannels(updated, index: 0, takeoutId: takeoutId)
                }
            }))
        }

        let contents: TakeoutSessionContents = [.messageMegagroups, .messageChannels]
        let initSignal = account.network.request(Api.functions.account.initTakeoutSession(flags: contents.rawValue, fileMaxSize: nil))
        |> map { result -> Int64 in
            switch result {
            case let .takeout(data):
                return data.id
            }
        }
        |> mapError { error -> AlkuGramTakeoutError in
            let prefix = "TAKEOUT_INIT_DELAY_"
            if error.errorDescription.hasPrefix(prefix), let seconds = Int32(error.errorDescription.dropFirst(prefix.count)) {
                return .delay(seconds)
            }
            return .generic(error.errorDescription)
        }
        |> deliverOn(alkuGramArchiveQueue)
        disposable.set(initSignal.start(next: { id in
            takeoutId = id
            listChannels(offset: 0, collected: [], takeoutId: id)
        }, error: { error in
            switch error {
            case let .delay(seconds):
                fail("TAKEOUT_INIT_DELAY_\(seconds)")
            case let .generic(text):
                fail(text)
            }
        }))

        return ActionDisposable {
            alkuGramArchiveQueue.async {
                state.cancelled = true
                disposable.dispose()
                if let takeoutId = takeoutId {
                    let _ = account.network.request(Api.functions.invokeWithTakeout(takeoutId: takeoutId, query: Api.functions.account.finishTakeoutSession(flags: 0))).start()
                }
            }
        }
    }
}

// MARK: - Deleted messages in Data and Storage

private func alkuGramDeletedCategory(_ message: Message) -> AlkuGramDeletedCategory {
    for media in message.media {
        if media is TelegramMediaImage {
            return .photos
        } else if let file = media as? TelegramMediaFile {
            if file.isInstantVideo {
                return .roundVideos
            } else if file.isVoice {
                return .voice
            } else if file.isMusic {
                return .music
            } else if file.isSticker || file.isAnimated || file.isAnimatedSticker || file.isVideoSticker || file.isCustomEmoji {
                return .stickersAndGifs
            } else if file.isVideo {
                return .videos
            } else {
                return .files
            }
        } else if media is TelegramMediaWebpage {
            return .text
        } else {
            return .other
        }
    }
    return .text
}

private func alkuGramMessageResourceIds(_ message: Message) -> [MediaResourceId] {
    var result: [MediaResourceId] = []
    for media in message.media {
        for (resource, _) in alkuGramArchiveResources(media) {
            result.append(resource.id)
        }
    }
    return result
}

/// Gives the index tag to kept deleted messages stored before the index existed. Reads every message once, in small
/// transactions; returns how many were tagged.
public func alkuGramIndexRetainedDeletedMessages(account: Account) -> Signal<Int, NoError> {
    return Signal { subscriber in
        let disposable = MetaDisposable()
        var tagged = 0
        let peersSignal = account.postbox.transaction { transaction -> [PeerId] in
            return transaction.alkuGramAllIndexedPeerIds().filter(alkuGramIsArchivablePeer)
        }
        |> deliverOn(alkuGramArchiveQueue)
        disposable.set(peersSignal.start(next: { peerIds in
            func processPeer(_ index: Int, namespaceIndex: Int, upper: Int32) {
                if index >= peerIds.count {
                    subscriber.putNext(tagged)
                    subscriber.putCompletion()
                    return
                }
                let peerId = peerIds[index]
                let namespaces = alkuGramMessageNamespaces(peerId)
                if namespaceIndex >= namespaces.count {
                    processPeer(index + 1, namespaceIndex: 0, upper: Int32.max - 1)
                    return
                }
                let namespace = namespaces[namespaceIndex]
                let chunk = account.postbox.transaction { transaction -> (minId: Int32?, count: Int, tagged: Int) in
                    let ids = transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... max(1, upper), limit: 1000, fromUpperBound: true)
                    var count = 0
                    for id in ids {
                        guard let message = transaction.getMessage(id), !message.localTags.contains(.AlkuGramRetainedDeleted), message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute }) else {
                            continue
                        }
                        count += 1
                        transaction.updateMessage(id, update: { current in
                            return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags.union(.AlkuGramRetainedDeleted), forwardInfo: current.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: current.author?.id, text: current.text, attributes: current.attributes, media: current.media))
                        })
                    }
                    return (ids.map(\.id).min(), ids.count, count)
                }
                |> deliverOn(alkuGramArchiveQueue)
                disposable.set(chunk.start(next: { result in
                    tagged += result.tagged
                    if let minId = result.minId, result.count >= 1000, minId > 1 {
                        processPeer(index, namespaceIndex: namespaceIndex, upper: minId - 1)
                    } else {
                        processPeer(index, namespaceIndex: namespaceIndex + 1, upper: Int32.max - 1)
                    }
                }))
            }
            processPeer(0, namespaceIndex: 0, upper: Int32.max - 1)
        }))
        return disposable
    }
}

/// What the kept deleted messages hold, by kind and by chat; bytes are the media files they keep on disk.
public func alkuGramDeletedMessagesStats(account: Account) -> Signal<AlkuGramDeletedStats, NoError> {
    let mediaBox = account.postbox.mediaBox
    return account.postbox.transaction { transaction -> (entries: [(PeerId, AlkuGramDeletedCategory, [MediaResourceId])], peers: [EnginePeer.Id: EnginePeer]) in
        var entries: [(PeerId, AlkuGramDeletedCategory, [MediaResourceId])] = []
        var peers: [EnginePeer.Id: EnginePeer] = [:]
        for id in transaction.getMessageIdsWithLocalTag(.AlkuGramRetainedDeleted) {
            guard let message = transaction.getMessage(id) else {
                continue
            }
            entries.append((id.peerId, alkuGramDeletedCategory(message), alkuGramMessageResourceIds(message)))
            if peers[id.peerId] == nil, let peer = transaction.getPeer(id.peerId) {
                peers[id.peerId] = EnginePeer(peer)
            }
        }
        return (entries, peers)
    }
    |> deliverOn(alkuGramArchiveQueue)
    |> map { result -> AlkuGramDeletedStats in
        var stats = AlkuGramDeletedStats(byCategory: [:], byPeer: [:], peers: result.peers)
        var counted = Set<MediaResourceId>()
        for (peerId, category, resourceIds) in result.entries {
            var bytes: Int64 = 0
            for resourceId in resourceIds where !counted.contains(resourceId) {
                counted.insert(resourceId)
                if let path = mediaBox.completedResourcePath(id: resourceId) {
                    bytes += alkuGramFileSize(path)
                }
            }
            var usage = stats.byCategory[category] ?? AlkuGramDeletedUsage(count: 0, bytes: 0)
            usage.count += 1
            usage.bytes += bytes
            stats.byCategory[category] = usage
            var peerUsage = stats.byPeer[peerId] ?? [:]
            var peerCategoryUsage = peerUsage[category] ?? AlkuGramDeletedUsage(count: 0, bytes: 0)
            peerCategoryUsage.count += 1
            peerCategoryUsage.bytes += bytes
            peerUsage[category] = peerCategoryUsage
            stats.byPeer[peerId] = peerUsage
        }
        return stats
    }
}

/// Removes kept deleted messages of the given kinds (in `peerIds` only, when set) from this device, with their media
/// files. Only local data changes: the server deleted these messages already. Returns how many were removed.
public func alkuGramDeleteRetainedMessages(account: Account, categories: Set<AlkuGramDeletedCategory>, peerIds: Set<EnginePeer.Id>?) -> Signal<Int, NoError> {
    let mediaBox = account.postbox.mediaBox
    return account.postbox.transaction { transaction -> (count: Int, resources: [MediaResourceId]) in
        var ids: [MessageId] = []
        var resources: [MediaResourceId] = []
        for id in transaction.getMessageIdsWithLocalTag(.AlkuGramRetainedDeleted) {
            if let peerIds = peerIds, !peerIds.contains(id.peerId) {
                continue
            }
            guard let message = transaction.getMessage(id), message.attributes.contains(where: { $0 is RetainedDeletedMessageAttribute }) else {
                continue
            }
            guard categories.contains(alkuGramDeletedCategory(message)) else {
                continue
            }
            ids.append(id)
            resources.append(contentsOf: alkuGramMessageResourceIds(message))
        }
        if !ids.isEmpty {
            _internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: ids, deleteMedia: false)
        }
        return (ids.count, resources)
    }
    |> mapToSignal { result -> Signal<Int, NoError> in
        if result.resources.isEmpty {
            return .single(result.count)
        }
        return mediaBox.removeCachedResources(Array(Set(result.resources)), force: true)
        |> filter { _ in false }
        |> map { _ -> Int in 0 }
        |> then(.single(result.count))
    }
}
