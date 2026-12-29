import Foundation
import AppKit
import CryptoKit

// MARK: - Device plugins

/// One selectable native device plugin for a framework plugin. For `webview`
/// these are lightweight Swift handlers in WebViewBridge.swift; for `capacitor`
/// they are official @capacitor/* npm packages that ship SPM packages; for
/// `tauri` they are official Tauri v2 Rust crates with their JS bindings.
struct FrameworkDevicePlugin: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let summary: String
    let npmPackage: String?
    let requiredPermissions: [AppPermission]
    let jsExample: String
    /// Rust crate for Tauri v2 plugins (nil for every other framework).
    let rustCrate: String?
    /// Cargo version requirement for the Rust crate (nil for every other
    /// framework). Some Tauri plugins are published outside the 2.x line.
    let rustCrateVersion: String?
    /// Tauri permission identifiers written into the capability file.
    let tauriPermissions: [String]
    /// Extra Cargo features for the crate (e.g. `sqlite` for tauri-plugin-sql).
    var cargoFeatures: [String]? = nil
    /// `mobile` puts the Cargo dependency under a mobile-only target section.
    var cargoTarget: String? = nil
    /// Optional caveat (for example “untested on iOS”).
    var platformNote: String? = nil
}

// MARK: - Framework plugin definition

struct FrameworkPlugin: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    /// Compact label shown next to a project in the library and recent list.
    let badgeTitle: String
    let tagline: String
    let summary: String
    /// SF Symbol shown in project rows, the wizard and Settings. New framework
    /// plugins only need to set this and `badgeTitle`; every project badge,
    /// picker and settings row reads them from the catalog automatically.
    let iconName: String
    let devicePlugins: [FrameworkDevicePlugin]
    let requiresNodeMajor: Int?
    let requiresXcodeMajor: Int?
    let minimumIOS: String

    var isWebFramework: Bool { FrameworkSupport.isWebFramework(id) }
}

// MARK: - Built-in framework catalog

enum FrameworkCatalog {
    static let webview = FrameworkPlugin(
        id: "webview",
        name: "Vanilla WebView — Zero Dependency",
        badgeTitle: "WebView",
        tagline: "HTML / CSS / JavaScript in WKWebView",
        summary: "Build the whole UI in modern HTML5, CSS3 and JavaScript inside www/ and host it in Apple's built-in WKWebView with a tiny native bridge. No external tools or packages — ideal for instant smoke tests and prototypes.",
        iconName: "safari.fill",
        devicePlugins: [
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "Light, medium, heavy, success, warning and error feedback through UIKit feedback generators.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"haptics\", style: \"light\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "share", name: "Share sheet", summary: "Share text, links or files with the system UIActivityViewController sheet.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"share\", text: \"Hello\", url: \"https://example.com\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "device-info", name: "Device info", summary: "Read device name, model, iOS version and a stable per-install identifier.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"deviceInfo\", requestId: \"info-1\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "clipboard", name: "Clipboard", summary: "Copy text to and read text from UIPasteboard.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"clipboard\", operation: \"read\", requestId: \"clip-1\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: [])
        ],
        requiresNodeMajor: nil,
        requiresXcodeMajor: nil,
        minimumIOS: "15.0"
    )

    static let capacitor = FrameworkPlugin(
        id: "capacitor",
        name: "Capacitor — Web / HTML / JS",
        badgeTitle: "Capacitor",
        tagline: "Ionic Capacitor 9 with native device plugins",
        summary: "Build the app in HTML/CSS/JavaScript and wrap it with Ionic Capacitor 9 using Swift Package Manager. Select official @capacitor/* device plugins per app; each plugin adds its npm package, SPM product and required Info.plist privacy keys automatically.",
        iconName: "square.stack.3d.up.fill",
        devicePlugins: [
            FrameworkDevicePlugin(id: "camera", name: "Camera", summary: "@capacitor/camera — take photos or pick from the photo library. Adds Camera, Photo Library and Save-to-Photos Info.plist keys.", npmPackage: "@capacitor/camera", requiredPermissions: [.camera, .photoLibrary, .photoLibraryAdd], jsExample: "await Capacitor.Plugins.Camera.getPhoto({ quality: 90, resultType: \"uri\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "geolocation", name: "Geolocation", summary: "@capacitor/geolocation — current position and watch location. Adds Location When In Use Info.plist key.", npmPackage: "@capacitor/geolocation", requiredPermissions: [.locationWhenInUse], jsExample: "await Capacitor.Plugins.Geolocation.getCurrentPosition();", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "@capacitor/haptics — impact and notification haptic feedback.", npmPackage: "@capacitor/haptics", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Haptics.impact({ style: \"MEDIUM\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "filesystem", name: "Filesystem", summary: "@capacitor/filesystem — read and write files in app storage.", npmPackage: "@capacitor/filesystem", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Filesystem.writeFile({ path: \"notes/a.txt\", data: \"Hello\", directory: \"DATA\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "preferences", name: "Preferences", summary: "@capacitor/preferences — small key/value storage that persists across launches.", npmPackage: "@capacitor/preferences", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Preferences.set({ key: \"theme\", value: \"dark\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "share", name: "Share", summary: "@capacitor/share — native share sheet for text and links.", npmPackage: "@capacitor/share", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Share.share({ title: \"Hello\", text: \"From my app\" });", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "local-notifications", name: "Local notifications", summary: "@capacitor/local-notifications — schedule local reminders; asks notification permission at runtime (no Info.plist key).", npmPackage: "@capacitor/local-notifications", requiredPermissions: [], jsExample: "await Capacitor.Plugins.LocalNotifications.requestPermissions();", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: [])
        ],
        requiresNodeMajor: 24,
        requiresXcodeMajor: 27,
        minimumIOS: "16.0"
    )

    /// Tauri v2 — a `WKWebView` frontend in `dist/` plus a Rust core in
    /// `src-tauri/` compiled by Cargo and linked into the app.
    static let tauri = FrameworkPlugin(
        id: "tauri",
        name: "Tauri v2 — Rust Core + Web UI",
        badgeTitle: "Tauri",
        tagline: "Tauri v2 with a Rust core and per-app native plugins",
        summary: "Build a lightweight native iOS app with Tauri v2: the UI lives in dist/ as plain HTML/CSS/JS inside a WKWebView, and the native logic lives in src-tauri/ as a Rust core compiled by Cargo. Select official Tauri v2 device plugins per app; each plugin adds its Rust crate, JS bindings, capability permissions and required Info.plist privacy keys automatically.",
        iconName: "gearshape.2.fill",
        devicePlugins: tauriDevicePlugins(),
        requiresNodeMajor: nil,
        requiresXcodeMajor: 27,
        minimumIOS: "16.0"
    )

    /// Bundled plugin manifests (`App/Resources/TauriPlugins.bundle/<id>/`)
    /// when the app bundle ships them; the built-in seven-plugin list stays as
    /// the fallback for contexts without the bundle (unit-test binaries).
    private static func tauriDevicePlugins() -> [FrameworkDevicePlugin] {
        let bundled = TauriPluginCatalog.frameworkDevicePlugins()
        return bundled.isEmpty ? tauriFallbackDevicePlugins : bundled
    }

    /// The original built-in Tauri plugin list, used when the bundle is absent.
    private static var tauriFallbackDevicePlugins: [FrameworkDevicePlugin] {
        [
            FrameworkDevicePlugin(id: "camera", name: "Camera", summary: "tauri-plugin-nativecamera — live camera preview and photo capture on iOS and Android. Adds Camera, Photo Library and Save-to-Photos Info.plist keys.", npmPackage: "@tauri-apps/plugin-camera", requiredPermissions: [.camera, .photoLibrary, .photoLibraryAdd], jsExample: "const photo = await invoke('plugin:nativecamera|take_picture');", rustCrate: "tauri-plugin-nativecamera", rustCrateVersion: "0.1", tauriPermissions: ["nativecamera:default", "nativecamera:allow-start-preview", "nativecamera:allow-stop-preview", "nativecamera:allow-take-picture"]),
            FrameworkDevicePlugin(id: "geolocation", name: "Geolocation", summary: "tauri-plugin-geolocation — current position and watch location. Adds Location When In Use Info.plist key.", npmPackage: "@tauri-apps/plugin-geolocation", requiredPermissions: [.locationWhenInUse], jsExample: "const position = await invoke('plugin:geolocation|get_current_position');", rustCrate: "tauri-plugin-geolocation", rustCrateVersion: "2", tauriPermissions: ["geolocation:default", "geolocation:allow-get-current-position", "geolocation:allow-request-permissions", "geolocation:allow-watch-position"]),
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "tauri-plugin-haptics — impact and notification haptic feedback.", npmPackage: "@tauri-apps/plugin-haptics", requiredPermissions: [], jsExample: "await invoke('plugin:haptics|impact', { style: 'Medium' });", rustCrate: "tauri-plugin-haptics", rustCrateVersion: "2", tauriPermissions: ["haptics:default", "haptics:allow-impact-feedback", "haptics:allow-notification-feedback"]),
            FrameworkDevicePlugin(id: "filesystem", name: "Filesystem", summary: "tauri-plugin-fs — read and write files in the app's storage.", npmPackage: "@tauri-apps/plugin-fs", requiredPermissions: [], jsExample: "await invoke('plugin:fs|write_text_file', { path: 'notes/a.txt', contents: 'Hello' });", rustCrate: "tauri-plugin-fs", rustCrateVersion: "2", tauriPermissions: ["fs:default", "fs:allow-read-file", "fs:allow-write-text-file", "fs:allow-exists", "fs:allow-mkdir", "fs:allow-remove", "fs:allow-read-dir"]),
            FrameworkDevicePlugin(id: "notifications", name: "Notifications", summary: "tauri-plugin-notification — send native notifications; asks permission at runtime (no Info.plist key).", npmPackage: "@tauri-apps/plugin-notification", requiredPermissions: [], jsExample: "await invoke('plugin:notification|is_permission_granted');", rustCrate: "tauri-plugin-notification", rustCrateVersion: "2", tauriPermissions: ["notification:default", "notification:allow-is-permission-granted", "notification:allow-request-permission", "notification:allow-notify"]),
            FrameworkDevicePlugin(id: "share", name: "Share", summary: "tauri-plugin-share — native share sheet for text, links and files.", npmPackage: "@tauri-apps/plugin-share", requiredPermissions: [], jsExample: "await invoke('plugin:share|share_text', { text: 'Hello from my app' });", rustCrate: "tauri-plugin-share", rustCrateVersion: "2", tauriPermissions: ["share:default", "share:allow-share-file"]),
            FrameworkDevicePlugin(id: "biometrics", name: "Biometrics", summary: "tauri-plugin-biometric — Face ID / Touch ID authentication. Adds Face ID Info.plist key.", npmPackage: "@tauri-apps/plugin-biometric", requiredPermissions: [.faceID], jsExample: "const result = await invoke('plugin:biometric|authenticate');", rustCrate: "tauri-plugin-biometric", rustCrateVersion: "2", tauriPermissions: ["biometric:default", "biometric:allow-authenticate"])
        ]
    }

    /// Godot 4 — a native game/app runtime whose project (GDScript, scenes,
    /// resources) lives in `godot/` and exports its own Xcode project into
    /// `ios-export/` with the Godot iOS export templates.
    static let godot4 = FrameworkPlugin(
        id: "godot4",
        name: "Godot 4 — GDScript & Scene Engine",
        badgeTitle: "Godot 4",
        tagline: "Godot 4 iOS app with GDScript 2.0 and scenes",
        summary: "Build the app as a Godot 4 project in godot/ using GDScript 2.0 (.gd), scenes (.tscn), resources (.tres) and project.godot. Godot projects here are always iOS apps for iPhone/iPad — only the iOS export preset is generated and built, never Android, web or desktop presets. The app writes a mobile-ready project (portrait 393×852, canvas_items stretch, touch emulation), the iOS export preset and starter scene/script; builds run `godot --headless --export` into ios-export/<App>.xcodeproj and then xcodebuild. Requires Godot 4.3+ and the iOS export templates. Project settings must enable Rendering → Textures → VRAM Compression → Import ETC2 ASTC (textures/vram_compression/import_etc2_astc=true under [rendering]) and use pointing/emulate_touch_from_mouse=true under [input_devices].",
        iconName: "gamecontroller.fill",
        devicePlugins: [
            FrameworkDevicePlugin(id: "game-center", name: "Game Center", summary: "Game Center leaderboards and achievements through the iOS Game Center singleton. Adds the Game Center export flag and NSGKFriendListUsageDescription when friend lists are needed.", npmPackage: nil, requiredPermissions: [], jsExample: "if Engine.has_singleton(\"GameCenter\"):\n    var gc = Engine.get_singleton(\"GameCenter\")\n    gc.authenticate()", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "Handheld vibration feedback with Input.vibrate_handheld (real devices only). No Info.plist key required.", npmPackage: nil, requiredPermissions: [], jsExample: "Input.vibrate_handheld(80)", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "camera", name: "Camera", summary: "Camera capture / photo library access. Adds Camera, Photo Library and Save-to-Photos privacy keys to the iOS export preset.", npmPackage: nil, requiredPermissions: [.camera, .photoLibrary, .photoLibraryAdd], jsExample: "# Use the CameraFeed / CameraServer API with camera usage enabled in the iOS export preset.", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "in-app-purchase", name: "In-App Purchase", summary: "StoreKit in-app purchases through the iOS In-App Purchase plugin/export flag. No Info.plist key required.", npmPackage: nil, requiredPermissions: [], jsExample: "# Enable the In-App Purchase export flag and use the iOS StoreKit plugin.", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "push-notifications", name: "Push Notifications", summary: "Remote/local notifications through the iOS notification plugin. No Info.plist usage key; asks permission at runtime.", npmPackage: nil, requiredPermissions: [.notifications], jsExample: "OS.request_permissions()", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: []),
            FrameworkDevicePlugin(id: "microphone", name: "Microphone", summary: "Record audio with AudioStreamMicrophone / AudioEffectCapture. Adds NSMicrophoneUsageDescription to the iOS export preset.", npmPackage: nil, requiredPermissions: [.microphone], jsExample: "var mic = AudioStreamMicrophone.new()\n# Assign it to an AudioStreamPlayer and call play().", rustCrate: nil, rustCrateVersion: nil, tauriPermissions: [])
        ],
        requiresNodeMajor: nil,
        requiresXcodeMajor: 16,
        minimumIOS: "15.0"
    )

    static let all: [FrameworkPlugin] = [webview, capacitor, tauri, godot4]

    static func plugin(id: String?) -> FrameworkPlugin? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    static func devicePlugin(frameworkID: String?, devicePluginID: String) -> FrameworkDevicePlugin? {
        plugin(id: frameworkID)?.devicePlugins.first { $0.id == devicePluginID }
    }
}

