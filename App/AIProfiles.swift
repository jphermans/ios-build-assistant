import Foundation

/// A saved provider + model choice the user can pick explicitly for each prompt.
/// No routing happens anywhere: the agent always uses exactly the profile the
/// user selected for that prompt.
struct AIProfile: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var provider: AIProviderKind
    var baseURL: String
    var model: String
    var savedAt: Date = Date()
    /// true/false when the model list said FREE or PAID at save time; nil for
    /// older profiles or typed model IDs (a small heuristic is used then).
    var isFree: Bool? = nil

    static func normalizedBase(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    var normalizedBaseURL: String {
        let base = Self.normalizedBase(baseURL)
        let fallback = provider.defaultBaseURL
        return base.isEmpty || (provider != .custom && base == fallback) ? fallback : (base.isEmpty ? fallback : base)
    }

    var key: String {
        "\(provider.rawValue)|\(AIProfile.normalizedBase(baseURL.isEmpty ? provider.defaultBaseURL : baseURL))|\(model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    var displayName: String {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return modelName.isEmpty ? provider.rawValue : "\(provider.rawValue) · \(modelName)"
    }

    var baseURLDisplay: String {
        if provider == .codex { return "Local Codex CLI" }
        let base = normalizedBaseURL
        return base == provider.defaultBaseURL ? "Default endpoint" : base
    }

    /// Whether this choice is a free-tier model. Uses the saved model-list
    /// FREE flag first, then obvious free markers (":free", "-free", "auto:free"
    /// and providers whose catalog is free like NVIDIA NIM / Zhipu Flash).
    var isFreeTierModel: Bool {
        if provider == .codex { return false }
        if let isFree { return isFree }
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix(":free") || lower.contains(":free:") || lower.hasSuffix("-free") || lower == "auto:free" { return true }
        switch provider {
        case .nvidia:
            return true
        case .zhipuAI:
            return lower.contains("flash") || lower.contains("free")
        case .siliconFlow:
            return lower.contains("free")
        default:
            return false
        }
    }

    /// A free-tier selection that still needs an API token but has none saved.
    var isFreeTierWithoutToken: Bool {
        isFreeTierModel && provider.requiresKey && !hasKey
    }

    var hasKey: Bool {
        if !provider.requiresKey { return true }
        return !(AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var keySource: String {
        if provider == .codex {
            let stored = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return stored.isEmpty ? "Codex CLI login" : "Optional key saved · ends in \(String(stored.suffix(4)))"
        }
        if !provider.requiresKey { return "Keyless" }
        if let stored = AITokenStore.read(account: provider.rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
            let suffix = String(stored.suffix(4))
            return "Key saved · ends in \(suffix)"
        }
        return "No key saved"
    }

    var settings: AISettings {
        AISettings(provider: provider, baseURL: normalizedBaseURL, model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var token: String {
        (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func validationError() -> String? {
        settings.validationError(token: token)
    }
}

/// Persistent ordered list of provider/model choices (SQLite settings table key
/// `ai.profiles.v1`, no secrets inside: keys stay in AITokenStore / tokens table).
enum AIProfileStore {
    static let storageKey = "ai.profiles.v1"

    static func load() -> [AIProfile] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let profiles = try? JSONDecoder().decode([AIProfile].self, from: data) else { return [] }
        return profiles
    }

    static func save(_ profiles: [AIProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }

    /// Adds a provider/model combination, updating the endpoint/model of an
    /// existing entry with the same key instead of duplicating it.
    @discardableResult
    static func upsert(provider: AIProviderKind, baseURL: String, model: String, isFree: Bool? = nil) -> [AIProfile] {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty || provider == .codex else { return load() }
        let base = AIProfile.normalizedBase(baseURL.isEmpty ? provider.defaultBaseURL : baseURL)
        var profiles = load()
        var candidate = AIProfile(provider: provider, baseURL: base, model: modelName)
        candidate.isFree = isFree
        if let index = profiles.firstIndex(where: { $0.key == candidate.key }) {
            profiles[index].savedAt = Date()
            if let isFree { profiles[index].isFree = isFree }
        } else {
            profiles.append(candidate)
        }
        save(profiles)
        return profiles
    }

    @discardableResult
    static func upsert(settings: AISettings, isFree: Bool? = nil) -> [AIProfile] {
        upsert(provider: settings.provider, baseURL: settings.trimmedBaseURL, model: settings.trimmedModel, isFree: isFree)
    }

    static func remove(id: UUID) -> [AIProfile] {
        var profiles = load()
        profiles.removeAll { $0.id == id }
        save(profiles)
        return profiles
    }

    /// Returns saved profiles, seeding the list from the currently active AI
    /// Settings when the list is empty (first run after upgrading).
    static func loadOrSeed(from settings: AISettings = AISettingsStore.load()) -> [AIProfile] {
        var profiles = load()
        if profiles.isEmpty, !settings.trimmedModel.isEmpty || settings.provider == .codex {
            let base = settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL
            profiles.append(AIProfile(provider: settings.provider, baseURL: base, model: settings.trimmedModel))
            save(profiles)
        }
        return profiles
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }
}

extension Notification.Name {
    static let aiProfilesChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiProfilesChanged")
}
