import Foundation

enum ProjectDeviceSupport: String, CaseIterable, Identifiable {
    case phone = "iPhone"
    case pad = "iPad"
    case universal = "iPhone + iPad"

    var id: String { rawValue }

    var family: String {
        switch self {
        case .phone: return "1"
        case .pad: return "2"
        case .universal: return "1,2"
        }
    }
}

struct NewProjectRequest {
    static let defaultVersion = "0.1.0"
    let name: String
    let organization: String
    let minimum: String
    let version: String
    let devices: ProjectDeviceSupport
    let destination: URL

    init(name: String, organization: String, minimum: String, version: String = NewProjectRequest.defaultVersion, devices: ProjectDeviceSupport, destination: URL) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        self.minimum = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        self.version = version.trimmingCharacters(in: .whitespacesAndNewlines)
        self.devices = devices
        self.destination = destination.standardizedFileURL
    }

    var folder: URL { destination.appendingPathComponent(name, isDirectory: true) }
    var project: URL { folder.appendingPathComponent("\(name).xcodeproj", isDirectory: true) }
    var bundleID: String { "\(organization).\(name)" }

    func validationError(fileManager: FileManager = .default, allowExistingFolder: Bool = false) -> String? {
        if name.isEmpty { return "Enter an app name to continue." }
        guard name.range(of: #"^[A-Za-z][A-Za-z0-9]*$"#, options: .regularExpression) != nil else {
            return "Use letters and numbers only, starting with a letter (for example, MyApp)."
        }
        if organization.isEmpty { return "Enter an organization identifier (for example, com.example)." }
        guard organization.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil else {
            return "Use a reverse-DNS identifier such as com.example."
        }
        guard minimum.range(of: #"^[0-9]+\.[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil else {
            return "Enter an iOS version such as 18.0."
        }
        guard version.range(of: #"^[0-9]+\.[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil else {
            return "Enter an initial app version such as 0.1.0, 1.0.0 or 2.1 (MAJOR.MINOR or MAJOR.MINOR.PATCH)."
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return "The selected location is not a folder."
        }
        if !allowExistingFolder, fileManager.fileExists(atPath: folder.path) {
            // Saving the New Project draft into the destination creates
            // <Destination>/<Name>/<Name>.iosproject. That folder only holds
            // our own draft, so creating the app there is safe and preserves it.
            let contents = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            let meaningful = contents.filter { $0 != ".DS_Store" }
            let draftOnly = meaningful.allSatisfy { $0.lowercased().hasSuffix(".iosproject") }
            if !draftOnly {
                return "A folder named \(name) already exists there and contains other files. Choose another name or location."
            }
        }
        return nil
    }
}

struct CreatedProject {
    let folder: URL
    let project: URL
    let scheme: String
}

struct ProjectCreator {
    var log: (String) -> Void = { _ in }

