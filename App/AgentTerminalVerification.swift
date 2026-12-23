import Foundation

/// "Verify with Terminal" checks the Swift files changed by an edit or fix
/// through the same persistent terminal engine, folder trust and transcript as
/// the coding agent. Stage 1 is a fast read-only `swiftc -parse` syntax check;
/// stage 2 is an optional approved `xcodebuild build` check for the project's
/// scheme on the iOS Simulator destination. Diagnostics are returned so the
/// caller can feed them into a correction turn instead of starting over.
enum AgentVerificationStage: String, Equatable {
    case syntax
    case build
}

struct AgentVerificationResult: Equatable {
    let command: String
    let files: [String]
    let output: String
    let isSuccess: Bool
    let errorCount: Int
    let stage: AgentVerificationStage
    let skipped: Bool
    let diagnostics: [BuildCompilerError]
    let scheme: String?

    init(
        command: String,
        files: [String],
        output: String,
        isSuccess: Bool,
        errorCount: Int,
        stage: AgentVerificationStage = .syntax,
        skipped: Bool = false,
        diagnostics: [BuildCompilerError] = [],
        scheme: String? = nil
    ) {
        self.command = command
        self.files = files
        self.output = output
        self.isSuccess = isSuccess
        self.errorCount = errorCount
        self.stage = stage
        self.skipped = skipped
        self.diagnostics = diagnostics
        self.scheme = scheme
    }

    var summary: String {
        if skipped { return output.trimmingCharacters(in: .whitespacesAndNewlines) }
        if isSuccess {
            if stage == .build {
                return "Build verification passed — Xcode built \(scheme ?? "the project") for iOS Simulator with no errors."
            }
            return "Syntax verification passed — swiftc -parse found no syntax errors in \(files.count) Swift file\(files.count == 1 ? "" : "s")."
        }
        if errorCount > 0 {
            if stage == .build {
                return "Build verification found \(errorCount) compiler error\(errorCount == 1 ? "" : "s") — asking the coding agent to correct them in this workflow."
            }
            return "Verification found \(errorCount) Swift syntax error\(errorCount == 1 ? "" : "s") — asking the coding agent to correct them in this workflow."
        }
        if stage == .build {
            return "Build verification failed without parsed Swift compiler diagnostics. See the Agent Terminal transcript for details."
        }
        return "Verification failed before swiftc reported a syntax error. See the Agent Terminal transcript for details."
    }

    var failureText: String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return stage == .build ? "xcodebuild failed with no output." : "swiftc -parse failed with no output."
    }
}

struct AgentBuildCheckCommand: Equatable {
    let containerKind: String
    let containerName: String
    let scheme: String
    let command: String
}

enum AgentTerminalVerification {
    static let maxFiles = 24
    static let buildTimeout: TimeInterval = 300

    /// Keeps only existing `.swift` files inside the project folder, preserving
    /// the caller's order and rejecting absolute paths, traversal and symlink
    /// escapes. Returned paths are relative to the project folder.
    static func relativeSwiftFiles(_ paths: [String], in folder: URL) -> [String] {
        let fm = FileManager.default
        let root = AgentTerminalSettings.canonicalFolder(folder)
        let rootPath = root.path + "/"
        var result: [String] = []
        var seen = Set<String>()
        for raw in paths {
            var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while path.hasPrefix("./") { path.removeFirst(2) }
            guard !path.isEmpty, !path.hasPrefix("/"), path.lowercased().hasSuffix(".swift") else { continue }
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.contains(where: { $0 == ".." || $0.isEmpty }) else { continue }
            let candidateURL = root.appendingPathComponent(path).standardizedFileURL
            let resolved = candidateURL.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(rootPath), fm.fileExists(atPath: resolved.path), !seen.contains(path) else { continue }
            seen.insert(path)
            result.append(path)
            if result.count >= maxFiles { break }
        }
        return result
    }

    private static func shellToken(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./")
        if value.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return value
        }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Builds the exact read-only parse command for the selected relative files.
    static func command(for files: [String]) -> String? {
        guard !files.isEmpty else { return nil }
        return "swiftc -parse " + files.map(shellToken).joined(separator: " ")
    }

