import Foundation

// Phase 2: opt-in MCP tools for the built-in coding agent. Only servers where
// the user enabled "Allow agent to call tools" are connected. Local stdio
// commands start on demand for the run and close immediately when the run
// ends. Read-only tools execute automatically; mutating/shell-like tools ask
// for approval through the same sheet as workspace tools.

protocol MCPAgentConnection: AnyObject {
    var server: MCPServerConfig { get }
    func connect() async throws -> [MCPToolInfo]
    func callTool(_ name: String, arguments: [String: Any]) async throws -> String
    func close()
}

final class MCPHTTPAgentConnection: MCPAgentConnection {
    let server: MCPServerConfig
    private let client: MCPHTTPClient

    init(server: MCPServerConfig, token: String?, session: URLSession? = nil) throws {
        self.server = server
        self.client = try MCPHTTPClient(server: server, token: token, session: session)
    }

    func connect() async throws -> [MCPToolInfo] { try await client.connect() }
    func callTool(_ name: String, arguments: [String: Any]) async throws -> String {
        try await client.callTool(name, arguments: arguments)
    }
    func close() {}
}

final class MCPStdioAgentConnection: MCPAgentConnection {
    let server: MCPServerConfig
    private let client: MCPStdioClient

    init(server: MCPServerConfig) throws {
        self.server = server
        self.client = try MCPStdioClient(server: server)
    }

    func connect() async throws -> [MCPToolInfo] { try await client.connect() }
    func callTool(_ name: String, arguments: [String: Any]) async throws -> String {
        try await client.callTool(name, arguments: arguments)
    }
    func close() { client.close() }
}

struct MCPAgentToolDescriptor {
    let server: MCPServerConfig
    let tool: MCPToolInfo
    let specName: String
    let isMutating: Bool
}

