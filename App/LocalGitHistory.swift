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

/// Summarises whether the local repository has work that has not reached
/// GitHub yet. Used to mark the Push to GitHub button with a
/// "New commit ready" badge.
struct GitPushStatus: Equatable {
    var hasRepository: Bool = false
    var hasRemote: Bool = false
    var hasHead: Bool = false
    var changedFiles: Int = 0
    var unpushedCommits: Int = 0

    static let empty = GitPushStatus()

    var needsPush: Bool {
        guard hasRepository else { return false }
        if changedFiles > 0 || unpushedCommits > 0 { return true }
        return hasHead && !hasRemote
    }

    var badgeText: String? {
        needsPush ? "New commit ready" : nil
    }

    var tooltip: String {
        guard hasRepository else { return "Not a Git repository yet — Push can initialize one and publish." }
        if !needsPush { return "Everything is pushed — no new local commits or changes." }
        var parts: [String] = []
        if unpushedCommits > 0 {
            parts.append("\(unpushedCommits) local commit\(unpushedCommits == 1 ? "" : "s") not pushed")
        }
        if changedFiles > 0 {
            parts.append("\(changedFiles) file\(changedFiles == 1 ? "" : "s") changed since the last commit")
        }
        if !hasRemote, hasHead {
            parts.append("no GitHub remote configured yet")
        } else if !hasRemote, !hasHead {
            parts.append("repository has no commits yet")
        }
        return "New commit ready — " + parts.joined(separator: "; ") + ". Push to GitHub to publish the latest code."
    }
}

extension LocalGitHistory {
    static func currentBranch(in folder: URL) -> String? {
        guard let result = try? git(["rev-parse", "--abbrev-ref", "HEAD"], in: folder), result.status == 0 else { return nil }
        let name = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "HEAD" ? nil : name
    }

    /// Reads working-tree changes, local commits ahead of the remote branch and
    /// remote configuration without contacting GitHub or changing anything.
    static func pushStatus(for folder: URL) -> GitPushStatus {
        guard gitAvailable, hasGitRepository(folder) else { return .empty }
        var status = GitPushStatus(hasRepository: true)
        if let porcelain = try? git(["status", "--porcelain"], in: folder), porcelain.status == 0 {
            status.changedFiles = porcelain.output.split(whereSeparator: \.isNewline)
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        }
        if let remote = try? git(["remote", "get-url", "origin"], in: folder), remote.status == 0 {
            status.hasRemote = !remote.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let head = try? git(["rev-parse", "--verify", "--quiet", "HEAD"], in: folder)
        guard let head, head.status == 0 else { return status }
        status.hasHead = true
        let commitCount = Int((try? git(["rev-list", "--count", "HEAD"], in: folder))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        guard status.hasRemote else {
            status.unpushedCommits = max(0, commitCount)
            return status
        }
        let branch = currentBranch(in: folder) ?? "main"
        var remoteRef = "refs/remotes/origin/\(branch)"
        if let upstream = try? git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], in: folder),
           upstream.status == 0, !upstream.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            remoteRef = upstream.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let exists = try? git(["rev-parse", "--verify", "--quiet", remoteRef], in: folder), exists.status == 0 {
            if let ahead = try? git(["rev-list", "--count", "\(remoteRef)..HEAD"], in: folder), ahead.status == 0 {
                status.unpushedCommits = max(0, Int(ahead.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0)
            }
        } else {
            // A remote exists but this branch has never been pushed there.
            status.unpushedCommits = max(1, commitCount)
        }
        return status
    }
}
