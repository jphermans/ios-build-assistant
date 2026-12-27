import Foundation
import CryptoKit

struct ProjectContextFile {
    let path: String
    let contents: String
}

/// Builds and caches a Markdown project context file in the project folder and
/// selects the most relevant existing Swift files for an Edit with AI request.
/// The AI API is stateless, so selected full files are still sent; the cache
/// avoids re-sending the complete 100k+ character source dump on every run and
/// lets the model request omitted files explicitly via NEED_FILES.
enum ProjectContextCache {
    static let relativePath = ".iosbuildassistant/project-context.md"
    static let defaultFullSourceBudget = 55_000
    static let fingerprintMarker = "iosba-context-fingerprint"

    static func contextURL(folder: URL) -> URL {
        folder.appendingPathComponent(".iosbuildassistant", isDirectory: true)
            .appendingPathComponent("project-context.md")
    }

    static func hasContextFile(folder: URL?) -> Bool {
        guard let folder else { return false }
        return FileManager.default.fileExists(atPath: contextURL(folder: folder).path)
    }

    static func fingerprint(_ files: [ProjectContextFile]) -> String {
        var hasher = SHA256()
        for file in files.sorted(by: { $0.path < $1.path }) {
            hasher.update(data: Data(file.path.utf8))
            hasher.update(data: Data("|\(file.contents.utf8.count)|".utf8))
            hasher.update(data: Data(file.contents.utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    /// Human-readable Markdown summary of every file with imports, declared
    /// types and functions. Small enough to send on every run.
    static func digestMarkdown(projectName: String, bundleID: String, files: [ProjectContextFile], frameworkPluginID: String? = nil, devicePluginIDs: [String] = [], iphoneDuo: Bool = false) -> String {
        let totalChars = files.reduce(0) { $0 + $1.contents.count }
        let frameworkLabel = FrameworkCatalog.plugin(id: frameworkPluginID)?.name
        var lines: [String] = [
            "# Project context — \(projectName), \(bundleID)",
            "",
            "Generated automatically by iOS Build Assistant. \(files.count) \(frameworkLabel == nil ? "Swift " : "")files, \(totalChars) characters total.",
        ]
        if let frameworkLabel {
            let webRoot = FrameworkSupport.webRoot(for: frameworkPluginID)
            lines.append("Framework plugin: \(frameworkLabel) (id: \(frameworkPluginID ?? "")); native device plugins: \(devicePluginIDs.isEmpty ? "none" : devicePluginIDs.joined(separator: ", ")); iPhone Duo foldable support: \(iphoneDuo ? "enabled (@erkamyaman/capacitor-foldable, www/foldable.css + www/foldable.js)" : "off"). Web UI lives in \(webRoot)/; keep Swift to the thin bridge.")
        }
        lines += [
            "This file is a compact structural digest; full file contents are only provided for files relevant to the current request.",
            "",
            "## File digest",
        ]
        for file in files.sorted(by: { $0.path < $1.path }) {
            let contentLines = file.contents.components(separatedBy: .newlines)
            let imports = uniqueMatches(in: file.contents, pattern: #"(?m)^\s*import\s+([A-Za-z0-9_]+)"#)
            let types = uniqueMatches(in: file.contents, pattern: #"(?m)^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public |private |fileprivate |internal |final |open )*(?:struct|class|enum|protocol|actor|extension)\s+([A-Za-z0-9_\.]+)"#)
            let functions = uniqueMatches(in: file.contents, pattern: #"(?m)^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public |private |fileprivate |internal |static |class |override |mutating )*func\s+([A-Za-z0-9_]+)"#)
            let props = uniqueMatches(in: file.contents, pattern: #"(?m)^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:public |private |fileprivate |internal |static )*(?:let|var)\s+([A-Za-z0-9_]+)\s*(?::|=)"#)
            lines.append("")
            lines.append("### \(file.path) (\(contentLines.count) lines, \(file.contents.count) chars)")
            if file.path.lowercased().hasSuffix(".swift") {
                if !imports.isEmpty { lines.append("- imports: \(imports.prefix(12).joined(separator: ", "))") }
                if !types.isEmpty { lines.append("- types: \(types.prefix(20).joined(separator: ", "))") }
                if !functions.isEmpty { lines.append("- funcs: \(functions.prefix(30).joined(separator: ", "))") }
                if !props.isEmpty { lines.append("- properties: \(props.prefix(25).joined(separator: ", "))") }
            } else if FrameworkSupport.isWebFilePath(file.path, frameworkID: frameworkPluginID) {
                let preview = file.contents.split(separator: "\n").prefix(3).joined(separator: " ").prefix(160)
                lines.append("- web source (\(FrameworkSupport.webRoot(for: frameworkPluginID))/); first lines: \(preview)")
            }
        }
        lines += [
            "",
            "## Editing rules for omitted files",
            "- Full contents are included below only for the files selected for this request.",
            "- Only return complete files that you were given in full or that are brand-new files.",
            "- If you must change an existing file whose full contents are not included, reply with ONLY:",
            "NEED_FILES: path1, path2",
            "- The app will add those files and retry the request automatically. Never reconstruct an omitted file from this digest.",
        ]
        return lines.joined(separator: "\n")
    }

    private static func uniqueMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: text, options: [], range: range) {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { continue }
            let value = String(text[r])
            if seen.insert(value).inserted { result.append(value) }
        }
        return result
    }

    /// Writes/updates `.iosbuildassistant/project-context.md` and returns the
    /// digest text. Returns nil when no project folder is available or writing fails.
    @discardableResult
    static func writeContext(folder: URL?, projectName: String, bundleID: String, files: [ProjectContextFile], extraNotes: [String] = [], frameworkPluginID: String? = nil, devicePluginIDs: [String] = [], iphoneDuo: Bool = false) -> String? {
        let digest = digestMarkdown(projectName: projectName, bundleID: bundleID, files: files, frameworkPluginID: frameworkPluginID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuo)
        guard let folder else { return digest }
        let fp = fingerprint(files)
        var markdown = "<!-- \(fingerprintMarker): \(fp) -->\n" + digest + "\n"
        if !extraNotes.isEmpty {
            markdown += "\n## Notes from recent runs\n" + extraNotes.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        let url = contextURL(folder: folder)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try markdown.write(to: url, atomically: true, encoding: .utf8)
            return markdown
        } catch {
            return digest
        }
    }

    /// Reads the saved context Markdown when its fingerprint matches the current
    /// files; otherwise regenerates and rewrites the file.
    static func context(folder: URL?, projectName: String, bundleID: String, files: [ProjectContextFile], extraNotes: [String] = [], frameworkPluginID: String? = nil, devicePluginIDs: [String] = [], iphoneDuo: Bool = false) -> String {
        let fp = fingerprint(files)
        if let folder,
           let existing = try? String(contentsOf: contextURL(folder: folder), encoding: .utf8),
           existing.contains("<!-- \(fingerprintMarker): \(fp) -->") {
            return existing
        }
        return writeContext(folder: folder, projectName: projectName, bundleID: bundleID, files: files, extraNotes: extraNotes, frameworkPluginID: frameworkPluginID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuo)
            ?? digestMarkdown(projectName: projectName, bundleID: bundleID, files: files, frameworkPluginID: frameworkPluginID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuo)
    }

    struct SourceSelection {
        let selected: [ProjectContextFile]
        let omitted: [String]
        let usedChars: Int
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "into", "when", "then", "have", "has",
        "can", "could", "would", "should", "please", "make", "add", "also", "more", "some", "your",
        "you", "app", "ios", "view", "screen", "button", "extra", "new", "change", "update", "fix",
        "using", "use", "let", "put", "show", "keep", "existing", "project", "prompt"
    ]

    /// Chooses which full source files to embed for a request within a character
    /// budget. Always includes App/ContentView.swift, recently changed files and
    /// files matching prompt keywords; everything else is listed in the digest and
    /// can be requested with NEED_FILES.
    static func selectSources(prompt: String, files: [ProjectContextFile], recentPaths: [String] = [], maxChars: Int = defaultFullSourceBudget) -> SourceSelection {
        let total = files.reduce(0) { $0 + $1.contents.count + $1.path.count + 40 }
        if total <= maxChars {
            return SourceSelection(selected: files, omitted: [], usedChars: total)
        }
        let lowerPrompt = prompt.lowercased()
        let words = lowerPrompt.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 && !stopWords.contains($0) }
        var scored: [(file: ProjectContextFile, score: Int)] = []
        for file in files {
            var score = 0
            let pathLower = file.path.lowercased()
            if pathLower.hasSuffix("app/contentview.swift") { score += 100 }
            if recentPaths.contains(where: { $0.caseInsensitiveCompare(file.path) == .orderedSame }) { score += 60 }
            for word in words {
                if pathLower.contains(word) { score += 12 }
                let occurrences = file.contents.lowercased().components(separatedBy: word).count - 1
                if occurrences > 0 { score += min(occurrences, 8) }
            }
            scored.append((file, score))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.file.path.localizedCaseInsensitiveCompare(rhs.file.path) == .orderedAscending
        }
        var selected: [ProjectContextFile] = []
        var selectedPaths = Set<String>()
        var used = 0
        for entry in scored {
            let cost = entry.file.contents.count + entry.file.path.count + 40
            let beneficial = entry.score > 0
            if selected.isEmpty || (beneficial && used + cost <= maxChars) {
                if selected.isEmpty && cost > maxChars && !beneficial {
                    continue
                }
                selected.append(entry.file)
                selectedPaths.insert(entry.file.path)
                used += cost
            }
        }
        if selected.isEmpty, let first = scored.first?.file {
            selected = [first]
            selectedPaths.insert(first.path)
            used = first.contents.count + first.path.count + 40
        }
        let omitted = files.map(\.path).filter { !selectedPaths.contains($0) }.sorted()
        return SourceSelection(selected: selected, omitted: omitted, usedChars: used)
    }

    static func sourcesText(_ files: [ProjectContextFile]) -> String {
        files.map { "===FILE: \($0.path)===\n\($0.contents)\n===END FILE===" }.joined(separator: "\n\n")
    }

    /// Parses a reply of the form `NEED_FILES: path1, path2`. Returns nil when
    /// the reply is not a file request.
    static func requestedPaths(from response: String) -> [String]? {
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        guard upper.hasPrefix("NEED_FILES:") else { return nil }
        let rest = trimmed.dropFirst("NEED_FILES:".count)
        var paths: [String] = []
        for raw in rest.components(separatedBy: CharacterSet(charactersIn: ",;\n")) {
            var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "`\"' "))
            if value.lowercased().hasPrefix("- ") { value = String(value.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "`\"' "))
            if !value.isEmpty, !paths.contains(value) { paths.append(value) }
        }
        return paths
    }
}
