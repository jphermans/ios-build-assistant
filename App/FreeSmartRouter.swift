import Foundation

extension Notification.Name {
    static let freeUsageChanged = Notification.Name("io.jphsystems.freeUsageChanged")
}

/// Free-first smart router primitives inspired by FreeLLMAPI's routing engine:
/// dynamic per-model health scores (reliability + speed), failure/rate-limit
/// penalties with time decay, and a monthly free-token headroom guardrail.
/// Everything is deterministic, local and stored as JSON Data in UserDefaults.

// MARK: - Router settings

extension FreeModelRouterStore {
    private static let freeFirstKey = "ai.freeFirstPool.v1"

    /// When enabled (default), the agent uses the automatic free-first pool
    /// across every provider with a saved key before falling back to a paid
    /// primary model or the configured paid tiers. When the selected model is
    /// already free it is still tried first, so existing behavior is kept.
    static var freeFirstEnabled: Bool {
        if UserDefaults.standard.object(forKey: freeFirstKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: freeFirstKey)
    }

    static func setFreeFirstEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: freeFirstKey)
    }
}

// MARK: - Estimated free-tier budgets

/// Conservative soft monthly token estimates used only for the routing headroom
/// guardrail (demote a model before it is completely spent) and for the usage
/// display in the Free Router view. They are estimates, not provider guarantees.
enum FreeTierBudget {
    static func estimatedMonthlyTokens(for provider: AIProviderKind) -> Int? {
        if let catalogBudget = FreeLLMCatalogStore.estimatedMonthlyTokens(for: provider), catalogBudget > 0 {
            return catalogBudget
        }
        switch provider {
        case .google: return 500_000_000
        case .groq: return 300_000_000
        case .cerebras: return 30_000_000
        case .mistral: return 500_000_000
        case .nvidia: return 10_000_000
        case .openRouter: return 50_000_000
        case .sambaNova: return 20_000_000
        case .nebius: return 10_000_000
        case .qwen: return 10_000_000
        case .zhipuAI: return 10_000_000
        case .cloudflareWorkersAI: return 30_000_000
        case .cohere: return 5_000_000
        case .huggingFace: return 10_000_000
        case .siliconFlow: return 10_000_000
        default: return nil
        }
    }
}

// MARK: - Monthly free usage meter

enum FreeUsageStore {
    private static let storageKey = "ai.freeUsage.v1"
    private static let lock = NSLock()

    private struct Ledger: Codable {
        var month: String = ""
        var providers: [String: Int] = [:]
        var models: [String: Int] = [:]
        var promptTokens: [String: Int] = [:]
        var completionTokens: [String: Int] = [:]
        var requests: [String: Int] = [:]
        var daily: [String: Int] = [:]

        init(month: String = "") { self.month = month }

        private enum CodingKeys: String, CodingKey {
            case month, providers, models, promptTokens, completionTokens, requests, daily
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            month = try c.decodeIfPresent(String.self, forKey: .month) ?? ""
            providers = try c.decodeIfPresent([String: Int].self, forKey: .providers) ?? [:]
            models = try c.decodeIfPresent([String: Int].self, forKey: .models) ?? [:]
            promptTokens = try c.decodeIfPresent([String: Int].self, forKey: .promptTokens) ?? [:]
            completionTokens = try c.decodeIfPresent([String: Int].self, forKey: .completionTokens) ?? [:]
            requests = try c.decodeIfPresent([String: Int].self, forKey: .requests) ?? [:]
            daily = try c.decodeIfPresent([String: Int].self, forKey: .daily) ?? [:]
        }
    }

    private static func monthKey(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let comps = cal.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
    }

    private static func modelKey(_ providerRaw: String, _ model: String) -> String {
        "\(providerRaw)|\(model.lowercased())"
    }

