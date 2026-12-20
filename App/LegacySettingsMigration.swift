import Foundation

/// Imports and removes legacy setting files left by older versions so only
/// settings.sqlite3 (plus non-setting project data) remains in Application
/// Support. Safe to call on every launch: each step is a quick no-op once the
/// legacy files are gone.
enum LegacySettingsMigration {
    static func run() {
        _ = AITokenStore.accountsWithTokens()      // ai-tokens.json -> tokens table, remove file
        _ = SkillsStore().load()                    // Skills/*/SKILL.md -> skills table, remove folder
        _ = AgentMemoryStore().load()               // agent-memory.json -> settings table, remove file
        _ = DeveloperIdentityStore().loadLogoPNG()  // Developer/DeveloperLogo.png -> BLOB, remove file
        _ = ModelCatalogCache.entryCount()          // model-cache.json -> cache.modelCatalog.v1, remove file
        _ = SavedIconStore().load()                 // SavedIcons/* -> saved_icons BLOBs, remove folder
        _ = DraftAutosaveStore().load()             // Autosave.iosproject -> project.autosave.v1, remove file
        // Remove an empty legacy Developer/Skills/SavedIcons folder if it remains.
        let fm = FileManager.default
        let root = SettingsDatabase.fileURL.deletingLastPathComponent()
        for name in ["Developer", "Skills", "SavedIcons"] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            if let items = try? fm.contentsOfDirectory(atPath: folder.path), items.isEmpty {
                try? fm.removeItem(at: folder)
            }
        }
    }
}
