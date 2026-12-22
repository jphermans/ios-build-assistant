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

    init(workspace: AgentWorkspaceSession?, mcp: MCPAgentToolSession?, terminal: AgentTerminalSession? = nil) {
        self.workspace = workspace
        self.mcp = mcp
        self.terminal = terminal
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

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        if terminalToolNames.contains(call.name), let terminal {
            return await terminal.execute(call)
        }
        if mcpToolNames.contains(call.name), let mcp {
            return await mcp.execute(call)
        }
        if workspaceToolNames.contains(call.name), let workspace {
            return await workspace.execute(call)
        }
        return AgentWorkspaceToolResult(text: "Unknown workspace/MCP/terminal tool: \(call.name)", isError: true)
    }

    /// Stops local stdio MCP processes and the terminal shell/background process
    /// groups; workspace sessions need no teardown.
    func close() {
        terminal?.close()
        mcp?.close()
    }
}
