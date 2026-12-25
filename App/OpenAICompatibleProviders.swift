import Foundation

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
