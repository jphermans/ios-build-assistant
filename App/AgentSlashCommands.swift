import Foundation

struct AgentSlashCommand: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var description: String
    var template: String
    var enabled: Bool
    var builtIn: Bool

    init(id: String = UUID().uuidString.lowercased(), name: String, description: String, template: String, enabled: Bool = true, builtIn: Bool = false) {
        self.id = id
        self.name = name
        self.description = description
        self.template = template
        self.enabled = enabled
        self.builtIn = builtIn
    }
}

struct AgentSlashExpansion: Equatable {
    let expandedPrompt: String
    let command: AgentSlashCommand?
    let arguments: String
}

/// Custom slash commands stored in `settings.sqlite3` (`agent.slashCommands.v1`).
/// Invoked when the first token of the prompt is `/command-name`; the rest of
/// the prompt becomes `$ARGUMENTS` in the command template.
enum AgentSlashCommandStore {
    static let storageKey = "agent.slashCommands.v1"
    static let maxNameLength = 32
    static let maxTemplateLength = 12_000

    static let defaults: [AgentSlashCommand] = [
        AgentSlashCommand(id: "builtin-review", name: "review", description: "Review for bugs and reliability issues", template: "Review the app for bugs, reliability issues, accessibility problems and edge cases. Preserve the existing concept, features and visual design; fix concrete problems, verify the build and summarize each fix.\n\nAdditional focus: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-tests", name: "tests", description: "Add focused Swift Testing unit tests", template: "Add or update focused Swift Testing unit tests for the app's models, stores and core logic without changing app behaviour. Keep tests deterministic and verify they compile.\n\nFocus: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-fix-build", name: "fix-build", description: "Fix compiler errors at the root cause", template: "Diagnose the latest build or compile errors at the root cause and apply the minimal correct fixes. Verify the Swift syntax and summarize the changed files.\n\nContext: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-polish-ui", name: "polish-ui", description: "Improve UI polish without changing features", template: "Polish the app's UI — spacing, hierarchy, contrast, typography and adaptive layout — while preserving every existing feature and the overall concept. Do not remove functionality. Verify the build.\n\nFocus: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-commit", name: "commit", description: "Prepare clean, descriptive git commits", template: "Inspect the current git status and diff, then commit the changes in clean logical commits with clear messages. Use the agent terminal when available; never commit secrets, tokens or credentials.\n\nInstructions: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-compact", name: "compact", description: "Summarize the work so far into a short state note", template: "Summarize the work done so far in this run into a short, dense state note I can paste as the first message of a fresh run: the app architecture, the files that matter, decisions and constraints, what is finished and what remains. Keep it under 400 words and reference file paths.\n\nFocus: $ARGUMENTS", builtIn: true),
        AgentSlashCommand(id: "builtin-app-store", name: "app-store", description: "Improve App Store listing and metadata", template: "Review the app for App Store readiness: concise title/subtitle, clear description, keywords, screenshots guidance and privacy/category fit. Update metadata files when present and report what changed.\n\nFocus: $ARGUMENTS", builtIn: true)
    ]

    static func normalizedName(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasPrefix("/") { value.removeFirst() }
        value = value.replacingOccurrences(of: " ", with: "-")
        value = String(value.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        if value.count > maxNameLength { value = String(value.prefix(maxNameLength)) }
        return value
    }

    static func isValidName(_ name: String) -> Bool {
        name.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil
    }

    static func load() -> [AgentSlashCommand] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AgentSlashCommand].self, from: data),
              !decoded.isEmpty else { return defaults }
        return decoded
    }

    static func save(_ commands: [AgentSlashCommand]) {
        let normalized = commands.map { command -> AgentSlashCommand in
            var copy = command
            copy.name = normalizedName(copy.name)
            copy.description = copy.description.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.template = String(copy.template.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTemplateLength))
            return copy
        }.filter { isValidName($0.name) && !$0.template.isEmpty }
        if let data = try? JSONEncoder().encode(normalized) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func resetToDefaults() {
        if let data = try? JSONEncoder().encode(defaults) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func enabledCommands() -> [AgentSlashCommand] {
        load().filter { $0.enabled && isValidName($0.name) && !$0.template.isEmpty }
    }

    /// Expands a `/command-name arguments` prompt when the first token matches
    /// an enabled command. Unknown commands and mid-prompt `/skill` tokens are
    /// left untouched so Agent Skills keep working.
    static func expand(_ prompt: String, commands: [AgentSlashCommand]? = nil) -> AgentSlashExpansion {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return AgentSlashExpansion(expandedPrompt: prompt, command: nil, arguments: "") }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return AgentSlashExpansion(expandedPrompt: prompt, command: nil, arguments: "") }
        let rawName = String(first).trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
        let name = normalizedName(rawName)
        let list = commands ?? enabledCommands()
        guard let command = list.first(where: { $0.enabled && $0.name == name }) else {
            return AgentSlashExpansion(expandedPrompt: prompt, command: nil, arguments: "")
        }
        let arguments = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        var expanded = command.template
        if expanded.contains("$ARGUMENTS") {
            expanded = expanded.replacingOccurrences(of: "$ARGUMENTS", with: arguments)
        } else if !arguments.isEmpty {
            expanded += "\n\nAdditional instructions: \(arguments)"
        }
        return AgentSlashExpansion(expandedPrompt: expanded.trimmingCharacters(in: .whitespacesAndNewlines), command: command, arguments: arguments)
    }
}
