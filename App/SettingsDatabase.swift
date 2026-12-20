import Foundation
import SQLite3

private let settingsSQLiteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Central SQLite3 database for every persisted setting:
/// - `settings` table: app preferences, appearance, AI settings, saved
///   provider/model profiles, agent memory notes/entries, developer identity,
///   MCP server configuration, skills seed marker and build behaviour;
/// - `tokens` table: provider API keys (mirrored to the protected owner-only
///   ai-tokens.json file, which is never deleted).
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

    private static func openIfNeeded() -> OpaquePointer? {
        let path = fileURL.path
        if let handle, openedPath == path { return handle }
        if let handle { sqlite3_close(handle); self.handle = nil }
        openedPath = nil
        didMigrate = false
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
        exec(db, "PRAGMA journal_mode=DELETE;")
        exec(db, "PRAGMA synchronous=NORMAL;")
        exec(db, "CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL, updated_at REAL NOT NULL);")
        exec(db, "CREATE TABLE IF NOT EXISTS tokens (account TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL, updated_at REAL NOT NULL);")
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
        sqlite3_step(statement)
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

    // MARK: - Tokens API (mirrored with protected ai-tokens.json)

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
        return sqlite3_step(statement) == SQLITE_DONE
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
        sqlite3_step(statement)
    }

    /// Replaces the whole tokens table inside one transaction (used when
    /// AITokenStore saves its protected JSON mirror).
    @discardableResult
    static func replaceTokens(_ tokens: [String: String]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return false }
        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return false }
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
            let step = sqlite3_step(statement)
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
        return sqlite3_step(statement) == SQLITE_DONE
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

    static func resetAll() {
        lock.lock(); defer { lock.unlock() }
        guard let db = openIfNeeded() else { return }
        sqlite3_exec(db, "DELETE FROM settings;", nil, nil, nil)
        sqlite3_exec(db, "DELETE FROM tokens;", nil, nil, nil)
    }

    static func destroyFile() {
        lock.lock(); defer { lock.unlock() }
        if let handle { sqlite3_close(handle); self.handle = nil }
        openedPath = nil
        didMigrate = false
        try? FileManager.default.removeItem(at: fileURL)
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
}
