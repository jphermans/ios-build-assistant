import Foundation

struct AgentUsageRecord: Codable, Equatable, Identifiable {
    let id: String
    let date: Date
    let project: String
    let provider: String
    let model: String
    let inputTokens: Int
    let outputTokens: Int
    let estimated: Bool
    let contextTokens: Int

    var totalTokens: Int { inputTokens + outputTokens }
    var estimatedCostUSD: Double {
        guard let price = AgentUsageStore.price(provider: provider, model: model) else { return 0 }
        if provider.lowercased().contains("horde") { return 0 }
        return Double(inputTokens) / 1_000_000 * price.input + Double(outputTokens) / 1_000_000 * price.output
    }
    var priceAvailable: Bool { AgentUsageStore.price(provider: provider, model: model) != nil }
}

struct AgentUsageTotals: Equatable {
    var requests: Int
    var inputTokens: Int
    var outputTokens: Int
    var estimatedCostUSD: Double

    var totalTokens: Int { inputTokens + outputTokens }
}

/// Token usage and estimated cost tracking, stored compactly in SQLite
/// (`agent.usage.v1`). Prompt/response content is never stored here.
enum AgentUsageStore {
    static let storageKey = "agent.usage.v1"
    static let maxRecords = 500
    private static let lock = NSLock()
    private static var activeProject: String = ""

    static func setActiveProject(_ name: String) {
        lock.lock(); activeProject = name; lock.unlock()
    }

    static func clearActiveProject() {
        lock.lock(); activeProject = ""; lock.unlock()
    }

    static func currentProject() -> String {
        lock.lock(); defer { lock.unlock() }; return activeProject
    }

