import Foundation

// Moved from MCPServers.swift — unchanged type, split for maintainability.
enum MCPDiagnostics {
    /// Connects to a server, initializes MCP, lists its tools and returns a
    /// human-readable status. Used by the MCP Servers settings Test button.
    static func test(server: MCPServerConfig, token: String?, session: URLSession? = nil) async throws -> String {
        if server.isStdio {
            guard server.hasEndpoint else {
                throw MCPClientError("Enter a local command for \(server.name) (for example xcrun, npx or uvx).")
            }
            let client = try MCPStdioClient(server: server)
            defer { client.close() }
            let tools = try await client.connect()
            client.close()
            if tools.isEmpty { return "Connected (local stdio) — 0 tools reported. Process stopped." }
            return "Connected (local stdio) — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(tools.map(\.name).joined(separator: ", ")). Process stopped."
        }
        let resolvedToken = await MCPStore.effectiveToken(for: server, session: session) ?? token
        if server.isGitHub {
            let trimmed = resolvedToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                throw MCPClientError("GitHub Personal Access Token is required for GitHub MCP. Create a token at github.com/settings/tokens, save it under GitHub Personal Access Token in Settings → MCP, then press Test.")
            }
        }
        let client = try MCPHTTPClient(server: server, token: resolvedToken, session: session)
        let tools = try await client.connect()
        if tools.isEmpty { return "Connected — 0 tools reported." }
        return "Connected — \(tools.count) tool\(tools.count == 1 ? "" : "s"): \(tools.map(\.name).joined(separator: ", "))"
    }
}
