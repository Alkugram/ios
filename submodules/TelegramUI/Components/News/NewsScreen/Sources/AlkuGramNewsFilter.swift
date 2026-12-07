import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

// AlkuGram: News's own channel filters, applied to the rows of both feeds on the device.
//
// Until 13.5 they filtered the channels of the local Added feed (`LocalChannelsFeedContext`), which upstream removed
// when News moved to the server's `news_feed`. The choices are stored as before (same keys), and the posts of a
// filtered channel are left out of For you and Added as their rows are built.

private let alkuGramNewsHideArchivedKey = "alkugram.newsHideArchived"
private let alkuGramNewsExcludedChannelsKey = "alkugram.newsExcludedChannels"

/// Whether News leaves out the posts of channels in the archive (the "…" menu in News).
let alkuGramNewsHidesArchivedChannels = ValuePromise<Bool>(UserDefaults.standard.bool(forKey: alkuGramNewsHideArchivedKey), ignoreRepeated: true)

func alkuGramSetNewsHidesArchivedChannels(_ value: Bool) {
    UserDefaults.standard.set(value, forKey: alkuGramNewsHideArchivedKey)
    alkuGramNewsHidesArchivedChannels.set(value)
}

func alkuGramNewsHidesArchivedChannelsValue() -> Bool {
    return UserDefaults.standard.bool(forKey: alkuGramNewsHideArchivedKey)
}

private func alkuGramNewsStoredExcludedChannels() -> Set<Int64> {
    return Set((UserDefaults.standard.array(forKey: alkuGramNewsExcludedChannelsKey) as? [NSNumber] ?? []).map { $0.int64Value })
}

/// Channels removed from News by "Remove from News" in a post's menu (peer ids, `toInt64()`).
let alkuGramNewsExcludedChannels = ValuePromise<Set<Int64>>(alkuGramNewsStoredExcludedChannels(), ignoreRepeated: true)

func alkuGramSetNewsChannelExcluded(_ peerId: EnginePeer.Id, excluded: Bool) {
    var ids = alkuGramNewsStoredExcludedChannels()
    if excluded {
        ids.insert(peerId.toInt64())
    } else {
        ids.remove(peerId.toInt64())
    }
    UserDefaults.standard.set(ids.map { NSNumber(value: $0) }, forKey: alkuGramNewsExcludedChannelsKey)
    alkuGramNewsExcludedChannels.set(ids)
}

/// The channels whose posts News leaves out now: the removed ones, and the archive's while archived channels are hidden.
final class AlkuGramNewsFilter {
    private(set) var hiddenPeerIds = Set<EnginePeer.Id>()
    var updated: (() -> Void)?
    private var disposable: Disposable?

    init(context: AccountContext) {
        let archivedChannels = alkuGramNewsHidesArchivedChannels.get()
        |> mapToSignal { hidesArchived -> Signal<Set<EnginePeer.Id>, NoError> in
            guard hidesArchived else {
                return .single(Set())
            }
            return context.engine.messages.chatListPeers(group: .archive, filterPredicate: nil, count: 500)
            |> map { peers, _ -> Set<EnginePeer.Id> in
                var result = Set<EnginePeer.Id>()
                for peer in peers {
                    if case let .channel(channel) = peer, case .broadcast = channel.info {
                        result.insert(channel.id)
                    }
                }
                return result
            }
        }
        self.disposable = (combineLatest(archivedChannels, alkuGramNewsExcludedChannels.get())
        |> map { archived, excluded -> Set<EnginePeer.Id> in
            var result = archived
            for id in excluded {
                result.insert(EnginePeer.Id(id))
            }
            return result
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] hidden in
            guard let self, self.hiddenPeerIds != hidden else {
                return
            }
            self.hiddenPeerIds = hidden
            self.updated?()
        })
    }

    deinit {
        self.disposable?.dispose()
    }

    func shows(_ entry: EngineFeedEntry) -> Bool {
        return self.hiddenPeerIds.isEmpty || !self.hiddenPeerIds.contains(entry.peerId)
    }
}
