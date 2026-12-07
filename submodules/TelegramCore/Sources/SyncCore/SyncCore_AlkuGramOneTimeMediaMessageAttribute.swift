import Foundation
import Postbox

/// AlkuGram: marks a kept self-destructing message (view-once or short-timer media). The timer attributes are dropped
/// when the message is kept, so this is what still tells the storage screen that its media was one-time.
public class AlkuGramOneTimeMediaMessageAttribute: MessageAttribute {
    public init() {
    }
    
    required public init(decoder: PostboxDecoder) {
    }
    
    public func encode(_ encoder: PostboxEncoder) {
    }
}

public extension Message {
    /// AlkuGram: view-once or short-timer media, whether its timer is still running or it was kept after expiring.
    var alkuGramIsOneTimeMedia: Bool {
        if self.attributes.contains(where: { $0 is AlkuGramOneTimeMediaMessageAttribute }) {
            return true
        }
        return self.containsSecretMedia
    }
}
