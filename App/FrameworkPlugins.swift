import Foundation
import AppKit
import CryptoKit

// MARK: - Device plugins

/// One selectable native device plugin for a framework plugin. For `webview`
/// these are lightweight Swift handlers in WebViewBridge.swift; for `capacitor`
/// they are official @capacitor/* npm packages that ship SPM packages.
struct FrameworkDevicePlugin: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let summary: String
    let npmPackage: String?
    let requiredPermissions: [AppPermission]
    let jsExample: String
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
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "Light, medium, heavy, success, warning and error feedback through UIKit feedback generators.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"haptics\", style: \"light\" });"),
            FrameworkDevicePlugin(id: "share", name: "Share sheet", summary: "Share text, links or files with the system UIActivityViewController sheet.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"share\", text: \"Hello\", url: \"https://example.com\" });"),
            FrameworkDevicePlugin(id: "device-info", name: "Device info", summary: "Read device name, model, iOS version and a stable per-install identifier.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"deviceInfo\", requestId: \"info-1\" });"),
            FrameworkDevicePlugin(id: "clipboard", name: "Clipboard", summary: "Copy text to and read text from UIPasteboard.", npmPackage: nil, requiredPermissions: [], jsExample: "window.webkit.messageHandlers.nativeBridge.postMessage({ action: \"clipboard\", operation: \"read\", requestId: \"clip-1\" });")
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
            FrameworkDevicePlugin(id: "camera", name: "Camera", summary: "@capacitor/camera — take photos or pick from the photo library. Adds Camera, Photo Library and Save-to-Photos Info.plist keys.", npmPackage: "@capacitor/camera", requiredPermissions: [.camera, .photoLibrary, .photoLibraryAdd], jsExample: "await Capacitor.Plugins.Camera.getPhoto({ quality: 90, resultType: \"uri\" });"),
            FrameworkDevicePlugin(id: "geolocation", name: "Geolocation", summary: "@capacitor/geolocation — current position and watch location. Adds Location When In Use Info.plist key.", npmPackage: "@capacitor/geolocation", requiredPermissions: [.locationWhenInUse], jsExample: "await Capacitor.Plugins.Geolocation.getCurrentPosition();"),
            FrameworkDevicePlugin(id: "haptics", name: "Haptics", summary: "@capacitor/haptics — impact and notification haptic feedback.", npmPackage: "@capacitor/haptics", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Haptics.impact({ style: \"MEDIUM\" });"),
            FrameworkDevicePlugin(id: "filesystem", name: "Filesystem", summary: "@capacitor/filesystem — read and write files in app storage.", npmPackage: "@capacitor/filesystem", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Filesystem.writeFile({ path: \"notes/a.txt\", data: \"Hello\", directory: \"DATA\" });"),
            FrameworkDevicePlugin(id: "preferences", name: "Preferences", summary: "@capacitor/preferences — small key/value storage that persists across launches.", npmPackage: "@capacitor/preferences", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Preferences.set({ key: \"theme\", value: \"dark\" });"),
            FrameworkDevicePlugin(id: "share", name: "Share", summary: "@capacitor/share — native share sheet for text and links.", npmPackage: "@capacitor/share", requiredPermissions: [], jsExample: "await Capacitor.Plugins.Share.share({ title: \"Hello\", text: \"From my app\" });"),
            FrameworkDevicePlugin(id: "local-notifications", name: "Local notifications", summary: "@capacitor/local-notifications — schedule local reminders; asks notification permission at runtime (no Info.plist key).", npmPackage: "@capacitor/local-notifications", requiredPermissions: [], jsExample: "await Capacitor.Plugins.LocalNotifications.requestPermissions();")
        ],
        requiresNodeMajor: 24,
        requiresXcodeMajor: 27,
        minimumIOS: "16.0"
    )

    static let all: [FrameworkPlugin] = [webview, capacitor]

    static func plugin(id: String?) -> FrameworkPlugin? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    static func devicePlugin(frameworkID: String?, devicePluginID: String) -> FrameworkDevicePlugin? {
        plugin(id: frameworkID)?.devicePlugins.first { $0.id == devicePluginID }
    }
}

// MARK: - SQLite persistence (both plugins off by default)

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
        case openURL(String)

        var buttonTitle: String {
            switch self {
            case .installManagedNode: return "Install"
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

    static func commandOutput(executable: String, arguments: [String], timeout: TimeInterval = 10) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.environment = environmentWithToolchain()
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
    /// Node.js runtime and any npm cache). Project node_modules folders on disk
    /// are never touched. Returns the bytes removed.
    @discardableResult
    static func removeManagedCapacitorRuntime() -> Int64 {
        let fm = FileManager.default
        let root = managedFrameworksRoot()
        guard fm.fileExists(atPath: root.path) else { return 0 }
        var bytes: Int64 = 0
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                    bytes += Int64(values.fileSize ?? 0)
                }
            }
        }
        do {
            try fm.removeItem(at: root)
            return bytes
        } catch {
            // Fall back to removing the private Node.js runtime if anything in
            // the root could not be removed.
            return removeManagedNode() ? bytes : 0
        }
    }

    /// Runs an explicit install/download action while streaming output. The UI
    /// always calls this from a user-pressed button; nothing installs silently.
    static func runInstall(_ remedy: FrameworkRequirement.Remedy?, onOutput: @escaping @MainActor (String) -> Void, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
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
                let ok = await installManagedNode(onOutput: onOutput)
                await MainActor.run { completion(ok) }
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

    /// Downloads the latest Node.js 24.x macOS arm64 tarball from nodejs.org,
    /// verifies its SHA-256 and extracts it into the user's Library folder.
    static func installManagedNode(onOutput: @escaping @MainActor (String) -> Void) async -> Bool {
        let fm = FileManager.default
        let root = managedFrameworksRoot()
        let nodeDir = managedNodeDirectory()
        let tempDir = fm.temporaryDirectory.appendingPathComponent("iosba-node-install-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            await onOutput("Could not create a temporary folder: \(error.localizedDescription)")
            return false
        }
        await onOutput("Installing a private Node.js 24+ runtime in ~/Library/Application Support/iOS Build Assistant/Frameworks/node …")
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
        guard let (downloadURL, response) = try? await URLSession.shared.download(from: archiveURL) else {
            await onOutput("Download failed. Check your internet connection and try again.")
            return false
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard statusCode == 200 else {
            await onOutput("Download failed with HTTP status \(statusCode).")
            return false
        }
        do {
            try? fm.removeItem(at: archive)
            try fm.moveItem(at: downloadURL, to: archive)
        } catch {
            await onOutput("Could not save the downloaded archive: \(error.localizedDescription)")
            return false
        }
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
    static let capacitorMajor = "9"
    static let capacitorCoreVersion = "^9.2.1"
    static let capacitorCLIVersion = "^9.2.1"
    static let capacitorPluginVersion = "^9.0.0"
    static let capacitorFoldablePackage = "@erkamyaman/capacitor-foldable"
    static let capacitorFoldableVersion = "^9.2.0"
    static let capacitorFoldableVersionLine = "9"

    static func isWebFramework(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == webviewID || id == capacitorID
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

    static func isWebFilePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        guard lower.hasPrefix("www/") else { return false }
        let ext = (lower as NSString).pathExtension
        return webExtensions.contains(ext)
    }

    static func isAllowedPlaygroundPath(_ path: String, appName: String, frameworkID: String) -> Bool {
        if isWebFilePath(path) { return true }
        if frameworkID == webviewID {
            return path == "App/ContentView.swift" || path == "App/WebViewBridge.swift"
        }
        if frameworkID == capacitorID {
            return path == "App/ContentView.swift" || path == "App/CapacitorBridgeView.swift"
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
        if fm.fileExists(atPath: folder.appendingPathComponent("www/index.html").path) {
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

    /// Extracts selected Capacitor device plugins from package.json when metadata is missing.
    static func detectedDevicePlugins(in folder: URL, frameworkID: String?) -> [String] {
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

    // MARK: Prompt sections

    /// Keeps an existing Capacitor project's package.json dependencies in
    /// sync with the per-app device plugin checklist (Edit with AI). Preserves
    /// scripts and unrelated dependencies; returns true when written.
    @discardableResult
    static func updateCapacitorPackageJSON(in folder: URL, devicePluginIDs: [String], iphoneDuo: Bool = false) -> Bool {
        let url = folder.appendingPathComponent("package.json")
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.capacitorID)
        var object: [String: Any] = ["name": folder.lastPathComponent, "private": true, "version": "0.1.0"]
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
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: id)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: id, devicePluginID: $0) }
        var text = """

        FRAMEWORK PLUGIN — \(plugin.name) (ACTIVE):
        This app is a \(plugin.name) web app, not a native SwiftUI app. Build ALL UI, navigation, state, business logic, styling and data handling in modern HTML5, CSS3 and JavaScript inside the www/ folder. The entry point is www/index.html; split code into www/styles.css, www/app.js and any additional .html/.css/.js/.ts/.json/.svg files under www/.
        Keep Swift code to the strictest minimum: only the thin bridge already supplied by the scaffold is needed (App/ContentView.swift and App/WebViewBridge.swift for webview, or App/ContentView.swift and App/CapacitorBridgeView.swift for capacitor). You may update App/ContentView.swift or the bridge file only if a tiny bridge change is genuinely required; never add SwiftUI screens, stores or models for app UI. Never include App/\(appName)App.swift or any @main entry point.
        Do not apply SwiftUI multi-screen or view-hierarchy rules to the app screens; build every screen as web UI. Use responsive CSS (flexbox/grid, env(safe-area-inset-*), media queries, viewport-fit=cover) instead.
        Return complete file blocks in this format, e.g.:
        ===FILE: www/index.html===
        ...complete HTML...
        ===END FILE===
        ===FILE: www/styles.css===
        ...complete CSS...
        ===END FILE===
        ===FILE: www/app.js===
        ...complete JavaScript...
        ===END FILE===
        Allowed file paths: www/ (html, css, js, ts, json, svg) and only the thin Swift bridge files above. Do not return project.yml, package.json, capacitor.config.json, assets or @main files. Keep all files UTF-8 text without Markdown fences.
        """
        if id == webviewID {
            text += """


            Vanilla WebView native bridge API:
            - JavaScript calls window.webkit.messageHandlers.nativeBridge.postMessage({...}). Only the checked plugins below are compiled into WebViewBridge.swift; do not use unselected plugins or browser-only fallbacks for them.
            """
        } else {
            text += """


            Capacitor 9 JavaScript API (Capacitor is injected into the WebView by the native shell; use Capacitor.Plugins.<PluginName>):
            - Use Capacitor.Plugins.Camera, Geolocation, Haptics, Filesystem, Preferences, Share or LocalNotifications only for the checked plugins below; do not use unselected plugins or browser-only fallbacks for them.
            - Capacitor core runs inside the bundled www/ folder; no bundler is required. Load any scripts with relative paths from www/index.html.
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
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: frameworkID)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: frameworkID, devicePluginID: $0) }
        let pluginLine = selectedPlugins.isEmpty ? "none — use only standard web APIs" : selectedPlugins.map(\.name).joined(separator: ", ")
        return "\n\nIMPORTANT — this is a \(name) web app project: build the whole app as a self-contained web app inside www/ (www/index.html, www/styles.css, www/app.js, …). Checked native device plugins: \(pluginLine). Use only those plugin APIs; do not write SwiftUI screens, Swift models or Swift permission code."

    }

    /// Highest-priority rules appended at the very end of the system prompt for
    /// web framework projects, overriding any SwiftUI sections from skills,
    /// memory, MCP context or shared guidance.
    static func webSystemOverride(frameworkID: String, devicePluginIDs: [String], appName: String) -> String {
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
        let selected = normalizedDevicePluginIDs(devicePluginIDs, frameworkID: frameworkID)
        let selectedPlugins = selected.compactMap { FrameworkCatalog.devicePlugin(frameworkID: frameworkID, devicePluginID: $0) }
        let pluginLine = selectedPlugins.isEmpty ? "none selected — use only standard web APIs" : selectedPlugins.map(\.name).joined(separator: ", ")
        let bridgeFiles = frameworkID == webviewID
            ? "App/ContentView.swift and App/WebViewBridge.swift"
            : "App/ContentView.swift and App/CapacitorBridgeView.swift"
        return """


        === WEB FRAMEWORK RULES — HIGHEST PRIORITY (OVERRIDES ALL EARLIER SECTIONS) ===
        - This project is a \(name) web app, NOT a native SwiftUI app. Every screen, control, navigation flow, state store, model and style lives in www/ as HTML5, CSS3 and JavaScript. The native Swift shell, Xcode project, Info.plist, app icon and npm/SPM wiring are already generated by the app.
        - Return ONLY complete file blocks for www/ paths (allowed extensions: .html, .css, .js, .ts, .json, .svg; www/index.html is required). You may return at most 1-2 thin existing Swift bridge files (\(bridgeFiles)) only if a tiny bridge change is genuinely required. Never return App/\(appName)App.swift, any @main entry point, SwiftUI views/models/stores/components, project.yml, package.json, capacitor.config.json, Info.plist, assets or Markdown fences.
        - Ignore any earlier SwiftUI, Swift, @Observable, NavigationStack, Components/DeveloperAboutView.swift, WidgetKit, Live Activities, App Intents, Swift Package Manager, Lottie, Swift Testing, AVFoundation, PhotosUI, CoreLocation or Info.plist code instructions — including skills, memory and MCP context — because they do not apply to this web app. Native permissions and Info.plist usage keys are already configured from the checked device plugins; implement native features ONLY through the checked plugin APIs, never with Swift permission code or browser getUserMedia fallbacks.
        - Checked native device plugins for this app: \(pluginLine). Integrate every checked plugin meaningfully in the app using its listed JS API; do not use unselected plugins.
        - Final answer format: a short <plan> block, then ===FILE: www/...=== … ===END FILE=== blocks with complete file contents. No commentary after the file blocks.
        """
    }

    static func createPromptBase(frameworkID: String, devicePluginIDs: [String], appName: String, bundleID: String, minimum: String, devices: String, iphoneDuo: Bool = false) -> String {
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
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
        - Only .swift files are syntax-checked with swiftc -parse; web files are validated for allowed paths, UTF-8 content and a required www/index.html entry point.

        Return only plain-text file blocks after the plan, with no JSON, no Markdown fences and no commentary outside the blocks:
        ===FILE: www/index.html===
        <!doctype html>...
        ===END FILE===
        ===FILE: www/styles.css===
        ...
        ===END FILE===
        ===FILE: www/app.js===
        ...
        ===END FILE===

        Structure:
        - www/index.html is required and must load www/styles.css and www/app.js with relative paths (or inline small extras). Make a polished, genuinely useful, responsive mobile web app with clear hierarchy, generous spacing, system fonts/colors, accessible labels and sensible empty states.
        - Build all screens, navigation, state and logic in HTML/CSS/JavaScript. Use localStorage or Capacitor Preferences for persistence when appropriate. Do not use external CDNs, remote scripts or network assets unless the user explicitly asks; keep it self-contained and offline-capable.
        - Add a viewport meta tag with width=device-width, initial-scale=1, viewport-fit=cover and respect env(safe-area-inset-*) in CSS.
        - Return 1 to 12 files: www/index.html, www/styles.css, www/app.js and optional extra files under www/. You may return at most 1-2 thin Swift bridge files only if absolutely required; do not create SwiftUI views, models, stores, Assets, project.yml, package.json or @main files.
        - Never include App/\(appName)App.swift or any @main entry point.
        \(promptSection(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs, appName: appName, iphoneDuo: iphoneDuo) ?? "")
        """
    }

    static func adaptPromptBase(frameworkID: String, devicePluginIDs: [String], appName: String, bundleID: String, minimum: String, devices: String, filePaths: [String], iphoneDuo: Bool = false) -> String {
        let plugin = FrameworkCatalog.plugin(id: frameworkID)
        let name = plugin?.name ?? frameworkID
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
        ===FILE: www/index.html===
        ...complete updated file...
        ===END FILE===
        ===FILE: www/app.js===
        ...complete updated file...
        ===END FILE===

        Adaptation rules:
        - Build all UI, navigation, state and logic in modern HTML5, CSS3 and JavaScript inside www/. www/index.html is the entry point. Return 1 to 12 files under www/ (html, css, js, ts, json, svg) and only the thin Swift bridge files below when truly needed.
        - Do not add SwiftUI screens, stores or multi-screen layout rules; all app screens live in www/.
        - You may update App/ContentView.swift and App/WebViewBridge.swift (webview) or App/CapacitorBridgeView.swift (capacitor) only for a minimal bridge change. Never return App/\(appName)App.swift, any @main entry point, project.yml, package.json, capacitor.config.json, Info.plist, assets or non-web/non-bridge files.
        - Some requests include a compact project-context digest and only the full contents of relevant existing files. Only edit files whose full contents are included, or new files. If you need an existing file whose full contents were omitted, reply with ONLY `NEED_FILES: path1, path2` — the app will include those files and retry automatically.
        - Keep the existing app working exactly as before and keep its look and feel unless the user asks for a visual change.
        \(promptSection(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs, appName: appName, iphoneDuo: iphoneDuo) ?? "")
        """
    }
}