// MARK: - SQLite persistence (all plugins off by default)

enum FrameworkPluginStore {
    static let enabledStorageKey = "framework.plugins.enabled.v1"

    static func allPlugins() -> [FrameworkPlugin] { FrameworkCatalog.all }

    static func enabledIDs() -> Set<String> {
        guard let data = SettingsDatabase.data(forKey: enabledStorageKey),
              let raw = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        let valid = Set(FrameworkCatalog.all.map(\.id))
        return Set(raw.filter { valid.contains($0) })
    }

    static func enabledPlugins() -> [FrameworkPlugin] {
        let enabled = enabledIDs()
        return FrameworkCatalog.all.filter { enabled.contains($0.id) }
    }

    static func isEnabled(_ id: String) -> Bool { enabledIDs().contains(id) }

    @discardableResult
    static func setEnabled(_ enabled: Bool, for id: String) -> Bool {
        guard FrameworkCatalog.plugin(id: id) != nil else { return false }
        var ids = enabledIDs()
        if enabled { ids.insert(id) } else { ids.remove(id) }
        return save(ids)
    }

    @discardableResult
    static func save(_ ids: Set<String>) -> Bool {
        let sorted = ids.filter { FrameworkCatalog.plugin(id: $0) != nil }.sorted()
        guard let data = try? JSONEncoder().encode(sorted) else { return false }
        return SettingsDatabase.set(data, forKey: enabledStorageKey)
    }

    static func doctorLines() -> [String] {
        let enabled = enabledPlugins()
        let available = FrameworkCatalog.all.map(\.id)
        var lines: [String] = []
        lines.append("Enabled: \(enabled.isEmpty ? "none (off by default)" : enabled.map(\.name).joined(separator: ", "))")
        lines.append("Built-in: \(available.joined(separator: ", "))")
        return lines
    }
}

// MARK: - Requirements

struct FrameworkRequirement: Identifiable, Equatable {
    enum Remedy: Equatable {
        /// Downloads a private Node.js 24+ runtime into
        /// ~/Library/Application Support/iOS Build Assistant/Frameworks/node
        /// (no admin rights, removable in Settings → Frameworks).
        case installManagedNode
        /// Downloads a private Rust toolchain (rustup, cargo, the stable
        /// toolchain, the iOS targets and tauri-cli) into
        /// ~/Library/Application Support/iOS Build Assistant/Frameworks/rust
        /// (no admin rights, removable in Settings → Frameworks).
        case installManagedRust
        case openURL(String)

        var buttonTitle: String {
            switch self {
            case .installManagedNode: return "Install"
            case .installManagedRust: return "Install"
            case .openURL: return "Open Download Page"
            }
        }
    }

    let id: String
    let title: String
    let detail: String
    let satisfied: Bool
    let remedy: Remedy?

    var shortLabel: String { satisfied ? "OK" : "Missing" }
}

struct FrameworkRequirementReport: Equatable {
    let frameworkID: String?
    let items: [FrameworkRequirement]

    var ready: Bool { items.allSatisfy(\.satisfied) }
    var missing: [FrameworkRequirement] { items.filter { !$0.satisfied } }

    var summaryText: String {
        if items.isEmpty { return "No framework selected." }
        if ready { return items.map { "\($0.title): \($0.detail)" }.joined(separator: " · ") }
        return "Missing: " + missing.map { "\($0.title) (\($0.detail))" }.joined(separator: "; ")
    }

    var doctorText: String {
        items.map { "• [\($0.satisfied ? "OK" : "Missing")] \($0.title): \($0.detail)" }.joined(separator: "\n")
    }
}

/// Live progress of a framework install action — the private Node.js runtime
/// for Capacitor or the private Rust toolchain for Tauri. The install
/// buttons show it as a determinate progress bar with the current step, so
/// the user always sees what the app is doing while a download, a toolchain
/// install or a `cargo install` is running.
struct FrameworkInstallProgress: Equatable, Sendable {
    /// Overall completion, 0…1.
    var fraction: Double
    /// Short description of the step that is running right now.
    var phase: String
    /// Framework the install belongs to (`capacitor` or `tauri`).
    var frameworkID: String

    /// Clamped fraction, so a bar never overshoots.
    var clampedFraction: Double { min(max(fraction, 0), 1) }
    var percent: Int { Int((clampedFraction * 100).rounded()) }
    var percentText: String { "\(percent) %" }
    var isFinished: Bool { clampedFraction >= 1 }
}

enum FrameworkRequirements {
    static let nodeMinimumMajor = 24
    static let nodeDownloadURL = "https://nodejs.org/en/download"
    static let xcodeStoreURL = "itmsapps://itunes.apple.com/app/id497799835"