    func create(_ request: NewProjectRequest, generatedFiles: [AgentFile]? = nil, appIconPNG: Data? = nil, allowExistingFolder: Bool = false, permissions: [AppPermission] = [], capabilities: [AppleCapability] = []) throws -> CreatedProject {
        let fm = FileManager.default
        if let issue = request.validationError(fileManager: fm, allowExistingFolder: allowExistingFolder) { throw BuildError(issue) }
        let folderExisted = fm.fileExists(atPath: request.folder.path)
        guard SetupChecker.xcodegenVersion() != nil else {
            throw BuildError("XcodeGen is required to generate the new project. Install it from the Environment panel (or run brew install xcodegen), then try again.")
        }
        let folder = request.folder
        let appFolder = folder.appendingPathComponent(request.name, isDirectory: true)
        let codeFolder = appFolder.appendingPathComponent("App", isDirectory: true)
        let modelsFolder = appFolder.appendingPathComponent("Models", isDirectory: true)
        let viewsFolder = appFolder.appendingPathComponent("Views", isDirectory: true)
        let componentsFolder = appFolder.appendingPathComponent("Components", isDirectory: true)
        let storeFolder = appFolder.appendingPathComponent("Store", isDirectory: true)
        let resourcesFolder = appFolder.appendingPathComponent("Resources", isDirectory: true)
        let assets = resourcesFolder.appendingPathComponent("Assets.xcassets", isDirectory: true)
        let accent = assets.appendingPathComponent("AccentColor.colorset", isDirectory: true)
        do {
            try fm.createDirectory(at: accent, withIntermediateDirectories: true)
            for scaffold in [codeFolder, modelsFolder, viewsFolder, componentsFolder, storeFolder, resourcesFolder] {
                try fm.createDirectory(at: scaffold, withIntermediateDirectories: true)
            }
            // Only a valid, approved 1024×1024 opaque PNG becomes AppIcon.appiconset.
            // When no custom icon is supplied (none selected/generated or an invalid
            // file), the bundled DefaultAppIcon.png is used instead. Only if that
            // resource is unavailable does the asset catalog stay clean with
            // ASSETCATALOG_COMPILER_APPICON_NAME cleared to avoid missing-asset warnings.
            let suppliedIcon: Data? = appIconPNG.flatMap { AppIconGenerator.isUsableIconPNG($0) ? $0 : nil }
            let defaultIcon: Data? = AppIconGenerator.defaultAppIconPNG()
            let usableIcon: Data? = suppliedIcon ?? defaultIcon
            if appIconPNG != nil, suppliedIcon == nil {
                log("App icon: supplied icon was not a valid 1024×1024 opaque PNG — " + (defaultIcon != nil ? "using the bundled default app icon instead.\n" : "keeping the clean asset catalog.\n"))
            } else if suppliedIcon == nil, defaultIcon != nil {
                log("App icon: no icon selected or generated — using the bundled default app icon (DefaultAppIcon.png).\n")
            } else if usableIcon == nil {
                log("App icon: none selected and no bundled default app icon is available — Assets.xcassets left clean with no AppIcon set or icon build setting.\n")
            }
            let sourcePermissions = AppPermission.requiredPermissions(inSource: (generatedFiles ?? []).map(\.contents).joined(separator: "\n"))
            let effectiveCapabilities = AppleCapability.expanded(selected: Set(capabilities))
            let capabilityPermissions = AppleCapability.requiredPermissions(for: effectiveCapabilities)
            let allPermissions = AppPermission.allCases.filter { permissions.contains($0) || sourcePermissions.contains($0) || capabilityPermissions.contains($0) }
            let entitlementDictionary = AppleCapability.entitlementDictionary(for: effectiveCapabilities, bundleID: request.bundleID, organization: request.organization)
            let hasEntitlements = !entitlementDictionary.isEmpty
            let hasWidgetExtension = effectiveCapabilities.contains(.widgets)
            let hasLiveActivities = effectiveCapabilities.contains(.liveActivities)
            let widgetName = AppleCapability.widgetTargetName(for: request.name)
            let widgetEntitlements = AppleCapability.widgetEntitlementDictionary(for: effectiveCapabilities, bundleID: request.bundleID)
            let hasWidgetEntitlements = !widgetEntitlements.isEmpty
            if !effectiveCapabilities.isEmpty {
                log("Capabilities enabled: \(effectiveCapabilities.map(\.displayName).joined(separator: ", "))\n")
            }
            if hasEntitlements {
                let entitlementsURL = appFolder.appendingPathComponent("\(request.name).entitlements")
                try AppleCapability.entitlementPlistData(entitlementDictionary).write(to: entitlementsURL, options: .atomic)
                log("Capabilities: wrote \(request.name)/\(request.name).entitlements — entitlement keys: \(entitlementDictionary.keys.sorted().joined(separator: ", "))\n")
            }
            try write(templateSpec(request, hasIcon: usableIcon != nil, permissions: allPermissions, capabilities: effectiveCapabilities, hasEntitlements: hasEntitlements, hasWidgetExtension: hasWidgetExtension, hasWidgetEntitlements: hasWidgetEntitlements, hasLiveActivities: hasLiveActivities), to: folder.appendingPathComponent("project.yml"))
            if !allPermissions.isEmpty {
                if !sourcePermissions.isEmpty {
                    log("Permissions detected in generated source: \(sourcePermissions.map(\.displayName).joined(separator: ", "))\n")
                }
                log("Permissions added to Info.plist: \(allPermissions.map(\.displayName).joined(separator: ", "))\n")
            }
            try write(gitignore, to: folder.appendingPathComponent(".gitignore"))
            try write(starterApp(request), to: codeFolder.appendingPathComponent("\(request.name)App.swift"))
            try write(contentView(request), to: codeFolder.appendingPathComponent("ContentView.swift"))
            try write(assetsContents, to: assets.appendingPathComponent("Contents.json"))
            try write(accentContents, to: accent.appendingPathComponent("Contents.json"))
            if let usableIcon {
                let iconSet = assets.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
                try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
                try usableIcon.write(to: iconSet.appendingPathComponent(AppIconGenerator.iconFileName), options: .atomic)
                try write(AppIconGenerator.appIconSetContentsJSON(), to: iconSet.appendingPathComponent("Contents.json"))
                log("App icon: wrote AppIcon-1024.png (1024×1024 opaque PNG, iOS 26 rules).\n")
            }
            if hasWidgetExtension {
                let widgetFolder = folder.appendingPathComponent(widgetName, isDirectory: true)
                try fm.createDirectory(at: widgetFolder, withIntermediateDirectories: true)
                try write(widgetStarter(request, liveActivities: hasLiveActivities), to: widgetFolder.appendingPathComponent("\(widgetName).swift"))
                // Latest WidgetKit template includes an asset catalog with
                // AccentColor and WidgetBackground color sets; the target uses
                // ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME.
                let widgetAssets = widgetFolder.appendingPathComponent("Assets.xcassets", isDirectory: true)
                let widgetAccent = widgetAssets.appendingPathComponent("AccentColor.colorset", isDirectory: true)
                let widgetBackground = widgetAssets.appendingPathComponent("WidgetBackground.colorset", isDirectory: true)
                try fm.createDirectory(at: widgetAccent, withIntermediateDirectories: true)
                try fm.createDirectory(at: widgetBackground, withIntermediateDirectories: true)
                try write(assetsContents, to: widgetAssets.appendingPathComponent("Contents.json"))
                try write(emptyColorSetContents, to: widgetAccent.appendingPathComponent("Contents.json"))
                try write(emptyColorSetContents, to: widgetBackground.appendingPathComponent("Contents.json"))
                if hasLiveActivities {
                    // Share the ActivityAttributes type between the app and
                    // the widget extension, matching Apple's ActivityKit pattern.
                    let sharedFolder = folder.appendingPathComponent("Shared", isDirectory: true)
                    try fm.createDirectory(at: sharedFolder, withIntermediateDirectories: true)
                    try write(liveActivityAttributesStarter(request), to: sharedFolder.appendingPathComponent("\(request.name)LiveActivityAttributes.swift"))
                    try write(liveActivityWidgetStarter(request), to: widgetFolder.appendingPathComponent("\(widgetName)LiveActivity.swift"))
                }
                if hasWidgetEntitlements {
                    try AppleCapability.entitlementPlistData(widgetEntitlements).write(to: folder.appendingPathComponent("\(widgetName).entitlements"), options: .atomic)
                }
                log("Capabilities: added WidgetKit app-extension target \(widgetName) with starter files." + (hasLiveActivities ? " Live Activities ActivityKit starter (Shared attributes + Dynamic Island widget)." : "") + "\n")
            }
            if let generatedFiles {
                let root = appFolder.standardizedFileURL.path + "/"
                for file in generatedFiles {
                    let target = appFolder.appendingPathComponent(file.path).standardizedFileURL
                    guard target.path.hasPrefix(root), file.path != "App/\(request.name)App.swift" else {
                        throw BuildError("The model returned an unsafe file path: \(file.path).")
                    }
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(file.contents, to: target)
                }
                log("AI-generated files: \(generatedFiles.map(\.path).joined(separator: ", "))\n")
            }
        } catch {
            // Never leave a half-written folder behind: a retry would otherwise be
            // refused because the app folder already exists.
            if !folderExisted { try? fm.removeItem(at: folder) }
            throw BuildError("Could not write the new project: \(error.localizedDescription)")
        }
        log("$ xcodegen generate\n")
        let generated = SetupChecker.runCommand("/usr/bin/env", ["xcodegen", "generate"], currentDirectory: folder)
        if !generated.output.isEmpty { log(generated.output + "\n") }
        guard generated.succeeded else {
            if !folderExisted { try? fm.removeItem(at: folder) }
            let reason = generated.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "XcodeGen failed."
            throw BuildError("XcodeGen could not generate the project: \(reason)." + (folderExisted ? " The existing folder was kept." : ""))
        }
        guard fm.fileExists(atPath: request.project.path) else {
            if !folderExisted { try? fm.removeItem(at: folder) }
            throw BuildError("XcodeGen finished but \(request.project.lastPathComponent) was not created.")
        }
        return CreatedProject(folder: folder, project: request.project, scheme: request.name)
    }

