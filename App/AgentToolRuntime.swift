import Foundation

/// Combines the workspace tools, opt-in MCP tools, the optional persistent
/// terminal, subagents and the local helper tools (skills, ask_user, todos,
/// web search, history search) behind one tool loop used by Create with AI,
/// Edit with AI and Fix with AI.
final class AgentToolRuntime {
    let workspace: AgentWorkspaceSession?
    let mcp: MCPAgentToolSession?
    let terminal: AgentTerminalSession?
    let skills: [AgentSkill]
    let allowsQuestions: Bool
    private let specs: [AgentToolSpec]
    private let mcpToolNames: Set<String>
    private let terminalToolNames: Set<String>
    private let workspaceToolNames: Set<String>
    private let subagentToolNames: Set<String>
    private let localToolNames: Set<String>
    private let subagentRunner: ((String, String, Bool) async -> AgentWorkspaceToolResult)?
    private let hookProjectFolder: URL?
    private let hookProjectName: String
    private let hooks: [AgentHook]
    private let onOutput: (@MainActor (String) -> Void)?

    private let backgroundLock = NSLock()
    private var backgroundTasks: [String: Task<Void, Never>] = [:]
    private var backgroundResults: [(id: String, result: AgentWorkspaceToolResult)] = []
    private var backgroundCounter = 0
    private var closed = false

    static let checkpointToolNames: Set<String> = ["create_folder", "write_file", "edit_file", "apply_patch", "move_path", "delete_path"]

    init(
        workspace: AgentWorkspaceSession?,
        mcp: MCPAgentToolSession?,
        terminal: AgentTerminalSession? = nil,
        subagentRunner: ((String, String, Bool) async -> AgentWorkspaceToolResult)? = nil,
        hookProjectFolder: URL? = nil,
        hookProjectName: String = "",
        hooks: [AgentHook]? = nil,
        skills: [AgentSkill] = [],
        allowsQuestions: Bool = true,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) {
        self.workspace = workspace
        self.subagentRunner = subagentRunner
        self.mcp = mcp
        self.terminal = terminal
        self.skills = skills
        self.allowsQuestions = allowsQuestions
        self.hookProjectFolder = hookProjectFolder
        self.hookProjectName = hookProjectName
        self.hooks = hooks ?? AgentHooksStore.load()
        self.onOutput = onOutput
        let workspaceSpecs = workspace?.toolSpecs() ?? []
        let mcpSpecs = mcp?.toolSpecs() ?? []
        let terminalSpecs = terminal?.toolSpecs() ?? []
        let subagentSpecs = subagentRunner == nil ? [] : [AgentSubagentTool.spec()]
        var localSpecs: [AgentToolSpec] = []
        if !AgentSkillTool.availableSkills(skills).isEmpty { localSpecs.append(AgentSkillTool.spec()) }
        if allowsQuestions { localSpecs.append(AgentQuestionTool.spec()) }
        localSpecs.append(AgentTodoTool.spec())
        localSpecs.append(AgentHistorySearchTool.spec())
        if AgentWebSearchSettings.isEnabled { localSpecs.append(AgentWebSearch.spec()) }
        if mcp != nil {
            localSpecs.append(MCPAgentToolSession.listResourcesSpec())
            localSpecs.append(MCPAgentToolSession.readResourceSpec())
        }
        self.specs = workspaceSpecs + mcpSpecs + terminalSpecs + subagentSpecs + localSpecs
        self.workspaceToolNames = Set(workspaceSpecs.map(\.name))
        self.subagentToolNames = Set(subagentSpecs.map(\.name))
        self.mcpToolNames = Set(mcpSpecs.map(\.name))
        self.terminalToolNames = Set(terminalSpecs.map(\.name))
        self.localToolNames = Set(localSpecs.map(\.name))
    }

    var toolSpecs: [AgentToolSpec] { specs }
    var hasTools: Bool { !specs.isEmpty }

