import Foundation
import Postbox

/// AlkuGram: called with (user ID, "MM.YYYY") whenever the server's peer settings carry a user's registration month
/// (new chats with non-contacts, a non-contact's full info). The app forwards anonymized pairs to refine its ID → date
/// estimate. Set once at startup; called on Postbox's queue, so the handler must only enqueue.
public var alkuGramRegistrationMonthSeen: ((Int64, String) -> Void)?

func alkuGramReportRegistrationMonth(peerId: PeerId, settings: PeerStatusSettings) {
    guard peerId.namespace == Namespaces.Peer.CloudUser, let month = settings.registrationDate, !month.isEmpty, let handler = alkuGramRegistrationMonthSeen else {
        return
    }
    handler(peerId.id._internalGetInt64Value(), month)
}
