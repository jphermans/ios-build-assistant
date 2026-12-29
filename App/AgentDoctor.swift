import Foundation

/// Collects a support-friendly diagnostics report without exposing tokens or
/// API keys. Used by the Tools tab Doctor card and saved as a text bundle.
enum AgentDoctor {
    struct Check: Equatable, Identifiable {
        let id: String
        let title: String
        let status: String
        let detail: String
        var ok: Bool { status.lowercased().contains("ok") || status.lowercased().contains("found") || status.lowercased().contains("ready") }
    }

    struct Report {
        let generatedAt: Date
        let text: String
        let checks: [Check]
        let warnings: [String]
    }

    /// What the Doctor inspects. In Advanced mode the Doctor first asks which
    /// kind of app to check: a native SwiftUI app or one of the web framework
    /// plugins (so framework toolchains are only reported for the chosen one).
    enum Target: String, CaseIterable, Identifiable, Equatable {
        case swiftUI
        case webView
        case capacitor
        case tauri
        case godot

        var id: String { rawValue }

        var title: String {
            switch self {
            case .swiftUI: return "SwiftUI app"
            case .webView: return "Vanilla WebView"
            case .capacitor: return "Capacitor 9"
            case .tauri: return "Tauri v2"
            case .godot: return "Godot 4"
            }
        }

        var subtitle: String {
            switch self {
            case .swiftUI: return "Native SwiftUI app — no framework plugin or extra runtime"
            case .webView: return "HTML/CSS/JS inside WKWebView — no Node.js or Rust runtime"
            case .capacitor: return "Needs Node.js 24+, npm and Xcode 27+ (private Node.js runtime)"
            case .tauri: return "Needs Rust, Cargo, the iOS targets and tauri-cli (private Rust toolchain)"
            case .godot: return "Needs Godot 4.3+ (godot binary) and the Godot iOS export templates"
            }
        }

        var frameworkID: String? {
            switch self {
            case .swiftUI: return nil
            case .webView: return FrameworkSupport.webviewID
            case .capacitor: return FrameworkSupport.capacitorID
            case .tauri: return FrameworkSupport.tauriID
            case .godot: return FrameworkSupport.godotID
            }
        }
    }

