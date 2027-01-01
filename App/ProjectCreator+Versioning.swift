import Foundation

// Moved from ProjectCreator.swift — same type, split for maintainability.
extension ProjectCreator {
    /// True when project.yml has an empty `ASSETCATALOG_COMPILER_APPICON_NAME`
    /// (older generated projects) or is missing the setting entirely.
    static func appIconSettingNeedsRepair(_ yml: String) -> Bool {
        let pattern = #"(?m)^[ \t]*ASSETCATALOG_COMPILER_APPICON_NAME:[ \t]*(?:\"\"|'')?[ \t]*$"#
        if yml.range(of: #"(?m)^[ \t]*ASSETCATALOG_COMPILER_APPICON_NAME:[ \t]*AppIcon[ \t]*$"#, options: .regularExpression) != nil {
            return false
        }
        if yml.range(of: pattern, options: .regularExpression) != nil { return true }
        return yml.range(of: #"(?m)^[ \t]*ASSETCATALOG_COMPILER_APPICON_NAME:"#, options: .regularExpression) == nil
    }

    /// Ensures project.yml points at the AppIcon asset catalog set. Returns
    /// true when the file was changed (caller regenerates the Xcode project).
    @discardableResult
    static func enableAppIconSetting(in folder: URL, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        let ymlURL = folder.appendingPathComponent("project.yml")
        guard fm.fileExists(atPath: ymlURL.path),
              var text = try? String(contentsOf: ymlURL, encoding: .utf8) else { return false }
        guard appIconSettingNeedsRepair(text) else { return false }
        let emptyPattern = #"(?m)^[ \t]*ASSETCATALOG_COMPILER_APPICON_NAME:[ \t]*(?:\"\"|'')?[ \t]*$"#
        if let range = text.range(of: emptyPattern, options: .regularExpression) {
            text.replaceSubrange(range, with: "        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon")
        } else if let anchor = text.range(of: #"(?m)^[ \t]*ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME:.*$"#, options: .regularExpression) {
            let insertion = "\n        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon"
            text.insert(contentsOf: insertion, at: anchor.upperBound)
        } else if let scheme = text.range(of: #"(?m)^[ \t]*scheme:"#, options: .regularExpression) {
            text.insert(contentsOf: "        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\n", at: scheme.lowerBound)
        } else {
            if !text.hasSuffix("\n") { text += "\n" }
            text += "        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\n"
        }
        try text.write(to: ymlURL, atomically: true, encoding: .utf8)
        log("App icon: enabled ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon in project.yml\n")
        return true
    }

    /// Finds the app's Assets.xcassets (prefers one that already contains an
    /// AppIcon set, then the shallowest path). Build/hidden folders are skipped.
    static func assetsCatalogURL(in folder: URL) -> URL? {
        let fm = FileManager.default
        let skipped: Set<String> = [".build", "build", "DerivedData", ".git"]
        var found: [URL] = []
        if let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                if skipped.contains(name) || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") {
                    enumerator.skipDescendants()
                    continue
                }
                if name == "Assets.xcassets" {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        found.append(url.standardizedFileURL)
                        enumerator.skipDescendants()
                    }
                }
            }
        }
        return found.sorted { a, b in
            let ai = fm.fileExists(atPath: a.appendingPathComponent("AppIcon.appiconset").path)
            let bi = fm.fileExists(atPath: b.appendingPathComponent("AppIcon.appiconset").path)
            if ai != bi { return ai && !bi }
            return a.path.count < b.path.count
        }.first
    }

    /// Repairs icon setup for existing/generated projects loaded into the app:
    /// writes the bundled standard app icon when an AppIcon set is missing or
    /// invalid, and enables ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon in
    /// project.yml when it was cleared/missing. Never touches a valid custom icon.
    @discardableResult
    static func repairAppIconSetup(in folder: URL, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        let ymlURL = folder.appendingPathComponent("project.yml")
        guard fm.fileExists(atPath: ymlURL.path) else { return false }
        var changed = false
        if let assets = assetsCatalogURL(in: folder) {
            let iconSet = assets.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
            let iconFile = iconSet.appendingPathComponent(AppIconGenerator.iconFileName)
            let existing = try? Data(contentsOf: iconFile)
            let usable = existing.map { AppIconGenerator.isUsableIconPNG($0) } ?? false
            if !usable, let existingFile = AppIconGenerator.existingAppIconFile(in: iconSet),
               let existingData = try? Data(contentsOf: existingFile),
               let normalized = try? AppIconGenerator.usableIconPNG(from: existingData) {
                // Never replace a repository's custom icon with the standard
                // fallback just because it uses another filename (AppIcon.png)
                // or an older size/alpha shape. Normalize and keep the artwork.
                try AppIconGenerator.writeIconSet(lightPNG: normalized, to: iconSet)
                let catalogContents = assets.appendingPathComponent("Contents.json")
                if !fm.fileExists(atPath: catalogContents.path) {
                    try "{\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n".write(to: catalogContents, atomically: true, encoding: .utf8)
                }
                changed = true
                if existingFile.standardizedFileURL != iconFile.standardizedFileURL {
                    log("App icon: loaded the existing repository icon \(existingFile.lastPathComponent) as AppIcon-1024.png with Light, Dark and Tinted iOS 26 appearance variants in \(iconSet.path)\n")
                } else {
                    log("App icon: normalized the existing icon \(existingFile.lastPathComponent) to a 1024×1024 opaque AppIcon-1024.png with Light, Dark and Tinted iOS 26 appearance variants in \(iconSet.path)\n")
                }
            } else if !usable, let fallback = AppIconGenerator.defaultAppIconPNG(), AppIconGenerator.isUsableIconPNG(fallback) {
                try AppIconGenerator.writeIconSet(lightPNG: fallback, to: iconSet)
                let catalogContents = assets.appendingPathComponent("Contents.json")
                if !fm.fileExists(atPath: catalogContents.path) {
                    try "{\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n".write(to: catalogContents, atomically: true, encoding: .utf8)
                }
                changed = true
                log("App icon: wrote the bundled standard app icon (DefaultAppIcon.png) with Light, Dark and Tinted iOS 26 appearance variants to \(iconSet.path)\n")
            } else if usable, try AppIconGenerator.ensureIconSetAppearances(in: iconSet) {
                changed = true
                log("App icon: added missing iOS 26 Dark/Tinted appearance variants or Contents.json appearances to \(iconSet.path)\n")
            }
            if fm.fileExists(atPath: iconFile.path) {
                if try enableAppIconSetting(in: folder, log: log) { changed = true }
            }
        } else if try enableAppIconSetting(in: folder, log: log) {
            // No catalog found: only enable the setting if the project already has an icon asset referenced.
            changed = true
        }
        return changed
    }

    static func resolvedXcodeProject(in folder: URL, xcodeProject: URL?) -> URL? {
        let fm = FileManager.default
        if let xcodeProject, xcodeProject.pathExtension.lowercased() == "xcodeproj" { return xcodeProject }
        if let xcodeProject, xcodeProject.pathExtension.lowercased() == "xcworkspace" {
            let sibling = xcodeProject.deletingPathExtension().appendingPathExtension("xcodeproj")
            if fm.fileExists(atPath: sibling.path) { return sibling }
        }
        return (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" }
    }

    /// Writes the marketing version to project.yml when present, otherwise
    /// updates MARKETING_VERSION in the generated Xcode project's build settings.
    @discardableResult
    static func setMarketingVersion(in folder: URL, xcodeProject: URL?, version: String, log: (String) -> Void = { _ in }) throws -> Bool {
        let changed: Bool
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.yml").path) {
            changed = try syncMarketingVersion(in: folder, version: version, log: log)
        } else {
            changed = try setMarketingVersionInPBXProj(in: folder, xcodeProject: xcodeProject, version: version, log: log)
        }
        // The framework carriers must follow the new version as well.
        if let yml = try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8) {
            let build = ProjectVersionResolver.projectYMLVersion(in: yml).build ?? "1"
            _ = ProjectVersionSync.syncFrameworkFiles(
                in: folder,
                appName: UnitTestSupport.projectName(inProjectYML: yml),
                version: ProjectVersionSync.Version(marketing: version, build: build),
                log: log
            )
        }
        return changed
    }

    /// Directly updates every MARKETING_VERSION in project.pbxproj. Used for
    /// projects without project.yml and as a fallback when XcodeGen is not installed.
    @discardableResult
    static func setMarketingVersionInPBXProj(in folder: URL, xcodeProject: URL?, version: String, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        guard let xcodeproj = resolvedXcodeProject(in: folder, xcodeProject: xcodeProject) else { return false }
        let pbxURL = xcodeproj.appendingPathComponent("project.pbxproj")
        guard fm.fileExists(atPath: pbxURL.path), var text = try? String(contentsOf: pbxURL, encoding: .utf8) else { return false }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}$"#, options: .regularExpression) != nil else { return false }
        let pattern = #"MARKETING_VERSION\s*=\s*\"?([0-9]+(?:\.[0-9]+){1,2})\"?\s*;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let oldValues = matches.compactMap { match -> String? in
            match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : nil
        }
        guard !oldValues.isEmpty, oldValues.contains(where: { $0 != trimmed }) else { return false }
        text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "MARKETING_VERSION = \(trimmed);")
        try text.write(to: pbxURL, atomically: true, encoding: .utf8)
        log("App version: updated project.pbxproj MARKETING_VERSION to \(trimmed) (was \(Set(oldValues).sorted().joined(separator: ", "))).\n")
        return true
    }

    /// Synchronizes CURRENT_PROJECT_VERSION in project.yml (all targets).
    @discardableResult
    static func syncBuildNumber(in folder: URL, build: String, log: (String) -> Void = { _ in }) throws -> Bool {
        let trimmed = build.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil else { return false }
        let ymlURL = folder.appendingPathComponent("project.yml")
        guard FileManager.default.fileExists(atPath: ymlURL.path),
              var text = try? String(contentsOf: ymlURL, encoding: .utf8) else { return false }
        let pattern = #"(?m)^([ \t]*)CURRENT_PROJECT_VERSION:[ \t]*"?([^"\n]+?)"?[ \t]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return false }
        let oldValues = matches.compactMap { match -> String? in
            match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        guard oldValues.contains(where: { $0 != trimmed }) else { return false }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let indent = ns.substring(with: match.range(at: 1))
            mutable.replaceCharacters(in: match.range, with: "\(indent)CURRENT_PROJECT_VERSION: \(trimmed)")
        }
        text = mutable as String
        try text.write(to: ymlURL, atomically: true, encoding: .utf8)
        log("Build number: updated project.yml CURRENT_PROJECT_VERSION to \(trimmed) (was \(Set(oldValues).sorted().joined(separator: ", "))).\n")
        return true
    }

    /// Directly updates every CURRENT_PROJECT_VERSION in project.pbxproj. Used
    /// for projects without project.yml and when XcodeGen is not installed.
    @discardableResult
    static func setBuildNumberInPBXProj(in folder: URL, xcodeProject: URL?, build: String, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        guard let xcodeproj = resolvedXcodeProject(in: folder, xcodeProject: xcodeProject) else { return false }
        let pbxURL = xcodeproj.appendingPathComponent("project.pbxproj")
        guard fm.fileExists(atPath: pbxURL.path), var text = try? String(contentsOf: pbxURL, encoding: .utf8) else { return false }
        let trimmed = build.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+$"#, options: .regularExpression) != nil else { return false }
        let pattern = #"CURRENT_PROJECT_VERSION\s*=\s*"?([0-9]+)"?\s*;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        let oldValues = matches.compactMap { match -> String? in
            match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : nil
        }
        guard !oldValues.isEmpty, oldValues.contains(where: { $0 != trimmed }) else { return false }
        text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "CURRENT_PROJECT_VERSION = \(trimmed);")
        try text.write(to: pbxURL, atomically: true, encoding: .utf8)
        log("Build number: updated project.pbxproj CURRENT_PROJECT_VERSION to \(trimmed) (was \(Set(oldValues).sorted().joined(separator: ", "))).\n")
        return true
    }

    static func applyVersionChange(
        in folder: URL,
        xcodeProject: URL?,
        marketingVersion: String?,
        buildNumber: String?,
        log: (String) -> Void
    ) throws -> (changedYML: Bool, changedPBX: Bool, regenerated: Bool) {
        let fm = FileManager.default
        let ymlURL = folder.appendingPathComponent("project.yml")
        var changedYML = false
        var changedPBX = false
        var regenerated = false
        if fm.fileExists(atPath: ymlURL.path) {
            if let buildNumber { changedYML = try syncBuildNumber(in: folder, build: buildNumber, log: log) || changedYML }
            if let marketingVersion { changedYML = try syncMarketingVersion(in: folder, version: marketingVersion, log: log) || changedYML }
            if changedYML {
                regenerated = try regenerateXcodeProject(in: folder, log: log)
            }
        }
        // Also patch project.pbxproj directly when there is no project.yml or
        // when XcodeGen is unavailable (regenerateXcodeProject returned false).
        if let buildNumber { changedPBX = try setBuildNumberInPBXProj(in: folder, xcodeProject: xcodeProject, build: buildNumber, log: log) || changedPBX }
        if let marketingVersion { changedPBX = try setMarketingVersionInPBXProj(in: folder, xcodeProject: xcodeProject, version: marketingVersion, log: log) || changedPBX }
        // Keep the framework carriers (Godot export preset + project.godot,
        // Capacitor package.json, Tauri Cargo.toml + tauri.conf.json) on the
        // same version as the project, so the app never reports a version the
        // project does not have.
        if let marketingVersion {
            _ = ProjectVersionSync.syncFrameworkFiles(
                in: folder,
                appName: UnitTestSupport.projectName(inProjectYML: (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""),
                version: ProjectVersionSync.Version(
                    marketing: marketingVersion,
                    build: buildNumber ?? ProjectVersionSync.canonical(in: folder)?.build ?? "1"
                ),
                log: log
            )
        }
        return (changedYML, changedPBX, regenerated)
    }

    /// Increments CURRENT_PROJECT_VERSION by one, updating project.yml and
    /// regenerating the Xcode project (or project.pbxproj when no project.yml).
    @discardableResult
    static func bumpBuildNumber(in folder: URL, xcodeProject: URL? = nil, log: (String) -> Void = { _ in }) throws -> ProjectVersionUpdate {
        guard let previous = ProjectVersionSync.canonical(in: folder, xcodeProject: xcodeProject) else {
            throw BuildError("Could not read MARKETING_VERSION and CURRENT_PROJECT_VERSION from project.yml or the Xcode project. Open the project once, then try again.")
        }
        let previousInfo = ProjectVersionInfo(marketingVersion: previous.marketing, buildNumber: previous.build)
        guard let currentBuild = Int(previous.build), currentBuild >= 0 else {
            throw BuildError("The current build number \(previous.build) is not a number, so it cannot be incremented.")
        }
        let updatedBuild = String(currentBuild + 1)
        let applied = try applyVersionChange(in: folder, xcodeProject: xcodeProject, marketingVersion: nil, buildNumber: updatedBuild, log: log)
        guard applied.changedYML || applied.changedPBX else {
            throw BuildError("Could not update CURRENT_PROJECT_VERSION — no CURRENT_PROJECT_VERSION setting was found in project.yml or project.pbxproj.")
        }
        let updated = ProjectVersionSync.canonical(in: folder, xcodeProject: xcodeProject).map { ProjectVersionInfo(marketingVersion: $0.marketing, buildNumber: $0.build) } ?? ProjectVersionInfo(marketingVersion: previousInfo.marketingVersion, buildNumber: updatedBuild)
        log("Build number bumped: \(previous.build) → \(updated.buildNumber).\n")
        return ProjectVersionUpdate(previous: previousInfo, updated: updated, changedProjectYML: applied.changedYML, changedXcodeProject: applied.regenerated || applied.changedPBX, regeneratedXcodeProject: applied.regenerated)
    }

    /// Bumps MARKETING_VERSION by patch, minor or major, updating project.yml
    /// and regenerating the Xcode project (or project.pbxproj when absent).
    @discardableResult
    static func bumpMarketingVersion(in folder: URL, xcodeProject: URL? = nil, bump: ProjectVersionBump, log: (String) -> Void = { _ in }) throws -> ProjectVersionUpdate {
        guard let previousCanonical = ProjectVersionSync.canonical(in: folder, xcodeProject: xcodeProject) else {
            throw BuildError("Could not read MARKETING_VERSION and CURRENT_PROJECT_VERSION from project.yml or the Xcode project. Open the project once, then try again.")
        }
        let previous = ProjectVersionInfo(marketingVersion: previousCanonical.marketing, buildNumber: previousCanonical.build)
        let nextVersion = ProjectVersionResolver.bump(previous.marketingVersion, by: bump)
        guard nextVersion != previous.marketingVersion else {
            throw BuildError("The current app version \(previous.marketingVersion) cannot be bumped by \(bump.label).")
        }
        let applied = try applyVersionChange(in: folder, xcodeProject: xcodeProject, marketingVersion: nextVersion, buildNumber: nil, log: log)
        guard applied.changedYML || applied.changedPBX else {
            throw BuildError("Could not update MARKETING_VERSION — no MARKETING_VERSION setting was found in project.yml or project.pbxproj.")
        }
        let updated = ProjectVersionSync.canonical(in: folder, xcodeProject: xcodeProject).map { ProjectVersionInfo(marketingVersion: $0.marketing, buildNumber: $0.build) } ?? ProjectVersionInfo(marketingVersion: nextVersion, buildNumber: previous.buildNumber)
        log("App version bumped: \(previous.marketingVersion) → \(updated.marketingVersion) (\(bump.label)).\n")
        return ProjectVersionUpdate(previous: previous, updated: updated, changedProjectYML: applied.changedYML, changedXcodeProject: applied.regenerated || applied.changedPBX, regeneratedXcodeProject: applied.regenerated)
    }

    /// Synchronizes project.yml MARKETING_VERSION to the project's current
    /// version (read from the existing Xcode project / loaded project) so an
    /// XcodeGen regeneration never downgrades it to a stale 0.1.0.
    @discardableResult
    static func syncMarketingVersion(in folder: URL, version: String, log: (String) -> Void = { _ in }) throws -> Bool {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}$"#, options: .regularExpression) != nil else { return false }
        let ymlURL = folder.appendingPathComponent("project.yml")
        guard FileManager.default.fileExists(atPath: ymlURL.path),
              var text = try? String(contentsOf: ymlURL, encoding: .utf8) else { return false }
        let pattern = #"(?m)^([ \t]*)MARKETING_VERSION:[ \t]*"?([^"\n]+?)"?[ \t]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return false }
        let currentValues = matches.compactMap { match -> String? in
            match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound ? ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        guard currentValues.contains(where: { $0 != trimmed }) else { return false }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            let indent = ns.substring(with: match.range(at: 1))
            mutable.replaceCharacters(in: match.range, with: "\(indent)MARKETING_VERSION: \(trimmed)")
        }
        text = mutable as String
        try text.write(to: ymlURL, atomically: true, encoding: .utf8)
        log("App version: kept current version \(trimmed) in project.yml (was \(Set(currentValues).sorted().joined(separator: ", "))).\n")
        return true
    }

    /// Runs `xcodegen generate` when the project has a `project.yml`, so newly
    /// added Swift files are picked up by the `.xcodeproj`. Returns true when
    /// XcodeGen ran. Throws when generation fails so the caller can roll back.
    @discardableResult
    static func regenerateXcodeProject(in folder: URL, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.appendingPathComponent("project.yml").path) else { return false }
        guard SetupChecker.xcodegenVersion() != nil else {
            log("XcodeGen is not installed — source files were updated, but new files may need to be added to the Xcode project manually.")
            return false
        }
        log("$ xcodegen generate")
        let result = SetupChecker.runCommand("/usr/bin/env", ["xcodegen", "generate"], currentDirectory: folder)
        if !result.output.isEmpty { log(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard result.succeeded else {
            let reason = xcodegenFailureReason(from: result.output)
            throw BuildError("XcodeGen could not refresh the Xcode project: \(reason). Your files were restored.")
        }
        return true
    }

    /// Turns raw XcodeGen output into a readable error reason. XcodeGen often
    /// ends with an indented caret line (`^`) pointing at the offending YAML
    /// column, which used to leave the error message blank.
    static func xcodegenFailureReason(from output: String) -> String {
        let rawLines = output.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
        let useful = rawLines.filter { line in
            guard !line.isEmpty else { return false }
            let stripped = line.filter { $0 != " " && $0 != "\t" }
            if stripped.isEmpty { return false }
            if stripped.allSatisfy({ $0 == "^" || $0 == "~" || $0 == "|" }) { return false }
            return true
        }
        let errorLines = useful.filter { line in
            line.localizedCaseInsensitiveContains("error:") || line.localizedCaseInsensitiveContains("failed") || line.localizedCaseInsensitiveContains("Decoding failed")
        }
        var chosen = errorLines.isEmpty ? Array(useful.suffix(2)) : Array(errorLines.suffix(2))
        if chosen.isEmpty { chosen = ["XcodeGen failed."] }
        // Include the offending YAML line immediately after a parser error when available.
        if let lastErrorIndex = useful.lastIndex(where: { $0.localizedCaseInsensitiveContains("error:") || $0.localizedCaseInsensitiveContains("Parsing project spec failed") }),
           lastErrorIndex + 1 < useful.count,
           !chosen.contains(useful[lastErrorIndex + 1]) {
            chosen.append(useful[lastErrorIndex + 1])
        }
        let message = chosen.joined(separator: " · ")
        return message.count > 500 ? String(message.prefix(500)) + "…" : message
    }
}
