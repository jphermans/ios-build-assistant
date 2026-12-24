import Foundation

struct ProjectInstructionFile: Equatable {
    let relativePath: String
    let contents: String
    let originalChars: Int
    let truncated: Bool
}

struct ProjectInstructions: Equatable {
    let files: [ProjectInstructionFile]
    let totalChars: Int
    let truncated: Bool

    var isEmpty: Bool { files.isEmpty }
    var fileList: [String] { files.map(\.relativePath) }

    func promptSection() -> String {
        guard !files.isEmpty else { return "" }
        var section = "\n\nProject instruction files found in the project folder (follow these project-specific rules and conventions; they override general defaults when they do not conflict with safety or verification rules):\n"
        for file in files {
            section += "\n--- \(file.relativePath) ---\n\(file.contents.trimmingCharacters(in: .whitespacesAndNewlines))\n"
            if file.truncated { section += "(Truncated to \(file.contents.count) characters; keep these rules in mind.)\n" }
        }
        if truncated { section += "\n(Total instruction content was capped to \(ProjectInstructionStore.maxTotalChars) characters.)\n" }
        return section
    }
}

/// Loads standard agent instruction files from a project folder for Edit with AI
/// and Fix with AI: AGENTS.md, CLAUDE.md, .cursorrules, .claude/CLAUDE.md and
/// .github/copilot-instructions.md (including nested AGENTS.md/CLAUDE.md up to
/// two folder levels). Bounded by per-file and total character limits.
enum ProjectInstructionStore {
    static let enabledKey = "agent.projectInstructions.v1"
    static let maxFileChars = 12_000
    static let maxTotalChars = 24_000
    static let maxFiles = 8
    static let rootCandidates = ["AGENTS.md", "CLAUDE.md", ".cursorrules", ".claude/CLAUDE.md", ".github/copilot-instructions.md"]
    static let skippedDirectories: Set<String> = [".git", "build", ".build", ".build-release", "DerivedData", "Pods", "node_modules", ".swiftpm", ".iosbuildassistant-backups", "xcuserdata", "dist", "out"]

    static var isEnabled: Bool {
        SettingsDatabase.bool(forKey: enabledKey, default: true)
    }

    static func load(folder: URL?) -> ProjectInstructions {
        guard let folder else { return ProjectInstructions(files: [], totalChars: 0, truncated: false) }
        let fm = FileManager.default
        let root = folder.standardizedFileURL
        guard fm.fileExists(atPath: root.path) else { return ProjectInstructions(files: [], totalChars: 0, truncated: false) }
        var candidates: [String] = rootCandidates
        // Nested instruction files, shallow first.
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            var nested: [(depth: Int, path: String)] = []
            while let url = enumerator.nextObject() as? URL {
                let name = url.lastPathComponent
                guard name == "AGENTS.md" || name == "CLAUDE.md" else { continue }
                let rel = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
                if rel.split(separator: "/").contains(where: { skippedDirectories.contains(String($0)) }) { continue }
                let depth = rel.split(separator: "/").count
                if depth <= 3 { nested.append((depth, rel)) }
            }
            for item in nested.sorted(by: { $0.depth == $1.depth ? $0.path < $1.path : $0.depth < $1.depth }) where !candidates.contains(item.path) {
                candidates.append(item.path)
            }
        }
        var files: [ProjectInstructionFile] = []
        var total = 0
        var anyTruncated = false
        for relative in candidates {
            guard files.count < maxFiles else { anyTruncated = true; break }
            let url = root.appendingPathComponent(relative)
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let original = raw.count
            if original == 0 { continue }
            let remaining = max(0, maxTotalChars - total)
            if remaining == 0 { anyTruncated = true; break }
            let limit = min(maxFileChars, remaining)
            let truncated = original > limit
            let text = truncated ? String(raw.prefix(limit)) : raw
            files.append(ProjectInstructionFile(relativePath: relative, contents: text, originalChars: original, truncated: truncated))
            total += text.count
            if truncated { anyTruncated = true }
        }
        return ProjectInstructions(files: files, totalChars: total, truncated: anyTruncated)
    }
}
