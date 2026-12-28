import SwiftUI
import AppKit

///  Settings → Terminal: optional a0lite-style persistent shell for the
/// built-in coding agent. Off by default; folders must be explicitly trusted.
@MainActor struct AgentTerminalSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var enabled = AgentTerminalSettings.isEnabled
    @State private var trustedFolders = AgentTerminalSettings.trustedFolders()
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var testOutput: String?
    @State private var testRunning = false
    @State private var allowedCommandGroups: [AgentTerminalAllowedCommandGroup] = []
    @State private var savedTranscriptCount = 0
    @State private var verifySyntaxEnabled = AgentVerificationSettings.isSyntaxEnabled()
    @State private var verifyBuildEnabled = AgentVerificationSettings.isBuildEnabled()
    @State private var verifyTimeoutSeconds = Int(AgentVerificationSettings.buildTimeout())
    @State private var verifyMaxRepairAttempts = AgentVerificationSettings.maxRepairAttempts()
    @State private var verifyCacheEntries: [VerificationCacheEntry] = []
    @State private var verifyCacheBytes: Int64 = 0
    @State private var verifyCacheMessage: String?
    @State private var showingInteractivePTY = false
    @State private var terminalEnvText = AgentTerminalSettings.environmentText
    @State private var terminalReadOnly = AgentTerminalSettings.isReadOnly

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                guide
                controlsPanel
                interactivePTYPanel
                verificationPanel
                verifyCachePanel
                trustedPanel
                allowedCommandsPanel
                transcriptHistoryPanel
                policyPanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { reload() }
        .sheet(isPresented: $showingInteractivePTY) {
            InteractiveTerminalSheet(initialFolder: trustedFolders.first.map { URL(fileURLWithPath: $0, isDirectory: true) }, onClose: { showingInteractivePTY = false })
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(appAccent)
                    .font(.system(size: 16 * appFontScale, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Optional persistent terminal for the coding agent")
                        .appFont(.callout, weight: .semibold)
                    Text("The optional Agent Terminal adds an a0lite-style terminal tool to Create, Edit and Fix with AI. It is off by default, requires an explicitly trusted folder, and runs inside a sanitized persistent bash session. Trusting a project folder saves the approval in .iosbuildassistant/terminal-approvals.json inside that project; that project then runs terminal commands without asking again, while a new project asks for its own approval. It also adds per-folder allowed-command management, Verify with Terminal (swiftc -parse then an approved xcodebuild iOS Simulator build check with an AI correction turn), live background output with Stop All, and saved transcript history.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                pill(icon: enabled ? "checkmark.circle" : "circle", text: enabled ? "Terminal: On" : "Terminal: Off")
                pill(icon: "folder.badge.checkmark", text: "\(trustedFolders.count) trusted folder\(trustedFolders.count == 1 ? "" : "s")")
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private var controlsPanel: some View {
        panel("Agent terminal", icon: "apple.terminal") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enable agent terminal", isOn: Binding(
                    get: { enabled },
                    set: { newValue in
                        enabled = newValue
                        AgentTerminalSettings.setEnabled(newValue)
                        statusMessage = newValue
                            ? "Agent terminal enabled. Trust a folder before commands can run."
                            : "Agent terminal disabled — the terminal tool is not exposed to AI runs."
                        statusIsError = false
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)

                Text("When enabled, the built-in agent gets a `terminal` tool and a `terminal_control` tool for background processes during Create, Edit and Fix with AI. External Agents use their own tools and are not affected. The terminal inherits a clean environment (PATH, HOME, TMPDIR, USER, LANG) — app tokens and secrets are not passed to it.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if enabled && trustedFolders.isEmpty {
                    Label("No trusted folders yet. Edit/Fix will ask Trust This Folder on the first terminal command; Create with AI needs at least one trusted folder below.", systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var interactivePTYPanel: some View {
        panel("Interactive PTY terminal", icon: "terminal") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Open a real interactive bash shell over a pseudo-terminal in a trusted folder. Commands are still gated: safe read-only commands run after folder trust, always-allowed commands run directly, and every other command asks for approval before it is sent to the shell. Output is secret-redacted and transcripts follow the saved-transcript retention rules.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showingInteractivePTY = true
                } label: {
                    Label("Open Interactive PTY…", systemImage: "terminal.fill")
                }
                .controlSize(.small)
                .disabled(!enabled)
                .help(enabled ? "Open an approval-gated interactive PTY shell in a trusted folder" : "Enable Agent Terminal first")
                Toggle("Read-only mode (watch output, typing disabled)", isOn: Binding(
                    get: { terminalReadOnly },
                    set: { value in
                        terminalReadOnly = value
                        AgentTerminalSettings.isReadOnly = value
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Extra environment variables (KEY=value per line)")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $terminalEnvText)
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .frame(height: 62)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.18)))
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("Extra terminal environment variables")
                    HStack(spacing: 8) {
                        Button("Save Environment") {
                            AgentTerminalSettings.environmentText = terminalEnvText
                            let count = AgentTerminalSettings.environmentVariables(from: terminalEnvText).count
                            statusMessage = "Saved \(count) extra environment variable\(count == 1 ? "" : "s") for new shells."
                            statusIsError = false
                        }
                        .controlSize(.small)
                        Text("Protected keys (PATH, HOME, SHELL, …) are ignored. Values are stored in settings.sqlite3; keep secrets out.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var verificationPanel: some View {
        panel("Verify with Terminal settings", icon: "checkmark.shield") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Choose which verification stages run after Edit/Fix and when you press Verify with Terminal. Both stages are on by default; turning one off skips it, and turning both off reports that verification is disabled in Settings without running anything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Syntax check with swiftc -parse (batched at \(AgentTerminalVerification.syntaxBatchSize) files)", isOn: Binding(
                    get: { verifySyntaxEnabled },
                    set: { value in
                        verifySyntaxEnabled = value
                        AgentVerificationSettings.setSyntaxEnabled(value)
                        statusMessage = value ? "Syntax verification enabled." : "Syntax verification disabled — the full build stage can still run."
                        statusIsError = false
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                Toggle("Full xcodebuild iOS Simulator build check", isOn: Binding(
                    get: { verifyBuildEnabled },
                    set: { value in
                        verifyBuildEnabled = value
                        AgentVerificationSettings.setBuildEnabled(value)
                        statusMessage = value ? "Full build verification enabled." : "Full build verification disabled — only syntax checks run."
                        statusIsError = false
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                HStack(spacing: 8) {
                    Text("Build check timeout")
                        .appFont(.caption, weight: .semibold)
                    Stepper(value: Binding(
                        get: { verifyTimeoutSeconds },
                        set: { value in
                            verifyTimeoutSeconds = min(max(value, Int(AgentVerificationSettings.minimumBuildTimeout)), Int(AgentVerificationSettings.maximumBuildTimeout))
                            AgentVerificationSettings.setBuildTimeout(TimeInterval(verifyTimeoutSeconds))
                        }
                    ), in: Int(AgentVerificationSettings.minimumBuildTimeout)...Int(AgentVerificationSettings.maximumBuildTimeout), step: 30) {
                        Text("\(verifyTimeoutSeconds) seconds")
                            .font(.system(size: 12 * appFontScale, design: .monospaced))
                    }
                    .controlSize(.small)
                    Spacer(minLength: 4)
                    Button("Reset Verification Settings") {
                        AgentVerificationSettings.reset()
                        reload()
                        statusMessage = "Verify with Terminal settings reset to defaults (both stages on, 300s timeout, 1 AI repair attempt)."
                        statusIsError = false
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 8) {
                    Text("AI repair attempts")
                        .appFont(.caption, weight: .semibold)
                    Stepper(value: Binding(
                        get: { verifyMaxRepairAttempts },
                        set: { value in
                            verifyMaxRepairAttempts = min(max(value, AgentVerificationSettings.minimumRepairAttempts), AgentVerificationSettings.maximumRepairAttempts)
                            AgentVerificationSettings.setMaxRepairAttempts(verifyMaxRepairAttempts)
                        }
                    ), in: AgentVerificationSettings.minimumRepairAttempts...AgentVerificationSettings.maximumRepairAttempts) {
                        Text("\(verifyMaxRepairAttempts) correction turn\(verifyMaxRepairAttempts == 1 ? "" : "s")")
                            .font(.system(size: 12 * appFontScale, design: .monospaced))
                    }
                    .controlSize(.small)
                    Spacer(minLength: 4)
                }
                Text("Timeout is clamped to \(Int(AgentVerificationSettings.minimumBuildTimeout))–\(Int(AgentVerificationSettings.maximumBuildTimeout)) seconds. AI repair attempts allow 1–3 sequential correction turns when verification still finds diagnostics (default 1). Syntax checks and the build check still use folder trust and command approval; timeout, missing scheme/Xcode or denied approval are reported as setup failures without AI code repair.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var verifyCachePanel: some View {
        panel("Verification cache", icon: "internaldrive") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Verify with Terminal uses an isolated DerivedData cache per project at \(AgentVerificationCache.rootURL().path). Clearing it frees disk space; the next verification build recompiles from scratch.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text("\(AgentVerificationCache.format(bytes: verifyCacheBytes)) in \(verifyCacheEntries.count) project cache\(verifyCacheEntries.count == 1 ? "" : "s").")
                        .appFont(.caption, weight: .semibold)
                    Spacer(minLength: 4)
                    Button("Refresh") { reloadVerifyCache() }
                        .controlSize(.small)
                    Button("Clear All Verify Caches") {
                        let freed = AgentVerificationCache.clearAll()
                        reloadVerifyCache()
                        verifyCacheMessage = "Cleared the VerifyDerivedData cache (\(AgentVerificationCache.format(bytes: freed)) freed)."
                    }
                    .controlSize(.small)
                    .disabled(verifyCacheEntries.isEmpty)
                    .help("Remove every project's VerifyDerivedData cache. Project sources and build outputs are not touched.")
                }
                if verifyCacheEntries.isEmpty {
                    Text("No verification cache entries yet.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(verifyCacheEntries) { entry in
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(appAccent)
                            Text(entry.name)
                                .font(.system(size: 11 * appFontScale, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(AgentVerificationCache.format(bytes: entry.bytes))
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                            Button("Clear") {
                                let freed = AgentVerificationCache.clearEntry(at: entry.url)
                                reloadVerifyCache()
                                verifyCacheMessage = "Cleared cache entry (\(AgentVerificationCache.format(bytes: freed)) freed)."
                            }
                            .controlSize(.small)
                            .help("Remove this project's VerifyDerivedData cache")
                        }
                        .padding(6)
                        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
                if let verifyCacheMessage {
                    Label(verifyCacheMessage, systemImage: "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var trustedPanel: some View {
        panel("Trusted folders", icon: "folder.badge.plus") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Explicit folder trust is required before any terminal command runs. Edit with AI and Fix with AI use the loaded project folder; the first terminal call shows a Trust This Folder approval, which is saved in the project's .iosbuildassistant/terminal-approvals.json so this project is not asked again. A new project has its own folder and needs a fresh approval. Create with AI uses the first trusted folder listed here. Trusted folders whose folder no longer exists on disk — deleted in Finder or removed with its project — are removed automatically from this list.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if trustedFolders.isEmpty {
                    Text("No trusted folders.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(trustedFolders, id: \.self) { path in
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(appAccent)
                            Text(path)
                                .font(.system(size: 11 * appFontScale, design: .monospaced))
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button("Remove") {
                                AgentTerminalSettings.untrust(folder: URL(fileURLWithPath: path))
                                reload()
                                statusMessage = "Removed trusted folder: \(path)"
                                statusIsError = false
                            }
                            .controlSize(.small)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button {
                        chooseTrustedFolder()
                    } label: {
                        Label("Add Trusted Folder…", systemImage: "folder.badge.plus")
                    }
                    .controlSize(.small)
                    Button("Clear Always-Allowed Commands") {
                        AgentTerminalSettings.clearAlwaysAllowedCommands()
                        reload()
                        statusMessage = "Cleared all Always Allow This Command entries."
                        statusIsError = false
                    }
                    .controlSize(.small)
                    .disabled(allowedCommandGroups.isEmpty)
                    .help("Remove every saved Always Allow This Command entry in every trusted folder. You can remove individual commands or one folder's commands in the panel below.")
                    Button {
                        Task { await runTestTerminal() }
                    } label: {
                        Label(testRunning ? "Running terminal test…" : "Test Terminal", systemImage: "play.fill")
                    }
                    .controlSize(.small)
                    .disabled(!enabled || trustedFolders.isEmpty || testRunning)
                    .help("Run safe read-only pwd and ls through the same persistent bash terminal engine in the first trusted folder. There is no separate terminal window; the AI agent calls the terminal during Create, Edit or Fix with AI and its output appears in Live agent output.")
                }
                Text("There is no separate terminal window: the built-in agent runs commands in the background during Create/Edit/Fix with AI and shows the command, output and exit code in Live agent output. Use Test Terminal to see the terminal engine run pwd and ls in the first trusted folder.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let testOutput {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Terminal test output", systemImage: "terminal")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(appAccent)
                        ScrollView {
                            Text(testOutput)
                                .font(.system(size: 11 * appFontScale, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                        .frame(maxHeight: 150)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var allowedCommandsPanel: some View {
        panel("Always-allowed commands", icon: "checkmark.shield") {
            VStack(alignment: .leading, spacing: 9) {
                Text("These exact commands were saved with Always Allow This Command in This Folder. They run without asking while the folder is trusted. Remove one command or clear a folder's list when an approval was too broad; anything removed asks for approval again.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if allowedCommandGroups.isEmpty {
                    Text("No always-allowed commands saved.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(allowedCommandGroups) { group in
                        AllowedCommandsGroupView(
                            group: group,
                            appFontScale: appFontScale,
                            appAccent: appAccent,
                            onRemove: { command in
                                AgentTerminalSettings.removeAllowedCommand(command, folder: URL(fileURLWithPath: group.folder))
                                reload()
                                statusMessage = "Removed always-allowed command: \(AgentTerminalPolicy.displayName(for: command))"
                                statusIsError = false
                            },
                            onRemoveAll: {
                                AgentTerminalSettings.clearAllowedCommands(for: URL(fileURLWithPath: group.folder))
                                reload()
                                statusMessage = "Removed all always-allowed commands for \(group.folder)."
                                statusIsError = false
                            }
                        )
                    }
                    Text("\(allowedCommandGroups.reduce(0) { $0 + $1.commands.count }) saved command\(allowedCommandGroups.reduce(0) { $0 + $1.commands.count } == 1 ? "" : "s") in \(allowedCommandGroups.count) folder\(allowedCommandGroups.count == 1 ? "" : "s").")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var transcriptHistoryPanel: some View {
        panel("Saved terminal transcripts", icon: "doc.on.doc") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Each project keeps its latest Agent Terminal transcript in settings.sqlite3 for Copy, Export and Restore Last Run. Records are limited to \(AgentTerminalTranscriptHistory.maxEvents) events with long fields clipped. Retention keeps the \(AgentTerminalTranscriptHistory.maxSavedFolders) most recent project transcripts and automatically removes anything not updated for 30 days.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text("\(savedTranscriptCount) saved transcript\(savedTranscriptCount == 1 ? "" : "s").")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Clear All Saved Transcripts") {
                        AgentTerminalTranscriptHistory.clearAll()
                        reload()
                        statusMessage = "Cleared all saved Agent Terminal transcripts."
                        statusIsError = false
                    }
                    .controlSize(.small)
                    .disabled(savedTranscriptCount == 0)
                    .help("Remove every saved Agent Terminal transcript from settings.sqlite3. Existing transcript menus will show no saved history.")
                }
            }
        }
    }

    private var policyPanel: some View {
        panel("Command approval rules", icon: "list.bullet.rectangle", defaultExpanded: false) {
            VStack(alignment: .leading, spacing: 7) {
                bullet("Safe read-only commands run automatically after folder trust: pwd, ls, cat, head, tail, wc, grep, rg, which, uname, date, git status/diff/log/show/rev-parse/ls-files, swift --version, xcodebuild -version, xcrun --find.")
                bullet("Trusting a project folder approves the terminal for that whole project: its commands run without asking again, and the approval is read from .iosbuildassistant/terminal-approvals.json inside the folder so it survives app restarts and a reset settings database. A new project folder starts unapproved.")
                bullet("Folder trust is still required: Allow Once trusts only for the current run, Trust This Folder saves the approval for the project, and Deny blocks terminal access. Untrusting a folder deletes its project approval file.")
                bullet("Foreground commands share one persistent bash session, so cd and exported variables persist. Each foreground command has a timeout (default 30s, max 300s); a timeout kills the shell process group and the next command restarts a clean shell.")
                bullet("Background commands (background=true) run in a detached process group. Inspect with terminal_control action list/output and stop them with action stop; closing the run kills the shell and all background process groups.")
                bullet("Terminal output is capped at 20,000 characters. Logs show the command summary, duration and result; tokens/keys in arguments are never sent to the shell environment.")
                bullet("Create/Edit/Fix show an Agent Terminal transcript panel with commands, output, exit codes, approval waits and background Stop buttons. Non-read-only commands snapshot the workspace and merge terminal file changes into the same Revert Last AI Edit / Revert AI Fix backup.")
                bullet("Codex OAuth uses native Responses API tool calling with automatic fallback to the text tool protocol; the agent is guided to verify changed Swift files with swiftc -parse before finishing.")
                bullet("Always Allow This Command entries are listed per trusted folder above so you can remove one command or a whole folder's list. After Edit/Fix, Verify with Terminal runs swiftc -parse on the changed Swift files in batches, then an approved quiet xcodebuild build for the resolved project scheme on iOS Simulator with an isolated, clearable DerivedData cache; both stages and the build timeout are configurable in Verify with Terminal settings above; Swift syntax or compiler diagnostics are sent back to the AI for one correction turn, and verified again. Build setup failures (scheme, destination, Xcode, project, timeout or denied approval) are reported without AI code repair. It is also available for any loaded project from the Build & Install header and the project-ready card. Background rows show RUNNING/EXITED with live output and Stop All. The latest transcript is saved per project in SQLite with Copy, Export, Restore Last Run and Clear in the transcript … menu; only the 20 most recent project transcripts are kept and records untouched for 30 days are pruned automatically. Use Clear All Saved Transcripts above to remove them immediately.")
            }
        }
    }

    private func chooseTrustedFolder() {
        let app = NSApp
        app?.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "Trust a Folder for the Agent Terminal"
        panel.message = "Choose a folder where the agent terminal may run commands."
        panel.prompt = "Trust Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        AgentTerminalSettings.trust(folder: url)
        reload()
        statusMessage = "Trusted folder: \(AgentTerminalSettings.canonicalFolder(url).path)"
        statusIsError = false
    }

    private func runTestTerminal() async {
        guard let first = trustedFolders.first else { return }
        testRunning = true
        testOutput = nil
        let session = AgentTerminalSession(rootURL: URL(fileURLWithPath: first))
        defer { session.close() }
        let pwd = await session.execute(AgentToolCall(id: "test-pwd", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        let ls = await session.execute(AgentToolCall(id: "test-ls", name: "terminal", arguments: "{\"command\":\"ls\"}"))
        var lines = [pwd.text]
        if !ls.isError {
            lines.append(ls.text)
        }
        testOutput = lines.joined(separator: "\n\n")
        testRunning = false
    }

    private func reload() {
        enabled = AgentTerminalSettings.isEnabled
        let removedMissing = AgentTerminalSettings.pruneMissingTrustedFolders()
        trustedFolders = AgentTerminalSettings.trustedFolders()
        if !removedMissing.isEmpty {
            statusMessage = "Removed \(removedMissing.count) trusted folder\(removedMissing.count == 1 ? "" : "s") that no longer exist\(removedMissing.count == 1 ? "s" : "") on disk."
            statusIsError = false
        }
        allowedCommandGroups = AgentTerminalSettings.allowedCommandGroups()
        savedTranscriptCount = AgentTerminalTranscriptHistory.savedCount()
        verifySyntaxEnabled = AgentVerificationSettings.isSyntaxEnabled()
        verifyBuildEnabled = AgentVerificationSettings.isBuildEnabled()
        verifyTimeoutSeconds = Int(AgentVerificationSettings.buildTimeout())
        verifyMaxRepairAttempts = AgentVerificationSettings.maxRepairAttempts()
        reloadVerifyCache()
    }

    private func reloadVerifyCache() {
        verifyCacheEntries = AgentVerificationCache.entries()
        verifyCacheBytes = AgentVerificationCache.totalSizeBytes()
    }

    private func panel<Content: View>(_ title: String, icon: String, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        SettingsFoldPanel(
            foldID: "terminal.\(SettingsFold.slug(title))",
            title: title,
            icon: icon,
            tint: appAccent,
            headerStyle: .accentLabel,
            defaultExpanded: defaultExpanded,
            padding: 13,
            radius: 12,
            surfaceOpacity: 0.035,
            strokeOpacity: 0.08,
            content: content
        )
    }

    private func pill(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.05), in: Capsule())
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").foregroundStyle(appAccent)
            Text(text)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


/// One folder's saved Always-Allow commands, folded by default so the card
/// stays compact; the header shows the folder and command count.
private struct AllowedCommandsGroupView: View {
    let group: AgentTerminalAllowedCommandGroup
    let appFontScale: CGFloat
    let appAccent: Color
    let onRemove: (String) -> Void
    let onRemoveAll: () -> Void
    @State private var expanded: Bool

    init(group: AgentTerminalAllowedCommandGroup, appFontScale: CGFloat, appAccent: Color, onRemove: @escaping (String) -> Void, onRemoveAll: @escaping () -> Void) {
        self.group = group
        self.appFontScale = appFontScale
        self.appAccent = appAccent
        self.onRemove = onRemove
        self.onRemoveAll = onRemoveAll
        _expanded = State(initialValue: SettingsFold.isExpanded("terminal.allowed.\(SettingsFold.slug(group.folder))", default: false))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        expanded.toggle()
                        SettingsFold.setExpanded("terminal.allowed.\(SettingsFold.slug(group.folder))", expanded)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 10)
                        Image(systemName: "folder.fill")
                            .foregroundStyle(appAccent)
                        Text(group.folder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(expanded ? 2 : 1)
                            .truncationMode(.middle)
                        Text("\(group.commands.count)")
                            .font(.system(size: 10 * appFontScale, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "Collapse the saved commands for this folder" : "Show the \(group.commands.count) saved command\(group.commands.count == 1 ? "" : "s") for this folder")
                .accessibilityLabel("\(group.folder), \(group.commands.count) always-allowed command\(group.commands.count == 1 ? "" : "s"), \(expanded ? "expanded" : "collapsed")")
                Button("Remove All") { onRemoveAll() }
                    .controlSize(.small)
                    .help("Forget every always-allowed command for this folder")
            }
            if expanded {
                ForEach(Array(group.commands.enumerated()), id: \.offset) { _, command in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                        Text(command)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button {
                            onRemove(command)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        .controlSize(.small)
                        .help("Ask for approval again the next time this exact command runs in this folder")
                    }
                    .padding(7)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
        .padding(9)
        .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