final class MCPAgentToolSession {
    private let projectFolder: URL?
    private let projectOverrides: ProjectAgentOverrides?
    private let approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)?
    private let onOutput: (@MainActor (String) -> Void)?
    private let serversOverride: [MCPServerConfig]?
    private let connectionFactory: ((MCPServerConfig) throws -> MCPAgentConnection)?
    private let urlSession: URLSession?
    private var connections: [String: MCPAgentConnection] = [:]
    private var descriptorsBySpecName: [String: MCPAgentToolDescriptor] = [:]
    private var orderedSpecs: [AgentToolSpec] = []
    private var orderedDescriptors: [MCPAgentToolDescriptor] = []
    private var alwaysAllowedServerIDs: Set<String> = []
    private var prepared = false
    private var closed = false
    static let maxToolOutputChars = 20_000

    private var allowedDefaultsKey: String {
        let hash = projectFolder.map { ProjectBackupStore.projectHash(for: $0) } ?? "global"
        return "agent.mcpTools.allowed.\(hash)"
    }

    init(
        projectFolder: URL?,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil,
        servers: [MCPServerConfig]? = nil,
        connectionFactory: ((MCPServerConfig) throws -> MCPAgentConnection)? = nil,
        urlSession: URLSession? = nil,
        overrides: ProjectAgentOverrides? = nil
    ) {
        self.projectFolder = projectFolder
        self.projectOverrides = overrides
        self.approval = approval
        self.onOutput = onOutput
        self.serversOverride = servers
        self.connectionFactory = connectionFactory
        self.urlSession = urlSession
        if let saved = SettingsDatabase.string(forKey: allowedDefaultsKey),
           let data = saved.data(using: .utf8),
           let ids = try? JSONDecoder().decode([String].self, from: data) {
            self.alwaysAllowedServerIDs = Set(ids)
        }
    }

    /// Enabled, endpoint-valid servers where the user explicitly opted in to
    /// exposing tools to the built-in agent, using per-project activation
    /// overrides when supplied (or loaded from `projectFolder`). The effective
    /// master MCP switch must be on.
    static func eligibleServers(projectFolder: URL? = nil, overrides: ProjectAgentOverrides? = nil) -> [MCPServerConfig] {
        let resolved = overrides ?? projectFolder.map { ProjectAgentOverridesStore.load(folder: $0) }
        guard MCPStore.effectiveUseDuringGeneration(folder: projectFolder, overrides: resolved) else { return [] }
        return MCPStore.effectiveEnabledServers(folder: projectFolder, overrides: resolved)
            .filter { $0.allowAgentTools }
    }

    static func promptSection() -> String {
        """

        === MCP AGENT TOOLS (PHASE 2) ===
        The user opted in to letting you call tools from selected MCP servers. Tool names are prefixed with `mcp_` and identify the server and original tool.
        - Read-only MCP tools (list/read/search/status/docs) run automatically.
        - Mutating or shell-like MCP tools (write/edit/delete/move/run/command/commit/etc.) require explicit user approval. Respect a denial and choose a safe alternative.
        - Local stdio MCP processes start on demand for this run and stop immediately when the run ends; never attempt to start background services yourself.
        - Use MCP tools when they help inspect or modify the allowed workspace; do not pass secrets or credentials in tool arguments.
        - When you finish, still return the required ===FILE: blocks containing the complete Swift files for the app as instructed. Do not rely on MCP tools for the app's Swift source code.
        """
    }

    /// Connects opted-in servers on demand, reads tools/list and prepares tool
    /// schemas. Failures are logged and skipped so AI runs never get blocked.
    @discardableResult
    func prepare() async -> [AgentToolSpec] {
        guard !prepared else { return orderedSpecs }
        prepared = true
        let servers = serversOverride ?? Self.eligibleServers(projectFolder: projectFolder, overrides: projectOverrides)
        guard !servers.isEmpty else { return [] }
        var usedNames = Set<String>()
        for server in servers {
            let connection: MCPAgentConnection
            do {
                connection = try makeConnection(server)
            } catch {
                await log("MCP agent tools: \(server.name) unavailable — \(error.localizedDescription).")
                continue
            }
            do {
                if server.isStdio {
                    await log("MCP agent tools: \(server.name) starting local stdio process on demand — \(server.command) \(server.arguments.joined(separator: " "))")
                }
                let tools = try await connection.connect()
                guard !tools.isEmpty else {
                    connection.close()
                    await log("MCP agent tools: \(server.name) connected but reported no tools — skipped.")
                    continue
                }
                connections[server.id] = connection
                var readOnlyCount = 0
                var mutatingCount = 0
                for tool in tools {
                    let specName = qualifiedName(serverID: server.id, toolName: tool.name, used: &usedNames)
                    let mutating = Self.isMutatingTool(tool)
                    if mutating { mutatingCount += 1 } else { readOnlyCount += 1 }
                    let description = tool.description.isEmpty ? tool.name : "[\(server.name)] \(tool.description)"
                    let fallbackSchema: [String: Any] = ["type": "object", "properties": [String: Any]()]
                    let rawSchema: Any = tool.inputSchema ?? fallbackSchema
                    let schema = (Self.cleanSchema(rawSchema) as? [String: Any]) ?? fallbackSchema
                    let spec = AgentToolSpec(name: specName, description: description, parameters: schema)
                    let descriptor = MCPAgentToolDescriptor(server: server, tool: tool, specName: specName, isMutating: mutating)
                    orderedSpecs.append(spec)
                    orderedDescriptors.append(descriptor)
                    descriptorsBySpecName[specName] = descriptor
                }
                let names = tools.map(\.name).joined(separator: ", ")
                await log("MCP agent tools: \(server.name) connected (\(server.transport.badge)) — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(names); \(readOnlyCount) read-only auto, \(mutatingCount) require approval.")
            } catch {
                connection.close()
                await log("MCP agent tools: \(server.name) unavailable — \(error.localizedDescription). Continuing without it.")
            }
        }
        if !orderedSpecs.isEmpty {
            let serverNames = Array(Set(orderedDescriptors.map { $0.server.name })).sorted().joined(separator: ", ")
            await log("MCP agent tools enabled: \(orderedSpecs.count) tool\(orderedSpecs.count == 1 ? "" : "s") from \(serverNames).")
        }
        return orderedSpecs
    }

    func toolSpecs() -> [AgentToolSpec] { orderedSpecs }
    func hasTool(named name: String) -> Bool { descriptorsBySpecName[name] != nil }
    var hasTools: Bool { !orderedSpecs.isEmpty }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        guard !closed else {
            return AgentWorkspaceToolResult(text: "MCP agent tools are closed for this run.", isError: true)
        }
        guard let descriptor = descriptorsBySpecName[call.name] else {
            return AgentWorkspaceToolResult(text: "Unknown MCP agent tool: \(call.name).", isError: true)
        }
        guard let connection = connections[descriptor.server.id] else {
            return AgentWorkspaceToolResult(text: "MCP server \(descriptor.server.name) is not connected.", isError: true)
        }
        let arguments: [String: Any]
        do {
            arguments = try parseArguments(call.arguments)
        } catch {
            return AgentWorkspaceToolResult(text: "Invalid arguments for \(descriptor.specName): \(error.localizedDescription)", isError: true)
        }
        if descriptor.isMutating {
            do {
                try await requireApproval(descriptor: descriptor, arguments: arguments)
            } catch {
                return AgentWorkspaceToolResult(text: error.localizedDescription, isError: true)
            }
        }
        do {
            try Task.checkCancellation()
            let raw = try await connection.callTool(descriptor.tool.name, arguments: arguments)
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return AgentWorkspaceToolResult(text: "MCP \(descriptor.server.name) · \(descriptor.tool.name) returned no text output.", isError: false)
            }
            let clipped = trimmed.count > Self.maxToolOutputChars
                ? String(trimmed.prefix(Self.maxToolOutputChars)) + "\n… MCP output truncated at \(Self.maxToolOutputChars) characters."
                : trimmed
            return AgentWorkspaceToolResult(
                text: "MCP \(descriptor.server.name) · \(descriptor.tool.name) (\(descriptor.isMutating ? "approved mutation" : "read-only")):\n\(clipped)",
                isError: false
            )
        } catch {
            return AgentWorkspaceToolResult(
                text: "MCP \(descriptor.server.name) tool \(descriptor.tool.name) failed: \(error.localizedDescription)",
                isError: true
            )
        }
    }

    /// Terminates every connection. Safe to call multiple times; called from
    /// defer in the agent run and deinit so local stdio processes never linger.
    func close() {
        guard !closed else { return }
        closed = true
        let values = Array(connections.values)
        connections.removeAll()
        var stoppedStdio: [String] = []
        for connection in values {
            connection.close()
            if connection.server.isStdio { stoppedStdio.append(connection.server.name) }
        }
        if !stoppedStdio.isEmpty, let onOutput {
            Task { @MainActor in
                for name in stoppedStdio {
                    onOutput("MCP agent tools: \(name) local stdio process stopped.")
                }
            }
        }
    }

    deinit { close() }

    // MARK: - Classification

    /// Read-only tools run automatically. Anything shell-like, mutating, or
    /// with a risky description is treated as mutating and needs approval.
    static func isMutatingTool(_ tool: MCPToolInfo) -> Bool {
        if !MCPContextProvider.isReadOnlyTool(tool) { return true }
        let text = (tool.name + " " + tool.description).lowercased()
        let riskyMarkers = [
            "shell", "terminal", "command", "execute", "exec ", "subprocess", "spawn", "process",
            "write", "delete", "remove", "create", "move", "rename", "patch", "upload", "install",
            "commit", "push", "reset", "checkout", "merge", "rebase", "drop", "kill", "stop",
            "apply", "edit ", "append", "replace", "truncate", "chmod", "chown", "mkdir", "rmdir",
            "touch", "save", "put ", "post ", "modify", "alter",
        ]
        return riskyMarkers.contains { text.contains($0) }
    }

    // MARK: - Helpers

    private func makeConnection(_ server: MCPServerConfig) throws -> MCPAgentConnection {
        if let connectionFactory { return try connectionFactory(server) }
        if server.isStdio { return try MCPStdioAgentConnection(server: server) }
        return try MCPHTTPAgentConnection(server: server, token: MCPStore.token(for: server), session: urlSession)
    }

    private func qualifiedName(serverID: String, toolName: String, used: inout Set<String>) -> String {
        let base = "mcp_\(Self.sanitizedName(serverID))_\(Self.sanitizedName(toolName))"
        var candidate = String(base.prefix(64))
        var suffix = 2
        while used.contains(candidate) {
            let tail = "_\(suffix)"
            candidate = String(base.prefix(64 - tail.count)) + tail
            suffix += 1
        }
        used.insert(candidate)
        return candidate
    }

    private static func sanitizedName(_ value: String) -> String {
        let mapped = value.map { character -> Character in
            (character.isLetter || character.isNumber) ? character : "_"
        }
        let string = String(mapped)
        let collapsed = string.split(separator: "_", omittingEmptySubsequences: true).joined(separator: "_")
        return collapsed.isEmpty ? "tool" : collapsed
    }

    private static func cleanSchema(_ schema: Any) -> Any {
        guard var dict = schema as? [String: Any] else { return schema }
        for key in ["$schema", "additionalProperties", "title"] {
            dict.removeValue(forKey: key)
        }
        if let properties = dict["properties"] as? [String: Any] {
            dict["properties"] = properties.mapValues { cleanSchema($0) }
        }
        if let items = dict["items"] {
            dict["items"] = cleanSchema(items)
        }
        if let anyOf = dict["anyOf"] as? [Any] {
            dict["anyOf"] = anyOf.map { cleanSchema($0) }
        }
        if let oneOf = dict["oneOf"] as? [Any] {
            dict["oneOf"] = oneOf.map { cleanSchema($0) }
        }
        return dict
    }

    private func parseArguments(_ raw: String) throws -> [String: Any] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MCPClientError("MCP tool arguments must be a JSON object.")
        }
        return object
    }

    private func requireApproval(descriptor: MCPAgentToolDescriptor, arguments: [String: Any]) async throws {
        if alwaysAllowedServerIDs.contains(descriptor.server.id) { return }
        guard let approval else {
            throw MCPClientError("User approval is required for mutating MCP tool \(descriptor.server.name) · \(descriptor.tool.name).")
        }
        let summary = Self.summarizeArguments(arguments)
        let alwaysTitle = projectFolder == nil ? "Always Allow This Server" : "Always Allow This Server in This Project"
        let request = AgentToolApprovalRequest(
            toolName: "\(descriptor.server.name) · \(descriptor.tool.name)",
            path: descriptor.server.endpointSummary,
            details: "MCP tool call on “\(descriptor.server.name)” (\(descriptor.server.transport.badge)). This tool is classified as mutating or shell-like.\nArguments: \(summary)",
            source: "Source: MCP server “\(descriptor.server.name)”",
            alwaysAllowTitle: alwaysTitle
        )
        let decision = await approval(request)
        switch decision {
        case .allowOnce:
            return
        case .allowAlwaysInProject:
            alwaysAllowedServerIDs.insert(descriptor.server.id)
            saveAlwaysAllowed()
        case .deny:
            throw MCPClientError("The user denied MCP tool \(descriptor.server.name) · \(descriptor.tool.name).")
        }
    }

    private func saveAlwaysAllowed() {
        guard let data = try? JSONEncoder().encode(Array(alwaysAllowedServerIDs).sorted()),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: allowedDefaultsKey)
    }

    private static func summarizeArguments(_ arguments: [String: Any]) -> String {
        var safe: [String: Any] = [:]
        for (key, value) in arguments {
            if isSensitiveArgumentKey(key) {
                safe[key] = "[redacted]"
            } else if let text = value as? String {
                safe[key] = text.count > 400 ? String(text.prefix(400)) + "…" : text
            } else {
                safe[key] = value
            }
        }
        guard JSONSerialization.isValidJSONObject(safe),
              let data = try? JSONSerialization.data(withJSONObject: safe, options: [.sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string.count > 900 ? String(string.prefix(900)) + "…" : string
    }

    private static func isSensitiveArgumentKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        let markers = ["token", "secret", "password", "passwd", "credential", "cookie", "bearer", "api_key", "apikey", "api-key", "private_key", "privatekey"]
        if markers.contains(where: { lowered.contains($0) }) { return true }
        return lowered == "key" || lowered == "auth" || lowered == "authorization"
    }

    private func log(_ line: String) async {
        await onOutput?(line)
    }
}
