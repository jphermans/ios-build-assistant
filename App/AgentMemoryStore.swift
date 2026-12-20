import Foundation

/// One successful coding-agent run remembered for later projects.
struct AgentMemoryEntry: Codable, Equatable, Identifiable {
    var id: String
    var createdAt: Date
    var appName: String
    var promptSummary: String
    var files: [String]
    var provider: String
    var model: String
}

/// Lightweight Hermes-style memory for the coding agent:
/// - user preferences / project notes (edited in AI Settings, stored as a string);
/// - a compact list of recent successful app generations, so later runs can reuse
///   the same architecture and convention hints without storing whole projects.
struct AgentMemoryStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let fileName = "agent-memory.json"
    static let notesKey = "ai.agentMemoryNotes.v1"
    static let entriesKey = "ai.agentMemoryEntries.v1"
    static let maxEntries = 12
    static let maxPromptCharacters = 280

    let fileURL: URL

    init(fileURL: URL = AgentMemoryStore.defaultFileURL) {
        self.fileURL = fileURL.standardizedFileURL
    }

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    /// Free-form instructions the user wants the agent to remember for every run.
    static var notes: String {
        get { SettingsDatabase.string(forKey: notesKey) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                SettingsDatabase.remove(forKey: notesKey)
            } else {
                SettingsDatabase.set(String(trimmed.prefix(2_000)), forKey: notesKey)
            }
        }
    }

    /// Recent successful runs, newest first (stored in the settings SQLite DB;
    /// a legacy agent-memory.json file is imported once when no DB row exists).
    func load() -> [AgentMemoryEntry] {
        var data = SettingsDatabase.data(forKey: Self.entriesKey)
        let fm = FileManager.default
        if data != nil {
            // Database already holds memory; remove any leftover legacy file.
            if fm.fileExists(atPath: fileURL.path) { try? fm.removeItem(at: fileURL) }
        } else if let legacy = try? Data(contentsOf: fileURL), !legacy.isEmpty {
            data = legacy
            if SettingsDatabase.set(legacy, forKey: Self.entriesKey) {
                try? fm.removeItem(at: fileURL)
            }
        }
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let decoded = try? decoder.decode([AgentMemoryEntry].self, from: data) else { return [] }
        return decoded.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func add(appName: String, prompt: String, files: [AgentFile], provider: String, model: String) -> AgentMemoryEntry? {
        let cleanedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return nil }
        let collapsedPrompt = prompt
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        let summary = String(collapsedPrompt.prefix(Self.maxPromptCharacters))
        let paths = files.map(\.path)
        var entries = load()
        let entry = AgentMemoryEntry(
            id: UUID().uuidString.lowercased(),
            createdAt: Date(),
            appName: cleanedName,
            promptSummary: summary,
            files: paths,
            provider: provider,
            model: model
        )
        // Replace an earlier entry for the same app so repeated iterations stay compact.
        entries.removeAll { $0.appName.caseInsensitiveCompare(cleanedName) == .orderedSame }
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(entries) else { return nil }
        return SettingsDatabase.set(data, forKey: Self.entriesKey) ? entry : nil
    }

    func clear() {
        SettingsDatabase.remove(forKey: Self.entriesKey)
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Prompt section injected into the coding agent system prompt.
    static func promptSection(notes: String, entries: [AgentMemoryEntry]) -> String {
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = []
        if !trimmedNotes.isEmpty {
            lines.append("User preferences and project notes (apply when relevant; the current request still wins):\n" + String(trimmedNotes.prefix(2_000)))
        }
        if !entries.isEmpty {
            let recent = entries.prefix(5).map { entry -> String in
                let files = entry.files.prefix(8).joined(separator: ", ")
                return "- \(entry.appName): \(entry.promptSummary) [files: \(files); model: \(entry.provider) · \(entry.model)]"
            }
            lines.append("Recent successful apps built in this app (reuse useful architecture/convention hints; do not copy unrelated features):\n" + recent.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n\n")
    }
}
