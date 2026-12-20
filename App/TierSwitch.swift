import Foundation

/// Prompt shown when the selected free-tier model runs out of tokens during an
/// AI app creation/edit/fix. The UI presents a dropdown of valid saved tiers
/// (those that still have an API token, plus paid tiers) and returns the one
/// the user picks, or nil to stop.
struct TierSwitchPrompt {
    enum Kind {
        case exhausted
        case slowFreeTier
    }

    let failedLabel: String
    let reason: String
    let options: [AIProfile]
    let kind: Kind

    init(failedLabel: String, reason: String, options: [AIProfile], kind: Kind = .exhausted) {
        self.failedLabel = failedLabel
        self.reason = reason
        self.options = options
        self.kind = kind
    }

    var title: String {
        switch kind {
        case .exhausted: return "Free tier ran out of tokens"
        case .slowFreeTier: return "Free tier is taking too long"
        }
    }

    var message: String {
        switch kind {
        case .exhausted:
            return "This model could not continue because its free tokens are exhausted. Choose another valid tier to finish the iOS app. The dropdown lists only saved tiers that have a saved API token (or are keyless) and valid paid tiers."
        case .slowFreeTier:
            return "This free-tier model is still working on the adaptation. Switch to a paid tier to go faster and finish the task sooner. The dropdown lists only valid paid tiers with a saved API token."
        }
    }

    var pickerLabel: String {
        switch kind {
        case .exhausted: return "Switch to tier"
        case .slowFreeTier: return "Switch to paid tier"
        }
    }

    var confirmTitle: String {
        switch kind {
        case .exhausted: return "Switch tier"
        case .slowFreeTier: return "Switch to paid tier"
        }
    }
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

    /// How long a free-tier adaptation may run before offering a switch to a
    /// paid tier. 10 minutes by default; IOSBA_SLOW_FREE_TIER_SECONDS overrides
    /// the value for automated tests.
    static var slowFreeTierDelay: TimeInterval {
        if let raw = ProcessInfo.processInfo.environment["IOSBA_SLOW_FREE_TIER_SECONDS"], let value = Double(raw), value > 0 {
            return value
        }
        return 600
    }

    static func slowFreeTierDelayLabel(_ seconds: TimeInterval = slowFreeTierDelay) -> String {
        if seconds >= 60 {
            let minutes = seconds / 60
            if minutes == minutes.rounded() { return "\(Int(minutes)) minute\(Int(minutes) == 1 ? "" : "s")" }
            return String(format: "%.1f minutes", minutes)
        }
        return "\(Int(seconds)) second\(Int(seconds) == 1 ? "" : "s")"
    }

    /// Valid paid saved tiers with a token that the user can switch to when a
    /// free-tier adaptation is taking too long. Excludes current/attempted and
    /// free tiers; only paid profiles that pass validation (saved API token).
    static func paidSwitchOptions(current: AISettings, attempted: Set<String>) -> [AIProfile] {
        switchOptions(current: current, attempted: attempted).filter { !$0.isFreeTierModel }
    }

    static func tierLabel(for profile: AIProfile) -> String {
        "\(profile.displayName) · \(profile.isFreeTierModel ? "Free tier" : "Paid tier")"
    }
}
