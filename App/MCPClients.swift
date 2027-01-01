import Foundation

// Moved from MCPServers.swift — unchanged type, split for maintainability.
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
                Task.detached(priority: .userInitiated) { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); timer.perform() }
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
