import Foundation

/// Persistent per-provider free model router configuration.
/// The user chooses which free models the router may switch between, in order.
enum FreeModelRouterStore {
    private static let storageKey = "ai.freeModelRouter.v1"
    private static let enabledKey = "ai.autoSwitchFreeModels.v1"

    static var isEnabled: Bool {
        (UserDefaults.standard.object(forKey: enabledKey) as? Bool) ?? true
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
    }

    static func routes(for provider: AIProviderKind) -> [String] {
        loadAll()[provider.rawValue] ?? []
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
        UserDefaults.standard.set(all, forKey: storageKey)
    }

    private static func loadAll() -> [String: [String]] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

/// Routing plan for one agent run. The selected model is always tried first;
/// on a routable failure the agent switches through `routerModels` in order.
struct AgentRoutingPlan {
    let enabled: Bool
    let routerModels: [String]

    static func current(for provider: AIProviderKind) -> AgentRoutingPlan {
        AgentRoutingPlan(enabled: FreeModelRouterStore.isEnabled, routerModels: FreeModelRouterStore.routes(for: provider))
    }

    var isActive: Bool { enabled && !routerModels.isEmpty }
}
