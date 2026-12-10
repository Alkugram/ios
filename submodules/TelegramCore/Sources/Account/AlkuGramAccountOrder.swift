import Foundation
import Postbox
import SwiftSignalKit

/// AlkuGram: puts the logged-in accounts in the given order (the order the app lists them in: Settings, the account
/// switcher). Each record's sort order becomes its index in `orderedIds`; a record left out keeps its own order after
/// them. New accounts still go to the end (`switchToAuthorizedAccount` takes the largest order plus one).
public func alkuGramUpdateAccountOrder(accountManager: AccountManager<TelegramAccountManagerTypes>, orderedIds: [AccountRecordId]) -> Signal<Never, NoError> {
    return accountManager.transaction { transaction -> Void in
        let records = transaction.getRecords()
        var nextOrder = Int32(orderedIds.count)
        var orderById: [AccountRecordId: Int32] = [:]
        for (index, id) in orderedIds.enumerated() {
            orderById[id] = Int32(index)
        }
        for record in records {
            let order: Int32
            if let value = orderById[record.id] {
                order = value
            } else {
                order = nextOrder
                nextOrder += 1
            }
            transaction.updateRecord(record.id, { current in
                guard let current else {
                    return nil
                }
                var attributes = current.attributes.filter { attribute in
                    if case .sortOrder = attribute {
                        return false
                    }
                    return true
                }
                attributes.append(.sortOrder(AccountSortOrderAttribute(order: order)))
                return AccountRecord(id: current.id, attributes: attributes, temporarySessionId: current.temporarySessionId)
            })
        }
    }
    |> ignoreValues
}
