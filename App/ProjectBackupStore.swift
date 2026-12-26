import Foundation

enum ProjectBackupError: LocalizedError {
    case noBackup
    var errorDescription: String? {
        switch self {
        case .noBackup: return "There is no AI edit backup to revert for this project."
        }
    }
}

extension Notification.Name {
    static let aiEditApplied = Notification.Name("io.jphsystems.IOSBuildAssistant.aiEditApplied")
}

struct ProjectEditBackup: Codable, Equatable, Identifiable {
    let id: String
    let projectFolder: String
    let createdAt: String
    let changedFiles: [String]
    let createdFiles: [String]
    let overwrittenFiles: [String]
    let summary: String
}

struct ProjectBackupRevertResult {
    let backup: ProjectEditBackup
    let restoredFiles: [String]
    let removedFiles: [String]
    let backupFolder: URL
}

/// App-managed snapshots of AI edits, stored outside the project so they survive
/// XcodeGen runs and are easy to revert with one click:
/// `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`.
enum ProjectBackupStore {
    static let folderName = "Backups"
    /// Keep only a small rolling history of AI edit backups per project so they
    /// never accumulate without bound.
    static let maxBackupsPerProject = 5

    static var defaultRootURL: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_BACKUPS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// Stable short hash for a project folder path (FNV-1a 64-bit, hex).
    static func projectHash(for folder: URL) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in folder.standardizedFileURL.path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    static func projectRoot(for folder: URL, root: URL) -> URL {
        root.appendingPathComponent(projectHash(for: folder), isDirectory: true)
    }