    private static func dayKey(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    private static func loadRaw(now: Date) -> Ledger {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let ledger = try? JSONDecoder().decode(Ledger.self, from: data) else {
            return Ledger(month: monthKey(now))
        }
        let current = monthKey(now)
        if ledger.month != current { return Ledger(month: current) }
        return ledger
    }

    private static func saveRaw(_ ledger: Ledger) {
        if let data = try? JSONEncoder().encode(ledger) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    static func estimateTokens(characters: Int) -> Int {
        max(1, characters / 4)
    }

    /// Records estimated input/output tokens and a request count after a
    /// successful completion. Posts `.freeUsageChanged` so an open dashboard
    /// updates live.
    @discardableResult
    static func recordUsage(provider: AIProviderKind, model: String, promptChars: Int, responseChars: Int, now: Date = Date()) -> Int {
        let promptTokens = estimateTokens(characters: max(0, promptChars))
        let completionTokens = estimateTokens(characters: max(0, responseChars))
        let tokens = promptTokens + completionTokens
        lock.lock()
        var ledger = loadRaw(now: now)
        let providerRaw = provider.rawValue
        ledger.providers[providerRaw, default: 0] += tokens
        ledger.models[modelKey(providerRaw, model), default: 0] += tokens
        ledger.promptTokens[providerRaw, default: 0] += promptTokens
        ledger.completionTokens[providerRaw, default: 0] += completionTokens
        ledger.requests[providerRaw, default: 0] += 1
        ledger.daily[dayKey(now), default: 0] += tokens
        // Keep only the last ~90 days of dashboard buckets.
        let cutoff = dayKey(now.addingTimeInterval(-90 * 86_400))
        ledger.daily = ledger.daily.filter { $0.key >= cutoff }
        saveRaw(ledger)
        lock.unlock()
        NotificationCenter.default.post(name: .freeUsageChanged, object: nil)
        return tokens
    }

    static func usedTokens(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).providers[provider.rawValue] ?? 0
    }

    static func usedTokens(provider: AIProviderKind, model: String, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).models[modelKey(provider.rawValue, model)] ?? 0
    }

    static func promptTokens(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).promptTokens[provider.rawValue] ?? 0
    }

    static func completionTokens(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).completionTokens[provider.rawValue] ?? 0
    }

    static func requests(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).requests[provider.rawValue] ?? 0
    }

    static func totalUsedTokens(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).providers.values.reduce(0, +)
    }

    static func totalRequests(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now).requests.values.reduce(0, +)
    }

    /// Daily estimated token totals for the last `days` days, oldest first.
    static func dailyTotals(days: Int = 7, now: Date = Date()) -> [(key: String, tokens: Int)] {
        lock.lock()
        defer { lock.unlock() }
        let ledger = loadRaw(now: now)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var result: [(String, Int)] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            let date = cal.date(byAdding: .day, value: -offset, to: now) ?? now
            let key = dayKey(date)
            result.append((key, ledger.daily[key] ?? 0))
        }
        return result
    }

    /// 1.0 when there is plenty of estimated free budget left; ramps down from
    /// 75% usage and floors at 0.35 so a nearly-spent model is demoted but can
    /// still be used if nothing else is available.
    static func headroomFactor(provider: AIProviderKind, now: Date = Date()) -> Double {
        guard let budget = FreeTierBudget.estimatedMonthlyTokens(for: provider), budget > 0 else { return 1.0 }
        let used = Double(usedTokens(provider: provider, now: now))
        let fraction = min(1.0, max(0.0, used / Double(budget)))
        let rampStart = 0.75
        guard fraction > rampStart else { return 1.0 }
        let progress = (fraction - rampStart) / (1.0 - rampStart)
        return max(0.35, 1.0 - progress * 0.65)
    }

    static func resetAll() {
        lock.lock()
        saveRaw(Ledger(month: monthKey(Date())))
        lock.unlock()
    }
}

// MARK: - Model health

/// Per provider/model health snapshot used to rank free candidates.
struct FreeModelHealth: Codable, Equatable {
    var successes: Int = 0
    var failures: Int = 0
    var samples: Int = 0
    var totalLatency: Double = 0
    var penalty: Double = 0
    var lastPenaltyAt: Date? = nil
    var lastUsedAt: Date? = nil
    var lastFailureAt: Date? = nil
    var consecutiveFailures: Int = 0
}

struct FreePoolScore: Equatable {
    let score: Double
    let reliability: Double
    let speed: Double
    let headroom: Double
    let rateLimit: Double
    let averageLatency: Double?
    let samples: Int
    let penalty: Double
}

enum FreeModelHealthStore {
    private static let storageKey = "ai.freeModelHealth.v1"
    private static let lock = NSLock()
    private static let penaltyPerFail: Double = 1
    private static let penaltyPerRateLimit: Double = 3
    private static let maxPenalty: Double = 10
    private static let decayInterval: TimeInterval = 120
    private static let decayAmount: Double = 1

    private static func key(_ providerRaw: String, _ model: String) -> String {
        "\(providerRaw)|\(model.lowercased())"
    }

