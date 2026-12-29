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

/// Minimal JSON-RPC 2.0 MCP client over Streamable HTTP (JSON or SSE replies).
final class MCPHTTPClient: MCPToolCalling {
    let server: MCPServerConfig
    let token: String?
    private let session: URLSession
    private var sessionID: String?
    private var nextID = 0
    private var endpoint: URL

    init(server: MCPServerConfig, token: String? = nil, session: URLSession? = nil) throws {
        guard let url = URL(string: server.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else {
            throw MCPClientError("Enter a valid http(s) MCP endpoint URL for \(server.name).")
        }
        self.server = server
        self.endpoint = url
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = (trimmed?.isEmpty ?? true) ? nil : trimmed
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: config)
        }
    }

    func connect() async throws -> [MCPToolInfo] {
        let initParams: [String: Any] = [
            "protocolVersion": "2025-03-26",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "iOS Build Assistant", "version": "1.0"],
        ]
        _ = try await request(method: "initialize", params: initParams)
        try await notification(method: "notifications/initialized")
        return try await listTools()
    }

    func listTools() async throws -> [MCPToolInfo] {
        let object = try await request(method: "tools/list", params: [:])
        let result = object["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]] ?? []
        return tools.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let description = (item["description"] as? String) ?? ""
            let schema = (item["inputSchema"] as? [String: Any]) ?? (item["input_schema"] as? [String: Any])
            return MCPToolInfo(name: name, description: description, inputSchema: schema)
        }
    }

    /// Performs the initialize handshake and returns prompts/list entries.
    func connectForPrompts() async throws -> [MCPPromptInfo] {
        let initParams: [String: Any] = [
            "protocolVersion": "2025-03-26",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "iOS Build Assistant", "version": "1.0"],
        ]
        _ = try await request(method: "initialize", params: initParams)
        try await notification(method: "notifications/initialized")
        return try await listPrompts()
    }

    func listPrompts() async throws -> [MCPPromptInfo] {
        let object = try await request(method: "prompts/list", params: [:])
        return MCPPromptDiscovery.parsePrompts(object)
    }

    func getPrompt(name: String, arguments: [String: String]) async throws -> String {
        let object = try await request(method: "prompts/get", params: ["name": name, "arguments": arguments])
        return MCPPromptDiscovery.renderPromptText(object)
    }

    func listResources() async throws -> (resources: [MCPResourceInfo], templates: [MCPResourceTemplate]) {
        var resources: [MCPResourceInfo] = []
        var templates: [MCPResourceTemplate] = []
        if let object = try? await request(method: "resources/list", params: [:]) {
            resources = MCPResourceDiscovery.parseResources(object)
        }
        if let templatesObject = try? await request(method: "resources/templates/list", params: [:]) {
            templates = MCPResourceDiscovery.parseTemplates(templatesObject)
        }
        return (resources, templates)
    }

    func readResource(uri: String) async throws -> String {
        let object = try await request(method: "resources/read", params: ["uri": uri])
        if let error = object["error"] as? [String: Any] {
            throw MCPClientError("\(server.name) error: \((error["message"] as? String) ?? "unknown MCP error")")
        }
        return MCPResourceDiscovery.renderContents(object)
    }

    func callTool(_ name: String, arguments: [String: Any]) async throws -> String {
        let object = try await request(method: "tools/call", params: ["name": name, "arguments": arguments])
        if let result = object["result"] as? [String: Any] {
            if (result["isError"] as? Bool) == true {
                let text = text(from: result)
                throw MCPClientError("\(server.name) tool \(name) failed: \(text.isEmpty ? "unknown error" : text)")
            }
            return text(from: result)
        }
        if let error = object["error"] as? [String: Any] {
            throw MCPClientError("\(server.name) error: \((error["message"] as? String) ?? "unknown MCP error")")
        }
        return text(from: object)
    }

    private func text(from object: [String: Any]) -> String {
        if let content = object["content"] as? [[String: Any]] {
            let parts = content.compactMap { item -> String? in
                if (item["type"] as? String) == "text" { return item["text"] as? String }
                if let text = item["text"] as? String { return text }
                return nil
            }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }
        if let structured = object["structuredContent"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        if let text = object["text"] as? String { return text }
        return ""
    }

    private func nextRequestID() -> Int {
        nextID += 1
        return nextID
    }

    private func baseRequestObject() -> [String: Any] {
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
        ]
        if let token { headers["Authorization"] = "Bearer \(token)" }
        if server.isGitHub || endpoint.host?.lowercased().contains("githubcopilot.com") == true {
            // Read-only safety: restrict GitHub MCP to read/search tools so it
            // can never mutate repositories, issues, pull requests or files.
            headers["X-MCP-Readonly"] = "true"
        }
        if let sessionID { headers["Mcp-Session-Id"] = sessionID }
        return ["headers": headers]
    }

    private func makeRequest(body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        let headers = baseRequestObject()["headers"] as? [String: String] ?? [:]
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func request(method: String, params: [String: Any]) async throws -> [String: Any] {
        let id = nextRequestID()
        var body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if !params.isEmpty { body["params"] = params }
        for attempt in 0..<2 {
            let request = try makeRequest(body: body)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                throw MCPClientError("Could not reach \(server.name): \(error.localizedDescription)")
            }
            guard let http = response as? HTTPURLResponse else {
                throw MCPClientError("\(server.name) returned an unexpected MCP response.")
            }
            if let newSession = Self.headerValue("Mcp-Session-Id", in: http), !newSession.isEmpty {
                sessionID = newSession
            }
            if http.statusCode == 404, attempt == 0,
               let location = Self.headerValue("Location", in: http),
               let newURL = URL(string: location, relativeTo: endpoint),
               newURL != endpoint {
                // Some Streamable HTTP servers redirect to a session-specific endpoint.
                endpoint = newURL
                continue
            }
            guard (200..<300).contains(http.statusCode) else {
                let message = Self.errorMessage(from: data, status: http.statusCode)
                throw MCPClientError("\(server.name) MCP error: \(message)")
            }
            guard let object = Self.parseBody(data, expectedID: id) else {
                throw MCPClientError("\(server.name) returned an unreadable MCP response.")
            }
            if let error = object["error"] as? [String: Any] {
                let message = (error["message"] as? String) ?? "MCP request failed"
                throw MCPClientError("\(server.name): \(message)")
            }
            return object
        }
        throw MCPClientError("\(server.name) MCP error: the session endpoint redirect failed.")
    }

    private func notification(method: String) async throws {
        let body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        let request = try makeRequest(body: body)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return }
            if let newSession = Self.headerValue("Mcp-Session-Id", in: http), !newSession.isEmpty {
                sessionID = newSession
            }
            // Notifications normally answer 202/204; treat 2xx as success.
            if !(200..<300).contains(http.statusCode) {
                throw MCPClientError("\(server.name) rejected \(method): \(Self.errorMessage(from: data, status: http.statusCode))")
            }
        } catch let error as MCPClientError {
            throw error
        } catch {
            throw MCPClientError("Could not reach \(server.name): \(error.localizedDescription)")
        }
    }

    private static func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        if let value = response.value(forHTTPHeaderField: name), !value.isEmpty { return value }
        for (key, value) in response.allHeaderFields {
            if let keyString = key as? String, keyString.caseInsensitiveCompare(name) == .orderedSame {
                return String(describing: value)
            }
        }
        return nil
    }

    static func parseBody(_ data: Data, expectedID: Int? = nil) -> [String: Any]? {
        if let object = try? JSONSerialization.jsonObject(with: data) {
            if let dictionary = object as? [String: Any] {
                if let expectedID, (dictionary["id"] as? Int) != expectedID { return nil }
                return dictionary
            }
            if let array = object as? [[String: Any]] {
                if let expectedID { return array.first(where: { ($0["id"] as? Int) == expectedID }) }
                return array.first
            }
        }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var candidates: [String] = []
        var current: [String] = []
        func flush() {
            if !current.isEmpty {
                candidates.append(current.joined(separator: "\n"))
                current.removeAll()
            }
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("data:") {
                current.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            }
        }
        flush()
        var firstObject: [String: Any]?
        for candidate in candidates {
            guard let candidateData = candidate.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: candidateData) else { continue }
            if let dictionary = object as? [String: Any] {
                if let expectedID {
                    if let id = dictionary["id"] as? Int, id == expectedID { return dictionary }
                    continue
                }
                if firstObject == nil { firstObject = dictionary }
            }
        }
        return firstObject
    }

    static func errorMessage(from data: Data, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let message = object["message"] as? String, !message.isEmpty { return "HTTP \(status) — \(message)" }
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String, !message.isEmpty {
                return "HTTP \(status) — \(message)"
            }
        }
        let text = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "HTTP \(status)" : "HTTP \(status) — \(text)"
    }
}

