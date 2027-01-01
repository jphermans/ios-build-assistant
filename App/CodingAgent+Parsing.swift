import Foundation

// Moved from CodingAgent.swift — same type, split for maintainability.
extension CodingAgent {
    static func summarizeToolArguments(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let args = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return raw.isEmpty ? "" : "(…)"
        }
        var parts: [String] = []
        if let path = args["path"] as? String { parts.append(path) }
        if let destination = args["destination"] as? String { parts.append("→ \(destination)") }
        if let query = args["query"] as? String { parts.append("query: \(query.prefix(60))") }
        if let content = args["content"] as? String { parts.append("\(content.utf8.count) bytes") }
        if let command = args["command"] as? String {
            let singleLine = command.replacingOccurrences(of: "\n", with: " ")
            parts.append("command: \(singleLine.prefix(120))")
        }
        if let background = args["background"] as? Bool, background { parts.append("background") }
        if let action = args["action"] as? String { parts.append("action: \(action)") }
        if let id = args["id"] as? String { parts.append("id: \(id)") }
        if let offset = args["offset"] as? Int { parts.append("offset \(offset)") }
        if let limit = args["limit"] as? Int { parts.append("limit \(limit)") }
        return parts.isEmpty ? "" : "(" + parts.joined(separator: ", ") + ")"
    }

    static func isToolsUnsupported(_ error: Error) -> Bool {
        guard let failure = (error as? AgentError)?.providerHTTPFailure else { return false }
        guard [400, 404, 422, 500, 501].contains(failure.status) else { return false }
        let text = (failure.message + " " + failure.bodyText).lowercased()
        return text.contains("tool") || text.contains("function call") || text.contains("function_call")
    }

    static func textToolMessages(_ messages: [AgentMessage], tools: [AgentToolSpec]) -> [AgentMessage] {
        let protocolSection = """

        === WORKSPACE TOOL TEXT PROTOCOL ===
        Native tool calling is unavailable for this provider/model. To use a workspace tool, emit one or more blocks in this exact form and nothing else for this turn:
        <tool_call>{"name":"TOOL_NAME","arguments":{...}}</tool_call>
        Available tools and JSON arguments:
        \(tools.map { "- \($0.name): \($0.description)" }.joined(separator: "\n"))
        Use only relative paths inside the workspace. Wait for the tool results message before continuing. When done, return the required final answer with ===FILE blocks and no <tool_call> blocks.
        """
        var result = messages
        if let index = result.firstIndex(where: { $0.role == .system }) {
            let existing = result[index]
            result[index] = AgentMessage(role: .system, content: existing.content + protocolSection)
        }
        return result
    }

    static func parseTextToolCalls(_ raw: String) -> [AgentToolCall] {
        let pattern = "(?s)<tool_call>\\s*(\\{.*?\\})\\s*</tool_call>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        var calls: [AgentToolCall] = []
        for (index, match) in matches.enumerated() where match.numberOfRanges >= 2 {
            let body = ns.substring(with: match.range(at: 1))
            guard let data = body.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = object["name"] as? String, !name.isEmpty else { continue }
            let arguments: String
            if let rawArguments = object["arguments"] as? String {
                arguments = rawArguments.isEmpty ? "{}" : rawArguments
            } else if let argObject = object["arguments"] as? [String: Any],
                      let encoded = try? JSONSerialization.data(withJSONObject: argObject),
                      let string = String(data: encoded, encoding: .utf8) {
                arguments = string
            } else {
                arguments = "{}"
            }
            calls.append(AgentToolCall(id: "text_\(index)_\(UUID().uuidString.prefix(8))", name: name, arguments: arguments))
        }
        return calls
    }

    static func parseFiles(_ raw: String, appName: String, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        if let files = parseFileBlocks(raw), !files.isEmpty {
            return try validate(files, appName: appName, frameworkPluginID: frameworkPluginID)
        }
        if let files = parseMarkdownFiles(raw, frameworkPluginID: frameworkPluginID), !files.isEmpty {
            return try validate(files, appName: appName, frameworkPluginID: frameworkPluginID)
        }
        let files = try parseJSONFiles(raw)
        return try validate(files, appName: appName, frameworkPluginID: frameworkPluginID)
    }

    /// Parses incremental responses for Adapt mode: only new/changed files are
    /// required, but every path and Swift file is validated the same way.
    static func parseAdaptFiles(_ raw: String, appName: String, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        if let files = parseFileBlocks(raw), !files.isEmpty {
            return try validate(files, appName: appName, adapting: true, frameworkPluginID: frameworkPluginID)
        }
        if let files = parseMarkdownFiles(raw, frameworkPluginID: frameworkPluginID), !files.isEmpty {
            return try validate(files, appName: appName, adapting: true, frameworkPluginID: frameworkPluginID)
        }
        let files = try parseJSONFiles(raw)
        return try validate(files, appName: appName, adapting: true, frameworkPluginID: frameworkPluginID)
    }

    /// Extracts the optional `<plan>...</plan>` section the model writes before
    /// its file blocks, so Agent output can show the plan first (Hermes/agent-zero
    /// style plan-then-act workflow).
    static func extractPlan(from raw: String) -> [String]? {
        guard let open = raw.range(of: "<plan>", options: [.caseInsensitive]),
              let close = raw.range(of: "</plan>", options: [.caseInsensitive], range: open.upperBound..<raw.endIndex) else {
            return nil
        }
        let body = String(raw[open.upperBound..<close.lowerBound])
        let items = body.split(whereSeparator: { $0.isNewline }).compactMap { line -> String? in
            var cleaned = line.trimmingCharacters(in: .whitespaces)
            while let first = cleaned.first, "-*•".contains(first) {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespaces)
            }
            return cleaned.isEmpty ? nil : cleaned
        }
        return items.isEmpty ? nil : items
    }

    static func isMultilineDelimiterOpening(_ line: String) -> Bool {
        let chars = Array(line)
        var index = 0
        var found = false
        while index + 2 < chars.count {
            if chars[index] == "\\" { index += 2; continue }
            if chars[index] == "\"" && chars[index + 1] == "\"" && chars[index + 2] == "\"" {
                if found { return false }
                found = true
                let remainder = String(chars[(index + 3)...]).trimmingCharacters(in: .whitespaces)
                if !remainder.isEmpty && !remainder.hasPrefix("//") { return false }
                index += 3
                continue
            }
            index += 1
        }
        return found
    }

    static func isMultilineDelimiterClosing(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\"\"\"") else { return false }
        // A closing delimiter line starts with """ (no code before it).
        return true
    }

    static func autoRepairMultilineStrings(in source: String) -> (contents: String, lines: [Int], changed: Bool) {
        let rawLines = source.components(separatedBy: "\n")
        var out: [String] = []
        var block: [String] = []
        var inMultiline = false
        var blockStartLine = 0
        var repairedLines: [Int] = []
        var index = 0
        while index < rawLines.count {
            let line = rawLines[index]
            if !inMultiline {
                out.append(line)
                if isMultilineDelimiterOpening(line) {
                    inMultiline = true
                    blockStartLine = index + 1
                    block = []
                }
                index += 1
                continue
            }
            if isMultilineDelimiterClosing(line) {
                let closingIndent = String(line.prefix { $0 == " " || $0 == "\t" })
                if !closingIndent.isEmpty {
                    for offset in block.indices {
                        let contentLine = block[offset]
                        guard !contentLine.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                        if !contentLine.hasPrefix(closingIndent) {
                            block[offset] = closingIndent + contentLine
                            repairedLines.append(blockStartLine + offset + 1)
                        }
                    }
                }
                out.append(contentsOf: block)
                out.append(line)
                block = []
                inMultiline = false
                index += 1
                continue
            }
            block.append(line)
            index += 1
        }
        if inMultiline { out.append(contentsOf: block) }
        let repaired = out.joined(separator: "\n")
        return (repaired, repairedLines, repaired != source)
    }

    // MARK: - Delimited file blocks

    static func parseFileBlocks(_ raw: String) -> [AgentFile]? {
        let lines = raw.components(separatedBy: .newlines)
        var files: [AgentFile] = []
        var currentPath: String?
        var buffer: [String] = []
        var foundMarker = false

        func flush() {
            guard let path = currentPath else { return }
            files.append(AgentFile(path: normalizedPath(path), contents: cleanBlock(buffer)))
            currentPath = nil
            buffer = []
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let path = blockStartPath(trimmed) {
                foundMarker = true
                if currentPath != nil { flush() }
                currentPath = path
                buffer = []
                continue
            }
            if isBlockEnd(trimmed) {
                if currentPath != nil { flush() }
                continue
            }
            if currentPath != nil { buffer.append(line) }
        }
        if currentPath != nil { flush() }
        return foundMarker && !files.isEmpty ? files : nil
    }

    static func blockStartPath(_ line: String) -> String? {
        let upper = line.uppercased()
        if upper.hasPrefix("===FILE:") || upper.hasPrefix("=== FILE:") {
            var rest = line
            if let colon = rest.firstIndex(of: ":") { rest = String(rest[rest.index(after: colon)...]) }
            rest = rest.trimmingCharacters(in: .whitespaces)
            if rest.hasSuffix("===") { rest = String(rest.dropLast(3)) }
            return rest.trimmingCharacters(in: CharacterSet(charactersIn: " `\"'"))
        }
        if upper.hasPrefix("<FILE ") && line.hasSuffix(">") {
            if let range = line.range(of: #"path\s*=\s*"([^"]+)""#, options: [.regularExpression, .caseInsensitive]) {
                let match = String(line[range])
                if let open = match.firstIndex(of: "\""), let close = match.lastIndex(of: "\""), open < close {
                    return String(match[match.index(after: open)..<close]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }

    static func isBlockEnd(_ line: String) -> Bool {
        let upper = line.uppercased().replacingOccurrences(of: " ", with: "")
        return upper == "===ENDFILE===" || upper == "===END===" || upper == "</FILE>"
    }

    static func cleanBlock(_ lines: [String]) -> String {
        var body = lines
        while let first = body.first, first.trimmingCharacters(in: .whitespaces).isEmpty { body.removeFirst() }
        while let last = body.last, last.trimmingCharacters(in: .whitespaces).isEmpty { body.removeLast() }
        if let first = body.first?.trimmingCharacters(in: .whitespaces),
           let last = body.last?.trimmingCharacters(in: .whitespaces),
           first.hasPrefix("```"), last.hasPrefix("```"), body.count >= 2 {
            body.removeFirst()
            body.removeLast()
            while let first = body.first, first.trimmingCharacters(in: .whitespaces).isEmpty { body.removeFirst() }
            while let last = body.last, last.trimmingCharacters(in: .whitespaces).isEmpty { body.removeLast() }
        }
        return body.joined(separator: "\n")
    }

    // MARK: - Markdown code fences fallback

    static func parseMarkdownFiles(_ raw: String, frameworkPluginID: String? = nil) -> [AgentFile]? {
        let lines = raw.components(separatedBy: .newlines)
        var files: [AgentFile] = []
        var currentPath: String?
        var inFence = false
        var buffer: [String] = []

        func finishFence() {
            var body = buffer
            if currentPath == nil {
                if let firstIndex = body.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
                   let path = swiftCommentPath(body[firstIndex], frameworkPluginID: frameworkPluginID) {
                    currentPath = path
                    body.remove(at: firstIndex)
                }
            }
            if let path = currentPath {
                let cleaned = cleanBlock(body)
                if !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    files.append(AgentFile(path: normalizedPath(path), contents: cleaned))
                }
            }
            currentPath = nil
            buffer = []
            inFence = false
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inFence {
                    finishFence()
                } else {
                    inFence = true
                    buffer = []
                    let info = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    if let path = pathFromFenceInfo(info, frameworkPluginID: frameworkPluginID) { currentPath = path }
                }
                continue
            }
            if inFence {
                buffer.append(line)
                continue
            }
            if let path = markdownPathHeader(trimmed, frameworkPluginID: frameworkPluginID) {
                currentPath = path
            }
        }
        if inFence { finishFence() }
        return files.isEmpty ? nil : files
    }

    static func isMarkdownSourcePath(_ candidate: String, frameworkPluginID: String?) -> Bool {
        guard candidate.contains("/") else { return false }
        if candidate.lowercased().hasSuffix(".swift") { return true }
        if FrameworkSupport.isGodot(frameworkPluginID) {
            return FrameworkSupport.isGodotFilePath(candidate, frameworkID: frameworkPluginID)
        }
        return FrameworkSupport.isWebFramework(frameworkPluginID)
            && FrameworkSupport.isWebFilePath(FrameworkSupport.normalizedWebPath(candidate, frameworkID: frameworkPluginID), frameworkID: frameworkPluginID)
    }

    static func pathFromFenceInfo(_ info: String, frameworkPluginID: String? = nil) -> String? {
        for token in info.split(whereSeparator: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "`" || $0 == "," }) {
            let candidate = String(token).trimmingCharacters(in: CharacterSet(charactersIn: "`\"'"))
            if isMarkdownSourcePath(candidate, frameworkPluginID: frameworkPluginID) {
                return normalizedPath(candidate)
            }
        }
        return nil
    }

    static func swiftCommentPath(_ line: String, frameworkPluginID: String? = nil) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") else { return nil }
        let body = trimmed.drop(while: { $0 == "/" || $0 == "*" || $0 == " " })
        let candidate = body.trimmingCharacters(in: CharacterSet(charactersIn: " */\t"))
        return isMarkdownSourcePath(candidate, frameworkPluginID: frameworkPluginID) ? normalizedPath(candidate) : nil
    }

    static func markdownPathHeader(_ line: String, frameworkPluginID: String? = nil) -> String? {
        guard !line.isEmpty else { return nil }
        let hasSwift = line.contains(".swift")
        let hasWeb = FrameworkSupport.isWebFramework(frameworkPluginID) && (line.contains("www/") || line.contains("dist/"))
        let hasGodot = FrameworkSupport.isGodot(frameworkPluginID) && line.contains("godot/")
        guard hasSwift || hasWeb || hasGodot else { return nil }
        let swiftPatterns = [
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?(?:file(?:name)?|path)\s*:\s*[`"'*_]*((?:[A-Za-z0-9_.+\-]+/)+[A-Za-z0-9_.+\-]+\.swift)[`"'*_]*"#,
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?[`"'*_]*((?:[A-Za-z0-9_.+\-]+/)+[A-Za-z0-9_.+\-]+\.swift)[`"'*_]*(?:\s*(?:—|–|-|:).*)?$"#,
        ]
        // Tauri v2 serves dist/, the other web frameworks serve www/. Accept
        // both here and normalise to the framework's real web root below.
        let webRootPattern = FrameworkSupport.isWebFramework(frameworkPluginID) ? "(?:www|dist)" : "www"
        let webPatterns = [
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?(?:file(?:name)?|path)\s*:\s*[`"'*_]*(\#(webRootPattern)/[A-Za-z0-9_./+\-]+\.(?:html|css|js|ts|json|svg))[`"'*_]*"#,
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?[`"'*_]*(\#(webRootPattern)/[A-Za-z0-9_./+\-]+\.(?:html|css|js|ts|json|svg))[`"'*_]*(?:\s*(?:—|–|-|:).*)?$"#,
        ]
        let godotPatterns = FrameworkSupport.isGodot(frameworkPluginID) ? [
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?(?:file(?:name)?|path)\s*:\s*[`"'*_]*(godot/[A-Za-z0-9_./+\-]+\.(?:gd|tscn|tres|godot|cfg|json|svg|png))[`"'*_]*"#,
            #"^\s*(?:#{1,6}\s*)?(?:[-*]\s+)?[`"'*_]*(godot/[A-Za-z0-9_./+\-]+\.(?:gd|tscn|tres|godot|cfg|json|svg|png))[`"'*_]*(?:\s*(?:—|–|-|:).*)?$"#
        ] : []
        let patterns = swiftPatterns + (FrameworkSupport.isWebFramework(frameworkPluginID) ? webPatterns : []) + godotPatterns
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = regex.firstMatch(in: line, range: range),
               match.numberOfRanges > 1,
               let pathRange = Range(match.range(at: 1), in: line) {
                let candidate = normalizedPath(String(line[pathRange]))
                return FrameworkSupport.normalizedWebPath(candidate, frameworkID: frameworkPluginID)
            }
        }
        return nil
    }

    // MARK: - JSON fallback

    static func parseJSONFiles(_ raw: String) throws -> [AgentFile] {
        let candidates = jsonCandidates(from: raw)
        guard !candidates.isEmpty else {
            throw AgentError.invalidResponse("The response contained neither file blocks nor a JSON object.")
        }
        var lastDetail = ""
        for text in candidates {
            guard let data = text.data(using: .utf8) else { continue }
            do {
                let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
                return try filesFromJSON(object)
            } catch let error as AgentError {
                lastDetail = error.localizedDescription
            } catch {
                let ns = error as NSError
                let debug = (ns.userInfo["NSDebugDescription"] as? String) ?? ns.localizedDescription
                lastDetail = debug
            }
        }
        var message = "The response was not valid JSON in the expected shape. \(lastDetail)"
        if lastDetail.localizedCaseInsensitiveContains("unexpected end of file") {
            message += " The response looks cut off — the model may have run out of output tokens."
        }
        throw AgentError.invalidResponse(message)
    }

    static func jsonCandidates(from raw: String) -> [String] {
        let cleaned = stripFences(raw)
        var bases: [String] = []
        if let balanced = balancedJSON(from: cleaned) { bases.append(balanced) }
        if let start = cleaned.firstIndex(where: { $0 == "{" || $0 == "[" }),
           let end = cleaned.lastIndex(where: { $0 == "}" || $0 == "]" }), start < end {
            let naive = String(cleaned[start...end])
            if !bases.contains(naive) { bases.append(naive) }
        }
        // If prose contains braces before the real object, anchor on a "files" key.
        if let regex = try? NSRegularExpression(pattern: #""[Ff]iles"\s*:"#),
           let filesKey = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
           let keyRange = Range(filesKey.range, in: cleaned) {
            let prefix = cleaned[..<keyRange.lowerBound]
            if let brace = prefix.lastIndex(of: "{") {
                let tail = String(cleaned[brace...])
                if let balanced = balancedJSON(from: tail), !bases.contains(balanced) { bases.append(balanced) }
            }
        }
        var results: [String] = []
        for base in bases {
            let sanitized = sanitizeJSONStrings(base)
            let trimmedCommas = removeTrailingCommas(sanitized)
            for variant in [base, sanitized, trimmedCommas] where !results.contains(variant) {
                results.append(variant)
            }
        }
        return results
    }

    static func balancedJSON(from text: String) -> String? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var stack: [Character] = []
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let ch = text[index]
            if inString {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inString = false }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                stack.append("}")
            } else if ch == "[" {
                stack.append("]")
            } else if ch == "}" || ch == "]" {
                if stack.last == ch {
                    stack.removeLast()
                    if stack.isEmpty { return String(text[start...index]) }
                } else {
                    return nil
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    static func sanitizeJSONStrings(_ text: String) -> String {
        var out = ""
        var inString = false
        var escaped = false
        for scalar in text.unicodeScalars {
            if inString {
                if escaped {
                    out.unicodeScalars.append(scalar)
                    escaped = false
                } else if scalar == "\\" {
                    out.unicodeScalars.append(scalar)
                    escaped = true
                } else if scalar == "\"" {
                    out.unicodeScalars.append(scalar)
                    inString = false
                } else if scalar == "\n" {
                    out += "\\n"
                } else if scalar == "\r" {
                    out += "\\r"
                } else if scalar == "\t" {
                    out += "\\t"
                } else if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            } else {
                out.unicodeScalars.append(scalar)
                if scalar == "\"" { inString = true }
            }
        }
        return out
    }

    static func removeTrailingCommas(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #",(\s*[}\]])"#) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
    }

    static func filesFromJSON(_ object: Any) throws -> [AgentFile] {
        if let dict = object as? [String: Any] {
            if let value = dict["files"] ?? dict["Files"] {
                if let array = value as? [Any] { return try parseJSONArray(array) }
                if let map = value as? [String: Any] { return try parseJSONMap(map) }
                throw AgentError.invalidResponse("The \"files\" value was not an array or object.")
            }
            let mapped = try parseJSONMap(dict)
            if !mapped.isEmpty { return mapped }
            let keys = dict.keys.sorted().prefix(6).joined(separator: ", ")
            throw AgentError.invalidResponse("The JSON did not contain a \"files\" array (found keys: \(keys)).")
        }
        if let array = object as? [Any] {
            return try parseJSONArray(array)
        }
        throw AgentError.invalidResponse("The JSON was not an object with a \"files\" array.")
    }

    static func parseJSONArray(_ array: [Any]) throws -> [AgentFile] {
        guard !array.isEmpty else { return [] }
        var files: [AgentFile] = []
        for item in array {
            guard let object = item as? [String: Any] else {
                throw AgentError.invalidResponse("A JSON file entry was not an object.")
            }
            let path = (object["path"] ?? object["file"] ?? object["filename"] ?? object["filePath"] ?? object["name"]) as? String
            let contents = (object["contents"] ?? object["content"] ?? object["code"] ?? object["source"] ?? object["text"]) as? String
            guard let path, let contents else {
                let keys = object.keys.sorted().joined(separator: ", ")
                throw AgentError.invalidResponse("A JSON file entry needs \"path\" and \"contents\" (found keys: \(keys)).")
            }
            files.append(AgentFile(path: normalizedPath(path), contents: contents))
        }
        return files
    }

    static func parseJSONMap(_ dict: [String: Any]) throws -> [AgentFile] {
        var files: [AgentFile] = []
        for key in dict.keys.sorted() {
            let path = normalizedPath(key)
            guard path.hasSuffix(".swift") || path.contains("/") else { continue }
            guard let value = dict[key] else { continue }
            if let contents = value as? String {
                files.append(AgentFile(path: path, contents: contents))
            } else if let object = value as? [String: Any],
                      let contents = (object["contents"] ?? object["content"] ?? object["code"] ?? object["source"] ?? object["text"]) as? String {
                files.append(AgentFile(path: path, contents: contents))
            }
        }
        return files
    }

    static func normalizedPath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "`\"'"))
        if path.hasPrefix("./") { path = String(path.dropFirst(2)) }
        return path
    }

    static func stripFences(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
        if let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }),
           let close = lines[(open + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) {
            let block = lines[(open + 1)..<close].joined(separator: "\n")
            if block.contains("{") { return block }
        }
        return raw
    }

    static func responsePreview(_ raw: String) -> String {
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let preview = String(collapsed.prefix(180))
        return preview.isEmpty ? "(empty response)" : preview + (collapsed.count > 180 ? "…" : "")
    }
}
