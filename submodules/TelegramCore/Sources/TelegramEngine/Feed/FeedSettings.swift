import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// The account's News settings (`feedSettings`), the same on all its devices.
public struct EngineFeedSettings: Codable, Equatable {
    /// Whether the Added feed takes archived channels.
    public var includesArchive: Bool
    /// The folders whose channels the Added feed takes; empty for every channel.
    public var filterIds: [Int32]
    /// The tab News opens on: Added, or For You.
    public var opensAdded: Bool
    public var isExpanded: Bool
    /// The language For You posts are translated into; nil while the translation is off.
    public var translateToLang: String?
    /// The languages that are not translated; nil while the server has no list yet.
    public var doNotTranslateLangs: [String]?

    public init(includesArchive: Bool, filterIds: [Int32], opensAdded: Bool, isExpanded: Bool, translateToLang: String?, doNotTranslateLangs: [String]?) {
        self.includesArchive = includesArchive
        self.filterIds = filterIds
        self.opensAdded = opensAdded
        self.isExpanded = isExpanded
        self.translateToLang = translateToLang
        self.doNotTranslateLangs = doNotTranslateLangs
    }

    /// What the feed is before the server's first answer.
    public static let initial = EngineFeedSettings(includesArchive: true, filterIds: [], opensAdded: false, isExpanded: false, translateToLang: nil, doNotTranslateLangs: nil)
}

/// A channel hidden from For You (`feed.getHiddenChannels`), newest first.
public struct EngineFeedHiddenChannel: Equatable {
    public let peer: EnginePeer
    public let subscriberCount: Int32?
    public let hiddenAt: Int32
}

public struct EngineFeedHiddenChannels: Equatable {
    /// All of them; under a query, those that match.
    public let count: Int32
    public let items: [EngineFeedHiddenChannel]
    /// nil at the end of the list.
    public let nextOffset: String?
}

public enum EngineFeedHideChannelError: Error, Equatable {
    /// `HIDDEN_CHANNELS_LIMIT`: too many are hidden already.
    case limitExceeded
    case generic
}

public enum EngineFeedTranslationError: Error, Equatable {
    /// The server takes no more of them now (a quota, Premium, a flood wait): not asked again in this session.
    case refused
    case generic
}

#if TELEGRAM_NEWS_FEED_API
extension EngineFeedSettings {
    init(apiSettings: Api.FeedSettings) {
        switch apiSettings {
        case let .feedSettings(data):
            self.init(
                includesArchive: (data.flags & (1 << 0)) == 0,
                filterIds: data.filterIds,
                opensAdded: (data.flags & (1 << 1)) != 0,
                isExpanded: (data.flags & (1 << 4)) != 0,
                translateToLang: data.forYouTranslateToLang.flatMap { $0.isEmpty ? nil : $0 },
                doNotTranslateLangs: data.forYouDoNotTranslateLangs
            )
        }
    }
}
#endif

func storeFeedSettings(transaction: Transaction, settings: EngineFeedSettings) {
    let entryId = feedSettingsEntryId()
    if transaction.retrieveItemCacheEntry(id: entryId)?.get(EngineFeedSettings.self) == settings {
        return
    }
    if let entry = CodableEntry(settings) {
        transaction.putItemCacheEntry(id: entryId, entry: entry)
    }
}

/// The stored settings and their changes; nil before the server's first answer.
func _internal_feedSettings(postbox: Postbox) -> Signal<EngineFeedSettings?, NoError> {
    let key = PostboxViewKey.cachedItem(feedSettingsEntryId())
    return postbox.combinedView(keys: [key])
    |> map { views -> EngineFeedSettings? in
        return (views.views[key] as? CachedItemView)?.value?.get(EngineFeedSettings.self)
    }
    |> distinctUntilChanged
}

#if TELEGRAM_NEWS_FEED_API
/// Sends a settings request and stores its answer. `update` is applied to the stored settings at once and stays on a
/// failure, as the choice was made here: the next answer of the server settles it. False when the request failed.
private func requestFeedSettings(postbox: Postbox, network: Network, call: String, update: @escaping (inout EngineFeedSettings) -> Void, request: (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.FeedSettings>)) -> Signal<Bool, NoError> {
    return postbox.transaction { transaction -> Void in
        var settings = transaction.retrieveItemCacheEntry(id: feedSettingsEntryId())?.get(EngineFeedSettings.self) ?? .initial
        update(&settings)
        storeFeedSettings(transaction: transaction, settings: settings)
    }
    |> mapToSignal { _ -> Signal<Bool, NoError> in
        return network.request(request)
        |> map(Optional.init)
        |> `catch` { error -> Signal<Api.FeedSettings?, NoError> in
            Logger.shared.log("News", "\(call): \(error.errorDescription ?? "error")")
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Bool, NoError> in
            guard let result else {
                return .single(false)
            }
            return postbox.transaction { transaction -> Bool in
                storeFeedSettings(transaction: transaction, settings: EngineFeedSettings(apiSettings: result))
                return true
            }
        }
    }
}
#endif

