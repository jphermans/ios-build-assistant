import Foundation

struct BuildError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Destination: String, CaseIterable, Identifiable {
    case phone = "iPhone"
    case pad = "iPad"
    case universal = "iPhone + iPad"
    case simulator = "Simulator"

    var id: String { rawValue }

    /// Label shown in the Destination picker. iPhone covers iPhone and iPhone Duo.
    var title: String {
        switch self {
        case .phone: return "iPhone & iPhone Duo"
        case .pad: return "iPad"
        case .universal: return "iPhone & iPad"
        case .simulator: return "Simulator"
        }
    }

    var xcode: String { self == .simulator ? "generic/platform=iOS Simulator" : "generic/platform=iOS" }

    /// devicectl hardware deviceType values included for this destination.
    var deviceTypes: [String] {
        switch self {
        case .phone: return ["iPhone"]
        case .pad: return ["iPad"]
        case .universal: return ["iPhone", "iPad"]
        case .simulator: return []
        }
    }
}

enum Signing: String, CaseIterable, Identifiable {
    case automatic = "Automatic", manual = "Manual"
    var id: String { rawValue }
}

enum Export: String, CaseIterable, Identifiable {
    case development = "Development", adHoc = "Ad Hoc", appStore = "App Store Connect"
    var id: String { rawValue }
    var modern: String {
        switch self { case .development: return "debugging"; case .adHoc: return "release-testing"; case .appStore: return "app-store-connect" }
    }
    var legacy: String {
        switch self { case .development: return "development"; case .adHoc: return "ad-hoc"; case .appStore: return "app-store" }
    }
}

struct TargetDevice: Identifiable {
    let id: String
    let label: String
}

struct BuildRequest {
    let project: URL
    let scheme: String
    let configuration: String
    let minimum: String
    let target: Destination
    let signing: Signing
    let team: String
    let profile: URL?
    let exportProfile: URL?
    let export: Export
    let installID: String?
    let output: URL
    var openSimulator = true
    /// When true, archive keeps entitlement-backed capabilities (iCloud, Push,
    /// App Groups, …) and stops with guidance if the provisioning profile does
    /// not support them, instead of removing the entitlement automatically.
    var extraSigning = false
    /// When true and target is Simulator with Debug configuration, build
    /// directly with `xcodebuild build` into a per-run DerivedData folder and
    /// install the resulting .app, skipping archive/export packaging.
    var fastSimulatorBuild = false
    /// Advanced-only build tweaks from Settings → Build. Defaults preserve
    /// normal behavior; Easy mode does not populate these.
    var cleanBeforeBuild = false
    var quietXcodebuild = false
    var jobs = 0
    var keepResultBundle = false
    /// Framework plugin for web-framework projects (nil = native SwiftUI).
    var frameworkPluginID: String? = nil
}

struct BuildTools: @unchecked Sendable {
    var log: (String) -> Void = { _ in }
    var stage: (String) -> Void = { _ in }
    /// Set by the caller so Stop (and app quit) can terminate the child
    /// processes this build starts.
    var cancellation: BuildCancellation? = nil
    private let fm = FileManager.default

