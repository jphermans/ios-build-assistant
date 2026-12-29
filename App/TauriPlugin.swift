import Foundation
import AppKit
import CryptoKit

// MARK: - Tauri v2 framework support
//
// Tauri v2 builds a native iOS app from two halves:
//
//   * a `WKWebView` frontend — the app's UI lives in `dist/` (plain
//     HTML/CSS/JS, no bundler required), and
//   * a Rust core in `src-tauri/` — the native logic, compiled by Cargo
//     and linked into the app as a static library.
//
// The Rust toolchain is installed **privately**: `rustup`, the stable
// toolchain, `cargo` and the `tauri-cli` all live inside the app's own
// Library folder with `RUSTUP_HOME` and `CARGO_HOME` scoped to it, so
// nothing touches `~/.rustup`, `~/.cargo`, Homebrew or any system path.
//
// Installation is **transactional**: everything is downloaded and staged
// in a temporary folder first and only moved into place once every
// step succeeded. A failed or cancelled install therefore leaves zero
// partial files behind.

/// Managed Rust toolchain, isolated in the app's own Library folder.
///
/// Layout (all under `~/Library/Application Support/iOS Build Assistant/Frameworks/rust`):
///
///     rustup/      RUSTUP_HOME — toolchains and rustup metadata
///     cargo/       CARGO_HOME  — registry cache and the cargo binary
///     cargo/bin/   rustc, cargo, rustup shims
///     tauri-cli/   the private tauri-cli binary
enum TauriToolchain {
    /// Root of the private Rust toolchain.
    static func managedRoot() -> URL {
        FrameworkRequirements.managedFrameworksRoot().appendingPathComponent("rust", isDirectory: true)
    }

    /// `RUSTUP_HOME` — where rustup keeps its toolchains.
    static func rustupHome() -> URL {
        managedRoot().appendingPathComponent("rustup", isDirectory: true)
    }

    /// `CARGO_HOME` — where cargo keeps the registry cache and binaries.
    static func cargoHome() -> URL {
        managedRoot().appendingPathComponent("cargo", isDirectory: true)
    }

    /// Directory holding the `rustc`, `cargo` and `rustup` shims.
    static func binDirectory() -> URL {
        cargoHome().appendingPathComponent("bin", isDirectory: true)
    }

    /// Directory for the `tauri-cli` binary installed with Cargo.
    static func tauriCLIDirectory() -> URL {
        managedRoot().appendingPathComponent("tauri-cli", isDirectory: true)
    }