func _internal_refreshFeedSettings(account: Account) -> Signal<Never, NoError> {
#if TELEGRAM_NEWS_FEED_API
    let postbox = account.postbox
    return account.network.request(Api.functions.feed.getSettings())
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.FeedSettings?, NoError> in
        Logger.shared.log("News", "getSettings: \(error.errorDescription ?? "error")")
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard let result else {
            return .complete()
        }
        return postbox.transaction { transaction -> Void in
            storeFeedSettings(transaction: transaction, settings: EngineFeedSettings(apiSettings: result))
        }
        |> ignoreValues
    }
#else
    return .complete()
#endif
}

func _internal_setFeedOpensAdded(account: Account, value: Bool) -> Signal<Bool, NoError> {
#if TELEGRAM_NEWS_FEED_API
    return requestFeedSettings(postbox: account.postbox, network: account.network, call: "setSelectedTab", update: { $0.opensAdded = value }, request: Api.functions.feed.setSelectedTab(openAdded: value ? .boolTrue : .boolFalse))
#else
    return .single(false)
#endif
}

func _internal_setFeedIsExpanded(account: Account, value: Bool) -> Signal<Bool, NoError> {
#if TELEGRAM_NEWS_FEED_API
    return requestFeedSettings(postbox: account.postbox, network: account.network, call: "setExpandedView", update: { $0.isExpanded = value }, request: Api.functions.feed.setExpandedView(expandedView: value ? .boolTrue : .boolFalse))
#else
    return .single(false)
#endif
}

/// The languages always go: the server keeps its saved list when they are absent.
func _internal_setForYouFeedTranslation(account: Account, toLang: String?, doNotTranslateLangs: [String]) -> Signal<Bool, NoError> {
#if TELEGRAM_NEWS_FEED_API
    var flags: Int32 = 1 << 1
    if toLang != nil {
        flags |= 1 << 0
    }
    return requestFeedSettings(postbox: account.postbox, network: account.network, call: "setForYouSettings", update: { settings in
        settings.translateToLang = toLang
        settings.doNotTranslateLangs = doNotTranslateLangs
    }, request: Api.functions.feed.setForYouSettings(flags: flags, translateToLang: toLang, doNotTranslateLangs: doNotTranslateLangs))
#else
    return .single(false)
#endif
}

/// Which channels the Added feed takes. They are saved with a page of the feed (`feed.getFeed.settings`): the smallest
/// one is asked, and its posts are not used. An empty `filterIds` means every channel.
func _internal_setAddedFeedSources(account: Account, includesArchive: Bool, filterIds: [Int32]) -> Signal<Bool, NoError> {
#if TELEGRAM_NEWS_FEED_API
    let postbox = account.postbox
    let network = account.network
    return postbox.transaction { transaction -> Void in
        var settings = transaction.retrieveItemCacheEntry(id: feedSettingsEntryId())?.get(EngineFeedSettings.self) ?? .initial
        settings.includesArchive = includesArchive
        settings.filterIds = filterIds
        storeFeedSettings(transaction: transaction, settings: settings)
    }
    |> mapToSignal { _ -> Signal<Bool, NoError> in
        var settingsFlags: Int32 = 1 << 1
        if !includesArchive {
            settingsFlags |= 1 << 0
        }
        return network.request(Api.functions.feed.getFeed(flags: 1 << 4, filterId: 0, settings: .feedSourcesSettings(.init(flags: settingsFlags, filterIds: filterIds)), offsetPosition: nil, addOffset: 0, limit: 1, maxPosition: nil, minPosition: nil, hash: 0))
        |> map(Optional.init)
        |> `catch` { error -> Signal<Api.feed.FeedMessages?, NoError> in
            Logger.shared.log("News", "getFeed with settings: \(error.errorDescription ?? "error")")
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Bool, NoError> in
            guard let result else {
                return .single(false)
            }
            return postbox.transaction { transaction -> Bool in
                storeFeedSettings(transaction: transaction, settings: feedSettings(in: result))
                return true
            }
        }
    }
#else
    return .single(false)
#endif
}

/// Hides a channel's posts from For You, or shows them again.
func _internal_setFeedChannelHidden(account: Account, peerId: PeerId, isHidden: Bool) -> Signal<Never, EngineFeedHideChannelError> {
#if TELEGRAM_NEWS_FEED_API
    return account.postbox.transaction { transaction -> Api.InputChannel? in
        return transaction.getPeer(peerId).flatMap(apiInputChannel)
    }
    |> castError(EngineFeedHideChannelError.self)
    |> mapToSignal { inputChannel -> Signal<Never, EngineFeedHideChannelError> in
        guard let inputChannel else {
            return .fail(.generic)
        }
        return account.network.request(Api.functions.feed.setChannelHidden(channel: inputChannel, hidden: isHidden ? .boolTrue : .boolFalse))
        |> mapError { error -> EngineFeedHideChannelError in
            Logger.shared.log("News", "setChannelHidden: \(error.errorDescription ?? "error")")
            return error.errorDescription == "HIDDEN_CHANNELS_LIMIT" ? .limitExceeded : .generic
        }
        |> ignoreValues
    }
#else
    return .fail(.generic)
#endif
}

