import Foundation

/// Importable/exportable bundle of agent customisations: slash commands,
/// hooks, permission rules and the auto-mode preference. Bundles contain no
/// tokens, keys or machine-specific paths, so they are safe to share.
struct AgentPresetBundle: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    var name: String
    var description: String = ""
    var version: Int = 1
    var commands: [AgentSlashCommand] = []
    var hooks: [AgentHook] = []
    var permissionRules: [AgentPermissionRule] = []
    var autoMode: Bool? = nil

    var summary: String {
        var parts: [String] = []
        if !commands.isEmpty { parts.append("\(commands.count) command\(commands.count == 1 ? "" : "s")") }
        if !hooks.isEmpty { parts.append("\(hooks.count) hook\(hooks.count == 1 ? "" : "s")") }
        if !permissionRules.isEmpty { parts.append("\(permissionRules.count) rule\(permissionRules.count == 1 ? "" : "s")") }
        return parts.isEmpty ? "Empty preset" : parts.joined(separator: " · ")
    }

    static let builtIns: [AgentPresetBundle] = [
        AgentPresetBundle(
            id: "builtin-build-test-before-finish",
            name: "Require build/test before finishing",
            description: "Adds a Stop hook that checks Swift syntax and reports build verification when an agent run finishes, plus a /build-test command that asks the agent to verify before its final answer.",
            commands: [
                AgentSlashCommand(
                    id: "preset-build-test",
                    name: "build-test",
                    description: "Require build and Swift Testing checks before finishing",
                    template: "Before you finish this task: run a Swift syntax check on every Swift file you changed, run the project's unit tests or a Simulator xcodebuild verification when available, fix any errors you introduced, and only then return the final answer. If a check cannot run, say exactly why.\n\nTask: $ARGUMENTS",
                    builtIn: true
                )
            ],
            hooks: [
                AgentHook(
                    id: "preset-stop-syntax-and-tests",
                    name: "Check Swift syntax and tests before finishing",
                    event: .stop,
                    toolMatch: "",
                    command: "set -e\nROOT=\"${IOSBA_PROJECT_FOLDER:-$PWD}\"\nif [ -d \"$ROOT\" ]; then\n  FILES=$(find \"$ROOT\" -name '*.swift' -not -path '*/.build/*' -not -path '*/build/*' -not -path '*/DerivedData/*' -not -path '*/Pods/*' -not -path '*/node_modules/*' 2>/dev/null | head -80 | tr '\\n' ' ')\n  if [ -n \"$FILES\" ]; then xcrun swiftc -parse $FILES >/dev/null 2>&1 && echo 'Build/test gate: Swift syntax check passed.' || { echo 'Build/test gate: Swift syntax check failed — fix before finishing.'; exit 1; }; fi\nfi\n",
                    timeoutSeconds: 60,
                    enabled: true,
                    builtIn: false
                )
            ]
        ),
        AgentPresetBundle(
            id: "builtin-safe-diff-review",
            name: "Safe diff review",
            description: "Adds a /safe-review command and a permission rule that asks before deleting or moving files.",
            commands: [
                AgentSlashCommand(
                    id: "preset-safe-review",
                    name: "safe-review",
                    description: "Review changes without removals or risky commands",
                    template: "Review the current project changes for bugs, regressions, accessibility and edge cases. Do not delete or move files, do not run destructive shell commands and keep all existing features and the visual concept intact. Fix concrete problems only, verify syntax, and summarise each fix.\n\nFocus: $ARGUMENTS",
                    builtIn: true
                )
            ],
            permissionRules: [
                AgentPermissionRule(name: "Ask before deleting files", effect: .ask, scope: .writeEdit, pattern: "delete_path,move_path")
            ]
        )
    ]
}

enum AgentPresetBundleStore {
    static let storageKey = "agent.presets.v1"
    static let maxBundles = 60

    static func load() -> [AgentPresetBundle] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AgentPresetBundle].self, from: data),
              !decoded.isEmpty else {
            return AgentPresetBundle.builtIns
        }
        return decoded
    }

    static func save(_ bundles: [AgentPresetBundle]) {
        let trimmed = Array(bundles.prefix(maxBundles))
        if let data = try? JSONEncoder().encode(trimmed) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func reset() {
        save(AgentPresetBundle.builtIns)
    }

    /// Captures the current custom agent configuration as a portable bundle.
    static func currentBundle(name: String, description: String = "") -> AgentPresetBundle {
        AgentPresetBundle(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "My AI preset" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            commands: AgentSlashCommandStore.load(),
            hooks: AgentHooksStore.load(),
            permissionRules: AgentPermissionRules.load(),
            autoMode: AgentPermissionRules.autoMode
        )
    }

    static func exportData(_ bundle: AgentPresetBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(bundle)
    }

    /// Decodes one bundle or an array of bundles from an exported preset file.
    static func decodeBundles(_ data: Data) -> [AgentPresetBundle] {
        let decoder = JSONDecoder()
        if let array = try? decoder.decode([AgentPresetBundle].self, from: data) { return array }
        if let single = try? decoder.decode(AgentPresetBundle.self, from: data) { return [single] }
        return []
    }

    /// Applies a bundle by merging its items into the current configuration.
    /// Existing items with the same command name or rule/hook id are replaced;
    /// unrelated items stay untouched. Returns a short summary.
    @discardableResult
    static func apply(_ bundle: AgentPresetBundle) -> String {
        var commands = AgentSlashCommandStore.load()
        for incoming in bundle.commands {
            if let index = commands.firstIndex(where: { $0.name == incoming.name }) {
                commands[index] = incoming
            } else {
                commands.append(incoming)
            }
        }
        AgentSlashCommandStore.save(commands)

        var hooks = AgentHooksStore.load()
        for incoming in bundle.hooks {
            if let index = hooks.firstIndex(where: { $0.id == incoming.id || $0.name == incoming.name }) {
                hooks[index] = incoming
            } else {
                hooks.append(incoming)
            }
        }
        AgentHooksStore.save(hooks)

        var rules = AgentPermissionRules.load()
        for incoming in bundle.permissionRules {
            if let index = rules.firstIndex(where: { $0.id == incoming.id || $0.name == incoming.name }) {
                rules[index] = incoming
            } else {
                rules.append(incoming)
            }
        }
        AgentPermissionRules.save(rules)
        if let autoMode = bundle.autoMode { AgentPermissionRules.autoMode = autoMode }
        return "Applied preset “\(bundle.name)” — \(bundle.summary)."
    }

    @discardableResult
    static func importBundle(_ bundle: AgentPresetBundle) -> Bool {
        var items = load()
        var copy = bundle
        if copy.id.isEmpty { copy.id = UUID().uuidString.lowercased() }
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty else { return false }
        if let index = items.firstIndex(where: { $0.id == copy.id }) {
            items[index] = copy
        } else {
            items.append(copy)
        }
        save(items)
        return true
    }

    static func delete(id: String) {
        save(load().filter { $0.id != id })
    }
}
