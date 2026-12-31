import Foundation

/// Standard local model servers that speak the OpenAI-compatible API. They
/// get their standard endpoint filled in automatically when chosen.
enum CompatibleProviderPreset: String, CaseIterable, Identifiable {
    case lmStudio = "LM Studio"
    case ollama = "Ollama"

    var id: String { rawValue }

    /// The server's standard endpoint on this Mac.
    var standardBaseURL: String {
        switch self {
        case .lmStudio: return "http://localhost:1234/v1"
        case .ollama: return "http://localhost:11434/v1"
        }
    }

    /// The local port the server listens on by default.
    var standardPort: Int? {
        switch self {
        case .lmStudio: return 1234
        case .ollama: return 11434
        }
    }

    /// The preset matching a base URL's host/port (LM Studio and Ollama's
    /// standard local endpoints), so typed URLs get the right name.
    static func matching(baseURL: String) -> CompatibleProviderPreset? {
        var candidate = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty { return nil }
        if !candidate.contains("://") { candidate = "http://\(candidate)" }
        guard let url = URL(string: candidate), let host = url.host?.lowercased() else { return nil }
        guard host == "localhost" || host == "::1" || host == "0.0.0.0" || host.hasPrefix("127.") else { return nil }
        let port = url.port
        return allCases.first { $0.standardPort == port }
    }
}

/// A user-defined OpenAI-compatible endpoint (LM Studio, Ollama, vLLM,
/// LiteLLM, an Azure-style proxy, a gateway, …). Secrets are never stored in
/// this model: the API key lives in the protected SQLite tokens table under
/// `AITokenStore.account(provider: .custom, baseURL:)` so each endpoint can
/// have its own key.
struct OpenAICompatibleProvider: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var baseURL: String
    var defaultModel: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedModel: String {
        defaultModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var normalizedBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    var displayName: String {
        trimmedName.isEmpty ? normalizedBaseURL : trimmedName
    }

    /// Protected tokens-table account for this endpoint URL.
    var tokenAccount: String {
        AITokenStore.customAccount(forBaseURL: normalizedBaseURL)
    }

    func validationError() -> String? {
        if trimmedName.isEmpty {
            return "Enter a display name for this provider (for example LM Studio or LiteLLM)."
        }
        guard let url = URL(string: normalizedBaseURL),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else {
            return "Enter a valid http(s) base URL, for example http://localhost:11434/v1 or https://gateway.example.com/v1."
        }
        return nil
    }
}

/// Persistent list of OpenAI-compatible endpoints stored in the settings
/// SQLite database (`ai.openaiCompatibleProviders.v1`), no secrets inside.
enum OpenAICompatibleProviderStore {
    static let storageKey = "ai.openaiCompatibleProviders.v1"

    static func load() -> [OpenAICompatibleProvider] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let providers = try? JSONDecoder().decode([OpenAICompatibleProvider].self, from: data) else {
            return []
        }
        return providers
    }

    static func save(_ providers: [OpenAICompatibleProvider]) {
        if let data = try? JSONEncoder().encode(providers) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }

    /// Adds a provider or updates the entry with the same id or normalized
    /// base URL, preserving its identifier and creation date.
    @discardableResult
    static func upsert(_ provider: OpenAICompatibleProvider) -> [OpenAICompatibleProvider] {
        let normalized = provider.normalizedBaseURL
        var list = load()
        if let index = list.firstIndex(where: { $0.id == provider.id || $0.normalizedBaseURL == normalized }) {
            var updated = provider
            updated.id = list[index].id
            updated.createdAt = list[index].createdAt
            updated.baseURL = normalized
            updated.updatedAt = Date()
            list[index] = updated
        } else {
            var added = provider
            added.baseURL = normalized
            list.append(added)
        }
        save(list)
        return list
    }

    @discardableResult
    static func remove(id: UUID) -> [OpenAICompatibleProvider] {
        var list = load()
        list.removeAll { $0.id == id }
        save(list)
        return list
    }

    static func match(baseURL: String) -> OpenAICompatibleProvider? {
        let normalized = OpenAICompatibleProvider(id: UUID(), name: "", baseURL: baseURL).normalizedBaseURL
        return load().first { $0.normalizedBaseURL == normalized }
    }

    /// A name for a compatible endpoint that is not in the list yet: the
    /// server behind a standard local port gets its standard name (LM Studio
    /// on 1234, Ollama on 11434), anything else is named after its host.
    static func defaultName(forBaseURL base: String) -> String {
        let normalized = OpenAICompatibleProvider(id: UUID(), name: "", baseURL: base).normalizedBaseURL
        if let preset = CompatibleProviderPreset.matching(baseURL: normalized) {
            return preset.rawValue
        }
        var candidate = normalized
        if !candidate.contains("://") { candidate = "http://\(candidate)" }
        guard let url = URL(string: candidate), let host = url.host?.lowercased(), !host.isEmpty else {
            return normalized
        }
        return host
    }

    /// Saves a compatible endpoint into the list so it can be chosen
    /// afterwards (AI Settings chooser and Use with AI). An entry with the
    /// same normalized base URL keeps its saved name and id; the model is
    /// updated when a non-empty one is given.
    @discardableResult
    static func saveEndpoint(baseURL: String, model: String) -> OpenAICompatibleProvider? {
        let normalized = OpenAICompatibleProvider(id: UUID(), name: "", baseURL: baseURL).normalizedBaseURL
        guard !normalized.isEmpty else { return nil }
        var entry = match(baseURL: normalized) ?? OpenAICompatibleProvider(
            name: defaultName(forBaseURL: normalized),
            baseURL: normalized,
            defaultModel: model
        )
        entry.baseURL = normalized
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty { entry.defaultModel = trimmedModel }
        upsert(entry)
        return match(baseURL: normalized)
    }

    /// Retrieves GET {baseURL}/models with the given optional Bearer key and
    /// caches the resulting model list under the custom provider + base URL.
    static func retrieveModels(baseURL: String, key: String, session: URLSession? = nil) async throws -> [ProviderModel] {
        let normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/")
            ? String(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).dropLast())
            : baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let settings = AISettings(provider: .custom, baseURL: normalized, model: "probe")
        return try await ModelCatalog.fetchModels(settings: settings, token: key, session: session)
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }
}