    @discardableResult private func run(_ tool: String, _ args: [String], stage name: String, at cwd: URL? = nil, capture: Bool = false, logCommand: Bool = true) throws -> Data {
        if logCommand { log("\n$ \(([tool] + args).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " "))\n") }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.currentDirectoryURL = cwd
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SDKROOT")
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let existing = inherited.split(separator: ":").map(String.init)
        var pathParts: [String] = []
        for dir in FrameworkRequirements.toolSearchPaths() + ["/opt/homebrew/bin", "/usr/local/bin"]
            where !pathParts.contains(dir) && !existing.contains(dir) {
            pathParts.append(dir)
        }
        environment["PATH"] = (pathParts + existing).joined(separator: ":")
        process.environment = environment
        try cancellation?.check()
        try process.run()
        cancellation?.register(process)
        defer { cancellation?.unregister(process) }
        var result = Data()
        var pending = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if capture { result.append(chunk) }
            else {
                pending.append(chunk)
                if let end = pending.lastIndex(of: 10) {
                    log(String(decoding: pending[...end], as: UTF8.self))
                    pending.removeSubrange(...end)
                }
            }
        }
        if !pending.isEmpty { log(String(decoding: pending, as: UTF8.self)) }
        process.waitUntilExit()
        try cancellation?.check()
        if process.terminationStatus != 0 {
            if capture && logCommand { log(String(decoding: result, as: UTF8.self)) }
            throw BuildError("\(name) failed (exit \(process.terminationStatus)). See the log for details.")
        }
        return result
    }

    /// Runs Capacitor's JavaScript dependency installation, optional web build
    /// script and `npx cap sync ios`, or Tauri v2's Cargo build of the Rust
    /// core, with visible streaming output before xcodebuild. Never called
    /// silently — the user started the build.
    func prepareFrameworkIfNeeded(folder: URL, frameworkID: String?, minimum: String, destination: Destination? = nil) throws {
        guard let frameworkID else { return }
        let report = FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: minimum)
        guard report.ready else {
            let pluginName = FrameworkCatalog.plugin(id: frameworkID)?.name ?? frameworkID
            throw BuildError("Framework requirements are not met for \(pluginName): \(report.summaryText). Open Settings → Frameworks (Advanced) or Doctor to check and install the missing tools, then build again.")
        }
        if frameworkID == FrameworkSupport.tauriID {
            try prepareTauriCore(folder: folder, destination: destination)
            return
        }
        if frameworkID == FrameworkSupport.godotID {
            try prepareGodotExport(folder: folder, minimum: minimum, destination: destination)
            return
        }
        guard frameworkID == FrameworkSupport.capacitorID else { return }
        let deviceIDs = FrameworkSupport.detectedDevicePlugins(in: folder, frameworkID: frameworkID)
        let npm = FrameworkRequirements.npmExecutable() ?? FrameworkRequirements.resolveExecutable("npm")
        let npx = FrameworkRequirements.resolveExecutable("npx")
        guard let npm, let npx else {
            throw BuildError("Capacitor requires npm and npx (Node.js 24+). Install Node.js from Settings → Frameworks or with Homebrew, then build again.")
        }
        if FrameworkSupport.needsNpmInstall(in: folder, devicePluginIDs: deviceIDs) {
            stage("Installing Capacitor JavaScript dependencies (npm install)…")
            log("\n$ \(npm) install\n")
            try run(npm, ["install", "--no-audit", "--no-fund"], stage: "npm install", at: folder)
        }
        if FrameworkSupport.hasNpmBuildScript(in: folder) {
            stage("Building web assets (npm run build)…")
            log("\n$ \(npm) run build\n")
            try run(npm, ["run", "build"], stage: "npm run build", at: folder)
        }
        stage("Syncing Capacitor iOS project (npx cap sync ios)…")
        log("\n$ \(npx) cap sync ios\n")
        try run(npx, ["cap", "sync", "ios"], stage: "cap sync ios", at: folder)
        log("Framework prepare finished: npm install / web build / cap sync ios complete.\n")
    }

    /// Builds the Tauri v2 Rust core with the app's private Rust toolchain
    /// and copies the resulting static library into the app target's search
    /// path so Xcode links it. The output is streamed into the Build Log —
    /// nothing happens silently.
    func prepareTauriCore(folder: URL, destination: Destination?) throws {
        // The Rust core lives in <AppName>/src-tauri, next to the App/ sources.
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
        let roots = [
            folder.appendingPathComponent(appName).appendingPathComponent("src-tauri", isDirectory: true),
            folder.appendingPathComponent("src-tauri", isDirectory: true)
        ]
        guard let tauriDir = roots.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("Cargo.toml").path) }) else {
            throw BuildError("This Tauri project has no src-tauri/Cargo.toml. Re-create the project with the Tauri v2 framework, then build again.")
        }
        let cargo = TauriToolchain.cargoExecutable().path
        guard fm.isExecutableFile(atPath: cargo) else {
            throw BuildError("Tauri v2 needs Cargo. Install the private Rust toolchain from Settings → Frameworks, then build again.")
        }
        // The Rust target must match the Xcode destination, otherwise the
        // linker sees a library with the wrong architecture.
        let target = destination == .simulator ? "aarch64-apple-ios-sim" : "aarch64-apple-ios"
        stage("Building the Tauri Rust core (cargo build --target \(target))…")
        log("\n$ \(cargo) build --release --target \(target)\n")
        let environment = TauriToolchain.environment()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cargo)
        process.arguments = ["build", "--release", "--target", target]
        process.currentDirectoryURL = tauriDir
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.environment = environment
        try cancellation?.check()
        do { try process.run() } catch {
            throw BuildError("Could not start Cargo: \(error.localizedDescription)")
        }
        cancellation?.register(process)
        defer { cancellation?.unregister(process) }
        var buffer = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer.removeSubrange(...newline)
                if !line.isEmpty { log(line + "\n") }
            }
        }
        if !buffer.isEmpty {
            let line = String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { log(line + "\n") }
        }
        process.waitUntilExit()
        try cancellation?.check()
        guard process.terminationStatus == 0 else {
            throw BuildError("Building the Tauri Rust core failed (cargo exit \(process.terminationStatus)). See the log for the compiler output.")
        }
        // Copy the static library next to the project so the Xcode target can
        // link it with -lapp_core.
        let built = tauriDir.appendingPathComponent("target/\(target)/release/lib\(TauriProjectFiles.libraryName).a")
        guard fm.fileExists(atPath: built.path) else {
            throw BuildError("Cargo finished but the Tauri static library was not found at \(built.path).")
        }
        let libDir = folder.appendingPathComponent("RustLib", isDirectory: true)
        try fm.createDirectory(at: libDir, withIntermediateDirectories: true)
        let destination = libDir.appendingPathComponent("lib\(TauriProjectFiles.libraryName).a")
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: built, to: destination)
        log("Tauri: linked \(destination.lastPathComponent) into the app target.\n")
        log("Framework prepare finished: cargo build of the Rust core complete.\n")
    }

    private func projectArgs(_ project: URL) throws -> [String] {
        let ext = project.pathExtension
        var directory: ObjCBool = false
        guard ["xcworkspace", "xcodeproj"].contains(ext), fm.fileExists(atPath: project.path, isDirectory: &directory), directory.boolValue else {
            throw BuildError("Scheme listing requires an existing .xcodeproj or .xcworkspace.")
        }
        return [ext == "xcworkspace" ? "-workspace" : "-project", project.path]
    }

    private func json(_ data: Data) throws -> [String: Any] {
        guard let start = data.firstIndex(of: 123), let end = data.lastIndex(of: 125), start < end,
              let value = try JSONSerialization.jsonObject(with: Data(data[start...end])) as? [String: Any] else {
            throw BuildError("Could not read the tool’s JSON output.")
        }
        return value
    }

    func schemes(_ project: URL) throws -> [String] {
        do {
            let data = try run("/usr/bin/xcodebuild", projectArgs(project) + ["-list", "-json"], stage: "Scheme listing", at: project.deletingLastPathComponent(), capture: true)
            let parsed = try json(data)
            guard let details = (parsed["workspace"] ?? parsed["project"]) as? [String: Any] else { throw BuildError("No project details returned by xcodebuild.") }
            return (details["schemes"] as? [String] ?? []).sorted()
        } catch {
            // A Capacitor project's CapApp-SPM local package cannot be resolved
            // until npm install + npx cap sync ios run. XcodeGen writes shared
            // .xcscheme files, so list those directly instead of failing before
            // the framework prepare step.
            let fm = FileManager.default
            let folder = project.deletingLastPathComponent()
            var roots: [URL] = []
            if project.pathExtension.lowercased() == "xcodeproj" {
                roots.append(project)
            } else if project.pathExtension.lowercased() == "xcworkspace" {
                let siblings = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                roots.append(contentsOf: siblings.filter { $0.pathExtension.lowercased() == "xcodeproj" })
            }
            var names = Set<String>()
            for root in roots {
                var dirs = [root.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)]
                let userData = root.appendingPathComponent("xcuserdata", isDirectory: true)
                if let users = try? fm.contentsOfDirectory(at: userData, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    dirs.append(contentsOf: users.map { $0.appendingPathComponent("xcuserdatad/xcschemes", isDirectory: true) })
                }
                for dir in dirs {
                    let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    for file in files where file.pathExtension.lowercased() == "xcscheme" {
                        names.insert(file.deletingPathExtension().lastPathComponent)
                    }
                }
            }
            if !names.isEmpty { return names.sorted() }
            let appSchemes = SchemeResolver.appSchemeNames(for: project)
            if !appSchemes.isEmpty { return appSchemes }
            throw error
        }
    }

    func discoverProjects(in directory: URL) throws -> [URL] {
        try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
            .filter { (try? projectArgs($0)) != nil }
            .sorted { ($0.pathExtension == $1.pathExtension) ? $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending : $0.pathExtension == "xcworkspace" }
    }

    func devices(_ target: Destination) throws -> [TargetDevice] {
        if target == .simulator {
            let simulators = try DeviceManager.loadSimulators()
            return simulators.map { simulator in
                let booted = simulator.isBooted ? " · Booted" : ""
                return TargetDevice(id: simulator.udid, label: "\(simulator.name) · \(simulator.runtime)\(booted) · \(simulator.udid.suffix(4))")
            }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        }
        let devices = try DeviceManager.loadPhysicalDevices()
        return devices.compactMap { device in
            guard target.deviceTypes.contains(device.deviceType),
                  device.tunnelState.lowercased() != "unavailable" else { return nil }
            return TargetDevice(id: device.udid, label: "\(device.name) · \(device.udid.suffix(4))")
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    private func bundleIdentifier(of app: URL) -> String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return plist["CFBundleIdentifier"] as? String
    }

    /// Opens the GUI for the selected simulator on the exact UDID. Xcode 26 and
    /// earlier ship Simulator.app under Developer/Applications; Xcode 27 removed
    /// that app and replaced it with Device Hub (Contents/Applications/DeviceHub.app),
    /// which focuses a booted simulator through its `devices://device/open?id=` URL.
    private func openSimulatorGUI(_ id: String) {
        DeviceManager.openSimulatorGUI(udid: id, log: log)
    }

    private func temporaryFolder() throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent("IOSBuildAssistant-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }

    private func profileInfo(_ source: URL) throws -> (uuid: String, team: String?) {
        let data = try run("/usr/bin/security", ["cms", "-D", "-i", source.path], stage: "Read provisioning profile", capture: true, logCommand: false)
        // security can print a diagnostic before its XML on some macOS versions.
        guard let xml = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), options: .backwards), xml.lowerBound < end.upperBound,
              let plist = try PropertyListSerialization.propertyList(from: data[xml.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let uuid = plist["UUID"] as? String, UUID(uuidString: uuid) != nil else { throw BuildError("Invalid provisioning profile: \(source.lastPathComponent)") }
        if let expires = plist["ExpirationDate"] as? Date, expires <= Date() { throw BuildError("Provisioning profile has expired: \(source.lastPathComponent)") }
        return (uuid, (plist["TeamIdentifier"] as? [String])?.first)
    }

    private func installProfile(_ source: URL) throws -> (uuid: String, team: String?) {
        let info = try profileInfo(source)
        let folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/UserData/Provisioning Profiles")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("\(info.uuid).mobileprovision")
        if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: source, to: dest) }
        log("Using provisioning profile \(info.uuid).\n")
        return info
    }

    private func onlyArtifact(in directory: URL, extension ext: String) throws -> URL {
        let entries = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        let matches = entries.filter { $0.pathExtension == ext }
        guard matches.count == 1, let match = matches.first else {
            throw BuildError("Expected one .\(ext) in \(directory.path), found \(matches.count). Check the scheme builds one iOS app.")
        }
        return match
    }

    private func exportProfiles(in app: URL, replacement: String?) throws -> [String: String] {
        var map: [String: String] = [:]
        var bundles = [app]
        if let items = fm.enumerator(at: app, includingPropertiesForKeys: nil) {
            for case let url as URL in items where ["appex", "app"].contains(url.pathExtension) { bundles.append(url) }
        }
        for bundle in bundles {
            let embedded = bundle.appendingPathComponent("embedded.mobileprovision")
            let uuid: String
            if bundle == app, let replacement { uuid = replacement }
            else if fm.fileExists(atPath: embedded.path) { uuid = try profileInfo(embedded).uuid }
            else { continue }
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: bundle.appendingPathComponent("Info.plist")), format: nil) as? [String: Any]
            if let id = plist?["CFBundleIdentifier"] as? String { map[id] = uuid }
        }
        return map
    }

    private func installSimulatorApp(_ app: URL, id: String, openSimulator: Bool) throws {
        stage("Booting simulator…")
        // Boot the chosen simulator first and wait until it is ready; only then
        // open its GUI (Simulator on Xcode 26, Device Hub on Xcode 27) focused on
        // this exact UDID, install the archived/built app and launch it.
        try run("/usr/bin/xcrun", ["simctl", "bootstatus", id, "-b"], stage: "Boot simulator")
        if openSimulator {
            openSimulatorGUI(id)
        }
        try run("/usr/bin/xcrun", ["simctl", "install", id, app.path], stage: "Simulator install")
        if let bundle = bundleIdentifier(of: app) {
            stage("Launching app in simulator…")
            do {
                try run("/usr/bin/xcrun", ["simctl", "launch", id, bundle], stage: "Launch app in Simulator")
            } catch {
                log("App was installed in the simulator but could not be launched automatically (\(error.localizedDescription)).\n")
            }
        }
    }

    /// Exports the Godot 4 project in `godot/` to an Xcode project in
    /// `ios-export/<AppName>.xcodeproj` using the Godot iOS export templates,
    /// streaming Godot's output into the Build Log. Debug/Simulator uses
    /// `--export-debug "iOS"`, Release/Device uses `--export-release "iOS"`.
    func prepareGodotExport(folder: URL, minimum: String, destination: Destination?) throws {
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
        let appFolder = folder.appendingPathComponent(appName, isDirectory: true)
        var godotDir = appFolder.appendingPathComponent(FrameworkSupport.godotRoot, isDirectory: true)
        if !fm.fileExists(atPath: godotDir.appendingPathComponent("project.godot").path) {
            godotDir = folder.appendingPathComponent(FrameworkSupport.godotRoot, isDirectory: true)
        }
        guard fm.fileExists(atPath: godotDir.appendingPathComponent("project.godot").path) else {
            throw BuildError("This Godot 4 project has no godot/project.godot. Re-create the project with the Godot 4 framework, then build again.")
        }
        guard let binary = GodotToolchain.binaryPath() else {
            throw BuildError("Godot 4 was not found. Install Godot 4.3+ (Standard edition) into /Applications/Godot.app or with `brew install --cask godot`, then build again.")
        }
        let version = GodotToolchain.version(binary: binary)
        guard GodotToolchain.hasIOSExportTemplates(version: version) else {
            throw BuildError("Godot iOS export templates are missing for \(version.map { "Godot \($0)" } ?? "this Godot version"). Open Godot → Editor → Manage Export Templates → Download and Install (expected ~/Library/Application Support/Godot/export_templates/<version>.stable/ios.zip), then build again.")
        }
        let projectSettingsURL = godotDir.appendingPathComponent("project.godot")
        if let settingsText = try? String(contentsOf: projectSettingsURL, encoding: .utf8) {
            let repaired = GodotProjectFiles.enforcedIOSProjectSettings(settingsText)
            if repaired != settingsText {
                try? repaired.write(to: projectSettingsURL, atomically: true, encoding: .utf8)
                log("Godot: enabled ETC2/ASTC texture compression (rendering/textures/vram_compression/import_etc2_astc=true) and repaired touch-emulation settings in project.godot for iOS export.\n")
            }
        }
        let presetURL = godotDir.appendingPathComponent("export_presets.cfg")
        let presetText = (try? String(contentsOf: presetURL, encoding: .utf8)) ?? ""
        guard fm.fileExists(atPath: presetURL.path), presetText.contains("name=\"iOS\"") else {
            throw BuildError("godot/export_presets.cfg is missing the iOS export preset. Re-create the project with the Godot 4 framework or restore the preset, then build again.")
        }
        // Sync version/build number from project.yml into the preset.
        if var updated = presetText as String? {
            // Older generated presets lacked the team ID / export-project-only
            // flags required by Godot 4.8 mobile presets.
            if !updated.contains("application/export_project_only=") {
                updated = updated.replacingOccurrences(of: "application/min_ios_version=", with: "application/export_project_only=true\napplication/min_ios_version=")
            } else {
                updated = updated.replacingOccurrences(of: "application/export_project_only=false", with: "application/export_project_only=true")
            }
            if !updated.contains("application/app_store_team_id=") {
                updated = updated.replacingOccurrences(of: "application/signature=", with: "application/app_store_team_id=\"XXXXXXXXXX\"\napplication/signature=")
            }
            // The preset version comes from the project's own version
            // (project.yml), so the shipped app always matches the project.
            if let canonical = ProjectVersionSync.canonical(in: folder, xcodeProject: nil) {
                updated = ProjectVersionSync.replacingSetting(updated, key: "application/short_version", value: canonical.marketing)
                updated = ProjectVersionSync.replacingSetting(updated, key: "application/version", value: canonical.build)
            }
            if let minIOS = UnitTestSupport.bannerString(inProjectYML: yml, key: "IOS") {
                updated = updated.replacingOccurrences(of: #"(?m)^application/min_ios_version=.*$"#, with: "application/min_ios_version=\"\(minIOS)\"", options: .regularExpression)
            }
            if updated != presetText { try? updated.write(to: presetURL, atomically: true, encoding: .utf8) }
        }
        // Godot 4.8 validates every iOS icon slot of the preset; a missing or
        // empty slot fails the whole export even in project-only mode. The
        // icons live in their own folder (godot/icons/), written from the
        // project's app icon right before every export — installable and
        // deletable like a framework plugin folder, and the export can never
        // fail on icons again.
        GodotProjectFiles.ensureExportIcons(godotDir: godotDir, appName: appName, log: { log($0) })
        let appFolderForExport = fm.fileExists(atPath: appFolder.appendingPathComponent(FrameworkSupport.godotRoot).path) ? appFolder : folder
        let exportDir = FrameworkSupport.godotExportDir(appFolder: appFolderForExport)
        try fm.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let exportPath = exportDir.appendingPathComponent("\(appName).xcodeproj", isDirectory: true)
        if fm.fileExists(atPath: exportPath.path) { try? fm.removeItem(at: exportPath) }
        let mode = destination == .simulator ? "--export-debug" : "--export-release"
        stage("Exporting Godot 4 project to Xcode (\(mode) \"iOS\")…")
        log("\n$ '\(binary)' --headless --path '\(godotDir.path)' \(mode) \"iOS\" '\(exportPath.path)'\n")
        do {
            try run(binary, ["--headless", "--path", godotDir.path, mode, "iOS", exportPath.path], stage: "Godot iOS export", at: godotDir)
        } catch {
            throw BuildError("Godot iOS export failed: \(error.localizedDescription) Check that Godot 4.3+, the iOS export templates and the iOS preset in godot/export_presets.cfg are installed, and that project.godot enables ETC2/ASTC compression (Rendering → Textures → VRAM Compression → Import ETC2 ASTC), then build again.")
        }
        guard fm.fileExists(atPath: exportPath.path) else {
            throw BuildError("Godot finished exporting but \(appName).xcodeproj was not created at \(exportPath.path). Check the iOS export preset and templates, then build again.")
        }
        let exportedPbxURL = exportPath.appendingPathComponent("project.pbxproj")
        if let pbx = try? String(contentsOf: exportedPbxURL, encoding: .utf8) {
            let cleaned = GodotProjectFiles.repairedExportedXcodeProjectSettings(pbx)
            if cleaned != pbx {
                try? cleaned.write(to: exportedPbxURL, atomically: true, encoding: .utf8)
                log("Godot: cleared hardcoded CODE_SIGN_IDENTITY and placeholder DEVELOPMENT_TEAM from the exported Xcode project so automatic/manual signing uses your team and profile.\n")
            }
        }
        if destination == .simulator, !GodotToolchain.simulatorLibrarySupportsAppleSilicon(exportFolder: exportDir, appName: appName) {
            log("Godot export templates: the simulator libgodot.a has no arm64 slice (x86_64-only), so an Apple Silicon Simulator build cannot link.\n")
            throw BuildError("Godot iOS export templates are missing arm64 Simulator support: the template's simulator libgodot.a is x86_64-only, so Simulator builds cannot link on Apple Silicon. Install Godot iOS export templates with arm64 Simulator support (or run Godot on an Intel Mac), or build for a real Device instead. This is a Godot export-template setup issue, not a Swift error.")
        }
        log("Framework prepare finished: Godot iOS export wrote \(exportPath.path).\n")
    }

    func build(_ request: BuildRequest) throws -> URL {
        try cancellation?.check()
        AppLog.build.info("Build started: scheme \(request.scheme, privacy: .public), \(request.target == .simulator ? "simulator" : "device", privacy: .public), project \(request.project.lastPathComponent, privacy: .public)")
        guard request.minimum.range(of: #"^[0-9]+\.[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil else { throw BuildError("Enter an iOS version such as 18.0.") }
        guard request.team.isEmpty || request.team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { throw BuildError("Team ID must be exactly 10 uppercase letters or digits.") }
        if request.target != .simulator, request.export == .appStore, request.installID != nil { throw BuildError("App Store Connect exports cannot be installed directly.") }
        var project = try projectArgs(request.project)
        let cwd = request.project.deletingLastPathComponent()
        let ymlName = (try? String(contentsOf: cwd.appendingPathComponent("project.yml"), encoding: .utf8)).flatMap { UnitTestSupport.projectName(inProjectYML: $0) }
        let detectedFramework = request.frameworkPluginID ?? FrameworkSupport.detectFramework(in: cwd, appName: ymlName)
        try prepareFrameworkIfNeeded(folder: cwd, frameworkID: detectedFramework, minimum: request.minimum, destination: request.target)
        var scheme = request.scheme
        var resolvedProject = request.project
        if detectedFramework == FrameworkSupport.godotID {
            // xcodebuild builds the Xcode project generated by the Godot iOS
            // export in ios-export/, not the placeholder library project.
            let appName = ymlName ?? cwd.lastPathComponent
            let exportURL = FrameworkSupport.godotExportProjectURL(folder: cwd, appName: appName)
            guard fm.fileExists(atPath: exportURL.path) else {
                throw BuildError("Godot export did not create \(appName).xcodeproj in ios-export/. Check the Godot iOS export preset and templates, then build again.")
            }
            project = try projectArgs(exportURL)
            resolvedProject = exportURL
            let schemes = SchemeResolver.appSchemeNames(for: exportURL)
            if !schemes.isEmpty {
                scheme = schemes.first(where: { $0 == appName }) ?? schemes.first(where: { $0.localizedCaseInsensitiveContains(appName) }) ?? schemes[0]
            }
        }
        // The build always ships the version the project records: project.yml
        // (Create / Edit with AI) is the single source of truth, and the
        // framework carriers (Godot export preset + project.godot, Capacitor
        // package.json, Tauri Cargo.toml + tauri.conf.json) plus the Xcode
        // project that is about to be archived are synced from it.
        if let canonical = ProjectVersionSync.canonical(in: cwd) {
            log("App version: building \(canonical.display) (from project.yml).\n")
            _ = ProjectVersionSync.syncBuildArtifacts(in: cwd, xcodeProject: resolvedProject, appName: ymlName, log: { line in log(line) })
        }
        if SchemeResolver.isKnownAppScheme(scheme, project: resolvedProject) == false {
            let appSchemes = SchemeResolver.appSchemeNames(for: resolvedProject)
            let choices = appSchemes.isEmpty ? "the iOS app scheme" : appSchemes.joined(separator: ", ")
            throw BuildError("The selected scheme “\(scheme)” does not build an iOS app (it is probably a Swift package library/product scheme). Choose an app scheme instead: \(choices).")
        }
        let version = String(decoding: try run("/usr/bin/xcodebuild", ["-version"], stage: "Check Xcode", capture: true), as: UTF8.self)
        let major = version.split(whereSeparator: { $0 == " " || $0 == "." || $0.isNewline }).dropFirst().first.flatMap { Int($0) } ?? 0
        guard major >= 16 else { throw BuildError("Select a full Xcode 16 or newer installation in xcode-select. The Command Line Tools alone do not include the iOS SDK.") }

        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let output = request.output.appendingPathComponent("Build-\(timestamp)-\(UUID().uuidString.prefix(8))")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        log("Output: \(output.path)\n\(version)")
        let normalizedConfiguration = request.configuration.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.target == .simulator, normalizedConfiguration.lowercased() == "debug", request.fastSimulatorBuild {
            let derived = output.appendingPathComponent("DerivedData", isDirectory: true)
            try fm.createDirectory(at: derived, withIntermediateDirectories: true)
            var fastArgs = project + [
                "-scheme", scheme,
                "-configuration", normalizedConfiguration,
                "-destination", request.target.xcode,
                "-derivedDataPath", derived.path,
                "IPHONEOS_DEPLOYMENT_TARGET=\(request.minimum)",
                "CODE_SIGNING_ALLOWED=NO"
            ]
            if request.quietXcodebuild { fastArgs.append("-quiet") }
            if request.jobs > 1 { fastArgs += ["-jobs", String(min(request.jobs, 32))] }
            if request.keepResultBundle {
                let resultURL = output.appendingPathComponent("Build.xcresult", isDirectory: true)
                try? fm.removeItem(at: resultURL)
                fastArgs += ["-resultBundlePath", resultURL.path]
            }
            if request.cleanBeforeBuild { fastArgs.append("clean") }
            fastArgs.append("build")
            stage("Building fast Simulator Debug app…")
            try run("/usr/bin/xcodebuild", fastArgs, stage: "Fast Simulator build", at: cwd)
            let products = derived.appendingPathComponent("Build/Products", isDirectory: true)
            let productDirs = (try? fm.contentsOfDirectory(at: products, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let productFolder = productDirs.first(where: { $0.lastPathComponent.hasSuffix("-iphonesimulator") })
                ?? products.appendingPathComponent("\(normalizedConfiguration)-iphonesimulator", isDirectory: true)
            let app = try onlyArtifact(in: productFolder, extension: "app")
            log("Fast Simulator Debug app: \(app.path)\n")
            if let id = request.installID {
                try installSimulatorApp(app, id: id, openSimulator: request.openSimulator)
            }
            return output
        }
        let archive = output.appendingPathComponent("App.xcarchive")
        var args = project + ["-scheme", scheme, "-configuration", request.configuration, "-destination", request.target.xcode, "-archivePath", archive.path, "IPHONEOS_DEPLOYMENT_TARGET=\(request.minimum)"]
        if request.quietXcodebuild { args.append("-quiet") }
        if request.jobs > 1 { args += ["-jobs", String(min(request.jobs, 32))] }
        if request.keepResultBundle {
            let resultURL = output.appendingPathComponent("Build.xcresult", isDirectory: true)
            try? fm.removeItem(at: resultURL)
            args += ["-resultBundlePath", resultURL.path]
        }
        var team = request.team
        var manualExportUUID: String?
        if request.target == .simulator {
            args += ["CODE_SIGNING_ALLOWED=NO"]
        } else if request.signing == .automatic {
            args += ["CODE_SIGN_STYLE=Automatic", "-allowProvisioningUpdates"]
        } else {
            args += ["CODE_SIGN_STYLE=Manual"]
            if let selected = request.profile {
                let info = try installProfile(selected)
                if team.isEmpty { team = info.team ?? "" }
                if let profileTeam = info.team, team != profileTeam { throw BuildError("The archive profile belongs to a different team.") }
                args += ["PROVISIONING_PROFILE_SPECIFIER=\(info.uuid)"]
            }
            if let selected = request.exportProfile {
                let info = try installProfile(selected)
                if team.isEmpty { team = info.team ?? "" }
                if let profileTeam = info.team, team != profileTeam { throw BuildError("The export profile belongs to a different team.") }
                manualExportUUID = info.uuid
            }
        }
        if request.target != .simulator && !team.isEmpty { args += ["DEVELOPMENT_TEAM=\(team)"] }
        stage("Archiving…")
        var removedKeys = Set<String>()
        var archiveAttempt = 0
        while true {
            archiveAttempt += 1
            var transcript = ""
            var runner = self
            let outerLog = self.log
            runner.log = { line in
                transcript += line
                outerLog(line)
            }
            do {
                let actions = request.cleanBeforeBuild ? ["clean", "archive"] : ["archive"]
                try runner.run("/usr/bin/xcodebuild", args + actions, stage: archiveAttempt == 1 ? "Archive" : "Archive (signing repair \(archiveAttempt - 1))", at: cwd)
                break
            } catch {
                // Automatic signing can produce a profile whose entitlement
                // values do not include a capability requested by the project
                // (most commonly an iCloud container). Fix with AI only edits
                // Swift files, so remove the conflicting entitlement key,
                // back it up and retry the archive deterministically.
                guard archiveAttempt <= 8,
                      let key = BuildEntitlementRepair.mismatchedEntitlementKey(from: transcript),
                      !removedKeys.contains(key) else { throw error }
                if request.extraSigning {
                    stage("Extra signing required…")
                    log("\nSigning repair skipped: extra signing is ON for this project, so \(key) was kept. The provisioning profile does not include this capability.\n")
                    throw BuildError("Extra signing needed for \(key). Enable this capability for the App ID (and create its container, for example an iCloud container) in Xcode › Signing & Capabilities or the Apple Developer portal, then rebuild. Extra signing is on, so the entitlement was kept instead of removed; turn Extra signing off in the Signing step to let the builder remove unsupported entitlements automatically.")
                }
                removedKeys.insert(key)
                stage("Repairing signing entitlements…")
                log("\nSigning repair: the provisioning profile does not support the \(key) entitlement requested by the project. Removing \(key) from the project entitlements and retrying the archive…\n")
                let backupRoot = output.appendingPathComponent("SigningBackups")
                guard let repair = try? BuildEntitlementRepair.removeEntitlement(key: key, projectFolder: cwd, backupRoot: backupRoot) else { throw error }
                log("Signing repair: removed \(key) from \(repair.changedFiles.joined(separator: ", ")).\n")
                log("Signing repair: original entitlements backed up to \(repair.backupFiles.joined(separator: ", ")).\n")
                log("Signing repair: the app will build without \(key). If the capability is needed at runtime, enable it for the App ID in Xcode (Signing & Capabilities) or the Apple Developer portal, then restore the backed-up entitlements file.\n")
                if (try? ProjectFileStore.syncProject(folder: cwd)) != nil {
                    log("Signing repair: project database updated with the repaired entitlements.\n")
                }
                try? fm.removeItem(at: archive)
                stage("Retrying archive after signing repair…")
            }
        }
        let app: URL
        do {
            app = try onlyArtifact(in: archive.appendingPathComponent("Products/Applications"), extension: "app")
        } catch {
            let appSchemes = SchemeResolver.appSchemeNames(for: resolvedProject)
            let hint = appSchemes.isEmpty ? "" : " App schemes: \(appSchemes.joined(separator: ", "))."
            throw BuildError("Archive succeeded, but the selected scheme “\(scheme)” produced no .app in Products/Applications. The scheme probably builds a Swift package library or framework instead of the iOS app. Choose the App scheme and build again.\(hint)")
        }
        // Verify the shipped bundle really carries the project's version.
        if let canonical = ProjectVersionSync.canonical(in: cwd, xcodeProject: resolvedProject) {
            let info = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil)) as? [String: Any]
            let shipped = (info?["CFBundleShortVersionString"] as? String) ?? "?"
            let shippedBuild = (info?["CFBundleVersion"] as? String) ?? "?"
            if shipped == canonical.marketing, shippedBuild == canonical.build {
                log("App version: the built app reports \(shipped) (build \(shippedBuild)) — matches the project.\n")
            } else {
                log("App version warning: the built app reports \(shipped) (build \(shippedBuild)) but the project says \(canonical.display). Check the Info.plist version keys of the app target.\n")
            }
        }
        if request.target == .simulator {
            if let id = request.installID {
                try installSimulatorApp(app, id: id, openSimulator: request.openSimulator)
            }
            return output
        }
        stage("Exporting IPA…")
        let plist = output.appendingPathComponent("ExportOptions.plist")
        let help = (try? run("/usr/bin/xcodebuild", ["-help"], stage: "Read export methods", capture: true, logCommand: false)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let method = help.contains("release-testing") ? request.export.modern : request.export.legacy
        var options: [String: Any] = ["method": method, "signingStyle": request.signing == .automatic ? "automatic" : "manual", "destination": "export"]
        if !team.isEmpty { options["teamID"] = team }
        if request.signing == .manual { options["provisioningProfiles"] = try exportProfiles(in: app, replacement: manualExportUUID) }
        try PropertyListSerialization.data(fromPropertyList: options, format: .xml, options: 0).write(to: plist, options: .atomic)
        let exports = output.appendingPathComponent("Export")
        var exportArgs = ["-exportArchive", "-archivePath", archive.path, "-exportPath", exports.path, "-exportOptionsPlist", plist.path]
        if request.signing == .automatic { exportArgs.append("-allowProvisioningUpdates") }
        try run("/usr/bin/xcodebuild", exportArgs, stage: "IPA export", at: cwd)
        let ipa = try onlyArtifact(in: exports, extension: "ipa")
        log("IPA: \(ipa.path)\n")
        if let id = request.installID {
            stage("Installing on \(request.target.title)…")
            let scratch = try temporaryFolder()
            defer { try? fm.removeItem(at: scratch) }
            try run("/usr/bin/ditto", ["-x", "-k", ipa.path, scratch.path], stage: "Unpack exported IPA")
            let exportedApp = try onlyArtifact(in: scratch.appendingPathComponent("Payload"), extension: "app")
            try run("/usr/bin/xcrun", ["devicectl", "device", "install", "app", "--device", id, exportedApp.path], stage: "Device install")
        }
        return output
    }

    /// Runs the scheme's unit tests on a Simulator with `xcodebuild test`,
    /// streaming every line to the Build Log and returning the parsed Swift
    /// Testing / XCTest pass-fail summary. Test failures are reported through
    /// the summary (not thrown) so the UI can show the banner and offer
    /// Fix Failing Tests with AI; only a failure to launch xcodebuild throws.
    @discardableResult
    func runTests(project: URL, scheme: String, simulatorUDID: String) throws -> UnitTestRunSummary {
        guard !simulatorUDID.isEmpty else {
            throw BuildError("Choose an iOS Simulator in the Build step before running unit tests.")
        }
        _ = try projectArgs(project)
        let cwd = project.deletingLastPathComponent()
        stage("Booting simulator for tests…")
        log("\nUnit tests: booting Simulator \(simulatorUDID)…\n")
        _ = try run("/usr/bin/xcrun", ["simctl", "bootstatus", simulatorUDID, "-b"], stage: "Boot simulator for tests")
        let args = UnitTestSupport.testCommandArguments(project: project, scheme: scheme, simulatorUDID: simulatorUDID)
        log("\n$ \((["/usr/bin/xcodebuild"] + args).map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " "))\n")
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcodebuild")
        process.arguments = args
        process.currentDirectoryURL = cwd
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SDKROOT")
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + inherited
        process.environment = environment
        stage("Running unit tests…")
        try cancellation?.check()
        do {
            try process.run()
        } catch {
            throw BuildError("Could not start xcodebuild test: \(error.localizedDescription)")
        }
        cancellation?.register(process)
        defer { cancellation?.unregister(process) }
        var transcript = ""
        var pending = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            transcript += String(decoding: chunk, as: UTF8.self)
            pending.append(chunk)
            if let end = pending.lastIndex(of: 10) {
                log(String(decoding: pending[...end], as: UTF8.self))
                pending.removeSubrange(...end)
            }
        }
        if !pending.isEmpty { log(String(decoding: pending, as: UTF8.self)) }
        process.waitUntilExit()
        try cancellation?.check()
        if process.terminationStatus != 0 {
            log("\nxcodebuild test exited with status \(process.terminationStatus).\n")
        }
        let summary = UnitTestSupport.parseTestResults(from: transcript)
        log("Unit test summary: \(summary.summaryText)\n")
        return summary
    }

    /// Uploads an exported App Store Connect IPA to TestFlight / App Store
    /// Connect using the API key stored in the protected SQLite tokens table.
    /// The `.p8` key is written temporarily to `~/.private_keys` with 0600
    /// permissions and restored or removed when the upload finishes.
    func uploadToTestFlight(ipa: URL, credentials: AppStoreConnectCredentials) throws {
        if let problem = credentials.validationError { throw AppStoreConnectError.invalid(problem) }
        guard fm.fileExists(atPath: ipa.path) else {
            throw AppStoreConnectError.invalid("The exported IPA could not be found at \(ipa.path). Export an App Store Connect build again.")
        }
        let temporaryKey = try TemporaryAppStoreConnectKey(keyID: credentials.trimmedKeyID, privateKey: credentials.trimmedPrivateKey)
        defer { temporaryKey.cleanup() }
        stage("Uploading to TestFlight…")
        log("\nUploading \(ipa.lastPathComponent) to App Store Connect for TestFlight. Keep this window open while Apple checks the IPA.\n")
        _ = try run("/usr/bin/xcrun", TestFlightUploadCommand.arguments(ipa: ipa, credentials: credentials), stage: "TestFlight upload")
        log("TestFlight upload finished. App Store Connect can take a few minutes to process the build; then it appears under TestFlight for testers and can be submitted for App Store review.\n")
    }
}

/// Simulator quick actions for a build that was installed and launched on a
/// Simulator: capture a clean PNG screenshot and locate the app's sandbox data
/// container using `xcrun simctl`.
enum SimulatorQuickActions {
    private static func runCapture(_ args: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw BuildError(text.isEmpty ? "xcrun \(args.joined(separator: " ")) failed (exit \(process.terminationStatus))." : text)
        }
        return text
    }

    /// Captures a PNG from the simulator into `outputDirectory` and returns its
    /// URL without revealing it in Finder. Used both by the Screenshot quick
    /// action and the one-click Send Screenshot to Edit with AI hand-off.
    static func captureScreenshotFile(udid: String, outputDirectory: URL, date: Date = Date()) throws -> URL {
        try screenshot(udid: udid, outputFolder: outputDirectory, date: date)
    }

    /// Saves a timestamped PNG into the current run's Build-… output folder and
    /// returns its URL so the caller can reveal it in Finder.
    static func screenshot(udid: String, outputFolder: URL, date: Date = Date()) throws -> URL {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty else { throw BuildError("No simulator was recorded for the last build.") }
        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: date)
        var destination = outputFolder.appendingPathComponent("Screenshot-\(stamp).png")
        var counter = 2
        while fm.fileExists(atPath: destination.path) {
            destination = outputFolder.appendingPathComponent("Screenshot-\(stamp)-\(counter).png")
            counter += 1
        }
        try fm.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        do {
            _ = try runCapture(["simctl", "io", udid, "screenshot", destination.path])
        } catch {
            // Foldable/multi-display simulators (for example iPhone Duo) need an
            // explicit display. Ask for the primary screen and retry once.
            let message = error.localizedDescription
            guard message.contains("Cannot choose between") || message.contains("--display") else { throw error }
            _ = try runCapture(["simctl", "io", udid, "screenshot", "--display=primary", destination.path])
        }
        guard fm.fileExists(atPath: destination.path) else {
            throw BuildError("The simulator did not produce a screenshot file.")
        }
        return destination
    }

    /// Returns the app's sandbox data container URL from `simctl get_app_container`.
    static func dataContainerURL(udid: String, bundleID: String) throws -> URL {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty, !bundleID.isEmpty else {
            throw BuildError("No installed Simulator app was recorded for the last build.")
        }
        let path = try runCapture(["simctl", "get_app_container", udid, bundleID, "data"])
        var isDirectory: ObjCBool = false
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw BuildError("The app data container was not found for \(bundleID) on the simulator. Install and launch the app first.")
        }
        return URL(fileURLWithPath: path)
    }

    /// Reads the bundle identifier from the simulator app inside a run folder.
    static func installedBundleIdentifier(inBuildFolder folder: URL) -> String? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in enumerator where url.pathExtension == "app" {
            let plistURL = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let bundle = plist["CFBundleIdentifier"] as? String, !bundle.isEmpty else { continue }
            return bundle
        }
        return nil
    }

    /// Finds the exported IPA in a run folder (`Export/*.ipa`), or nil.
    static func ipaURL(inBuildFolder folder: URL) -> URL? {
        let exportFolder = folder.appendingPathComponent("Export", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: exportFolder, includingPropertiesForKeys: nil) {
            if let ipa = files.first(where: { $0.pathExtension.lowercased() == "ipa" }) { return ipa }
        }
        if let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "ipa" {
                return url
            }
        }
        return nil
    }

    // MARK: - Reset / launch / simulator events

    private static func bundleIdentifier(of app: URL) -> String? {
        let plistURL = app.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundle = plist["CFBundleIdentifier"] as? String, !bundle.isEmpty else { return nil }
        return bundle
    }

    /// Finds the built .app inside a run folder, preferring the matching bundle ID.
    static func appBundleURL(inBuildFolder folder: URL, bundleID: String? = nil) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        let wanted = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var fallback: URL?
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            if fallback == nil { fallback = url }
            if !wanted.isEmpty, bundleIdentifier(of: url) == wanted { return url }
        }
        return wanted.isEmpty ? fallback : nil
    }

    /// Uninstalls, reinstalls and relaunches the built Simulator app so the
    /// next run starts from a clean sandbox (onboarding, permissions, stores).
    static func resetApp(udid: String, bundleID: String, buildFolder: URL) throws -> String {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty, !bundleID.isEmpty else { throw BuildError("No installed Simulator app was recorded for the last build.") }
        guard let app = appBundleURL(inBuildFolder: buildFolder, bundleID: bundleID) else {
            throw BuildError("The built .app bundle for \(bundleID) was not found in \(buildFolder.path). Build again before resetting the app.")
        }
        _ = try? runCapture(["simctl", "terminate", udid, bundleID])
        _ = try? runCapture(["simctl", "uninstall", udid, bundleID])
        _ = try runCapture(["simctl", "install", udid, app.path])
        _ = try runCapture(["simctl", "launch", udid, bundleID])
        return "Reset \(bundleID) — reinstalled a clean instance and launched it."
    }

    static func launchApp(udid: String, bundleID: String) throws -> String {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty, !bundleID.isEmpty else { throw BuildError("No installed Simulator app was recorded for the last build.") }
        return try runCapture(["simctl", "launch", udid, bundleID])
    }

    /// Builds an APNs JSON payload for `xcrun simctl push` from title/body,
    /// optional badge and optional custom top-level JSON fields.
    static func pushPayload(title: String, body: String, badge: Int? = nil, customJSON: String = "") throws -> [String: Any] {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanBody.isEmpty else {
            throw BuildError("Enter a notification title or body before sending a test push.")
        }
        var payload: [String: Any] = [:]
        let custom = customJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            guard let data = custom.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw BuildError("Custom payload must be a valid JSON object such as {\"route\":\"home\"}.")
            }
            payload = object
            if payload["aps"] != nil {
                throw BuildError("Custom payload must not declare the aps key; the app fills in the alert from the fields above.")
            }
        }
        var alert: [String: Any] = [:]
        if !cleanTitle.isEmpty { alert["title"] = cleanTitle }
        if !cleanBody.isEmpty { alert["body"] = cleanBody }
        var aps: [String: Any] = ["alert": alert, "sound": "default"]
        if let badge { aps["badge"] = max(0, badge) }
        payload["aps"] = aps
        guard let encoded = try? JSONSerialization.data(withJSONObject: payload, options: []), encoded.count <= 4096 else {
            throw BuildError("The APNs payload must be valid JSON and 4096 bytes or less.")
        }
        return payload
    }

    /// Boots the recorded Simulator if needed (`bootstatus -b`) so `simctl push`
    /// and `simctl openurl` do not fail with "Unable to lookup in current state:
    /// Shutdown" after the user closed the Simulator following a build.
    static func ensureSimulatorBooted(udid: String) throws {
        let id = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw BuildError("No simulator was recorded for the last build.") }
        do {
            _ = try runCapture(["simctl", "bootstatus", id, "-b"])
        } catch {
            throw BuildError(friendlySimulatorError(error.localizedDescription, action: "Boot the Simulator"))
        }
    }

    /// Reinstalls the last built `.app` when the Simulator was reset or the app
    /// was deleted, so a test push can find its target bundle.
    static func ensureAppInstalled(udid: String, bundleID: String, buildFolder: URL?) throws {
        let id = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !bundle.isEmpty else { throw BuildError("No installed Simulator app was recorded for the last build.") }
        if let container = try? runCapture(["simctl", "get_app_container", id, bundle, "app"]), !container.isEmpty { return }
        guard let buildFolder, let app = appBundleURL(inBuildFolder: buildFolder, bundleID: bundle) else {
            throw BuildError("The app \(bundle) is not installed on this Simulator. Press Reset App (or Build & Run on Simulator) to install the last build, then try again.")
        }
        do {
            _ = try runCapture(["simctl", "install", id, app.path])
        } catch {
            throw BuildError(friendlySimulatorError(error.localizedDescription, action: "Install \(bundle) on the Simulator"))
        }
    }

    /// Maps raw CoreSimulator errors (often multi-line with domains/codes) to a
    /// short readable message for the status bar while keeping enough detail.
    static func friendlySimulatorError(_ raw: String, action: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("unable to lookup in current state: shutdown") || lower.contains("shutdown") && lower.contains("simerror") {
            return "The Simulator was shut down. It is booted automatically for this test — try again, or press Build & Run on Simulator."
        }
        if lower.contains("unable to lookup in current state: booted") || lower.contains("device is busy") {
            return "The Simulator is busy or still booting. Wait a few seconds and try again."
        }
        if lower.contains("not installed") || lower.contains("failed to find application") || lower.contains("application not found") || lower.contains("no such application") {
            return "The app is not installed on this Simulator. Press Reset App or Build & Run on Simulator to install the last build, then try again."
        }
        if lower.contains("invalid device") || lower.contains("no devices are booted") {
            return "The recorded Simulator is no longer available. Build & Run on Simulator again to select a valid device."
        }
        if lower.contains("unable to boot") || lower.contains("bootstatus") || lower.contains("timeout") {
            return "Could not boot the Simulator. Open Simulator or build & run once, then try again."
        }
        let lines = raw.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let detail = lines.prefix(2).joined(separator: " ")
        return detail.isEmpty ? "\(action) failed." : "\(action) failed: \(detail)"
    }

    static func sendPushNotification(udid: String, bundleID: String, title: String, body: String, badge: Int? = nil, customJSON: String = "", buildFolder: URL? = nil) throws -> String {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty, !bundleID.isEmpty else { throw BuildError("No installed Simulator app was recorded for the last build.") }
        let payload = try pushPayload(title: title, body: body, badge: badge, customJSON: customJSON)
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let fm = FileManager.default
        let file = fm.temporaryDirectory.appendingPathComponent("IOSBA-push-\(UUID().uuidString.lowercased()).apns")
        defer { try? fm.removeItem(at: file) }
        try data.write(to: file, options: .atomic)
        try ensureSimulatorBooted(udid: udid)
        try ensureAppInstalled(udid: udid, bundleID: bundleID, buildFolder: buildFolder)
        DeviceManager.openSimulatorGUI(udid: udid)
        do {
            _ = try runCapture(["simctl", "push", udid, bundleID, file.path])
        } catch {
            throw BuildError(friendlySimulatorError(error.localizedDescription, action: "Send test push"))
        }
        let label = (payload["aps"] as? [String: Any])?["alert"] as? [String: Any]
        let titleText = label?["title"] as? String
        return titleText.map { "Sent test push notification “\($0)” to \(bundleID)." } ?? "Sent test push notification to \(bundleID)."
    }

    /// Validates a deep-link/universal-link URL before handing it to simctl.
    static func validateEventURL(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BuildError("Enter a URL or deep link before opening it.") }
        guard !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
              let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            throw BuildError("Enter a valid URL with a scheme, for example myapp://home or https://example.com/path.")
        }
        return trimmed
    }

    static func openURL(udid: String, urlString: String, bundleID: String? = nil, buildFolder: URL? = nil) throws -> String {
        let udid = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty else { throw BuildError("No simulator was recorded for the last build.") }
        let url = try validateEventURL(urlString)
        try ensureSimulatorBooted(udid: udid)
        if let bundleID, !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try ensureAppInstalled(udid: udid, bundleID: bundleID, buildFolder: buildFolder)
        }
        DeviceManager.openSimulatorGUI(udid: udid)
        do {
            _ = try runCapture(["simctl", "openurl", udid, url])
        } catch {
            throw BuildError(friendlySimulatorError(error.localizedDescription, action: "Open URL"))
        }
        return "Opened \(url) in the Simulator."
    }

    /// Reads Associated Domains entries (applinks:/webcredentials:/activitycontinuation:)
    /// from project entitlements/project files to pre-fill the event sheet.
    static func associatedDomains(inProjectFolder folder: URL) -> [String] {
        let fm = FileManager.default
        let skipped: Set<String> = [".git", ".build", "DerivedData", "build", "node_modules", "Backups", ".iosbuildassistant"]
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [String] = []
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard ["entitlements", "yml", "yaml", "plist"].contains(ext) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), (values.fileSize ?? 0) < 256 * 1024,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let pattern = #"(?:applinks|webcredentials|activitycontinuation):([A-Za-z0-9.*_-]+)"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges > 1 else { continue }
                let domain = ns.substring(with: match.range(at: 1))
                if !found.contains(domain) { found.append(domain) }
            }
        }
        return found.sorted()
    }

    /// Reads CFBundleURLSchemes from Info.plist/project files for deep-link suggestions.
    static func customURLSchemes(inProjectFolder folder: URL) -> [String] {
        let fm = FileManager.default
        let skipped: Set<String> = [".git", ".build", "DerivedData", "build", "node_modules", "Backups", ".iosbuildassistant"]
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var found: [String] = []
        for case let url as URL in enumerator {
            if skipped.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
            let ext = url.pathExtension.lowercased()
            guard ["plist", "entitlements", "yml", "yaml"].contains(ext) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), (values.fileSize ?? 0) < 256 * 1024,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let xmlPattern = #"<key>CFBundleURLSchemes</key>\s*<array>(.*?)</array>"#
            if let regex = try? NSRegularExpression(pattern: xmlPattern, options: [.dotMatchesLineSeparators]) {
                let ns = text as NSString
                for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
                    let block = ns.substring(with: match.range(at: 1))
                    let stringRegex = try? NSRegularExpression(pattern: #"<string>([^<]+)</string>"#)
                    let blockNS = block as NSString
                    for item in stringRegex?.matches(in: block, range: NSRange(location: 0, length: blockNS.length)) ?? [] where item.numberOfRanges > 1 {
                        let scheme = blockNS.substring(with: item.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !scheme.isEmpty, !found.contains(scheme) { found.append(scheme) }
                    }
                }
            }
            let ymlPattern = #"(?m)CFBundleURLSchemes:\s*\n((?:[ \t]*-[ \t]*[^\n]+\n?)+)"#
            if let regex = try? NSRegularExpression(pattern: ymlPattern) {
                let ns = text as NSString
                for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges > 1 {
                    let block = ns.substring(with: match.range(at: 1))
                    for line in block.split(whereSeparator: { $0.isNewline }) {
                        var value = String(line).trimmingCharacters(in: .whitespaces)
                        if value.hasPrefix("-") { value.removeFirst(); value = value.trimmingCharacters(in: .whitespaces) }
                        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'\\"))
                        if !value.isEmpty, !found.contains(value) { found.append(value) }
                    }
                }
            }
        }
        return found.sorted()
    }

    static func suggestedEventURL(projectFolder: URL, bundleID: String) -> String {
        let schemes = customURLSchemes(inProjectFolder: projectFolder)
        if let scheme = schemes.first { return "\(scheme)://" }
        let domains = associatedDomains(inProjectFolder: projectFolder)
        if let domain = domains.first { return "https://\(domain)/" }
        let fallback = bundleID.split(separator: ".").last.map(String.init)?.lowercased() ?? "myapp"
        return "\(fallback)://"
    }
}

