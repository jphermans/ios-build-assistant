import Foundation

/// Schema-guided repair of tool arguments produced by weaker or local models
/// (Ollama, LM Studio, Apple Foundation Models, cheap gateways). Inspired by
/// opencode's `plugin/tool-input-repair.ts`: only unambiguous repairs are
/// applied, required fields are never invented, and every repair is reported
/// so the model can be told how to call the tool correctly next time.
enum AgentToolArgumentRepair {
    struct Outcome: Equatable {
        let arguments: String
        let toolName: String
        let repairs: [String]
        var changed: Bool { !repairs.isEmpty }
        var note: String? {
            guard changed else { return nil }
            return "Repaired tool arguments for \(toolName): " + repairs.joined(separator: "; ") + ". Next time pass JSON that matches the tool schema exactly."
        }
    }

    /// Names models carry over from other harnesses, used only when no tool
    /// with that name exists and the alias target does.
    static let aliases: [String: String] = [
        "bash": "terminal", "shell": "terminal", "execute": "terminal", "run_command": "terminal",
        "grep": "search_files", "search": "search_files",
        "glob": "glob_files",
        "ls": "list_directory", "list": "list_directory",
        "read": "read_file", "readFile": "read_file",
        "write": "write_file", "writeFile": "write_file",
        "edit": "edit_file", "str_replace": "edit_file",
        "todowrite": "update_todos", "todo": "update_todos", "todos": "update_todos",
        "question": "ask_user", "ask": "ask_user",
        "websearch": "websearch",
    ]

    /// Returns the canonical tool name when `name` is an alias of a known tool
    /// and no tool named `name` exists. Returns `name` otherwise.
    static func canonicalToolName(_ name: String, known: Set<String>) -> String {
        if known.contains(name) { return name }
        let lower = name.lowercased()
        if known.contains(lower) { return lower }
        if let alias = aliases[name] ?? aliases[lower], known.contains(alias) { return alias }
        return name
    }