    private static func toolOutput(_ executable: String, _ arguments: [String], timeout: TimeInterval = 8) -> String? {
        guard let path = ExternalAgentRunner.resolveExecutable(executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func firstLine(_ text: String?) -> String {
        guard let text, let line = text.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return "not found" }
        return line
    }

    /// Full report: every check, including every enabled framework plugin.
    static func run() -> Report { build(target: nil) }

    /// Focused report for one app type — Advanced mode asks first whether to
    /// check a SwiftUI app or one of the framework plugins.
    static func run(target: Target) -> Report { build(target: target) }

    private static func build(target: Target?) -> Report {
        let now = Date()
        var checks: [Check] = []
        var warnings: [String] = []
        if let target {
            checks.append(Check(id: "doctor-target", title: "Doctor target", status: "OK", detail: "\(target.title) — \(target.subtitle)"))
        }
        let xcodePath = toolOutput("xcode-select", ["-p"]) ?? "not found"
        checks.append(Check(id: "xcode", title: "Xcode developer directory", status: xcodePath == "not found" ? "Missing" : "OK", detail: xcodePath))
        if xcodePath == "not found" { warnings.append("Full Xcode is required for builds and Simulator verification.") }
        let xcodeVersion = firstLine(toolOutput("xcodebuild", ["-version"]))
        checks.append(Check(id: "xcodebuild", title: "xcodebuild", status: xcodeVersion == "not found" ? "Missing" : "OK", detail: xcodeVersion))
        let swiftVersion = firstLine(toolOutput("swift", ["--version"]))
        checks.append(Check(id: "swift", title: "Swift compiler", status: swiftVersion == "not found" ? "Missing" : "OK", detail: swiftVersion))
        let xcodegen = firstLine(toolOutput("xcodegen", ["--version"]))
        checks.append(Check(id: "xcodegen", title: "XcodeGen", status: xcodegen == "not found" ? "Optional missing" : "Found", detail: xcodegen))
        if xcodegen == "not found" { warnings.append("XcodeGen is optional for existing .xcodeproj projects but recommended for project.yml regeneration.") }
        let git = firstLine(toolOutput("git", ["--version"]))
        checks.append(Check(id: "git", title: "Git", status: git == "not found" ? "Missing" : "OK", detail: git))
        for tool in ["node", "npx", "uv", "uvx"] {
            let version = firstLine(toolOutput(tool, ["--version"]))
            checks.append(Check(id: tool, title: tool, status: version == "not found" ? "Optional missing" : "Found", detail: version))
        }
        let dbPath = SettingsDatabase.fileURL.path
        let dbExists = FileManager.default.fileExists(atPath: dbPath)
        let perms = SettingsDatabase.filePermissions ?? "unknown"
        checks.append(Check(id: "settings-db", title: "Settings database", status: dbExists ? "OK" : "Missing", detail: "\(dbPath) · permissions \(perms)"))
        if !dbExists { warnings.append("The settings database does not exist yet; it is created on first save.") }
        let tokenAccounts = AITokenStore.accountsWithTokens().sorted()
        checks.append(Check(id: "tokens", title: "Stored API keys", status: "OK", detail: tokenAccounts.isEmpty ? "none saved" : "\(tokenAccounts.count) saved: \(tokenAccounts.joined(separator: ", "))"))
        let servers = MCPStore.load()
        let enabledServers = servers.filter { $0.enabled }
        checks.append(Check(id: "mcp", title: "MCP servers", status: enabledServers.isEmpty ? "OK" : "OK", detail: "\(enabledServers.count) enabled of \(servers.count) total"))
        let skills = SkillsStore().load()
        checks.append(Check(id: "skills", title: "Agent skills", status: "OK", detail: "\(skills.count) available, \(skills.filter { $0.enabled }.count) enabled"))
        let terminal = AgentTerminalSettings.isEnabled
        let trusted = AgentTerminalSettings.trustedFolders().count
        checks.append(Check(id: "terminal", title: "Agent Terminal", status: "OK", detail: "\(terminal ? "enabled" : "disabled") · \(trusted) trusted folder\(trusted == 1 ? "" : "s")"))
        let hooks = AgentHooksStore.load()
        let commands = AgentSlashCommandStore.load()
        let rules = AgentPermissionRules.load()
        checks.append(Check(id: "automation", title: "Automation", status: "OK", detail: "\(commands.count) commands · \(hooks.count) hooks · \(rules.count) permission rules · auto mode \(AgentPermissionRules.autoMode ? "on" : "off") · workspace rounds \(AgentWorkspaceToolSettings.maxRounds)"))
        let memory = AgentLessonStore.load()
        checks.append(Check(id: "memory", title: "Session memory", status: "OK", detail: "\(memory.count) stored memories · learning \(AgentLessonStore.isEnabled ? "on" : "off") · distillation \(AgentLessonStore.distillerEnabled ? "on" : "off")"))
        let frameworkLines = FrameworkPluginStore.doctorLines()
        checks.append(Check(id: "frameworks", title: "Framework plugins", status: "OK", detail: frameworkLines.joined(separator: " · ")))
        let wantsCapacitorToolchain = target == nil || target == .capacitor
        let wantsTauriToolchain = target == nil || target == .tauri
        let wantsGodotToolchain = target == nil || target == .godot
        if wantsGodotToolchain {
            let godotBinary = GodotToolchain.binaryPath()
            let godotVersion = godotBinary.flatMap { GodotToolchain.version(binary: $0) }
            let godotTemplates = GodotToolchain.iosExportTemplates(version: godotVersion)
            checks.append(Check(
                id: "framework-toolchain-godot",
                title: "Framework toolchain (Godot 4)",
                status: godotBinary != nil && godotTemplates != nil ? "OK" : "Missing",
                detail: "Godot \(godotVersion ?? "not found")\(godotBinary.map { " at \($0)" } ?? "") · iOS export templates \(godotTemplates.map { "at \($0.deletingLastPathComponent().path)" } ?? "missing — open Godot → Editor → Manage Export Templates → Download and Install")"
            ))
            if godotBinary == nil { warnings.append("Godot 4 was not found — install Godot 4.3+ (Standard edition) into /Applications/Godot.app or with brew install --cask godot.") }
            if godotTemplates == nil { warnings.append("Godot iOS export templates are missing — open Godot → Editor → Manage Export Templates → Download and Install.") }
        }
        if wantsCapacitorToolchain {
            let nodeVersion = FrameworkRequirements.nodeVersion()
            let npmVersion = FrameworkRequirements.npmVersion()
            let xcodeForCap = FrameworkRequirements.xcodeVersion()
            checks.append(Check(
                id: "framework-toolchain",
                title: "Framework toolchain (Capacitor 9)",
                status: (nodeVersion.flatMap { FrameworkRequirements.majorVersion($0) } ?? 0) >= 24 && npmVersion != nil && (xcodeForCap.flatMap { FrameworkRequirements.majorVersion($0) } ?? 0) >= 27 ? "OK" : "Missing",
                detail: "Node \(nodeVersion ?? "not found") (requires 24+) · npm \(npmVersion ?? "not found") · Xcode \(xcodeForCap ?? "not found") (requires 27+)"
            ))
        }
        if wantsTauriToolchain {
            let rustcVersion = TauriToolchain.rustcVersion()
            let cargoVersion = TauriToolchain.cargoVersion()
            let tauriCLIVersion = TauriToolchain.tauriCLIVersion()
            let missingTargets = TauriToolchain.missingTargets()
            checks.append(Check(
                id: "framework-toolchain-tauri",
                title: "Framework toolchain (Tauri v2)",
                status: rustcVersion != nil && cargoVersion != nil && tauriCLIVersion != nil && missingTargets.isEmpty ? "OK" : "Missing",
                detail: "Rust \(rustcVersion ?? "not found") · Cargo \(cargoVersion ?? "not found") · tauri-cli \(tauriCLIVersion ?? "not found") · iOS targets \(missingTargets.isEmpty ? TauriToolchain.requiredTargets.joined(separator: ", ") : "missing " + missingTargets.joined(separator: ", ")) · private toolchain: \(TauriToolchain.managedRoot().path)"
            ))
        }
        if let target {
            if let frameworkID = target.frameworkID, let plugin = FrameworkCatalog.plugin(id: frameworkID) {
                let enabled = FrameworkPluginStore.isEnabled(frameworkID)
                checks.append(Check(
                    id: "framework-enabled",
                    title: "Framework plugin",
                    status: enabled ? "OK" : "Off",
                    detail: enabled ? "\(plugin.name) is enabled in Settings → Frameworks" : "\(plugin.name) is not enabled in Settings → Frameworks"
                ))
                if !enabled {
                    warnings.append("\(plugin.name) is not enabled — turn it on in Settings → Frameworks before creating a \(plugin.name) project.")
                }
                let report = FrameworkRequirements.check(frameworkID: frameworkID)
                checks.append(Check(id: "framework-\(frameworkID)", title: "Framework: \(plugin.name)", status: report.ready ? "OK" : "Missing", detail: report.summaryText))
                if !report.ready { warnings.append("\(plugin.name) is missing requirements: \(report.summaryText)") }
            } else {
                checks.append(Check(id: "framework-enabled", title: "Framework plugin", status: "OK", detail: "SwiftUI app — no framework plugin or Node.js/Rust runtime required"))
            }
        } else {
            for plugin in FrameworkPluginStore.enabledPlugins() {
                let report = FrameworkRequirements.check(frameworkID: plugin.id)
                checks.append(Check(id: "framework-\(plugin.id)", title: "Framework: \(plugin.name)", status: report.ready ? "OK" : "Missing", detail: report.summaryText))
                if !report.ready { warnings.append("\(plugin.name) is enabled but missing requirements: \(report.summaryText)") }
            }
        }
        if warnings.isEmpty { warnings.append("No blocking environment issues detected.") }
        var text = ""
        text += "iOS Build Assistant — Doctor & Diagnostics\n"
        text += "Generated: \(ISO8601DateFormatter().string(from: now))\n"
        text += "Target: \(target?.title ?? "All app types")\n"
        text += "App: \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber))\n"
        text += "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        text += "Architecture: \(ProcessInfo.processInfo.machineHardwareName)\n\n"
        text += "CHECKS\n"
        for check in orderedChecks(checks, target: target) {
            text += "• [\(check.status)] \(check.title): \(check.detail)\n"
        }
        text += "\nWARNINGS / NOTES\n"
        for warning in warnings { text += "• \(warning)\n" }
        text += "\nPrivacy: this report lists saved token account names only — never token values, API keys or full prompts.\n"
        return Report(generatedAt: now, text: SecretRedactor.redactAppText(text), checks: checks, warnings: warnings)
    }

    /// Keeps the general environment checks in their usual order, but puts the
    /// checks for the chosen app type first so a focused run visibly changes
    /// the report the user sees at the top of the card.
    static func orderedChecks(_ checks: [Check], target: Target?) -> [Check] {
        guard target != nil else { return checks }
        let focused = checks.filter { $0.id == "doctor-target" || $0.id.hasPrefix("framework-") }
        let general = checks.filter { $0.id != "doctor-target" && !$0.id.hasPrefix("framework-") }
        return focused + general
    }

    static func exportData(_ report: Report = run()) -> Data {
        Data(report.text.utf8)
    }

    @discardableResult
    static func export(to url: URL, report: Report = run()) throws -> URL {
        try report.text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

private extension ProcessInfo {
    var machineHardwareName: String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        return mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 {
                result.append(Character(UnicodeScalar(UInt8(value))))
            }
        }
    }
}
