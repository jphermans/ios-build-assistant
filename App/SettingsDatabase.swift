import Foundation
import SQLite3

private let settingsSQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Central SQLite3 database for every persisted setting:
/// - `settings` table: app preferences, appearance, AI settings, saved
///   provider/model profiles, agent memory notes/entries, developer identity,
///   MCP server configuration, skills seed marker and build behaviour;
/// - `tokens` table: provider API keys (the legacy ai-tokens.json file is
///   imported and removed once verified);
/// - `skills` table: Agent Skills (legacy Skills/<id>/SKILL.md files are
///   imported and removed once verified);
/// - `projects` / `project_files` tables: project library and every project
///   file stored as BLOBs (Swift sources, project.yml, assets, icons, Xcode
///   project files) with save/update/delete;
/// - `saved_icons` table: reusable app icons stored as PNG BLOBs;
/// - `external_agents` table: External Agent connection profiles (CLI/ACP
///   commands, HTTP endpoints, arguments/headers, model overrides); tokens
///   stay in the `tokens` table under `agent.<id>`;
/// - `kanban_tasks` table: per-project Kanban cards for the Advanced Kanban
///   board and Autonomous AI Queue (column, priority, sort order, backup
///   timestamp and last error).
///
/// The database file lives at
/// `~/Library/Application Support/iOS Build Assistant/settings.sqlite3`
/// (mode 0600, directory 0700). Command-line tests use a throwaway temp
/// database; `IOSBA_SETTINGS_DB_PATH` overrides the path.
enum SettingsDatabase {
    private static let lock = NSRecursiveLock()
    private static var handle: OpaquePointer?
    private static var openedPath: String?
    private static var didMigrate = false

