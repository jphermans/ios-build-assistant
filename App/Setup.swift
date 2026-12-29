import Foundation

struct SetupItem: Identifiable {
    enum Status {
        case ready
        case missing
        case optionalMissing

        var iconName: String {
            switch self {
            case .ready: return "checkmark.circle.fill"
            case .missing: return "exclamationmark.triangle.fill"
            case .optionalMissing: return "minus.circle"
            }
        }
    }

    enum Action {
        case openXcodeAppStore
        case selectXcode(String)
        case openXcode(String)
        case installXcodeGen(String)
        case installGitHubCLI(String)
        case installNode(String)
        case openNodeDownload
        case openHomebrew
        case openGodotDownload
        case openGodotTemplates

        var buttonTitle: String {
            switch self {
            case .openXcodeAppStore: return "Open App Store"
            case .selectXcode: return "Use Xcode"
            case .openXcode: return "Open Xcode"
            case .installXcodeGen: return "Install"
            case .installGitHubCLI: return "Install"
            case .installNode: return "Install"
            case .openNodeDownload: return "Get Node.js"
            case .openHomebrew: return "Get Homebrew"
            case .openGodotDownload: return "Get Godot 4"
            case .openGodotTemplates: return "Export Templates Guide"
            }
        }
    }

    let id: String
    let title: String
    let required: Bool
    let status: Status
    let detail: String
    let action: Action?
}

struct SetupReport {
    let items: [SetupItem]

    var required: [SetupItem] { items.filter(\.required) }
    var optional: [SetupItem] { items.filter { !$0.required } }
    var requiredReady: Bool { required.allSatisfy { $0.status == .ready } }

    var missingRequired: [SetupItem] { required.filter { $0.status != .ready } }
}

struct CommandOutput {
    let status: Int32
    let output: String
    var succeeded: Bool { status == 0 }
}

enum SetupChecker {
    /// Inspect the local toolchain without changing the system. Missing optional
    /// tools are reported as optional so the user knows what is actually needed.
    static func check() -> SetupReport {
        let fm = FileManager.default
        let selected = runCommand("/usr/bin/xcode-select", ["-p"])
        let developerDir = selected.succeeded ? selected.output.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let selectedXcode = xcodeAppPath(from: developerDir)
        let versionResult = runCommand("/usr/bin/xcodebuild", ["-version"])

        var xcodeReady = false
        var xcodeDetail: String
        var xcodeAction: SetupItem.Action?

        if versionResult.succeeded, let parsed = parseXcodeVersion(versionResult.output) {
            let major = Int(parsed.version.split(separator: ".").first ?? "") ?? 0
            if major >= 16 {
                xcodeReady = true
                xcodeDetail = "Xcode \(parsed.version) (\(parsed.build)) · selected and ready."
            } else {
                xcodeDetail = "Xcode \(parsed.version) is selected; Xcode 16 or newer is required."
                xcodeAction = .openXcodeAppStore
            }
        } else if let selectedXcode, fm.fileExists(atPath: selectedXcode) {
            xcodeDetail = "Xcode is selected but not ready. Open Xcode once to finish setup."
            xcodeAction = .openXcode(selectedXcode)
        } else if let candidate = installedXcodeCandidate() {
            xcodeDetail = "Xcode is installed at \(candidate) but is not selected."
            xcodeAction = .selectXcode(candidate)
        } else {
            xcodeDetail = "Install full Xcode from the App Store, then open it once."
            xcodeAction = .openXcodeAppStore
        }

        let sdkVersion = runCommand("/usr/bin/xcrun", ["--sdk", "iphoneos", "--show-sdk-version"])
        let sdkPath = runCommand("/usr/bin/xcrun", ["--sdk", "iphoneos", "--show-sdk-path"])
        var sdkReady = false
        var sdkDetail: String
        var sdkAction: SetupItem.Action?
        if sdkVersion.succeeded, sdkPath.succeeded, fm.fileExists(atPath: sdkPath.output) {
            sdkReady = true
            sdkDetail = "iOS \(sdkVersion.output) SDK installed · includes simctl and devicectl."
        } else if xcodeReady, let app = selectedXcode ?? installedXcodeCandidate() {
            sdkDetail = "Open Xcode once to install the iOS platform, then Recheck."
            sdkAction = .openXcode(app)
        } else {
            sdkDetail = "Not available until full Xcode is selected."
        }

        let brewPath = homebrewExecutable()
        var brewReady = false
        var brewDetail: String
        var brewAction: SetupItem.Action?
        if let brewPath {
            let brewVersion = runCommand(brewPath, ["--version"])
            if brewVersion.succeeded {
                brewReady = true
                brewDetail = "\(firstLine(brewVersion.output)) · optional, only for source tools."
            } else {
                brewDetail = "Optional · Homebrew is present but could not run."
            }
        } else {
            brewDetail = "Not installed · optional, not needed to build or install apps."
            brewAction = .openHomebrew
        }

        let xcodegenVersion = xcodegenVersion()
        var xcodegenDetail: String
        var xcodegenAction: SetupItem.Action?
        if let version = xcodegenVersion {
            xcodegenDetail = "\(version) · optional; needed to create new projects and regenerate this app's project."
        } else if brewReady, let brewPath {
            xcodegenDetail = "Not installed · optional for builds; needed to create new projects or regenerate this app's project."
            xcodegenAction = .installXcodeGen(brewPath)
        } else {
            xcodegenDetail = "Not installed · optional for builds; needed to create new projects. Install Homebrew first if you want it."
        }

        let ghVersion = gitHubCLIVersion()
        var ghDetail: String
        var ghAction: SetupItem.Action?
        if let version = ghVersion {
            ghDetail = "\(version) · optional; GitHub CLI is installed for GitHub workflows (gh auth login, gh repo). Push to GitHub and Pull from GitHub use git + the GitHub API directly."
        } else if brewReady, let brewPath {
            ghDetail = "Not installed · optional; needed only for GitHub CLI workflows. Install with Homebrew (brew install gh). Push to GitHub and Pull from GitHub work without it."
            ghAction = .installGitHubCLI(brewPath)
        } else {
            ghDetail = "Not installed · optional; needed only for GitHub CLI workflows. Install Homebrew or gh from cli.github.com when you want to use gh commands."
        }

        let frameworkItems = frameworkSetupItems()
        return SetupReport(items: [
            SetupItem(id: "xcode", title: "Xcode", required: true, status: xcodeReady ? .ready : .missing, detail: xcodeDetail, action: xcodeAction),
            SetupItem(id: "ios-sdk", title: "iOS SDK", required: true, status: sdkReady ? .ready : .missing, detail: sdkDetail, action: sdkAction),
            SetupItem(id: "xcodegen", title: "XcodeGen", required: false, status: xcodegenVersion != nil ? .ready : .optionalMissing, detail: xcodegenDetail, action: xcodegenAction),
            SetupItem(id: "homebrew", title: "Homebrew", required: false, status: brewReady ? .ready : .optionalMissing, detail: brewDetail, action: brewAction),
            SetupItem(id: "gh-cli", title: "GitHub CLI (gh)", required: false, status: ghVersion != nil ? .ready : .optionalMissing, detail: ghDetail, action: ghAction),
        ] + frameworkItems)
    }

