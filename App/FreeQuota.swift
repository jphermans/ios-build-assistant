import Foundation

extension Notification.Name {
    static let freeQuotaChanged = Notification.Name("io.jphsystems.freeQuotaChanged")
}

extension AIProviderKind {
    /// Providers whose free tier can be used automatically as a fallback when
    /// another provider runs out of free tokens. Providers that publish
    /// per-model pricing still filter to `isFree == true` first; for the others
    /// their coding models are treated as free-tier candidates and quota is
    /// learned from provider errors and reset times.
    var supportsFreeTierFallback: Bool {
        if isFreeLLMAPIProvider { return true }
        switch self {
        case .openRouter, .google, .groq, .cerebras, .mistral, .nvidia, .sambaNova, .nebius, .qwen,
             .zhipuAI, .cloudflareWorkersAI, .cohere, .huggingFace, .siliconFlow:
            return true
        default:
            return false
        }
    }

    /// Gemini daily quotas reset at midnight Pacific time; most other
    /// providers reset at midnight UTC.
    var freeQuotaResetsAtPacificMidnight: Bool { self == .google }
}

enum QuotaExhaustionKind: String, Codable, Equatable {
    case tokensExhausted
    case rateLimited
    case timeout
    case modelUnavailable
}

enum QuotaExhaustionScope: String, Codable, Equatable {
    case model
    case provider
}

struct QuotaExhaustion: Codable, Equatable {
    let provider: String
    let model: String?
    let scope: QuotaExhaustionScope
    let kind: QuotaExhaustionKind
    let until: Date
    let reason: String
    let detectedAt: Date

    var symbolName: String {
        switch kind {
        case .tokensExhausted: return "exclamationmark.triangle.fill"
        case .rateLimited, .timeout: return "clock.fill"
        case .modelUnavailable: return "xmark.octagon.fill"
        }
    }

    func statusText(now: Date = Date()) -> String {
        let time = QuotaExhaustion.format(until, relativeTo: now)
        switch kind {
        case .tokensExhausted:
            if scope == .provider {
                return "No free tokens left on \(provider) until \(time)"
            }
            return "No free tokens left until \(time)"
        case .rateLimited:
            return "Temporarily rate-limited until \(time)"
        case .timeout:
            return "Temporarily cooling down after a timeout until \(time)"
        case .modelUnavailable:
            return "Model unavailable until \(time)"
        }
    }

    func detailText(now: Date = Date()) -> String {
        "\(statusText(now: now)). \(reason)"
    }

    private static func format(_ date: Date, relativeTo now: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "d MMM HH:mm"
        }
        return formatter.string(from: date)
    }
}

/// Stores free-quota exhaustion and cooldowns per provider and per model.
/// OpenRouter's :free routes share one account pool, so a platform free-model
/// cap marks the whole provider for free routes; an upstream provider 429
/// marks only that model. Other providers mark the model unless their error
/// says the account itself is out of credits (402) or quota.
enum FreeQuotaStore {
    private static let storageKey = "ai.freeQuota.v1"
    private static let lock = NSLock()

    struct Ledger: Codable {
        var models: [String: QuotaExhaustion] = [:]
        var providers: [String: QuotaExhaustion] = [:]
    }

    private static func modelKey(provider: AIProviderKind, model: String) -> String {
        "\(provider.rawValue)|\(model.lowercased())"
    }

    private static func loadRaw() -> Ledger {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let ledger = try? JSONDecoder().decode(Ledger.self, from: data) else {
            return Ledger()
        }
        return ledger
    }

