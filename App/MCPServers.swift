import Foundation

// MARK: - Configuration store

struct MCPServerConfig: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var url: String
    var enabled: Bool
    var builtIn: Bool

    var isContext7: Bool { id == MCPStore.context7ID }
    var isDeepWiki: Bool { id == MCPStore.deepWikiID }
    var isGitHub: Bool { id == MCPStore.gitHubID }
    var tokenAccount: String { "mcp.\(id)" }
}

/// MCP servers configured by the user. Only remote Streamable HTTP endpoints
/// are needed for the built-in Context7, DeepWiki and GitHub servers and
/// typical docs/tool servers. Non-secret settings live in the SQLite settings
/// database as JSON Data; each server's API token lives in the protected
/// AITokenStore under `mcp.<id>` (for example `mcp.github`).
enum MCPStore {
    static let storageKey = "ai.mcpServers.v1"
    static let useKey = "ai.useMCPServers.v1"
    static let context7ID = "context7"
    static let context7URL = "https://mcp.context7.com/mcp"
    static let deepWikiID = "deepwiki"
    static let deepWikiURL = "https://mcp.deepwiki.com/mcp"
    static let gitHubID = "github"
    static let gitHubURL = "https://api.githubcopilot.com/mcp/"
    /// One-time seeding marker so existing installations receive the built-in
    /// GitHub preset without touching existing Context7, DeepWiki or custom
    /// server rows (and without touching any tokens).
    static let seededGitHubKey = "ai.mcpServers.seededGitHub.v1"

    static var gitHubDefault: MCPServerConfig {
        MCPServerConfig(id: gitHubID, name: "GitHub", url: gitHubURL, enabled: false, builtIn: true)
    }