    private static func loadAll() -> [String: FreeModelHealth] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: FreeModelHealth].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func saveAll(_ all: [String: FreeModelHealth]) {
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private static func decayedPenalty(_ entry: FreeModelHealth, now: Date) -> Double {
        guard let last = entry.lastPenaltyAt else { return entry.penalty }
        let steps = Int(max(0, now.timeIntervalSince(last)) / decayInterval)
        return max(0, entry.penalty - Double(steps) * decayAmount)
    }

    static func health(provider: AIProviderKind, model: String, now: Date = Date()) -> FreeModelHealth {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = loadAll()[key(provider.rawValue, model)] else { return FreeModelHealth() }
        entry.penalty = decayedPenalty(entry, now: now)
        return entry
    }

    static func snapshot() -> [String: FreeModelHealth] {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        return loadAll().mapValues { entry in
            var copy = entry
            copy.penalty = decayedPenalty(entry, now: now)
            return copy
        }
    }

    static func recordSuccess(provider: AIProviderKind, model: String, latencySeconds: Double, now: Date = Date()) {
        lock.lock()
        var all = loadAll()
        let k = key(provider.rawValue, model)
        var entry = all[k] ?? FreeModelHealth()
        entry.successes += 1
        entry.samples += 1
        entry.totalLatency += max(0, latencySeconds)
        entry.lastUsedAt = now
        entry.consecutiveFailures = 0
        let decayed = decayedPenalty(entry, now: now)
        entry.penalty = max(0, decayed - 1)
        entry.lastPenaltyAt = entry.penalty > 0 ? now : nil
        if entry.successes > 100 {
            entry.successes = max(1, entry.successes / 2)
            entry.failures = max(0, entry.failures / 2)
            entry.samples = max(1, entry.samples / 2)
            entry.totalLatency /= 2
        }
        all[k] = entry
        saveAll(all)
        lock.unlock()
    }

    static func recordFailure(provider: AIProviderKind, model: String, error: Error, now: Date = Date()) {
        let weight = failureWeight(error)
        lock.lock()
        var all = loadAll()
        let k = key(provider.rawValue, model)
        var entry = all[k] ?? FreeModelHealth()
        let decayed = decayedPenalty(entry, now: now)
        entry.failures += 1
        entry.samples += 1
        entry.consecutiveFailures += 1
        entry.lastFailureAt = now
        entry.penalty = min(maxPenalty, decayed + weight)
        entry.lastPenaltyAt = now
        if entry.failures > 100 {
            entry.successes = max(0, entry.successes / 2)
            entry.failures = max(1, entry.failures / 2)
            entry.samples = max(1, entry.samples / 2)
            entry.totalLatency /= 2
        }
        all[k] = entry
        saveAll(all)
        lock.unlock()
    }

    private static func failureWeight(_ error: Error) -> Double {
        if let failure = error as? ProviderHTTPError {
            if failure.status == 429 || failure.status == 402 || failure.status == 403 { return penaltyPerRateLimit }
            return penaltyPerFail
        }
        if let agentError = error as? AgentError, let failure = agentError.providerHTTPFailure {
            if failure.status == 429 || failure.status == 402 || failure.status == 403 { return penaltyPerRateLimit }
            return penaltyPerFail
        }
        return penaltyPerFail
    }

    static func score(provider: AIProviderKind, model: String, now: Date = Date()) -> FreePoolScore {
        let entry = health(provider: provider, model: model, now: now)
        let reliability = Double(entry.successes + 1) / Double(entry.successes + entry.failures + 2)
        let averageLatency = entry.successes > 0 ? entry.totalLatency / Double(entry.successes) : nil
        let speed: Double
        if let averageLatency {
            speed = 1.0 / (1.0 + max(0, averageLatency) / 8.0)
        } else {
            speed = 0.5
        }
        let rateLimit = max(0.25, 1.0 - entry.penalty * 0.08)
        let headroom = FreeUsageStore.headroomFactor(provider: provider, now: now)
        let base = 0.65 * reliability + 0.35 * speed
        let total = base * headroom * rateLimit
        return FreePoolScore(
            score: total,
            reliability: reliability,
            speed: speed,
            headroom: headroom,
            rateLimit: rateLimit,
            averageLatency: averageLatency,
            samples: entry.samples,
            penalty: entry.penalty
        )
    }

    /// Orders candidates by descending smart score; the manual/discovery
    /// priority breaks ties so the user's preferred order is respected until
    /// real health data differentiates models.
    static func sortCandidates<T>(_ items: [T], provider: (T) -> AIProviderKind, model: (T) -> String, priority: (T) -> Int, now: Date = Date()) -> [T] {
        let scored = items.enumerated().map { index, item -> (item: T, score: Double, priority: Int, index: Int) in
            let s = score(provider: provider(item), model: model(item), now: now)
            return (item, s.score, priority(item), index)
        }
        return scored.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.index < rhs.index
        }.map(\.item)
    }

    static func resetAll() {
        lock.lock()
        saveAll([:])
        lock.unlock()
    }
}
