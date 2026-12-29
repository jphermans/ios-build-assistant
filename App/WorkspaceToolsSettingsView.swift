import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings → Tools: support diagnostics (Doctor), portable preset bundles,
/// MCP prompt/skill discovery, unused Swift source cleanup with dry-run and
/// undo, and an active-instructions/project-context inspector.
@MainActor
struct WorkspaceToolsSettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    @State private var doctorReport = ""
    @State private var doctorNotice: String?
    @State private var doctorTargetQuestion = false
    @State private var doctorRunning = false
    @State private var lastDoctorReport: AgentDoctor.Report?
    @State private var presets = AgentPresetBundleStore.load()
    @State private var newPresetName = ""
    @State private var presetNotice: String?
    @State private var presetError: String?
    @State private var mcpServers: [MCPServerConfig] = []
    @State private var selectedMCPServerID = ""
    @State private var discoveredPrompts: [MCPPromptInfo] = []
    @State private var mcpNotice: String?
    @State private var discoveringPrompts = false
    @State private var inspectedProject: AdaptableProject?
    @State private var instructions: ProjectInstructions?
    @State private var analysis: SwiftSourcePruner.AnalysisResult?
    @State private var lastPruneBackup: String?
    @State private var projectNotice: String?
    @State private var projectError: String?

    private var selectedMCPServer: MCPServerConfig? {
        mcpServers.first(where: { $0.id == selectedMCPServerID }) ?? mcpServers.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            doctorCard
            projectToolsCard
            presetsCard
            mcpPromptsCard
        }
        .onAppear {
            refreshServers()
            presets = AgentPresetBundleStore.load()
            if doctorReport.isEmpty { runDoctor(target: nil) }
            if selectedMCPServerID.isEmpty { selectedMCPServerID = mcpServers.first?.id ?? "" }
            // Verification hook: open the Doctor target chooser straight away
            // so its layout can be screenshotted (`--show-doctor-picker`).
            if CommandLine.arguments.contains("--show-doctor-picker") { doctorTargetQuestion = true }
        }
        .sheet(isPresented: $doctorTargetQuestion) { doctorTargetSheet }
    }

    private func card<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 16 * appFontScale, weight: .semibold))
                Text(title).font(.system(size: 17 * appFontScale, weight: .bold))
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
    }

    // MARK: - Doctor

    private var doctorCard: some View {
        card("Doctor & diagnostics", icon: "stethoscope", tint: .green) {
            Text("Checks Xcode, xcodebuild, Swift, XcodeGen, Git, optional Node/uv tools, the SQLite database, saved key account names (never values), MCP servers, skills, Agent Terminal, automation and session memory. Press Run Doctor and pick what to check: a SwiftUI app or one of the framework plugins (Vanilla WebView, Capacitor 9, Tauri v2) — framework toolchains are only reported for the one you choose, and its checks are listed first at the top of the report. Save the report to share when something is not working.")
                .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { doctorTargetQuestion = true } label: { Label("Run Doctor", systemImage: "play.fill") }.controlSize(.small).disabled(doctorRunning)
                Button { saveDoctorReport() } label: { Label("Save Report…", systemImage: "square.and.arrow.up") }.controlSize(.small).disabled(doctorRunning || doctorReport.isEmpty)
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(doctorReport, forType: .string); doctorNotice = "Diagnostics report copied to the clipboard." } label: { Label("Copy", systemImage: "doc.on.doc") }.controlSize(.small).disabled(doctorRunning || doctorReport.isEmpty)
                if doctorRunning { ProgressView().controlSize(.small) }
                Spacer()
                if let doctorNotice { Text(doctorNotice).font(.system(size: 12 * appFontScale, weight: doctorRunning ? .regular : .semibold)).foregroundStyle(.secondary) }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Text(doctorReport.isEmpty ? "Press Run Doctor to inspect this Mac." : doctorReport)
                        .font(.system(size: 11.5 * appFontScale, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .id("doctor-report-top")
                }
                .frame(maxHeight: 190)
                .background(Color.black.opacity(appearance == .dark ? 0.22 : 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: doctorReport) { _, _ in
                    proxy.scrollTo("doctor-report-top", anchor: .top)
                }
            }
        }
    }

    /// Asks which kind of app the Doctor should check (SwiftUI or one of the
    /// framework plugins) before running the focused report.
    private var doctorTargetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "stethoscope")
                    .foregroundStyle(.green)
                    .font(.system(size: 17 * appFontScale, weight: .semibold))
                Text("What should the Doctor check?")
                    .font(.system(size: 17 * appFontScale, weight: .bold))
            }
            Text("Pick the kind of app you are building. Framework toolchains (Node.js/npm for Capacitor, Rust/Cargo/tauri-cli for Tauri, Godot 4 + iOS export templates for Godot) are only reported for the framework you choose.")
                .font(.system(size: 13 * appFontScale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                ForEach(AgentDoctor.Target.allCases) { target in
                    Button { doctorTargetQuestion = false; runDoctor(target: target) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: target == .swiftUI ? "swift" : (target == .godot ? "gamecontroller.fill" : "globe"))
                                .foregroundStyle(appAccent)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(target.title)
                                    .font(.system(size: 14 * appFontScale, weight: .semibold))
                                Text(target.subtitle)
                                    .font(.system(size: 12 * appFontScale))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.28)))
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Button("Cancel") { doctorTargetQuestion = false }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Check Everything") { doctorTargetQuestion = false; runDoctor(target: nil) }
                    .controlSize(.small)
            }
        }
        .padding(20)
        .frame(width: 540)
        .background(appTheme.canvas(for: appearance))
    }

    private func runDoctor(target: AgentDoctor.Target?) {
        guard !doctorRunning else { return }
        doctorRunning = true
        doctorNotice = target.map { "Checking \($0.title)…" } ?? "Checking all app types…"
        DispatchQueue.global(qos: .userInitiated).async {
            let report = target.map { AgentDoctor.run(target: $0) } ?? AgentDoctor.run()
            DispatchQueue.main.async {
                lastDoctorReport = report
                doctorReport = report.text
                doctorNotice = target.map { "Doctor check completed (\($0.title))." } ?? "Doctor check completed (all app types)."
                doctorRunning = false
            }
        }
    }

    private func saveDoctorReport() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "iOS-Build-Assistant-Diagnostics.txt"
        panel.message = "Save the diagnostics report (contains no token values or API keys)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AgentDoctor.export(to: url, report: lastDoctorReport ?? AgentDoctor.run())
            doctorNotice = "Saved diagnostics to \(url.lastPathComponent)."
        } catch {
            doctorNotice = "Could not save diagnostics: \(error.localizedDescription)"
        }
    }

    // MARK: - Project context, instructions, source cleanup

    private var projectToolsCard: some View {
        card("Project instructions, context & source cleanup", icon: "folder.badge.gearshape", tint: .blue) {
            Text("Choose a project folder to inspect which AGENTS.md / CLAUDE.md / rules files the agent will load and how much Swift context is sent. Analyze unused Swift files without touching anything, move confirmed unused files into a timestamped backup folder, or undo that move.")
                .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { chooseProjectFolder() } label: { Label("Choose Project Folder…", systemImage: "folder") }.controlSize(.small)
                if let project = inspectedProject {
                    Text("\(project.name) · \(project.swiftFiles.count) Swift files · \(project.folder.lastPathComponent)")
                        .font(.system(size: 12.5 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let projectError { Label(projectError, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12 * appFontScale)).foregroundStyle(.orange) }
            if let projectNotice { Label(projectNotice, systemImage: "checkmark.circle").font(.system(size: 12 * appFontScale)).foregroundStyle(.green) }
            if let project = inspectedProject {
                let loadedInstructions = instructions ?? ProjectInstructionStore.load(folder: project.folder)
                let sourceChars = project.swiftFiles.reduce(0) { $0 + $1.contents.count }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Active instructions").font(.system(size: 14 * appFontScale, weight: .semibold))
                    if loadedInstructions.files.isEmpty {
                        Text("No AGENTS.md, CLAUDE.md, .cursorrules or .github/copilot-instructions.md files found. Built-in SwiftUI baseline and enabled skills still apply.")
                            .font(.system(size: 12.5 * appFontScale)).foregroundStyle(.secondary)
                    } else {
                        ForEach(loadedInstructions.files, id: \.relativePath) { file in
                            Text("• \(file.relativePath) — \(file.contents.count.formatted()) chars\(file.truncated ? " (truncated)" : "")")
                                .font(.system(size: 12.5 * appFontScale))
                        }
                    }
                    Text("Context estimate: \(project.swiftFiles.count) Swift files, about \(sourceChars.formatted()) characters. Instructions total \(loadedInstructions.totalChars.formatted()) / \(ProjectInstructionStore.maxTotalChars.formatted()). The agent logs a context warning when prompt plus sources exceed about 180,000 characters.")
                        .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Unused Swift file cleanup").font(.system(size: 14 * appFontScale, weight: .semibold))
                    HStack(spacing: 8) {
                        Button { analyzeUnused(project) } label: { Label("Analyze (Dry Run)", systemImage: "magnifyingglass") }.controlSize(.small)
                        Button { pruneUnused(project) } label: { Label("Move Unused to Backup", systemImage: "trash.slash") }.controlSize(.small)
                            .disabled(analysis?.unused.isEmpty ?? true)
                        if let backup = lastPruneBackup {
                            Button { undoPrune(project, backupPath: backup) } label: { Label("Undo Last Cleanup", systemImage: "arrow.uturn.backward") }.controlSize(.small)
                        }
                    }
                    if let analysis {
                        Text("Needed: \(analysis.needed.count) files · Unused: \(analysis.unused.count) files")
                            .font(.system(size: 12.5 * appFontScale, weight: .semibold))
                        if !analysis.unused.isEmpty {
                            Text(analysis.unused.map { "• \($0)" }.joined(separator: "\n"))
                                .font(.system(size: 12 * appFontScale, design: .monospaced))
                                .foregroundStyle(.orange)
                                .textSelection(.enabled)
                        }
                    } else {
                        Text("Analyze never changes files; Move moves unused files into .iosbuildassistant-backups/unused-swift-<timestamp>/ and Undo copies them back.")
                            .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a project folder (with .xcodeproj, .xcworkspace, .iosproject or project.yml)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        projectError = nil
        projectNotice = nil
        analysis = nil
        lastPruneBackup = nil
        do {
            let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let candidate = entries.first(where: { ["xcodeproj", "xcworkspace", "iosproject"].contains($0.pathExtension.lowercased()) }) ?? url
            let project = try ProjectAdapter.load(from: candidate)
            inspectedProject = project
            instructions = ProjectInstructionStore.load(folder: project.folder)
            projectNotice = "Loaded \(project.name) for inspection."
        } catch {
            inspectedProject = nil
            instructions = nil
            projectError = "Could not open this project: \(error.localizedDescription)"
        }
    }

    private func analyzeUnused(_ project: AdaptableProject) {
        let result = SwiftSourcePruner.preview(sourceRoot: project.sourceRoot, projectRoot: project.folder, appName: project.name)
        analysis = result
        projectNotice = result.unused.isEmpty ? "All \(result.needed.count) Swift files are used." : "Dry run found \(result.unused.count) unused Swift file\(result.unused.count == 1 ? "" : "s"); nothing was changed."
    }

    private func pruneUnused(_ project: AdaptableProject) {
        var log = ""
        let result = SwiftSourcePruner.pruneUnusedSwiftFiles(sourceRoot: project.sourceRoot, projectRoot: project.folder, appName: project.name) { line in log += line }
        lastPruneBackup = result.backupFolder
        analysis = SwiftSourcePruner.preview(sourceRoot: project.sourceRoot, projectRoot: project.folder, appName: project.name)
        projectNotice = result.summary + (result.backupFolder.map { " Backup: \($0)" } ?? "")
    }

    private func undoPrune(_ project: AdaptableProject, backupPath: String) {
        let restored = SwiftSourcePruner.restoreUnusedFiles(backupFolder: URL(fileURLWithPath: backupPath, isDirectory: true), sourceRoot: project.sourceRoot)
        lastPruneBackup = nil
        analysis = SwiftSourcePruner.preview(sourceRoot: project.sourceRoot, projectRoot: project.folder, appName: project.name)
        projectNotice = restored.isEmpty ? "Nothing was restored from that backup." : "Restored \(restored.count) Swift file\(restored.count == 1 ? "" : "s") from backup."
    }

    // MARK: - Preset bundles

    private var presetsCard: some View {
        card("Preset bundles", icon: "shippingbox.fill", tint: .purple) {
            Text("Bundles package slash commands, hooks and permission rules (no tokens or machine paths) so settings can be moved between Macs, shared with a team or kept per project idea. Applying merges by command name or rule/hook id and leaves unrelated settings intact.")
                .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField("New preset name…", text: $newPresetName).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                Button { saveCurrentPreset() } label: { Label("Save Current Settings as Preset", systemImage: "plus") }.controlSize(.small)
                Button { importPresets() } label: { Label("Import Preset…", systemImage: "square.and.arrow.down") }.controlSize(.small)
                Button { resetPresets() } label: { Label("Restore Built-ins", systemImage: "arrow.counterclockwise") }.controlSize(.small)
            }
            if let presetNotice { Label(presetNotice, systemImage: "checkmark.circle").font(.system(size: 12 * appFontScale)).foregroundStyle(.green) }
            if let presetError { Label(presetError, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12 * appFontScale)).foregroundStyle(.orange) }
            ForEach(presets) { bundle in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bundle.name).font(.system(size: 13.5 * appFontScale, weight: .semibold))
                        if !bundle.description.isEmpty {
                            Text(bundle.description).font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Text(bundle.summary).font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Apply") { presetNotice = AgentPresetBundleStore.apply(bundle); presets = AgentPresetBundleStore.load() }.controlSize(.small)
                    Button("Export…") { exportPreset(bundle) }.controlSize(.small)
                    Button(role: .destructive) { AgentPresetBundleStore.delete(id: bundle.id); presets = AgentPresetBundleStore.load(); presetNotice = "Removed preset “\(bundle.name)” from the list." } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                }
                .padding(9)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }

    private func saveCurrentPreset() {
        let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { presetError = "Enter a preset name first."; return }
        presetError = nil
        let bundle = AgentPresetBundleStore.currentBundle(name: name)
        var items = AgentPresetBundleStore.load()
        items.append(bundle)
        AgentPresetBundleStore.save(items)
        presets = AgentPresetBundleStore.load()
        newPresetName = ""
        presetNotice = "Saved preset “\(name)” (\(bundle.summary))."
    }

    private func exportPreset(_ bundle: AgentPresetBundle) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(AgentSlashCommandStore.normalizedName(bundle.name)).iosba-preset.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AgentPresetBundleStore.exportData(bundle).write(to: url, options: .atomic)
            presetNotice = "Exported “\(bundle.name)” to \(url.lastPathComponent)."
            presetError = nil
        } catch {
            presetError = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose one or more .iosba-preset.json bundle files"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        var count = 0
        var failures = 0
        for url in panel.urls {
            do {
                let data = try Data(contentsOf: url)
                let bundles = AgentPresetBundleStore.decodeBundles(data)
                if bundles.isEmpty { failures += 1; continue }
                for bundle in bundles where AgentPresetBundleStore.importBundle(bundle) { count += 1 }
            } catch { failures += 1 }
        }
        presets = AgentPresetBundleStore.load()
        presetNotice = count > 0 ? "Imported \(count) preset\(count == 1 ? "" : "s")." : nil
        presetError = failures > 0 ? "Could not read \(failures) file\(failures == 1 ? "" : "s"). Choose a JSON preset exported from iOS Build Assistant." : nil
    }

    private func resetPresets() {
        AgentPresetBundleStore.reset()
        presets = AgentPresetBundleStore.load()
        presetNotice = "Restored the built-in preset bundles."
    }

    // MARK: - MCP prompts & skills discovery

    private var mcpPromptsCard: some View {
        card("MCP prompts & skill discovery", icon: "sparkles", tint: .orange) {
            Text("Some MCP servers expose reusable prompts (MCP prompts/list). Discover them for an enabled server and import one as a slash command; the template then works like any other /command. Local stdio servers start on demand and are closed immediately after discovery.")
                .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Picker("MCP server", selection: $selectedMCPServerID) {
                    if mcpServers.isEmpty { Text("No enabled servers").tag("") }
                    ForEach(mcpServers) { server in Text("\(server.name) · \(server.transport.badge)").tag(server.id) }
                }
                .frame(maxWidth: 300)
                Button { discoverPrompts() } label: { Label(discoveringPrompts ? "Discovering…" : "Discover Prompts", systemImage: "magnifyingglass") }.controlSize(.small).disabled(selectedMCPServer == nil || discoveringPrompts)
                Button { refreshServers() } label: { Label("Refresh Servers", systemImage: "arrow.clockwise") }.controlSize(.small)
            }
            if let mcpNotice { Label(mcpNotice, systemImage: "checkmark.circle").font(.system(size: 12 * appFontScale)).foregroundStyle(.green).fixedSize(horizontal: false, vertical: true) }
            if discoveredPrompts.isEmpty {
                Text(mcpServers.isEmpty ? "Enable an MCP server in Settings → MCP first." : "No prompts discovered yet for the selected server.")
                    .font(.system(size: 12.5 * appFontScale)).foregroundStyle(.secondary)
            } else {
                ForEach(discoveredPrompts) { prompt in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(prompt.name).font(.system(size: 13 * appFontScale, weight: .semibold))
                            if !prompt.description.isEmpty {
                                Text(prompt.description).font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            if !prompt.arguments.isEmpty {
                                Text("Arguments: " + prompt.arguments.map { "\($0.name)\($0.required ? "*" : "")" }.joined(separator: ", "))
                                    .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Import as Command") { importPrompt(prompt) }.controlSize(.small)
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    private func refreshServers() {
        mcpServers = MCPStore.load().filter { $0.enabled && $0.hasEndpoint }
        if !mcpServers.contains(where: { $0.id == selectedMCPServerID }) {
            selectedMCPServerID = mcpServers.first?.id ?? ""
        }
        discoveredPrompts = []
    }

    private func discoverPrompts() {
        guard let server = selectedMCPServer else { return }
        discoveringPrompts = true
        mcpNotice = "Connecting to \(server.name) and reading prompts/list…"
        Task { @MainActor in
            defer { discoveringPrompts = false }
            do {
                let prompts = try await MCPPromptDiscovery.discover(server: server)
                discoveredPrompts = prompts
                mcpNotice = prompts.isEmpty ? "\(server.name) is connected but exposes no prompts." : "Discovered \(prompts.count) prompt\(prompts.count == 1 ? "" : "s") from \(server.name)."
            } catch {
                discoveredPrompts = []
                mcpNotice = "Prompt discovery failed for \(server.name): \(error.localizedDescription)"
            }
        }
    }

    private func importPrompt(_ prompt: MCPPromptInfo) {
        guard let server = selectedMCPServer else { return }
        let command = MCPPromptDiscovery.slashCommand(from: prompt, server: server)
        var commands = AgentSlashCommandStore.load()
        commands.removeAll { $0.name == command.name }
        commands.append(command)
        AgentSlashCommandStore.save(commands)
        mcpNotice = "Imported /\(command.name) into Automation → Custom slash commands."
    }
}
