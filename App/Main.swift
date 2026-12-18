import SwiftUI

@main enum EntryPoint {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.count >= 2 && args[1] == "--verify-simulator" {
            guard (5...6).contains(args.count) else { exit(64) }
            let tools = BuildTools(log: { print($0, terminator: "") }, stage: { print($0) })
            do {
                let project = URL(fileURLWithPath: args[2]); let scheme = args[3]
                guard try tools.schemes(project).contains(scheme) else { throw BuildError("Scheme listing: ‘\(scheme)’ not found") }
                _ = try tools.build(.init(project: project, scheme: scheme, configuration: "Release", minimum: "18.0", target: .simulator, signing: .automatic, team: "", profile: nil, exportProfile: nil, export: .development, installID: args.count == 6 ? args[5] : nil, output: URL(fileURLWithPath: args[4]), openSimulator: false))
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count >= 6 && args[1] == "--create-project" {
            guard args.count == 6 || args.count == 7 else { exit(64) }
            let devices: ProjectDeviceSupport
            if args.count == 7 {
                guard let selected = ProjectDeviceSupport(rawValue: args[6]) else {
                    print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                    exit(64)
                }
                devices = selected
            } else {
                devices = .universal
            }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true))
            do {
                let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request)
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
            print("tokenFile=\(AITokenStore.fileURL.path)")
            print("tokenPermissions=\(AITokenStore.filePermissions ?? "none")")
            print("configured=\(settings.validationError(token: key) == nil)")
            exit(0)
        }
        if args.count == 8 && args[1] == "--create-project-icon" {
            guard let devices = ProjectDeviceSupport(rawValue: args[6]) else {
                print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                exit(64)
            }
            let iconURL = URL(fileURLWithPath: args[7])
            guard let iconData = try? Data(contentsOf: iconURL) else {
                print("Could not read icon PNG at \(iconURL.path)")
                exit(1)
            }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true))
            do {
                let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request, appIconPNG: iconData)
                print("Created: \(created.project.path)")
                print("Folder: \(created.folder.path)")
                exit(0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        if args.count == 8 && args[1] == "--agent-create" {
            guard let devices = ProjectDeviceSupport(rawValue: args[6]) else {
                print("Device support must be one of: \(ProjectDeviceSupport.allCases.map(\.rawValue).joined(separator: ", "))")
                exit(64)
            }
            let request = NewProjectRequest(name: args[2], organization: args[3], minimum: args[4], devices: devices, destination: URL(fileURLWithPath: args[5], isDirectory: true))
            let idea = args[7]
            let settings = AISettingsStore.load()
            let key = AISettingsStore.apiKey(for: settings)
            Task { @MainActor in
                do {
                    let files = try await CodingAgent.generate(request: request, prompt: idea, settings: settings, token: key, onOutput: { line in print(line) })
                    let created = try ProjectCreator(log: { print($0, terminator: "") }).create(request, generatedFiles: files)
                    print("Created: \(created.project.path)")
                    print("Folder: \(created.folder.path)")
                    print("Files: \(files.map(\.path).joined(separator: ", "))")
                    exit(0)
                } catch {
                    print(error.localizedDescription)
                    exit(1)
                }
            }
            dispatchMain()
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
}

struct IOSBuildAssistant: App {
    init() {
        AppearanceStore.applyCurrent()
    }

    var body: some Scene {
        Window("iOS Build Assistant", id: "main") { AppPreferencesHost { AppRootView() } }
            .defaultSize(width: 1060, height: 710)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("New iOS Project…") { AppWindows.showNewProject() }
                        .keyboardShortcut("n", modifiers: .command)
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
                }
                CommandGroup(replacing: .help) {
                    Button("iOS Build Assistant Help") { AppWindows.showHelp() }
                        .keyboardShortcut("?", modifiers: .command)
                }
                CommandGroup(replacing: .appInfo) {
                    Button("About iOS Build Assistant") { AppWindows.showAbout() }
                }
            }
    }
}
