import Foundation

// Phase 1 workspace tools: a small, approval-gated file/folder toolset that the
// built-in coding agent can call during Edit with AI and Fix with AI. Every
// path is confined to an explicit workspace root; mutating tools require user
// approval and snapshot changes through ProjectBackupStore so they can be
// reverted with the existing Revert Last AI Edit flow.

struct AgentToolApprovalRequest {
    let toolName: String
    let path: String
    let details: String
    let source: String
    let alwaysAllowTitle: String

    init(
        toolName: String,
        path: String,
        details: String,
        source: String = "",
        alwaysAllowTitle: String = "Always Allow in This Project"
    ) {
        self.toolName = toolName
        self.path = path
        self.details = details
        self.source = source
        self.alwaysAllowTitle = alwaysAllowTitle
    }
}

enum AgentToolApprovalDecision {
    case allowOnce
    case allowAlwaysInProject
    case deny
}

/// Structured reason a terminal tool call did not run or was interrupted,
/// so callers such as Verify with Terminal do not have to infer denial or
/// timeout from human-readable output text.
enum AgentTerminalFailureKind: String, Equatable {
    case approvalNotGranted
    case trustNotGranted
    case timedOut
    case sessionUnavailable
}

struct AgentWorkspaceToolResult {
    let text: String
    let isError: Bool
    let terminalFailure: AgentTerminalFailureKind?

    init(text: String, isError: Bool, terminalFailure: AgentTerminalFailureKind? = nil) {
        self.text = text
        self.isError = isError
        self.terminalFailure = terminalFailure
    }

    var forModel: String {
        (isError ? "ERROR: " : "") + text
    }
}

enum AgentWorkspaceError: LocalizedError {
    case invalidArguments(String)
    case outsideWorkspace(String)
    case protectedPath(String)
    case notFound(String)
    case isDirectory(String)
    case notDirectory(String)
    case approvalDenied(String)
    case fileTooLarge(String)
    case binaryFile(String)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message),
             .outsideWorkspace(let message),
             .protectedPath(let message),
             .notFound(let message),
             .isDirectory(let message),
             .notDirectory(let message),
             .approvalDenied(let message),
             .fileTooLarge(let message),
             .binaryFile(let message),
             .operationFailed(let message):
            return message
        }
    }
}

