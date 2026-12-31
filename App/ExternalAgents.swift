import Foundation

/// Transport used to talk to an External Agent. Stored as the raw value in
/// the `external_agents` SQLite table (transport column).
enum ExternalAgentTransport: String, Codable, CaseIterable, Identifiable {
    case cliSubprocess = "cli_subprocess"
    case acpStdio = "acp_stdio"
    case httpEndpoint = "http_endpoint"
    /// Agent Zero: the app runs a bundled bridge process itself and the agent
    /// profile only stores the Agent Zero server URL + API token.
    case agentZeroBridge = "agent_zero_bridge"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cliSubprocess: return "CLI subprocess"
        case .acpStdio: return "ACP (stdio JSON-RPC)"
        case .httpEndpoint: return "HTTP / SSE agent (local server or remote VPS)"
        case .agentZeroBridge: return "Agent Zero (bridge started by the app)"
        }
    }

    var shortLabel: String {
        switch self {
        case .cliSubprocess: return "CLI"
        case .acpStdio: return "ACP"
        case .httpEndpoint: return "HTTP"
        case .agentZeroBridge: return "A0"
        }
    }

    var endpointLabel: String {
        switch self {
        case .cliSubprocess: return "Executable / command"
        case .acpStdio: return "ACP agent executable"
        case .httpEndpoint: return "Server / VPS chat completions URL"
        case .agentZeroBridge: return "Agent Zero URL"
        }
    }

    var argumentsLabel: String {
        switch self {
        case .cliSubprocess, .acpStdio: return "Arguments (one per line)"
        case .httpEndpoint: return "Extra headers (Name: Value, one per line, e.g. for a remote VPS)"
        case .agentZeroBridge: return "Arguments"
        }
    }

    var usesToken: Bool { true }

    /// The arguments editor is only meaningful for CLI/ACP (flags) and HTTP
    /// (extra headers); Agent Zero needs nothing beyond URL + token.
    var usesArguments: Bool {
        switch self {
        case .cliSubprocess, .acpStdio, .httpEndpoint: return true
        case .agentZeroBridge: return false
        }
    }
}

enum ExternalAgentWorkingDirMode: String, Codable, CaseIterable, Identifiable {
    case isolatedTemp = "isolated_temp"
    case projectDir = "project_dir"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .isolatedTemp: return "Isolated temporary folder"
        case .projectDir: return "Project folder (Edit / Fix)"
        }
    }
}

