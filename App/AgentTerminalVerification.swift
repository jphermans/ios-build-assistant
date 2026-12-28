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

enum AgentVerificationFailureKind: String, Equatable {
    case none
    case syntax
    case compiler
    case infrastructure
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
    let failureKind: AgentVerificationFailureKind
    let infrastructureReason: String?

    init(
        command: String,
        files: [String],
        output: String,
        isSuccess: Bool,
        errorCount: Int,
        stage: AgentVerificationStage = .syntax,
        skipped: Bool = false,
        diagnostics: [BuildCompilerError] = [],
        scheme: String? = nil,
        failureKind: AgentVerificationFailureKind = .none,
        infrastructureReason: String? = nil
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
        self.failureKind = failureKind
        self.infrastructureReason = infrastructureReason
    }

    var summary: String {
        if skipped { return output.trimmingCharacters(in: .whitespacesAndNewlines) }
        if isSuccess {
            if stage == .build {
                return "Build verification passed — Xcode built \(scheme ?? "the project") for iOS Simulator with no errors."
            }
            return "Syntax verification passed — swiftc -parse found no syntax errors in \(files.count) Swift file\(files.count == 1 ? "" : "s")."
        }
        if failureKind == .infrastructure {
            let reason = infrastructureReason ?? "a project or build setup issue"
            return "Verification could not run — \(reason). No code changes were sent to the AI. See the Agent Terminal transcript for details."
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
    /// `swiftc -parse` runs in batches of this size so large edits are fully
    /// verified without exceeding shell argument limits.
    static let syntaxBatchSize = 24
    static var buildTimeout: TimeInterval { AgentVerificationSettings.buildTimeout() }

    private struct XcodeContainer {
        let url: URL
        let kind: String
        let name: String
        let defaultScheme: String
    }

    private static let nestedLookupSkipped: Set<String> = [
        ".git", ".build", "build", "DerivedData", "node_modules", "Pods", "Backups", ".swiftpm",
        ".iosbuildassistant", ".iosbuildassistant-backups"
    ]

    /// Some projects keep their Swift sources in a nested source folder (for
    /// example StorySpark/App/... next to StorySpark.xcodeproj). Agent files
    /// and changed-file lists use paths relative to that source folder, while
    /// `swiftc -parse` and xcodebuild run from the project folder. Resolve a
    /// source-relative path to its actual project-relative path when needed.
    private static func resolveNestedSwiftPath(_ path: String, in root: URL, fm: FileManager) -> String? {
        var best: String?
        func visit(_ directory: URL, depth: Int) {
            guard depth <= 2 else { return }
            let entries = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for child in entries.sorted(by: { $0.path < $1.path }) {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let name = child.lastPathComponent
                if nestedLookupSkipped.contains(name) || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") { continue }
                let candidate = child.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
                if candidate.path.hasPrefix(root.path + "/"), fm.fileExists(atPath: candidate.path) {
                    let relative = String(candidate.path.dropFirst(root.path.count + 1))
                    if best == nil || relative.count < (best ?? "").count { best = relative }
                    continue
                }
                visit(child, depth: depth + 1)
            }
        }
        visit(root, depth: 0)
        return best
    }

    /// Keeps only existing `.swift` files inside the project folder, preserving
    /// the caller's order and rejecting absolute paths, traversal and symlink
    /// escapes. Returned paths are relative to the project folder; paths that
    /// are relative to a nested app source folder are resolved to that folder
    /// so Verify with Terminal also works for projects like StorySpark/App.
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
            var relativePath: String?
            if resolved.path.hasPrefix(rootPath), fm.fileExists(atPath: resolved.path) {
                relativePath = path
            } else if let nested = resolveNestedSwiftPath(path, in: root, fm: fm) {
                relativePath = nested
            }
            guard let relativePath, !seen.contains(relativePath) else { continue }
            seen.insert(relativePath)
            result.append(relativePath)
        }
        return result
    }

