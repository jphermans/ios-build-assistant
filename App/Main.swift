import SwiftUI
import AppKit

@main enum EntryPoint {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--export-help-pdf" {
            let url = URL(fileURLWithPath: args[2])
            let docs = HelpMarkdown.loadDocs()
            let data = HelpPDFExporter.pdfData(docs: docs)
            do {
                try data.write(to: url, options: .atomic)
                print("Exported \(docs.count) help topics to \(url.path) (\(data.count) bytes)")
                exit(docs.isEmpty || data.count < 1000 ? 1 : 0)
            } catch {
                print("Could not export Help PDF: \(error.localizedDescription)")
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--db-import-project" {
            do {
                let sync = try ProjectFileStore.importProject(from: URL(fileURLWithPath: args[2], isDirectory: true), log: { print($0, terminator: "") })
                print("projectID=\(sync.project.id)")
                print("name=\(sync.project.name)")
                print("files=\(sync.project.fileCount) inserted=\(sync.inserted) updated=\(sync.updated) deleted=\(sync.deleted)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 4 && args[1] == "--db-load-project" {
            do {
                let materialized = try ProjectFileStore.materialize(projectID: args[2], into: URL(fileURLWithPath: args[3], isDirectory: true), log: { print($0, terminator: "") })
                print("loaded=\(materialized.filesWritten) folder=\(materialized.folder.path)")
                print("xcodeproj=\(materialized.xcodeProject?.path ?? "none")")
                exit(materialized.xcodeProject == nil ? 1 : 0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 2 && args[1] == "--db-list-projects" {
            for project in ProjectFileStore.projects() {
                print("\(project.id) | \(project.name) | \(project.version) | \(project.fileCount) files | \(project.sizeLabel) | \(project.folderPath)")
            }
            exit(0)
        }
        if args.count == 3 && args[1] == "--db-delete-project" {
            let ok = ProjectFileStore.deleteProject(id: args[2])
            print("deleted=\(ok)")
            exit(ok ? 0 : 1)
        }
        if args.count == 3 && args[1] == "--check-permissions" {
            var url = URL(fileURLWithPath: args[2], isDirectory: true)
            if url.pathExtension == "xcodeproj" || url.pathExtension == "xcworkspace" {
                url = url.deletingLastPathComponent()
            }
            let report = AppPermission.inspectProject(folder: url)
            print(report.summary)
            exit(report.missing.isEmpty ? 0 : 1)
        }
        if args.count == 2 && args[1] == "--list-permissions" {
            for permission in AppPermission.allCases {
                let keys = permission.infoPlistKeys.isEmpty ? "(no Info.plist key)" : permission.infoPlistKeys.joined(separator: ", ")
                print("\(permission.displayName) | \(keys)")
            }
            exit(0)
        }
        if args.count == 2 && args[1] == "--list-capabilities" {
            for capability in AppleCapability.allCases {
                let entitlements = capability.entitlementKeys.isEmpty ? "none" : capability.entitlementKeys.joined(separator: ", ")
                let plist = capability.infoPlistKeys.isEmpty ? "none" : capability.infoPlistKeys.joined(separator: ", ")
                print("\(capability.rawValue) | \(capability.displayName) | \(capability.category.rawValue) | entitlements: \(entitlements) | Info.plist: \(plist)")
            }
            exit(0)
        }
        if args.count == 3 && args[1] == "--list-project-capabilities" {
            var url = URL(fileURLWithPath: args[2], isDirectory: true)
            if url.pathExtension == "xcodeproj" || url.pathExtension == "xcworkspace" {
                url = url.deletingLastPathComponent()
            }
            let found = AppleCapability.declaredCapabilities(inProject: url)
            print(found.isEmpty ? "none" : AppleCapability.allCases.filter { found.contains($0) }.map(\.rawValue).joined(separator: ","))
            exit(0)
        }
        if args.count >= 4 && args[1] == "--add-capabilities" {
            var url = URL(fileURLWithPath: args[2], isDirectory: true)
            if url.pathExtension != "xcodeproj" && url.pathExtension != "xcworkspace" && url.pathExtension != ProjectDraft.fileExtension {
                let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                if let xcode = entries.first(where: { $0.pathExtension.lowercased() == "xcodeproj" }) {
                    url = xcode
                } else if let draft = entries.first(where: { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }) {
                    url = draft
                }
            }
            var capabilities: [AppleCapability] = []
            for raw in args.dropFirst(3) {
                guard let capability = AppleCapability(rawValue: raw) else {
                    print("Unknown capability: \(raw). Run --list-capabilities to list them.")
                    exit(1)
                }
                if !capabilities.contains(capability) { capabilities.append(capability) }
            }
            do {
                let project = try ProjectAdapter.load(from: url, log: { print($0, terminator: "") })
                let result = try ProjectAdapter(project: project, log: { print($0, terminator: "") }).apply(files: [], capabilities: capabilities)
                print("CAPABILITIES ADDED: \(result.changedFiles.joined(separator: " | "))")
                print("VERSION: \(result.version)")
                exit(0)
            } catch {
                print("Adding capabilities failed: \(error.localizedDescription)")
                exit(1)
            }
        }
        if args.count == 4 && args[1] == "--apply-edit-same" {
            // Regression hook: simulate Edit with AI returning one existing file
            // byte-for-byte unchanged. It must fail with a no-change message,
            // leave the version untouched and create no Git commit.
            let url = URL(fileURLWithPath: args[2], isDirectory: true)
            let relative = args[3]
            do {
                let project = try ProjectAdapter.load(from: url)
                let target = project.sourceRoot.appendingPathComponent(relative)
                let existing = try String(contentsOf: target, encoding: .utf8)
                let result = try ProjectAdapter(project: project, log: { print($0, terminator: "") })
                    .apply(files: [AgentFile(path: relative, contents: existing)], versionBump: .minor, commitMessage: "Edit with AI: unchanged test")
                print("APPLIED: \(result.summary) version=\(result.previousVersion)->\(result.version)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--check-app-store-listing" {
            do {
                let package = try AppStoreListingPackage.load(from: URL(fileURLWithPath: args[2], isDirectory: true))
                let issues = package.validationIssues
                if issues.isEmpty {
                    print("Listing package OK: \(package.bundleID) · \(package.locales.keys.sorted().joined(separator: ", ")) · \(package.screenshotFiles.count) screenshots")
                    exit(0)
                }
                for issue in issues { print("ERROR: \(issue)") }
                exit(1)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--upload-app-store-listing" {
            let credentials = AppStoreConnectTokenStore.load()
            do {
                let package = try AppStoreListingPackage.load(from: URL(fileURLWithPath: args[2], isDirectory: true))
                let issues = package.validationIssues
                guard issues.isEmpty else {
                    for issue in issues { print("ERROR: \(issue)") }
                    exit(1)
                }
                Task { @MainActor in
                    do {
                        let summary = try await AppStoreListingUploader(credentials: credentials).upload(package: package) { line in
                            print("[listing] \(line)")
                        }
                        print(summary.message)
                        exit(0)
                    } catch {
                        print(error.localizedDescription)
                        exit(1)
                    }
                }
                dispatchMain()
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 2 && (args[1] == "--verify-simulator" || args[1] == "--verify-simulator-fast") {
            guard (5...6).contains(args.count) else { exit(64) }
            let tools = BuildTools(log: { print($0, terminator: "") }, stage: { print($0) })
            do {
                let project = URL(fileURLWithPath: args[2]); let scheme = args[3]
                let fast = args[1] == "--verify-simulator-fast"
                guard try tools.schemes(project).contains(scheme) else { throw BuildError("Scheme listing: ‘\(scheme)’ not found") }
                var request = BuildRequest(project: project, scheme: scheme, configuration: fast ? "Debug" : "Release", minimum: "18.0", target: .simulator, signing: .automatic, team: "", profile: nil, exportProfile: nil, export: .development, installID: args.count == 6 ? args[5] : nil, output: URL(fileURLWithPath: args[4]), openSimulator: false)
                request.fastSimulatorBuild = fast
                _ = try tools.build(request)
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--project-version" {
            let url = URL(fileURLWithPath: args[2]).standardizedFileURL
            let ext = url.pathExtension.lowercased()
            let folder = (ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension) ? url.deletingLastPathComponent() : url
            let xcodeProject = ext == "xcodeproj" ? url : nil
            guard let info = ProjectVersionResolver.read(in: folder, xcodeProject: xcodeProject) else {
                print("Could not read the project version from project.yml or the Xcode project.")
                exit(1)
            }
            print("Version: \(info.marketingVersion)")
            print("Build: \(info.buildNumber)")
            print("Display: \(info.display)")
            exit(0)
        }
        if args.count == 3 && args[1] == "--bump-build" {
            let url = URL(fileURLWithPath: args[2]).standardizedFileURL
            let ext = url.pathExtension.lowercased()
            let folder = (ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension) ? url.deletingLastPathComponent() : url
            let xcodeProject = ext == "xcodeproj" ? url : nil
            do {
                let update = try ProjectCreator.bumpBuildNumber(in: folder, xcodeProject: xcodeProject, log: { print($0, terminator: "") })
                print("Previous: \(update.previous.display)")
                print("Updated: \(update.updated.display)")
                print("Regenerated Xcode project: \(update.regeneratedXcodeProject)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 4 && args[1] == "--bump-version" {
            guard let bump = ProjectVersionBump(rawValue: args[3]) else {
                print("Bump must be one of: \(ProjectVersionBump.allowedCLINames.joined(separator: ", ")).")
                exit(64)
            }
            let url = URL(fileURLWithPath: args[2]).standardizedFileURL
            let ext = url.pathExtension.lowercased()
            let folder = (ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension) ? url.deletingLastPathComponent() : url
            let xcodeProject = ext == "xcodeproj" ? url : nil
            do {
                let update = try ProjectCreator.bumpMarketingVersion(in: folder, xcodeProject: xcodeProject, bump: bump, log: { print($0, terminator: "") })
                print("Previous: \(update.previous.display)")
                print("Updated: \(update.updated.display)")
                print("Regenerated Xcode project: \(update.regeneratedXcodeProject)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--repair-app-icon" {
            do {
                let folder = URL(fileURLWithPath: args[2], isDirectory: true)
                let changed = try ProjectCreator.repairAppIconSetup(in: folder, log: { print($0, terminator: "") })
                if changed { _ = try ProjectCreator.regenerateXcodeProject(in: folder, log: { print($0, terminator: "") }) }
                print("Repaired: \(changed)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--materialize-draft" {
            do {
                let opened = try ProjectFileLoader(log: { print($0, terminator: "") }).open(URL(fileURLWithPath: args[2]))
                for message in opened.messages { print(message) }
                print("Project: \(opened.project.path)")
                print("Folder: \(opened.folder.path)")
                print("Created: \(opened.createdScaffold)")
                print("Generated: \(opened.generatedXcodeProject)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 3 && args[1] == "--test-stdio-mcp" {
            let command = args[2]
            let mcpArgs = Array(args.dropFirst(3))
            let config = MCPServerConfig(id: "cli-stdio-test", name: "CLI stdio test", enabled: true, builtIn: false, transport: .stdio, command: command, arguments: mcpArgs)
            Task { @MainActor in
                do {
                    let message = try await MCPDiagnostics.test(server: config, token: nil)
                    print(message)
                    exit(0)
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
            }
            dispatchMain()
        }
        if args.count == 3 && args[1] == "--repair-test-target" {
            do {
                let folder = URL(fileURLWithPath: args[2], isDirectory: true)
                let changed = try ProjectCreator.repairOrEnsureTestTarget(in: folder, log: { print($0, terminator: "") })
                if changed { _ = try ProjectCreator.regenerateXcodeProject(in: folder, log: { print($0, terminator: "") }) }
                print("Test target repaired: \(changed)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 5 && args[1] == "--run-tests" {
            let tools = BuildTools(log: { print($0, terminator: "") }, stage: { print($0) })
            do {
                let summary = try tools.runTests(project: URL(fileURLWithPath: args[2]), scheme: args[3], simulatorUDID: args[4])
                print("SUMMARY: \(summary.summaryText) (\(summary.passed) passed, \(summary.failed) failed)")
                exit(summary.total > 0 && summary.allPassed ? 0 : 1)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 3 && args[1] == "--prepare-framework" {
            let folder = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
            let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
            let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
            let stored = ProjectFileStore.project(folder: folder)?.frameworkPluginID
            let frameworkID = stored ?? FrameworkSupport.detectFramework(in: folder, appName: appName)
            guard let frameworkID else {
                print("No framework project detected in \(folder.path).")
                exit(1)
            }
            let minimum = (yml.range(of: #"iOS:\s*\"?([0-9]+(?:\.[0-9]+){1,2})"#, options: .regularExpression).map { String(yml[$0]) }?.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).filter { !$0.isEmpty }.last) ?? "18.0"
            do {
                var tools = BuildTools()
                tools.log = { print($0, terminator: "") }
                tools.stage = { print("== \($0)") }
                try tools.prepareFrameworkIfNeeded(folder: folder, frameworkID: frameworkID, minimum: minimum)
                print("Framework prepare finished for \(frameworkID).")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 2 && args[1] == "--framework-check" {
            let rawInput = args.count >= 3 ? args[2] : ""
            let raw = ["godot", "godot-4"].contains(rawInput.lowercased()) ? FrameworkSupport.godotID : rawInput
            guard let plugin = FrameworkCatalog.plugin(id: raw) else {
                print("Usage: --framework-check <webview|capacitor|tauri|godot4> (godot is accepted as an alias for godot4)")
                exit(64)
            }
            let report = FrameworkRequirements.check(frameworkID: plugin.id)
            print("Framework: \(plugin.name) (\(plugin.id))")
            print(report.doctorText)
            print("Result: \(report.ready ? "READY" : "NOT READY")")
            exit(report.ready ? 0 : 1)
        }
        if args.count >= 2 && args[1] == "--tauri-plugins" {
            let modules = TauriPluginCatalog.modules()
            let directory = TauriPluginCatalog.directory()
            print("Tauri plugin bundle: \(directory?.path ?? "not found")")
            print("iOS-capable plugins: \(modules.count)")
            for module in modules {
                let register = TauriPluginCatalog.registerSource(id: module.id) != nil
                print("- \(module.id) · \(module.crate) \(module.crateVersion ?? "") · ios=\(module.iosSupport)\(module.cargoTarget == "mobile" ? " · mobile-only" : "") · permissions=\(module.tauriPermissions.count) · register.rs=\(register ? "yes" : "synthesised")")
            }
            exit(modules.isEmpty ? 1 : 0)
        }
        if args.count >= 2 && (args[1] == "--doctor" || args[1] == "--framework-doctor") {
            var target: AgentDoctor.Target?
            if args.count >= 3, args[1] == "--doctor" {
                switch args[2].lowercased() {
                case "swiftui", "swift-ui": target = .swiftUI
                case "webview", "vanilla", "vanilla-webview": target = .webView
                case "capacitor": target = .capacitor
                case "tauri": target = .tauri
                case "godot", "godot4", "godot-4": target = .godot
                case "all": target = nil
                default:
                    print("Unknown doctor target: \(args[2]). Use swiftui, webview, capacitor, tauri, godot or all.")
                    exit(64)
                }
            }
            let report = target.map { AgentDoctor.run(target: $0) } ?? AgentDoctor.run()
            print(report.text)
            exit(0)
        }
        if args.count >= 6 && args[1] == "--create-project" {
            var rest = args.count > 6 ? Array(args[6...]) : []
            var devices: ProjectDeviceSupport = .universal
            if let first = rest.first, !first.hasPrefix("--") {
                guard let selected = ProjectDeviceSupport(rawValue: first) else {
                    print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                    exit(64)
                }
                devices = selected
                rest.removeFirst()
            }
            guard let options = parseCreateOptions(rest, allowSkills: false) else { exit(64) }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], version: options.version, devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true), extraSigning: options.capabilities.contains(where: \.requiresExtraSigning), includeTests: options.includeTests, frameworkPluginID: options.frameworkPluginID, devicePluginIDs: options.devicePluginIDs, iphoneDuo: options.iphoneDuo)
            do {
                let identity = try options.developerIdentity()
                let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request, capabilities: options.capabilities, packages: options.packages, developerIdentity: identity)
                print("Created: \(created.project.path)")
                print("Folder: \(created.folder.path)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 2 && args[1] == "--print-ai" {
            let settings = AISettingsStore.load()
            let key = AISettingsStore.apiKey(for: settings)
            print("provider=\(settings.provider.rawValue)")
            print("baseURL=\(settings.trimmedBaseURL)")
            print("model=\(settings.trimmedModel)")
            print("key=\(key.isEmpty ? "missing" : "stored, ends in " + (AITokenStore.fingerprint(key) ?? ""))")
            print("settingsDatabase=\(SettingsDatabase.fileURL.path)")
            print("settingsDatabasePermissions=\(SettingsDatabase.filePermissions ?? "none")")
            print("tokenCount=\(SettingsDatabase.tokenCount)")
            print("configured=\(settings.validationError(token: key) == nil)")
            exit(0)
        }
        if args.count >= 8 && args[1] == "--create-project-icon" {
            guard let devices = ProjectDeviceSupport(rawValue: args[6]) else {
                print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                exit(64)
            }
            let iconURL = URL(fileURLWithPath: args[7])
            guard let iconData = try? Data(contentsOf: iconURL) else {
                print("Could not read icon PNG at \(iconURL.path)")
                exit(1)
            }
            guard let options = parseCreateOptions(Array(args[8...]), allowSkills: false) else { exit(64) }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], version: options.version, devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true), extraSigning: options.capabilities.contains(where: \.requiresExtraSigning), includeTests: options.includeTests)
            do {
                let identity = try options.developerIdentity()
                let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request, appIconPNG: iconData, capabilities: options.capabilities, packages: options.packages, developerIdentity: identity)
                print("Created: \(created.project.path)")
                print("Folder: \(created.folder.path)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 3 && args[1] == "--reference-image-info" {
            do {
                let url = URL(fileURLWithPath: args[2])
                let data = try Data(contentsOf: url)
                let normalized = try ReferenceImageAttachment.normalized(from: data, originalName: url.lastPathComponent)
                print("Reference image: \(normalized.summary)")
                print("dimensions=\(normalized.pixelWidth)x\(normalized.pixelHeight) mediaType=\(normalized.mediaType) bytes=\(normalized.data.count)")
                exit(0)
            } catch {
                print("Reference image error: \(error.localizedDescription)")
                exit(1)
            }
        }
        if args.count >= 8 && args[1] == "--agent-create" {
            guard let devices = ProjectDeviceSupport(rawValue: args[6]) else {
                print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                exit(64)
            }
            guard let options = parseCreateOptions(Array(args[8...]), allowSkills: true) else { exit(64) }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], version: options.version, devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true), extraSigning: options.capabilities.contains(where: \.requiresExtraSigning), includeTests: options.includeTests)
            let idea = args[7]
            var referenceImage: ReferenceImageAttachment?
            if let imagePath = options.referenceImagePath {
                do {
                    let imageURL = URL(fileURLWithPath: imagePath)
                    let data = try Data(contentsOf: imageURL)
                    let normalized = try ReferenceImageAttachment.normalized(from: data, originalName: imageURL.lastPathComponent)
                    referenceImage = normalized
                    print("Reference image: \(normalized.summary)")
                } catch {
                    print("Could not prepare the reference image at \(imagePath): \(error.localizedDescription)")
                    exit(1)
                }
            }
            let skillsStore = SkillsStore()
            let allSkills = skillsStore.load()
            var activeSkills: [AgentSkill]?
            if !options.skillIDs.isEmpty {
                var combined = skillsStore.activeSkills(forPrompt: idea, from: allSkills)
                for rawID in options.skillIDs {
                    let token = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard let skill = allSkills.first(where: { $0.id == token || SkillsStore.slug(for: $0.name) == token }) else {
                        print("Unknown skill: \(rawID). Run --print-skills to list skill ids.")
                        exit(64)
                    }
                    combined.append(skill)
                }
                var seen = Set<String>()
                activeSkills = combined.filter { seen.insert($0.id).inserted }
            }
            let identity: DeveloperIdentity?
            do { identity = try options.developerIdentity() } catch { print(error.localizedDescription); exit(1) }
            let settings = AISettingsStore.load()
            let key = AISettingsStore.apiKey(for: settings)
            Task { @MainActor in
                do {
                    let result = try await CodingAgent.generate(request: request, prompt: idea, settings: settings, token: key, skills: activeSkills, memoryNotes: AgentMemoryStore.notes, projectMemory: AgentMemoryStore().load(), selectedCapabilities: options.capabilities, selectedPackages: options.packages, includeTests: options.includeTests, developerIdentityName: identity?.name ?? "", developerIdentityHasLogo: identity?.hasLogo ?? false, referenceImage: referenceImage, onOutput: { line in print(line) })
                    let allPackages = SwiftPackageDependency.merged(options.packages + result.packages)
                    let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request, generatedFiles: result.files, capabilities: options.capabilities, packages: allPackages, developerIdentity: identity)
                    AgentMemoryStore().add(appName: request.name, prompt: idea, files: result.files, provider: settings.provider.rawValue, model: settings.trimmedModel)
                    print("Created: \(created.project.path)")
                    print("Folder: \(created.folder.path)")
                    print("Files: \(result.files.map(\.path).joined(separator: ", "))")
                    if !allPackages.isEmpty { print("SPM packages: \(allPackages.map(\.packageLabel).joined(separator: "; "))") }
                    exit(0)
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
            }
            dispatchMain()
        }
        if args.count >= 2 && args[1] == "--print-skills" {
            let skills = SkillsStore().load()
            if skills.isEmpty {
                print("No skills configured.")
            } else {
                for skill in skills {
                    print("\(skill.id)\t\(skill.enabled ? "enabled" : "disabled")\t\(skill.builtIn ? "built-in" : "custom")\t\(skill.name)\t\(skill.description)")
                }
            }
            exit(0)
        }
        if args.count == 2 && args[1] == "--print-agents" {
            ExternalAgentStore.seedBuiltInsIfNeeded()
            let agents = ExternalAgentStore.all()
            if agents.isEmpty {
                print("No external agents configured.")
            } else {
                for agent in agents {
                    let masked = ExternalAgentStore.maskedToken(for: agent) ?? "none"
                    let state = agent.enabled ? "enabled" : "disabled"
                    let origin = agent.builtIn ? "built-in" : "custom"
                    print("\(agent.id)\t\(state)\t\(origin)\t\(agent.transport.rawValue)\t\(agent.endpointSummary)\ttoken=\(masked)\tmodel=\(agent.trimmedModelOverride.isEmpty ? "default" : agent.trimmedModelOverride)")
                }
            }
            exit(0)
        }
        if args.count == 3 && args[1] == "--test-external-agent" {
            // Runs the same Test Connection path as Settings → External
            // Agents (including starting an Agent Zero bridge instance).
            Task { @MainActor in
                guard let agent = ExternalAgentStore.agent(id: args[2]) else {
                    print("No external agent with id \(args[2]). Use --print-agents to list ids.")
                    exit(1)
                }
                var candidate = agent
                candidate.enabled = true
                do {
                    let message = try await ExternalAgentRunner.testConnection(agent: candidate)
                    print(message)
                    AgentZeroBridge.stopAll()
                    exit(0)
                } catch {
                    print(error.localizedDescription)
                    AgentZeroBridge.stopAll()
                    exit(1)
                }
            }
            RunLoop.main.run()
        }
        if args.count == 3 && args[1] == "--import-skill" {
            do {
                let imported = try SkillsStore().importSkill(from: URL(fileURLWithPath: args[2]))
                print("Imported skill: \(imported.id) — \(imported.name)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 2 && args[1] == "--print-setup" {
            let report = SetupChecker.check()
            for item in report.items {
                let state: String
                switch item.status {
                case .ready: state = "ready"
                case .missing: state = "missing"
                case .optionalMissing: state = "optional-missing"
                }
                print("\(item.required ? "REQUIRED" : "OPTIONAL") \(item.id): \(state) — \(item.detail) [\(item.action?.buttonTitle ?? "no action")]")
            }
            print("requiredReady=\(report.requiredReady)")
            exit(0)
        }
        IOSBuildAssistant.main()
    }

    private struct CreateOptions {
        let version: String
        let skillIDs: [String]
        let capabilities: [AppleCapability]
        let packages: [SwiftPackageDependency]
        let referenceImagePath: String?
        let developerName: String?
        let developerLogoPath: String?
        let includeTests: Bool
        let frameworkPluginID: String?
        let devicePluginIDs: [String]
        let iphoneDuo: Bool

        func developerIdentity() throws -> DeveloperIdentity? {
            if let path = developerLogoPath {
                let url = URL(fileURLWithPath: path)
                guard let data = try? Data(contentsOf: url) else {
                    throw BuildError("Could not read the developer logo image at \(path).")
                }
                let identity = DeveloperIdentity(name: developerName ?? "", logoPNG: data)
                return identity.isAvailable ? identity : nil
            }
            guard let name = developerName else { return nil }
            let identity = DeveloperIdentity(name: name)
            return identity.isAvailable ? identity : nil
        }
    }

    /// Optional flags appended after the positional arguments of a create hook:
    /// `--version X.Y.Z`, `--capability <id>` (repeatable) and `--skill <id>`
    /// for --agent-create. Existing CLI invocations without flags continue to
    /// work unchanged.
    private static func parseCreateOptions(_ tokens: [String], allowSkills: Bool) -> CreateOptions? {
        var version = NewProjectRequest.defaultVersion
        var skillIDs: [String] = []
        var capabilities: [AppleCapability] = []
        var packages: [SwiftPackageDependency] = []
        var referenceImagePath: String?
        var developerName: String?
        var developerLogoPath: String?
        var includeTests = false
        var frameworkPluginID: String?
        var devicePluginIDs: [String] = []
        var iphoneDuo = false
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token == "--version" {
                guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                    print("--version needs a value such as 0.1.0 or 1.2.3.")
                    return nil
                }
                version = tokens[index + 1]
                index += 2
            } else if token.hasPrefix("--version=") {
                let value = String(token.dropFirst("--version=".count))
                guard !value.isEmpty else {
                    print("--version needs a value such as 0.1.0 or 1.2.3.")
                    return nil
                }
                version = value
                index += 1
            } else if allowSkills && token == "--skill" {
                guard index + 1 < tokens.count else {
                    print("--skill needs a skill id (for example swiftdata-persistence).")
                    return nil
                }
                skillIDs.append(tokens[index + 1])
                index += 2
            } else if allowSkills && token.hasPrefix("--skill=") {
                skillIDs.append(String(token.dropFirst("--skill=".count)))
                index += 1
            } else if token == "--capability" {
                guard index + 1 < tokens.count else {
                    print("--capability needs a capability id. Run --list-capabilities to list them.")
                    return nil
                }
                let raw = tokens[index + 1]
                guard let capability = AppleCapability(rawValue: raw) else {
                    print("Unknown capability: \(raw). Run --list-capabilities to list them.")
                    return nil
                }
                if !capabilities.contains(capability) { capabilities.append(capability) }
                index += 2
            } else if token.hasPrefix("--capability=") {
                let raw = String(token.dropFirst("--capability=".count))
                guard let capability = AppleCapability(rawValue: raw) else {
                    print("Unknown capability: \(raw). Run --list-capabilities to list them.")
                    return nil
                }
                if !capabilities.contains(capability) { capabilities.append(capability) }
                index += 1
            } else if token == "--package" || token.hasPrefix("--package=") {
                let rawValue: String
                if token == "--package" {
                    guard index + 1 < tokens.count else {
                        print("--package needs <https-github-url>|<version>|<product>, for example https://github.com/apple/swift-markdown.git|0.4.0|Markdown.")
                        return nil
                    }
                    rawValue = tokens[index + 1]
                    index += 2
                } else {
                    rawValue = String(token.dropFirst("--package=".count))
                    index += 1
                }
                guard let pkg = SwiftPackageDependency.parseFlag(rawValue) else {
                    print("Invalid --package value: \(rawValue). Use <https-github-url>|<MAJOR.MINOR.PATCH>|<ProductName>.")
                    return nil
                }
                packages.append(pkg)
            } else if allowSkills && token == "--reference-image" {
                guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                    print("--reference-image needs a path to a PNG, JPEG, HEIC or WebP image.")
                    return nil
                }
                referenceImagePath = tokens[index + 1]
                index += 2
            } else if allowSkills && token.hasPrefix("--reference-image=") {
                let value = String(token.dropFirst("--reference-image=".count))
                guard !value.isEmpty else {
                    print("--reference-image needs a path to a PNG, JPEG, HEIC or WebP image.")
                    return nil
                }
                referenceImagePath = value
                index += 1
            } else if token == "--developer-name" {
                guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                    print("--developer-name needs a name such as JPHsystems.")
                    return nil
                }
                developerName = tokens[index + 1]
                index += 2
            } else if token.hasPrefix("--developer-name=") {
                developerName = String(token.dropFirst("--developer-name=".count))
                index += 1
            } else if token == "--developer-logo" {
                guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                    print("--developer-logo needs a path to a PNG image.")
                    return nil
                }
                developerLogoPath = tokens[index + 1]
                index += 2
            } else if token.hasPrefix("--developer-logo=") {
                developerLogoPath = String(token.dropFirst("--developer-logo=".count))
                index += 1
            } else if token == "--include-tests" {
                includeTests = true
                index += 1
            } else if token == "--iphone-duo" {
                iphoneDuo = true
                index += 1
            } else if token == "--framework" || token.hasPrefix("--framework=") {
                let raw: String
                if token == "--framework" {
                    guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                        print("--framework needs a framework id (webview, capacitor, tauri or godot4).")
                        return nil
                    }
                    raw = tokens[index + 1]
                    index += 2
                } else {
                    raw = String(token.dropFirst("--framework=".count))
                    index += 1
                }
                guard FrameworkCatalog.plugin(id: raw) != nil else {
                    let ids = FrameworkCatalog.all.map(\.id).joined(separator: ", ")
                    print("Unknown framework plugin: \(raw). Available: \(ids).")
                    return nil
                }
                frameworkPluginID = raw
            } else if token == "--device-plugin" || token.hasPrefix("--device-plugin=") {
                let raw: String
                if token == "--device-plugin" {
                    guard index + 1 < tokens.count, !tokens[index + 1].isEmpty else {
                        print("--device-plugin needs a plugin id (for example haptics or camera).")
                        return nil
                    }
                    raw = tokens[index + 1]
                    index += 2
                } else {
                    raw = String(token.dropFirst("--device-plugin=".count))
                    index += 1
                }
                if !devicePluginIDs.contains(raw) { devicePluginIDs.append(raw) }
            } else {
                print("Unknown option: \(token). Supported options: --version <version>, --capability <id>, --package <url|version|product>, --include-tests, --framework <webview|capacitor|tauri|godot4>, --device-plugin <id>, --iphone-duo\(allowSkills ? ", --skill <id>, --reference-image <path>" : "").")
                return nil
            }
        }
        if let frameworkPluginID {
            let valid = Set(FrameworkSupport.devicePlugins(for: frameworkPluginID).map(\.id))
            let invalid = devicePluginIDs.filter { !valid.contains($0) }
            if !invalid.isEmpty {
                let allowed = FrameworkSupport.devicePlugins(for: frameworkPluginID).map(\.id).joined(separator: ", ")
                print("Unknown device plugin(s) for \(frameworkPluginID): \(invalid.joined(separator: ", ")). Available: \(allowed.isEmpty ? "none" : allowed).")
                return nil
            }
        } else if !devicePluginIDs.isEmpty {
            print("--device-plugin requires --framework <webview|capacitor|tauri|godot4>.")
            return nil
        }
        if iphoneDuo && frameworkPluginID != FrameworkSupport.capacitorID {
            print("--iphone-duo requires --framework capacitor.")
            return nil
        }
        return CreateOptions(version: version, skillIDs: skillIDs, capabilities: capabilities, packages: packages, referenceImagePath: referenceImagePath, developerName: developerName, developerLogoPath: developerLogoPath, includeTests: includeTests, frameworkPluginID: frameworkPluginID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuo)
    }
}

struct IOSBuildAssistant: App {
    init() {
        AppLog.general.info("iOS Build Assistant launched (version \\(AppWindows.marketingVersion, privacy: .public) build \\(AppWindows.buildNumber, privacy: .public))")
        AppearanceStore.applyCurrent()
        // Quitting the app must not leave a running xcodebuild / cargo / npm
        // behind: terminate every tracked build child process first.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            AppLog.general.info("App terminating: cancelling tracked build processes")
            BuildProcessRegistry.shared.cancelAll()
        }
        Task { @MainActor in
            LegacySettingsMigration.run()
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            MenuBarAgentIconController.shared.start()
        }
        // Backup retention: cap per-project AI backups/checkpoints and remove
        // orphans for deleted projects, including existing projects on launch.
        Task.detached(priority: .utility) {
            let activeFolders = Set(ProjectFileStore.projects().map { $0.folderURL })
            _ = ProjectBackupStore.pruneAll(activeProjectFolders: activeFolders)
            _ = AgentCheckpointStore.prune(activeProjectFolders: activeFolders)
            for folder in activeFolders {
                _ = SwiftSourcePruner.pruneLocalBackups(projectRoot: folder)
            }
        }
        // Screenshot/automation hooks: open Help or About at launch without
        // driving the menu bar (used by the release screenshot capture).
        let args = CommandLine.arguments
        if args.contains("--show-help") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showHelp()
            }
        } else if args.contains("--show-about") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showAbout()
            }
        } else if args.contains("--show-ai-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .ai)
            }
        } else if args.contains("--show-skills-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .skills)
            }
        } else if args.contains("--show-app-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .app)
            }
        } else if args.contains("--show-mcp-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .mcp)
            }
        } else if args.contains("--show-terminal-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .terminal)
            }
        } else if args.contains("--show-build-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .build)
            }
        } else if args.contains("--show-tools-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((1.2) * 1_000_000_000))

                AppWindows.showSettings(tab: .tools)
            }
        } else if args.contains("--show-automation-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .automation)
            }
        } else if args.contains("--show-frameworks-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .frameworks)
            }
        } else if args.contains("--show-sync-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .sync)
            }
        } else if args.contains("--show-automation-settings") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showSettings(tab: .publish)
            }
        } else if args.contains("--show-new-project") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showNewProject()
            }
        } else if args.contains("--show-devices") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                AppWindows.showDevicesSimulators()
            }
        }
        if let demoImage = ProcessInfo.processInfo.environment["IOSBA_DEMO_EDIT_SCREENSHOT"],
           let demoProject = ProcessInfo.processInfo.environment["IOSBA_DEMO_PROJECT"],
           !demoImage.isEmpty, !demoProject.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                AppWindows.showAdaptProject(
                    url: URL(fileURLWithPath: demoProject),
                    referenceImageURL: URL(fileURLWithPath: demoImage),
                    focusPrompt: true
                )
            }
        }
    }

    var body: some Scene {
        Window("iOS Build Assistant", id: "main") { AppPreferencesHost { ModernRootView() } }
            .defaultSize(width: AppWindowMetrics.width, height: AppWindowMetrics.height)
            .windowResizability(.contentMinSize)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("New iOS Project…") { AppWindows.showNewProject() }
                        .keyboardShortcut("n", modifiers: .command)
                    Button("Command Palette…") {
                        NotificationCenter.default.post(name: .toggleCommandPalette, object: nil)
                    }
                    .keyboardShortcut("k", modifiers: .command)
                    Divider()
                    Button("Run Build") {
                        NotificationCenter.default.post(name: .paletteAction, object: "build")
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    Button("Stop Build") {
                        NotificationCenter.default.post(name: .paletteAction, object: "stop")
                    }
                    .keyboardShortcut(".", modifiers: .command)
                }
                CommandGroup(replacing: .saveItem) {
                    Button("Close Page") { AppWindows.closeCurrentPage() }
                        .keyboardShortcut("w", modifiers: .command)
                }
                CommandGroup(replacing: .appSettings) {
                    Button("App Settings…") { AppWindows.showSettings(tab: .app) }
                        .keyboardShortcut(",", modifiers: .command)
                    Button("AI Settings…") { AppWindows.showSettings(tab: .ai) }
                        .keyboardShortcut(",", modifiers: [.command, .shift])
                    Button("Terminal Settings…") { AppWindows.showSettings(tab: .terminal) }
                    Button("Publish Settings…") { AppWindows.showSettings(tab: .publish) }
                    Button("Frameworks Settings…") { AppWindows.showSettings(tab: .frameworks) }
                }
                CommandGroup(replacing: .help) {
                    Button("iOS Build Assistant Help") { AppWindows.showHelp() }
                        .keyboardShortcut("?", modifiers: .command)
                }
                CommandGroup(replacing: .appInfo) {
                    Button("About iOS Build Assistant") { AppWindows.showAbout() }
                    Button("Check for Updates…") {
                        Task { await UpdateChecker.interactiveCheck() }
                    }
                }
            }
    }
}