// MARK: - Local stdio MCP client

/// On-demand JSON-RPC 2.0 MCP client over newline-delimited stdio. The child
/// process is started only when connect/test is called and is always
/// terminated by close() / deinit; callers must use defer { client.close() }.
final class MCPStdioClient: MCPToolCalling {
    let server: MCPServerConfig
    private let resolvedExecutable: String
    private let requestTimeout: TimeInterval
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let lock = NSLock()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var timeouts: [Int: DispatchWorkItem] = [:]
    private var stdoutBuffer = Data()
    private var stderrText = ""
    private var started = false
    private var closed = false
    private var processFailed = false

    init(server: MCPServerConfig, timeout: TimeInterval = 20) throws {
        guard server.isStdio else {
            throw MCPClientError("\(server.name) is not configured as a local stdio server.")
        }
        let trimmedCommand = server.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty, !trimmedCommand.contains(where: { $0.isNewline }) else {
            throw MCPClientError("Enter a local command for \(server.name) (for example xcrun, npx or uvx).")
        }
        guard let executable = ExternalAgentRunner.resolveExecutable(trimmedCommand) else {
            throw MCPClientError("\(server.name): command ‘\(trimmedCommand)’ was not found in PATH. Install it or enter an absolute path in Settings → MCP.")
        }
        self.server = server
        self.resolvedExecutable = executable
        self.requestTimeout = timeout
    }

    deinit {
        close()
    }

    /// Process identifier while the child is alive; nil before launch and after
    /// close() has terminated it. Used by tests to verify cleanup.
    var runningProcessIdentifier: Int32? {
        process.isRunning ? process.processIdentifier : nil
    }

    // MARK: Lifecycle

    private func startIfNeeded() throws {
        lock.lock()
        if started {
            let isClosed = closed
            lock.unlock()
            if isClosed { throw MCPClientError("\(server.name) stdio process is closed.") }
            return
        }
        closed = false
        processFailed = false
        started = true
        lock.unlock()

        var environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var pathParts = [
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
            "\(home)/.local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.cargo/bin",
        ]
        if let existing = environment["PATH"], !existing.isEmpty {
            pathParts.append(contentsOf: existing.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        environment["PATH"] = pathParts.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"
        // Environment values are passed to the child only; never log them.
        for (key, value) in server.environment where !key.isEmpty {
            environment[key] = value
        }

        process.executableURL = URL(fileURLWithPath: resolvedExecutable)
        process.arguments = server.arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = environment
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe
        process.terminationHandler = { [weak self] _ in
            self?.handleUnexpectedTermination()
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                self?.handleUnexpectedTermination()
            } else {
                self?.consumeStdout(data)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.consumeStderr(data) }
        }

        do {
            try process.run()
        } catch {
            cleanupHandlers()
            lock.lock()
            started = false
            closed = true
            lock.unlock()
            throw MCPClientError("Could not start \(server.name): \(error.localizedDescription)")
        }
    }

    /// Sends the MCP initialize handshake, notifications/initialized and
    /// tools/list, returning the advertised tools. Caller must close().
    func connect() async throws -> [MCPToolInfo] {
        try Task.checkCancellation()
        try startIfNeeded()
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let initParams: [String: Any] = [
            "protocolVersion": "2024-11-05",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "iOS Build Assistant", "version": version],
        ]
        _ = try await request(method: "initialize", params: initParams)
        try await notification(method: "notifications/initialized")
        return try await listTools()
    }

