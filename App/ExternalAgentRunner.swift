import Foundation

private final class ExternalAgentOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutText = ""
    private var stderrText = ""

    func append(_ text: String, isError: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if isError { stderrText += text } else { stdoutText += text }
    }

    func snapshot() -> (stdout: String, stderr: String) {
        lock.lock()
        defer { lock.unlock() }
        return (stdoutText, stderrText)
    }
}

/// Runs External Agents for the New Project / Edit with AI / Fix with AI flows.
/// Supports local CLI subprocess agents, ACP JSON-RPC 2.0 agents over stdio,
/// and local/remote OpenAI-compatible HTTP endpoints (with SSE streaming).
/// Tokens are read only from the SQLite tokens table (`agent.<id>`); they are
/// never written into project files, drafts, or logs.
enum ExternalAgentRunner {
    private static let tokenEnvironmentKey = "IOSBA_AGENT_TOKEN"
    private static let modelEnvironmentKey = "IOSBA_AGENT_MODEL"

    // MARK: - Public entry points

    /// Sends the combined prompt (system contract, skills, permissions, user
    /// request) to the selected external agent and returns its raw response.
    /// CodingAgent then parses/validates ===FILE: blocks with swiftc -parse
    /// (one correction turn) and writes/syncs the project as usual.
    static func complete(
        agent: ExternalAgent,
        prompt: String,
        systemPrompt: String? = nil,
        workingDirectory: URL? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> String {
        if let issue = agent.validationError { throw AgentError.configuration(issue) }
        guard agent.enabled else { throw AgentError.configuration("\(agent.trimmedName) is disabled. Enable it in Settings → External Agents or pick an enabled agent for this prompt.") }
        try Task.checkCancellation()
        let combined = combinedPrompt(systemPrompt: systemPrompt, userPrompt: prompt, agent: agent)
        let emit: @Sendable (String) -> Void = { line in
            guard let onOutput else { return }
            Task { @MainActor in onOutput(line) }
        }
        switch agent.transport {
        case .cliSubprocess:
            emit("Using external agent \(agent.trimmedName) (CLI subprocess) · \(agent.endpointSummary)")
            return try await runCLI(agent: agent, prompt: combined, workingDirectory: workingDirectory, token: ExternalAgentStore.token(for: agent), emit: emit)
        case .acpStdio:
            emit("Using external agent \(agent.trimmedName) (ACP over stdio) · \(agent.endpointSummary)")
            return try await runACP(agent: agent, prompt: combined, workingDirectory: workingDirectory, token: ExternalAgentStore.token(for: agent), emit: emit)
        case .httpEndpoint:
            emit("Using external agent \(agent.trimmedName) (HTTP / SSE) · \(ExternalAgentStore.normalizedHTTPEndpoint(agent.trimmedExecutableOrURL)) · model: \(agent.trimmedModelOverride.isEmpty ? "default" : agent.trimmedModelOverride)")
            return try await runHTTP(agent: agent, endpoint: URL(string: ExternalAgentStore.normalizedHTTPEndpoint(agent.trimmedExecutableOrURL))!, prompt: combined, token: ExternalAgentStore.token(for: agent), emit: emit)
        case .agentZeroBridge:
            let serverURL = ExternalAgentStore.normalizedAgentZeroServerURL(agent.trimmedExecutableOrURL)
            emit("Using external agent \(agent.trimmedName) (Agent Zero · app-managed bridge) · \(serverURL) · model: \(agent.trimmedModelOverride.isEmpty ? "default" : agent.trimmedModelOverride)")
            let bridgeURL = try await AgentZeroBridge.ensureRunning(
                agentID: agent.id,
                serverURL: serverURL,
                apiKey: ExternalAgentStore.token(for: agent),
                log: { line in emit(line) }
            )
            return try await runHTTP(agent: agent, endpoint: bridgeURL, prompt: combined, token: "", emit: emit)
        }
    }

    /// Test Connection action in Settings → External Agents.
    static func testConnection(agent: ExternalAgent) async throws -> String {
        if let issue = agent.validationError { throw AgentError.configuration(issue) }
        switch agent.transport {
        case .cliSubprocess:
            return try await testCLI(agent: agent)
        case .acpStdio:
            return try await testACP(agent: agent)
        case .httpEndpoint:
            return try await testHTTP(agent: agent, endpoint: URL(string: ExternalAgentStore.normalizedHTTPEndpoint(agent.trimmedExecutableOrURL))!)
        case .agentZeroBridge:
            let serverURL = ExternalAgentStore.normalizedAgentZeroServerURL(agent.trimmedExecutableOrURL)
            let bridgeURL = try await AgentZeroBridge.ensureRunning(
                agentID: agent.id,
                serverURL: serverURL,
                apiKey: ExternalAgentStore.token(for: agent)
            )
            return try await testHTTP(agent: agent, endpoint: bridgeURL)
        }
    }

    static func combinedPrompt(systemPrompt: String?, userPrompt: String, agent: ExternalAgent) -> String {
        var sections: [String] = []
        if let systemPrompt, !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append(systemPrompt)
        }
        let modelLine = agent.trimmedModelOverride.isEmpty ? "" : "Use model: \(agent.trimmedModelOverride).\n"
        sections.append("\(modelLine)\(userPrompt)")
        return sections.joined(separator: "\n\n")
    }

