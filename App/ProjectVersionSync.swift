import Foundation

/// Single source of truth for an app's version across every framework.
///
/// `project.yml` (`MARKETING_VERSION` + `CURRENT_PROJECT_VERSION`) is
/// authoritative — it is what Create writes and what Edit with AI / the
/// Build & Install version buttons update. Every framework keeps extra
/// version carriers on disk, and those used to drift from the project:
/// Godot's export preset and `project.godot`, Capacitor's `package.json`,
/// Tauri's `Cargo.toml` and `tauri.conf.json`. This helper reads the
/// canonical version from the project and writes it into those carriers so
/// the version an app reports at runtime always equals the version that was
/// built and shipped.
enum ProjectVersionSync {
    struct Version: Equatable {
        var marketing: String
        var build: String

        var display: String { "\(marketing) (build \(build))" }
    }

    // MARK: - Reading the canonical version

    /// The project's own version: project.yml first, the generated Xcode
    /// project as fallback. Never reads a framework carrier, so a stale
    /// `package.json` or `tauri.conf.json` can never override the project.
    static func canonical(in folder: URL, xcodeProject: URL? = nil) -> Version? {
        let ymlURL = folder.appendingPathComponent("project.yml")
        var ymlText = ""
        if let text = try? String(contentsOf: ymlURL, encoding: .utf8) { ymlText = text }
        // The app target is written first in project.yml, so the first
        // MARKETING_VERSION / CURRENT_PROJECT_VERSION is the app target's own
        // version — the same one the app target builds with.
        let ymlMarketing = firstYMLValue(in: ymlText, key: "MARKETING_VERSION")
        let ymlBuild = firstYMLValue(in: ymlText, key: "CURRENT_PROJECT_VERSION")
        let pbx = newestPBXVersions(in: folder, xcodeProject: xcodeProject)

        // project.yml (written by Create / Edit with AI) is the source of
        // truth. A project edited before project.yml carried the version only
        // keeps its newer shipped version instead of being downgraded to the
        // untouched default.
        if let ymlMarketing, !ymlMarketing.isEmpty {
            if ymlMarketing == NewProjectRequest.defaultVersion,
               let pbxMarketing = pbx.marketing,
               ProjectVersionResolver.isNewer(pbxMarketing, than: ymlMarketing) {
                return Version(marketing: pbxMarketing, build: pbx.build ?? ymlBuild ?? "1")
            }
            return Version(marketing: ymlMarketing, build: ymlBuild ?? "1")
        }
        if let pbxMarketing = pbx.marketing {
            return Version(marketing: pbxMarketing, build: pbx.build ?? "1")
        }
        if let info = ProjectVersionResolver.read(in: folder, xcodeProject: xcodeProject, allowXcodeBuildFallback: false) {
            return Version(marketing: info.marketingVersion, build: info.buildNumber)
        }
        return nil
    }

