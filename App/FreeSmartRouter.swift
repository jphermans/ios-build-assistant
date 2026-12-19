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
    private static let legacyDefaultsKey = "ai.freeUsage.v1"
    private static let lock = NSLock()

    private struct MonthArchive: Codable, Equatable {
        var providers: [String: Int] = [:]
        var models: [String: Int] = [:]
        var promptTokens: [String: Int] = [:]
        var completionTokens: [String: Int] = [:]
        var requests: [String: Int] = [:]
        var daily: [String: Int] = [:]

        var totalTokens: Int { providers.values.reduce(0, +) }
        var totalRequests: Int { requests.values.reduce(0, +) }
    }

    private struct Ledger: Codable {
        var month: String = ""
        var providers: [String: Int] = [:]
        var models: [String: Int] = [:]
        var promptTokens: [String: Int] = [:]
        var completionTokens: [String: Int] = [:]
        var requests: [String: Int] = [:]
        var daily: [String: Int] = [:]
        // Durable all-time counters (never reset by month rollover)
        var lifetimeTokens: [String: Int] = [:]
        var lifetimePromptTokens: [String: Int] = [:]
        var lifetimeCompletionTokens: [String: Int] = [:]
        var lifetimeRequests: [String: Int] = [:]
        var monthly: [String: MonthArchive] = [:]
        var firstUsedAt: Date? = nil
        var lastUpdatedAt: Date? = nil

        init(month: String = "") { self.month = month }

        private enum CodingKeys: String, CodingKey {
            case month, providers, models, promptTokens, completionTokens, requests, daily
            case lifetimeTokens, lifetimePromptTokens, lifetimeCompletionTokens, lifetimeRequests
            case monthly, firstUsedAt, lastUpdatedAt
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
            lifetimeTokens = try c.decodeIfPresent([String: Int].self, forKey: .lifetimeTokens) ?? [:]
            lifetimePromptTokens = try c.decodeIfPresent([String: Int].self, forKey: .lifetimePromptTokens) ?? [:]
            lifetimeCompletionTokens = try c.decodeIfPresent([String: Int].self, forKey: .lifetimeCompletionTokens) ?? [:]
            lifetimeRequests = try c.decodeIfPresent([String: Int].self, forKey: .lifetimeRequests) ?? [:]
            monthly = try c.decodeIfPresent([String: MonthArchive].self, forKey: .monthly) ?? [:]
            firstUsedAt = try c.decodeIfPresent(Date.self, forKey: .firstUsedAt)
            lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
        }

        var currentArchive: MonthArchive {
            MonthArchive(providers: providers, models: models, promptTokens: promptTokens, completionTokens: completionTokens, requests: requests, daily: daily)
        }

        mutating func applyCurrentArchive() {
            monthly[month] = currentArchive
        }
    }

    /// Durable usage ledger stored next to the app's protected data as an
    /// owner-only JSON file (mode 0600) so usage survives app restarts,
    /// updates and new iOS app creations. Unit-test command-line binaries use
    /// a throwaway temp file so tests never touch the real ledger; an explicit
    /// IOSBA_USAGE_LEDGER_PATH environment variable overrides the path.
    static var ledgerFileURL: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_USAGE_LEDGER_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-usage-ledger-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true).appendingPathComponent("usage-ledger.json")
    }

    private static var isIsolatedTestProcess: Bool {
        Bundle.main.bundleIdentifier == nil && ProcessInfo.processInfo.environment["IOSBA_USAGE_LEDGER_PATH"] == nil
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

    private static func decodeFile() -> Ledger? {
        guard let data = try? Data(contentsOf: ledgerFileURL),
              let ledger = try? JSONDecoder().decode(Ledger.self, from: data) else { return nil }
        return ledger
    }

    /// Loads the ledger from disk, migrating the legacy UserDefaults ledger
    /// once when no usage file exists yet. Archives a finished month and
    /// preserves lifetime totals when the UTC month changes.
    private static func loadRaw(now: Date, persistMigrations: Bool = true) -> Ledger {
        var ledger: Ledger
        if let fromFile = decodeFile() {
            ledger = fromFile
        } else if !isIsolatedTestProcess,
                  let legacyData = UserDefaults.standard.data(forKey: legacyDefaultsKey),
                  let legacy = try? JSONDecoder().decode(Ledger.self, from: legacyData) {
            ledger = legacy
            // An older ledger has no lifetime/monthly fields: seed them from
            // its current-month totals so existing usage is not lost.
            if legacy.lifetimeTokens.isEmpty && legacy.month == monthKey(now) {
                ledger.lifetimeTokens = legacy.providers
                ledger.lifetimePromptTokens = legacy.promptTokens
                ledger.lifetimeCompletionTokens = legacy.completionTokens
                ledger.lifetimeRequests = legacy.requests
            }
            if ledger.month.isEmpty { ledger.month = monthKey(now) }
            ledger.applyCurrentArchive()
            if ledger.firstUsedAt == nil, ledger.lifetimeTokens.values.reduce(0, +) > 0 { ledger.firstUsedAt = now }
            ledger.lastUpdatedAt = ledger.lastUpdatedAt ?? now
            if persistMigrations {
                if saveRaw(ledger) { UserDefaults.standard.removeObject(forKey: legacyDefaultsKey) }
            }
        } else {
            ledger = Ledger(month: monthKey(now))
        }
        let current = monthKey(now)
        if ledger.month != current {
            if !ledger.month.isEmpty {
                let old = ledger.currentArchive
                if old.totalTokens > 0 || old.totalRequests > 0 {
                    // Merge into any already-synced monthly snapshot for that month.
                    var merged = ledger.monthly[ledger.month] ?? MonthArchive()
                    for (k, v) in old.providers { merged.providers[k, default: 0] = max(merged.providers[k] ?? 0, v) }
                    for (k, v) in old.models { merged.models[k, default: 0] = max(merged.models[k] ?? 0, v) }
                    for (k, v) in old.promptTokens { merged.promptTokens[k, default: 0] = max(merged.promptTokens[k] ?? 0, v) }
                    for (k, v) in old.completionTokens { merged.completionTokens[k, default: 0] = max(merged.completionTokens[k] ?? 0, v) }
                    for (k, v) in old.requests { merged.requests[k, default: 0] = max(merged.requests[k] ?? 0, v) }
                    for (k, v) in old.daily { merged.daily[k, default: 0] = max(merged.daily[k] ?? 0, v) }
                    ledger.monthly[ledger.month] = merged
                }
            }
            ledger.month = current
            ledger.providers = [:]
            ledger.models = [:]
            ledger.promptTokens = [:]
            ledger.completionTokens = [:]
            ledger.requests = [:]
            ledger.daily = [:]
            if persistMigrations { _ = saveRaw(ledger) }
        }
        return ledger
    }

    @discardableResult
    private static func saveRaw(_ ledger: Ledger) -> Bool {
        let fm = FileManager.default
        let directory = ledgerFileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !isIsolatedTestProcess {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
            let data = try JSONEncoder().encode(ledger)
            try data.write(to: ledgerFileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ledgerFileURL.path)
            return true
        } catch {
            // Last-resort fallback so usage is not lost if the file cannot be written.
            if !isIsolatedTestProcess, let data = try? JSONEncoder().encode(ledger) {
                UserDefaults.standard.set(data, forKey: legacyDefaultsKey)
            }
            return false
        }
    }

    /// Loads the persisted usage ledger at app launch/restart and before AI app
    /// creation. Safe to call repeatedly; posts `.freeUsageChanged` when data
    /// was rolled over or migrated.
    @discardableResult
    static func bootstrap(now: Date = Date()) -> Int {
        lock.lock()
        let before = decodeFile()?.month
        let ledger = loadRaw(now: now)
        let lifetime = ledger.lifetimeTokens.values.reduce(0, +)
        let changed = before != ledger.month || before == nil
        lock.unlock()
        NotificationCenter.default.post(name: .freeUsageChanged, object: nil)
        _ = changed
        return lifetime
    }

    static func estimateTokens(characters: Int) -> Int {
        max(1, characters / 4)
    }

    /// Records estimated input/output tokens and a request count after a
    /// successful completion. Persists immediately to the durable ledger file
    /// and updates lifetime + monthly history so nothing is lost on restart.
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
        ledger.lifetimeTokens[providerRaw, default: 0] += tokens
        ledger.lifetimePromptTokens[providerRaw, default: 0] += promptTokens
        ledger.lifetimeCompletionTokens[providerRaw, default: 0] += completionTokens
        ledger.lifetimeRequests[providerRaw, default: 0] += 1
        ledger.firstUsedAt = ledger.firstUsedAt ?? now
        ledger.lastUpdatedAt = now
        // Keep only the last ~90 days of dashboard buckets.
        let cutoff = dayKey(now.addingTimeInterval(-90 * 86_400))
        ledger.daily = ledger.daily.filter { $0.key >= cutoff }
        ledger.applyCurrentArchive()
        _ = saveRaw(ledger)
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

    // MARK: Durable lifetime + monthly history

    static func lifetimeTokens(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).lifetimeTokens[provider.rawValue] ?? 0
    }

    static func lifetimeTotalTokens(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).lifetimeTokens.values.reduce(0, +)
    }

    static func lifetimeRequests(now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).lifetimeRequests.values.reduce(0, +)
    }

    static func lifetimeRequests(provider: AIProviderKind, now: Date = Date()) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).lifetimeRequests[provider.rawValue] ?? 0
    }

    static func firstUsedAt(now: Date = Date()) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).firstUsedAt
    }

    static func lastUpdatedAt(now: Date = Date()) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return loadRaw(now: now, persistMigrations: false).lastUpdatedAt
    }

    /// Monthly totals oldest first, including the current month and archived
    /// previous months stored in the durable ledger.
    static func monthlyTotals(months: Int = 6, now: Date = Date()) -> [(key: String, tokens: Int, requests: Int)] {
        lock.lock()
        defer { lock.unlock() }
        let ledger = loadRaw(now: now, persistMigrations: false)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        var keys: [String] = []
        for offset in stride(from: max(0, months - 1), through: 0, by: -1) {
            if let date = cal.date(byAdding: .month, value: -offset, to: now) {
                let key = monthKey(date)
                if !keys.contains(key) { keys.append(key) }
            }
        }
        for key in ledger.monthly.keys.sorted() where !keys.contains(key) && keys.count < months {
            keys.append(key)
        }
        return keys.sorted().map { key in
            let archive = key == ledger.month ? ledger.currentArchive : (ledger.monthly[key] ?? MonthArchive())
            return (key, archive.totalTokens, archive.totalRequests)
        }
    }

    /// Daily estimated token totals for the last `days` days, oldest first.
    static func dailyTotals(days: Int = 7, now: Date = Date()) -> [(key: String, tokens: Int)] {
        lock.lock()
        defer { lock.unlock() }
        let ledger = loadRaw(now: now, persistMigrations: false)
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
        try? FileManager.default.removeItem(at: ledgerFileURL)
        if !isIsolatedTestProcess {
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        }
        lock.unlock()
        NotificationCenter.default.post(name: .freeUsageChanged, object: nil)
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

// MARK: - Task/prompt aware routing

enum AgentTaskKind: String, Codable, CaseIterable, Identifiable {
    case general = "General"
    case createApp = "Create app"
    case editApp = "Edit app"
    case fixBuild = "Fix build errors"
    case helperPlan = "Plan / small edit"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "circle.grid.2x2"
        case .createApp: return "plus.app.fill"
        case .editApp: return "square.and.pencil"
        case .fixBuild: return "wrench.and.screwdriver.fill"
        case .helperPlan: return "bolt.fill"
        }
    }

    var shortLabel: String {
        switch self {
        case .general: return "general"
        case .createApp: return "create"
        case .editApp: return "edit"
        case .fixBuild: return "fix"
        case .helperPlan: return "helper"
        }
    }

    var explanation: String {
        switch self {
        case .general:
            return "No specific task context — balanced routing."
        case .createApp:
            return "New app generation: prefers free CODE models with the strongest coding signals and catalog intelligence rank, plus reliable/speedier providers."
        case .editApp:
            return "Existing-app changes: prefers free CODE models with strong coding/reasoning signals and good catalog intelligence rank."
        case .fixBuild:
            return "Compiler/build repair: prefers free reasoning + coding models (R1/reasoning/DeepSeek/Claude/GPT/Gemini Pro/Pro/QwQ/coder families) with the best intelligence rank."
        case .helperPlan:
            return "Planning outline and small localized edits: prefers fast, lightweight free models (flash/mini/small/lite/nano/haiku/instant/fast/8b/7b…) with good catalog speed rank."
        }
    }
}

