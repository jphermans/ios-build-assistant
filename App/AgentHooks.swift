import Foundation

enum AgentHookEvent: String, CaseIterable, Codable, Identifiable {
    case preToolUse = "PreToolUse"
    case postToolUse = "PostToolUse"
    case stop = "Stop"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .preToolUse: return "Before a tool runs (PreToolUse)"
        case .postToolUse: return "After a tool runs (PostToolUse)"
        case .stop: return "When the agent finishes (Stop)"
        }
    }
}

struct AgentHook: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var event: AgentHookEvent
    /// Empty, "any" or "*" matches every tool; a comma-separated list and a
    /// trailing * are supported (for example "write*,delete_path,terminal").
    var toolMatch: String
    var command: String
    var timeoutSeconds: Double
    var enabled: Bool
    var builtIn: Bool

    init(id: String = UUID().uuidString.lowercased(), name: String, event: AgentHookEvent, toolMatch: String = "", command: String, timeoutSeconds: Double = 30, enabled: Bool = true, builtIn: Bool = false) {
        self.id = id
        self.name = name
        self.event = event
        self.toolMatch = toolMatch
        self.command = command
        self.timeoutSeconds = max(2, min(120, timeoutSeconds))
        self.enabled = enabled
        self.builtIn = builtIn
    }

    func matches(toolName: String) -> Bool {
        if event == .stop { return true }
        let raw = toolMatch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw.isEmpty || raw == "any" || raw == "*" { return true }
        let name = toolName.lowercased()
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.contains { pattern in
            if pattern.isEmpty { return false }
            if pattern.hasSuffix("*") { return name.hasPrefix(String(pattern.dropLast())) }
            if pattern.hasSuffix("_") { return name.hasPrefix(pattern) }
            return name == pattern || name.hasPrefix(pattern + "_")
        }
    }
}

struct AgentHookResult: Equatable {
    let hookName: String
    let exitCode: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool
    let durationSeconds: Double

    var blocked: Bool { exitCode == 2 && !timedOut }
    var message: String {
        if timedOut { return "timed out" }
        let trimmed = (stderr.isEmpty ? stdout : stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return "exit code \(exitCode)"
    }
}

/// Stores user-defined and preset agent hooks in `settings.sqlite3`
/// (`agent.hooks.v1`). Hooks are opt-in; nothing runs unless enabled here.
enum AgentHooksStore {
    static let storageKey = "agent.hooks.v1"

    static let presets: [AgentHook] = [
        AgentHook(
            name: "Format written Swift files (swift-format)",
            event: .postToolUse,
            toolMatch: "write_file",
            command: "if [ -n \"$IOSBA_TOOL_PATH\" ] && [ \"${IOSBA_TOOL_PATH##*.}\" = \"swift\" ]; then FILE=\"$IOSBA_PROJECT_FOLDER/$IOSBA_TOOL_PATH\"; if command -v swift-format >/dev/null 2>&1; then swift-format format --in-place \"$FILE\"; elif xcrun --find swift-format >/dev/null 2>&1; then xcrun swift-format format --in-place \"$FILE\"; fi; fi",
            enabled: true
        ),
        AgentHook(
            name: "Block destructive rm -rf commands",
            event: .preToolUse,
            toolMatch: "terminal,terminal_control",
            command: "if printf '%s' \"$IOSBA_TOOL_ARGUMENTS\" | grep -Eq '(^|[;&|[:space:]])rm[[:space:]]+-[a-zA-Z]*r[a-zA-Z]*f|rm[[:space:]]+-rf'; then echo 'Blocked by PreToolUse hook: destructive rm -rf command is not allowed.' >&2; exit 2; fi",
            enabled: true
        ),
        AgentHook(
            name: "Block writes to secret files",
            event: .preToolUse,
            toolMatch: "write_file,move_path,delete_path",
            command: "case \"$IOSBA_TOOL_PATH\" in .env|*.env|*.pem|*.p12|*.key|*id_rsa*|*token*|*secret*) echo 'Blocked by PreToolUse hook: secret-like file paths are protected.' >&2; exit 2;; esac",
            enabled: true
        ),
        AgentHook(
            name: "Validate Swift syntax after write",
            event: .postToolUse,
            toolMatch: "write_file",
            command: "if [ -n \"$IOSBA_TOOL_PATH\" ] && [ \"${IOSBA_TOOL_PATH##*.}\" = \"swift\" ]; then xcrun swiftc -parse \"$IOSBA_PROJECT_FOLDER/$IOSBA_TOOL_PATH\" 2>&1 | head -20; fi",
            enabled: false
        ),
        AgentHook(
            name: "Log finished agent run",
            event: .stop,
            toolMatch: "",
            command: "echo \"Agent finished for ${IOSBA_PROJECT_NAME:-this project} at $(date '+%H:%M:%S')\"",
            enabled: false
        )
    ]

    static func load() -> [AgentHook] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([AgentHook].self, from: data) else {
            return presets
        }
        return decoded
    }