    func listTools() async throws -> [MCPToolInfo] {
        let object = try await request(method: "tools/list", params: [:])
        let result = object["result"] as? [String: Any]
        let tools = result?["tools"] as? [[String: Any]] ?? []
        return tools.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let description = (item["description"] as? String) ?? ""
            let schema = (item["inputSchema"] as? [String: Any]) ?? (item["input_schema"] as? [String: Any])
            return MCPToolInfo(name: name, description: description, inputSchema: schema)
        }
    }

    /// Performs the initialize handshake and returns prompts/list entries.
    func connectForPrompts() async throws -> [MCPPromptInfo] {
        try startIfNeeded()
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
        let initParams: [String: Any] = [
            "protocolVersion": "2024-11-05",
            "capabilities": [String: Any](),
            "clientInfo": ["name": "iOS Build Assistant", "version": version],
        ]
        _ = try await request(method: "initialize", params: initParams)
        try await notification(method: "notifications/initialized")
        return try await listPrompts()
    }

    func listPrompts() async throws -> [MCPPromptInfo] {
        let object = try await request(method: "prompts/list", params: [:])
        return MCPPromptDiscovery.parsePrompts(object)
    }

    func getPrompt(name: String, arguments: [String: String]) async throws -> String {
        let object = try await request(method: "prompts/get", params: ["name": name, "arguments": arguments])
        return MCPPromptDiscovery.renderPromptText(object)
    }

    func listResources() async throws -> (resources: [MCPResourceInfo], templates: [MCPResourceTemplate]) {
        var resources: [MCPResourceInfo] = []
        var templates: [MCPResourceTemplate] = []
        if let object = try? await request(method: "resources/list", params: [:]) {
            resources = MCPResourceDiscovery.parseResources(object)
        }
        if let templatesObject = try? await request(method: "resources/templates/list", params: [:]) {
            templates = MCPResourceDiscovery.parseTemplates(templatesObject)
        }
        return (resources, templates)
    }

    func readResource(uri: String) async throws -> String {
        let object = try await request(method: "resources/read", params: ["uri": uri])
        if let error = object["error"] as? [String: Any] {
            throw MCPClientError("\(server.name) error: \((error["message"] as? String) ?? "unknown MCP error")")
        }
        return MCPResourceDiscovery.renderContents(object)
    }

    func callTool(_ name: String, arguments: [String: Any]) async throws -> String {
        let object = try await request(method: "tools/call", params: ["name": name, "arguments": arguments])
        if let result = object["result"] as? [String: Any] {
            if (result["isError"] as? Bool) == true {
                let text = text(from: result)
                throw MCPClientError("\(server.name) tool \(name) failed: \(text.isEmpty ? "unknown error" : text)")
            }
            return text(from: result)
        }
        if let error = object["error"] as? [String: Any] {
            throw MCPClientError("\(server.name) error: \((error["message"] as? String) ?? "unknown MCP error")")
        }
        return text(from: object)
    }

    /// Terminates the child process and fails any pending request. Safe to
    /// call multiple times; guaranteed to run from defer and deinit.
    func close() {
        lock.lock()
        let alreadyClosed = closed
        closed = true
        let pendingItems = pending
        pending.removeAll()
        let timers = timeouts
        timeouts.removeAll()
        let didStart = started
        lock.unlock()

        timers.values.forEach { $0.cancel() }
        for (_, continuation) in pendingItems {
            continuation.resume(throwing: MCPClientError("\(server.name) closed."))
        }
        cleanupHandlers()
        try? stdinPipe.fileHandleForWriting.close()
        guard didStart else { return }
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(0.5)
            while process.isRunning && Date() < deadline {
                usleep(10_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        if !process.isRunning && !alreadyClosed {
            // Reap the child so no zombie remains after Test/context retrieval.
            process.waitUntilExit()
        }
        process.terminationHandler = nil
    }

    // MARK: JSON-RPC I/O

    private func request(method: String, params: [String: Any], timeout: TimeInterval? = nil) async throws -> [String: Any] {
        try Task.checkCancellation()
        try startIfNeeded()
        let id: Int = {
            lock.lock()
            defer { lock.unlock() }
            nextID += 1
            return nextID
        }()
        var body: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if !params.isEmpty { body["params"] = params }
        var data = try JSONSerialization.data(withJSONObject: body)
        data.append(10)
        let seconds = timeout ?? requestTimeout
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
                lock.lock()
                if closed || processFailed {
                    let detail = errorDiagnostics()
                    lock.unlock()
                    continuation.resume(throwing: MCPClientError("\(server.name) is not running.\(detail.isEmpty ? "" : " \(detail)")"))
                    return
                }
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pending[id] = continuation
                let timer = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.failPending(id: id, error: MCPClientError("\(self.server.name) timed out after \(Int(seconds))s waiting for \(method)."))
                }
                timeouts[id] = timer
                lock.unlock()
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds, execute: timer)
                do {
                    try stdinPipe.fileHandleForWriting.write(contentsOf: data)
                } catch {
                    failPending(id: id, error: MCPClientError("Could not send \(method) to \(server.name): \(error.localizedDescription)"))
                }
            }
        } onCancel: {
            self.failPending(id: id, error: CancellationError())
            self.close()
        }
    }

    private func notification(method: String) async throws {
        try Task.checkCancellation()
        try startIfNeeded()
        var data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": method])
        data.append(10)
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
        } catch {
            throw MCPClientError("Could not send \(method) to \(server.name): \(error.localizedDescription)")
        }
    }

    private func consumeStdout(_ data: Data) {
        var lines: [Data] = []
        lock.lock()
        stdoutBuffer.append(data)
        while let newline = stdoutBuffer.firstIndex(of: 10) {
            let line = stdoutBuffer.subdata(in: 0..<newline)
            stdoutBuffer.removeSubrange(0...newline)
            if !line.isEmpty { lines.append(line) }
        }
        lock.unlock()
        for line in lines {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let rawID = object["id"] else { continue }
            let id = (rawID as? Int) ?? (rawID as? NSNumber)?.intValue
            guard let id else { continue }
            lock.lock()
            let continuation = pending.removeValue(forKey: id)
            let timer = timeouts.removeValue(forKey: id)
            lock.unlock()
            timer?.cancel()
            guard let continuation else { continue }
            if let error = object["error"] as? [String: Any] {
                let message = (error["message"] as? String) ?? "MCP request failed"
                continuation.resume(throwing: MCPClientError("\(server.name): \(message)"))
            } else {
                continuation.resume(returning: object)
            }
        }
    }

    private func consumeStderr(_ data: Data) {
        let text = String(decoding: data, as: UTF8.self)
        lock.lock()
        stderrText += text
        if stderrText.count > 4000 { stderrText = String(stderrText.suffix(4000)) }
        lock.unlock()
    }

    private func errorDiagnostics() -> String {
        lock.lock()
        let stderr = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.unlock()
        let clipped = stderr.count > 600 ? String(stderr.suffix(600)) : stderr
        return clipped.isEmpty ? "" : "stderr: \(clipped)"
    }

    private func handleUnexpectedTermination() {
        lock.lock()
        if closed {
            lock.unlock()
            return
        }
        processFailed = true
        let items = pending
        pending.removeAll()
        let timers = timeouts
        timeouts.removeAll()
        let stderr = stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        closed = true
        lock.unlock()
        timers.values.forEach { $0.cancel() }
        let status = process.isRunning ? "stopped reading" : "exited with status \(process.terminationStatus)"
        let clipped = stderr.count > 600 ? String(stderr.suffix(600)) : stderr
        let message = "\(server.name) \(status)\(clipped.isEmpty ? "" : ": \(clipped)")"
        for (_, continuation) in items {
            continuation.resume(throwing: MCPClientError(message))
        }
        cleanupHandlers()
    }

    private func failPending(id: Int, error: Error) {
        lock.lock()
        let continuation = pending.removeValue(forKey: id)
        let timer = timeouts.removeValue(forKey: id)
        lock.unlock()
        timer?.cancel()
        continuation?.resume(throwing: error)
    }

    private func cleanupHandlers() {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
    }

    private func text(from object: [String: Any]) -> String {
        if let content = object["content"] as? [[String: Any]] {
            let parts = content.compactMap { item -> String? in
                if (item["type"] as? String) == "text" { return item["text"] as? String }
                if let text = item["text"] as? String { return text }
                return nil
            }
            if !parts.isEmpty { return parts.joined(separator: "\n") }
        }
        if let structured = object["structuredContent"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: structured, options: [.sortedKeys]),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        if let text = object["text"] as? String { return text }
        return ""
    }
}

// MARK: - Automatic context retrieval for the coding agent

enum MCPDiagnostics {
    /// Connects to a server, initializes MCP, lists its tools and returns a
    /// human-readable status. Used by the MCP Servers settings Test button.
    static func test(server: MCPServerConfig, token: String?, session: URLSession? = nil) async throws -> String {
        if server.isStdio {
            guard server.hasEndpoint else {
                throw MCPClientError("Enter a local command for \(server.name) (for example xcrun, npx or uvx).")
            }
            let client = try MCPStdioClient(server: server)
            defer { client.close() }
            let tools = try await client.connect()
            client.close()
            if tools.isEmpty { return "Connected (local stdio) — 0 tools reported. Process stopped." }
            return "Connected (local stdio) — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(tools.map(\.name).joined(separator: ", ")). Process stopped."
        }
        let resolvedToken = await MCPStore.effectiveToken(for: server, session: session) ?? token
        if server.isGitHub {
            let trimmed = resolvedToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                throw MCPClientError("GitHub Personal Access Token is required for GitHub MCP. Create a token at github.com/settings/tokens, save it under GitHub Personal Access Token in Settings → MCP, then press Test.")
            }
        }
        let client = try MCPHTTPClient(server: server, token: resolvedToken, session: session)
        let tools = try await client.connect()
        if tools.isEmpty { return "Connected — 0 tools reported." }
        return "Connected — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(tools.map(\.name).joined(separator: ", "))"
    }
}

