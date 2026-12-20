import Foundation

/// A loaded existing app that can be adapted in place — add screens, stores,
/// models or components, or replace its app icon — without recreating it.
struct AdaptableProject {
    let originURL: URL
    let folder: URL
    let xcodeProject: URL?
    let sourceRoot: URL
    let name: String
    let organization: String
    let minimum: String
    let version: String
    let devices: ProjectDeviceSupport
    let bundleID: String
    let swiftFiles: [AgentFile]
    let iconURL: URL?
    /// The project's `.iosproject` file. Existing files are overwritten after a
    /// successful adaptation; when none exists one is created beside the app.
    let projectFileURL: URL

    var projectRootDisplayPath: String { folder.path }
    var sourceRootDisplayPath: String { sourceRoot.path }

    var adaptContext: ProjectAdaptContext {
        ProjectAdaptContext(
            appName: name,
            bundleID: bundleID,
            minimum: minimum,
            devices: devices.rawValue,
            files: swiftFiles,
            projectFolder: folder
        )
    }

    var currentIconData: Data? {
        guard let iconURL else { return nil }
        return try? Data(contentsOf: iconURL)
    }
}

struct AdaptApplyResult {
    let changedFiles: [String]
    let backupFolder: URL?
    let iconReplaced: Bool
    let xcodegenRan: Bool
    let version: String
    let previousVersion: String
    let versionBump: ProjectVersionBump?

    var summary: String {
        var parts: [String] = []
        if !changedFiles.isEmpty { parts.append("\(changedFiles.count) source file\(changedFiles.count == 1 ? "" : "s")") }
        if iconReplaced { parts.append("new app icon") }
        return parts.isEmpty ? "No changes" : parts.joined(separator: " and ")
    }
}

/// Loads an existing project and applies validated, AI-generated Swift changes
/// in place. Every overwritten file is backed up first; a failed XcodeGen run
/// rolls the changes back.
struct ProjectAdapter {
    let project: AdaptableProject
    var log: (String) -> Void = { _ in }

