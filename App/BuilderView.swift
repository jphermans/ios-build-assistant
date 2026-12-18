import SwiftUI
import AppKit

@MainActor struct BuilderView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.confirmBeforeBuild) private var confirmBeforeBuild
    @Environment(\.autoOpenOutput) private var autoOpenOutput
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    @State private var project: URL?
    @State private var projectChoices: [URL] = []
    @State private var chooseProject = false
    @State private var schemes: [String] = []
    @State private var scheme = ""
    @State private var configuration = "Release"
    @State private var minimum = "18.0"
    @State private var target = Destination.phone
    @State private var signing = Signing.automatic
    @State private var team = ""
    @State private var profile: URL?
    @State private var exportProfile: URL?
    @State private var xcodeTeams: [XcodeTeam] = []
    @State private var installedProfiles: [XcodeSigningProfile] = []
    @State private var loadingXcodeSigning = false
    @State private var export = Export.development
    @State private var install = false
    @State private var devices: [TargetDevice] = []
    @State private var device = ""
    @State private var output: URL?
    @State private var result: URL?
    @State private var status = "Checking tools…"
    @State private var failure = false
    @State private var setup: SetupReport?
    @State private var checkingSetup = true
    @State private var setupBusy: String?
    @State private var setupError: String?
    @State private var setupExpanded = false
    @State private var busy = false
    @State private var loadingSchemes = false
    @State private var loadingDevices = false
    @State private var materializingProjectFile = false
    @State private var log = ""
    @State private var confirm = false

    private var defaultOutput: URL? { project?.deletingLastPathComponent().appendingPathComponent("build") }
    private var allowsInstall: Bool { target == .simulator || export != .appStore }
    private var exportExplanation: String {
        switch export {
        case .development:
            return "Development: Apple Development certificate + development profile limited to registered devices. For testing on your own devices. Automatic signing manages the profile; Manual uses your Archive profile."
        case .adHoc:
            return "Ad Hoc: Apple Distribution certificate + ad hoc profile listing each device UDID. Installs only on registered devices, outside the App Store."
        case .appStore:
            return "App Store Connect: Apple Distribution certificate + App Store profile with no device list. Produces an .ipa for TestFlight/App Store; cannot be installed directly here."
        }
    }
    private var canStart: Bool {
        !busy && !materializingProjectFile && !checkingSetup && setupBusy == nil && setup?.requiredReady == true &&
        !loadingSchemes && project != nil && schemes.contains(scheme) &&
        !configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (!allowsInstall || !install || (!loadingDevices && !device.isEmpty))
    }
    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 50, height: 50).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Build & Install").appFont(.title2, weight: .bold)
                    Text("Archive an iOS or iPadOS project without opening Xcode.").foregroundStyle(.secondary)
                }
                Spacer()
                Button { AppWindows.showNewProject() } label: { Label("New Project…", systemImage: "plus") }
                    .buttonStyle(.bordered)
                    .help("Create a new SwiftUI iOS project")
                Button { AppWindows.showSettings(tab: .app) } label: { Label("App Settings…", systemImage: "gearshape") }
                    .help("Appearance and application settings")
                Button { AppWindows.showSettings(tab: .ai) } label: { Label("AI Settings…", systemImage: "sparkles") }
                    .help("AI provider, live coding models, free model router and API key")
                Button { AppWindows.showHelp() } label: { Label("Help", systemImage: "questionmark.circle") }
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        setupPanel
                        panel("1. Project", icon: "folder") {
                            HStack {
                                Button("Open Project…") { openProject() }
                                    .help("Open an .iosproject project file, an .xcodeproj or an .xcworkspace. A project file without an Xcode project creates one so you can continue building.")
                                    .disabled(materializingProjectFile)
                                Button("Scan Folder…") { scanFolder() }
                                    .disabled(materializingProjectFile)
                            }
                            if materializingProjectFile {
                                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Opening project file…") }
                            }
                            if let project {
                                Text(project.path).appFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                if loadingSchemes {
                                    HStack { ProgressView().controlSize(.small); Text("Reading schemes…") }
                                } else {
                                    HStack {
                                        Picker("Scheme", selection: $scheme) {
                                            if schemes.isEmpty { Text("No schemes").tag("") }
                                            ForEach(schemes, id: \.self) { Text($0).tag($0) }
                                        }
                                        Button { loadSchemes(project) } label: { Image(systemName: "arrow.clockwise") }
                                            .accessibilityLabel("Reload schemes").help("Reload schemes")
                                    }
                                }
                            } else {
                                Text("Choose an .iosproject, .xcodeproj or .xcworkspace. Loading an .iosproject creates the Xcode project when it is missing.")
                                    .appFont(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        panel("2. Build settings", icon: "hammer") {
                            row("Configuration") {
                                HStack {
                                    TextField("Release", text: $configuration).accessibilityLabel("Configuration")
                                    Menu { Button("Release") { configuration = "Release" }; Button("Debug") { configuration = "Debug" } } label: { Image(systemName: "chevron.down") }
                                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Common configurations")
                                }
                            }
                            row("Minimum iOS") { TextField("18.0", text: $minimum).accessibilityLabel("Minimum iOS version") }
                            Picker("Destination", selection: $target) {
                                Text("iPhone").tag(Destination.phone)
                                Text("iPad").tag(Destination.pad)
                                Text("Simulator").tag(Destination.simulator)
                            }
                                .pickerStyle(.segmented)
                        }
                        if target != .simulator {
                            panel("3. Signing & export", icon: "signature") {
                                Picker("Signing", selection: $signing) {
                                    Text("Automatic").tag(Signing.automatic)
                                    Text("Manual").tag(Signing.manual)
                                }
                                    .pickerStyle(.segmented)
                                row("Team ID") {
                                    HStack(spacing: 6) {
                                        TextField("Use project team if blank", text: $team).accessibilityLabel("Team ID")
                                        if !xcodeTeams.isEmpty { teamMenu }
                                    }
                                }
                                xcodeSigningNote
                                if signing == .manual {
                                    profileRow("Archive", url: $profile)
                                    profileRow("Export", url: $exportProfile)
                                    Text("Choose an installed Xcode profile or a .mobileprovision file. Expired profiles are marked.")
                                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Picker("Export method", selection: $export) { ForEach(Export.allCases) { Text($0.rawValue).tag($0) } }
                                Text(exportExplanation)
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        panel(target == .simulator ? "3. Output & install" : "4. Output & install", icon: "arrow.down.to.line") {
                            HStack {
                                Text(output?.path ?? defaultOutput?.path ?? "build/ next to your project")
                                    .appFont(.caption).lineLimit(1).truncationMode(.middle).help(output?.path ?? defaultOutput?.path ?? "Default output folder")
                                Spacer(minLength: 4)
                                Button("Change…") { output = folderPanel(message: "Choose where to save build runs") ?? output }
                                if output != nil { Button("Reset") { output = nil } }
                            }
                            if allowsInstall {
                                Toggle("Install after build", isOn: $install)
                                if install {
                                    HStack {
                                        Picker("Device", selection: $device) {
                                            Text(loadingDevices ? "Looking for devices…" : devices.isEmpty ? "No available devices" : "Choose a device").tag("")
                                            ForEach(devices) { Text($0.label).tag($0.id) }
                                        }
                                        Button { loadDevices() } label: { Image(systemName: "arrow.clockwise") }
                                            .disabled(loadingDevices).accessibilityLabel("Refresh devices")
                                    }
                                }
                            } else {
                                Text("App Store Connect exports cannot be installed directly.").appFont(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.padding(16)
                }.frame(width: 416).disabled(busy || materializingProjectFile)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Build Log", systemImage: "terminal").appFont(.headline)
                        Spacer()
                        Button("Save Log…") { saveLog() }.disabled(log.isEmpty)
                    }
                    if log.isEmpty {
                        ContentUnavailableView("No build output yet", systemImage: "text.alignleft", description: Text("Commands, progress and errors appear here."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        LogView(text: log, fontScale: logFontScale)
                    }
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: failure ? "exclamationmark.triangle.fill" : result == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(failure ? Color.orange : result == nil ? Color.secondary : Color.green) }
                Text(status).lineLimit(2).help(status)
                Spacer()
                if let folder = result { Button("Show Output") { NSWorkspace.shared.open(folder) } }
                Button(confirmBeforeBuild ? "Review Build…" : "Start Build") {
                    if confirmBeforeBuild { confirm = true } else { startBuild() }
                }.buttonStyle(.borderedProminent).disabled(!canStart)
            }.padding(.horizontal, 17).padding(.vertical, 12)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvas)
            .task {
                checkSetup()
                loadXcodeSigning()
            }
            .onChange(of: target) { if install { loadDevices() } }
            .onChange(of: install) { if install { loadDevices() } }
            .onChange(of: export) { if !allowsInstall { install = false } }
            .onReceive(NotificationCenter.default.publisher(for: .openCreatedProject)) { notification in
                if let url = notification.object as? URL { loadSchemes(url) }
            }
            .alert("Run this build?", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button("Build") { startBuild() }
            } message: { Text(reviewText) }
            .sheet(isPresented: $chooseProject) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Choose a project or project file").appFont(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(projectChoices, id: \.self) { url in
                                Button {
                                    chooseProject = false
                                    openProjectURL(url)
                                } label: {
                                    Label(url.lastPathComponent, systemImage: url.pathExtension.lowercased() == ProjectDraft.fileExtension ? "doc.text" : "hammer")
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 260)
                    Button("Cancel") { chooseProject = false }.keyboardShortcut(.cancelAction)
                }.padding(22).frame(width: 440)
            }
    }

    private var reviewText: String {
        var lines = [project?.lastPathComponent ?? "", "Scheme: \(scheme) • \(configuration)", "Destination: \(target.rawValue) • iOS \(minimum)+"]
        if target != .simulator { lines += ["Signing: \(signing.rawValue) • Export: \(export.rawValue)"] }
        if install, let selected = devices.first(where: { $0.id == device }) { lines += ["Install on: \(selected.label)"] }
        return lines.joined(separator: "\n")
    }

    private var setupPanel: some View {
        panel("Environment", icon: "wrench.and.screwdriver") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if checkingSetup {
                        ProgressView().controlSize(.small)
                        Text("Checking tools…").appFont(.callout).foregroundStyle(.secondary)
                    } else if let setup {
                        Image(systemName: setup.requiredReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(setup.requiredReady ? Color.green : Color.orange)
                        Text(setup.requiredReady ? "Ready to build" : "Install required tools to start")
                            .appFont(.callout, weight: .semibold)
                    } else {
                        Text("Could not check tools.").appFont(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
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
                if let setup {
                    if setupExpanded {
                        Text("REQUIRED TO BUILD").appFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                        ForEach(setup.required) { setupRow($0) }
                        Divider().padding(.vertical, 1)
                        Text("OPTIONAL · NOT NEEDED TO BUILD").appFont(.caption2, weight: .semibold).foregroundStyle(.tertiary)
                        ForEach(setup.optional) { setupRow($0) }
                    } else {
                        Text(compactSetupSummary(setup)).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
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
        }
    }

    private func setupRow(_ item: SetupItem) -> some View {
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

    private func compactSetupSummary(_ report: SetupReport) -> String {
        let missingOptional = report.optional.filter { $0.status != .ready }.map(\.title)
        let optional = missingOptional.isEmpty ? "optional tools installed" : "optional not installed: " + missingOptional.joined(separator: ", ")
        if report.requiredReady {
            return "Xcode and iOS SDK ready · \(optional)"
        }
        return "Missing: " + report.missingRequired.map(\.title).joined(separator: ", ") + " · \(optional)"
    }

    private func setupColor(_ status: SetupItem.Status) -> Color {
        switch status {
        case .ready: return .green
        case .missing: return .orange
        case .optionalMissing: return .secondary
        }
    }

    private func checkSetup() {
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

    private func setIdleStatus() {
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

    private func performSetup(_ action: SetupItem.Action) {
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
        }
    }

    private func openExternal(_ primary: String, fallback: String? = nil) {
        if let url = URL(string: primary), NSWorkspace.shared.open(url) { return }
        if let fallback, let url = URL(string: fallback) { NSWorkspace.shared.open(url) }
    }

    private func switchXcode(_ appPath: String) {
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

    private func installXcodeGen(_ brewPath: String) {
        runSetupTask(label: "Installing XcodeGen with Homebrew…", executable: brewPath, arguments: ["install", "xcodegen"]) { result in
            log += "\n$ brew install xcodegen\n" + result.output + "\n"
            if result.succeeded {
                checkSetup()
            } else {
                setupError = "XcodeGen install failed: " + lastLine(result.output)
            }
        }
    }

    private func runSetupTask(label: String, executable: String, arguments: [String], completion: @escaping (CommandOutput) -> Void) {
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

    private func lastLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "see Build Log"
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func appleScriptQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private func panel<V: View>(_ title: String, icon: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }.padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)))
    }

    private func row<V: View>(_ label: String, @ViewBuilder content: () -> V) -> some View {
        HStack { Text(label).frame(width: 89, alignment: .leading); content() }
    }

    private var teamMenu: some View {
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

    private var xcodeSigningNote: some View {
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

    private var xcodeSigningText: String {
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

    private func loadXcodeSigning() {
        guard !loadingXcodeSigning else { return }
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

    private func profileRow(_ name: String, url: Binding<URL?>) -> some View {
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

    private func profileLabel(_ url: URL?) -> String {
        guard let url else { return "Choose Profile…" }
        if let installed = installedProfiles.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            return installed.name
        }
        return url.lastPathComponent
    }

    private func chooseProfileFile(_ url: Binding<URL?>) {
        let panel = NSOpenPanel()
        panel.message = "Select a .mobileprovision file"
        panel.allowedContentTypes = [.init(filenameExtension: "mobileprovision") ?? .data]
        if panel.runModal() == .OK { url.wrappedValue = panel.url }
    }

    private func openProject() {
        let panel = NSOpenPanel()
        panel.message = "Select an .iosproject project file, an .xcodeproj or an .xcworkspace"
        panel.prompt = "Open"
        panel.allowedContentTypes = ["iosproject", "xcodeproj", "xcworkspace"].compactMap { .init(filenameExtension: $0) }
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { openProjectURL(url) }
    }

    /// Opens an Xcode project immediately, or materializes a saved
    /// `.iosproject` file (creating the scaffold and Xcode project if needed)
    /// and then loads its schemes so building can continue.
    private func openProjectURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" {
            loadSchemes(url)
            return
        }
        guard ext == ProjectDraft.fileExtension else {
            setError("Choose an .iosproject project file, an .xcodeproj or an .xcworkspace.")
            return
        }
        materializingProjectFile = true
        failure = false
        status = "Opening \(url.lastPathComponent)…"
        let fileName = url.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async {
            let opened = Result {
                try ProjectFileLoader(log: { text in DispatchQueue.main.async { log += text } }).open(url)
            }
            DispatchQueue.main.async {
                materializingProjectFile = false
                switch opened {
                case .success(let details):
                    let note = details.messages.joined(separator: "\n")
                    if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                    log += note + "\n"
                    status = details.createdScaffold ? "Created project from \(fileName) — reading schemes…" : (details.generatedXcodeProject ? "Generated missing Xcode project — reading schemes…" : "Opened \(fileName) — reading schemes…")
                    loadSchemes(details.project)
                case .failure(let error):
                    setError(error.localizedDescription)
                }
            }
        }
    }

    private func folderPanel(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func scanFolder() {
        guard let directory = folderPanel(message: "Scan a folder for Xcode projects and .iosproject files") else { return }
        do {
            var items = try BuildTools().discoverProjects(in: directory)
            let drafts = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            items += drafts
            if items.isEmpty { setError("No .xcworkspace, .xcodeproj or .iosproject found in that folder.") }
            else if items.count == 1 { openProjectURL(items[0]) }
            else { projectChoices = items; chooseProject = true }
        } catch { setError(error.localizedDescription) }
    }

    private func loadSchemes(_ url: URL) {
        project = url; schemes = []; scheme = ""; loadingSchemes = true
        status = "Reading schemes…"; failure = false
        DispatchQueue.global(qos: .userInitiated).async {
            let details = Result { try tools().schemes(url) }
            DispatchQueue.main.async {
                guard project == url else { return }
                loadingSchemes = false
                switch details {
                case .success(let list):
                    schemes = list; scheme = list.first ?? ""
                    if list.isEmpty { setError("No schemes found. Make sure the scheme is shared.") } else { setIdleStatus() }
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }

    private func loadDevices() {
        let destination = target
        let previous = device
        device = ""; devices = []; loadingDevices = true
        DispatchQueue.global(qos: .userInitiated).async {
            let details = Result { try tools().devices(destination) }
            DispatchQueue.main.async {
                guard target == destination else { return }
                loadingDevices = false
                switch details {
                case .success(let list):
                    devices = list; device = list.contains { $0.id == previous } ? previous : ""
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }

    private nonisolated func tools() -> BuildTools {
        BuildTools(log: { text in DispatchQueue.main.async { log += text } }, stage: { name in DispatchQueue.main.async { status = name } })
    }

    private func startBuild() {
        guard canStart, let project, let output = output ?? defaultOutput else { return }
        let request = BuildRequest(project: project, scheme: scheme, configuration: configuration.trimmingCharacters(in: .whitespacesAndNewlines), minimum: minimum.trimmingCharacters(in: .whitespacesAndNewlines), target: target, signing: signing, team: target == .simulator ? "" : team.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile, exportProfile: exportProfile, export: export, installID: allowsInstall && install ? device : nil, output: output)
        busy = true; failure = false; result = nil; log = ""; status = "Checking build tools…"
        DispatchQueue.global(qos: .userInitiated).async {
            let details = Result { try tools().build(request) }
            DispatchQueue.main.async {
                busy = false
                switch details {
                case .success(let folder):
                    result = folder
                    status = request.installID == nil ? "Build completed" : "Build completed and installed"
                    if autoOpenOutput { NSWorkspace.shared.open(folder) }
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }

    private func setError(_ message: String) { failure = true; status = message; log += "\nError: \(message)\n" }

    private func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "build.log"
        if panel.runModal() == .OK, let url = panel.url {
            do { try log.write(to: url, atomically: true, encoding: .utf8) }
            catch { setError(error.localizedDescription) }
        }
    }
}

private struct LogView: NSViewRepresentable {
    let text: String
    let fontScale: CGFloat

    func makeNSView(context: Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        if let field = view.documentView as? NSTextView {
            field.isEditable = false
            field.isSelectable = true
            field.font = .monospacedSystemFont(ofSize: 11 * fontScale, weight: .regular)
            field.textContainerInset = NSSize(width: 8, height: 8)
            field.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.74)
        }
        return view
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let field = view.documentView as? NSTextView else { return }
        let desired = NSFont.monospacedSystemFont(ofSize: 11 * fontScale, weight: .regular)
        if abs((field.font?.pointSize ?? 0) - desired.pointSize) > 0.01 {
            field.font = desired
        }
        guard field.string != text else { return }
        let follow = field.string.isEmpty || view.documentVisibleRect.maxY >= field.bounds.maxY - 30
        field.string = text
        if follow { field.scrollToEndOfDocument(nil) }
    }
}
