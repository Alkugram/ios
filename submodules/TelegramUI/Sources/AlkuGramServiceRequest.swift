import Foundation
import SwiftSignalKit

/// AlkuGram: JSON requests to the AlkuGram service on the VPS (stats, crash reports). It used to live in the crypto
/// Stars shop screen, which is removed; the service and its base URL stay.
let alkuGramStarsShopBaseUrl = "https://push.alkugram.lol/shop"

func shopRequest(_ method: String, _ path: String, body: [String: Any]? = nil, headers: [String: String] = [:]) -> Signal<[String: Any], String> {
    return Signal { subscriber in
        guard let url = URL(string: alkuGramStarsShopBaseUrl + path) else {
            subscriber.putError("bad url")
            return EmptyDisposable
        }
        var request = URLRequest(url: url, timeoutInterval: 20.0)
        request.httpMethod = method
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let body, let data = try? JSONSerialization.data(withJSONObject: body) {
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let task = URLSession.shared.dataTask(with: request, completionHandler: { data, response, error in
            if let error {
                subscriber.putError(error.localizedDescription)
                return
            }
            let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
                subscriber.putError((object["detail"] as? String) ?? "HTTP \(status)")
                return
            }
            subscriber.putNext(object)
            subscriber.putCompletion()
        })
        task.resume()
        return ActionDisposable {
            task.cancel()
        }
    }
}

