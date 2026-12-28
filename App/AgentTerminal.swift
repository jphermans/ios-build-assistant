import Foundation
import Darwin

// : optional a0lite-style persistent terminal tool for the built-in
// coding agent. Off by default. The workspace folder must be explicitly
// trusted before any command runs; safe read-only commands run automatically
// after trust, while all other commands require approval (or an explicit
// always-allow entry for that exact command in that folder). Foreground
// commands share one persistent bash session; background commands run in a
// detached process group. Timeouts and close() kill the whole process group.

enum AgentTerminalSettings {
    static let enabledKey = "agent.terminal.enabled.v1"
    static let trustedFoldersKey = "agent.terminal.trustedFolders.v1"
    static let allowedCommandsPrefix = "agent.terminal.allowedCommands."
    static let maxAllowedCommandsPerFolder = 40
    static let maxOutputCharacters = 20_000
    static let defaultTimeout: TimeInterval = 30
    static let maxTimeout: TimeInterval = 300

    static var isEnabled: Bool {
        SettingsDatabase.bool(forKey: enabledKey, default: false)
    }

    static func setEnabled(_ enabled: Bool) {
        SettingsDatabase.set(enabled, forKey: enabledKey)
    }

    static func canonicalFolder(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Per-project terminal approval file stored inside the project folder at
    /// `.iosbuildassistant/terminal-approvals.json`. Choosing **Trust This
    /// Folder** remembers the approval for this project in this file, so later
    /// runs (even after restarting the app or resetting settings.sqlite3) do not
    /// ask again. A new project has its own folder and therefore starts fresh.
    static let projectApprovalRelativePath = ".iosbuildassistant/terminal-approvals.json"

    static func projectApprovalFileURL(for folder: URL) -> URL {
        canonicalFolder(folder).appendingPathComponent(projectApprovalRelativePath, isDirectory: false)
    }

    static func projectApprovals(folder: URL) -> AgentTerminalProjectApprovals? {
        let url = projectApprovalFileURL(for: folder)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AgentTerminalProjectApprovals.self, from: data)
    }

    @discardableResult
    static func saveProjectApprovals(_ approvals: AgentTerminalProjectApprovals, folder: URL) -> Bool {
        let canonical = canonicalFolder(folder)
        let url = projectApprovalFileURL(for: canonical)
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var updated = approvals
            updated.project = canonical.path
            updated.updatedAt = Date()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(updated)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func isProjectTerminalApproved(folder: URL) -> Bool {
        projectApprovals(folder: folder)?.terminalApproved == true
    }

    /// Persists a project-level terminal approval file. Existing approved
    /// command entries in the file are preserved.
    static func approveProject(folder: URL) {
        let canonical = canonicalFolder(folder)
        var approvals = projectApprovals(folder: canonical) ?? AgentTerminalProjectApprovals(project: canonical.path)
        approvals.terminalApproved = true
        if approvals.approvedAt == nil { approvals.approvedAt = Date() }
        _ = saveProjectApprovals(approvals, folder: canonical)
    }

    /// Removes the per-project terminal approval while preserving the rest of
    /// `.iosbuildassistant/` (for example the project-context digest).
    static func revokeProjectApproval(folder: URL) {
        try? FileManager.default.removeItem(at: projectApprovalFileURL(for: folder))
    }

    /// Optional extra environment variables for the interactive shell and the
    /// persistent terminal tool ("KEY=value" per line; protected keys ignored).
    static let environmentKey = "agent.terminal.env.v1"
    /// Read-only mode disables typing commands into the interactive PTY sheet.
    static let readOnlyKey = "agent.terminal.readOnly.v1"

    static var isReadOnly: Bool {
        get { SettingsDatabase.bool(forKey: readOnlyKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: readOnlyKey) }
    }

    static var environmentText: String {
        get { SettingsDatabase.string(forKey: environmentKey) ?? "" }
        set { SettingsDatabase.set(newValue, forKey: environmentKey) }
    }

    private static let protectedEnvironmentKeys: Set<String> = ["PATH", "HOME", "USER", "LOGNAME", "SHELL", "TERM", "TMPDIR", "LANG", "LC_ALL", "PS1"]

    static func environmentVariables(from text: String? = nil) -> [String: String] {
        let raw = text ?? environmentText
        var result: [String: String] = [:]
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[trimmed.startIndex..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !protectedEnvironmentKeys.contains(key) else { continue }
            guard key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { continue }
            result[key] = value
        }
        return result
    }

    static func trustedFolders() -> [String] {
        var paths: [String] = []
        var seen = Set<String>()
        if let raw = SettingsDatabase.string(forKey: trustedFoldersKey),
           let data = raw.data(using: .utf8),
           let persisted = try? JSONDecoder().decode([String].self, from: data) {
            for path in persisted.map({ canonicalFolder(URL(fileURLWithPath: $0)).path }) where seen.insert(path).inserted {
                // Never expose trusted folders whose folder no longer exists
                // (deleted in Finder or removed with its project).
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                paths.append(path)
            }
        }
        // Include projects approved through their in-folder approval file even
        // if settings.sqlite3 trusted-folder state was cleared or reset.
        for project in ProjectFileStore.projects() {
            let folder = project.folderURL
            guard isProjectTerminalApproved(folder: folder) else { continue }
            let path = canonicalFolder(folder).path
            if seen.insert(path).inserted { paths.append(path) }
        }
        return paths
    }

    /// Removes trusted-folder entries whose folder no longer exists on disk
    /// (deleted in Finder, moved, or removed together with its project) and
    /// clears the saved Always-Allow command lists for those folders. Returns
    /// the canonical paths that were removed. Folders that still exist are
    /// kept untouched.
    @discardableResult
    static func pruneMissingTrustedFolders() -> [String] {
        guard let raw = SettingsDatabase.string(forKey: trustedFoldersKey),
              let data = raw.data(using: .utf8),
              let persisted = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        let fm = FileManager.default
        var kept: [URL] = []
        var keptPaths = Set<String>()
        var removed: [String] = []
        for value in persisted {
            let folder = canonicalFolder(URL(fileURLWithPath: value, isDirectory: true))
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                if keptPaths.insert(folder.path).inserted {
                    kept.append(folder)
                }
            } else if !removed.contains(folder.path) {
                removed.append(folder.path)
                SettingsDatabase.remove(forKey: allowedCommandsKey(for: folder))
            }
        }
        if !removed.isEmpty {
            saveTrustedFolders(kept)
        }
        return removed
    }