func _internal_feedHiddenChannels(account: Account, query: String?, offset: String, limit: Int32) -> Signal<EngineFeedHiddenChannels?, NoError> {
#if TELEGRAM_NEWS_FEED_API
    let postbox = account.postbox
    let accountPeerId = account.peerId
    return account.network.request(Api.functions.feed.getHiddenChannels(flags: query == nil ? 0 : (1 << 0), query: query, offset: offset, limit: limit))
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.feed.HiddenChannels?, NoError> in
        Logger.shared.log("News", "getHiddenChannels: \(error.errorDescription ?? "error")")
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<EngineFeedHiddenChannels?, NoError> in
        guard case let .hiddenChannels(data) = result else {
            return .single(nil)
        }
        return postbox.transaction { transaction -> EngineFeedHiddenChannels? in
            let peers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: peers)
            var subscriberCounts: [PeerId: Int32] = [:]
            for chat in data.chats {
                if case let .channel(channel) = chat, let count = channel.participantsCount {
                    subscriberCounts[chat.peerId] = count
                }
            }
            let items = data.items.compactMap { item -> EngineFeedHiddenChannel? in
                switch item {
                case let .hiddenChannel(item):
                    guard let peer = transaction.getPeer(item.peer.peerId) else {
                        return nil
                    }
                    return EngineFeedHiddenChannel(peer: EnginePeer(peer), subscriberCount: subscriberCounts[peer.id], hiddenAt: item.hiddenAt)
                }
            }
            return EngineFeedHiddenChannels(count: data.count, items: items, nextOffset: data.nextOffset.isEmpty || data.items.isEmpty ? nil : data.nextOffset)
        }
    }
#else
    return .single(nil)
#endif
}

/// Translates stored posts with `feed.translatePosts` and keeps each translation with its message, as a chat's
/// translation does (`TranslationMessageAttribute`). The value is the posts that got one: a post missing there has none
/// (an empty or unchanged text) and is not worth asking again.
func _internal_translateFeedPosts(account: Account, ids: [MessageId], toLang: String) -> Signal<Set<MessageId>, EngineFeedTranslationError> {
#if TELEGRAM_NEWS_FEED_API
    let postbox = account.postbox
    return postbox.transaction { transaction -> [(MessageId, Api.InputFeedPost)] in
        return ids.compactMap { id -> (MessageId, Api.InputFeedPost)? in
            guard id.namespace == Namespaces.Message.Cloud, let inputPeer = transaction.getPeer(id.peerId).flatMap(apiInputPeer) else {
                return nil
            }
            return (id, .inputFeedPost(.init(peer: inputPeer, msgId: id.id)))
        }
    }
    |> castError(EngineFeedTranslationError.self)
    |> mapToSignal { posts -> Signal<Set<MessageId>, EngineFeedTranslationError> in
        guard !posts.isEmpty else {
            return .single([])
        }
        return account.network.request(Api.functions.feed.translatePosts(posts: posts.map(\.1), toLang: toLang), automaticFloodWait: false)
        |> mapError { error -> EngineFeedTranslationError in
            let description = error.errorDescription ?? ""
            Logger.shared.log("News", "translatePosts: \(description)")
            return ["QUOTA", "PREMIUM", "FLOOD"].contains(where: description.contains) ? .refused : .generic
        }
        |> mapToSignal { result -> Signal<Set<MessageId>, EngineFeedTranslationError> in
            guard case let .translateResult(data) = result else {
                return .single([])
            }
            return postbox.transaction { transaction -> Set<MessageId> in
                var translated = Set<MessageId>()
                for (index, item) in data.result.enumerated() where index < posts.count {
                    guard case let .textWithEntities(textData) = item, !textData.text.isEmpty else {
                        continue
                    }
                    let id = posts[index].0
                    let attribute = TranslationMessageAttribute(text: textData.text, entities: messageTextEntitiesFromApiEntities(textData.entities), toLang: toLang)
                    transaction.updateMessage(id, update: { currentMessage in
                        guard currentMessage.text != textData.text else {
                            return .skip
                        }
                        translated.insert(id)
                        var attributes = currentMessage.attributes.filter { !($0 is TranslationMessageAttribute) }
                        attributes.append(attribute)
                        return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                    })
                }
                return translated
            }
            |> castError(EngineFeedTranslationError.self)
        }
    }
#else
    return .fail(.generic)
#endif
}
