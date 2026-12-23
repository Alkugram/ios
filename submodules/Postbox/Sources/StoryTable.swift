import Foundation

final class StoryTable: Table {
    enum Event {
        case updated(id: StoryId)
    }
    
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: false)
    }
    
    private let sharedKey = ValueBoxKey(length: 8 + 4)
    
    private func key(_ key: StoryId) -> ValueBoxKey {
        self.sharedKey.setInt64(0, value: key.peerId.toInt64())
        self.sharedKey.setInt32(8, value: key.id)
        return self.sharedKey
    }
    
    public func get(id: StoryId) -> CodableEntry? {
        if let value = self.valueBox.get(self.table, key: self.key(id)) {
            return CodableEntry(data: value.makeData())
        } else {
            return nil
        }
    }
    
    /// AlkuGram: where a story the author deleted keeps its last contents: the story's key and one more byte.
    private func retainedKey(_ key: StoryId) -> ValueBoxKey {
        let result = ValueBoxKey(length: 8 + 4 + 1)
        result.setInt64(0, value: key.peerId.toInt64())
        result.setInt32(8, value: key.id)
        result.setInt8(12, value: 1)
        return result
    }
    
    public func set(id: StoryId, value: CodableEntry, events: inout [Event]) {
        let current = self.get(id: id)
        #if !ALKUGRAM_APPSTORE
        // AlkuGram: a deleted story is stored as an empty entry; its contents are kept beside it first.
        if value.data.isEmpty, let current, !current.data.isEmpty {
            self.valueBox.set(self.table, key: self.retainedKey(id), value: MemoryBuffer(data: current.data))
        }
        #endif
        if current != value {
            self.valueBox.set(self.table, key: self.key(id), value: MemoryBuffer(data: value.data))
            events.append(.updated(id: id))
        }
    }
    
    /// AlkuGram: every story stored for `peerId`, by id. Stories are never removed from this table, so this includes
    /// stories that expired; a story the author deleted comes with `isDeleted` and the contents it had before.
    func getAll(peerId: PeerId) -> [(id: Int32, entry: CodableEntry, isDeleted: Bool)] {
        let start = ValueBoxKey(length: 8 + 4)
        start.setInt64(0, value: peerId.toInt64())
        start.setInt32(8, value: 0)
        let end = ValueBoxKey(length: 8 + 4)
        end.setInt64(0, value: peerId.toInt64())
        end.setInt32(8, value: Int32.max)
        var ids: [Int32] = []
        var current: [Int32: Data] = [:]
        var retained: [Int32: Data] = [:]
        self.valueBox.range(self.table, start: start.predecessor, end: end.successor, values: { key, value in
            let id = key.getInt32(8)
            if key.length == 8 + 4 {
                ids.append(id)
                current[id] = value.makeData()
            } else if key.length == 8 + 4 + 1 {
                retained[id] = value.makeData()
            }
            return true
        }, limit: 0)
        var result: [(id: Int32, entry: CodableEntry, isDeleted: Bool)] = []
        for id in ids {
            guard let data = current[id] else {
                continue
            }
            if data.isEmpty {
                if let kept = retained[id], !kept.isEmpty {
                    result.append((id, CodableEntry(data: kept), true))
                }
            } else {
                result.append((id, CodableEntry(data: data), false))
            }
        }
        return result
    }
    
    override func clearMemoryCache() {
    }
    
    override func beforeCommit() {
    }
}