/// One External Agent connection profile. Persisted exclusively in the
/// `external_agents` table of settings.sqlite3; secrets never live here — the
/// optional bearer/API token is stored in the `tokens` table as `agent.<id>`.
struct ExternalAgent: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var transport: ExternalAgentTransport
    var executableOrURL: String
    var arguments: [String]
    var modelOverride: String?
    var workingDirMode: ExternalAgentWorkingDirMode
    var enabled: Bool
    var builtIn: Bool
    var updatedAt: Double

    init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        transport: ExternalAgentTransport,
        executableOrURL: String,
        arguments: [String] = [],
        modelOverride: String? = nil,
        workingDirMode: ExternalAgentWorkingDirMode = .isolatedTemp,
        enabled: Bool = false,
        builtIn: Bool = false,
        updatedAt: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.executableOrURL = executableOrURL
        self.arguments = arguments
        self.modelOverride = modelOverride
        self.workingDirMode = workingDirMode
        self.enabled = enabled
        self.builtIn = builtIn
        self.updatedAt = updatedAt
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedExecutableOrURL: String { executableOrURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedModelOverride: String { (modelOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    var tokenAccount: String { ExternalAgentStore.tokenAccount(for: id) }

    var displayName: String {
        let modelName = trimmedModelOverride
        let suffix = modelName.isEmpty ? "" : " · \(modelName)"
        if builtIn { return "External · \(trimmedName)\(suffix)" }
        return "External · \(trimmedName)\(suffix)"
    }

    var endpointSummary: String {
        let base = (transport == .httpEndpoint || transport == .agentZeroBridge) ? trimmedExecutableOrURL : ([trimmedExecutableOrURL] + arguments).joined(separator: " ")
        return base.isEmpty ? "(not configured)" : base
    }

    var validationError: String? {
        if trimmedName.isEmpty { return "Enter a name for the external agent." }
        if trimmedExecutableOrURL.isEmpty {
            if transport == .agentZeroBridge {
                return "Enter the Agent Zero URL for \(trimmedName) (for example http://192.168.188.110:30080)."
            }
            return "Enter \(transport.endpointLabel.lowercased()) for \(trimmedName)."
        }
        switch transport {
        case .agentZeroBridge:
            guard let url = URL(string: ExternalAgentStore.normalizedAgentZeroServerURL(trimmedExecutableOrURL)),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host(), !host.isEmpty else {
                return "Enter the Agent Zero address for \(trimmedName) — for example http://192.168.188.110:30080 or https://a0.example.com."
            }
        case .httpEndpoint:
            guard let url = URL(string: ExternalAgentStore.normalizedHTTPEndpoint(trimmedExecutableOrURL)),
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host(), !host.isEmpty else {
                return "Enter a valid http(s) server URL for \(trimmedName) (for example https://your-vps.example/v1/chat/completions)."
            }
            for header in arguments {
                let parts = header.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                if parts.count != 2 || parts[0].trimmingCharacters(in: .whitespaces).isEmpty {
                    return "HTTP headers must use the form Name: Value (invalid header: \(header))."
                }
            }
        case .cliSubprocess, .acpStdio:
            if trimmedExecutableOrURL.contains(where: { $0.isNewline }) {
                return "The executable must be a single command or absolute path."
            }
        }
        return nil
    }
}

/// SQLite-only persistence + seeding + protected token helpers for External
/// Agents. No JSON/plist/auth file is ever written to Application Support.
enum ExternalAgentStore {
    static let seededBuiltInsKey = "externalAgents.seededBuiltIns.v1"
    static let changedNotification = Notification.Name("io.jphsystems.IOSBuildAssistant.externalAgentsChanged")

    static let claudeCodeID = "claude-code-cli"
    static let acpID = "acp-opencode"
    static let agentZeroHermesID = "agent-zero-hermes-local"
    static let remotePresetID = "remote-agent-vps"
    static let remoteSeededKey = "externalAgents.seededRemoteBuiltIn.v1"
    static let a0LiteID = "a0lite-local"
    static let a0LiteSeededKey = "externalAgents.seededA0LiteBuiltIn.v1"

    static func tokenAccount(for id: String) -> String { "agent.\(id)" }

    /// Three opt-in (disabled) built-in presets matching the requested profile list.
    static var builtInPresets: [ExternalAgent] {
        [
            ExternalAgent(
                id: claudeCodeID,
                name: "Claude Code (CLI)",
                transport: .cliSubprocess,
                executableOrURL: "claude",
                arguments: ["-p", "--output-format", "text"],
                modelOverride: nil,
                workingDirMode: .isolatedTemp,
                enabled: false,
                builtIn: true
            ),
            ExternalAgent(
                id: acpID,
                name: "Agent Client Protocol (ACP)",
                transport: .acpStdio,
                executableOrURL: "opencode",
                arguments: ["acp"],
                modelOverride: nil,
                workingDirMode: .isolatedTemp,
                enabled: false,
                builtIn: true
            ),
            ExternalAgent(
                id: agentZeroHermesID,
                name: "Agent Zero (Local / VPS)",
                transport: .agentZeroBridge,
                executableOrURL: "http://192.168.188.110:30080",
                arguments: [],
                modelOverride: nil,
                workingDirMode: .isolatedTemp,
                enabled: false,
                builtIn: true
            ),
            ExternalAgent(
                id: a0LiteID,
                name: "A0 Lite (Local / Remote)",
                transport: .acpStdio,
                executableOrURL: "a0lite",
                arguments: ["acp"],
                modelOverride: nil,
                workingDirMode: .isolatedTemp,
                enabled: false,
                builtIn: true
            ),
        ]
    }

    /// Remote server / VPS preset, seeded once separately so existing
    /// installations receive it too (opt-in, disabled by default).
    static var remoteBuiltInPreset: ExternalAgent {
        ExternalAgent(
            id: remotePresetID,
            name: "Remote Agent (Server / VPS)",
            transport: .httpEndpoint,
            executableOrURL: "https://your-server.example/v1/chat/completions",
            arguments: [],
            modelOverride: nil,
            workingDirMode: .isolatedTemp,
            enabled: false,
            builtIn: true
        )
    }

    /// Accepts a base server URL, a /v1 base or a full chat completions URL.
    /// For a remote VPS this lets users enter https://host:port or
    /// https://host/v1 and have /v1/chat/completions filled in automatically.
    static func normalizedHTTPEndpoint(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { return trimmed }
        var path = components.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let lower = path.lowercased()
        if lower.isEmpty || lower == "/" {
            path = "/v1/chat/completions"
        } else if lower.hasSuffix("/v1") {
            path += "/chat/completions"
        }
        components.path = path
        return components.string ?? trimmed
    }

    /// The Agent Zero server address: accepts a bare base URL or a pasted
    /// chat-completions / API path and reduces it to scheme://host:port.
    static func normalizedAgentZeroServerURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty else { return trimmed }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.string ?? trimmed
    }

    /// One-time migration: older installs stored Agent Zero as a plain HTTP
    /// chat-completions agent (which answers 405 on Agent Zero). Converted to
    /// the app-managed bridge transport; the old self-referencing preset URL
    /// (the bridge's own loopback address) is cleared so the user is prompted
    /// to enter their Agent Zero address.
    static let agentZeroTransportMigrationKey = "externalAgents.agentZeroTransport.v1"

    static func migrateAgentZeroTransportIfNeeded() {
        guard !SettingsDatabase.bool(forKey: agentZeroTransportMigrationKey, default: false) else { return }
        for row in SettingsDatabase.allExternalAgents().compactMap(decodeRow) {
            guard row.transport == .httpEndpoint else { continue }
            var agent = row
            let normalized = normalizedHTTPEndpoint(agent.trimmedExecutableOrURL)
            let loweredName = agent.trimmedName.lowercased()
            let loopbackBridge = normalized.hasPrefix("http://127.0.0.1:50001") || normalized.hasPrefix("http://localhost:50001")
            guard loweredName.contains("agent zero") || loopbackBridge else { continue }
            agent.transport = .agentZeroBridge
            agent.executableOrURL = loopbackBridge ? "" : normalizedAgentZeroServerURL(agent.trimmedExecutableOrURL)
            agent.arguments = []
            _ = save(agent, notify: false)
        }
        SettingsDatabase.set(true, forKey: agentZeroTransportMigrationKey)
    }

    /// Seeds the built-in presets once (guarded by a settings-table flag).
    static func seedBuiltInsIfNeeded() {
        if SettingsDatabase.bool(forKey: seededBuiltInsKey, default: false) { return }
        for preset in builtInPresets where !SettingsDatabase.externalAgentExists(id: preset.id) {
            save(preset, notify: false)
        }
        SettingsDatabase.set(true, forKey: seededBuiltInsKey)
        if !SettingsDatabase.bool(forKey: remoteSeededKey, default: false) {
            if !SettingsDatabase.externalAgentExists(id: remotePresetID) {
                save(remoteBuiltInPreset, notify: false)
            }
            SettingsDatabase.set(true, forKey: remoteSeededKey)
        }
    }

    /// A0 Lite preset, seeded once separately (like the remote preset) so
    /// existing installations receive it too (opt-in, disabled by default).
    /// Local: `a0lite acp` on this Mac. Remote: the same agent on a server,
    /// reached over SSH (key login) — see the settings hint and Help.
    static var a0LitePreset: ExternalAgent {
        ExternalAgent(
            id: a0LiteID,
            name: "A0 Lite (Local / Remote)",
            transport: .acpStdio,
            executableOrURL: "a0lite",
            arguments: ["acp"],
            modelOverride: nil,
            workingDirMode: .isolatedTemp,
            enabled: false,
            builtIn: true
        )
    }

    /// One-time seed of the A0 Lite preset for installations that already
    /// consumed the general built-in seeding flag.
    static func seedA0LiteIfNeeded() {
        if SettingsDatabase.bool(forKey: a0LiteSeededKey, default: false) { return }
        if !SettingsDatabase.externalAgentExists(id: a0LiteID) {
            save(a0LitePreset, notify: false)
        }
        SettingsDatabase.set(true, forKey: a0LiteSeededKey)
    }

    static func all() -> [ExternalAgent] {
        seedBuiltInsIfNeeded()
        seedA0LiteIfNeeded()
        migrateAgentZeroTransportIfNeeded()
        return SettingsDatabase.allExternalAgents().compactMap(decodeRow).sorted {
            $0.trimmedName.localizedCaseInsensitiveCompare($1.trimmedName) == .orderedAscending
        }
    }

    static func enabledAgents() -> [ExternalAgent] {
        all().filter { $0.enabled && $0.validationError == nil }
    }

    static func agent(id: String) -> ExternalAgent? {
        seedBuiltInsIfNeeded()
        seedA0LiteIfNeeded()
        migrateAgentZeroTransportIfNeeded()
        guard let row = SettingsDatabase.externalAgent(id: id) else { return nil }
        return decodeRow(row)
    }

    static func decodeRow(_ row: SettingsDatabase.ExternalAgentRow) -> ExternalAgent? {
        guard let transport = ExternalAgentTransport(rawValue: row.transport) else { return nil }
        let workingMode = ExternalAgentWorkingDirMode(rawValue: row.workingDirMode) ?? .isolatedTemp
        let args: [String]
        if let data = row.argumentsJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            args = decoded
        } else {
            args = []
        }
        return ExternalAgent(
            id: row.id,
            name: row.name,
            transport: transport,
            executableOrURL: row.executableOrURL,
            arguments: args,
            modelOverride: row.modelOverride,
            workingDirMode: workingMode,
            enabled: row.enabled,
            builtIn: row.builtIn,
            updatedAt: row.updatedAt
        )
    }

    static func encodedArguments(_ arguments: [String]) -> String {
        guard let data = try? JSONEncoder().encode(arguments), let json = String(data: data, encoding: .utf8) else { return "[]" }
        return json
    }

    @discardableResult
    static func save(_ agent: ExternalAgent, notify: Bool = true) -> Bool {
        let now = Date().timeIntervalSince1970
        let ok = SettingsDatabase.saveExternalAgent(
            id: agent.id,
            name: agent.trimmedName,
            transport: agent.transport.rawValue,
            executableOrURL: agent.trimmedExecutableOrURL,
            argumentsJSON: encodedArguments(agent.arguments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }),
            modelOverride: agent.trimmedModelOverride.isEmpty ? nil : agent.trimmedModelOverride,
            workingDirMode: agent.workingDirMode.rawValue,
            enabled: agent.enabled,
            builtIn: agent.builtIn,
            updatedAt: now
        )
        if ok && notify { NotificationCenter.default.post(name: changedNotification, object: agent.id) }
        return ok
    }

    @discardableResult
    static func delete(id: String) -> Bool {
        let ok = SettingsDatabase.deleteExternalAgent(id: id)
        AITokenStore.delete(account: tokenAccount(for: id))
        if ok { NotificationCenter.default.post(name: changedNotification, object: id) }
        return ok
    }

    @discardableResult
    static func duplicate(_ agent: ExternalAgent) -> ExternalAgent {
        let base = slug(agent.trimmedName)
        let id = "agent-" + (base.isEmpty ? "custom" : base) + "-" + UUID().uuidString.prefix(6).lowercased()
        var copy = agent
        copy.id = id
        copy.name = agent.trimmedName + " Copy"
        copy.enabled = false
        copy.builtIn = false
        copy.updatedAt = Date().timeIntervalSince1970
        _ = save(copy)
        return copy
    }

    /// New custom agent profile; validation happens on save / before running.
    static func makeCustom(name: String, transport: ExternalAgentTransport, executableOrURL: String, arguments: [String], modelOverride: String?, workingDirMode: ExternalAgentWorkingDirMode, enabled: Bool) -> ExternalAgent? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        let base = slug(trimmedName)
        let id = "agent-" + (base.isEmpty ? "custom" : base) + "-" + UUID().uuidString.prefix(6).lowercased()
        return ExternalAgent(
            id: id,
            name: trimmedName,
            transport: transport,
            executableOrURL: executableOrURL.trimmingCharacters(in: .whitespacesAndNewlines),
            arguments: arguments,
            modelOverride: modelOverride,
            workingDirMode: workingDirMode,
            enabled: enabled,
            builtIn: false
        )
    }

    // MARK: - Protected tokens (tokens table account agent.<id>)

    static func token(for agent: ExternalAgent) -> String {
        (AITokenStore.read(account: agent.tokenAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func token(forID id: String) -> String {
        (AITokenStore.read(account: tokenAccount(for: id)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func saveToken(_ token: String, for agent: ExternalAgent) -> Bool {
        AITokenStore.save(token, account: agent.tokenAccount)
    }

    static func deleteToken(for agent: ExternalAgent) {
        AITokenStore.delete(account: agent.tokenAccount)
    }

    /// UI-safe token display. Never exposes more than the final 4 characters.
    static func maskedToken(for agent: ExternalAgent) -> String? {
        let value = token(for: agent)
        guard !value.isEmpty else { return nil }
        return "•••• \(String(value.suffix(4)))"
    }

    static func tokenStatus(for agent: ExternalAgent) -> String {
        if let masked = maskedToken(for: agent) {
            return "token stored · ends in \(String(masked.suffix(4)))"
        }
        return "no token"
    }

    private static func slug(_ value: String) -> String {
        let lowered = value.lowercased()
        var result = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                result.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen {
                result.append("-")
                lastWasHyphen = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
