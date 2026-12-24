import Foundation

/// Per-project activation switches for MCP servers and Agent Skills. Global
/// Settings → MCP and Settings → Skills remain the defaults; entries here only
/// override the effective state for one project folder.
struct ProjectAgentOverrides: Codable, Equatable {
    /// Per-project override of the global "Use enabled MCP servers" master switch.
    var mcpEnabled: Bool? = nil
    /// Server id → effective enabled state for this project.
    var mcpServers: [String: Bool] = [:]
    /// Skill id → effective enabled state for this project.
    var skills: [String: Bool] = [:]

    init(mcpEnabled: Bool? = nil, mcpServers: [String: Bool] = [:], skills: [String: Bool] = [:]) {
        self.mcpEnabled = mcpEnabled
        self.mcpServers = mcpServers
        self.skills = skills
    }

    private enum CodingKeys: String, CodingKey {
        case mcpEnabled, mcpServers, skills
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mcpEnabled = try container.decodeIfPresent(Bool.self, forKey: .mcpEnabled)
        mcpServers = try container.decodeIfPresent([String: Bool].self, forKey: .mcpServers) ?? [:]
        skills = try container.decodeIfPresent([String: Bool].self, forKey: .skills) ?? [:]
    }

    var isEmpty: Bool {
        mcpEnabled == nil && mcpServers.isEmpty && skills.isEmpty
    }

    var mcpOverrideCount: Int {
        (mcpEnabled == nil ? 0 : 1) + mcpServers.count
    }

    var skillOverrideCount: Int { skills.count }

    func effectiveMCPEnabled(global: Bool) -> Bool {
        mcpEnabled ?? global
    }

    func effectiveServerEnabled(id: String, globalEnabled: Bool) -> Bool {
        mcpServers[id] ?? globalEnabled
    }

    func effectiveSkillEnabled(id: String, globalEnabled: Bool) -> Bool {
        skills[id] ?? globalEnabled
    }

    /// Returns the global server list with this project's activation overrides
    /// applied to each server's `enabled` flag.
    func applying(to servers: [MCPServerConfig]) -> [MCPServerConfig] {
        servers.map { server in
            var copy = server
            copy.enabled = effectiveServerEnabled(id: server.id, globalEnabled: server.enabled)
            return copy
        }
    }

    /// Returns the global skill list with this project's activation overrides
    /// applied to each skill's `enabled` flag.
    func applying(toSkills skills: [AgentSkill]) -> [AgentSkill] {
        skills.map { skill in
            var copy = skill
            copy.enabled = effectiveSkillEnabled(id: skill.id, globalEnabled: skill.enabled)
            return copy
        }
    }
}

/// Persists per-project MCP/skill activation overrides in settings.sqlite3,
/// keyed by the canonical project folder hash like build history and Verify UI
/// baselines. Clearing all overrides removes the key so the project follows the
/// global MCP and Skills settings again.
enum ProjectAgentOverridesStore {
    static let keyPrefix = "project.agentOverrides."

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func load(folder: URL) -> ProjectAgentOverrides {
        guard let raw = SettingsDatabase.string(forKey: key(for: folder)),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ProjectAgentOverrides.self, from: data) else {
            return ProjectAgentOverrides()
        }
        return decoded
    }

    static func save(_ overrides: ProjectAgentOverrides, folder: URL) {
        if overrides.isEmpty {
            SettingsDatabase.remove(forKey: key(for: folder))
            return
        }
        guard let data = try? JSONEncoder().encode(overrides),
              let json = String(data: data, encoding: .utf8) else { return }
        SettingsDatabase.set(json, forKey: key(for: folder))
    }

    static func clear(folder: URL) {
        SettingsDatabase.remove(forKey: key(for: folder))
    }

    static func copy(from source: URL, to destination: URL) {
        let sourceOverrides = load(folder: source)
        if !sourceOverrides.isEmpty { save(sourceOverrides, folder: destination) }
    }
}
