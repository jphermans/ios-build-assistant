import Foundation

/// A read-only child agent the main coding agent can delegate focused
/// investigation or summarisation to. It gets a fresh, bounded context, may use
/// the workspace read-only tools (list_directory, read_file, search_files,
/// glob_files) inside the same sandbox, cannot modify files or run commands,
/// and can run in the background: the parent receives the findings as a
/// `<background-result>` message when it finishes (opencode-style subagents).
enum AgentSubagentTool {
    static let name = "delegate_subagent"
    static let maxContextChars = 48_000
    static let maxRounds = 8
    static let readOnlyToolNames: Set<String> = ["list_directory", "read_file", "search_files", "glob_files"]

    static func spec() -> AgentToolSpec {
        AgentToolSpec(
            name: name,
            description: "Delegate a focused read-only investigation, code explanation or planning question to a child agent with a fresh context. The child can read and search workspace files but cannot modify anything; it returns concise findings the main agent can act on. Set background=true to keep working while it runs — its findings arrive later as a <background-result> message.",
            parameters: [
                "type": "object",
                "properties": [
                    "task": ["type": "string", "description": "The focused question or task for the subagent."],
                    "focus": ["type": "string", "description": "Optional extra focus, files or constraints."],
                    "background": ["type": "boolean", "description": "Run the subagent in the background and collect its result later (optional, default false)."],
                ],
                "required": ["task"],
                "additionalProperties": false,
            ]
        )
    }

