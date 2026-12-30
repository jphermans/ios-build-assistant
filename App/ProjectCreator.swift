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

    private static func resolvedXcodeProject(in folder: URL, xcodeProject: URL?) -> URL? {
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

    private static func applyVersionChange(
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

    private func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func swiftLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    /// Generates the Swift capability integration starter files written into
    /// `<AppName>/Capabilities/`. They make the selected Apple capabilities
    /// visible in the generated project code and compile out of the box.
    private func capabilityStarterFiles(_ request: NewProjectRequest, capabilities: [AppleCapability]) -> [(name: String, contents: String)] {
        let expanded = AppleCapability.expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return [] }
        var files: [(name: String, contents: String)] = [
            ("AppCapabilities.swift", capabilityManifestStarter(request, capabilities: expanded))
        ]
        for capability in AppleCapability.allCases where expanded.contains(capability) {
            switch capability {
            case .iCloud:
                files.append(("CloudSyncService.swift", cloudSyncServiceStarter(request)))
            case .pushNotifications:
                files.append(("PushNotificationService.swift", pushNotificationServiceStarter(request)))
            case .appGroups:
                files.append(("SharedGroupStore.swift", sharedGroupStoreStarter(request)))
            case .signInWithApple:
                files.append(("AppleSignInService.swift", appleSignInServiceStarter(request)))
            case .healthKit:
                files.append(("HealthKitService.swift", healthKitServiceStarter(request)))
            case .associatedDomains:
                files.append(("UniversalLinkService.swift", universalLinkServiceStarter(request)))
            case .inAppPurchase:
                files.append(("StoreKitService.swift", storeKitServiceStarter(request)))
            case .widgets:
                files.append(("WidgetRefreshService.swift", widgetRefreshServiceStarter(request)))
            case .liveActivities:
                files.append(("LiveActivityController.swift", liveActivityControllerStarter(request)))
            case .camera:
                files.append(("CameraAccessService.swift", cameraAccessServiceStarter(request)))
            case .photoLibrary:
                files.append(("PhotoLibraryAccessService.swift", photoLibraryAccessServiceStarter(request)))
            case .location:
                files.append(("LocationAccessService.swift", locationAccessServiceStarter(request)))
            case .notifications:
                files.append(("NotificationPermissionService.swift", notificationPermissionServiceStarter(request)))
            case .faceID:
                files.append(("FaceIDAccessService.swift", faceIDAccessServiceStarter(request)))
            }
        }
        return files
    }

    struct CapabilityInstallFile {
        let relativePath: String
        let contents: Data
    }

    /// Capability files to install into an existing project when Edit with AI
    /// adds capabilities. Existing service files are preserved by the caller;
    /// the manifest and missing files are generated from the current set.
    func capabilityInstallFiles(request: NewProjectRequest, capabilities: [AppleCapability], appFolderRelativePath: String, existingWidget: Bool) -> [CapabilityInstallFile] {
        let expanded = AppleCapability.expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return [] }
        var files: [CapabilityInstallFile] = []
        let base = appFolderRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for file in capabilityStarterFiles(request, capabilities: expanded) {
            let prefix = base.isEmpty ? "" : base + "/"
            files.append(CapabilityInstallFile(relativePath: prefix + "Capabilities/" + file.name, contents: Data(file.contents.utf8)))
        }
        let widgetName = AppleCapability.widgetTargetName(for: request.name)
        let live = expanded.contains(.liveActivities)
        if !existingWidget {
            files.append(CapabilityInstallFile(relativePath: "\(widgetName)/\(widgetName).swift", contents: Data(widgetStarter(request, liveActivities: live).utf8)))
            let assetsBase = "\(widgetName)/Assets.xcassets"
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/Contents.json", contents: Data(assetsContents.utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/AccentColor.colorset/Contents.json", contents: Data(emptyColorSetContents.utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/WidgetBackground.colorset/Contents.json", contents: Data(emptyColorSetContents.utf8)))
        }
        if live {
            files.append(CapabilityInstallFile(relativePath: "Shared/\(request.name)LiveActivityAttributes.swift", contents: Data(liveActivityAttributesStarter(request).utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(widgetName)/\(widgetName)LiveActivity.swift", contents: Data(liveActivityWidgetStarter(request).utf8)))
        }
        return files
    }

    private func capabilityManifestStarter(_ request: NewProjectRequest, capabilities: [AppleCapability]) -> String {
        let allCases = AppleCapability.allCases
        let caseLines = allCases.map { "    case \($0.rawValue)" }.joined(separator: "\n")
        let titleLines = allCases.map { "        case .\($0.rawValue): return \(swiftLiteral($0.displayName))" }.joined(separator: "\n")
        let enabledLine = allCases.filter { capabilities.contains($0) }.map { ".\($0.rawValue)" }.joined(separator: ", ")
        let appGroup = capabilities.contains(.appGroups) ? swiftLiteral("group.\(request.bundleID)") : "nil"
        let iCloudContainer = "nil"
        let usesICloudKeyValue = capabilities.contains(.iCloud) ? "true" : "false"
        let associatedDomain = capabilities.contains(.associatedDomains)
            ? swiftLiteral(AppleCapability.associatedDomainPlaceholder(organization: request.organization))
            : "nil"
        return """
        import Foundation

        /// Apple capabilities selected in New Project → Capabilities & Services for \(request.name).
        /// Service wrappers in this folder show where each enabled capability is integrated.
        enum AppCapability: String, CaseIterable, Identifiable, Codable {
        \(caseLines)

            var id: String { rawValue }

            var title: String {
                switch self {
        \(titleLines)
                }
            }
        }

        enum AppCapabilityConfiguration {
            /// Capabilities enabled when this project was created.
            static let enabled: [AppCapability] = [\(enabledLine)]
            static let appBundleIdentifier = \(swiftLiteral(request.bundleID))
            static let appGroupIdentifier: String? = \(appGroup)
            static let iCloudContainerIdentifier: String? = \(iCloudContainer)
            static let usesICloudKeyValueStore: Bool = \(usesICloudKeyValue)
            static let associatedDomain: String? = \(associatedDomain)
        }
        """
        + "\n"
    }

    private func cloudSyncServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation

        /// iCloud Key-Value sync for \(request.name) using NSUbiquitousKeyValueStore.
        /// This works with the ubiquity-kvstore-identifier entitlement only and
        /// needs no CloudKit container or Developer portal container setup.
        final class CloudSyncService {
            static let shared = CloudSyncService()
            let store = NSUbiquitousKeyValueStore.default

            var isAvailable: Bool {
                FileManager.default.ubiquityIdentityToken != nil
            }

            @discardableResult
            func synchronize() -> Bool {
                store.synchronize()
            }

            func save(_ value: String, forKey key: String) {
                store.set(value, forKey: key)
                store.synchronize()
            }

            func save(_ data: Data, forKey key: String) {
                store.set(data, forKey: key)
                store.synchronize()
            }

            func string(forKey key: String) -> String? {
                store.string(forKey: key)
            }

            func data(forKey key: String) -> Data? {
                store.data(forKey: key)
            }

            func removeValue(forKey key: String) {
                store.removeObject(forKey: key)
                store.synchronize()
            }
        }
        """
        + "\n"
    }

    private func pushNotificationServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import UIKit
        import UserNotifications

        /// Push Notifications registration for \(request.name).
        final class PushNotificationService {
            static let shared = PushNotificationService()

            func requestAuthorization() async throws -> Bool {
                try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            }

            @MainActor
            func registerForRemoteNotifications() {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        """
        + "\n"
    }

    private func sharedGroupStoreStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation

        /// App Groups shared storage for \(request.name) (group.\(request.bundleID)).
        final class SharedGroupStore {
            static let shared = SharedGroupStore()
            let appGroupIdentifier: String
            private let defaults: UserDefaults

            init(appGroupIdentifier: String = "group.\(request.bundleID)") {
                self.appGroupIdentifier = appGroupIdentifier
                self.defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
            }

            func set(_ value: String, forKey key: String) {
                defaults.set(value, forKey: key)
            }

            func string(forKey key: String) -> String? {
                defaults.string(forKey: key)
            }
        }
        """
        + "\n"
    }

    private func appleSignInServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import AuthenticationServices
        import UIKit

        /// Sign in with Apple integration for \(request.name).
        final class AppleSignInService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
            static let shared = AppleSignInService()
            private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?

            @MainActor
            func signIn() async throws -> ASAuthorizationAppleIDCredential {
                let request = ASAuthorizationAppleIDProvider().createRequest()
                request.requestedScopes = [.fullName, .email]
                let controller = ASAuthorizationController(authorizationRequests: [request])
                controller.delegate = self
                controller.presentationContextProvider = self
                return try await withCheckedThrowingContinuation { continuation in
                    self.continuation = continuation
                    controller.performRequests()
                }
            }

            func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
                defer { continuation = nil }
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                    continuation?.resume(throwing: NSError(domain: "AppleSignInService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unexpected authorization credential."]))
                    return
                }
                continuation?.resume(returning: credential)
            }

            func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
                defer { continuation = nil }
                continuation?.resume(throwing: error)
            }

            @MainActor
            func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\\.windows)
                    .first { $0.isKeyWindow } ?? ASPresentationAnchor()
            }
        }
        """
        + "\n"
    }

    private func healthKitServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation
        import HealthKit

        /// HealthKit authorization and sample queries for \(request.name).
        final class HealthKitService {
            static let shared = HealthKitService()
            let store = HKHealthStore()

            var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

            func requestAuthorization() async throws {
                guard HKHealthStore.isHealthDataAvailable(),
                      let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount),
                      let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
                let readTypes = Set<HKObjectType>([stepCount, heartRate])
                try await store.requestAuthorization(toShare: Set<HKSampleType>(), read: readTypes)
            }

            func latestStepCount() async throws -> Double? {
                guard let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount) else { return nil }
                let predicate = HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-24 * 60 * 60), end: Date(), options: .strictStartDate)
                return try await withCheckedThrowingContinuation { continuation in
                    let query = HKStatisticsQuery(quantityType: stepCount, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, statistics, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: .count()))
                    }
                    store.execute(query)
                }
            }
        }
        """
        + "\n"
    }

    private func universalLinkServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import SwiftUI

        /// Associated Domains / universal link handling for \(request.name).
        final class UniversalLinkService: ObservableObject {
            static let shared = UniversalLinkService()
            @Published private(set) var lastOpenedURL: URL?

            @discardableResult
            func handle(_ url: URL) -> Bool {
                guard url.scheme == "https" else { return false }
                lastOpenedURL = url
                return true
            }
        }

        extension View {
            func onUniversalLink(_ handler: @escaping (URL) -> Bool) -> some View {
                onOpenURL { url in _ = handler(url) }
            }
        }
        """
        + "\n"
    }

    private func storeKitServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import StoreKit

        /// StoreKit 2 in-app purchase integration for \(request.name). StoreKit needs no entitlement.
        final class StoreKitService {
            static let shared = StoreKitService()

            enum PurchaseOutcome {
                case purchased(String)
                case pending
                case cancelled
            }

            func products(for productIdentifiers: [String]) async throws -> [Product] {
                try await Product.products(for: productIdentifiers)
            }

            func purchase(_ product: Product) async throws -> PurchaseOutcome {
                let result = try await product.purchase()
                switch result {
                case .success(let verification):
                    switch verification {
                    case .verified(let transaction):
                        await transaction.finish()
                        return .purchased(product.id)
                    case .unverified(_, let error):
                        throw error
                    }
                case .userCancelled:
                    return .cancelled
                case .pending:
                    return .pending
                @unknown default:
                    return .pending
                }
            }

            func ownedProductIdentifiers() async -> [String] {
                var owned: [String] = []
                for await result in Transaction.currentEntitlements {
                    if case .verified(let transaction) = result {
                        owned.append(transaction.productID)
                    }
                }
                return owned
            }
        }
        """
        + "\n"
    }

    private func widgetRefreshServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import WidgetKit

        /// WidgetKit timeline refresh helper for \(request.name). The widget extension lives in \(request.name)Widget.
        enum WidgetRefreshService {
            static func reloadAllTimelines() {
                WidgetCenter.shared.reloadAllTimelines()
            }

            static func reloadTimelines(ofKind kind: String) {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
        """
        + "\n"
    }

    private func liveActivityControllerStarter(_ request: NewProjectRequest) -> String {
        """
        import ActivityKit

        /// Live Activities (ActivityKit) controller for \(request.name).
        @MainActor
        final class LiveActivityController {
            static let shared = LiveActivityController()
            typealias Attributes = \(request.name)LiveActivityAttributes

            @discardableResult
            func start(title: String, detail: String) throws -> Activity<Attributes>? {
                guard ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                if #available(iOS 18.0, *) {
                    return try Activity.request(attributes: Attributes(name: "\(request.name)"), content: content, pushType: nil, style: .standard)
                } else {
                    return try Activity.request(attributes: Attributes(name: "\(request.name)"), content: content, pushType: nil)
                }
            }

            func update(_ activity: Activity<Attributes>, title: String, detail: String) async {
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                await activity.update(content)
            }

            func end(_ activity: Activity<Attributes>, title: String, detail: String) async {
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                await activity.end(content, dismissalPolicy: .default)
            }
        }
        """
        + "\n"
    }

    private func cameraAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import AVFoundation

        /// Camera permission helper for \(request.name).
        enum CameraAccessService {
            static func requestAccess() async -> Bool {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized:
                    return true
                case .notDetermined:
                    return await AVCaptureDevice.requestAccess(for: .video)
                default:
                    return false
                }
            }
        }
        """
        + "\n"
    }

    private func photoLibraryAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Photos

        /// Photo Library permission helper for \(request.name).
        enum PhotoLibraryAccessService {
            static func requestAccess() async -> PHAuthorizationStatus {
                await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
        }
        """
        + "\n"
    }

    private func locationAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import CoreLocation

        /// Location permission helper for \(request.name).
        final class LocationAccessService: NSObject, CLLocationManagerDelegate {
            static let shared = LocationAccessService()
            private let manager = CLLocationManager()
            private var continuation: CheckedContinuation<CLAuthorizationStatus, Never>?

            @MainActor
            func requestWhenInUseAuthorization() async -> CLAuthorizationStatus {
                guard manager.authorizationStatus == .notDetermined else { return manager.authorizationStatus }
                return await withCheckedContinuation { continuation in
                    self.continuation = continuation
                    manager.delegate = self
                    manager.requestWhenInUseAuthorization()
                }
            }

            func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
                guard manager.authorizationStatus != .notDetermined else { return }
                continuation?.resume(returning: manager.authorizationStatus)
                continuation = nil
            }
        }
        """
        + "\n"
    }

    private func notificationPermissionServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import UserNotifications

        /// Local notification permission helper for \(request.name).
        enum NotificationPermissionService {
            static func requestAuthorization() async throws -> Bool {
                try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            }
        }
        """
        + "\n"
    }

    private func faceIDAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import LocalAuthentication

        /// Face ID / biometric authentication helper for \(request.name).
        enum FaceIDAccessService {
            static func authenticate(reason: String) async throws -> Bool {
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
                    if let error { throw error }
                    return false
                }
                return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            }
        }
        """
        + "\n"
    }

    private func templateSpec(_ request: NewProjectRequest, hasIcon: Bool = false, permissions: [AppPermission] = [], capabilities: [AppleCapability] = [], hasEntitlements: Bool = false, hasWidgetExtension: Bool = false, hasWidgetEntitlements: Bool = false, hasLiveActivities: Bool = false, packages: [SwiftPackageDependency] = [], includeTests: Bool = false, frameworkID: String? = nil, devicePluginIDs: [String] = []) -> String {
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

    private func swiftStringLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }

    /// Writes the saved developer identity into every created app: an About
    /// view with the exact developer name (canonical "JPHsystems") plus the
    /// bundled DeveloperLogo imageset when a logo is saved.
    private func writeDeveloperIdentity(_ identity: DeveloperIdentity, appFolder: URL, assets: URL) throws {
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

    private func developerAboutView(_ identity: DeveloperIdentity) -> String {
        let nameLiteral = identity.hasName ? "\"\(swiftStringLiteral(identity.name))\"" : "nil"
        return """
        import SwiftUI

        /// Developer credit bundled automatically with this app by iOS Build Assistant.
        struct DeveloperAboutView: View {
            private let developerName: String? = \(nameLiteral)
            private let hasDeveloperLogo = \(identity.hasLogo ? "true" : "false")

            private var appName: String {
                (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? "This App"
            }

            private var version: String {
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

    private let developerLogoContents = """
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

    private func contentView(_ request: NewProjectRequest, developerIdentity: DeveloperIdentity? = nil) -> String {
        let hasIdentity = developerIdentity?.isAvailable == true
        let stateLine = hasIdentity ? "\n            @State private var showDeveloperAbout = false" : ""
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
            @Environment(\\.horizontalSizeClass) private var horizontalSizeClass\(stateLine)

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
