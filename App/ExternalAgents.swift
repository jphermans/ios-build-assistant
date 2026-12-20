import Foundation

/// Transport used to talk to an External Agent. Stored as the raw value in
/// the `external_agents` SQLite table (transport column).
enum ExternalAgentTransport: String, Codable, CaseIterable, Identifiable {
    case cliSubprocess = "cli_subprocess"
    case acpStdio = "acp_stdio"
    case httpEndpoint = "http_endpoint"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cliSubprocess: return "CLI subprocess"
        case .acpStdio: return "ACP (stdio JSON-RPC)"
        case .httpEndpoint: return "HTTP / SSE agent (local server or remote VPS)"
        }
    }

    var shortLabel: String {
        switch self {
        case .cliSubprocess: return "CLI"
        case .acpStdio: return "ACP"
        case .httpEndpoint: return "HTTP"
        }
    }

    var endpointLabel: String {
        switch self {
        case .cliSubprocess: return "Executable / command"
        case .acpStdio: return "ACP agent executable"
        case .httpEndpoint: return "Server / VPS chat completions URL"
        }
    }

    var argumentsLabel: String {
        switch self {
        case .cliSubprocess, .acpStdio: return "Arguments (one per line)"
        case .httpEndpoint: return "Extra headers (Name: Value, one per line, e.g. for a remote VPS)"
        }
    }

    var usesToken: Bool {
        switch self {
        case .cliSubprocess: return true
        case .acpStdio: return true
        case .httpEndpoint: return true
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
        let base = transport == .httpEndpoint ? trimmedExecutableOrURL : ([trimmedExecutableOrURL] + arguments).joined(separator: " ")
        return base.isEmpty ? "(not configured)" : base
    }

    var validationError: String? {
        if trimmedName.isEmpty { return "Enter a name for the external agent." }
        if trimmedExecutableOrURL.isEmpty {
            return "Enter \(transport.endpointLabel.lowercased()) for \(trimmedName)."
        }
        switch transport {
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
                name: "Agent Zero / Hermes (Local HTTP)",
                transport: .httpEndpoint,
                executableOrURL: "http://127.0.0.1:50001/v1/chat/completions",
                arguments: [],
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

    static func all() -> [ExternalAgent] {
        seedBuiltInsIfNeeded()
        return SettingsDatabase.allExternalAgents().compactMap(decodeRow).sorted {
            $0.trimmedName.localizedCaseInsensitiveCompare($1.trimmedName) == .orderedAscending
        }
    }

    static func enabledAgents() -> [ExternalAgent] {
        all().filter { $0.enabled && $0.validationError == nil }
    }

    static func agent(id: String) -> ExternalAgent? {
        seedBuiltInsIfNeeded()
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