    static var defaultServers: [MCPServerConfig] {
        [
            MCPServerConfig(id: context7ID, name: "Context7", url: context7URL, enabled: false, builtIn: true),
            MCPServerConfig(id: deepWikiID, name: "DeepWiki", url: deepWikiURL, enabled: false, builtIn: true),
            gitHubDefault,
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
        var servers = storedServers()
        if migrateLegacyGitHubURLIfNeeded(&servers) {
            save(servers)
        }
        // Keep Context7 and DeepWiki in their canonical order even for older
        // saved lists that predate DeepWiki; user-enabled state is preserved.
        // GitHub is seeded once via seededGitHubKey and is intentionally not
        // force-reinserted here (the marker remembers it was seeded).
        for (index, builtIn) in defaultServers.enumerated() where builtIn.id != gitHubID && !servers.contains(where: { $0.id == builtIn.id }) {
            servers.insert(builtIn, at: min(index, servers.count))
        }
        return servers
    }

    /// Previous builds seeded the GitHub preset with a bare host
    /// (https://githubcopilot.com) that does not serve GitHub's MCP TLS
    /// endpoint. Normalize that built-in row to the real remote MCP URL while
    /// preserving its enabled state and all other rows.
    private static func migrateLegacyGitHubURLIfNeeded(_ servers: inout [MCPServerConfig]) -> Bool {
        guard let index = servers.firstIndex(where: { $0.id == gitHubID && $0.builtIn }) else { return false }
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

    /// Raw stored list without seeding or canonical inserts.
    private static func storedServers() -> [MCPServerConfig] {
        if let data = SettingsDatabase.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([MCPServerConfig].self, from: data) {
            return decoded
        }
        return defaultServers
    }

    /// Prepends the built-in GitHub MCP preset once on upgrades. Existing
    /// server rows keep their order, enabled state and custom fields; tokens
    /// live in the separate tokens table and are never touched here.
    static func seedGitHubIfNeeded() {
        guard !SettingsDatabase.bool(forKey: seededGitHubKey, default: false) else { return }
        var servers = storedServers()
        if !servers.contains(where: { $0.id == gitHubID }) {
            // Insert after the last existing built-in so Context7, DeepWiki,
            // GitHub stay together before custom servers.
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
        load().filter { $0.enabled && !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Mention tokens such as `@mcp:context7` or `/mcp:docs-server` in a prompt.
    /// Tokens are matched case-insensitively against the server id or a slug of
    /// the server name.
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

    /// Removes valid `@mcp:<id>` / `/mcp:<id>` mention tokens from the prompt.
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

    /// Resolves mentions from a prompt to configured servers (including disabled
    /// servers: an explicit mention selects a server for this run even if its
    /// toggle is off). Returns unknown mention ids and the prompt without them.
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
        AITokenStore.read(account: server.tokenAccount)
    }

    /// Masked token label showing only the last four characters, never the raw key.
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

    static func makeCustomServer(name: String, url: String) -> MCPServerConfig? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let parsed = URL(string: trimmedURL),
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parsed.host, !host.isEmpty else { return nil }
        let slug = trimmedName.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let base = String(slug).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = UUID().uuidString.prefix(6).lowercased()
        let id = "custom-" + (base.isEmpty ? "server" : base) + "-" + suffix
        return MCPServerConfig(id: id, name: trimmedName, url: trimmedURL, enabled: true, builtIn: false)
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

/// Minimal JSON-RPC 2.0 MCP client over Streamable HTTP (JSON or SSE replies).
final class MCPHTTPClient {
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

// MARK: - Automatic context retrieval for the coding agent

enum MCPDiagnostics {
    /// Connects to a server, initializes MCP, lists its tools and returns a
    /// human-readable status. Used by the MCP Servers settings Test button.
    static func test(server: MCPServerConfig, token: String?, session: URLSession? = nil) async throws -> String {
        if server.isGitHub {
            let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                throw MCPClientError("GitHub Personal Access Token is required for GitHub MCP. Create a token at github.com/settings/tokens, save it under GitHub Personal Access Token in Settings → MCP, then press Test.")
            }
        }
        let client = try MCPHTTPClient(server: server, token: token, session: session)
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
        session: URLSession? = nil
    ) async -> String {
        // Explicit @mcp:<server-id> mentions select servers for this run (even
        // if disabled); otherwise use enabled servers when the master switch is on.
        let mentioned = MCPStore.mentionedServers(in: prompt)
        // Always use the mention-stripped prompt so a bare @mcp:github never
        // counts as search context for GitHub/DeepWiki.
        let queryPrompt = mentioned.strippedPrompt
        let isMentionRun = !mentioned.servers.isEmpty || !mentioned.unknown.isEmpty
        let servers: [MCPServerConfig]
        if isMentionRun {
            let usable = mentioned.servers.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            for unknownID in mentioned.unknown {
                await onOutput?("MCP: unknown server mention @mcp:\(unknownID) — skipped.")
            }
            if usable.isEmpty {
                if !mentioned.unknown.isEmpty { return "" }
            }
            servers = usable
        } else {
            guard MCPStore.useDuringGeneration else { return "" }
            servers = MCPStore.enabledServers()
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
                let client = try MCPHTTPClient(server: server, token: token, session: session)
                let tools = try await client.connect()
                if tools.isEmpty {
                    await onOutput?("MCP: \(server.name) connected but reported no tools.")
                    continue
                }
                let toolNames = tools.map(\.name).joined(separator: ", ")
                await onOutput?("MCP: \(server.name) connected — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(toolNames).")
                let text: String
                if server.isContext7 {
                    text = try await context7Docs(client: client, tools: tools, prompt: queryPrompt, requestName: requestName, onOutput: onOutput)
                } else if server.isDeepWiki {
                    text = try await deepWikiContext(client: client, tools: tools, prompt: queryPrompt, requestName: requestName, onOutput: onOutput)
                } else if server.isGitHub {
                    text = try await gitHubContext(client: client, tools: tools, prompt: queryPrompt, requestName: requestName, onOutput: onOutput)
                } else {
                    text = try await genericContext(client: client, tools: tools, prompt: queryPrompt, serverName: server.name, onOutput: onOutput)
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

    private static func context7Docs(
        client: MCPHTTPClient,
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
        client: MCPHTTPClient,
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
        client: MCPHTTPClient,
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
        client: MCPHTTPClient,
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
