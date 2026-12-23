import Foundation

/// Phase 5: "Verify with Terminal" runs a read-only `swiftc -parse` check over
/// the Swift files changed by the latest Edit/Fix run, using the same
/// persistent terminal engine, folder trust and Agent Terminal transcript as
/// the coding agent. Syntax diagnostics are returned so the caller can feed
/// them into a correction turn instead of asking the user to start over.
struct AgentVerificationResult: Equatable {
    let command: String
    let files: [String]
    let output: String
    let isSuccess: Bool
    let errorCount: Int

    var summary: String {
        if isSuccess {
            return "Verification passed — swiftc -parse found no syntax errors in \(files.count) Swift file\(files.count == 1 ? "" : "s")."
        }
        if errorCount > 0 {
            return "Verification found \(errorCount) Swift syntax error\(errorCount == 1 ? "" : "s") — asking the coding agent to correct them in this workflow."
        }
        return "Verification failed before swiftc reported a syntax error. See the Agent Terminal transcript for details."
    }

    var failureText: String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "swiftc -parse failed with no output." : trimmed
    }
}

enum AgentTerminalVerification {
    static let maxFiles = 24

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

    private static func shellToken(_ path: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./")
        if path.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return path
        }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Builds the exact read-only parse command for the selected relative files.
    static func command(for files: [String]) -> String? {
        guard !files.isEmpty else { return nil }
        return "swiftc -parse " + files.map(shellToken).joined(separator: " ")
    }

    static func parseResult(command: String, files: [String], rawText: String, isError: Bool) -> AgentVerificationResult {
        let exitCode = rawText.range(of: #"Exit code: (-?\d+)"#, options: .regularExpression)
            .flatMap { Int(rawText[$0].replacingOccurrences(of: "Exit code: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) }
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
            errorCount: success ? 0 : errorCount
        )
    }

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
                detail: "Checking \(targets.count) changed Swift file\(targets.count == 1 ? "" : "s") before the next build.",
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
}