    /// The newest MARKETING_VERSION / CURRENT_PROJECT_VERSION in the
    /// project's Xcode project.
    private static func newestPBXVersions(in folder: URL, xcodeProject: URL?) -> (marketing: String?, build: String?) {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let xcodeProject, xcodeProject.pathExtension.lowercased() == "xcodeproj" {
            candidates.append(xcodeProject)
        }
        if let xcodeProject, xcodeProject.pathExtension.lowercased() == "xcworkspace" {
            candidates.append(xcodeProject.deletingPathExtension().appendingPathExtension("xcodeproj"))
        }
        candidates.append(contentsOf: ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "xcodeproj" })
        for candidate in candidates {
            guard let text = try? String(contentsOf: candidate.appendingPathComponent("project.pbxproj"), encoding: .utf8) else { continue }
            let marketing = ProjectVersionResolver.newest(ProjectVersionResolver.marketingVersions(inPbxproj: text))
            let build = ProjectVersionResolver.buildNumbers(inPbxproj: text).compactMap { Int($0) }.max().map(String.init)
            if marketing != nil || build != nil {
                return (marketing, build)
            }
        }
        return (nil, nil)
    }

    /// First `KEY: value` in a project.yml — the app target's own setting.
    static func firstYMLValue(in yml: String, key: String) -> String? {
        let pattern = #"(?m)^[ \t]*\#(NSRegularExpression.escapedPattern(for: key)):[ \t]*"?([^"\n]+?)"?[ \t]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = yml as NSString
        guard let match = regex.firstMatch(in: yml, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound,
              let range = Range(match.range(at: 1), in: yml) else { return nil }
        let value = String(yml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    // MARK: - Writing the framework carriers

    /// Writes the version into every framework carrier found under `folder`
    /// (Godot export preset + project.godot, Capacitor package.json, Tauri
    /// Cargo.toml + tauri.conf.json). Returns the changed file paths
    /// relative to `folder`.
    @discardableResult
    static func syncFrameworkFiles(in folder: URL, appName: String?, version: Version, log: (String) -> Void = { _ in }) -> [String] {
        var changed: [String] = []
        let fm = FileManager.default

        // Godot 4 — the export preset carries the shipped CFBundle version and
        // project.godot carries the in-engine application/config/version.
        if let godotDir = godotDirectory(in: folder, appName: appName) {
            if let presetURL = godotDir.appendingPathComponent("export_presets.cfg").asURLIfFileExists(),
               let text = try? String(contentsOf: presetURL, encoding: .utf8) {
                var updated = text
                updated = replacingSetting(updated, key: "application/short_version", value: version.marketing)
                updated = replacingSetting(updated, key: "application/version", value: version.build)
                if updated != text, (try? updated.write(to: presetURL, atomically: true, encoding: .utf8)) != nil {
                    changed.append(relativePath(of: presetURL, under: folder))
                    log("App version: synced godot/export_presets.cfg to \(version.display).\n")
                }
            }
            if let projectURL = godotDir.appendingPathComponent("project.godot").asURLIfFileExists(),
               let text = try? String(contentsOf: projectURL, encoding: .utf8) {
                let updated = replacingGodotConfigVersion(text, version: version.marketing)
                if updated != text, (try? updated.write(to: projectURL, atomically: true, encoding: .utf8)) != nil {
                    changed.append(relativePath(of: projectURL, under: folder))
                    log("App version: synced godot/project.godot application/config/version to \(version.marketing).\n")
                }
            }
        }

        // Capacitor — package.json is the version the web layer reports.
        if let packageURL = folder.appendingPathComponent("package.json").asURLIfFileExists(),
           let text = try? String(contentsOf: packageURL, encoding: .utf8) {
            let updated = replacingJSONVersion(text, version: version.marketing)
            if updated != text, (try? updated.write(to: packageURL, atomically: true, encoding: .utf8)) != nil {
                changed.append("package.json")
                log("App version: synced package.json to \(version.marketing).\n")
            }
        }

        // Tauri v2 — Cargo.toml (crate version) and tauri.conf.json (the
        // version the Tauri runtime reports).
        if let tauriDir = tauriDirectory(in: folder, appName: appName) {
            if let cargoURL = tauriDir.appendingPathComponent("Cargo.toml").asURLIfFileExists(),
               let text = try? String(contentsOf: cargoURL, encoding: .utf8) {
                let updated = replacingCargoPackageVersion(text, version: version.marketing)
                if updated != text, (try? updated.write(to: cargoURL, atomically: true, encoding: .utf8)) != nil {
                    changed.append(relativePath(of: cargoURL, under: folder))
                    log("App version: synced src-tauri/Cargo.toml to \(version.marketing).\n")
                }
            }
            if let confURL = tauriDir.appendingPathComponent("tauri.conf.json").asURLIfFileExists(),
               let text = try? String(contentsOf: confURL, encoding: .utf8) {
                let updated = replacingJSONVersion(text, version: version.marketing)
                if updated != text, (try? updated.write(to: confURL, atomically: true, encoding: .utf8)) != nil {
                    changed.append(relativePath(of: confURL, under: folder))
                    log("App version: synced src-tauri/tauri.conf.json to \(version.marketing).\n")
                }
            }
        }
        _ = fm
        return changed
    }

    /// Convenience: read the canonical version from the project and push it
    /// into every framework carrier.
    @discardableResult
    static func syncFrameworkFiles(in folder: URL, appName: String? = nil, log: (String) -> Void = { _ in }) -> [String] {
        guard let version = canonical(in: folder) else { return [] }
        return syncFrameworkFiles(in: folder, appName: appName, version: version, log: log)
    }

    /// Makes the project that is about to be built carry the project's own
    /// version: the framework carriers (export preset, package.json,
    /// Cargo.toml, tauri.conf.json, project.godot) and the Xcode project's
    /// `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`. The build then ships
    /// exactly the version the project records — never a stale one left in a
    /// generated file.
    @discardableResult
    static func syncBuildArtifacts(in folder: URL, xcodeProject: URL?, appName: String?, log: (String) -> Void = { _ in }) -> Bool {
        guard let version = canonical(in: folder, xcodeProject: xcodeProject) else { return false }
        var changed = !syncFrameworkFiles(in: folder, appName: appName, version: version, log: log).isEmpty
        if let xcodeProject {
            let pbxURL = xcodeProject.appendingPathComponent("project.pbxproj")
            if let text = try? String(contentsOf: pbxURL, encoding: .utf8) {
                var updated = text
                updated = replacingBuildSetting(updated, key: "MARKETING_VERSION", value: version.marketing)
                updated = replacingBuildSetting(updated, key: "CURRENT_PROJECT_VERSION", value: version.build)
                if updated != text, (try? updated.write(to: pbxURL, atomically: true, encoding: .utf8)) != nil {
                    changed = true
                    log("App version: updated the built Xcode project to \(version.display).\n")
                }
            }
        }
        return changed
    }

    /// Replaces every `KEY = value;` build setting in a project.pbxproj.
    static func replacingBuildSetting(_ text: String, key: String, value: String) -> String {
        let pattern = #"(?m)^([ \t]*)\#(NSRegularExpression.escapedPattern(for: key))[ \t]*=[ \t]*"?[^"\n;]*"?[ \t]*;$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard regex.firstMatch(in: text, range: range) != nil else { return text }
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1\(key) = \(value);")
    }

    // MARK: - Locations

    static func godotDirectory(in folder: URL, appName: String?) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let appName, !appName.isEmpty {
            candidates.append(folder.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("godot", isDirectory: true))
        }
        candidates.append(folder.appendingPathComponent("godot", isDirectory: true))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    static func tauriDirectory(in folder: URL, appName: String?) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let appName, !appName.isEmpty {
            candidates.append(folder.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("src-tauri", isDirectory: true))
        }
        candidates.append(folder.appendingPathComponent("src-tauri", isDirectory: true))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    // MARK: - Text edits

    /// Replaces `key="value"` in a Godot export preset, keeping the file's
    /// shape. Adds the key when it is missing.
    static func replacingSetting(_ text: String, key: String, value: String) -> String {
        let pattern = #"(?m)^\#(NSRegularExpression.escapedPattern(for: key))=(?:"[^"]*"|[^\n]*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        if regex.firstMatch(in: text, range: range) != nil {
            return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "\(key)=\"\(value)\"")
        }
        guard let optionsIndex = text.range(of: "[preset.0.options]") else { return text }
        var updated = text
        updated.insert(contentsOf: "\(key)=\"\(value)\"\n", at: optionsIndex.upperBound)
        return updated
    }

    /// Sets `config/version` inside the `[application]` section of a
    /// Godot project.godot file.
    static func replacingGodotConfigVersion(_ text: String, version: String) -> String {
        let pattern = "(?m)^config/version=(?:\"[^\"]*\"|[^\\n]*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        if regex.firstMatch(in: text, range: range) != nil {
            return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "config/version=\"\(version)\"")
        }
        guard let section = text.range(of: "[application]") else { return text }
        var updated = text
        updated.insert(contentsOf: "\nconfig/version=\"\(version)\"", at: section.upperBound)
        return updated
    }

    /// Replaces the top-level `"version"` value in a JSON file (package.json,
    /// tauri.conf.json) without reformatting the rest of the file.
    static func replacingJSONVersion(_ text: String, version: String) -> String {
        let pattern = #"(?m)^([ \t]{0,3}"version"[ \t]*:[ \t]*)"[^"]*""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return text }
        // Rebuild the whole matched line instead of using a `$1` template:
        // `replaceCharacters` does not expand backreferences.
        let prefix = ns.substring(with: match.range(at: 1))
        let mutable = NSMutableString(string: text)
        mutable.replaceCharacters(in: match.range, with: "\(prefix)\"\(version)\"")
        return mutable as String
    }

    /// Replaces the `[package] version = "…"` line in a Cargo.toml file.
    static func replacingCargoPackageVersion(_ text: String, version: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var inPackage = false
        var changed = false
        var output: [String] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inPackage = trimmed == "[package]"
            }
            if inPackage, trimmed.hasPrefix("version"), let eq = line.firstIndex(of: "=") {
                let indent = String(line[..<eq].prefix { $0 == " " || $0 == "\t" })
                output.append("\(indent)version = \"\(version)\"")
                changed = true
                continue
            }
            output.append(line)
        }
        return changed ? output.joined(separator: "\n") : text
    }

    // MARK: - Helpers

    private static func relativePath(of url: URL, under folder: URL) -> String {
        let root = folder.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root) else { return url.lastPathComponent }
        return String(path.dropFirst(min(path.count, root.count + 1)))
    }
}

private extension URL {
    /// The URL when the file exists on disk, otherwise nil.
    func asURLIfFileExists() -> URL? {
        FileManager.default.fileExists(atPath: path) ? self : nil
    }
}
