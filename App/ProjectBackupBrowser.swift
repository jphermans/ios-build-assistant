import Foundation

/// One AI-edit snapshot found under Application Support/Backups, used by the
/// snapshot browser in Settings → Backup & Sync.
struct BackupSnapshot: Identifiable, Equatable {
    let id: String
    let manifest: ProjectEditBackup
    let dir: URL
    let reverted: Bool

    var projectName: String {
        let url = URL(fileURLWithPath: manifest.projectFolder)
        return url.lastPathComponent.isEmpty ? manifest.projectFolder : url.lastPathComponent
    }

    var fileCount: Int { manifest.overwrittenFiles.count + manifest.createdFiles.count }

    var label: String {
        let files = fileCount == 1 ? "1 file" : "\(fileCount) files"
        return "\(projectName) · \(manifest.createdAt) · \(files)\(reverted ? " · reverted" : "")"
    }
}

/// Read/restore/delete individual AI-edit snapshots from ProjectBackupStore.
enum ProjectBackupBrowser {
    static func snapshots(root: URL = ProjectBackupStore.defaultRootURL, includeReverted: Bool = true) -> [BackupSnapshot] {
        let fm = FileManager.default
        let projectDirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var result: [BackupSnapshot] = []
        for projectDir in projectDirs {
            guard (try? projectDir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let entries = (try? fm.contentsOfDirectory(at: projectDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            for dir in entries {
                guard let manifest = ProjectBackupStore.loadManifest(in: dir) else { continue }
                let reverted = fm.fileExists(atPath: dir.appendingPathComponent(".reverted").path)
                if reverted && !includeReverted { continue }
                result.append(BackupSnapshot(id: manifest.id, manifest: manifest, dir: dir, reverted: reverted))
            }
        }
        return result.sorted { $0.manifest.createdAt > $1.manifest.createdAt }
    }

    /// Restores the files of one snapshot without marking it reverted, so the
    /// snapshot stays in the list (restore the newer snapshot again to undo).
    @discardableResult
    static func restore(_ snapshot: BackupSnapshot) throws -> ProjectBackupRevertResult {
        let fm = FileManager.default
        let folder = URL(fileURLWithPath: snapshot.manifest.projectFolder).standardizedFileURL
        var restored: [String] = []
        var removed: [String] = []
        for relative in snapshot.manifest.overwrittenFiles {
            guard !relative.hasPrefix("/"), !relative.contains(".."), !relative.hasPrefix("_external/") else { continue }
            let source = snapshot.dir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relative)
            let target = folder.appendingPathComponent(relative)
            guard fm.fileExists(atPath: source.path) else { continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.copyItem(at: source, to: target)
            restored.append(relative)
        }
        for relative in snapshot.manifest.createdFiles {
            guard !relative.hasPrefix("/"), !relative.contains(".."), !relative.hasPrefix("_external/") else { continue }
            let target = folder.appendingPathComponent(relative)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
                removed.append(relative)
            }
        }
        try Data("restored".utf8).write(to: snapshot.dir.appendingPathComponent(".reverted"), options: .atomic)
        return ProjectBackupRevertResult(backup: snapshot.manifest, restoredFiles: restored, removedFiles: removed, backupFolder: snapshot.dir)
    }

    static func delete(_ snapshot: BackupSnapshot) throws {
        try FileManager.default.removeItem(at: snapshot.dir)
    }
}
