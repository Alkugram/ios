import Foundation
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

#if !ALKUGRAM_APPSTORE
/// AlkuGram: sends a raw TL request built by the plugin runtime (TelegramUI's AlkuGramApi). Since 13.1
/// `Network.request` and the TelegramApi types are internal to TelegramCore, so the request and its answer
/// cross as bytes: `body` is the serialized function, `parse` reads the answer's serialized result.
public extension Network {
    func alkuGramRawRequest<T>(name: String, body: Data, parse: @escaping (Data) -> T?) -> Signal<T, MTRpcError> {
        let function = FunctionDescription.alkuGramRawRequest(name: name)
        let decode = DeserializeFunctionResponse<T> { buffer in
            return parse(buffer.makeData())
        }
        return self.request((function, Buffer(data: body), decode))
    }
}
#endif
