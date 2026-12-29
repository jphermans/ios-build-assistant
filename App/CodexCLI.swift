import Foundation

private final class CodexOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutText = ""
    private var stderrText = ""

    func append(_ text: String, isError: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if isError { stderrText += text } else { stdoutText += text }
    }

    func snapshot() -> (stdout: String, stderr: String) {
        lock.lock()
        defer { lock.unlock() }
        return (stdoutText, stderrText)
    }
}

/// Registration + local runner for OpenAI's Codex CLI (`codex exec`).
/// Users can select "Codex CLI (local)" as a provider; no network code in this
/// app is used for Codex requests — the installed CLI handles its own model
/// transport using its login (~/.codex/auth.json) or an optional API key saved
/// in the protected SQLite tokens table (passed as OPENAI_API_KEY).
struct CodexCLIStatus: Equatable {
    let executablePath: String?
    let version: String?
    let authenticatedViaFile: Bool
    let hasEnvironmentKey: Bool

    var installed: Bool { executablePath != nil }
    var ready: Bool { installed && (authenticatedViaFile || hasEnvironmentKey) }
    var summary: String {
        guard let path = executablePath else {
            return "Codex CLI not found. Install with: npm install -g @openai/codex"
        }
        let versionText = version.map { " (\($0))" } ?? ""
        if authenticatedViaFile || hasEnvironmentKey {
            return "Codex CLI found\(versionText) at \(path) — signed in\(hasEnvironmentKey ? " via OPENAI_API_KEY" : " via ~/.codex/auth.json")."
        }
        return "Codex CLI found\(versionText) at \(path) — not signed in. Run `codex login` in Terminal, or save an OpenAI API key for Codex in AI Settings."
    }
}

enum CodexCLI {
    static let providerRawValue = "Codex CLI (local)"
    static let defaultModelLabel = ""

    private static let statusLock = NSLock()
    private static var cachedStatus: CodexCLIStatus?

    static func invalidateStatusCache() {
        statusLock.lock()
        cachedStatus = nil
        statusLock.unlock()
    }

    static func findExecutable() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("codex").path)
            }
        }
        let home = fm.homeDirectoryForCurrentUser.path
        candidates += [
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]
        for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    static func status() -> CodexCLIStatus {
        statusLock.lock()
        if let cachedStatus {
            statusLock.unlock()
            return cachedStatus
        }
        statusLock.unlock()
        let path = findExecutable()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let authFile = home.appendingPathComponent(".codex/auth.json").path
        let envKey = ProcessInfo.processInfo.environment["OPENAI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var version: String?
        if let path {
            version = runQuick([path, "--version"])
        }
        let computed = CodexCLIStatus(
            executablePath: path,
            version: version,
            authenticatedViaFile: FileManager.default.fileExists(atPath: authFile),
            hasEnvironmentKey: !envKey.isEmpty
        )
        statusLock.lock()
        cachedStatus = computed
        statusLock.unlock()
        return computed
    }

    static func isAvailable() -> Bool {
        status().installed
    }

    static func isReady() -> Bool {
        let value = status()
        return value.installed
    }

    private static func runQuick(_ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: args[0])
        process.arguments = Array(args.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text.components(separatedBy: .newlines).first
    }

    private static func processRead(_ data: Data, isError: Bool, output: CodexOutputBuffer, onLine: (@Sendable (String) -> Void)?) {
        guard let raw = String(data: data, encoding: .utf8), !raw.isEmpty else { return }
        let clean = raw.replacingOccurrences(of: #"\u{001B}\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
        output.append(clean, isError: isError)
        for line in clean.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let clipped = trimmed.count > 220 ? String(trimmed.prefix(220)) + "…" : trimmed
            onLine?(clipped)
        }
    }

    /// Runs `codex exec` with the given prompt (via stdin) inside a fresh
    /// temporary read-only folder and returns the final assistant message.
    /// Retries transient backend 5xx/429 stream errors with backoff and skips
    /// auxiliary auto-review/reserve models in favour of the default model.
    static func complete(prompt: String, model: String?, apiKey: String?, onLine: (@Sendable (String) -> Void)? = nil) async throws -> String {
        let budget = AgentRequestRetry.maxAttempts
        var attempt = 1
        while true {
            do {
                return try await completeOnce(prompt: prompt, model: model, apiKey: apiKey, onLine: onLine)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                if let delay = AgentRequestRetry.delay(for: error, failedAttempt: attempt) {
                    let seconds = delay < 1 ? String(format: "%.1fs", delay) : "\(Int(delay.rounded()))s"
                    onLine?("Transient Codex backend error — retrying in \(seconds) (attempt \(attempt + 1) of \(budget))…")
                    try await Task.sleep(nanoseconds: UInt64(min(max(delay, 0.1), 900) * 1_000_000_000))
                    attempt += 1
                    continue
                }
                throw error
            }
        }
    }

    private static func completeOnce(prompt: String, model: String?, apiKey: String?, onLine: (@Sendable (String) -> Void)? = nil) async throws -> String {
        let status = status()
        guard let executable = status.executablePath else {
            throw AgentError.configuration("Codex CLI is not installed. Install it with `npm install -g @openai/codex` (or `brew install codex`), then choose Codex CLI again.")
        }
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("iosba-codex-\(UUID().uuidString.lowercased())", isDirectory: true)
        try? fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        let outFile = workDir.appendingPathComponent("last-message.txt")

        var arguments = ["exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "--color", "never", "--output-last-message", outFile.path, "-C", workDir.path]
        let trimmedModel = CodexOAuth.generationModelID(model ?? "")
        if !trimmedModel.isEmpty {
            arguments += ["-m", trimmedModel]
        }
        arguments.append("-")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = workDir
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        var environment = ProcessInfo.processInfo.environment
        let savedKey = (apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !savedKey.isEmpty {
            environment["OPENAI_API_KEY"] = savedKey
        }
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"
        process.environment = environment

        let output = CodexOutputBuffer()
        stdoutPipe.fileHandleForReading.readabilityHandler = { fileHandle in
            Self.processRead(fileHandle.availableData, isError: false, output: output, onLine: onLine)
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { fileHandle in
            Self.processRead(fileHandle.availableData, isError: true, output: output, onLine: onLine)
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { _ in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume()
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: AgentError.configuration("Could not start Codex CLI: \(error.localizedDescription)"))
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = Data(prompt.utf8)
                    do {
                        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
                        try stdinPipe.fileHandleForWriting.close()
                    } catch {
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }

        let captured = output.snapshot()
        let capturedOut = captured.stdout
        let capturedErr = captured.stderr
        if Task.isCancelled { throw CancellationError() }

        var finalMessage = (try? String(contentsOf: outFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if finalMessage.isEmpty {
            // Some Codex versions may not write the file when cancelled/failed.
            finalMessage = capturedOut.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard process.terminationStatus == 0 else {
            let errorText = capturedErr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? capturedOut : capturedErr
            let clipped = errorText.count > 1200 ? String(errorText.suffix(1200)) : errorText
            if clipped.lowercased().contains("not logged in") || clipped.lowercased().contains("login") || clipped.lowercased().contains("auth") {
                throw AgentError.configuration("Codex CLI is not signed in. Run `codex login` in Terminal or save an OpenAI API key for the Codex CLI provider in AI Settings.\n\(clipped)")
            }
            throw AgentError.http("Codex CLI exited with status \(process.terminationStatus): \(clipped.isEmpty ? "no output" : clipped)")
        }
        guard !finalMessage.isEmpty else {
            throw AgentError.invalidResponse("Codex CLI returned no final message.")
        }
        return finalMessage
    }
}
