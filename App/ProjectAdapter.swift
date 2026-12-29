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
    let hasTestTarget: Bool
    let iconURL: URL?
    /// The project's `.iosproject` file. Existing files are overwritten after a
    /// successful adaptation; when none exists one is created beside the app.
    let projectFileURL: URL
    var frameworkPluginID: String? = nil
    var selectedDevicePluginIDs: [String] = []
    var iphoneDuo: Bool = false

    var projectRootDisplayPath: String { folder.path }
    var sourceRootDisplayPath: String { sourceRoot.path }

    var adaptContext: ProjectAdaptContext {
        ProjectAdaptContext(
            appName: name,
            bundleID: bundleID,
            minimum: minimum,
            devices: devices.rawValue,
            files: swiftFiles,
            projectFolder: folder,
            frameworkPluginID: frameworkPluginID,
            selectedDevicePluginIDs: selectedDevicePluginIDs,
            iphoneDuo: iphoneDuo
        )
    }

    var currentIconData: Data? {
        guard let iconURL, let data = try? Data(contentsOf: iconURL) else { return nil }
        return try? AppIconGenerator.usableIconPNG(from: data)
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
    var diffs: [CodeDiffFile] = []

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

        let storedProject = ProjectFileStore.project(folder: folder)
        let detectedFramework = FrameworkSupport.detectFramework(in: folder, appName: name)
        let frameworkID = storedProject?.frameworkPluginID ?? detectedFramework
        let storedDevices = storedProject?.selectedDevicePluginIDs ?? []
        let deviceIDs = FrameworkSupport.normalizedDevicePluginIDs(
            storedDevices.isEmpty ? FrameworkSupport.detectedDevicePlugins(in: folder, frameworkID: frameworkID) : storedDevices,
            frameworkID: frameworkID
        )
        let iphoneDuo = storedProject?.iphoneDuo ?? FrameworkSupport.detectedIPhoneDuo(in: folder, frameworkID: frameworkID)
        let appFiles = readSwiftFiles(in: sourceRoot, frameworkPluginID: frameworkID, log: log)
        guard !appFiles.isEmpty else {
            throw BuildError("No source files were found in \(sourceRoot.path) to adapt.")
        }
        let testsFolderName = UnitTestSupport.testTargetName(for: name)
        let testFiles = readTestSwiftFiles(in: folder, testsFolderName: testsFolderName, log: log)
        let files = appFiles + testFiles
        if !testFiles.isEmpty {
            log("Adapt: included \(testFiles.count) unit-test file\(testFiles.count == 1 ? "" : "s") from \(testsFolderName)/ in the project context.")
        }
        let hasTests = UnitTestSupport.hasTestTarget(in: folder, appName: name)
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
            hasTestTarget: hasTests,
            iconURL: iconURL,
            projectFileURL: projectFileURL,
            frameworkPluginID: frameworkID,
            selectedDevicePluginIDs: deviceIDs,
            iphoneDuo: iphoneDuo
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
    func apply(files: [AgentFile], appIconPNG: Data? = nil, versionBump: ProjectVersionBump? = nil, permissions: [AppPermission] = [], capabilities: [AppleCapability] = [], packages: [SwiftPackageDependency] = [], includeTests: Bool = false, commitMessage: String = "Edit with AI", checkpointPrompt: String? = nil, checkpointResponse: String? = nil, checkpointProfile: String = "", checkpointTranscript: String = "") throws -> AdaptApplyResult {
        let fm = FileManager.default
        let validated = files.isEmpty ? [] : try ProjectCreator.validateEditFiles(files, appName: project.name, sourceRoot: project.sourceRoot, frameworkPluginID: project.frameworkPluginID)
        let usableIcon = appIconPNG.flatMap { AppIconGenerator.isUsableIconPNG($0) ? $0 : nil }
        if appIconPNG != nil && usableIcon == nil {
            throw BuildError("The replacement icon is not a usable 1024×1024 opaque PNG; no changes were applied.")
        }
        let projectYMLURL = project.folder.appendingPathComponent("project.yml")
        let currentProjectYML = (try? String(contentsOf: projectYMLURL, encoding: .utf8)) ?? ""
        let permissionChange = !permissions.isEmpty && fm.fileExists(atPath: projectYMLURL.path)
            && AppPermission.addingProjectYMLSettings(currentProjectYML, appName: project.name, permissions: permissions) != currentProjectYML
        let sourcePermissionsForApply = AppPermission.requiredPermissions(inSource: validated.map(\.contents).joined(separator: "\n"))
        let effectivePermissionsForApply = AppPermission.allCases.filter { permissions.contains($0) || sourcePermissionsForApply.contains($0) }
        let effectiveCapabilitiesForApply = AppleCapability.effective(selected: Set(capabilities), permissions: effectivePermissionsForApply)
        let declaredCapabilitiesBefore = AppleCapability.declaredCapabilities(inProject: project.folder)
        let pendingCapabilities = effectiveCapabilitiesForApply.filter { !declaredCapabilitiesBefore.contains($0) }
        let capabilityChange = !pendingCapabilities.isEmpty
        let declaredPackagesBefore = SwiftPackageDependency.declared(in: currentProjectYML)
        let declaredPackageNames = Set(declaredPackagesBefore.map { $0.name.lowercased() })
        let packagesToAdd = SwiftPackageDependency.merged(packages).filter { !declaredPackageNames.contains($0.name.lowercased()) }
        let packageChange = !packagesToAdd.isEmpty && fm.fileExists(atPath: projectYMLURL.path)
        let testsFolderName = UnitTestSupport.testTargetName(for: project.name)
        let testsFolder = project.folder.appendingPathComponent(testsFolderName, isDirectory: true)
        let validatedTestFiles = validated.filter { UnitTestSupport.isTestFilePath($0.path, appName: project.name) }
        let hasYML = fm.fileExists(atPath: projectYMLURL.path)
        let ymlWithTests = (includeTests || !validatedTestFiles.isEmpty) && hasYML
            ? UnitTestSupport.addingTestTarget(toProjectYML: currentProjectYML, appName: project.name, bundleID: project.bundleID, version: project.version, devicesFamily: project.devices.family)
            : currentProjectYML
        let testTargetChange = ymlWithTests != currentProjectYML
        let existingTestSwift = ((try? fm.contentsOfDirectory(at: testsFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []).contains { $0.pathExtension.lowercased() == "swift" }
        let starterTestNeeded = (includeTests || !validatedTestFiles.isEmpty) && hasYML && validatedTestFiles.isEmpty && !existingTestSwift
        let testSetupChange = testTargetChange || starterTestNeeded
        guard !validated.isEmpty || usableIcon != nil || permissionChange || capabilityChange || packageChange || testSetupChange else {
            throw BuildError("There is nothing to apply. Describe a change, select missing permissions, capabilities or Swift packages, or generate and accept a new app icon first.")
        }

        let rootPath = project.sourceRoot.standardizedFileURL.path + "/"
        let folderPrefix = project.folder.standardizedFileURL.path + "/"
        let testsPrefix = testsFolderName + "/"
        var targets: [(file: AgentFile, url: URL)] = []
        var skippedUnchanged: [String] = []
        for file in validated {
            let target: URL
            if file.path.hasPrefix(testsPrefix) {
                if let issue = UnitTestSupport.testPathValidationError(file.path, appName: project.name) {
                    throw BuildError(issue)
                }
                target = project.folder.appendingPathComponent(file.path).standardizedFileURL
                guard target.path.hasPrefix(folderPrefix) else {
                    throw BuildError("Refusing to write outside the project folder: \(file.path).")
                }
            } else {
                target = project.sourceRoot.appendingPathComponent(file.path).standardizedFileURL
                guard target.path.hasPrefix(rootPath) else {
                    throw BuildError("Refusing to write outside the app source folder: \(file.path).")
                }
            }
            // Never rewrite a file whose contents are already identical. An AI
            // response that changes nothing must not create a backup, bump the
            // version or produce an empty Git commit.
            if fm.fileExists(atPath: target.path),
               let existing = try? String(contentsOf: target, encoding: .utf8),
               existing == file.contents {
                skippedUnchanged.append(file.path)
                continue
            }
            targets.append((file, target))
        }
        if !skippedUnchanged.isEmpty {
            log("Unchanged file\(skippedUnchanged.count == 1 ? "" : "s") skipped: \(skippedUnchanged.joined(separator: ", ")) — no write needed.")
        }

        let diffs: [CodeDiffFile] = targets.compactMap { item in
            let existed = fm.fileExists(atPath: item.url.path)
            let oldText = existed ? ((try? String(contentsOf: item.url, encoding: .utf8)) ?? "") : ""
            return CodeDiffEngine.diff(path: item.file.path, oldText: oldText, newText: item.file.contents, isNewFile: !existed)
        }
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
        var noChangeDetected = false

        func recordExisting(_ url: URL) throws {
            guard fm.fileExists(atPath: url.path) else { return }
            if backups[url] != nil { return }
            let rel = try ProjectBackupStore.backupFile(url, projectFolder: project.folder, backupDir: backupDir)
            backups[url] = backupDir.appendingPathComponent("files", isDirectory: true).appendingPathComponent(rel)
            overwrittenRel.append(relativePath(url))
        }

        @discardableResult
        func writeBackedUp(_ data: Data, to url: URL) throws -> Bool {
            try recordExisting(url)
            let existed = fm.fileExists(atPath: url.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if !existed {
                created.append(url)
                createdRel.append(relativePath(url))
            }
            return true
        }

        func validIconFile(_ name: String, at url: URL) -> Bool {
            guard let data = try? Data(contentsOf: url) else { return false }
            return name == AppIconGenerator.iconFileName
                ? AppIconGenerator.isUsableIconPNG(data)
                : AppIconGenerator.isUsableAppearanceVariantPNG(data)
        }

        /// Writes the Light icon, Dark/Tinted appearance variants and
        /// Contents.json. With `overwrite` false, valid existing variant files
        /// (for example custom artwork) are preserved and only missing/invalid
        /// appearance files and stale Contents.json are written.
        @discardableResult
        func writeIconSetFiles(_ set: AppIconAppearanceSet, to iconSet: URL, overwrite: Bool) throws -> Bool {
            var didChange = false
            let files: [(String, Data)] = [
                (AppIconGenerator.iconFileName, set.light),
                (AppIconGenerator.darkIconFileName, set.dark),
                (AppIconGenerator.tintedIconFileName, set.tinted),
            ]
            for (name, data) in files {
                let url = iconSet.appendingPathComponent(name)
                if !overwrite, validIconFile(name, at: url) { continue }
                didChange = try writeBackedUp(data, to: url) || didChange
            }
            let contentsURL = iconSet.appendingPathComponent("Contents.json")
            let contents = AppIconGenerator.appIconSetContentsJSON()
            if overwrite || (try? String(contentsOf: contentsURL, encoding: .utf8)) != contents {
                didChange = try writeBackedUp(Data(contents.utf8), to: contentsURL) || didChange
            }
            return didChange
        }

        func applyCapabilityChanges() throws {
            guard capabilityChange else { return }
            let allCapabilities = AppleCapability.expanded(selected: Set(declaredCapabilitiesBefore).union(pendingCapabilities))
            let request = NewProjectRequest(
                name: project.name,
                organization: project.organization,
                minimum: project.minimum,
                version: project.version,
                devices: project.devices,
                destination: project.folder.deletingLastPathComponent()
            )
            let ymlURL = project.folder.appendingPathComponent("project.yml")
            var ymlText = (try? String(contentsOf: ymlURL, encoding: .utf8)) ?? ""
            let widgetName = AppleCapability.widgetTargetName(for: project.name)
            let widgetTargetExists = ymlText.components(separatedBy: "\n").contains("  \(widgetName):")
            let widgetFolderExists = fm.fileExists(atPath: project.folder.appendingPathComponent(widgetName, isDirectory: true).path)
            let existingWidget = widgetTargetExists || widgetFolderExists
            let hasWidgets = allCapabilities.contains(.widgets)
            let hasLive = allCapabilities.contains(.liveActivities)

            log("Adding capabilities: \(pendingCapabilities.map(\.displayName).joined(separator: ", "))\n")

            func ymlValue(_ key: String) -> String? {
                for line in ymlText.components(separatedBy: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.hasPrefix(key + ":") else { continue }
                    var value = String(trimmed.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
                    if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                        value = String(value.dropFirst().dropLast())
                    }
                    if !value.isEmpty { return value }
                }
                return nil
            }

            // 1. App entitlements plist (merge with any existing entitlements).
            var appEntitlementsRelative: String?
            let appEntitlementDictionary = AppleCapability.entitlementDictionary(for: allCapabilities, bundleID: project.bundleID, organization: project.organization)
            if !appEntitlementDictionary.isEmpty {
                let relative: String
                if let existing = ymlValue("CODE_SIGN_ENTITLEMENTS"), !existing.isEmpty,
                   !existing.contains("$(") {
                    relative = existing
                } else {
                    let candidate = project.sourceRoot.appendingPathComponent("\(project.name).entitlements")
                    let root = project.folder.standardizedFileURL.path
                    let candPath = candidate.standardizedFileURL.path
                    if candPath.hasPrefix(root + "/") {
                        relative = String(candPath.dropFirst(root.count + 1))
                    } else {
                        relative = candidate.lastPathComponent
                    }
                }
                appEntitlementsRelative = relative
                let entURL = project.folder.appendingPathComponent(relative)
                let existingData = try? Data(contentsOf: entURL)
                let existingPlist = existingData.flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [String: Any] } ?? [:]
                var merged = existingPlist
                for (key, value) in appEntitlementDictionary {
                    if let old = merged[key] as? [String], let new = value as? [String] {
                        var combined = old
                        for item in new where !combined.contains(item) { combined.append(item) }
                        merged[key] = combined
                    } else if merged[key] == nil {
                        merged[key] = value
                    }
                }
                let mergedData = try AppleCapability.entitlementPlistData(merged)
                if existingData != mergedData {
                    try recordExisting(entURL)
                    let existed = fm.fileExists(atPath: entURL.path)
                    try fm.createDirectory(at: entURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try mergedData.write(to: entURL, options: .atomic)
                    if !existed {
                        created.append(entURL)
                        createdRel.append(relative)
                    }
                    changed.append(relative)
                    log("Capabilities: wrote/merged \(relative) — entitlement keys: \(appEntitlementDictionary.keys.sorted().joined(separator: ", "))\n")
                }
            }

            // 2. Widget extension entitlements (shared App Group only).
            var widgetEntitlementsRelative: String?
            if hasWidgets, let widgetEntitlements = Optional(AppleCapability.widgetEntitlementDictionary(for: allCapabilities, bundleID: project.bundleID)), !widgetEntitlements.isEmpty {
                let rel = "\(widgetName).entitlements"
                widgetEntitlementsRelative = rel
                let url = project.folder.appendingPathComponent(rel)
                let data = try AppleCapability.entitlementPlistData(widgetEntitlements)
                if (try? Data(contentsOf: url)) != data {
                    try recordExisting(url)
                    let existed = fm.fileExists(atPath: url.path)
                    try data.write(to: url, options: .atomic)
                    if !existed {
                        created.append(url)
                        createdRel.append(rel)
                    }
                    changed.append(rel)
                    log("Capabilities: wrote \(rel) for the widget extension App Group.\n")
                }
            }

            // 3. Starter integration files under <App>/Capabilities/ and the widget/shared folders.
            let sourceRootPath = project.sourceRoot.standardizedFileURL.path
            let folderPath = project.folder.standardizedFileURL.path
            let sourceRootRel: String
            if sourceRootPath == folderPath {
                sourceRootRel = ""
            } else if sourceRootPath.hasPrefix(folderPath + "/") {
                sourceRootRel = String(sourceRootPath.dropFirst(folderPath.count + 1))
            } else {
                sourceRootRel = project.sourceRoot.lastPathComponent
            }
            let installFiles = ProjectCreator().capabilityInstallFiles(
                request: request,
                capabilities: allCapabilities,
                appFolderRelativePath: sourceRootRel,
                existingWidget: existingWidget
            )
            for file in installFiles {
                let url = project.folder.appendingPathComponent(file.relativePath).standardizedFileURL
                let existed = fm.fileExists(atPath: url.path)
                if existed {
                    let isManifest = file.relativePath.hasSuffix("/Capabilities/AppCapabilities.swift")
                    guard isManifest,
                          let existingText = try? String(contentsOf: url, encoding: .utf8),
                          existingText.contains("/// Apple capabilities selected in New Project → Capabilities & Services for"),
                          existingText != String(data: file.contents, encoding: .utf8) else { continue }
                    try recordExisting(url)
                    try file.contents.write(to: url, options: .atomic)
                    changed.append(file.relativePath)
                    log("Capabilities: updated \(file.relativePath) manifest.\n")
                } else {
                    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try file.contents.write(to: url, options: .atomic)
                    created.append(url)
                    createdRel.append(file.relativePath)
                    changed.append(file.relativePath)
                    log("Capabilities: created \(file.relativePath).\n")
                }
            }

            // Existing widget starter: include the new Live Activity widget in the bundle.
            if hasLive && existingWidget {
                let widgetSwiftURL = project.folder.appendingPathComponent("\(widgetName)/\(widgetName).swift")
                if let widgetText = try? String(contentsOf: widgetSwiftURL, encoding: .utf8),
                   !widgetText.contains("\(widgetName)LiveActivity()"),
                   widgetText.contains("var body: some Widget {") {
                    let updated = widgetText.replacingOccurrences(of: "var body: some Widget {", with: "var body: some Widget {\n        \(widgetName)LiveActivity()")
                    try recordExisting(widgetSwiftURL)
                    try updated.write(to: widgetSwiftURL, atomically: true, encoding: .utf8)
                    changed.append("\(widgetName)/\(widgetName).swift")
                    log("Capabilities: added \(widgetName)LiveActivity() to the widget bundle.\n")
                }
            }

            // 4. Target settings / extension target in project.yml.
            let updatedYML = ProjectAdapter.addingCapabilityProjectYML(
                ymlText,
                appName: project.name,
                capabilities: allCapabilities,
                bundleID: project.bundleID,
                version: project.version,
                devicesFamily: project.devices.family,
                entitlementsRelativePath: appEntitlementsRelative,
                widgetEntitlementsRelativePath: widgetEntitlementsRelative,
                sourceFolderName: sourceRootRel.isEmpty || sourceRootRel.contains("/") ? nil : sourceRootRel
            )
            if fm.fileExists(atPath: ymlURL.path), updatedYML != ymlText {
                try recordExisting(ymlURL)
                try updatedYML.write(to: ymlURL, atomically: true, encoding: .utf8)
                ymlText = updatedYML
                changed.append("project.yml (capabilities: \(pendingCapabilities.map(\.shortName).joined(separator: ", ")))")
                log("Capabilities: updated project.yml (Info.plist keys, entitlements setting, widget target if needed).\n")
            }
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
            if packageChange, let latestYML = try? String(contentsOf: projectYMLURL, encoding: .utf8) {
                let updatedYML = SwiftPackageDependency.addingToProjectYML(latestYML, packages: packagesToAdd, appName: project.name)
                if updatedYML != latestYML {
                    try recordExisting(projectYMLURL)
                    try updatedYML.write(to: projectYMLURL, atomically: true, encoding: .utf8)
                    changed.append("project.yml (SPM packages: \(packagesToAdd.map(\.name).joined(separator: ", ")))")
                    log("SPM packages added to project.yml: \(packagesToAdd.map(\.packageLabel).joined(separator: "; "))\n")
                }
            }
            try applyCapabilityChanges()
            if let usableIcon {
                let iconURL = project.iconURL ?? project.sourceRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
                let iconSet = iconURL.deletingLastPathComponent()
                let appearanceSet = try AppIconGenerator.appearanceSet(for: usableIcon)
                try writeIconSetFiles(appearanceSet, to: iconSet, overwrite: true)
                iconReplaced = true
                changed.append("AppIcon-1024.png")
                log("Replaced the app icon: AppIcon-1024.png (1024×1024 opaque PNG, iOS 26 rules) with Light, Dark and Tinted appearance variants (AppIcon-1024-dark.png, AppIcon-1024-tinted.png) and Contents.json.")
            } else {
                // Standard fallback or appearance repair: use the bundled
                // standard icon when no usable Light icon exists; otherwise
                // add missing iOS 26 Dark/Tinted variants without replacing
                // valid custom variant artwork.
                let iconURL = project.iconURL ?? project.sourceRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
                let existing = (try? Data(contentsOf: iconURL))
                let usableExisting = existing.map { AppIconGenerator.isUsableIconPNG($0) } ?? false
                let iconSet = iconURL.deletingLastPathComponent()
                if !usableExisting {
                    if let fallback = AppIconGenerator.defaultAppIconPNG(), AppIconGenerator.isUsableIconPNG(fallback) {
                        let appearanceSet = try AppIconGenerator.appearanceSet(for: fallback)
                        try writeIconSetFiles(appearanceSet, to: iconSet, overwrite: true)
                        iconReplaced = true
                        changed.append("AppIcon-1024.png (standard)")
                        log("App icon: no usable app icon found — wrote the bundled standard app icon (DefaultAppIcon.png) with Light, Dark and Tinted iOS 26 appearance variants.")
                    }
                } else if let existing {
                    let darkURL = iconSet.appendingPathComponent(AppIconGenerator.darkIconFileName)
                    let tintedURL = iconSet.appendingPathComponent(AppIconGenerator.tintedIconFileName)
                    let contentsURL = iconSet.appendingPathComponent("Contents.json")
                    let needsVariants = !validIconFile(AppIconGenerator.darkIconFileName, at: darkURL)
                        || !validIconFile(AppIconGenerator.tintedIconFileName, at: tintedURL)
                    let needsContents = (try? String(contentsOf: contentsURL, encoding: .utf8)) != AppIconGenerator.appIconSetContentsJSON()
                    if needsVariants || needsContents {
                        let appearanceSet = try AppIconGenerator.appearanceSet(for: existing)
                        if try writeIconSetFiles(appearanceSet, to: iconSet, overwrite: false) {
                            log("App icon: added missing iOS 26 Dark/Tinted appearance variants and Contents.json appearance entries.")
                        }
                    }
                }
            }

            // Optional Swift Testing unit-test target: add <AppName>Tests to
            // project.yml + the scheme Test action and write a starter test when
            // the AI was asked for tests but returned none (or when toggled on a
            // project with no tests yet). Backups are tracked via writeBackedUp so
            // Revert Last AI Edit restores project.yml and removes created tests.
            if testSetupChange {
                if testTargetChange {
                    _ = try writeBackedUp(Data(ymlWithTests.utf8), to: projectYMLURL)
                    changed.append("project.yml (unit test target \(testsFolderName))")
                    log("Unit tests: added \(testsFolderName) bundle.unit-test target and scheme Test action to project.yml.")
                }
                if starterTestNeeded {
                    let starterURL = testsFolder.appendingPathComponent("\(testsFolderName).swift")
                    _ = try writeBackedUp(Data(UnitTestSupport.starterTestFile(appName: project.name).utf8), to: starterURL)
                    changed.append("\(testsFolderName)/\(starterURL.lastPathComponent)")
                    log("Unit tests: created starter test file \(testsFolderName)/\(starterURL.lastPathComponent) (Swift Testing).")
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
            // minor for localized/icon tasks. Only bump when files, the icon,
            // permissions, capabilities or packages actually changed — an AI
            // edit that returns identical files must not create a version-only
            // change (and therefore must not create an empty commit).
            let hasEffectiveChange = !changed.isEmpty || iconReplaced
            if let versionBump, !hasEffectiveChange {
                log("No file changes detected — keeping version \(project.version); skipping the \(versionBump.label) version bump.")
            }
            if let versionBump, hasEffectiveChange {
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

            // The framework carriers (Godot export preset + project.godot,
            // Capacitor package.json, Tauri Cargo.toml + tauri.conf.json) must
            // report the same version the project does after an edit.
            if let finalVersion = ProjectVersionSync.canonical(in: project.folder) {
                _ = ProjectVersionSync.syncFrameworkFiles(in: project.folder, appName: project.name, version: finalVersion, log: log)
            }

            if hasEffectiveChange {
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
                    summary: changed.joined(separator: ", ")
                )
                try ProjectBackupStore.saveManifest(manifest, in: backupDir)
                xcodegenRan = try ProjectCreator.regenerateXcodeProject(in: project.folder, log: log)
                AgentCheckpointStore.recordPrompt(
                    projectFolder: project.folder,
                    manifest: manifest,
                    title: commitMessage,
                    prompt: checkpointPrompt ?? commitMessage,
                    response: checkpointResponse ?? changed.joined(separator: "\n"),
                    profileName: checkpointProfile,
                    transcript: checkpointTranscript
                )
                var lessonFiles = files
                for existing in project.swiftFiles where !lessonFiles.contains(where: { $0.path == existing.path }) {
                    lessonFiles.append(existing)
                }
                AgentLessonStore.captureFromApply(
                    projectFolder: project.folder,
                    projectName: project.name,
                    prompt: checkpointPrompt ?? commitMessage,
                    files: lessonFiles,
                    changedFiles: changed,
                    profileName: checkpointProfile
                )
            } else {
                noChangeDetected = true
            }
        } catch {
            if !backups.isEmpty || !created.isEmpty {
                rollback(backups: backups, created: created)
                log("Rolled back all file changes because applying them failed.")
            }
            try? fm.removeItem(at: backupDir)
            throw error
        }

        if noChangeDetected {
            try? fm.removeItem(at: backupDir)
            log("No changes detected — nothing written, version stays \(project.version), no Git commit created.")
            throw BuildError("No changes were made — the AI returned files identical to the current project. The app version was not bumped and no Git commit was created.")
        }

        for url in backups.keys {
            if let backup = backups[url] { log("Backup: \(backup.path)") }
        }
        log("Revert backup: \(backupDir.path)")
        if LocalGitHistory.gitAvailable && (!changed.isEmpty || iconReplaced || packageChange) {
            _ = try? GitHubPublisher.ensureGitignore(in: project.folder)
            let safeMessage = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Edit with AI" : commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if LocalGitHistory.commitIfPossible(folder: project.folder, message: safeMessage) {
                log("Git: committed local changes — \(safeMessage)")
            }
        }
        return AdaptApplyResult(changedFiles: changed, backupFolder: backupDir, iconReplaced: iconReplaced, xcodegenRan: xcodegenRan, version: appliedVersion, previousVersion: project.version, versionBump: versionBump, diffs: diffs)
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

    /// Adds capability Info.plist settings, entitlement settings, Shared source,
    /// WidgetKit dependency and the WidgetKit app-extension target to an
    /// existing generated project.yml. Returns the updated YAML unchanged when
    /// everything is already present.
    static func addingCapabilityProjectYML(_ yml: String, appName: String, capabilities: [AppleCapability], bundleID: String, version: String, devicesFamily: String, entitlementsRelativePath: String?, widgetEntitlementsRelativePath: String?, sourceFolderName: String?) -> String {
        let expanded = AppleCapability.expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return yml }
        var lines = yml.components(separatedBy: "\n")

        func targetRange(_ name: String) -> Range<Int>? {
            guard let targets = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "targets:" }) else { return nil }
            guard let start = lines[(targets + 1)...].firstIndex(where: { $0 == "  \(name):" }) else { return nil }
            var end = lines.count
            var idx = start + 1
            while idx < lines.count {
                let line = lines[idx]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("  "), !line.hasPrefix("    "), trimmed.hasSuffix(":"), !trimmed.isEmpty {
                    end = idx
                    break
                }
                idx += 1
            }
            return start..<end
        }

        func sourcesRange(in range: Range<Int>) -> Range<Int>? {
            guard let start = range.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "sources:" }) else { return nil }
            var end = start + 1
            while end < range.upperBound {
                let line = lines[end]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let indent = line.prefix(while: { $0 == " " }).count
                if !trimmed.isEmpty && indent <= 4 { break }
                end += 1
            }
            return (start + 1)..<end
        }

        // 1. App target build settings (Info.plist keys + entitlements) and sources.
        if let range = targetRange(appName) {
            let additions: [String] = {
                var result: [String] = []
                let block = Array(lines[range])
                for line in AppleCapability.projectYMLSettingsLines(for: expanded, appName: appName) {
                    guard let key = line.split(separator: ":", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) else { continue }
                    if !block.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(key + ":") }) {
                        result.append(line)
                    }
                }
                if let ent = entitlementsRelativePath, !ent.isEmpty,
                   !block.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("CODE_SIGN_ENTITLEMENTS:") }) {
                    result.append("        CODE_SIGN_ENTITLEMENTS: \(ent)")
                }
                return result
            }()
            if !additions.isEmpty {
                let infoCandidates = range.filter { lines[$0].contains("INFOPLIST_KEY_") || lines[$0].contains("GENERATE_INFOPLIST_FILE") }
                let baseIdx = range.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "base:" })
                let settingsIdx = range.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "settings:" })
                let insertAt = (infoCandidates.last ?? baseIdx ?? settingsIdx ?? range.lowerBound) + 1
                lines.insert(contentsOf: additions, at: insertAt)
            }
        }
        if let range = targetRange(appName), let src = sourcesRange(in: range) {
            var sourceLines = Array(lines[src])
            if let folderName = sourceFolderName, let ent = entitlementsRelativePath, ent.hasPrefix(folderName + "/") {
                let excludeName = (ent as NSString).lastPathComponent
                let alreadyExcluded = sourceLines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "- \(excludeName)" })
                if !alreadyExcluded {
                    if let idx = sourceLines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "- \(folderName)" }) {
                        let indent = String(sourceLines[idx].prefix(while: { $0 == " " }))
                        sourceLines.replaceSubrange(idx...idx, with: [
                            "\(indent)- path: \(folderName)",
                            "\(indent)  excludes:",
                            "\(indent)    - \(excludeName)",
                        ])
                    } else if let idx = sourceLines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "- path: \(folderName)" }) {
                        let indent = String(sourceLines[idx].prefix(while: { $0 == " " }))
                        if idx + 1 >= sourceLines.count || !sourceLines[idx + 1].trimmingCharacters(in: .whitespaces).hasPrefix("excludes:") {
                            sourceLines.insert(contentsOf: ["\(indent)  excludes:", "\(indent)    - \(excludeName)"], at: idx + 1)
                        } else {
                            let baseIndent = indent.count + 2
                            var j = idx + 2
                            while j < sourceLines.count && sourceLines[j].prefix(while: { $0 == " " }).count > baseIndent { j += 1 }
                            sourceLines.insert("\(indent)    - \(excludeName)", at: j)
                        }
                    }
                }
            }
            if expanded.contains(.liveActivities), !sourceLines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "- Shared" }) {
                sourceLines.append("      - Shared")
            }
            lines.replaceSubrange(src, with: sourceLines)
        }

        // 2. App target dependency on the WidgetKit extension.
        let widgetName = AppleCapability.widgetTargetName(for: appName)
        if expanded.contains(.widgets), let range = targetRange(appName), !lines[range].contains(where: { $0.contains("target: \(widgetName)") }) {
            if let depsStart = range.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "dependencies:" }) {
                var j = depsStart + 1
                while j < range.upperBound {
                    let line = lines[j]
                    let indent = line.prefix(while: { $0 == " " }).count
                    if !line.trimmingCharacters(in: .whitespaces).isEmpty && indent <= 4 { break }
                    j += 1
                }
                lines.insert(contentsOf: ["      - target: \(widgetName)", "        embed: true"], at: j)
            } else if let settingsIdx = range.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "settings:" }) {
                lines.insert(contentsOf: ["    dependencies:", "      - target: \(widgetName)", "        embed: true"], at: settingsIdx)
            }
        }

        // 3. Existing WidgetKit target: add Shared source and widget entitlements when needed.
        if expanded.contains(.widgets), let range = targetRange(widgetName) {
            if let src = sourcesRange(in: targetRange(widgetName) ?? range) {
                var sourceLines = Array(lines[src])
                if expanded.contains(.liveActivities), !sourceLines.contains(where: { $0.trimmingCharacters(in: .whitespaces) == "- Shared" }) {
                    sourceLines.append("      - Shared")
                    lines.replaceSubrange(src, with: sourceLines)
                }
            }
            if let widgetEnt = widgetEntitlementsRelativePath, !widgetEnt.isEmpty,
               let wRange = targetRange(widgetName),
               !lines[wRange].contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("CODE_SIGN_ENTITLEMENTS:") }) {
                let insertAt = lines[wRange].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "info:" }) ?? wRange.upperBound
                lines.insert("        CODE_SIGN_ENTITLEMENTS: \(widgetEnt)", at: insertAt)
            }
        }

        // 4. Append a fresh WidgetKit app-extension target when missing.
        if expanded.contains(.widgets), targetRange(widgetName) == nil {
            var block: [String] = [
                "  \(widgetName):",
                "    type: app-extension",
                "    platform: iOS",
                "    sources:",
                "      - \(widgetName)",
            ]
            if expanded.contains(.liveActivities) {
                block.append("      - Shared")
            }
            block += [
                "    settings:",
                "      base:",
                "        PRODUCT_BUNDLE_IDENTIFIER: \(AppleCapability.widgetBundleIdentifier(for: bundleID))",
                "        PRODUCT_NAME: \(widgetName)",
                "        MARKETING_VERSION: \(version)",
                "        CURRENT_PROJECT_VERSION: 1",
                "        SWIFT_VERSION: 5.0",
                "        TARGETED_DEVICE_FAMILY: \"\(devicesFamily)\"",
                "        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor",
                "        ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME: WidgetBackground",
                "        ENABLE_APP_INTENTS_METADATA: NO",
            ]
            if let widgetEnt = widgetEntitlementsRelativePath, !widgetEnt.isEmpty {
                block.append("        CODE_SIGN_ENTITLEMENTS: \(widgetEnt)")
            }
            block += [
                "    info:",
                "      path: \(widgetName)/Info.plist",
                "      properties:",
                "        CFBundleDisplayName: \(appName) Widget",
                "        CFBundleShortVersionString: $(MARKETING_VERSION)",
                "        CFBundleVersion: $(CURRENT_PROJECT_VERSION)",
                "        NSExtension:",
                "          NSExtensionPointIdentifier: com.apple.widgetkit-extension",
            ]
            if lines.last == "" { lines.removeLast() }
            lines.append(contentsOf: block)
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Loading helpers

    private static let skippedDirectories: Set<String> = ["build", ".build", ".build-release", "DerivedData", "Pods", ".git", "xcuserdata", ".iosbuildassistant-backups", ".iosbuildassistant"]

    static func findSourceRoot(in folder: URL, appName: String) -> URL? {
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

    private static func readTestSwiftFiles(in projectFolder: URL, testsFolderName: String, log: (String) -> Void) -> [AgentFile] {
        let fm = FileManager.default
        let root = projectFolder.appendingPathComponent(testsFolderName, isDirectory: true)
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
        let limit = 10
        for url in urls {
            guard files.count < limit else {
                log("Adapt: more than \(limit) unit-test files found — only the first \(limit) are sent to the agent.")
                break
            }
            let standardized = url.standardizedFileURL
            guard standardized.path.hasPrefix(rootPrefix) else { continue }
            let rel = String(standardized.path.dropFirst(rootPrefix.count))
            guard let contents = try? String(contentsOf: standardized, encoding: .utf8),
                  !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if contents.count > 40_000 {
                log("Adapt: skipped very large unit-test file \(testsFolderName)/\(rel).")
                continue
            }
            if usedBytes + contents.count > 80_000 {
                log("Adapt: unit-test context limit reached — remaining test files are not sent to the agent.")
                break
            }
            usedBytes += contents.count
            files.append(AgentFile(path: "\(testsFolderName)/\(rel)", contents: contents))
        }
        return files
    }

    private static func readSwiftFiles(in root: URL, frameworkPluginID: String? = nil, log: (String) -> Void) -> [AgentFile] {
        let fm = FileManager.default
        let rootPrefix = root.standardizedFileURL.path + "/"
        let includeWeb = FrameworkSupport.isWebFramework(frameworkPluginID)
        let includeGodot = FrameworkSupport.isGodot(frameworkPluginID)
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            if skippedDirectories.contains(url.lastPathComponent) || url.path.contains("/.godot/") || url.path.contains("/ios-export/") {
                if url.hasDirectoryPath || url.path.contains("/.godot") || url.path.contains("/ios-export") { enumerator.skipDescendants() }
                continue
            }
            if url.pathExtension.lowercased() == "swift" {
                urls.append(url)
            } else if includeGodot {
                let standardized = url.standardizedFileURL
                let relative = standardized.path.hasPrefix(rootPrefix) ? String(standardized.path.dropFirst(rootPrefix.count)) : ""
                if FrameworkSupport.isGodotFilePath(relative, frameworkID: frameworkPluginID) { urls.append(url) }
            } else if includeWeb {
                let standardized = url.standardizedFileURL
                let relative = standardized.path.hasPrefix(rootPrefix) ? String(standardized.path.dropFirst(rootPrefix.count)) : ""
                if FrameworkSupport.isWebFilePath(relative, frameworkID: frameworkPluginID) { urls.append(url) }
            }
        }
        urls.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var files: [AgentFile] = []
        var usedBytes = 0
        let limit = 30
        for url in urls {
            guard files.count < limit else {
                log("Adapt: more than \(limit) source files found — only the first \(limit) are sent to the agent.")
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
        if let assets = ProjectCreator.assetsCatalogURL(in: root) {
            let iconSet = assets.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
            if let found = AppIconGenerator.existingAppIconFile(in: iconSet) { return found }
        }
        let direct = root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            var candidate: URL?
            for case let url as URL in enumerator {
                if skippedDirectories.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
                if url.lastPathComponent == AppIconGenerator.iconFileName && url.deletingLastPathComponent().lastPathComponent == "AppIcon.appiconset" {
                    return url
                }
                if url.lastPathComponent == "AppIcon.appiconset", url.hasDirectoryPath {
                    if let found = AppIconGenerator.existingAppIconFile(in: url) { candidate = found }
                }
            }
            if let candidate { return candidate }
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
