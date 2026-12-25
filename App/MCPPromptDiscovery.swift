import Foundation

struct MCPPromptArgument: Equatable, Identifiable {
    let name: String
    let description: String
    let required: Bool
    var id: String { name }
}

struct MCPPromptInfo: Equatable, Identifiable {
    let name: String
    let description: String
    let arguments: [MCPPromptArgument]
    var id: String { name }
}

/// Discovers MCP `prompts/list` entries and fetches a prompt's rendered text
/// with `prompts/get`. Works for remote HTTP and on-demand local stdio servers.
enum MCPPromptDiscovery {
    static func discover(server: MCPServerConfig) async throws -> [MCPPromptInfo] {
        if server.isStdio {
            let client = try MCPStdioClient(server: server)
            defer { client.close() }
            return try await client.connectForPrompts()
        }
        let token = SettingsDatabase.token(account: server.tokenAccount)
        let client = try MCPHTTPClient(server: server, token: token)
        return try await client.connectForPrompts()
    }

    static func render(server: MCPServerConfig, name: String, arguments: [String: String]) async throws -> String {
        if server.isStdio {
            let client = try MCPStdioClient(server: server)
            defer { client.close() }
            _ = try await client.connectForPrompts()
            return try await client.getPrompt(name: name, arguments: arguments)
        }
        let token = SettingsDatabase.token(account: server.tokenAccount)
        let client = try MCPHTTPClient(server: server, token: token)
        _ = try await client.connectForPrompts()
        return try await client.getPrompt(name: name, arguments: arguments)
    }

    static func parsePrompts(_ object: [String: Any]) -> [MCPPromptInfo] {
        let result = object["result"] as? [String: Any]
        let prompts = result?["prompts"] as? [[String: Any]] ?? []
        return prompts.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let description = (item["description"] as? String) ?? ""
            let rawArgs = item["arguments"] as? [[String: Any]] ?? []
            let args = rawArgs.compactMap { arg -> MCPPromptArgument? in
                guard let argName = arg["name"] as? String, !argName.isEmpty else { return nil }
                return MCPPromptArgument(
                    name: argName,
                    description: (arg["description"] as? String) ?? "",
                    required: (arg["required"] as? Bool) ?? false
                )
            }
            return MCPPromptInfo(name: name, description: description, arguments: args)
        }
    }

    static func renderPromptText(_ object: [String: Any]) -> String {
        let result = object["result"] as? [String: Any]
        let messages = result?["messages"] as? [[String: Any]] ?? []
        var parts: [String] = []
        for message in messages {
            let content = message["content"] as? [String: Any]
            if let text = content?["text"] as? String, !text.isEmpty {
                parts.append(text)
            } else if let text = message["content"] as? String, !text.isEmpty {
                parts.append(text)
            }
        }
        if parts.isEmpty, let description = result?["description"] as? String {
            parts.append(description)
        }
        return parts.joined(separator: "\n\n")
    }

    /// Converts a discovered prompt into a reusable slash command template.
    static func slashCommand(from prompt: MCPPromptInfo, server: MCPServerConfig) -> AgentSlashCommand {
        let baseName = AgentSlashCommandStore.normalizedName("mcp-\(server.id)-\(prompt.name)")
        var template = "MCP prompt \(prompt.name) from \(server.name)."
        if !prompt.description.isEmpty { template += " \(prompt.description)" }
        if prompt.arguments.isEmpty {
            if !prompt.description.isEmpty { template += "\n\nUse the prompt instructions above." }
            template += "\n\nAdditional instructions: $ARGUMENTS"
        } else {
            template += "\n\nArguments:"
            for arg in prompt.arguments {
                template += "\n- \(arg.name)\(arg.required ? " (required)" : ""): \(arg.description)"
            }
            template += "\n\nFill these arguments from the user's request:\n$ARGUMENTS"
        }
        return AgentSlashCommand(name: baseName, description: "MCP prompt \(prompt.name) from \(server.name)", template: template, enabled: true, builtIn: true)
    }
}