    func promptSection() -> String {
        var section = ""
        if let workspace, !workspaceToolNames.isEmpty {
            section += AgentWorkspaceSession.promptSection(rootURL: workspace.rootURL)
        }
        if mcp != nil, !mcpToolNames.isEmpty {
            section += MCPAgentToolSession.promptSection()
        }
        if terminal != nil, !terminalToolNames.isEmpty {
            section += AgentTerminalSession.promptSection()
        }
        if subagentRunner != nil {
            section += "\n\n=== SUBAGENT TOOL ===\nYou can call `delegate_subagent` with a focused task to ask a read-only child agent with a fresh context for investigation, explanation or a plan. The child can read and search workspace files but cannot modify anything. Use it for focused research without editing; it returns concise text only. Set background=true to keep working while it runs — the findings then arrive later as a <background-result> message. The main agent remains responsible for all file changes and the final answer."
        }
        if !AgentSkillTool.availableSkills(skills).isEmpty, localToolNames.contains(AgentSkillTool.name) {
            section += "\n\n" + AgentSkillTool.indexSection(for: skills)
        }
        if localToolNames.contains(AgentQuestionTool.name) {
            section += AgentQuestionTool.promptSection
        }
        if localToolNames.contains(AgentTodoTool.name) {
            section += AgentTodoTool.promptSection
        }
        if localToolNames.contains(AgentHistorySearchTool.name) {
            section += AgentHistorySearchTool.promptSection
        }
        if localToolNames.contains(AgentWebSearch.toolName) {
            section += AgentWebSearch.promptSection
        }
        if localToolNames.contains(MCPAgentToolSession.listResourcesToolName) {
            section += MCPAgentToolSession.resourcesPromptSection
        }
        return section
    }

    private func emit(_ line: String) async {
        guard let onOutput else { return }
        await MainActor.run { onOutput(line) }
    }

    /// Canonical tool name after applying the alias map (bash → terminal, …).
    func canonicalToolName(_ name: String) -> String {
        AgentToolArgumentRepair.canonicalToolName(name, known: Set(specs.map(\.name)))
    }

    /// Background subagent findings that finished since the last call. Injected
    /// into the parent conversation as a `<background-result>` user message.
    func drainBackgroundResults() -> [String] {
        backgroundLock.lock()
        let ready = backgroundResults
        backgroundResults.removeAll()
        backgroundLock.unlock()
        return ready.map { entry in
            "<background-result kind=\"subagent\" id=\"\(entry.id)\">\n\(entry.result.forModel)\n</background-result>"
        }
    }

    /// True while any background subagent is still running.
    var hasPendingBackgroundWork: Bool {
        backgroundLock.lock()
        let pending = !backgroundTasks.isEmpty
        backgroundLock.unlock()
        return pending
    }

