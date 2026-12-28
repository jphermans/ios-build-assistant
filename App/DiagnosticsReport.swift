import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Plain-text diagnostics bundle the user can save and attach to a bug report.
/// Contains versions, database health, feature counts and recent maintenance —
/// never tokens, API keys or prompt contents.
enum DiagnosticsReport {
    static func text() -> String {
        var lines: [String] = []
        lines.append("iOS Build Assistant — diagnostics")
        lines.append("Generated: " + ISO8601DateFormatter().string(from: Date()))
        lines.append("")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev"
        lines.append("App: \(version) (\(build))")
        lines.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        lines.append("Architecture: \(archLabel())")
        lines.append("")
        lines.append("Database")
        lines.append("  Path: \(SettingsDatabase.fileURL.path)")
        lines.append("  Size: \(ByteCountFormatter.string(fromByteCount: SettingsDatabase.totalFileBytes, countStyle: .file))")
        lines.append("  Schema version: \(SettingsDatabase.schemaVersion)")
        lines.append("  Integrity: \(SettingsDatabase.integrityCheck() ? "ok" : "FAILED")")
        lines.append("  Journal mode: \(SettingsDatabase.journalMode() ?? "unknown")")
        lines.append("  Permission: \(SettingsDatabase.filePermissions ?? "unknown")")
        lines.append("  Settings keys: \(SettingsDatabase.keys().count)")
        lines.append("  Saved tokens: \(SettingsDatabase.tokenCount)")
        lines.append("")
        lines.append("Features")
        lines.append("  AI provider: \(AISettingsStore.load().provider.rawValue)")
        let hooks = AgentHooksStore.load().count
        let slash = AgentSlashCommandStore.load().count
        let rules = AgentPermissionRules.load().count
        let automations = AgentAutomationStore.load().count
        lines.append("  Hooks: \(hooks) · Slash commands: \(slash) · Permission rules: \(rules) · Automations: \(automations)")
        lines.append("  AI edit snapshots: \(ProjectBackupBrowser.snapshots().count)")
        lines.append("  Automatic settings copies: \(SettingsDatabase.settingsCopies().count)")
        lines.append("  Trusted folders: \(AgentTerminalSettings.trustedFolders().count)")
        lines.append("  Usage records: \(AgentUsageStore.load().count)")
        lines.append("")
        lines.append("Diagnostics state")
        lines.append("  Last auto-verify: \(SettingsDatabase.string(forKey: "agent.lastAutoVerify.v1") ?? "none")")
        lines.append("  Last database maintenance: \(SettingsDatabase.string(forKey: "db.lastMaintenance.v1") ?? "never")")
        lines.append("  Last reset safety copy: \(SettingsDatabase.string(forKey: "db.lastResetBackup.v1") ?? "none")")
        lines.append("  Corrupt recovery: \(SettingsDatabase.string(forKey: "db.recoveredFromCorrupt.v1") ?? "none")")
        lines.append("  Last update check: \(SettingsDatabase.string(forKey: UpdateChecker.lastCheckKey) ?? "never")")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func archLabel() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    /// Writes the report plus a fresh database copy next to it in a folder the
    /// user picks, packaged as a simple .zip archive.
    static func exportZip(to destination: URL) -> URL? {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("iosba-diagnostics-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            let reportURL = temp.appendingPathComponent("diagnostics.txt")
            try text().write(to: reportURL, atomically: true, encoding: .utf8)
            let dbCopy = temp.appendingPathComponent("settings-copy.sqlite3")
            try? SettingsDatabase.snapshotDatabase(to: dbCopy)
            let zipURL = destination.deletingPathExtension().appendingPathExtension("zip")
            try? fm.removeItem(at: zipURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = ["-q", "-r", zipURL.path, "."]
            process.currentDirectoryURL = temp
            try process.run()
            process.waitUntilExit()
            try? fm.removeItem(at: temp)
            return fm.fileExists(atPath: zipURL.path) ? zipURL : nil
        } catch {
            try? fm.removeItem(at: temp)
            return nil
        }
    }
}