    /// Finds an executable in the standard tool locations first so the app
    /// launched from Finder does not depend on the user's interactive PATH.
    static func resolveExecutable(_ name: String) -> String? {
        let fm = FileManager.default
        let candidates: [String]
        if name.hasPrefix("/") {
            candidates = [name]
        } else {
            var list: [String] = []
            if name == "node" || name == "npm" || name == "npx" {
                list.append(managedNodeDirectory().appendingPathComponent("bin/\(name)").path)
            }
            list += [
                "/opt/homebrew/bin/\(name)",
                "/usr/local/bin/\(name)",
                "/usr/bin/\(name)",
                "/bin/\(name)"
            ]
            candidates = list
        }
        for path in candidates where fm.isExecutableFile(atPath: path) { return path }
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in envPaths {
            let path = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: path) { return path }
        }
        if let resolved = ExternalAgentRunner.resolveExecutable(name), fm.isExecutableFile(atPath: resolved) {
            return resolved
        }
        return nil
    }

    /// Directories to prepend to PATH when running Node/npm/npx from the app.
    /// The managed Node.js runtime's `npm`/`npx` are symlinks to JS files with
    /// `#!/usr/bin/env node`; a macOS app launched from Finder has a minimal
    /// PATH without node, so npm must be launched with its sibling node directory
    /// (and any configured Node directory) on PATH.
    static func toolSearchPaths() -> [String] {
        var dirs: [String] = []
        let fm = FileManager.default
        var candidates: [String] = [managedNodeDirectory().appendingPathComponent("bin", isDirectory: true).path]
        if let node = nodeExecutable() {
            candidates.insert((node as NSString).deletingLastPathComponent, at: 0)
        }
        for dir in candidates where !dirs.contains(dir) && fm.fileExists(atPath: dir) {
            dirs.append(dir)
        }
        return dirs
    }

    /// Process environment with the framework tool directories on PATH.
    static func environmentWithToolchain(_ base: [String: String]? = nil) -> [String: String] {
        var environment = base ?? ProcessInfo.processInfo.environment
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let existing = inherited.split(separator: ":").map(String.init)
        var parts = toolSearchPaths().filter { !existing.contains($0) }
        parts += existing
        environment["PATH"] = parts.joined(separator: ":")
        return environment
    }

    static func homebrewPath() -> String? {
        let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func commandOutput(executable: String, arguments: [String], timeout: TimeInterval = 10, environment: [String: String]? = nil) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.environment = environment ?? environmentWithToolchain()
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.03) }
        if process.isRunning { process.terminate(); return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func versionString(_ text: String?) -> String? {
        guard let text else { return nil }
        if let range = text.range(of: #"\d+(?:\.\d+)+"#, options: .regularExpression) {
            return String(text[range])
        }
        return nil
    }

    static func majorVersion(_ version: String) -> Int? {
        Int(version.split(separator: ".").first ?? "")
    }

    static func nodeExecutable() -> String? { resolveExecutable("node") }
    static func npmExecutable() -> String? {
        if let node = nodeExecutable() {
            let sibling = (node as NSString).deletingLastPathComponent + "/npm"
            if FileManager.default.isExecutableFile(atPath: sibling) { return sibling }
        }
        return resolveExecutable("npm")
    }

    static func nodeVersion() -> String? {
        guard let path = nodeExecutable() else { return nil }
        return versionString(commandOutput(executable: path, arguments: ["--version"]))
    }

    static func npmVersion() -> String? {
        guard let path = npmExecutable() else { return nil }
        return versionString(commandOutput(executable: path, arguments: ["--version"]))
    }

    static func xcodeVersion() -> String? {
        let path = "/usr/bin/xcodebuild"
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        guard let output = commandOutput(executable: path, arguments: ["-version"]) else { return nil }
        let first = output.components(separatedBy: .newlines).first ?? ""
        guard first.hasPrefix("Xcode ") else { return nil }
        return String(first.dropFirst("Xcode ".count)).trimmingCharacters(in: .whitespaces)
    }

    private static func iosMajor(_ minimum: String) -> Int? {
        Int(minimum.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".").first ?? "")
    }

    static func check(frameworkID: String?, minimumIOS: String? = nil) -> FrameworkRequirementReport {
        guard let id = frameworkID, let plugin = FrameworkCatalog.plugin(id: id) else {
            return FrameworkRequirementReport(frameworkID: frameworkID, items: [])
        }
        if plugin.id == "webview" {
            return FrameworkRequirementReport(frameworkID: id, items: [
                FrameworkRequirement(
                    id: "webview-webkit",
                    title: "WebKit",
                    detail: "No extra tools required — uses Apple's bundled WKWebView",
                    satisfied: true,
                    remedy: nil
                )
            ])
        }
        if plugin.id == FrameworkSupport.tauriID {
            return tauriRequirements(frameworkID: id, minimumIOS: minimumIOS)
        }
        if plugin.id == FrameworkSupport.godotID {
            return godotRequirements(frameworkID: id, minimumIOS: minimumIOS)
        }
        var items: [FrameworkRequirement] = []
        let nodeRemedy: FrameworkRequirement.Remedy? = .installManagedNode

        // Node.js major version
        let nodeActual = nodeVersion()
        let nodeMajor = nodeActual.flatMap(majorVersion)
        let requiredNode = plugin.requiresNodeMajor ?? nodeMinimumMajor
        if let nodeActual, let nodeMajor, nodeMajor >= requiredNode {
            items.append(FrameworkRequirement(id: "node", title: "Node.js", detail: "\(nodeActual) (requires \(requiredNode)+)", satisfied: true, remedy: nil))
        } else if let nodeActual {
            items.append(FrameworkRequirement(id: "node", title: "Node.js", detail: "\(nodeActual) found · \(plugin.name) requires Node.js \(requiredNode)+ · install a private runtime in ~/Library/Application Support/iOS Build Assistant/Frameworks/node", satisfied: false, remedy: nodeRemedy))
        } else {
            items.append(FrameworkRequirement(id: "node", title: "Node.js", detail: "Not installed · requires Node.js \(requiredNode)+ · installs privately in ~/Library/Application Support/iOS Build Assistant/Frameworks/node (easy to remove)", satisfied: false, remedy: nodeRemedy))
        }

        // npm
        if let npm = npmVersion() {
            items.append(FrameworkRequirement(id: "npm", title: "npm", detail: "\(npm)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "npm", title: "npm", detail: "Not found · installs with the private Node.js \(requiredNode)+ runtime", satisfied: false, remedy: nodeRemedy))
        }

        // Xcode major
        let xcodeActual = xcodeVersion()
        let requiredXcode = plugin.requiresXcodeMajor ?? 27
        if let xcodeActual, let major = majorVersion(xcodeActual), major >= requiredXcode {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) (requires \(requiredXcode)+)", satisfied: true, remedy: nil))
        } else if let xcodeActual {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) found · \(plugin.name) requires Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        } else {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "Not selected · requires Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        }

        // Minimum iOS deployment target
        if let minimumIOS, let pluginMin = iosMajor(plugin.minimumIOS), let chosen = iosMajor(minimumIOS), chosen < pluginMin {
            items.append(FrameworkRequirement(id: "ios-minimum", title: "Minimum iOS", detail: "iOS \(minimumIOS) selected · \(plugin.name) requires iOS \(plugin.minimumIOS)+", satisfied: false, remedy: nil))
        }

        return FrameworkRequirementReport(frameworkID: id, items: items)
    }

    /// Requirement checklist for Tauri v2: a private Rust toolchain with
    /// the two iOS targets, the private `tauri-cli` and Xcode.
    private static func tauriRequirements(frameworkID: String, minimumIOS: String?) -> FrameworkRequirementReport {
        var items: [FrameworkRequirement] = []
        let rustRemedy: FrameworkRequirement.Remedy? = .installManagedRust

        if let rustc = TauriToolchain.rustcVersion() {
            items.append(FrameworkRequirement(id: "rust", title: "Rust", detail: "\(rustc) (private toolchain)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "rust", title: "Rust", detail: "Not installed · Tauri v2 needs a Rust toolchain · installs privately in ~/Library/Application Support/iOS Build Assistant/Frameworks/rust (easy to remove)", satisfied: false, remedy: rustRemedy))
        }

        if let cargo = TauriToolchain.cargoVersion() {
            items.append(FrameworkRequirement(id: "cargo", title: "Cargo", detail: "\(cargo)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "cargo", title: "Cargo", detail: "Not found · installs with the private Rust toolchain", satisfied: false, remedy: rustRemedy))
        }

        let missing = TauriToolchain.missingTargets()
        if missing.isEmpty {
            items.append(FrameworkRequirement(id: "rust-targets", title: "iOS targets", detail: TauriToolchain.requiredTargets.joined(separator: ", "), satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "rust-targets", title: "iOS targets", detail: "Missing \(missing.joined(separator: ", ")) · installs with the private Rust toolchain", satisfied: false, remedy: rustRemedy))
        }

        if let cli = TauriToolchain.tauriCLIVersion() {
            items.append(FrameworkRequirement(id: "tauri-cli", title: "tauri-cli", detail: "\(cli)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "tauri-cli", title: "tauri-cli", detail: "Not found · installs with the private Rust toolchain", satisfied: false, remedy: rustRemedy))
        }

        // The `llvm-tools` component is what exports the Swift symbols of the
        // native device plugins on Xcode 27. Without it a plugin that has a
        // Swift side (Camera) fails to link with an undefined symbol.
        if TauriToolchain.hasLLVMTools() {
            items.append(FrameworkRequirement(id: "llvm-tools", title: "llvm-tools", detail: "Installed (exports the Swift plugin symbols)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(id: "llvm-tools", title: "llvm-tools", detail: "Missing · Tauri device plugins with a Swift side (Camera) cannot link without it · installs with the private Rust toolchain", satisfied: false, remedy: rustRemedy))
        }

        let xcodeActual = xcodeVersion()
        let requiredXcode = 27
        if let xcodeActual, let major = majorVersion(xcodeActual), major >= requiredXcode {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) (requires \(requiredXcode)+)", satisfied: true, remedy: nil))
        } else if let xcodeActual {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) found · Tauri v2 requires Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        } else {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "Not selected · requires Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        }

        if let minimumIOS, let pluginMin = iosMajor("16.0"), let chosen = iosMajor(minimumIOS), chosen < pluginMin {
            items.append(FrameworkRequirement(id: "ios-minimum", title: "Minimum iOS", detail: "iOS \(minimumIOS) selected · Tauri v2 requires iOS 16.0+", satisfied: false, remedy: nil))
        }

        return FrameworkRequirementReport(frameworkID: frameworkID, items: items)
    }

    /// Requirement checklist for Godot 4: the `godot` binary and the iOS export
    /// templates (`~/Library/Application Support/Godot/export_templates/<version>.stable/ios.zip`),
    /// plus Xcode and the minimum iOS version.
    private static func godotRequirements(frameworkID: String, minimumIOS: String?) -> FrameworkRequirementReport {
        var items: [FrameworkRequirement] = []
        if let binary = GodotToolchain.binaryPath() {
            let version = GodotToolchain.version(binary: binary) ?? "version unknown"
            items.append(FrameworkRequirement(id: "godot-binary", title: "Godot 4", detail: "\(version) at \(binary)", satisfied: true, remedy: nil))
        } else {
            items.append(FrameworkRequirement(
                id: "godot-binary",
                title: "Godot 4",
                detail: "Not found · install Godot 4.3+ (Standard edition) into /Applications/Godot.app or with `brew install --cask godot`",
                satisfied: false,
                remedy: .openURL(GodotToolchain.downloadURL)
            ))
        }
        let version = GodotToolchain.binaryPath().flatMap { GodotToolchain.version(binary: $0) }
        if let template = GodotToolchain.iosExportTemplates(version: version) {
            items.append(FrameworkRequirement(id: "godot-ios-templates", title: "Godot iOS export templates", detail: "Installed at \(template.deletingLastPathComponent().path)", satisfied: true, remedy: nil))
        } else {
            let expected = version.map { "~/Library/Application Support/Godot/export_templates/\($0).stable/ios.zip" }
                ?? "~/Library/Application Support/Godot/export_templates/<version>.stable/ios.zip"
            items.append(FrameworkRequirement(
                id: "godot-ios-templates",
                title: "Godot iOS export templates",
                detail: "Missing · open Godot → Editor → Manage Export Templates → Download and Install (expected \(expected), or an ios.xcframework/ios.zip template folder)",
                satisfied: false,
                remedy: .openURL(GodotToolchain.exportTemplateGuideURL)
            ))
        }
        let xcodeActual = xcodeVersion()
        let requiredXcode = 16
        if let xcodeActual, let major = majorVersion(xcodeActual), major >= requiredXcode {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) (requires \(requiredXcode)+)", satisfied: true, remedy: nil))
        } else if let xcodeActual {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "\(xcodeActual) found · Godot 4 iOS exports require Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        } else {
            items.append(FrameworkRequirement(id: "xcode", title: "Xcode", detail: "Not selected · requires Xcode \(requiredXcode)+", satisfied: false, remedy: .openURL(xcodeStoreURL)))
        }
        if let minimumIOS, let pluginMin = iosMajor("15.0"), let chosen = iosMajor(minimumIOS), chosen < pluginMin {
            items.append(FrameworkRequirement(id: "ios-minimum", title: "Minimum iOS", detail: "iOS \(minimumIOS) selected · Godot 4 requires iOS 15.0+", satisfied: false, remedy: nil))
        }
        return FrameworkRequirementReport(frameworkID: frameworkID, items: items)
    }

    // MARK: Cached, non-blocking requirement checks

    /// Cached requirement reports, so opening a settings pane or a project
    /// never spawns toolchain probes on the main thread. The cache is
    /// invalidated explicitly (Recheck, an install, a build).
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var reportCache: [String: FrameworkRequirementReport] = [:]

    /// Cache key for a framework's requirement report.
    private static func cacheKey(frameworkID: String?, minimumIOS: String?) -> String {
        "\(frameworkID ?? "")|\(minimumIOS ?? "")"
    }

    /// Returns the cached report for a framework without running any
    /// toolchain probes. Returns nil when nothing is cached yet.
    static func cachedReport(frameworkID: String?, minimumIOS: String? = nil) -> FrameworkRequirementReport? {
        let key = cacheKey(frameworkID: frameworkID, minimumIOS: minimumIOS)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return reportCache[key]
    }

    /// Stores a report in the cache.
    static func storeCachedReport(_ report: FrameworkRequirementReport, frameworkID: String?, minimumIOS: String? = nil) {
        let key = cacheKey(frameworkID: frameworkID, minimumIOS: minimumIOS)
        cacheLock.lock()
        reportCache[key] = report
        cacheLock.unlock()
    }

    /// Drops every cached requirement report. Called after an install, a
    /// framework toggle or a manual Recheck so the next read is fresh.
    static func invalidateRequirementCache() {
        cacheLock.lock()
        reportCache.removeAll()
        cacheLock.unlock()
    }

    /// Runs the requirement check off the main thread and caches the result.
    /// Every toolchain probe (node, npm, xcodebuild, rustc, cargo, rustup,
    /// tauri-cli) runs in a subprocess, so this must never be called while
    /// drawing a view — that is what makes the UI stutter when a framework is
    /// activated.
    static func checkAsync(frameworkID: String?, minimumIOS: String? = nil) async -> FrameworkRequirementReport {
        let report = await Task.detached(priority: .userInitiated) {
            let result = check(frameworkID: frameworkID, minimumIOS: minimumIOS)
            storeCachedReport(result, frameworkID: frameworkID, minimumIOS: minimumIOS)
            return result
        }.value
        return report
    }

    // MARK: Managed user-library runtimes

    /// All downloadable framework runtimes live in the user's Library folder so
    /// nothing is installed system-wide and deinstallation is one folder delete.
    static func managedFrameworksRoot() -> URL {
        if let override = ProcessInfo.processInfo.environment["IOSBA_FRAMEWORKS_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("iOS Build Assistant", isDirectory: true)
            .appendingPathComponent("Frameworks", isDirectory: true)
    }

    static func managedNodeDirectory() -> URL {
        managedFrameworksRoot().appendingPathComponent("node", isDirectory: true)
    }

    static func managedNodeExecutable() -> String? {
        let candidate = managedNodeDirectory().appendingPathComponent("bin/node").path
        return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
    }

    static func isUsingManagedNode() -> Bool {
        guard let node = nodeExecutable() else { return false }
        return node.hasPrefix(managedNodeDirectory().path)
    }

    static func removeManagedNode() -> Bool {
        let fm = FileManager.default
        let dir = managedNodeDirectory()
        guard fm.fileExists(atPath: dir.path) else { return false }
        do {
            try fm.removeItem(at: dir)
            return true
        } catch { return false }
    }

    /// Deletes the local Capacitor framework runtime files installed under
    /// ~/Library/Application Support/iOS Build Assistant/Frameworks (the private
    /// Node.js runtime and any npm cache). The private Rust toolchain in
    /// `Frameworks/rust` belongs to Tauri and has its own removal button, so
    /// it is moved aside and restored afterwards. Project node_modules folders
    /// on disk are never touched. Returns the bytes removed.
    @discardableResult
    static func removeManagedCapacitorRuntime() -> Int64 {
        let fm = FileManager.default
        let root = managedFrameworksRoot()
        guard fm.fileExists(atPath: root.path) else { return 0 }
        var bytes: Int64 = 0
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                // The private Rust toolchain has its own removal button.
                if url.path.hasPrefix(TauriToolchain.managedRoot().path) { continue }
                if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                    bytes += Int64(values.fileSize ?? 0)
                }
            }
        }
        // Move the private Rust toolchain aside so it survives the cleanup.
        let rustRoot = TauriToolchain.managedRoot()
        let rustStash = fm.temporaryDirectory.appendingPathComponent("iosba-rust-stash-\(UUID().uuidString)", isDirectory: true)
        let rustExists = fm.fileExists(atPath: rustRoot.path)
        if rustExists {
            try? fm.moveItem(at: rustRoot, to: rustStash)
        }
        do {
            try fm.removeItem(at: root)
        } catch {
            // Fall back to removing the private Node.js runtime if anything in
            // the root could not be removed.
            if rustExists { try? fm.moveItem(at: rustStash, to: rustRoot) }
            return removeManagedNode() ? bytes : 0
        }
        if rustExists {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.moveItem(at: rustStash, to: rustRoot)
        }
        return bytes
    }

    /// Runs an explicit install/download action while streaming output and
    /// live progress. The UI always calls this from a user-pressed button;
    /// nothing installs silently.
    static func runInstall(
        _ remedy: FrameworkRequirement.Remedy?,
        onOutput: @escaping @MainActor (String) -> Void,
        onProgress: @escaping @MainActor (FrameworkInstallProgress) -> Void = { _ in },
        completion: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        guard let remedy else { Task { @MainActor in completion(false) }; return }
        switch remedy {
        case .openURL(let string):
            Task { @MainActor in
                var opened = false
                if let url = URL(string: string) { opened = NSWorkspace.shared.open(url) }
                onOutput(opened ? "Opened \(string) in the default browser." : "Could not open \(string).")
                completion(opened)
            }
        case .installManagedNode:
            Task.detached(priority: .userInitiated) {
                await MainActor.run { FrameworkInstallCenter.shared.begin(frameworkID: FrameworkSupport.capacitorID) }
                let ok = await installManagedNode(onOutput: { line in
                    onOutput(line)
                    FrameworkInstallCenter.shared.appendLine(line)
                }, onProgress: { progress in
                    onProgress(progress)
                    FrameworkInstallCenter.shared.update(progress)
                })
                await MainActor.run {
                    completion(ok)
                    FrameworkInstallCenter.shared.finish(success: ok)
                }
            }
        case .installManagedRust:
            Task.detached(priority: .userInitiated) {
                await MainActor.run { FrameworkInstallCenter.shared.begin(frameworkID: FrameworkSupport.tauriID) }
                let outcome = await TauriToolchain.install(onOutput: { line in
                    onOutput(line)
                    FrameworkInstallCenter.shared.appendLine(line)
                }, onProgress: { progress in
                    onProgress(progress)
                    FrameworkInstallCenter.shared.update(progress)
                })
                await MainActor.run {
                    completion(outcome.success)
                    FrameworkInstallCenter.shared.finish(success: outcome.success)
                }
            }
        }
    }

    private static func runProcessStreaming(executable: String, arguments: [String], onOutput: @escaping @MainActor (String) -> Void) async -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        process.environment = env
        do { try process.run() } catch {
            await onOutput("Could not start \(executable): \(error.localizedDescription)")
            return 127
        }
        var buffer = Data()
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                buffer.removeSubrange(...newline)
                if !line.isEmpty { await onOutput(line) }
            }
        }
        if !buffer.isEmpty {
            let line = String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { await onOutput(line) }
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Downloads `url` to `destination` while reporting 0…1 byte progress.
    /// Used for the Node.js runtime so the Capacitor install shows a real
    /// progress bar instead of a frozen label.
    static func downloadFile(
        from url: URL,
        to destination: URL,
        onFraction: @escaping @MainActor (Double) -> Void
    ) async throws -> HTTPURLResponse {
        // The delegate is called on a background queue; this box lets the
        // main-actor progress callback be handed over safely.
        final class ProgressBox: @unchecked Sendable {
            let report: @MainActor (Double) -> Void
            init(_ report: @escaping @MainActor (Double) -> Void) { self.report = report }
        }
        final class Delegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
            private let destination: URL
            private let progress: ProgressBox
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Error>?
            private var finished = false
            private var moveError: Error?
            private var lastReported = -1.0
            private(set) var httpResponse: HTTPURLResponse?

            init(destination: URL, progress: ProgressBox) {
                self.destination = destination
                self.progress = progress
            }

            func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
                lock.lock(); self.continuation = continuation; lock.unlock()
            }

            private func finish(_ result: Result<Void, Error>) {
                lock.lock()
                guard !finished, let continuation else { lock.unlock(); return }
                finished = true
                self.continuation = nil
                lock.unlock()
                continuation.resume(with: result)
            }

            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
                guard totalBytesExpectedToWrite > 0 else { return }
                let fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
                lock.lock()
                let shouldReport = fraction - lastReported >= 0.005
                if shouldReport { lastReported = fraction }
                lock.unlock()
                guard shouldReport else { return }
                let report = progress.report
                Task { @MainActor in report(fraction) }
            }

            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
                httpResponse = downloadTask.response as? HTTPURLResponse
                do {
                    let fm = FileManager.default
                    try? fm.removeItem(at: destination)
                    try fm.moveItem(at: location, to: destination)
                } catch {
                    moveError = error
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error { finish(.failure(error)); return }
                if let moveError { finish(.failure(moveError)); return }
                finish(.success(()))
            }
        }
        let delegate = Delegate(destination: destination, progress: ProgressBox(onFraction))
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.setContinuation(continuation)
            task.resume()
        }
        if let response = delegate.httpResponse { return response }
        throw URLError(.badServerResponse)
    }

    /// Downloads the latest Node.js 24.x macOS arm64 tarball from nodejs.org,
    /// verifies its SHA-256 and extracts it into the user's Library folder.
    static func installManagedNode(
        onOutput: @escaping @MainActor (String) -> Void,
        onProgress: @escaping @MainActor (FrameworkInstallProgress) -> Void = { _ in }
    ) async -> Bool {
        func report(_ fraction: Double, _ phase: String) async {
            await onProgress(FrameworkInstallProgress(fraction: fraction, phase: phase, frameworkID: FrameworkSupport.capacitorID))
        }
        let fm = FileManager.default
        let root = managedFrameworksRoot()
        let nodeDir = managedNodeDirectory()
        let tempDir = fm.temporaryDirectory.appendingPathComponent("iosba-node-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        await report(0.02, "Preparing the install folder…")
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            await onOutput("Could not create a temporary folder: \(error.localizedDescription)")
            return false
        }
        await onOutput("Installing a private Node.js 24+ runtime in ~/Library/Application Support/iOS Build Assistant/Frameworks/node …")
        await report(0.05, "Fetching the Node.js checksums…")
        let base = "https://nodejs.org/dist/latest-v24.x"
        guard let shasumsURL = URL(string: "\(base)/SHASUMS256.txt"),
              let (shasumsData, _) = try? await URLSession.shared.data(from: shasumsURL),
              let shasums = String(data: shasumsData, encoding: .utf8) else {
            await onOutput("Could not download Node.js checksums from nodejs.org. Check your internet connection and try again.")
            return false
        }
        guard let line = shasums.components(separatedBy: .newlines).first(where: { $0.contains("darwin-arm64.tar.gz") }) else {
            await onOutput("Could not find a macOS Apple Silicon Node.js 24 download on nodejs.org.")
            return false
        }
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let expectedHash = parts.first?.lowercased(), let fileName = parts.last,
              let archiveURL = URL(string: "\(base)/\(fileName)") else {
            await onOutput("Unexpected Node.js checksum format: \(line)")
            return false
        }
        await onOutput("Downloading \(fileName) …")
        let archive = tempDir.appendingPathComponent(fileName)
        await report(0.08, "Downloading \(fileName)…")
        let response: HTTPURLResponse
        do {
            response = try await downloadFile(from: archiveURL, to: archive, onFraction: { fraction in
                Task { @MainActor in
                    await report(0.08 + fraction * 0.52, "Downloading Node.js… \(Int((fraction * 100).rounded())) %")
                }
            })
        } catch {
            await onOutput("Download failed: \(error.localizedDescription). Check your internet connection and try again.")
            return false
        }
        let statusCode = response.statusCode
        guard statusCode == 200 else {
            await onOutput("Download failed with HTTP status \(statusCode).")
            return false
        }
        await report(0.61, "Verifying the SHA-256 checksum…")
        guard let data = try? Data(contentsOf: archive) else {
            await onOutput("Could not read the downloaded archive.")
            return false
        }
        let actualHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actualHash.lowercased() == expectedHash else {
            await onOutput("Checksum verification failed — the download was damaged or modified. Nothing was installed.")
            return false
        }
        await onOutput("Checksum verified (SHA-256). Extracting …")
        await report(0.65, "Extracting Node.js…")
        let extractDir = tempDir.appendingPathComponent("extracted", isDirectory: true)
        do { try fm.createDirectory(at: extractDir, withIntermediateDirectories: true) } catch {
            await onOutput("Could not create extract folder: \(error.localizedDescription)")
            return false
        }
        let exit = await runProcessStreaming(executable: "/usr/bin/tar", arguments: ["-xzf", archive.path, "-C", extractDir.path], onOutput: onOutput)
        guard exit == 0 else {
            await onOutput("Extracting Node.js failed (tar exit \(exit)).")
            return false
        }
        let extracted = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]))?.first { $0.pathExtension != "tar" && $0.hasDirectoryPath }
        guard let extracted else {
            await onOutput("The Node.js archive did not contain an extracted folder.")
            return false
        }
        await report(0.90, "Installing Node.js into your Library folder…")
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if fm.fileExists(atPath: nodeDir.path) { try fm.removeItem(at: nodeDir) }
            try fm.moveItem(at: extracted, to: nodeDir)
            let nodeBin = nodeDir.appendingPathComponent("bin/node")
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: nodeBin.path)
        } catch {
            await onOutput("Could not move Node.js into the Library folder: \(error.localizedDescription)")
            return false
        }
        let installedVersion = nodeVersion() ?? "24+"
        await onOutput("Private Node.js \(installedVersion) installed at \(nodeDir.path).")
        await onOutput("Remove it any time from Settings → Frameworks → Remove private Node.js (or delete that folder). No admin rights or system-wide install were used.")
        await report(1.0, "Node.js \(installedVersion) installed")
        return true
    }
}

