import Foundation

// Moved from MCPServers.swift — unchanged type, split for maintainability.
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
