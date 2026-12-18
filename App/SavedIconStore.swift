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
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPNG:
            return "Saved app icons must be a usable 1024×1024 opaque PNG."
        case .invalidID(let id):
            return "Invalid saved icon id: \(id)."
        case .writeFailed(let detail):
            return "Could not save the app icon for later use: \(detail)"
        }
    }
}

/// Reusable app icons accepted with Use icon, stored as
/// `~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/AppIcon-1024.png`
/// with a `metadata.json` describing the app name, icon description, variation
/// and save date. Choosing a saved icon reuses it without regenerating.
struct SavedIconStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let savedIconsFolderName = "SavedIcons"
    static let iconFileName = "AppIcon-1024.png"
    static let metadataFileName = "metadata.json"

    let directory: URL

    init(directory: URL = SavedIconStore.defaultDirectory) {
        self.directory = directory.standardizedFileURL
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(savedIconsFolderName, isDirectory: true)
    }

    /// All valid saved icons, newest first. Folders without readable metadata
    /// or a usable 1024×1024 opaque PNG are ignored.
    func load() -> [SavedIcon] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        var icons: [SavedIcon] = []
        for folder in entries {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            let pngURL = folder.appendingPathComponent(Self.iconFileName)
            let metadataURL = folder.appendingPathComponent(Self.metadataFileName)
            guard let pngData = try? Data(contentsOf: pngURL),
                  AppIconGenerator.isUsableIconPNG(pngData),
                  let metadata = try? Data(contentsOf: metadataURL),
                  let icon = try? decoder.decode(SavedIcon.self, from: metadata),
                  Self.isSafeID(icon.id) else { continue }
            icons.append(icon)
        }
        return icons.sorted { $0.savedAt > $1.savedAt }
    }

    /// Validates the PNG, writes it with its metadata and returns the saved icon.
    @discardableResult
    func save(pngData: Data, appName: String, description: String, variation: Int) throws -> SavedIcon {
        guard AppIconGenerator.isUsableIconPNG(pngData) else { throw SavedIconStoreError.invalidPNG }
        let fm = FileManager.default
        let id = UUID().uuidString.lowercased()
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try pngData.write(to: folder.appendingPathComponent(Self.iconFileName), options: .atomic)
            let icon = SavedIcon(
                id: id,
                appName: Self.tidy(appName, fallback: "Untitled app"),
                description: Self.tidy(description, fallback: "No icon description"),
                variation: max(0, variation),
                savedAt: Date()
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .millisecondsSince1970
            try encoder.encode(icon).write(to: folder.appendingPathComponent(Self.metadataFileName), options: .atomic)
            return icon
        } catch {
            try? fm.removeItem(at: folder)
            throw SavedIconStoreError.writeFailed(error.localizedDescription)
        }
    }

    func iconData(for id: String) -> Data? {
        guard Self.isSafeID(id) else { return nil }
        let url = directory.appendingPathComponent(id, isDirectory: true).appendingPathComponent(Self.iconFileName)
        guard let data = try? Data(contentsOf: url), AppIconGenerator.isUsableIconPNG(data) else { return nil }
        return data
    }

    func delete(id: String) throws {
        guard Self.isSafeID(id) else { throw SavedIconStoreError.invalidID(id) }
        let folder = directory.appendingPathComponent(id, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder)
        }
    }

    static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { character in
            character.isLetter || character.isNumber || character == "-"
        }
    }

    private static func tidy(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let usable = trimmed.isEmpty ? fallback : trimmed
        return usable.count > 400 ? String(usable.prefix(400)) : usable
    }
}
