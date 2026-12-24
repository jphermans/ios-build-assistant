import Foundation

struct BuildHistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let scheme: String
    let configuration: String
    let target: String
    let exportMethod: String
    let minimum: String
    let success: Bool
    let durationSeconds: Double
    let outputFolder: String
    let logExcerpt: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        scheme: String,
        configuration: String,
        target: String,
        exportMethod: String,
        minimum: String,
        success: Bool,
        durationSeconds: Double,
        outputFolder: String,
        logExcerpt: String
    ) {
        self.id = id
        self.date = date
        self.scheme = scheme
        self.configuration = configuration
        self.target = target
        self.exportMethod = exportMethod
        self.minimum = minimum
        self.success = success
        self.durationSeconds = durationSeconds
        self.outputFolder = outputFolder
        self.logExcerpt = logExcerpt
    }

    var durationLabel: String {
        if durationSeconds < 60 { return String(format: "%.1fs", durationSeconds) }
        let minutes = Int(durationSeconds) / 60
        let seconds = Int(durationSeconds) % 60
        return "\(minutes)m \(seconds)s"
    }

    var configurationLabel: String {
        var parts = [scheme.isEmpty ? "Scheme" : scheme, configuration]
        if !target.isEmpty { parts.append(target) }
        if !exportMethod.isEmpty && exportMethod != "Simulator" { parts.append(exportMethod) }
        return parts.joined(separator: " · ")
    }
}

/// Per-project build history in settings.sqlite3: newest first, capped, with
/// secret-redacted log excerpts and retention across projects.
enum BuildHistoryStore {
    static let keyPrefix = "build.history."
    static let maxEntries = 30
    static let maxLogExcerpt = 1500
    static let maxSavedProjects = 50
    static let retentionInterval: TimeInterval = 90 * 24 * 60 * 60
    private static let queue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.build-history", qos: .utility)

    private static func hash(for folder: URL) -> String {
        ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func key(for folder: URL) -> String {
        keyPrefix + hash(for: folder)
    }

    static func load(folder: URL) -> [BuildHistoryEntry] {
        queue.sync { decode(folder: folder) }
    }

    static func latest(folder: URL) -> BuildHistoryEntry? {
        load(folder: folder).first
    }

    @discardableResult
    static func add(_ entry: BuildHistoryEntry, folder: URL) -> [BuildHistoryEntry] {
        queue.sync {
            var entries = decode(folder: folder)
            var safe = entry
            safe = BuildHistoryEntry(
                id: entry.id,
                date: entry.date,
                scheme: SecretRedactor.redact(entry.scheme),
                configuration: SecretRedactor.redact(entry.configuration),
                target: SecretRedactor.redact(entry.target),
                exportMethod: SecretRedactor.redact(entry.exportMethod),
                minimum: SecretRedactor.redact(entry.minimum),
                success: entry.success,
                durationSeconds: entry.durationSeconds,
                outputFolder: entry.outputFolder,
                logExcerpt: String(SecretRedactor.redactAppText(entry.logExcerpt).suffix(maxLogExcerpt))
            )
            entries.insert(safe, at: 0)
            entries = Array(entries.prefix(maxEntries))
            guard let data = try? JSONEncoder().encode(entries), let json = String(data: data, encoding: .utf8) else {
                return entries
            }
            let key = key(for: folder)
            SettingsDatabase.set(json, forKey: key)
            enforceRetention(keeping: key)
            return entries
        }
    }

    private static func decode(folder: URL) -> [BuildHistoryEntry] {
        guard let raw = SettingsDatabase.string(forKey: key(for: folder)),
              let data = raw.data(using: .utf8),
              let entries = try? JSONDecoder().decode([BuildHistoryEntry].self, from: data) else {
            return []
        }
        return entries.map { entry in
            BuildHistoryEntry(
                id: entry.id,
                date: entry.date,
                scheme: SecretRedactor.redact(entry.scheme),
                configuration: SecretRedactor.redact(entry.configuration),
                target: SecretRedactor.redact(entry.target),
                exportMethod: SecretRedactor.redact(entry.exportMethod),
                minimum: SecretRedactor.redact(entry.minimum),
                success: entry.success,
                durationSeconds: entry.durationSeconds,
                outputFolder: entry.outputFolder,
                logExcerpt: SecretRedactor.redactAppText(entry.logExcerpt)
            )
        }
    }

    static func clear(folder: URL) {
        queue.sync { SettingsDatabase.remove(forKey: key(for: folder)) }
    }

    private static func enforceRetention(keeping key: String, now: Date = Date()) {
        let cutoff = now.timeIntervalSince1970 - retentionInterval
        var kept = 0
        for entry in SettingsDatabase.entries(withPrefix: keyPrefix) {
            if entry.key == key { kept += 1; continue }
            if entry.updatedAt < cutoff || kept >= maxSavedProjects {
                SettingsDatabase.remove(forKey: entry.key)
            } else {
                kept += 1
            }
        }
    }
}
