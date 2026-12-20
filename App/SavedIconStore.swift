import Foundation

struct SavedIcon: Identifiable, Equatable, Codable {
    let id: String
    let appName: String
    let description: String
    let variation: Int
    let savedAt: Date
}

enum SavedIconStoreError: LocalizedError {
    case invalidPNG
    case invalidID(String)
    case notFound(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPNG:
            return "Saved app icons must be a usable 1024×1024 opaque PNG."
        case .invalidID(let id):
            return "Invalid saved icon id: \(id)."
        case .notFound(let id):
            return "The saved icon \(id) was not found in the settings database."
        case .writeFailed(let detail):
            return "Could not save the app icon for later use: \(detail)"
        }
    }
}

/// Reusable app icons accepted with Use icon, stored as PNG BLOBs in the
/// `saved_icons` table of the protected settings SQLite database
/// (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`).
/// Legacy `SavedIcons/<id>/AppIcon-1024.png` + metadata.json folders are
/// imported into SQLite and removed. Icons can be saved, updated (PNG and/or
/// metadata) and deleted without keeping any files in Application Support.
struct SavedIconStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let savedIconsFolderName = "SavedIcons"
    static let iconFileName = "AppIcon-1024.png"
    static let metadataFileName = "metadata.json"
    static let storageKey = "saved_icons"

    /// Legacy folder path (migration only; no new files are written there).
    let directory: URL

    init(directory: URL = SavedIconStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
    }

    static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_SAVED_ICONS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if Bundle.main.bundleIdentifier == nil || ProcessInfo.processInfo.environment["IOSBA_SETTINGS_DB_PATH"] != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-saved-icons-tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(savedIconsFolderName, isDirectory: true)
    }

    /// All valid saved icons from SQLite, newest first. Legacy folders are
    /// imported first and removed after every valid icon is stored.
    func load() -> [SavedIcon] {
        migrateLegacyIfNeeded()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var icons: [SavedIcon] = []
        for row in SettingsDatabase.allSavedIcons() {
            guard Self.isSafeID(row.id),
                  AppIconGenerator.isUsableIconPNG(row.png) else { continue }
            icons.append(SavedIcon(
                id: row.id,
                appName: row.appName,
                description: row.description,
                variation: max(0, row.variation),
                savedAt: Date(timeIntervalSince1970: row.savedAt)
            ))
        }
        return icons.sorted { $0.savedAt > $1.savedAt }
    }

    /// Validates the PNG, stores it as a BLOB in SQLite and returns the entry.
    @discardableResult
    func save(pngData: Data, appName: String, description: String, variation: Int) throws -> SavedIcon {
        guard AppIconGenerator.isUsableIconPNG(pngData) else { throw SavedIconStoreError.invalidPNG }
        _ = migrateLegacyIfNeeded()
        let id = UUID().uuidString.lowercased()
        let savedAt = Date()
        let icon = SavedIcon(
            id: id,
            appName: Self.tidy(appName, fallback: "Untitled app"),
            description: Self.tidy(description, fallback: "No icon description"),
            variation: max(0, variation),
            savedAt: savedAt
        )
        guard SettingsDatabase.insertSavedIcon(
            id: icon.id,
            appName: icon.appName,
            description: icon.description,
            variation: icon.variation,
            png: pngData,
            savedAt: savedAt.timeIntervalSince1970
        ) else {
            throw SavedIconStoreError.writeFailed("SQLite write failed")
        }
        return icon
    }

    /// Updates a saved icon row: optional replacement PNG and/or metadata.
    /// Returns the updated icon. Throws when the id does not exist or the new
    /// PNG is not a usable 1024×1024 opaque PNG.
    @discardableResult
    func update(id: String, pngData: Data? = nil, appName: String? = nil, description: String? = nil, variation: Int? = nil) throws -> SavedIcon {
        guard Self.isSafeID(id) else { throw SavedIconStoreError.invalidID(id) }
        guard let existing = SettingsDatabase.savedIcon(id: id) else { throw SavedIconStoreError.notFound(id) }
        let png = pngData ?? existing.png
        guard AppIconGenerator.isUsableIconPNG(png) else { throw SavedIconStoreError.invalidPNG }
        let updated = SavedIcon(
            id: id,
            appName: Self.tidy(appName ?? existing.appName, fallback: "Untitled app"),
            description: Self.tidy(description ?? existing.description, fallback: "No icon description"),
            variation: max(0, variation ?? existing.variation),
            savedAt: Date(timeIntervalSince1970: existing.savedAt)
        )
        guard SettingsDatabase.updateSavedIcon(id: id, appName: updated.appName, description: updated.description, variation: updated.variation, png: png) else {
            throw SavedIconStoreError.notFound(id)
        }
        return updated
    }

    func iconData(for id: String) -> Data? {
        guard Self.isSafeID(id) else { return nil }
        guard let row = SettingsDatabase.savedIcon(id: id), AppIconGenerator.isUsableIconPNG(row.png) else { return nil }
        return row.png
    }

    func delete(id: String) throws {
        guard Self.isSafeID(id) else { throw SavedIconStoreError.invalidID(id) }
        SettingsDatabase.deleteSavedIcon(id: id)
    }

    func deleteAll() {
        for row in SettingsDatabase.allSavedIcons() {
            SettingsDatabase.deleteSavedIcon(id: row.id)
        }
        try? FileManager.default.removeItem(at: directory)
    }

    static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { character in
            character.isLetter || character.isNumber || character == "-"
        }
    }

    /// Imports legacy SavedIcons/<id>/AppIcon-1024.png + metadata.json folders
    /// into SQLite. The folder is removed only after every valid icon is stored.
    @discardableResult
    func migrateLegacyIfNeeded() -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return 0 }
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return 0 }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var imported = 0
        var allImported = true
        for folder in entries {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let pngURL = folder.appendingPathComponent(Self.iconFileName)
            let metadataURL = folder.appendingPathComponent(Self.metadataFileName)
            guard let pngData = try? Data(contentsOf: pngURL),
                  AppIconGenerator.isUsableIconPNG(pngData),
                  let metadata = try? Data(contentsOf: metadataURL),
                  let icon = try? decoder.decode(SavedIcon.self, from: metadata),
                  Self.isSafeID(icon.id) else {
                allImported = false
                continue
            }
            if SettingsDatabase.savedIcon(id: icon.id) == nil {
                let ok = SettingsDatabase.insertSavedIcon(
                    id: icon.id,
                    appName: Self.tidy(icon.appName, fallback: "Untitled app"),
                    description: Self.tidy(icon.description, fallback: "No icon description"),
                    variation: max(0, icon.variation),
                    png: pngData,
                    savedAt: icon.savedAt.timeIntervalSince1970
                )
                if !ok {
                    allImported = false
                    continue
                }
                imported += 1
            } else if SettingsDatabase.savedIcon(id: icon.id)?.png != pngData {
                _ = SettingsDatabase.updateSavedIcon(id: icon.id, appName: icon.appName, description: icon.description, variation: icon.variation, png: pngData)
            }
        }
        if allImported {
            try? fm.removeItem(at: directory)
        }
        return imported
    }

    private static func tidy(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let usable = trimmed.isEmpty ? fallback : trimmed
        return usable.count > 400 ? String(usable.prefix(400)) : usable
    }
}