    private static func saveRaw(_ ledger: Ledger) {
        if let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private static func prune(_ ledger: inout Ledger, now: Date) {
        ledger.models = ledger.models.filter { $0.value.until > now }
        ledger.providers = ledger.providers.filter { $0.value.until > now }
    }

    /// Returns the active block for a model. A provider-wide entry applies to
    /// free models (`isFree != false`) such as OpenRouter's :free routes.
    static func exhaustion(provider: AIProviderKind, model: String, isFree: Bool? = true, now: Date = Date()) -> QuotaExhaustion? {
        lock.lock()
        defer { lock.unlock() }
        var ledger = loadRaw()
        prune(&ledger, now: now)
        if let providerEntry = ledger.providers[provider.rawValue], providerEntry.until > now, isFree != false {
            return providerEntry
        }
        if !model.isEmpty, let modelEntry = ledger.models[modelKey(provider: provider, model: model)], modelEntry.until > now {
            return modelEntry
        }
        return nil
    }

    static func providerExhaustion(provider: AIProviderKind, now: Date = Date()) -> QuotaExhaustion? {
        exhaustion(provider: provider, model: "", isFree: true, now: now)
    }

    static func isBlocked(provider: AIProviderKind, model: String, isFree: Bool? = true, now: Date = Date()) -> Bool {
        exhaustion(provider: provider, model: model, isFree: isFree, now: now) != nil
    }

    static func hasActiveEntries(now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var ledger = loadRaw()
        prune(&ledger, now: now)
        return !ledger.models.isEmpty || !ledger.providers.isEmpty
    }

    /// Short cooldown used for network timeouts (URLError.timedOut, HTTP 408/504).
    static let timeoutCooldownSeconds: TimeInterval = 300

    @discardableResult
    static func recordFailure(_ error: Error, provider: AIProviderKind, model: String, isFreeModel: Bool, now: Date = Date()) -> QuotaExhaustion? {
        // Network timeouts and gateway timeouts are temporary model-level
        // cooldowns (5 minutes with the clock indicator), never 24-hour exhaustion.
        if let seconds = timeoutSeconds(from: error) {
            let entry = timeoutEntry(provider: provider, model: model, seconds: seconds, now: now)
            return store(entry, provider: provider, model: model, now: now)
        }
        guard let failure = failure(from: error) else { return nil }
        guard let entry = classify(failure, provider: provider, model: model, isFreeModel: isFreeModel, now: now) else { return nil }
        return store(entry, provider: provider, model: model, now: now)
    }

    private static func store(_ entry: QuotaExhaustion, provider: AIProviderKind, model: String, now: Date) -> QuotaExhaustion {
        lock.lock()
        var ledger = loadRaw()
        prune(&ledger, now: now)
        switch entry.scope {
        case .provider:
            ledger.providers[provider.rawValue] = entry
        case .model:
            ledger.models[modelKey(provider: provider, model: model)] = entry
        }
        saveRaw(ledger)
        lock.unlock()
        NotificationCenter.default.post(name: .freeQuotaChanged, object: nil)
        return entry
    }

    /// Returns timeout details when the error is a structured timeout, a
    /// URLError.timedOut or an NSURLErrorTimedOut NSError; nil otherwise.
    private static func timeoutSeconds(from error: Error) -> TimeInterval?? {
        if let agentError = error as? AgentError, case .timeout(let info) = agentError {
            return .some(info.seconds)
        }
        if AgentClient.isTimeoutError(error) {
            return .some(nil)
        }
        return nil
    }

    private static func timeoutEntry(provider: AIProviderKind, model: String, seconds: TimeInterval?, now: Date) -> QuotaExhaustion {
        let until = now.addingTimeInterval(timeoutCooldownSeconds)
        let reason: String
        if let seconds, seconds > 0 {
            reason = "The request timed out after \(Int(seconds.rounded()))s — temporary cooldown before retrying this model."
        } else {
            reason = "The request timed out — temporary cooldown before retrying this model."
        }
        return QuotaExhaustion(
            provider: provider.rawValue,
            model: model,
            scope: .model,
            kind: .timeout,
            until: until,
            reason: reason,
            detectedAt: now
        )
    }

    /// Clears quota marks for a route after it succeeds. A paid model's success
    /// must not clear a provider-wide free-pool exhaustion for free models.
    static func recordSuccess(provider: AIProviderKind, model: String, isFreeModel: Bool = true, now: Date = Date()) {
        lock.lock()
        var ledger = loadRaw()
        prune(&ledger, now: now)
        var changed = false
        let key = modelKey(provider: provider, model: model)
        if ledger.models.removeValue(forKey: key) != nil { changed = true }
        if isFreeModel, ledger.providers.removeValue(forKey: provider.rawValue) != nil { changed = true }
        if changed {
            saveRaw(ledger)
        }
        lock.unlock()
        if changed { NotificationCenter.default.post(name: .freeQuotaChanged, object: nil) }
    }

    static func resetAll() {
        lock.lock()
        saveRaw(Ledger())
        lock.unlock()
        NotificationCenter.default.post(name: .freeQuotaChanged, object: nil)
    }

    private static func failure(from error: Error) -> ProviderHTTPError? {
        if let failure = error as? ProviderHTTPError { return failure }
        if let agentError = error as? AgentError { return agentError.providerHTTPFailure }
        return nil
    }

    private static func classify(_ failure: ProviderHTTPError, provider: AIProviderKind, model: String, isFreeModel: Bool, now: Date) -> QuotaExhaustion? {
        let text = (failure.bodyText + " " + failure.message).lowercased()

        switch failure.status {
        case 402:
            // OpenRouter negative balance blocks its free models too; on other
            // providers track only routes we know are using a free tier.
            guard isFreeModel || provider == .openRouter else { return nil }
            let until = now.addingTimeInterval(86_400)
            return QuotaExhaustion(
                provider: provider.rawValue,
                model: nil,
                scope: .provider,
                kind: .tokensExhausted,
                until: until,
                reason: "Out of credits on \(provider.rawValue) — top up or switch to another provider.",
                detectedAt: now
            )

        case 429:
            guard isFreeModel else { return nil }
            let dailyWords = [
                "per-day", "per day", "daily", "requests per day", "free-models-per-day", "rpd",
                "tokens per day", "tpd", "quota exceeded", "insufficient_quota", "exceeded your current quota",
                "billing hard limit", "daily limit", "resource_exhausted",
            ]
            let daily = dailyWords.contains(where: { text.contains($0) })
            // OpenRouter's own :free cap (no upstream provider_code) applies to
            // the whole free-model pool; an upstream 429 is model-specific.
            let providerPool = provider == .openRouter && failure.providerCode == nil
            let scope: QuotaExhaustionScope = providerPool ? .provider : .model

            var until: Date
            if let reset = failure.rateLimitReset, reset > now {
                until = min(reset, now.addingTimeInterval(86_400))
            } else if let retry = failure.retryAfter, retry > now {
                until = min(retry, now.addingTimeInterval(86_400))
            } else if daily {
                until = provider.freeQuotaResetsAtPacificMidnight
                    ? nextMidnight(in: TimeZone(identifier: "America/Los_Angeles") ?? .current, after: now)
                    : nextMidnight(in: TimeZone(secondsFromGMT: 0) ?? .current, after: now)
            } else {
                until = now.addingTimeInterval(providerPool ? 300 : 90)
            }
            if until <= now { until = now.addingTimeInterval(60) }
            let longWindow = until.timeIntervalSince(now) > 3600
            let kind: QuotaExhaustionKind = longWindow ? .tokensExhausted : .rateLimited
            let reason: String
            if providerPool {
                reason = "The provider's shared free-model pool has no free tokens left."
            } else if longWindow && daily {
                reason = "The daily free quota for this model is used up."
            } else if longWindow {
                reason = "This free model has no tokens left for the current window."
            } else {
                reason = "The provider or its upstream host is rate-limiting this model."
            }
            return QuotaExhaustion(
                provider: provider.rawValue,
                model: scope == .model ? model : nil,
                scope: scope,
                kind: kind,
                until: until,
                reason: reason,
                detectedAt: now
            )

        case 403:
            guard isFreeModel else { return nil }
            let authWords = ["invalid api key", "incorrect api key", "unauthorized", "authentication", "permission", "forbidden", "api key"]
            if authWords.contains(where: { text.contains($0) }) && !text.contains("model") { return nil }
            let modelWords = ["model", "tier", "not available", "access", "region", "country"]
            guard modelWords.contains(where: { text.contains($0) }) else { return nil }
            let until = min(now.addingTimeInterval(86_400), nextMidnight(in: TimeZone(secondsFromGMT: 0) ?? .current, after: now))
            return QuotaExhaustion(
                provider: provider.rawValue,
                model: model,
                scope: .model,
                kind: .modelUnavailable,
                until: until,
                reason: "The model is not available on this plan or key tier.",
                detectedAt: now
            )

        case 400, 404:
            guard isFreeModel else { return nil }
            let unavailableWords = ["not found", "does not exist", "no endpoints", "no provider serves", "deprecated", "no longer available", "decommissioned", "not available", "unsupported model", "page not found"]
            let genericNotFound = text.contains("404 page not found") || text.contains("page not found")
            guard text.contains("model") || text.contains("endpoint") || genericNotFound, unavailableWords.contains(where: { text.contains($0) }) else { return nil }
            let until = min(now.addingTimeInterval(86_400), nextMidnight(in: TimeZone(secondsFromGMT: 0) ?? .current, after: now))
            return QuotaExhaustion(
                provider: provider.rawValue,
                model: model,
                scope: .model,
                kind: .modelUnavailable,
                until: until,
                reason: "The model is no longer available from this provider.",
                detectedAt: now
            )

        case 408, 504:
            // Gateway/request timeout: temporary model-level cooldown, not a
            // 24-hour exhaustion. Retry this model after 5 minutes.
            let until = now.addingTimeInterval(timeoutCooldownSeconds)
            return QuotaExhaustion(
                provider: provider.rawValue,
                model: model,
                scope: .model,
                kind: .timeout,
                until: until,
                reason: "The provider timed out (HTTP \(failure.status)) — temporary cooldown before retrying this model.",
                detectedAt: now
            )

        default:
            return nil
        }
    }

    private static func nextMidnight(in timeZone: TimeZone, after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(86_400)
    }
}

/// Routing rules for a failed provider response. Quota, credit, rate-limit and
/// model-availability failures switch to the next free model/provider; bad
/// credentials and configuration errors stop and ask for a settings change.
extension ProviderHTTPError {
    var isRoutable: Bool {
        let lower = (bodyText + " " + message).lowercased()
        if status == 401 { return false }
        if status == 403 {
            let authWords = ["invalid api key", "incorrect api key", "unauthorized", "authentication", "permission", "forbidden", "api key"]
            if authWords.contains(where: { lower.contains($0) }) && !lower.contains("model") { return false }
        }
        if [400, 402, 403, 404, 408, 409, 422, 429, 500, 502, 503, 504].contains(status) { return true }
        let phrases = [
            "rate limit", "too many requests", "overloaded", "temporarily", "timed out", "timeout", "unavailable",
            "not found", "does not exist", "no endpoints", "no provider serves", "quota", "exhausted",
        ]
        return phrases.contains(where: { lower.contains($0) })
    }
}
