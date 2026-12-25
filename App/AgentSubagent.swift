import Foundation

/// A read-only child agent call the main coding agent can delegate focused
/// investigation or summarisation to. The child receives a fresh, bounded
/// context and returns text only — it cannot modify files or run tools.
enum AgentSubagentTool {
    static let name = "delegate_subagent"
    static let maxContextChars = 48_000

    static func spec() -> AgentToolSpec {
        AgentToolSpec(
            name: name,
            description: "Delegate a focused read-only investigation, code explanation or planning question to a child agent with a fresh context. The child cannot modify files; it returns concise findings the main agent can act on.",
            parameters: [
                "type": "object",
                "properties": [
                    "task": ["type": "string", "description": "The focused question or task for the subagent."],
                    "focus": ["type": "string", "description": "Optional extra focus, files or constraints."]
                ],
                "required": ["task"],
                "additionalProperties": false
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
        let system = """
        You are a focused read-only subagent delegated by the main coding agent in iOS Build Assistant.
        You cannot edit files, run commands or call tools. Inspect the project context provided by the parent, reason carefully, and return concise, concrete findings with file/type names where useful. If something is uncertain, say so and suggest what the main agent should check next.
        """
        var user = "Project: \(projectName)\n\nTask: \(cleaned)"
        let cleanFocus = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFocus.isEmpty { user += "\nFocus: \(cleanFocus)" }
        let snippet = contextSnippet(task: cleaned + " " + cleanFocus, adaptContext: adaptContext)
        if !snippet.isEmpty { user += "\n\nProject context (bounded excerpt):\n" + snippet }
        let messages = [
            AgentMessage(role: .system, content: system),
            AgentMessage(role: .user, content: user)
        ]
        do {
            let client = AgentClient(session: session, onFallback: { line in
                Task { @MainActor in onOutput?(line) }
            })
            let raw = try await client.complete(messages: messages, settings: settings, token: token, maxOutputTokens: 1800)
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            await onOutput?("Subagent finished in \(seconds)s (\(text.count) characters).")
            return AgentWorkspaceToolResult(text: text.isEmpty ? "(subagent returned no text)" : text, isError: false)
        } catch {
            await onOutput?("Subagent failed: \(error.localizedDescription)")
            return AgentWorkspaceToolResult(text: "Subagent failed: \(error.localizedDescription)", isError: true)
        }
    }

    /// Returns a runner closure for AgentToolRuntime when the current provider
    /// supports ordinary chat completions (Codex OAuth/CLI and external agents
    /// have their own paths and skip the built-in subagent tool).
    static func makeRunner(
        projectName: String,
        adaptContext: ProjectAdaptContext?,
        settings: AISettings,
        token: String,
        session: URLSession? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) -> ((String) async -> AgentWorkspaceToolResult)? {
        guard settings.provider != .codex else { return nil }
        return { task in
            await run(
                task: task,
                projectName: projectName,
                adaptContext: adaptContext,
                settings: settings,
                token: token,
                session: session,
                onOutput: onOutput
            )
        }
    }
}
