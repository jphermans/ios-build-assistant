import Foundation

/// MCP resources (documents, records and template-addressed items exposed by
/// MCP servers) so the coding agent can list and read them like opencode's
/// `list_mcp_resources` / `read_mcp_resource` tools.
struct MCPResourceInfo: Equatable {
    let uri: String
    let name: String
    let description: String
    let mimeType: String

    var line: String {
        var parts = [uri]
        if !name.isEmpty { parts.append("— \(name)") }
        if !description.isEmpty { parts.append(": \(description.prefix(140))") }
        if !mimeType.isEmpty { parts.append("(\(mimeType))") }
        return parts.joined(separator: " ")
    }
}

struct MCPResourceTemplate: Equatable {
    let uriTemplate: String
    let name: String
    let description: String
}

enum MCPResourceDiscovery {
    static func parseResources(_ object: [String: Any]) -> [MCPResourceInfo] {
        let result = object["result"] as? [String: Any]
        let items = result?["resources"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let uri = item["uri"] as? String, !uri.isEmpty else { return nil }
            return MCPResourceInfo(
                uri: uri,
                name: (item["name"] as? String) ?? "",
                description: (item["description"] as? String) ?? "",
                mimeType: (item["mimeType"] as? String) ?? (item["mime_type"] as? String) ?? ""
            )
        }
    }

    static func parseTemplates(_ object: [String: Any]) -> [MCPResourceTemplate] {
        let result = object["result"] as? [String: Any]
        let items = result?["resourceTemplates"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let template = item["uriTemplate"] as? String, !template.isEmpty else { return nil }
            return MCPResourceTemplate(
                uriTemplate: template,
                name: (item["name"] as? String) ?? "",
                description: (item["description"] as? String) ?? ""
            )
        }
    }

    /// Renders `resources/read` content blocks (text or blob) to a bounded string.
    static func renderContents(_ object: [String: Any], maxChars: Int = 20_000) -> String {
        let result = object["result"] as? [String: Any]
        let contents = result?["contents"] as? [[String: Any]] ?? []
        var parts: [String] = []
        for item in contents {
            let uri = (item["uri"] as? String) ?? ""
            let mime = (item["mimeType"] as? String) ?? (item["mime_type"] as? String) ?? ""
            if let text = item["text"] as? String {
                parts.append("[\(uri)\(mime.isEmpty ? "" : " · \(mime)")]\n\(text)")
            } else if let blob = item["blob"] as? String {
                parts.append("[\(uri)\(mime.isEmpty ? "" : " · \(mime)")] binary content (\(blob.count * 3 / 4) bytes) omitted")
            }
        }
        let joined = parts.joined(separator: "\n\n")
        return joined.count > maxChars ? String(joined.prefix(maxChars)) + "\n… truncated" : joined
    }
}
