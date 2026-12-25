import Foundation

struct ProjectLibraryMetadata: Codable, Equatable {
    var pinned: Bool = false
    var archived: Bool = false
    var tags: [String] = []
    var lastOpenedAt: Date? = nil
}

enum ProjectLibrarySort: String, CaseIterable, Identifiable {
    case lastOpened = "Last Opened"
    case updated = "Updated"
    case name = "Name"

    var id: String { rawValue }
}

/// Library metadata (pinning, archive, tags, last-opened time) stored in
/// settings.sqlite3, plus search/filter/sort/duplicate helpers for the project
/// picker and Start Here hub.
enum ProjectLibraryStore {
    static let storageKey = "project.library.v1"
    private static let queue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.project-library", qos: .utility)

    private static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func loadAll() -> [String: ProjectLibraryMetadata] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let map = try? JSONDecoder().decode([String: ProjectLibraryMetadata].self, from: data) else {
            return [:]
        }
        return map
    }

    private static func saveAll(_ map: [String: ProjectLibraryMetadata]) -> Bool {
        guard let data = try? JSONEncoder().encode(map) else { return false }
        return SettingsDatabase.set(data, forKey: storageKey)
    }

    static func metadata(for folderPath: String) -> ProjectLibraryMetadata {
        queue.sync { loadAll()[normalizedPath(folderPath)] ?? ProjectLibraryMetadata() }
    }

    static func metadata(for project: StoredProject) -> ProjectLibraryMetadata {
        metadata(for: project.folderPath)
    }

    static func update(folderPath: String, _ mutate: (inout ProjectLibraryMetadata) -> Void) {
        queue.sync {
            var map = loadAll()
            let key = normalizedPath(folderPath)
            var item = map[key] ?? ProjectLibraryMetadata()
            mutate(&item)
            map[key] = item
            _ = saveAll(map)
        }
    }

    static func setPinned(_ pinned: Bool, folderPath: String) {
        update(folderPath: folderPath) { $0.pinned = pinned }
    }

    static func setArchived(_ archived: Bool, folderPath: String) {
        update(folderPath: folderPath) { $0.archived = archived }
    }

    static func setTags(_ tags: [String], folderPath: String) {
        let cleaned = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        let unique = cleaned.filter { seen.insert($0.lowercased()).inserted }
        update(folderPath: folderPath) { $0.tags = unique }
    }

    static func markOpened(folderPath: String, at date: Date = Date()) {
        update(folderPath: folderPath) { $0.lastOpenedAt = date }
    }

    static func removeMetadata(folderPath: String) {
        queue.sync {
            var map = loadAll()
            map.removeValue(forKey: normalizedPath(folderPath))
            _ = saveAll(map)
        }
    }

    static func copyMetadata(from sourcePath: String, to destinationPath: String, tagsSuffix: String? = nil) {
        let source = metadata(for: sourcePath)
        update(folderPath: destinationPath) {
            $0.pinned = false
            $0.archived = false
            $0.tags = tagsSuffix.map { suffix in source.tags + [suffix] } ?? source.tags
            $0.lastOpenedAt = nil
        }
    }

    /// Filters (search, archived visibility, tags) and sorts (pinned first,
    /// then last opened/updated/name). Search matches name, bundle ID and tags.
    static func filtered(
        _ projects: [StoredProject],
        search: String,
        showArchived: Bool,
        tags: Set<String> = [],
        categories: Set<String> = [],
        sort: ProjectLibrarySort = .lastOpened
    ) -> [StoredProject] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let metadataMap = queue.sync { loadAll() }
        func meta(_ project: StoredProject) -> ProjectLibraryMetadata {
            metadataMap[normalizedPath(project.folderPath)] ?? ProjectLibraryMetadata()
        }
        let filtered = projects.filter { project in
            let item = meta(project)
            if item.archived && !showArchived { return false }
            if !tags.isEmpty {
                let projectTags = Set(item.tags.map { $0.lowercased() })
                if !tags.allSatisfy({ projectTags.contains($0.lowercased()) }) { return false }
            }
            if !categories.isEmpty {
                let projectCategories = Set(project.appCategories.map { $0.lowercased() })
                if !categories.contains(where: { projectCategories.contains($0.lowercased()) }) { return false }
            }
            if query.isEmpty { return true }
            let haystack = ([project.name, project.bundleID] + item.tags).joined(separator: " ").lowercased()
            return haystack.contains(query)
        }
        return filtered.sorted { lhs, rhs in
            let a = meta(lhs)
            let b = meta(rhs)
            if a.pinned != b.pinned { return a.pinned }
            switch sort {
            case .lastOpened:
                let ad = a.lastOpenedAt ?? lhs.updatedAt
                let bd = b.lastOpenedAt ?? rhs.updatedAt
                if ad != bd { return ad > bd }
            case .updated:
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            case .name:
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func allCategories(_ projects: [StoredProject]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for project in projects {
            for category in project.appCategories {
                if seen.insert(category.lowercased()).inserted { result.append(category) }
            }
        }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func allTags(_ projects: [StoredProject]) -> [String] {
        let metadataMap = queue.sync { loadAll() }
        var seen = Set<String>()
        var result: [String] = []
        for project in projects {
            for tag in (metadataMap[normalizedPath(project.folderPath)]?.tags ?? []) {
                if seen.insert(tag.lowercased()).inserted { result.append(tag) }
            }
        }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Duplicates a stored project from SQLite into a new working folder next
    /// to the original and imports the copy as a separate project row.
    @discardableResult
    static func duplicateProject(_ project: StoredProject, log: @escaping (String) -> Void = { _ in }) throws -> ProjectSyncResult {
        let fm = FileManager.default
        guard project.folderPath.isEmpty == false else {
            throw ProjectFileStoreError.duplicateFailed("This project has no working folder path to duplicate.")
        }
        let sourceFolder = project.folderURL
        let parent = sourceFolder.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let baseName = project.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? sourceFolder.lastPathComponent : project.name
        var candidate = parent.appendingPathComponent("\(baseName) Copy", isDirectory: true)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(baseName) Copy \(counter)", isDirectory: true)
            counter += 1
        }
        _ = try ProjectFileStore.materialize(projectID: project.id, into: candidate, log: log)
        let copied = try ProjectFileStore.saveProject(
            folder: candidate,
            name: "\(baseName) Copy\(counter == 2 ? "" : " \(counter - 1)")",
            bundleID: project.bundleID,
            version: project.version
        )
        copyMetadata(from: project.folderPath, to: copied.project.folderPath, tagsSuffix: "copy")
        ProjectAgentOverridesStore.copy(from: sourceFolder, to: candidate)
        return copied
    }
}
