import Foundation
import AppKit
import PDFKit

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
    /// Multimodal attachments (images/PDF pages read by `read_file`) that the
    /// coding agent loop sends to the model as an extra user message.
    let attachments: [AgentImage]

    init(text: String, isError: Bool, terminalFailure: AgentTerminalFailureKind? = nil, attachments: [AgentImage] = []) {
        self.text = text
        self.isError = isError
        self.terminalFailure = terminalFailure
        self.attachments = attachments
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
    /// Files whose original content is already preserved in this run's backup
    /// snapshot (a later edit to the same file must not copy the backup again).
    private var backedUpThisRun: Set<String> = []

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
                description: "Read a file inside the approved workspace folder. Text files return numbered line ranges (use offset and limit for large files); PNG/JPEG/WebP/GIF images and PDFs are returned as multimodal attachments so you can inspect screenshots, design references or specs.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace."],
                        "offset": ["type": "integer", "description": "First line number to return (1-based, optional, text files only)."],
                        "limit": ["type": "integer", "description": "Maximum number of lines to return (optional, default 200, text files only)."],
                    ],
                    "required": ["path"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "search_files",
                description: "Search file names and UTF-8 text contents inside the approved workspace folder. Skips build folders, hidden folders and binary files. Supports literal or regular-expression patterns plus include/exclude globs such as *.swift or **/*View*.swift.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Text or regular expression to search for (case-insensitive when regex is false)."],
                        "path": ["type": "string", "description": "Optional relative folder to search in (default workspace root)."],
                        "regex": ["type": "boolean", "description": "Treat query as a regular expression (optional, default false)."],
                        "include": ["type": "array", "items": ["type": "string"], "description": "Optional glob patterns the file path must match, for example [\"*.swift\"]."],
                        "exclude": ["type": "array", "items": ["type": "string"], "description": "Optional glob patterns to skip, for example [\"*Tests*\"]."],
                        "max_results": ["type": "integer", "description": "Maximum matching lines to return (optional, default 80, max 400)."],
                    ],
                    "required": ["query"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "glob_files",
                description: "Find files by path pattern inside the approved workspace folder, for example **/*.swift or Notes/**/*View.swift. Returns sorted relative paths.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "pattern": ["type": "string", "description": "Glob pattern (** matches folders, * matches within a name, ? one character)."],
                        "path": ["type": "string", "description": "Optional relative folder to search in (default workspace root)."],
                        "max_results": ["type": "integer", "description": "Maximum paths to return (optional, default 200, max 500)."],
                    ],
                    "required": ["pattern"],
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
                name: "edit_file",
                description: "Edit an existing UTF-8 text file inside the approved workspace by replacing exact text. Prefer this over write_file for existing files: old_string must match exactly once (unless replace_all is true) and new_string must differ. Requires user approval; the file is backed up first.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Relative file path inside the workspace."],
                        "old_string": ["type": "string", "description": "Exact text to find and replace (include enough surrounding lines to match once)."],
                        "new_string": ["type": "string", "description": "Replacement text; must differ from old_string."],
                        "replace_all": ["type": "boolean", "description": "Replace every occurrence instead of requiring exactly one (optional, default false)."],
                    ],
                    "required": ["path", "old_string", "new_string"],
                    "additionalProperties": false,
                ]
            ),
            AgentToolSpec(
                name: "apply_patch",
                description: "Apply a multi-file patch in one call using the \"*** Begin Patch\" format: \"*** Add File: path\", \"*** Delete File: path\", \"*** Update File: path\" with optional \"*** Move to: path\", hunk lines prefixed with a space (context), '-' (remove) or '+' (add), optional \"@@ section hint\" lines, then \"*** End Patch\". All hunks are validated before anything is written (all-or-nothing). Requires user approval; affected files are backed up first.",
                parameters: [
                    "type": "object",
                    "properties": [
                        "patch": ["type": "string", "description": "Complete patch text beginning with \"*** Begin Patch\" and ending with \"*** End Patch\"."],
                    ],
                    "required": ["patch"],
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
        Tools: list_directory, read_file, search_files, glob_files, create_folder, write_file, edit_file, apply_patch, move_path, delete_path.
        - Use these tools when you need to inspect or create supporting files/folders in the workspace, or verify existing files on disk.
        - Prefer edit_file (exact old_string → new_string) over write_file for existing files; use apply_patch for multi-file or multi-hunk changes; use write_file for new files or complete rewrites.
        - Paths are relative to the workspace root; never attempt to escape it, touch build-system internals or read credentials.
        - Every mutating tool (create_folder, write_file, edit_file, apply_patch, move_path, delete_path) requires the user's approval; if the user denies a call, respect the denial and continue with a safe alternative.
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
                return try await readFile(args)
            case "search_files":
                return try searchFiles(args)
            case "glob_files":
                return try globFiles(args)
            case "create_folder":
                return try await createFolder(args)
            case "write_file":
                return try await writeFile(args)
            case "edit_file":
                return try await editFile(args)
            case "apply_patch":
                return try await applyPatch(args)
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
        guard !backedUpThisRun.contains(relative) else { return }
        try backupRecorder.backupExistingFile(url, relative: relative)
        backedUpThisRun.insert(relative)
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

    private func readFile(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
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
        let ext = target.url.pathExtension.lowercased()
        let mediaLimits = ["png": 8_000_000, "jpg": 8_000_000, "jpeg": 8_000_000, "webp": 8_000_000, "gif": 8_000_000, "heic": 8_000_000, "pdf": 12_000_000]
        if let mediaLimit = mediaLimits[ext] {
            if let size = attributes?[.size] as? NSNumber, size.intValue > mediaLimit {
                throw AgentWorkspaceError.fileTooLarge("File is too large to read (limit \(mediaLimit / 1_000_000) MB): \(target.relative)")
            }
            let data = try Data(contentsOf: target.url)
            if ext == "pdf" {
                if let pdf = PDFDocument(url: target.url) {
                    let text = (0..<min(pdf.pageCount, 5)).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 {
                        let clipped = text.count > 20_000 ? String(text.prefix(20_000)) + "\n… truncated" : text
                        return AgentWorkspaceToolResult(text: "PDF text: \(target.relative) (\(pdf.pageCount) pages)\n\(clipped)", isError: false)
                    }
                    if let page = pdf.page(at: 0) {
                        let bounds = page.bounds(for: .mediaBox)
                        let scale: CGFloat = min(2.0, 1400.0 / max(bounds.width, 1))
                        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
                        let image = page.thumbnail(of: size, for: .mediaBox)
                        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                            let attachment = AgentImage(mimeType: "image/png", base64: png.base64EncodedString(), pixelWidth: Int(size.width), pixelHeight: Int(size.height))
                            return AgentWorkspaceToolResult(text: "PDF page 1 attached as an image: \(target.relative) (\(pdf.pageCount) pages).", isError: false, attachments: [attachment])
                        }
                    }
                }
                throw AgentWorkspaceError.operationFailed("Could not read the PDF: \(target.relative)")
            }
            let mime: String
            switch ext {
            case "png": mime = "image/png"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            default: mime = "image/jpeg"
            }
            var imageData = data
            var mimeType = mime
            if ext == "heic" || ext == "webp", let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(source, 0, nil), let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                imageData = png
                mimeType = "image/png"
            }
            let attachment = AgentImage(mimeType: mimeType, base64: imageData.base64EncodedString())
            await onOutput?("read_file attached image \(target.relative) (\(imageData.count) bytes, \(mimeType)) — sent to the model in the next message.")
            return AgentWorkspaceToolResult(text: "Image attached as a multimodal attachment: \(target.relative) (\(imageData.count) bytes, \(mimeType)). The image is visible to you in the next message.", isError: false, attachments: [attachment])
        }
        if let size = attributes?[.size] as? NSNumber, size.intValue > 2_000_000 {
            throw AgentWorkspaceError.fileTooLarge("File is too large to read (limit 2 MB): \(target.relative)")
        }
        let data = try Data(contentsOf: target.url)
        if data.contains(0) || String(data: data, encoding: .utf8) == nil {
            throw AgentWorkspaceError.binaryFile("File is not UTF-8 text: \(target.relative) (images and PDFs are supported; other binary formats are not)")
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

    static let searchSkippedDirectories: Set<String> = [".git", ".build", "build", "DerivedData", "node_modules", ".swiftpm", "xcuserdata", ".iosbuildassistant-backups", ".iosbuildassistant"]

    private func searchFiles(_ args: [String: Any]) throws -> AgentWorkspaceToolResult {
        let query = try stringArgument(args, "query")
        let rawPath = try stringArgument(args, "path", required: false)
        let useRegex = (args["regex"] as? Bool) ?? false
        let include = (args["include"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let exclude = (args["exclude"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let maxResults = min(max(10, intArgument(args, "max_results", default: 80)), 400)
        let target = try resolvePath(rawPath.isEmpty ? "." : rawPath, allowRoot: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            throw AgentWorkspaceError.notFound("Folder not found: \(target.relative)")
        }
        var regex: NSRegularExpression?
        if useRegex {
            guard let compiled = try? NSRegularExpression(pattern: query, options: [.caseInsensitive]) else {
                throw AgentWorkspaceError.invalidArguments("Invalid regular expression: \(query)")
            }
            regex = compiled
        }
        var lines: [String] = []
        var matchCount = 0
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
                if Self.searchSkippedDirectories.contains(item.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let resolvedItem = item.resolvingSymlinksInPath()
            guard isInsideRoot(resolvedItem, allowRoot: false) else { continue }
            let relative = relativePath(for: resolvedItem)
            do { try ensureNotProtected(resolvedItem, relative: relative) } catch { continue }
            if !include.isEmpty, !include.contains(where: { AgentGlobPattern.matches(pattern: $0, path: relative) || AgentGlobPattern.matches(pattern: $0, path: item.lastPathComponent) }) { continue }
            if exclude.contains(where: { AgentGlobPattern.matches(pattern: $0, path: relative) }) { continue }
            visitedFiles += 1
            if visitedFiles > 2_000 { break }
            if let size = values?.fileSize, size > 1_000_000 { continue }
            let nameMatches = regex.map { $0.firstMatch(in: item.lastPathComponent, range: NSRange(location: 0, length: item.lastPathComponent.utf16.count)) != nil } ?? item.lastPathComponent.lowercased().contains(needle)
            guard let data = try? Data(contentsOf: item), !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                if nameMatches {
                    lines.append("\(relative) (file name match)")
                    matchCount += 1
                }
                continue
            }
            if nameMatches {
                lines.append("\(relative) (file name match)")
                matchCount += 1
            }
            var fileLineMatches = 0
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let hit: Bool
                if let regex {
                    hit = regex.firstMatch(in: line, range: NSRange(location: 0, length: line.utf16.count)) != nil
                } else {
                    hit = line.lowercased().contains(needle)
                }
                if hit {
                    lines.append("\(relative):\(index + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(400))")
                    matchCount += 1
                    fileLineMatches += 1
                    if matchCount >= maxResults || fileLineMatches >= 40 { break }
                }
            }
            if matchCount >= maxResults { break }
        }
        if lines.isEmpty {
            return AgentWorkspaceToolResult(text: "No matches for \"\(query)\" in \(target.relative).", isError: false)
        }
        let footer = matchCount >= maxResults ? "\n… match limit reached (\(maxResults) of \(visitedFiles) files scanned). Narrow the query, folder or include patterns." : ""
        var output = lines.joined(separator: "\n") + footer
        if output.count > 24_000 { output = String(output.prefix(24_000)) + "\n… output truncated." }
        return AgentWorkspaceToolResult(text: output, isError: false)
    }

    private func globFiles(_ args: [String: Any]) throws -> AgentWorkspaceToolResult {
        let pattern = try stringArgument(args, "pattern")
        let rawPath = try stringArgument(args, "path", required: false)
        let maxResults = min(max(1, intArgument(args, "max_results", default: 200)), 500)
        let target = try resolvePath(rawPath.isEmpty ? "." : rawPath, allowRoot: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir), isDir.boolValue else {
            throw AgentWorkspaceError.notFound("Folder not found: \(target.relative)")
        }
        var matches: [String] = []
        guard let enumerator = fm.enumerator(at: target.url, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw AgentWorkspaceError.operationFailed("Could not list \(target.relative).")
        }
        for case let item as URL in enumerator {
            try Task.checkCancellation()
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values?.isDirectory == true {
                if Self.searchSkippedDirectories.contains(item.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let resolvedItem = item.resolvingSymlinksInPath()
            guard isInsideRoot(resolvedItem, allowRoot: false) else { continue }
            let relative = relativePath(for: resolvedItem)
            do { try ensureNotProtected(resolvedItem, relative: relative) } catch { continue }
            let rootRelative = target.relative == "." ? relative : String(relative.dropFirst(min(relative.count, target.relative.count + 1)))
            if AgentGlobPattern.matches(pattern: pattern, path: relative) || AgentGlobPattern.matches(pattern: pattern, path: rootRelative) {
                matches.append(relative)
                if matches.count >= maxResults { break }
            }
        }
        guard !matches.isEmpty else {
            return AgentWorkspaceToolResult(text: "No files match \"\(pattern)\" in \(target.relative).", isError: false)
        }
        matches.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        let footer = matches.count >= maxResults ? "\n… limit reached (\(maxResults)); narrow the pattern or folder." : ""
        return AgentWorkspaceToolResult(text: "Files matching \(pattern) (\(matches.count)):\n" + matches.joined(separator: "\n") + footer, isError: false)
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

    private func editFile(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let rawPath = try stringArgument(args, "path")
        let oldString = try stringArgument(args, "old_string")
        let newString = try stringArgument(args, "new_string", required: false)
        let replaceAll = (args["replace_all"] as? Bool) ?? false
        let target = try resolvePath(rawPath, allowRoot: false)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw AgentWorkspaceError.notFound("File not found: \(target.relative)")
        }
        let attributes = try? fm.attributesOfItem(atPath: target.url.path)
        if let size = attributes?[.size] as? NSNumber, size.intValue > 4_000_000 {
            throw AgentWorkspaceError.fileTooLarge("File is too large to edit (limit 4 MB): \(target.relative)")
        }
        let data = try Data(contentsOf: target.url)
        guard !data.contains(0), let contents = String(data: data, encoding: .utf8) else {
            throw AgentWorkspaceError.binaryFile("File is not UTF-8 text: \(target.relative)")
        }
        let edit: AgentTextEditResult
        do {
            edit = try AgentTextEdit.apply(contents: contents, oldString: oldString, newString: newString, replaceAll: replaceAll)
        } catch {
            throw AgentWorkspaceError.invalidArguments(error.localizedDescription)
        }
        let detail = "Replace \(edit.replacements) match\(edit.replacements == 1 ? "" : "es") in “\(target.relative)” (\(edit.removedLines) line\(edit.removedLines == 1 ? "" : "s") → \(edit.addedLines)). The file is backed up first."
        try await requireApproval(toolName: "edit_file", relativePath: target.relative, details: detail)
        try Task.checkCancellation()
        try backupExistingFile(target.url, relative: target.relative)
        try Data(edit.contents.utf8).write(to: target.url, options: .atomic)
        saveBackupManifest()
        return AgentWorkspaceToolResult(text: "Edited \(target.relative): \(edit.replacements) replacement\(edit.replacements == 1 ? "" : "s") (−\(edit.removedLines)/+\(edit.addedLines) lines, \(edit.contents.utf8.count) bytes).", isError: false)
    }

    private func applyPatch(_ args: [String: Any]) async throws -> AgentWorkspaceToolResult {
        let patchText = try stringArgument(args, "patch")
        guard patchText.utf8.count <= 2_000_000 else {
            throw AgentWorkspaceError.fileTooLarge("Patch is too large (limit 2 MB).")
        }
        let parsed: [AgentPatchFileResult]
        do {
            parsed = try AgentPatch.parseAndApply(patchText) { relative in
                let target = try resolvePath(relative, allowRoot: false)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: target.url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
                let data = try Data(contentsOf: target.url)
                guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                    throw AgentWorkspaceError.binaryFile("File is not UTF-8 text: \(target.relative)")
                }
                return text
            }
        } catch {
            throw AgentWorkspaceError.invalidArguments(error.localizedDescription)
        }
        // Validate every target path before asking for approval.
        var plan: [(result: AgentPatchFileResult, source: (url: URL, relative: String)?, destination: (url: URL, relative: String)?)] = []
        for result in parsed {
            var source: (url: URL, relative: String)?
            var destination: (url: URL, relative: String)?
            if result.kind != .add {
                let resolved = try resolvePath(result.path, allowRoot: false)
                source = resolved
            }
            if result.kind == .add {
                destination = try resolvePath(result.path, allowRoot: false)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: destination!.url.path, isDirectory: &isDir) {
                    throw AgentWorkspaceError.operationFailed("Add File \(result.path): the file already exists. Use Update File instead.")
                }
            }
            if let moveTo = result.destination {
                destination = try resolvePath(moveTo, allowRoot: false)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: destination!.url.path, isDirectory: &isDir) {
                    throw AgentWorkspaceError.operationFailed("Move to \(moveTo): the destination already exists.")
                }
            }
            plan.append((result, source, destination))
        }
        let summary = parsed.map(\.summary).joined(separator: "; ")
        let approvalPath = parsed.count == 1 ? parsed[0].path : "\(parsed.count) files"
        try await requireApproval(toolName: "apply_patch", relativePath: approvalPath, details: "Apply patch: \(summary). Affected files are backed up first; all hunks are validated before writing.")
        try Task.checkCancellation()
        // Back up existing files first, then write in order.
        for entry in plan {
            if let source = entry.source {
                try backupExistingFile(source.url, relative: source.relative)
            }
            if let destination = entry.destination, entry.result.kind != .add {
                try recordCreatedFile(destination.relative)
            }
            if entry.result.kind == .add, let destination = entry.destination {
                try recordCreatedFile(destination.relative)
            }
        }
        for entry in plan {
            switch entry.result.kind {
            case .add:
                guard let destination = entry.destination, let text = entry.result.newText else { continue }
                try fm.createDirectory(at: destination.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: destination.url, options: .atomic)
            case .update:
                guard let source = entry.source, let text = entry.result.newText else { continue }
                try Data(text.utf8).write(to: source.url, options: .atomic)
            case .delete:
                guard let source = entry.source else { continue }
                try fm.removeItem(at: source.url)
            case .move:
                guard let source = entry.source, let destination = entry.destination, let text = entry.result.newText else { continue }
                try fm.createDirectory(at: destination.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: destination.url, options: .atomic)
                try fm.removeItem(at: source.url)
            }
        }
        saveBackupManifest()
        return AgentWorkspaceToolResult(text: "Applied patch (\(parsed.count) file\(parsed.count == 1 ? "" : "s")): \(summary).", isError: false)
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


/// Minimal glob matcher for workspace tools: `**` matches any path segments
/// (including none), `*` matches within one segment, `?` one character.
enum AgentGlobPattern {
    static func matches(pattern: String, path: String) -> Bool {
        let normalizedPattern = pattern.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !normalizedPattern.isEmpty else { return false }
        let regex = "^" + regexFragment(for: normalizedPattern) + "$"
        guard let compiled = try? NSRegularExpression(pattern: regex) else { return false }
        let range = NSRange(location: 0, length: normalizedPath.utf16.count)
        return compiled.firstMatch(in: normalizedPath, range: range) != nil
    }

    static func regexFragment(for pattern: String) -> String {
        var result = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let char = pattern[index]
            if char == "*" {
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    var after = pattern.index(after: next)
                    if after < pattern.endIndex, pattern[after] == "/" {
                        after = pattern.index(after: after)
                        result += "(?:.*/)?"
                    } else {
                        result += ".*"
                    }
                    index = after
                    continue
                }
                result += "[^/]*"
            } else if char == "?" {
                result += "[^/]"
            } else if "\\.^$|()[]{}+".contains(char) {
                result += "\\" + String(char)
            } else {
                result += String(char)
            }
            index = pattern.index(after: index)
        }
        return result
    }
}