    static func saveTrustedFolders(_ folders: [URL]) {
        var seen = Set<String>()
        var paths: [String] = []
        for folder in folders {
            let path = canonicalFolder(folder).path
            if seen.insert(path).inserted { paths.append(path) }
        }
        guard let data = try? JSONEncoder().encode(paths),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: trustedFoldersKey)
    }

    static func isTrusted(folder: URL) -> Bool {
        let canonical = canonicalFolder(folder)
        if isProjectTerminalApproved(folder: canonical) { return true }
        return trustedFolders().contains(canonical.path)
    }

    static func trust(folder: URL) {
        let canonical = canonicalFolder(folder)
        // Save the per-project approval file first; Settings → Terminal and
        // legacy checks still see the folder in the SQLite trusted list too.
        approveProject(folder: canonical)
        if let raw = SettingsDatabase.string(forKey: trustedFoldersKey),
           let data = raw.data(using: .utf8),
           let persisted = try? JSONDecoder().decode([String].self, from: data) {
            var folders = persisted.map { URL(fileURLWithPath: $0) }
            if !folders.contains(where: { canonicalFolder($0).path == canonical.path }) {
                folders.append(canonical)
                saveTrustedFolders(folders)
            }
        } else if isProjectTerminalApproved(folder: canonical) {
            // Ensure a legacy or cleared SQLite trusted list gets the folder for Settings UI.
            let existing = trustedFolders().map { URL(fileURLWithPath: $0) }
            let folders = existing.contains(where: { canonicalFolder($0).path == canonical.path }) ? existing : existing + [canonical]
            saveTrustedFolders(folders)
        }
    }

    static func untrust(folder: URL) {
        let canonical = canonicalFolder(folder)
        revokeProjectApproval(folder: canonical)
        let folders = trustedFolders().map { URL(fileURLWithPath: $0) }
            .filter { canonicalFolder($0).path != canonical.path }
            .filter { !isProjectTerminalApproved(folder: $0) }
        saveTrustedFolders(folders)
        SettingsDatabase.remove(forKey: allowedCommandsKey(for: canonical))
    }

    static func firstTrustedFolder() -> URL? {
        trustedFolders().first.map { URL(fileURLWithPath: $0) }
    }

    static func allowedCommandsKey(for folder: URL) -> String {
        "\(allowedCommandsPrefix)\(ProjectBackupStore.projectHash(for: canonicalFolder(folder)))"
    }

    static func allowedCommands(for folder: URL) -> [String] {
        guard let raw = SettingsDatabase.string(forKey: allowedCommandsKey(for: folder)),
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return list
    }

    static func normalizedCommand(_ command: String) -> String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isCommandAlwaysAllowed(_ command: String, folder: URL) -> Bool {
        let normalized = normalizedCommand(command)
        return allowedCommands(for: folder).contains(normalized)
    }

    static func allowCommand(_ command: String, folder: URL) {
        let normalized = normalizedCommand(command)
        guard !normalized.isEmpty else { return }
        var list = allowedCommands(for: folder)
        guard !list.contains(normalized) else { return }
        list.append(normalized)
        if list.count > maxAllowedCommandsPerFolder {
            list = Array(list.suffix(maxAllowedCommandsPerFolder))
        }
        guard let data = try? JSONEncoder().encode(list),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: allowedCommandsKey(for: folder))
    }

    static func removeAllowedCommand(_ command: String, folder: URL) {
        let normalized = normalizedCommand(command)
        var list = allowedCommands(for: folder)
        list.removeAll { $0 == normalized }
        let key = allowedCommandsKey(for: folder)
        guard !list.isEmpty else {
            SettingsDatabase.remove(forKey: key)
            return
        }
        guard let data = try? JSONEncoder().encode(list),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: key)
    }

    static func clearAllowedCommands(for folder: URL) {
        SettingsDatabase.remove(forKey: allowedCommandsKey(for: canonicalFolder(folder)))
    }

    static func allowedCommandGroups() -> [AgentTerminalAllowedCommandGroup] {
        trustedFolders().compactMap { path in
            let folder = URL(fileURLWithPath: path)
            let commands = allowedCommands(for: folder)
            guard !commands.isEmpty else { return nil }
            return AgentTerminalAllowedCommandGroup(folder: path, commands: commands)
        }
    }

    static func clearAlwaysAllowedCommands() {
        for key in SettingsDatabase.keys() where key.hasPrefix(allowedCommandsPrefix) {
            SettingsDatabase.remove(forKey: key)
        }
    }
}

/// Codable contents of a project's `.iosbuildassistant/terminal-approvals.json`.
/// The file lives inside the project folder, so a new project starts with no
/// approvals and each existing project keeps its own remembered decision.
struct AgentTerminalProjectApprovals: Codable, Equatable {
    var version: Int = 1
    var project: String
    var terminalApproved: Bool = false
    var approvedAt: Date?
    var updatedAt: Date?
    var approvedCommands: [String] = []

    init(project: String, terminalApproved: Bool = false, approvedAt: Date? = nil, updatedAt: Date? = nil, approvedCommands: [String] = []) {
        self.project = project
        self.terminalApproved = terminalApproved
        self.approvedAt = approvedAt
        self.updatedAt = updatedAt
        self.approvedCommands = approvedCommands
    }
}

struct AgentTerminalAllowedCommandGroup: Identifiable, Equatable {
    let folder: String
    let commands: [String]
    var id: String { folder }
}

struct AgentTerminalBackgroundStatus: Equatable {
    let id: String
    let command: String
    let output: String
    let running: Bool
}

enum AgentTerminalPolicy {
    /// Only simple, single read-only commands qualify for automatic execution.
    /// Any shell control/metacharacter, pipe, redirection or command
    /// substitution forces explicit approval.
    static func isSafeReadOnlyCommand(_ command: String) -> Bool {
        let trimmed = AgentTerminalSettings.normalizedCommand(command)
        guard !trimmed.isEmpty else { return false }
        let forbidden: [Character] = [";", "|", "&", "<", ">", "`", "$", "(", ")", "{", "}", "\n", "\r", "~"]
        if trimmed.contains(where: { forbidden.contains($0) }) { return false }
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let first = tokens.first else { return false }
        let executable = URL(fileURLWithPath: first).lastPathComponent.lowercased()
        let args = Array(tokens.dropFirst())
        switch executable {
        case "pwd":
            return args.isEmpty
        case "ls", "cat", "head", "tail", "wc", "grep", "rg", "which", "uname", "date":
            return true
        case "git":
            guard let subcommand = args.first?.lowercased() else { return false }
            if ["status", "diff", "log", "show", "rev-parse", "ls-files"].contains(subcommand) {
                return true
            }
            if subcommand == "branch" {
                let flags = args.dropFirst()
                return flags.allSatisfy { ["--list", "-a", "-r", "-v", "-vv", "--all", "--remotes"].contains($0) }
            }
            return false
        case "swift":
            return args == ["--version"]
        case "swiftc":
            // Parse-only checks are read-only. Only plain relative workspace
            // paths are accepted here; flags, absolute paths, parent traversal
            // and quoted/shell-expanded tokens still require approval.
            guard args.first == "-parse" else { return false }
            let paths = args.dropFirst()
            return !paths.isEmpty && paths.allSatisfy { token in
                !token.isEmpty && !token.hasPrefix("-") && !token.hasPrefix("/")
                    && !token.contains("..") && !token.contains("'") && !token.contains("\"")
            }
        case "xcodebuild":
            return args == ["-version"]
        case "xcrun":
            return args.count >= 2 && args[0] == "--find"
        default:
            return false
        }
    }

