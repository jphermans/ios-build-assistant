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


/// Resolved runtime route for the optional Fast Helper Model (planning and
/// swiftc -parse syntax repairs).
struct HelperModelRoute: Equatable {
    let provider: AIProviderKind
    let model: String
    let baseURL: String
    let token: String
    let isFree: Bool

    var key: String { "\(provider.rawValue)|\(model.lowercased())" }
    var label: String { "\(provider.rawValue)/\(model)" }
}

enum HelperModelResolver {
    /// Mirrors the coding agent's free-model heuristic so quota marks and
    /// provider-wide free-pool exhaustion apply to the helper as well.
    static func looksFree(provider: AIProviderKind, model: String, routing: AgentRoutingPlan) -> Bool {
        let lower = model.lowercased()
        if let catalogIDs = FreeLLMCatalogStore.freeModelIDs(for: provider) {
            return catalogIDs.contains(model)
        }
        if provider == .openRouter { return lower.hasSuffix(":free") || lower.contains(":free:") }
        guard provider.supportsFreeTierFallback else { return lower.contains(":free") }
        if routing.routerModels.contains(model) { return true }
        if UserDefaults.standard.bool(forKey: "ai.freeModelsOnly.v1") { return true }
        if provider.supportsRouterWithoutPricing { return true }
        if provider.hasFreeFlashOrFreeModels && (lower.contains("flash") || lower.contains("free")) { return true }
        return !model.isEmpty && model == provider.defaultModel
    }

    /// Resolves the configured helper model against saved API keys (or a
    /// keyless custom endpoint) and the FreeQuota ledger. Returns nil with a
    /// human-readable reason when the helper cannot be used; callers must fall
    /// back to the primary model/router without failing the run.
    static func resolve(settings: AISettings, primaryToken: String, routing: AgentRoutingPlan? = nil) -> (route: HelperModelRoute?, reason: String?) {
        guard let helper = settings.helperModel else { return (nil, "not configured") }
        if !helper.provider.modelSupportsChatEndpoint(helper.model) {
            return (nil, "model \(helper.model) does not support /chat/completions on \(helper.provider.rawValue) — choose a chat/coding helper model in Settings")
        }
        let plan = routing ?? AgentRoutingPlan.current(for: settings.provider)
        let primary = primaryToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = (AITokenStore.read(account: helper.provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let token = (helper.provider == settings.provider && !primary.isEmpty) ? primary : saved
        if helper.provider.requiresKey && token.isEmpty {
            return (nil, "no saved API key for \(helper.provider.rawValue)")
        }
        let isFree = looksFree(provider: helper.provider, model: helper.model, routing: plan)
        if !isFree {
            return (nil, "model \(helper.model) is not a free model — paid helper models are never used automatically")
        }
        if let block = FreeQuotaStore.exhaustion(provider: helper.provider, model: helper.model, isFree: isFree) {
            return (nil, "marked \(block.statusText()) for \(helper.label)")
        }
        let route = HelperModelRoute(provider: helper.provider, model: helper.model, baseURL: helper.baseURL, token: token, isFree: isFree)
        return (route, nil)
    }
}


/// Lightweight task classification for Fast/Heavy routing. Small localized
/// Edit with AI requests can run on the Fast Helper model; full generation and
/// complex/multi-file edits stay on the primary model and router.
enum HelperTaskRouting {
    struct EditClassification: Equatable {
        let isSmall: Bool
        let reason: String
    }

    static let complexKeywords: [String] = [
        "new screen", "new view", "new page", "new feature", "add a screen", "add a view", "add a page",
        "navigation", "navigator", "database", "swiftdata", "core data", "coredata", "persistence",
        "architect", "refactor", "rewrite", "restructure", "multi-file", "multiple screens", "multi screen",
        "full app", "leaderboard", "authentication", "login", "networking", "backend", "viewmodel",
        "state management", "add a tab", "tab bar", "onboarding", "api integration"
    ]

    /// Classifies an Edit with AI request as small when it is a short/localized
    /// request without multi-screen or architecture keywords, or when it targets
    /// at most two small Swift files.
    static func classifyEdit(prompt: String, fileCount: Int) -> EditClassification {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if let hit = complexKeywords.first(where: { lower.contains($0) }) {
            return EditClassification(isSmall: false, reason: "request mentions '\(hit)' — complex/multi-file edit stays on the primary model")
        }
        if trimmed.count <= 180 {
            return EditClassification(isSmall: true, reason: "short localized request (\(trimmed.count) characters) can use the Fast Helper")
        }
        if fileCount <= 2 && trimmed.count <= 260 {
            return EditClassification(isSmall: true, reason: "targets at most two Swift files — localized edit can use the Fast Helper")
        }
        return EditClassification(isSmall: false, reason: "long or broad request (\(trimmed.count) characters) stays on the primary model")
    }
}