final class AgentWorkspaceSession {
    let rootURL: URL
    private let fm = FileManager.default
    private let approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)?
    private let onOutput: (@MainActor (String) -> Void)?
    private var alwaysAllowedToolNames: Set<String>
    private let backupRecorder: AgentBackupRecorder

    private var allowedDefaultsKey: String {
        "agent.workspaceTools.allowed.\(ProjectBackupStore.projectHash(for: rootURL))"
    }

    init(
        rootURL: URL,
        approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil,
        backupRecorder: AgentBackupRecorder? = nil
    ) {
        self.rootURL = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        self.approval = approval
        self.onOutput = onOutput
        self.backupRecorder = backupRecorder ?? AgentBackupRecorder(rootURL: self.rootURL, onOutput: onOutput)
        if let saved = SettingsDatabase.string(forKey: "agent.workspaceTools.allowed.\(ProjectBackupStore.projectHash(for: self.rootURL))"),
           let data = saved.data(using: .utf8),
           let names = try? JSONDecoder().decode([String].self, from: data) {
            self.alwaysAllowedToolNames = Set(names)
        } else {
            self.alwaysAllowedToolNames = []
        }
    }

    /// True when the root exists and is a directory.
    static func isValidWorkspace(_ rootURL: URL) -> Bool {
        var isDir: ObjCBool = false
        let url = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Current accumulated backup manifest for this workspace run, used by
    /// the checkpoint timeline to record tool steps.
    func currentBackupManifest() -> ProjectEditBackup? {
        backupRecorder.currentManifest()
    }

    func toolSpecs() -> [AgentToolSpec] {
        [
            AgentToolSpec(
                name: "list_directory",
                description: "List files and folders inside the approved workspace folder. Paths are relative to the workspace root (use \".\" for the root).",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative folder path (optional, default \".\")."],
                    ],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "read_file",
                description: "Read a UTF-8 text file inside the approved workspace folder. Returns numbered ranges of lines; use offset and limit for large files.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace."],
                        "offset": ["type": "integer", "description": "First line number to return (1-based, optional)."],
                        "limit": ["type": "integer", "description": "Maximum number of lines to return (optional, default 200)."],
                    ],
                    "required": ["path"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "search_files",
                description: "Search file names and UTF-8 text contents inside the approved workspace folder. Skips build folders, hidden folders and binary files.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Case-insensitive text to search for."],
                        "path": ["type": "string", "description": "Optional relative folder to search in (default workspace root)."],
                    ],
                    "required": ["query"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "create_folder",
                description: "Create a folder (and any missing parent folders) inside the approved workspace. Requires user approval.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative folder path to create."],
                    ],
                    "required": ["path"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "write_file",
                description: "Create or overwrite a UTF-8 text file inside the approved workspace. Requires user approval; existing files are backed up first. Use this for supporting files/folders, and still return the required ===FILE blocks for Swift app code.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace."],
                        "content": ["type": "string", "description": "Complete UTF-8 text content for the file."],
                    ],
                    "required": ["path", "content"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "move_path",
                description: "Move or rename a file inside the approved workspace. Requires user approval; source and any existing destination are backed up first.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative source file path."],
                        "destination": ["type": "string", "description": "Relative destination file path."],
                    ],
                    "required": ["path", "destination"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "delete_path",
                description: "Delete a file or an empty folder inside the approved workspace. Requires user approval; deleted files are backed up first.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file or empty-folder path to delete."],
                    ],
                    "required": ["path"],
                    "additionalProperties": false,
                ]
            ),
        ]
    }

    /// Prompt section appended to the system prompt when workspace tools are enabled.
    static func promptSection(rootURL: URL) -> String {
        """

        === WORKSPACE TOOLS (PHASE 1) ===
        You have optional workspace tools confined to this approved folder:
        \(rootURL.standardizedFileURL.path)
        Tools: list_directory, read_file, search_files, create_folder, write_file, move_path, delete_path.
        - Use these tools when you need to inspect or create supporting files/folders in the workspace, or verify existing files on disk.
        - Paths are relative to the workspace root; never attempt to escape it, touch build-system internals or read credentials.
        - Every mutating tool (create_folder, write_file, move_path, delete_path) requires the user's approval; if the user denies a call, respect the denial and continue with a safe alternative.
        - When you finish, still return the required ===FILE: blocks containing the complete Swift files for the app as instructed. Do not rely on write_file for Swift app source files; those must be returned as ===FILE blocks so they are validated and applied normally.
        """
    }

    func execute(_ call: AgentToolCall) async -> AgentWorkspaceToolResult {
        do {
            let args = try parseArguments(call.arguments)
            switch call.name {
            case "list_directory":
                return try listDirectory(args)
            case "read_file":
                return try readFile(args)
            case "search_files":
                return try searchFiles(args)
            case "create_folder":
                return try await createFolder(args)
            case "write_file":
                return try await writeFile(args)
            case "move_path":
                return try await movePath(args)
            case "delete_path":
                return try await deletePath(args)
            default:
                throw AgentWorkspaceError.invalidArguments("Unknown workspace tool: \(call.name)")
            }
        } catch {
            return AgentWorkspaceToolResult(text: error.localizedDescription, isError: true)
        }
    }

    // MARK: - Arguments

    private func parseArguments(_ raw: String) throws -> [String: Any] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentWorkspaceError.invalidArguments("Tool arguments must be a JSON object.")
        }
        return object
    }

    private func stringArgument(_ args: [String: Any], _ key: String, required: Bool = true) throws -> String {
        if let value = args[key] as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty || !required { return value }
        }
        if required {
            throw AgentWorkspaceError.invalidArguments("Missing required argument: \(key).")
        }
        return ""
    }

    private func intArgument(_ args: [String: Any], _ key: String, default defaultValue: Int) -> Int {
        if let value = args[key] as? Int { return value }
        if let value = args[key] as? Double { return Int(value) }
        if let value = args[key] as? NSNumber { return value.intValue }
        return defaultValue
    }

    // MARK: - Path safety

    private func resolvePath(_ raw: String, allowRoot: Bool = false) throws -> (url: URL, relative: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            throw AgentWorkspaceError.invalidArguments("Path must not be empty.")
        }
        guard fm.fileExists(atPath: rootURL.path) else {
            throw AgentWorkspaceError.notFound("Workspace folder does not exist: \(rootURL.path)")
        }
        let candidate: URL
        if trimmed.hasPrefix("/") {
            candidate = URL(fileURLWithPath: trimmed)
        } else {
            let components = trimmed.split(separator: "/", omittingEmptySubsequences: true)
            if components.contains("..") {
                throw AgentWorkspaceError.outsideWorkspace("Path traversal ('..') is not allowed.")
            }
            candidate = rootURL.appendingPathComponent(trimmed)
        }
        let resolved = canonicalURL(for: candidate)
        guard isInsideRoot(resolved, allowRoot: allowRoot) else {
            throw AgentWorkspaceError.outsideWorkspace("Path is outside the approved workspace: \(trimmed)")
        }
        let relative = relativePath(for: resolved)
        try ensureNotProtected(resolved, relative: relative)
        return (resolved, relative)
    }

    /// Resolves symlinks for every existing path component and appends any
    /// non-existent trailing components, so a symlink inside the workspace can
    /// never redirect a read/write outside the root.
    private func canonicalURL(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        if fm.fileExists(atPath: standardized.path) || (try? fm.destinationOfSymbolicLink(atPath: standardized.path)) != nil {
            return standardized.resolvingSymlinksInPath()
        }
        var ancestor = standardized
        var missing: [String] = []
        while ancestor.path != "/" && !fm.fileExists(atPath: ancestor.path) {
            missing.insert(ancestor.lastPathComponent, at: 0)
            ancestor = ancestor.deletingLastPathComponent()
        }
        let resolvedAncestor = ancestor.resolvingSymlinksInPath()
        return missing.reduce(resolvedAncestor) { $0.appendingPathComponent($1) }
    }

    private func isInsideRoot(_ url: URL, allowRoot: Bool) -> Bool {
        let rootPath = rootURL.path
        let targetPath = url.path
        if targetPath == rootPath { return allowRoot }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return targetPath.hasPrefix(prefix)
    }

    private func relativePath(for url: URL) -> String {
        let rootPath = rootURL.path
        if url.path == rootPath { return "." }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard url.path.hasPrefix(prefix) else { return url.lastPathComponent }
        return String(url.path.dropFirst(prefix.count))
    }

    private func ensureNotProtected(_ url: URL, relative: String) throws {
        let lowerRelative = relative.lowercased()
        let components = lowerRelative.split(separator: "/").map(String.init)
        for component in components {
            if [".git", ".ssh", ".aws", ".gnupg", ".private_keys"].contains(component) {
                throw AgentWorkspaceError.protectedPath("Access to '\(component)' is blocked by workspace safety rules.")
            }
        }
        let lowerFull = url.path.lowercased()
        if lowerFull.contains("/library/keychains/") || lowerFull.hasSuffix("/library/keychains")
            || lowerFull.contains("/library/application support/ios build assistant") {
            throw AgentWorkspaceError.protectedPath("Access to app credentials/system keychains is blocked.")
        }
        let name = url.lastPathComponent.lowercased()
        if name == "settings.sqlite3" || (name.hasPrefix("authkey_") && name.hasSuffix(".p8")) || name == ".env" {
            throw AgentWorkspaceError.protectedPath("Access to protected credential files is blocked.")
        }
    }

    // MARK: - Approval & backups

    private func requireApproval(toolName: String, relativePath: String, details: String) async throws {
        let permission = AgentPermissionRules.evaluate(scope: .writeEdit, action: toolName, target: relativePath, projectFolder: rootURL)
        switch permission {
        case .deny(let ruleName):
            throw AgentWorkspaceError.approvalDenied("Blocked by permission rule “\(ruleName)” for \(toolName) in \(relativePath).")
        case .allow(let ruleName):
            if let ruleName {
                Task { @MainActor [onOutput] in onOutput?("Permission rule “\(ruleName)” allowed \(toolName) in \(relativePath).") }
            }
            return
        case .ask(let ruleName):
            if ruleName == nil, alwaysAllowedToolNames.contains(toolName) { return }
        }
        guard let approval else {
            throw AgentWorkspaceError.approvalDenied("User approval is required for \(toolName) in \(relativePath).")
        }
        let request = AgentToolApprovalRequest(toolName: toolName, path: relativePath, details: details)
        let decision = await approval(request)
        switch decision {
        case .allowOnce:
            return
        case .allowAlwaysInProject:
            alwaysAllowedToolNames.insert(toolName)
            saveAlwaysAllowed()
        case .deny:
            throw AgentWorkspaceError.approvalDenied("The user denied \(toolName) for \(relativePath).")
        }
    }

    private func saveAlwaysAllowed() {
        guard let data = try? JSONEncoder().encode(Array(alwaysAllowedToolNames).sorted()),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: allowedDefaultsKey)
    }

    private func ensureBackupDir() throws -> URL {
        try backupRecorder.ensureBackupDir()
    }

    private func backupExistingFile(_ url: URL, relative: String) throws {
        try backupRecorder.backupExistingFile(url, relative: relative)
    }

    private func recordCreatedFile(_ relative: String) throws {
        try backupRecorder.recordCreatedFile(relative)
    }

    private func saveBackupManifest() {
        backupRecorder.saveManifest()
    }

    // MARK: - Read-only tools

    private func listDirectory(_ args: [String: Any]) throws -> AgentWorkspaceToolResult {
        let raw = try stringArgument(args, "path", required: false)
        let target = try resolvePath(raw.isEmpty ? "." : raw, allowRoot: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir) else {
            throw AgentWorkspaceError.notFound("Folder not found: \(target.relative)")
        }
        guard isDir.boolValue else {
            throw AgentWorkspaceError.notDirectory("Not a folder: \(target.relative)")
        }
        let entries = try fm.contentsOfDirectory(at: target.url, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey], options: [])
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        var lines: [String] = ["Workspace folder: \(target.relative)"]
        for entry in entries.prefix(200) {
            let name = entry.lastPathComponent
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
            let suffix = values?.isDirectory == true ? "/" : (values?.isSymbolicLink == true ? " (symlink)" : "")
            let size = (!(values?.isDirectory ?? false) && values?.fileSize != nil) ? " (\(values?.fileSize ?? 0) bytes)" : ""
            lines.append("\(name)\(suffix)\(size)")
        }
        if entries.count > 200 { lines.append("… \(entries.count - 200) more entries omitted") }
        return AgentWorkspaceToolResult(text: lines.joined(separator: "\n"), isError: false)
    }

    private func readFile(_ args: [String: Any]) throws -> AgentWorkspaceToolResult {
        let rawPath = try stringArgument(args, "path")
        let target = try resolvePath(rawPath, allowRoot: false)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir) else {
            throw AgentWorkspaceError.notFound("File not found: \(target.relative)")
        }
        guard !isDir.boolValue else {
            throw AgentWorkspaceError.isDirectory("Not a file: \(target.relative)")
        }
        let attributes = try? fm.attributesOfItem(atPath: target.url.path)
        if let size = attributes?[.size] as? NSNumber, size.intValue > 2_000_000 {
            throw AgentWorkspaceError.fileTooLarge("File is too large to read (limit 2 MB): \(target.relative)")
        }
        let data = try Data(contentsOf: target.url)
        if data.contains(0) || String(data: data, encoding: .utf8) == nil {
            throw AgentWorkspaceError.binaryFile("File is not UTF-8 text: \(target.relative)")
        }
        let contents = String(decoding: data, as: UTF8.self)
        let lines = contents.components(separatedBy: "\n")
        let offset = max(1, intArgument(args, "offset", default: 1))
        let limit = min(max(1, intArgument(args, "limit", default: 200)), 1000)
        let start = min(offset - 1, lines.count)
        let end = min(lines.count, start + limit)
        let slice = lines[start..<end].enumerated().map { index, line in
            "\(start + index + 1)|\(line)"
        }.joined(separator: "\n")
        let truncated = end < lines.count ? "\n… \(lines.count - end) more lines omitted; call read_file with offset \(end + 1) to continue." : ""
        let header = "File: \(target.relative) (lines \(start + 1)-\(end) of \(lines.count))\n"
        let maxChars = 20_000
        let body = header + slice + truncated
        let clipped = body.count > maxChars ? String(body.prefix(maxChars)) + "\n… content truncated at \(maxChars) characters." : body
        return AgentWorkspaceToolResult(text: clipped, isError: false)
    }

    private func searchFiles(_ args: [String: Any]) throws -> AgentWorkspaceToolResult {
        let query = try stringArgument(args, "query")
        let rawPath = try stringArgument(args, "path", required: false)
        let target = try resolvePath(rawPath.isEmpty ? "." : rawPath, allowRoot: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            throw AgentWorkspaceError.notFound("Folder not found: \(target.relative)")
        }
        let skippedDirectories: Set<String> = [".git", ".build", "build", "DerivedData", "node_modules", ".swiftpm", "xcuserdata", ".iosbuildassistant-backups", ".iosbuildassistant"]
        var lines: [String] = []
        var matchedFiles = 0
        var visitedFiles = 0
        let needle = query.lowercased()
        guard let enumerator = fm.enumerator(at: target.url, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw AgentWorkspaceError.operationFailed("Could not search \(target.relative).")
        }
        for case let item as URL in enumerator {
            try Task.checkCancellation()
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                if skippedDirectories.contains(item.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let resolvedItem = item.resolvingSymlinksInPath()
            guard isInsideRoot(resolvedItem, allowRoot: false) else { continue }
            let relative = relativePath(for: resolvedItem)
            do { try ensureNotProtected(resolvedItem, relative: relative) } catch { continue }
            visitedFiles += 1
            if visitedFiles > 600 { break }
            if let size = values?.fileSize, size > 512_000 { continue }
            let nameMatches = item.lastPathComponent.lowercased().contains(needle)
            guard let data = try? Data(contentsOf: item), !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                if nameMatches {
                    lines.append("\(relative) (file name match)")
                    matchedFiles += 1
                }
                continue
            }
            var fileLineMatches = 0
            if nameMatches {
                lines.append("\(relative) (file name match)")
                matchedFiles += 1
            }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if line.lowercased().contains(needle) {
                    lines.append("\(relative):\(index + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(220))")
                    matchedFiles += 1
                    fileLineMatches += 1
                    if matchedFiles >= 80 || fileLineMatches >= 20 { break }
                }
            }
            if matchedFiles >= 80 { break }
        }
        if lines.isEmpty {
            return AgentWorkspaceToolResult(text: "No matches for \"\(query)\" in \(target.relative).", isError: false)
        }
        let footer = matchedFiles >= 80 ? "\n… match limit reached (80). Narrow the query or folder." : ""
        var output = lines.joined(separator: "\n") + footer
        if output.count > 12_000 { output = String(output.prefix(12_000)) + "\n… output truncated." }
        return AgentWorkspaceToolResult(text: output, isError: false)
    }

    // MARK: - Mutating tools

    private func createFolder(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let raw = try stringArgument(args, "path")
        let target = try resolvePath(raw, allowRoot: false)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: target.url.path, isDirectory: &isDir) {
            if isDir.boolValue {
                return AgentWorkspaceToolResult(text: "Folder already exists: \(target.relative)", isError: false)
            }
            throw AgentWorkspaceError.operationFailed("A file already exists at \(target.relative).")
        }
        try await requireApproval(toolName: "create_folder", relativePath: target.relative, details: "Create folder “\(target.relative)” inside the workspace.")
        try fm.createDirectory(at: target.url, withIntermediateDirectories: true)
        return AgentWorkspaceToolResult(text: "Created folder: \(target.relative)", isError: false)
    }

    private func writeFile(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let rawPath = try stringArgument(args, "path")
        let content = args["content"] as? String ?? ""
        guard content.utf8.count <= 4_000_000 else {
            throw AgentWorkspaceError.fileTooLarge("Content is too large (limit 4 MB).")
        }
        let target = try resolvePath(rawPath, allowRoot: false)
        var isDir: ObjCBool = false
        let existed = fm.fileExists(atPath: target.url.path, isDirectory: &isDir)
        if existed, isDir.boolValue {
            throw AgentWorkspaceError.isDirectory("Cannot write a file over a folder: \(target.relative)")
        }
        let bytes = content.utf8.count
        let action = existed ? "Overwrite" : "Create"
        try await requireApproval(
            toolName: "write_file",
            relativePath: target.relative,
            details: "\(action) “\(target.relative)” (\(bytes) bytes). Existing files are backed up first."
        )
        try Task.checkCancellation()
        if existed {
            try backupExistingFile(target.url, relative: target.relative)
        } else {
            try recordCreatedFile(target.relative)
        }
        try fm.createDirectory(at: target.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: target.url, options: .atomic)
        saveBackupManifest()
        return AgentWorkspaceToolResult(text: "\(existed ? "Overwrote" : "Created") \(target.relative) (\(bytes) bytes).", isError: false)
    }

    private func movePath(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let rawSource = try stringArgument(args, "path")
        let rawDestination = try stringArgument(args, "destination")
        let source = try resolvePath(rawSource, allowRoot: false)
        let destination = try resolvePath(rawDestination, allowRoot: false)
        var sourceIsDir: ObjCBool = false
        guard fm.fileExists(atPath: source.url.path, isDirectory: &sourceIsDir) else {
            throw AgentWorkspaceError.notFound("Source not found: \(source.relative)")
        }
        guard !sourceIsDir.boolValue else {
            throw AgentWorkspaceError.operationFailed("move_path supports files only; source is a folder: \(source.relative)")
        }
        guard source.url.path != destination.url.path else {
            return AgentWorkspaceToolResult(text: "Source and destination are the same: \(source.relative)", isError: false)
        }
        var destIsDir: ObjCBool = false
        if fm.fileExists(atPath: destination.url.path, isDirectory: &destIsDir) {
            throw AgentWorkspaceError.operationFailed("Destination already exists\(destIsDir.boolValue ? " as a folder" : ""): \(destination.relative)")
        }
        try await requireApproval(
            toolName: "move_path",
            relativePath: source.relative,
            details: "Move “\(source.relative)” to “\(destination.relative)”. The source is backed up first."
        )
        try Task.checkCancellation()
        try backupExistingFile(source.url, relative: source.relative)
        try recordCreatedFile(destination.relative)
        try fm.createDirectory(at: destination.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: source.url, to: destination.url)
        saveBackupManifest()
        return AgentWorkspaceToolResult(text: "Moved \(source.relative) to \(destination.relative).", isError: false)
    }

    private func deletePath(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let raw = try stringArgument(args, "path")
        let target = try resolvePath(raw, allowRoot: false)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir) else {
            throw AgentWorkspaceError.notFound("Path not found: \(target.relative)")
        }
        if isDir.boolValue {
            let contents = try fm.contentsOfDirectory(atPath: target.url.path)
            guard contents.isEmpty else {
                throw AgentWorkspaceError.operationFailed("Folder is not empty: \(target.relative) — delete its files first.")
            }
            try await requireApproval(
                toolName: "delete_path",
                relativePath: target.relative,
                details: "Delete empty folder “\(target.relative)”."
            )
            try Task.checkCancellation()
            try fm.removeItem(at: target.url)
            return AgentWorkspaceToolResult(text: "Deleted empty folder: \(target.relative)", isError: false)
        }
        try await requireApproval(
            toolName: "delete_path",
            relativePath: target.relative,
            details: "Delete file “\(target.relative)”. It is backed up first so Revert Last AI Edit can restore it."
        )
        try Task.checkCancellation()
        try backupExistingFile(target.url, relative: target.relative)
        try fm.removeItem(at: target.url)
        saveBackupManifest()
        return AgentWorkspaceToolResult(text: "Deleted \(target.relative) (backup saved).", isError: false)
    }
}
