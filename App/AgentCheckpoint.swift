import Foundation

/// One restorable point in a project's AI history: recorded after a prompt is
/// applied and after each mutating agent tool step. The checkpoint references
/// the existing app-managed file backup (no duplicate copies of project files)
/// plus the prompt/response transcript and the `.iosproject` snapshot.
struct AgentCheckpoint: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case prompt
        case tool

        var displayName: String {
            switch self {
            case .prompt: return "Prompt"
            case .tool: return "Tool step"
            }
        }

        var icon: String {
            switch self {
            case .prompt: return "text.bubble.fill"
            case .tool: return "wrench.and.screwdriver.fill"
            }
        }
    }

    var id: UUID = UUID()
    var projectFolder: String
    var createdAt: Date = Date()
    var kind: Kind
    var title: String
    var prompt: String
    var response: String
    var profileName: String
    var backupID: String?
    var backupCreatedAt: String?
    var changedFiles: [String] = []
    var createdFiles: [String] = []
    var overwrittenFiles: [String] = []
    var projectFileName: String?
    var projectFileContents: String?
    var transcript: String = ""

    var totalChangedFileCount: Int {
        max(changedFiles.count, createdFiles.count + overwrittenFiles.count)
    }
}

struct AgentCheckpointRestoreResult {
    let checkpoint: AgentCheckpoint
    let revertedBackups: [String]
    let restoredFiles: [String]
    let removedFiles: [String]
    let restoredProjectFile: String?
}

enum AgentCheckpointStore {
    static let storageKey = "agent.checkpoints.v1"
    static let maxCount = 100

    static func load() -> [AgentCheckpoint] {
        guard let data = SettingsDatabase.data(forKey: storageKey) else { return [] }
        let decoder = JSONDecoder()
        return (try? decoder.decode([AgentCheckpoint].self, from: data)) ?? []
    }

    static func save(_ checkpoints: [AgentCheckpoint]) {
        let trimmed = Array(checkpoints.suffix(maxCount))
        if let data = try? JSONEncoder().encode(trimmed) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        DispatchQueue.main.async { NotificationCenter.default.post(name: .agentCheckpointAdded, object: nil) }
    }

    static func list(projectFolder: URL) -> [AgentCheckpoint] {
        let path = projectFolder.standardizedFileURL.path
        return load().filter { $0.projectFolder == path }.sorted { $0.createdAt > $1.createdAt }
    }

    static func checkpoint(id: UUID) -> AgentCheckpoint? {
        load().first { $0.id == id }
    }

    static func delete(id: UUID) {
        var items = load()
        items.removeAll { $0.id == id }
        save(items)
    }

    static func clear(projectFolder: URL) {
        let path = projectFolder.standardizedFileURL.path
        save(load().filter { $0.projectFolder != path })
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        DispatchQueue.main.async { NotificationCenter.default.post(name: .agentCheckpointAdded, object: nil) }
    }

    static let maxPerProject = 20

    /// Caps checkpoints per project (newest kept) and drops checkpoints for
    /// projects that no longer exist when `activeProjectFolders` is supplied.
    @discardableResult
    static func prune(activeProjectFolders: Set<URL>? = nil, keeping: Int = maxPerProject) -> Int {
        let items = load()
        let activePaths = activeProjectFolders.map { Set($0.map { $0.standardizedFileURL.path }) }
        var kept: [AgentCheckpoint] = []
        var dropped = 0
        let grouped = Dictionary(grouping: items, by: \.projectFolder)
        for (folder, group) in grouped {
            if let activePaths, !activePaths.contains(folder) {
                dropped += group.count
                continue
            }
            let sorted = group.sorted { $0.createdAt > $1.createdAt }
            kept.append(contentsOf: sorted.prefix(max(0, keeping)))
            dropped += max(0, sorted.count - max(0, keeping))
        }
        if dropped > 0 {
            save(kept.sorted { $0.createdAt < $1.createdAt })
        }
        return dropped
    }

