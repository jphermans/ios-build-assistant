import Foundation

/// Persistent per-provider free model router configuration.
/// The user chooses which free models the router may switch between, in order.
enum FreeModelRouterStore {
    private static let storageKey = "ai.freeModelRouter.v1"
    private static let enabledKey = "ai.autoSwitchFreeModels.v1"
    private static let crossProviderKey = "ai.crossProviderFreeModels.v1"

    static var isEnabled: Bool {
        (UserDefaults.standard.object(forKey: enabledKey) as? Bool) ?? true
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    /// When the current provider runs out of free tokens, allow the agent to
    /// try free models from other providers that have a saved API key.
    static var crossProviderEnabled: Bool {
        (UserDefaults.standard.object(forKey: crossProviderKey) as? Bool) ?? true
    }

    static func setCrossProviderEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: crossProviderKey)
    }

    static func routes(for provider: AIProviderKind) -> [String] {
        loadAll()[provider.rawValue] ?? []
    }

    static func providersWithRoutes() -> [AIProviderKind] {
        let all = loadAll()
        return AIProviderKind.allCases.filter { !(all[$0.rawValue] ?? []).isEmpty }
    }

    static func saveRoutes(_ routes: [String], for provider: AIProviderKind) {
        var all = loadAll()
        var seen = Set<String>()
        let cleaned = routes.compactMap { raw -> String? in
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return id
        }
        if cleaned.isEmpty {
            all.removeValue(forKey: provider.rawValue)
        } else {
            all[provider.rawValue] = cleaned
        }
        saveAll(all)
    }

    private static func loadAll() -> [String: [String]] {
        // Current format: JSON Data. If a previous build saved the dictionary
        // directly, migrate it to Data so routes survive reopening Settings.
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) {
            return decoded
        }
        if let legacy = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String]] {
            saveAll(legacy)
            return legacy
        }
        return [:]
    }

    private static func saveAll(_ all: [String: [String]]) {
        guard let data = try? JSONEncoder().encode(all) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

/// Routing plan for one agent run. The selected model is always tried first;
/// on a routable failure the agent switches through `routerModels` in order,
/// then — when cross-provider fallback is enabled — through free models on
/// other providers that have a saved key and free quota left.
struct AgentRoutingPlan {
    let enabled: Bool
    let routerModels: [String]
    let crossProviderEnabled: Bool

    static func current(for provider: AIProviderKind) -> AgentRoutingPlan {
        AgentRoutingPlan(
            enabled: FreeModelRouterStore.isEnabled,
            routerModels: FreeModelRouterStore.routes(for: provider),
            crossProviderEnabled: FreeModelRouterStore.crossProviderEnabled
        )
    }

    var isActive: Bool { enabled }
}