    /// Extracts actual token usage from OpenAI-compatible, Anthropic and Google
    /// JSON responses. Returns nil when the provider omitted usage.
    static func extractUsage(from data: Data) -> (input: Int, output: Int)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let usage = json["usage"] as? [String: Any] {
            let input = (usage["prompt_tokens"] as? Int) ?? (usage["input_tokens"] as? Int) ?? (usage["promptTokens"] as? Int)
            let output = (usage["completion_tokens"] as? Int) ?? (usage["output_tokens"] as? Int) ?? (usage["completionTokens"] as? Int)
            if let input, let output { return (input, output) }
            if let input { return (input, max(0, (usage["total_tokens"] as? Int ?? input) - input)) }
            if let output { return (0, output) }
        }
        if let usage = json["usageMetadata"] as? [String: Any] {
            let input = (usage["promptTokenCount"] as? Int) ?? 0
            let output = (usage["candidatesTokenCount"] as? Int) ?? 0
            if input > 0 || output > 0 { return (input, output) }
        }
        if let response = json["response"] as? [String: Any], let usage = response["usage"] as? [String: Any] {
            let input = (usage["input_tokens"] as? Int) ?? (usage["prompt_tokens"] as? Int) ?? 0
            let output = (usage["output_tokens"] as? Int) ?? (usage["completion_tokens"] as? Int) ?? 0
            if input > 0 || output > 0 { return (input, output) }
        }
        return nil
    }

    /// Model context window estimate used by the context meter.
    static func contextWindow(provider: String, model: String) -> Int {
        let m = model.lowercased()
        let p = provider.lowercased()
        if p.contains("foundation") || m == "system" { return 4_096 }
        if m.contains("gemini") { return 1_000_000 }
        if m.contains("claude") {
            if m.contains("1m") { return 1_000_000 }
            if m.contains("haiku") { return 200_000 }
            return 200_000
        }
        if m.contains("gpt-5") || m.contains("o3") || m.contains("o4") { return 400_000 }
        if m.contains("gpt-4.1") || m.contains("gpt-4o") || m.contains("gpt-4") { return 128_000 }
        if m.contains("deepseek") { return 128_000 }
        if m.contains("llama") || m.contains("mistral") || m.contains("qwen") { return 128_000 }
        return 128_000
    }

    static func price(provider: String, model: String) -> (input: Double, output: Double)? {
        let p = provider.lowercased()
        let m = model.lowercased()
        if p.contains("foundation") || p.contains("horde") || m == "system" { return (0, 0) }
        if m.contains(":free") { return (0, 0) }
        if m.contains("claude") {
            if m.contains("opus") { return (15, 75) }
            if m.contains("haiku") { return (0.8, 4) }
            if m.contains("sonnet") { return (3, 15) }
            return (3, 15)
        }
        if m.contains("gpt-4o-mini") { return (0.15, 0.6) }
        if m.contains("gpt-4o") { return (2.5, 10) }
        if m.contains("gpt-4.1-nano") { return (0.1, 0.4) }
        if m.contains("gpt-4.1-mini") { return (0.4, 1.6) }
        if m.contains("gpt-4.1") { return (2, 8) }
        if m.contains("gpt-5-mini") { return (0.25, 2) }
        if m.contains("gpt-5-nano") { return (0.05, 0.4) }
        if m.contains("gpt-5") { return (1.25, 10) }
        if m.contains("o4-mini") { return (1.1, 4.4) }
        if m.contains("o3-mini") { return (1.1, 4.4) }
        if m.contains("o3") { return (2, 8) }
        if m.contains("gemini") {
            if m.contains("flash") { return (0.3, 2.5) }
            if m.contains("pro") { return (1.25, 10) }
        }
        if m.contains("deepseek") {
            if m.contains("reasoner") || m.contains("r1") { return (0.55, 2.19) }
            return (0.27, 1.1)
        }
        return nil
    }

    static func load() -> [AgentUsageRecord] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AgentUsageRecord].self, from: data) else { return [] }
        return decoded
    }

    static func record(provider: String, model: String, inputTokens: Int, outputTokens: Int, estimated: Bool = false, project: String? = nil, contextTokens: Int? = nil) {
        guard inputTokens > 0 || outputTokens > 0 else { return }
        let window = contextWindow(provider: provider, model: model)
        let item = AgentUsageRecord(
            id: UUID().uuidString.lowercased(),
            date: Date(),
            project: (project ?? currentProject()).trimmingCharacters(in: .whitespacesAndNewlines),
            provider: provider,
            model: model,
            inputTokens: max(0, inputTokens),
            outputTokens: max(0, outputTokens),
            estimated: estimated,
            contextTokens: min(max(contextTokens ?? inputTokens, inputTokens), max(window, inputTokens))
        )
        var records = load()
        records.append(item)
        if records.count > maxRecords { records = Array(records.suffix(maxRecords)) }
        if let data = try? JSONEncoder().encode(records) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        if !item.project.isEmpty {
            SettingsDatabase.addProjectUsage(project: item.project, inputTokens: item.inputTokens, outputTokens: item.outputTokens, costUSD: item.estimatedCostUSD)
        }
    }

    static func recordResponse(data: Data, settings: AISettings, requestBodyBytes: Int? = nil) {
        let provider = settings.provider.rawValue
        let model = settings.trimmedModel
        if let usage = extractUsage(from: data) {
            record(provider: provider, model: model, inputTokens: usage.input, outputTokens: usage.output, estimated: false)
        } else if settings.provider != .appleLocal, settings.provider != .codex {
            // Conservative local estimate for providers that omit usage. 4 bytes ≈ 1 token.
            let input = min(250_000, max(1, (requestBodyBytes ?? 0) / 4))
            let output = min(100_000, max(1, data.count / 8))
            record(provider: provider, model: model, inputTokens: input, outputTokens: output, estimated: true)
        }
    }

    static func totals(_ records: [AgentUsageRecord] = load()) -> AgentUsageTotals {
        let input = records.reduce(0) { $0 + $1.inputTokens }
        let output = records.reduce(0) { $0 + $1.outputTokens }
        let cost = records.reduce(0.0) { $0 + $1.estimatedCostUSD }
        return AgentUsageTotals(requests: records.count, inputTokens: input, outputTokens: output, estimatedCostUSD: cost)
    }

    static func totalsByModel(_ records: [AgentUsageRecord] = load()) -> [(key: String, totals: AgentUsageTotals)] {
        var grouped: [String: [AgentUsageRecord]] = [:]
        for record in records {
            grouped["\(record.provider) · \(record.model)", default: []].append(record)
        }
        return grouped.map { ($0.key, totals($0.value)) }.sorted { $0.totals.totalTokens > $1.totals.totalTokens }
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        SettingsDatabase.resetProjectUsage()
    }

    // MARK: - Session budget

    static let budgetKey = "agent.budgetUSD.v1"
    static let budgetStopKey = "agent.budgetStop.v1"
    private static let budgetLock = NSLock()
    private static var budgetWindowStart: Date?

    /// Optional per-run budget in US dollars (0 = off).
    static var budgetUSD: Double {
        get { Double(SettingsDatabase.string(forKey: budgetKey) ?? "") ?? 0 }
        set { SettingsDatabase.set(newValue > 0 ? String(format: "%.2f", newValue) : "", forKey: budgetKey) }
    }

    /// When true the run stops once the budget is exceeded instead of only warning.
    static var budgetStopsRun: Bool {
        get { SettingsDatabase.bool(forKey: budgetStopKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: budgetStopKey) }
    }

    enum BudgetStatus: Equatable {
        case off
        case ok(spent: Double)
        case warning(spent: Double)
        case exceeded(spent: Double)

        var spent: Double {
            switch self {
            case .off: return 0
            case .ok(let s), .warning(let s), .exceeded(let s): return s
            }
        }
    }

    /// Marks the start of a new AI run so the budget applies per run.
    static func beginBudgetWindow(at date: Date = Date()) {
        budgetLock.lock(); budgetWindowStart = date; budgetLock.unlock()
    }

    static func spentInBudgetWindow(records: [AgentUsageRecord] = load(), now: Date = Date()) -> Double {
        budgetLock.lock(); let start = budgetWindowStart; budgetLock.unlock()
        let windowStart = start ?? Calendar.current.startOfDay(for: now)
        return records.filter { $0.date >= windowStart }.reduce(0.0) { $0 + $1.estimatedCostUSD }
    }

    static func budgetStatus(records: [AgentUsageRecord] = load()) -> BudgetStatus {
        let budget = budgetUSD
        guard budget > 0 else { return .off }
        let spent = spentInBudgetWindow(records: records)
        if spent >= budget { return .exceeded(spent: spent) }
        if spent >= budget * 0.8 { return .warning(spent: spent) }
        return .ok(spent: spent)
    }

    /// Non-nil when the run must stop because the budget is exceeded.
    static func budgetStopReason(records: [AgentUsageRecord] = load()) -> String? {
        guard budgetStopsRun else { return nil }
        guard case .exceeded(let spent) = budgetStatus(records: records) else { return nil }
        return String(format: "Session budget reached ($%.4f of $%.2f). Raise or clear the budget in Settings → Automation.", spent, budgetUSD)
    }

    /// Comma-separated export of the usage ledger for spreadsheets.
    static func csv(records: [AgentUsageRecord] = load()) -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["date,project,provider,model,input_tokens,output_tokens,total_tokens,estimated_cost_usd,estimated_usage,context_tokens"]
        for record in records {
            let fields = [
                formatter.string(from: record.date),
                record.project,
                record.provider,
                record.model,
                String(record.inputTokens),
                String(record.outputTokens),
                String(record.totalTokens),
                String(format: "%.6f", record.estimatedCostUSD),
                record.estimated ? "yes" : "no",
                String(record.contextTokens)
            ].map { field -> String in
                let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n")
                return needsQuotes ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
            }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func totalsByProject(_ records: [AgentUsageRecord] = load()) -> [(project: String, totals: AgentUsageTotals)] {
        var grouped: [String: [AgentUsageRecord]] = [:]
        for record in records {
            let name = record.project.isEmpty ? "No project" : record.project
            grouped[name, default: []].append(record)
        }
        return grouped.map { ($0.key, totals($0.value)) }.sorted { $0.totals.estimatedCostUSD > $1.totals.estimatedCostUSD }
    }
}

/// Thrown by the provider client when a session budget in stop mode is reached.
struct AgentBudgetExceededError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}
