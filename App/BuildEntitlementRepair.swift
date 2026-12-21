import Foundation

/// Deterministic repair for provisioning-profile / entitlements mismatches.
///
/// Xcode automatic signing (and especially `xcodebuild -allowProvisioningUpdates`
/// from the command line) can create an App ID and a provisioning profile whose
/// entitlement values do not include a container or capability declared in the
/// project's `.entitlements` file. A typical example is an iCloud container
/// identifier: the profile contains an empty
/// `com.apple.developer.icloud-container-identifiers` array, while the
/// entitlements file requests `iCloud.<bundle-id>`, so archive fails before
/// compiling any Swift file. Fix with AI only edits Swift sources and can never
/// remove the conflicting entitlement key.
///
/// The repair keeps the build moving deterministically: it removes the
/// offending entitlement key from the project's `.entitlements` files (after
/// backing them up under the build output folder) and reports what changed so
/// the caller can retry the archive.
struct BuildEntitlementRepairResult {
    let removedKey: String
    let changedFiles: [String]
    let backupFiles: [String]
}

enum BuildEntitlementRepair {
    /// Extracts the entitlement key named by a provisioning-profile mismatch
    /// error from xcodebuild output, for example:
    /// `Provisioning profile "iOS Team Provisioning Profile: …" doesn't match
    /// the entitlements file's value for the
    /// com.apple.developer.icloud-container-identifiers entitlement.`
    static func mismatchedEntitlementKey(from output: String) -> String? {
        let patterns = [
            #"(?i)doesn['’]t match the entitlements file['’]s value for (?:the )?['"]?([A-Za-z0-9_.-]+)['"]? entitlement"#,
            #"(?i)provisioning profile[^\n]*?(?:doesn['’]t include|missing) (?:the )?['"]?([A-Za-z0-9_.-]+)['"]? entitlement"#,
            #"(?i)entitlement['"]? ([A-Za-z0-9_.-]+)['"]? (?:is not included|not supported by|is missing from) (?:the )?provisioning profile"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = output as NSString
            guard let match = regex.firstMatch(in: output, options: [], range: NSRange(location: 0, length: ns.length)),
                  match.numberOfRanges > 1 else { continue }
            let key = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { return key }
        }
        return nil
    }

    /// Lists `.entitlements` files inside the project folder, skipping build
    /// products, archives, hidden folders (for example `.git`, `.build`) and
    /// DerivedData so only source entitlements are edited.
    static func entitlementFiles(in projectFolder: URL) -> [URL] {
        let root = projectFolder.standardizedFileURL
        let skipped: Set<String> = ["build", "DerivedData", ".build", ".git", "App.xcarchive"]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var found: [URL] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                if skipped.contains(url.lastPathComponent) || url.pathExtension == "xcarchive" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true, url.pathExtension.lowercased() == "entitlements" else { continue }
            let standardized = url.standardizedFileURL
            guard standardized.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/") else { continue }
            found.append(standardized)
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Removes `key` from every project `.entitlements` plist that contains it.
    /// Original files are copied to `backupRoot` before writing. Returns nil
    /// when no entitlements file contained the key.
    static func removeEntitlement(
        key: String,
        projectFolder: URL,
        backupRoot: URL
    ) throws -> BuildEntitlementRepairResult? {
        let fm = FileManager.default
        let root = projectFolder.standardizedFileURL
        var changed: [String] = []
        var backups: [String] = []
        for file in entitlementFiles(in: root) {
            guard let data = try? Data(contentsOf: file) else { continue }
            guard var plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            guard plist.removeValue(forKey: key) != nil else { continue }
            let encoded = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            let relative = String(file.path.dropFirst(root.path.hasSuffix("/") ? root.path.count : root.path.count + 1))
            let backup = backupRoot.appendingPathComponent(relative.replacingOccurrences(of: "/", with: "__") + ".backup")
            try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: backup.path) { try data.write(to: backup, options: .atomic) }
            try encoded.write(to: file, options: .atomic)
            changed.append(relative)
            backups.append(backup.path)
        }
        guard !changed.isEmpty else { return nil }
        return BuildEntitlementRepairResult(removedKey: key, changedFiles: changed, backupFiles: backups)
    }
}
