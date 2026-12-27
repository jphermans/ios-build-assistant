import SwiftUI

/// Settings → Frameworks (Advanced only). Built-in framework plugins are off
/// by default; enabling one adds it to the New Project framework picker and to
/// Environment / Doctor requirement checks.
@MainActor struct FrameworksSettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appTheme) private var appTheme
    @State private var enabledIDs = FrameworkPluginStore.enabledIDs()
    @State private var installLog: [String] = []
    @State private var installing = false
    /// Live progress of the running install (Node.js for Capacitor, the
    /// private Rust toolchain for Tauri), shown as a progress bar.
    @State private var installProgress: FrameworkInstallProgress?
    @State private var refreshToken = 0
    @State private var pendingDisablePlugin: FrameworkPlugin?
    /// Requirement reports per framework, filled in off the main thread so
    /// activating a framework never stutters the window.
    @State private var requirementReports: [String: FrameworkRequirementReport] = [:]
    @State private var reportsLoading = false

    private var canvas: Color { appTheme.canvas(for: appearance) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                guide
                ForEach(FrameworkFrameworkRow.all) { plugin in
                    frameworkCard(plugin)
                }
                if installing { installProgressPanel }
                if !installLog.isEmpty { installLogPanel }
                doctorNote
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(canvas)
        .task(id: refreshToken) { await refreshRequirementReports() }
        .alert("Disable Capacitor and delete the framework?", isPresented: Binding(
            get: { pendingDisablePlugin != nil },
            set: { if !$0 { pendingDisablePlugin = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingDisablePlugin = nil }
            Button("Disable — Keep Framework") {
                if let plugin = pendingDisablePlugin { setEnabled(false, for: plugin, deleteFramework: false) }
                pendingDisablePlugin = nil
            }
            Button("Disable & Delete Framework", role: .destructive) {
                if let plugin = pendingDisablePlugin { setEnabled(false, for: plugin, deleteFramework: true) }
                pendingDisablePlugin = nil
            }
        } message: {
            Text("Capacitor will be hidden from New Project. Do you also want to delete the local Capacitor framework runtime from ~/Library/Application Support/iOS Build Assistant/Frameworks? Existing Capacitor projects and their node_modules folders on disk are not touched — delete those separately if you no longer need them.")
        }
    }

    private func setEnabled(_ enabled: Bool, for plugin: FrameworkPlugin, deleteFramework: Bool = false) {
        _ = FrameworkPluginStore.setEnabled(enabled, for: plugin.id)
        enabledIDs = FrameworkPluginStore.enabledIDs()
        if !enabled {
            installLog = []
            if deleteFramework && plugin.id == FrameworkSupport.capacitorID {
                let bytes = FrameworkRequirements.removeManagedCapacitorRuntime()
                let path = FrameworkRequirements.managedFrameworksRoot().path
                if bytes > 0 {
                    installLog = ["Deleted Capacitor framework runtime (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))) from \(path)."]
                } else if FileManager.default.fileExists(atPath: path) {
                    installLog = ["Could not delete \(path). Remove it manually in Finder if needed."]
                } else {
                    installLog = ["No local Capacitor framework runtime was found at \(path) — nothing to delete. Existing project node_modules folders are untouched."]
                }
            }
        }
        FrameworkRequirements.invalidateRequirementCache()
        refreshToken += 1
    }

    /// Loads every framework's requirement report off the main thread. The
    /// checks spawn toolchain probes (node, npm, xcodebuild, rustc, cargo,
    /// rustup, tauri-cli), so they must never run while a view is drawn.
    private func refreshRequirementReports() async {
        reportsLoading = true
        var collected: [String: FrameworkRequirementReport] = [:]
        for plugin in FrameworkCatalog.all {
            let report = await FrameworkRequirements.checkAsync(frameworkID: plugin.id)
            collected[plugin.id] = report
        }
        guard !Task.isCancelled else { return }
        requirementReports = collected
        reportsLoading = false
    }

    private var guide: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "square.stack.3d.up.fill")
                .foregroundStyle(appAccent)
                .font(.system(size: 18 * appFontScale, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Other frameworks — plugins for web apps in a native shell")
                    .appFont(.callout, weight: .semibold)
                Text("Framework plugins let Advanced users create HTML/CSS/JavaScript apps with a thin native Swift bridge. Both built-in plugins are off by default. When one is enabled, New Project shows a Framework selector (SwiftUI native is the default) and a per-app Native Device Plugins checklist. Requirements are checked when a framework is chosen, when a project is opened or built, and in Doctor diagnostics. These settings are only available in Advanced mode.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private func frameworkCard(_ plugin: FrameworkPlugin) -> some View {
        let isOn = enabledIDs.contains(plugin.id)
        let report = requirementReports[plugin.id]
            ?? FrameworkRequirementReport(frameworkID: plugin.id, items: [])
        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: plugin.iconName)
                    .foregroundStyle(appAccent)
                    .font(.system(size: 17 * appFontScale, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(appAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(plugin.name).appFont(.headline)
                    Text(plugin.tagline).appFont(.caption, weight: .semibold).foregroundStyle(appAccent)
                    Text(plugin.summary)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Toggle("Enable \(plugin.name)", isOn: Binding(
                    get: { enabledIDs.contains(plugin.id) },
                    set: { newValue in
                        if !newValue && plugin.id == FrameworkSupport.capacitorID {
                            // Ask before removing Capacitor so the user can choose
                            // whether to keep or delete the local framework runtime.
                            pendingDisablePlugin = plugin
                        } else {
                            setEnabled(newValue, for: plugin)
                        }
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel("Enable \(plugin.name)")
                .help("Show \(plugin.name) in New Project when using Advanced mode. Off by default.")
            }

            HStack(alignment: .top, spacing: 8) {
                Text("Requirements")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button {
                    refreshToken += 1
                } label: {
                    Label("Recheck", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Re-run the framework requirement checks (Node, npm, Xcode, minimum iOS).")
            }
            if reportsLoading && requirementReports[plugin.id] == nil {
                HStack(alignment: .center, spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking requirements…")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(report.items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.satisfied ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(item.satisfied ? Color.green : Color.orange)
                            .appFont(.caption)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(item.title): \(item.detail)")
                                .appFont(.caption, weight: .medium)
                            if let remedy = item.remedy, !item.satisfied {
                                Text(remedyDescription(remedy, title: item.title))
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        if let remedy = item.remedy, !item.satisfied {
                            Button(remedy.buttonTitle) {
                                runRemedy(remedy)
                            }
                            .controlSize(.small)
                            .disabled(installing)
                            .help(remedyHelp(remedy))
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.08)))

            if plugin.id == FrameworkSupport.capacitorID {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(appAccent).appFont(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Private runtime folder (no admin installs)").appFont(.caption, weight: .semibold)
                        Text(FrameworkRequirements.managedFrameworksRoot().path)
                            .appFont(.caption2, design: .monospaced)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        Text(FrameworkRequirements.isUsingManagedNode()
                             ? "Using the private Node.js runtime in your user Library folder. Remove it to uninstall Node cleanly."
                             : "Install downloads Node.js 24+ here (not into Homebrew or /usr/local). Capacitor npm packages live only inside each project's own node_modules folder, so deleting a project or its node_modules removes them cleanly.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if FrameworkRequirements.isUsingManagedNode() {
                        Button("Remove private Node.js") { removeManagedNode() }
                            .controlSize(.small)
                            .disabled(installing)
                            .help("Delete ~/Library/Application Support/iOS Build Assistant/Frameworks/node. Existing projects fall back to another Node.js installation or can reinstall it later.")
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.07)))
            }

            if plugin.id == FrameworkSupport.tauriID {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(appAccent).appFont(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Private Rust toolchain (no admin installs)").appFont(.caption, weight: .semibold)
                        Text(TauriToolchain.managedRoot().path)
                            .appFont(.caption2, design: .monospaced)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        Text(TauriToolchain.isInstalled()
                             ? "Using the private Rust toolchain (rustc \(TauriToolchain.rustcVersion() ?? "?"), cargo \(TauriToolchain.cargoVersion() ?? "?"), tauri-cli \(TauriToolchain.tauriCLIVersion() ?? "?")) in your user Library folder. RUSTUP_HOME and CARGO_HOME are scoped to this folder — nothing was written to ~/.rustup, ~/.cargo, Homebrew or /usr/local."
                             : "Install downloads Rust, Cargo, the iOS targets, tauri-cli and the llvm-tools component into this folder (not into ~/.rustup, ~/.cargo, Homebrew or /usr/local). The install is transactional: a failed or cancelled install leaves zero partial files. Cargo crates stay in each project's own src-tauri/target folder, so deleting the project removes them cleanly.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if TauriToolchain.isInstalled() {
                        Button("Remove private Rust & Tauri") { removeManagedRust() }
                            .controlSize(.small)
                            .disabled(installing)
                            .help("Delete ~/Library/Application Support/iOS Build Assistant/Frameworks/rust (Rust, Cargo, the iOS targets and tauri-cli). Existing Tauri projects keep their src-tauri/ sources and can reinstall the toolchain later.")
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.07)))
            }

            if !plugin.devicePlugins.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Selectable native device plugins (per app)")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    ForEach(plugin.devicePlugins) { device in
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "checkmark.circle")
                                .foregroundStyle(appAccent)
                                .appFont(.caption2)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name + (device.rustCrate.map { "  ·  \($0)" } ?? (device.npmPackage.map { "  ·  \($0)" } ?? "  ·  built-in Swift handler")))
                                    .appFont(.caption2, weight: .semibold)
                                Text(device.summary)
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !device.requiredPermissions.isEmpty {
                                    Text("Info.plist keys added automatically: " + device.requiredPermissions.flatMap(\.infoPlistKeys).joined(separator: ", "))
                                        .appFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            if !isOn {
                Text("Off — enable the switch to use \(plugin.name) for new projects. Existing native SwiftUI projects are never changed.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if report.ready {
                Label("Ready — \(plugin.name) can be selected in New Project (Advanced).", systemImage: "checkmark.seal.fill")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.green)
            } else {
                Label("Not ready — \(report.summaryText)", systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isOn ? appAccent.opacity(0.28) : .primary.opacity(0.09)))
        .id("\(plugin.id)-\(refreshToken)-\(isOn)")
    }

    private var installProgressPanel: some View {
        let progress = installProgress
        let isTauri = progress?.frameworkID == FrameworkSupport.tauriID
        let title = isTauri
            ? "Installing the private Rust toolchain (Tauri v2)"
            : "Installing the private Node.js runtime (Capacitor 9)"
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(title)
                    .appFont(.caption, weight: .semibold)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Text(progress?.percentText ?? "…")
                    .appFont(.caption, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: progress?.clampedFraction ?? 0, total: 1)
                .progressViewStyle(.linear)
            Text(progress?.phase ?? "Starting the install…")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private var installLogPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Install output", systemImage: "terminal.fill").appFont(.caption, weight: .semibold)
                Spacer()
                Button("Clear") { installLog = [] }.controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(installLog.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .appFont(.caption2, design: .monospaced)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 140)
            .padding(8)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var doctorNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "stethoscope").foregroundStyle(appAccent).appFont(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text("Doctor diagnostics").appFont(.caption, weight: .semibold)
                Text("Settings → Tools → Doctor & diagnostics now reports Node.js, npm, Xcode and enabled framework plugins. The command line equivalent is `iOS Build Assistant --doctor` (or `--framework-check capacitor`).")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Open Doctor") { AppWindows.showSettings(tab: .tools) }
                .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
    }

    private func remedyDescription(_ remedy: FrameworkRequirement.Remedy, title: String) -> String {
        switch remedy {
        case .installManagedNode:
            return "Downloads a private Node.js 24+ runtime into ~/Library/Application Support/iOS Build Assistant/Frameworks/node — no admin rights and no system-wide files; remove it again with the button below."
        case .installManagedRust:
            return "Downloads a private Rust toolchain (Rust, Cargo, the iOS targets and tauri-cli) into ~/Library/Application Support/iOS Build Assistant/Frameworks/rust — no admin rights and nothing written to ~/.rustup, ~/.cargo or Homebrew; remove it again with the button below."
        case .openURL(let url):
            return url.hasPrefix("itmsapps") ? "Update or install Xcode from the App Store." : "Open \(url) for the official installer."
        }
    }

    private func remedyHelp(_ remedy: FrameworkRequirement.Remedy) -> String {
        switch remedy {
        case .installManagedNode: return "Downloads and extracts Node.js 24+ into your user Library folder with live output and SHA-256 verification. Easy to uninstall."
        case .installManagedRust: return "Downloads and extracts a private Rust toolchain with the iOS targets and tauri-cli into your user Library folder, with live output. The install is transactional — a failed or cancelled install leaves zero partial files. Easy to uninstall with Remove private Rust & Tauri."
        case .openURL(let url): return "Opens \(url) in your browser."
        }
    }

    private func runRemedy(_ remedy: FrameworkRequirement.Remedy) {
        installing = true
        installLog = []
        installProgress = FrameworkInstallProgress(
            fraction: 0,
            phase: "Starting the install…",
            frameworkID: remedy == .installManagedRust ? FrameworkSupport.tauriID : FrameworkSupport.capacitorID
        )
        FrameworkRequirements.runInstall(remedy, onOutput: { line in
            installLog.append(line)
        }, onProgress: { progress in
            installProgress = progress
        }, completion: { success in
            installing = false
            installProgress = nil
            if success { refreshToken += 1 }
        })
    }

    private func removeManagedNode() {
        let removed = FrameworkRequirements.removeManagedNode()
        installLog = [removed ? "Removed private Node.js runtime from ~/Library/Application Support/iOS Build Assistant/Frameworks/node." : "No private Node.js runtime folder was found to remove."]
        enabledIDs = FrameworkPluginStore.enabledIDs()
        FrameworkRequirements.invalidateRequirementCache()
        refreshToken += 1
    }

    /// Removes the private Rust toolchain and tauri-cli in one click, so
    /// Rust can be uninstalled cleanly when Tauri is no longer used.
    private func removeManagedRust() {
        let bytes = TauriToolchain.removeManagedToolchain()
        let path = TauriToolchain.managedRoot().path
        if bytes > 0 {
            installLog = ["Removed the private Rust toolchain (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))) from \(path). Rust, Cargo, the iOS targets and tauri-cli are gone; existing Tauri projects keep their src-tauri/ sources."]
        } else {
            installLog = ["No private Rust toolchain was found at \(path) — nothing to remove."]
        }
        FrameworkRequirements.invalidateRequirementCache()
        refreshToken += 1
    }
}

private enum FrameworkFrameworkRow {
    static var all: [FrameworkPlugin] { FrameworkCatalog.all }
}