    // MARK: - Executable resolution

    static func resolveExecutable(_ command: String) -> String? {
        let fm = FileManager.default
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isNewline }) else { return nil }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("./") || trimmed.hasPrefix("~") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            let path = expanded.hasPrefix("/") ? expanded : URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(expanded).path
            return fm.isExecutableFile(atPath: path) ? path : nil
        }
        var dirs: [String] = []
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            dirs += pathEnv.split(separator: ":").map(String.init)
        }
        let home = fm.homeDirectoryForCurrentUser.path
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.cargo/bin"]
        for dir in dirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(trimmed).path
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    private static func makeWorkingDirectory(for agent: ExternalAgent, projectDirectory: URL?) throws -> (url: URL, isTemporary: Bool) {
        if agent.workingDirMode == .projectDir, let projectDirectory {
            let url = projectDirectory.standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
                throw AgentError.configuration("Project folder does not exist: \(url.path). Use the isolated temporary folder mode or open the project again.")
            }
            return (url, false)
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-agent-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        return (temp, true)
    }

    private static func effectiveArguments(for agent: ExternalAgent) -> [String] {
        var args = agent.arguments
        let model = agent.trimmedModelOverride
        if !model.isEmpty {
            let hasModelFlag = args.contains { $0 == "--model" || $0 == "-m" || $0.hasPrefix("--model=") }
            if !hasModelFlag, agent.transport == .cliSubprocess {
                args += ["--model", model]
            }
        }
        return args
    }

    private static func agentEnvironment(token: String, model: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        if !token.isEmpty { env[tokenEnvironmentKey] = token }
        if !model.isEmpty { env[modelEnvironmentKey] = model }
        return env
    }

    private static func clipped(_ line: String, limit: Int = 240) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(of: #"\u{001B}\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
    }

    // MARK: - CLI subprocess mode

    private static func runCLI(agent: ExternalAgent, prompt: String, workingDirectory: URL?, token: String, emit: @escaping @Sendable (String) -> Void) async throws -> String {
        guard let executable = resolveExecutable(agent.trimmedExecutableOrURL) else {
            throw AgentError.configuration("Executable ‘\(agent.trimmedExecutableOrURL)’ was not found or is not executable. Enter an absolute path or add it to PATH.")
        }
        let work = try makeWorkingDirectory(for: agent, projectDirectory: workingDirectory)
        defer { if work.isTemporary { try? FileManager.default.removeItem(at: work.url) } }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = effectiveArguments(for: agent)
        process.currentDirectoryURL = work.url
        process.environment = agentEnvironment(token: token, model: agent.trimmedModelOverride)
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let output = ExternalAgentOutputBuffer()
        let readData: @Sendable (Data, Bool) -> Void = { data, isError in
            guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { return }
            let clean = stripANSI(raw)
            output.append(clean, isError: isError)
            for line in clean.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { emit(clipped(trimmed)) }
            }
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in readData(handle.availableData, false) }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in readData(handle.availableData, true) }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume()
                }
                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: AgentError.configuration("Could not start \(agent.trimmedName): \(error.localizedDescription)"))
                    return
                }
                Task.detached(priority: .userInitiated) {

                    do {
                        try stdinPipe.fileHandleForWriting.write(contentsOf: Data(prompt.utf8))
                        try stdinPipe.fileHandleForWriting.close()
                    } catch {
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
            Task.detached(priority: .userInitiated) {
                try? await Task.sleep(nanoseconds: UInt64((1.0) * 1_000_000_000))

                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }

        let captured = output.snapshot()
        let capturedOut = captured.stdout
        let capturedErr = captured.stderr
        if Task.isCancelled { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            let errorText = capturedErr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? capturedOut.trimmingCharacters(in: .whitespacesAndNewlines) : capturedErr.trimmingCharacters(in: .whitespacesAndNewlines)
            let clippedError = errorText.count > 1200 ? String(errorText.suffix(1200)) : errorText
            throw AgentError.http("\(agent.trimmedName) exited with status \(process.terminationStatus): \(clippedError.isEmpty ? "no output" : clippedError)")
        }
        let result = capturedOut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw AgentError.invalidResponse("\(agent.trimmedName) returned no output.") }
        return result
    }

    private static func testCLI(agent: ExternalAgent) async throws -> String {
        guard let executable = resolveExecutable(agent.trimmedExecutableOrURL) else {
            throw AgentError.configuration("Executable ‘\(agent.trimmedExecutableOrURL)’ was not found in PATH.")
        }
        let version = await quickVersion(executable: executable)
        let versionText = version.map { " · \($0)" } ?? ""
        return "Found \(agent.trimmedExecutableOrURL) at \(executable)\(versionText). Arguments: \(agent.arguments.isEmpty ? "none" : agent.arguments.joined(separator: " "))."
    }

    private static func quickVersion(executable: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["--version"]
            let out = Pipe(); let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            var env = ProcessInfo.processInfo.environment
            env["NO_COLOR"] = "1"; env["TERM"] = "dumb"
            process.environment = env
            do { try process.run() } catch { continuation.resume(returning: nil); return }
            let deadline = Date().addingTimeInterval(4)
            Task.detached(priority: .utility) {

                while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.03) }
                if process.isRunning { process.terminate() }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let line = text.components(separatedBy: .newlines).first
                continuation.resume(returning: (line?.isEmpty ?? true) ? nil : line)
            }
        }
    }

    // MARK: - ACP JSON-RPC 2.0 over stdio

    private static func runACP(agent: ExternalAgent, prompt: String, workingDirectory: URL?, token: String, emit: @escaping @Sendable (String) -> Void) async throws -> String {
        guard let executable = resolveExecutable(agent.trimmedExecutableOrURL) else {
            throw AgentError.configuration("ACP executable ‘\(agent.trimmedExecutableOrURL)’ was not found or is not executable.")
        }
        let work = try makeWorkingDirectory(for: agent, projectDirectory: workingDirectory)
        defer { if work.isTemporary { try? FileManager.default.removeItem(at: work.url) } }

        let accumulator = ACPTextAccumulator(emit: emit)
        let connection = try ACPConnection(
            executable: executable,
            arguments: effectiveArguments(for: agent),
            environment: agentEnvironment(token: token, model: agent.trimmedModelOverride),
            currentDirectory: work.url,
            name: agent.trimmedName,
            emit: emit,
            onUpdate: { update in accumulator.consume(update: update) }
        )
        defer { connection.stop() }

        let result: String = try await withTaskCancellationHandler {
            let initResult = try await connection.request(method: "initialize", params: [
                "protocolVersion": 1,
                "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
                "clientInfo": ["name": "iOS Build Assistant", "version": "1.0"],
            ])
            let initInfo = initResult["result"] as? [String: Any] ?? initResult
            let agentInfo = initInfo["agentInfo"] as? [String: Any]
            let protocolVersion = initInfo["protocolVersion"].map { "\($0)" } ?? "?"
            let agentLabel = (agentInfo?["name"] as? String).map { " · \($0)" } ?? ""
            emit("acp: initialized (protocol \(protocolVersion)\(agentLabel))")

            var sessionParams: [String: Any] = ["cwd": work.url.path, "mcpServers": []]
            if !agent.trimmedModelOverride.isEmpty { sessionParams["model"] = agent.trimmedModelOverride }
            let newResult = try await connection.request(method: "session/new", params: sessionParams)
            let newPayload = newResult["result"] as? [String: Any] ?? [:]
            guard let sessionID = newPayload["sessionId"] as? String, !sessionID.isEmpty else {
                throw AgentError.invalidResponse("\(agent.trimmedName) did not return a sessionId for session/new.")
            }
            emit("acp: session created \(sessionID)")
            let promptResult = try await connection.request(method: "session/prompt", params: [
                "sessionId": sessionID,
                "prompt": [["type": "text", "text": prompt]],
            ])
            if Task.isCancelled { throw CancellationError() }
            let stopReason = ((promptResult["result"] as? [String: Any])?["stopReason"] as? String) ?? "end_turn"
            emit("acp: prompt finished (\(stopReason))")
            var text = accumulator.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                text = extractACPResultText(promptResult).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !text.isEmpty else { throw AgentError.invalidResponse("\(agent.trimmedName) returned no ACP content.") }
            return text
        } onCancel: {
            connection.cancel()
        }
        if Task.isCancelled { throw CancellationError() }
        return result
    }

    private static func extractACPResultText(_ response: [String: Any]) -> String {
        let result = response["result"] as? [String: Any] ?? response
        if let text = result["text"] as? String { return text }
        if let content = result["content"] as? [[String: Any]] {
            return content.compactMap { item in
                (item["type"] as? String) == "text" ? (item["text"] as? String) : nil
            }.joined()
        }
        if let content = result["content"] as? [String: Any], let text = content["text"] as? String { return text }
        return ""
    }

    private static func testACP(agent: ExternalAgent) async throws -> String {
        guard let executable = resolveExecutable(agent.trimmedExecutableOrURL) else {
            throw AgentError.configuration("ACP executable ‘\(agent.trimmedExecutableOrURL)’ was not found in PATH.")
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-acp-test-\(UUID().uuidString.lowercased())", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let emit: @Sendable (String) -> Void = { _ in }
        let connection = try ACPConnection(
            executable: executable,
            arguments: activeArgumentsWithoutModel(agent),
            environment: agentEnvironment(token: ExternalAgentStore.token(for: agent), model: agent.trimmedModelOverride),
            currentDirectory: work,
            name: agent.trimmedName,
            emit: emit,
            onUpdate: { _ in }
        )
        defer { connection.stop() }
        Task.detached(priority: .utility) { try? await Task.sleep(nanoseconds: UInt64((12) * 1_000_000_000)); connection.cancel() }
        let result = try await connection.request(method: "initialize", params: [
            "protocolVersion": 1,
            "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
            "clientInfo": ["name": "iOS Build Assistant", "version": "1.0"],
        ])
        let payload = result["result"] as? [String: Any] ?? result
        let agentInfo = payload["agentInfo"] as? [String: Any]
        let name = (agentInfo?["name"] as? String) ?? agent.trimmedName
        let version = (agentInfo?["version"] as? String).map { " \($0)" } ?? ""
        let protocolVersion = payload["protocolVersion"].map { "\($0)" } ?? "?"
        return "ACP initialize OK — \(name)\(version) · protocol \(protocolVersion)."
    }

    private static func activeArgumentsWithoutModel(_ agent: ExternalAgent) -> [String] {
        agent.arguments
    }

    /// Thread-safe accumulation of streamed ACP agent_message_chunk text.
    private final class ACPTextAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = ""
        private let emit: @Sendable (String) -> Void

        init(emit: @escaping @Sendable (String) -> Void) {
            self.emit = emit
        }

        func consume(update: [String: Any]) {
            let kind = (update["sessionUpdate"] as? String) ?? (update["type"] as? String) ?? ""
            func contentText() -> String {
                if let content = update["content"] as? [String: Any] {
                    if let text = content["text"] as? String { return text }
                    if let content = content["content"] as? [String: Any], let text = content["text"] as? String { return text }
                }
                if let content = update["content"] as? String { return content }
                if let text = update["text"] as? String { return text }
                return ""
            }
            if kind == "agent_message_chunk" || kind == "agentMessageChunk" || kind == "text" {
                let chunk = contentText()
                guard !chunk.isEmpty else { return }
                lock.lock(); buffer += chunk; lock.unlock()
                for line in chunk.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { emit("acp: " + clipped(trimmed)) }
                }
            } else if kind == "agent_thought_chunk" || kind == "agentThoughtChunk" {
                let thought = clipped(contentText(), limit: 160)
                if !thought.isEmpty { emit("acp thinking: \(thought)") }
            } else if kind == "tool_call" || kind == "toolCall" {
                let title = (update["title"] as? String) ?? (update["toolCallId"] as? String) ?? "tool call"
                let status = (update["status"] as? String).map { " (\($0))" } ?? ""
                emit("acp tool: \(title)\(status)")
            } else if kind == "plan" {
                emit("acp plan updated")
            }
        }

        var text: String {
            lock.lock(); defer { lock.unlock() }
            return buffer
        }
    }

    private final class ACPConnection: @unchecked Sendable {
        private let process = Process()
        private let stdinPipe = Pipe()
        private let stdoutPipe = Pipe()
        private let stderrPipe = Pipe()
        private let lock = NSLock()
        private var buffer = ""
        private var nextID = 0
        private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
        private var stopped = false
        private let name: String
        private let emit: @Sendable (String) -> Void
        private let onUpdate: @Sendable ([String: Any]) -> Void

        init(executable: String, arguments: [String], environment: [String: String], currentDirectory: URL, name: String, emit: @escaping @Sendable (String) -> Void, onUpdate: @escaping @Sendable ([String: Any]) -> Void) throws {
            self.name = name
            self.emit = emit
            self.onUpdate = onUpdate
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = currentDirectory
            process.environment = environment
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { return }
                self?.handleStdout(data)
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard let self, !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                for line in stripANSI(text).components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { self.emit(clipped(trimmed)) }
                }
            }
            process.terminationHandler = { [weak self] proc in
                self?.handleTermination(status: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                throw AgentError.configuration("Could not start \(name): \(error.localizedDescription)")
            }
        }

        func request(method: String, params: [String: Any]) async throws -> [String: Any] {
            if Task.isCancelled { throw CancellationError() }
            let id: Int = {
                lock.lock(); defer { lock.unlock() }
                nextID += 1
                return nextID
            }()
            let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
                    lock.lock()
                    if stopped {
                        lock.unlock()
                        continuation.resume(throwing: Task.isCancelled ? CancellationError() : AgentError.http("\(self.name) ACP process is not running."))
                        return
                    }
                    pending[id] = continuation
                    lock.unlock()
                    do {
                        try writeMessage(payload)
                    } catch {
                        lock.lock()
                        let removed = pending.removeValue(forKey: id)
                        lock.unlock()
                        removed?.resume(throwing: AgentError.configuration("Could not send ACP \(method) to \(self.name): \(error.localizedDescription)"))
                    }
                }
            } onCancel: {
                cancel()
            }
        }

        func cancel() {
            lock.lock()
            let continuations = pending.values
            pending.removeAll()
            stopped = true
            lock.unlock()
            for continuation in continuations { continuation.resume(throwing: CancellationError()) }
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            let pid = process.processIdentifier
            Task.detached(priority: .userInitiated) {
                try? await Task.sleep(nanoseconds: UInt64((1.0) * 1_000_000_000))

                if self.process.isRunning { kill(pid, SIGKILL) }
            }
        }

        func stop() {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            lock.lock()
            let continuations = pending.values
            pending.removeAll()
            stopped = true
            lock.unlock()
            for continuation in continuations { continuation.resume(throwing: CancellationError()) }
        }

        private func writeMessage(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object, options: [])
            var line = data
            line.append(0x0A)
            try stdinPipe.fileHandleForWriting.write(contentsOf: line)
        }

        private func handleStdout(_ data: Data) {
            guard let text = String(data: data, encoding: .utf8) else { return }
            var completeLines: [String] = []
            lock.lock()
            buffer += text
            while let newline = buffer.firstIndex(of: "\n") {
                let line = String(buffer[..<newline]).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer = String(buffer[buffer.index(after: newline)...])
                if !line.isEmpty { completeLines.append(line) }
            }
            lock.unlock()
            for line in completeLines { handleLine(line) }
        }

        private func handleLine(_ line: String) {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let method = object["method"] as? String
            if let method {
                if method == "session/update" {
                    if let params = object["params"] as? [String: Any], let update = params["update"] as? [String: Any] {
                        onUpdate(update)
                    } else if let params = object["params"] as? [String: Any] {
                        onUpdate(params)
                    }
                    return
                }
                if let id = object["id"] {
                    // Server-to-client request: refuse tool/permission requests
                    // so the client never blocks waiting for ACP UI support.
                    if method == "session/request_permission" {
                        try? writeMessage(["jsonrpc": "2.0", "id": id, "result": ["outcome": ["outcome": "cancelled"]]])
                    } else {
                        try? writeMessage(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Client method not supported: \(method)"]])
                    }
                }
                return
            }
            guard let rawID = object["id"] else { return }
            let id: Int? = (rawID as? Int) ?? (rawID as? NSNumber).map { $0.intValue } ?? Int("\(rawID)")
            guard let id else { return }
            lock.lock()
            let continuation = pending.removeValue(forKey: id)
            lock.unlock()
            if let error = object["error"] as? [String: Any] {
                let message = (error["message"] as? String) ?? "unknown ACP error"
                continuation?.resume(throwing: AgentError.http("\(name) ACP error: \(message)"))
            } else {
                continuation?.resume(returning: object)
            }
        }

        private func handleTermination(status: Int32) {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock()
            stopped = true
            let continuations = pending.values
            pending.removeAll()
            lock.unlock()
            let error: Error = Task.isCancelled ? CancellationError() : AgentError.http("\(name) ACP process exited with status \(status).")
            for continuation in continuations { continuation.resume(throwing: error) }
        }

        deinit {
            stop()
        }
    }

    // MARK: - HTTP / SSE OpenAI-compatible mode

    /// Outcome of one completed SSE event: concatenated content deltas plus
    /// any error objects found in the payload.
    struct SSEEventOutcome {
        var delta: String = ""
        var errors: [String] = []
    }

    /// Parses one completed SSE event from its accumulated `data:` lines.
    ///
    /// `URLSession.bytes.lines` does not reliably deliver the empty lines
    /// that separate SSE events on every server (observed with the Agent
    /// Zero bridge's HTTP/1.0 stream): consecutive events can end up merged
    /// into one payload. When the joined payload is not valid JSON, each
    /// accumulated line is parsed on its own so merged single-line events
    /// still yield their deltas — the Agent Zero run that "returned no text
    /// in the HTTP stream" lost its reply exactly here.
    static func parseSSEEvent(eventData: [String]) -> SSEEventOutcome {
        var outcome = SSEEventOutcome()
        func parse(_ payload: String) {
            guard !payload.isEmpty, payload != "[DONE]",
                  let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                outcome.errors.append(message)
            } else if let error = object["error"] as? String {
                outcome.errors.append(error)
            }
            if let choices = object["choices"] as? [[String: Any]], let first = choices.first {
                if let deltaObj = first["delta"] as? [String: Any], let content = deltaObj["content"] as? String {
                    outcome.delta += content
                } else if let message = first["message"] as? [String: Any], let content = message["content"] as? String {
                    outcome.delta += content
                }
            } else if let outputText = object["output_text"] as? String {
                outcome.delta += outputText
            }
        }
        let joined = eventData.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty, joined != "[DONE]" else { return outcome }
        if let data = joined.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil {
            parse(joined)
        } else {
            // Merged events (missing blank-line separators): parse each line.
            for line in eventData {
                parse(line.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return outcome
    }

    private static func httpHeaders(for agent: ExternalAgent, token: String) -> [String: String] {
        var headers = ["Content-Type": "application/json", "Accept": "text/event-stream", "User-Agent": "iOSBuildAssistant/1.0"]
        for raw in agent.arguments {
            let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !value.isEmpty { headers[name] = value }
        }
        if !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }
        return headers
    }

    private static func httpModel(for agent: ExternalAgent) -> String {
        let model = agent.trimmedModelOverride
        return model.isEmpty ? "default" : model
    }

    private static func runHTTP(agent: ExternalAgent, endpoint: URL, prompt: String, token: String, emit: @escaping @Sendable (String) -> Void) async throws -> String {
        let url = endpoint
        let model = httpModel(for: agent)
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "user", "content": prompt]],
            "stream": true,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        // Idle timeout: SSE keepalives (the bridge pings every 15 s) reset it.
        request.timeoutInterval = 300
        for (name, value) in httpHeaders(for: agent, token: token) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 300
        // External agent runs are agentic and can take many minutes (Agent
        // Zero routinely needs 3–10+); the bridge itself allows 3600 s.
        config.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentError.http("Invalid response from \(agent.trimmedName).") }
        if http.statusCode == 401 || http.statusCode == 403 {
            var detail: [String] = []
            for try await line in bytes.lines { detail.append(line); if detail.joined(separator: "\n").count > 800 { break } }
            throw AgentError.configuration("\(agent.trimmedName) rejected the request (HTTP \(http.statusCode)). Check the bearer token saved in the protected SQLite token store for this agent. \(detail.joined(separator: " ").prefix(400))")
        }
        if !(200...299).contains(http.statusCode) {
            var detail: [String] = []
            for try await line in bytes.lines { detail.append(line); if detail.joined(separator: "\n").count > 1200 { break } }
            let text = detail.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            throw AgentError.http("\(agent.trimmedName) HTTP \(http.statusCode): \(text.isEmpty ? "no response body" : String(text.prefix(700)))")
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !contentType.contains("text/event-stream") {
            var rawLines: [String] = []
            for try await line in bytes.lines { rawLines.append(line) }
            let raw = rawLines.joined(separator: "\n")
            if let text = extractHTTPText(Data(raw.utf8)) {
                emit("http: response received — \(text.count) characters")
                return text
            }
            if let streamed = extractSSEFallback(raw) {
                emit("http: response received — \(streamed.count) characters")
                return streamed
            }
            throw AgentError.invalidResponse("\(agent.trimmedName) returned an unexpected response: \(raw.prefix(400))")
        }

        var full = ""
        var eventData: [String] = []
        var pendingShown = ""
        var emittedChars = 0
        func flushEvent() async throws {
            guard !eventData.isEmpty else { return }
            let outcome = parseSSEEvent(eventData: eventData)
            eventData.removeAll()
            if let message = outcome.errors.first {
                throw AgentError.http("\(agent.trimmedName) stream error: \(message)")
            }
            let delta = outcome.delta
            guard !delta.isEmpty else { return }
            full += delta
            pendingShown += delta
            if pendingShown.contains("\n") || pendingShown.count >= 160 {
                let lines = pendingShown.components(separatedBy: .newlines)
                for line in lines.dropLast() {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { emit("http: " + clipped(trimmed)) }
                }
                pendingShown = lines.last ?? ""
                emittedChars += delta.count
                if emittedChars >= 600 { emittedChars = 0 }
            }
        }

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.isEmpty {
                    try await flushEvent()
                } else if line.hasPrefix("data:") {
                    // `bytes.lines` does not always deliver the empty lines
                    // that separate SSE events, so a new `data:` line also
                    // completes the previous event (events on these streams
                    // are single `data:` lines).
                    if !eventData.isEmpty { try await flushEvent() }
                    eventData.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                } else if line.hasPrefix(":") {
                    continue
                }
            }
            try await flushEvent()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        if Task.isCancelled { throw CancellationError() }
        let remainder = pendingShown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty { emit("http: " + clipped(remainder)) }
        guard !full.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentError.invalidResponse("\(agent.trimmedName) returned no text in the HTTP stream — the stream ended before any text arrived. If the agent server or its bridge stopped mid-run, restart it and try again; a slow agent answer is kept alive by keepalives and is not the cause.")
        }
        emit("http: response received — \(full.count) characters")
        return full
    }

    private static func extractHTTPText(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let choices = object["choices"] as? [[String: Any]], let first = choices.first {
            if let message = first["message"] as? [String: Any] {
                if let content = message["content"] as? String { return content }
                if let parts = message["content"] as? [[String: Any]] {
                    let joined = parts.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }.joined()
                    if !joined.isEmpty { return joined }
                }
            }
            if let text = first["text"] as? String { return text }
        }
        if let text = object["output_text"] as? String { return text }
        if let text = object["response"] as? String { return text }
        if let content = object["content"] as? String { return content }
        return nil
    }

    private static func extractSSEFallback(_ raw: String) -> String? {
        var result = ""
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard payload != "[DONE]", let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let choices = object["choices"] as? [[String: Any]], let first = choices.first,
               let delta = first["delta"] as? [String: Any], let content = delta["content"] as? String {
                result += content
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func testHTTP(agent: ExternalAgent, endpoint: URL) async throws -> String {
        let url = endpoint
        let token = ExternalAgentStore.token(for: agent)
        let body: [String: Any] = [
            "model": httpModel(for: agent),
            "messages": [["role": "user", "content": "Reply with OK."]],
            "max_tokens": 8,
            "stream": false,
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 20
        var headers = httpHeaders(for: agent, token: token)
        headers["Accept"] = "application/json"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentError.http("Invalid HTTP response.") }
        let text = String(data: data, encoding: .utf8) ?? ""
        if http.statusCode == 401 || http.statusCode == 403 {
            throw AgentError.configuration("HTTP \(http.statusCode) — check the bearer token saved for \(agent.trimmedName).")
        }
        guard (200...299).contains(http.statusCode) else {
            throw AgentError.http("HTTP \(http.statusCode): \(text.isEmpty ? "no response body" : String(text.prefix(500)))")
        }
        if let reply = extractHTTPText(data), !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "HTTP \(http.statusCode) — replied: \(clipped(reply, limit: 80))"
        }
        return "HTTP \(http.statusCode) — endpoint reachable."
    }
}
