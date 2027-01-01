import Foundation

// MARK: - Configuration store

enum MCPTransport: String, Codable, CaseIterable, Identifiable {
    case http
    case stdio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .http: return "Remote HTTP"
        case .stdio: return "Local Command (stdio)"
        }
    }

    var badge: String {
        switch self {
        case .http: return "HTTP"
        case .stdio: return "Local stdio"
        }
    }
}

struct MCPServerConfig: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var url: String
    var enabled: Bool
    var builtIn: Bool
    var transport: MCPTransport = .http
    /// Local stdio transport fields. The command is resolved through common
    /// macOS binary paths; environment values stay in SQLite settings and are
    /// never logged or copied into project drafts.
    var command: String = ""
    var arguments: [String] = []
    var environment: [String: String] = [:]
    /// Phase 2 opt-in: allow the built-in coding agent to call tools exposed
    /// by this MCP server. Read-only tools run automatically; mutating tools
    /// always ask for approval unless the user chooses always-allow. Default
    /// false keeps existing context-only behavior unchanged.
    var allowAgentTools: Bool = false

    init(id: String, name: String, url: String = "", enabled: Bool, builtIn: Bool, transport: MCPTransport = .http, command: String = "", arguments: [String] = [], environment: [String: String] = [:], allowAgentTools: Bool = false) {
        self.id = id
        self.name = name
        self.url = url
        self.enabled = enabled
        self.builtIn = builtIn
        self.transport = transport
        self.command = command
        self.arguments = arguments
        self.environment = environment
        self.allowAgentTools = allowAgentTools
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, url, enabled, builtIn, transport, command, arguments, environment, allowAgentTools
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        builtIn = try container.decodeIfPresent(Bool.self, forKey: .builtIn) ?? false
        transport = try container.decodeIfPresent(MCPTransport.self, forKey: .transport) ?? .http
        command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        arguments = try container.decodeIfPresent([String].self, forKey: .arguments) ?? []
        environment = try container.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
        allowAgentTools = try container.decodeIfPresent(Bool.self, forKey: .allowAgentTools) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(url, forKey: .url)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(builtIn, forKey: .builtIn)
        try container.encode(transport, forKey: .transport)
        if !command.isEmpty { try container.encode(command, forKey: .command) }
        if !arguments.isEmpty { try container.encode(arguments, forKey: .arguments) }
        if !environment.isEmpty { try container.encode(environment, forKey: .environment) }
        if allowAgentTools { try container.encode(true, forKey: .allowAgentTools) }
    }

    var isContext7: Bool { id == MCPStore.context7ID }
    var isDeepWiki: Bool { id == MCPStore.deepWikiID }
    var isGitHub: Bool { id == MCPStore.gitHubID }
    var isGodot: Bool { id == MCPStore.godotID }
    var isStdio: Bool { transport == .stdio }
    var tokenAccount: String { "mcp.\(id)" }

    var hasEndpoint: Bool {
        if isStdio {
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed), let scheme = parsed.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parsed.host, !host.isEmpty else { return false }
        return true
    }

    /// Display summary for cards/logs. Environment values are never shown.
    var endpointSummary: String {
        if isStdio {
            return ([command] + arguments).joined(separator: " ")
        }
        return url
    }

    /// Environment safe to persist in `.iosproject` and autosave snapshots:
    /// keys that look like credentials/secrets are omitted entirely.
    var draftSafeEnvironment: [String: String] {
        environment.filter { key, _ in !MCPServerConfig.isSensitiveEnvironmentKey(key) }
    }

    static func isSensitiveEnvironmentKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        let markers = ["token", "secret", "password", "passwd", "credential", "cookie", "bearer", "api_key", "apikey", "api-key", "auth", "private_key", "privatekey", "pat"]
        if markers.contains(where: { lowered.contains($0) }) { return true }
        // A bare KEY/KEY_ID is usually an API key rather than a harmless setting.
        return lowered == "key" || lowered.hasSuffix("_key") || lowered.hasPrefix("key_")
    }

    func matchesLegacyDraftSnapshot() -> Bool { !builtIn && transport == .http }
}

