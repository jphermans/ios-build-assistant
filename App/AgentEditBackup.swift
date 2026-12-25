import Foundation

/// Shared snapshot recorder used by Phase 1 workspace tools and the Phase 3
/// terminal so both kinds of file changes land in the same Revert Last AI Edit
/// backup. Existing files are copied before they are overwritten or deleted;
/// created files are recorded by relative path.
final class AgentBackupRecorder {
    let rootURL: URL
    let summary: String
    private let onOutput: (@MainActor (String) -> Void)?
    private let lock = NSLock()
    private let fm = FileManager.default
    private var backupDir: URL?
    private var changedFiles: Set<String> = []
    private var createdFiles: Set<String> = []
    private var overwrittenFiles: Set<String> = []

    init(
        rootURL: URL,
        summary: String = "AI workspace tools",
        onOutput: (@MainActor (String) -> Void)? = nil
    ) {
        self.rootURL = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        self.summary = summary
        self.onOutput = onOutput
    }

    var hasChanges: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !changedFiles.isEmpty
    }

    @discardableResult
    func ensureBackupDir() throws -> URL {
        lock.lock()
        if let backupDir {
            lock.unlock()
            return backupDir
        }
        lock.unlock()
        let dir = try ProjectBackupStore.beginBackup(projectFolder: rootURL)
        lock.lock()
        if let existing = backupDir {
            lock.unlock()
            return existing
        }
        backupDir = dir
        lock.unlock()
        return dir
    }

    func backupExistingFile(_ url: URL, relative: String) throws {
        let dir = try ensureBackupDir()
        _ = try ProjectBackupStore.backupFile(url, projectFolder: rootURL, backupDir: dir)
        lock.lock()
        overwrittenFiles.insert(relative)
        changedFiles.insert(relative)
        lock.unlock()
    }

    /// Copies a preserved original from a staging location into the backup
    /// snapshot. Used by terminal change tracking after a command has run.
    func recordBackup(from sourceURL: URL, relative: String) throws {
        guard !relative.hasPrefix("/"), !relative.contains(".."), relative != "_external" else { return }
        let dir = try ensureBackupDir()
        let dest = dir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relative)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: sourceURL, to: dest)
        lock.lock()
        overwrittenFiles.insert(relative)
        changedFiles.insert(relative)
        lock.unlock()
    }

    func recordCreatedFile(_ relative: String) throws {
        guard !relative.hasPrefix("/"), !relative.contains(".."), relative != "_external" else { return }
        _ = try ensureBackupDir()
        lock.lock()
        createdFiles.insert(relative)
        changedFiles.insert(relative)
        lock.unlock()
    }

    /// Snapshot of the current manifest without writing it (used by the
    /// checkpoint timeline to record tool steps).
    func currentManifest() -> ProjectEditBackup? {
        lock.lock()
        defer { lock.unlock() }
        guard let dir = backupDir, !changedFiles.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return ProjectEditBackup(
            id: dir.lastPathComponent,
            projectFolder: rootURL.path,
            createdAt: iso.string(from: Date()),
            changedFiles: changedFiles.sorted(),
            createdFiles: createdFiles.sorted(),
            overwrittenFiles: overwrittenFiles.sorted(),
            summary: summary
        )
    }

    func saveManifest() {
        lock.lock()
        guard let dir = backupDir else {
            lock.unlock()
            return
        }
        let changed = changedFiles
        let created = createdFiles
        let overwritten = overwrittenFiles
        lock.unlock()
        guard !changed.isEmpty else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let manifest = ProjectEditBackup(
            id: dir.lastPathComponent,
            projectFolder: rootURL.path,
            createdAt: formatter.string(from: Date()),
            changedFiles: changed.sorted(),
            createdFiles: created.sorted(),
            overwrittenFiles: overwritten.sorted(),
            summary: summary
        )
        try? ProjectBackupStore.saveManifest(manifest, in: dir)
        Task { @MainActor [onOutput] in
            onOutput?("Workspace tool backup saved: \(dir.path)")
        }
    }
}

/// Captures the files in a folder before a terminal command runs and compares
/// the folder afterwards. Original copies live in a temporary staging folder
/// and are moved into AgentBackupRecorder only for files that actually changed
/// or disappeared, so unchanged commands never create empty backups.
final class AgentTerminalWorkspaceSnapshot {
    struct Outcome {
        let changedFiles: [String]
        let createdFiles: [String]
        let overwrittenFiles: [String]
        var hasChanges: Bool { !changedFiles.isEmpty }
    }

