import Foundation
import CoreGraphics
import ImageIO

/// Godot 4 toolchain discovery for iOS exports (binary, version, iOS export
/// templates). No installation is performed by the app; missing tools are
/// reported with links in Settings → Frameworks and Doctor.
enum GodotToolchain {
    static let downloadURL = "https://godotengine.org/download/macos/"
    static let exportTemplateGuideURL = "https://docs.godotengine.org/en/stable/tutorials/export/exporting_projects.html"
    static let appBundleBinary = "/Applications/Godot.app/Contents/MacOS/Godot"
    static let fallbackBinaryName = "godot"

    /// Candidate Godot binaries in priority order: explicit override, PATH
    /// (`godot4`, `godot`), the macOS Godot.app bundle and Homebrew paths.
    static func binaryCandidates() -> [String] {
        var candidates: [String] = []
        if let override = ProcessInfo.processInfo.environment["IOSBA_GODOT_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            candidates.append(override)
        }
        for name in ["godot4", "godot"] {
            if let resolved = FrameworkRequirements.resolveExecutable(name) {
                candidates.append(resolved)
            }
        }
        candidates.append(appBundleBinary)
        candidates.append("/Applications/Godot.app/Contents/MacOS/godot")
        candidates.append("/opt/homebrew/bin/godot")
        candidates.append("/usr/local/bin/godot")
        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    static func binaryPath() -> String? {
        binaryCandidates().first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func version(binary: String? = nil) -> String? {
        guard let path = binary ?? binaryPath() else { return nil }
        let result = FrameworkRequirements.commandOutput(executable: path, arguments: ["--version"], timeout: 10)
        guard let raw = result?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        // "4.3.stable.official.77dcf97d8" → "4.3"
        let token = raw.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? raw
        let parts = token.split(separator: ".").prefix(2).joined(separator: ".")
        return parts.isEmpty ? token : parts
    }

    /// Export templates directory: `~/Library/Application Support/Godot/export_templates`.
    static func exportTemplatesRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Godot/export_templates", isDirectory: true)
    }

    /// Returns the installed iOS template archive/folder for a Godot version
    /// (`<version>.stable/ios.zip` or an `ios.xcframework`/`ios` directory), or
    /// any version folder that contains iOS templates when the exact version
    /// string is unknown.
    static func iosExportTemplates(home: URL = FileManager.default.homeDirectoryForCurrentUser, version: String? = nil) -> URL? {
        let fm = FileManager.default
        let root = exportTemplatesRoot(home: home)
        guard fm.fileExists(atPath: root.path) else { return nil }
        let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
        let preferred: URL?
        if let version, !version.isEmpty {
            let candidates = [version, "\(version).stable", "\(version).beta1"]
            preferred = candidates.compactMap { name in folders.first { $0.lastPathComponent == name } }.first
        } else {
            preferred = folders.first
        }
        let ordered = (preferred.map { [$0] } ?? []) + folders.filter { $0 != preferred }
        for folder in ordered {
            for candidate in ["ios.zip", "ios.xcframework", "ios"] {
                let url = folder.appendingPathComponent(candidate)
                if fm.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    static func hasIOSExportTemplates(home: URL = FileManager.default.homeDirectoryForCurrentUser, version: String? = nil) -> Bool {
        iosExportTemplates(home: home, version: version) != nil
    }

    /// True when the export failure output is a Godot setup/template problem
    /// (missing export template, missing preset, not configured for export)
    /// rather than a Swift compiler error.
    static func isExportSetupFailure(_ output: String) -> Bool {
        let lower = output.lowercased()
        let markers = [
            "export template", "export_template", "export_templates",
            "no export template", "template not found", "missing export template",
            "not configured for export", "export preset", "no preset named",
            "failed to export", "error exporting", "export failed",
            "can't open file 'res://", "could not find export template",
            "godot: command not found"
        ]
        return markers.contains { lower.contains($0) }
    }

    /// Architectures contained in a static library (via `lipo -archs`).
    static func libraryArchitectures(at url: URL) -> [String] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let result = FrameworkRequirements.commandOutput(executable: "/usr/bin/lipo", arguments: ["-archs", url.path], timeout: 10) ?? ""
        return result.split(whereSeparator: { $0.isWhitespace }).map(String.init).sorted()
    }

    /// True when the Godot iOS export templates' simulator `libgodot.a`
    /// contains an arm64 slice (required for Apple Silicon Simulator builds).
    /// Some official templates (for example Godot 4.8.0) ship an x86_64-only
    /// simulator slice, which cannot link with an arm64 Simulator target.
    static func simulatorLibrarySupportsAppleSilicon(exportFolder: URL, appName: String) -> Bool {
        let fm = FileManager.default
        let xcf = exportFolder.appendingPathComponent("\(appName).xcframework", isDirectory: true)
        let candidates = [
            xcf.appendingPathComponent("ios-arm64_x86_64-simulator/libgodot.a"),
            xcf.appendingPathComponent("ios-arm64-simulator/libgodot.a")
        ]
        guard let lib = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return true }
        let archs = libraryArchitectures(at: lib)
        guard !archs.isEmpty else { return true }
        return archs.contains("arm64")
    }

    /// Runs `godot --headless --path <godotDir> --quit` on an existing Godot
    /// project and returns parse/script errors reported by Godot. Returns nil
    /// when the Godot binary is missing or could not be started.
    static func checkProject(godotDir: URL, timeout: TimeInterval = 35) -> (ok: Bool, errors: [String])? {
        guard let binary = binaryPath() else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--headless", "--path", godotDir.path, "--quit"]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let finish = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finish.signal() }
        if finish.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(decoding: data, as: UTF8.self)
        let errors = output.components(separatedBy: .newlines).filter { line in
            let lower = line.lowercased()
            return lower.contains("script error") || lower.contains("parse error") || lower.contains("failed loading resource")
                || (lower.contains("error:") && (lower.contains(".gd") || lower.contains(".tscn") || lower.contains(".tres")))
        }
        return (errors.isEmpty, Array(errors.prefix(6)))
    }

    /// Lightweight headless Godot check: writes the existing `godot/` folder
    /// (plus the new/changed files) to a temp copy and runs
    /// `godot --headless --path <tmp> --quit`, returning a short error summary
    /// when Godot reports script/scene parse errors. Returns nil when the binary
    /// is unavailable or the project loads cleanly.
    static func syntaxIssue(projectFolder: URL?, appName: String, files: [AgentFile], timeout: TimeInterval = 35) -> String? {
        guard let binary = binaryPath() else { return nil }
        let fm = FileManager.default
        let top = fm.temporaryDirectory.appendingPathComponent("iosba-godot-check-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: top) }
        let godotDir = top.appendingPathComponent("godot", isDirectory: true)
        do {
            try fm.createDirectory(at: godotDir, withIntermediateDirectories: true)
            // Copy the existing godot project files (skipping .godot cache).
            if let projectFolder {
                let roots = [projectFolder.appendingPathComponent("godot", isDirectory: true),
                             projectFolder.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("godot", isDirectory: true)]
                if let existing = roots.first(where: { fm.fileExists(atPath: $0.path) }),
                   let enumerator = fm.enumerator(at: existing, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for case let url as URL in enumerator {
                        if url.path.contains("/.godot/") { continue }
                        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                        let rel = String(url.path.dropFirst(existing.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        guard !rel.isEmpty else { continue }
                        let dest = godotDir.appendingPathComponent(rel)
                        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? fm.copyItem(at: url, to: dest)
                    }
                }
            }
            for file in files where file.path.lowercased().hasPrefix("godot/") {
                let rel = String(file.path.dropFirst("godot/".count))
                let dest = godotDir.appendingPathComponent(rel)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.contents.write(to: dest, atomically: true, encoding: .utf8)
            }
            // A project must have project.godot for --path checks.
            if !fm.fileExists(atPath: godotDir.appendingPathComponent("project.godot").path) {
                try GodotProjectFiles.projectGodot(appName: appName, devicePluginIDs: []).write(to: godotDir.appendingPathComponent("project.godot"), atomically: true, encoding: .utf8)
            }
        } catch {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["--headless", "--path", godotDir.path, "--quit"]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let finish = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finish.signal() }
        if finish.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(decoding: data, as: UTF8.self)
        let lines = output.components(separatedBy: .newlines)
        let errors = lines.filter { line in
            let lower = line.lowercased()
            return lower.contains("script error") || lower.contains("parse error") || lower.contains("failed loading resource")
                || (lower.contains("error:") && (lower.contains(".gd") || lower.contains(".tscn") || lower.contains(".tres")))
        }.prefix(4)
        guard !errors.isEmpty else { return nil }
        return errors.joined(separator: " | ")
    }
}

/// Generates the Godot 4 project files for a new `.godot4` project and keeps
/// the export preset in sync with the selected native device plugins.
enum GodotProjectFiles {
    static let allowedExtensions: Set<String> = ["gd", "tscn", "tres", "godot", "cfg", "json", "svg", "png"]
    static let root = "godot"

    static func projectGodot(appName: String, devicePluginIDs: [String], version: String = "0.1.0") -> String {
        let selected = selectedPlugins(devicePluginIDs)
        let pluginList = selected.map(\.id).joined(separator: ",")
        return """
        ; Engine configuration file for \(appName) — generated by iOS Build Assistant.
        config_version=5

        [application]

        config/name="\(appName)"
        config/version="\(version)"
        run/main_scene="res://scenes/Main.tscn"
        config/features=PackedStringArray("4.3", "Mobile")
        config/icon="res://icon.svg"
        config/quit_on_go_back=false

        [display]

        window/size/viewport_width=393
        window/size/viewport_height=852
        window/size/window_width_override=393
        window/size/window_height_override=852
        window/stretch/mode="canvas_items"
        window/stretch/aspect="expand"
        window/handheld/orientation=1
        window/size/resizable=true

        [input_devices]

        pointing/emulate_touch_from_mouse=true

        [rendering]

        renderer/rendering_method="mobile"
        renderer/rendering_method.mobile="mobile"
        textures/vram_compression/import_etc2_astc=true
        environment/defaults/default_clear_color=Color(0.07, 0.09, 0.12, 1)

        [iosba]

        device_plugins="\(pluginList)"
        """
    }

    /// Repairs settings the iOS export preset requires in `project.godot`.
    /// AI-generated Godot projects can omit ETC2/ASTC compression (fatal:
    /// "ETC2/ASTC texture compression is required for iOS export") or place
    /// `emulate_touch_from_mouse` in the `[input]` action section (Godot warns
    /// "Attempted to load invalid input action from setting at
    /// input/emulate_touch_from_mouse"). The canonical keys are
    /// `rendering/textures/vram_compression/import_etc2_astc=true` and
    /// `input_devices/pointing/emulate_touch_from_mouse=true`.
    static func enforcedIOSProjectSettings(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")

        func sectionName(_ line: String) -> String? {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 else { return nil }
            return String(trimmed.dropFirst().dropLast())
        }

        func keyName(_ line: String) -> String? {
            guard let eq = line.firstIndex(of: "=") else { return nil }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            return key.isEmpty ? nil : key
        }

        // Remove the invalid [input]/emulate_* lines (they belong in [input_devices]).
        var currentSection = ""
        var index = 0
        while index < lines.count {
            if let name = sectionName(lines[index]) {
                currentSection = name
                index += 1
                continue
            }
            if currentSection == "input", let key = keyName(lines[index]), key == "emulate_touch_from_mouse" || key == "emulate_mouse_from_touch" {
                lines.remove(at: index)
                continue
            }
            index += 1
        }
        // Drop an [input] section that became empty after removing those lines.
        if let headerIndex = lines.firstIndex(where: { sectionName($0) == "input" }) {
            var end = headerIndex + 1
            while end < lines.count, sectionName(lines[end]) == nil { end += 1 }
            let hasContent = lines[(headerIndex + 1)..<end].contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !hasContent { lines.removeSubrange(headerIndex..<end) }
        }

        func setKey(_ key: String, to value: String, in section: String) {
            guard let headerIndex = lines.firstIndex(where: { sectionName($0) == section }) else {
                if lines.last?.isEmpty == false { lines.append("") }
                lines.append("[\(section)]")
                lines.append("")
                lines.append("\(key)=\(value)")
                return
            }
            var end = headerIndex + 1
            while end < lines.count, sectionName(lines[end]) == nil { end += 1 }
            if let existing = (headerIndex + 1..<end).first(where: { keyName(lines[$0]) == key }) {
                lines[existing] = "\(key)=\(value)"
                return
            }
            // Insert after the last non-empty line in the section, before blanks/next header.
            var insertAt = end
            while insertAt > headerIndex + 1, lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty { insertAt -= 1 }
            lines.insert("\(key)=\(value)", at: insertAt)
        }

        setKey("textures/vram_compression/import_etc2_astc", to: "true", in: "rendering")
        setKey("pointing/emulate_touch_from_mouse", to: "true", in: "input_devices")
        return lines.joined(separator: "\n")
    }

    /// Godot's iOS export template writes hardcoded signing settings into the
    /// generated Xcode project: `CODE_SIGN_IDENTITY = "Apple Distribution"` in
    /// Release (and "Apple Development" in Debug) plus
    /// `DEVELOPMENT_TEAM = XXXXXXXXXX`. With our `CODE_SIGN_STYLE=Automatic`
    /// archive this causes "conflicting provisioning settings: automatically
    /// signed for development, but Apple Distribution manually specified".
    /// Removing the hardcoded identity lines and the placeholder team lets
    /// xcodebuild automatic signing use the real team/profile (and manual
    /// signing use its profile specifier), matching normal SwiftUI projects.
    static func repairedExportedXcodeProjectSettings(_ text: String) -> String {
        text.components(separatedBy: "\n").filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("CODE_SIGN_IDENTITY = "), trimmed.hasSuffix(";") { return false }
            if trimmed.hasPrefix("DEVELOPMENT_TEAM = "), trimmed.hasSuffix(";") {
                var value = String(trimmed.dropFirst("DEVELOPMENT_TEAM = ".count).dropLast())
                value = value.trimmingCharacters(in: .whitespaces)
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if value.isEmpty || value == "XXXXXXXXXX" { return false }
            }
            return true
        }.joined(separator: "\n")
    }

    /// Godot 4.8's iOS export validates every icon slot of the preset — a
    /// missing or empty slot fails the whole export with
    /// "Export Icons: Invalid icon (icons/settings_58x58): ''." even in
    /// export-project-only mode. The app therefore owns the icon set: exactly
    /// one PNG per slot, derived from the project's 1024 app icon and written
    /// into `godot/icons/` — the icons live in their own folder, installed
    /// (written/refreshed) before every export and deletable with the project,
    /// exactly like a framework plugin's own folder.
    static let exportIconSlots: [(key: String, pixels: Int)] = [
        ("app_store_1024x1024", 1024),
        ("iphone_120x120", 120),
        ("iphone_180x180", 180),
        ("ipad_152x152", 152),
        ("ipad_167x167", 167),
        ("ios_128x128", 128),
        ("ios_136x136", 136),
        ("ios_192x192", 192),
        ("notification_40x40", 40),
        ("notification_60x60", 60),
        ("notification_76x76", 76),
        ("notification_114x114", 114),
        ("settings_58x58", 58),
        ("settings_87x87", 87),
        ("spotlight_80x80", 80),
        ("spotlight_120x120", 120)
    ]

    /// Renders `sourcePNG` into an opaque sRGB square PNG of exactly `pixels`
    /// (aspect-fill, center-cropped like the app-icon normalizer).
    static func exportIconPNG(from sourcePNG: Data, pixels: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(sourcePNG as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]) ?? CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.interpolationQuality = .high
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        let scale = max(CGFloat(pixels) / srcW, CGFloat(pixels) / srcH)
        let drawW = srcW * scale
        let drawH = srcH * scale
        context.draw(image, in: CGRect(x: (CGFloat(pixels) - drawW) / 2, y: (CGFloat(pixels) - drawH) / 2, width: drawW, height: drawH))
        guard let outputImage = context.makeImage() else { return nil }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, outputImage, nil)
        CGImageDestinationFinalize(destination)
        return mutable as Data
    }

    /// Makes the Godot iOS export pass its icon validation no matter what the
    /// preset contains: resolves the project's 1024 app icon (app asset, then
    /// `appIconPNG`, then the bundled default), writes every slot of
    /// `exportIconSlots` into `godot/icons/` and points the preset's
    /// `icons/<slot>` entries at the files. The project's app icon stays the
    /// single source of truth — hand-edited icon entries are normalized to the
    /// generated set. Returns true when anything was written or repaired.
    @discardableResult
    static func ensureExportIcons(godotDir: URL, appName: String, appIconPNG: Data? = nil, fileManager: FileManager = .default, log: ((String) -> Void)? = nil) -> Bool {
        let fm = fileManager
        // 1. Resolve the 1024 source icon: the project's AppIcon asset on disk
        //    (both scaffold layouts), then the passed data (e.g. from the
        //    database), then the bundled default — the export never fails
        //    because of a missing source icon.
        let appIconAsset = "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
        var source: Data?
        for candidate in [
            godotDir.deletingLastPathComponent().appendingPathComponent(appIconAsset),
            godotDir.deletingLastPathComponent().appendingPathComponent(appName, isDirectory: true).appendingPathComponent(appIconAsset),
            godotDir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(appName, isDirectory: true).appendingPathComponent(appIconAsset)
        ] where source == nil {
            source = try? Data(contentsOf: candidate)
        }
        if source == nil { source = appIconPNG }
        if source == nil, let bundled = AppIconGenerator.defaultAppIconPNG() { source = bundled }
        guard let sourcePNG = source else {
            log?("Godot iOS export icons: no source app icon available — skipped.\n")
            return false
        }
        // 2. Write every slot into godot/icons/ at its exact pixel size
        //    (skipping files that already match the rendered output).
        let iconsDir = godotDir.appendingPathComponent("icons", isDirectory: true)
        var written = 0
        for slot in exportIconSlots {
            let url = iconsDir.appendingPathComponent("\(slot.key).png")
            guard let png = exportIconPNG(from: sourcePNG, pixels: slot.pixels) else { continue }
            if let existing = try? Data(contentsOf: url), existing == png { continue }
            do {
                try fm.createDirectory(at: iconsDir, withIntermediateDirectories: true)
                try png.write(to: url, options: .atomic)
                written += 1
            } catch {
                log?("Godot iOS export icons: could not write \(slot.key).png — \(error.localizedDescription)\n")
            }
        }
        // 3. Point every icons/<slot> preset entry at the generated files.
        let presetURL = godotDir.appendingPathComponent("export_presets.cfg")
        var presetChanged = false
        if let preset = try? String(contentsOf: presetURL, encoding: .utf8) {
            let updated = presetWithExportIconEntries(preset)
            if updated != preset {
                try? updated.write(to: presetURL, atomically: true, encoding: .utf8)
                presetChanged = true
            }
        }
        if written > 0 || presetChanged {
            log?("Godot iOS export icons: wrote \(written) icon\(written == 1 ? "" : "s") into godot/icons/ (all 16 iOS slots from the project app icon) and wired them into the export preset — Godot 4.8 requires every slot.\n")
        }
        return written > 0 || presetChanged
    }

    /// Reads the pixel width==height of a PNG, nil when it is not a decodable PNG.
    static func pngPixelSize(of data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width == height else { return nil }
        return width
    }

    /// Ensures every `icons/<slot>="res://icons/<slot>.png"` entry exists in
    /// the preset's options section, replacing existing (empty or foreign)
    /// entries. Missing entries are inserted after the last existing icons/
    /// line, after application/icon_interpolation, or before the section that
    /// follows [preset.0.options].
    static func presetWithExportIconEntries(_ preset: String) -> String {
        var lines = preset.components(separatedBy: "\n")
        // Replace existing entries in place.
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let slot = exportIconSlots.first(where: { trimmed.hasPrefix("icons/\($0.key)=") }) else { continue }
            let replacement = #"icons/\#(slot.key)="res://icons/\#(slot.key).png""#
            if trimmed != replacement {
                lines[index] = replacement
            }
        }
        // Insert entries that are missing entirely.
        let missing = exportIconSlots.filter { slot in
            !lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("icons/\(slot.key)=") }
        }
        guard !missing.isEmpty else { return lines.joined(separator: "\n") }
        let insertions = missing.map { #"icons/\#($0.key)="res://icons/\#($0.key).png""# }
        var insertAt: Int
        if let lastIconIndex = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("icons/") }) {
            insertAt = lastIconIndex + 1
        } else if let interpolationIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("application/icon_interpolation=") }) {
            insertAt = interpolationIndex + 1
        } else if let optionsIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[preset.0.options]" }) {
            var next = optionsIndex + 1
            while next < lines.count, !lines[next].trimmingCharacters(in: .whitespaces).hasPrefix("[") { next += 1 }
            while next > optionsIndex + 1, lines[next - 1].trimmingCharacters(in: .whitespaces).isEmpty { next -= 1 }
            insertAt = next
        } else {
            insertAt = lines.count
        }
        lines.insert(contentsOf: insertions, at: min(insertAt, lines.count))
        return lines.joined(separator: "\n")
    }

    static func exportPresetsCFG(appName: String, bundleID: String, version: String, buildNumber: String, minimumIOS: String, devicePluginIDs: [String]) -> String {
        let selected = selectedPlugins(devicePluginIDs)
        var options: [String] = []
        options.append("custom_template/debug=\"\"")
        options.append("custom_template/release=\"\"")
        options.append("architectures/arm64=true")
        options.append("application/bundle_identifier=\"\(bundleID)\"")
        options.append("application/signature=\"\"")
        // Godot 4.8 requires a 10-character App Store Team ID in the preset
        // even when only exporting the Xcode project; the app's build passes
        // the real team to xcodebuild (DEVELOPMENT_TEAM) when signing.
        options.append("application/app_store_team_id=\"XXXXXXXXXX\"")
        options.append("application/short_version=\"\(version)\"")
        options.append("application/version=\"\(buildNumber)\"")
        options.append("application/min_ios_version=\"\(minimumIOS)\"")
        options.append("application/is_share_extension=false")
        // The app runs xcodebuild itself (Simulator/Device, signing, install),
        // so Godot only generates the Xcode project and its assets.
        options.append("application/export_project_only=true")
        options.append("application/targeted_device_family=0")
        options.append("application/export_angle=0")
        options.append("application/icon_interpolation=4")
        // Godot 4.8 validates every iOS icon slot; the app writes the matching
        // PNG set into godot/icons/ (see GodotProjectFiles.ensureExportIcons).
        for slot in exportIconSlots {
            options.append("icons/\(slot.key)=\"res://icons/\(slot.key).png\"")
        }
        options.append("storyboard/use_launch_screen_storyboard=true")
        options.append("storyboard/image_scale_mode=0")
        // Privacy usage descriptions mirrored from the checked native plugins.
        let permissions = FrameworkSupport.requiredPermissions(frameworkID: FrameworkSupport.godotID, devicePluginIDs: selected.map(\.id))
        if permissions.contains(.camera) {
            options.append("privacy/camera_usage_description=\"\(escape(AppPermission.camera.purpose(appName: appName)))\"")
            options.append("iosba/camera=true")
        }
        if permissions.contains(.microphone) {
            options.append("privacy/microphone_usage_description=\"\(escape(AppPermission.microphone.purpose(appName: appName)))\"")
            options.append("iosba/microphone=true")
        }
        if permissions.contains(.photoLibrary) {
            options.append("privacy/photos_usage_description=\"\(escape(AppPermission.photoLibrary.purpose(appName: appName)))\"")
        }
        if permissions.contains(.photoLibraryAdd) {
            options.append("privacy/photos_add_usage_description=\"\(escape(AppPermission.photoLibraryAdd.purpose(appName: appName)))\"")
        }
        // Capability flags for the plugin checklist (recorded for the iOS
        // export and the agent prompt; Godot's official iOS preset uses the
        // privacy/* keys above and these iosba/* flags).
        let ids = Set(selected.map(\.id))
        if ids.contains("game-center") { options.append("iosba/game_center=true") }
        if ids.contains("haptics") { options.append("iosba/haptics=true") }
        if ids.contains("in-app-purchase") { options.append("iosba/in_app_purchase=true") }
        if ids.contains("push-notifications") { options.append("iosba/push_notifications=true") }
        let infoKeys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: FrameworkSupport.godotID, devicePluginIDs: selected.map(\.id))
        options.append("iosba/info_plist_keys=\"\(infoKeys.joined(separator: ","))\"")
        return """
        [preset.0]

        name="iOS"
        platform="iOS"
        runnable=true
        advanced_options=false
        dedicated_server=false
        custom_features=""
        export_filter="all_resources"
        include_filter=""
        exclude_filter=""
        export_path="../ios-export/\(appName).xcodeproj"
        encryption_include_filters=""
        encryption_exclude_filters=""
        encrypt_pck=false
        encrypt_directory=false
        script_export_mode=2

        [preset.0.options]

        \(options.joined(separator: "\n"))

        [iosba]

        device_plugins="\(selected.map(\.id).joined(separator: ","))"
        """
    }

    /// The Info.plist privacy keys required by the selected Godot plugins.
    static func infoPlistPrivacyKeys(devicePluginIDs: [String]) -> [String] {
        FrameworkSupport.requiredInfoPlistKeys(frameworkID: FrameworkSupport.godotID, devicePluginIDs: devicePluginIDs)
    }

    static func exportPresetFlags(devicePluginIDs: [String]) -> [String: Bool] {
        let ids = Set(selectedPlugins(devicePluginIDs).map(\.id))
        var flags: [String: Bool] = [:]
        for id in ids { flags[id] = true }
        flags["game_center"] = ids.contains("game-center")
        flags["haptics"] = ids.contains("haptics")
        flags["camera"] = ids.contains("camera")
        flags["in_app_purchase"] = ids.contains("in-app-purchase")
        flags["push_notifications"] = ids.contains("push-notifications")
        flags["microphone"] = ids.contains("microphone")
        return flags
    }

    static func mainScene(appName: String) -> String {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        return """
        [gd_scene load_steps=2 format=3 uid="uid://iosbagodot4main"]

        [ext_resource type="Script" path="res://scripts/Main.gd" id="1_main"]

        [node name="Main" type="Control"]
        layout_mode = 3
        anchors_preset = 15
        anchor_right = 1.0
        anchor_bottom = 1.0
        grow_horizontal = 2
        grow_vertical = 2
        script = ExtResource("1_main")

        [node name="Layout" type="MarginContainer" parent="."]
        layout_mode = 1
        anchors_preset = 15
        anchor_right = 1.0
        anchor_bottom = 1.0
        grow_horizontal = 2
        grow_vertical = 2
        theme_override_constants/margin_left = 24
        theme_override_constants/margin_top = 64
        theme_override_constants/margin_right = 24
        theme_override_constants/margin_bottom = 48

        [node name="VBox" type="VBoxContainer" parent="Layout"]
        layout_mode = 2
        alignment = 1

        [node name="Title" type="Label" parent="Layout/VBox"]
        layout_mode = 2
        theme_override_font_sizes/font_size = 30
        text = "\(escaped(appName))"
        horizontal_alignment = 1

        [node name="Subtitle" type="Label" parent="Layout/VBox"]
        layout_mode = 2
        theme_override_font_sizes/font_size = 16
        text = "Built with Godot 4"
        horizontal_alignment = 1
        """
    }

    static func mainScript(appName: String) -> String {
        func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        return """
        extends Control
        ## Starter screen for \(appName).
        ## Godot 4 (GDScript 2.0). Layout is portrait-friendly and keeps the
        ## content inside the iOS safe area; replace the nodes below with the
        ## real app screens.

        @onready var title_label: Label = get_node_or_null("Layout/VBox/Title")
        @onready var subtitle_label: Label = get_node_or_null("Layout/VBox/Subtitle")

        func _ready() -> void:
            if title_label != null:
                title_label.text = "\(escaped(appName))"
            if subtitle_label != null:
                subtitle_label.text = "Built with Godot 4"
            _apply_safe_area()
            get_viewport().size_changed.connect(_apply_safe_area)

        func _apply_safe_area() -> void:
            var layout := get_node_or_null("Layout") as MarginContainer
            if layout == null:
                return
            var safe := DisplayServer.get_display_safe_area()
            var window_size := DisplayServer.window_get_size()
            if safe.size.x <= 0 or window_size.x <= 0 or window_size.y <= 0:
                return
            var scale := Vector2(window_size) / Vector2(393.0, 852.0)
            var left := max(24.0, float(safe.position.x) / max(scale.x, 0.01))
            var top := max(44.0, float(safe.position.y) / max(scale.y, 0.01))
            var right_px := float(window_size.x - safe.position.x - safe.size.x)
            var bottom_px := float(window_size.y - safe.position.y - safe.size.y)
            var right := max(24.0, right_px / max(scale.x, 0.01))
            var bottom := max(24.0, bottom_px / max(scale.y, 0.01))
            layout.add_theme_constant_override("margin_left", int(left))
            layout.add_theme_constant_override("margin_top", int(top))
            layout.add_theme_constant_override("margin_right", int(right))
            layout.add_theme_constant_override("margin_bottom", int(bottom))
        """
    }

    static func iconSVG() -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128">
          <rect width="128" height="128" rx="28" fill="#1b2433"/>
          <path d="M28 40h72v48H28z" fill="none" stroke="#5aa9e6" stroke-width="6" stroke-linejoin="round"/>
          <circle cx="48" cy="58" r="6" fill="#5aa9e6" />
          <path d="M64 76h24" stroke="#5aa9e6" stroke-width="6" stroke-linecap="round"/>
        </svg>
        """
    }

    static func selectedPlugins(_ ids: [String]) -> [FrameworkDevicePlugin] {
        let normalized = FrameworkSupport.normalizedDevicePluginIDs(ids, frameworkID: FrameworkSupport.godotID)
        return normalized.compactMap { FrameworkCatalog.devicePlugin(frameworkID: FrameworkSupport.godotID, devicePluginID: $0) }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// Prompt text for Godot 4 framework projects: create/adapt bases, framework
/// section, user reminder, highest-priority system override and developer
/// identity rules. Kept separate from the web-framework prompts.
enum GodotPrompts {
    static func pluginLines(_ devicePluginIDs: [String]) -> String {
        let selected = GodotProjectFiles.selectedPlugins(devicePluginIDs)
        guard !selected.isEmpty else {
            return "- Native device plugins selected: none. Use only standard Godot 4 APIs (Input, DisplayServer, OS, AudioStream) and degrade gracefully when a feature is unavailable."
        }
        var lines = "\n- Native device plugins selected for this app (their export preset flags and Info.plist privacy keys are already synced into godot/export_presets.cfg): " + selected.map(\.name).joined(separator: ", ") + "."
        for plugin in selected {
            let keys = plugin.requiredPermissions.flatMap(\.infoPlistKeys)
            let keyNote = keys.isEmpty ? "no Info.plist usage key required" : "Info.plist keys: \(keys.joined(separator: ", "))"
            lines += "\n  • \(plugin.name) (\(plugin.id)): \(plugin.summary) Example GDScript: \(plugin.jsExample) (\(keyNote))."
        }
        return lines
    }

    static func section(appName: String, devicePluginIDs: [String]) -> String {
        """
        FRAMEWORK PLUGIN — Godot 4 (ACTIVE, iOS ONLY):
        This project is always an iOS app (iPhone/iPad) built with the single iOS export preset in godot/export_presets.cfg — never add Android, web, macOS, Windows or Linux export presets, other-platform project settings or platform-specific plugins. It is a Godot 4 project, NOT a native SwiftUI app and NOT a web app. Build ALL screens, gameplay, navigation, state, styling and data handling in Godot 4 using GDScript 2.0 (.gd), scenes (.tscn), resources (.tres) and project settings (.godot / .cfg) inside the godot/ folder. The entry scene is res://scenes/Main.tscn with script res://scripts/Main.gd; godot/project.godot is already configured for mobile rendering (renderer/rendering_method="mobile", portrait 393×852 viewport, stretch/mode="canvas_items", stretch/aspect="expand", touch emulation; it must keep rendering/textures/vram_compression/import_etc2_astc=true under [rendering] (required for iOS export) and pointing/emulate_touch_from_mouse=true under [input_devices] — never emulate_touch_from_mouse under [input]).

        Use clean Godot 4.x GDScript 2.0:
        - `extends Node2D` / `extends Control`, `@onready`, `@export`, `signal`, typed variables, `await get_tree().create_timer(...).timeout`, `Callable`/`Tween` APIs. Never use removed Godot 3 APIs (yield, KinematicBody2D, Spatial, instance(), .new() singletons, PoolStringArray).
        - Build mobile/touch apps: one-thumb controls, TouchScreenButton or `_unhandled_input(event)` with InputEventScreenTouch/InputEventScreenDrag, minimum 44×44 pt touch targets, no tiny hover-only controls.
        - Portrait/adaptive layout: use Control anchors and containers (VBoxContainer, HBoxContainer, MarginContainer, GridContainer, ScrollContainer) so the UI scales across every iPhone/iPad; respect safe areas with DisplayServer.get_display_safe_area() (see scripts/Main.gd) and avoid placing controls under the notch or home indicator.
        - Keep state in scene scripts or autoload singletons declared in project.godot; save user data with FileAccess/ConfigFile under user://.
        - Return complete files in ===FILE: godot/...=== ... ===END FILE=== blocks. Allowed paths: godot/ with extensions .gd, .tscn, .tres, .godot, .cfg, .json, .svg, .png. Never return Swift files, SwiftUI views/models, App/<AppName>App.swift, any @main entry point, project.yml, Info.plist or Markdown fences.
        - Keep godot/export_presets.cfg's export_path, bundle identifier and preset name intact (only adjust it if the request explicitly needs a preset option). The scaffold already provides godot/project.godot, godot/export_presets.cfg, godot/scenes/Main.tscn and godot/scripts/Main.gd.
        \(pluginLines(devicePluginIDs))
        The iOS shell, Xcode export project and Info.plist privacy keys are generated by the app from the Godot iOS export preset. Do not create an Xcode project or Swift code.
        """
    }

    static func createBase(appName: String, bundleID: String, minimum: String, devices: String, devicePluginIDs: [String]) -> String {
        """
        You are an expert Godot 4 mobile developer building a complete Godot 4 app for iOS. Return only Godot project source files under godot/; the Godot iOS export preset, Xcode export project and Info.plist privacy keys are supplied by the app.

        Project:
        - App name: \(appName)
        - Bundle ID: \(bundleID)
        - Minimum iOS: \(minimum)
        - Device support: \(devices)
        - Framework: Godot 4 for iOS only (iPhone/iPad, GDScript 2.0, mobile renderer, single iOS export preset)

        Workflow (plan, then build):
        - Start with a short <plan>...</plan> block containing 3-6 concise bullet lines: the screens/scenes, gameplay or state, data storage and the files you will write. It is shown in Agent output and is never saved as a file.
        - Then write every complete app file in the exact ===FILE: godot/...=== … ===END FILE=== block format. Do not add commentary after the files.
        - Only Godot script/scene files are used; .swift files are not allowed for this project. When the Godot binary is available the app runs a lightweight headless Godot check on the project; if it reports a script error, fix it in the next reply.

        Return only plain-text file blocks after the plan, with no JSON, no Markdown fences and no commentary outside the blocks:
        ===FILE: godot/project.godot===
        ; Engine configuration file.
        ...
        ===END FILE===
        ===FILE: godot/scenes/Main.tscn===
        [gd_scene load_steps=2 format=3]
        ...
        ===END FILE===
        ===FILE: godot/scripts/Main.gd===
        extends Control
        ...
        ===END FILE===

        Structure:
        - Keep res://scenes/Main.tscn as the main scene and res://scripts/Main.gd (or a script it references) as the entry script. You may return godot/project.godot to update settings (keep renderer/rendering_method="mobile", portrait viewport 393×852, stretch/mode="canvas_items", stretch/aspect="expand" and touch emulation via [input_devices] pointing/emulate_touch_from_mouse=true — never emulate_touch_from_mouse under [input] — plus [rendering] textures/vram_compression/import_etc2_astc=true required for iOS export).
        - Add scenes in godot/scenes/*.tscn, scripts in godot/scripts/*.gd (subfolders allowed), resources/autoloads as needed. Use res:// paths for all resource/scene references inside project files.
        - Make a genuinely useful, polished mobile app/game: clear hierarchy, generous touch targets, readable font sizes, empty states and safe-area aware layout (DisplayServer.get_display_safe_area()).
        - Persist data with ConfigFile or FileAccess under user:// (no external network/CDN calls unless the user asks).
        - Return 1 to 16 files under godot/ using only .gd, .tscn, .tres, .godot, .cfg, .json, .svg or .png extensions. Never return App/<AppName>App.swift, any @main entry point, SwiftUI files, project.yml or Info.plist.
        \(section(appName: appName, devicePluginIDs: devicePluginIDs))
        """
    }

    static func adaptBase(appName: String, bundleID: String, minimum: String, devices: String, filePaths: [String], devicePluginIDs: [String]) -> String {
        """
        You are an expert Godot 4 mobile developer adapting an EXISTING Godot 4 project in place. The app already works and the user wants to add or change something without starting over. Preserve the original concept, visual identity, scenes, data and behaviour; make the smallest coherent set of changes that satisfies the request.

        Project:
        - App name: \(appName)
        - Bundle ID: \(bundleID)
        - Minimum iOS: \(minimum)
        - Device support: \(devices)
        - Framework: Godot 4 for iOS only (iPhone/iPad, GDScript 2.0, mobile renderer, single iOS export preset)
        - Existing source files: \(filePaths.joined(separator: ", "))

        Workflow (plan, then edit):
        - Start with a short <plan>...</plan> block with 3-6 concise bullet lines: what you will add, which existing Godot files you will update, and the new files you will create. It is shown in Agent output and is never saved.
        - Then return ONLY files that are new or changed in the exact ===FILE: godot/...=== … ===END FILE=== block format. Do not re-send unchanged files. Do not add commentary after the files.
        - Each changed file must be returned in full (complete file contents, not a diff). The files you return replace the existing files at the same relative paths; new paths are created.
        - Godot files are validated for allowed godot/ paths and non-empty UTF-8 content; .swift files are not allowed for this project. When the Godot binary is available the app runs a lightweight headless Godot check on the project; fix any script errors in the next reply.

        Adaptation rules:
        - Build all UI, gameplay, navigation, state and logic in Godot 4 inside godot/ using GDScript 2.0 and scenes (.tscn). Keep res://scenes/Main.tscn as the entry scene unless the request requires a different main scene.
        - Do not add SwiftUI screens, Swift models, web HTML/CSS/JS or multi-screen SwiftUI layout rules; all app screens live in godot/.
        - Never return App/<AppName>App.swift, any @main entry point, project.yml, Info.plist, Xcode project files or Markdown fences. Keep export_presets.cfg's preset name, export_path and bundle identifier intact.
        - Some requests include a compact project-context digest and only the full contents of relevant existing files. Only edit files whose full contents are included, or new files. If you need an existing file whose full contents were omitted, reply with ONLY `NEED_FILES: path1, path2` — the app will include those files and retry automatically.
        - Keep the existing app working exactly as before and keep its look and feel unless the user asks for a visual change.
        \(section(appName: appName, devicePluginIDs: devicePluginIDs))
        """
    }

    static func reminder(devicePluginIDs: [String]) -> String {
        let names = GodotProjectFiles.selectedPlugins(devicePluginIDs).map(\.name)
        let pluginLine = names.isEmpty ? "none — use only standard Godot 4 APIs" : names.joined(separator: ", ")
        return "\n\nIMPORTANT — this is a Godot 4 iOS-only project: build the whole app inside godot/ using GDScript 2.0 (.gd), scenes (.tscn), resources (.tres) and project.godot (mobile renderer, portrait 393×852, canvas_items stretch). Only the iOS export preset is used — never add Android, web, macOS/Windows/Linux exports. Checked native device plugins: \(pluginLine). Use only those plugin/engine APIs; do not write SwiftUI screens, Swift models or Swift permission code."
    }

    static func systemOverride(appName: String, devicePluginIDs: [String]) -> String {
        let names = GodotProjectFiles.selectedPlugins(devicePluginIDs).map(\.name)
        let pluginLine = names.isEmpty ? "none selected — use only standard Godot 4 APIs" : names.joined(separator: ", ")
        return """


        === GODOT 4 FRAMEWORK RULES — HIGHEST PRIORITY (OVERRIDES ALL EARLIER SECTIONS) ===
        - This project is always a Godot 4 **iOS-only** app (iPhone/iPad) using the single iOS export preset in godot/export_presets.cfg. Never add Android, web, macOS, Windows or Linux export presets/settings or platform-specific plugins. It is NOT a native SwiftUI app and NOT an HTML/CSS/JS web app. Every screen, control, gameplay rule, state store, model and style lives in godot/ as GDScript 2.0 (.gd), scenes (.tscn), resources (.tres) and project settings (.godot/.cfg). The iOS export preset, Xcode export project, Info.plist privacy keys and app icon wiring are already generated by the app.
        - Return ONLY complete ===FILE: godot/...=== … ===END FILE=== blocks (allowed extensions: .gd, .tscn, .tres, .godot, .cfg, .json, .svg, .png). Never return App/\(appName)App.swift, any @main entry point, Swift/SwiftUI files, HTML/CSS/JS web files, project.yml, Info.plist, Xcode project files, assets or Markdown fences.
        - Ignore any earlier SwiftUI, Swift, @Observable, NavigationStack, HTML/CSS/JS, WKWebView, Capacitor, Tauri, WidgetKit, Live Activities, App Intents, Swift Package Manager, Lottie, Swift Testing, AVFoundation, PhotosUI or CoreLocation code instructions — including skills, memory and MCP context — because they do not apply to this Godot 4 project. Native device features use ONLY the checked Godot device plugins/engine APIs; the privacy keys are already in the iOS export preset.
        - Use Godot 4.x GDScript 2.0 only (no Godot 3 APIs such as yield, KinematicBody2D, Spatial or instance()). Respect touch input, 44pt touch targets and safe areas via DisplayServer.get_display_safe_area(); keep the adaptive portrait layout (stretch/mode="canvas_items", stretch/aspect="expand"). Keep project.godot export-ready: [rendering] textures/vram_compression/import_etc2_astc=true and [input_devices] pointing/emulate_touch_from_mouse=true (never emulate_touch_from_mouse under [input]).
        - Checked native device plugins for this app: \(pluginLine). Integrate every checked plugin meaningfully; do not use unselected plugins or browser getUserMedia fallbacks.
        - Final answer format: a short <plan> block, then ===FILE: godot/...=== … ===END FILE=== blocks with complete file contents. No commentary after the file blocks.
        """
    }

    static func developerIdentity(name: String, hasLogo: Bool) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || hasLogo else { return "" }
        var lines = ["", "", "DEVELOPER IDENTITY — REQUIRED FOR THIS GODOT APP:"]
        if !trimmed.isEmpty {
            lines.append("- Developer/studio name: \"\(trimmed)\". Use this exact spelling and capitalization in a Credits/About scene, footer or settings/about panel and in accessibility text on controls. Do not insert spaces between words or change capitalization.")
        }
        if hasLogo {
            lines.append("- The developer logo is bundled at res://DeveloperLogo.png (godot/DeveloperLogo.png). Show it in the Credits/About scene with a TextureRect loading preload(\"res://DeveloperLogo.png\") and do not return or overwrite DeveloperLogo.png.")
        }
        lines.append("- Never credit a different developer, invent another spelling, or omit the About/credits entry. Build the About/credits view in GDScript/Godot scenes; do not use SwiftUI or Components/DeveloperAboutView.swift.")
        return lines.joined(separator: "\n")
    }

    static func correctionPrompt(failure: String, appName: String, adapting: Bool, devicePluginIDs: [String]) -> String {
        let action = adapting ? "new or changed" : ""
        return """
        That response could not be used: \(failure)
        Reply again with ONLY the complete \(action) Godot 4 app files for this project, using this exact plain-text format (no JSON, no Markdown fences, no commentary outside blocks):
        ===FILE: godot/scenes/Main.tscn===
        [gd_scene load_steps=2 format=3]
        ...complete scene...
        ===END FILE===
        ===FILE: godot/scripts/Main.gd===
        extends Control
        ...complete GDScript 2.0 source...
        ===END FILE===
        Put ALL screens, gameplay, navigation, state, styling and data logic in godot/ using GDScript 2.0 (.gd), scenes (.tscn) and resources (.tres). Return 1 to 16 files under godot/ using only .gd, .tscn, .tres, .godot, .cfg, .json, .svg or .png extensions. Keep res://scenes/Main.tscn as the main scene and res://scripts/Main.gd as the entry script, and keep godot/project.godot's mobile renderer, portrait 393×852 viewport and canvas_items/expand stretch intact. Do not return Swift/SwiftUI files, HTML/CSS/JS, App/\(appName)App.swift, any @main entry point, project.yml, Info.plist, Xcode project files or Markdown fences. Use only Godot 4.x APIs and the checked native device plugins.
        \(section(appName: appName, devicePluginIDs: devicePluginIDs))
        """
    }
}

/// Built-in Godot 4 example prompt used by the New Project quick-start chip
/// when the Godot 4 framework is selected. Mirrors Examples/OrbTap in the repo.
enum GodotExample {
    static let name = "OrbTap"
    static let iconDescription = "A bright cyan glowing orb on a deep navy gradient with tiny star dots, flat modern app icon, no text"
    static let prompt = """
    Build a polished, complete Godot 4 tap game for iOS called OrbTap in GDScript 2.0 inside godot/ (iPhone portrait; the iOS export preset is the only preset — no Android, web or desktop exports) (scenes/Main.tscn + scripts/Main.gd, drawn with Control/Node2D primitives — no external assets). Glowing orbs appear at random positions; the player taps them before they fade. Each tap scores 10 points plus a combo bonus; consecutive taps build the combo, an empty tap resets it. An expired orb costs one of three hearts; the round lasts 30 seconds and ends when the timer runs out or all hearts are gone. Include a start screen ("ORBTAP", short instructions, TAP TO START), an in-game HUD with score, combo, countdown timer and hearts, a game-over screen with final score, best score (persisted with ConfigFile under user://), best combo and TAP TO PLAY AGAIN. Use a dark navy gradient background with subtle stars and colorful blue/purple/green/amber/pink glowing orbs with a shrinking lifetime ring. Handle touch input (InputEventScreenTouch + mouse click for Simulator) with large 44pt+ hit targets, keep the layout portrait 393×852 and safe-area aware using DisplayServer.get_display_safe_area(), and request no network or extra files. Keep project.godot iOS-export ready: under [rendering] set textures/vram_compression/import_etc2_astc=true, and put pointing/emulate_touch_from_mouse=true under [input_devices] (never emulate_touch_from_mouse under [input]). Return the complete godot/ files (project.godot, scenes/Main.tscn, scripts/Main.gd, icon.svg) in ===FILE: ...=== blocks; keep the project iOS-only.
    """
}