    static func displayName(for command: String) -> String {
        let tokens = AgentTerminalSettings.normalizedCommand(command).split(whereSeparator: { $0 == " " || $0 == "\t" })
        return tokens.first.map(String.init) ?? "command"
    }
}

private struct TerminalSpawnError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct TerminalSpawnedProcess {
    let pid: pid_t
    let stdinFD: Int32?
    let outputFD: Int32
}

private func terminalCStringArray(_ values: [String]) -> [UnsafeMutablePointer<CChar>?] {
    values.map { $0.withCString { strdup($0) } } + [nil]
}

private func terminalSingleQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

private func terminalEnvironment() -> [String: String] {
    let common = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    let existing = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let path = [existing, common].filter { !$0.isEmpty }.joined(separator: ":")
    let home = NSHomeDirectory()
    let user = NSUserName()
    return [
        "PATH": path,
        "HOME": home,
        "USER": user,
        "LOGNAME": user,
        "SHELL": "/bin/bash",
        "TMPDIR": NSTemporaryDirectory(),
        "LANG": "en_US.UTF-8",
        "LC_ALL": "en_US.UTF-8",
        "TERM": "dumb",
        "NO_COLOR": "1",
    ]
}

private func spawnTerminalProcess(argv: [String], environment: [String: String], stdinPipe: Bool) throws -> TerminalSpawnedProcess {
    var outPipe: [Int32] = [0, 0]
    guard pipe(&outPipe) == 0 else {
        throw TerminalSpawnError("Could not create terminal output pipe: \(String(cString: strerror(errno)))")
    }
    var inPipe: [Int32] = [0, 0]
    if stdinPipe {
        guard pipe(&inPipe) == 0 else {
            close(outPipe[0]); close(outPipe[1])
            throw TerminalSpawnError("Could not create terminal input pipe: \(String(cString: strerror(errno)))")
        }
    }
    let devNullFD: Int32 = stdinPipe ? -1 : open("/dev/null", O_RDONLY)
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    if stdinPipe {
        posix_spawn_file_actions_adddup2(&actions, inPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_addclose(&actions, inPipe[0])
        posix_spawn_file_actions_addclose(&actions, inPipe[1])
    } else if devNullFD >= 0 {
        posix_spawn_file_actions_adddup2(&actions, devNullFD, STDIN_FILENO)
        posix_spawn_file_actions_addclose(&actions, devNullFD)
    }
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO)
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDERR_FILENO)
    posix_spawn_file_actions_addclose(&actions, outPipe[0])
    posix_spawn_file_actions_addclose(&actions, outPipe[1])

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP))
    posix_spawnattr_setpgroup(&attributes, 0)

    let cArgs = terminalCStringArray(argv)
    defer { cArgs.compactMap { $0 }.forEach { free($0) } }
    let cEnv = terminalCStringArray(environment.map { "\($0.key)=\($0.value)" })
    defer { cEnv.compactMap { $0 }.forEach { free($0) } }
    var pid: pid_t = 0
    let result = argv[0].withCString { executable in
        posix_spawn(&pid, executable, &actions, &attributes, cArgs, cEnv)
    }
    if devNullFD >= 0 { close(devNullFD) }
    if result != 0 {
        close(outPipe[0]); close(outPipe[1])
        if stdinPipe { close(inPipe[0]); close(inPipe[1]) }
        throw TerminalSpawnError("Could not start terminal process: \(String(cString: strerror(result)))")
    }
    if stdinPipe {
        close(inPipe[0])
        close(outPipe[1])
        return TerminalSpawnedProcess(pid: pid, stdinFD: inPipe[1], outputFD: outPipe[0])
    }
    close(outPipe[1])
    return TerminalSpawnedProcess(pid: pid, stdinFD: nil, outputFD: outPipe[0])
}

private func reapTerminalProcess(_ pid: pid_t) {
    DispatchQueue.global(qos: .utility).async {
        var status: Int32 = 0
        waitpid(pid, &status, 0)
    }
}

private final class TerminalBackgroundSession {
    let id: String
    let pid: pid_t
    let outputFD: Int32
    let command: String
    let workspaceSnapshot: AgentTerminalWorkspaceSnapshot?
    private let lock = NSLock()
    private var buffer = ""
    private var running = true
    private var finalized = false

    init(id: String, pid: pid_t, outputFD: Int32, command: String, workspaceSnapshot: AgentTerminalWorkspaceSnapshot?) {
        self.id = id
        self.pid = pid
        self.outputFD = outputFD
        self.command = command
        self.workspaceSnapshot = workspaceSnapshot
    }

    /// Returns true exactly once so backup finalisation and stopped events are
    /// emitted once whether the process exits, is stopped or the run closes.
    func claimFinalize() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finalized { return false }
        finalized = true
        return true
    }

    func append(_ text: String) {
        lock.lock()
        buffer += text
        if buffer.count > 120_000 {
            buffer = String(buffer.suffix(80_000))
        }
        lock.unlock()
    }

    func markExited() {
        lock.lock()
        running = false
        lock.unlock()
    }

    var snapshot: (output: String, running: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (buffer, running)
    }

    func setRunning(_ value: Bool) {
        lock.lock()
        running = value
        lock.unlock()
    }
}

private struct TerminalCommandResult {
    let output: String
    let exitCode: Int32?
    let timedOut: Bool
    let error: String?
    var failureKind: AgentTerminalFailureKind? = nil

    var isError: Bool { error != nil || timedOut || exitCode == nil }