    /// Builds a compact, relevance-ordered excerpt of the project sources for
    /// the subagent prompt. Stays bounded so the child call remains fast.
    static func contextSnippet(task: String, adaptContext: ProjectAdaptContext?) -> String {
        guard let adaptContext else { return "" }
        let keywords = Set(task.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 4 })
        let ranked = adaptContext.files.sorted { lhs, rhs in
            func score(_ file: AgentFile) -> Int {
                let lower = (file.path + " " + String(file.contents.prefix(4000))).lowercased()
                return keywords.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) }
            }
            let ls = score(lhs), rs = score(rhs)
            if ls != rs { return ls > rs }
            return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
        }
        var result = ""
        var used = 0
        for file in ranked {
            let block = "\n--- FILE: \(file.path) ---\n" + file.contents + "\n"
            if used + block.count > maxContextChars {
                let remaining = maxContextChars - used
                if remaining > 300 {
                    result += String(block.prefix(remaining)) + "\n…(truncated)\n"
                }
                break
            }
            result += block
            used += block.count
        }
        return result
    }

    static func run(
        task: String,
        focus: String = "",
        projectName: String,
        adaptContext: ProjectAdaptContext?,
        workspaceRoot: URL? = nil,
        settings: AISettings,
        token: String,
        session: URLSession? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async -> AgentWorkspaceToolResult {
        let cleaned = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 3 else {
            return AgentWorkspaceToolResult(text: "delegate_subagent requires a non-empty task.", isError: true)
        }
        let started = Date()
        await onOutput?("Subagent started — \(cleaned.prefix(140))")
        let cleanFocus = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        let readOnlySession: AgentWorkspaceSession? = {
            guard let workspaceRoot, AgentWorkspaceSession.isValidWorkspace(workspaceRoot) else { return nil }
            return AgentWorkspaceSession(rootURL: workspaceRoot, approval: nil, onOutput: nil)
        }()
        let readOnlySpecs = (readOnlySession?.toolSpecs() ?? []).filter { readOnlyToolNames.contains($0.name) }
        let system = """
        You are a focused read-only subagent delegated by the main coding agent in iOS Build Assistant.
        You cannot edit files, run commands or change the project. \(readOnlySpecs.isEmpty ? "Inspect the project context provided by the parent" : "Use the read-only workspace tools (list_directory, read_file, search_files, glob_files) to inspect files") and return concise, concrete findings with file/type names where useful. If something is uncertain, say so and suggest what the main agent should check next.
        """
        var user = "Project: \(projectName)\n\nTask: \(cleaned)"
        if !cleanFocus.isEmpty { user += "\nFocus: \(cleanFocus)" }
        let snippet = contextSnippet(task: cleaned + " " + cleanFocus, adaptContext: adaptContext)
        if !snippet.isEmpty { user += "\n\nProject context (bounded excerpt):\n" + snippet }
        let baseMessages = [
            AgentMessage(role: .system, content: system),
            AgentMessage(role: .user, content: user)
        ]
        do {
            let client = AgentClient(session: session, onFallback: { line in
                Task { @MainActor in onOutput?(line) }
            })
            var raw = ""
            if let readOnlySession, !readOnlySpecs.isEmpty {
                var messages = baseMessages
                var completedWithTools = false
                do {
                    for round in 0..<maxRounds {
                        try Task.checkCancellation()
                        let completion = try await client.completeWithTools(messages: messages, settings: settings, token: token, tools: readOnlySpecs, maxOutputTokens: 1800)
                        let calls = completion.toolCalls
                        if calls.isEmpty {
                            raw = completion.text
                            completedWithTools = true
                            break
                        }
                        await onOutput?("Subagent step \(round + 1): \(calls.map(\.name).joined(separator: ", "))")
                        messages.append(AgentMessage(role: .assistant, content: completion.text, toolCalls: calls))
                        for call in calls {
                            let repaired = AgentToolArgumentRepair.repair(
                                arguments: call.arguments,
                                spec: readOnlySpecs.first { $0.name == call.name },
                                toolName: call.name,
                                known: Set(readOnlySpecs.map(\.name))
                            )
                            let result: AgentWorkspaceToolResult
                            if readOnlyToolNames.contains(repaired.toolName) {
                                result = await readOnlySession.execute(AgentToolCall(id: call.id, name: repaired.toolName, arguments: repaired.arguments))
                            } else {
                                result = AgentWorkspaceToolResult(text: "The subagent may only call read-only tools: \(readOnlyToolNames.sorted().joined(separator: ", ")).", isError: true)
                            }
                            messages.append(AgentMessage(role: .tool, content: result.forModel, toolCallID: call.id, toolName: call.name))
                        }
                    }
                } catch {
                    if Self.isCancellation(error) { throw error }
                    if !completedWithTools {
                        await onOutput?("Subagent read-only tools unavailable (\(error.localizedDescription)) — falling back to the bounded project excerpt.")
                    } else {
                        throw error
                    }
                }
                if !completedWithTools && raw.isEmpty {
                    raw = try await client.complete(messages: baseMessages, settings: settings, token: token, maxOutputTokens: 1800)
                }
            } else {
                raw = try await client.complete(messages: baseMessages, settings: settings, token: token, maxOutputTokens: 1800)
            }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            await onOutput?("Subagent finished in \(seconds)s (\(text.count) characters).")
            return AgentWorkspaceToolResult(text: text.isEmpty ? "(subagent returned no text)" : text, isError: false)
        } catch {
            await onOutput?("Subagent failed: \(error.localizedDescription)")
            return AgentWorkspaceToolResult(text: "Subagent failed: \(error.localizedDescription)", isError: true)
        }
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if Task.isCancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    /// Returns a runner closure for AgentToolRuntime when the current provider
    /// supports ordinary chat completions (Codex OAuth/CLI and external agents
    /// have their own paths and skip the built-in subagent tool).
    static func makeRunner(
        projectName: String,
        adaptContext: ProjectAdaptContext?,
        workspaceRoot: URL? = nil,
        settings: AISettings,
        token: String,
        session: URLSession? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) -> ((String, String, Bool) async -> AgentWorkspaceToolResult)? {
        guard settings.provider != .codex else { return nil }
        return { task, focus, _ in
            await run(
                task: task,
                focus: focus,
                projectName: projectName,
                adaptContext: adaptContext,
                workspaceRoot: workspaceRoot,
                settings: settings,
                token: token,
                session: session,
                onOutput: onOutput
            )
        }
    }
}
