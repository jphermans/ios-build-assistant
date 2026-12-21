import Foundation

extension Notification.Name {
    static let projectDataCleaned = Notification.Name("io.jphsystems.IOSBuildAssistant.projectDataCleaned")
}

/// Clears project-related data so the user can start completely fresh while
/// keeping App Settings, AI Settings, tokens, saved provider/model choices,
/// developer identity and Skills/MCP configuration.
enum ProjectDataCleaner {
    static var applicationSupportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true)
    }

    /// Removes the New Project autosave, saved app-icon library and AI edit/fix
    /// backups. Never touches preferences/UserDefaults, AI settings/tokens,
    /// saved provider/model choices, developer identity or Skills/MCP settings in SQLite.
    static func cleanProjectData(log: (String) -> Void = { _ in }) {
        DraftAutosaveStore().clear()
        SavedIconStore().deleteAll()
        AppleCapabilitySelectionStore.clear()
        let fm = FileManager.default
        for folder in ["SavedIcons", "Backups"] {
            let url = applicationSupportRoot.appendingPathComponent(folder, isDirectory: true)
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
                log("Cleared Application Support/\(folder).")
            }
        }
        log("Cleared the New Project autosave and saved app icons from the settings database.")
        NotificationCenter.default.post(name: .projectDataCleaned, object: nil)
    }
}
