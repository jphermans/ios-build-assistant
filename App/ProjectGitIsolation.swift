import Foundation

/// Opt-in git isolation for Kanban cards: when "Git branch per task" is on and
/// the project folder is a git repository with a clean working tree, each card
/// runs on its own branch (`kanban/<slug>-<id>`). Done cards keep the branch
/// and offer Merge; a failing card's branch is deleted and the original branch
/// is restored. Without git (or with a dirty tree) the runner falls back to the
/// existing ProjectBackupStore snapshots unchanged.
enum ProjectGitIsolation {
    static let enabledKey = "kanban.gitBranchPerTask.v1"

    struct CommandResult {
        let status: Int32
        let output: String
        var ok: Bool { status == 0 }
    }

    static var isEnabled: Bool {
        get { SettingsDatabase.bool(forKey: enabledKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: enabledKey) }
    }

    static func branchName(for task: KanbanTask) -> String {
        let rawTitle = task.title.lowercased()
        var slug = ""
        var lastWasDash = false
        for scalar in rawTitle.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash, !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
            if slug.count >= 32 { break }
        }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "task" }
        let short = String(task.id.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()
        return "kanban/\(slug)-\(short)"
    }

    static func isGitRepo(_ folder: URL) -> Bool {
        LocalGitHistory.hasGitRepository(folder)
    }

    static func run(_ arguments: [String], in folder: URL) throws -> CommandResult {
        let result = try LocalGitHistory.git(arguments, in: folder)
        return CommandResult(status: result.status, output: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func currentBranch(in folder: URL) throws -> String {
        let result = try run(["rev-parse", "--abbrev-ref", "HEAD"], in: folder)
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isClean(_ folder: URL) throws -> Bool {
        let result = try run(["status", "--porcelain"], in: folder)
        return result.ok && result.output.isEmpty
    }

    static func branchExists(_ name: String, in folder: URL) -> Bool {
        guard let result = try? run(["rev-parse", "--verify", "--quiet", "refs/heads/\(name)"], in: folder) else { return false }
        return result.ok
    }

    /// Creates and checks out `branch` from the current HEAD. Requires a
    /// clean working tree and a repository; returns the branch name.
    static func createBranch(_ branch: String, in folder: URL) throws -> String {
        guard isGitRepo(folder) else {
            throw NSError(domain: "ProjectGitIsolation", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not a git repository: \(folder.path)"])
        }
        let original = try currentBranch(in: folder)
        guard original != "HEAD" else {
            throw NSError(domain: "ProjectGitIsolation", code: 2, userInfo: [NSLocalizedDescriptionKey: "Detached HEAD — check out a branch before using branch-per-task."])
        }
        guard try isClean(folder) else {
            throw NSError(domain: "ProjectGitIsolation", code: 3, userInfo: [NSLocalizedDescriptionKey: "Working tree has uncommitted changes — commit or stash them first."])
        }
        if branchExists(branch, in: folder) {
            throw NSError(domain: "ProjectGitIsolation", code: 4, userInfo: [NSLocalizedDescriptionKey: "Branch \(branch) already exists."])
        }
        let result = try run(["checkout", "-b", branch], in: folder)
        guard result.ok else {
            throw NSError(domain: "ProjectGitIsolation", code: 5, userInfo: [NSLocalizedDescriptionKey: "git checkout -b \(branch) failed: \(result.output)"])
        }
        return branch
    }

    /// Returns to `branch` (checkout), keeping working changes if needed.
    static func checkout(_ branch: String, in folder: URL) throws {
        let result = try run(["checkout", branch], in: folder)
        guard result.ok else {
            throw NSError(domain: "ProjectGitIsolation", code: 6, userInfo: [NSLocalizedDescriptionKey: "git checkout \(branch) failed: \(result.output)"])
        }
    }

    /// Deletes a local branch (force). Used when a card fails before Done.
    static func deleteBranch(_ branch: String, in folder: URL) {
        _ = try? run(["branch", "-D", branch], in: folder)
    }

    /// Commits all changes on the current branch so the branch is mergeable.
    static func commitAll(message: String, in folder: URL) throws {
        _ = try run(["add", "-A"], in: folder)
        let diff = try run(["diff", "--cached", "--quiet"], in: folder)
        guard diff.status == 1 else { return }
        let name = try? run(["config", "--get", "user.name"], in: folder)
        if (name?.output ?? "").isEmpty { _ = try run(["config", "user.name", LocalGitHistory.fallbackName], in: folder) }
        let email = try? run(["config", "--get", "user.email"], in: folder)
        if (email?.output ?? "").isEmpty { _ = try run(["config", "user.email", LocalGitHistory.fallbackEmail], in: folder) }
        let commit = try run(["commit", "-m", message], in: folder)
        guard commit.ok else {
            throw NSError(domain: "ProjectGitIsolation", code: 7, userInfo: [NSLocalizedDescriptionKey: "git commit failed: \(commit.output)"])
        }
    }

    /// Merges `branch` into the current branch with a merge commit. Fails
    /// cleanly (aborting the merge) on conflicts so the working tree stays intact.
    static func merge(_ branch: String, into target: String, in folder: URL, message: String? = nil) throws -> String {
        try checkout(target, in: folder)
        let merge = try run(["merge", "--no-ff", "-m", message ?? "Merge \(branch)", branch], in: folder)
        guard merge.ok else {
            _ = try? run(["merge", "--abort"], in: folder)
            throw NSError(domain: "ProjectGitIsolation", code: 8, userInfo: [NSLocalizedDescriptionKey: "Merge of \(branch) into \(target) failed (conflicts?): \(merge.output.prefix(400))"])
        }
        return merge.output
    }
}
