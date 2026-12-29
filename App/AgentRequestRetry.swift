import Foundation

/// In-profile retry policy for provider requests, modelled on opencode's
/// `model-retry.ts`: exponential backoff from 2s capped at 10s per gap,
/// jitter, provider `Retry-After` honoured up to 15 minutes, and no retry for
/// authentication, bad-request or certificate failures.
enum AgentRequestRetry {
    static let maxAttemptsKey = "agent.request.retryMaxAttempts.v1"
    static let defaultMaxAttempts = 4
    static let minimumAttempts = 1
    static let maximumAttempts = 8
    static let retryAfterCap: TimeInterval = 15 * 60
    static let gapCap: TimeInterval = 10
    static let baseGap: TimeInterval = 2

    static var maxAttempts: Int {
        get {
            let raw = SettingsDatabase.string(forKey: maxAttemptsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return clamped(Int(raw) ?? defaultMaxAttempts)
        }
        set { SettingsDatabase.set(String(clamped(newValue)), forKey: maxAttemptsKey) }
    }

    static func clamped(_ value: Int) -> Int {
        min(max(value, minimumAttempts), maximumAttempts)
    }

    /// Attempt `attempt` is the 1-based number of the try that just failed.
    /// Returns the delay to wait before the next try, or nil when the error is
    /// not retryable or the attempt budget is exhausted.
    static func delay(for error: Error, failedAttempt attempt: Int, now: Date = Date(), jitterSeed: Double? = nil) -> TimeInterval? {
        guard attempt < maxAttempts, isRetryable(error) else { return nil }
        let backoff = min(gapCap, baseGap * pow(2, Double(max(0, attempt - 1))))
        let jittered = applyJitter(backoff, seed: jitterSeed ?? Double(attempt) * 0.37)
        if let providerDelay = providerRequestedDelay(error, now: now) {
            // Never retry earlier than the provider asked; cap hostile values at 15 minutes.
            return max(jittered, min(providerDelay, retryAfterCap))
        }
        return jittered
    }

    static func isRetryable(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let urlError = error as? URLError {
            return isRetryableURLError(urlError)
        }
        guard let agentError = error as? AgentError else { return false }
        switch agentError {
        case .timeout:
            return true
        case .providerHTTP(let failure):
            if [408, 409, 425, 429, 500, 502, 503, 504, 520, 521, 522, 524, 529].contains(failure.status) { return true }
            // Some providers report rate limits as 400/402 with a retry hint.
            if [400, 402].contains(failure.status), (failure.retryAfter != nil || failure.rateLimitReset != nil) { return true }
            return false
        case .http(let message):
            return isRetryableHTTPMessage(message)
        case .configuration, .invalidPrompt, .invalidResponse:
            return false
        }
    }

    /// Transient HTTP/CLI/provider messages wrapped in `AgentError.http`
    /// (Codex OAuth/CLI stream 5xx, provider 500 internal errors with a
    /// request_id, rate limits, gateway errors). Auth, configuration, usage
    /// policy, invalid-prompt and request-size errors stay non-retryable.
    static func isRetryableHTTPMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        let nonRetryable = ["usage policy", "not signed in", "not logged in", "unauthorized", "invalid api key", "invalid token", "reconnect", "flagged as potentially", "context length", "too many tokens", "max_tokens", "request too large"]
        if nonRetryable.contains(where: { lower.contains($0) }) { return false }
        if isCertificateFailure(message) { return false }
        let transientStatusCodes = ["408", "409", "425", "429", "500", "502", "503", "504", "520", "521", "522", "524", "529"]
        for code in transientStatusCodes {
            if lower.contains("provider error (\(code)") || lower.contains("failed (\(code)") || lower.contains("error (\(code)") || lower.contains("http \(code)") || lower.contains("status \(code)") {
                return true
            }
        }
        let transientPhrases = ["could not reach the provider", "network connection was lost", "timed out", "internal server error", "service unavailable", "bad gateway", "gateway timeout", "temporarily unavailable", "temporarily overloaded", "overloaded", "too many requests", "rate limit", "rate-limit", "try again"]
        if transientPhrases.contains(where: { lower.contains($0) }) { return true }
        if lower.contains("request_id") && (lower.contains("internal") || lower.contains("500") || lower.contains("stream error")) { return true }
        return false
    }

    /// Runs an async provider request with the user's retry budget, exponential
    /// backoff and cancellation support. Used for Codex CLI/OAuth requests that
    /// do not go through AIProvider's built-in HTTP retry loop.
    static func run<T>(label: String, onOutput: (@MainActor (String) -> Void)? = nil, operation: () async throws -> T) async throws -> T {
        let budget = maxAttempts
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if let delay = delay(for: error, failedAttempt: attempt) {
                    let reason = shortReason(error)
                    await onOutput?(label + ": " + retryMessage(attempt: attempt, maxAttempts: budget, delay: delay, reason: reason))
                    try await Task.sleep(nanoseconds: UInt64(min(max(delay, 0.1), 900) * 1_000_000_000))
                    attempt += 1
                    continue
                }
                throw error
            }
        }
    }

    static func shortReason(_ error: Error) -> String {
        let text = error.localizedDescription.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 140 ? String(text.prefix(140)) + "…" : text
    }

    static func isRetryableURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet,
             .dnsLookupFailed, .cannotFindHost, .resourceUnavailable,
             .internationalRoamingOff, .dataNotAllowed:
            return true
        default:
            return false
        }
    }

    static func isCertificateFailure(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("certificate") || lower.contains("ssl") || lower.contains("tls")
    }

    static func providerRequestedDelay(_ error: Error, now: Date) -> TimeInterval? {
        guard let failure = (error as? AgentError)?.providerHTTPFailure else { return nil }
        let dates = [failure.retryAfter, failure.rateLimitReset].compactMap { $0 }
        guard let soonest = dates.map({ $0.timeIntervalSince(now) }).filter({ $0 > 0 }).min() else { return nil }
        return soonest
    }

    static func applyJitter(_ delay: TimeInterval, seed: Double) -> TimeInterval {
        // Deterministic 0.8–1.2 multiplier from the seed so tests can assert bounds.
        let fraction = (sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
        let multiplier = 0.8 + 0.4 * abs(fraction)
        return max(0.1, delay * multiplier)
    }

    static func retryMessage(attempt: Int, maxAttempts: Int, delay: TimeInterval, reason: String) -> String {
        let seconds = delay < 1 ? String(format: "%.1fs", delay) : "\(Int(delay.rounded()))s"
        return "Provider request failed (\(reason)). Retrying in \(seconds) — attempt \(attempt + 1) of \(maxAttempts)."
    }
}