/// One actionable Swift compiler diagnostic extracted from an `xcodebuild` log.
struct BuildCompilerError: Identifiable, Hashable, Codable {
    /// Absolute, standardized path inside the loaded project directory.
    let filePath: String
    /// Path relative to the loaded project directory (for logs and the agent).
    let relativePath: String
    let line: Int
    let column: Int?
    let message: String

    var id: String { "\(filePath):\(line):\(column ?? 0):\(message)" }

    var locationLabel: String {
        "\(relativePath):\(line)\(column.map { ":\($0)" } ?? "")"
    }

    /// Parses Swift/Xcode `error:` lines from a build log. Only diagnostics for
    /// `.swift` files inside `projectDirectory` are returned; identical
    /// diagnostics are deduplicated and build folders / hidden folders ignored.
    static func parse(_ output: String, projectDirectory: URL) -> [BuildCompilerError] {
        let root = projectDirectory.standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let excluded: Set<String> = [".build", "DerivedData", "build"]
        let pattern = #"^(.*?):([0-9]+):(?:([0-9]+):)?\s*(?:fatal\s+)?error:\s*(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen = Set<String>()
        var result: [BuildCompilerError] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            // Strip leading tool prefixes some Xcode versions add before a path.
            let candidateLine = line
                .replacingOccurrences(of: "^\\s*", with: "", options: .regularExpression)
            let ns = candidateLine as NSString
            guard let match = regex.firstMatch(in: candidateLine, options: [], range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges >= 5 else { continue }
            let rawPath = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            guard let lineNumber = Int(ns.substring(with: match.range(at: 2))), lineNumber > 0 else { continue }
            let columnRange = match.range(at: 3)
            let column: Int?
            if columnRange.location == NSNotFound || columnRange.length == 0 {
                column = nil
            } else {
                let columnText = ns.substring(with: columnRange)
                column = columnText.isEmpty ? nil : Int(columnText)
            }
            let message = ns.substring(with: match.range(at: 4)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty, !rawPath.isEmpty else { continue }

            let resolved: URL
            if rawPath.hasPrefix("/") {
                resolved = URL(fileURLWithPath: rawPath)
            } else {
                resolved = root.appendingPathComponent(rawPath)
            }
            let standardized = resolved.standardizedFileURL
            guard standardized.path.hasPrefix(rootPath) else { continue }
            guard standardized.pathExtension.lowercased() == "swift" else { continue }
            let relative = String(standardized.path.dropFirst(rootPath.count))
            let components = relative.split(separator: "/").map(String.init)
            guard !components.isEmpty,
                  !components.contains(where: { excluded.contains($0) || $0.hasPrefix(".") }) else { continue }
            guard components.last?.hasPrefix(".") != true else { continue }

            let diagnostic = BuildCompilerError(filePath: standardized.path, relativePath: relative, line: lineNumber, column: column, message: message)
            if seen.insert(diagnostic.id).inserted {
                result.append(diagnostic)
            }
            if result.count >= 80 { break }
        }
        return result
    }

    /// Extracts a compact, actionable excerpt from a failed xcodebuild log
    /// when no Swift compiler diagnostics could be parsed (for example asset
    /// catalog, linker, signing, simulator/device install or destination
    /// failures). Used by Fix with AI so the button is available for every
    /// build failure, not only Swift `error:` lines with a file and line.
    static func failureExcerpt(_ output: String, maxLines: Int = 100, maxChars: Int = 6000) -> String {
        let rawLines = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !rawLines.isEmpty else { return "" }
        var picked: [String] = []
        var seen = Set<String>()
        func add(_ line: String) {
            guard seen.insert(line).inserted else { return }
            picked.append(line)
        }
        for line in rawLines {
            let lower = line.lowercased()
            if lower.contains("error:") || lower.contains("failed") || lower.contains("failure") ||
                lower.contains("unable to") || lower.contains("cannot ") || lower.contains("could not") ||
                lower.contains("fatal") || lower.contains("** build") || lower.contains("the following build commands failed") ||
                lower.contains("command ") && lower.contains(" exited with ") {
                add(line)
            }
        }
        // Also keep the tail of the log so context around the final failure is available.
        for line in rawLines.suffix(24) { add(line) }
        if picked.isEmpty { picked = Array(rawLines.suffix(maxLines)) }
        var text = picked.suffix(maxLines).joined(separator: "\n")
        if text.count > maxChars { text = String(text.suffix(maxChars)) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


/// Why a build failed, and whether a Swift-source AI repair can help.
enum BuildFailureCategory: String, Equatable {
    case compilerErrors
    case frameworkSetup
    case sourceOrProject
    case deviceInstall
    case simulatorInstall
    case codeSigning
    case schemeOrProduct
    case postBuildSuccess
}

struct BuildFailureAssessment: Equatable {
    let category: BuildFailureCategory
    let isFixableWithAI: Bool
    let userMessage: String
}

/// Classifies a failed xcodebuild run before the app offers Fix with AI. Swift
/// compiler diagnostics are always fixable by code; device-install, Simulator
/// launch, signing/provisioning and post-export failures are setup or
/// connectivity problems and must not send the Swift sources to a model.
enum BuildFailureClassifier {
    static func assess(log: String, failureSummary: String, parsedErrorCount: Int) -> BuildFailureAssessment {
        if parsedErrorCount > 0 {
            let noun = parsedErrorCount == 1 ? "error" : "errors"
            return BuildFailureAssessment(
                category: .compilerErrors,
                isFixableWithAI: true,
                userMessage: "Build failed — \(parsedErrorCount) Swift compiler \(noun) found. Use Fix with AI."
            )
        }
        let lower = (log + "\n" + failureSummary).lowercased()
        func containsAny(_ markers: [String]) -> Bool {
            markers.contains { lower.contains($0) }
        }
        // Godot 4 export setup problems (missing binary, export templates or iOS
        // preset, failed Godot export) are infrastructure errors — never send
        // Swift sources to Fix with AI for them.
        let godotSetupMarkers = [
            "godot ios export failed", "godot 4 was not found", "godot ios export templates",
            "godot finished exporting but", "godot export did not create", "export_presets.cfg",
            "export templates are missing", "no export template", "failed to export",
            "missing arm64 simulator support", "simulator libgodot", "x86_64-only",
            "ios-arm64_x86_64-simulator", "libgodot.a"
        ]
        if containsAny(godotSetupMarkers) || (lower.contains("godot") && GodotToolchain.isExportSetupFailure(log + "\n" + failureSummary)) {
            return BuildFailureAssessment(
                category: .frameworkSetup,
                isFixableWithAI: false,
                userMessage: "Build failed during Godot 4 export/setup. Install Godot 4.3+ and the iOS export templates (Godot → Editor → Manage Export Templates → Download and Install) and keep the iOS preset in godot/export_presets.cfg, then build again. Fix with AI is skipped because this is a Godot toolchain/preset problem, not a Swift compiler error."
            )
        }
        let deviceMarkers = [
            "devicectl device install", "devicectl", "coredevice", "controlchannelconnectionerror",
            "a connection to this device could not be established", "connection reset by peer",
            "transport error", "nwerror", "device install failed", "unable to install",
            "device is locked", "installing on iphone", "installing on ipad", "installing on ",
            "developer disk image", "lockdownd", "device install", "could not connect to the device"
        ]
        if containsAny(deviceMarkers) {
            let connectionProblem = containsAny([
                "connection could not be established", "connection was invalidated", "connection reset by peer",
                "controlchannelconnectionerror", "transport error", "nwerror", "coredeviceerror",
                "could not connect to the device"
            ])
            let message: String
            if connectionProblem {
                message = "Build failed during device install — the iPhone connection was interrupted (CoreDevice connection reset/invalidated). Archive and IPA export succeeded; reconnect and unlock the iPhone, trust this Mac if prompted and keep it awake, then build again. Fix with AI is skipped because no Swift source change can fix a device connection error."
            } else {
                message = "Build failed during device install. Archive and IPA export succeeded; reconnect or unlock the iPhone, make sure the app is not open or in use, then build again. Fix with AI is skipped because no Swift source change fixes a device install problem."
            }
            return BuildFailureAssessment(category: .deviceInstall, isFixableWithAI: false, userMessage: message)
        }
        let simulatorMarkers = [
            "simctl install", "simulator install failed", "boot simulator failed",
            "launch app in simulator failed", "simulator install", "simctl launch"
        ]
        if containsAny(simulatorMarkers) {
            return BuildFailureAssessment(
                category: .simulatorInstall,
                isFixableWithAI: false,
                userMessage: "Build failed while installing or launching in the Simulator. Boot the Simulator, check the selected device, then build again. Fix with AI is skipped because the Swift build itself did not report a compiler error."
            )
        }
        let noAppMarkers = [
            "expected one .app", "produced no .app", "no .app was found",
            "check the scheme builds one ios app", "does not build an ios app"
        ]
        if containsAny(noAppMarkers) {
            return BuildFailureAssessment(
                category: .schemeOrProduct,
                isFixableWithAI: false,
                userMessage: "Build failed because the selected scheme did not produce an iOS .app. Choose the app scheme in the Scheme menu (usually named after your app), not a Swift package product scheme such as a library/framework product, then build again. Fix with AI is skipped because the Swift code compiled successfully and no source change can fix the wrong scheme."
            )
        }
        let archiveSucceeded = containsAny(["** archive succeeded **", "** build succeeded **"])
        let exportSucceeded = containsAny(["** export succeeded **"])
        if archiveSucceeded && exportSucceeded {
            return BuildFailureAssessment(
                category: .postBuildSuccess,
                isFixableWithAI: false,
                userMessage: "Archive and IPA export succeeded; the failure happened after export while installing or handing off the IPA. Reconnect the device and build again. Fix with AI is skipped because the Swift code compiled successfully."
            )
        }
        let signingMarkers = [
            "provisioning profile", "no profiles for", "requires a development team", "code signing",
            "codesign", "signing certificate", "failed to register bundle identifier", "signing for \"",
            "doesn't include the application-identifier", "doesn't include the ",
            "entitlements file", "no signing certificate", "no identities are available for signing"
        ]
        if containsAny(signingMarkers) {
            return BuildFailureAssessment(
                category: .codeSigning,
                isFixableWithAI: false,
                userMessage: "Build failed during signing or provisioning. Check the team, profile and capabilities in Change setup, then build again. Fix with AI is skipped because it only repairs Swift source errors."
            )
        }
        return BuildFailureAssessment(
            category: .sourceOrProject,
            isFixableWithAI: true,
            userMessage: "Build failed — no Swift compiler diagnostics were parsed. Use Fix with AI to inspect the build log and repair it."
        )
    }
}

/// The app version and build number read from a project before a build.
struct ProjectVersionInfo: Equatable {
    var marketingVersion: String
    var buildNumber: String

    var display: String { "Version \(marketingVersion) (build \(buildNumber))" }
}

/// The result of bumping the build number or marketing version before a build.
struct ProjectVersionUpdate: Equatable {
    let previous: ProjectVersionInfo
    let updated: ProjectVersionInfo
    let changedProjectYML: Bool
    let changedXcodeProject: Bool
    let regeneratedXcodeProject: Bool
}

/// Resolves the current marketing version for an existing project from both
/// project.yml and the generated Xcode project, so editing never downgrades a
/// project (for example 0.1.1) to a stale default 0.1.0.
enum ProjectVersionResolver {
    static func components(_ version: String) -> [Int] {
        var parts = version.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").map { Int($0) ?? 0 }
        while parts.count < 3 { parts.append(0) }
        return Array(parts.prefix(3))
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let left = components(a), right = components(b)
        for index in 0..<3 where left[index] != right[index] {
            return left[index] > right[index]
        }
        return false
    }

    /// Highest numeric version among valid MAJOR.MINOR[.PATCH] candidates.
    static func newest(_ versions: [String]) -> String? {
        let valid = versions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}$"#, options: .regularExpression) != nil }
        guard var best = valid.first else { return nil }
        for candidate in valid.dropFirst() where isNewer(candidate, than: best) {
            best = candidate
        }
        return best
    }

    /// Bumps MAJOR for complex/major tasks, MINOR for localized/minor tasks,
    /// or PATCH for a quick bug-fix/TestFlight release. MAJOR/MINOR keep the
    /// current number of components (2 or 3); PATCH always uses 3 components.
    static func bump(_ version: String, by bump: ProjectVersionBump) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]+(?:\.[0-9]+){1,2}$"#, options: .regularExpression) != nil else { return trimmed }
        let original = trimmed.split(separator: ".").map { Int($0) ?? 0 }
        if bump == .patch {
            var parts = original
            while parts.count < 3 { parts.append(0) }
            parts[2] += 1
            return parts.prefix(3).map(String.init).joined(separator: ".")
        }
        let count = original.count == 2 ? 2 : 3
        var parts = original
        while parts.count < count { parts.append(0) }
        switch bump {
        case .major:
            parts[0] += 1
            for index in 1..<count { parts[index] = 0 }
        case .minor:
            parts[1] += 1
            if count > 2 { parts[2] = 0 }
        case .patch:
            break
        }
        return parts.prefix(count).map(String.init).joined(separator: ".")
    }

    /// Computes the version after applying recorded edit tasks from a legacy
    /// project that was edited before automatic task version bumps existed.
    static func versionApplyingRecordedTasks(from baseVersion: String, adaptations: [ProjectDraft.AdaptationSnapshot]) -> String {
        var version = baseVersion
        for snapshot in adaptations {
            let fileCount = max(1, snapshot.files?.count ?? 1)
            let promptLength = snapshot.prompt.trimmingCharacters(in: .whitespacesAndNewlines).count
            let isSmall = promptLength <= 180 || (fileCount <= 2 && promptLength <= 260)
            version = bump(version, by: isSmall ? .minor : .major)
        }
        return version
    }

    /// Extracts all MARKETING_VERSION values from a project.pbxproj build settings block.
    static func marketingVersions(inPbxproj text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"MARKETING_VERSION\s*=\s*\"?([0-9]+(?:\.[0-9]+){1,2})\"?\s*;"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : nil
        }
    }