    /// Validates incremental AI edit files for an existing project: safe
    /// relative `.swift` paths inside the app source folder, no `@main` entry
    /// points, no App entry file replacement, and valid ContentView if present.
    static func validateEditFiles(_ files: [AgentFile], appName: String, sourceRoot: URL) throws -> [AgentFile] {
        let validated = try CodingAgent.validateAdaptFiles(files, appName: appName)
        let rootPath = sourceRoot.standardizedFileURL.path + "/"
        for file in validated {
            let target = sourceRoot.appendingPathComponent(file.path).standardizedFileURL
            guard target.path.hasPrefix(rootPath) else {
                throw BuildError("The model returned an unsafe file path outside the app source folder: \(file.path).")
            }
        }
        return validated
    }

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
            if !usable, let fallback = AppIconGenerator.defaultAppIconPNG(), AppIconGenerator.isUsableIconPNG(fallback) {
                try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
                try fallback.write(to: iconFile, options: .atomic)
                if !fm.fileExists(atPath: iconSet.appendingPathComponent("Contents.json").path) {
                    try AppIconGenerator.appIconSetContentsJSON().write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
                }
                let catalogContents = assets.appendingPathComponent("Contents.json")
                if !fm.fileExists(atPath: catalogContents.path) {
                    try "{\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n".write(to: catalogContents, atomically: true, encoding: .utf8)
                }
                changed = true
                log("App icon: wrote the bundled standard app icon (DefaultAppIcon.png) to \(iconFile.path)\n")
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

    /// Writes the marketing version to project.yml when present, otherwise
    /// updates MARKETING_VERSION in the generated Xcode project's build settings.
    @discardableResult
    static func setMarketingVersion(in folder: URL, xcodeProject: URL?, version: String, log: (String) -> Void = { _ in }) throws -> Bool {
        if FileManager.default.fileExists(atPath: folder.appendingPathComponent("project.yml").path) {
            return try syncMarketingVersion(in: folder, version: version, log: log)
        }
        let fm = FileManager.default
        let xcodeproj = xcodeProject ?? ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" })
        guard let xcodeproj else { return false }
        let pbxURL = xcodeproj.appendingPathComponent("project.pbxproj")
        guard fm.fileExists(atPath: pbxURL.path), var text = try? String(contentsOf: pbxURL, encoding: .utf8) else { return false }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}$"#, options: .regularExpression) != nil else { return false }
        let pattern = #"MARKETING_VERSION\s*=\s*\"?([0-9]+(?:\.[0-9]+){1,2})\"?\s*;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard let first = matches.first else { return false }
        let current = ns.substring(with: first.range(at: 1))
        guard current != trimmed else { return false }
        text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "MARKETING_VERSION = \(trimmed);")
        try text.write(to: pbxURL, atomically: true, encoding: .utf8)
        log("App version: updated project.pbxproj MARKETING_VERSION to \(trimmed) (was \(current)).\n")
        return true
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
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return false }
        let current = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard current != trimmed else { return false }
        let indent = ns.substring(with: match.range(at: 1))
        let replacement = "\(indent)MARKETING_VERSION: \(trimmed)"
        text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        try text.write(to: ymlURL, atomically: true, encoding: .utf8)
        log("App version: kept current version \(trimmed) in project.yml (was \(current)).\n")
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
            let reason = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "XcodeGen failed."
            throw BuildError("XcodeGen could not refresh the Xcode project: \(reason). Your files were restored.")
        }
        return true
    }

    private func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func templateSpec(_ request: NewProjectRequest, hasIcon: Bool = false, permissions: [AppPermission] = [], capabilities: [AppleCapability] = [], hasEntitlements: Bool = false, hasWidgetExtension: Bool = false, hasWidgetEntitlements: Bool = false, hasLiveActivities: Bool = false) -> String {
        let widgetName = AppleCapability.widgetTargetName(for: request.name)
        let appEntitlementsFile = "\(request.name).entitlements"
        var lines = ["name: \(request.name)", "options:"]
        if let xcodeVersion = selectedXcodeVersion() {
            lines.append("  xcodeVersion: \"\(xcodeVersion)\"")
        }
        lines += [
            "  deploymentTarget:",
            "    iOS: \"\(request.minimum)\"",
            "targets:",
            "  \(request.name):",
            "    type: application",
            "    platform: iOS",
        ]
        if hasEntitlements {
            lines += [
                "    sources:",
                "      - path: \(request.name)",
                "        excludes:",
                "          - \(appEntitlementsFile)",
            ]
        } else {
            lines += [
                "    sources:",
                "      - \(request.name)",
            ]
        }
        if hasLiveActivities {
            if let index = lines.lastIndex(of: "          - \(appEntitlementsFile)") {
                lines.insert("      - Shared", at: index + 1)
            } else {
                lines.append("      - Shared")
            }
        }
        if hasWidgetExtension {
            lines += [
                "    dependencies:",
                "      - target: \(widgetName)",
                "        embed: true",
            ]
        }
        lines += [
            "    settings:",
            "      base:",
            "        PRODUCT_BUNDLE_IDENTIFIER: \(request.bundleID)",
            "        PRODUCT_NAME: \(request.name)",
            "        MARKETING_VERSION: \(request.version)",
            "        CURRENT_PROJECT_VERSION: 1",
            "        GENERATE_INFOPLIST_FILE: YES",
            "        INFOPLIST_KEY_CFBundleDisplayName: \(request.name)",
            "        INFOPLIST_KEY_UILaunchScreen_Generation: YES",
            "        INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES",
            "        INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone: \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"",
            "        INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad: \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"",
        ]
        lines += AppPermission.projectYMLSettings(appName: request.name, permissions: permissions)
        // Capability-specific Info.plist keys (for example NSSupportsLiveActivities)
        // are added after the permission keys, without duplicating keys that
        // AppPermission already wrote (e.g. Health share/update descriptions).
        let existingSettingKeys = Set(lines.compactMap { line -> String? in
            guard let key = line.split(separator: ":", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) else { return nil }
            return key.hasPrefix("INFOPLIST_KEY_") ? key : nil
        })
        var seenCapabilityKeys = existingSettingKeys
        for capability in capabilities {
            for line in AppleCapability.projectYMLSettingsLines(for: [capability], appName: request.name) {
                guard let key = line.split(separator: ":", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespaces) else { continue }
                if seenCapabilityKeys.insert(key).inserted {
                    lines.append(line)
                }
            }
        }
        if hasEntitlements {
            lines.append("        CODE_SIGN_ENTITLEMENTS: \(request.name)/\(appEntitlementsFile)")
        }
        lines += [
            "        TARGETED_DEVICE_FAMILY: \"\(request.devices.family)\"",
            "        SWIFT_VERSION: 5.0",
            "        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor",
            "        ASSETCATALOG_COMPILER_APPICON_NAME: \(hasIcon ? "AppIcon" : "\"\"")",
            "        ENABLE_APP_INTENTS_METADATA: NO",
            "    scheme: {}",
        ]
        if hasWidgetExtension {
            lines += [
                "  \(widgetName):",
                "    type: app-extension",
                "    platform: iOS",
                "    sources:",
                "      - \(widgetName)",
            ]
            if hasLiveActivities {
                lines.append("      - Shared")
            }
            lines += [
                "    settings:",
                "      base:",
                "        PRODUCT_BUNDLE_IDENTIFIER: \(AppleCapability.widgetBundleIdentifier(for: request.bundleID))",
                "        PRODUCT_NAME: \(widgetName)",
                "        MARKETING_VERSION: \(request.version)",
                "        CURRENT_PROJECT_VERSION: 1",
                "        SWIFT_VERSION: 5.0",
                "        TARGETED_DEVICE_FAMILY: \"\(request.devices.family)\"",
                "        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor",
                "        ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME: WidgetBackground",
                "        ENABLE_APP_INTENTS_METADATA: NO",
            ]
            if hasWidgetEntitlements {
                lines.append("        CODE_SIGN_ENTITLEMENTS: \(widgetName).entitlements")
            }
            lines += [
                "    info:",
                "      path: \(widgetName)/Info.plist",
                "      properties:",
                "        CFBundleDisplayName: \(request.name) Widget",
                "        CFBundleShortVersionString: $(MARKETING_VERSION)",
                "        CFBundleVersion: $(CURRENT_PROJECT_VERSION)",
                "        NSExtension:",
                "          NSExtensionPointIdentifier: com.apple.widgetkit-extension",
            ]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func selectedXcodeVersion() -> String? {
        let result = SetupChecker.runCommand("/usr/bin/xcodebuild", ["-version"])
        guard result.succeeded,
              let first = result.output.split(whereSeparator: \.isNewline).first.map(String.init),
              first.hasPrefix("Xcode ") else { return nil }
        let version = first.dropFirst("Xcode ".count).trimmingCharacters(in: .whitespaces)
        return version.isEmpty ? nil : version
    }

    private func starterApp(_ request: NewProjectRequest) -> String {
        """
        import SwiftUI

        @main
        struct \(request.name)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """
        + "\n"
    }

    private func widgetStarter(_ request: NewProjectRequest, liveActivities: Bool) -> String {
        let name = request.name
        let widget = AppleCapability.widgetTargetName(for: name)
        let bundleItems = liveActivities
            ? "        \(widget)()\n        \(widget)LiveActivity()"
            : "        \(widget)()"
        return """
        import WidgetKit
        import SwiftUI

        struct \(widget)Entry: TimelineEntry {
            let date: Date
            let greeting: String
        }

        struct \(widget)Provider: TimelineProvider {
            func placeholder(in context: Context) -> \(widget)Entry {
                \(widget)Entry(date: Date(), greeting: "Hello from \(name)!")
            }

            func getSnapshot(in context: Context, completion: @escaping (\(widget)Entry) -> Void) {
                completion(\(widget)Entry(date: Date(), greeting: "Hello from \(name)!"))
            }

            func getTimeline(in context: Context, completion: @escaping (Timeline<\(widget)Entry>) -> Void) {
                let now = Date()
                let entry = \(widget)Entry(date: now, greeting: "Hello from \(name)!")
                let refresh = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
                completion(Timeline(entries: [entry], policy: .after(refresh)))
            }
        }

        struct \(widget)EntryView: View {
            var entry: \(widget)Provider.Entry

            var body: some View {
                VStack(spacing: 8) {
                    Image(systemName: "hand.wave.fill")
                        .font(.title2)
                        .foregroundStyle(.tint)
                    Text(entry.greeting)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(entry.date, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        struct \(widget): Widget {
            let kind: String = "\(widget)"

            var body: some WidgetConfiguration {
                StaticConfiguration(kind: kind, provider: \(widget)Provider()) { entry in
                    if #available(iOS 17.0, *) {
                        \(widget)EntryView(entry: entry)
                            .containerBackground(.fill.tertiary, for: .widget)
                    } else {
                        \(widget)EntryView(entry: entry)
                            .padding()
                            .background()
                    }
                }
                .configurationDisplayName("\(name) Widget")
                .description("A friendly hello and the current time.")
                .supportedFamilies([.systemSmall, .systemMedium])
            }
        }

        @main
        struct \(widget)Bundle: WidgetBundle {
            var body: some Widget {
        \(bundleItems)
            }
        }
        """
        + "\n"
    }

    private func liveActivityAttributesStarter(_ request: NewProjectRequest) -> String {
        let attrs = "\(request.name)LiveActivityAttributes"
        return """
        import ActivityKit
        import Foundation

        struct \(attrs): ActivityAttributes {
            public struct ContentState: Codable, Hashable {
                var title: String
                var detail: String
            }

            var name: String
        }
        """
        + "\n"
    }

    private func liveActivityWidgetStarter(_ request: NewProjectRequest) -> String {
        let name = request.name
        let widget = AppleCapability.widgetTargetName(for: name)
        let attrs = "\(name)LiveActivityAttributes"
        let liveActivity = "\(widget)LiveActivity"
        return """
        import ActivityKit
        import WidgetKit
        import SwiftUI

        struct \(liveActivity): Widget {
            var body: some WidgetConfiguration {
                ActivityConfiguration(for: \(attrs).self) { context in
                    VStack(spacing: 4) {
                        Text(context.attributes.name)
                            .font(.headline)
                        Text(context.state.title)
                            .font(.subheadline)
                        Text(context.state.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .activityBackgroundTint(Color.accentColor.opacity(0.25))
                    .activitySystemActionForegroundColor(Color.primary)
                } dynamicIsland: { context in
                    DynamicIsland {
                        DynamicIslandExpandedRegion(.leading) {
                            Text(context.attributes.name)
                                .font(.caption)
                        }
                        DynamicIslandExpandedRegion(.trailing) {
                            Text(context.state.detail)
                                .font(.caption)
                        }
                        DynamicIslandExpandedRegion(.bottom) {
                            Text(context.state.title)
                                .font(.headline)
                        }
                    } compactLeading: {
                        Image(systemName: "bolt.horizontal.circle")
                    } compactTrailing: {
                        Text(context.state.detail)
                            .font(.caption2)
                    } minimal: {
                        Image(systemName: "bolt.horizontal.circle")
                    }
                }
            }
        }
        """
        + "\n"
    }

    private func contentView(_ request: NewProjectRequest) -> String {
        """
        import SwiftUI

        struct ContentView: View {
            @Environment(\\.horizontalSizeClass) private var horizontalSizeClass

            var body: some View {
                VStack(spacing: 14) {
                    Image(systemName: "swift")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("\(request.name)")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text("Built with SwiftUI")
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: horizontalSizeClass == .regular ? 620 : 520)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .multilineTextAlignment(.center)
            }
        }

        #Preview {
            ContentView()
        }
        """
        + "\n"
    }

    private let emptyColorSetContents = """
    {
      "colors" : [
        {
          "idiom" : "universal"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """

    private let gitignore = """
    .DS_Store
    build/
    DerivedData/
    xcuserdata/
    *.xcuserstate
    """

    private let assetsContents = """
    {
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """

    private let accentContents = """
    {
      "colors" : [
        {
          "color" : {
            "color-space" : "srgb",
            "components" : {
              "alpha" : "1.000",
              "blue" : "0.941",
              "green" : "0.643",
              "red" : "0.369"
            }
          },
          "idiom" : "universal"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """
}