    func execute(_ rawCall: AgentToolCall) async -> AgentWorkspaceToolResult {
        let known = Set(specs.map(\.name))
        let repair = AgentToolArgumentRepair.repair(
            arguments: rawCall.arguments,
            spec: specs.first { $0.name == rawCall.name } ?? specs.first { $0.name == AgentToolArgumentRepair.canonicalToolName(rawCall.name, known: known) },
            toolName: rawCall.name,
            known: known
        )
        let call = AgentToolCall(id: rawCall.id, name: repair.toolName, arguments: repair.arguments)
        if repair.changed, let note = repair.note {
            await emit(note)
        }
        let parsedArgs: [String: Any] = {
            guard let data = call.arguments.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return object
        }()
        let permission = AgentPermissionRules.evaluate(
            toolName: call.name,
            arguments: parsedArgs,
            projectFolder: hookProjectFolder,
            isMCPTool: mcpToolNames.contains(call.name),
            isWorkspaceTool: workspaceToolNames.contains(call.name) || subagentToolNames.contains(call.name) || localToolNames.contains(call.name),
            isTerminalTool: terminalToolNames.contains(call.name)
        )
        switch permission {
        case .deny(let ruleName):
            let message = "Blocked by permission rule “\(ruleName)” for \(call.name). Change or disable the rule in Settings → Automation → Permission rules."
            await emit(message)
            return AgentWorkspaceToolResult(text: message, isError: true, terminalFailure: .approvalNotGranted)
        case .allow(let ruleName):
            if let ruleName { await emit("Permission rule “\(ruleName)” allowed \(call.name).") }
        case .ask:
            break
        }
        let preHooks = await AgentHookRunner.runHooks(event: .preToolUse, toolName: call.name, toolArguments: call.arguments, projectFolder: hookProjectFolder, projectName: hookProjectName, hooks: hooks)
        for result in preHooks {
            await emit("Hook “\(result.hookName)” (\(result.exitCode == 0 ? "ok" : "exit \(result.exitCode)")" + (result.timedOut ? ", timed out" : "") + "): " + result.message)
            if result.blocked {
                return AgentWorkspaceToolResult(text: "Blocked by PreToolUse hook “\(result.hookName)”: \(result.message)", isError: true)
            }
        }
        var result: AgentWorkspaceToolResult
        if let local = await executeLocal(call, arguments: parsedArgs, repaired: repair.changed ? repair.note : nil) {
            result = local
        } else if call.name == AgentSubagentTool.name, let subagentRunner {
            let task = (parsedArgs["task"] as? String) ?? ""
            let focus = (parsedArgs["focus"] as? String) ?? ""
            let background = (parsedArgs["background"] as? Bool) ?? false
            if background {
                result = startBackgroundSubagent(task: task, focus: focus, runner: subagentRunner)
            } else {
                let combined = focus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? task : task + "\nFocus: " + focus
                result = await subagentRunner(combined, focus, false)
            }
        } else if terminalToolNames.contains(call.name), let terminal {
            result = await terminal.execute(call)
        } else if mcpToolNames.contains(call.name), let mcp {
            result = await mcp.execute(call)
        } else if workspaceToolNames.contains(call.name), let workspace {
            result = await workspace.execute(call)
        } else {
            result = AgentWorkspaceToolResult(text: "Unknown workspace/MCP/terminal tool: \(call.name)", isError: true)
        }
        if let note = repair.note, repair.changed, !result.isError {
            result = AgentWorkspaceToolResult(text: result.text + "\n\nNote: " + note, isError: result.isError, terminalFailure: result.terminalFailure, attachments: result.attachments)
        }
        if !result.isError, let workspace, Self.checkpointToolNames.contains(call.name),
           let manifest = workspace.currentBackupManifest() {
            AgentCheckpointStore.recordTool(
                projectFolder: workspace.rootURL,
                toolName: call.name,
                summary: call.arguments,
                manifest: manifest,
                output: result.text
            )
        }
        let postHooks = await AgentHookRunner.runHooks(event: .postToolUse, toolName: call.name, toolArguments: call.arguments, projectFolder: hookProjectFolder, projectName: hookProjectName, toolResultText: result.text, hooks: hooks)
        var extra = ""
        for hookResult in postHooks {
            await emit("Hook “\(hookResult.hookName)” (\(hookResult.exitCode == 0 ? "ok" : "exit \(hookResult.exitCode)")" + (hookResult.timedOut ? ", timed out" : "") + "): " + hookResult.message)
            if !hookResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hookResult.exitCode != 0 {
                extra += "\n\nPostToolUse hook “\(hookResult.hookName)” output:\n" + hookResult.message
            }
        }
        if !extra.isEmpty {
            return AgentWorkspaceToolResult(text: result.text + extra, isError: result.isError, terminalFailure: result.terminalFailure, attachments: result.attachments)
        }
        return result
    }

    // MARK: - Local tools

