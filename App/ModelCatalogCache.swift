import Foundation

/// Persistent cache of each provider's live model list so AI Settings and the
/// router open instantly instead of waiting on `/models`. Entries are keyed by
/// provider + base URL, refreshed in the background when stale (12h) or when a
/// new FreeLLMAPI free catalog arrives, and written owner-only (0600).
enum ModelCatalogCache {
    static let maxAge: TimeInterval = 12 * 3600
    private static let lock = NSLock()

    struct Entry: Codable {
        var provider: String
        var baseURL: String
        var fetchedAt: Date
        var catalogVersion: String?
        var models: [ProviderModel]
    }

    /// Command-line unit tests use a throwaway temp cache so they never read or
    /// modify the app's real model cache. IOSBA_MODEL_CACHE_PATH overrides.
    static var fileURL: URL {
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

    private static var isIsolatedTestProcess: Bool {
        Bundle.main.bundleIdentifier == nil && ProcessInfo.processInfo.environment["IOSBA_MODEL_CACHE_PATH"] == nil
    }

    private static func normalizedBase(_ baseURL: String) -> String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private static func key(provider: AIProviderKind, baseURL: String) -> String {
        "\(provider.rawValue)|\(normalizedBase(baseURL))"
    }

    private static func loadAll() -> [String: Entry] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries
    }

    private static func saveAll(_ entries: [String: Entry]) {
        let fm = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !isIsolatedTestProcess {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Cache write failures are non-fatal: the next successful fetch retries.
        }
    }

    struct Lookup {
        var models: [ProviderModel]
        var fetchedAt: Date
        var isStale: Bool
        var catalogVersion: String?
    }

    static func save(provider: AIProviderKind, baseURL: String, models: [ProviderModel], fetchedAt: Date = Date(), now: Date = Date()) {
        guard !models.isEmpty else { return }
        lock.lock()
        var entries = loadAll()
        let entry = Entry(
            provider: provider.rawValue,
            baseURL: normalizedBase(baseURL),
            fetchedAt: fetchedAt,
            catalogVersion: FreeLLMCatalogStore.currentVersion,
            models: models
        )
        entries[key(provider: provider, baseURL: baseURL)] = entry
        // Drop very old unused entries to keep the cache small.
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
        let catalogChanged = entry.catalogVersion != FreeLLMCatalogStore.currentVersion && FreeLLMCatalogStore.currentVersion != nil
        return Lookup(
            models: entry.models,
            fetchedAt: entry.fetchedAt,
            isStale: age > maxAge || catalogChanged,
            catalogVersion: entry.catalogVersion
        )
    }

    static func invalidate(provider: AIProviderKind, baseURL: String) {
        lock.lock()
        var entries = loadAll()
        entries.removeValue(forKey: key(provider: provider, baseURL: baseURL))
        saveAll(entries)
        lock.unlock()
    }

    static func resetAll() {
        lock.lock()
        try? FileManager.default.removeItem(at: fileURL)
        lock.unlock()
        NotificationCenter.default.post(name: .modelCatalogCacheChanged, object: nil)
    }

    /// Updates cached entries after a catalog sync so cached free flags are
    /// reconciled: entries are marked stale on next read via catalogVersion.
    static func entryCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadAll().count
    }
}

extension Notification.Name {
    static let modelCatalogCacheChanged = Notification.Name("io.jphsystems.modelCatalogCacheChanged")
}
