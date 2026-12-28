import Foundation
import CryptoKit

enum ProjectFileStoreError: LocalizedError {
    case missingFolder(String)
    case emptyProject(String)
    case unsafePath(String)
    case writeFailed(String)
    case materializeFailed(String)
    case missingProject(String)
    case importFailed(String)
    case duplicateFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingFolder(let path): return "The project folder does not exist: \(path)"
        case .emptyProject(let path): return "No project files were found in \(path)."
        case .unsafePath(let path): return "Refusing to use an unsafe project file path: \(path)"
        case .writeFailed(let detail): return "Could not save the project in the database: \(detail)"
        case .materializeFailed(let detail): return "Could not load the project from the database: \(detail)"
        case .missingProject(let id): return "No project with id \(id) exists in the database."
        case .importFailed(let detail): return "Could not import the project: \(detail)"
        case .duplicateFailed(let detail): return "Could not duplicate the project: \(detail)"
        }
    }
}

struct StoredProject: Identifiable, Equatable {
    let id: String
    let name: String
    let bundleID: String
    let version: String
    let folderPath: String
    let createdAt: Date
    let updatedAt: Date
    let fileCount: Int
    let totalBytes: Int
    let appCategories: [String]
    let frameworkPluginID: String?
    let selectedDevicePluginIDs: [String]
    let iphoneDuo: Bool

    var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true) }
    var updatedLabel: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: updatedAt)
    }
    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
    }
}

struct MaterializedProject {
    let project: StoredProject
    let folder: URL
    let xcodeProject: URL?
    let filesWritten: Int
    let messages: [String]
}

struct ProjectSyncResult {
    let project: StoredProject
    let inserted: Int
    let updated: Int
    let deleted: Int
    let unchanged: Int
}

struct ProjectDeletionResult: Equatable {
    let databaseRemoved: Bool
    let folderRemoved: Bool
    let folderPath: String
    let errorMessage: String?
}

/// Canonical SQLite storage for project files and app icons.
/// All project files are stored as BLOBs in `project_files`; projects are listed
/// in `projects`. Loading a project reads the files from SQLite and materializes
/// the working folder only because xcodebuild/XcodeGen require real files on
/// disk. Save/update/delete operate on the database.
enum ProjectFileStore {
    static let maxFileBytes = 32 * 1024 * 1024

    private static let skippedDirectories: Set<String> = [
        "build", ".build", ".build-release", "DerivedData", "Pods", ".git", "xcuserdata",
        ".iosbuildassistant-backups", ".swiftpm", "out", "dist", "node_modules", ".hermes"
    ]
    private static let skippedFileNames: Set<String> = [".DS_Store"]
    private static let textExtensions: Set<String> = [
        "swift", "yml", "yaml", "json", "plist", "strings", "stringsdict", "md", "txt", "gitignore",
        "entitlements", "xcconfig", "pbxproj", "xcscheme", "xcworkspacedata", "storyboard", "xib",
        "xml", "csv", "html", "css", "js", "ts", "sh", "py", "m", "h", "c", "cpp", "metal",
        "iosproject", "resolved", "lock", "modulemap", "swiftinterface", "svg"
    ]

    // MARK: - Listing

    static func projects() -> [StoredProject] {
        SettingsDatabase.allProjects().map { record in
            StoredProject(
                id: record.id, name: record.name, bundleID: record.bundleID, version: record.version,
                folderPath: record.folderPath,
                createdAt: Date(timeIntervalSince1970: record.createdAt),
                updatedAt: Date(timeIntervalSince1970: record.updatedAt),
                fileCount: SettingsDatabase.projectFileCount(projectID: record.id),
                totalBytes: SettingsDatabase.projectFileTotalBytes(projectID: record.id),
                appCategories: record.appCategories,
                frameworkPluginID: record.frameworkPluginID.isEmpty ? nil : record.frameworkPluginID,
                selectedDevicePluginIDs: record.selectedDevicePluginIDs,
                iphoneDuo: record.iphoneDuo
            )
        }
    }