    // MARK: - Project build command

    /// Finds the top-level Xcode project or workspace and builds the command
    /// for a quiet Debug iOS Simulator build without code signing. Uses the
    /// supplied scheme when the caller has one, otherwise the container name
    /// (XcodeGen generates a shared scheme with the project name).
    static func buildCommand(folder: URL, scheme: String? = nil) -> AgentBuildCheckCommand? {
        let fm = FileManager.default
        let root = AgentTerminalSettings.canonicalFolder(folder)
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let projects = entries.filter { $0.pathExtension.lowercased() == "xcodeproj" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let workspaces = entries.filter { $0.pathExtension.lowercased() == "xcworkspace" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let container = projects.first ?? workspaces.first else { return nil }
        let isWorkspace = container.pathExtension.lowercased() == "xcworkspace"
        let kind = isWorkspace ? "-workspace" : "-project"
        let name = container.lastPathComponent
        let defaultScheme = container.deletingPathExtension().lastPathComponent
        let trimmedScheme = scheme?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chosenScheme = trimmedScheme.isEmpty ? defaultScheme : trimmedScheme
        let command = "xcodebuild \(kind) \(shellToken(name)) -scheme \(shellToken(chosenScheme)) -configuration Debug -destination 'generic/platform=iOS Simulator' -quiet build CODE_SIGNING_ALLOWED=NO"
        return AgentBuildCheckCommand(containerKind: kind, containerName: name, scheme: chosenScheme, command: command)
    }

    // MARK: - Result parsing

    private static func exitCode(in rawText: String) -> Int? {
        rawText.range(of: #"Exit code: (-?\d+)"#, options: .regularExpression)
            .flatMap { Int(rawText[$0].replacingOccurrences(of: "Exit code: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func isSkippedOutput(_ rawText: String) -> Bool {
        let lower = rawText.lowercased()
        return lower.contains("denied") || lower.contains("requires approval") || lower.contains("not trusted") || lower.contains("terminal session is closed")
    }

    static func parseResult(command: String, files: [String], rawText: String, isError: Bool) -> AgentVerificationResult {
        let exitCode = exitCode(in: rawText)
        let errorLines = rawText.split(whereSeparator: { $0.isNewline }).filter { line in
            let lower = line.lowercased()
            return lower.contains("error:") || lower.contains("fatal error")
        }
        let errorCount = errorLines.count
        let success = !isError && exitCode == 0 && errorLines.isEmpty
        return AgentVerificationResult(
            command: command,
            files: files,
            output: rawText,
            isSuccess: success,
            errorCount: success ? 0 : errorCount,
            stage: .syntax
        )
    }

    static func parseBuildResult(command: String, folder: URL, scheme: String?, rawText: String, isError: Bool) -> AgentVerificationResult {
        if isError && isSkippedOutput(rawText) {
            let note = "Full build check was skipped because the xcodebuild command was not approved (or folder trust was denied). Run Verify with Terminal again after approving it to compile the project."
            return AgentVerificationResult(
                command: command,
                files: [],
                output: note,
                isSuccess: true,
                errorCount: 0,
                stage: .build,
                skipped: true,
                diagnostics: [],
                scheme: scheme
            )
        }
        let parsedExitCode = exitCode(in: rawText)
        let diagnostics = BuildCompilerError.parse(rawText, projectDirectory: folder)
        let success = !isError && parsedExitCode == 0 && diagnostics.isEmpty
        return AgentVerificationResult(
            command: command,
            files: [],
            output: rawText,
            isSuccess: success,
            errorCount: success ? 0 : diagnostics.count,
            stage: .build,
            skipped: false,
            diagnostics: diagnostics,
            scheme: scheme
        )
    }

    // MARK: - Terminal runs

    static func run(
        folder: URL,
        files: [String],
        transcript: AgentTerminalTranscript? = nil,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async -> AgentVerificationResult {
        let targets = relativeSwiftFiles(files, in: folder)
        guard !targets.isEmpty else {
            return AgentVerificationResult(
                command: "swiftc -parse",
                files: [],
                output: "No existing Swift files from the last edit were available to verify in \(folder.path).",
                isSuccess: false,
                errorCount: 0
            )
        }
        guard let command = command(for: targets) else {
            return AgentVerificationResult(command: "swiftc -parse", files: targets, output: "Could not build the verification command.", isSuccess: false, errorCount: 0)
        }
        guard AgentTerminalSettings.isEnabled else {
            return AgentVerificationResult(
                command: command,
                files: targets,
                output: "Agent Terminal is off. Enable it in Settings → Terminal and trust this project folder first.",
                isSuccess: false,
                errorCount: 0
            )
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return AgentVerificationResult(command: command, files: targets, output: "Project folder does not exist: \(folder.path)", isSuccess: false, errorCount: 0)
        }
        if let transcript {
            await transcript.bind(to: folder)
            await transcript.append(AgentTerminalEvent(
                kind: .info,
                title: "Verify with Terminal — swiftc -parse",
                command: command,
                detail: "Checking \(targets.count) changed Swift file\(targets.count == 1 ? "" : "s") for syntax errors.",
                folder: folder.path
            ))
        }
        let session = AgentTerminalSession(
            rootURL: folder,
            approval: approval,
            onOutput: onOutput,
            onEvent: { event in transcript?.append(event) }
        )
        await session.emitSessionStarted()
        let arguments: String
        if let data = try? JSONSerialization.data(withJSONObject: ["command": command]),
           let json = String(data: data, encoding: .utf8) {
            arguments = json
        } else {
            arguments = "{\"command\":\"swiftc -parse\"}"
        }
        let result = await session.execute(AgentToolCall(id: "verify-\(UUID().uuidString.lowercased())", name: "terminal", arguments: arguments))
        session.close()
        return parseResult(command: command, files: targets, rawText: result.text, isError: result.isError)
    }

    /// Stage 2: runs an approved quiet `xcodebuild build` for the project's
    /// scheme on the iOS Simulator destination through the Agent Terminal.
    /// Returns a skipped success result when there is no Xcode project or the
    /// command approval is denied, so a passing syntax check is not lost.
    static func runBuildCheck(
        folder: URL,
        scheme: String? = nil,
        transcript: AgentTerminalTranscript? = nil,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async -> AgentVerificationResult {
        guard let build = buildCommand(folder: folder, scheme: scheme) else {
            return AgentVerificationResult(
                command: "xcodebuild build",
                files: [],
                output: "Full build check was skipped because no .xcodeproj or .xcworkspace was found in \(folder.path).",
                isSuccess: true,
                errorCount: 0,
                stage: .build,
                skipped: true,
                diagnostics: [],
                scheme: nil
            )
        }
        guard AgentTerminalSettings.isEnabled else {
            return AgentVerificationResult(
                command: build.command,
                files: [],
                output: "Full build check was skipped because Agent Terminal is off.",
                isSuccess: true,
                errorCount: 0,
                stage: .build,
                skipped: true,
                diagnostics: [],
                scheme: build.scheme
            )
        }
        if let transcript {
            await transcript.bind(to: folder)
            await transcript.append(AgentTerminalEvent(
                kind: .info,
                title: "Verify with Terminal — full build check",
                command: build.command,
                detail: "Building scheme \(build.scheme) for iOS Simulator with xcodebuild. This is the compiler/type check stage and may take a minute.",
                folder: folder.path
            ))
        }
        let session = AgentTerminalSession(
            rootURL: folder,
            approval: approval,
            onOutput: onOutput,
            onEvent: { event in transcript?.append(event) }
        )
        await session.emitSessionStarted()
        let payload: [String: Any] = ["command": build.command, "timeout": Int(buildTimeout)]
        let arguments: String
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let json = String(data: data, encoding: .utf8) {
            arguments = json
        } else {
            arguments = "{\"command\":\"xcodebuild -version\"}"
        }
        let result = await session.execute(AgentToolCall(id: "verify-build-\(UUID().uuidString.lowercased())", name: "terminal", arguments: arguments))
        session.close()
        return parseBuildResult(command: build.command, folder: folder, scheme: build.scheme, rawText: result.text, isError: result.isError)
    }
}