    static var fileURL: URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_SETTINGS_DB_PATH"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        if Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("iosba-settings-tests-\(ProcessInfo.processInfo.processIdentifier).sqlite3")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true)
            .appendingPathComponent("settings.sqlite3")
    }

    private static var isIsolatedTestProcess: Bool {
        Bundle.main.bundleIdentifier == nil && ProcessInfo.processInfo.environment["IOSBA_SETTINGS_DB_PATH"] == nil
    }

    private static var shouldMigrateLegacyDefaults: Bool {
        if ProcessInfo.processInfo.environment["IOSBA_DISABLE_LEGACY_MIGRATION"] == "1" { return false }
        if ProcessInfo.processInfo.environment["IOSBA_MIGRATE_DEFAULTS"] == "1" { return true }
        return Bundle.main.bundleIdentifier != nil
    }

    static var filePermissions: String? {
        lock.lock(); defer { lock.unlock() }
        _ = openIfNeeded()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let permissions = attributes[.posixPermissions] as? NSNumber else { return nil }
        return String(format: "%04o", permissions.intValue)
    }

    static var exists: Bool {
        lock.lock(); defer { lock.unlock() }
        _ = openIfNeeded()
        return FileManager.default.fileExists(atPath: fileURL.path)
    }

    // MARK: - Connection

    private static func openIfNeeded(allowRecovery: Bool = true) -> OpaquePointer? {
        let path = fileURL.path
        if let handle, openedPath == path { return handle }
        if let handle { sqlite3_close(handle); self.handle = nil }
        openedPath = nil
        didMigrate = false
        let existedBeforeOpen = FileManager.default.fileExists(atPath: path)
            && ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0) > 0
        let fm = FileManager.default
        let directory = fileURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !isIsolatedTestProcess {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
        } catch {
            return nil
        }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        if existedBeforeOpen && allowRecovery {
            // Refuse to keep writing into a damaged database: move it aside
            // (settings.sqlite3.corrupt-<timestamp>) and start a clean one so
            // the app still launches; the user can restore a settings copy.
            let quick = pragmaText(db, "PRAGMA quick_check;") ?? ""
            if quick.lowercased() != "ok" {
                sqlite3_close(db)
                self.handle = nil
                let stamp = Int(Date().timeIntervalSince1970)
                let quarantined = path + ".corrupt-\(stamp)"
                try? fm.moveItem(atPath: path, toPath: quarantined)
                for suffix in ["-wal", "-shm", "-journal"] {
                    try? fm.moveItem(atPath: path + suffix, toPath: quarantined + suffix)
                    try? fm.removeItem(atPath: path + suffix)
                }
                if let fresh = openIfNeeded(allowRecovery: false) {
                    _ = writeData(fresh, key: "db.recoveredFromCorrupt.v1", data: Data(quarantined.utf8))
                    return fresh
                }
                return nil
            }
        }
        // WAL lets the UI, the agent transcript writer and the build history
        // read and write concurrently without blocking each other.
        exec(db, "PRAGMA journal_mode=WAL;")
        exec(db, "PRAGMA synchronous=NORMAL;")
        exec(db, "CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS tokens (account TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS skills (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', instructions TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, built_in INTEGER NOT NULL DEFAULT 0, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS projects (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, bundle_id TEXT NOT NULL DEFAULT '', version TEXT NOT NULL DEFAULT '', folder_path TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL, updated_at REAL NOT NULL);")
        ensureProjectColumn(db, name: "app_categories", definition: "TEXT NOT NULL DEFAULT ''")
        ensureProjectColumn(db, name: "framework_plugin_id", definition: "TEXT NOT NULL DEFAULT ''")
        ensureProjectColumn(db, name: "device_plugins", definition: "TEXT NOT NULL DEFAULT ''")
        ensureProjectColumn(db, name: "iphone_duo", definition: "INTEGER NOT NULL DEFAULT 0")
        exec(db, "CREATE TABLE IF NOT EXISTS project_files (project_id TEXT NOT NULL, path TEXT NOT NULL, data BLOB NOT NULL, is_binary INTEGER NOT NULL DEFAULT 0, byte_count INTEGER NOT NULL DEFAULT 0, sha256 TEXT NOT NULL DEFAULT '', updated_at REAL NOT NULL, PRIMARY KEY (project_id, path));")
        exec(db, "CREATE TABLE IF NOT EXISTS saved_icons (id TEXT PRIMARY KEY NOT NULL, app_name TEXT NOT NULL DEFAULT '', description TEXT NOT NULL DEFAULT '', variation INTEGER NOT NULL DEFAULT 0, png BLOB NOT NULL, saved_at REAL NOT NULL, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS project_usage (project TEXT PRIMARY KEY NOT NULL, requests INTEGER NOT NULL DEFAULT 0, input_tokens INTEGER NOT NULL DEFAULT 0, output_tokens INTEGER NOT NULL DEFAULT 0, cost_usd REAL NOT NULL DEFAULT 0, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS external_agents (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, transport TEXT NOT NULL, executable_or_url TEXT NOT NULL, arguments_json TEXT NOT NULL, model_override TEXT, working_dir_mode TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, built_in INTEGER NOT NULL DEFAULT 0, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS kanban_tasks (id TEXT PRIMARY KEY NOT NULL, project_id TEXT NOT NULL, title TEXT NOT NULL, prompt TEXT NOT NULL DEFAULT '', column_name TEXT NOT NULL DEFAULT 'backlog', priority TEXT NOT NULL DEFAULT 'normal', sort_order INTEGER NOT NULL DEFAULT 0, backup_timestamp TEXT, last_error TEXT, branch TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL);")
        exec(db, "ALTER TABLE kanban_tasks ADD COLUMN branch TEXT;")
        exec(db, "ALTER TABLE kanban_tasks ADD COLUMN model_override TEXT;")
        exec(db, "ALTER TABLE kanban_tasks ADD COLUMN last_summary TEXT;")
        exec(db, "ALTER TABLE kanban_tasks ADD COLUMN changed_files TEXT;")
        exec(db, "CREATE INDEX IF NOT EXISTS idx_kanban_tasks_project ON kanban_tasks(project_id, column_name, sort_order);")
        exec(db, "CREATE VIRTUAL TABLE IF NOT EXISTS agent_history_fts USING fts5(kind, source_id UNINDEXED, title, body, updated UNINDEXED, tokenize='porter unicode61');")
        exec(db, "CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY NOT NULL, applied_at REAL NOT NULL);")
        exec(db, "INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (\(currentSchemaVersion), strftime('%s','now'));")
        exec(db, "PRAGMA user_version = \(currentSchemaVersion);")
        if !isIsolatedTestProcess {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        } else {
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        }
        handle = db
        openedPath = path
        if !didMigrate {
            didMigrate = true
            migrateLegacyDefaultsIfNeeded(db)
        }
        return db
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    /// Runs a write statement, retrying briefly while another connection holds
    /// the write lock (SQLITE_BUSY / SQLITE_LOCKED) instead of silently
    /// dropping the write.
    @discardableResult
    private static func stepWrite(_ statement: OpaquePointer) -> Bool {
        stepWriteResult(statement) == SQLITE_DONE
    }

    /// Same retry loop as `stepWrite`, returning the final SQLite result code.
    private static func stepWriteResult(_ statement: OpaquePointer) -> Int32 {
        var attempts = 0
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE || result == SQLITE_ROW { return result }
            if result == SQLITE_BUSY || result == SQLITE_LOCKED, attempts < 20 {
                attempts += 1
                usleep(50_000)
                continue
            }
            return result
        }
    }

    /// `sqlite3_exec` with the same busy retry, used for BEGIN IMMEDIATE.
    @discardableResult
    private static func execRetrying(_ db: OpaquePointer, _ sql: String) -> Bool {
        var attempts = 0
        while true {
            let result = sqlite3_exec(db, sql, nil, nil, nil)
            if result == SQLITE_OK { return true }
            if (result == SQLITE_BUSY || result == SQLITE_LOCKED), attempts < 20 {
                attempts += 1
                usleep(50_000)
                continue
            }
            return false
        }
    }

    private static func ensureProjectColumn(_ db: OpaquePointer, name: String, definition: String) {
        var exists = false
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(projects);", -1, &statement, nil) == SQLITE_OK, let statement {
            defer { sqlite3_finalize(statement) }
            while sqlite3_step(statement) == SQLITE_ROW {
                if let cString = sqlite3_column_text(statement, 1), String(cString: cString) == name {
                    exists = true
                    break
                }
            }
        }
        if !exists {
            exec(db, "ALTER TABLE projects ADD COLUMN \(name) \(definition);")
        }
    }

    private static func encodeAppCategories(_ categories: [String]) -> String {
        let normalized = AppCategory.normalized(categories)
        let data = (try? JSONEncoder().encode(normalized)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private static func decodeAppCategories(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return AppCategory.normalized(decoded)
    }

    private static func encodeDevicePlugins(_ ids: [String]) -> String {
        let sorted = Array(Set(ids)).sorted()
        let data = (try? JSONEncoder().encode(sorted)) ?? Data("[]".utf8)
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private static func decodeDevicePlugins(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(Set(decoded)).sorted()
    }

    // MARK: - Settings API

    static func data(forKey key: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        return readData(db, key: key)
    }

    static func string(forKey key: String) -> String? {
        guard let data = data(forKey: key) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func bool(forKey key: String, default defaultValue: Bool = false) -> Bool {
        guard let raw = string(forKey: key) else { return defaultValue }
        return raw == "1" || raw.lowercased() == "true"
    }

    static func contains(key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        return settingExists(db, key: key)
    }

    @discardableResult
    static func set(_ data: Data, forKey key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        return writeData(db, key: key, data: data)
    }

    @discardableResult
    static func set(_ value: String, forKey key: String) -> Bool {
        set(Data(value.utf8), forKey: key)
    }

    @discardableResult
    static func set(_ value: Bool, forKey key: String) -> Bool {
        set(value ? "1" : "0", forKey: key)
    }

    static func remove(forKey key: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return }
        let sql = "DELETE FROM settings WHERE key = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, settingsSQLiteTransient)
        if !stepWrite(statement) {
            AppLog.store.error("Settings key-value write did not complete for key \(key, privacy: .public)")
        }
    }

    static func keys() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        var keys: [String] = []
        let sql = "SELECT key FROM settings ORDER BY key;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if let cString = sqlite3_column_text(statement, 0) {
                keys.append(String(cString: cString))
            }
        }
        return keys
    }

    /// Settings rows whose key starts with `prefix`, ordered newest first.
    /// Used for bounded-retention housekeeping such as saved Agent Terminal
    /// transcripts without exposing raw SQL to feature code.
    static func entries(withPrefix prefix: String) -> [(key: String, updatedAt: TimeInterval)] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        var entries: [(key: String, updatedAt: TimeInterval)] = []
        let sql = "SELECT key, updated_at FROM settings WHERE key LIKE ? ESCAPE '\\' ORDER BY updated_at DESC, key ASC;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        let escaped = prefix
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_") + "%"
        sqlite3_bind_text(statement, 1, escaped, -1, settingsSQLiteTransient)
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let cString = sqlite3_column_text(statement, 0) else { continue }
            entries.append((String(cString: cString), sqlite3_column_double(statement, 1)))
        }
        return entries
    }

    // MARK: - Tokens API (SQLite tokens table)

    /// All stored token values, used only for in-memory secret redaction.
    /// Never log, print or return these values to build/AI output.
    static func tokenValues() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        var values: [String] = []
        let sql = "SELECT value FROM tokens;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if let value = sqlite3_column_text(statement, 0) {
                let text = String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.count >= 4 { values.append(text) }
            }
        }
        return values
    }

    static func token(account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT value FROM tokens WHERE account = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, account, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW, let cString = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: cString)
    }

    static func allTokens() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [:] }
        var tokens: [String: String] = [:]
        let sql = "SELECT account, value FROM tokens;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [:] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if let account = sqlite3_column_text(statement, 0), let value = sqlite3_column_text(statement, 1) {
                tokens[String(cString: account)] = String(cString: value)
            }
        }
        return tokens
    }

    @discardableResult
    static func saveToken(_ token: String, account: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            deleteTokenLocked(db, account: account)
            return true
        }
        let sql = "INSERT INTO tokens (account, value, updated_at) VALUES (?, ?, strftime('%s','now')) ON CONFLICT(account) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, account, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, value, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func deleteToken(account: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return }
        deleteTokenLocked(db, account: account)
    }

    private static func deleteTokenLocked(_ db: OpaquePointer, account: String) {
        let sql = "DELETE FROM tokens WHERE account = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, account, -1, settingsSQLiteTransient)
        if !stepWrite(statement) {
            AppLog.store.error("Token write did not complete for account \(account, privacy: .public)")
        }
    }

    /// Replaces the whole tokens table inside one transaction (used when
    /// AITokenStore saves its protected JSON mirror).
    @discardableResult
    static func replaceTokens(_ tokens: [String: String]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        guard execRetrying(db, "BEGIN IMMEDIATE;") else {
            AppLog.store.error("Could not begin the SQLite write transaction after retries")
            return false
        }
        guard sqlite3_exec(db, "DELETE FROM tokens;", nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return false
        }
        let sql = "INSERT INTO tokens (account, value, updated_at) VALUES (?, ?, strftime('%s','now'));"
        var ok = true
        for (account, value) in tokens where !account.isEmpty && !value.isEmpty {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                ok = false; break
            }
            sqlite3_bind_text(statement, 1, account, -1, settingsSQLiteTransient)
            sqlite3_bind_text(statement, 2, value, -1, settingsSQLiteTransient)
            let step = stepWriteResult(statement)
            sqlite3_finalize(statement)
            if step != SQLITE_DONE { ok = false; break }
        }
        if ok {
            sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        } else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
        }
        return ok
    }

    // MARK: - Skills API (Agent Skills registry)

    struct SkillRow: Equatable {
        var id: String
        var name: String
        var description: String
        var instructions: String
        var enabled: Bool
        var builtIn: Bool
    }

    static func allSkills() -> [SkillRow] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        var rows: [SkillRow] = []
        let sql = "SELECT id, name, description, instructions, enabled, built_in FROM skills ORDER BY id COLLATE NOCASE;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ index: Int32) -> String {
                guard let cString = sqlite3_column_text(statement, index) else { return "" }
                return String(cString: cString)
            }
            rows.append(SkillRow(
                id: text(0),
                name: text(1),
                description: text(2),
                instructions: text(3),
                enabled: sqlite3_column_int(statement, 4) != 0,
                builtIn: sqlite3_column_int(statement, 5) != 0
            ))
        }
        return rows
    }

    static func skillExists(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "SELECT 1 FROM skills WHERE id = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    @discardableResult
    static func saveSkill(id: String, name: String, description: String, instructions: String, enabled: Bool, builtIn: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO skills (id, name, description, instructions, enabled, built_in, updated_at) VALUES (?, ?, ?, ?, ?, ?, strftime('%s','now')) ON CONFLICT(id) DO UPDATE SET name = excluded.name, description = excluded.description, instructions = excluded.instructions, enabled = excluded.enabled, built_in = excluded.built_in, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, name, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 3, description, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 4, instructions, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 5, enabled ? 1 : 0)
        sqlite3_bind_int(statement, 6, builtIn ? 1 : 0)
        return stepWrite(statement)
    }

    static func deleteSkill(id: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return }
        let sql = "DELETE FROM skills WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        if !stepWrite(statement) {
            AppLog.store.error("External-agent row write did not complete for id \(id, privacy: .public)")
        }
    }

    static var skillCount: Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM skills;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    // MARK: - Per-project token totals (project_usage table)

    struct ProjectUsageRecord: Equatable {
        var project: String
        var requests: Int
        var inputTokens: Int
        var outputTokens: Int
        var costUSD: Double
        var updatedAt: Double
        var totalTokens: Int { inputTokens + outputTokens }
    }

    /// Adds one AI request's token totals to the persistent per-project total
    /// stored in SQLite (`project_usage`). Survives restarts and usage-history
    /// resets unless Reset Usage History is pressed.
    @discardableResult
    static func addProjectUsage(project: String, inputTokens: Int, outputTokens: Int, costUSD: Double) -> Bool {
        let name = project.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO project_usage (project, requests, input_tokens, output_tokens, cost_usd, updated_at) VALUES (?, 1, ?, ?, ?, strftime('%s','now')) ON CONFLICT(project) DO UPDATE SET requests = requests + 1, input_tokens = input_tokens + excluded.input_tokens, output_tokens = output_tokens + excluded.output_tokens, cost_usd = cost_usd + excluded.cost_usd, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, name, -1, settingsSQLiteTransient)
        sqlite3_bind_int64(statement, 2, Int64(max(0, inputTokens)))
        sqlite3_bind_int64(statement, 3, Int64(max(0, outputTokens)))
        sqlite3_bind_double(statement, 4, max(0, costUSD))
        return stepWrite(statement)
    }

    static func projectUsage(project: String) -> ProjectUsageRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT project, requests, input_tokens, output_tokens, cost_usd, updated_at FROM project_usage WHERE project = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, project, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return ProjectUsageRecord(
            project: columnText(statement, 0),
            requests: Int(sqlite3_column_int64(statement, 1)),
            inputTokens: Int(sqlite3_column_int64(statement, 2)),
            outputTokens: Int(sqlite3_column_int64(statement, 3)),
            costUSD: sqlite3_column_double(statement, 4),
            updatedAt: sqlite3_column_double(statement, 5)
        )
    }

    static func allProjectUsage() -> [ProjectUsageRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT project, requests, input_tokens, output_tokens, cost_usd, updated_at FROM project_usage ORDER BY (input_tokens + output_tokens) DESC, project COLLATE NOCASE;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [ProjectUsageRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(ProjectUsageRecord(
                project: columnText(statement, 0),
                requests: Int(sqlite3_column_int64(statement, 1)),
                inputTokens: Int(sqlite3_column_int64(statement, 2)),
                outputTokens: Int(sqlite3_column_int64(statement, 3)),
                costUSD: sqlite3_column_double(statement, 4),
                updatedAt: sqlite3_column_double(statement, 5)
            ))
        }
        return rows
    }

    @discardableResult
    static func resetProjectUsage() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        exec(db, "DELETE FROM project_usage;")
        return true
    }

    // MARK: - Projects + project files API (BLOB storage for save/update/delete)

    struct ProjectRecord: Equatable {
        var id: String
        var name: String
        var bundleID: String
        var version: String
        var folderPath: String
        var createdAt: Double
        var updatedAt: Double
        var appCategories: [String]
        var frameworkPluginID: String = ""
        var selectedDevicePluginIDs: [String] = []
        var iphoneDuo: Bool = false
    }

    struct ProjectFileRecord: Equatable {
        var projectID: String
        var path: String
        var data: Data
        var isBinary: Bool
        var byteCount: Int
        var sha256: String
        var updatedAt: Double
    }

    private static func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: cString)
    }

    static func allProjects() -> [ProjectRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT id, name, bundle_id, version, folder_path, created_at, updated_at, app_categories, framework_plugin_id, device_plugins, iphone_duo FROM projects ORDER BY updated_at DESC, name COLLATE NOCASE;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [ProjectRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(ProjectRecord(
                id: columnText(statement, 0),
                name: columnText(statement, 1),
                bundleID: columnText(statement, 2),
                version: columnText(statement, 3),
                folderPath: columnText(statement, 4),
                createdAt: sqlite3_column_double(statement, 5),
                updatedAt: sqlite3_column_double(statement, 6),
                appCategories: decodeAppCategories(columnText(statement, 7)),
                frameworkPluginID: columnText(statement, 8),
                selectedDevicePluginIDs: decodeDevicePlugins(columnText(statement, 9)),
                iphoneDuo: sqlite3_column_int(statement, 10) != 0
            ))
        }
        return rows
    }

    static func project(id: String) -> ProjectRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT id, name, bundle_id, version, folder_path, created_at, updated_at, app_categories, framework_plugin_id, device_plugins, iphone_duo FROM projects WHERE id = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return ProjectRecord(
            id: columnText(statement, 0), name: columnText(statement, 1), bundleID: columnText(statement, 2),
            version: columnText(statement, 3), folderPath: columnText(statement, 4),
            createdAt: sqlite3_column_double(statement, 5), updatedAt: sqlite3_column_double(statement, 6),
            appCategories: decodeAppCategories(columnText(statement, 7)),
            frameworkPluginID: columnText(statement, 8),
            selectedDevicePluginIDs: decodeDevicePlugins(columnText(statement, 9)),
            iphoneDuo: sqlite3_column_int(statement, 10) != 0
        )
    }

    static func project(folderPath: String) -> ProjectRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT id, name, bundle_id, version, folder_path, created_at, updated_at, app_categories, framework_plugin_id, device_plugins, iphone_duo FROM projects WHERE folder_path = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, folderPath, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return ProjectRecord(
            id: columnText(statement, 0), name: columnText(statement, 1), bundleID: columnText(statement, 2),
            version: columnText(statement, 3), folderPath: columnText(statement, 4),
            createdAt: sqlite3_column_double(statement, 5), updatedAt: sqlite3_column_double(statement, 6),
            appCategories: decodeAppCategories(columnText(statement, 7)),
            frameworkPluginID: columnText(statement, 8),
            selectedDevicePluginIDs: decodeDevicePlugins(columnText(statement, 9)),
            iphoneDuo: sqlite3_column_int(statement, 10) != 0
        )
    }

    @discardableResult
    static func upsertProject(id: String, name: String, bundleID: String, version: String, folderPath: String, appCategories: [String]? = nil, frameworkPluginID: String? = nil, selectedDevicePluginIDs: [String]? = nil, iphoneDuo: Bool? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        var columns = ["id", "name", "bundle_id", "version", "folder_path", "created_at", "updated_at"]
        var placeholders = ["?", "?", "?", "?", "?", "strftime('%s','now')", "strftime('%s','now')"]
        var setParts = ["name = excluded.name", "bundle_id = excluded.bundle_id", "version = excluded.version", "folder_path = excluded.folder_path", "updated_at = excluded.updated_at"]
        if appCategories != nil {
            columns.append("app_categories"); placeholders.append("?"); setParts.append("app_categories = excluded.app_categories")
        }
        if frameworkPluginID != nil {
            columns.append("framework_plugin_id"); placeholders.append("?"); setParts.append("framework_plugin_id = excluded.framework_plugin_id")
        }
        if selectedDevicePluginIDs != nil {
            columns.append("device_plugins"); placeholders.append("?"); setParts.append("device_plugins = excluded.device_plugins")
        }
        if iphoneDuo != nil {
            columns.append("iphone_duo"); placeholders.append("?"); setParts.append("iphone_duo = excluded.iphone_duo")
        }
        let sql = "INSERT INTO projects (\(columns.joined(separator: ", "))) VALUES (\(placeholders.joined(separator: ", "))) ON CONFLICT(id) DO UPDATE SET \(setParts.joined(separator: ", "));"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        var bindIndex: Int32 = 1
        func bind(_ value: String) {
            sqlite3_bind_text(statement, bindIndex, value, -1, settingsSQLiteTransient)
            bindIndex += 1
        }
        bind(id); bind(name); bind(bundleID); bind(version); bind(folderPath)
        if let appCategories { bind(encodeAppCategories(appCategories)) }
        if let frameworkPluginID { bind(frameworkPluginID) }
        if let selectedDevicePluginIDs { bind(encodeDevicePlugins(selectedDevicePluginIDs)) }
        if let iphoneDuo { sqlite3_bind_int(statement, bindIndex, iphoneDuo ? 1 : 0); bindIndex += 1 }
        return stepWrite(statement)
    }

    /// Persists the framework plugin and selected native device plugins for a project.
    @discardableResult
    static func updateProjectFramework(projectID: String, frameworkPluginID: String?, devicePluginIDs: [String], iphoneDuo: Bool? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "UPDATE projects SET framework_plugin_id = ?, device_plugins = ?, iphone_duo = COALESCE(?, iphone_duo), updated_at = strftime('%s','now') WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, frameworkPluginID ?? "", -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, encodeDevicePlugins(devicePluginIDs), -1, settingsSQLiteTransient)
        if let iphoneDuo { sqlite3_bind_int(statement, 3, iphoneDuo ? 1 : 0) } else { sqlite3_bind_null(statement, 3) }
        sqlite3_bind_text(statement, 4, projectID, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    /// Persists the selected App Store categories for a stored project. An
    /// empty array explicitly saves "no categories selected".
    @discardableResult
    static func updateProjectCategories(projectID: String, categories: [String]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "UPDATE projects SET app_categories = ?, updated_at = strftime('%s','now') WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, encodeAppCategories(categories), -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, projectID, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func projectCategories(projectID: String) -> [String] {
        project(id: projectID)?.appCategories ?? []
    }

    @discardableResult
    static func deleteProject(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        execRetrying(db, "BEGIN IMMEDIATE;")
        let ok1 = { () -> Bool in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM project_files WHERE project_id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
            return stepWrite(statement)
        }()
        _ = { () -> Bool in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM kanban_tasks WHERE project_id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
            return stepWrite(statement)
        }()
        let ok2 = { () -> Bool in
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM projects WHERE id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
            return stepWrite(statement)
        }()
        if ok1 && ok2 { exec(db, "COMMIT;"); return true }
        exec(db, "ROLLBACK;")
        return false
    }

    static func projectFiles(projectID: String) -> [ProjectFileRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT project_id, path, data, is_binary, byte_count, sha256, updated_at FROM project_files WHERE project_id = ? ORDER BY path COLLATE NOCASE;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        var rows: [ProjectFileRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let count = Int(sqlite3_column_bytes(statement, 2))
            var data = Data()
            if let blob = sqlite3_column_blob(statement, 2), count > 0 {
                data = Data(bytes: blob, count: count)
            }
            rows.append(ProjectFileRecord(
                projectID: columnText(statement, 0), path: columnText(statement, 1), data: data,
                isBinary: sqlite3_column_int(statement, 3) != 0, byteCount: Int(sqlite3_column_int(statement, 4)),
                sha256: columnText(statement, 5), updatedAt: sqlite3_column_double(statement, 6)
            ))
        }
        return rows
    }

    static func projectFile(projectID: String, path: String) -> ProjectFileRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT project_id, path, data, is_binary, byte_count, sha256, updated_at FROM project_files WHERE project_id = ? AND path = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, path, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let count = Int(sqlite3_column_bytes(statement, 2))
        var data = Data()
        if let blob = sqlite3_column_blob(statement, 2), count > 0 { data = Data(bytes: blob, count: count) }
        return ProjectFileRecord(
            projectID: columnText(statement, 0), path: columnText(statement, 1), data: data,
            isBinary: sqlite3_column_int(statement, 3) != 0, byteCount: Int(sqlite3_column_int(statement, 4)),
            sha256: columnText(statement, 5), updatedAt: sqlite3_column_double(statement, 6)
        )
    }

    @discardableResult
    static func upsertProjectFile(projectID: String, path: String, data: Data, isBinary: Bool, sha256: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO project_files (project_id, path, data, is_binary, byte_count, sha256, updated_at) VALUES (?, ?, ?, ?, ?, ?, strftime('%s','now')) ON CONFLICT(project_id, path) DO UPDATE SET data = excluded.data, is_binary = excluded.is_binary, byte_count = excluded.byte_count, sha256 = excluded.sha256, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, path, -1, settingsSQLiteTransient)
        data.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(statement, 3, raw.baseAddress, Int32(data.count), settingsSQLiteTransient)
        }
        sqlite3_bind_int(statement, 4, isBinary ? 1 : 0)
        sqlite3_bind_int(statement, 5, Int32(data.count))
        sqlite3_bind_text(statement, 6, sha256, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    @discardableResult
    static func deleteProjectFile(projectID: String, path: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "DELETE FROM project_files WHERE project_id = ? AND path = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, path, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func projectFileCount(projectID: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM project_files WHERE project_id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    static func projectFileTotalBytes(projectID: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COALESCE(SUM(byte_count), 0) FROM project_files WHERE project_id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int64(statement, 0)) : 0
    }

    // MARK: - Saved icons API (PNG BLOBs with insert/update/delete)

    struct SavedIconRecord: Equatable {
        var id: String
        var appName: String
        var description: String
        var variation: Int
        var png: Data
        var savedAt: Double
        var updatedAt: Double
    }

    static func allSavedIcons() -> [SavedIconRecord] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT id, app_name, description, variation, png, saved_at, updated_at FROM saved_icons ORDER BY saved_at DESC;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [SavedIconRecord] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let count = Int(sqlite3_column_bytes(statement, 4))
            var data = Data()
            if let blob = sqlite3_column_blob(statement, 4), count > 0 { data = Data(bytes: blob, count: count) }
            rows.append(SavedIconRecord(
                id: columnText(statement, 0), appName: columnText(statement, 1), description: columnText(statement, 2),
                variation: Int(sqlite3_column_int(statement, 3)), png: data,
                savedAt: sqlite3_column_double(statement, 5), updatedAt: sqlite3_column_double(statement, 6)
            ))
        }
        return rows
    }

    static func savedIcon(id: String) -> SavedIconRecord? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT id, app_name, description, variation, png, saved_at, updated_at FROM saved_icons WHERE id = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let count = Int(sqlite3_column_bytes(statement, 4))
        var data = Data()
        if let blob = sqlite3_column_blob(statement, 4), count > 0 { data = Data(bytes: blob, count: count) }
        return SavedIconRecord(
            id: columnText(statement, 0), appName: columnText(statement, 1), description: columnText(statement, 2),
            variation: Int(sqlite3_column_int(statement, 3)), png: data,
            savedAt: sqlite3_column_double(statement, 5), updatedAt: sqlite3_column_double(statement, 6)
        )
    }

    @discardableResult
    static func insertSavedIcon(id: String, appName: String, description: String, variation: Int, png: Data, savedAt: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO saved_icons (id, app_name, description, variation, png, saved_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, strftime('%s','now')) ON CONFLICT(id) DO UPDATE SET app_name = excluded.app_name, description = excluded.description, variation = excluded.variation, png = excluded.png, saved_at = excluded.saved_at, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, appName, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 3, description, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 4, Int32(variation))
        png.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(statement, 5, raw.baseAddress, Int32(png.count), settingsSQLiteTransient)
        }
        sqlite3_bind_double(statement, 6, savedAt)
        return stepWrite(statement)
    }

    @discardableResult
    static func updateSavedIcon(id: String, appName: String, description: String, variation: Int, png: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "UPDATE saved_icons SET app_name = ?, description = ?, variation = ?, png = ?, updated_at = strftime('%s','now') WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, appName, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, description, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 3, Int32(variation))
        png.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(statement, 4, raw.baseAddress, Int32(png.count), settingsSQLiteTransient)
        }
        sqlite3_bind_text(statement, 5, id, -1, settingsSQLiteTransient)
        guard stepWrite(statement) else { return false }
        return sqlite3_changes(db) > 0
    }

    @discardableResult
    static func deleteSavedIcon(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "DELETE FROM saved_icons WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func savedIconCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM saved_icons;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    // MARK: - External Agents API (dedicated external_agents table)

    struct ExternalAgentRow: Equatable {
        var id: String
        var name: String
        var transport: String
        var executableOrURL: String
        var argumentsJSON: String
        var modelOverride: String?
        var workingDirMode: String
        var enabled: Bool
        var builtIn: Bool
        var updatedAt: Double
    }

    static func allExternalAgents() -> [ExternalAgentRow] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT id, name, transport, executable_or_url, arguments_json, model_override, working_dir_mode, enabled, built_in, updated_at FROM external_agents ORDER BY name COLLATE NOCASE, id;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var rows: [ExternalAgentRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let model: String? = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : columnText(statement, 5)
            rows.append(ExternalAgentRow(
                id: columnText(statement, 0),
                name: columnText(statement, 1),
                transport: columnText(statement, 2),
                executableOrURL: columnText(statement, 3),
                argumentsJSON: columnText(statement, 4),
                modelOverride: model,
                workingDirMode: columnText(statement, 6),
                enabled: sqlite3_column_int(statement, 7) != 0,
                builtIn: sqlite3_column_int(statement, 8) != 0,
                updatedAt: sqlite3_column_double(statement, 9)
            ))
        }
        return rows
    }

    static func externalAgent(id: String) -> ExternalAgentRow? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let sql = "SELECT id, name, transport, executable_or_url, arguments_json, model_override, working_dir_mode, enabled, built_in, updated_at FROM external_agents WHERE id = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let model: String? = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : columnText(statement, 5)
        return ExternalAgentRow(
            id: columnText(statement, 0),
            name: columnText(statement, 1),
            transport: columnText(statement, 2),
            executableOrURL: columnText(statement, 3),
            argumentsJSON: columnText(statement, 4),
            modelOverride: model,
            workingDirMode: columnText(statement, 6),
            enabled: sqlite3_column_int(statement, 7) != 0,
            builtIn: sqlite3_column_int(statement, 8) != 0,
            updatedAt: sqlite3_column_double(statement, 9)
        )
    }

    static func externalAgentExists(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "SELECT 1 FROM external_agents WHERE id = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    @discardableResult
    static func saveExternalAgent(id: String, name: String, transport: String, executableOrURL: String, argumentsJSON: String, modelOverride: String?, workingDirMode: String, enabled: Bool, builtIn: Bool, updatedAt: Double = Date().timeIntervalSince1970) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO external_agents (id, name, transport, executable_or_url, arguments_json, model_override, working_dir_mode, enabled, built_in, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name = excluded.name, transport = excluded.transport, executable_or_url = excluded.executable_or_url, arguments_json = excluded.arguments_json, model_override = excluded.model_override, working_dir_mode = excluded.working_dir_mode, enabled = excluded.enabled, built_in = excluded.built_in, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, name, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 3, transport, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 4, executableOrURL, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 5, argumentsJSON, -1, settingsSQLiteTransient)
        if let modelOverride {
            sqlite3_bind_text(statement, 6, modelOverride, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 6)
        }
        sqlite3_bind_text(statement, 7, workingDirMode, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 8, enabled ? 1 : 0)
        sqlite3_bind_int(statement, 9, builtIn ? 1 : 0)
        sqlite3_bind_double(statement, 10, updatedAt)
        return stepWrite(statement)
    }

    @discardableResult
    static func deleteExternalAgent(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "DELETE FROM external_agents WHERE id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func externalAgentCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM external_agents;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    // MARK: - Kanban tasks (per-project Advanced Kanban board)

    // MARK: - Agent history full-text index (FTS5)

    /// Inserts or replaces one searchable history document (transcript, lesson,
    /// Kanban card run or background session). `sourceID` is unique per kind.
    @discardableResult
    static func historyIndex(kind: String, sourceID: String, title: String, body: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        var deleteStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM agent_history_fts WHERE source_id = ?;", -1, &deleteStmt, nil) == SQLITE_OK, let deleteStmt {
            sqlite3_bind_text(deleteStmt, 1, sourceID, -1, settingsSQLiteTransient)
            _ = stepWrite(deleteStmt)
            sqlite3_finalize(deleteStmt)
        }
        var insertStmt: OpaquePointer?
        let sql = "INSERT INTO agent_history_fts (kind, source_id, title, body, updated) VALUES (?, ?, ?, ?, ?);"
        guard sqlite3_prepare_v2(db, sql, -1, &insertStmt, nil) == SQLITE_OK, let insertStmt else { return false }
        defer { sqlite3_finalize(insertStmt) }
        sqlite3_bind_text(insertStmt, 1, kind, -1, settingsSQLiteTransient)
        sqlite3_bind_text(insertStmt, 2, sourceID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(insertStmt, 3, title, -1, settingsSQLiteTransient)
        sqlite3_bind_text(insertStmt, 4, String(body.prefix(200_000)), -1, settingsSQLiteTransient)
        sqlite3_bind_double(insertStmt, 5, Date().timeIntervalSince1970)
        return stepWrite(insertStmt)
    }

    /// Full-text search over the agent history index. Returns rows ordered by
    /// relevance (kind, sourceID, title, snippet).
    static func historySearch(query: String, limit: Int = 10) -> [(kind: String, sourceID: String, title: String, snippet: String)] {
        let tokens = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "-" }).map(String.init).filter { $0.count >= 2 }
        guard !tokens.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let match = tokens.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }.joined(separator: " ")
        let sql = "SELECT kind, source_id, title, snippet(agent_history_fts, 3, '[', ']', '…', 14) FROM agent_history_fts WHERE agent_history_fts MATCH ? ORDER BY rank LIMIT ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, match, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 2, Int32(max(1, min(limit, 50))))
        var rows: [(kind: String, sourceID: String, title: String, snippet: String)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((columnText(statement, 0), columnText(statement, 1), columnText(statement, 2), columnText(statement, 3)))
        }
        return rows
    }

    static func historyRemove(sourceID: String) {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return }
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM agent_history_fts WHERE source_id = ?;", -1, &statement, nil) == SQLITE_OK, let statement {
            sqlite3_bind_text(statement, 1, sourceID, -1, settingsSQLiteTransient)
            _ = stepWrite(statement)
            sqlite3_finalize(statement)
        }
    }

    static func historyCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM agent_history_fts;", -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    private static let kanbanSelectColumns = "id, project_id, title, prompt, column_name, priority, sort_order, backup_timestamp, last_error, branch, model_override, created_at, updated_at, last_summary, changed_files"

    private static func kanbanTask(from statement: OpaquePointer) -> KanbanTask {
        let backup = sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : columnText(statement, 7)
        let error = sqlite3_column_type(statement, 8) == SQLITE_NULL ? nil : columnText(statement, 8)
        let branch = sqlite3_column_type(statement, 9) == SQLITE_NULL ? nil : columnText(statement, 9)
        let modelOverride = sqlite3_column_type(statement, 10) == SQLITE_NULL ? nil : columnText(statement, 10)
        let summary = sqlite3_column_type(statement, 13) == SQLITE_NULL ? nil : columnText(statement, 13)
        let changedRaw = sqlite3_column_type(statement, 14) == SQLITE_NULL ? nil : columnText(statement, 14)
        let changedFiles = changedRaw.flatMap { raw -> [String]? in
            guard let data = raw.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode([String].self, from: data)
        }
        return KanbanTask(
            id: columnText(statement, 0),
            projectId: columnText(statement, 1),
            title: columnText(statement, 2),
            prompt: columnText(statement, 3),
            column: KanbanColumn(rawValue: columnText(statement, 4)) ?? .backlog,
            priority: TaskPriority(rawValue: columnText(statement, 5)) ?? .normal,
            sortOrder: Int(sqlite3_column_int(statement, 6)),
            backupTimestamp: backup,
            lastError: error,
            branch: branch,
            modelOverride: modelOverride,
            lastSummary: summary,
            changedFiles: changedFiles,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 11)),
            updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 12))
        )
    }

    /// Every card of a project, ordered by board order (sort_order, then creation).
    static func kanbanTasks(projectID: String) -> [KanbanTask] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT \(kanbanSelectColumns) FROM kanban_tasks WHERE project_id = ? ORDER BY sort_order ASC, created_at ASC, id ASC;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        var rows: [KanbanTask] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(kanbanTask(from: statement))
        }
        return rows
    }

    static func kanbanTasks(projectID: String, column: KanbanColumn) -> [KanbanTask] {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return [] }
        let sql = "SELECT \(kanbanSelectColumns) FROM kanban_tasks WHERE project_id = ? AND column_name = ? ORDER BY sort_order ASC, created_at ASC, id ASC;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, column.rawValue, -1, settingsSQLiteTransient)
        var rows: [KanbanTask] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(kanbanTask(from: statement))
        }
        return rows
    }

    @discardableResult
    static func kanbanUpsertTask(_ task: KanbanTask) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        let sql = "INSERT INTO kanban_tasks (\(kanbanSelectColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET project_id = excluded.project_id, title = excluded.title, prompt = excluded.prompt, column_name = excluded.column_name, priority = excluded.priority, sort_order = excluded.sort_order, backup_timestamp = excluded.backup_timestamp, last_error = excluded.last_error, branch = excluded.branch, model_override = excluded.model_override, updated_at = excluded.updated_at, last_summary = excluded.last_summary, changed_files = excluded.changed_files;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, task.id, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, task.projectId, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 3, task.title, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 4, task.prompt, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 5, task.column.rawValue, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 6, task.priority.rawValue, -1, settingsSQLiteTransient)
        sqlite3_bind_int(statement, 7, Int32(task.sortOrder))
        if let backup = task.backupTimestamp {
            sqlite3_bind_text(statement, 8, backup, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 8)
        }
        if let lastError = task.lastError {
            sqlite3_bind_text(statement, 9, lastError, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 9)
        }
        if let branch = task.branch, !branch.isEmpty {
            sqlite3_bind_text(statement, 10, branch, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 10)
        }
        if let model = task.modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            sqlite3_bind_text(statement, 11, model, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 11)
        }
        sqlite3_bind_double(statement, 12, task.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(statement, 13, task.updatedAt.timeIntervalSince1970)
        if let summary = task.lastSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            sqlite3_bind_text(statement, 14, summary, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 14)
        }
        if let files = task.changedFiles, !files.isEmpty,
           let data = try? JSONEncoder().encode(files),
           let json = String(data: data, encoding: .utf8) {
            sqlite3_bind_text(statement, 15, json, -1, settingsSQLiteTransient)
        } else {
            sqlite3_bind_null(statement, 15)
        }
        return stepWrite(statement)
    }

    @discardableResult
    static func kanbanDeleteTask(id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM kanban_tasks WHERE id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, id, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    @discardableResult
    static func kanbanDeleteTasks(projectID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM kanban_tasks WHERE project_id = ?;", -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        return stepWrite(statement)
    }

    static func kanbanTaskCount(projectID: String, column: KanbanColumn) -> Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM kanban_tasks WHERE project_id = ? AND column_name = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, projectID, -1, settingsSQLiteTransient)
        sqlite3_bind_text(statement, 2, column.rawValue, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    /// Moves every card of a column in one transaction so drag-and-drop
    /// reordering never leaves the board half-written.
    @discardableResult
    static func kanbanUpdateSortOrders(_ updates: [(id: String, column: KanbanColumn, sortOrder: Int)]) -> Bool {
        guard !updates.isEmpty else { return true }
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        guard execRetrying(db, "BEGIN IMMEDIATE;") else {
            AppLog.store.error("Could not begin the SQLite write transaction after retries")
            return false
        }
        var ok = true
        for update in updates {
            var statement: OpaquePointer?
            let sql = "UPDATE kanban_tasks SET column_name = ?, sort_order = ?, updated_at = strftime('%s','now') WHERE id = ?;"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { ok = false; break }
            sqlite3_bind_text(statement, 1, update.column.rawValue, -1, settingsSQLiteTransient)
            sqlite3_bind_int(statement, 2, Int32(update.sortOrder))
            sqlite3_bind_text(statement, 3, update.id, -1, settingsSQLiteTransient)
            let written = stepWrite(statement)
            sqlite3_finalize(statement)
            if !written { ok = false; break }
        }
        if ok {
            exec(db, "COMMIT;")
            return true
        }
        exec(db, "ROLLBACK;")
        return false
    }

    // MARK: - Low-level helpers

    private static func readData(_ db: OpaquePointer, key: String) -> Data? {
        let sql = "SELECT value FROM settings WHERE key = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, settingsSQLiteTransient)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let length = Int(sqlite3_column_bytes(statement, 0))
        guard length > 0 else { return Data() }
        guard let blob = sqlite3_column_blob(statement, 0) else { return Data() }
        return Data(bytes: blob, count: length)
    }

    private static func settingExists(_ db: OpaquePointer, key: String) -> Bool {
        let sql = "SELECT 1 FROM settings WHERE key = ? LIMIT 1;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, settingsSQLiteTransient)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    @discardableResult
    private static func writeData(_ db: OpaquePointer, key: String, data: Data) -> Bool {
        let sql = "INSERT INTO settings (key, value, updated_at) VALUES (?, ?, strftime('%s','now')) ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, key, -1, settingsSQLiteTransient)
        if data.isEmpty {
            sqlite3_bind_blob(statement, 2, "", 0, settingsSQLiteTransient)
        } else {
            data.withUnsafeBytes { raw in
                _ = sqlite3_bind_blob(statement, 2, raw.baseAddress, Int32(data.count), settingsSQLiteTransient)
            }
        }
        return stepWrite(statement)
    }

    // MARK: - Legacy migration

    private static func migrateLegacyDefaultsIfNeeded(_ db: OpaquePointer) {
        guard shouldMigrateLegacyDefaults else { return }
        if readData(db, key: "settings.legacyMigrated.v1").map({ String(data: $0, encoding: .utf8) == "1" }) == true {
            return
        }
        let defaults = UserDefaults.standard
        let dataKeys = [
            "app.preferences.v1",
            "ai.provider.settings.v1",
            "ai.profiles.v1",
            "ai.mcpServers.v1",
        ]
        let stringKeys = [
            "app.appearance.v1",
            "ai.agentMemoryNotes.v1",
            "app.developerName.v1",
        ]
        let boolKeys = [
            "ai.useMCPServers.v1",
            "skills.seededBuiltIns.v1",
            "build.autoRebuildAfterFix",
        ]
        for key in dataKeys {
            if !settingExists(db, key: key), let data = defaults.data(forKey: key) {
                writeData(db, key: key, data: data)
                defaults.removeObject(forKey: key)
            }
        }
        for key in stringKeys {
            if !settingExists(db, key: key), let value = defaults.string(forKey: key) {
                writeData(db, key: key, data: Data(value.utf8))
                defaults.removeObject(forKey: key)
            }
        }
        for key in boolKeys {
            if !settingExists(db, key: key), defaults.object(forKey: key) != nil {
                writeData(db, key: key, data: Data((defaults.bool(forKey: key) ? "1" : "0").utf8))
                defaults.removeObject(forKey: key)
            }
        }
        writeData(db, key: "settings.legacyMigrated.v1", data: Data("1".utf8))
    }

    // MARK: - Maintenance / tests

    /// Schema version stored in `schema_migrations` and PRAGMA user_version.
    static let currentSchemaVersion = 1

    static var schemaVersion: Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        return pragmaInt(db, "PRAGMA user_version;")
    }

    /// Runs SQLite's quick integrity check on the live database.
    static func integrityCheck() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded(), let quick = pragmaText(db, "PRAGMA quick_check;") else { return false }
        return quick.lowercased() == "ok"
    }

    // MARK: - Automatic settings copies

    static var settingsCopiesDirectory: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("SettingsCopies", isDirectory: true)
    }

    /// Writes a consistent timestamped copy of settings.sqlite3 under
    /// `SettingsCopies/` (kept: newest 8).
    @discardableResult
    static func createSettingsCopy(tag: String = "manual") -> URL? {
        let fm = FileManager.default
        let directory = settingsCopiesDirectory
        let safeTag = tag.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = directory.appendingPathComponent("settings-\(safeTag.isEmpty ? "copy" : safeTag)-\(formatter.string(from: Date())).sqlite3")
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.removeItem(at: url)
            try snapshotDatabase(to: url)
        } catch {
            return nil
        }
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: url.path + suffix)
        }
        pruneSettingsCopies(keeping: 8)
        return url.resolvingSymlinksInPath()
    }

    static func settingsCopies() -> [URL] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: settingsCopiesDirectory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { $0.pathExtension == "sqlite3" }
            .map { $0.resolvingSymlinksInPath() }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return l > r
            }
    }

    private static func pruneSettingsCopies(keeping: Int) {
        let copies = settingsCopies()
        guard copies.count > keeping else { return }
        for url in copies.dropFirst(keeping) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Restores a settings copy over the live database. Returns the path of the
    /// safety copy made from the current database (restart the app afterwards).
    @discardableResult
    static func restoreSettingsCopy(from copy: URL) throws -> URL {
        try replaceWithSnapshot(from: copy)
    }

    static func resetAll() {
        lock.lock(); defer { lock.unlock() }
        // Keep an automatic safety copy before wiping settings so a Reset can
        // still be undone from Backup & Sync → Settings copies.
        let safety = createSettingsCopy(tag: "before-reset")
        guard let db = openIfNeeded() else { return }
        sqlite3_exec(db, "DELETE FROM settings;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM tokens;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM skills;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM project_files;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM projects;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM saved_icons;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM external_agents;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM kanban_tasks;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM project_usage;", nil, nil, nil)
        if let safety {
            _ = writeData(db, key: "db.lastResetBackup.v1", data: Data(safety.path.utf8))
        }
    }

    static func destroyFile() {
        lock.lock(); defer { lock.unlock() }
        if let handle { sqlite3_close(handle); self.handle = nil }
        openedPath = nil
        didMigrate = false
        try? FileManager.default.removeItem(at: fileURL)
        // WAL keeps recent writes in sidecar files; remove them with the database.
        for suffix in ["-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: fileURL.path + suffix)
        }
    }

    static var tokenCount: Int {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return 0 }
        let sql = "SELECT COUNT(*) FROM tokens;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return 0 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : 0
    }

    // MARK: - Database maintenance

    struct TableCount: Sendable {
        let name: String
        let rows: Int
    }

    struct MaintenanceReport: Sendable {
        let integrityOK: Bool
        let integrityDetail: String
        let sizeBefore: Int64
        let sizeAfter: Int64
        let pagesBefore: Int
        let pagesAfter: Int
        let freePagesBefore: Int
        let freePagesAfter: Int
        let pageSize: Int
        let tables: [TableCount]
        let duration: TimeInterval

        var reclaimedBytes: Int64 { max(0, sizeBefore - sizeAfter) }

        var summaryText: String {
            let before = ByteCountFormatter.string(fromByteCount: sizeBefore, countStyle: .file)
            let after = ByteCountFormatter.string(fromByteCount: sizeAfter, countStyle: .file)
            let reclaimed = ByteCountFormatter.string(fromByteCount: reclaimedBytes, countStyle: .file)
            let rows = tables.map { "\($0.name) \($0.rows)" }.joined(separator: " · ")
            let seconds = String(format: "%.1f", duration)
            return "Integrity check \(integrityOK ? "passed" : "FAILED: " + integrityDetail) · compacted \(before) → \(after) (reclaimed \(reclaimed)) · \(pagesBefore) → \(pagesAfter) pages, \(freePagesBefore) → \(freePagesAfter) free · \(rows) · \(seconds)s"
        }
    }

    private static func pragmaText(_ db: OpaquePointer, _ sql: String) -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let cString = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: cString)
    }

    private static func pragmaInt(_ db: OpaquePointer, _ sql: String) -> Int {
        Int(pragmaText(db, sql) ?? "") ?? 0
    }

    private static func fileBytes(_ path: String) -> Int64 {
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
        return size
    }

    /// Size of settings.sqlite3 including its WAL sidecar, in bytes.
    static var totalFileBytes: Int64 {
        let path = fileURL.path
        return fileBytes(path) + fileBytes(path + "-wal")
    }

    /// Compacts and verifies the settings database: flushes the WAL, runs
    /// PRAGMA integrity_check, ANALYZE and VACUUM, then reports sizes, page
    /// counts and row counts per table. Safe to run at any time — it only
    /// removes free pages and refreshes the query planner statistics.
    static func runMaintenance() -> MaintenanceReport? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        let started = Date()
        let pageSize = pragmaInt(db, "PRAGMA page_size;")
        let pagesBefore = pragmaInt(db, "PRAGMA page_count;")
        let freeBefore = pragmaInt(db, "PRAGMA freelist_count;")
        let sizeBefore = fileBytes(fileURL.path) + fileBytes(fileURL.path + "-wal")
        if let handle { sqlite3_exec(handle, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil) }
        let integrity = pragmaText(db, "PRAGMA integrity_check;") ?? "no result"
        let integrityOK = integrity.lowercased() == "ok"
        if integrityOK {
            exec(db, "ANALYZE;")
            exec(db, "VACUUM;")
            if let handle { sqlite3_exec(handle, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil) }
        }
        let pagesAfter = pragmaInt(db, "PRAGMA page_count;")
        let freeAfter = pragmaInt(db, "PRAGMA freelist_count;")
        let sizeAfter = fileBytes(fileURL.path) + fileBytes(fileURL.path + "-wal")
        let tableNames = ["settings", "tokens", "skills", "projects", "project_files", "saved_icons", "external_agents", "project_usage"]
        var tables: [TableCount] = []
        for name in tableNames {
            let rows = pragmaInt(db, "SELECT COUNT(*) FROM \(name);")
            tables.append(TableCount(name: name, rows: rows))
        }
        let report = MaintenanceReport(
            integrityOK: integrityOK,
            integrityDetail: integrity,
            sizeBefore: sizeBefore,
            sizeAfter: sizeAfter,
            pagesBefore: pagesBefore,
            pagesAfter: pagesAfter,
            freePagesBefore: freeBefore,
            freePagesAfter: freeAfter,
            pageSize: pageSize,
            tables: tables,
            duration: Date().timeIntervalSince(started)
        )
        _ = writeData(db, key: "db.lastMaintenance.v1", data: Data(ISO8601DateFormatter().string(from: Date()).utf8))
        return report
    }

    // MARK: - Setup backup / sync snapshots

    /// Current SQLite journal mode ("wal" after opening), used by tests and
    /// diagnostics to confirm WAL is active.
    static func journalMode() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA journal_mode;", -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let cString = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: cString)
    }

    /// Writes a consistent copy of the live settings database to `destination`
    /// using SQLite's online backup API. Used by Backup & Sync export so the
    /// app can keep running while a snapshot is created.
    static func snapshotDatabase(to destination: URL) throws {
        lock.lock(); defer { lock.unlock() }
        guard let source = openIfNeeded() else { throw SetupSyncError.databaseUnavailable }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        var destDB: OpaquePointer?
        guard sqlite3_open_v2(destination.path, &destDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let destDB else {
            if let destDB { sqlite3_close(destDB) }
            throw SetupSyncError.io("Could not create the temporary setup snapshot.")
        }
        sqlite3_busy_timeout(destDB, 5000)
        guard let backup = sqlite3_backup_init(destDB, "main", source, "main") else {
            sqlite3_close(destDB)
            throw SetupSyncError.io("Could not start the SQLite backup.")
        }
        let step = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        // The live database runs in WAL mode, so the copy inherits the WAL
        // header flag. Switch the snapshot back to a single-file rollback
        // journal: backup payloads are read as one file (Data(contentsOf:)),
        // and a WAL sidecar next to the snapshot would otherwise be lost.
        if step == SQLITE_DONE {
            sqlite3_exec(destDB, "PRAGMA journal_mode=DELETE;", nil, nil, nil)
        }
        sqlite3_close(destDB)
        guard step == SQLITE_DONE else {
            throw SetupSyncError.io("Could not finish the SQLite backup (code \(step)).")
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }

    /// Replaces the local settings database with a validated snapshot. The
    /// current database is first copied into `SetupBackups/` next to it so an
    /// import can always be undone. The caller normally restarts the app so
    /// every window reloads the imported data.
    @discardableResult
    static func replaceWithSnapshot(from snapshot: URL) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let target = fileURL
        let directory = target.deletingLastPathComponent()
        if let handle, openedPath == target.path {
            // Fold the WAL back into the main file before it is copied as the
            // undo safety backup, otherwise recent writes would sit in -wal.
            sqlite3_exec(handle, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
            sqlite3_close(handle); self.handle = nil
        }
        openedPath = nil
        didMigrate = false
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var safetyURL: URL = target
        if fm.fileExists(atPath: target.path) {
            // Flush any journal state before copying the current file.
            let backupDir = directory.appendingPathComponent("SetupBackups", isDirectory: true)
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let candidate = backupDir.appendingPathComponent("settings-before-import-\(formatter.string(from: Date())).sqlite3")
            try? fm.removeItem(at: candidate)
            try fm.copyItem(at: target, to: candidate)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
            safetyURL = candidate
        }
        let tempTarget = directory.appendingPathComponent(".settings-import-\(UUID().uuidString).sqlite3")
        try? fm.removeItem(at: tempTarget)
        try fm.copyItem(at: snapshot, to: tempTarget)
        try? fm.removeItem(at: target)
        try fm.moveItem(at: tempTarget, to: target)
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: target.path + suffix)
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        _ = openIfNeeded()
        return safetyURL
    }
}