    static func project(id: String) -> StoredProject? {
        guard let record = SettingsDatabase.project(id: id) else { return nil }
        return StoredProject(
            id: record.id, name: record.name, bundleID: record.bundleID, version: record.version,
            folderPath: record.folderPath,
            createdAt: Date(timeIntervalSince1970: record.createdAt),
            updatedAt: Date(timeIntervalSince1970: record.updatedAt),
            fileCount: SettingsDatabase.projectFileCount(projectID: record.id),
            totalBytes: SettingsDatabase.projectFileTotalBytes(projectID: record.id),
            appCategories: record.appCategories,
            frameworkPluginID: record.frameworkPluginID.isEmpty ? nil : record.frameworkPluginID,
            selectedDevicePluginIDs: record.selectedDevicePluginIDs,
            iphoneDuo: record.iphoneDuo
        )
    }

    static func project(folderPath: String) -> StoredProject? {
        guard let record = SettingsDatabase.project(folderPath: folderPath) else { return nil }
        return project(id: record.id)
    }

    static func project(folder: URL) -> StoredProject? {
        project(folderPath: folder.standardizedFileURL.path)
    }

    // MARK: - Save / update / delete

    /// Saves the project folder into SQLite: inserts new files, updates changed
    /// files (by SHA-256), and deletes rows for files no longer on disk. Creates
    /// the project row when needed.
    @discardableResult
    static func saveProject(folder: URL, name: String? = nil, bundleID: String? = nil, version: String? = nil, appCategories: [String]? = nil, frameworkPluginID: String? = nil, selectedDevicePluginIDs: [String]? = nil, iphoneDuo: Bool? = nil) throws -> ProjectSyncResult {
        let fm = FileManager.default
        let folderURL = folder.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folderURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ProjectFileStoreError.missingFolder(folderURL.path)
        }
        let scanned = try scanProjectFiles(folder: folderURL)
        guard !scanned.isEmpty else { throw ProjectFileStoreError.emptyProject(folderURL.path) }

        let existing = SettingsDatabase.project(folderPath: folderURL.path)
        let projectID = existing?.id ?? UUID().uuidString.lowercased()
        let meta = projectMetadata(folder: folderURL, explicitName: name, explicitBundleID: bundleID, explicitVersion: version)
        let categories = appCategories ?? existing?.appCategories ?? []
        let detectedFramework = FrameworkSupport.detectFramework(in: folderURL, appName: meta.name)
        let existingFramework = existing?.frameworkPluginID.isEmpty == false ? existing?.frameworkPluginID : nil
        let frameworkID = frameworkPluginID ?? existingFramework ?? detectedFramework
        let existingDevices = existing?.selectedDevicePluginIDs.isEmpty == false ? existing?.selectedDevicePluginIDs : nil
        let deviceIDs = FrameworkSupport.normalizedDevicePluginIDs(
            selectedDevicePluginIDs ?? existingDevices ?? FrameworkSupport.detectedDevicePlugins(in: folderURL, frameworkID: frameworkID),
            frameworkID: frameworkID
        )
        let duoFlag = iphoneDuo ?? existing?.iphoneDuo ?? FrameworkSupport.detectedIPhoneDuo(in: folderURL, frameworkID: frameworkID)
        guard SettingsDatabase.upsertProject(id: projectID, name: meta.name, bundleID: meta.bundleID, version: meta.version, folderPath: folderURL.path, appCategories: categories, frameworkPluginID: frameworkID ?? "", selectedDevicePluginIDs: deviceIDs, iphoneDuo: duoFlag) else {
            throw ProjectFileStoreError.writeFailed("could not upsert project row")
        }