    /// Extracts all CURRENT_PROJECT_VERSION values from a project.pbxproj build settings block.
    static func buildNumbers(inPbxproj text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"CURRENT_PROJECT_VERSION\s*=\s*\"?([0-9]+)\"?\s*;"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : nil
        }
    }

    /// Reads MARKETING_VERSION and CURRENT_PROJECT_VERSION values from project.yml.
    static func projectYMLVersion(in text: String) -> (marketing: String?, build: String?) {
        func values(_ key: String) -> [String] {
            let escaped = NSRegularExpression.escapedPattern(for: key)
            guard let regex = try? NSRegularExpression(pattern: #"(?m)^[ \t]*"# + escaped + #":[ \t]*\"?([^\"\n]+?)\"?[ \t]*$"#) else { return [] }
            let ns = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
                match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) : nil
            }
        }
        let marketing = newest(values("MARKETING_VERSION"))
        let builds = values("CURRENT_PROJECT_VERSION").compactMap { Int($0) }
        let build = builds.max().map(String.init)
        return (marketing, build)
    }

    /// Parses xcodebuild -showBuildSettings output into (marketing, build).
    static func buildSettingsVersion(in text: String) -> (marketing: String?, build: String?) {
        func first(_ key: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: #"(?m)^[ \t]*"# + NSRegularExpression.escapedPattern(for: key) + #"\s*=\s*(\S+)[ \t]*$"#) else { return nil }
            let ns = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
            return ns.substring(with: match.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return (first("MARKETING_VERSION"), first("CURRENT_PROJECT_VERSION"))
    }

    /// Reads the current app version and build number from project.yml, then
    /// the generated .xcodeproj, with an xcodebuild -showBuildSettings fallback
    /// for projects that only expose their version there.
    static func read(in folder: URL, xcodeProject: URL? = nil, scheme: String = "", configuration: String = "Release", allowXcodeBuildFallback: Bool = true) -> ProjectVersionInfo? {
        let fm = FileManager.default
        var marketing: String?
        var build: String?
        let ymlURL = folder.appendingPathComponent("project.yml")
        if let text = try? String(contentsOf: ymlURL, encoding: .utf8) {
            let parsed = projectYMLVersion(in: text)
            marketing = parsed.marketing
            build = parsed.build
        }
        let xcode: URL? = {
            if let xcodeProject {
                let ext = xcodeProject.pathExtension.lowercased()
                if ext == "xcodeproj" { return xcodeProject }
                if ext == "xcworkspace" {
                    let sibling = xcodeProject.deletingPathExtension().appendingPathExtension("xcodeproj")
                    if fm.fileExists(atPath: sibling.path) { return sibling }
                    return nil
                }
            }
            return (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]))?.first { $0.pathExtension.lowercased() == "xcodeproj" }
        }()
        if marketing == nil || build == nil, let xcode {
            let pbxURL = xcode.appendingPathComponent("project.pbxproj")
            if let text = try? String(contentsOf: pbxURL, encoding: .utf8) {
                if marketing == nil { marketing = newest(marketingVersions(inPbxproj: text)) }
                if build == nil { build = buildNumbers(inPbxproj: text).compactMap { Int($0) }.max().map(String.init) }
            }
        }
        if (marketing == nil || build == nil), allowXcodeBuildFallback, let xcode {
            var arguments = ["xcodebuild", "-showBuildSettings", "-project", xcode.path, "-configuration", configuration.isEmpty ? "Release" : configuration]
            if !scheme.isEmpty { arguments += ["-scheme", scheme] }
            if let output = runXcodeBuildShowSettings(arguments) {
                let parsed = buildSettingsVersion(in: output)
                marketing = marketing ?? parsed.marketing
                build = build ?? parsed.build
            }
        }
        guard let marketing, let build, !marketing.isEmpty, !build.isEmpty else { return nil }
        return ProjectVersionInfo(marketingVersion: marketing, buildNumber: build)
    }

    /// Runs `xcrun xcodebuild -showBuildSettings` for projects whose version is
    /// only discoverable through Xcode's resolved build settings.
    private static func runXcodeBuildShowSettings(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}


enum ProjectVersionBump: String, Equatable {
    case major
    case minor
    case patch

    static let allowedCLINames: [String] = ["patch", "minor", "major"]

    var label: String {
        switch self {
        case .major: return "major"
        case .minor: return "minor"
        case .patch: return "patch"
        }
    }
}
