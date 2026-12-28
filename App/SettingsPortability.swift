import Foundation

/// Portable JSON settings bundle: AI preferences, saved profiles, MCP server
/// configuration (secrets excluded), agent hooks, slash commands, permission
/// rules, automations, budgets, agent memory notes and foldable-card layout.
/// Never includes the tokens table or any API key.
enum SettingsPortability {
    static let formatVersion = 1

    struct Entry: Codable {
        let key: String
        let encoding: String
        let value: String
    }

    struct Bundle: Codable {
        let formatVersion: Int
        let exportedAt: String
        let entries: [Entry]
    }

    struct ImportResult: Equatable {
        let imported: Int
        let skipped: Int
        let categories: [String]
        var summary: String {
            "Imported \(imported) setting\(imported == 1 ? "" : "s")" + (skipped > 0 ? ", skipped \(skipped)" : "") + (categories.isEmpty ? "." : " (\(categories.joined(separator: ", "))).")
        }
    }

    static let allowedPrefixes: [String] = [
        "ai.provider.",
        "ai.profiles.",
        "ai.fallbackChain.",
        "ai.openaiCompatible",
        "ai.mcpServers",
        "ai.useMCP",
        "ai.agentMemoryNotes",
        "agent.hooks",
        "agent.slashCommands",
        "agent.permissionRules",
        "agent.autoMode",
        "agent.planApproval",
        "agent.planOnly",
        "agent.workspaceTool",
        "agent.reviewChanges",
        "agent.autoVerifyAfterEdit",
        "agent.webSearch",
        "agent.budget",
        "agent.automation",
        "settings.fold.",
        "help.sidebar."
    ]

    static func category(for key: String) -> String? {
        guard allowedPrefixes.contains(where: { key.hasPrefix($0) }) else { return nil }
        let lower = key.lowercased()
        if lower.contains("token") || lower.contains("apikey") || lower.contains("api_key") || lower.contains("secret") || lower.contains("passphrase") { return nil }
        if key.hasPrefix("ai.mcpServers") || key.hasPrefix("ai.useMCP") { return "MCP servers" }
        if key.hasPrefix("settings.fold.") || key.hasPrefix("help.sidebar.") { return "Layout" }
        if key.hasPrefix("agent.automation") { return "Automations" }
        if key.hasPrefix("ai.") { return "AI settings" }
        return "Agent automation"
    }

    static func portableKeys() -> [String] {
        SettingsDatabase.keys().filter { category(for: $0) != nil }.sorted()
    }

    static func exportData() -> Data? {
        var entries: [Entry] = []
        for key in portableKeys() {
            guard let data = SettingsDatabase.data(forKey: key) else { continue }
            if let text = String(data: data, encoding: .utf8) {
                // Never export values that look like credentials.
                if SecretRedactor.redact(text) != text { continue }
                entries.append(Entry(key: key, encoding: "utf8", value: text))
            } else {
                entries.append(Entry(key: key, encoding: "base64", value: data.base64EncodedString()))
            }
        }
        let bundle = Bundle(formatVersion: formatVersion, exportedAt: ISO8601DateFormatter().string(from: Date()), entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(bundle)
    }

    static func summaryText() -> String {
        var counts: [String: Int] = [:]
        for key in portableKeys() {
            if let cat = category(for: key) { counts[cat, default: 0] += 1 }
        }
        if counts.isEmpty { return "Nothing to export yet." }
        return counts.keys.sorted().map { "\(counts[$0] ?? 0) \($0.lowercased())" }.joined(separator: " · ")
    }

    @discardableResult
    static func importData(_ data: Data) throws -> ImportResult {
        let bundle = try JSONDecoder().decode(Bundle.self, from: data)
        guard bundle.formatVersion <= formatVersion else {
            throw NSError(domain: "SettingsPortability", code: 1, userInfo: [NSLocalizedDescriptionKey: "This settings bundle was made by a newer version of the app."])
        }
        var imported = 0
        var skipped = 0
        var categories: Set<String> = []
        for entry in bundle.entries {
            guard let cat = category(for: entry.key) else { skipped += 1; continue }
            let payload: Data?
            if entry.encoding == "base64" {
                payload = Data(base64Encoded: entry.value)
            } else {
                payload = Data(entry.value.utf8)
            }
            guard let payload else { skipped += 1; continue }
            if SettingsDatabase.set(payload, forKey: entry.key) {
                imported += 1
                categories.insert(cat)
            } else {
                skipped += 1
            }
        }
        return ImportResult(imported: imported, skipped: skipped, categories: categories.sorted())
    }
}
