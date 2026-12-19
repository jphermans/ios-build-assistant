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
            files: swiftFiles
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
        let version = firstMatch(in: projectYML, pattern: #"(?m)MARKETING_VERSION:\s*"?([0-9]+(?:\.[0-9]+){1,2})"#) ?? "0.1.0"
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

    /// Validates and writes the returned Swift files (complete files, not diffs)
    /// and optionally replaces AppIcon-1024.png. Shows a backup folder whenever
    /// existing files are overwritten.
    func apply(files: [AgentFile], appIconPNG: Data? = nil) throws -> AdaptApplyResult {
        let fm = FileManager.default
        let validated = files.isEmpty ? [] : try CodingAgent.validateAdaptFiles(files, appName: project.name)
        let usableIcon = appIconPNG.flatMap { AppIconGenerator.isUsableIconPNG($0) ? $0 : nil }
        if appIconPNG != nil && usableIcon == nil {
            throw BuildError("The replacement icon is not a usable 1024×1024 opaque PNG; no changes were applied.")
        }
        guard !validated.isEmpty || usableIcon != nil else {
            throw BuildError("There is nothing to apply. Describe a change, or generate and accept a new app icon first.")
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

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let backupRoot = project.folder.appendingPathComponent(".iosbuildassistant-backups/\(stamp)", isDirectory: true)
        let folderPrefix = project.folder.standardizedFileURL.path + "/"
        var backups: [URL: URL] = [:]
        var created: [URL] = []

        func backupIfNeeded(_ url: URL) throws {
            guard fm.fileExists(atPath: url.path) else { return }
            if backups[url] != nil { return }
            let rel = url.standardizedFileURL.path.replacingOccurrences(of: folderPrefix, with: "")
            let dest = backupRoot.appendingPathComponent(rel)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: dest)
            backups[url] = dest
        }

        var changed: [String] = []
        var iconReplaced = false
        var xcodegenRan = false
        do {
            for item in targets {
                try backupIfNeeded(item.url)
                let existed = fm.fileExists(atPath: item.url.path)
                try fm.createDirectory(at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try item.file.contents.write(to: item.url, atomically: true, encoding: .utf8)
                if !existed { created.append(item.url) }
                changed.append(item.file.path)
                log("Updated \(item.file.path) (\(item.file.contents.split(separator: "\n", omittingEmptySubsequences: false).count) lines)")
            }
            if let usableIcon {
                let iconURL = project.iconURL ?? project.sourceRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/\(AppIconGenerator.iconFileName)")
                try backupIfNeeded(iconURL)
                let existed = fm.fileExists(atPath: iconURL.path)
                let iconSet = iconURL.deletingLastPathComponent()
                try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
                if !existed { created.append(iconURL) }
                try usableIcon.write(to: iconURL, options: .atomic)
                let contentsURL = iconSet.appendingPathComponent("Contents.json")
                if !fm.fileExists(atPath: contentsURL.path) {
                    try AppIconGenerator.appIconSetContentsJSON().write(to: contentsURL, atomically: true, encoding: .utf8)
                }
                iconReplaced = true
                changed.append("AppIcon-1024.png")
                log("Replaced the app icon: AppIcon-1024.png (1024×1024 opaque PNG, iOS 26 rules).")
            }
            if fm.fileExists(atPath: project.folder.appendingPathComponent("project.yml").path),
               SetupChecker.xcodegenVersion() != nil {
                xcodegenRan = true
                log("$ xcodegen generate")
                let result = SetupChecker.runCommand("/usr/bin/env", ["xcodegen", "generate"], currentDirectory: project.folder)
                if !result.output.isEmpty { log(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
                if !result.succeeded {
                    let reason = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "XcodeGen failed."
                    throw BuildError("XcodeGen could not refresh \(project.name).xcodeproj: \(reason)." + " Your files were restored.")
                }
            } else if fm.fileExists(atPath: project.folder.appendingPathComponent("project.yml").path) {
                log("XcodeGen is not installed — source files were updated, but new files may need to be added to the Xcode project manually.")
            }
        } catch {
            rollback(backups: backups, created: created)
            log("Rolled back all file changes because applying them failed.")
            throw error
        }

        for (_, backup) in backups {
            log("Backup: \(backup.path)")
        }
        let backupFolder = backups.isEmpty ? nil : backupRoot
        return AdaptApplyResult(changedFiles: changed, backupFolder: backupFolder, iconReplaced: iconReplaced, xcodegenRan: xcodegenRan)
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