// MARK: - Framework support shared by validation, scaffolding and prompts

enum FrameworkSupport {
    static let webExtensions: Set<String> = ["html", "css", "js", "ts", "json", "svg"]

    /// Badge metadata for a project's framework. Native SwiftUI projects use a
    /// built-in fallback; every framework plugin (current or future) supplies
    /// its own badge title and SF Symbol in FrameworkCatalog.
    struct ProjectFrameworkBadgeInfo: Equatable {
        let id: String
        let title: String
        let iconName: String
        let isNative: Bool
    }

    static func projectBadge(for frameworkID: String?) -> ProjectFrameworkBadgeInfo {
        if let id = frameworkID, let plugin = FrameworkCatalog.plugin(id: id) {
            return ProjectFrameworkBadgeInfo(id: id, title: plugin.badgeTitle, iconName: plugin.iconName, isNative: false)
        }
        return ProjectFrameworkBadgeInfo(id: "swiftui", title: "SwiftUI", iconName: "swift", isNative: true)
    }
    static let webviewID = "webview"
    static let capacitorID = "capacitor"
    static let tauriID = "tauri"
    static let godotID = "godot4"
    static let godotRoot = "godot"
    static let godotExtensions: Set<String> = ["gd", "tscn", "tres", "godot", "cfg", "json", "svg", "png"]
    static let godotExportFolder = "ios-export"
    static let capacitorMajor = "9"
    static let capacitorCoreVersion = "^9.2.1"
    static let capacitorCLIVersion = "^9.2.1"
    static let capacitorPluginVersion = "^9.0.0"
    static let capacitorFoldablePackage = "@erkamyaman/capacitor-foldable"
    static let capacitorFoldableVersion = "^9.2.0"
    static let capacitorFoldableVersionLine = "9"

