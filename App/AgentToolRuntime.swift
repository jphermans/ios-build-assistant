import Foundation

/// Combines Phase 1 workspace tools and Phase 2 opt-in MCP tools behind one
/// tool loop used by Create with AI, Edit with AI and Fix with AI.
final class AgentToolRuntime {
    let workspace: AgentWorkspaceSession?
    let mcp: MCPAgentToolSession?
    private let specs: [AgentToolSpec]
    private let mcpToolNames: Set<String>

    init(workspace: AgentWorkspaceSession?, mcp: MCPAgentToolSession?) {
        self.workspace = workspace
        self.mcp = mcp
        let workspaceSpecs = workspace?.toolSpecs() ?? []
        let mcpSpecs = mcp?.toolSpecs() ?? []
        self.specs = workspaceSpecs + mcpSpecs
        self.mcpToolNames = Set(mcpSpecs.map(\.name))
    }

    var toolSpecs: [AgentToolSpec] { specs }
    var hasTools: Bool { !specs.isEmpty }

    func promptSection() -> String {
        var section = ""
        if let workspace {
            section += AgentWorkspaceSession.promptSection(rootURL: workspace.rootURL)
        }
        if mcp != nil {
            section += MCPAgentToolSession.promptSection()
        }
        return section
    }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        if mcpToolNames.contains(call.name), let mcp {
            return await mcp.execute(call)
        }
        if let workspace {
            return await workspace.execute(call)
        }
        return AgentWorkspaceToolResult(text: "Unknown workspace/MCP tool: \(call.name)", isError: true)
    }

    /// Stops local stdio MCP processes; workspace sessions need no teardown.
    func close() {
        mcp?.close()
    }
}
