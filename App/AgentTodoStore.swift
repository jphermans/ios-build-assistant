import Foundation

/// The agent's working plan (opencode's todo tool): the model sends the full
/// list on every call, replacing the previous one. Stored per project in the
/// SQLite settings table so a stopped run can be resumed or inspected.
struct AgentTodoItem: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var content: String
    var status: String  // pending | in_progress | completed

    var isDone: Bool { status == "completed" }
}

enum AgentTodoStatus: String, CaseIterable {
    case pending
    case inProgress = "in_progress"
    case completed

    var label: String {
        switch self {
        case .pending: return "pending"
        case .inProgress: return "in_progress"
        case .completed: return "completed"
        }
    }
}

enum AgentTodoStore {
    static let keyPrefix = "agent.todos.v1."

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: folder)
    }

    static func load(folder: URL) -> [AgentTodoItem] {
        guard let data = SettingsDatabase.data(forKey: key(for: folder)) else { return [] }
        return (try? JSONDecoder().decode([AgentTodoItem].self, from: data)) ?? []
    }

    static func save(_ items: [AgentTodoItem], folder: URL) {
        if let data = try? JSONEncoder().encode(items) {
            SettingsDatabase.set(data, forKey: key(for: folder))
        }
    }

    static func clear(folder: URL) {
        SettingsDatabase.remove(forKey: key(for: folder))
    }

    static func parse(_ args: [String: Any]) -> [AgentTodoItem] {
        let raw = (args["todos"] as? [[String: Any]]) ?? []
        return raw.prefix(40).compactMap { item in
            guard let content = item["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let rawStatus = (item["status"] as? String)?.lowercased() ?? "pending"
            let status: AgentTodoStatus
            switch rawStatus {
            case "completed", "done": status = .completed
            case "in_progress", "active", "doing", "in-progress": status = .inProgress
            default: status = .pending
            }
            let id = (item["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            return AgentTodoItem(id: id, content: content.trimmingCharacters(in: .whitespacesAndNewlines), status: status.rawValue)
        }
    }

    static func formattedLine(_ items: [AgentTodoItem]) -> String {
        let done = items.filter(\.isDone).count
        let current = items.first { $0.status == AgentTodoStatus.inProgress.rawValue }
        let currentText = current.map { " — now: \($0.content)" } ?? ""
        return "Working plan: \(done)/\(items.count) done\(currentText)"
    }

    static func checklist(_ items: [AgentTodoItem]) -> String {
        items.map { item in
            let box: String
            if item.isDone { box = "[x]" } else if item.status == AgentTodoStatus.inProgress.rawValue { box = "[~]" } else { box = "[ ]" }
            return "\(box) \(item.content)"
        }.joined(separator: "\n")
    }
}

enum AgentTodoTool {
    static let name = "update_todos"

    static let promptSection = """

    === WORKING PLAN (TODO) ===
    For tasks with 3 or more distinct steps, call `update_todos` with the full list (it replaces the previous list). Statuses are "pending", "in_progress" and "completed". Mark items in_progress when you start them and completed as soon as they are actually done; only call it when the list changes. The user sees it in the live log.
    """

    static func spec() -> AgentToolSpec {
        AgentToolSpec(
            name: name,
            description: "Create or replace the working plan for this run. Send the full list every time with each item's content and status (pending, in_progress, completed). Use for tasks with 3+ steps; skip for simple single-step requests.",
            parameters: [
                "type": "object",
                "properties": [
                    "todos": [
                        "type": "array",
                        "description": "The complete todo list.",
                        "items": [
                            "type": "object",
                            "properties": [
                                "id": ["type": "string", "description": "Stable item id from a previous call, optional."],
                                "content": ["type": "string", "description": "What to do."],
                                "status": ["type": "string", "enum": ["pending", "in_progress", "completed"], "description": "Current status."],
                            ],
                            "required": ["content", "status"],
                            "additionalProperties": false,
                        ],
                    ],
                ],
                "required": ["todos"],
                "additionalProperties": false,
            ]
        )
    }
}
