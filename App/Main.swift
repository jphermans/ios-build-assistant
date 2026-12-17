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
    var body: some Scene {
        Window("iOS Build Assistant", id: "main") { BuilderView() }
            .defaultSize(width: 1060, height: 710)
            .commands {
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
