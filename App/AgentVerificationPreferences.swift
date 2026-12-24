import Foundation

/// User-configurable Verify with Terminal options stored in SQLite settings.
enum AgentVerificationSettings {
    static let syntaxEnabledKey = "verify.syntaxEnabled"
    static let buildEnabledKey = "verify.buildEnabled"
    static let buildTimeoutKey = "verify.buildTimeoutSeconds"
    static let maxRepairAttemptsKey = "verify.maxRepairAttempts"
    static let defaultBuildTimeout: TimeInterval = 300
    static let minimumBuildTimeout: TimeInterval = 60
    static let maximumBuildTimeout: TimeInterval = 1200
    static let defaultMaxRepairAttempts = 1
    static let minimumRepairAttempts = 1
    static let maximumRepairAttempts = 3

    static func isSyntaxEnabled() -> Bool {
        SettingsDatabase.bool(forKey: syntaxEnabledKey, default: true)
    }

    static func setSyntaxEnabled(_ enabled: Bool) {
        SettingsDatabase.set(enabled, forKey: syntaxEnabledKey)
    }

    static func isBuildEnabled() -> Bool {
        SettingsDatabase.bool(forKey: buildEnabledKey, default: true)
    }

    static func setBuildEnabled(_ enabled: Bool) {
        SettingsDatabase.set(enabled, forKey: buildEnabledKey)
    }

    static func buildTimeout() -> TimeInterval {
        guard let raw = SettingsDatabase.string(forKey: buildTimeoutKey), let value = TimeInterval(raw) else {
            return defaultBuildTimeout
        }
        return min(max(value, minimumBuildTimeout), maximumBuildTimeout)
    }

    static func setBuildTimeout(_ seconds: TimeInterval) {
        let clamped = min(max(seconds, minimumBuildTimeout), maximumBuildTimeout)
        SettingsDatabase.set(String(Int(clamped)), forKey: buildTimeoutKey)
    }

    static func maxRepairAttempts() -> Int {
        guard let raw = SettingsDatabase.string(forKey: maxRepairAttemptsKey), let value = Int(raw) else {
            return defaultMaxRepairAttempts
        }
        return min(max(value, minimumRepairAttempts), maximumRepairAttempts)
    }

    static func setMaxRepairAttempts(_ attempts: Int) {
        let clamped = min(max(attempts, minimumRepairAttempts), maximumRepairAttempts)
        SettingsDatabase.set(String(clamped), forKey: maxRepairAttemptsKey)
    }

    static func reset() {
        SettingsDatabase.remove(forKey: syntaxEnabledKey)
        SettingsDatabase.remove(forKey: buildEnabledKey)
        SettingsDatabase.remove(forKey: buildTimeoutKey)
        SettingsDatabase.remove(forKey: maxRepairAttemptsKey)
    }
}

struct VerificationCacheEntry: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let bytes: Int64
}

/// Reads the size of Verify with Terminal's isolated per-project DerivedData
/// cache and clears entries safely. All work is limited to the dedicated
/// `VerifyDerivedData` cache folder.
enum AgentVerificationCache {
    static func rootURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        return base
            .appendingPathComponent("iOS Build Assistant", isDirectory: true)
            .appendingPathComponent("VerifyDerivedData", isDirectory: true)
    }

    static func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }

    static func format(bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    static func entries(root: URL = rootURL()) -> [VerificationCacheEntry] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return children
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { url in
                VerificationCacheEntry(
                    id: url.lastPathComponent,
                    name: url.lastPathComponent,
                    url: url,
                    bytes: directorySizeBytes(at: url)
                )
            }
            .sorted { $0.bytes > $1.bytes }
    }

    static func totalSizeBytes(root: URL = rootURL()) -> Int64 {
        directorySizeBytes(at: root)
    }

    /// Clears one project's verification cache. Returns the number of bytes freed.
    @discardableResult
    static func clear(folder: URL) -> Int64 {
        let url = AgentTerminalVerification.derivedDataPath(for: folder)
        return clearEntry(at: url)
    }

    @discardableResult
    static func clearEntry(at url: URL) -> Int64 {
        let fm = FileManager.default
        let bytes = directorySizeBytes(at: url)
        guard fm.fileExists(atPath: url.path) else { return 0 }
        try? fm.removeItem(at: url)
        return bytes
    }

    /// Clears the entire VerifyDerivedData cache. Returns the bytes freed.
    @discardableResult
    static func clearAll(root: URL = rootURL()) -> Int64 {
        let fm = FileManager.default
        let bytes = directorySizeBytes(at: root)
        guard fm.fileExists(atPath: root.path) else { return 0 }
        try? fm.removeItem(at: root)
        return bytes
    }
}