    static func syntaxBatches(_ files: [String], size: Int = syntaxBatchSize) -> [[String]] {
        guard !files.isEmpty, size > 0 else { return [] }
        var batches: [[String]] = []
        var index = 0
        while index < files.count {
            let end = min(index + size, files.count)
            batches.append(Array(files[index..<end]))
            index = end
        }
        return batches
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

    private static func xcodeContainer(in folder: URL) -> XcodeContainer? {
        let fm = FileManager.default
        let root = AgentTerminalSettings.canonicalFolder(folder)
        let entries = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let projects = entries.filter { $0.pathExtension.lowercased() == "xcodeproj" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let workspaces = entries.filter { $0.pathExtension.lowercased() == "xcworkspace" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let container = projects.first ?? workspaces.first else { return nil }
        let isWorkspace = container.pathExtension.lowercased() == "xcworkspace"
        let defaultScheme = container.deletingPathExtension().lastPathComponent
        return XcodeContainer(
            url: container,
            kind: isWorkspace ? "-workspace" : "-project",
            name: container.lastPathComponent,
            defaultScheme: defaultScheme
        )
    }

    /// Dedicated DerivedData cache shared by Verify with Terminal builds for
    /// the same project, so verification does not pollute the global Xcode
    /// DerivedData or flush unrelated projects' caches.
    static func derivedDataPath(for folder: URL) -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let canonical = AgentTerminalSettings.canonicalFolder(folder)
        return base
            .appendingPathComponent("iOS Build Assistant", isDirectory: true)
            .appendingPathComponent("VerifyDerivedData", isDirectory: true)
            .appendingPathComponent(ProjectBackupStore.projectHash(for: canonical), isDirectory: true)
    }

    private static func makeBuildCommand(container: XcodeContainer, scheme: String, folder: URL) -> AgentBuildCheckCommand {
        let derived = derivedDataPath(for: folder).path
        let command = "xcodebuild \(container.kind) \(shellToken(container.name)) -scheme \(shellToken(scheme)) -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath \(shellToken(derived)) -quiet build CODE_SIGNING_ALLOWED=NO"
        return AgentBuildCheckCommand(containerKind: container.kind, containerName: container.name, scheme: scheme, command: command)
    }

    /// Synchronous fallback: uses the supplied scheme when the caller has one,
    /// otherwise the container name (XcodeGen generates a shared scheme with
    /// the project name). `resolvedBuildCommand` additionally discovers the
    /// project's actual schemes through `xcodebuild -list -json`.
    static func buildCommand(folder: URL, scheme: String? = nil) -> AgentBuildCheckCommand? {
        guard let container = xcodeContainer(in: folder) else { return nil }
        let trimmedScheme = scheme?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chosenScheme = trimmedScheme.isEmpty ? container.defaultScheme : trimmedScheme
        return makeBuildCommand(container: container, scheme: chosenScheme, folder: folder)
    }

    /// Resolves the actual scheme before building. Prefers the caller's
    /// selected scheme, then `xcodebuild -list -json` schemes (preferring the
    /// same-name scheme), and finally falls back to the container name.
    static func resolvedBuildCommand(folder: URL, scheme: String? = nil) async -> AgentBuildCheckCommand? {
        guard let container = xcodeContainer(in: folder) else { return nil }
        let trimmedScheme = scheme?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedScheme.isEmpty {
            return makeBuildCommand(container: container, scheme: trimmedScheme, folder: folder)
        }
        let containerURL = container.url
        let discovered = await Task.detached(priority: .userInitiated) { () -> [String] in
            (try? BuildTools().schemes(containerURL)) ?? []
        }.value
        let chosenScheme = SchemeResolver.preferredScheme(from: discovered, project: containerURL)
        let fallbackScheme = chosenScheme.isEmpty ? container.defaultScheme : chosenScheme
        return makeBuildCommand(container: container, scheme: fallbackScheme, folder: folder)
    }

    // MARK: - Result parsing

    private static func exitCode(in rawText: String) -> Int? {
        rawText.range(of: #"Exit code: (-?\d+)"#, options: .regularExpression)
            .flatMap { Int(rawText[$0].replacingOccurrences(of: "Exit code: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func infrastructureReason(for failure: AgentTerminalFailureKind) -> String {
        switch failure {
        case .approvalNotGranted:
            return "the xcodebuild command was not approved"
        case .trustNotGranted:
            return "folder trust was not granted"
        case .timedOut:
            return "xcodebuild timed out after \(Int(buildTimeout)) seconds"
        case .sessionUnavailable:
            return "the terminal session was unavailable or interrupted"
        }
    }

    /// Recognizes Xcode/build setup failures that must not be sent to the AI
    /// as source-code repair instructions.
    static func infrastructureReason(in rawText: String) -> String? {
        let lower = rawText.lowercased()
        if lower.contains("does not contain a scheme") || lower.contains("scheme not found")
            || (lower.contains("scheme") && lower.contains("not found")) || lower.contains("could not find scheme") {
            return "the selected Xcode scheme was not found"
        }
        if lower.contains("unable to find a destination") || lower.contains("no destinations matched")
            || lower.contains("destination is invalid") || (lower.contains("destination") && lower.contains("not available")) {
            return "no matching iOS Simulator destination is available"
        }
        if lower.contains("requires xcode") || lower.contains("xcode-select")
            || lower.contains("unable to find utility xcodebuild") || lower.contains("xcodebuild not found") {
            return "Xcode or xcodebuild is not available"
        }
        let mentionsContainer = lower.contains("xcodeproj") || lower.contains("xcworkspace") || lower.contains("project") || lower.contains("workspace")
        if (lower.contains("does not exist") && mentionsContainer)
            || (mentionsContainer && lower.contains("cannot be opened"))
            || lower.contains("failed to load project") {
            return "the Xcode project or workspace could not be opened"
        }
        if lower.contains("timed out") {
            return "xcodebuild timed out"
        }
        return nil
    }

    private static func infrastructureResult(
        command: String,
        scheme: String?,
        rawText: String,
        reason: String
    ) -> AgentVerificationResult {
        AgentVerificationResult(
            command: command,
            files: [],
            output: rawText.isEmpty ? "Build check could not run — \(reason)." : rawText,
            isSuccess: false,
            errorCount: 0,
            stage: .build,
            skipped: false,
            diagnostics: [],
            scheme: scheme,
            failureKind: .infrastructure,
            infrastructureReason: reason
        )
    }

    static func parseResult(command: String, files: [String], rawText: String, isError: Bool) -> AgentVerificationResult {
        let parsedExitCode = exitCode(in: rawText)
        let errorLines = rawText.split(whereSeparator: { $0.isNewline }).filter { line in
            let lower = line.lowercased()
            return lower.contains("error:") || lower.contains("fatal error")
        }
        let errorCount = errorLines.count
        let success = !isError && parsedExitCode == 0 && errorLines.isEmpty
        let failureKind: AgentVerificationFailureKind = success ? .none : (errorCount > 0 ? .syntax : .infrastructure)
        return AgentVerificationResult(
            command: command,
            files: files,
            output: rawText,
            isSuccess: success,
            errorCount: success ? 0 : errorCount,
            stage: .syntax,
            failureKind: failureKind,
            infrastructureReason: failureKind == .infrastructure ? "swiftc -parse could not run" : nil
        )
    }

    static func parseBuildResult(
        command: String,
        folder: URL,
        scheme: String?,
        rawText: String,
        isError: Bool,
        terminalFailure: AgentTerminalFailureKind? = nil
    ) -> AgentVerificationResult {
        if let terminalFailure {
            switch terminalFailure {
            case .approvalNotGranted, .trustNotGranted:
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
            case .timedOut, .sessionUnavailable:
                let reason = infrastructureReason(for: terminalFailure)
                return infrastructureResult(command: command, scheme: scheme, rawText: rawText, reason: reason)
            }
        }
        if let reason = infrastructureReason(in: rawText) {
            return infrastructureResult(command: command, scheme: scheme, rawText: rawText, reason: reason)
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
            scheme: scheme,
            failureKind: success ? .none : .compiler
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
        if !AgentVerificationSettings.isSyntaxEnabled() {
            return AgentVerificationResult(
                command: "swiftc -parse",
                files: targets,
                output: "Syntax verification is turned off in Settings → Terminal.",
                isSuccess: true,
                errorCount: 0,
                stage: .syntax,
                skipped: true
            )
        }
        let batches = syntaxBatches(targets)
        guard let firstCommand = batches.first.flatMap({ command(for: $0) }) else {
            return AgentVerificationResult(command: "swiftc -parse", files: targets, output: "Could not build the verification command.", isSuccess: false, errorCount: 0)
        }
        guard AgentTerminalSettings.isEnabled else {
            return AgentVerificationResult(
                command: firstCommand,
                files: targets,
                output: "Agent Terminal is off. Enable it in Settings → Terminal and trust this project folder first.",
                isSuccess: false,
                errorCount: 0
            )
        }
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return AgentVerificationResult(command: firstCommand, files: targets, output: "Project folder does not exist: \(folder.path)", isSuccess: false, errorCount: 0)
        }
        if let transcript {
            await transcript.bind(to: folder)
            let batchNote = batches.count == 1 ? "" : " in \(batches.count) batches"
            await transcript.append(AgentTerminalEvent(
                kind: .info,
                title: "Verify with Terminal — swiftc -parse",
                command: firstCommand,
                detail: "Checking all \(targets.count) Swift file\(targets.count == 1 ? "" : "s")\(batchNote) for syntax errors.",
                folder: folder.path
            ))
        }
        let session = AgentTerminalSession(
            rootURL: folder,
            approval: approval,
            onOutput: onOutput,
            captureSnapshots: false,
            onEvent: { event in transcript?.append(event) }
        )
        defer { session.close() }
        await session.emitSessionStarted()
        for (index, batch) in batches.enumerated() {
            guard let batchCommand = command(for: batch) else {
                return AgentVerificationResult(command: firstCommand, files: targets, output: "Could not build the verification command.", isSuccess: false, errorCount: 0)
            }
            let arguments: String
            if let data = try? JSONSerialization.data(withJSONObject: ["command": batchCommand]),
               let json = String(data: data, encoding: .utf8) {
                arguments = json
            } else {
                arguments = "{\"command\":\"swiftc -parse\"}"
            }
            let result = await session.execute(AgentToolCall(id: "verify-\(index)-\(UUID().uuidString.lowercased())", name: "terminal", arguments: arguments))
            let parsed = parseResult(command: batchCommand, files: targets, rawText: result.text, isError: result.isError)
            if let terminalFailure = result.terminalFailure {
                return AgentVerificationResult(
                    command: batchCommand,
                    files: targets,
                    output: result.text,
                    isSuccess: false,
                    errorCount: 0,
                    stage: .syntax,
                    failureKind: .infrastructure,
                    infrastructureReason: infrastructureReason(for: terminalFailure)
                )
            }
            if !parsed.isSuccess {
                return parsed
            }
            if Task.isCancelled {
                return AgentVerificationResult(command: batchCommand, files: targets, output: "Verification stopped by user.", isSuccess: false, errorCount: 0, stage: .syntax, failureKind: .infrastructure, infrastructureReason: "verification was stopped by the user")
            }
        }
        return AgentVerificationResult(
            command: firstCommand,
            files: targets,
            output: "swiftc -parse succeeded for all \(targets.count) Swift file\(targets.count == 1 ? "" : "s")\(batches.count == 1 ? "" : " in \(batches.count) batches").",
            isSuccess: true,
            errorCount: 0,
            stage: .syntax
        )
    }

    /// Stage 2: runs an approved quiet `xcodebuild build` for the project's
    /// resolved scheme on the iOS Simulator destination through the Agent
    /// Terminal. Returns a skipped success result when there is no Xcode
    /// project or the command approval is denied, so a passing syntax check
    /// is not lost. Scheme/destination/Xcode setup errors are classified as
    /// infrastructure failures and never sent to the AI as code repairs.
    static func runBuildCheck(
        folder: URL,
        scheme: String? = nil,
        transcript: AgentTerminalTranscript? = nil,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async -> AgentVerificationResult {
        if !AgentVerificationSettings.isBuildEnabled() {
            return AgentVerificationResult(
                command: "xcodebuild build",
                files: [],
                output: "Full build verification is turned off in Settings → Terminal.",
                isSuccess: true,
                errorCount: 0,
                stage: .build,
                skipped: true
            )
        }
        guard let build = await resolvedBuildCommand(folder: folder, scheme: scheme) else {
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
        let derived = derivedDataPath(for: folder)
        try? FileManager.default.createDirectory(
            at: derived,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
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
            captureSnapshots: false,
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
        return parseBuildResult(
            command: build.command,
            folder: folder,
            scheme: build.scheme,
            rawText: result.text,
            isError: result.isError,
            terminalFailure: result.terminalFailure
        )
    }
}
