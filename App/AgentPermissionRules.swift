import Foundation

/// Effects a permission rule can apply to a matching agent operation.
enum AgentPermissionEffect: String, Codable, CaseIterable, Identifiable, Hashable {
    case allow
    case ask
    case deny

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .allow: return "Allow"
        case .ask: return "Ask"
        case .deny: return "Deny"
        }
    }

    var explanation: String {
        switch self {
        case .allow: return "Run without asking"
        case .ask: return "Ask for approval"
        case .deny: return "Block this operation"
        }
    }
}

/// Categories permission rules can target.
enum AgentPermissionScope: String, Codable, CaseIterable, Identifiable, Hashable {
    case any
    case shell
    case path
    case writeEdit
    case mcp
    case web

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .any: return "Any tool"
        case .shell: return "Shell command"
        case .path: return "Read path"
        case .writeEdit: return "Write / edit / delete"
        case .mcp: return "MCP tool"
        case .web: return "Web access"
        }
    }

    var caption: String {
        switch self {
        case .any: return "Matches every agent tool"
        case .shell: return "Terminal commands (for example rm -rf*, git push*)"
        case .path: return "Read/listing/search paths (for example *.env, App/Secrets/*)"
        case .writeEdit: return "write_file, create_folder, move_path, delete_path (pattern matches tool name or path)"
        case .mcp: return "MCP tool calls (pattern matches tool name or arguments)"
        case .web: return "Web/browser/fetch tools (pattern matches URL or arguments)"
        }
    }
}

struct AgentPermissionRule: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var effect: AgentPermissionEffect
    var scope: AgentPermissionScope
    var pattern: String
    var enabled: Bool = true

    func matches(action: String, target: String) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let candidates = [target, action, action.isEmpty ? target : "\(action) \(target)"]
        return candidates.contains { Self.globMatch(pattern: trimmed, text: $0) }
    }

    static func globMatch(pattern: String, text: String) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return false }
        if p == "*" { return true }
        if p.contains("*") || p.contains("?") {
            var regex = "^"
            for ch in p {
                switch ch {
                case "*": regex += ".*"
                case "?": regex += "."
                default: regex += NSRegularExpression.escapedPattern(for: String(ch))
                }
            }
            regex += "$"
            return t.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return t.range(of: p, options: .caseInsensitive) != nil
    }
}

enum AgentPermissionDecision: Equatable {
    /// Allowed. `ruleName` is nil when auto mode allowed an unlisted safe operation.
    case allow(ruleName: String?)
    /// Allowed only after approval. `ruleName` is nil for the existing default approval flow.
    case ask(ruleName: String?)
    /// Blocked with the matching rule name.
    case deny(ruleName: String)

    var isAllowed: Bool {
        if case .allow = self { return true }
        return false
    }

    var isDenied: Bool {
        if case .deny = self { return true }
        return false
    }

    var explicitRuleName: String? {
        switch self {
        case .allow(let name), .ask(let name): return name
        case .deny(let name): return name
        }
    }
}

/// Persistent permission rules and auto mode. Rules are checked in order and
/// the first matching enabled rule wins. When no rule matches, auto mode lets
/// safe/read operations and ordinary in-project writes through while still
/// asking for risky operations (deletes, non-read-only shell commands, web and
/// MCP calls, secret/credential paths). With auto mode off, the app's existing
/// approval prompts/trust rules apply.
enum AgentPermissionRules {
    static let rulesKey = "agent.permissionRules.v1"
    static let autoModeKey = "agent.autoMode.v1"

    static func load() -> [AgentPermissionRule] {
        guard let data = SettingsDatabase.data(forKey: rulesKey),
              let rules = try? JSONDecoder().decode([AgentPermissionRule].self, from: data) else { return [] }
        return rules
    }

    static func save(_ rules: [AgentPermissionRule]) {
        if let data = try? JSONEncoder().encode(rules) {
            SettingsDatabase.set(data, forKey: rulesKey)
        }
        NotificationCenter.default.post(name: .agentPermissionRulesChanged, object: nil)
    }

    static var autoMode: Bool {
        get { SettingsDatabase.bool(forKey: autoModeKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: autoModeKey) }
    }

    static func reset() {
        SettingsDatabase.remove(forKey: rulesKey)
        SettingsDatabase.remove(forKey: autoModeKey)
        NotificationCenter.default.post(name: .agentPermissionRulesChanged, object: nil)
    }

    static var presets: [AgentPermissionRule] {
        [
            AgentPermissionRule(name: "Block destructive rm -rf", effect: .deny, scope: .shell, pattern: "rm -rf*"),
            AgentPermissionRule(name: "Block secret file writes", effect: .deny, scope: .writeEdit, pattern: "*.env"),
            AgentPermissionRule(name: "Block credential folders", effect: .deny, scope: .any, pattern: "*.ssh*"),
            AgentPermissionRule(name: "Ask before git push", effect: .ask, scope: .shell, pattern: "git push*"),
            AgentPermissionRule(name: "Allow read-only git status", effect: .allow, scope: .shell, pattern: "git status*"),
        ]
    }