    static func load(from url: URL, log: @escaping (String) -> Void = { _ in }) throws -> AdaptableProject {
        let file = url.standardizedFileURL
        let ext = file.pathExtension.lowercased()
        let folder: URL
        var xcodeProject: URL?
        if ext == "xcodeproj" || ext == "xcworkspace" {
            folder = file.deletingLastPathComponent()
            if ext == "xcodeproj" { xcodeProject = file }
        } else if ext == ProjectDraft.fileExtension {
            let opened = try ProjectFileLoader(log: log).open(file)
            folder = opened.folder
            xcodeProject = opened.project
        } else {
            throw BuildError("Choose an .iosproject project file, an .xcodeproj or an .xcworkspace to adapt.")
        }

        let fm = FileManager.default
        let projectYML = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let projectName = firstMatch(in: projectYML, pattern: #"(?m)^name:\s*"?([^"\n]+?)"?\s*$"#)
            ?? xcodeProject?.deletingPathExtension().lastPathComponent
            ?? folder.lastPathComponent
        let name = sanitizedAppName(projectName)

        let sourceRoot = findSourceRoot(in: folder, appName: name)
        guard let sourceRoot else {
            throw BuildError("No Swift source folder was found in \(folder.path). Adapt supports projects created with iOS Build Assistant or folders containing App/ContentView.swift.")
        }

        let bundleID = firstMatch(in: projectYML, pattern: #"(?m)PRODUCT_BUNDLE_IDENTIFIER:\s*"?([A-Za-z0-9._-]+)"?"#)
            ?? "com.example.\(name)"
        let organization: String
        if let dot = bundleID.lastIndex(of: ".") {
            organization = String(bundleID[..<dot])
        } else {
            organization = "com.example"
        }
        let minimum = firstMatch(in: projectYML, pattern: #"(?is)deploymentTarget:\s*\n\s*iOS:\s*"?([0-9]+(?:\.[0-9]+){1,2})"#) ?? "18.0"
        let ymlVersion = firstMatch(in: projectYML, pattern: #"(?m)MARKETING_VERSION:\s*"?([0-9]+(?:\.[0-9]+){1,2})"#)
        let xcodeProjectURL = xcodeProject ?? ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" })
        let pbxText = xcodeProjectURL.flatMap { try? String(contentsOf: $0.appendingPathComponent("project.pbxproj"), encoding: .utf8) } ?? ""
        let pbxVersions = ProjectVersionResolver.marketingVersions(inPbxproj: pbxText)
        let version = ProjectVersionResolver.newest(([ymlVersion] + pbxVersions).compactMap { $0 }) ?? ymlVersion ?? "0.1.0"
        let family = firstMatch(in: projectYML, pattern: #"(?m)TARGETED_DEVICE_FAMILY:\s*"?([12,\s]+)"#)?.replacingOccurrences(of: " ", with: "") ?? "1,2"
        let devices: ProjectDeviceSupport
        switch family {
        case "1": devices = .phone
        case "2": devices = .pad
        default: devices = .universal
        }

        let files = readSwiftFiles(in: sourceRoot, log: log)
        guard !files.isEmpty else {
            throw BuildError("No Swift source files were found in \(sourceRoot.path) to adapt.")
        }
        let iconURL = findIcon(in: sourceRoot)
        let projectFileURL = resolveProjectFileURL(originURL: file, folder: folder, appName: name)

        return AdaptableProject(
            originURL: file,
            folder: folder,
            xcodeProject: xcodeProject,
            sourceRoot: sourceRoot,
            name: name,
            organization: organization,
            minimum: minimum,
            version: version,
            devices: devices,
            bundleID: bundleID,
            swiftFiles: files,
            iconURL: iconURL,
            projectFileURL: projectFileURL
        )
    }

    /// One-time migration for projects edited before automatic task version
    /// bumps existed: if the project is still at the initial 0.1.0 version but
    /// has recorded adaptations, replay the recorded tasks (minor for small
    /// edits, major for complex ones) and write the resulting version back.
    static func migrateLegacyTaskVersions(for project: AdaptableProject, adaptations: [ProjectDraft.AdaptationSnapshot], log: (String) -> Void = { _ in }) throws -> String? {
        guard project.version == NewProjectRequest.defaultVersion,
              !adaptations.isEmpty else { return nil }
        let migrated = ProjectVersionResolver.versionApplyingRecordedTasks(from: project.version, adaptations: adaptations)
        guard migrated != project.version else { return nil }
        let ymlURL = project.folder.appendingPathComponent("project.yml")
        let xcodeURL = project.xcodeProject ?? ((try? FileManager.default.contentsOfDirectory(at: project.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" })
        let pbxURL = xcodeURL?.appendingPathComponent("project.pbxproj")
        if FileManager.default.fileExists(atPath: ymlURL.path) {
            try ProjectCreator.syncMarketingVersion(in: project.folder, version: migrated, log: log)
            _ = try ProjectCreator.regenerateXcodeProject(in: project.folder, log: log)
        } else if let pbxURL, FileManager.default.fileExists(atPath: pbxURL.path) {
            _ = try ProjectCreator.setMarketingVersion(in: project.folder, xcodeProject: xcodeURL, version: migrated, log: log)
        } else {
            return nil
        }
        log("Task version migration: \(project.version) → \(migrated) based on \(adaptations.count) recorded edit task\(adaptations.count == 1 ? "" : "s").\n")
        return migrated
    }

    struct EditSizeClassification: Equatable {
        let isSmall: Bool
        let reason: String
    }

    /// Classifies an Edit with AI request as a small or major version bump.
    /// This is metadata only — the prompt always goes to the user's chosen
    /// provider and model; there is no routing.
    static func editRoutingClassification(prompt: String, for project: AdaptableProject) -> EditSizeClassification {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let complexKeywords = [
            "new screen", "new view", "new page", "new feature", "add a screen", "add a view", "add a page",
            "navigation", "navigator", "database", "swiftdata", "core data", "coredata", "persistence",
            "architect", "refactor", "rewrite", "restructure", "multi-file", "multiple screens", "multi screen",
            "full app", "leaderboard", "authentication", "login", "networking", "backend", "viewmodel",
            "state management", "add a tab", "tab bar", "onboarding", "api integration"
        ]
        if let hit = complexKeywords.first(where: { lower.contains($0) }) {
            return EditSizeClassification(isSmall: false, reason: "request mentions '\(hit)' — major edit")
        }
        if trimmed.count <= 180 {
            return EditSizeClassification(isSmall: true, reason: "short localized request (\(trimmed.count) characters)")
        }
        if project.swiftFiles.count <= 2 && trimmed.count <= 260 {
            return EditSizeClassification(isSmall: true, reason: "targets at most two Swift files")
        }
        return EditSizeClassification(isSmall: false, reason: "long or broad request (\(trimmed.count) characters)")
    }

    /// Validates and writes the returned Swift files (complete files, not diffs)
    /// and optionally replaces AppIcon-1024.png. Existing files are snapshotted
    /// in Application Support/Backups/<project-hash>/<timestamp>/ first so the
    /// whole edit can be reverted with one click.
    func apply(files: [AgentFile], appIconPNG: Data? = nil, versionBump: ProjectVersionBump? = nil, permissions: [AppPermission] = []) throws -> AdaptApplyResult {
        let fm = FileManager.default
        let validated = files.isEmpty ? [] : try ProjectCreator.validateEditFiles(files, appName: project.name, sourceRoot: project.sourceRoot)
        let usableIcon = appIconPNG.flatMap { AppIconGenerator.isUsableIconPNG($0) ? $0 : nil }
        if appIconPNG != nil && usableIcon == nil {
            throw BuildError("The replacement icon is not a usable 1024×1024 opaque PNG; no changes were applied.")
        }
        let projectYMLURL = project.folder.appendingPathComponent("project.yml")
        let currentProjectYML = (try? String(contentsOf: projectYMLURL, encoding: .utf8)) ?? ""
        let permissionChange = !permissions.isEmpty && fm.fileExists(atPath: projectYMLURL.path)
            && AppPermission.addingProjectYMLSettings(currentProjectYML, appName: project.name, permissions: permissions) != currentProjectYML
        guard !validated.isEmpty || usableIcon != nil || permissionChange else {
            throw BuildError("There is nothing to apply. Describe a change, select missing permissions, or generate and accept a new app icon first.")
        }

        let rootPath = project.sourceRoot.standardizedFileURL.path + "/"
        var targets: [(file: AgentFile, url: URL)] = []
        for file in validated {
            let target = project.sourceRoot.appendingPathComponent(file.path).standardizedFileURL
            guard target.path.hasPrefix(rootPath) else {
                throw BuildError("Refusing to write outside the app source folder: \(file.path).")
            }
            targets.append((file, target))
        }

        let folderPrefix = project.folder.standardizedFileURL.path + "/"
        func relativePath(_ url: URL) -> String {
            let standardized = url.standardizedFileURL
            if standardized.path.hasPrefix(folderPrefix) { return String(standardized.path.dropFirst(folderPrefix.count)) }
            return "_external/" + standardized.lastPathComponent
        }

        let backupDir = try ProjectBackupStore.beginBackup(projectFolder: project.folder)
        var backups: [URL: URL] = [:]
        var created: [URL] = []
        var overwrittenRel: [String] = []
        var createdRel: [String] = []
        var changed: [String] = []
        var iconReplaced = false
        var xcodegenRan = false
        var appliedVersion = project.version

        func recordExisting(_ url: URL) throws {
            guard fm.fileExists(atPath: url.path) else { return }
            if backups[url] != nil { return }
            let rel = try ProjectBackupStore.backupFile(url, projectFolder: project.folder, backupDir: backupDir)
            backups[url] = backupDir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(rel)
            overwrittenRel.append(relativePath(url))
        }

        do {
            for item in targets {
                try recordExisting(item.url)
                let existed = fm.fileExists(atPath: item.url.path)
                try fm.createDirectory(at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try item.file.contents.write(to: item.url, atomically: true, encoding: .utf8)
                if !existed {
                    created.append(item.url)
                    createdRel.append(relativePath(item.url))
                }
                changed.append(item.file.path)
                log("Updated \(item.file.path) (\(item.file.contents.split(separator: "\n", omittingEmptySubsequences: false).count) lines)")
            }
            let sourcePermissions = AppPermission.requiredPermissions(inSource: validated.map(\.contents).joined(separator: "\n"))
            let effectivePermissions = AppPermission.allCases.filter { permissions.contains($0) || sourcePermissions.contains($0) }
            if !effectivePermissions.isEmpty {
                let ymlURL = project.folder.appendingPathComponent("project.yml")
                if fm.fileExists(atPath: ymlURL.path), let currentYML = try? String(contentsOf: ymlURL, encoding: .utf8) {
                    let updatedYML = AppPermission.addingProjectYMLSettings(currentYML, appName: project.name, permissions: effectivePermissions)
                    if updatedYML != currentYML {
                        try recordExisting(ymlURL)
                        try updatedYML.write(to: ymlURL, atomically: true, encoding: .utf8)
                        changed.append("project.yml (Info.plist permissions: \(effectivePermissions.map(\.displayName).joined(separator: ", ")))")
                        log("Permissions added to Info.plist in project.yml: \(effectivePermissions.map(\.displayName).joined(separator: ", "))\n")
                    }
                }
            }
            if let usableIcon {
                let iconURL = project.iconURL ?? project.sourceRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
                try recordExisting(iconURL)
                let existed = fm.fileExists(atPath: iconURL.path)
                let iconSet = iconURL.deletingLastPathComponent()
                try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
                try usableIcon.write(to: iconURL, options: .atomic)
                if !existed {
                    created.append(iconURL)
                    createdRel.append(relativePath(iconURL))
                }
                let contentsURL = iconSet.appendingPathComponent("Contents.json")
                if !fm.fileExists(atPath: contentsURL.path) {
                    try AppIconGenerator.appIconSetContentsJSON().write(to: contentsURL, atomically: true, encoding: .utf8)
                }
                iconReplaced = true
                changed.append("AppIcon-1024.png")
                log("Replaced the app icon: AppIcon-1024.png (1024×1024 opaque PNG, iOS 26 rules).")
            } else {
                // Standard fallback: when no custom icon is applied and the project
                // has no usable AppIcon-1024.png, write the bundled standard icon.
                let iconURL = project.iconURL ?? project.sourceRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
                let existing = (try? Data(contentsOf: iconURL))
                let usableExisting = existing.map { AppIconGenerator.isUsableIconPNG($0) } ?? false
                if !usableExisting, let fallback = AppIconGenerator.defaultAppIconPNG(), AppIconGenerator.isUsableIconPNG(fallback) {
                    try recordExisting(iconURL)
                    let existed = fm.fileExists(atPath: iconURL.path)
                    let iconSet = iconURL.deletingLastPathComponent()
                    try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
                    try fallback.write(to: iconURL, options: .atomic)
                    if !existed {
                        created.append(iconURL)
                        createdRel.append(relativePath(iconURL))
                    }
                    let contentsURL = iconSet.appendingPathComponent("Contents.json")
                    if !fm.fileExists(atPath: contentsURL.path) {
                        try AppIconGenerator.appIconSetContentsJSON().write(to: contentsURL, atomically: true, encoding: .utf8)
                    }
                    iconReplaced = true
                    changed.append("AppIcon-1024.png (standard)")
                    log("App icon: no usable app icon found — wrote the bundled standard app icon (DefaultAppIcon.png).")
                }
            }

            // Repair older generated projects whose project.yml cleared or lost
            // ASSETCATALOG_COMPILER_APPICON_NAME, so the icon actually ships.
            let ymlURL = project.folder.appendingPathComponent("project.yml")
            if fm.fileExists(atPath: ymlURL.path) {
                if let ymlText = try? String(contentsOf: ymlURL, encoding: .utf8),
                   ProjectCreator.appIconSettingNeedsRepair(ymlText) {
                    try recordExisting(ymlURL)
                    if try ProjectCreator.enableAppIconSetting(in: project.folder, log: log) {
                        changed.append("project.yml")
                    }
                }
                // Keep the project's current marketing version when XcodeGen
                // regenerates the project (for example 0.1.1, not stale 0.1.0).
                if versionBump == nil {
                    try recordExisting(ymlURL)
                    if try ProjectCreator.syncMarketingVersion(in: project.folder, version: project.version, log: log) {
                        changed.append("project.yml (version \(project.version))")
                    }
                }
            }

            // Automatic task-sized version bump: major for complex tasks,
            // minor for localized/icon tasks. Written before XcodeGen so the
            // regenerated Xcode project and saved .iosproject keep the new version.
            if let versionBump {
                let candidate = ProjectVersionResolver.bump(project.version, by: versionBump)
                if candidate != project.version {
                    let ymlURL = project.folder.appendingPathComponent("project.yml")
                    if fm.fileExists(atPath: ymlURL.path) {
                        try recordExisting(ymlURL)
                    } else if let pbxURL = (project.xcodeProject ?? ((try? fm.contentsOfDirectory(at: project.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" }))?.appendingPathComponent("project.pbxproj"), fm.fileExists(atPath: pbxURL.path) {
                        try recordExisting(pbxURL)
                    }
                    if try ProjectCreator.setMarketingVersion(in: project.folder, xcodeProject: project.xcodeProject, version: candidate, log: log) {
                        appliedVersion = candidate
                        changed.append("version \(project.version) → \(candidate) (\(versionBump.label) task)")
                        log("Task version bump: \(project.version) → \(candidate) (\(versionBump.label) task).\n")
                    }
                }
            }

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZZZZZ"
            let manifest = ProjectEditBackup(
                id: backupDir.lastPathComponent,
                projectFolder: project.folder.standardizedFileURL.path,
                createdAt: formatter.string(from: Date()),
                changedFiles: changed,
                createdFiles: createdRel,
                overwrittenFiles: overwrittenRel,
                summary: changed.isEmpty ? "No changes" : changed.joined(separator: ", ")
            )
            try ProjectBackupStore.saveManifest(manifest, in: backupDir)
            xcodegenRan = try ProjectCreator.regenerateXcodeProject(in: project.folder, log: log)
        } catch {
            rollback(backups: backups, created: created)
            try? fm.removeItem(at: backupDir)
            log("Rolled back all file changes because applying them failed.")
            throw error
        }

        for url in backups.keys {
            if let backup = backups[url] { log("Backup: \(backup.path)") }
        }
        log("Revert backup: \(backupDir.path)")
        return AdaptApplyResult(changedFiles: changed, backupFolder: backupDir, iconReplaced: iconReplaced, xcodegenRan: xcodegenRan, version: appliedVersion, previousVersion: project.version, versionBump: versionBump)
    }

    /// Restores the latest AI edit for an existing project from the app-managed
    /// backup store and refreshes its Xcode project.
    @discardableResult
    static func revertLastEdit(forProjectFolder folder: URL, log: (String) -> Void = { _ in }) throws -> ProjectBackupRevertResult {
        let result = try ProjectBackupStore.revertLatest(projectFolder: folder)
        log("Reverted last AI edit: restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s") and removed \(result.removedFiles.count) new file\(result.removedFiles.count == 1 ? "" : "s").")
        _ = try ProjectCreator.regenerateXcodeProject(in: folder, log: log)
        return result
    }

    private func rollback(backups: [URL: URL], created: [URL]) {
        let fm = FileManager.default
        for (original, backup) in backups {
            try? fm.removeItem(at: original)
            try? fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: backup, to: original)
        }
        for url in created where backups[url] == nil {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - Loading helpers

    private static let skippedDirectories: Set<String> = ["build", ".build", ".build-release", "DerivedData", "Pods", ".git", "xcuserdata", ".iosbuildassistant-backups"]

    private static func findSourceRoot(in folder: URL, appName: String) -> URL? {
        let fm = FileManager.default
        let direct = folder.appendingPathComponent(appName, isDirectory: true)
        if fm.fileExists(atPath: direct.appendingPathComponent("App/ContentView.swift").path) { return direct }
        if fm.fileExists(atPath: folder.appendingPathComponent("App/ContentView.swift").path) { return folder }
        // Search up to three levels below the project folder.
        if let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                if skippedDirectories.contains(url.lastPathComponent) || url.lastPathComponent.hasSuffix(".xcodeproj") || url.lastPathComponent.hasSuffix(".xcworkspace") {
                    enumerator.skipDescendants()
                    continue
                }
                let depth = url.pathComponents.count - folder.pathComponents.count
                if depth > 3 { enumerator.skipDescendants(); continue }
                if fm.fileExists(atPath: url.appendingPathComponent("App/ContentView.swift").path) { return url }
            }
        }
        // Fall back to the folder itself when it directly contains Swift files.
        if let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), entries.contains(where: { $0.pathExtension.lowercased() == "swift" }) {
            return folder
        }
        return nil
    }

    private static func readSwiftFiles(in root: URL, log: (String) -> Void) -> [AgentFile] {
        let fm = FileManager.default
        let rootPrefix = root.standardizedFileURL.path + "/"
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
            if url.pathExtension.lowercased() == "swift" { urls.append(url) }
        }
        urls.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var files: [AgentFile] = []
        var usedBytes = 0
        let limit = 30
        for url in urls {
            guard files.count < limit else {
                log("Adapt: more than \(limit) Swift files found — only the first \(limit) are sent to the agent.")
                break
            }
            let standardized = url.standardizedFileURL
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let rel = String(standardized.path.dropFirst(rootPrefix.count))
            guard let contents = try? String(contentsOf: standardized, encoding: .utf8),
                  !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if contents.count > 80_000 {
                log("Adapt: skipped very large file \(rel); adapt it separately if needed.")
                continue
            }
            if usedBytes + contents.count > 240_000 {
                log("Adapt: source context limit reached — remaining files are not sent to the agent.")
                break
            }
            usedBytes += contents.count
            files.append(AgentFile(path: rel, contents: contents))
        }
        return files
    }

    private static func findIcon(in root: URL) -> URL? {
        let fm = FileManager.default
        let direct = root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
                if url.lastPathComponent == AppIconGenerator.iconFileName && url.deletingLastPathComponent().lastPathComponent == "AppIcon.appiconset" {
                    return url
                }
            }
        }
        return nil
    }

    private static func resolveProjectFileURL(originURL: URL, folder: URL, appName: String) -> URL {
        let fm = FileManager.default
        if originURL.pathExtension.lowercased() == ProjectDraft.fileExtension {
            return originURL.standardizedFileURL
        }
        let directories = [folder, folder.deletingLastPathComponent()]
        for dir in directories {
            let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let projects = entries.filter { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for entry in projects {
                guard let draft = try? ProjectDraft.decode(contentsOf: entry) else { continue }
                if draft.name.caseInsensitiveCompare(appName) == .orderedSame { return entry.standardizedFileURL }
                let draftFolder = URL(fileURLWithPath: draft.destinationPath, isDirectory: true)
                    .appendingPathComponent(draft.name, isDirectory: true)
                    .standardizedFileURL
                if draftFolder.path == folder.standardizedFileURL.path { return entry.standardizedFileURL }
            }
        }
        return folder.appendingPathComponent(ProjectDraft.fileName(for: appName)).standardizedFileURL
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private static func sanitizedAppName(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "App" : cleaned
    }
}
