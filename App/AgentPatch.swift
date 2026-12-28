import Foundation

/// Exact-string file editing used by the `edit_file` tool and a multi-file
/// `apply_patch` parser inspired by opencode's `tool/plugin/edit.ts` and
/// `tool/patch-grammar.txt`. Pure value types so both are unit testable without
/// touching the workspace or the file system.
enum AgentTextEditError: LocalizedError {
    case noChange
    case notFound
    case multipleMatches(Int)

    var errorDescription: String? {
        switch self {
        case .noChange:
            return "new_string must differ from old_string."
        case .notFound:
            return "old_string was not found in the file. Read the file again and copy the exact text, including whitespace and indentation."
        case .multipleMatches(let count):
            return "old_string matched \(count) times. Include more surrounding lines so it matches exactly once, or set replace_all to true."
        }
    }
}

struct AgentTextEditResult: Equatable {
    let contents: String
    let replacements: Int
    let addedLines: Int
    let removedLines: Int
}

enum AgentTextEdit {
    static func apply(contents: String, oldString: String, newString: String, replaceAll: Bool) throws -> AgentTextEditResult {
        guard !oldString.isEmpty else { throw AgentTextEditError.notFound }
        guard oldString != newString else { throw AgentTextEditError.noChange }
        let usesCRLF = contents.contains("\r\n")
        let needle = usesCRLF ? normalizeToCRLF(oldString) : stripCR(oldString)
        let replacement = usesCRLF ? normalizeToCRLF(newString) : stripCR(newString)
        let haystack = usesCRLF ? contents : stripCR(contents)
        let matches = occurrenceRanges(of: needle, in: haystack)
        guard !matches.isEmpty else { throw AgentTextEditError.notFound }
        if !replaceAll && matches.count > 1 { throw AgentTextEditError.multipleMatches(matches.count) }
        var result = ""
        var cursor = haystack.startIndex
        for range in matches {
            result += haystack[cursor..<range.lowerBound]
            result += replacement
            cursor = range.upperBound
        }
        result += haystack[cursor...]
        let added = replacement.split(separator: "\n", omittingEmptySubsequences: false).count
        let removed = needle.split(separator: "\n", omittingEmptySubsequences: false).count
        return AgentTextEditResult(contents: result, replacements: matches.count, addedLines: added, removedLines: removed)
    }

    static func occurrenceCount(of needle: String, in contents: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        return occurrenceRanges(of: needle, in: contents).count
    }

    static func normalizeToCRLF(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
    }

    static func stripCR(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    private static func occurrenceRanges(of needle: String, in haystack: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex, let range = haystack.range(of: needle, options: [.literal], range: searchStart..<haystack.endIndex) {
            ranges.append(range)
            searchStart = range.upperBound
            if ranges.count > 1000 { break }
        }
        return ranges
    }
}

// MARK: - Multi-file patch grammar

enum AgentPatchError: LocalizedError, Equatable {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        }
    }
}

struct AgentPatchFileResult: Equatable {
    enum Kind: String { case add, update, delete, move }
    let path: String
    let kind: Kind
    let destination: String?
    let newText: String?
    let addedLines: Int
    let removedLines: Int

    var summary: String {
        switch kind {
        case .add: return "add \(path) (+\(addedLines))"
        case .update: return "update \(path) (+\(addedLines) −\(removedLines))"
        case .delete: return "delete \(path)"
        case .move: return "move \(path) → \(destination ?? "") (+\(addedLines) −\(removedLines))"
        }
    }
}

