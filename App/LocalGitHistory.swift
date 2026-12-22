import Foundation

/// Automatic local Git history for project creation, Edit with AI and Fix with
/// AI. Never touches remotes or credentials; commits only when git is available
/// and files actually changed.
enum LocalGitHistory {
    static let fallbackName = "iOS Build Assistant"
    static let fallbackEmail = "ios-build-assistant@users.noreply.github.com"

    static var gitAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/git")
    }

    static func git(_ arguments: [String], in folder: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func hasGitRepository(_ folder: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path, isDirectory: &isDir) && isDir.boolValue
    }

    static func headMessage(in folder: URL) -> String? {
        guard hasGitRepository(folder), let result = try? git(["log", "-1", "--pretty=%s"], in: folder), result.status == 0 else { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Initializes `git init -b main` (with local identity fallback) and commits
    /// all current files with `message`. Returns true when a commit was created.
    @discardableResult
    static func initializeAndCommit(folder: URL, message: String) -> Bool {
        guard gitAvailable, FileManager.default.fileExists(atPath: folder.path) else { return false }
        do {
            if !hasGitRepository(folder) {
                let initResult = try git(["init", "-b", "main"], in: folder)
                guard initResult.status == 0 else { return false }
            }
            let existingName = (try? git(["config", "--get", "user.name"], in: folder))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if existingName.isEmpty { _ = try git(["config", "user.name", fallbackName], in: folder) }
            let existingEmail = (try? git(["config", "--get", "user.email"], in: folder))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if existingEmail.isEmpty { _ = try git(["config", "user.email", fallbackEmail], in: folder) }
            let add = try git(["add", "-A"], in: folder)
            guard add.status == 0 else { return false }
            let diff = try git(["diff", "--cached", "--quiet"], in: folder)
            guard diff.status == 1 else { return false } // 0 = nothing staged; >1 = error
            let commit = try git(["commit", "-m", message], in: folder)
            return commit.status == 0
        } catch {
            return false
        }
    }

    /// Commit after a verified AI edit/fix (initializes the repository if the
    /// project predates automatic Git history). Returns true when committed.
    @discardableResult
    static func commitIfPossible(folder: URL, message: String) -> Bool {
        guard gitAvailable else { return false }
        return initializeAndCommit(folder: folder, message: message)
    }

    static func editPromptSummary(_ prompt: String, limit: Int = 60) -> String {
        let cleaned = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        guard !cleaned.isEmpty else { return "Edit with AI" }
        let truncated = cleaned.count > limit ? String(cleaned.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : cleaned
        return "Edit with AI: \(truncated)"
    }
}