enum MCPContextProvider {
    private struct LibraryCandidate {
        let name: String
        let keywords: [String]
    }

    private static let appleLibraries: [LibraryCandidate] = [
        .init(name: "SwiftUI", keywords: ["swiftui", "swift ui"]),
        .init(name: "SwiftData", keywords: ["swiftdata", "@model", "modelcontainer", "modelcontext"]),
        .init(name: "Swift Charts", keywords: ["swift charts", "chart", "charts", "bar mark", "line mark"]),
        .init(name: "MapKit", keywords: ["mapkit", "map(", "mkmap"]),
        .init(name: "WidgetKit", keywords: ["widgetkit", "widget", "timelineprovider"]),
        .init(name: "StoreKit", keywords: ["storekit", "subscription", "in-app purchase", "purchase"]),
        .init(name: "AVFoundation", keywords: ["avfoundation", "avplayer", "camera", "video", "audio"]),
        .init(name: "PhotosUI", keywords: ["photosui", "photospicker", "photo picker"]),
        .init(name: "CoreLocation", keywords: ["corelocation", "locationmanager", "gps", "geocod"]),
        .init(name: "CoreBluetooth", keywords: ["corebluetooth", "bluetooth", "ble"]),
        .init(name: "CoreImage", keywords: ["coreimage", "ciimage", "image filter"]),
        .init(name: "SpriteKit", keywords: ["spritekit", "skscene", "2d game"]),
        .init(name: "RealityKit", keywords: ["realitykit", "visionos", "3d model"]),
        .init(name: "HealthKit", keywords: ["healthkit", "health data", "workout"]),
        .init(name: "UserNotifications", keywords: ["usernotifications", "push notification", "local notification"]),
        .init(name: "Observation", keywords: ["@observable", "observation framework", "observableobject"]),
        .init(name: "Foundation", keywords: ["urlsession", "jsondecoder", "networking", "asyncsequence"]),
        .init(name: "UIKit", keywords: ["uikit", "uiviewcontroller", "uikit view"]),
    ]

    /// Fetches relevant docs/context from enabled MCP servers. Context7 is
    /// handled specially (resolve library → query docs); other servers are
    /// queried through the first search/docs tool that accepts a query string.
    /// Failures are logged and never block app generation.
    static func gather(
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil,
        session: URLSession? = nil,
        folder: URL? = nil,
        projectOverrides: ProjectAgentOverrides? = nil
    ) async -> String {
        let overrides = projectOverrides ?? folder.map { ProjectAgentOverridesStore.load(folder: $0) }
        // Explicit @mcp:<server-id> mentions select servers for this run (even
        // if disabled globally); a per-project OFF switch still overrides that
        // mention. Otherwise use effective enabled servers when the master
        // switch (global or per-project) is on.
        let mentioned = MCPStore.mentionedServers(in: prompt)
        // Always use the mention-stripped prompt so a bare @mcp:github never
        // counts as search context for GitHub/DeepWiki.
        let queryPrompt = mentioned.strippedPrompt
        let isMentionRun = !mentioned.servers.isEmpty || !mentioned.unknown.isEmpty
        let servers: [MCPServerConfig]
        if isMentionRun {
            if overrides?.mcpEnabled == false {
                await onOutput?("MCP: MCP use is turned off for this project — mentions skipped.")
                return ""
            }
            for server in mentioned.servers where overrides?.mcpServers[server.id] == false {
                await onOutput?("MCP: \(server.name) is turned off for this project — skipped.")
            }
            let usable = mentioned.servers.filter { server in
                server.hasEndpoint && overrides?.mcpServers[server.id] != false
            }
            for unknownID in mentioned.unknown {
                await onOutput?("MCP: unknown server mention @mcp:\(unknownID) — skipped.")
            }
            if usable.isEmpty {
                if !mentioned.unknown.isEmpty { return "" }
            }
            servers = usable
        } else {
            guard MCPStore.effectiveUseDuringGeneration(folder: folder, overrides: overrides) else { return "" }
            servers = MCPStore.effectiveEnabledServers(folder: folder, overrides: overrides)
            guard !servers.isEmpty else { return "" }
        }
        guard !servers.isEmpty else { return "" }
        // DeepWiki needs a GitHub repo mention; GitHub MCP needs a saved PAT and
        // either a repository reference or searchable terms. Skip unusable
        // servers quietly (short note for a missing GitHub PAT, no noisy
        // warning otherwise) without blocking code generation.
        let deepWikiRepo = detectGitHubRepo(in: queryPrompt)
        let hasGitHubToken = servers.contains { server in
            guard server.isGitHub else { return false }
            return !(MCPStore.token(for: server)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        if servers.contains(where: \.isGitHub) && !hasGitHubToken {
            await onOutput?("MCP: GitHub skipped — no GitHub Personal Access Token saved.")
        }
        let activeServers = servers.filter { server in
            if server.isStdio {
                if !server.hasEndpoint {
                    return false
                }
                return true
            }
            if server.isDeepWiki && deepWikiRepo == nil { return false }
            if server.isGitHub {
                let trimmedToken = MCPStore.token(for: server)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !trimmedToken.isEmpty else { return false }
                return deepWikiRepo != nil || gitHubSearchQuery(from: queryPrompt, repo: nil) != nil
            }
            return true
        }
        guard !activeServers.isEmpty else { return "" }
        if isMentionRun {
            await onOutput?("MCP: using mentioned server\(activeServers.count == 1 ? "" : "s"): \(activeServers.map(\.name).joined(separator: ", ")).")
        } else {
            await onOutput?("MCP: using \(activeServers.count) enabled server\(activeServers.count == 1 ? "" : "s"): \(activeServers.map(\.name).joined(separator: ", ")).")
        }
        var sections: [String] = []
        var totalChars = 0
        let maxTotal = 9_000
        for server in activeServers {
            if totalChars >= maxTotal { break }
            let token = MCPStore.token(for: server)
            do {
                let text: String
                if server.isStdio {
                    let client = try MCPStdioClient(server: server)
                    defer { client.close() }
                    await onOutput?("MCP: \(server.name) starting local stdio process on demand — \(server.command) \(server.arguments.joined(separator: " "))")
                    let tools = try await client.connect()
                    if tools.isEmpty {
                        await onOutput?("MCP: \(server.name) local stdio server connected but reported no tools.")
                        continue
                    }
                    let toolNames = tools.map(\.name).joined(separator: ", ")
                    await onOutput?("MCP: \(server.name) connected (local stdio) — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(toolNames).")
                    let result = try await serverContext(client: client, server: server, tools: tools, prompt: queryPrompt, requestName: requestName, onOutput: onOutput)
                    client.close()
                    await onOutput?("MCP: \(server.name) local stdio process stopped.")
                    text = result
                } else {
                    let client = try MCPHTTPClient(server: server, token: token, session: session)
                    let tools = try await client.connect()
                    if tools.isEmpty {
                        await onOutput?("MCP: \(server.name) connected but reported no tools.")
                        continue
                    }
                    let toolNames = tools.map(\.name).joined(separator: ", ")
                    await onOutput?("MCP: \(server.name) connected — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(toolNames).")
                    text = try await serverContext(client: client, server: server, tools: tools, prompt: queryPrompt, requestName: requestName, onOutput: onOutput)
                }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    await onOutput?("MCP: \(server.name) returned no usable context.")
                    continue
                }
                let remaining = max(0, maxTotal - totalChars)
                let clipped = String(trimmed.prefix(remaining))
                sections.append("### \(server.name)\n\(clipped)")
                totalChars += clipped.count
                await onOutput?("MCP: \(server.name) returned \(clipped.count) characters of context.")
            } catch {
                await onOutput?("MCP: \(server.name) unavailable — \(error.localizedDescription). Continuing without it.")
            }
        }
        return sections.joined(separator: "\n\n")
    }

    private static func serverContext(
        client: any MCPToolCalling,
        server: MCPServerConfig,
        tools: [MCPToolInfo],
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        if server.isContext7 {
            return try await context7Docs(client: client, tools: tools, prompt: prompt, requestName: requestName, onOutput: onOutput)
        }
        if server.isDeepWiki {
            return try await deepWikiContext(client: client, tools: tools, prompt: prompt, requestName: requestName, onOutput: onOutput)
        }
        if server.isGitHub {
            return try await gitHubContext(client: client, tools: tools, prompt: prompt, requestName: requestName, onOutput: onOutput)
        }
        if server.isStdio {
            return try await stdioContext(client: client, server: server, tools: tools, prompt: prompt, requestName: requestName, onOutput: onOutput)
        }
        return try await genericContext(client: client, tools: tools, prompt: prompt, serverName: server.name, onOutput: onOutput)
    }

    // MARK: Local stdio smart tool selection

    private static let stdioMutatingMarkers: [String] = [
        "write", "edit", "create", "delete", "remove", "move", "rename", "commit", "reset",
        "checkout", "push", "merge", "rebase", "init", "clone", "install", "update", "upload",
        "drop", "build", "test", "launch", "kill", "apply", "replace", "patch", "entitlement",
        "infoplist", "synthesize", "installandrun",
    ]
    private static let stdioMutatingWords: Set<String> = [
        "add", "set", "run", "stop", "execute", "exec", "put", "start", "open", "close",
        "select", "refresh", "delete", "remove", "move", "rename", "mv", "rm", "cp", "mkdir",
        "make", "new", "switch", "invoke", "touch", "save", "render",
    ]
    private static let stdioPreferredMarkers: [String] = [
        "documentation", "docs", "doc", "symbol", "search", "grep", "glob", "lookup",
        "list", "read", "get", "show", "log", "diff", "status", "tree", "find", "project",
        "issue", "navigator", "context", "fetch",
    ]

    private static func isAppleXcodeBridge(_ server: MCPServerConfig, tools: [MCPToolInfo]) -> Bool {
        let command = server.command.lowercased()
        let args = server.arguments.map { $0.lowercased() }
        let name = server.name.lowercased()
        if (command.hasSuffix("xcrun") || command.contains("mcpbridge")) && args.contains(where: { $0.contains("mcpbridge") }) { return true }
        if name.contains("xcode") || name.contains("mcpbridge") { return true }
        let xcodeToolCount = tools.filter { $0.name.lowercased().contains("xcode") }.count
        return !tools.isEmpty && xcodeToolCount >= max(1, tools.count / 2)
    }

    private static func wordTokens(_ value: String) -> [String] {
        var spaced = value
        for (pattern, replacement) in [("([a-z0-9])([A-Z])", "$1 $2"), ("[_./-]", " ")] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                spaced = regex.stringByReplacingMatches(in: spaced, range: NSRange(spaced.startIndex..., in: spaced), withTemplate: replacement)
            }
        }
        return spaced.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static func isReadOnlyTool(_ tool: MCPToolInfo) -> Bool {
        let lower = tool.name.lowercased()
        if stdioMutatingMarkers.contains(where: { lower.contains($0) }) { return false }
        let words = Set(wordTokens(tool.name))
        if words.contains(where: { stdioMutatingWords.contains($0) }) { return false }
        return true
    }