    private static let excludedDirectories: Set<String> = [
        ".git", ".build", "build", "DerivedData", "node_modules", ".swiftpm",
        "xcuserdata", ".iosbuildassistant-backups", ".iosbuildassistant",
        "Carthage", ".xcodeproj", "Pods"
    ]
    private static let excludedFiles: Set<String> = [".DS_Store"]
    private static let maxFiles = 8_000
    private static let maxTotalBytes: Int64 = 160_000_000

    let rootURL: URL
    private let stagingURL: URL
    private var originals: [String: URL] = [:]
    private let lock = NSLock()
    private var finished = false

    private init(rootURL: URL, stagingURL: URL, originals: [String: URL]) {
        self.rootURL = rootURL
        self.stagingURL = stagingURL
        self.originals = originals
    }

    static func capture(rootURL: URL) -> AgentTerminalWorkspaceSnapshot? {
        let canonical = AgentTerminalSettings.canonicalFolder(rootURL)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("iosba-term-snap-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            var originals: [String: URL] = [:]
            var totalBytes: Int64 = 0
            try copyFiles(from: canonical, to: staging, relativePrefix: "", originals: &originals, totalBytes: &totalBytes)
            return AgentTerminalWorkspaceSnapshot(rootURL: canonical, stagingURL: staging, originals: originals)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            return nil
        }
    }

    private static func isExcludedDirectory(_ name: String) -> Bool {
        excludedDirectories.contains(name) || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace")
    }

    private static func copyFiles(
        from folder: URL,
        to stagingRoot: URL,
        relativePrefix: String,
        originals: inout [String: URL],
        totalBytes: inout Int64
    ) throws {
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey], options: [])
        for entry in entries {
            let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true { continue }
            let name = entry.lastPathComponent
            let relative = relativePrefix.isEmpty ? name : relativePrefix + "/" + name
            if values.isDirectory == true {
                if isExcludedDirectory(name) { continue }
                try copyFiles(from: entry, to: stagingRoot, relativePrefix: relative, originals: &originals, totalBytes: &totalBytes)
            } else {
                if excludedFiles.contains(name) { continue }
                let size = Int64(values.fileSize ?? 0)
                totalBytes += size
                guard originals.count < maxFiles, totalBytes <= maxTotalBytes else {
                    throw TerminalSnapshotError.tooLarge
                }
                let dest = stagingRoot.appendingPathComponent(relative)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: entry, to: dest)
                originals[relative] = dest
            }
        }
    }

    private static func currentFiles(rootURL: URL) -> [String: URL]? {
        var result: [String: URL] = [:]
        func walk(_ folder: URL, prefix: String) {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) else { return }
            for entry in entries {
                guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { continue }
                if values.isSymbolicLink == true { continue }
                let name = entry.lastPathComponent
                let relative = prefix.isEmpty ? name : prefix + "/" + name
                if values.isDirectory == true {
                    if isExcludedDirectory(name) { continue }
                    walk(entry, prefix: relative)
                } else {
                    if excludedFiles.contains(name) { continue }
                    result[relative] = entry
                    if result.count > maxFiles { return }
                }
            }
        }
        walk(rootURL, prefix: "")
        return result
    }

    /// Compare the folder with the captured state, record backups for changed
    /// and deleted originals plus created paths, and remove the staging folder.
    func finish(recorder: AgentBackupRecorder?) -> Outcome? {
        lock.lock()
        if finished {
            lock.unlock()
            return nil
        }
        finished = true
        lock.unlock()
        defer { try? FileManager.default.removeItem(at: stagingURL) }
        guard let current = Self.currentFiles(rootURL: rootURL) else { return nil }
        let fm = FileManager.default
        var created: [String] = []
        var overwritten: [String] = []
        var changed: [String] = []
        for (relative, original) in originals {
            if let now = current[relative] {
                if !fm.contentsEqual(atPath: original.path, andPath: now.path) {
                    try? recorder?.recordBackup(from: original, relative: relative)
                    overwritten.append(relative)
                    changed.append(relative)
                }
            } else {
                try? recorder?.recordBackup(from: original, relative: relative)
                overwritten.append(relative)
                changed.append(relative)
            }
        }
        for relative in current.keys where originals[relative] == nil {
            try? recorder?.recordCreatedFile(relative)
            created.append(relative)
            changed.append(relative)
        }
        guard !changed.isEmpty else { return Outcome(changedFiles: [], createdFiles: [], overwrittenFiles: []) }
        recorder?.saveManifest()
        return Outcome(changedFiles: changed.sorted(), createdFiles: created.sorted(), overwrittenFiles: overwritten.sorted())
    }

    /// Discard the staging folder without recording changes (e.g. capture
    /// failed or command was never run).
    func discard() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        try? FileManager.default.removeItem(at: stagingURL)
    }
}

private enum TerminalSnapshotError: Error {
    case tooLarge
}