    /// True when the private toolchain is installed and usable.
    static func isInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: rustcExecutable().path)
    }

    /// True when the app is using its own private Rust toolchain.
    static func isUsingManagedRust() -> Bool {
        guard let rustc = FrameworkRequirements.resolveExecutable("rustc") else { return false }
        return rustc.hasPrefix(managedRoot().path)
    }

    static func rustcExecutable() -> URL {
        binDirectory().appendingPathComponent("rustc")
    }

    static func cargoExecutable() -> URL {
        binDirectory().appendingPathComponent("cargo")
    }

    static func rustupExecutable() -> URL {
        binDirectory().appendingPathComponent("rustup")
    }

    /// The `tauri-cli` executable installed with Cargo. Cargo installs it as
    /// `cargo-tauri` inside the install root's `bin/` folder, so both
    /// spellings and both layouts are checked.
    static func tauriCLIExecutable() -> URL {
        let roots = [tauriCLIDirectory(), binDirectory()]
        var candidates: [URL] = []
        for root in roots {
            for name in ["cargo-tauri", "tauri"] {
                candidates.append(root.appendingPathComponent("bin").appendingPathComponent(name))
                candidates.append(root.appendingPathComponent(name))
            }
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
            ?? tauriCLIDirectory().appendingPathComponent("bin").appendingPathComponent("cargo-tauri")
    }

    /// Environment for every Rust/Cargo invocation: the private homes are
    /// scoped to the app's folder, and the private `bin` directory is put
    /// in front of PATH so the shims win over any system Rust.
    ///
    /// `rustupHome` / `cargoHome` let the transactional installer point the
    /// homes at its staging folders instead of the final location, so a
    /// failed install never writes into `Frameworks/rust`. Both still live
    /// inside the app's own folder.
    static func environment(
        base: [String: String]? = nil,
        rustupHome: URL? = nil,
        cargoHome: URL? = nil
    ) -> [String: String] {
        let rustup = rustupHome ?? Self.rustupHome()
        let cargo = cargoHome ?? Self.cargoHome()
        var environment = base ?? ProcessInfo.processInfo.environment
        environment["RUSTUP_HOME"] = rustup.path
        environment["CARGO_HOME"] = cargo.path
        let cargoBin = cargo.appendingPathComponent("bin", isDirectory: true).path
        let inherited = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let existing = inherited.split(separator: ":").map(String.init)
        var parts: [String] = []
        for dir in [cargoBin, tauriCLIDirectory().path] where !existing.contains(dir) {
            parts.append(dir)
        }
        parts += existing
        environment["PATH"] = parts.joined(separator: ":")
        return environment
    }

    /// The private toolchain's `rustc` version, if installed.
    static func rustcVersion() -> String? {
        guard isInstalled() else { return nil }
        return FrameworkRequirements.commandOutput(
            executable: rustcExecutable().path,
            arguments: ["--version"],
            environment: environment()
        ).flatMap { FrameworkRequirements.versionString($0) }
    }

    /// The private toolchain's `cargo` version, if installed.
    static func cargoVersion() -> String? {
        guard FileManager.default.isExecutableFile(atPath: cargoExecutable().path) else { return nil }
        return FrameworkRequirements.commandOutput(
            executable: cargoExecutable().path,
            arguments: ["--version"],
            environment: environment()
        ).flatMap { FrameworkRequirements.versionString($0) }
    }

    /// The installed `tauri-cli` version, if present.
    static func tauriCLIVersion() -> String? {
        let executable = tauriCLIExecutable()
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return FrameworkRequirements.commandOutput(
            executable: executable.path,
            arguments: ["--version"],
            environment: environment()
        ).flatMap { FrameworkRequirements.versionString($0) }
    }

    /// iOS Rust targets that must be installed for a Tauri iOS build.
    static let requiredTargets = ["aarch64-apple-ios", "aarch64-apple-ios-sim"]

    /// The iOS targets currently installed in the private toolchain.
    static func installedTargets() -> Set<String> {
        guard FileManager.default.isExecutableFile(atPath: rustupExecutable().path) else { return [] }
        guard let output = FrameworkRequirements.commandOutput(
            executable: rustupExecutable().path,
            arguments: ["target", "list", "--installed"],
            environment: environment()
        ) else { return [] }
        return Set(output.split(whereSeparator: { $0 == "\n" || $0 == " " }).map(String.init))
    }

    /// The required iOS targets that are missing from the private toolchain.
    static func missingTargets() -> [String] {
        let installed = installedTargets()
        guard !installed.isEmpty else { return requiredTargets }
        return requiredTargets.filter { !installed.contains($0) }
    }

    /// True when the `llvm-tools` component is installed. That component
    /// provides `llvm-objcopy`, which swift-rs uses to export the `@_cdecl`
    /// symbols of a plugin's Swift side — without it a Tauri device plugin
    /// with Swift code (Camera) fails to link with an undefined
    /// `_init_plugin_<name>` symbol on Xcode 27.
    static func hasLLVMTools() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: rustupExecutable().path) else { return false }
        guard let output = FrameworkRequirements.commandOutput(
            executable: rustupExecutable().path,
            arguments: ["component", "list", "--installed"],
            environment: environment()
        ) else { return false }
        return output.contains("llvm-tools")
    }

    /// Removes the private Rust toolchain and the private `tauri-cli`.
    /// Project folders, their `Cargo.toml` files and any Cargo registry
    /// cache the user created elsewhere are never touched. Returns the
    /// number of bytes removed.
    @discardableResult
    static func removeManagedToolchain() -> Int64 {
        let fm = FileManager.default
        let root = managedRoot()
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
            return 0
        }
    }

    // MARK: Transactional installation

    /// Result of a Tauri toolchain installation attempt.
    struct InstallOutcome {
        let success: Bool
        let message: String
        /// Bytes removed again because a failed install was rolled back.
        let rolledBackBytes: Int64
    }

    /// Downloads and installs the private Rust toolchain.
    ///
    /// The whole install is staged in a temporary folder and only moved
    /// into `Frameworks/rust` at the very end. If any step fails — or the
    /// user cancels — the staging folder is deleted and the destination is
    /// left exactly as it was, so a failed install never leaves partial
    /// files behind.
    static func install(
        onOutput: @escaping @MainActor (String) -> Void,
        onProgress: @escaping @MainActor (FrameworkInstallProgress) -> Void = { _ in }
    ) async -> InstallOutcome {
        func report(_ fraction: Double, _ phase: String) async {
            await onProgress(FrameworkInstallProgress(fraction: fraction, phase: phase, frameworkID: FrameworkSupport.tauriID))
        }
        let fm = FileManager.default
        let root = managedRoot()
        let staging = fm.temporaryDirectory.appendingPathComponent("iosba-tauri-install-\(UUID().uuidString)", isDirectory: true)
        let stagingRustup = staging.appendingPathComponent("rustup", isDirectory: true)
        let stagingCargo = staging.appendingPathComponent("cargo", isDirectory: true)
        let stagingCLI = staging.appendingPathComponent("tauri-cli", isDirectory: true)

        func rollback() -> Int64 {
            var bytes: Int64 = 0
            if let enumerator = fm.enumerator(at: staging, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in enumerator {
                    if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true {
                        bytes += Int64(values.fileSize ?? 0)
                    }
                }
            }
            try? fm.removeItem(at: staging)
            return bytes
        }

        do {
            try fm.createDirectory(at: stagingRustup, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: stagingCargo, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            let bytes = rollback()
            await onOutput("Could not create the staging folder: \(error.localizedDescription)")
            return InstallOutcome(success: false, message: "Staging folder could not be created.", rolledBackBytes: bytes)
        }

        let environment = self.environment(
            base: ["PATH": "\(stagingCargo.appendingPathComponent("bin").path):/usr/bin:/bin:/usr/sbin:/sbin"],
            rustupHome: stagingRustup,
            cargoHome: stagingCargo
        )

        await onOutput("Installing a private Rust toolchain in ~/Library/Application Support/iOS Build Assistant/Frameworks/rust …")
        await onOutput("Everything is staged first and only moved into place when the install finishes — a failed or cancelled install leaves nothing behind.")
        await report(0.03, "Preparing the staging folder…")

        // 1. rustup-init for Apple Silicon.
        await report(0.05, "Downloading the rustup installer…")
        let initURL = URL(string: "https://static.rust-lang.org/rustup/dist/aarch64-apple-darwin/rustup-init")!
        let initURLLocal = staging.appendingPathComponent("rustup-init")
        guard let (initData, initResponse) = try? await URLSession.shared.data(from: initURL),
              (initResponse as? HTTPURLResponse)?.statusCode == 200 else {
            let bytes = rollback()
            await onOutput("Could not download rustup-init. Check your internet connection and try again.")
            return InstallOutcome(success: false, message: "rustup-init could not be downloaded.", rolledBackBytes: bytes)
        }
        do {
            try initData.write(to: initURLLocal, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: initURLLocal.path)
        } catch {
            let bytes = rollback()
            await onOutput("Could not save the rustup installer: \(error.localizedDescription)")
            return InstallOutcome(success: false, message: "The rustup installer could not be saved.", rolledBackBytes: bytes)
        }
        await report(0.08, "Downloaded the rustup installer")

        // 2. The stable toolchain plus the two iOS targets, all inside the
        //    staged RUSTUP_HOME. rustup-init prints one line per component
        //    and target, so the bar advances with its own output.
        await onOutput("Installing the stable Rust toolchain and the iOS targets \(requiredTargets.joined(separator: ", ")) …")
        let initArgs = [
            "-y", "--no-modify-path", "--profile", "minimal",
            "--default-toolchain", "stable",
            "--component", "llvm-tools"
        ] + requiredTargets.flatMap { ["--target", $0] }
        final class LineCounter: @unchecked Sendable { var value = 0 }
        let rustupLines = LineCounter()
        let rustupOutput: @MainActor (String) -> Void = { line in
            onOutput(line)
            rustupLines.value += 1
            let fraction = 0.08 + 0.47 * (1 - exp(-Double(rustupLines.value) / 40))
            onProgress(FrameworkInstallProgress(
                fraction: fraction,
                phase: "Installing the Rust toolchain and the iOS targets…",
                frameworkID: FrameworkSupport.tauriID
            ))
        }
        let initExit = await run(executable: initURLLocal.path, arguments: initArgs, environment: environment, onOutput: rustupOutput)
        guard initExit == 0 else {
            let bytes = rollback()
            await onOutput("The Rust toolchain installation failed (exit \(initExit)) — the staged files were removed, nothing was installed.")
            return InstallOutcome(success: false, message: "The Rust toolchain installation failed.", rolledBackBytes: bytes)
        }
        await report(0.56, "Rust toolchain and iOS targets installed")

        // 3. tauri-cli, installed with Cargo into the staged CARGO_HOME.
        let stagedCargoBin = stagingCargo.appendingPathComponent("bin", isDirectory: true)
        let cargoPath = stagedCargoBin.appendingPathComponent("cargo").path
        guard fm.isExecutableFile(atPath: cargoPath) else {
            let bytes = rollback()
            await onOutput("Cargo was not found in the staged toolchain — the staged files were removed, nothing was installed.")
            return InstallOutcome(success: false, message: "Cargo was not available after the toolchain install.", rolledBackBytes: bytes)
        }
        await onOutput("Installing the private tauri-cli (this compiles from source and takes a few minutes) …")
        let cliLines = LineCounter()
        let cliOutput: @MainActor (String) -> Void = { line in
            onOutput(line)
            if line.hasPrefix("Compiling ") { cliLines.value += 1 }
            let fraction = 0.56 + 0.38 * (1 - exp(-Double(cliLines.value) / 220))
            let phase = cliLines.value > 0
                ? "Building tauri-cli from source (\(cliLines.value) crates)…"
                : "Resolving tauri-cli dependencies…"
            onProgress(FrameworkInstallProgress(
                fraction: fraction,
                phase: phase,
                frameworkID: FrameworkSupport.tauriID
            ))
        }
        let cliExit = await run(
            executable: cargoPath,
            arguments: ["install", "tauri-cli", "--version", "^2", "--locked", "--root", stagingCLI.path],
            environment: environment,
            onOutput: cliOutput
        )
        guard cliExit == 0 else {
            let bytes = rollback()
            await onOutput("Installing tauri-cli failed (exit \(cliExit)) — the staged files were removed, nothing was installed.")
            return InstallOutcome(success: false, message: "Installing tauri-cli failed.", rolledBackBytes: bytes)
        }
        await report(0.95, "tauri-cli built")

        // 4. Commit: move the staged folders into place in one go.
        await report(0.96, "Moving the staged toolchain into place…")
        await onOutput("Moving the staged toolchain into place …")
        do {
            if fm.fileExists(atPath: root.path) {
                let previous = staging.appendingPathComponent("previous", isDirectory: true)
                try fm.createDirectory(at: previous, withIntermediateDirectories: true)
                try fm.moveItem(at: root, to: previous.appendingPathComponent("rust"))
                defer { try? fm.removeItem(at: previous) }
                try fm.moveItem(at: stagingRustup, to: root.appendingPathComponent("rustup"))
                try fm.moveItem(at: stagingCargo, to: root.appendingPathComponent("cargo"))
                try fm.moveItem(at: stagingCLI, to: root.appendingPathComponent("tauri-cli"))
            } else {
                try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try fm.moveItem(at: stagingRustup, to: root.appendingPathComponent("rustup"))
                try fm.moveItem(at: stagingCargo, to: root.appendingPathComponent("cargo"))
                try fm.moveItem(at: stagingCLI, to: root.appendingPathComponent("tauri-cli"))
            }
        } catch {
            // If the commit failed after the previous toolchain was moved
            // aside, put it back — a failed commit must not lose a working
            // install either.
            let previousRoot = staging.appendingPathComponent("previous", isDirectory: true)
                .appendingPathComponent("rust", isDirectory: true)
            if fm.fileExists(atPath: previousRoot.path) {
                try? fm.removeItem(at: root)
                try? fm.moveItem(at: previousRoot, to: root)
            }
            let bytes = rollback()
            await onOutput("Could not move the toolchain into place: \(error.localizedDescription) — the staged files were removed.")
            return InstallOutcome(success: false, message: "The toolchain could not be moved into place.", rolledBackBytes: bytes)
        }
        try? fm.removeItem(at: staging)

        await onOutput("Private Rust toolchain \(rustcVersion() ?? "installed") and tauri-cli \(tauriCLIVersion() ?? "installed") are ready at \(root.path).")
        await onOutput("Remove them any time with Settings → Frameworks → Remove private Rust & Tauri. Nothing was written to ~/.rustup, ~/.cargo, Homebrew or any system folder.")
        await report(1.0, "Rust \(rustcVersion() ?? "") and tauri-cli \(tauriCLIVersion() ?? "") installed")
        return InstallOutcome(success: true, message: "Private Rust toolchain installed.", rolledBackBytes: 0)
    }

    /// Runs a process with the given environment and streams its output.
    static func run(
        executable: String,
        arguments: [String],
        environment: [String: String],
        onOutput: @escaping @MainActor (String) -> Void
    ) async -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.environment = environment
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
}

