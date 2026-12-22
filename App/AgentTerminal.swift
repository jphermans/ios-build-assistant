import Foundation
import Darwin

// Phase 3: optional a0lite-style persistent terminal tool for the built-in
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

    static func trustedFolders() -> [String] {
        guard let raw = SettingsDatabase.string(forKey: trustedFoldersKey),
              let data = raw.data(using: .utf8),
              let paths = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return paths.map { canonicalFolder(URL(fileURLWithPath: $0)).path }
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
        trustedFolders().contains(canonicalFolder(folder).path)
    }

    static func trust(folder: URL) {
        let canonical = canonicalFolder(folder)
        var folders = trustedFolders().map { URL(fileURLWithPath: $0) }
        if !folders.contains(where: { canonicalFolder($0).path == canonical.path }) {
            folders.append(canonical)
            saveTrustedFolders(folders)
        }
    }

    static func untrust(folder: URL) {
        let canonical = canonicalFolder(folder)
        let folders = trustedFolders().map { URL(fileURLWithPath: $0) }.filter { canonicalFolder($0).path != canonical.path }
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

    static func clearAlwaysAllowedCommands() {
        for key in SettingsDatabase.keys() where key.hasPrefix(allowedCommandsPrefix) {
            SettingsDatabase.remove(forKey: key)
        }
    }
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
    private let lock = NSLock()
    private var buffer = ""
    private var running = true

    init(id: String, pid: pid_t, outputFD: Int32) {
        self.id = id
        self.pid = pid
        self.outputFD = outputFD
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
        let continuation: CheckedContinuation<TerminalCommandResult, Never>
        var buffer = ""
        var finished = false

        init(id: String, marker: String, continuation: CheckedContinuation<TerminalCommandResult, Never>) {
            self.id = id
            self.marker = marker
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
        onOutput: (@MainActor (String) -> Void)? = nil
    ) {
        self.rootURL = AgentTerminalSettings.canonicalFolder(rootURL)
        self.approval = approval
        self.onOutput = onOutput
    }

    deinit { close() }

    func toolSpecs() -> [AgentToolSpec] {
        [
            AgentToolSpec(
                name: "terminal",
                description: "Run a shell command in a persistent bash session rooted at the trusted folder. Foreground commands share the session (cd and environment variables persist). Set background=true to start a detached background process; use terminal_control to inspect or stop it. Safe read-only commands (pwd, ls, cat, head, tail, wc, grep, rg, git status/diff/log/show, swift --version, xcodebuild -version) run automatically after the folder is trusted; all other commands require approval. Output is capped at \(AgentTerminalSettings.maxOutputCharacters) characters; timeout defaults to \(Int(AgentTerminalSettings.defaultTimeout))s (max \(Int(AgentTerminalSettings.maxTimeout))s).",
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

        === AGENT TERMINAL (PHASE 3) ===
        The user enabled the optional persistent terminal tool. The working folder must be explicitly trusted: if it is not trusted yet, your first `terminal` call shows a Trust This Folder approval; respect a denial.
        - `terminal` runs in one persistent bash session in the trusted folder, so `cd` and exported variables persist between foreground calls. Background commands use a separate process group and are controlled with `terminal_control` (list / output / stop).
        - After trust, simple read-only commands (pwd, ls, cat, head, tail, wc, grep, rg, git status/diff/log/show, swift --version, xcodebuild -version) run automatically. Every other command, including shell operators, pipes, redirections, deletes, builds or installs, requires approval unless the user chose Always Allow This Command in This Folder.
        - Never run destructive commands, never attempt to read credentials, and never start long-running services without using background mode. Use foreground mode for normal commands and keep timeouts modest.
        - The terminal environment is sanitized (no app tokens); do not print or request secrets.
        - When you finish, still return the required ===FILE: blocks containing the complete Swift files for the app as instructed.
        """
    }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        guard let args = parseArguments(call.arguments) else {
            return AgentWorkspaceToolResult(text: "Terminal tool arguments must be a JSON object.", isError: true)
        }
        if call.name == "terminal_control" {
            return handleControl(args)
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
            return AgentWorkspaceToolResult(text: trustError, isError: true)
        }
        if let approvalError = await ensureCommandApproval(command: command) {
            return AgentWorkspaceToolResult(text: approvalError, isError: true)
        }
        try? Task.checkCancellation()
        let background = (args["background"] as? Bool) ?? false
        if background {
            return startBackground(command: command)
        }
        let requested = (args["timeout"] as? Int) ?? (args["timeout"] as? NSNumber)?.intValue ?? Int(AgentTerminalSettings.defaultTimeout)
        let timeout = min(max(TimeInterval(requested), 1), AgentTerminalSettings.maxTimeout)
        let result = await runForeground(command: command, timeout: timeout)
        return AgentWorkspaceToolResult(
            text: result.formatted(command: command, timeout: timeout),
            isError: result.isError
        )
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
            pendingToFail.continuation.resume(returning: TerminalCommandResult(output: pendingToFail.buffer, exitCode: nil, timedOut: false, error: "The terminal session was closed."))
        }
        for session in backgrounds {
            kill(-session.pid, SIGKILL)
            session.setRunning(false)
        }
    }

    // MARK: - Approval

    private func ensureFolderTrusted() async -> String? {
        if trustForThisRun || AgentTerminalSettings.isTrusted(folder: rootURL) { return nil }
        guard let approval else {
            return "Terminal folder is not trusted: \(rootURL.path). Enable and trust it in Settings → Terminal first."
        }
        let request = AgentToolApprovalRequest(
            toolName: "Terminal · Trust Folder",
            path: rootURL.path,
            details: "The agent wants to run shell commands in this folder:\n\(rootURL.path)\n\nTrusting lets the persistent terminal tool run commands here. Safe read-only commands run automatically; mutating or risky commands still ask for approval first.",
            source: "Agent Terminal (Phase 3)",
            alwaysAllowTitle: "Trust This Folder"
        )
        switch await approval(request) {
        case .allowOnce:
            trustForThisRun = true
            return nil
        case .allowAlwaysInProject:
            trustForThisRun = true
            AgentTerminalSettings.trust(folder: rootURL)
            await log("Agent terminal: folder trusted — \(rootURL.path)")
            return nil
        case .deny:
            return "The user denied terminal access to \(rootURL.path)."
        }
    }

    private func ensureCommandApproval(command: String) async -> String? {
        if AgentTerminalPolicy.isSafeReadOnlyCommand(command) { return nil }
        if AgentTerminalSettings.isCommandAlwaysAllowed(command, folder: rootURL) { return nil }
        guard let approval else {
            return "Terminal command requires approval in this folder. Approve it in the app or enable the safe read-only subset."
        }
        let display = command.count > 800 ? String(command.prefix(800)) + "…" : command
        let request = AgentToolApprovalRequest(
            toolName: "Terminal · \(AgentTerminalPolicy.displayName(for: command))",
            path: rootURL.path,
            details: "Run this shell command in the trusted folder:\n\(display)\n\nThis command is not in the safe read-only set, so it needs approval. It runs in the persistent terminal session unless background mode was requested.",
            source: "Agent Terminal (Phase 3)",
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
            return "The user denied terminal command: \(AgentTerminalPolicy.displayName(for: command))"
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

    private func handleControl(_ args: [String: Any]) -> AgentWorkspaceToolResult {
        guard let rawAction = args["action"] as? String else {
            return AgentWorkspaceToolResult(text: "Missing required terminal_control argument: action.", isError: true)
        }
        let action = rawAction.lowercased()
        let id = (args["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch action {
        case "list":
            stateLock.lock()
            let sessions = backgroundSessions.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
            stateLock.unlock()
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
            stateLock.lock()
            let session = backgroundSessions[id]
            stateLock.unlock()
            guard let session else {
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
            stateLock.lock()
            let session = backgroundSessions[id]
            stateLock.unlock()
            guard let session else {
                return AgentWorkspaceToolResult(text: "Unknown background session: \(id).", isError: true)
            }
            kill(-session.pid, SIGKILL)
            session.setRunning(false)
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
                error: "The terminal shell exited before the command finished."
            ))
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

    private func runForeground(command: String, timeout: TimeInterval) async -> TerminalCommandResult {
        guard ensureShell() else {
            return TerminalCommandResult(output: "", exitCode: nil, timedOut: false, error: "Could not start the terminal shell in \(rootURL.path).")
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
                let pending = PendingCommand(id: id, marker: marker, continuation: continuation)
                if !beginCommand(pending, payload: payload) {
                    finishPending(id: id, result: TerminalCommandResult(output: "", exitCode: nil, timedOut: false, error: "The terminal session is busy or closed."))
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
            finishPending(id: pending.id, result: TerminalCommandResult(output: "", exitCode: nil, timedOut: false, error: "Could not write the command to the terminal shell."))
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
        continuation.resume(returning: TerminalCommandResult(output: partial, exitCode: nil, timedOut: false, error: "Cancelled by user."))
    }

    // MARK: - Background

    private func startBackground(command: String) -> AgentWorkspaceToolResult {
        let script = "cd -- \(terminalSingleQuote(rootURL.path)) || exit 1\n\(command)"
        do {
            let spawned = try spawnTerminalProcess(
                argv: ["/bin/bash", "--noprofile", "--norc", "-c", script],
                environment: terminalEnvironment(),
                stdinPipe: false
            )
            stateLock.lock()
            if closed {
                stateLock.unlock()
                kill(-spawned.pid, SIGKILL)
                Darwin.close(spawned.outputFD)
                return AgentWorkspaceToolResult(text: "The terminal session is closed.", isError: true)
            }
            let id = "bg-\(nextBackgroundNumber)"
            nextBackgroundNumber += 1
            let session = TerminalBackgroundSession(id: id, pid: spawned.pid, outputFD: spawned.outputFD)
            backgroundSessions[id] = session
            stateLock.unlock()
            reapTerminalProcess(spawned.pid)
            startBackgroundReader(session)
            return AgentWorkspaceToolResult(
                text: "Started background session \(id) (pid \(spawned.pid)) in \(rootURL.path). Use terminal_control with action output/list/stop and id \(id).",
                isError: false
            )
        } catch {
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
            _ = self
        }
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