    func formatted(command: String, timeout: TimeInterval) -> String {
        var text = "Terminal output (\(command)):\n"
        if let error {
            text += "ERROR: \(error)\n"
        }
        if timedOut {
            text += "Timed out after \(Int(timeout))s — the terminal session was restarted.\n"
        } else if let exitCode {
            text += "Exit code: \(exitCode)\n"
        }
        if output.isEmpty {
            text += "(no output)"
        } else {
            text += output
        }
        return text
    }
}

final class AgentTerminalSession {
    let rootURL: URL
    private let approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)?
    private let onOutput: (@MainActor (String) -> Void)?
    private let onEvent: (@MainActor (AgentTerminalEvent) -> Void)?
    private let backupRecorder: AgentBackupRecorder?
    /// Verification runs opt out of workspace snapshots/backups because they
    /// only parse/build and must not modify the project sources.
    let captureSnapshots: Bool
    private let stateLock = NSLock()

    private final class ShellState {
        let pid: pid_t
        let stdinFD: Int32
        let outputFD: Int32
        init(pid: pid_t, stdinFD: Int32, outputFD: Int32) {
            self.pid = pid
            self.stdinFD = stdinFD
            self.outputFD = outputFD
        }
    }

    private final class PendingCommand {
        let id: String
        let marker: String
        let command: String
        let snapshot: AgentTerminalWorkspaceSnapshot?
        let continuation: CheckedContinuation<TerminalCommandResult, Never>
        var buffer = ""
        var finished = false

        init(id: String, marker: String, command: String, snapshot: AgentTerminalWorkspaceSnapshot?, continuation: CheckedContinuation<TerminalCommandResult, Never>) {
            self.id = id
            self.marker = marker
            self.command = command
            self.snapshot = snapshot
            self.continuation = continuation
        }
    }

    private var shell: ShellState?
    private var pending: PendingCommand?
    private var backgroundSessions: [String: TerminalBackgroundSession] = [:]
    private var nextBackgroundNumber = 1
    private var trustForThisRun = false
    private var closed = false

    init(
        rootURL: URL,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil,
        backupRecorder: AgentBackupRecorder? = nil,
        captureSnapshots: Bool = true,
        onEvent: (@MainActor (AgentTerminalEvent) -> Void)? = nil
    ) {
        self.rootURL = AgentTerminalSettings.canonicalFolder(rootURL)
        self.approval = approval
        self.onOutput = onOutput
        self.backupRecorder = backupRecorder
        self.captureSnapshots = captureSnapshots
        self.onEvent = onEvent
    }

    /// Emits the initial Agent Terminal transcript row for this run.
    func emitSessionStarted() async {
        let trusted = trustForThisRun || AgentTerminalSettings.isTrusted(folder: rootURL)
        await emitEvent(AgentTerminalEvent(
            kind: .session,
            title: trusted ? "Terminal ready — folder trusted" : "Terminal ready — folder trust required",
            detail: trusted ? "Safe read-only commands run automatically; other commands ask first." : "The first terminal command will ask Trust This Folder.",
            folder: rootURL.path
        ))
    }

    private func emitEvent(_ event: AgentTerminalEvent) async {
        await onEvent?(event)
    }

    private func emitEventLater(_ event: AgentTerminalEvent) {
        Task { @MainActor [onEvent] in onEvent?(event) }
    }

    deinit { close() }

    func toolSpecs() -> [AgentToolSpec] {
        [
            AgentToolSpec(
                name: "terminal",
                description: "Run a command in the trusted project folder and return its output. Foreground commands share one session (cd and exports persist); set background=true for a long-running command and use terminal_control to list, read output or stop it. Read-only commands run directly after folder trust; other commands ask the user for approval. Output is capped at \(AgentTerminalSettings.maxOutputCharacters) characters; timeout defaults to \(Int(AgentTerminalSettings.defaultTimeout))s (max \(Int(AgentTerminalSettings.maxTimeout))s).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "command": ["type": "string", "description": "Shell command to run."],
                        "timeout": ["type": "integer", "description": "Timeout in seconds for foreground commands (default 30, max 300)."],
                        "background": ["type": "boolean", "description": "Start the command as a detached background process (optional, default false)."],
                    ],
                    "required": ["command"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "terminal_control",
                description: "Inspect or stop background terminal sessions started by the terminal tool.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["list", "output", "stop"], "description": "list sessions, read one session's output, or stop it."],
                        "id": ["type": "string", "description": "Background session id such as bg-1 (required for output and stop)."],
                    ],
                    "required": ["action"],
                    "additionalProperties": false,
                ]
            ),
        ]
    }

    static func promptSection() -> String {
        """

        === AGENT TERMINAL ===
        The optional `terminal` tool can inspect and run simple project commands inside the trusted workspace folder when needed.
        - Use foreground mode for normal short commands; use background mode only for long-running commands and stop them with `terminal_control` when finished.
        - Keep commands short and stay inside the workspace. Read-only commands run directly after folder trust; other commands ask the user for approval, and denials must be respected.
        - After changing Swift sources you may check syntax by running `swiftc -parse` on the changed files through the terminal and fix any errors it reports before finishing.
        - When you finish, return the required complete Swift files as ===FILE: blocks.
        """
    }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        guard let args = parseArguments(call.arguments) else {
            return AgentWorkspaceToolResult(text: "Terminal tool arguments must be a JSON object.", isError: true)
        }
        if call.name == "terminal_control" {
            return await handleControl(args)
        }
        guard call.name == "terminal" else {
            return AgentWorkspaceToolResult(text: "Unknown terminal tool: \(call.name)", isError: true)
        }
        guard let rawCommand = args["command"] as? String else {
            return AgentWorkspaceToolResult(text: "Missing required terminal argument: command.", isError: true)
        }
        let command = AgentTerminalSettings.normalizedCommand(rawCommand)
        guard !command.isEmpty else {
            return AgentWorkspaceToolResult(text: "Terminal command must not be empty.", isError: true)
        }
        if let trustError = await ensureFolderTrusted() {
            return AgentWorkspaceToolResult(text: trustError, isError: true, terminalFailure: .trustNotGranted)
        }
        if let approvalError = await ensureCommandApproval(command: command) {
            return AgentWorkspaceToolResult(text: approvalError, isError: true, terminalFailure: .approvalNotGranted)
        }
        try? Task.checkCancellation()
        let safeReadOnly = AgentTerminalPolicy.isSafeReadOnlyCommand(command)
        let background = (args["background"] as? Bool) ?? false
        // Snapshot the workspace before commands that can modify files. Safe
        // read-only commands never take a snapshot; every other approved
        // command gets original files preserved for Revert Last AI Edit/Fix.
        let snapshot: AgentTerminalWorkspaceSnapshot? = (safeReadOnly || !captureSnapshots) ? nil : AgentTerminalWorkspaceSnapshot.capture(rootURL: rootURL)
        if !safeReadOnly, captureSnapshots, snapshot == nil {
            await log("Agent terminal: file backup snapshot could not be created for this command (workspace too large or unreadable); the command will run without automatic revert coverage.")
        }
        if background {
            return await startBackground(command: command, snapshot: snapshot)
        }
        let requested = (args["timeout"] as? Int) ?? (args["timeout"] as? NSNumber)?.intValue ?? Int(AgentTerminalSettings.defaultTimeout)
        let timeout = min(max(TimeInterval(requested), 1), AgentTerminalSettings.maxTimeout)
        await emitEvent(AgentTerminalEvent(
            kind: .commandStarted,
            title: "Running command",
            command: command,
            detail: safeReadOnly ? "Safe read-only command — runs automatically." : "Approved command.",
            folder: rootURL.path
        ))
        let startedAt = Date()
        let result = await runForeground(command: command, timeout: timeout, snapshot: snapshot)
        let duration = Date().timeIntervalSince(startedAt)
        let detail: String?
        if let error = result.error { detail = error }
        else if result.timedOut { detail = "Timed out — shell process group stopped and restarted on next command." }
        else { detail = nil }
        await emitEvent(AgentTerminalEvent(
            kind: .commandFinished,
            title: result.isError ? "Command failed" : "Command finished",
            command: command,
            detail: detail,
            output: result.output.isEmpty ? "(no output)" : result.output,
            exitCode: result.exitCode,
            duration: duration,
            folder: rootURL.path,
            isError: result.isError
        ))
        await finalizeSnapshot(snapshot, command: command)
        let failure: AgentTerminalFailureKind?
        if result.timedOut {
            failure = .timedOut
        } else if let kind = result.failureKind {
            failure = kind
        } else {
            failure = nil
        }
        return AgentWorkspaceToolResult(
            text: result.formatted(command: command, timeout: timeout),
            isError: result.isError,
            terminalFailure: failure
        )
    }

    /// Stops a background session on behalf of the visible transcript Stop button.
    func stopBackground(id: String) {
        stateLock.lock()
        let session = backgroundSessions[id]
        stateLock.unlock()
        guard let session else { return }
        kill(-session.pid, SIGKILL)
        session.setRunning(false)
        guard session.claimFinalize() else { return }
        let finishedEvent = AgentTerminalEvent(
            kind: .backgroundStopped,
            title: "Stopped background session \(id)",
            command: session.command,
            detail: "pid \(session.pid) was terminated.",
            sessionID: id,
            folder: rootURL.path,
            isError: false
        )
        emitEventLater(finishedEvent)
        finalizeSnapshotLater(session.workspaceSnapshot, command: session.command)
    }

    /// Terminates the persistent shell and all background process groups.
    /// Safe to call multiple times; called from AgentToolRuntime.close/defer.
    func close() {
        stateLock.lock()
        guard !closed else { stateLock.unlock(); return }
        closed = true
        let shellToKill = shell
        let pendingToFail = pending
        let backgrounds = Array(backgroundSessions.values)
        shell = nil
        pending = nil
        backgroundSessions.removeAll()
        stateLock.unlock()

        if let shellToKill {
            kill(-shellToKill.pid, SIGKILL)
            Darwin.close(shellToKill.stdinFD)
        }
        if let pendingToFail, !pendingToFail.finished {
            pendingToFail.finished = true
            pendingToFail.continuation.resume(returning: TerminalCommandResult(output: pendingToFail.buffer, exitCode: nil, timedOut: false, error: "The terminal session was closed.", failureKind: .sessionUnavailable))
            finalizeSnapshotLater(pendingToFail.snapshot, command: pendingToFail.command)
        }
        for session in backgrounds {
            kill(-session.pid, SIGKILL)
            session.setRunning(false)
            if session.claimFinalize() {
                emitEventLater(AgentTerminalEvent(
                    kind: .backgroundStopped,
                    title: "Stopped background session \(session.id)",
                    command: session.command,
                    detail: "Run finished — background process group terminated.",
                    sessionID: session.id,
                    folder: rootURL.path
                ))
                finalizeSnapshotLater(session.workspaceSnapshot, command: session.command)
            }
        }
    }

    // MARK: - Approval

    private func ensureFolderTrusted() async -> String? {
        if trustForThisRun || AgentTerminalSettings.isTrusted(folder: rootURL) { return nil }
        guard let approval else {
            let message = "Terminal folder is not trusted: \(rootURL.path). Enable and trust it in Settings → Terminal first."
            await emitEvent(AgentTerminalEvent(kind: .trustResolved, title: "Folder is not trusted", detail: message, folder: rootURL.path, isError: true))
            return message
        }
        await emitEvent(AgentTerminalEvent(
            kind: .trustRequired,
            title: "Waiting for folder trust approval",
            detail: "Choose Trust This Folder in the approval sheet to allow terminal commands in this folder.",
            folder: rootURL.path
        ))
        let request = AgentToolApprovalRequest(
            toolName: "Terminal · Trust Folder",
            path: rootURL.path,
            details: "The agent wants to run shell commands in this folder:\n\(rootURL.path)\n\nTrust This Folder saves a project approval file inside this project and lets terminal commands run here without asking again for this project. A new project needs its own approval. Allow Once trusts only for this run; Deny blocks terminal access.",
            source: "Agent Terminal",
            alwaysAllowTitle: "Trust This Folder"
        )
        switch await approval(request) {
        case .allowOnce:
            trustForThisRun = true
            await emitEvent(AgentTerminalEvent(kind: .trustResolved, title: "Folder trusted for this run", folder: rootURL.path))
            return nil
        case .allowAlwaysInProject:
            trustForThisRun = true
            AgentTerminalSettings.trust(folder: rootURL)
            await emitEvent(AgentTerminalEvent(kind: .trustResolved, title: "Folder trusted and saved for this project", detail: "Terminal approval saved to \(AgentTerminalSettings.projectApprovalRelativePath); this project will not ask again. A new project needs its own approval.", folder: rootURL.path))
            await log("Agent terminal: project terminal approval saved to \(AgentTerminalSettings.projectApprovalFileURL(for: rootURL).path) — \(rootURL.path)")
            return nil
        case .deny:
            let message = "The user denied terminal access to \(rootURL.path)."
            await emitEvent(AgentTerminalEvent(kind: .trustResolved, title: "Folder trust denied", detail: message, folder: rootURL.path, isError: true))
            return message
        }
    }

    private func ensureCommandApproval(command: String) async -> String? {
        let permission = AgentPermissionRules.evaluate(scope: .shell, action: command, target: command, projectFolder: rootURL)
        switch permission {
        case .deny(let ruleName):
            let message = "Blocked by permission rule “\(ruleName)” for terminal command: \(AgentTerminalPolicy.displayName(for: command))"
            await emitEvent(AgentTerminalEvent(kind: .commandDenied, title: "Command blocked by permission rule", command: command, detail: message, folder: rootURL.path, isError: true))
            await log("Agent terminal: permission rule “\(ruleName)” blocked command in \(rootURL.path) — \(AgentTerminalPolicy.displayName(for: command))")
            return message
        case .allow(let ruleName):
            if let ruleName {
                await log("Agent terminal: permission rule “\(ruleName)” allowed command in \(rootURL.path) — \(AgentTerminalPolicy.displayName(for: command))")
            }
            return nil
        case .ask(let ruleName):
            if ruleName == nil {
                if AgentTerminalPolicy.isSafeReadOnlyCommand(command) { return nil }
                // Once the folder is trusted for this project (via the saved project
                // approval file or a fresh Trust This Folder decision), do not ask
                // again for this project unless an explicit Ask rule matched above.
                if trustForThisRun || AgentTerminalSettings.isProjectTerminalApproved(folder: rootURL) || AgentTerminalSettings.isTrusted(folder: rootURL) { return nil }
                if AgentTerminalSettings.isCommandAlwaysAllowed(command, folder: rootURL) { return nil }
            }
        }
        guard let approval else {
            let message = "Terminal command requires approval in this folder. Approve it in the app or enable the safe read-only subset."
            await emitEvent(AgentTerminalEvent(kind: .commandDenied, title: "Command requires approval", command: command, detail: message, folder: rootURL.path, isError: true))
            return message
        }
        await emitEvent(AgentTerminalEvent(
            kind: .commandApprovalRequired,
            title: "Waiting for command approval",
            command: command,
            detail: "Approve this command in the approval sheet to let it run in the terminal.",
            folder: rootURL.path
        ))
        let display = command.count > 800 ? String(command.prefix(800)) + "…" : command
        let request = AgentToolApprovalRequest(
            toolName: "Terminal · \(AgentTerminalPolicy.displayName(for: command))",
            path: rootURL.path,
            details: "Run this shell command in the trusted folder:\n\(display)\n\nThis command is not in the safe read-only set, so it needs approval. It runs in the persistent terminal session unless background mode was requested.",
            source: "Agent Terminal",
            alwaysAllowTitle: "Always Allow This Command in This Folder"
        )
        switch await approval(request) {
        case .allowOnce:
            return nil
        case .allowAlwaysInProject:
            AgentTerminalSettings.allowCommand(command, folder: rootURL)
            await log("Agent terminal: always allow command in \(rootURL.path) — \(AgentTerminalPolicy.displayName(for: command))")
            return nil
        case .deny:
            let message = "The user denied terminal command: \(AgentTerminalPolicy.displayName(for: command))"
            await emitEvent(AgentTerminalEvent(kind: .commandDenied, title: "Command denied", command: command, detail: message, folder: rootURL.path, isError: true))
            return message
        }
    }

    // MARK: - Arguments / control

    private func parseArguments(_ raw: String) -> [String: Any]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [:] }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    private func allBackgroundSessions() -> [TerminalBackgroundSession] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return backgroundSessions.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private func backgroundSession(id: String) -> TerminalBackgroundSession? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return backgroundSessions[id]
    }

    /// Live snapshot for the visible transcript (running state + output so far).
    func backgroundStatus(id: String) -> AgentTerminalBackgroundStatus? {
        guard let session = backgroundSession(id: id) else { return nil }
        let info = session.snapshot
        return AgentTerminalBackgroundStatus(
            id: id,
            command: session.command,
            output: cleanOutput(info.output),
            running: info.running
        )
    }

    private func registerBackgroundSession(pid: pid_t, outputFD: Int32, command: String, snapshot: AgentTerminalWorkspaceSnapshot?) -> TerminalBackgroundSession? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !closed else { return nil }
        let id = "bg-\(nextBackgroundNumber)"
        nextBackgroundNumber += 1
        let session = TerminalBackgroundSession(id: id, pid: pid, outputFD: outputFD, command: command, workspaceSnapshot: snapshot)
        backgroundSessions[id] = session
        return session
    }

    private func handleControl(_ args: [String: Any]) async -> AgentWorkspaceToolResult {
        guard let rawAction = args["action"] as? String else {
            return AgentWorkspaceToolResult(text: "Missing required terminal_control argument: action.", isError: true)
        }
        let action = rawAction.lowercased()
        let id = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch action {
        case "list":
            let sessions = allBackgroundSessions()
            if sessions.isEmpty {
                return AgentWorkspaceToolResult(text: "No background terminal sessions.", isError: false)
            }
            let lines = sessions.map { session -> String in
                let info = session.snapshot
                let outputSize = info.output.utf8.count
                return "\(session.id) pid=\(session.pid) running=\(info.running ? "true" : "false") output=\(outputSize) bytes"
            }
            return AgentWorkspaceToolResult(text: lines.joined(separator: "\n"), isError: false)
        case "output":
            guard !id.isEmpty else {
                return AgentWorkspaceToolResult(text: "Missing background session id for output.", isError: true)
            }
            guard let session = backgroundSession(id: id) else {
                return AgentWorkspaceToolResult(text: "Unknown background session: \(id).", isError: true)
            }
            let info = session.snapshot
            let cleaned = cleanOutput(info.output)
            if cleaned.isEmpty {
                return AgentWorkspaceToolResult(text: "\(id) pid=\(session.pid) running=\(info.running ? "true" : "false")\n(no output yet)", isError: false)
            }
            return AgentWorkspaceToolResult(text: "\(id) pid=\(session.pid) running=\(info.running ? "true" : "false")\n\(cleaned)", isError: false)
        case "stop":
            guard !id.isEmpty else {
                return AgentWorkspaceToolResult(text: "Missing background session id for stop.", isError: true)
            }
            guard let session = backgroundSession(id: id) else {
                return AgentWorkspaceToolResult(text: "Unknown background session: \(id).", isError: true)
            }
            kill(-session.pid, SIGKILL)
            session.setRunning(false)
            await finalizeBackgroundSession(session, title: "Stopped background session \(id)", detail: "pid \(session.pid) was terminated.")
            return AgentWorkspaceToolResult(text: "Stopped background session \(id) (pid \(session.pid)).", isError: false)
        default:
            return AgentWorkspaceToolResult(text: "Unknown terminal_control action: \(rawAction). Use list, output or stop.", isError: true)
        }
    }

    // MARK: - Shell lifecycle

    private func ensureShell() -> Bool {
        stateLock.lock()
        if closed { stateLock.unlock(); return false }
        if shell != nil { stateLock.unlock(); return true }
        stateLock.unlock()
        return startShell()
    }

    private func startShell() -> Bool {
        let script = "cd -- \(terminalSingleQuote(rootURL.path)) || exit 1\nexec /bin/bash --noprofile --norc -s"
        do {
            let spawned = try spawnTerminalProcess(
                argv: ["/bin/bash", "--noprofile", "--norc", "-c", script],
                environment: terminalEnvironment(),
                stdinPipe: true
            )
            guard let stdinFD = spawned.stdinFD else {
                kill(-spawned.pid, SIGKILL)
                Darwin.close(spawned.outputFD)
                return false
            }
            let state = ShellState(pid: spawned.pid, stdinFD: stdinFD, outputFD: spawned.outputFD)
            stateLock.lock()
            if closed {
                stateLock.unlock()
                kill(-spawned.pid, SIGKILL)
                Darwin.close(stdinFD)
                Darwin.close(spawned.outputFD)
                return false
            }
            shell = state
            stateLock.unlock()
            reapTerminalProcess(spawned.pid)
            startShellReader(pid: spawned.pid, outputFD: spawned.outputFD)
            return true
        } catch {
            Task { @MainActor [onOutput] in onOutput?("Agent terminal: \(error.localizedDescription)") }
            return false
        }
    }

    private func startShellReader(pid: pid_t, outputFD: Int32) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(outputFD, &chunk, chunk.count)
                if count > 0 {
                    let text = String(decoding: chunk[0..<count], as: UTF8.self)
                    self?.consumeShellOutput(text, pid: pid)
                } else if count == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            Darwin.close(outputFD)
            self?.shellDidClose(pid: pid)
        }
    }

    private func consumeShellOutput(_ text: String, pid: pid_t) {
        stateLock.lock()
        guard let pending = self.pending, !pending.finished, let shell = self.shell, shell.pid == pid else {
            stateLock.unlock()
            return
        }
        pending.buffer += text
        if pending.buffer.count > 600_000 {
            pending.buffer = String(pending.buffer.suffix(400_000))
        }
        guard let markerRange = pending.buffer.range(of: pending.marker) else {
            stateLock.unlock()
            return
        }
        let afterMarker = pending.buffer[markerRange.upperBound...]
        guard let newlineIndex = afterMarker.firstIndex(of: "\n") else {
            stateLock.unlock()
            return
        }
        let statusText = String(afterMarker[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let exitCode = Int32(statusText)
        let output = String(pending.buffer[..<markerRange.lowerBound])
        pending.finished = true
        self.pending = nil
        let continuation = pending.continuation
        stateLock.unlock()
        continuation.resume(returning: TerminalCommandResult(
            output: cleanOutput(output),
            exitCode: exitCode,
            timedOut: false,
            error: nil
        ))
    }

    private func shellDidClose(pid: pid_t) {
        stateLock.lock()
        if let shell = self.shell, shell.pid == pid {
            self.shell = nil
        }
        let pending = self.pending
        if let pending, !pending.finished {
            pending.finished = true
            self.pending = nil
            let continuation = pending.continuation
            let partial = cleanOutput(pending.buffer)
            stateLock.unlock()
            closeIfNeeded(shellStateForPID: pid)
            continuation.resume(returning: TerminalCommandResult(
                output: partial,
                exitCode: nil,
                timedOut: false,
                error: "The terminal shell exited before the command finished.",
                failureKind: .sessionUnavailable
            ))
            finalizeSnapshotLater(pending.snapshot, command: pending.command)
            return
        }
        stateLock.unlock()
        closeIfNeeded(shellStateForPID: pid)
    }

    private func closeIfNeeded(shellStateForPID pid: pid_t) {
        // Reader closes outputFD; stdinFD is closed on termination/close.
        stateLock.lock()
        let remainingShell = shell
        stateLock.unlock()
        if remainingShell == nil || remainingShell?.pid != pid { return }
    }

    private func runForeground(command: String, timeout: TimeInterval, snapshot: AgentTerminalWorkspaceSnapshot?) async -> TerminalCommandResult {
        guard ensureShell() else {
            return TerminalCommandResult(output: "", exitCode: nil, timedOut: false, error: "Could not start the terminal shell in \(rootURL.path).", failureKind: .sessionUnavailable)
        }
        let id = UUID().uuidString.lowercased()
        let compactID = id.replacingOccurrences(of: "-", with: "")
        let marker = "__IOSBA_TERM_\(compactID)__"
        let rcVariable = "__iosba_rc_\(compactID)"
        let payload = "\(command)\n\(rcVariable)=$?\nprintf '%s%s\\n' '\(marker)' \"$\(rcVariable)\"\n"

        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled { self?.handleTimeout(id: id, timeout: timeout) }
        }
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<TerminalCommandResult, Never>) in
                let pending = PendingCommand(id: id, marker: marker, command: command, snapshot: snapshot, continuation: continuation)
                if !beginCommand(pending, payload: payload) {
                    pending.finished = true
                    continuation.resume(returning: TerminalCommandResult(output: "", exitCode: nil, timedOut: false, error: "The terminal session is busy or closed.", failureKind: .sessionUnavailable))
                }
            }
        } onCancel: {
            self.cancelCommand(id: id)
        }
        timeoutTask.cancel()
        return result
    }

    private func beginCommand(_ pending: PendingCommand, payload: String) -> Bool {
        stateLock.lock()
        guard !closed, let shell = self.shell, self.pending == nil else {
            stateLock.unlock()
            return false
        }
        self.pending = pending
        let fd = shell.stdinFD
        stateLock.unlock()
        let data = Data(payload.utf8)
        let written = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }
            return write(fd, base, data.count)
        }
        if written != data.count {
            stateLock.lock()
            if self.pending === pending { self.pending = nil }
            stateLock.unlock()
            pending.finished = true
            return false
        }
        return true
    }

    private func finishPending(id: String, result: TerminalCommandResult) {
        stateLock.lock()
        guard let pending = self.pending, pending.id == id, !pending.finished else {
            stateLock.unlock()
            return
        }
        pending.finished = true
        self.pending = nil
        let continuation = pending.continuation
        stateLock.unlock()
        continuation.resume(returning: result)
    }

    private func handleTimeout(id: String, timeout: TimeInterval) {
        stateLock.lock()
        guard let pending = self.pending, pending.id == id, !pending.finished else {
            stateLock.unlock()
            return
        }
        pending.finished = true
        self.pending = nil
        let continuation = pending.continuation
        let partial = cleanOutput(pending.buffer)
        let shellToKill = self.shell
        self.shell = nil
        stateLock.unlock()
        if let shellToKill {
            kill(-shellToKill.pid, SIGKILL)
            Darwin.close(shellToKill.stdinFD)
        }
        continuation.resume(returning: TerminalCommandResult(
            output: partial,
            exitCode: nil,
            timedOut: true,
            error: nil
        ))
        finalizeSnapshotLater(pending.snapshot, command: pending.command)
        Task { @MainActor [onOutput] in onOutput?("Agent terminal: command timed out after \(Int(timeout))s — shell process group terminated and restarted on next command.") }
    }

    private func cancelCommand(id: String) {
        stateLock.lock()
        guard let pending = self.pending, pending.id == id, !pending.finished else {
            stateLock.unlock()
            return
        }
        pending.finished = true
        self.pending = nil
        let continuation = pending.continuation
        let partial = cleanOutput(pending.buffer)
        let shellToKill = self.shell
        self.shell = nil
        stateLock.unlock()
        if let shellToKill {
            kill(-shellToKill.pid, SIGKILL)
            Darwin.close(shellToKill.stdinFD)
        }
        continuation.resume(returning: TerminalCommandResult(output: partial, exitCode: nil, timedOut: false, error: "Cancelled by user.", failureKind: .sessionUnavailable))
        finalizeSnapshotLater(pending.snapshot, command: pending.command)
    }

    // MARK: - Background

    private func startBackground(command: String, snapshot: AgentTerminalWorkspaceSnapshot?) async -> AgentWorkspaceToolResult {
        let script = "cd -- \(terminalSingleQuote(rootURL.path)) || exit 1\n\(command)"
        do {
            let spawned = try spawnTerminalProcess(
                argv: ["/bin/bash", "--noprofile", "--norc", "-c", script],
                environment: terminalEnvironment(),
                stdinPipe: false
            )
            guard let session = registerBackgroundSession(pid: spawned.pid, outputFD: spawned.outputFD, command: command, snapshot: snapshot) else {
                kill(-spawned.pid, SIGKILL)
                Darwin.close(spawned.outputFD)
                snapshot?.discard()
                return AgentWorkspaceToolResult(text: "The terminal session is closed.", isError: true)
            }
            let id = session.id
            reapTerminalProcess(spawned.pid)
            startBackgroundReader(session)
            await emitEvent(AgentTerminalEvent(
                kind: .backgroundStarted,
                title: "Started background session \(id)",
                command: command,
                detail: "pid \(spawned.pid) — running in \(rootURL.path). Use Stop here or terminal_control to inspect or stop it.",
                sessionID: id,
                folder: rootURL.path
            ))
            return AgentWorkspaceToolResult(
                text: "Started background session \(id) (pid \(spawned.pid)) in \(rootURL.path). Use terminal_control with action output/list/stop and id \(id).",
                isError: false
            )
        } catch {
            snapshot?.discard()
            await emitEvent(AgentTerminalEvent(
                kind: .commandFinished,
                title: "Could not start background command",
                command: command,
                detail: error.localizedDescription,
                folder: rootURL.path,
                isError: true
            ))
            return AgentWorkspaceToolResult(text: "Could not start background command: \(error.localizedDescription)", isError: true)
        }
    }

    private func startBackgroundReader(_ session: TerminalBackgroundSession) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(session.outputFD, &chunk, chunk.count)
                if count > 0 {
                    session.append(String(decoding: chunk[0..<count], as: UTF8.self))
                } else if count == 0 {
                    break
                } else if errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            Darwin.close(session.outputFD)
            session.markExited()
            Task { [weak self] in
                await self?.finalizeBackgroundSession(session, title: "Background session \(session.id) ended", detail: "pid \(session.pid) exited.")
            }
        }
    }

    // MARK: - Backup tracking

    private func finishSnapshot(_ snapshot: AgentTerminalWorkspaceSnapshot?, command: String) -> (AgentTerminalWorkspaceSnapshot.Outcome?, AgentTerminalEvent?) {
        guard let snapshot else { return (nil, nil) }
        guard let outcome = snapshot.finish(recorder: backupRecorder), outcome.hasChanges else { return (nil, nil) }
        let preview = outcome.changedFiles.prefix(8).joined(separator: ", ")
        let more = outcome.changedFiles.count > 8 ? " + \(outcome.changedFiles.count - 8) more" : ""
        let detail = "\(outcome.overwrittenFiles.count) overwritten/deleted, \(outcome.createdFiles.count) created — \(preview)\(more). Revert Last AI Edit / Fix can undo these terminal changes."
        let event = AgentTerminalEvent(
            kind: .filesChanged,
            title: "Terminal file changes backed up",
            command: command,
            detail: detail,
            folder: rootURL.path
        )
        return (outcome, event)
    }

    private func finalizeSnapshot(_ snapshot: AgentTerminalWorkspaceSnapshot?, command: String) async {
        let (_, event) = finishSnapshot(snapshot, command: command)
        if let event { await emitEvent(event) }
    }

    private func finalizeSnapshotLater(_ snapshot: AgentTerminalWorkspaceSnapshot?, command: String) {
        let (_, event) = finishSnapshot(snapshot, command: command)
        if let event { emitEventLater(event) }
    }

    private func finalizeBackgroundSession(_ session: TerminalBackgroundSession, title: String, detail: String) async {
        guard session.claimFinalize() else { return }
        await emitEvent(AgentTerminalEvent(
            kind: .backgroundStopped,
            title: title,
            command: session.command,
            detail: detail,
            sessionID: session.id,
            folder: rootURL.path
        ))
        await finalizeSnapshot(session.workspaceSnapshot, command: session.command)
    }

    // MARK: - Formatting

    private func cleanOutput(_ raw: String) -> String {
        var text = raw
        while text.hasSuffix("\n") || text.hasSuffix("\r") {
            text.removeLast()
        }
        if text.count > AgentTerminalSettings.maxOutputCharacters {
            text = String(text.prefix(AgentTerminalSettings.maxOutputCharacters)) + "\n… terminal output truncated at \(AgentTerminalSettings.maxOutputCharacters) characters."
        }
        return text
    }

    private func log(_ line: String) async {
        await onOutput?(line)
    }
}
