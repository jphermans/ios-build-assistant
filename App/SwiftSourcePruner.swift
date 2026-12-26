import Foundation

/// Finds Swift source files that are not needed by the app and removes them
/// before a build. Root files are the app entry point (`@main` / `<App>App.swift`),
/// files in `App/` and `Capabilities/`, files with top-level helper code or
/// extensions, and files whose declared types are referenced from project
/// configuration (project.yml / Info.plist / entitlements). Type references
/// between Swift files build a dependency graph; files not reachable from any
/// root are unused and moved into `.iosbuildassistant-backups/unused-swift-.../`
/// before being deleted from the source folder.
enum SwiftSourcePruner {
    struct AnalysisResult: Equatable {
        let needed: [String]
        let unused: [String]
    }

    struct PruneResult: Equatable {
        let removed: [String]
        let backupFolder: String?
        let keptCount: Int

        var summary: String {
            if removed.isEmpty { return "All \(keptCount) Swift files are used." }
            return "Removed \(removed.count) unused Swift file\(removed.count == 1 ? "" : "s") (\(removed.joined(separator: ", "))) · kept \(keptCount)."
        }
    }

    private struct SourceFile {
        let path: String
        let contents: String
        let declarations: Set<String>
        let isRoot: Bool
    }

    /// Pure analysis used by tests and by pruneUnusedSwiftFiles.
    static func analyze(files: [(path: String, contents: String)], appName: String, configText: String = "") -> AnalysisResult {
        guard files.count >= 2 else {
            return AnalysisResult(needed: files.map(\.path).sorted(), unused: [])
        }
        let sources: [SourceFile] = files.map { file in
            let declarations = declaredTypeNames(in: file.contents)
            let lowerPath = file.path.lowercased()
            let isExtensionFile = containsTopLevelExtension(file.contents)
            let hasMain = file.contents.contains("@main")
            let hasObjC = file.contents.contains("@objc") || file.contents.contains("@objcMembers")
            let fileName = (file.path as NSString).lastPathComponent
            let baseName = (fileName as NSString).deletingPathExtension
            let isAppEntry = hasMain
                || baseName.caseInsensitiveCompare(appName + "App") == .orderedSame
                || baseName.caseInsensitiveCompare("AppDelegate") == .orderedSame
                || baseName.caseInsensitiveCompare("SceneDelegate") == .orderedSame
            let isAppFolder = lowerPath.hasPrefix("app/") || lowerPath.contains("/app/")
                || lowerPath.hasPrefix("capabilities/") || lowerPath.contains("/capabilities/")
                || fileName.lowercased().contains("preview")
            let hasTopLevelHelper = containsTopLevelFuncOrValue(file.contents)
            let noTypes = declarations.isEmpty
            let configReferenced = declarations.contains { typeName in
                containsIdentifier(typeName, in: configText)
            }
            return SourceFile(
                path: file.path,
                contents: file.contents,
                declarations: declarations,
                isRoot: isAppEntry || isAppFolder || hasObjC || isExtensionFile || hasTopLevelHelper || noTypes || configReferenced
            )
        }
        // Map declared type name -> file index for reference edges.
        var declarationOwners: [String: [Int]] = [:]
        for (index, source) in sources.enumerated() {
            for name in source.declarations {
                declarationOwners[name, default: []].append(index)
            }
        }
        var adjacency = Array(repeating: Set<Int>(), count: sources.count)
        for (index, source) in sources.enumerated() {
            guard !source.declarations.isEmpty else { continue }
            var referenced: Set<Int> = []
            for (name, owners) in declarationOwners {
                if owners.contains(index) && owners.count == 1 { continue }
                if containsIdentifier(name, in: source.contents) {
                    for owner in owners where owner != index { referenced.insert(owner) }
                }
            }
            adjacency[index] = referenced
        }
        var visited = Set<Int>()
        var queue = sources.indices.filter { sources[$0].isRoot }
        for index in queue { visited.insert(index) }
        var cursor = 0
        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for next in adjacency[current] where !visited.contains(next) {
                visited.insert(next)
                queue.append(next)
            }
        }
        var needed: [String] = []
        var unused: [String] = []
        for (index, source) in sources.enumerated() {
            if visited.contains(index) { needed.append(source.path) } else { unused.append(source.path) }
        }
        return AnalysisResult(needed: needed.sorted(), unused: unused.sorted())
    }

    /// Prunes unused Swift files from an app source root and moves them into a
    /// hidden backup folder before deleting. Returns the messages to append to
    /// the build log.
    @discardableResult
    static func pruneUnusedSwiftFiles(sourceRoot: URL, projectRoot: URL, appName: String, log: (String) -> Void = { _ in }) -> PruneResult {
        let fm = FileManager.default
        let rootURL = sourceRoot.standardizedFileURL
        guard fm.fileExists(atPath: rootURL.path) else {
            return PruneResult(removed: [], backupFolder: nil, keptCount: 0)
        }
        let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        var files: [(url: URL, relativePath: String, contents: String)] = []
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "swift" else { continue }
            let components = Set(url.pathComponents)
            if components.contains(".build") || components.contains("build") || components.contains("DerivedData") || components.contains("Pods") || components.contains("node_modules") || components.contains(".swiftpm") || components.contains("xcuserdata") { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(rootURL.path.count + 1))
            if relative.split(separator: "/").contains(where: { $0.lowercased().hasSuffix("tests") }) { continue }
            if relative.lowercased().contains("preview") { continue }
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append((url, relative, contents))
        }
        guard files.count >= 2 else { return PruneResult(removed: [], backupFolder: nil, keptCount: files.count) }
        var configParts: [String] = []
        for name in ["project.yml", "Info.plist", "InfoPlist.strings"] {
            if let text = try? String(contentsOf: projectRoot.appendingPathComponent(name), encoding: .utf8) { configParts.append(text) }
        }
        for part in (try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil)) ?? [] where ["entitlements", "plist", "xcconfig"].contains(part.pathExtension.lowercased()) {
            if let text = try? String(contentsOf: part, encoding: .utf8) { configParts.append(text) }
        }
        let result = analyze(files: files.map { ($0.relativePath, $0.contents) }, appName: appName, configText: configParts.joined(separator: "\n"))
        guard !result.unused.isEmpty else {
            log("Swift source check: all \(result.needed.count) Swift files are needed.\n")
            return PruneResult(removed: [], backupFolder: nil, keptCount: result.needed.count)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backup = projectRoot.appendingPathComponent(".iosbuildassistant-backups", isDirectory: true)
            .appendingPathComponent("unused-swift-\(formatter.string(from: Date()))", isDirectory: true)
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        var removed: [String] = []
        for relative in result.unused {
            guard let entry = files.first(where: { $0.relativePath == relative }) else { continue }
            let dest = backup.appendingPathComponent(relative)
            do {
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
                try fm.moveItem(at: entry.url, to: dest)
                removed.append(relative)
                log("Swift source check: removed unused file \(relative) (backed up to \(dest.path)).\n")
            } catch {
                log("Swift source check: could not remove \(relative): \(error.localizedDescription).\n")
            }
        }
        if !removed.isEmpty {
            log("Swift source check: removed \(removed.count) unused Swift file\(removed.count == 1 ? "" : "s"); kept \(result.needed.count). Backup: \(backup.path)\n")
            pruneLocalBackups(projectRoot: projectRoot)
        }
        return PruneResult(removed: removed, backupFolder: removed.isEmpty ? nil : backup.path, keptCount: result.needed.count)
    }

    /// Keeps only the newest `keeping` local `.iosbuildassistant-backups`
    /// snapshots for a project and removes older ones to save disk space.
    @discardableResult
    static func pruneLocalBackups(projectRoot: URL, keeping: Int = 2) -> Int {
        let fm = FileManager.default
        let root = projectRoot.appendingPathComponent(".iosbuildassistant-backups", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: []) else { return 0 }
        let folders = entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if da != db { return da > db }
                return a.lastPathComponent > b.lastPathComponent
            }
        var removed = 0
        for folder in folders.dropFirst(max(0, keeping)) {
            if (try? fm.removeItem(at: folder)) != nil { removed += 1 }
        }
        if let remaining = try? fm.contentsOfDirectory(atPath: root.path), remaining.isEmpty {
            try? fm.removeItem(at: root)
        }
        return removed
    }

    /// Dry-run only: inspects the source tree and reports which Swift files are
    /// needed and which are unused without moving or deleting anything.
    static func preview(sourceRoot: URL, projectRoot: URL, appName: String) -> AnalysisResult {
        let fm = FileManager.default
        let rootURL = sourceRoot.standardizedFileURL
        guard fm.fileExists(atPath: rootURL.path) else { return AnalysisResult(needed: [], unused: []) }
        let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        var files: [(path: String, contents: String)] = []
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension.lowercased() == "swift" else { continue }
            let components = Set(url.pathComponents)
            if components.contains(".build") || components.contains("build") || components.contains("DerivedData") || components.contains("Pods") || components.contains("node_modules") || components.contains(".swiftpm") || components.contains("xcuserdata") { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(rootURL.path.count + 1))
            if relative.split(separator: "/").contains(where: { $0.lowercased().hasSuffix("tests") }) { continue }
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append((relative, contents))
        }
        guard files.count >= 2 else { return AnalysisResult(needed: files.map(\.path).sorted(), unused: []) }
        var configParts: [String] = []
        for name in ["project.yml", "Info.plist", "InfoPlist.strings"] {
            if let text = try? String(contentsOf: projectRoot.appendingPathComponent(name), encoding: .utf8) { configParts.append(text) }
        }
        for part in (try? fm.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: nil)) ?? [] where ["entitlements", "plist", "xcconfig"].contains(part.pathExtension.lowercased()) {
            if let text = try? String(contentsOf: part, encoding: .utf8) { configParts.append(text) }
        }
        return analyze(files: files, appName: appName, configText: configParts.joined(separator: "\n"))
    }

    /// Restores Swift files from a previous `unused-swift-...` backup folder,
    /// undoing the last prune while leaving the backup folder in place.
    @discardableResult
    static func restoreUnusedFiles(backupFolder: URL, sourceRoot: URL) -> [String] {
        let fm = FileManager.default
        let root = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let backup = backupFolder.standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(at: backup, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return [] }
        var restored: [String] = []
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "swift" else { continue }
            let resolvedURL = url.resolvingSymlinksInPath()
            guard resolvedURL.path.hasPrefix(backup.path + "/") else { continue }
            let relative = String(resolvedURL.path.dropFirst(backup.path.count + 1))
            guard !relative.contains("..") else { continue }
            let destination = root.appendingPathComponent(relative).standardizedFileURL
            guard destination.path.hasPrefix(root.path + "/") else { continue }
            do {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) { try? fm.removeItem(at: destination) }
                try fm.copyItem(at: url, to: destination)
                restored.append(relative)
            } catch { continue }
        }
        return restored.sorted()
    }

    // MARK: - Lightweight Swift declaration scanner

    private static func declaredTypeNames(in source: String) -> Set<String> {
        let pattern = #"(?m)^\s*(?:(?:public|private|fileprivate|internal|open|final|indirect|nonisolated|@MainActor|@Observable|@Model|@unchecked)\s+)*(?:struct|class|enum|actor|protocol|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = source as NSString
        var names = Set<String>()
        for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
            if match.numberOfRanges >= 2 {
                let name = ns.substring(with: match.range(at: 1))
                if name != "_" { names.insert(name) }
            }
        }
        return names
    }

    private static func containsTopLevelExtension(_ source: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: #"(?m)^\s*(?:(?:public|private|fileprivate|internal|open|final)\s+)*extension\s+[A-Za-z_][A-Za-z0-9_]*"#) else { return false }
        let range = NSRange(location: 0, length: (source as NSString).length)
        return regex.firstMatch(in: source, range: range) != nil
    }

    private static func containsTopLevelFuncOrValue(_ source: String) -> Bool {
        // Only column-zero top-level helpers count; indented methods/properties
        // inside a struct/class must not mark the file as a root.
        guard let regex = try? NSRegularExpression(pattern: #"(?m)^(?:@[A-Za-z]+(?:\([^)]*\))?\s+)*(?:(?:public|private|fileprivate|internal|open|static|final|nonisolated)\s+)*(?:func|let|var|subscript|init)\b"#) else { return false }
        let range = NSRange(location: 0, length: (source as NSString).length)
        return regex.firstMatch(in: source, range: range) != nil
    }

    private static func containsIdentifier(_ identifier: String, in text: String) -> Bool {
        guard !identifier.isEmpty else { return false }
        let pattern = "\\b\(NSRegularExpression.escapedPattern(for: identifier))\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.firstMatch(in: text, range: range) != nil
    }
}