/// One-click local stdio MCP presets shown in Add MCP server.
enum MCPLocalPreset: String, CaseIterable, Identifiable {
    case appleXcode
    case filesystem
    case git
    case sequentialThinking

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleXcode: return "Apple Xcode (xcrun mcpbridge)"
        case .filesystem: return "Local Filesystem"
        case .git: return "Local Git"
        case .sequentialThinking: return "Sequential Thinking"
        }
    }

    var defaultName: String {
        switch self {
        case .appleXcode: return "Apple Xcode"
        case .filesystem: return "Local Filesystem"
        case .git: return "Local Git"
        case .sequentialThinking: return "Sequential Thinking"
        }
    }

    var command: String {
        switch self {
        case .appleXcode: return "xcrun"
        case .filesystem: return "npx"
        case .git: return "uvx"
        case .sequentialThinking: return "npx"
        }
    }

    var needsFolder: Bool { self == .filesystem || self == .git }

    func arguments(folder: String?) -> [String] {
        switch self {
        case .appleXcode:
            return ["mcpbridge"]
        case .filesystem:
            let path = (folder ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ["-y", "@modelcontextprotocol/server-filesystem"] + (path.isEmpty ? [] : [path])
        case .git:
            let path = (folder ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ["mcp-server-git", "--repository"] + (path.isEmpty ? [] : [path])
        case .sequentialThinking:
            return ["--yes", "--package", "@modelcontextprotocol/server-sequential-thinking", "mcp-server-sequential-thinking"]
        }
    }

    var note: String {
        switch self {
        case .appleXcode:
            return "Uses Xcode's built-in MCP bridge (Xcode 26 or newer). The process starts only during an AI run or Test and exits immediately afterwards."
        case .filesystem:
            return "Runs @modelcontextprotocol/server-filesystem via npx, scoped to the folder you choose. It starts only during an AI run or Test and exits afterwards."
        case .git:
            return "Runs the mcp-server-git Python server via uvx, scoped to the repository you choose. It starts only during an AI run or Test and exits afterwards."
        case .sequentialThinking:
            return "Runs the official Sequential Thinking MCP server via npx on demand (structured step-by-step reasoning). It starts only during an AI run or Test and exits afterwards."
        }
    }

    /// Checks whether `xcrun --find mcpbridge` resolves. Never launches mcpbridge itself.
    static func appleXcodeAvailability() -> (available: Bool, message: String) {
        guard let xcrun = ExternalAgentRunner.resolveExecutable("xcrun") else {
            return (false, "xcrun was not found on this Mac. Install full Xcode 26 or newer.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: xcrun)
        process.arguments = ["--find", "mcpbridge"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (false, "Could not check Xcode's MCP bridge: \(error.localizedDescription)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == 0 {
            return (true, "Available — \(text.isEmpty ? "mcpbridge" : text)")
        }
        return (false, "Xcode 26 or newer is required for xcrun mcpbridge. \(text)")
    }
}

/// MCP servers configured by the user. Supports remote Streamable HTTP
/// endpoints and on-demand local stdio commands (spawned only for Test or an
/// AI run and terminated immediately afterwards). Non-secret settings live in
/// the SQLite settings database as JSON Data; each HTTP server's API token
/// lives in the protected AITokenStore under `mcp.<id>`.
enum MCPStore {
    static let storageKey = "ai.mcpServers.v1"
    static let useKey = "ai.useMCPServers.v1"
    static let context7ID = "context7"
    static let context7URL = "https://mcp.context7.com/mcp"
    static let deepWikiID = "deepwiki"
    static let deepWikiURL = "https://mcp.deepwiki.com/mcp"
    static let gitHubID = "github"
    static let gitHubURL = "https://api.githubcopilot.com/mcp/"
    static let sequentialThinkingID = "sequential-thinking"
    static let sequentialThinkingPackage = "@modelcontextprotocol/server-sequential-thinking"
    static let godotID = "godot"
    static let godotPackage = "@coding-solo/godot-mcp"
    static let godotFallbackPath = "/Applications/Godot.app/Contents/MacOS/Godot"
    /// One-time seeding marker for the built-in Godot MCP stdio server.
    static let seededGodotMCPKey = "ai.mcpServers.seededGodot.v1"
    /// One-time seeding marker so existing installations receive the built-in
    /// GitHub preset without touching existing Context7, DeepWiki or custom
    /// server rows (and without touching any tokens).
    static let seededGitHubKey = "ai.mcpServers.seededGitHub.v1"
    /// One-time seeding marker for the built-in Sequential Thinking local
    /// stdio preset; existing projects keep their rows and tokens untouched.
    static let seededSequentialThinkingKey = "ai.mcpServers.seededSequentialThinking.v1"

    static var gitHubDefault: MCPServerConfig {
        MCPServerConfig(id: gitHubID, name: "GitHub", url: gitHubURL, enabled: false, builtIn: true)
    }

    static var sequentialThinkingDefault: MCPServerConfig {
        MCPServerConfig(
            id: sequentialThinkingID,
            name: "Sequential Thinking",
            url: "",
            enabled: false,
            builtIn: true,
            transport: .stdio,
            command: "npx",
            arguments: ["--yes", "--package", sequentialThinkingPackage, "mcp-server-sequential-thinking"]
        )
    }

    /// Built-in Godot MCP server (opt-in, off by default). GODOT_PATH is
    /// resolved automatically to the detected Godot binary, falling back to
    /// /Applications/Godot.app/Contents/MacOS/Godot (or `godot` when absent).
    static var godotDefault: MCPServerConfig {
        MCPServerConfig(
            id: godotID,
            name: "Godot MCP",
            url: "",
            enabled: false,
            builtIn: true,
            transport: .stdio,
            command: "npx",
            arguments: ["-y", godotPackage],
            environment: ["GODOT_PATH": resolvedGodotPath()],
            allowAgentTools: false
        )
    }

    /// Detected Godot binary path with the documented fallback.
    static func resolvedGodotPath() -> String {
        var path = GodotToolchain.binaryPath() ?? godotFallbackPath
        if path == GodotToolchain.appBundleBinary && !FileManager.default.isExecutableFile(atPath: path) {
            path = GodotToolchain.fallbackBinaryName
        }
        return path
    }

    static var defaultServers: [MCPServerConfig] {
        [
            MCPServerConfig(id: context7ID, name: "Context7", url: context7URL, enabled: false, builtIn: true),
            MCPServerConfig(id: deepWikiID, name: "DeepWiki", url: deepWikiURL, enabled: false, builtIn: true),
            gitHubDefault,
            sequentialThinkingDefault,
            godotDefault,
        ]
    }

    /// Master switch for using enabled MCP servers during Create with AI.
    static var useDuringGeneration: Bool {
        SettingsDatabase.bool(forKey: useKey, default: true)
    }

    static func setUseDuringGeneration(_ enabled: Bool) {
        SettingsDatabase.set(enabled, forKey: useKey)
    }

    static func load() -> [MCPServerConfig] {
        seedGitHubIfNeeded()
        seedSequentialThinkingIfNeeded()
        seedGodotMCPIfNeeded()
        var servers = storedServers()
        var dirty = migrateLegacyGitHubURLIfNeeded(&servers)
        if refreshGodotPathIfNeeded(&servers) { dirty = true }
        if dirty {
            save(servers)
        }
        for (index, builtIn) in defaultServers.enumerated() where builtIn.id != gitHubID && builtIn.id != sequentialThinkingID && builtIn.id != godotID && !servers.contains(where: { $0.id == builtIn.id }) {
            servers.insert(builtIn, at: min(index, servers.count))
        }
        return servers
    }

    /// Adds the built-in local stdio Godot MCP server once on existing
    /// installations (after the other built-ins, before custom servers),
    /// without touching existing customisations when the row already exists.
    static func seedGodotMCPIfNeeded() {
        guard !SettingsDatabase.bool(forKey: seededGodotMCPKey, default: false) else { return }
        var servers = storedServers()
        if !servers.contains(where: { $0.id == godotID }) {
            let builtInIDs = [context7ID, deepWikiID, gitHubID, sequentialThinkingID]
            let lastBuiltInIndex = servers.indices.filter { builtInIDs.contains(servers[$0].id) }.max()
            let insertIndex = min((lastBuiltInIndex ?? -1) + 1, servers.count)
            servers.insert(godotDefault, at: insertIndex)
        }
        save(servers)
        SettingsDatabase.set(true, forKey: seededGodotMCPKey)
    }

    /// Keeps the built-in Godot MCP row's GODOT_PATH in step with the detected
    /// Godot binary when the value is still the default/empty (user overrides
    /// and enabled/allowAgentTools choices are never overwritten).
    private static func refreshGodotPathIfNeeded(_ servers: inout [MCPServerConfig]) -> Bool {
        guard let index = servers.firstIndex(where: { $0.id == godotID && $0.builtIn }) else { return false }
        let current = servers[index].environment["GODOT_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let defaultLike = current.isEmpty || current == godotFallbackPath || current == godotFallbackPath.lowercased() || current == "godot" || current == GodotToolchain.fallbackBinaryName
        guard defaultLike else { return false }
        let resolved = resolvedGodotPath()
        guard current != resolved else { return false }
        servers[index].environment["GODOT_PATH"] = resolved
        return true
    }

    /// Adds the built-in local stdio Sequential Thinking server once on existing
    /// installations, after existing built-in rows and before custom servers.
    static func seedSequentialThinkingIfNeeded() {
        guard !SettingsDatabase.bool(forKey: seededSequentialThinkingKey, default: false) else { return }
        var servers = storedServers()
        if !servers.contains(where: { $0.id == sequentialThinkingID }) {
            let builtInIDs = [context7ID, deepWikiID, gitHubID]
            let lastBuiltInIndex = servers.indices.filter { builtInIDs.contains(servers[$0].id) }.max()
            let insertIndex = min((lastBuiltInIndex ?? -1) + 1, servers.count)
            servers.insert(sequentialThinkingDefault, at: insertIndex)
        }
        save(servers)
        SettingsDatabase.set(true, forKey: seededSequentialThinkingKey)
    }

    private static func migrateLegacyGitHubURLIfNeeded(_ servers: inout [MCPServerConfig]) -> Bool {
        guard let index = servers.firstIndex(where: { $0.id == gitHubID && $0.builtIn && $0.transport == .http }) else { return false }
        let trimmed = servers[index].url.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = URL(string: trimmed)?.host?.lowercased() ?? ""
        let legacy = host == "githubcopilot.com"
            || host == "www.githubcopilot.com"
            || trimmed == "https://api.githubcopilot.com/mcp"
            || trimmed == "http://api.githubcopilot.com/mcp/"
        guard legacy else { return false }
        servers[index].url = gitHubURL
        return true
    }

    private static func storedServers() -> [MCPServerConfig] {
        if let data = SettingsDatabase.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([MCPServerConfig].self, from: data) {
            return decoded
        }
        return defaultServers
    }

    static func seedGitHubIfNeeded() {
        guard !SettingsDatabase.bool(forKey: seededGitHubKey, default: false) else { return }
        var servers = storedServers()
        if !servers.contains(where: { $0.id == gitHubID }) {
            let builtInIDs = [context7ID, deepWikiID]
            let lastBuiltInIndex = servers.indices.filter { builtInIDs.contains(servers[$0].id) }.max()
            let insertIndex = min((lastBuiltInIndex ?? -1) + 1, servers.count)
            servers.insert(gitHubDefault, at: insertIndex)
        }
        save(servers)
        SettingsDatabase.set(true, forKey: seededGitHubKey)
    }

    static func save(_ servers: [MCPServerConfig]) {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        SettingsDatabase.set(data, forKey: storageKey)
    }

    static func enabledServers() -> [MCPServerConfig] {
        load().filter { $0.enabled && $0.hasEndpoint }
    }

    /// Effective MCP master switch for one project. A project override wins
    /// over the global Settings → MCP switch; without an override the global
    /// value is used unchanged.
    static func effectiveUseDuringGeneration(folder: URL? = nil, overrides: ProjectAgentOverrides? = nil) -> Bool {
        let resolved = overrides ?? folder.map { ProjectAgentOverridesStore.load(folder: $0) }
        return resolved?.effectiveMCPEnabled(global: useDuringGeneration) ?? useDuringGeneration
    }

    /// Global servers with one project's per-server activation overrides applied
    /// to `enabled`, including servers disabled globally but enabled for this
    /// project (and vice versa).
    static func effectiveServers(folder: URL? = nil, overrides: ProjectAgentOverrides? = nil, from servers: [MCPServerConfig]? = nil) -> [MCPServerConfig] {
        let list = servers ?? load()
        guard let resolved = overrides ?? folder.map({ ProjectAgentOverridesStore.load(folder: $0) }) else { return list }
        return resolved.applying(to: list)
    }

    /// Enabled, endpoint-valid servers for one project using its activation
    /// overrides. Callers should also check the effective master switch.
    static func effectiveEnabledServers(folder: URL? = nil, overrides: ProjectAgentOverrides? = nil, from servers: [MCPServerConfig]? = nil) -> [MCPServerConfig] {
        effectiveServers(folder: folder, overrides: overrides, from: servers).filter { $0.enabled && $0.hasEndpoint }
    }

    static func mentionTokens(in prompt: String) -> [String] {
        var tokens: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            let lowered = cleaned.lowercased()
            guard lowered.hasPrefix("@mcp:") || lowered.hasPrefix("/mcp:") else { continue }
            let token = String(lowered.dropFirst(5))
            guard token.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil,
                  !tokens.contains(token) else { continue }
            tokens.append(token)
        }
        return tokens
    }

    static func strippingMentions(from prompt: String) -> String {
        var parts: [String] = []
        for raw in prompt.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!?()[]{}\"'"))
            let lowered = cleaned.lowercased()
            if lowered.hasPrefix("@mcp:") || lowered.hasPrefix("/mcp:") {
                let token = String(lowered.dropFirst(5))
                if token.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil { continue }
            }
            parts.append(String(raw))
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func mentionedServers(in prompt: String) -> (servers: [MCPServerConfig], unknown: [String], strippedPrompt: String) {
        let tokens = mentionTokens(in: prompt)
        guard !tokens.isEmpty else { return ([], [], prompt) }
        let all = load()
        var servers: [MCPServerConfig] = []
        var unknown: [String] = []
        var seen = Set<String>()
        for token in tokens {
            let match = all.first { server in
                server.id.lowercased() == token || slug(for: server.name) == token
            }
            if let match {
                if seen.insert(match.id).inserted { servers.append(match) }
            } else {
                unknown.append(token)
            }
        }
        return (servers, unknown, strippingMentions(from: prompt))
    }

    private static func slug(for value: String) -> String {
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

    static func token(for server: MCPServerConfig) -> String? {
        if !server.isStdio, let oauth = MCPOAuthStore.validAccessToken(serverID: server.id) {
            return oauth
        }
        return AITokenStore.read(account: server.tokenAccount)
    }

    /// Resolves the bearer token for a remote server for one connection: an
    /// OAuth access token (refreshed when expired) takes precedence over the
    /// static token saved in Settings → MCP.
    static func effectiveToken(for server: MCPServerConfig, session: URLSession? = nil) async -> String? {
        if !server.isStdio, MCPOAuthStore.hasTokens(serverID: server.id) {
            if let oauth = await MCPOAuth.accessToken(for: server, session: session ?? .shared) {
                return oauth
            }
        }
        return token(for: server)
    }

    static func maskedToken(for server: MCPServerConfig) -> String? {
        guard let token = token(for: server)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty,
              let suffix = AITokenStore.fingerprint(token) else { return nil }
        return "••••\(suffix)"
    }

    @discardableResult
    static func saveToken(_ token: String, for server: MCPServerConfig) -> Bool {
        AITokenStore.save(token, account: server.tokenAccount)
    }

    static func deleteToken(for server: MCPServerConfig) {
        AITokenStore.delete(account: server.tokenAccount)
    }

    private static func customID(name: String) -> String {
        let slug = name.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let base = String(slug).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = UUID().uuidString.prefix(6).lowercased()
        return "custom-" + (base.isEmpty ? "server" : base) + "-" + suffix
    }

    static func makeCustomServer(name: String, url: String) -> MCPServerConfig? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let parsed = URL(string: trimmedURL),
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parsed.host, !host.isEmpty else { return nil }
        return MCPServerConfig(id: customID(name: trimmedName), name: trimmedName, url: trimmedURL, enabled: true, builtIn: false, transport: .http)
    }

    static func makeCustomStdioServer(name: String, command: String, arguments: [String], environment: [String: String]) -> MCPServerConfig? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedCommand.isEmpty, !trimmedCommand.contains(where: { $0.isNewline }) else { return nil }
        let cleanArgs = arguments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var cleanEnv: [String: String] = [:]
        for (key, value) in environment {
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty, !k.contains("="), !k.contains(where: { $0.isNewline }) else { continue }
            cleanEnv[k] = value
        }
        return MCPServerConfig(id: customID(name: trimmedName), name: trimmedName, url: "", enabled: true, builtIn: false, transport: .stdio, command: trimmedCommand, arguments: cleanArgs, environment: cleanEnv)
    }

    /// Parses one argument per line, or space-separated arguments with optional quotes.
    static func parseArguments(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.contains(where: { $0.isNewline }) {
            return trimmed.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false
        for ch in trimmed {
            if escaping { current.append(ch); escaping = false; continue }
            if ch == "\\" { escaping = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; continue }
            if ch.isWhitespace {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Parses KEY=VALUE lines for the environment editor. Blank lines and lines without = are ignored.
    static func parseEnvironment(_ text: String) -> [String: String] {
        var env: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !key.contains(where: { $0.isWhitespace }) else { continue }
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            env[key] = value
        }
        return env
    }
}

// MARK: - Streamable HTTP MCP client

struct MCPToolInfo: Equatable {
    let name: String
    let description: String
    let inputSchema: [String: Any]?

    static func == (lhs: MCPToolInfo, rhs: MCPToolInfo) -> Bool {
        lhs.name == rhs.name && lhs.description == rhs.description
    }

    var properties: [String: Any] {
        (inputSchema?["properties"] as? [String: Any]) ?? [:]
    }

    var requiredKeys: [String] {
        (inputSchema?["required"] as? [String]) ?? []
    }
}

struct MCPClientError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Common interface for remote HTTP and local stdio MCP clients so context
/// retrieval can use the same smart tool selection for both transports.
protocol MCPToolCalling: AnyObject {
    var server: MCPServerConfig { get }
    func connect() async throws -> [MCPToolInfo]
    func callTool(_ name: String, arguments: [String: Any]) async throws -> String
}

// MARK: - Local stdio MCP client

// MARK: - Automatic context retrieval for the coding agent