    static func evaluate(
        scope: AgentPermissionScope,
        action: String,
        target: String,
        projectFolder: URL? = nil
    ) -> AgentPermissionDecision {
        let rules = load()
        for rule in rules where rule.enabled {
            guard rule.scope == .any || rule.scope == scope else { continue }
            guard rule.matches(action: action, target: target) else { continue }
            switch rule.effect {
            case .allow: return .allow(ruleName: rule.name)
            case .ask: return .ask(ruleName: rule.name)
            case .deny: return .deny(ruleName: rule.name)
            }
        }
        if autoMode && !isRisky(scope: scope, action: action, target: target) {
            return .allow(ruleName: nil)
        }
        return .ask(ruleName: nil)
    }

    /// Convenience evaluation for a raw tool call (used for deny checks on all
    /// tools and for MCP/web scopes).
    static func evaluate(
        toolName: String,
        arguments: [String: Any],
        projectFolder: URL? = nil,
        isMCPTool: Bool = false,
        isWorkspaceTool: Bool = false,
        isTerminalTool: Bool = false
    ) -> AgentPermissionDecision {
        let lower = toolName.lowercased()
        let path = stringArgument(arguments, "path")
            ?? stringArgument(arguments, "source")
            ?? stringArgument(arguments, "destination")
            ?? ""
        let command = stringArgument(arguments, "command")
            ?? stringArgument(arguments, "action")
            ?? ""
        let url = stringArgument(arguments, "url") ?? stringArgument(arguments, "href") ?? ""
        let compactArgs: String = {
            if let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8) { return text }
            return ""
        }()
        if isMCPTool || lower.hasPrefix("mcp") {
            let target = compactArgs.isEmpty ? toolName : "\(toolName) \(compactArgs)"
            return evaluate(scope: .mcp, action: toolName, target: target, projectFolder: projectFolder)
        }
        if isTerminalTool || lower == "terminal" || lower.hasPrefix("terminal_") {
            let target = command.isEmpty ? toolName : command
            return evaluate(scope: .shell, action: command.isEmpty ? toolName : command, target: target, projectFolder: projectFolder)
        }
        if isWorkspaceTool || ["write_file", "create_folder", "move_path", "delete_path", "read_file", "list_directory", "search_files", "delegate_subagent"].contains(lower) {
            if ["write_file", "create_folder", "move_path", "delete_path"].contains(lower) {
                let target = path.isEmpty ? compactArgs : path
                return evaluate(scope: .writeEdit, action: toolName, target: target, projectFolder: projectFolder)
            }
            let target = path.isEmpty ? compactArgs : path
            return evaluate(scope: .path, action: toolName, target: target, projectFolder: projectFolder)
        }
        if lower.contains("web") || lower.contains("browse") || lower.contains("fetch_url") || lower.contains("http_") || !url.isEmpty {
            let target = url.isEmpty ? (compactArgs.isEmpty ? toolName : "\(toolName) \(compactArgs)") : url
            return evaluate(scope: .web, action: toolName, target: target, projectFolder: projectFolder)
        }
        let target = compactArgs.isEmpty ? toolName : "\(toolName) \(compactArgs)"
        return evaluate(scope: .any, action: toolName, target: target, projectFolder: projectFolder)
    }

    static func isRisky(scope: AgentPermissionScope, action: String, target: String) -> Bool {
        let lowerAction = action.lowercased()
        let lowerTarget = target.lowercased()
        switch scope {
        case .path:
            return false
        case .shell:
            if lowerAction.contains("trust folder") || lowerTarget.contains("trust folder") { return true }
            let command = target.trimmingCharacters(in: .whitespacesAndNewlines)
            if command.isEmpty { return true }
            return !AgentTerminalPolicy.isSafeReadOnlyCommand(command)
        case .writeEdit:
            if lowerAction.contains("delete") || lowerAction.contains("move") { return true }
            let sensitiveMarkers = [".env", ".ssh", ".aws", ".git/", "secret", "credential", "authkey", ".p8", "settings.sqlite3", "keychain"]
            return sensitiveMarkers.contains { lowerTarget.contains($0) }
        case .mcp, .web:
            return true
        case .any:
            return true
        }
    }

    private static func stringArgument(_ args: [String: Any], _ key: String) -> String? {
        if let string = args[key] as? String { return string.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let number = args[key] as? NSNumber { return number.stringValue }
        return nil
    }
}

extension Notification.Name {
    static let agentPermissionRulesChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.agentPermissionRulesChanged")
}
