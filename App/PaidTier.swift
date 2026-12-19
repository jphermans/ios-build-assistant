import Foundation

/// A paid model the user may choose when every free model/provider is out of
/// tokens. The token is already-resolved for the chosen provider and is never
/// shown in the confirmation UI.
struct PaidTierOption: Identifiable {
    let id: String
    let provider: AIProviderKind
    let model: String
    let baseURL: String
    let token: String
    let note: String

    var label: String { "\(provider.rawValue) · \(model)" }
}

struct PaidTierPrompt: Identifiable {
    let id = UUID()
    let reason: String
    let options: [PaidTierOption]
}

/// A paid provider/model the user explicitly added in AI Settings. The list is
/// ordered: when free tiers are exhausted the paid-tier picker offers these
/// configured tiers in this order. Provider API tokens are never stored here —
/// they stay in the protected token file keyed by provider.
struct PaidTierConfig: Codable, Equatable, Identifiable {
    var id: String
    var provider: AIProviderKind
    var model: String

    var label: String { "\(provider.rawValue) · \(model)" }
}

enum PaidTierStore {
    static let storageKey = "ai.paidTiers.v1"
    static let autoAfterFreeKey = "ai.autoPaidAfterFree.v1"

    /// When enabled and at least one paid tier is configured, the router uses
    /// the first available configured paid tier automatically after every free
    /// model/provider is exhausted instead of asking each time. Off by default
    /// so paid usage always requires consent unless the user opts in.
    static var autoAfterFreeEnabled: Bool {
        UserDefaults.standard.bool(forKey: autoAfterFreeKey)
    }

    static func setAutoAfterFreeEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoAfterFreeKey)
    }

    static func load() -> [PaidTierConfig] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([PaidTierConfig].self, from: data) else {
            return []
        }
        return normalize(decoded)
    }

    static func save(_ tiers: [PaidTierConfig]) {
        guard let data = try? JSONEncoder().encode(normalize(tiers)) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    @discardableResult
    static func add(provider: AIProviderKind, model: String) -> PaidTierConfig? {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty, provider != .custom else { return nil }
        var tiers = load()
        guard !tiers.contains(where: { $0.provider == provider && $0.model.lowercased() == trimmedModel.lowercased() }) else {
            return nil
        }
        let config = PaidTierConfig(id: UUID().uuidString.lowercased(), provider: provider, model: trimmedModel)
        tiers.append(config)
        save(tiers)
        return config
    }

    static func remove(id: String) {
        save(load().filter { $0.id != id })
    }

    static func move(from index: Int, to target: Int) {
        var tiers = load()
        guard tiers.indices.contains(index), tiers.indices.contains(target), index != target else { return }
        tiers.swapAt(index, target)
        save(tiers)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    private static func normalize(_ tiers: [PaidTierConfig]) -> [PaidTierConfig] {
        var seen = Set<String>()
        var result: [PaidTierConfig] = []
        for tier in tiers {
            let model = tier.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty, tier.provider != .custom else { continue }
            let key = "\(tier.provider.rawValue)|\(model.lowercased())"
            guard seen.insert(key).inserted else { continue }
            result.append(PaidTierConfig(id: tier.id.isEmpty ? UUID().uuidString.lowercased() : tier.id, provider: tier.provider, model: model))
        }
        return result
    }
}