    private static func projectFileSnapshot(folder: URL) -> (name: String, contents: String)? {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        guard let file = entries.first(where: { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return (file.lastPathComponent, text)
    }

    @discardableResult
    static func recordPrompt(
        projectFolder: URL,
        manifest: ProjectEditBackup?,
        title: String,
        prompt: String,
        response: String = "",
        profileName: String = "",
        transcript: String = ""
    ) -> AgentCheckpoint {
        let folder = projectFolder.standardizedFileURL
        let snapshot = projectFileSnapshot(folder: folder)
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedResponse = response.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle: String = {
            if !fallbackTitle.isEmpty { return fallbackTitle }
            if !trimmedPrompt.isEmpty { return String(trimmedPrompt.prefix(80)) }
            return "AI edit"
        }()
        let checkpoint = AgentCheckpoint(
            projectFolder: folder.path,
            kind: .prompt,
            title: resolvedTitle,
            prompt: trimmedPrompt,
            response: trimmedResponse,
            profileName: profileName,
            backupID: manifest?.id,
            backupCreatedAt: manifest?.createdAt,
            changedFiles: manifest?.changedFiles ?? [],
            createdFiles: manifest?.createdFiles ?? [],
            overwrittenFiles: manifest?.overwrittenFiles ?? [],
            projectFileName: snapshot?.name,
            projectFileContents: snapshot?.contents,
            transcript: transcript.isEmpty ? [trimmedPrompt, trimmedResponse].filter { !$0.isEmpty }.joined(separator: "\n\n") : transcript
        )
        var items = load()
        items.append(checkpoint)
        save(items)
        return checkpoint
    }

    /// Refreshes the latest prompt checkpoint's `.iosproject` snapshot after
    /// the project file is written (the adapt flow updates it after apply).
    static func updateLatestProjectFileSnapshot(projectFolder: URL) {
        let folder = projectFolder.standardizedFileURL.path
        guard let snapshot = projectFileSnapshot(folder: URL(fileURLWithPath: folder)) else { return }
        var items = load()
        guard let index = items.lastIndex(where: { $0.projectFolder == folder && $0.kind == .prompt }) else { return }
        items[index].projectFileName = snapshot.name
        items[index].projectFileContents = snapshot.contents
        save(items)
    }

    @discardableResult
    static func recordTool(
        projectFolder: URL,
        toolName: String,
        summary: String,
        manifest: ProjectEditBackup?,
        output: String = ""
    ) -> AgentCheckpoint {
        let folder = projectFolder.standardizedFileURL
        let snapshot = projectFileSnapshot(folder: folder)
        let checkpoint = AgentCheckpoint(
            projectFolder: folder.path,
            kind: .tool,
            title: "Tool · \(toolName)",
            prompt: summary,
            response: output,
            profileName: "",
            backupID: manifest?.id,
            backupCreatedAt: manifest?.createdAt,
            changedFiles: manifest?.changedFiles ?? [],
            createdFiles: manifest?.createdFiles ?? [],
            overwrittenFiles: manifest?.overwrittenFiles ?? [],
            projectFileName: snapshot?.name,
            projectFileContents: snapshot?.contents,
            transcript: "Tool: \(toolName)\nArguments: \(summary)\n\n\(output)"
        )
        var items = load()
        items.append(checkpoint)
        save(items)
        return checkpoint
    }

    /// Restores the project to the state represented by a checkpoint: every
    /// AI backup newer than the checkpoint is reverted (newest first), the
    /// `.iosproject` snapshot is written back, and the Xcode project is
    /// regenerated. The checkpoint's own changes stay in place.
    @discardableResult
    static func restore(id: UUID, projectFolder: URL, root: URL = ProjectBackupStore.defaultRootURL, log: (String) -> Void = { _ in }) throws -> AgentCheckpointRestoreResult {
        guard let checkpoint = checkpoint(id: id) else {
            throw ProjectBackupError.noBackup
        }
        let folder = projectFolder.standardizedFileURL
        let cutoffString = checkpoint.backupCreatedAt ?? Self.isoString(checkpoint.createdAt)
        let cutoffDate = Self.parseISO(cutoffString) ?? checkpoint.createdAt
        let backups = ProjectBackupStore.backups(forProjectFolder: folder, root: root)
        var reverted: [String] = []
        var restored: [String] = []
        var removed: [String] = []
        let newer = backups.filter { item in
            guard item.manifest.id != checkpoint.backupID else { return false }
            let date = Self.parseISO(item.manifest.createdAt) ?? .distantPast
            return date > cutoffDate
        }.sorted { $0.manifest.createdAt > $1.manifest.createdAt }
        for item in newer {
            let result = try ProjectBackupStore.revertBackup(manifest: item.manifest, dir: item.dir, projectFolder: folder)
            reverted.append(item.manifest.id)
            restored.append(contentsOf: result.restoredFiles)
            removed.append(contentsOf: result.removedFiles)
            log("Restored before checkpoint: reverted backup \(item.manifest.id) (\(result.restoredFiles.count) restored, \(result.removedFiles.count) removed).")
        }
        var restoredProject: String?
        if let name = checkpoint.projectFileName, let contents = checkpoint.projectFileContents {
            let url = folder.appendingPathComponent(name)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            restoredProject = name
            log("Restored project file: \(name).")
        }
        if !reverted.isEmpty, FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.yml").path) {
            _ = try ProjectCreator.regenerateXcodeProject(in: folder, log: log)
        }
        NotificationCenter.default.post(name: .agentCheckpointRestored, object: checkpoint)
        return AgentCheckpointRestoreResult(checkpoint: checkpoint, revertedBackups: reverted, restoredFiles: Array(Set(restored)).sorted(), removedFiles: Array(Set(removed)).sorted(), restoredProjectFile: restoredProject)
    }

    /// Preview the file changes recorded in a checkpoint (backup original →
    /// current file state). Used by the timeline's Preview Diff button.
    static func previewDiffs(for checkpoint: AgentCheckpoint, projectFolder: URL, root: URL = ProjectBackupStore.defaultRootURL) -> [CodeDiffFile] {
        guard let backupID = checkpoint.backupID else { return [] }
        let root = ProjectBackupStore.projectRoot(for: projectFolder, root: root)
        let backupDir = root.appendingPathComponent(backupID, isDirectory: true)
        let fm = FileManager.default
        var diffs: [CodeDiffFile] = []
        for relative in checkpoint.changedFiles.prefix(60) {
            guard !relative.hasPrefix("_external/"), !relative.hasPrefix("/"), !relative.contains("..") else { continue }
            let currentURL = projectFolder.appendingPathComponent(relative)
            let backupURL = backupDir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relative)
            let currentText = (try? String(contentsOf: currentURL, encoding: .utf8)) ?? ""
            let oldText = (try? String(contentsOf: backupURL, encoding: .utf8)) ?? ""
            let isNew = !fm.fileExists(atPath: backupURL.path)
            if let diff = CodeDiffEngine.diff(path: relative, oldText: oldText, newText: currentText, isNewFile: isNew) {
                diffs.append(diff)
            }
        }
        return diffs
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func parseISO(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        return plain.date(from: value)
    }
}

extension Notification.Name {
    static let agentCheckpointAdded = Notification.Name("io.jphsystems.IOSBuildAssistant.agentCheckpointAdded")
    static let agentCheckpointRestored = Notification.Name("io.jphsystems.IOSBuildAssistant.agentCheckpointRestored")
}
