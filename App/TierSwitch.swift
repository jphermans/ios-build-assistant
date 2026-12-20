import Foundation

/// Prompt shown when the selected free-tier model runs out of tokens during an
/// AI app creation/edit/fix. The UI presents a dropdown of valid saved tiers
/// (those that still have an API token, plus paid tiers) and returns the one
/// the user picks, or nil to stop.
struct TierSwitchPrompt {
    let failedLabel: String
    let reason: String
    let options: [AIProfile]
}

enum TierSwitchPolicy {
    static func profile(for settings: AISettings) -> AIProfile {
        let base = settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL
        return AIProfile(provider: settings.provider, baseURL: base, model: settings.trimmedModel)
    }

    /// True when the provider rejected the request because the free quota /
    /// credits / rate-limit tokens are exhausted (HTTP 402, 403, 429 or a quota
    /// message). Authentication failures (401 / invalid key) are not exhaustion.
    static func isTokenExhaustion(_ error: Error) -> Bool {
        if case let AgentError.providerHTTP(failure) = error {
            if [402, 403, 429].contains(failure.status) { return true }
            let text = (failure.bodyText + " " + failure.message).lowercased()
            return exhaustionPhrases.contains { text.contains($0) }
        }
        if case let AgentError.http(message) = error {
            let lower = message.lowercased()
            if lower.contains("invalid api key") || lower.contains("unauthorized") || lower.contains("authentication") { return false }
            return exhaustionPhrases.contains { lower.contains($0) }
        }
        let lower = error.localizedDescription.lowercased()
        if lower.contains("invalid api key") || lower.contains("unauthorized") || lower.contains("authentication") { return false }
        return exhaustionPhrases.contains { lower.contains($0) }
    }

    private static let exhaustionPhrases = [
        "quota", "credit", "rate limit", "rate-limit", "too many requests", "free tokens",
        "insufficient", "exceeded", "limit reached", "out of tokens", "no tokens", "billing",
        "token budget", "daily limit", "monthly limit", "429",
    ]

    /// Valid saved tiers the user can switch to right now:
    /// - excludes the current choice and any tier already tried this run;
    /// - requires a valid profile (saved API token / keyless provider, valid URL/model);
    /// - includes other free tiers that still have a token and all valid paid tiers.
    /// Paid tiers are listed first, then free tiers, each sorted by display name.
    static func switchOptions(current: AISettings, attempted: Set<String>) -> [AIProfile] {
        let currentProfile = profile(for: current)
        let profiles = AIProfileStore.loadOrSeed(from: AISettingsStore.load())
        return profiles.filter { profile in
            guard profile.key != currentProfile.key else { return false }
            guard !attempted.contains(profile.key) else { return false }
            return profile.validationError() == nil
        }
        .sorted { lhs, rhs in
            if lhs.isFreeTierModel != rhs.isFreeTierModel { return !lhs.isFreeTierModel }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    static func tierLabel(for profile: AIProfile) -> String {
        "\(profile.displayName) · \(profile.isFreeTierModel ? "Free tier" : "Paid tier")"
    }
}