    /// Repairs the raw JSON arguments string for a tool call.
    static func repair(arguments raw: String, spec: AgentToolSpec?, toolName: String, known: Set<String>) -> Outcome {
        let canonical = canonicalToolName(toolName, known: known)
        var repairs: [String] = []
        if canonical != toolName { repairs.append("tool renamed \(toolName) → \(canonical)") }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Outcome(arguments: "{}", toolName: canonical, repairs: repairs)
        }
        var (value, parseNotes) = parseLoose(trimmed)
        repairs.append(contentsOf: parseNotes)
        guard let schema = spec?.parameters else {
            if let dictionary = value as? [String: Any],
               let encoded = encode(dictionary) {
                return Outcome(arguments: encoded, toolName: canonical, repairs: repairs)
            }
            return Outcome(arguments: raw, toolName: canonical, repairs: repairs)
        }
        if schema["type"] as? String == "object", value != nil {
            value = repair(value, schema: schema, path: "", repairs: &repairs, depth: 0)
        }
        if let dictionary = value as? [String: Any], let encoded = encode(dictionary) {
            return Outcome(arguments: encoded, toolName: canonical, repairs: repairs)
        }
        if let string = value as? String, let parsed = parseJSONObject(string) {
            var repaired: Any = parsed
            if schema["type"] as? String == "object" {
                repaired = repair(parsed, schema: schema, path: "", repairs: &repairs, depth: 0)
            }
            if let dictionary = repaired as? [String: Any], let encoded = encode(dictionary) {
                return Outcome(arguments: encoded, toolName: canonical, repairs: repairs)
            }
        }
        return Outcome(arguments: raw, toolName: canonical, repairs: repairs)
    }

    // MARK: - Loose parsing

    private static func stripFences(_ text: String) -> (String, Bool) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("```") {
            // Drop the first fence line (```json or ```) and a trailing fence.
            if let newline = value.firstIndex(of: "\n") {
                value = String(value[value.index(after: newline)...])
            } else {
                value = String(value.dropFirst(3))
            }
            if let range = value.range(of: "```", options: .backwards) {
                value = String(value[..<range.lowerBound])
            }
            return (value.trimmingCharacters(in: .whitespacesAndNewlines), true)
        }
        return (value, false)
    }

    private static func removeTrailingCommas(_ text: String) -> (String, Bool) {
        guard let regex = try? NSRegularExpression(pattern: ",\\s*([}\\]])") else { return (text, false) }
        let ns = text as NSString
        let matches = regex.numberOfMatches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches > 0 else { return (text, false) }
        let cleaned = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "$1")
        return (cleaned, true)
    }

    private static func parseJSONObject(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private static func parseLoose(_ text: String) -> (Any?, [String]) {
        var notes: [String] = []
        var candidate = text
        if let value = parseJSONObject(candidate) {
            return (value, notes)
        }
        let (unfenced, didStrip) = stripFences(candidate)
        if didStrip {
            candidate = unfenced
            if let value = parseJSONObject(candidate) {
                notes.append("removed markdown code fences")
                return (value, notes)
            }
        }
        let (noCommas, didTrimCommas) = removeTrailingCommas(candidate)
        if didTrimCommas, let value = parseJSONObject(noCommas) {
            notes.append("removed trailing commas")
            return (value, notes)
        }
        // A JSON string containing the real object (stringified root).
        if candidate.hasPrefix("\""), let unquoted = parseJSONObject(candidate) as? String {
            let inner = unquoted.trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = parseJSONObject(inner) {
                notes.append("unwrapped stringified JSON object")
                return (value, notes)
            }
        }
        return (nil, notes)
    }

    private static func encode(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    // MARK: - Schema-guided coercion

    private static func repair(_ value: Any?, schema: [String: Any], path: String, repairs: inout [String], depth: Int) -> Any? {
        guard depth < 6 else { return value }
        let type = schema["type"] as? String
        let label = path.isEmpty ? "arguments" : path
        guard let value else { return nil }

        switch type {
        case "object":
            var dictionary: [String: Any]
            if let existing = value as? [String: Any] {
                dictionary = existing
            } else if let string = value as? String, let parsed = parseJSONObject(string) as? [String: Any] {
                repairs.append("parsed stringified object at \(label)")
                dictionary = parsed
            } else {
                return value
            }
            let properties = schema["properties"] as? [String: Any] ?? [:]
            let required = Set(schema["required"] as? [String] ?? [])
            let closed = (schema["additionalProperties"] as? Bool) == false
            if closed {
                for key in Array(dictionary.keys).sorted() where properties[key] == nil {
                    dictionary.removeValue(forKey: key)
                    repairs.append("dropped unknown key \(join(path, key))")
                }
            }
            for (key, rawValue) in Array(dictionary) {
                let childPath = join(path, key)
                if rawValue is NSNull {
                    if !required.contains(key) && properties[key] != nil {
                        dictionary.removeValue(forKey: key)
                        repairs.append("removed null optional \(childPath)")
                    }
                    continue
                }
                guard let propertySchema = properties[key] as? [String: Any] else { continue }
                if let repaired = repair(rawValue, schema: propertySchema, path: childPath, repairs: &repairs, depth: depth + 1) {
                    dictionary[key] = repaired
                }
            }
            return dictionary

        case "array":
            var items: [Any]
            if let existing = value as? [Any] {
                items = existing
            } else if let string = value as? String, let parsed = parseJSONObject(string) as? [Any] {
                repairs.append("parsed stringified array at \(label)")
                items = parsed
            } else if let itemSchema = schema["items"] as? [String: Any], canCoerceScalar(value, to: itemSchema) {
                repairs.append("wrapped scalar into array at \(label)")
                items = [value]
            } else {
                return value
            }
            guard let itemSchema = schema["items"] as? [String: Any] else { return items }
            items = items.enumerated().map { index, item in
                repair(item, schema: itemSchema, path: "\(label)[\(index)]", repairs: &repairs, depth: depth + 1) ?? item
            }
            return items

        case "integer", "number":
            if let number = value as? NSNumber, !(value is Bool) {
                if type == "integer", number.doubleValue != number.doubleValue.rounded() {
                    return number
                }
                return number
            }
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if let double = Double(trimmed) {
                    repairs.append("coerced string \"\(trimmed)\" to \(type) at \(label)")
                    if type == "integer" { return Int(double) }
                    return double
                }
            }
            return value

        case "boolean":
            if let bool = value as? Bool { return bool }
            if let number = value as? NSNumber {
                if number.intValue == 0 || number.intValue == 1 {
                    repairs.append("coerced number \(number.intValue) to boolean at \(label)")
                    return number.intValue == 1
                }
                return value
            }
            if let string = value as? String {
                let lower = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["true", "yes", "1"].contains(lower) {
                    repairs.append("coerced string \"\(string)\" to boolean at \(label)")
                    return true
                }
                if ["false", "no", "0"].contains(lower) {
                    repairs.append("coerced string \"\(string)\" to boolean at \(label)")
                    return false
                }
            }
            return value

        case "string":
            if value is String { return value }
            if let number = value as? NSNumber, !(value is Bool) {
                repairs.append("coerced number \(number) to string at \(label)")
                return number.stringValue
            }
            if let bool = value as? Bool {
                repairs.append("coerced boolean \(bool) to string at \(label)")
                return bool ? "true" : "false"
            }
            return value

        default:
            return value
        }
    }

    private static func canCoerceScalar(_ value: Any, to schema: [String: Any]) -> Bool {
        guard let type = schema["type"] as? String else { return false }
        switch type {
        case "integer", "number":
            if let string = value as? String { return Double(string.trimmingCharacters(in: .whitespacesAndNewlines)) != nil }
            return value is NSNumber || value is Bool
        case "boolean":
            if let string = value as? String { return ["true", "false", "yes", "no", "1", "0"].contains(string.lowercased()) }
            return value is NSNumber
        case "string":
            return value is NSNumber || value is Bool
        default:
            return false
        }
    }

    private static func join(_ path: String, _ key: String) -> String {
        path.isEmpty ? key : "\(path).\(key)"
    }
}
