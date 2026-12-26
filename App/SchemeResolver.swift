import Foundation

/// Picks the scheme that actually builds the iOS app. A project with a local
/// Swift package (for example a package at `.`) also exposes its products as
/// schemes such as A0Core, A0Realtime or a UI-test acceptance scheme. Picking
/// the alphabetically first scheme archives a library, produces no `.app`, and
/// used to fail with a misleading signing message.
enum SchemeResolver {
    /// Scheme names whose `.xcscheme` builds a `.app` bundle, discovered from
    /// shared/user scheme files inside the project (and sibling projects of a
    /// workspace). Package product schemes have no `.xcscheme` file and are
    /// therefore not included.
    static func appSchemeNames(for project: URL) -> [String] {
        let fm = FileManager.default
        let container = project.standardizedFileURL
        let folder = container.deletingLastPathComponent()
        var roots: [URL] = [container]
        if container.pathExtension.lowercased() == "xcworkspace" {
            let siblings = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            roots.append(contentsOf: siblings.filter { $0.pathExtension.lowercased() == "xcodeproj" })
        }
        var schemeDirs: [URL] = []
        for root in roots {
            schemeDirs.append(root.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true))
            let userData = root.appendingPathComponent("xcuserdata", isDirectory: true)
            if let users = try? fm.contentsOfDirectory(at: userData, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for user in users {
                    schemeDirs.append(user.appendingPathComponent("xcuserdatad/xcschemes", isDirectory: true))
                }
            }
        }
        var names = Set<String>()
        let appPattern = #"BuildableName\s*=\s*\"[^\"]+\.app\"|<BuildableName>[^<]+\.app</BuildableName>"#
        for directory in schemeDirs {
            let files = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for file in files where file.pathExtension.lowercased() == "xcscheme" {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                if text.range(of: appPattern, options: .regularExpression) != nil {
                    names.insert(file.deletingPathExtension().lastPathComponent)
                }
            }
        }
        return names.sorted()
    }

    /// Chooses the scheme Build & Install should use by default:
    /// 1. an app-building scheme whose name matches the project/workspace name;
    /// 2. any scheme whose name matches the project/workspace name;
    /// 3. a non-test app-building scheme;
    /// 4. any app-building scheme;
    /// 5. a fuzzy name match, then the first scheme as a last resort.
    static func preferredScheme(from schemes: [String], project: URL) -> String {
        guard !schemes.isEmpty else { return "" }
        let containerName = project.deletingPathExtension().lastPathComponent
        let appSchemes = appSchemeNames(for: project).filter { candidate in
            schemes.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
        }
        func caseInsensitiveMatch(_ name: String, in list: [String]) -> String? {
            list.first { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        if let match = caseInsensitiveMatch(containerName, in: appSchemes) { return match }
        if let match = caseInsensitiveMatch(containerName, in: schemes) { return match }
        let sortedSchemes = schemes.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let sortedApp = appSchemes.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        func looksLikeTest(_ name: String) -> Bool {
            let lower = name.lowercased()
            return lower.contains("test") || lower.contains("acceptance") || lower.contains("probe") || lower.contains("uitest")
        }
        if let app = sortedApp.first(where: { !looksLikeTest($0) }) { return app }
        if let app = sortedApp.first { return app }
        let nonTest = sortedSchemes.filter { !looksLikeTest($0) }
        if let fuzzy = nonTest.first(where: { $0.lowercased().contains(containerName.lowercased()) }) { return fuzzy }
        if let first = nonTest.first { return first }
        return sortedSchemes.first ?? schemes[0]
    }

    /// True when the selected scheme is known to build a `.app`. Returns nil
    /// when no `.xcscheme` metadata is available (unknown), so callers only
    /// reject schemes that are definitely not app schemes.
    static func isKnownAppScheme(_ scheme: String, project: URL) -> Bool? {
        let appSchemes = appSchemeNames(for: project)
        guard !appSchemes.isEmpty else { return nil }
        return appSchemes.contains { $0.caseInsensitiveCompare(scheme) == .orderedSame }
    }
}
