import Foundation

enum SimulatorEventKind: String, Codable, CaseIterable {
    case push
    case link

    var label: String {
        switch self {
        case .push: return "Push"
        case .link: return "Deep Link"
        }
    }
}

struct SimulatorEventPreset: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var kind: SimulatorEventKind
    var pushTitle: String
    var pushBody: String
    var badge: Int?
    var customJSON: String
    var url: String
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        kind: SimulatorEventKind,
        pushTitle: String = "",
        pushBody: String = "",
        badge: Int? = nil,
        customJSON: String = "",
        url: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.pushTitle = pushTitle
        self.pushBody = pushBody
        self.badge = badge
        self.customJSON = customJSON
        self.url = url
        self.createdAt = createdAt
    }

    var summary: String {
        switch kind {
        case .push:
            let title = pushTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = pushBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { return body }
            return body.isEmpty ? title : "\(title) — \(body)"
        case .link:
            return url
        }
    }
}

struct SimulatorEventHistoryEntry: Identifiable, Codable, Equatable {
    let id: UUID
    var timestamp: Date
    var kind: SimulatorEventKind
    var summary: String
    var success: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: SimulatorEventKind,
        summary: String,
        success: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.summary = summary
        self.success = success
    }
}

/// Per-project Simulator event presets and recent history stored in
/// settings.sqlite3. Keys use a stable project-folder hash so presets follow
/// the project and never embed raw paths or secrets.
enum SimulatorEventStore {
    static let presetsKeyPrefix = "sim.events.presets."
    static let historyKeyPrefix = "sim.events.history."
    static let maxPresets = 20
    static let maxHistory = 12
    static let maxSummaryCharacters = 240
    static let maxSavedProjects = 50
    static let retentionInterval: TimeInterval = 90 * 24 * 60 * 60

    private static let queue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.simulator-events", qos: .utility)

    private static func hash(for folder: URL) -> String {
        ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func presetsKey(for folder: URL) -> String {
        presetsKeyPrefix + hash(for: folder)
    }

    static func historyKey(for folder: URL) -> String {
        historyKeyPrefix + hash(for: folder)
    }

    static func loadPresets(folder: URL) -> [SimulatorEventPreset] {
        queue.sync {
            guard let raw = SettingsDatabase.string(forKey: presetsKey(for: folder)),
                  let data = raw.data(using: .utf8),
                  let presets = try? JSONDecoder().decode([SimulatorEventPreset].self, from: data) else {
                return []
            }
            return presets
                .map { preset in
                    var safe = preset
                    safe.name = SecretRedactor.redact(preset.name)
                    safe.pushTitle = SecretRedactor.redact(preset.pushTitle)
                    safe.pushBody = SecretRedactor.redact(preset.pushBody)
                    safe.customJSON = SecretRedactor.redact(preset.customJSON)
                    safe.url = SecretRedactor.redact(preset.url)
                    return safe
                }
        }
    }

    @discardableResult
    static func savePresets(_ presets: [SimulatorEventPreset], folder: URL) -> Bool {
        queue.sync {
            persistPresets(presets, folder: folder)
        }
    }

    private static func persistPresets(_ presets: [SimulatorEventPreset], folder: URL) -> Bool {
        let trimmed = Array(presets.prefix(maxPresets))
        guard let data = try? JSONEncoder().encode(trimmed),
              let json = String(data: data, encoding: .utf8) else { return false }
        let key = presetsKey(for: folder)
        let saved = SettingsDatabase.set(json, forKey: key)
        enforceRetention(keepingKeys: [key, historyKey(for: folder)])
        return saved
    }

    /// Adds or replaces a preset (matching id) and returns the saved list.
    @discardableResult
    static func addPreset(_ preset: SimulatorEventPreset, folder: URL) -> [SimulatorEventPreset] {
        queue.sync {
            var current = decodePresets(folder: folder)
            if let index = current.firstIndex(where: { $0.id == preset.id }) {
                current[index] = preset
            } else {
                current.insert(preset, at: 0)
            }
            current = Array(current.prefix(maxPresets))
            _ = persistPresets(current, folder: folder)
            return current
        }
    }

    @discardableResult
    static func deletePreset(id: UUID, folder: URL) -> [SimulatorEventPreset] {
        queue.sync {
            let current = decodePresets(folder: folder).filter { $0.id != id }
            _ = persistPresets(current, folder: folder)
            return current
        }
    }

    private static func decodePresets(folder: URL) -> [SimulatorEventPreset] {
        guard let raw = SettingsDatabase.string(forKey: presetsKey(for: folder)),
              let data = raw.data(using: .utf8),
              let presets = try? JSONDecoder().decode([SimulatorEventPreset].self, from: data) else {
            return []
        }
        return presets
    }

    static func loadHistory(folder: URL) -> [SimulatorEventHistoryEntry] {
        queue.sync {
            guard let raw = SettingsDatabase.string(forKey: historyKey(for: folder)),
                  let data = raw.data(using: .utf8),
                  let entries = try? JSONDecoder().decode([SimulatorEventHistoryEntry].self, from: data) else {
                return []
            }
            return entries.map { entry in
                var safe = entry
                safe.summary = SecretRedactor.redact(entry.summary)
                return safe
            }
        }
    }

    /// Records a recent Simulator event (newest first), capped at maxHistory.
    @discardableResult
    static func recordHistory(_ entry: SimulatorEventHistoryEntry, folder: URL) -> [SimulatorEventHistoryEntry] {
        queue.sync {
            var entries = decodeHistory(folder: folder)
            var safe = entry
            safe.summary = String(SecretRedactor.redact(entry.summary).prefix(maxSummaryCharacters))
            entries.insert(safe, at: 0)
            entries = Array(entries.prefix(maxHistory))
            guard let data = try? JSONEncoder().encode(entries),
                  let json = String(data: data, encoding: .utf8) else { return entries }
            let key = historyKey(for: folder)
            SettingsDatabase.set(json, forKey: key)
            enforceRetention(keepingKeys: [key, presetsKey(for: folder)])
            return entries
        }
    }

    private static func decodeHistory(folder: URL) -> [SimulatorEventHistoryEntry] {
        guard let raw = SettingsDatabase.string(forKey: historyKey(for: folder)),
              let data = raw.data(using: .utf8),
              let entries = try? JSONDecoder().decode([SimulatorEventHistoryEntry].self, from: data) else {
            return []
        }
        return entries
    }

    static func clearHistory(folder: URL) {
        queue.sync {
            SettingsDatabase.remove(forKey: historyKey(for: folder))
        }
    }

    static func clearAll(folder: URL) {
        queue.sync {
            SettingsDatabase.remove(forKey: presetsKey(for: folder))
            SettingsDatabase.remove(forKey: historyKey(for: folder))
        }
    }

    /// Bounds storage across projects: keep the newest 50 projects' records and
    /// prune records untouched for 90 days (protected keys always survive).
    private static func enforceRetention(keepingKeys: Set<String>, now: Date = Date()) {
        let cutoff = now.timeIntervalSince1970 - retentionInterval
        var kept = 0
        for entry in SettingsDatabase.entries(withPrefix: presetsKeyPrefix) + SettingsDatabase.entries(withPrefix: historyKeyPrefix) {
            if keepingKeys.contains(entry.key) {
                kept += 1
                continue
            }
            if entry.updatedAt < cutoff || kept >= maxSavedProjects * 2 {
                SettingsDatabase.remove(forKey: entry.key)
            } else {
                kept += 1
            }
        }
    }
}
