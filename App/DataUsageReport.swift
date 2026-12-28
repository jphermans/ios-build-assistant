import Foundation

/// One row of the disk usage report (Application Support data, backups and
/// derived data) with an optional one-click clean action.
struct DataUsageItem: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let bytes: Int64
    let url: URL
    let cleanable: Bool
    let cleanHint: String

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Scans the app's support folder and its derived data to show where disk
/// space goes, and can clean caches/backups safely (never settings.sqlite3).
enum DataUsageReport {
    static var supportRoot: URL {
        SettingsDatabase.fileURL.deletingLastPathComponent()
    }

    static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            for case let file as URL in enumerator {
                let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if values?.isRegularFile == true {
                    total += Int64(values?.fileSize ?? 0)
                }
            }
        }
        return total
    }

    private static let cleanableNames: Set<String> = [
        "Backups", "SettingsCopies", "SetupBackups", "AgentTranscripts", "Transcripts",
        "VerificationCache", "VerifyCache", "SavedIcons", "Developer", "Cache", "Caches"
    ]

    private static let titles: [String: String] = [
        "Backups": "AI edit snapshots",
        "SettingsCopies": "Automatic settings copies",
        "SetupBackups": "Setup import safety copies",
        "Frameworks": "Managed framework toolchains",
        "AgentTranscripts": "Agent terminal transcripts",
        "Transcripts": "Agent transcripts",
        "VerificationCache": "Verification caches",
        "VerifyCache": "Verification caches",
        "SavedIcons": "Saved app icons",
        "Developer": "Developer logo",
        "Cache": "Caches",
        "Caches": "Caches"
    ]

    private static let details: [String: String] = [
        "Backups": "Snapshots of files changed by Edit with AI and Fix with AI (newest 5 per project).",
        "SettingsCopies": "Timestamped copies of settings.sqlite3 made automatically before Reset and on demand.",
        "SetupBackups": "Safety copies created before importing a setup backup.",
        "Frameworks": "Private Node.js and Rust toolchains installed for Capacitor/Tauri projects. Removing them means reinstalling from Settings → Frameworks.",
        "AgentTranscripts": "Saved interactive terminal sessions.",
        "Transcripts": "Saved interactive terminal sessions.",
        "VerificationCache": "Cached Verify with Terminal results.",
        "VerifyCache": "Cached Verify with Terminal results.",
        "SavedIcons": "Uploaded and generated app icons kept for reuse.",
        "Developer": "Your developer logo used in generated apps."
    ]

    static func items(supportRoot root: URL? = nil, derivedDataRoot: URL? = nil) -> [DataUsageItem] {
        let fm = FileManager.default
        let base = root ?? supportRoot
        var result: [DataUsageItem] = []
        let entries = (try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for url in entries {
            let name = url.lastPathComponent
            if name.hasPrefix("settings.sqlite3") { continue }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            guard isDir else { continue }
            let cleanable = cleanableNames.contains(name)
            let item = DataUsageItem(
                id: "support:\(name)",
                title: titles[name] ?? name,
                detail: details[name] ?? "Stored in \(base.path).",
                bytes: directorySize(url),
                url: url,
                cleanable: cleanable,
                cleanHint: cleanable ? "Delete everything in \(name)? This cannot be undone." : "Managed by the app — remove it from its own settings page."
            )
            result.append(item)
        }
        // Settings database itself (view-only row).
        let dbBytes = SettingsDatabase.totalFileBytes
        result.append(DataUsageItem(
            id: "settings.sqlite3",
            title: "Settings database",
            detail: "settings.sqlite3 with WAL sidecar — projects, skills, tokens, Kanban and settings. Never deleted by cleanup.",
            bytes: dbBytes,
            url: SettingsDatabase.fileURL,
            cleanable: false,
            cleanHint: "Use Backup & Sync to copy it; use Database maintenance to compact it."
        ))
        // Xcode DerivedData folders for this app's generated projects.
        let derived = derivedDataRoot ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        if let children = try? fm.contentsOfDirectory(at: derived, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let name = child.lastPathComponent
                guard name.lowercased().contains("iosbuildassistant") || name.lowercased().contains("ios-build-assistant") || name.lowercased().contains("iosba") else { continue }
                result.append(DataUsageItem(
                    id: "derived:\(name)",
                    title: "Xcode DerivedData · \(name)",
                    detail: "Build intermediates for generated projects; Xcode recreates it on the next build.",
                    bytes: directorySize(child),
                    url: child,
                    cleanable: true,
                    cleanHint: "Delete this DerivedData folder? The next build is a clean (slower) build."
                ))
            }
        }
        return result.sorted { $0.bytes > $1.bytes }
    }

    static func totalBytes(_ items: [DataUsageItem]) -> Int64 {
        items.reduce(0) { $0 + $1.bytes }
    }

    /// Removes the contents of a cleanable item and returns freed bytes.
    @discardableResult
    static func clean(_ item: DataUsageItem) -> Int64 {
        guard item.cleanable else { return 0 }
        let before = directorySize(item.url)
        try? FileManager.default.removeItem(at: item.url)
        let after = directorySize(item.url)
        return max(0, before - after)
    }
}