    static func save(_ hooks: [AgentHook]) {
        let normalized = hooks.map { hook -> AgentHook in
            var copy = hook
            copy.timeoutSeconds = max(2, min(120, copy.timeoutSeconds))
            copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.command = copy.command.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.toolMatch = copy.toolMatch.trimmingCharacters(in: .whitespacesAndNewlines)
            return copy
        }
        if let data = try? JSONEncoder().encode(normalized) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func resetToPresets() {
        if let data = try? JSONEncoder().encode(presets) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func enabledHooks(for event: AgentHookEvent? = nil) -> [AgentHook] {
        load().filter { hook in
            guard hook.enabled, !hook.command.isEmpty else { return false }
            if let event { return hook.event == event }
            return true
        }
    }

    nonisolated static func pathArgument(from arguments: String) -> String? {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["path", "file_path", "target", "source", "destination", "relative_path"] {
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }
}

enum AgentHookRunner {
    struct Context {
        let event: AgentHookEvent
        let toolName: String?
        let toolArguments: String?
        let projectFolder: URL?
        let projectName: String
        let toolResultText: String?

        init(event: AgentHookEvent, toolName: String? = nil, toolArguments: String? = nil, projectFolder: URL? = nil, projectName: String, toolResultText: String? = nil) {
            self.event = event
            self.toolName = toolName
            self.toolArguments = toolArguments
            self.projectFolder = projectFolder
            self.projectName = projectName
            self.toolResultText = toolResultText
        }
    }

    /// Runs enabled hooks for an event. Returns results in definition order.
    static func runHooks(event: AgentHookEvent, toolName: String? = nil, toolArguments: String? = nil, projectFolder: URL?, projectName: String, toolResultText: String? = nil, hooks: [AgentHook]? = nil) async -> [AgentHookResult] {
        let all = hooks ?? AgentHooksStore.enabledHooks(for: event)
        let matching = all.filter { hook in
            hook.enabled && !hook.command.isEmpty && hook.event == event && (event == .stop || hook.matches(toolName: toolName ?? ""))
        }
        guard !matching.isEmpty else { return [] }
        let context = Context(event: event, toolName: toolName, toolArguments: toolArguments, projectFolder: projectFolder, projectName: projectName, toolResultText: toolResultText)
        var results: [AgentHookResult] = []
        for hook in matching {
            let result = await run(hook: hook, context: context)
            results.append(result)
        }
        return results
    }

    static func run(hook: AgentHook, context: Context) async -> AgentHookResult {
        await Task.detached(priority: .utility) { () -> AgentHookResult in
            let started = Date()
            let fm = FileManager.default
            let temp = fm.temporaryDirectory.appendingPathComponent("iosba-hook-\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: temp) }
            let outURL = temp.appendingPathComponent("stdout.txt")
            let errURL = temp.appendingPathComponent("stderr.txt")
            fm.createFile(atPath: outURL.path, contents: nil)
            fm.createFile(atPath: errURL.path, contents: nil)
            guard let outHandle = try? FileHandle(forWritingTo: outURL),
                  let errHandle = try? FileHandle(forWritingTo: errURL) else {
                return AgentHookResult(hookName: hook.name, exitCode: 127, stdout: "", stderr: "Could not prepare hook output files.", timedOut: false, durationSeconds: 0)
            }
            defer {
                try? outHandle.close()
                try? errHandle.close()
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", hook.command]
            if let folder = context.projectFolder, fm.fileExists(atPath: folder.path) {
                process.currentDirectoryURL = folder
            }
            var environment = ProcessInfo.processInfo.environment
            environment["IOSBA_HOOK_EVENT"] = context.event.rawValue
            environment["IOSBA_HOOK_NAME"] = hook.name
            environment["IOSBA_PROJECT_NAME"] = context.projectName
            environment["IOSBA_TOOL_NAME"] = context.toolName ?? ""
            environment["IOSBA_TOOL_ARGUMENTS"] = context.toolArguments ?? ""
            environment["IOSBA_TOOL_PATH"] = AgentHooksStore.pathArgument(from: context.toolArguments ?? "") ?? ""
            if let folder = context.projectFolder { environment["IOSBA_PROJECT_FOLDER"] = folder.path }
            if let result = context.toolResultText { environment["IOSBA_TOOL_RESULT"] = String(result.prefix(8000)) }
            process.environment = environment
            process.standardOutput = outHandle
            process.standardError = errHandle
            let inputPipe = Pipe()
            process.standardInput = inputPipe
            var payload: [String: Any] = [
                "hook_event_name": context.event.rawValue,
                "hook_name": hook.name,
                "project_name": context.projectName,
                "cwd": context.projectFolder?.path ?? "",
                "timestamp": ISO8601DateFormatter().string(from: Date())
            ]
            if let toolName = context.toolName { payload["tool_name"] = toolName }
            if let raw = context.toolArguments {
                payload["tool_arguments"] = raw
                if let data = raw.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) { payload["tool_input"] = obj }
            }
            if let toolResultText = context.toolResultText { payload["tool_result"] = String(toolResultText.prefix(8000)) }
            let stdinData = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data("{}".utf8)
            do {
                try process.run()
            } catch {
                return AgentHookResult(hookName: hook.name, exitCode: 127, stdout: "", stderr: "Could not start hook: \(error.localizedDescription)", timedOut: false, durationSeconds: Date().timeIntervalSince(started))
            }
            inputPipe.fileHandleForWriting.write(stdinData)
            try? inputPipe.fileHandleForWriting.close()
            let timeout = max(2, min(120, hook.timeoutSeconds))
            let deadline = Date().addingTimeInterval(timeout)
            var timedOut = false
            while process.isRunning {
                if Date() >= deadline {
                    timedOut = true
                    process.terminate()
                    usleep(200_000)
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    break
                }
                usleep(50_000)
            }
            process.waitUntilExit()
            try? outHandle.synchronize()
            try? errHandle.synchronize()
            let stdout = (try? String(contentsOf: outURL, encoding: .utf8)) ?? ""
            let stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
            return AgentHookResult(hookName: hook.name, exitCode: process.terminationStatus, stdout: stdout, stderr: stderr, timedOut: timedOut, durationSeconds: Date().timeIntervalSince(started))
        }.value
    }
}