    static func isWebFramework(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == webviewID || id == capacitorID || id == tauriID
    }

    /// Godot 4 framework projects use their own Godot project folder, export
    /// preset and GDScript/scene files instead of SwiftUI or HTML.
    static func isGodot(_ id: String?) -> Bool { id == godotID }

    /// Any non-native framework project (web shell or Godot): prompts, file
    /// validation and UI options treat these differently from SwiftUI apps.
    static func isFrameworkProject(_ id: String?) -> Bool { isWebFramework(id) || isGodot(id) }

    /// Godot project file under the app source root (`godot/...`).
    static func isGodotFilePath(_ path: String, frameworkID: String? = nil) -> Bool {
        guard isGodot(frameworkID) else { return false }
        let lower = path.lowercased()
        guard lower.hasPrefix(godotRoot + "/") else { return false }
        let ext = (lower as NSString).pathExtension
        return godotExtensions.contains(ext)
    }

    /// Path within the Godot project (`godot/scripts/Main.gd` → `scripts/Main.gd`).
    static func godotRelativePath(_ path: String) -> String? {
        let lower = path.lowercased()
        guard lower.hasPrefix(godotRoot + "/") else { return nil }
        return String(path.dropFirst(godotRoot.count + 1))
    }

    /// `<appFolder>/godot` for a project folder + app name (also accepts the
    /// app folder itself when it contains godot/project.godot or is called godot).
    static func godotProjectDir(folder: URL, appName: String? = nil) -> URL {
        let fm = FileManager.default
        if let name = appName, !name.isEmpty {
            let candidate = folder.appendingPathComponent(name, isDirectory: true).appendingPathComponent(godotRoot, isDirectory: true)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }
        let direct = folder.appendingPathComponent(godotRoot, isDirectory: true)
        if fm.fileExists(atPath: direct.path) { return direct }
        return folder.appendingPathComponent((appName ?? folder.lastPathComponent), isDirectory: true).appendingPathComponent(godotRoot, isDirectory: true)
    }

    /// `<appFolder>/ios-export` where the Godot iOS export writes its .xcodeproj.
    static func godotExportDir(appFolder: URL) -> URL {
        appFolder.appendingPathComponent(godotExportFolder, isDirectory: true)
    }

    /// `<appFolder>/ios-export/<AppName>.xcodeproj` generated by Godot export.
    static func godotExportProjectURL(folder: URL, appName: String) -> URL {
        let appFolder = folder.appendingPathComponent(appName, isDirectory: true)
        let candidate = godotExportDir(appFolder: appFolder).appendingPathComponent("\(appName).xcodeproj", isDirectory: true)
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        let alt = godotExportDir(appFolder: folder).appendingPathComponent("\(appName).xcodeproj", isDirectory: true)
        if FileManager.default.fileExists(atPath: alt.path) { return alt }
        return candidate
    }

    /// Folder that holds the web frontend of a framework project.
    /// Vanilla WebView and Capacitor use `www/`; Tauri v2 uses `dist/`,
    /// which is the folder its `tauri.conf.json` points at.
    static func webRoot(for frameworkID: String?) -> String {
        if frameworkID == tauriID { return "dist" }
        if frameworkID == godotID { return godotRoot }
        return "www"
    }

    /// Full folder prefix (with trailing slash) of the web frontend.
    static func webRootPrefix(for frameworkID: String?) -> String {
        "\(webRoot(for: frameworkID))/"
    }

    static func isWebFrameworkID(_ id: String?) -> Bool { isWebFramework(id) }

    static func devicePlugins(for frameworkID: String?) -> [FrameworkDevicePlugin] {
        FrameworkCatalog.plugin(id: frameworkID)?.devicePlugins ?? []
    }

    static func normalizedDevicePluginIDs(_ ids: [String], frameworkID: String?) -> [String] {
        let valid = Set(devicePlugins(for: frameworkID).map(\.id))
        return Array(Set(ids.filter { valid.contains($0) })).sorted()
    }

    static func requiredPermissions(frameworkID: String?, devicePluginIDs: [String]) -> [AppPermission] {
        var result: [AppPermission] = []
        for id in normalizedDevicePluginIDs(devicePluginIDs, frameworkID: frameworkID) {
            guard let plugin = FrameworkCatalog.devicePlugin(frameworkID: frameworkID, devicePluginID: id) else { continue }
            result.append(contentsOf: plugin.requiredPermissions)
        }
        return AppPermission.allCases.filter { result.contains($0) }
    }

    static func requiredInfoPlistKeys(frameworkID: String?, devicePluginIDs: [String]) -> [String] {
        requiredPermissions(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs).flatMap(\.infoPlistKeys)
    }

    static func isWebFilePath(_ path: String, frameworkID: String? = nil) -> Bool {
        let lower = path.lowercased()
        guard lower.hasPrefix(webRootPrefix(for: frameworkID)) else { return false }
        let ext = (lower as NSString).pathExtension
        return webExtensions.contains(ext)
    }

    /// Rewrites a web file path that uses the other web root to the folder the
    /// framework actually serves: `www/...` becomes `dist/...` for Tauri v2 and
    /// `dist/...` becomes `www/...` for Vanilla WebView / Capacitor 9. Models
    /// sometimes fall back to `www/` even when the prompt asks for `dist/`, and
    /// rejecting that used to abort the whole project creation.
    static func normalizedWebPath(_ path: String, frameworkID: String?) -> String {
        let root = webRoot(for: frameworkID)
        for candidate in ["www/", "dist/"] where candidate != root + "/" {
            if path.lowercased().hasPrefix(candidate) {
                return root + "/" + String(path.dropFirst(candidate.count))
            }
        }
        return path
    }

    static func isAllowedPlaygroundPath(_ path: String, appName: String, frameworkID: String) -> Bool {
        if isWebFilePath(path, frameworkID: frameworkID) { return true }
        if frameworkID == webviewID {
            return path == "App/ContentView.swift" || path == "App/WebViewBridge.swift"
        }
        if frameworkID == capacitorID {
            return path == "App/ContentView.swift" || path == "App/CapacitorBridgeView.swift"
        }
        if frameworkID == tauriID {
            return path == "App/ContentView.swift" || path == "App/TauriBridgeView.swift"
        }
        if frameworkID == godotID {
            return isGodotFilePath(path, frameworkID: frameworkID)
        }
        return false
    }