    static func beginBackup(projectFolder: URL, root: URL = defaultRootURL, now: Date = Date()) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let stamp = formatter.string(from: now)
        let dir = projectRoot(for: projectFolder, root: root).appendingPathComponent(stamp, isDirectory: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("files", isDirectory: true), withIntermediateDirectories: true)
        return dir
    }

    /// Copies an existing file into the backup snapshot. Returns the path
    /// relative to the project folder (stored in the manifest).
    @discardableResult
    static func backupFile(_ fileURL: URL, projectFolder: URL, backupDir: URL) throws -> String {
        let fm = FileManager.default
        let folderPath = projectFolder.standardizedFileURL.path + "/"
        let standardized = fileURL.standardizedFileURL
        let rel: String
        if standardized.path.hasPrefix(folderPath) {
            rel = String(standardized.path.dropFirst(folderPath.count))
        } else {
            rel = "_external/" + standardized.lastPathComponent
        }
        let dest = backupDir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(rel)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: standardized, to: dest)
        return rel
    }

    static func saveManifest(_ manifest: ProjectEditBackup, in backupDir: URL) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: backupDir.appendingPathComponent("manifest.json"), options: .atomic)
        let folder = URL(fileURLWithPath: manifest.projectFolder, isDirectory: true)
        prune(forProjectFolder: folder, root: backupDir.deletingLastPathComponent().deletingLastPathComponent(), keeping: maxBackupsPerProject)
    }

    static func loadManifest(in backupDir: URL) -> ProjectEditBackup? {
        guard let data = try? Data(contentsOf: backupDir.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(ProjectEditBackup.self, from: data)
    }

    /// All un-reverted backups for a project, newest first.
    static func backups(forProjectFolder folder: URL, root: URL = defaultRootURL) -> [(manifest: ProjectEditBackup, dir: URL)] {
        let fm = FileManager.default
        let projectRoot = projectRoot(for: folder, root: root)
        let entries = (try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { dir -> (ProjectEditBackup, URL)? in
            guard fm.fileExists(atPath: dir.path + "/manifest.json"),
                  !fm.fileExists(atPath: dir.appendingPathComponent(".reverted").path),
                  let manifest = loadManifest(in: dir) else { return nil }
            return (manifest, dir)
        }
        .sorted { $0.0.createdAt > $1.0.createdAt }
    }

    static func latestBackup(forProjectFolder folder: URL, root: URL = defaultRootURL) -> (manifest: ProjectEditBackup, dir: URL)? {
        backups(forProjectFolder: folder, root: root).first
    }

    /// Restores the latest backup: overwritten files are copied back, files
    /// created by that edit are removed, and the backup is marked reverted.
    @discardableResult
    static func revertLatest(projectFolder folder: URL, root: URL = defaultRootURL) throws -> ProjectBackupRevertResult {
        let normalizedFolder = folder.standardizedFileURL
        guard let latest = latestBackup(forProjectFolder: normalizedFolder, root: root) else {
            throw ProjectBackupError.noBackup
        }
        return try revertBackup(manifest: latest.manifest, dir: latest.dir, projectFolder: normalizedFolder)
    }

    /// Reverts one specific backup manifest (used by Revert Last AI Edit and
    /// the checkpoint timeline restore).
    @discardableResult
    static func revertBackup(manifest: ProjectEditBackup, dir backupDir: URL, projectFolder folder: URL) throws -> ProjectBackupRevertResult {
        let fm = FileManager.default
        let normalizedFolder = folder.standardizedFileURL
        var restored: [String] = []
        var removed: [String] = []

        func targetURL(_ relative: String) -> URL? {
            guard !relative.hasPrefix("/"), !relative.contains(".."), relative != "_external" else { return nil }
            if relative.hasPrefix("_external/") { return nil }
            return normalizedFolder.appendingPathComponent(relative)
        }

        for relative in manifest.overwrittenFiles {
            guard let target = targetURL(relative) else { continue }
            let source = backupDir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relative)
            guard fm.fileExists(atPath: source.path) else { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.copyItem(at: source, to: target)
            restored.append(relative)
        }
        for relative in manifest.createdFiles {
            guard let target = targetURL(relative) else { continue }
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
                removed.append(relative)
            }
        }
        try Data("reverted".utf8).write(to: backupDir.appendingPathComponent(".reverted"), options: .atomic)
        return ProjectBackupRevertResult(backup: manifest, restoredFiles: restored, removedFiles: removed, backupFolder: backupDir)
    }

    /// Finds a backup by manifest id for a project (including reverted ones so
    /// timeline preview can still read original copies).
    static func backup(forID id: String, projectFolder folder: URL, root: URL = defaultRootURL) -> (manifest: ProjectEditBackup, dir: URL)? {
        let dir = projectRoot(for: folder, root: root).appendingPathComponent(id, isDirectory: true)
        guard let manifest = loadManifest(in: dir) else { return nil }
        return (manifest, dir)
    }

    /// All backups including reverted ones, newest first.
    static func allBackups(forProjectFolder folder: URL, root: URL = defaultRootURL) -> [(manifest: ProjectEditBackup, dir: URL)] {
        let fm = FileManager.default
        let projectRoot = projectRoot(for: folder, root: root)
        let entries = (try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { dir -> (ProjectEditBackup, URL)? in
            guard let manifest = loadManifest(in: dir) else { return nil }
            return (manifest, dir)
        }
        .sorted { $0.0.createdAt > $1.0.createdAt }
    }

    // MARK: - Retention and deletion

    /// Prunes one project's backups to the newest `keeping` snapshots (reverted
    /// ones included) and removes the project folder when empty.
    @discardableResult
    static func prune(forProjectFolder folder: URL, root: URL = defaultRootURL, keeping: Int = maxBackupsPerProject) -> Int {
        let projectRootURL = projectRoot(for: folder, root: root)
        let removed = pruneProjectRoot(projectRootURL, keeping: keeping)
        removeProjectRootIfEmpty(projectRootURL)
        return removed
    }

    private static func pruneProjectRoot(_ projectRoot: URL, keeping: Int) -> Int {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return 0 }
        let limit = max(0, keeping)
        var snapshots: [(dir: URL, createdAt: String)] = []
        var removed = 0
        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if let manifest = loadManifest(in: entry) {
                snapshots.append((entry, manifest.createdAt))
            } else if let attrs = try? fm.attributesOfItem(atPath: entry.path),
                      let mod = attrs[.modificationDate] as? Date,
                      Date().timeIntervalSince(mod) > 3600 {
                // Failed/abandoned backup without a manifest — remove after an hour.
                try? fm.removeItem(at: entry)
                removed += 1
            }
        }
        snapshots.sort { $0.createdAt > $1.createdAt }
        for item in snapshots.dropFirst(limit) {
            try? fm.removeItem(at: item.dir)
            removed += 1
        }
        return removed
    }

    private static func removeProjectRootIfEmpty(_ projectRoot: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: projectRoot.path), entries.isEmpty else { return }
        try? fm.removeItem(at: projectRoot)
    }

    /// Prunes every project's backups on startup (including existing projects).
    /// When `activeProjectFolders` is supplied, backup folders for projects no
    /// longer in the library are removed entirely.
    @discardableResult
    static func pruneAll(root: URL = defaultRootURL, activeProjectFolders: Set<URL>? = nil, keeping: Int = maxBackupsPerProject) -> (removedProjects: Int, removedSnapshots: Int) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return (0, 0) }
        let activeHashes: Set<String>? = activeProjectFolders.map { folders in
            Set(folders.map { projectHash(for: $0) })
        }
        var removedProjects = 0
        var removedSnapshots = 0
        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if let activeHashes, !activeHashes.contains(entry.lastPathComponent) {
                if (try? fm.removeItem(at: entry)) != nil { removedProjects += 1 }
                continue
            }
            removedSnapshots += pruneProjectRoot(entry, keeping: keeping)
            removeProjectRootIfEmpty(entry)
        }
        return (removedProjects, removedSnapshots)
    }

    /// Deletes all AI edit backups for a project (used when the project itself
    /// is deleted).
    @discardableResult
    static func deleteAllBackups(forProjectFolder folder: URL, root: URL = defaultRootURL) -> Bool {
        let fm = FileManager.default
        let projectRootURL = projectRoot(for: folder, root: root)
        guard fm.fileExists(atPath: projectRootURL.path) else { return false }
        do {
            try fm.removeItem(at: projectRootURL)
            return true
        } catch { return false }
    }
}
