import Foundation

/// Ordered fallback chain of saved provider/model profiles. When the selected
/// primary model fails with a timeout, rate limit, context overflow or API
/// error, the app tries these saved choices in order and logs each switch.
/// Cancellation and invalid prompts never trigger fallback.
enum AIFallbackChainStore {
    static let storageKey = "ai.fallbackChain.v1"
    static let lastSwitchMessageKey = "ai.fallbackChain.lastSwitch.v1"

    static var lastSwitchMessage: String? {
        get { SettingsDatabase.string(forKey: lastSwitchMessageKey) }
        set {
            if let newValue { SettingsDatabase.set(newValue, forKey: lastSwitchMessageKey) }
            else { SettingsDatabase.remove(forKey: lastSwitchMessageKey) }
        }
    }

    static func recordSwitch(_ line: String) {
        lastSwitchMessage = line
        NotificationCenter.default.post(name: .aiFallbackSwitched, object: line)
    }

    static func loadIDs() -> [UUID] {
        guard let data = SettingsDatabase.data(forKey: storageKey), let ids = try? JSONDecoder().decode([UUID].self, from: data) else { return [] }
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    static func saveIDs(_ ids: [UUID]) {
        var seen = Set<UUID>()
        let unique = ids.filter { seen.insert($0).inserted }
        if let data = try? JSONEncoder().encode(unique) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .aiFallbackChainChanged, object: nil)
    }

    /// Resolves stored profile IDs against the current saved profiles, dropping
    /// deleted entries and duplicate provider/base/model choices.
    static func profiles(from available: [AIProfile]? = nil) -> [AIProfile] {
        let all = available ?? AIProfileStore.load()
        var seen = Set<String>()
        var result: [AIProfile] = []
        for id in loadIDs() {
            guard let profile = all.first(where: { $0.id == id }), seen.insert(profile.key).inserted else { continue }
            result.append(profile)
        }
        return result
    }

    static func setProfiles(_ profiles: [AIProfile]) {
        saveIDs(profiles.map(\.id))
    }

    static func add(_ profile: AIProfile) {
        var profiles = profiles()
        if !profiles.contains(where: { $0.key == profile.key || $0.id == profile.id }) {
            profiles.append(profile)
        }
        setProfiles(profiles)
    }

    static func remove(id: UUID) {
        saveIDs(loadIDs().filter { $0 != id })
    }

    static func move(from source: Int, to destination: Int) {
        var profiles = profiles()
        guard profiles.indices.contains(source), destination >= 0, destination < profiles.count, source != destination else { return }
        let item = profiles.remove(at: source)
        profiles.insert(item, at: destination)
        setProfiles(profiles)
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        NotificationCenter.default.post(name: .aiFallbackChainChanged, object: nil)
    }
}

/// Classifies errors that should move on to the next fallback provider/model.
enum AIFallbackPolicy {
    static func isEligible(_ error: Error) -> Bool {
        if error is CancellationError || Task.isCancelled || AgentClient.isCancellationError(error) { return false }
        if let agentError = error as? AgentError {
            switch agentError {
            case .invalidPrompt, .configuration:
                return false
            case .timeout, .invalidResponse:
                return true
            case .providerHTTP:
                return true
            case .http(let message):
                let lower = message.lowercased()
                let retryable = ["timeout", "timed out", "rate limit", "overload", "context", "too many", "token limit", "could not reach", "connection", "network", "unavailable", "server", "unexpected response"]
                return retryable.contains { lower.contains($0) } || lower.contains("500") || lower.contains("502") || lower.contains("503") || lower.contains("429")
            }
        }
        return true
    }

    static func reason(for error: Error) -> String {
        if let agentError = error as? AgentError {
            switch agentError {
            case .timeout(let info):
                return "timeout after \(Int(info.seconds.rounded()))s"
            case .providerHTTP(let failure):
                let status = failure.status
                let body = failure.bodyText
                if status == 429 { return "rate limit (HTTP 429)" }
                if status == 401 || status == 403 { return "authentication error (HTTP \(status))" }
                if body.contains("context length") || body.contains("context window") || body.contains("too many tokens") || body.contains("maximum context") {
                    return "context overflow (HTTP \(status))"
                }
                if status >= 500 { return "provider server error (HTTP \(status))" }
                return "API error (HTTP \(status))"
            case .invalidResponse:
                return "invalid or empty response"
            case .http(let message):
                let lower = message.lowercased()
                if lower.contains("context") || lower.contains("too many tokens") { return "context overflow" }
                if lower.contains("could not reach") || lower.contains("network") || lower.contains("connection") { return "network error" }
                return "provider error"
            case .configuration(let message):
                return message
            case .invalidPrompt:
                return "invalid prompt"
            }
        }
        return error.localizedDescription
    }
}

extension Notification.Name {
    static let aiFallbackChainChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiFallbackChainChanged")
    static let aiFallbackSwitched = Notification.Name("io.jphsystems.IOSBuildAssistant.aiFallbackSwitched")
}