    /// Detects a framework from generated project files when the database/draft
    /// metadata is unavailable (for example a folder opened directly).
    static func detectFramework(in folder: URL, appName: String? = nil) -> String? {
        let fm = FileManager.default
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        if yml.contains("CapApp-SPM") || fm.fileExists(atPath: folder.appendingPathComponent("capacitor.config.json").path) {
            return capacitorID
        }
        if fm.fileExists(atPath: folder.appendingPathComponent("src-tauri/tauri.conf.json").path)
            || fm.fileExists(atPath: folder.appendingPathComponent("src-tauri/Cargo.toml").path) {
            return tauriID
        }
        let godotCandidates = [
            folder.appendingPathComponent("godot/project.godot"),
            appName.map { folder.appendingPathComponent($0).appendingPathComponent("godot/project.godot") },
            appName.map { folder.appendingPathComponent($0).appendingPathComponent("project.godot") },
            folder.appendingPathComponent("project.godot")
        ].compactMap { $0 }
        for candidate in godotCandidates where fm.fileExists(atPath: candidate.path) {
            if fm.fileExists(atPath: folder.appendingPathComponent("export_presets.cfg").path)
                || fm.fileExists(atPath: candidate.deletingLastPathComponent().appendingPathComponent("export_presets.cfg").path) {
                return godotID
            }
        }
        for root in [folder.appendingPathComponent(appName ?? folder.lastPathComponent), folder] {
            if fm.fileExists(atPath: root.appendingPathComponent("src-tauri/tauri.conf.json").path)
                || fm.fileExists(atPath: root.appendingPathComponent("src-tauri/Cargo.toml").path) {
                return tauriID
            }
            if fm.fileExists(atPath: root.appendingPathComponent("App/TauriBridgeView.swift").path) {
                return tauriID
            }
        }
        if fm.fileExists(atPath: folder.appendingPathComponent("www/index.html").path)
            || fm.fileExists(atPath: folder.appendingPathComponent("dist/index.html").path) {
            let resolvedName = appName ?? folder.lastPathComponent
            for root in [folder.appendingPathComponent(resolvedName), folder] {
                if fm.fileExists(atPath: root.appendingPathComponent("App/WebViewBridge.swift").path) {
                    return webviewID
                }
                if fm.fileExists(atPath: root.appendingPathComponent("App/CapacitorBridgeView.swift").path) {
                    return capacitorID
                }
            }
        }
        return nil
    }

