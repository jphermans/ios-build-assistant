import Foundation

struct NewProjectRequest {
    static let defaultVersion = "0.1.0"
    let name: String
    let organization: String
    let minimum: String
    let version: String
    let devices: ProjectDeviceSupport
    let destination: URL
    /// Chosen at project creation: include entitlement-backed capabilities
    /// (iCloud, Push, App Groups, …) and preserve their entitlements for
    /// real-device builds instead of falling back to standard signing.
    let extraSigning: Bool
    /// Optional Apple Developer Team ID saved into project.yml for device builds.
    let teamID: String
    /// Include an optional `<AppName>Tests` Swift Testing unit-test target.
    let includeTests: Bool
    /// Optional framework plugin (`webview`, `capacitor`) selected in Advanced settings.
    let frameworkPluginID: String?
    /// Native device plugins selected for the framework plugin.
    let devicePluginIDs: [String]
    /// Adds iPhone Duo foldable support through @erkamyaman/capacitor-foldable
    /// (Capacitor only): npm dependency, FoldableBridgeViewController, foldable.css/js.
    let iphoneDuo: Bool

    init(name: String, organization: String, minimum: String, version: String = NewProjectRequest.defaultVersion, devices: ProjectDeviceSupport, destination: URL, extraSigning: Bool = false, teamID: String = "", includeTests: Bool = false, frameworkPluginID: String? = nil, devicePluginIDs: [String] = [], iphoneDuo: Bool = false) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.organization = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        self.minimum = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        self.version = version.trimmingCharacters(in: .whitespacesAndNewlines)
        self.devices = devices
        self.destination = destination.standardizedFileURL
        self.extraSigning = extraSigning
        self.teamID = teamID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.includeTests = includeTests
        self.frameworkPluginID = FrameworkCatalog.plugin(id: frameworkPluginID) != nil ? frameworkPluginID : nil
        self.devicePluginIDs = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs, frameworkID: self.frameworkPluginID)
        self.iphoneDuo = self.frameworkPluginID == FrameworkSupport.capacitorID && iphoneDuo
    }

    /// Files/folders the app itself writes into a not-yet-created project
    /// folder (Agent Terminal session, transcript, project instructions,
    /// context digest, backups). They never count as "other files" when the
    /// New Project agent has prepared the folder before scaffolding.
    static let managedBookkeepingEntries: Set<String> = [".DS_Store", ".iosbuildassistant", ".iosbuildassistant-backups"]

    /// Folder entries that are not app-managed bookkeeping. `.iosproject`
    /// drafts are included (and handled separately as draft-only).
    static func meaningfulContents(of folder: URL, fileManager: FileManager = .default) -> [String] {
        let contents = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return contents.filter { !managedBookkeepingEntries.contains($0) }
    }

    /// Cleans up after a failed or cancelled Create with AI/Project attempt.
    /// - A folder the app created only for this attempt is removed entirely,
    ///   even when the coding agent already wrote framework files into it.
    /// - An already-existing folder (draft and/or app-managed bookkeeping only)
    ///   keeps its original entries and loses whatever the attempt added, so a
    ///   retry is not refused with "contains other files".
    static func cleanupFailedCreate(at folder: URL, existedBefore: Bool, originalEntries: [String]?, fileManager: FileManager = .default) {
        if !existedBefore {
            try? fileManager.removeItem(at: folder)
            return
        }
        guard let originalEntries else { return }
        let keep = Set(originalEntries)
        let current = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        for entry in current where !keep.contains(entry) {
            try? fileManager.removeItem(at: folder.appendingPathComponent(entry))
        }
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
        guard teamID.isEmpty || teamID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            return "Extra signing Team ID must be exactly 10 uppercase letters or digits."
        }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: destination.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return "The selected location is not a folder."
        }
        if !allowExistingFolder, fileManager.fileExists(atPath: folder.path) {
            // Saving the New Project draft into the destination creates
            // <Destination>/<Name>/<Name>.iosproject. Creating with AI also
            // prepares the folder for the Agent Terminal (transcript and
            // approvals live in .iosbuildassistant/). A folder that holds only
            // our own draft and/or app-managed bookkeeping is safe to use and
            // keeps those entries.
            let meaningful = Self.meaningfulContents(of: folder, fileManager: fileManager)
            let draftOnly = meaningful.allSatisfy { $0.lowercased().hasSuffix(".iosproject") }
            if !draftOnly {
                return "A folder named \(name) already exists there and contains other files (for example files left behind by an unfinished Create). Choose another name or location, or use Clean Folder… at the bottom of New Project to remove them first."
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

    func create(_ request: NewProjectRequest, generatedFiles: [AgentFile]? = nil, appIconPNG: Data? = nil, allowExistingFolder: Bool = false, permissions: [AppPermission] = [], capabilities: [AppleCapability] = [], packages: [SwiftPackageDependency] = [], lottieFiles: [LottieAnimationUpload] = [], developerIdentity: DeveloperIdentity? = nil, frameworkPluginID: String? = nil, devicePluginIDs: [String]? = nil, iphoneDuo: Bool? = nil) throws -> CreatedProject {
        let fm = FileManager.default
        if let issue = request.validationError(fileManager: fm, allowExistingFolder: allowExistingFolder) { throw BuildError(issue) }
        let frameworkID = frameworkPluginID.flatMap { FrameworkCatalog.plugin(id: $0) != nil ? $0 : nil } ?? request.frameworkPluginID
        let selectedDevicePlugins = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs ?? request.devicePluginIDs, frameworkID: frameworkID)
        let iphoneDuoEnabled = (iphoneDuo ?? request.iphoneDuo) && frameworkID == FrameworkSupport.capacitorID
        if let frameworkID {
            let report = FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: request.minimum)
            if !report.ready {
                let pluginName = FrameworkCatalog.plugin(id: frameworkID)?.name ?? frameworkID
                throw BuildError("Missing requirements for \(pluginName): \(report.summaryText). Install the missing tools in Settings → Frameworks, or choose another framework.")
            }
        }
        let folderExisted = fm.fileExists(atPath: request.folder.path)
        // Keep an existing folder with real user files (and drafts) on failure;
        // a folder that only holds app-managed bookkeeping from the New Project
        // agent is cleaned up like a freshly created one.
        let preexistingUserContent = folderExisted && NewProjectRequest.meaningfulContents(of: request.folder).contains { !$0.lowercased().hasSuffix(".iosproject") }
        let keepFolderOnFailure = folderExisted && preexistingUserContent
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
        let testsFolderName = UnitTestSupport.testTargetName(for: request.name)
        let testsFolder = folder.appendingPathComponent(testsFolderName, isDirectory: true)
        let generatedTestFiles = (generatedFiles ?? []).filter { UnitTestSupport.isTestFilePath($0.path, appName: request.name) }
        let includeTests = request.includeTests || !generatedTestFiles.isEmpty
        do {
            try fm.createDirectory(at: accent, withIntermediateDirectories: true)
            for scaffold in [codeFolder, modelsFolder, viewsFolder, componentsFolder, storeFolder, resourcesFolder] {
                try fm.createDirectory(at: scaffold, withIntermediateDirectories: true)
            }
            if includeTests {
                try fm.createDirectory(at: testsFolder, withIntermediateDirectories: true)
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
            let expandedRequested = AppleCapability.expanded(selected: Set(capabilities))
            let skippedExtraCapabilities = request.extraSigning ? [] : expandedRequested.filter(\.requiresExtraSigning)
            let requestedCapabilities = expandedRequested.filter { capability in !skippedExtraCapabilities.contains(capability) }
            let capabilityPermissions = AppleCapability.requiredPermissions(for: requestedCapabilities)
            let frameworkPermissions = FrameworkSupport.requiredPermissions(frameworkID: frameworkID, devicePluginIDs: selectedDevicePlugins)
            let allPermissions = AppPermission.allCases.filter { permissions.contains($0) || sourcePermissions.contains($0) || capabilityPermissions.contains($0) || frameworkPermissions.contains($0) }
            let effectiveCapabilities = AppleCapability.effective(selected: Set(requestedCapabilities), permissions: allPermissions)
            if !skippedExtraCapabilities.isEmpty {
                log("Extra signing: off — skipped capabilities that need extra signing: \(skippedExtraCapabilities.map(\.displayName).joined(separator: ", ")).\n")
            } else if request.extraSigning {
                log("Extra signing: on — entitlement-backed capabilities are included and kept for real-device builds" + (request.teamID.isEmpty ? " (Xcode default team).\n" : " (Team \(request.teamID)).\n"))
            }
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
            let validPackages = SwiftPackageDependency.merged(packages)
            if !validPackages.isEmpty {
                log("SPM packages added to project.yml: \(validPackages.map { "\($0.name) (\($0.productName)) from \($0.fromVersion)" }.joined(separator: ", "))\n")
            }
            if !lottieFiles.isEmpty {
                let lottiePreset = validPackages.contains { $0.productName.caseInsensitiveCompare("Lottie") == .orderedSame || $0.name.lowercased() == "lottie" }
                if lottiePreset {
                    for file in lottieFiles {
                        let destination = try file.write(to: resourcesFolder)
                        log("Lottie animation: wrote \(file.resourcePath) (\(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))) — bundled as an app resource and referenced by the AI prompt.\n")
                        _ = destination
                    }
                } else {
                    log("Lottie upload skipped: select the Lottie SPM package to include uploaded animations.\n")
                }
            }
            try write(templateSpec(request, hasIcon: usableIcon != nil, permissions: allPermissions, capabilities: effectiveCapabilities, hasEntitlements: hasEntitlements, hasWidgetExtension: hasWidgetExtension, hasWidgetEntitlements: hasWidgetEntitlements, hasLiveActivities: hasLiveActivities, packages: validPackages, includeTests: includeTests, frameworkID: frameworkID, devicePluginIDs: selectedDevicePlugins), to: folder.appendingPathComponent("project.yml"))
            if !allPermissions.isEmpty {
                if !sourcePermissions.isEmpty {
                    log("Permissions detected in generated source: \(sourcePermissions.map(\.displayName).joined(separator: ", "))\n")
                }
                log("Permissions added to Info.plist: \(allPermissions.map(\.displayName).joined(separator: ", "))\n")
            }
            let gitignoreText = frameworkID == FrameworkSupport.capacitorID
                ? gitignore + "\n# Node / Capacitor\nnode_modules/\nios/App/CapApp-SPM/symlinks/\nios/App/CapApp-SPM/.swiftpm/\nios/App/App/public/\n"
                : (frameworkID == FrameworkSupport.tauriID
                    ? gitignore + "\n# Tauri\nsrc-tauri/target/\nRustLib/\n"
                    : (frameworkID == FrameworkSupport.godotID
                        ? gitignore + "\n# Godot 4\ngodot/.godot/\nios-export/\n"
                        : gitignore))
            try write(gitignoreText, to: folder.appendingPathComponent(".gitignore"))
            let webStarter = frameworkID.map { FrameworkScaffold.starterWebFiles(appName: request.name, frameworkID: $0, iphoneDuo: iphoneDuoEnabled) } ?? []
            if let frameworkID {
                for file in FrameworkScaffold.starterSwiftFiles(request: request, frameworkID: frameworkID, devicePluginIDs: selectedDevicePlugins, iphoneDuo: iphoneDuoEnabled) {
                    let target = appFolder.appendingPathComponent(file.path)
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(file.contents, to: target)
                }
                for file in webStarter {
                    let target = appFolder.appendingPathComponent(file.path)
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(file.contents, to: target)
                }
                let pluginName = FrameworkCatalog.plugin(id: frameworkID)?.name ?? frameworkID
                let frameworkLayoutLog: String
                if FrameworkSupport.isGodot(frameworkID) {
                    frameworkLayoutLog = "wrote thin Swift host and godot/ Godot 4 project"
                } else if frameworkID == FrameworkSupport.tauriID {
                    frameworkLayoutLog = "wrote thin Swift bridge, dist/ frontend and src-tauri/ Rust core"
                } else if frameworkID == FrameworkSupport.capacitorID {
                    frameworkLayoutLog = "wrote thin Swift bridge and www/ starter"
                } else {
                    frameworkLayoutLog = "wrote thin Swift bridge and www/ starter"
                }
                log("Framework plugin: \(pluginName) — \(frameworkLayoutLog)\(selectedDevicePlugins.isEmpty ? "" : " with native device plugins: \(selectedDevicePlugins.joined(separator: ", "))")\(iphoneDuoEnabled ? " + iPhone Duo foldable support (@erkamyaman/capacitor-foldable, FoldableBridgeViewController, www/foldable.css + foldable.js)" : "").\n")
                if frameworkID == FrameworkSupport.capacitorID {
                    try FrameworkScaffold.writeCapacitorProjectFiles(folder: folder, request: request, devicePluginIDs: selectedDevicePlugins, iphoneDuo: iphoneDuoEnabled, webFiles: webStarter, log: log)
                }
                if frameworkID == FrameworkSupport.tauriID {
                    try FrameworkScaffold.writeTauriProjectFiles(appFolder: appFolder, request: request, devicePluginIDs: selectedDevicePlugins, webFiles: webStarter, iconPNG: usableIcon, log: log)
                }
                if frameworkID == FrameworkSupport.godotID {
                    try FrameworkScaffold.writeGodotProjectFiles(appFolder: appFolder, request: request, devicePluginIDs: selectedDevicePlugins, log: log)
                }
                let webRootFolder = appFolder.appendingPathComponent(FrameworkSupport.webRoot(for: frameworkID), isDirectory: true)
                if let developerIdentity, developerIdentity.isAvailable {
                    try fm.createDirectory(at: webRootFolder, withIntermediateDirectories: true)
                    if let logoPNG = developerIdentity.logoPNG, !logoPNG.isEmpty {
                        try logoPNG.write(to: webRootFolder.appendingPathComponent("DeveloperLogo.png"), options: .atomic)
                        log("Developer identity: bundled \(FrameworkSupport.webRoot(for: frameworkID))/DeveloperLogo.png for the web app.\n")
                    }
                    if developerIdentity.hasName {
                        log("Developer identity: web UI credit for \"\(developerIdentity.name)\" included in the prompt.\n")
                    }
                }
            } else {
                try write(starterApp(request), to: codeFolder.appendingPathComponent("\(request.name)App.swift"))
                try write(contentView(request, developerIdentity: developerIdentity), to: codeFolder.appendingPathComponent("ContentView.swift"))
            }
            try write(assetsContents, to: assets.appendingPathComponent("Contents.json"))
            try write(accentContents, to: accent.appendingPathComponent("Contents.json"))
            if let usableIcon {
                let iconSet = assets.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
                _ = try AppIconGenerator.writeIconSet(lightPNG: usableIcon, to: iconSet)
                log("App icon: wrote AppIcon-1024.png (1024×1024 opaque PNG, iOS 26 rules) with Light, Dark and Tinted appearance variants (AppIcon-1024-dark.png, AppIcon-1024-tinted.png) and Contents.json.\n")
                // The Godot iOS export validates every icon slot; write the
                // matching set into godot/icons/ from this same icon so the
                // first build can export without repair.
                if frameworkPluginID == FrameworkSupport.godotID {
                    let godotDir = appFolder.appendingPathComponent(FrameworkSupport.godotRoot, isDirectory: true)
                    if fm.fileExists(atPath: godotDir.appendingPathComponent("export_presets.cfg").path) {
                        GodotProjectFiles.ensureExportIcons(godotDir: godotDir, appName: request.name, appIconPNG: usableIcon, log: log)
                    }
                }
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
            if includeTests && generatedTestFiles.isEmpty {
                let existingTests = (try? fm.contentsOfDirectory(at: testsFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.contains { $0.pathExtension.lowercased() == "swift" } ?? false
                if !existingTests {
                    let starterURL = testsFolder.appendingPathComponent("\(testsFolderName).swift")
                    try write(UnitTestSupport.starterTestFile(appName: request.name), to: starterURL)
                    log("Unit tests: created starter test file \(testsFolderName)/\(starterURL.lastPathComponent) (Swift Testing).\n")
                }
            }
            if let generatedFiles {
                let root = appFolder.standardizedFileURL.path + "/"
                let projectRoot = folder.standardizedFileURL.path + "/"
                let testsPrefix = "\(testsFolderName)/"
                for file in generatedFiles {
                    if file.path.hasPrefix(testsPrefix) {
                        if let issue = UnitTestSupport.testPathValidationError(file.path, appName: request.name) {
                            throw BuildError(issue)
                        }
                        let target = folder.appendingPathComponent(file.path).standardizedFileURL
                        guard target.path.hasPrefix(projectRoot) else {
                            throw BuildError("The model returned an unsafe test file path: \(file.path).")
                        }
                        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try write(file.contents, to: target)
                        continue
                    }
                    let target = appFolder.appendingPathComponent(file.path).standardizedFileURL
                    var allowed = target.path.hasPrefix(root) && file.path != "App/\(request.name)App.swift"
                    if let frameworkID {
                        allowed = allowed && FrameworkSupport.isAllowedPlaygroundPath(file.path, appName: request.name, frameworkID: frameworkID)
                    }
                    guard allowed else {
                        throw BuildError("The model returned an unsafe file path: \(file.path).")
                    }
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(file.contents, to: target)
                }
                log("AI-generated files: \(generatedFiles.map(\.path).joined(separator: ", "))\n")
            }
            // Capacitor bundles ios/App/App/public; mirror the final www/ there so
            // the generated web app is present even before the next `cap sync ios`.
            if frameworkID == FrameworkSupport.capacitorID {
                let www = appFolder.appendingPathComponent("www", isDirectory: true)
                let publicDir = folder.appendingPathComponent("ios/App/App/public", isDirectory: true)
                if fm.fileExists(atPath: www.path) {
                    if fm.fileExists(atPath: publicDir.path) {
                        try? fm.removeItem(at: publicDir)
                    }
                    try fm.createDirectory(at: publicDir.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.copyItem(at: www, to: publicDir)
                }
            }
            if let developerIdentity, developerIdentity.isAvailable {
                try writeDeveloperIdentity(developerIdentity, appFolder: appFolder, assets: assets)
            }
            // Capability integration starter code lives in the app target so the
            // selected services are visible in the generated Swift code (not only
            // in entitlements/project.yml) and compile immediately.
            let capabilityScaffold = capabilityStarterFiles(request, capabilities: effectiveCapabilities)
            if !capabilityScaffold.isEmpty {
                let capabilitiesFolder = appFolder.appendingPathComponent("Capabilities", isDirectory: true)
                try fm.createDirectory(at: capabilitiesFolder, withIntermediateDirectories: true)
                for file in capabilityScaffold {
                    try write(file.contents, to: capabilitiesFolder.appendingPathComponent(file.name))
                }
                log("Capabilities: wrote Capabilities/ starter Swift code — \(capabilityScaffold.map(\.name).joined(separator: ", "))\n")
            }
        } catch {
            // Never leave a half-written folder behind: a retry would otherwise be
            // refused because the app folder already exists.
            if !keepFolderOnFailure { try? fm.removeItem(at: folder) }
            throw BuildError("Could not write the new project: \(error.localizedDescription)")
        }
        // One version for the whole project: the framework carriers (Godot
        // export preset + project.godot, Capacitor package.json, Tauri
        // Cargo.toml + tauri.conf.json) carry the same version as project.yml.
        _ = ProjectVersionSync.syncFrameworkFiles(
            in: folder,
            appName: request.name,
            version: ProjectVersionSync.Version(marketing: request.version, build: "1"),
            log: log
        )
        log("$ xcodegen generate\n")
        let generated = SetupChecker.runCommand("/usr/bin/env", ["xcodegen", "generate"], currentDirectory: folder)
        if !generated.output.isEmpty { log(generated.output + "\n") }
        guard generated.succeeded else {
            if !keepFolderOnFailure { try? fm.removeItem(at: folder) }
            let reason = ProjectCreator.xcodegenFailureReason(from: generated.output)
            throw BuildError("XcodeGen could not generate the project: \(reason)." + (keepFolderOnFailure ? " The existing folder was kept." : ""))
        }
        guard fm.fileExists(atPath: request.project.path) else {
            if !keepFolderOnFailure { try? fm.removeItem(at: folder) }
            throw BuildError("XcodeGen finished but \(request.project.lastPathComponent) was not created.")
        }
        let gitMessage = generatedFiles == nil ? "Create Project" : "Create with AI"
        if LocalGitHistory.initializeAndCommit(folder: folder, message: gitMessage) {
            log("Git: initialized local repository and committed — \(gitMessage)\n")
        } else if LocalGitHistory.gitAvailable && LocalGitHistory.hasGitRepository(folder) {
            log("Git: local repository already has no new changes to commit.\n")
        }
        return CreatedProject(folder: folder, project: request.project, scheme: request.name)
    }

    /// Validates incremental AI edit files for an existing project: safe
    /// relative `.swift` paths inside the app source folder, no `@main` entry
    /// points, no App entry file replacement, and valid ContentView if present.
    static func validateEditFiles(_ files: [AgentFile], appName: String, sourceRoot: URL, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        let validated = try CodingAgent.validateAdaptFiles(files, appName: appName, frameworkPluginID: frameworkPluginID)
        let rootPath = sourceRoot.standardizedFileURL.path + "/"
        let projectRoot = sourceRoot.deletingLastPathComponent().standardizedFileURL
        let projectRootPath = projectRoot.path + "/"
        let testsPrefix = UnitTestSupport.testTargetName(for: appName) + "/"
        for file in validated {
            if file.path.hasPrefix(testsPrefix) {
                if let issue = UnitTestSupport.testPathValidationError(file.path, appName: appName) {
                    throw BuildError(issue)
                }
                let target = projectRoot.appendingPathComponent(file.path).standardizedFileURL
                guard target.path.hasPrefix(projectRootPath) else {
                    throw BuildError("The model returned an unsafe test file path: \(file.path).")
                }
            } else {
                let target = sourceRoot.appendingPathComponent(file.path).standardizedFileURL
                guard target.path.hasPrefix(rootPath) else {
                    throw BuildError("The model returned an unsafe file path outside the app source folder: \(file.path).")
                }
            }
        }
        return validated
    }

    /// Ensures an existing project has a `<AppName>Tests` bundle.unit-test
    /// target wired into the app scheme's Test action, plus a starter Swift
    /// Testing file when the tests folder is empty. Returns true when project.yml
    /// or the tests folder changed (caller should regenerate the Xcode project).
    @discardableResult
    static func repairOrEnsureTestTarget(in folder: URL, appName: String? = nil, log: (String) -> Void = { _ in }) throws -> Bool {
        let fm = FileManager.default
        let ymlURL = folder.appendingPathComponent("project.yml")
        guard fm.fileExists(atPath: ymlURL.path),
              let yml = try? String(contentsOf: ymlURL, encoding: .utf8) else { return false }
        let resolvedName = {
            let candidate = appName ?? UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
            return candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        let safeName = resolvedName.isEmpty ? folder.lastPathComponent : resolvedName
        let testsName = UnitTestSupport.testTargetName(for: safeName)
        let bundleID = UnitTestSupport.bannerString(inProjectYML: yml, key: "PRODUCT_BUNDLE_IDENTIFIER") ?? "com.example.\(safeName)"
        let version = UnitTestSupport.bannerString(inProjectYML: yml, key: "MARKETING_VERSION") ?? NewProjectRequest.defaultVersion
        let family = (UnitTestSupport.bannerString(inProjectYML: yml, key: "TARGETED_DEVICE_FAMILY") ?? "1,2").replacingOccurrences(of: "\"", with: "")
        let updated = UnitTestSupport.addingTestTarget(toProjectYML: yml, appName: safeName, bundleID: bundleID, version: version, devicesFamily: family)
        var changed = false
        if updated != yml {
            try updated.write(to: ymlURL, atomically: true, encoding: .utf8)
            changed = true
            log("Unit tests: added \(testsName) bundle.unit-test target and scheme test action to project.yml.\n")
        }
        let testsFolder = folder.appendingPathComponent(testsName, isDirectory: true)
        if !fm.fileExists(atPath: testsFolder.path) {
            try fm.createDirectory(at: testsFolder, withIntermediateDirectories: true)
            changed = true
        }
        let hasSwiftTests = ((try? fm.contentsOfDirectory(at: testsFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []).contains { $0.pathExtension.lowercased() == "swift" }
        if !hasSwiftTests {
            let starterURL = testsFolder.appendingPathComponent("\(testsName).swift")
            try UnitTestSupport.starterTestFile(appName: safeName).write(to: starterURL, atomically: true, encoding: .utf8)
            changed = true
            log("Unit tests: created starter test file \(testsName)/\(starterURL.lastPathComponent) (Swift Testing).\n")
        }
        return changed
    }

    func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func swiftLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    func templateSpec(_ request: NewProjectRequest, hasIcon: Bool = false, permissions: [AppPermission] = [], capabilities: [AppleCapability] = [], hasEntitlements: Bool = false, hasWidgetExtension: Bool = false, hasWidgetEntitlements: Bool = false, hasLiveActivities: Bool = false, packages: [SwiftPackageDependency] = [], includeTests: Bool = false, frameworkID: String? = nil, devicePluginIDs: [String] = []) -> String {
        let widgetName = AppleCapability.widgetTargetName(for: request.name)
        let appEntitlementsFile = "\(request.name).entitlements"
        var packageBlock = SwiftPackageDependency.projectYMLBlock(for: packages)
        if frameworkID == FrameworkSupport.capacitorID {
            packageBlock = FrameworkScaffold.capacitorPackagesBlock(existing: packageBlock)
        }
        var lines = ["name: \(request.name)", "options:"]
        if let xcodeVersion = selectedXcodeVersion() {
            lines.append("  xcodeVersion: \"\(xcodeVersion)\"")
        }
        lines += [
            "  deploymentTarget:",
            "    iOS: \"\(request.minimum)\"",
        ]
        lines += packageBlock
        lines += [
            "targets:",
            "  \(request.name):",
            "    type: application",
            "    platform: iOS",
        ]
        if frameworkID != nil {
            lines += [
                "    sources:",
                "      - path: \(request.name)",
                "        excludes:",
                "          - www",
            ]
            if frameworkID == FrameworkSupport.tauriID {
                lines.append("          - dist")
                lines.append("          - src-tauri")
            }
            if frameworkID == FrameworkSupport.godotID {
                lines.append("          - godot")
                lines.append("          - ios-export")
            }
            if hasEntitlements { lines.append("          - \(appEntitlementsFile)") }
        } else if hasEntitlements {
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
        if frameworkID == FrameworkSupport.webviewID {
            lines += FrameworkScaffold.webviewResourceSourceLines(appName: request.name, baseIndent: "      ")
        } else if frameworkID == FrameworkSupport.capacitorID {
            lines += FrameworkScaffold.capacitorResourceSourceLines(baseIndent: "      ")
        } else if frameworkID == FrameworkSupport.tauriID {
            lines += FrameworkScaffold.tauriResourceSourceLines(appName: request.name, baseIndent: "      ")
        }
        if hasWidgetExtension || !SwiftPackageDependency.merged(packages).isEmpty || frameworkID == FrameworkSupport.capacitorID {
            lines.append("    dependencies:")
            if frameworkID == FrameworkSupport.capacitorID {
                lines += FrameworkScaffold.capacitorDependencyLines()
            }
            lines += SwiftPackageDependency.targetDependencyLines(for: packages)
            if hasWidgetExtension {
                lines += [
                    "      - target: \(widgetName)",
                    "        embed: true",
                ]
            }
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
            frameworkID == FrameworkSupport.capacitorID ? "        INFOPLIST_KEY_UILaunchStoryboardName: LaunchScreen" : "        INFOPLIST_KEY_UILaunchScreen_Generation: YES",
            "        INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES",
            "        INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone: \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"",
            "        INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad: \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"",
        ]
        if frameworkID == FrameworkSupport.tauriID {
            // The Rust core is compiled by Cargo into RustLib/ before the
            // Xcode build and linked into the app target.
            lines += [
                "        LIBRARY_SEARCH_PATHS: \"$(SRCROOT)/RustLib\"",
                "        OTHER_LDFLAGS: \"-l\(TauriProjectFiles.libraryName)\"",
            ]
        }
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
        lines.append("        IOSBA_EXTRA_SIGNING: \(request.extraSigning ? "YES" : "NO")")
        if request.extraSigning, !request.teamID.isEmpty {
            lines.append("        DEVELOPMENT_TEAM: \(request.teamID)")
            lines.append("        CODE_SIGN_STYLE: Automatic")
        }
        lines += [
            "        TARGETED_DEVICE_FAMILY: \"\(request.devices.family)\"",
            "        SWIFT_VERSION: 5.0",
            "        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor",
            "        ASSETCATALOG_COMPILER_APPICON_NAME: \(hasIcon ? "AppIcon" : "\"\"")",
            "        ENABLE_APP_INTENTS_METADATA: NO",
        ]
        lines += UnitTestSupport.appSchemeBlock(includeTests: includeTests, testTargetName: UnitTestSupport.testTargetName(for: request.name)).components(separatedBy: "\n")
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
        if includeTests {
            lines += UnitTestSupport.testTargetBlock(appName: request.name, bundleID: request.bundleID, version: request.version, devicesFamily: request.devices.family).components(separatedBy: "\n")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func selectedXcodeVersion() -> String? {
        let result = SetupChecker.runCommand("/usr/bin/xcodebuild", ["-version"])
        guard result.succeeded,
              let first = result.output.split(whereSeparator: \.isNewline).first.map(String.init),
              first.hasPrefix("Xcode ") else { return nil }
        let version = first.dropFirst("Xcode ".count).trimmingCharacters(in: .whitespaces)
        return version.isEmpty ? nil : version
    }

    func starterApp(_ request: NewProjectRequest) -> String {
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

    func swiftStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }

    /// Writes the saved developer identity into every created app: an About
    /// view with the exact developer name (canonical "JPHsystems") plus the
    /// bundled DeveloperLogo imageset when a logo is saved.
    func writeDeveloperIdentity(_ identity: DeveloperIdentity, appFolder: URL, assets: URL) throws {
        let fm = FileManager.default
        var wroteLogo = false
        if identity.hasLogo, let logo = identity.logoPNG,
           logo.count > 8, Array(logo.prefix(4)) == [0x89, 0x50, 0x4E, 0x47] {
            let imageSet = assets.appendingPathComponent("\(DeveloperIdentity.logoAssetName).imageset", isDirectory: true)
            try fm.createDirectory(at: imageSet, withIntermediateDirectories: true)
            try logo.write(to: imageSet.appendingPathComponent("\(DeveloperIdentity.logoAssetName).png"), options: .atomic)
            try write(developerLogoContents, to: imageSet.appendingPathComponent("Contents.json"))
            wroteLogo = true
        }
        let components = appFolder.appendingPathComponent("Components", isDirectory: true)
        try fm.createDirectory(at: components, withIntermediateDirectories: true)
        try write(developerAboutView(identity), to: components.appendingPathComponent("DeveloperAboutView.swift"))
        let nameLabel = identity.hasName ? "\"\(identity.name)\"" : "no name"
        log("Developer identity: included \(identity.hasName ? nameLabel : "logo only") in Components/DeveloperAboutView.swift\(wroteLogo ? " and bundled DeveloperLogo.imageset" : "").\n")
    }

    func developerAboutView(_ identity: DeveloperIdentity) -> String {
        let nameLiteral = identity.hasName ? "\"\(swiftStringLiteral(identity.name))\"" : "nil"
        return """
        import SwiftUI

        /// Developer credit bundled automatically with this app by iOS Build Assistant.
        struct DeveloperAboutView: View {
            let developerName: String? = \(nameLiteral)
            let hasDeveloperLogo = \(identity.hasLogo ? "true" : "false")

            var appName: String {
                (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? "This App"
            }

            var version: String {
                let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
                return "\\(short) (\\(build))"
            }

            var body: some View {
                VStack(spacing: 14) {
                    if hasDeveloperLogo {
                        Image("DeveloperLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 96, maxHeight: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .accessibilityLabel("Developer logo")
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 58))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if let developerName {
                        Text(developerName)
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                    }
                    Text(appName)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("Version \\(version)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .multilineTextAlignment(.center)
            }
        }
        """
        + "\n"
    }

    let developerLogoContents = """
    {
      "images" : [
        {
          "filename" : "DeveloperLogo.png",
          "idiom" : "universal",
          "scale" : "1x"
        },
        {
          "idiom" : "universal",
          "scale" : "2x"
        },
        {
          "idiom" : "universal",
          "scale" : "3x"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """

    func contentView(_ request: NewProjectRequest, developerIdentity: DeveloperIdentity? = nil) -> String {
        let hasIdentity = developerIdentity?.isAvailable == true
        let stateLine = hasIdentity ? "\n            @State var showDeveloperAbout = false" : ""
        let aboutButton = hasIdentity ? """

                        Button {
                            showDeveloperAbout = true
                        } label: {
                            Label("About \(request.name)", systemImage: "info.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityLabel("About \(request.name)")
        """ : ""
        let aboutSheet = hasIdentity ? """

                    .sheet(isPresented: $showDeveloperAbout) {
                        NavigationStack {
                            DeveloperAboutView()
                                .padding()
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("Done") { showDeveloperAbout = false }
                                    }
                                }
                        }
                    }
        """ : ""
        return """
        import SwiftUI

        struct ContentView: View {
            @Environment(\\.horizontalSizeClass) var horizontalSizeClass\(stateLine)

            var body: some View {
                VStack(spacing: 14) {
                    Image(systemName: "swift")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("\(request.name)")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text("Built with SwiftUI")
                        .foregroundStyle(.secondary)\(aboutButton)
                }
                .padding(24)
                .frame(maxWidth: horizontalSizeClass == .regular ? 620 : 520)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .multilineTextAlignment(.center)\(aboutSheet)
            }
        }

        #Preview {
            ContentView()
        }
        """
        + "\n"
    }

    let emptyColorSetContents = """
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

    let gitignore = """
    .DS_Store
    build/
    .build/
    DerivedData/
    *.ipa
    *.xcarchive
    xcuserdata/
    *.xcuserstate
    .iosbuildassistant/
    .iosbuildassistant-backups/
    .swiftpm/
    """

    let assetsContents = """
    {
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }

    """

    let accentContents = """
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