/// Parses opencode's "*** Begin Patch" grammar:
///
///     *** Begin Patch
///     *** Add File: path
///     +line
///     *** Update File: path
///     *** Move to: newpath        (optional)
///     @@ optional section hint
///      context
///     -removed
///     +added
///     *** Delete File: path
///     *** End Patch
///
/// Every file is parsed and validated in memory first; the caller writes the
/// results only after all hunks succeed, so the patch is all-or-nothing.
enum AgentPatch {
    static func parseAndApply(_ raw: String, readFile: (String) throws -> String?) throws -> [AgentPatchFileResult] {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
        guard index < lines.count, lines[index].hasPrefix("*** Begin Patch") else {
            throw AgentPatchError.invalid("Patch must start with \"*** Begin Patch\".")
        }
        index += 1
        var results: [AgentPatchFileResult] = []
        var sawEnd = false

        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("*** End Patch") {
                sawEnd = true
                break
            }
            if line.hasPrefix("*** End of File") || line.trimmingCharacters(in: .whitespaces).isEmpty {
                index += 1
                continue
            }
            if let path = headerValue(line, prefix: "*** Add File: ") {
                index += 1
                var contentLines: [String] = []
                while index < lines.count, !isMarker(lines[index]) {
                    let entry = lines[index]
                    guard entry.hasPrefix("+") else {
                        throw AgentPatchError.invalid("Add File \(path): every line must start with '+'. Offending line: \(entry.prefix(40))")
                    }
                    contentLines.append(String(entry.dropFirst()))
                    index += 1
                }
                var text = contentLines.joined(separator: "\n")
                if !text.isEmpty { text += "\n" }
                results.append(AgentPatchFileResult(path: path, kind: .add, destination: nil, newText: text, addedLines: contentLines.count, removedLines: 0))
                continue
            }
            if let path = headerValue(line, prefix: "*** Delete File: ") {
                index += 1
                results.append(AgentPatchFileResult(path: path, kind: .delete, destination: nil, newText: nil, addedLines: 0, removedLines: 0))
                continue
            }
            if let path = headerValue(line, prefix: "*** Update File: ") {
                index += 1
                var destination: String?
                if index < lines.count, let moveTo = headerValue(lines[index], prefix: "*** Move to: ") {
                    destination = moveTo
                    index += 1
                }
                guard let original = try readFile(path) else {
                    throw AgentPatchError.invalid("Update File \(path): the file does not exist.")
                }
                var current = original
                var addedTotal = 0
                var removedTotal = 0
                var cursor = current.startIndex
                var chunkIndex = 0
                while index < lines.count, !isMarker(lines[index]) {
                    if lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                        index += 1
                        continue
                    }
                    var hint: String?
                    if lines[index].hasPrefix("@@") {
                        let text = String(lines[index].dropFirst(2)).trimmingCharacters(in: .whitespaces)
                        hint = text.isEmpty ? nil : text
                        index += 1
                    }
                    var oldLines: [String] = []
                    var newLines: [String] = []
                    while index < lines.count, !isMarker(lines[index]), !lines[index].hasPrefix("@@") {
                        let entry = lines[index]
                        guard let prefix = entry.first, [" ", "-", "+"].contains(prefix) else {
                            throw AgentPatchError.invalid("Update File \(path): every hunk line must start with a space, '-' or '+'. Offending line: \(entry.prefix(40))")
                        }
                        let text = String(entry.dropFirst())
                        switch prefix {
                        case " ":
                            oldLines.append(text)
                            newLines.append(text)
                        case "-":
                            oldLines.append(text)
                        case "+":
                            newLines.append(text)
                        default:
                            break
                        }
                        index += 1
                    }
                    if oldLines.isEmpty && newLines.isEmpty { continue }
                    chunkIndex += 1
                    let oldText = oldLines.joined(separator: "\n")
                    let newText = newLines.joined(separator: "\n")
                    if oldText.isEmpty {
                        // Pure insertion: after the @@ hint line when present, otherwise at the end of the file.
                        if let hint, let hintRange = current.range(of: hint, options: [.literal], range: cursor..<current.endIndex) {
                            let lineEnd = current.lineRange(for: hintRange).upperBound
                            current.insert(contentsOf: newText + "\n", at: lineEnd)
                            cursor = lineEnd
                        } else {
                            if !current.isEmpty && !current.hasSuffix("\n") { current += "\n" }
                            current += newText + "\n"
                            cursor = current.endIndex
                        }
                        addedTotal += newLines.count
                        continue
                    }
                    let searchLower: String.Index
                    if let hint, let hintRange = current.range(of: hint, options: [.literal], range: cursor..<current.endIndex) {
                        searchLower = hintRange.lowerBound
                    } else {
                        searchLower = cursor
                    }
                    guard let found = current.range(of: oldText, options: [.literal], range: searchLower..<current.endIndex) else {
                        throw AgentPatchError.invalid("Update File \(path): hunk \(chunkIndex) context was not found. Copy the exact lines from the current file: context lines start with a space, removals with '-', additions with '+'.")
                    }
                    if let next = current.range(of: oldText, options: [.literal], range: found.upperBound..<current.endIndex), hint == nil {
                        // A second identical match exists: require more context or a hint.
                        _ = next
                        throw AgentPatchError.invalid("Update File \(path): hunk \(chunkIndex) matched more than once. Add more context lines or an @@ section hint.")
                    }
                    current.replaceSubrange(found, with: newText)
                    cursor = current.index(found.lowerBound, offsetBy: newText.count, limitedBy: current.endIndex) ?? found.upperBound
                    addedTotal += newLines.count - oldLines.filter { newLines.contains($0) }.count
                    if addedTotal < 0 { addedTotal = 0 }
                    removedTotal += oldLines.count
                }
                results.append(AgentPatchFileResult(path: path, kind: destination == nil ? .update : .move, destination: destination, newText: current, addedLines: max(addedTotal, 0), removedLines: removedTotal))
                continue
            }
            throw AgentPatchError.invalid("Unexpected line in patch: \(line.prefix(60))")
        }
        guard sawEnd else {
            throw AgentPatchError.invalid("Patch is missing \"*** End Patch\".")
        }
        guard !results.isEmpty else {
            throw AgentPatchError.invalid("Patch contains no file hunks.")
        }
        return results
    }

    private static func headerValue(_ line: String, prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    private static func isMarker(_ line: String) -> Bool {
        line.hasPrefix("*** ") && !line.hasPrefix("*** End of File")
    }
}