    /// Extracts selected device plugins from the project files when the
    /// metadata is missing: Capacitor npm dependencies or the Tauri Rust
    /// crates in `src-tauri/Cargo.toml`.
    static func detectedDevicePlugins(in folder: URL, frameworkID: String?) -> [String] {
        if frameworkID == godotID {
            let candidates = [
                folder.appendingPathComponent("godot/export_presets.cfg"),
                folder.appendingPathComponent("export_presets.cfg")
            ] + (appNameAgnosticGodotFolders(in: folder).map { $0.appendingPathComponent("export_presets.cfg") })
            for url in candidates {
                guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }
                if let ids = godotPluginIDs(fromExportPreset: text) { return ids }
            }
            return []
        }
        if frameworkID == tauriID {
            let roots = [folder.appendingPathComponent("src-tauri"), folder]
            for root in roots {
                let cargo = root.appendingPathComponent("Cargo.toml")
                guard let text = try? String(contentsOf: cargo, encoding: .utf8) else { continue }
                let found = devicePlugins(for: frameworkID).filter { plugin in
                    guard let crateName = plugin.rustCrate else { return false }
                    return text.contains(crateName)
                }.map(\.id)
                if !found.isEmpty { return found }
            }
            return []
        }
        guard frameworkID == capacitorID,
              let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let deps = object["dependencies"] as? [String: Any] else { return [] }
        let packages = Set(deps.keys)
        return devicePlugins(for: frameworkID).filter { plugin in
            guard let npm = plugin.npmPackage else { return false }
            return packages.contains(npm)
        }.map(\.id)
    }

    /// Child folders of a project folder that contain a Godot project (for
    /// example `<Project>/<AppName>/godot` or `<Project>/godot`).
    private static func appNameAgnosticGodotFolders(in folder: URL) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        let direct = folder.appendingPathComponent(godotRoot, isDirectory: true)
        if fm.fileExists(atPath: direct.appendingPathComponent("export_presets.cfg").path) { results.append(direct) }
        if let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let candidate = child.appendingPathComponent(godotRoot, isDirectory: true)
                if fm.fileExists(atPath: candidate.appendingPathComponent("export_presets.cfg").path) {
                    results.append(candidate)
                }
            }
        }
        return results
    }

    /// Reads the `device_plugins="..."` marker written by the scaffold into
    /// export_presets.cfg (or project.godot), normalised against the catalog.
    static func godotPluginIDs(fromExportPreset text: String) -> [String]? {
        let pattern = #"device_plugins\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let idsRange = Range(match.range(at: 1), in: text) else { return nil }
        let raw = String(text[idsRange]).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return normalizedDevicePluginIDs(raw, frameworkID: godotID)
    }

    /// Rewrites godot/export_presets.cfg and the [iosba] device_plugins marker
    /// in godot/project.godot after the device plugin checklist changes.
    @discardableResult
    static func updateGodotProjectFiles(in folder: URL, appName: String, devicePluginIDs: [String]) -> Bool {
        let fm = FileManager.default
        let candidates = [
            folder.appendingPathComponent(appName, isDirectory: true).appendingPathComponent(godotRoot, isDirectory: true),
            folder.appendingPathComponent(godotRoot, isDirectory: true)
        ]
        guard let godotDir = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return false }
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: godotID)
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let bundleID = firstYMLValue(in: yml, key: "PRODUCT_BUNDLE_IDENTIFIER") ?? "com.example.\(appName)"
        let version = ProjectVersionSync.firstYMLValue(in: yml, key: "MARKETING_VERSION") ?? "0.1.0"
        let buildNumber = ProjectVersionSync.firstYMLValue(in: yml, key: "CURRENT_PROJECT_VERSION") ?? "1"
        let minimum = firstYMLValue(in: yml, key: "IOS") ?? "15.0"
        var changed = false
        let presetURL = godotDir.appendingPathComponent("export_presets.cfg")
        do {
            try GodotProjectFiles.exportPresetsCFG(appName: appName, bundleID: bundleID, version: version, buildNumber: buildNumber, minimumIOS: minimum, devicePluginIDs: selected).write(to: presetURL, atomically: true, encoding: .utf8)
            changed = true
        } catch { return false }
        let projectURL = godotDir.appendingPathComponent("project.godot")
        if let text = try? String(contentsOf: projectURL, encoding: .utf8) {
            var updated = replacingGodotDevicePlugins(in: text, ids: selected)
            updated = ProjectVersionSync.replacingGodotConfigVersion(updated, version: version)
            if updated != text, (try? updated.write(to: projectURL, atomically: true, encoding: .utf8)) != nil {
                changed = true
            }
        }
        return changed
    }

    private static func firstYMLValue(in yml: String, key: String) -> String? {
        let pattern = #"(?m)^[ \t]*\#(NSRegularExpression.escapedPattern(for: key)):[ \t]*"?([^"\n]+)"?[ \t]*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(yml.startIndex..<yml.endIndex, in: yml)
        guard let match = regex.firstMatch(in: yml, range: range), match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: yml) else { return nil }
        let value = String(yml[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Test hook for the project.yml lookup.
    static func readsYMLValueForTests(_ yml: String, key: String) -> String? {
        firstYMLValue(in: yml, key: key)
    }

    private static func replacingGodotDevicePlugins(in text: String, ids: [String]) -> String {
        let pattern = #"device_plugins\s*=\s*"[^"]*""#
        let replacement = "device_plugins=\"\(ids.joined(separator: ","))\""
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if regex.firstMatch(in: text, range: range) != nil {
                return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement.replacingOccurrences(of: "\\", with: "\\\\"))
            }
        }
        if text.contains("[iosba]") {
            return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\(replacement)\n"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n[iosba]\n\(replacement)\n"
    }

    static func sourceRoot(for folder: URL, appName: String? = nil) -> URL {
        let name = appName ?? folder.lastPathComponent
        let candidate = folder.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("App").path) {
            return candidate
        }
        return candidate
    }

    // MARK: npm / Cap sync helpers

    static func packageJSONObject(in folder: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("package.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    static func hasNpmBuildScript(in folder: URL) -> Bool {
        guard let object = packageJSONObject(in: folder),
              let scripts = object["scripts"] as? [String: Any],
              let build = scripts["build"] as? String else { return false }
        return !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func detectedIPhoneDuo(in folder: URL, frameworkID: String?) -> Bool {
        guard frameworkID == capacitorID else { return false }
        if capacitorFoldableInstalled(in: folder) { return true }
        let roots = [folder, folder.appendingPathComponent(folder.lastPathComponent), folder.appendingPathComponent("App")]
        for root in roots {
            let bridge = root.appendingPathComponent("App/CapacitorBridgeView.swift")
            if let text = try? String(contentsOf: bridge, encoding: .utf8), text.contains("FoldableBridgeViewController") { return true }
        }
        return false
    }

    static func capacitorFoldableInstalled(in folder: URL) -> Bool {
        guard let object = packageJSONObject(in: folder),
              let deps = object["dependencies"] as? [String: Any] else { return false }
        return deps[capacitorFoldablePackage] != nil
    }

    static func needsNpmInstall(in folder: URL, devicePluginIDs: [String]) -> Bool {
        let fm = FileManager.default
        let nodeModules = folder.appendingPathComponent("node_modules", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: nodeModules.path, isDirectory: &isDir), isDir.boolValue else { return true }
        guard let packageJSON = packageJSONObject(in: folder) else { return true }
        let deps = (packageJSON["dependencies"] as? [String: Any]) ?? [:]
        let devDeps = (packageJSON["devDependencies"] as? [String: Any]) ?? [:]
        let requiredPackages = Set(deps.keys).union(devDeps.keys)
        for package in requiredPackages {
            if !fm.fileExists(atPath: nodeModules.appendingPathComponent(package).path) { return true }
        }
        for id in normalizedDevicePluginIDs(devicePluginIDs, frameworkID: capacitorID) {
            guard let plugin = FrameworkCatalog.devicePlugin(frameworkID: capacitorID, devicePluginID: id),
                  let npm = plugin.npmPackage else { continue }
            if !fm.fileExists(atPath: nodeModules.appendingPathComponent(npm).path) { return true }
        }
        if let packageAttrs = try? fm.attributesOfItem(atPath: folder.appendingPathComponent("package.json").path),
           let packageDate = packageAttrs[.modificationDate] as? Date {
            let marker = nodeModules.appendingPathComponent(".package-lock.json")
            if let attrs = try? fm.attributesOfItem(atPath: marker.path),
               let markerDate = attrs[.modificationDate] as? Date,
               packageDate.timeIntervalSince1970 > markerDate.timeIntervalSince1970 + 1 {
                return true
            }
        }
        return false
    }

    static func capacitorSyncNeeded(in folder: URL) -> Bool {
        let fm = FileManager.default
        let publicDir = folder.appendingPathComponent("ios/App/App/public", isDirectory: true)
        let packageSwift = folder.appendingPathComponent("ios/App/CapApp-SPM/Package.swift")
        let symlink = folder.appendingPathComponent("ios/App/CapApp-SPM/symlinks/capacitor-ios")
        return !fm.fileExists(atPath: publicDir.path) || !fm.fileExists(atPath: packageSwift.path) || !fm.fileExists(atPath: symlink.path)
    }

    /// Keeps an existing Tauri project's Rust core in sync with the
    /// per-project device plugin checklist: `src-tauri/Cargo.toml` gains or
    /// loses the plugin crates and `src-tauri/capabilities/default.json`
    /// gains or loses the plugin permissions. The Rust sources are only
    /// rewritten when the registered plugin set actually changed, so a
    /// hand-edited Rust core is never clobbered for an unchanged selection.
    /// Returns true when a file was rewritten.
    @discardableResult
    static func updateTauriProjectFiles(in folder: URL, appName: String, devicePluginIDs: [String]) -> Bool {
        let fm = FileManager.default
        let roots = [
            folder.appendingPathComponent(appName).appendingPathComponent("src-tauri", isDirectory: true),
            folder.appendingPathComponent("src-tauri", isDirectory: true)
        ]
        guard let tauriDir = roots.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("Cargo.toml").path) }) else { return false }
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: tauriID)
        var changed = false

        // The crate version must follow the project's version, so the Rust
        // core reports the same version as the shipped app.
        let projectVersion = ProjectVersionSync.canonical(in: folder)?.marketing ?? "0.1.0"
        let cargoURL = tauriDir.appendingPathComponent("Cargo.toml")
        if let existing = try? String(contentsOf: cargoURL, encoding: .utf8) {
            let wanted = TauriProjectFiles.cargoTOML(appName: appName, devicePluginIDs: selected, version: projectVersion)
            if existing != wanted {
                try? wanted.write(to: cargoURL, atomically: true, encoding: .utf8)
                changed = true
            }
        }

        let capabilityURL = tauriDir.appendingPathComponent("capabilities/default.json")
        if fm.fileExists(atPath: capabilityURL.path),
           let existing = try? String(contentsOf: capabilityURL, encoding: .utf8) {
            let wanted = TauriProjectFiles.capabilityJSON(devicePluginIDs: selected)
            if existing != wanted {
                try? wanted.write(to: capabilityURL, atomically: true, encoding: .utf8)
                changed = true
            }
        }

        // The Rust entry point registers the plugins; only rewrite it when
        // the registered set differs from what is already there.
        let libURL = tauriDir.appendingPathComponent("src/lib.rs")
        if let existing = try? String(contentsOf: libURL, encoding: .utf8) {
            let wanted = TauriProjectFiles.libRS(appName: appName, devicePluginIDs: selected)
            if existing != wanted {
                try? wanted.write(to: libURL, atomically: true, encoding: .utf8)
                changed = true
            }
        }

        // Per-plugin Rust modules: the project carries a module only for the
        // plugins that are selected right now, so unticking a plugin removes
        // its file and the mod.rs declaration with it.
        let pluginsDir = tauriDir.appendingPathComponent("src/plugins", isDirectory: true)
        let wantedFiles = TauriProjectFiles.pluginFiles(devicePluginIDs: selected)
        if wantedFiles.isEmpty {
            if fm.fileExists(atPath: pluginsDir.path) {
                try? fm.removeItem(at: pluginsDir)
                changed = true
            }
        } else {
            if !fm.fileExists(atPath: pluginsDir.path) {
                try? fm.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
            }
            let existingNames = (try? fm.contentsOfDirectory(atPath: pluginsDir.path)) ?? []
            for name in existingNames where wantedFiles["src/plugins/\(name)"] == nil {
                try? fm.removeItem(at: pluginsDir.appendingPathComponent(name))
                changed = true
            }
            for (path, contents) in wantedFiles {
                let url = tauriDir.appendingPathComponent(path)
                if (try? String(contentsOf: url, encoding: .utf8)) != contents {
                    try? contents.write(to: url, atomically: true, encoding: .utf8)
                    changed = true
                }
            }
        }
        return changed
    }

    // MARK: Prompt sections

    /// Keeps an existing Capacitor project's package.json dependencies in
    /// sync with the per-app device plugin checklist (Edit with AI). Preserves
    /// scripts and unrelated dependencies; returns true when written.
    @discardableResult
    static func updateCapacitorPackageJSON(in folder: URL, devicePluginIDs: [String], iphoneDuo: Bool = false) -> Bool {
        let url = folder.appendingPathComponent("package.json")
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.capacitorID)
        let projectVersion = ProjectVersionSync.canonical(in: folder)?.marketing ?? "0.1.0"
        var object: [String: Any] = ["name": folder.lastPathComponent, "private": true, "version": projectVersion]
        if let data = try? Data(contentsOf: url),
           let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            object = parsed
        }
        let version = FrameworkSupport.capacitorCoreVersion
        var dependencies = (object["dependencies"] as? [String: Any]) ?? [:]
        dependencies["@capacitor/core"] = dependencies["@capacitor/core"] ?? version
        dependencies["@capacitor/ios"] = dependencies["@capacitor/ios"] ?? version
        let wanted = Set(FrameworkCatalog.capacitor.devicePlugins.filter { selected.contains($0.id) }.compactMap { $0.npmPackage })
        let catalogPackages = Set(FrameworkCatalog.capacitor.devicePlugins.compactMap { $0.npmPackage })
        for key in Array(dependencies.keys) where catalogPackages.contains(key) && !wanted.contains(key) {
            dependencies.removeValue(forKey: key)
        }
        for package in wanted {
            dependencies[package] = dependencies[package] ?? version
        }
        if iphoneDuo {
            dependencies[FrameworkSupport.capacitorFoldablePackage] = dependencies[FrameworkSupport.capacitorFoldablePackage] ?? FrameworkSupport.capacitorFoldableVersion
        } else {
            dependencies.removeValue(forKey: FrameworkSupport.capacitorFoldablePackage)
        }
        object["dependencies"] = dependencies
        var devDependencies = (object["devDependencies"] as? [String: Any]) ?? [:]
        devDependencies["@capacitor/cli"] = devDependencies["@capacitor/cli"] ?? version
        object["devDependencies"] = devDependencies
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return false }
        do {
            try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    static func promptSection(frameworkID: String?, devicePluginIDs: [String], appName: String, iphoneDuo: Bool = false) -> String? {
        guard let id = frameworkID, let plugin = FrameworkCatalog.plugin(id: id) else { return nil }
        if id == godotID {
            return "\n\n" + GodotPrompts.section(appName: appName, devicePluginIDs: devicePluginIDs)
        }
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: id)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: id, devicePluginID: $0) }
        let root = webRoot(for: id)
        let bridgeFiles = id == webviewID
            ? "App/ContentView.swift and App/WebViewBridge.swift"
            : (id == capacitorID
                ? "App/ContentView.swift and App/CapacitorBridgeView.swift"
                : "App/ContentView.swift and App/TauriBridgeView.swift")
        var text = """

        FRAMEWORK PLUGIN — \(plugin.name) (ACTIVE):
        This app is a \(plugin.name) web app, not a native SwiftUI app. Build ALL UI, navigation, state, business logic, styling and data handling in modern HTML5, CSS3 and JavaScript inside the \(root)/ folder. The entry point is \(root)/index.html; split code into \(root)/styles.css, \(root)/app.js and any additional .html/.css/.js/.ts/.json/.svg files under \(root)/.
        Keep Swift code to the strictest minimum: only the thin bridge already supplied by the scaffold is needed (\(bridgeFiles)). You may update App/ContentView.swift or the bridge file only if a tiny bridge change is genuinely required; never add SwiftUI screens, stores or models for app UI. Never include App/\(appName)App.swift or any @main entry point.
        Do not apply SwiftUI multi-screen or view-hierarchy rules to the app screens; build every screen as web UI. Use responsive CSS (flexbox/grid, env(safe-area-inset-*), media queries, viewport-fit=cover) instead.
        Return complete file blocks in this format, e.g.:
        ===FILE: \(root)/index.html===
        ...complete HTML...
        ===END FILE===
        ===FILE: \(root)/styles.css===
        ...complete CSS...
        ===END FILE===
        ===FILE: \(root)/app.js===
        ...complete JavaScript...
        ===END FILE===
        Allowed file paths: \(root)/ (html, css, js, ts, json, svg) and only the thin Swift bridge files above. Do not return project.yml, package.json, capacitor.config.json, tauri.conf.json, Cargo.toml, assets or @main files. Keep all files UTF-8 text without Markdown fences.
        """
        if id == webviewID {
            text += """


            Vanilla WebView native bridge API:
            - JavaScript calls window.webkit.messageHandlers.nativeBridge.postMessage({...}). Only the checked plugins below are compiled into WebViewBridge.swift; do not use unselected plugins or browser-only fallbacks for them.
            """
        } else if id == capacitorID {
            text += """


            Capacitor 9 JavaScript API (Capacitor is injected into the WebView by the native shell; use Capacitor.Plugins.<PluginName>):
            - Use Capacitor.Plugins.Camera, Geolocation, Haptics, Filesystem, Preferences, Share or LocalNotifications only for the checked plugins below; do not use unselected plugins or browser-only fallbacks for them.
            - Capacitor core runs inside the bundled www/ folder; no bundler is required. Load any scripts with relative paths from www/index.html.
            """
        } else {
            text += """


            Tauri v2 JavaScript API (the Rust core injects the Tauri API into the WebView; use window.__TAURI__):
            - Use invoke('plugin:<name>|<command>', payload) for the checked plugins below; the Tauri JS bindings are installed as npm packages and imported from \(root)/app.js.
            - The Rust core lives in src-tauri/ and is already wired with the selected plugins; do not write Rust files, Cargo.toml, tauri.conf.json or capability files.
            - The Tauri frontend runs from the bundled \(root)/ folder; no bundler is required. Load any scripts with relative paths from \(root)/index.html.
            """
        }
        if selectedPlugins.isEmpty {
            text += "\n- Native device plugins selected: none. Use only web platform APIs (no native bridge/plugin calls) and handle unavailable features gracefully."
        } else {
            text += "\n- Native device plugins selected for this app: " + selectedPlugins.map(\.name).joined(separator: ", ") + "."
            for p in selectedPlugins {
                let keys = p.requiredPermissions.flatMap(\.infoPlistKeys)
                let keyNote = keys.isEmpty ? "no Info.plist usage key required" : "Info.plist keys already added: \(keys.joined(separator: ", "))"
                text += "\n  • \(p.name) (\(p.id)): \(p.summary) Example: \(p.jsExample) (\(keyNote))."
            }
            if id == webviewID {
                text += "\n- For request/response webview actions (deviceInfo, clipboard read), include a requestId and define window.__nativeBridgeCallback = (id, payload) => {...}; the Swift bridge calls it with the result."
            }
        }
        if iphoneDuo && id == capacitorID {
            text += """



            IPHONE DUO FOLDABLE (ACTIVE):
            - This project is optimized for Apple's foldable iPhone Duo and uses @erkamyaman/capacitor-foldable (Capacitor plugin jsName Foldable). The npm package, native FoldableBridgeViewController and Info.plist keys are already supplied.
            - The scaffold includes www/foldable.js and www/foldable.css. Load them from www/index.html: <link rel="stylesheet" href="foldable.css"> and <script src="foldable.js" defer></script>. Keep their content intact unless a change is genuinely required.
            - Build ONE responsive layout that expands with available space — do not design a separate screen per pose. Use html.fold-vertical / html.fold-horizontal (set by foldable.js), the variables --fold-left, --fold-top, --fold-width, --fold-height and --fold-margin-* (set on <html>), plus .vertical-bars-leading / .vertical-bars-trailing, .tabletop, .book, .flat and .folding.
            - Hard rules: split panes at var(--fold-left) / var(--fold-top), NEVER at 50%; treat --fold-width / --fold-height as the keep-clear band with max(12px, var(--fold-width, 0px)) fallback; handle BOTH a vertical crease (landscape) and a horizontal crease (upright); do not put readable content or touch targets in the crease; keep source order equal to visual order; use rem/44pt touch targets; respect env(safe-area-inset-*) and viewport-fit=cover; do not use screen.width/screen.height, orientationchange or fixed device heights for layout; let the root fill the window (no max-width on body); do not poll getFoldState on a timer.
            - Read fold details in JavaScript only when CSS cannot answer: window.iPhoneDuo.foldable (or Capacitor.Plugins.Foldable) exposes isDeviceFoldable(), getFoldState() -> { state: 'flat' | 'half-opened', posture: 'flat' | 'book' | 'tabletop', hingeBounds, hingeOrientation, hingeMargins, activeDisplay, cameraBounds }, getHingeAngle(), getReservedRegions(), getBarPlacement() -> { verticalBarEdge, inset }, getSizeClass(), setVerticalBarBehavior({ behavior: 'automatic' | 'disabled' }) and addListener('foldStateChange' | 'layoutChange' | 'barPlacementChange' | 'hingeAngleChange' | 'sizeClassChange' | 'foldingChange'). Leave bar placement automatic (vertical bars are the iPhone Duo system design); only disable it for immersive bar-less layouts such as games or a camera viewfinder. On a non-foldable device or outer display no fold classes appear, so the flat layout must stand alone.
            - The app must still work on every iPhone and in a desktop browser preview. On the outer display (activeDisplay 'outer') hide fold-only panes and present a single-column layout.
            """
        }
        return text
    }

    /// Short reminder appended to the user prompt for web framework projects.
    /// Replaces the SwiftUI permission/capability prompt sections, which would
    /// otherwise ask the model to write AVFoundation/PhotosUI Swift code for a
    /// Capacitor app.
    static func webUserPromptReminder(frameworkID: String, devicePluginIDs: [String]) -> String {
        if frameworkID == godotID {
            return GodotPrompts.reminder(devicePluginIDs: devicePluginIDs)
        }
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: frameworkID)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: frameworkID, devicePluginID: $0) }
        let pluginLine = selectedPlugins.isEmpty ? "none — use only standard web APIs" : selectedPlugins.map(\.name).joined(separator: ", ")
        let root = webRoot(for: frameworkID)
        return "\n\nIMPORTANT — this is a \(name) web app project: build the whole app as a self-contained web app inside \(root)/ (\(root)/index.html, \(root)/styles.css, \(root)/app.js, …). Checked native device plugins: \(pluginLine). Use only those plugin APIs; do not write SwiftUI screens, Swift models or Swift permission code."

    }

    /// Highest-priority rules appended at the very end of the system prompt for
    /// web framework projects, overriding any SwiftUI sections from skills,
    /// memory, MCP context or shared guidance.
    static func webSystemOverride(frameworkID: String, devicePluginIDs: [String], appName: String) -> String {
        if frameworkID == godotID {
            return GodotPrompts.systemOverride(appName: appName, devicePluginIDs: devicePluginIDs)
        }
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: frameworkID)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: frameworkID, devicePluginID: $0) }
        let pluginLine = selectedPlugins.isEmpty ? "none selected — use only standard web APIs" : selectedPlugins.map(\.name).joined(separator: ", ")
        let root = webRoot(for: frameworkID)
        let bridgeFiles = frameworkID == webviewID
            ? "App/ContentView.swift and App/WebViewBridge.swift"
            : (frameworkID == capacitorID
                ? "App/ContentView.swift and App/CapacitorBridgeView.swift"
                : "App/ContentView.swift and App/TauriBridgeView.swift")
        return """


        === WEB FRAMEWORK RULES — HIGHEST PRIORITY (OVERRIDES ALL EARLIER SECTIONS) ===
        - This project is a \(name) web app, NOT a native SwiftUI app. Every screen, control, navigation flow, state store, model and style lives in \(root)/ as HTML5, CSS3 and JavaScript. The native Swift shell, Xcode project, Info.plist, app icon and the framework wiring are already generated by the app.
        - Return ONLY complete file blocks for \(root)/ paths (allowed extensions: .html, .css, .js, .ts, .json, .svg; \(root)/index.html is required). You may return at most 1-2 thin existing Swift bridge files (\(bridgeFiles)) only if a tiny bridge change is genuinely required. Never return App/\(appName)App.swift, any @main entry point, SwiftUI views/models/stores/components, project.yml, package.json, capacitor.config.json, tauri.conf.json, Cargo.toml, Info.plist, assets or Markdown fences.
        - Ignore any earlier SwiftUI, Swift, @Observable, NavigationStack, Components/DeveloperAboutView.swift, WidgetKit, Live Activities, App Intents, Swift Package Manager, Lottie, Swift Testing, AVFoundation, PhotosUI, CoreLocation or Info.plist code instructions — including skills, memory and MCP context — because they do not apply to this web app. Native permissions and Info.plist usage keys are already configured from the checked device plugins; implement native features ONLY through the checked plugin APIs, never with Swift permission code or browser getUserMedia fallbacks.
        - Checked native device plugins for this app: \(pluginLine). Integrate every checked plugin meaningfully in the app using its listed JS API; do not use unselected plugins.
        - Final answer format: a short <plan> block, then ===FILE: \(root)/...=== … ===END FILE=== blocks with complete file contents. No commentary after the file blocks.
        """
    }

    static func createPromptBase(frameworkID: String, devicePluginIDs: [String], appName: String, bundleID: String, minimum: String, devices: String, iphoneDuo: Bool = false) -> String {
        if frameworkID == godotID {
            return GodotPrompts.createBase(appName: appName, bundleID: bundleID, minimum: minimum, devices: devices, devicePluginIDs: devicePluginIDs)
        }
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let root = webRoot(for: frameworkID)
        return """
        You are an expert web app engineer building a complete modern HTML5/CSS3/JavaScript app for iOS inside a \(name) shell. Return only source files for the app; the native Swift shell, Xcode project, icon and Info.plist are supplied separately.

        Project:
        - App name: \(appName)
        - Bundle ID: \(bundleID)
        - Minimum iOS: \(minimum)
        - Device support: \(devices)
        - Framework: \(name)
        - Target: \(iphoneDuo && frameworkID == FrameworkSupport.capacitorID ? "iPhone Duo foldable support enabled (capacitor-foldable)" : "Standard responsive iPhone/iPad")

        Workflow (plan, then build):
        - Start with a short <plan>...</plan> block containing 3-6 concise bullet lines: the screens, data model, state and files you will write. It is shown in Agent output and is never saved as a file.
        - Then write every complete app file in the exact block format below. Do not add commentary after the files.
        - Only .swift files are syntax-checked with swiftc -parse; web files are validated for allowed paths, UTF-8 content and a required \(root)/index.html entry point.

        Return only plain-text file blocks after the plan, with no JSON, no Markdown fences and no commentary outside the blocks:
        ===FILE: \(root)/index.html===
        <!doctype html>...
        ===END FILE===
        ===FILE: \(root)/styles.css===
        ...
        ===END FILE===
        ===FILE: \(root)/app.js===
        ...
        ===END FILE===

        Structure:
        - \(root)/index.html is required and must load \(root)/styles.css and \(root)/app.js with relative paths (or inline small extras). Make a polished, genuinely useful, responsive mobile web app with clear hierarchy, generous spacing, system fonts/colors, accessible labels and sensible empty states.
        - Build all screens, navigation, state and logic in HTML/CSS/JavaScript. Use localStorage for persistence when appropriate. Do not use external CDNs, remote scripts or network assets unless the user explicitly asks; keep it self-contained and offline-capable.
        - Add a viewport meta tag with width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover and respect env(safe-area-inset-*) in CSS. Never allow page zoom: put touch-action: manipulation on html and body, and keep body text at least 16px so tapping does not zoom the screen.
        - Return 1 to 12 files: \(root)/index.html, \(root)/styles.css, \(root)/app.js and optional extra files under \(root)/. You may return at most 1-2 thin Swift bridge files only if absolutely required; do not create SwiftUI views, models, stores, Assets, project.yml, package.json or @main files.
        - Never include App/\(appName)App.swift or any @main entry point.
        \(promptSection(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs, appName: appName, iphoneDuo: iphoneDuo) ?? "")
        """
    }

    static func adaptPromptBase(frameworkID: String, devicePluginIDs: [String], appName: String, bundleID: String, minimum: String, devices: String, filePaths: [String], iphoneDuo: Bool = false) -> String {
        if frameworkID == godotID {
            return GodotPrompts.adaptBase(appName: appName, bundleID: bundleID, minimum: minimum, devices: devices, filePaths: filePaths, devicePluginIDs: devicePluginIDs)
        }
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let root = webRoot(for: frameworkID)
        return """
        You are an expert web app engineer adapting an EXISTING \(name) app in place. The app already works and the user wants to add or change something without starting over. Preserve the original concept, visual identity, screens, data and behaviour; make the smallest coherent set of changes that satisfies the request.

        Project:
        - App name: \(appName)
        - Bundle ID: \(bundleID)
        - Minimum iOS: \(minimum)
        - Device support: \(devices)
        - Framework: \(name)
        - Target: \(iphoneDuo && frameworkID == FrameworkSupport.capacitorID ? "iPhone Duo foldable support enabled (capacitor-foldable)" : "Standard responsive iPhone/iPad")
        - Existing source files: \(filePaths.joined(separator: ", "))

        Workflow (plan, then edit):
        - Start with a short <plan>...</plan> block with 3-6 concise bullet lines: what you will add, which existing files you will update, and the new files you will create. It is shown in Agent output and is never saved.
        - Then return ONLY files that are new or changed in the exact block format below. Do not re-send unchanged files. Do not add commentary after the files.
        - Each changed file must be returned in full (complete file contents, not a diff). The files you return replace the existing files at the same relative paths; new paths are created.
        - Web files are validated for allowed paths and non-empty UTF-8 content; only .swift files are syntax-checked with swiftc -parse.

        Return format (plain text only, no JSON, no Markdown fences, no commentary outside blocks):
        ===FILE: \(root)/index.html===
        ...complete updated file...
        ===END FILE===
        ===FILE: \(root)/app.js===
        ...complete updated file...
        ===END FILE===

        Adaptation rules:
        - Build all UI, navigation, state and logic in modern HTML5, CSS3 and JavaScript inside \(root)/. \(root)/index.html is the entry point. Return 1 to 12 files under \(root)/ (html, css, js, ts, json, svg) and only the thin Swift bridge files below when truly needed.
        - Do not add SwiftUI screens, stores or multi-screen layout rules; all app screens live in \(root)/.
        - You may update App/ContentView.swift and App/WebViewBridge.swift (webview), App/CapacitorBridgeView.swift (capacitor) or App/TauriBridgeView.swift (tauri) only for a minimal bridge change. Never return App/\(appName)App.swift, any @main entry point, project.yml, package.json, capacitor.config.json, tauri.conf.json, Cargo.toml, Info.plist, assets or non-web/non-bridge files.
        - Some requests include a compact project-context digest and only the full contents of relevant existing files. Only edit files whose full contents are included, or new files. If you need an existing file whose full contents were omitted, reply with ONLY `NEED_FILES: path1, path2` — the app will include those files and retry automatically.
        - Keep the existing app working exactly as before and keep its look and feel unless the user asks for a visual change.
        \(promptSection(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs, appName: appName, iphoneDuo: iphoneDuo) ?? "")
        """
    }
}
