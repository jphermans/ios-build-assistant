import Foundation

/// Persistent cache of each provider's live model list so AI Settings opens
/// instantly instead of waiting on `/models`. Entries are stored in the
/// settings SQLite database (`cache.modelCatalog.v1`), keyed by provider +
/// base URL; a legacy model-cache.json file is imported and removed once.
enum ModelCatalogCache {
    static let maxAge: TimeInterval = 12 * 3600
    static let storageKey = "cache.modelCatalog.v1"
    private static let lock = NSLock()

    struct Entry: Codable {
        var provider: String
        var baseURL: String
        var fetchedAt: Date
        var models: [ProviderModel]
    }

    /// Legacy file location (only read once for migration, then removed).
    static var legacyFileURL: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_MODEL_CACHE_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-model-cache-tests-\(ProcessInfo.processInfo.processIdentifier).json")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true).appendingPathComponent("model-cache.json")
    }

    private static func normalizedBase(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private static func key(provider: AIProviderKind, baseURL: String) -> String {
        "\(provider.rawValue)|\(normalizedBase(baseURL))"
    }

    private static func loadAll() -> [String: Entry] {
        if let data = SettingsDatabase.data(forKey: storageKey),
           let entries = try? JSONDecoder().decode([String: Entry].self, from: data) {
            removeLegacyFileIfPresent()
            return entries
        }
        let fileURL = legacyFileURL
        if let data = try? Data(contentsOf: fileURL),
           let entries = try? JSONDecoder().decode([String: Entry].self, from: data) {
            saveAll(entries)
            try? FileManager.default.removeItem(at: fileURL)
            return entries
        }
        return [:]
    }

    private static func saveAll(_ entries: [String: Entry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        SettingsDatabase.set(data, forKey: storageKey)
    }

    private static func removeLegacyFileIfPresent() {
        let fileURL = legacyFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        if let data = try? Data(contentsOf: fileURL),
           let legacy = try? JSONDecoder().decode([String: Entry].self, from: data),
           let currentData = SettingsDatabase.data(forKey: storageKey),
           let current = try? JSONDecoder().decode([String: Entry].self, from: currentData) {
            // Merge any legacy-only entries into the database before removing the file.
            var merged = current
            for (k, v) in legacy where merged[k] == nil { merged[k] = v }
            saveAll(merged)
        }
        try? FileManager.default.removeItem(at: fileURL)
    }

    struct Lookup {
        var models: [ProviderModel]
        var fetchedAt: Date
        var isStale: Bool
    }

    static func save(provider: AIProviderKind, baseURL: String, models: [ProviderModel], fetchedAt: Date = Date(), now: Date = Date()) {
        guard !models.isEmpty else { return }
        lock.lock()
        var entries = loadAll()
        let entry = Entry(
            provider: provider.rawValue,
            baseURL: normalizedBase(baseURL),
            fetchedAt: fetchedAt,
            models: models
        )
        entries[key(provider: provider, baseURL: baseURL)] = entry
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        entries = entries.filter { $0.value.fetchedAt >= cutoff || $0.key == key(provider: provider, baseURL: baseURL) }
        saveAll(entries)
        lock.unlock()
    }

    static func load(provider: AIProviderKind, baseURL: String, now: Date = Date()) -> Lookup? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = loadAll()[key(provider: provider, baseURL: baseURL)], !entry.models.isEmpty else { return nil }
        let age = max(0, now.timeIntervalSince(entry.fetchedAt))
        return Lookup(models: entry.models, fetchedAt: entry.fetchedAt, isStale: age > maxAge)
    }
    static func resetAll() {
        lock.lock()
        SettingsDatabase.remove(forKey: storageKey)
        try? FileManager.default.removeItem(at: legacyFileURL)
        lock.unlock()
        NotificationCenter.default.post(name: .modelCatalogCacheChanged, object: nil)
    }

    static func entryCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadAll().count
    }
}

extension Notification.Name {
    static let modelCatalogCacheChanged = Notification.Name("io.jphsystems.modelCatalogCacheChanged")
}