    private static func mcpSearchKeywords(from prompt: String) -> [String] {
        let words = prompt.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        var seen = Set<String>()
        var result: [String] = []
        for word in words where word.count >= 3 && !gitHubStopWords.contains(word) {
            if seen.insert(word).inserted { result.append(word) }
            if result.count >= 8 { break }
        }
        return result
    }

    private static func configuredDirectory(for server: MCPServerConfig) -> String? {
        let args = server.arguments
        if let idx = args.firstIndex(of: "--repository"), idx + 1 < args.count {
            let value = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { return (value as NSString).expandingTildeInPath }
        }
        for arg in args.reversed() {
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
                return (trimmed as NSString).expandingTildeInPath
            }
        }
        return nil
    }

    private static func stdioToolScore(_ tool: MCPToolInfo, query: String, server: MCPServerConfig, isXcode: Bool) -> Int {
        let name = tool.name.lowercased()
        let description = tool.description.lowercased()
        let words = Set(wordTokens(tool.name))
        let queryWords = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 }
        var score = 0
        if isXcode {
            if name.contains("doc") || description.contains("documentation") { score += 120 }
            if name.contains("symbol") || description.contains("symbol") { score += 100 }
            if name.contains("search") || description.contains("search") { score += 90 }
            if name.contains("grep") || name.contains("glob") || description.contains("grep") { score += 75 }
            if name.contains("project") { score += 65 }
            if words.contains("read") || name.contains("read") { score += 55 }
            if name.contains("issue") || name.contains("navigator") { score += 45 }
            if name.contains("list") { score += 30 }
        } else if name.contains("git_") {
            if words.contains("log") || words.contains("status") || words.contains("diff") || words.contains("show") { score += 110 }
            if words.contains("branch") { score += 60 }
            if words.contains("search") { score += 90 }
        } else if server.arguments.contains(where: { $0.lowercased().contains("server-filesystem") }) || server.name.lowercased().contains("filesystem") {
            if name.contains("directory_tree") { score += 130 }
            if name.contains("list_directory") { score += 120 }
            if name.contains("search") { score += 95 }
            if name.contains("read") { score += 60 }
            if name.contains("file_info") { score += 50 }
            if name.contains("allowed_directories") { score += 35 }
        } else {
            if name.contains("search") || description.contains("search") { score += 100 }
            if name.contains("docs") || name.contains("documentation") { score += 95 }
            if name.contains("query") { score += 85 }
            if name.contains("list") { score += 80 }
            if name.contains("tree") { score += 70 }
            if name.contains("read") { score += 60 }
            if name.contains("context") || name.contains("fetch") || name.contains("lookup") { score += 55 }
        }
        for marker in stdioPreferredMarkers where name.contains(marker) || description.contains(marker) {
            score += 8
        }
        for word in queryWords where name.contains(word) || description.contains(word) { score += 12 }
        let hasPromptInput = tool.properties.keys.contains { key in
            ["query", "q", "search", "search_query", "term", "text", "prompt", "pattern", "glob", "keywords"].contains(key.lowercased())
        }
        if hasPromptInput { score += 25 }
        return score
    }

    private static func stdioArguments(for tool: MCPToolInfo, query: String, keywords: [String], configuredDirectory: String?) -> [String: Any] {
        let properties = tool.properties
        if properties.isEmpty { return [:] }
        let phrase = keywords.isEmpty ? String(query.prefix(500)) : keywords.joined(separator: " ")
        let compactKeywords = keywords.isEmpty ? phrase : keywords.joined(separator: "|")
        func value(for key: String) -> Any? {
            let lower = key.lowercased()
            switch lower {
            case "query", "q", "search", "search_query", "searchquery", "term", "text", "keywords", "prompt", "question", "input", "message", "description":
                return String(phrase.prefix(500))
            case "pattern", "glob", "include", "filter":
                if let first = keywords.first { return "*\(first)*" }
                return "*"
            case "regex":
                return compactKeywords
            case "path", "paths", "file", "files", "file_path", "filepath", "filename", "directory", "directories", "dir", "root", "folder", "workspace", "repo", "repository", "repo_path", "repository_path", "project_path", "projectpath":
                return configuredDirectory ?? "."
            case "libraryname", "library_name", "name", "topic", "subject", "symbol", "symbol_name":
                return keywords.first ?? String(phrase.prefix(120))
            case "recursive":
                return true
            case "include_hidden", "hidden":
                return false
            case "limit", "max_results", "maxresults", "per_page", "perpage", "count", "head", "tail", "max_count", "maxcount":
                return 20
            case "offset":
                return 0
            case "minimal_output", "minimal":
                return true
            default:
                return nil
            }
        }
        var args: [String: Any] = [:]
        for key in properties.keys {
            if let v = value(for: key) { args[key] = v }
        }
        for key in tool.requiredKeys where args[key] == nil {
            if let v = value(for: key) {
                args[key] = v
            } else if let type = (properties[key] as? [String: Any])?["type"] as? String {
                switch type {
                case "string": args[key] = configuredDirectory ?? phrase
                case "boolean": args[key] = false
                case "array": args[key] = [String]()
                case "number", "integer": args[key] = 0
                case "object": args[key] = [String: Any]()
                default: args[key] = ""
                }
            }
        }
        return args
    }

    private static func stdioContext(
        client: any MCPToolCalling,
        server: MCPServerConfig,
        tools: [MCPToolInfo],
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let keywords = mcpSearchKeywords(from: prompt)
        let isXcode = isAppleXcodeBridge(server, tools: tools)
        let directory = configuredDirectory(for: server)
        let query = "For an iOS SwiftUI app named \(requestName): \(String(prompt.prefix(800)))"
        let readOnlyTools = tools.filter { isReadOnlyTool($0) }
        let ranked = readOnlyTools
            .map { (tool: $0, score: stdioToolScore($0, query: query, server: server, isXcode: isXcode)) }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.tool.name.localizedStandardCompare(rhs.tool.name) == .orderedAscending
            }
            .map(\.tool)
        guard !ranked.isEmpty else {
            await onOutput?("MCP: \(server.name) local stdio server exposed no read-only search/docs/list/read tool.")
            return ""
        }
        let chosen: [MCPToolInfo]
        if isXcode {
            // Prefer documentation, symbol, project search and read tools; only
            // fall back to another read-only tool when no search/doc tool exists.
            let specific = ranked.filter { tool in
                let lower = tool.name.lowercased()
                return lower.contains("doc") || lower.contains("symbol") || lower.contains("search") || lower.contains("grep") || lower.contains("glob") || lower.contains("project") || lower.contains("read") || lower.contains("issue") || lower.contains("navigator")
            }
            chosen = Array((specific.isEmpty ? ranked : specific).prefix(3))
        } else if server.command.lowercased() == "uvx" || server.name.lowercased().contains("git") {
            let preferred = ranked.filter { tool in
                let lower = tool.name.lowercased()
                return lower.contains("search") || lower.contains("log") || lower.contains("diff") || lower.contains("status") || lower.contains("show") || lower.contains("branch") || lower.contains("ls") || lower.contains("list") || lower.contains("read")
            }
            chosen = Array((preferred.isEmpty ? ranked : preferred).prefix(3))
        } else {
            chosen = Array(ranked.prefix(3))
        }
        for tool in chosen {
            let args = stdioArguments(for: tool, query: prompt.isEmpty ? query : prompt, keywords: keywords, configuredDirectory: directory)
            if tool.requiredKeys.contains(where: { args[$0] == nil }) { continue }
            do {
                let answer = try await client.callTool(tool.name, arguments: args)
                let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }
                await onOutput?("MCP: \(server.name) called \(tool.name) — \(min(cleaned.count, 3_500)) characters.")
                return "Tool \(tool.name):\n" + String(cleaned.prefix(3_500))
            } catch {
                await onOutput?("MCP: \(server.name) tool \(tool.name) failed — \(error.localizedDescription); trying next tool.")
            }
        }
        await onOutput?("MCP: \(server.name) local stdio tools returned no usable context.")
        return ""
    }

    private static func context7Docs(
        client: any MCPToolCalling,
        tools: [MCPToolInfo],
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let lower = prompt.lowercased()
        let libraryName = appleLibraries.first(where: { candidate in candidate.keywords.contains(where: { lower.contains($0) }) })?.name ?? "SwiftUI"
        let taskQuery = "\(requestName) iOS SwiftUI app. \(prompt)"
        let resolveTool = tools.first(where: { tool in
            let name = tool.name.lowercased()
            return name.contains("resolve") && (name.contains("library") || name.contains("id"))
        })
        let docsTool = tools.first(where: { tool in
            let name = tool.name.lowercased()
            return name.contains("docs") || name.contains("doc") || name.contains("query-docs") || name.contains("get-library")
        }) ?? tools.first(where: { $0.name.lowercased().contains("query") })

        var libraryID = explicitLibraryID(in: prompt) ?? knownLibraryID(for: libraryName)
        if let resolveTool {
            do {
                let args = resolveArguments(for: resolveTool, libraryName: libraryName, query: taskQuery)
                let resolution = try await client.callTool(resolveTool.name, arguments: args)
                if let resolved = extractLibraryID(from: resolution) {
                    libraryID = resolved
                }
                await onOutput?("MCP: Context7 resolved \(libraryName) → \(libraryID).")
            } catch {
                await onOutput?("MCP: Context7 could not resolve \(libraryName) (\(error.localizedDescription)); trying \(libraryID) directly.")
            }
        }
        guard let docsTool else {
            return "Context7 tools did not include a docs/query tool. Library: \(libraryID)."
        }
        let docsArgs = docsArguments(for: docsTool, libraryID: libraryID, query: taskQuery, libraryName: libraryName)
        let docs = try await client.callTool(docsTool.name, arguments: docsArgs)
        let cleaned = docs.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "Context7 returned no documentation for \(libraryID)." }
        await onOutput?("MCP: Context7 documentation ready for \(libraryID) (\(min(cleaned.count, 4_500)) characters).")
        return String(cleaned.prefix(4_500))
    }

    /// DeepWiki answers questions about GitHub repositories. It needs an
    /// owner/repo mention (or github.com URL) in the prompt; otherwise it is
    /// skipped without blocking other servers or generation.
    private static func deepWikiContext(
        client: any MCPToolCalling,
        tools: [MCPToolInfo],
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        guard let repo = detectGitHubRepo(in: prompt) else {
            return ""
        }
        await onOutput?("MCP: DeepWiki asking about \(repo).")
        let question = "For an iOS SwiftUI app named \(requestName): \(String(prompt.prefix(600)))"
        let askTool = tools.first(where: { $0.name == "ask_wiki_question" || $0.name == "ask_question" }) ?? tools.first(where: { tool in
            let keys = Set(tool.properties.keys.map { $0.lowercased() })
            let hasQuestion = keys.contains("question") || keys.contains("query") || keys.contains("prompt")
            let hasRepo = keys.contains("reponame") || keys.contains("repo_name") || keys.contains("repo") || keys.contains("repository")
            return hasQuestion && hasRepo
        })
        if let askTool {
            var args: [String: Any] = [:]
            for key in askTool.properties.keys {
                switch key.lowercased() {
                case "reponame", "repo_name", "repo", "repository":
                    args[key] = repo
                case "question", "query", "prompt", "q":
                    args[key] = question
                default:
                    if askTool.requiredKeys.contains(key) { args[key] = question }
                }
            }
            if args.isEmpty { args = ["repoName": repo, "question": question] }
            let answer = try await client.callTool(askTool.name, arguments: args)
            let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return "DeepWiki returned no answer for \(repo)." }
            await onOutput?("MCP: DeepWiki answer ready for \(repo) (\(min(cleaned.count, 4_500)) characters).")
            return String(cleaned.prefix(4_500))
        }
        let readTool = tools.first(where: { ["read_wiki_contents", "read_wiki_structure"].contains($0.name) })
        if let readTool {
            var args: [String: Any] = ["repoName": repo]
            for key in readTool.properties.keys {
                if ["reponame", "repo_name", "repo", "repository"].contains(key.lowercased()) { args[key] = repo }
            }
            let text = try await client.callTool(readTool.name, arguments: args).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "DeepWiki returned no wiki content for \(repo)." }
            await onOutput?("MCP: DeepWiki wiki content ready for \(repo) (\(min(text.count, 4_000)) characters).")
            return String(text.prefix(4_000))
        }
        await onOutput?("MCP: DeepWiki reported no question or wiki tool.")
        return ""
    }

    /// GitHub's remote MCP server can search code/repositories or read file
    /// contents. Use the tools actually returned by tools/list: search_code
    /// (with a repo:owner/repo qualifier when known), search_repositories, or
    /// get_file_contents when a repository is referenced.
    private static func gitHubContext(
        client: any MCPToolCalling,
        tools: [MCPToolInfo],
        prompt: String,
        requestName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let repo = detectGitHubRepo(in: prompt)
        let query = gitHubSearchQuery(from: prompt, repo: repo)
        guard repo != nil || query != nil else { return "" }
        let parts = repo?.split(separator: "/").map(String.init) ?? []
        let owner = parts.count >= 2 ? parts[0] : nil
        let repoName = parts.count >= 2 ? parts[1] : nil
        let lowerToolNames = tools.map { ($0, $0.name.lowercased()) }
        let searchCode = lowerToolNames.first(where: { $0.1 == "search_code" || ($0.1.contains("search") && $0.1.contains("code")) })?.0
        let searchRepositories = lowerToolNames.first(where: { $0.1 == "search_repositories" || ($0.1.contains("search") && $0.1.contains("repo")) })?.0
        let getFileContents = lowerToolNames.first(where: { $0.1 == "get_file_contents" || ($0.1.contains("contents") && ($0.1.contains("file") || $0.1.contains("repo"))) })?.0

        var codeQuery = query ?? ""
        if let repo {
            if codeQuery.isEmpty {
                codeQuery = "repo:\(repo)"
            } else if !codeQuery.contains("repo:\(repo)") {
                codeQuery = "repo:\(repo) \(codeQuery)"
            }
        }
        let repoQuery = repo ?? query ?? ""
        let filePath = gitHubPath(in: prompt) ?? "README.md"

        var candidates: [(tool: MCPToolInfo, query: String?, path: String?, label: String)] = []
        if let searchCode { candidates.append((searchCode, codeQuery.isEmpty ? nil : codeQuery, nil, "code search")) }
        if let searchRepositories { candidates.append((searchRepositories, repoQuery.isEmpty ? nil : repoQuery, nil, "repository search")) }
        if let getFileContents, repo != nil { candidates.append((getFileContents, nil, filePath, "file contents")) }
        guard !candidates.isEmpty else {
            await onOutput?("MCP: GitHub reported no search_code, search_repositories or get_file_contents tool.")
            return ""
        }
        for candidate in candidates {
            let args = gitHubArguments(for: candidate.tool, owner: owner, repo: repoName, query: candidate.query ?? repoQuery, path: candidate.path)
            do {
                let answer = try await client.callTool(candidate.tool.name, arguments: args)
                let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }
                await onOutput?("MCP: GitHub \(candidate.label) ready via \(candidate.tool.name)\(repo.map { " for \($0)" } ?? "") (\(min(cleaned.count, 4_500)) characters).")
                return String(cleaned.prefix(4_500))
            } catch {
                await onOutput?("MCP: GitHub \(candidate.tool.name) failed — \(error.localizedDescription); trying next tool.")
            }
        }
        await onOutput?("MCP: GitHub returned no usable context.")
        return ""
    }

    private static let gitHubStopWords: Set<String> = [
        "the", "and", "for", "with", "using", "use", "add", "app", "apps", "ios", "swiftui", "swift",
        "build", "make", "create", "project", "screen", "view", "feature", "implement", "support",
        "please", "keep", "existing", "change", "changes", "new", "my", "in", "on", "of", "to",
        "this", "that", "it", "look", "at", "from", "by", "into", "about", "based", "like",
        "simple", "small", "code", "github", "repo", "repository", "source", "files", "file",
        "want", "need", "let", "can", "should", "be", "is", "are", "as", "if", "an", "a", "or", "mcp",
        "there", "some", "any", "all", "each", "when", "where", "which", "who", "how", "what", "why",
        "will", "would", "could", "also", "more", "most", "very", "just", "then", "than", "only",
        "other", "over", "under", "after", "before", "between", "both", "but", "not", "no", "yes",
        "via", "per", "up", "down", "out", "off", "again", "further", "once", "here", "has", "have",
        "had", "do", "does", "did", "been", "being", "was", "were", "its", "their", "them", "they",
        "our", "your", "you", "we", "he", "she", "his", "her", "help", "helps", "easily", "powerful",
        "beautiful", "modern", "awesome", "clean", "easy", "nice", "great", "good", "cool", "complete",
        "fully", "working", "functional", "design", "interface", "ui", "ux", "user", "users",
    ]

    private static func gitHubSearchQuery(from prompt: String, repo: String?) -> String? {
        var text = prompt
        if let regex = try? NSRegularExpression(pattern: #"(?i)https?://[^\s]+"#) {
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        let words = text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
        var seen = Set<String>()
        var keywords: [String] = []
        for word in words where word.count >= 3 && !gitHubStopWords.contains(word) {
            if seen.insert(word).inserted { keywords.append(word) }
            if keywords.count >= 8 { break }
        }
        let terms = keywords.joined(separator: " ")
        if let repo, !repo.isEmpty {
            // Mode A: scoped to the referenced repository.
            return terms.isEmpty ? "repo:\(repo)" : "repo:\(repo) \(terms)"
        }
        // Mode B: global public Swift/iOS code/repository search.
        guard !terms.isEmpty else { return nil }
        return "\(terms) language:swift"
    }

    private static func gitHubPath(in text: String) -> String? {
        let pattern = #"(?i)github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/(?:blob|raw)/[^/\s]+/([^\s?#\)\]\"']+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let path = String(text[range])
        return path.isEmpty ? nil : path
    }

    private static func gitHubArguments(for tool: MCPToolInfo, owner: String?, repo: String?, query: String?, path: String?) -> [String: Any] {
        let properties = tool.properties
        func value(for key: String) -> Any? {
            switch key.lowercased() {
            case "query", "q", "search", "search_query", "searchquery", "term", "text", "keywords", "prompt":
                return query ?? owner
            case "owner", "org", "organization", "repo_owner", "repository_owner", "username", "user":
                return owner
            case "repo", "repository", "repo_name", "repository_name", "reponame":
                return repo
            case "path", "file", "file_path", "filepath", "filename":
                return path ?? "README.md"
            case "minimal_output", "minimaloutput", "minimal":
                return true
            case "perpage", "per_page", "limit", "max_results", "maxresults":
                return 5
            default:
                return nil
            }
        }
        var args: [String: Any] = [:]
        for key in properties.keys {
            if let value = value(for: key) { args[key] = value }
        }
        for key in tool.requiredKeys where args[key] == nil {
            if let value = value(for: key) {
                args[key] = value
            } else if let type = (properties[key] as? [String: Any])?["type"] as? String {
                switch type {
                case "string": args[key] = query ?? repo ?? owner ?? path ?? ""
                case "boolean": args[key] = false
                case "array": args[key] = [String]()
                default: args[key] = 0
                }
            }
        }
        if args.isEmpty { args["query"] = query ?? repo ?? "" }
        return args
    }

    private static func detectGitHubRepo(in text: String) -> String? {
        if let regex = try? NSRegularExpression(pattern: #"(?i)github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)"#),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           match.numberOfRanges >= 3,
           let ownerRange = Range(match.range(at: 1), in: text),
           let repoRange = Range(match.range(at: 2), in: text) {
            let owner = String(text[ownerRange])
            let repo = cleanupRepoName(String(text[repoRange]))
            if isValidRepoPart(owner) && isValidRepoPart(repo) { return "\(owner)/\(repo)" }
        }
        for raw in text.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()[]{}\"'`"))
            var parts = cleaned.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if parts.first == "" { parts.removeFirst() }
            guard parts.count == 2 else { continue }
            let owner = parts[0]
            let repo = cleanupRepoName(parts[1])
            guard isValidRepoPart(owner), isValidRepoPart(repo) else { continue }
            return "\(owner)/\(repo)"
        }
        return nil
    }

    private static func cleanupRepoName(_ value: String) -> String {
        value.hasSuffix(".git") ? String(value.dropLast(4)) : value
    }

    private static func isValidRepoPart(_ value: String) -> Bool {
        guard !value.isEmpty, !value.hasPrefix("."), !value.hasPrefix("@") else { return false }
        return value.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
    }

    private static func genericContext(
        client: any MCPToolCalling,
        tools: [MCPToolInfo],
        prompt: String,
        serverName: String,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        let preferred = ["search", "query", "docs", "documentation", "context", "fetch", "lookup", "get"]
        let ordered = tools.sorted { lhs, rhs in
            let l = preferred.firstIndex(where: { lhs.name.lowercased().contains($0) }) ?? Int.max
            let r = preferred.firstIndex(where: { rhs.name.lowercased().contains($0) }) ?? Int.max
            return l < r
        }
        for tool in ordered {
            let properties = tool.properties
            guard !properties.isEmpty else { continue }
            var args: [String: Any] = [:]
            var coveredRequired = true
            for key in properties.keys {
                let lower = key.lowercased()
                if ["query", "q", "prompt", "search", "term", "text", "input", "message"].contains(lower) {
                    args[key] = String(prompt.prefix(500))
                } else if ["libraryname", "library_name", "name", "topic", "subject"].contains(lower) {
                    args[key] = "SwiftUI"
                } else if tool.requiredKeys.contains(key) {
                    coveredRequired = false
                }
            }
            for key in tool.requiredKeys where args[key] == nil {
                let lower = key.lowercased()
                if ["query", "q", "prompt", "search", "text", "input"].contains(lower) {
                    args[key] = String(prompt.prefix(500))
                } else if ["libraryname", "library_name", "name", "topic"].contains(lower) {
                    args[key] = "SwiftUI"
                } else {
                    coveredRequired = false
                }
            }
            guard coveredRequired, !args.isEmpty else { continue }
            let result = try await client.callTool(tool.name, arguments: args)
            let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            await onOutput?("MCP: \(serverName) called \(tool.name) — \(min(cleaned.count, 3_000)) characters.")
            return "Tool \(tool.name):\n" + String(cleaned.prefix(3_000))
        }
        await onOutput?("MCP: \(serverName) has no tool that accepts a prompt automatically; it was initialized but not queried.")
        return ""
    }

    private static func resolveArguments(for tool: MCPToolInfo, libraryName: String, query: String) -> [String: Any] {
        let properties = tool.properties
        var args: [String: Any] = [:]
        if properties.isEmpty { return ["libraryName": libraryName, "query": query] }
        for key in properties.keys {
            switch key.lowercased() {
            case "query", "q", "question", "prompt":
                args[key] = query
            case "libraryname", "library_name", "name", "package", "library":
                args[key] = libraryName
            default:
                if tool.requiredKeys.contains(key), let type = (properties[key] as? [String: Any])?["type"] as? String {
                    args[key] = type == "string" ? query : (type == "boolean" ? false : 0)
                }
            }
        }
        if args["libraryName"] == nil {
            if properties.keys.contains(where: { $0.lowercased() == "libraryname" || $0.lowercased() == "library_name" || $0.lowercased() == "name" }) { args["libraryName"] = libraryName }
        }
        if args["query"] == nil {
            if properties.keys.contains(where: { $0.lowercased() == "query" }) { args["query"] = query }
        }
        return args
    }

    private static func docsArguments(for tool: MCPToolInfo, libraryID: String, query: String, libraryName: String) -> [String: Any] {
        let properties = tool.properties
        var args: [String: Any] = [:]
        if properties.isEmpty {
            return ["libraryId": libraryID, "query": query, "language": "swift"]
        }
        for key in properties.keys {
            switch key.lowercased() {
            case "libraryid", "library_id", "context7compatiblelibraryid", "library", "id":
                args[key] = libraryID
            case "query", "q", "prompt", "topic", "question":
                args[key] = query
            case "language":
                args[key] = "swift"
            case "tokens", "token":
                args[key] = 3000
            case "type":
                args[key] = "txt"
            default:
                if tool.requiredKeys.contains(key), let type = (properties[key] as? [String: Any])?["type"] as? String {
                    args[key] = type == "string" ? query : (type == "boolean" ? false : 0)
                }
            }
        }
        if args.isEmpty {
            args = ["libraryId": libraryID, "query": query]
        }
        return args
    }

    private static func explicitLibraryID(in prompt: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+"#),
              let match = regex.firstMatch(in: prompt, range: NSRange(prompt.startIndex..., in: prompt)),
              let range = Range(match.range, in: prompt) else { return nil }
        let candidate = String(prompt[range])
        return candidate.count > 3 ? candidate : nil
    }

    private static func extractLibraryID(from text: String) -> String? {
        let patterns = [
            #"(?i)Context7-compatible library ID[:\s]+(/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)"#,
            #"(?i)library ID[:\s]+(/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)"#,
            #"(/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: text) else { continue }
            let candidate = String(text[range])
            if candidate.count > 3 { return candidate }
        }
        return nil
    }

    private static func knownLibraryID(for name: String) -> String {
        switch name {
        case "SwiftUI": return "/websites/developer_apple_swiftui"
        case "SwiftData": return "/websites/developer_apple_swiftdata"
        case "Swift Charts": return "/websites/developer_apple_swiftui"
        case "MapKit": return "/websites/developer_apple_mapkit"
        case "Observation": return "/websites/developer_apple_swiftui"
        default:
            return "/websites/developer_apple_swiftui"
        }
    }
}