    private func executeLocal(_ call: AgentToolCall, arguments: [String: Any], repaired: String?) async -> AgentWorkspaceToolResult? {
        guard localToolNames.contains(call.name) else { return nil }
        switch call.name {
        case AgentSkillTool.name:
            let query = (arguments["name"] as? String) ?? (arguments["id"] as? String) ?? (arguments["skill"] as? String) ?? ""
            guard let skill = AgentSkillTool.load(query, from: skills) else {
                let ids = AgentSkillTool.availableSkills(skills).map(\.id).joined(separator: ", ")
                return AgentWorkspaceToolResult(text: "Unknown skill “\(query)”. Available skills: \(ids).", isError: true)
            }
            await emit("Skill loaded: \(skill.name) (\(skill.instructions.count) characters).")
            return AgentWorkspaceToolResult(text: "Skill: \(skill.name) (/\(skill.id))\n\n\(skill.instructions)", isError: false)

        case AgentQuestionTool.name:
            guard allowsQuestions else {
                return AgentWorkspaceToolResult(text: "Questions are disabled in this run (autonomous mode). Decide using sensible defaults and continue.", isError: true)
            }
            let questions = AgentQuestionTool.parseQuestions(from: arguments)
            guard !questions.isEmpty else {
                return AgentWorkspaceToolResult(text: "ask_user requires at least one question.", isError: true)
            }
            await emit("The AI is asking \(questions.count) question\(questions.count == 1 ? "" : "s")…")
            let answers = await MainActor.run { AgentQuestionPrompt.request(questions) }
            guard let answers else {
                return AgentWorkspaceToolResult(text: "The user dismissed the questions without answering. Continue with sensible defaults and say what you assumed.", isError: false)
            }
            await emit("User answered: " + answers.map { "\($0.question): \($0.answers.joined(separator: ", "))" }.joined(separator: " | "))
            return AgentWorkspaceToolResult(text: "User answers: " + AgentQuestionTool.format(questions: questions, answers: answers), isError: false)

        case AgentTodoTool.name:
            let items = AgentTodoStore.parse(arguments)
            guard !items.isEmpty else {
                return AgentWorkspaceToolResult(text: "update_todos requires at least one item with content and status.", isError: true)
            }
            if let folder = hookProjectFolder ?? workspace?.rootURL {
                AgentTodoStore.save(items, folder: folder)
            }
            await emit(AgentTodoStore.formattedLine(items))
            return AgentWorkspaceToolResult(text: "Working plan updated:\n" + AgentTodoStore.checklist(items), isError: false)

        case AgentHistorySearchTool.name:
            let query = (arguments["query"] as? String) ?? ""
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return AgentWorkspaceToolResult(text: "search_past_sessions requires a query.", isError: true)
            }
            let limit = (arguments["limit"] as? Int) ?? 5
            return AgentHistorySearchTool.run(query: query, limit: limit)

        case AgentWebSearch.toolName:
            let query = (arguments["query"] as? String) ?? ""
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return AgentWorkspaceToolResult(text: "websearch requires a query.", isError: true)
            }
            let maxResults = (arguments["max_results"] as? Int) ?? AgentWebSearch.maxResults
            await emit("Web search: \(query.prefix(120))")
            do {
                let results = try await AgentWebSearch.search(query: query, maxResults: maxResults)
                return AgentWorkspaceToolResult(text: AgentWebSearch.format(results), isError: false)
            } catch {
                return AgentWorkspaceToolResult(text: "Web search failed: \(error.localizedDescription)", isError: true)
            }

        case MCPAgentToolSession.listResourcesToolName:
            guard let mcp else { return AgentWorkspaceToolResult(text: "MCP is not enabled for this run.", isError: true) }
            let server = arguments["server"] as? String
            return await mcp.listResources(serverName: server)

        case MCPAgentToolSession.readResourceToolName:
            guard let mcp else { return AgentWorkspaceToolResult(text: "MCP is not enabled for this run.", isError: true) }
            let uri = (arguments["uri"] as? String) ?? ""
            guard !uri.isEmpty else { return AgentWorkspaceToolResult(text: "read_mcp_resource requires a uri.", isError: true) }
            return await mcp.readResource(uri: uri, serverName: arguments["server"] as? String)

        default:
            return nil
        }
    }

    // MARK: - Background subagents

    private func startBackgroundSubagent(task: String, focus: String, runner: @escaping (String, String, Bool) async -> AgentWorkspaceToolResult) -> AgentWorkspaceToolResult {
        let cleaned = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 3 else {
            return AgentWorkspaceToolResult(text: "delegate_subagent requires a non-empty task.", isError: true)
        }
        backgroundLock.lock()
        if closed {
            backgroundLock.unlock()
            return AgentWorkspaceToolResult(text: "The run is closing; cannot start a background subagent.", isError: true)
        }
        backgroundCounter += 1
        let id = "subagent-\(backgroundCounter)"
        let job = Task { [weak self] in
            let result = await runner(cleaned, focus, true)
            guard let self else { return }
            self.backgroundLock.lock()
            self.backgroundTasks.removeValue(forKey: id)
            self.backgroundResults.append((id, result))
            self.backgroundLock.unlock()
        }
        backgroundTasks[id] = job
        backgroundLock.unlock()
        return AgentWorkspaceToolResult(
            text: "The subagent is working in the background (id: \(id)). Its findings will arrive automatically as a <background-result> message when it finishes. Do not poll or duplicate its work; continue with non-overlapping steps or end your turn.",
            isError: false
        )
    }

    /// Stops local stdio MCP processes, the terminal shell/background process
    /// groups and any running background subagents.
    func close() {
        backgroundLock.lock()
        closed = true
        let jobs = Array(backgroundTasks.values)
        backgroundTasks.removeAll()
        backgroundResults.removeAll()
        backgroundLock.unlock()
        for job in jobs { job.cancel() }
        terminal?.close()
        mcp?.close()
    }
}
