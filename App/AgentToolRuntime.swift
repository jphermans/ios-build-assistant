import Foundation

/// Combines Phase 1 workspace tools, Phase 2 opt-in MCP tools and the Phase 3
/// optional persistent terminal behind one tool loop used by Create with AI,
/// Edit with AI and Fix with AI.
final class AgentToolRuntime {
    let workspace: AgentWorkspaceSession?
    let mcp: MCPAgentToolSession?
    let terminal: AgentTerminalSession?
    private let specs: [AgentToolSpec]
    private let mcpToolNames: Set<String>
    private let terminalToolNames: Set<String>
    private let workspaceToolNames: Set<String>
    private let hookProjectFolder: URL?
    private let hookProjectName: String
    private let hooks: [AgentHook]
    private let onOutput: (@MainActor (String) -> Void)?

    init(workspace: AgentWorkspaceSession?, mcp: MCPAgentToolSession?, terminal: AgentTerminalSession? = nil, hookProjectFolder: URL? = nil, hookProjectName: String = "", hooks: [AgentHook]? = nil, onOutput: (@MainActor (String) -> Void)? = nil) {
        self.workspace = workspace
        self.mcp = mcp
        self.terminal = terminal
        self.hookProjectFolder = hookProjectFolder
        self.hookProjectName = hookProjectName
        self.hooks = hooks ?? AgentHooksStore.load()
        self.onOutput = onOutput
        let workspaceSpecs = workspace?.toolSpecs() ?? []
        let mcpSpecs = mcp?.toolSpecs() ?? []
        let terminalSpecs = terminal?.toolSpecs() ?? []
        self.specs = workspaceSpecs + mcpSpecs + terminalSpecs
        self.workspaceToolNames = Set(workspaceSpecs.map(\.name))
        self.mcpToolNames = Set(mcpSpecs.map(\.name))
        self.terminalToolNames = Set(terminalSpecs.map(\.name))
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
        return section
    }

    private func emit(_ line: String) async {
        guard let onOutput else { return }
        await MainActor.run { onOutput(line) }
    }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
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
            isWorkspaceTool: workspaceToolNames.contains(call.name),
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
        let result: AgentWorkspaceToolResult
        if terminalToolNames.contains(call.name), let terminal {
            result = await terminal.execute(call)
        } else if mcpToolNames.contains(call.name), let mcp {
            result = await mcp.execute(call)
        } else if workspaceToolNames.contains(call.name), let workspace {
            result = await workspace.execute(call)
        } else {
            result = AgentWorkspaceToolResult(text: "Unknown workspace/MCP/terminal tool: \(call.name)", isError: true)
        }
        if !result.isError, let workspace, ["create_folder", "write_file", "move_path", "delete_path"].contains(call.name),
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
            return AgentWorkspaceToolResult(text: result.text + extra, isError: result.isError, terminalFailure: result.terminalFailure)
        }
        return result
    }

    /// Stops local stdio MCP processes and the terminal shell/background process
    /// groups; workspace sessions need no teardown.
    func close() {
        terminal?.close()
        mcp?.close()
    }
}