        let existingFiles = SettingsDatabase.projectFiles(projectID: projectID)
        let existingByPath = Dictionary(uniqueKeysWithValues: existingFiles.map { ($0.path, $0) })
        var inserted = 0, updated = 0, deleted = 0, unchanged = 0
        let scannedPaths = Set(scanned.map(\.path))
        for file in scanned {
            if let old = existingByPath[file.path] {
                if old.sha256 == file.sha256 {
                    unchanged += 1
                    continue
                }
                updated += 1
            } else {
                inserted += 1
            }
            guard SettingsDatabase.upsertProjectFile(projectID: projectID, path: file.path, data: file.data, isBinary: file.isBinary, sha256: file.sha256) else {
                throw ProjectFileStoreError.writeFailed("could not write \(file.path)")
            }
        }
        for old in existingFiles where !scannedPaths.contains(old.path) {
            if SettingsDatabase.deleteProjectFile(projectID: projectID, path: old.path) { deleted += 1 }
        }
        // Touch updated_at even when only metadata changed.
        _ = SettingsDatabase.upsertProject(id: projectID, name: meta.name, bundleID: meta.bundleID, version: meta.version, folderPath: folderURL.path, appCategories: categories, frameworkPluginID: frameworkID ?? "", selectedDevicePluginIDs: deviceIDs, iphoneDuo: duoFlag)
        guard let saved = project(id: projectID) else { throw ProjectFileStoreError.writeFailed("project row missing after save") }
        return ProjectSyncResult(project: saved, inserted: inserted, updated: updated, deleted: deleted, unchanged: unchanged)
    }

    /// Updates an existing database project from its working folder. Returns nil
    /// when the folder is not stored in the database yet.
    @discardableResult
    static func syncProject(folder: URL) throws -> ProjectSyncResult? {
        let folderURL = folder.standardizedFileURL
        guard SettingsDatabase.project(folderPath: folderURL.path) != nil else { return nil }
        return try saveProject(folder: folderURL)
    }

    @discardableResult
    static func updateFile(projectID: String, path: String, data: Data) -> Bool {
        guard isSafeRelativePath(path), SettingsDatabase.project(id: projectID) != nil else { return false }
        let binary = isBinaryData(data, path: path)
        let sha = sha256Hex(data)
        guard SettingsDatabase.upsertProjectFile(projectID: projectID, path: path, data: data, isBinary: binary, sha256: sha) else { return false }
        if let record = SettingsDatabase.project(id: projectID) {
            _ = SettingsDatabase.upsertProject(id: record.id, name: record.name, bundleID: record.bundleID, version: record.version, folderPath: record.folderPath)
        }
        return true
    }

    @discardableResult
    static func deleteFile(projectID: String, path: String) -> Bool {
        guard isSafeRelativePath(path), SettingsDatabase.project(id: projectID) != nil else { return false }
        guard SettingsDatabase.deleteProjectFile(projectID: projectID, path: path) else { return false }
        if let record = SettingsDatabase.project(id: projectID) {
            _ = SettingsDatabase.upsertProject(id: record.id, name: record.name, bundleID: record.bundleID, version: record.version, folderPath: record.folderPath)
        }
        return true
    }

    @discardableResult
    static func deleteProject(id: String) -> Bool {
        let folderPath = SettingsDatabase.project(id: id)?.folderPath
        let removed = SettingsDatabase.deleteProject(id: id)
        if removed, let folderPath { cleanupBackupsForDeletedProject(folderPath: folderPath) }
        return removed
    }

    /// Removes all app-managed backups, checkpoints and local backup folders for
    /// a deleted project so no orphaned backup data is kept.
    static func cleanupBackupsForDeletedProject(folderPath: String) {
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        ProjectBackupStore.deleteAllBackups(forProjectFolder: folder)
        AgentCheckpointStore.clear(projectFolder: folder)
        let local = folder.appendingPathComponent(".iosbuildassistant-backups", isDirectory: true)
        if FileManager.default.fileExists(atPath: local.path) {
            try? FileManager.default.removeItem(at: local)
        }
        // A deleted project folder must not stay in the trusted folders list.
        AgentTerminalSettings.pruneMissingTrustedFolders()
    }

    /// Deletes a project from the database and optionally removes its working
    /// folder on disk. Folder deletion runs first; if it fails the database row
    /// is kept so the user can retry. Unsafe locations (home, Desktop,
    /// Documents, Downloads, system folders, or folders containing another
    /// stored project) are never deleted.
    @discardableResult
    static func deleteProject(id: String, deletingFolder: Bool) -> ProjectDeletionResult {
        guard let record = SettingsDatabase.project(id: id) else {
            return ProjectDeletionResult(databaseRemoved: false, folderRemoved: false, folderPath: "", errorMessage: "No project with id \(id) exists in the database.")
        }
        let folderPath = record.folderPath
        guard deletingFolder else {
            let removed = SettingsDatabase.deleteProject(id: id)
            if removed { cleanupBackupsForDeletedProject(folderPath: folderPath) }
            return ProjectDeletionResult(databaseRemoved: removed, folderRemoved: false, folderPath: folderPath, errorMessage: removed ? nil : "Could not remove \(record.name) from the database.")
        }
        let fm = FileManager.default
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: folder.path, isDirectory: &isDirectory)
        var folderRemoved = false
        if exists {
            guard isDirectory.boolValue else {
                let removed = SettingsDatabase.deleteProject(id: id)
                if removed { cleanupBackupsForDeletedProject(folderPath: folderPath) }
                return ProjectDeletionResult(databaseRemoved: removed, folderRemoved: false, folderPath: folderPath, errorMessage: removed ? "Removed from the database; the working path was not a folder and was left untouched." : "Could not remove \(record.name) from the database.")
            }
            if let safety = folderDeletionSafetyIssue(folder: folder, projectID: id) {
                let removed = SettingsDatabase.deleteProject(id: id)
                if removed { cleanupBackupsForDeletedProject(folderPath: folderPath) }
                return ProjectDeletionResult(
                    databaseRemoved: removed,
                    folderRemoved: false,
                    folderPath: folderPath,
                    errorMessage: removed
                        ? "Removed from the database, but the folder was kept for safety: \(safety)."
                        : "Could not remove \(record.name) from the database."
                )
            }
            do {
                try fm.removeItem(at: folder)
                folderRemoved = true
            } catch {
                return ProjectDeletionResult(
                    databaseRemoved: false,
                    folderRemoved: false,
                    folderPath: folderPath,
                    errorMessage: "Could not delete folder \(folder.path): \(error.localizedDescription). The project was not removed from the database so you can try again."
                )
            }
        }
        let removed = SettingsDatabase.deleteProject(id: id)
        if removed { cleanupBackupsForDeletedProject(folderPath: folderPath) }
        return ProjectDeletionResult(
            databaseRemoved: removed,
            folderRemoved: folderRemoved,
            folderPath: folderPath,
            errorMessage: removed ? nil : "The folder was deleted, but the project row could not be removed from the database."
        )
    }

    private static func folderDeletionSafetyIssue(folder: URL, projectID: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
        let standard = folder.standardizedFileURL
        let resolved = standard.resolvingSymlinksInPath()
        let protected: [URL] = [
            URL(fileURLWithPath: "/", isDirectory: true),
            home,
            home.appendingPathComponent("Desktop", isDirectory: true),
            home.appendingPathComponent("Documents", isDirectory: true),
            home.appendingPathComponent("Downloads", isDirectory: true),
            home.appendingPathComponent("Library", isDirectory: true),
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System", isDirectory: true),
            URL(fileURLWithPath: "/Library", isDirectory: true),
            URL(fileURLWithPath: "/Users", isDirectory: true),
            URL(fileURLWithPath: "/private", isDirectory: true),
            URL(fileURLWithPath: "/tmp", isDirectory: true),
            URL(fileURLWithPath: "/var", isDirectory: true),
        ]
        for item in protected {
            let protectedPath = item.standardizedFileURL.path
            if standard.path == protectedPath || resolved.path == protectedPath {
                return "\(protectedPath) is a protected location"
            }
        }
        if standard.pathComponents.count < 3 {
            return "the path is too close to the filesystem root"
        }
        if home.path.hasPrefix(standard.path + "/") || home.path == standard.path {
            return "the folder contains your home directory"
        }
        let targetPath = standard.path
        let others = SettingsDatabase.allProjects().filter { $0.id != projectID }
        for other in others {
            let otherPath = URL(fileURLWithPath: other.folderPath).standardizedFileURL.path
            if otherPath == targetPath {
                return "another project in the database uses this folder"
            }
            if otherPath.hasPrefix(targetPath + "/") {
                return "another project in the database is inside this folder"
            }
        }
        return nil
    }

    @discardableResult
    static func deleteProject(folder: URL) -> Bool {
        guard let record = SettingsDatabase.project(folderPath: folder.standardizedFileURL.path) else { return false }
        return deleteProject(id: record.id)
    }

    static func fileData(projectID: String, path: String) -> Data? {
        SettingsDatabase.projectFile(projectID: projectID, path: path)?.data
    }

    static func fileText(projectID: String, path: String) -> String? {
        guard let data = fileData(projectID: projectID, path: path) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func filePaths(projectID: String) -> [String] {
        SettingsDatabase.projectFiles(projectID: projectID).map(\.path)
    }

    // MARK: - Import from disk (explicit)

    /// Imports a project folder, `.xcodeproj`, `.xcworkspace` or `.iosproject`
    /// into SQLite. After import the project is loaded from the database.
    @discardableResult
    static func importProject(from url: URL, log: @escaping (String) -> Void = { _ in }) throws -> ProjectSyncResult {
        let file = url.standardizedFileURL
        let ext = file.pathExtension.lowercased()
        let folder: URL
        if ext == "xcodeproj" || ext == "xcworkspace" {
            folder = file.deletingLastPathComponent()
        } else if ext == "iosproject" {
            // Import an .iosproject draft: use the destination recorded in the draft.
            struct DraftProbe: Decodable {
                var name: String
                var destinationPath: String?
            }
            let draft: DraftProbe
            do {
                draft = try JSONDecoder().decode(DraftProbe.self, from: try Data(contentsOf: file))
            } catch {
                throw ProjectFileStoreError.importFailed("could not read \(file.lastPathComponent): \(error.localizedDescription)")
            }
            let parent = file.deletingLastPathComponent()
            if Self.findXcodeProject(in: parent) != nil {
                folder = parent
            } else {
                let destination = (draft.destinationPath?.isEmpty == false ? URL(fileURLWithPath: draft.destinationPath!, isDirectory: true) : parent).standardizedFileURL
                let named = destination.appendingPathComponent(draft.name, isDirectory: true)
                folder = FileManager.default.fileExists(atPath: named.path) ? named : parent
            }
        } else {
            folder = file
        }
        return try saveProject(folder: folder)
    }

    // MARK: - Materialize from SQLite (loading a project)

    /// Loads a project from SQLite and materializes its files into its working
    /// folder so XcodeGen/xcodebuild can run. Existing managed files not in the
    /// database are removed; generated build artifacts are not touched.
    @discardableResult
    static func materialize(projectID: String, into destination: URL? = nil, log: (String) -> Void = { _ in }) throws -> MaterializedProject {
        guard let record = SettingsDatabase.project(id: projectID) else {
            throw ProjectFileStoreError.missingProject(projectID)
        }
        let folder = (destination ?? URL(fileURLWithPath: record.folderPath, isDirectory: true)).standardizedFileURL
        guard !record.folderPath.isEmpty || destination != nil else {
            throw ProjectFileStoreError.materializeFailed("the project has no saved folder path")
        }
        let files = SettingsDatabase.projectFiles(projectID: projectID)
        guard !files.isEmpty else { throw ProjectFileStoreError.materializeFailed("the project has no files in the database") }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw ProjectFileStoreError.materializeFailed(error.localizedDescription)
        }

        // Remove files that were deleted from the database so the loaded project
        // reflects the database, not leftovers on disk.
        let dbPaths = Set(files.map(\.path))
        removeManagedFilesNotInDatabase(folder: folder, keeping: dbPaths)

        var written = 0
        for file in files {
            guard isSafeRelativePath(file.path) else { throw ProjectFileStoreError.unsafePath(file.path) }
            let target = folder.appendingPathComponent(file.path)
            let parent = target.deletingLastPathComponent()
            do {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                try file.data.write(to: target, options: .atomic)
                written += 1
            } catch {
                throw ProjectFileStoreError.materializeFailed("could not write \(file.path): \(error.localizedDescription)")
            }
        }

        let xcodeProject = findXcodeProject(in: folder)
        if xcodeProject != nil {
            log("Loaded \(record.name) from settings.sqlite3 (\(files.count) files) into \(folder.path).\n")
        } else {
            log("Loaded \(files.count) files from settings.sqlite3 into \(folder.path); no .xcodeproj was found.\n")
        }
        guard let project = project(id: projectID) else { throw ProjectFileStoreError.missingProject(projectID) }
        return MaterializedProject(project: project, folder: folder, xcodeProject: xcodeProject, filesWritten: written, messages: ["Loaded \(record.name) from the project database (\(files.count) files, \(written) written)."])
    }

    // MARK: - Scanning helpers

    struct ScannedFile {
        let path: String
        let data: Data
        let isBinary: Bool
        let sha256: String
    }

    static func scanProjectFiles(folder: URL) throws -> [ScannedFile] {
        let fm = FileManager.default
        let root = folder.standardizedFileURL
        var result: [ScannedFile] = []
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey], options: []) else {
            return []
        }
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if values?.isDirectory == true {
                let name = url.lastPathComponent
                if skippedDirectories.contains(name) || name.hasPrefix(".") || url.pathExtension.lowercased() == "xcuserdata" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let name = url.lastPathComponent
            if skippedFileNames.contains(name) { continue }
            if name.hasSuffix(".xcuserstate") { continue }
            if let size = values?.fileSize, size > maxFileBytes { continue }
            let standardized = url.standardizedFileURL
            let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let relative = String(standardized.path.dropFirst(rootPrefix.count))
            guard isSafeRelativePath(relative) else { continue }
            guard let data = try? Data(contentsOf: standardized) else { continue }
            result.append(ScannedFile(path: relative, data: data, isBinary: isBinaryData(data, path: relative), sha256: sha256Hex(data)))
        }
        return result.sorted { $0.path.localizedCaseInsensitiveCompare($1.path) == .orderedAscending }
    }

    private static func removeManagedFilesNotInDatabase(folder: URL, keeping dbPaths: Set<String>) {
        let fm = FileManager.default
        let root = folder.standardizedFileURL
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey], options: []) else { return }
        var toDelete: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                if skippedDirectories.contains(url.lastPathComponent) || url.lastPathComponent.hasPrefix(".") || url.pathExtension.lowercased() == "xcuserdata" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(root.path.hasSuffix("/") ? root.path.count : root.path.count + 1))
            if !dbPaths.contains(relative) { toDelete.append(url) }
        }
        for url in toDelete { try? fm.removeItem(at: url) }
    }

    static func projectMetadata(folder: URL, explicitName: String? = nil, explicitBundleID: String? = nil, explicitVersion: String? = nil) -> (name: String, bundleID: String, version: String) {
        let folderName = folder.lastPathComponent
        var name = explicitName ?? ""
        var bundleID = explicitBundleID ?? ""
        var version = explicitVersion ?? ""
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        if name.isEmpty { name = firstMatch(in: yml, pattern: #"(?m)^name:\s*"?([^"\n]+?)"?\s*$"#) ?? "" }
        if bundleID.isEmpty { bundleID = firstMatch(in: yml, pattern: #"(?m)PRODUCT_BUNDLE_IDENTIFIER:\s*"?([^"\n]+?)"?\s*$"#) ?? "" }
        if version.isEmpty { version = firstMatch(in: yml, pattern: #"(?m)MARKETING_VERSION:\s*"?([^"\n]+?)"?\s*$"#) ?? "" }
        if name.isEmpty {
            struct DraftMetadata: Decodable {
                var name: String
                var organization: String?
                var version: String?
            }
            if let drafts = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), let draftURL = drafts.first(where: { $0.pathExtension.lowercased() == "iosproject" }), let data = try? Data(contentsOf: draftURL), let draft = try? JSONDecoder().decode(DraftMetadata.self, from: data) {
                name = draft.name
                if bundleID.isEmpty { bundleID = "\((draft.organization ?? "")).\(draft.name)" }
                if version.isEmpty, let v = draft.version { version = v }
            }
        }
        if name.isEmpty { name = folderName.components(separatedBy: CharacterSet.alphanumerics.inverted).joined() }
        return (name, bundleID, version)
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)), match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func findXcodeProject(in folder: URL) -> URL? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        if let xcodeproj = entries.first(where: { $0.pathExtension.lowercased() == "xcodeproj" }) { return xcodeproj }
        return entries.first(where: { $0.pathExtension.lowercased() == "xcworkspace" })
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    static func isBinaryData(_ data: Data, path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        if textExtensions.contains(ext) {
            // Extension says text, but NUL bytes indicate binary content.
            return data.prefix(4096).contains(0)
        }
        return true
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
