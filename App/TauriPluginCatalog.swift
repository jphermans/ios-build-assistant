import Foundation

/// One Tauri v2 device plugin shipped as its own folder inside the app bundle
/// (`App/Resources/TauriPlugins.bundle/<id>/manifest.json` + `register.rs`).
///
/// The manifest carries everything the generator needs — Cargo crate and
/// version, capability permissions, Info.plist privacy keys, the JavaScript
/// example — and `register.rs` is the small Rust glue copied into a generated
/// project only when that plugin is ticked for it. Adding a plugin therefore
/// means dropping in a folder; no Swift list has to change.
///
/// Only plugins supported on iOS belong here (official Tauri v2 support table:
/// ✅ or partially supported). Non-iOS plugins (autostart, cli, positioner,
/// single-instance, updater, window-state) and the “?” ones (shell, process,
/// stronghold, websocket, localhost, global-shortcut, persisted-scope) are
/// never listed.
struct TauriPluginModule: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    /// Display order in the New Project checklist.
    let order: Int?
    let summary: String
    /// "supported" (official table ✅) or "untested" (official table “?”).
    let iosSupport: String
    let crate: String
    let crateVersion: String?
    let jsPackage: String?
    /// Extra Cargo features, e.g. `["sqlite"]` for tauri-plugin-sql.
    let cargoFeatures: [String]?
    /// "mobile" puts the dependency under a `cfg(any(target_os = "ios", …))`
    /// Cargo target section (crates that only build for mobile).
    let cargoTarget: String?
    /// Tauri capability permission identifiers (`<plugin>:default`, …).
    let tauriPermissions: [String]
    /// Info.plist usage-description keys the plugin needs on iOS.
    let infoPlistKeys: [String]
    let entitlements: [String]?
    let jsUsage: String?
    /// Extra caveat shown next to the plugin (e.g. untested on iOS).
    let platformNote: String?

    var iosSupported: Bool { iosSupport == "supported" || iosSupport == "untested" }
    var requiresMobileCargoTarget: Bool { cargoTarget == "mobile" }
    /// `tauri-plugin-fs` → `tauri_plugin_fs`.
    var rustModuleName: String { crate.replacingOccurrences(of: "-", with: "_") }
    var sortOrder: Int { order ?? 1000 }
}

/// Loads the bundled Tauri plugin folders. Nested `TauriPlugins.bundle/<id>/`
/// first (folder reference copied into Contents/Resources), then a loose
/// `TauriPlugins` folder, so the same code works in the app and in probes.
enum TauriPluginCatalog {
    static let bundleName = "TauriPlugins"

    /// Directory holding one sub-folder per plugin, or nil when the app bundle
    /// has no plugin bundle (unit-test binaries).
    static func directory(in bundle: Bundle = .main) -> URL? {
        let fm = FileManager.default
        if let url = bundle.url(forResource: bundleName, withExtension: "bundle"), isDirectory(url) { return url }
        if let url = bundle.url(forResource: bundleName, withExtension: nil), isDirectory(url) { return url }
        if let resources = bundle.resourceURL {
            for name in ["\(bundleName).bundle", bundleName] {
                let candidate = resources.appendingPathComponent(name)
                if isDirectory(candidate) { return candidate }
            }
        }
        return nil
    }

    /// Where the plugin folders live when the app runs from source (probes and
    /// tests): `<repo>/App/Resources/TauriPlugins.bundle`.
    static func sourceDirectory() -> URL? {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/Resources/\(bundleName).bundle")
        return isDirectory(root) ? root : nil
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Reads every valid iOS-capable plugin manifest from a directory, sorted
    /// by the manifest `order` then `id`.
    static func modules(fromDirectory directory: URL) -> [TauriPluginModule] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var modules: [TauriPluginModule] = []
        for child in children {
            let manifestURL = child.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let module = try? JSONDecoder().decode(TauriPluginModule.self, from: data),
                  module.iosSupported,
                  !module.crate.isEmpty,
                  !module.tauriPermissions.isEmpty else { continue }
            modules.append(module)
        }
        return modules.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
    }

    static func modules(in bundle: Bundle = .main) -> [TauriPluginModule] {
        guard let directory = directory(in: bundle) else { return [] }
        return modules(fromDirectory: directory)
    }

    /// The `register.rs` snippet for a plugin, or nil when the plugin has no
    /// file (the generator then synthesises a default from the crate name).
    static func registerSource(id: String, fromDirectory directory: URL) -> String? {
        let url = directory.appendingPathComponent(id).appendingPathComponent("register.rs")
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func registerSource(id: String, in bundle: Bundle = .main) -> String? {
        guard let directory = directory(in: bundle) else { return nil }
        return registerSource(id: id, fromDirectory: directory)
    }

    /// Maps a bundled manifest onto the app's device-plugin model so the
    /// existing catalog, checklist, prompt, validation and capability code all
    /// pick the new plugins up automatically.
    static func frameworkDevicePlugin(for module: TauriPluginModule) -> FrameworkDevicePlugin {
        var permissions: [AppPermission] = []
        for key in module.infoPlistKeys {
            if let match = AppPermission.allCases.first(where: { $0.infoPlistKeys.contains(key) }) {
                permissions.append(match)
            }
        }
        let uniquePermissions = AppPermission.allCases.filter { permissions.contains($0) }
        return FrameworkDevicePlugin(
            id: module.id,
            name: module.name,
            summary: module.summary,
            npmPackage: module.jsPackage,
            requiredPermissions: uniquePermissions,
            jsExample: module.jsUsage ?? "",
            rustCrate: module.crate,
            rustCrateVersion: module.crateVersion,
            tauriPermissions: module.tauriPermissions,
            cargoFeatures: module.cargoFeatures,
            cargoTarget: module.cargoTarget,
            platformNote: module.platformNote
        )
    }

    static func frameworkDevicePlugins(fromDirectory directory: URL) -> [FrameworkDevicePlugin] {
        modules(fromDirectory: directory).map { frameworkDevicePlugin(for: $0) }
    }

    static func frameworkDevicePlugins(in bundle: Bundle = .main) -> [FrameworkDevicePlugin] {
        modules(in: bundle).map { frameworkDevicePlugin(for: $0) }
    }
}
