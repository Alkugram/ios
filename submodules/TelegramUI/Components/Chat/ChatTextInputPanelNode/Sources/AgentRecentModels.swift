import Foundation
import TelegramCore

/// The models last picked for a provider, newest first, kept on this device: what the model menu lists above the rest of
/// the catalog.
struct AgentRecentModels {
    static let limit = 4

    private struct Stored: Codable {
        let id: String
        let name: String
        let description: String?
        let effortSupported: Bool
    }

    private let key: String

    init(accountPeerId: EnginePeer.Id, provider: String) {
        self.key = "alkugram.agentRecentModels.\(accountPeerId.toInt64()).\(provider)"
    }

    var models: [EngineAgentModel] {
        guard let data = UserDefaults.standard.data(forKey: self.key), let stored = try? JSONDecoder().decode([Stored].self, from: data) else {
            return []
        }
        return stored.map { EngineAgentModel(id: $0.id, name: $0.name, description: $0.description, iconEmojiId: nil, effortSupported: $0.effortSupported) }
    }

    func add(_ model: EngineAgentModel) {
        var models = self.models.filter { $0.id != model.id }
        models.insert(model, at: 0)
        let stored = models.prefix(Self.limit).map { Stored(id: $0.id, name: $0.name, description: $0.description, effortSupported: $0.effortSupported) }
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: self.key)
        }
    }

    /// The menu's Recent rows: the model in use, then the picks before it.
    func shown(current: EngineAgentModel?) -> [EngineAgentModel] {
        var result: [EngineAgentModel] = []
        if let current {
            result.append(current)
        }
        result.append(contentsOf: self.models.filter { $0.id != current?.id })
        return Array(result.prefix(Self.limit))
    }
}