enum AgentTaskClassifier {
    static func looksLikeFixPrompt(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        let fixWords = ["fix", "error", "errors", "crash", "crashes", "bug", "broken", "compile", "compiler", "build fail", "failed to build", "doesn't work", "does not work", "not working", "repair", "warning", "warnings"]
        return fixWords.contains(where: { lower.contains($0) })
    }

    static func looksLikeHelperPrompt(_ prompt: String) -> Bool {
        let lower = prompt.lowercased()
        let helperWords = ["plan", "outline", "rename", "small change", "quick change", "minor", "tiny change", "one line", "typo", "change the title", "change the color", "change the label"]
        return helperWords.contains(where: { lower.contains($0) })
    }

    /// Classifies a task from the workflow context first, then prompt wording.
    static func classify(prompt: String, isEdit: Bool, isRepair: Bool, isHelper: Bool = false, isSmallEdit: Bool = false) -> AgentTaskKind {
        if isHelper { return .helperPlan }
        if isRepair { return .fixBuild }
        if isEdit {
            if looksLikeFixPrompt(prompt) { return .fixBuild }
            if isSmallEdit { return .helperPlan }
            return .editApp
        }
        return .createApp
    }

    /// Classifies a prompt typed into the router's Task & Prompt page when no
    /// workflow context is known. Defaults to Create app for build/create asks.
    static func classifyPrompt(_ prompt: String) -> AgentTaskKind {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .createApp }
        let lower = trimmed.lowercased()
        if looksLikeFixPrompt(trimmed) && !(lower.contains("new app") || lower.contains("create an app") || lower.contains("build an app")) {
            return .fixBuild
        }
        let editWords = ["edit", "change", "update", "modify", "adjust", "add a ", "remove ", "rename", "replace", "existing app", "refactor"]
        if editWords.contains(where: { lower.contains($0) }) && !(lower.contains("build a") || lower.contains("create an app") || lower.contains("new app")) {
            return looksLikeHelperPrompt(trimmed) ? .helperPlan : .editApp
        }
        if looksLikeHelperPrompt(trimmed) { return .helperPlan }
        return .createApp
    }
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
    /// Task/prompt-specific fitness multiplier applied to the overall score
    /// (1.0 for the neutral General task). Values > 1 mean the model fits the
    /// task's category/purpose; < 1 means it is a poor fit.
    let taskFit: Double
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

    /// Task/prompt-specific fitness for a model (category + coding/reasoning
    /// or fast/lightweight signals + FreeLLMAPI catalog intelligence/speed ranks).
    /// Returns the multiplier applied to the health score and a short reason.
    static func taskFit(provider: AIProviderKind, model: String, task: AgentTaskKind) -> (fit: Double, reason: String) {
        guard task != .general else { return (1.0, "balanced general routing") }
        let category = ModelCatalog.classifyCategory(id: model, name: nil)
        if category == .image {
            return (0.05, "image-generation model — not suitable for coding tasks")
        }
        let lower = model.lowercased()
        let reasoningHints = ["r1", "reason", "thinking", "qwq", "deepseek", "claude", "sonnet", "opus", "gpt-5", "gpt-4.1", "gemini-2.5-pro", "gemini-3", "o3", "o4", "coder", "codestral", "devstral"]
        let codingHints = ["coder", "code", "codestral", "devstral", "starcoder", "codex", "deepseek", "qwen", "glm", "kimi", "claude", "gpt", "gemini", "llama", "mistral", "grok"]
        let lightHints = ["flash", "mini", "small", "lite", "nano", "haiku", "instant", "fast", "scout", "8b", "7b", "4b", "3b", "1b", "12b", "14b"]
        let catalog = FreeLLMCatalogStore.catalogModel(for: provider, model: model)
        var fit = category == .code ? 1.0 : 0.82
        var reason = category == .code ? "code model" : "general text model"
        switch task {
        case .general:
            break
        case .createApp, .editApp, .fixBuild:
            if lightHints.contains(where: { lower.contains($0) }) && task != .fixBuild {
                fit += 0.12
                reason += " + fast/lightweight variant"
            }
            if reasoningHints.contains(where: { lower.contains($0) }) {
                fit += task == .fixBuild ? 0.28 : 0.10
                reason += " + reasoning/coding family"
            } else if codingHints.contains(where: { lower.contains($0) }) {
                fit += task == .fixBuild ? 0.18 : 0.12
                reason += " + coding family"
            }
            if let rank = catalog?.intelligenceRank {
                let bonus = Double(max(0, min(100, 100 - rank))) / 100.0 * (task == .fixBuild ? 0.25 : 0.18)
                fit += bonus
                reason += " + catalog intelligence rank \(rank)"
            }
            if let speed = catalog?.speedRank, speed <= 4 {
                fit += 0.05
                reason += " + fast catalog rank \(speed)"
            }
            if task == .fixBuild, lightHints.contains(where: { lower.contains($0) }) {
                fit -= 0.08
                reason += " − lightweight (less suited to complex build fixes)"
            }
        case .helperPlan:
            if lightHints.contains(where: { lower.contains($0) }) {
                fit += 0.35
                reason += " + fast/lightweight model for planning & small edits"
            } else if let size = catalog?.sizeLabel?.lowercased(), size.contains("small") || size.contains("medium") {
                fit += 0.15
                reason += " + small/medium catalog size"
            } else {
                fit -= 0.08
                reason += " − heavier model for quick planning"
            }
            if let speed = catalog?.speedRank {
                fit += Double(max(0, min(15, 15 - speed))) / 15.0 * 0.25
                reason += " + catalog speed rank \(speed)"
            }
            if let rank = catalog?.intelligenceRank, rank > 90 {
                fit -= 0.10
            }
        }
        let clamped = max(0.25, min(1.40, fit))
        return (clamped, reason)
    }

    static func score(provider: AIProviderKind, model: String, task: AgentTaskKind = .general, now: Date = Date()) -> FreePoolScore {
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
        let base: Double
        let fit: Double
        if task == .general {
            fit = 1.0
            base = 0.65 * reliability + 0.35 * speed
        } else {
            let fitness = taskFit(provider: provider, model: model, task: task)
            fit = fitness.fit
            let taskSpeedWeight: Double = task == .helperPlan ? 0.45 : 0.30
            base = (1.0 - taskSpeedWeight) * reliability + taskSpeedWeight * speed
        }
        let total = base * headroom * rateLimit * (task == .general ? 1.0 : fit)
        return FreePoolScore(
            score: total,
            reliability: reliability,
            speed: speed,
            headroom: headroom,
            rateLimit: rateLimit,
            averageLatency: averageLatency,
            samples: entry.samples,
            penalty: entry.penalty,
            taskFit: fit
        )
    }

    /// Orders candidates by descending smart score; the manual/discovery
    /// priority breaks ties so the user's preferred order is respected until
    /// real health data differentiates models.
    static func sortCandidates<T>(_ items: [T], provider: (T) -> AIProviderKind, model: (T) -> String, priority: (T) -> Int, task: AgentTaskKind = .general, now: Date = Date()) -> [T] {
        let scored = items.enumerated().map { index, item -> (item: T, score: Double, priority: Int, index: Int) in
            let s = score(provider: provider(item), model: model(item), task: task, now: now)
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


// MARK: - Last task/prompt selection (router view "speak")

struct FreeRouterTaskSelection: Codable, Equatable {
    var task: AgentTaskKind
    var promptSummary: String
    var provider: String
    var model: String
    var fit: Double
    var fitReason: String
    var score: Double
    var timestamp: Date
    var label: String { "\(provider) · \(model)" }
}

enum FreeRouterTaskStore {
    private static let storageKey = "ai.freeRouterLastTask.v1"

    static var last: FreeRouterTaskSelection? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(FreeRouterTaskSelection.self, from: data)
    }

    static func record(task: AgentTaskKind, prompt: String, provider: AIProviderKind, model: String, fit: Double, fitReason: String, score: Double, now: Date = Date()) {
        let summary = prompt.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = FreeRouterTaskSelection(
            task: task,
            promptSummary: String(summary.prefix(180)),
            provider: provider.rawValue,
            model: model,
            fit: fit,
            fitReason: fitReason,
            score: score,
            timestamp: now
        )
        if let data = try? JSONEncoder().encode(selection) {
            UserDefaults.standard.set(data, forKey: storageKey)
            NotificationCenter.default.post(name: .freeRouterTaskChanged, object: nil)
        }
    }

    static func resetAll() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        NotificationCenter.default.post(name: .freeRouterTaskChanged, object: nil)
    }
}

extension Notification.Name {
    static let freeRouterTaskChanged = Notification.Name("io.jphsystems.freeRouterTaskChanged")
}