// MARK: - Tauri v2 project files

/// Generates the `src-tauri/` Rust core and the `dist/` frontend layout of
/// a Tauri v2 project. The Rust core is compiled by Cargo into a static
/// library that the app target links.
enum TauriProjectFiles {
    /// Name of the Rust static library the app target links.
    static let libraryName = "app_core"

    /// Cargo package name derived from the app name.
    static func packageName(appName: String) -> String {
        let cleaned = appName.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return trimmed.isEmpty ? "app_core" : trimmed
    }

    /// Registry module name for a plugin id: `barcode-scanner` →
    /// `barcode_scanner` (a Rust module name cannot contain a hyphen).
    static func pluginModuleName(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: "_")
    }

    /// `Cargo.toml` for the Rust core, with one dependency per selected
    /// Tauri v2 device plugin. The package is named after the app and the
    /// library is always `app_core`, so the static library the Xcode target
    /// links is `libapp_core.a`.
    ///
    /// Plugins shipped only for mobile (for example tauri-plugin-barcode-scanner)
    /// go into a `cfg(any(target_os = "ios", target_os = "android"))` target
    /// section, exactly as the Tauri docs add them.
    static func cargoTOML(appName: String, devicePluginIDs: [String], catalog: [FrameworkDevicePlugin]? = nil, version: String = "0.1.0") -> String {
        let plugins = catalog ?? FrameworkCatalog.tauri.devicePlugins
        var seen = Set<String>()
        let selected = devicePluginIDs.filter { id in
            plugins.contains { $0.id == id } && seen.insert(id).inserted
        }
        var dependencies = [
            "tauri = { version = \"2\", features = [] }",
            "tauri-plugin-os = \"2\""
        ]
        var mobileDependencies: [String] = []
        for id in selected {
            guard let plugin = plugins.first(where: { $0.id == id }),
                  let crateName = plugin.rustCrate else { continue }
            let version = plugin.rustCrateVersion ?? "2"
            var line = "\(crateName) = \"\(version)\""
            if let features = plugin.cargoFeatures, !features.isEmpty {
                let featureList = features.map { "\"\($0)\"" }.joined(separator: ", ")
                line = "\(crateName) = { version = \"\(version)\", features = [\(featureList)] }"
            }
            if plugin.cargoTarget == "mobile" {
                mobileDependencies.append(line)
            } else {
                dependencies.append(line)
            }
        }
        dependencies.sort()
        mobileDependencies.sort()
        var lines: [String] = [
            "[package]",
            "name = \"\(packageName(appName: appName))\"",
            "version = \"\(version)\"",
            "edition = \"2021\"",
            "",
            "[lib]",
            "name = \"\(libraryName)\"",
            "crate-type = [\"staticlib\", \"cdylib\"]",
            "",
            "[dependencies]"
        ]
        lines += dependencies.map { "    \($0)" }
        if !mobileDependencies.isEmpty {
            lines.append("")
            lines.append("[target.'cfg(any(target_os = \"ios\", target_os = \"android\"))'.dependencies]")
            lines += mobileDependencies.map { "    \($0)" }
        }
        lines.append("")
        lines.append("[build-dependencies]")
        lines.append("tauri-build = { version = \"2\", features = [] }")
        return lines.joined(separator: "\n") + "\n"
    }

    /// `build.rs` for the Rust core.
    static func buildRS() -> String {
        """
        fn main() {
            tauri_build::build()
        }
        """
        + "\n"
    }

    /// `tauri.conf.json` — the Tauri v2 project manifest. The frontend
    /// lives in `dist/`, next to `src-tauri/`, so `frontendDist` points at
    /// `../dist`.
    static func tauriConfJSON(appName: String, bundleID: String, version: String = "0.1.0") -> String {
        let escapedName = jsonEscaped(appName)
        return """
        {
          "$schema": "https://schema.tauri.app/config/2",
          "productName": "\(escapedName)",
          "version": "\(version)",
          "identifier": "\(bundleID)",
          "build": {
            "frontendDist": "../dist"
          },
          "app": {
            "withGlobalTauri": true,
            "windows": [],
            "security": {
              "capabilities": ["default"]
            }
          },
          "bundle": {
            "active": true,
            "targets": "all",
            "icon": ["icons/icon.png"]
          }
        }
        """
        + "\n"
    }

    /// The capability file listing the permissions of every selected
    /// Tauri v2 device plugin.
    static func capabilityJSON(devicePluginIDs: [String], catalog: [FrameworkDevicePlugin]? = nil) -> String {
        let plugins = catalog ?? FrameworkCatalog.tauri.devicePlugins
        var seen = Set<String>()
        let selected = devicePluginIDs.filter { id in
            plugins.contains { $0.id == id } && seen.insert(id).inserted
        }
        var permissions = ["core:default", "core:webview:default", "core:window:default", "os:default"]
        for id in selected {
            guard let plugin = plugins.first(where: { $0.id == id }) else { continue }
            permissions.append(contentsOf: plugin.tauriPermissions)
        }
        let unique = Array(Set(permissions)).sorted()
        let lines = unique.map { "        \"\($0)\"" }.joined(separator: ",\n")
        return """
        {
          "$schema": "../gen/schemas/desktop-schema.json",
          "identifier": "default",
          "description": "Capabilities for the selected native device plugins.",
          "windows": ["main"],
          "permissions": [
        \(lines)
          ]
        }
        """
        + "\n"
    }

    /// Rust module name for a Tauri crate: `tauri-plugin-geolocation`
    /// is imported as `tauri_plugin_geolocation`.
    static func rustModuleName(for crateName: String) -> String {
        crateName.replacingOccurrences(of: "-", with: "_")
    }

    /// `src/lib.rs` — the Rust core entry point. Every selected device plugin
    /// is registered through its own generated module in `src/plugins/`, so the
    /// project only carries the plugins that were ticked for it.
    static func libRS(appName: String, devicePluginIDs: [String], catalog: [FrameworkDevicePlugin]? = nil) -> String {
        let plugins = catalog ?? FrameworkCatalog.tauri.devicePlugins
        var seen = Set<String>()
        let selected = devicePluginIDs.filter { id in
            plugins.contains { $0.id == id } && seen.insert(id).inserted
        }
        let moduleNames = selected.compactMap { id -> String? in
            guard let plugin = plugins.first(where: { $0.id == id }), plugin.rustCrate != nil else { return nil }
            return pluginModuleName(id)
        }
        var lines: [String] = [
            "// Rust core for \(appName), generated by iOS Build Assistant.",
            "// The Tauri v2 device plugins selected for this app are registered below.",
            ""
        ]
        if !moduleNames.isEmpty {
            lines.append("mod plugins;")
            lines.append("")
        }
        lines.append("#[cfg_attr(mobile, tauri::mobile_entry_point)]")
        lines.append("pub fn run() {")
        lines.append("    let builder = tauri::Builder::default().plugin(tauri_plugin_os::init());")
        for name in moduleNames {
            lines.append("    let builder = plugins::\(name)::register(builder);")
        }
        lines.append("    builder")
        lines.append("        .run(tauri::generate_context!())")
        lines.append("        .expect(\"error while running tauri application\");")
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The Rust files that carry only the selected plugins:
    /// `src/plugins/<module>.rs` per plugin plus a generated `src/plugins/mod.rs`
    /// listing exactly those modules. Empty when no plugin is selected.
    static func pluginFiles(
        devicePluginIDs: [String],
        catalog: [FrameworkDevicePlugin]? = nil,
        pluginsDirectory: URL? = TauriPluginCatalog.directory()
    ) -> [String: String] {
        let plugins = catalog ?? FrameworkCatalog.tauri.devicePlugins
        var seen = Set<String>()
        let selected = devicePluginIDs.filter { id in
            plugins.contains { $0.id == id } && seen.insert(id).inserted
        }
        var files: [String: String] = [:]
        var modules: [String] = []
        for id in selected {
            guard let plugin = plugins.first(where: { $0.id == id }),
                  let crateName = plugin.rustCrate else { continue }
            let moduleName = pluginModuleName(id)
            let snippet: String
            if let pluginsDirectory, let bundled = TauriPluginCatalog.registerSource(id: id, fromDirectory: pluginsDirectory) {
                snippet = bundled
            } else {
                snippet = defaultRegisterSource(crateName: crateName, mobileOnly: plugin.cargoTarget == "mobile")
            }
            files["src/plugins/\(moduleName).rs"] = snippet
            modules.append(moduleName)
        }
        guard !modules.isEmpty else { return [:] }
        let declarations = modules.map { "pub mod \($0);" }.joined(separator: "\n")
        files["src/plugins/mod.rs"] = "// Generated by iOS Build Assistant — only the plugins selected for this app.\n\(declarations)\n"
        return files
    }

    /// Fallback `register.rs` when the bundled snippet is unavailable.
    static func defaultRegisterSource(crateName: String, mobileOnly: Bool) -> String {
        let module = rustModuleName(for: crateName)
        if mobileOnly {
            return """
            // Tauri plugin: \(crateName) — mobile-only crate; copied into the project only when selected.
            // Generated by iOS Build Assistant.
            pub fn register(builder: tauri::Builder<tauri::Wry>) -> tauri::Builder<tauri::Wry> {
                #[cfg(mobile)]
                let builder = builder.plugin(\(module)::init());
                builder
            }

            """
        }
        return """
        // Tauri plugin: \(crateName) — copied into the project only when selected.
        // Generated by iOS Build Assistant.
        pub fn register(builder: tauri::Builder<tauri::Wry>) -> tauri::Builder<tauri::Wry> {
            builder.plugin(\(module)::init())
        }

        """
    }

    private static func jsonEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