    /// Framework plugin prerequisites (only enabled plugins appear). WebView
    /// requires no tools; Capacitor checks Node.js 24+, npm and Xcode 27+;
    /// Tauri v2 checks Rust, Cargo, the iOS targets and tauri-cli; Godot 4
    /// checks the godot binary and the iOS export templates.
    static func frameworkSetupItems() -> [SetupItem] {
        let brewPath = homebrewExecutable()
        return FrameworkPluginStore.enabledPlugins().map { plugin in
            let report = FrameworkRequirements.cachedReport(frameworkID: plugin.id)
                ?? FrameworkRequirements.check(frameworkID: plugin.id)
            let action: SetupItem.Action?
            if report.ready {
                action = nil
            } else if let firstMissing = report.missing.first,
                      case .installManagedNode = firstMissing.remedy {
                action = .installNode(brewPath ?? "")
            } else if let firstMissing = report.missing.first,
                      case .openURL(let url) = firstMissing.remedy {
                if url == GodotToolchain.downloadURL {
                    action = .openGodotDownload
                } else if url == GodotToolchain.exportTemplateGuideURL {
                    action = .openGodotTemplates
                } else {
                    action = .openNodeDownload
                }
            } else {
                action = nil
            }
            return SetupItem(
                id: "framework-\(plugin.id)",
                title: "Framework: \(plugin.name)",
                required: false,
                status: report.ready ? .ready : .optionalMissing,
                detail: report.summaryText,
                action: action
            )
        }
    }

    static func homebrewExecutable() -> String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// GitHub CLI (`gh`) is optional for the app's GitHub Push/Pull features
    /// (which use git + REST API) but checked and reported in the Environment panel.
    static func gitHubCLIVersion() -> String? {
        let result = runCommand("/usr/bin/env", ["gh", "--version"])
        guard result.succeeded else { return nil }
        let line = firstLine(result.output)
        let version = line.replacingOccurrences(of: "gh version ", with: "")
        return version.isEmpty ? nil : version
    }

    static func xcodegenVersion() -> String? {
        let result = runCommand("/usr/bin/env", ["xcodegen", "--version"])
        guard result.succeeded else { return nil }
        let version = firstLine(result.output).replacingOccurrences(of: "Version: ", with: "")
        return version.isEmpty ? nil : version
    }

    static func runCommand(_ executable: String, _ arguments: [String], currentDirectory: URL? = nil) -> CommandOutput {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SDKROOT")
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + inherited
        process.environment = environment
        do {
            try process.run()
        } catch {
            return CommandOutput(status: 127, output: error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandOutput(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func parseXcodeVersion(_ output: String) -> (version: String, build: String)? {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        guard let first = lines.first, first.hasPrefix("Xcode ") else { return nil }
        let version = String(first.dropFirst("Xcode ".count)).trimmingCharacters(in: .whitespaces)
        let buildLine = lines.first { $0.hasPrefix("Build version ") }
        let build = buildLine.map { String($0.dropFirst("Build version ".count)) } ?? ""
        return (version, build)
    }

    private static func xcodeAppPath(from developerDir: String) -> String? {
        guard let range = developerDir.range(of: ".app") else { return nil }
        let app = String(developerDir[..<range.upperBound])
        return FileManager.default.fileExists(atPath: app + "/Contents/Developer") ? app : nil
    }

    private static func installedXcodeCandidate() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["/Applications/Xcode.app", "/Applications/Xcode-beta.app", home + "/Applications/Xcode.app"]
        return candidates.first { FileManager.default.fileExists(atPath: $0 + "/Contents/Developer") }
    }

    private static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }
}
