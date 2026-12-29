import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension BuilderView {
    func handlePaletteAction(_ action: String?) {
        switch action {
        case "build":
            if project == nil { AppWindows.showStartScreen() } else if !busy { startBuild() }
        case "stop":
            if busy { stopBuild() }
        case "kanban":
            if let project { AppWindows.showKanban(projectURL: project) }
        case "doctor":
            AppWindows.showSettings(tab: .tools)
        default:
            break
        }
    }

    func checkForUpdates(force: Bool = false) {
        guard force || UpdateChecker.autoCheckIsDue() else { return }
        Task {
            guard let info = try? await UpdateChecker.latestRelease() else { return }
            UpdateChecker.recordCheck()
            if info.isNewerThanCurrent {
                let wasShowing = availableUpdate?.version == info.version
                availableUpdate = info
                NotificationCenter.default.post(name: .openUpdateAvailable, object: nil)
                if !wasShowing {
                    AppNotifications.notify(
                        title: "Update available — iOS Build Assistant \(info.version)",
                        body: "You are on \(UpdateChecker.effectiveCurrentVersion). Use the Update button in the header to download it.",
                        identifier: "update-\(info.version)"
                    )
                }
            }
        }
    }

    var projectFolderForFramework: URL? {
        project?.deletingLastPathComponent()
    }

    func refreshFrameworkPreflight() {
        guard let folder = projectFolderForFramework else {
            frameworkReport = nil
            frameworkReportID = nil
            return
        }
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
        let stored = ProjectFileStore.project(folder: folder)
        let detected = stored?.frameworkPluginID ?? FrameworkSupport.detectFramework(in: folder, appName: appName)
        guard let detected else {
            frameworkReport = nil
            frameworkReportID = nil
            return
        }
        frameworkReportID = detected
        // The requirement check spawns toolchain probes, so it never runs on
        // the main thread — a cached report is used until a fresh one has
        // been computed in the background.
        if let cached = FrameworkRequirements.cachedReport(frameworkID: detected, minimumIOS: minimum) {
            frameworkReport = cached
        } else {
            frameworkReport = nil
        }
        let requestedID = detected
        Task { @MainActor in
            let report = await FrameworkRequirements.checkAsync(frameworkID: requestedID, minimumIOS: minimum)
            guard frameworkReportID == requestedID else { return }
            frameworkReport = report
        }
    }

    func installFrameworkRemedy(_ remedy: FrameworkRequirement.Remedy) {
        switch remedy {
        case .installManagedNode, .installManagedRust:
            frameworkInstallLog = []
            FrameworkRequirements.runInstall(remedy, onOutput: { line in
                frameworkInstallLog.append(line)
                if frameworkInstallLog.count > 12 { frameworkInstallLog.removeFirst(frameworkInstallLog.count - 12) }
            }, completion: { success in
                if success {
                    frameworkInstallLog.append(remedy == .installManagedRust ? "Private Rust toolchain ready." : "Node.js private runtime ready.")
                }
                FrameworkRequirements.invalidateRequirementCache()
                refreshFrameworkPreflight()
                checkSetup()
            })
        case .openURL(let string):
            if let url = URL(string: string) { NSWorkspace.shared.open(url) }
        }
    }

    @ViewBuilder var frameworkPreflightPanel: some View {
        if let report = frameworkReport, let frameworkID = frameworkReportID {
            let plugin = FrameworkCatalog.plugin(id: frameworkID)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: plugin?.iconName ?? "square.stack.3d.up.fill")
                        .foregroundStyle(appAccent)
                        .font(.system(size: 12 * appFontScale, weight: .semibold))
                    Text("Framework: \(plugin?.name ?? frameworkID)")
                        .appFont(.callout, weight: .semibold)
                    if report.ready {
                        Label("Requirements OK", systemImage: "checkmark.circle.fill")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.green)
                    } else {
                        Label("Build pre-flight: missing requirements", systemImage: "exclamationmark.triangle.fill")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 4)
                    Button { refreshFrameworkPreflight(); checkSetup() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .disabled(busy || setupBusy != nil)
                        .help("Recheck framework requirements")
                }
                if !report.ready {
                    ForEach(report.missing) { item in
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).appFont(.caption)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(item.title): \(item.detail)").appFont(.caption)
                                if let remedy = item.remedy {
                                    Text(remedyHelpText(remedy)).appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 4)
                            if let remedy = item.remedy {
                                Button(remedy.buttonTitle) { installFrameworkRemedy(remedy) }
                                    .controlSize(.small)
                                    .disabled(busy || setupBusy != nil)
                            }
                        }
                    }
                    Text("Install the missing tools here, then press Recheck. Capacitor builds also run npm install and npx cap sync ios, and Tauri builds run cargo build for the Rust core, with live output in the Build Log.")
                        .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(report.summaryText).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !frameworkInstallLog.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(frameworkInstallLog.enumerated()), id: \.offset) { _, line in
                            Text(line).appFont(.caption2, design: .monospaced).lineLimit(1).truncationMode(.tail)
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((report.ready ? Color.green : Color.orange).opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder((report.ready ? Color.green : Color.orange).opacity(0.18)))
        }
    }

    func remedyHelpText(_ remedy: FrameworkRequirement.Remedy) -> String {
        switch remedy {
        case .installManagedNode: return "Downloads Node.js 24+ into ~/Library/Application Support/iOS Build Assistant/Frameworks/node with live output and SHA-256 verification. No admin rights; easy to remove."
        case .installManagedRust: return "Downloads a private Rust toolchain (Rust, Cargo, the iOS targets and tauri-cli) into ~/Library/Application Support/iOS Build Assistant/Frameworks/rust with live output. No admin rights; transactional install; easy to remove."
        case .openURL(let url): return "Opens \(url)."
        }
    }

    var setupPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                if checkingSetup {
                    ProgressView().controlSize(.small)
                    Text("Checking environment…").appFont(.callout).foregroundStyle(.secondary)
                } else if let setup {
                    Image(systemName: setup.requiredReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(setup.requiredReady ? Color.green : Color.orange)
                    Text(setup.requiredReady ? "Environment ready" : "Setup needed")
                        .appFont(.callout, weight: .semibold)
                } else {
                    Text("Could not check tools").appFont(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    AppWindows.showDevicesSimulators(
                        preferredBundleID: devicesManagerPreferredBundleID,
                        preferredSimulatorUDID: lastBuild?.target == .simulator ? lastBuild?.simulatorUDID : nil
                    )
                } label: {
                    Label("Devices & Simulators…", systemImage: "iphone.gen3")
                }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Inspect iOS Simulators and paired devices, boot or shut down and erase Simulators, uninstall apps to reset icon caches, and stream live console logs")
                Button { checkSetup() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(checkingSetup || setupBusy != nil || busy)
                    .help("Recheck tools")
                    .accessibilityLabel("Recheck tools")
                if setup != nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { setupExpanded.toggle() }
                    } label: { Image(systemName: setupExpanded ? "chevron.up" : "chevron.down") }
                        .buttonStyle(.borderless)
                        .disabled(checkingSetup || setupBusy != nil || busy)
                        .help(setupExpanded ? "Hide tool details" : "Show tool details")
                        .accessibilityLabel(setupExpanded ? "Hide tool details" : "Show tool details")
                }
            }
            if let setup, setupExpanded {
                Divider().opacity(0.6)
                Text("REQUIRED TO BUILD").appFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                ForEach(setup.required) { setupRow($0) }
                Divider().padding(.vertical, 1)
                Text("OPTIONAL · NOT NEEDED TO BUILD").appFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                ForEach(setup.optional) { setupRow($0) }
            }
            if let setupBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(setupBusy).appFont(.caption).foregroundStyle(.secondary)
                }
            }
            if let setupError {
                Text(setupError).appFont(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    func setupRow(_ item: SetupItem) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: item.status.iconName)
                .foregroundStyle(setupColor(item.status))
                .font(.system(size: 12 * appFontScale, weight: .semibold))
                .frame(width: 15, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).appFont(.callout, weight: .medium)
                Text(item.detail).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let action = item.action {
                Button(action.buttonTitle) { performSetup(action) }
                    .controlSize(.small)
                    .disabled(checkingSetup || setupBusy != nil || busy)
            }
        }
    }

    func setupColor(_ status: SetupItem.Status) -> Color {
        switch status {
        case .ready: return .green
        case .missing: return .orange
        case .optionalMissing: return .secondary
        }
    }

    func checkSetup() {
        checkingSetup = true
        setupError = nil
        if !busy && !loadingSchemes && !loadingDevices {
            status = "Checking tools…"
            failure = false
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let report = SetupChecker.check()
            DispatchQueue.main.async {
                setup = report
                checkingSetup = false
                if !report.requiredReady { setupExpanded = true }
                if !loadingSchemes && !loadingDevices { setIdleStatus() }
            }
        }
    }

    func setIdleStatus() {
        guard !busy, !loadingSchemes, !loadingDevices else { return }
        if checkingSetup {
            status = "Checking tools…"
            failure = false
        } else if let setup, !setup.requiredReady {
            status = "Setup needed — install the required tools."
            failure = true
        } else {
            status = "Ready"
            failure = false
        }
    }

    func performSetup(_ action: SetupItem.Action) {
        setupError = nil
        switch action {
        case .openXcodeAppStore:
            openExternal("macappstore://apps.apple.com/app/xcode/id497799835", fallback: "https://apps.apple.com/app/xcode/id497799835")
        case .openHomebrew:
            openExternal("https://brew.sh")
        case .openXcode(let path):
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .selectXcode(let path):
            switchXcode(path)
        case .installXcodeGen(let brewPath):
            installXcodeGen(brewPath)
        case .installGitHubCLI(let brewPath):
            installGitHubCLI(brewPath)
        case .installNode:
            setupBusy = "Installing private Node.js 24+ runtime in your Library folder…"
            FrameworkRequirements.runInstall(.installManagedNode, onOutput: { line in
                log += line + "\n"
            }, completion: { success in
                setupBusy = nil
                if success { checkSetup() } else { setupError = "Node.js runtime install failed. See the Build Log output." }
            })
        case .openNodeDownload:
            openExternal("https://nodejs.org/en/download")
        case .openGodotDownload:
            openExternal(GodotToolchain.downloadURL)
        case .openGodotTemplates:
            openExternal(GodotToolchain.exportTemplateGuideURL)
        }
    }

    func openExternal(_ primary: String, fallback: String? = nil) {
        if let url = URL(string: primary), NSWorkspace.shared.open(url) { return }
        if let fallback, let url = URL(string: fallback) { NSWorkspace.shared.open(url) }
    }

    func switchXcode(_ appPath: String) {
        let developerDir = appPath + "/Contents/Developer"
        let command = "/usr/bin/xcode-select --switch " + shellQuote(developerDir)
        let script = "do shell script " + appleScriptQuote(command) + " with administrator privileges"
        runSetupTask(label: "Waiting for administrator approval…", executable: "/usr/bin/osascript", arguments: ["-e", script]) { result in
            if result.succeeded {
                log += "\nSelected Xcode at \(appPath).\n"
                checkSetup()
            } else {
                setupError = result.output.isEmpty ? "Could not select Xcode." : result.output
            }
        }
    }

    func installXcodeGen(_ brewPath: String) {
        runSetupTask(label: "Installing XcodeGen with Homebrew…", executable: brewPath, arguments: ["install", "xcodegen"]) { result in
            log += "\n$ brew install xcodegen\n" + result.output + "\n"
            if result.succeeded {
                checkSetup()
            } else {
                setupError = "XcodeGen install failed: " + lastLine(result.output)
            }
        }
    }

    func installGitHubCLI(_ brewPath: String) {
        runSetupTask(label: "Installing GitHub CLI with Homebrew…", executable: brewPath, arguments: ["install", "gh"]) { result in
            log += "\n$ brew install gh\n" + result.output + "\n"
            if result.succeeded {
                checkSetup()
            } else {
                setupError = "GitHub CLI install failed: " + lastLine(result.output)
            }
        }
    }

    func runSetupTask(label: String, executable: String, arguments: [String], completion: @escaping (CommandOutput) -> Void) {
        setupBusy = label
        setupError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = SetupChecker.runCommand(executable, arguments)
            DispatchQueue.main.async {
                setupBusy = nil
                completion(result)
            }
        }
    }

    func lastLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "see Build Log"
    }

    func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func appleScriptQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func panel<V: View>(_ title: String, icon: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
    }

    func row<V: View>(_ label: String, @ViewBuilder content: () -> V) -> some View {
        HStack(spacing: 10) { Text(label).frame(width: 104, alignment: .leading).lineLimit(1); content() }
    }

    var teamMenu: some View {
        Menu {
            ForEach(xcodeTeams) { option in
                Button {
                    team = option.id
                } label: {
                    if team == option.id {
                        Label(option.menuTitle, systemImage: "checkmark")
                    } else {
                        Text(option.menuTitle)
                    }
                }
            }
            Divider()
            Button("Clear Team ID") { team = "" }
        } label: {
            Label("Xcode", systemImage: "person.crop.circle.badge.checkmark")
        }
        .controlSize(.small)
        .fixedSize()
        .help("Choose a team read from Xcode Settings › Accounts and installed profiles")
        .accessibilityLabel("Choose team from Xcode")
    }

    var xcodeSigningNote: some View {
        HStack(alignment: .top, spacing: 6) {
            if loadingXcodeSigning {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: xcodeTeams.isEmpty && installedProfiles.isEmpty ? "info.circle" : "checkmark.seal.fill")
                    .foregroundStyle(xcodeTeams.isEmpty && installedProfiles.isEmpty ? Color.secondary : Color.green)
                    .font(.system(size: 11 * appFontScale, weight: .semibold))
                    .frame(width: 14, height: 14)
            }
            Text(xcodeSigningText)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { loadXcodeSigning() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(loadingXcodeSigning || busy)
                .help("Read teams and provisioning profiles from Xcode settings")
                .accessibilityLabel("Reload Xcode teams and profiles")
        }
    }

    var xcodeSigningText: String {
        if loadingXcodeSigning { return "Reading teams and profiles from Xcode settings…" }
        if xcodeTeams.isEmpty && installedProfiles.isEmpty {
            return "No Xcode account teams or profiles found. Open Xcode › Settings › Accounts, or type a Team ID."
        }
        var parts: [String] = []
        if let selected = xcodeTeams.first(where: { $0.id == team }) {
            parts.append("Team from Xcode: \(selected.displayName) · \(selected.id)")
        } else if let last = xcodeTeams.first(where: { $0.isLastSelected }) {
            parts.append("Xcode team: \(last.displayName) · \(last.id)")
        } else if xcodeTeams.count == 1, let only = xcodeTeams.first {
            parts.append("Xcode team: \(only.displayName) · \(only.id)")
        } else if !xcodeTeams.isEmpty {
            parts.append("\(xcodeTeams.count) Xcode teams available")
        }
        if !installedProfiles.isEmpty {
            let active = installedProfiles.filter { !$0.isExpired }.count
            parts.append("\(active) active profile\(active == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ") + "."
    }

    func loadXcodeSigning() {
        guard !loadingXcodeSigning else { return }
        if ProcessInfo.processInfo.environment["IOSBA_DEMO_SIGNING"] == "1" {
            xcodeTeams = [XcodeTeam(id: "DEMO123456", name: "Example Developer", kind: "team", isLastSelected: true, profileCount: 3, fromProfilesOnly: false)]
            installedProfiles = []
            team = "DEMO123456"
            loadingXcodeSigning = false
            return
        }
        loadingXcodeSigning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let info = XcodeSigningReader.scan()
            DispatchQueue.main.async {
                xcodeTeams = info.teams
                installedProfiles = info.profiles
                loadingXcodeSigning = false
                if team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let defaultTeam = info.defaultTeamID {
                    team = defaultTeam
                }
            }
        }
    }

    func profileRow(_ name: String, url: Binding<URL?>) -> some View {
        row(name) {
            Menu {
                if installedProfiles.isEmpty {
                    Button("No profiles found in Xcode settings") {}
                        .disabled(true)
                } else {
                    ForEach(installedProfiles) { profile in
                        Button {
                            url.wrappedValue = profile.url
                            if !profile.teamID.isEmpty { team = profile.teamID }
                        } label: {
                            Text(profile.menuTitle)
                        }
                        .disabled(profile.isExpired)
                    }
                }
                Divider()
                Button("Choose File…") { chooseProfileFile(url) }
                if url.wrappedValue != nil {
                    Button("Clear") { url.wrappedValue = nil }
                }
            } label: {
                Label(profileLabel(url.wrappedValue), systemImage: "doc.badge.gearshape")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(url.wrappedValue?.path ?? "Choose an installed Xcode profile or a .mobileprovision file")
        }
    }

    func profileLabel(_ url: URL?) -> String {
        guard let url else { return "Choose Profile…" }
        if let installed = installedProfiles.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            return installed.name
        }
        return url.lastPathComponent
    }

    func chooseProfileFile(_ url: Binding<URL?>) {
        let panel = NSOpenPanel()
        panel.message = "Select a .mobileprovision file"
        panel.allowedContentTypes = [.init(filenameExtension: "mobileprovision") ?? .data]
        if panel.runModal() == .OK { url.wrappedValue = panel.url }
    }
}
