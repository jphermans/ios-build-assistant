import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor struct BuilderView: View {
    private struct DemoDiffPayload: Identifiable {
        let id = UUID()
        let diffs: [CodeDiffFile]
    }

    /// Details of the most recent successful build used by the Build Log quick
    /// actions (Simulator screenshot / app data) and TestFlight upload.
    private struct LastBuildInfo {
        let folder: URL
        let target: Destination
        let export: Export
        let simulatorUDID: String?
        let bundleID: String?
        let ipaURL: URL?
        let appStoreIPA: URL?
        let projectRoot: URL
        let appName: String

        var hasSimulatorApp: Bool {
            target == .simulator && simulatorUDID != nil && bundleID != nil
        }
    }

    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.confirmBeforeBuild) private var confirmBeforeBuild
    @Environment(\.autoOpenOutput) private var autoOpenOutput
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appExperienceMode) private var experienceMode
    @ObservedObject private var experience = AppExperienceModel.shared
    @State private var project: URL?
    @State private var projectChoices: [URL] = []
    @State private var chooseProject = false
    @State private var showingProjectPicker = false
    @State private var importingProject = false
    @State private var schemes: [String] = []
    @State private var scheme = ""
    @State private var configuration = "Release"
    @State private var minimum = "18.0"
    @State private var projectVersion: ProjectVersionInfo?
    @State private var bumpingVersion = false
    @State private var versionMessage: String?
    @State private var versionError: String?
    @State private var target = Destination.phone
    @State private var signing = Signing.automatic
    @State private var team = ""
    @State private var extraSigning = false
    @State private var profile: URL?
    @State private var exportProfile: URL?
    @State private var xcodeTeams: [XcodeTeam] = []
    @State private var installedProfiles: [XcodeSigningProfile] = []
    @State private var loadingXcodeSigning = false
    @State private var export = Export.development
    @State private var uploadAfterExport = false
    @State private var ascConfigured = AppStoreConnectTokenStore.isConfigured()
    @State private var uploadingToTestFlight = false
    @State private var testFlightUploadMessage: String?
    @State private var testFlightUploadError: String?
    @State private var simulatorActionBusy = false
    @State private var lastSimulatorScreenshotURL: URL?
    @State private var showingSimulatorEventSheet = false
    @State private var verifyingUI = false
    @State private var uiVerificationReport: SimulatorUIVerificationReport?
    @State private var uiVerificationError: String?
    @State private var uiVerificationTask: Task<Void, Never>?
    @State private var fastSimulatorDebugBuild = SettingsDatabase.bool(forKey: "build.fastSimulatorDebug", default: true)
    @State private var runDerivedDataBytes: Int64 = 0
    @State private var buildHistory: [BuildHistoryEntry] = []
    @State private var showingBuildHistory = false
    @State private var uiBaselineComparison: SimulatorUIBaselineComparison?
    @State private var currentUISnapshotSignature: Data?
    @State private var currentUISnapshotText: String?
    @State private var lastBuild: LastBuildInfo?
    @State private var projectHasTests = false
    @State private var runningTests = false
    @State private var testSummary: UnitTestRunSummary?
    @State private var runTestsAfterBuild = SettingsDatabase.bool(forKey: "build.runTestsAfterBuild", default: false)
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
    @State private var setupInstallProgress: FrameworkInstallProgress?
    @State private var setupError: String?
    @State private var setupExpanded = false
    @State private var frameworkReport: FrameworkRequirementReport?
    @State private var frameworkReportID: String?
    @State private var frameworkInstallLog: [String] = []
    @State private var frameworkInstallProgress: FrameworkInstallProgress?
    @State private var busy = false
    @StateObject private var terminalTranscript = AgentTerminalTranscript()
    @State private var loadingSchemes = false
    @State private var loadingDevices = false
    @State private var materializingProjectFile = false
    @State private var log = ""
    @State private var confirm = false
    @State private var showingWizard = true
    @State private var wizardStep: WizardStep = .project
    @State private var availableUpdate: AppUpdateInfo?
    @State private var revertibleBackup: ProjectEditBackup?
    @State private var buildErrors: [BuildCompilerError] = []
    @State private var buildFailureExcerpt = ""
    @State private var buildFailureSummary = ""
    @State private var fixingWithAI = false
    @State private var fixTask: Task<Void, Never>?
    @State private var fixOutput: [String] = []
    @State private var fixSteeringQueue = AgentSteeringQueue()
    @State private var fixSteeringDraft = ""
    @State private var fixStartedAt: Date?
    @State private var fixActivity: String?
    @State private var fixContext: String?
    @State private var fixAppliedSummary: String?
    @State private var fixChangedSwiftPaths: [String] = []
    @State private var fixError: String?
    @State private var fixProfiles: [AIProfile] = []
    @State private var fixProfileID: UUID?
    @State private var fixExternalAgents: [ExternalAgent] = []
    @State private var fixExternalAgentID: String?
    @State private var autoRebuildAfterFix = SettingsDatabase.bool(forKey: "build.autoRebuildAfterFix", default: false)
    @State private var publishTarget: GitHubPublishTarget?
    @State private var showingPullSheet = false
    @State private var fixDiffs: [CodeDiffFile] = []
    @State private var timelinePresentation: AgentTimelinePresentation?
    @State private var showFixDiff = false
    @State private var demoDiffPayload: DemoDiffPayload?
    @State private var localGitAvailable = false
    @State private var initializingGit = false
    @State private var gitPushStatus: GitPushStatus = .empty
    @State private var recentProjects: [StoredProject] = []
    @State private var recentlyCreatedProject: URL?
    @State private var showingExperienceChooser = false

    private var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }

    private enum WizardStep: Int, CaseIterable, Hashable {
        case project = 0, settings, signing, review
    }

    private var defaultOutput: URL? { project?.deletingLastPathComponent().appendingPathComponent("build") }
    private var allowsInstall: Bool { target == .simulator || export != .appStore }
    private var selectedDeviceLabel: String {
        if let selected = devices.first(where: { $0.id == device }) { return selected.label }
        return loadingDevices ? "Looking for devices…" : "Choose a device"
    }

    private var projectSummary: String {
        guard let project else { return "Choose a project" }
        let name = project.deletingPathExtension().lastPathComponent
        return scheme.isEmpty ? name : "\(name) · \(scheme)"
    }

    private var buildSummary: String {
        "\(configuration.trimmingCharacters(in: .whitespacesAndNewlines)) · \(target.rawValue) · iOS \(minimum.trimmingCharacters(in: .whitespacesAndNewlines))+"
    }

    private var signingSummary: String {
        "\(signing.rawValue) · \(export.rawValue)"
    }

    private var outputSummary: String {
        if allowsInstall && install { return "Install on \(selectedDeviceLabel)" }
        if allowsInstall { return output == nil ? "build/ next to project · Install off" : "\(output?.lastPathComponent ?? "build") · Install off" }
        return "Save build · App Store export"
    }

    private var exportSummary: String {
        switch export {
        case .development: return "Test on your own registered devices."
        case .adHoc: return "Install on registered devices outside the App Store."
        case .appStore: return "IPA for TestFlight / App Store; cannot install directly."
        }
    }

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
        !busy && !verifyingUI && !materializingProjectFile && !checkingSetup && setupBusy == nil && setup?.requiredReady == true &&
        !loadingSchemes && project != nil && schemes.contains(scheme) &&
        !configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (!allowsInstall || !install || (!loadingDevices && !device.isEmpty))
    }
    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var appWorking: Bool {
        busy || materializingProjectFile || fixingWithAI || verifyingUI || loadingSchemes
    }

    @ViewBuilder private var projectHeaderButtons: some View {
        Button { AppWindows.showNewProject() } label: { Label("New Project…", systemImage: "plus") }
            .buttonStyle(.bordered)
            .tint(appAccent)
            .help("Create a new SwiftUI iOS project")
        Button { returnToStartScreen() } label: { Label("Start", systemImage: "house") }
            .fixedSize(horizontal: true, vertical: false)
            .disabled(busy || materializingProjectFile || fixingWithAI)
            .help(project == nil
                  ? "You are on the Start Here hub. Start is always in the header so you can return here from any project."
                  : "Close the loaded project and return to the Start Here screen. The project stays saved in your library and on disk.")
        Button { showingPullSheet = true } label: { Label("Pull from GitHub…", systemImage: "arrow.down.to.line.circle") }
            .help("Clone a public repository or pull updates for a public/private repository you can access, then open it in Build & Install")
            .disabled(busy || materializingProjectFile)
        if let project {
            Button { AppWindows.showAdaptProject(url: project) } label: { Label("Edit with AI…", systemImage: "pencil.and.sparkles") }
                .help("Refine or extend this project with natural-language prompts — incremental Swift edits, no Xcode and no starting over")
                .disabled(busy || materializingProjectFile)
            if experiencePolicy.showsBuilderVerifyWithTerminal {
                Button { verifyProjectWithTerminal() } label: { Label("Verify with Terminal", systemImage: "checkmark.shield") }
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(busy || materializingProjectFile || fixingWithAI || !AgentTerminalSettings.isEnabled)
                    .help(AgentTerminalSettings.isEnabled
                          ? "Run swiftc -parse on every project Swift file, then an approved xcodebuild iOS Simulator build check with an AI correction turn for any errors."
                          : "Agent Terminal is off — enable it in Settings → Terminal to verify this project.")
            }
            Button { openPublishSheet(for: project) } label: { pushButtonLabel() }
                .fixedSize(horizontal: true, vertical: false)
                .help(pushButtonHelp)
                .disabled(busy || materializingProjectFile)
        }
    }

    @ViewBuilder private var utilityHeaderButtons: some View {
        Menu {
            Button { AppWindows.showSettings(tab: .app) } label: { Label("App Settings…", systemImage: "gearshape") }
            Button { AppWindows.showSettings(tab: .ai) } label: { Label("AI Settings…", systemImage: "sparkles") }
            if experiencePolicy.showsSettingsTab(.publish) {
                Button { AppWindows.showSettings(tab: .publish) } label: { Label("Publish Settings…", systemImage: "paperplane") }
            }
            Button { AppWindows.showSettings(tab: .sync) } label: { Label("Backup & Sync…", systemImage: "arrow.triangle.2.circlepath.icloud") }
            if experiencePolicy.isAdvanced {
                Button { AppWindows.showSettings(tab: .terminal) } label: { Label("Terminal Settings…", systemImage: "terminal") }
            }
            Divider()
            Button { AppWindows.showHelp() } label: { Label("Help", systemImage: "questionmark.circle") }
            Divider()
            Button { showingExperienceChooser = true } label: {
                Label("Setup Mode: \(experience.mode.shortTitle)…", systemImage: "person.2.wave.2")
            }
            if let availableUpdate {
                Divider()
                Button { UpdateChecker.open(availableUpdate) } label: {
                    Label("Update to \(availableUpdate.version)", systemImage: "arrow.down.circle.fill")
                }
            }
        } label: {
            Label(availableUpdate == nil ? "Settings & Help" : "Settings & Help · Update available", systemImage: "gearshape")
        }
        .fixedSize(horizontal: true, vertical: false)
        .help("App Settings, AI Settings, Publish Settings, Help and available updates. Your protected tokens and choices stay untouched.")
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 50, height: 50).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Build & Install")
                            .appFont(.title2, weight: .bold)
                            .foregroundStyle(appAccent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text("Turn an idea into a running iPhone or iPad app — without opening Xcode.")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .layoutPriority(1)
                    Button { showingExperienceChooser = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: experience.mode.icon)
                                .font(.system(size: 10 * appFontScale, weight: .semibold))
                            Text(experience.mode == .easy ? "Easy mode" : "Advanced mode")
                                .appFont(.caption, weight: .semibold)
                                .lineLimit(1)
                        }
                        .foregroundStyle(experience.mode == .easy ? Color.green : appAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background((experience.mode == .easy ? Color.green : appAccent).opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder((experience.mode == .easy ? Color.green : appAccent).opacity(0.30)))
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .help("Current setup mode: \(experience.mode.title). Click to switch between Easy and Advanced. Saved in settings.sqlite3.")
                    .accessibilityLabel("Setup mode: \(experience.mode.shortTitle)")
                    .accessibilityHint("Opens the Easy and Advanced setup chooser")
                    Spacer(minLength: 8)
                    utilityHeaderButtons
                }
                HStack(spacing: 8) { projectHeaderButtons }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            if showingWizard {
                wizardView
            } else {
                logView
            }
            Divider()
            HStack(spacing: 12) {
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: failure ? "exclamationmark.triangle.fill" : result == nil ? "circle" : "checkmark.circle.fill").foregroundStyle(failure ? Color.orange : result == nil ? Color.secondary : Color.green) }
                Text(status).lineLimit(2).help(status)
                Spacer()
                simulatorQuickActionButtons
                Button { saveLog() } label: { Label("Save Build Log…", systemImage: "square.and.arrow.down") }
                    .controlSize(.small)
                    .disabled(!canSaveLog)
                    .help("Save the current build log as a redacted .log file (includes project, scheme, status and failure details).")
                    .accessibilityLabel("Save Build Log")
                if let folder = result { Button("Show Output") { NSWorkspace.shared.open(folder) } }
            }.padding(.horizontal, 17).padding(.vertical, 12)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvas)
            .onChange(of: appWorking, initial: true) { _, working in
                AppWorkState.shared.setWorking(working, reason: "builder")
            }
            .sheet(isPresented: $showingExperienceChooser) {
                ExperienceModeChooserView {
                    showingExperienceChooser = false
                }
            }
            .task {
                checkSetup()
                refreshFrameworkPreflight()
                loadXcodeSigning()
                checkForUpdates()
                refreshBackupState()
                refreshLocalGitState()
                refreshRecentProjects()
                if experience.mode == .easy {
                    if target == .phone { target = .simulator }
                    configuration = target == .simulator ? "Debug" : "Release"
                }
                if !experience.hasChosenMode || ProcessInfo.processInfo.environment["IOSBA_FORCE_EXPERIENCE_CHOOSER"] == "1" {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    showingExperienceChooser = true
                }
                if let demoPath = ProcessInfo.processInfo.environment["IOSBA_OPEN_PROJECT"], !demoPath.isEmpty {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    openProjectURL(URL(fileURLWithPath: demoPath))
                }
                if ProcessInfo.processInfo.environment["IOSBA_EXPAND_ENVIRONMENT"] == "1" {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    setupExpanded = true
                }
                if CommandLine.arguments.contains("--show-demo-diff") {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let old = """
                    import SwiftUI

                    struct ContentView: View {
                        @State private var count = 0

                        var body: some View {
                            VStack(spacing: 20) {
                                Text("Counter")
                                    .font(.largeTitle.bold())
                                Text("Taps: \\(count)")
                                    .font(.title2)
                                Button("Add one") { count += 1 }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.accentColor)
                            }
                            .padding()
                        }
                    }
                    """
                    let new = """
                    import SwiftUI

                    struct ContentView: View {
                        @State private var count = 0

                        var body: some View {
                            VStack(spacing: 20) {
                                Text("Counter")
                                    .font(.largeTitle.bold())
                                Text("Taps: \\(count)")
                                    .font(.title2)
                                    .contentTransition(.numericText())
                                HStack(spacing: 12) {
                                    Button("Reset") { count = 0 }
                                        .buttonStyle(.bordered)
                                    Button("Add one") { count += 1 }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Color.accentColor)
                                }
                            }
                            .padding()
                            .animation(.snappy, value: count)
                        }
                    }
                    """
                    if let diff = CodeDiffEngine.diff(path: "App/ContentView.swift", oldText: old, newText: new) {
                        demoDiffPayload = DemoDiffPayload(diffs: [diff])
                    }
                }
                if ProcessInfo.processInfo.environment["IOSBA_DEMO_SIM_ACTIONS"] == "1" {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-demo-sim-actions", isDirectory: true)
                    result = folder
                    lastBuild = LastBuildInfo(folder: folder, target: .simulator, export: .development, simulatorUDID: "DEMO-SIMULATOR", bundleID: "com.example.DemoApp", ipaURL: nil, appStoreIPA: nil, projectRoot: folder, appName: "DemoApp")
                    log = "Output: \(folder.path)\nApp was installed in the simulator and launched.\n"
                    status = "Build completed and installed"
                    showingWizard = false
                }
                if ProcessInfo.processInfo.environment["IOSBA_DEMO_TESTS"] == "1" {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    projectHasTests = true
                    testSummary = UnitTestRunSummary(total: 3, passed: 3, failed: 0, failures: [])
                    log = "\n\n=== Unit Tests ===\n$ xcodebuild test -project /Users/Shared/Demo/Demo.xcodeproj -scheme Demo -destination 'platform=iOS Simulator,id=DEMO-SIMULATOR' CODE_SIGNING_ALLOWED=NO\n◇ Test run started.\n◇ Test sanity() started.\n✔ Test sanity() passed after 0.001 seconds.\n✔ Test storeAdd() passed after 0.001 seconds.\n✔ Test storeUndo() passed after 0.001 seconds.\n✔ Test run with 3 tests in 1 suite passed after 0.004 seconds.\n** TEST SUCCEEDED **\nUnit test summary: All 3 tests passed\n"
                    status = "Unit tests: All 3 tests passed"
                    showingWizard = false
                }
                if ProcessInfo.processInfo.environment["IOSBA_DEMO_PUBLISH"] == "1" {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-demo-publish", isDirectory: true)
                    result = folder
                    target = .phone
                    export = .appStore
                    lastBuild = LastBuildInfo(folder: folder, target: .phone, export: .appStore, simulatorUDID: nil, bundleID: "com.example.DemoApp", ipaURL: folder.appendingPathComponent("Export/DemoApp.ipa"), appStoreIPA: folder.appendingPathComponent("Export/DemoApp.ipa"), projectRoot: folder, appName: "DemoApp")
                    log = "Output: \(folder.path)\nIPA: \(folder.appendingPathComponent("Export/DemoApp.ipa").path)\n"
                    status = "Build completed"
                    showingWizard = false
                }
                if CommandLine.arguments.contains("--show-pull-sheet") {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    showingPullSheet = true
                }
                if CommandLine.arguments.contains("--show-push-sheet") {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    let fm = FileManager.default
                    let folder: URL
                    if let demo = ProcessInfo.processInfo.environment["IOSBA_DEMO_PROJECT"], !demo.isEmpty {
                        folder = URL(fileURLWithPath: demo, isDirectory: true)
                    } else {
                        folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("IOSBA-Demo/PulseNotes", isDirectory: true)
                    }
                    try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                    let yml = folder.appendingPathComponent("project.yml")
                    if !fm.fileExists(atPath: yml.path) {
                        let sample = "name: PulseNotes\noptions:\n  bundleIdPrefix: com.example\ntargets:\n  PulseNotes:\n    type: application\n    platform: iOS\n    deploymentTarget: 18.0\n"
                        try? sample.write(to: yml, atomically: true, encoding: .utf8)
                    }
                    let info = GitHubPublisher.projectInfo(in: folder)
                    let suggested = GitHubPublisher.suggestedDescription(in: folder)
                    publishTarget = GitHubPublishTarget(folder: folder, appName: info.appName, initialDescription: suggested.isEmpty ? "Offline notes app with tags and search." : suggested, linkedRepo: nil)
                }
            }
            .onChange(of: experienceMode) { _, newMode in
                let policy = AppExperiencePolicy(newMode)
                if newMode == .easy {
                    if target == .phone { target = .simulator }
                    configuration = target == .simulator ? "Debug" : "Release"
                    export = .development
                    signing = .automatic
                }
                if !policy.showsSigningStep && wizardStep == .signing { wizardStep = .review }
            }
            .onChange(of: target) {
                if wizardStep == .signing && target == .simulator { wizardStep = .review }
                if install { loadDevices() }
            }
            .onChange(of: install) { if install { loadDevices() } }
            .onChange(of: export) { if !allowsInstall { install = false } }
            .onReceive(NotificationCenter.default.publisher(for: .returnToStartScreen)) { _ in
                returnToStartScreen()
            }
            .onReceive(NotificationCenter.default.publisher(for: .openCreatedProject)) { notification in
                if let url = notification.object as? URL {
                    recentlyCreatedProject = url
                    openProjectURL(url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .aiEditApplied)) { _ in
                refreshBackupState()
                refreshLocalGitState()
                if let project { loadSchemes(project) }
            }
            .onChange(of: project) { _, _ in
                refreshBackupState()
                refreshLocalGitState()
                refreshRecentProjects()
                refreshFixAgentChoices(preferProjectPrompt: true)
                refreshFrameworkPreflight()
            }
            .onChange(of: minimum) { _, _ in
                refreshFrameworkPreflight()
            }
            .onReceive(NotificationCenter.default.publisher(for: .appStoreConnectChanged)) { _ in
                ascConfigured = AppStoreConnectTokenStore.isConfigured()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if project != nil { refreshLocalGitState() }
                ascConfigured = AppStoreConnectTokenStore.isConfigured()
            }
            .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
                if project != nil && !busy { refreshLocalGitState() }
            }
            .alert("Start the build?", isPresented: $confirm) {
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
            .sheet(item: $publishTarget) { target in
                GitHubPublishSheet(target: target) { repo in
                    status = "Pushed to GitHub: \(repo.fullName)"
                }
            }
            .sheet(isPresented: $showingPullSheet) {
                GitHubPullSheet { url in
                    showingPullSheet = false
                    // Re-import the pulled checkout from disk so the database
                    // reflects the repository (including its app icon) instead
                    // of materializing an older database snapshot over it.
                    importProject(url)
                }
            }
            .sheet(isPresented: $showFixDiff) {
                CodeDiffSheet(diffs: fixDiffs)
            }
            .sheet(item: $timelinePresentation) { target in
                AgentTimelineSheet(projectFolder: target.folder, onRestored: { checkpoint in
                    appendFixOutput("Restored timeline checkpoint “\(checkpoint.title)” — code, .iosproject and transcript restored.")
                    refreshBackupState()
                }, onFork: { checkpoint in
                    let text = checkpoint.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    appendFixOutput("Forked from checkpoint “\(checkpoint.title)” — the earlier prompt was copied to the clipboard for a new attempt.\nPrompt: \(text)")
                })
            }
            .sheet(item: $demoDiffPayload) { payload in
                CodeDiffSheet(diffs: payload.diffs)
            }
            .sheet(isPresented: $showingSimulatorEventSheet) {
                if let info = lastBuild, let udid = info.simulatorUDID, let bundleID = info.bundleID {
                    let projectFolder = project?.deletingLastPathComponent() ?? info.folder
                    SimulatorEventSheet(
                        udid: udid,
                        bundleID: bundleID,
                        associatedDomains: SimulatorQuickActions.associatedDomains(inProjectFolder: projectFolder),
                        suggestedURL: SimulatorQuickActions.suggestedEventURL(projectFolder: projectFolder, bundleID: bundleID),
                        projectFolder: projectFolder,
                        buildFolder: info.folder
                    ) { message, isError in
                        log += "\nSimulator event: \(message)\n"
                        if isError {
                            failure = true
                            status = message
                        } else {
                            if !busy { failure = false }
                            status = "Simulator event sent: \(message)"
                        }
                    }
                }
            }
            .sheet(isPresented: $showingBuildHistory) {
                BuildHistorySheet(
                    projectName: project.map { $0.deletingLastPathComponent().lastPathComponent } ?? "Project",
                    entries: buildHistory,
                    onRerun: { entry in
                        showingBuildHistory = false
                        applyBuildHistory(entry)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { startBuild() }
                    },
                    onReuse: { entry in
                        showingBuildHistory = false
                        applyBuildHistory(entry)
                    },
                    onClear: {
                        if let project {
                            BuildHistoryStore.clear(folder: project.deletingLastPathComponent())
                            buildHistory = []
                        }
                    },
                    onClose: { showingBuildHistory = false }
                )
            }
            .sheet(isPresented: $showingProjectPicker) {
                ProjectPickerSheet(
                    title: "Open Project from Database",
                    subtitle: "Projects are loaded from settings.sqlite3, not from project files on disk",
                    onOpen: { stored in
                        showingProjectPicker = false
                        openStoredProject(id: stored.id)
                    },
                    onImport: {
                        showingProjectPicker = false
                        importProjectFromDisk()
                    },
                    onClose: {
                        showingProjectPicker = false
                        refreshRecentProjects()
                    },
                    onProjectsChanged: { refreshRecentProjects() }
                )
            }
            .onChange(of: showingProjectPicker) { _, showing in
                if !showing { refreshRecentProjects() }
            }
    }

    private var wizardSteps: [WizardStep] {
        if target == .simulator || !experiencePolicy.showsSigningStep {
            return [.project, .settings, .review]
        }
        return [.project, .settings, .signing, .review]
    }

    private var wizardIndex: Int {
        wizardSteps.firstIndex(of: wizardStep) ?? 0
    }

    private var canContinue: Bool {
        switch wizardStep {
        case .project:
            return project != nil && !materializingProjectFile && !loadingSchemes && schemes.contains(scheme)
        case .settings:
            return !configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !minimum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .signing:
            return true
        case .review:
            return canStart
        }
    }

    private func stepTitle(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Open your project"
        case .settings: return "Choose the build"
        case .signing: return "Sign and export"
        case .review: return "Output, install and build"
        }
    }

    private func stepQuestion(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Pick an .xcodeproj, .xcworkspace or .iosproject, and choose its shared scheme."
        case .settings: return "Choose configuration, minimum iOS version and where the app will run."
        case .signing: return "Automatic signing or manual profiles, team and export method."
        case .review: return "Choose the output folder and whether to install after building, then start the build."
        }
    }

    private func stepIcon(_ step: WizardStep) -> String {
        switch step {
        case .project: return "folder"
        case .settings: return "hammer"
        case .signing: return "signature"
        case .review: return "arrow.down.to.line"
        }
    }

    private var wizardView: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 14) {
                    if project != nil { setupPanel }
                    if project != nil { frameworkPreflightPanel }
                    if project == nil {
                        startHub
                    } else {
                        wizardProgress
                        if let recent = recentlyCreatedProject, recent == project, result == nil, wizardStep != .review {
                            nextStepCard
                        }
                        wizardCard
                    }
                }
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(minHeight: geometry.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Start Here (3-path hub)

    private var startHub: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("START HERE")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(appAccent)
                Text("What would you like to do?")
                    .appFont(.title2, weight: .bold)
                    .foregroundStyle(appAccent)
                Text("Start with an idea and let AI build the app, continue a project, pull one from GitHub, or manage your simulators. Everything stays in this one window.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button { AppWindows.showNewProject() } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20 * appFontScale, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Create a New iOS App with AI")
                                .appFont(.headline, weight: .bold)
                            Text("RECOMMENDED")
                                .font(.system(size: 9 * appFontScale, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.20), in: Capsule())
                        }
                        Text("Describe your app idea and let AI build a complete SwiftUI project.")
                            .appFont(.callout)
                            .opacity(0.92)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("You can also start from a plain SwiftUI starter with no AI prompt.")
                            .appFont(.caption)
                            .opacity(0.78)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 18 * appFontScale, weight: .semibold))
                        .padding(.top, 6)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.large)
            .fixedSize(horizontal: false, vertical: true)
            .help("Open the New Project wizard in Create mode. Enter an app name and prompt; the selected AI provider writes the SwiftUI files and Xcode project.")
            .accessibilityLabel("Create a New iOS App with AI. Describe your app idea and let AI build a complete SwiftUI project.")

            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    startHubSecondaryCard(
                        icon: "folder",
                        title: "Open an Existing Project",
                        detail: "Resume a project from your SQLite library, or open an .xcodeproj / folder from disk.",
                        primaryTitle: "Open Project Library…",
                        primaryHelp: "Show projects saved in settings.sqlite3 and import a folder or Xcode project from disk.",
                        action: {
                            refreshRecentProjects()
                            showingProjectPicker = true
                        },
                        extraActions: {
                            AnyView(
                                HStack(spacing: 6) {
                                    Button("Open File…") { openFilePanelForBuilder() }
                                        .controlSize(.small)
                                        .help("Open an .iosproject, .xcodeproj or .xcworkspace from disk")
                                    Button("Import Folder…") { importProjectFromDisk() }
                                        .controlSize(.small)
                                        .help("Copy an existing project folder or Xcode project into the SQLite library and open it")
                                }
                            )
                        }
                    )
                    startHubSecondaryCard(
                        icon: "arrow.down.to.line.circle",
                        title: "Pull from GitHub",
                        detail: "Clone a public repository, or pull updates for a private repository you can access.",
                        primaryTitle: "Pull from GitHub…",
                        primaryHelp: "Clone or pull a repository with your saved GitHub token (or without a token for public repos).",
                        action: { showingPullSheet = true },
                        extraActions: { AnyView(EmptyView()) }
                    )
                    startHubSecondaryCard(
                        icon: "iphone.gen3",
                        title: "Devices & Simulators",
                        detail: "Boot, shut down or erase Simulators, manage installed apps and follow live console logs.",
                        primaryTitle: "Devices & Simulators…",
                        primaryHelp: "Inspect iOS Simulators and paired devices, uninstall apps to clear stale icon caches, and stream live simulator logs.",
                        action: {
                            AppWindows.showDevicesSimulators(preferredBundleID: devicesManagerPreferredBundleID)
                        },
                        extraActions: { AnyView(EmptyView()) }
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("RECENT PROJECTS")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    if !recentProjects.isEmpty {
                        Text("Click to resume")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if recentProjects.isEmpty {
                    Text("No projects yet. Apps you create, import or pull will appear here for one-click resume.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(recentProjects) { stored in
                        Button { openStoredProject(id: stored.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(appAccent)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(stored.name).appFont(.callout, weight: .semibold)
                                        ProjectFrameworkBadge(frameworkPluginID: stored.frameworkPluginID, compact: true)
                                    }
                                    Text("\(stored.bundleID) · Updated \(stored.updatedLabel)")
                                        .appFont(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text("Resume")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(appAccent)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || materializingProjectFile)
                        .help("Load \(stored.name) from settings.sqlite3 and open it in Build & Install")
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.07)))

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lightbulb")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("New here? Create an app with AI, then in Build & Install leave Destination on Simulator — no Apple Developer account or signing is needed to test on your Mac.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func startHubSecondaryCard<Extra: View>(icon: String, title: String, detail: String, primaryTitle: String, primaryHelp: String, action: @escaping () -> Void, @ViewBuilder extraActions: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                    .frame(width: 28, height: 28)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).appFont(.headline, weight: .semibold)
            }
            Text(detail)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(primaryTitle, action: action)
                .controlSize(.regular)
                .disabled(busy || materializingProjectFile)
                .help(primaryHelp)
            extraActions()
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private var nextStepCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Your project is ready — what's next?", systemImage: "checkmark.seal.fill")
                .appFont(.headline, weight: .semibold)
                .foregroundStyle(.green)
            Text("1. Build and run it. Choose Simulator to test on this Mac without an Apple Developer account, or a real iPhone/iPad. 2. Change the app later with Edit with AI. 3. Share it on GitHub when you are happy.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if let next = wizardSteps.firstIndex(where: { $0 == wizardStep }).map({ $0 + 1 }), next < wizardSteps.count {
                            wizardStep = wizardSteps[next]
                        } else {
                            wizardStep = .review
                        }
                    }
                } label: {
                    Label("1. Build & Run on Simulator / iPhone", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.small)
                .disabled(busy)
                .help("Continue through Build & Install to build and run this new app")
                if let project {
                    Button { AppWindows.showAdaptProject(url: project) } label: {
                        Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                    }
                    .controlSize(.small)
                    .disabled(busy || materializingProjectFile)
                    .help("Refine or extend the new app with a prompt")
                    if experiencePolicy.showsBuilderVerifyWithTerminal {
                        Button { verifyProjectWithTerminal() } label: {
                            Label("Verify with Terminal", systemImage: "checkmark.shield")
                        }
                        .controlSize(.small)
                        .disabled(busy || materializingProjectFile || fixingWithAI || !AgentTerminalSettings.isEnabled)
                        .help(AgentTerminalSettings.isEnabled
                              ? "Check this new project with swiftc -parse and an iOS Simulator xcodebuild verification, with one AI correction turn for errors."
                              : "Agent Terminal is off — enable it in Settings → Terminal to verify this project.")
                    }
                    Button { openPublishSheet(for: project) } label: {
                        Label("Push to GitHub…", systemImage: "arrow.up.to.line.circle")
                    }
                    .controlSize(.small)
                    .disabled(busy || materializingProjectFile)
                    .help("Publish the new app to a new or existing GitHub repository")
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
    }

    private func refreshRecentProjects() {
        recentProjects = Array(ProjectFileStore.projects().sorted { $0.updatedAt > $1.updatedAt }.prefix(3))
    }

    /// Bundle ID of the loaded project (or last Simulator build) so Devices &
    /// Simulators can pre-select it in Installed Apps and App Data.
    private var devicesManagerPreferredBundleID: String? {
        if let build = lastBuild, build.target == .simulator, let bundle = build.bundleID, !bundle.isEmpty {
            return bundle
        }
        guard let project else { return nil }
        let fm = FileManager.default
        let ext = project.pathExtension.lowercased()
        let folder = (ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension)
            ? project.deletingLastPathComponent()
            : project
        let yml = folder.appendingPathComponent("project.yml")
        let hasDraft = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .contains { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }
        guard fm.fileExists(atPath: yml.path) || hasDraft else { return nil }
        return GitHubPublisher.projectInfo(in: folder).bundleID
    }

    /// Unloads the current project from the screen (never deletes it) and shows
    /// the Start Here hub again.
    private func returnToStartScreen() {
        guard !busy, !materializingProjectFile, !fixingWithAI else { return }
        publishTarget = nil
        showingPullSheet = false
        showingProjectPicker = false
        project = nil
        schemes = []
        scheme = ""
        result = nil
        failure = false
        output = nil
        log = ""
        buildErrors = []
        buildFailureExcerpt = ""
        buildFailureSummary = ""
        fixAppliedSummary = nil
        fixError = nil
        fixDiffs = []
        fixOutput = []
        fixTask = nil
        fixingWithAI = false
        projectVersion = nil
        bumpingVersion = false
        versionMessage = nil
        versionError = nil
        recentlyCreatedProject = nil
        wizardStep = .project
        showingWizard = true
        refreshBackupState()
        refreshRecentProjects()
        refreshLocalGitState()
        setIdleStatus()
        status = "Ready — choose how to start."
    }

    private func openFilePanelForBuilder() {
        let panel = NSOpenPanel()
        panel.title = "Open Project"
        panel.message = "Choose an .iosproject, .xcodeproj or .xcworkspace to open in Build & Install"
        panel.prompt = "Open"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        let draftType = UTType(filenameExtension: ProjectDraft.fileExtension) ?? .data
        let projectType = UTType(filenameExtension: "xcodeproj") ?? .data
        let workspaceType = UTType(filenameExtension: "xcworkspace") ?? .data
        panel.allowedContentTypes = [draftType, projectType, workspaceType]
        if panel.runModal() == .OK, let url = panel.url { openProjectURL(url) }
    }

    private var wizardProgress: some View {
        HStack(spacing: 6) {
            ForEach(Array(wizardSteps.enumerated()), id: \.element) { index, step in
                let done = index < wizardIndex
                let current = index == wizardIndex
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(done ? Color.accentColor : (current ? appAccent.opacity(0.22) : Color.primary.opacity(0.08)))
                            .frame(width: 22, height: 22)
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 9 * appFontScale, weight: .bold)).foregroundStyle(.white)
                        } else {
                            Text("\(index + 1)")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(current ? appAccent : Color.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(wizardProgressLabel(step))
                            .appFont(.caption, weight: current ? .semibold : .regular)
                            .foregroundStyle(current ? Color.primary : Color.secondary)
                            .lineLimit(1)
                        Text(wizardProgressHint(step))
                            .font(.system(size: 9.5 * appFontScale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                if index < wizardSteps.count - 1 {
                    Rectangle()
                        .fill(done ? appAccent.opacity(0.6) : Color.primary.opacity(0.12))
                        .frame(height: 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(wizardIndex + 1) of \(wizardSteps.count): \(stepTitle(wizardStep))")
    }

    private func wizardProgressLabel(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Project"
        case .settings: return "Build"
        case .signing: return "Signing"
        case .review: return "Output & Install"
        }
    }

    private func wizardProgressHint(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Open or create"
        case .settings: return "Simulator or device"
        case .signing: return "Only for devices"
        case .review: return "Where & build"
        }
    }

    private func stepHelper(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Pick the app you want to build — create a new one, resume from your library, or open an existing Xcode project."
        case .settings: return "Choose Simulator to test immediately on this Mac without an Apple Developer account, or iPhone/iPad to install on a real device. Simulator builds skip signing."
        case .signing: return "Signing is only needed for real devices. Pick your Apple team or profiles; Simulator builds never ask for this."
        case .review: return "Choose where the build is saved and whether to install or upload it automatically, then press Build. App Store Connect IPAs are only uploaded when you turn on Upload to TestFlight or press the upload button afterwards."
        }
    }

    private var wizardCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("STEP \(wizardIndex + 1) OF \(wizardSteps.count)")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                    Text(stepTitle(wizardStep))
                        .appFont(.title3, weight: .bold)
                        .foregroundStyle(appAccent)
                    Text(stepQuestion(wizardStep))
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "lightbulb")
                            .font(.system(size: 10 * appFontScale, weight: .semibold))
                            .foregroundStyle(appAccent)
                            .padding(.top, 1)
                        Text(stepHelper(wizardStep))
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: stepIcon(wizardStep))
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                    .frame(width: 42, height: 42)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            Divider().opacity(0.6)
            switch wizardStep {
            case .project:
                projectContent
            case .settings:
                buildSettingsContent
            case .signing:
                signingExportContent
            case .review:
                reviewStepContent
            }
            Divider().opacity(0.6)
            HStack(spacing: 10) {
                if wizardIndex > 0 {
                    Button("Back") { goBack() }
                        .disabled(busy)
                }
                Spacer()
                if wizardStep == .review {
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .disabled(busy || runningTests || materializingProjectFile)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    }
                    if install && allowsInstall && device.isEmpty && !loadingDevices {
                        Text("Choose a device to install on, or turn Install after build off.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                    }
                    Button { requestBuild() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "hammer.fill")
                            Text("Build")
                                .fontWeight(.heavy)
                        }
                        .font(.system(size: 15 * appFontScale, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(canStart ? Color.accentColor : Color.secondary)
                    .shadow(color: canStart ? appAccent.opacity(0.55) : Color.clear, radius: 10, x: 0, y: 2)
                    .disabled(!canStart)
                    .keyboardShortcut(.defaultAction)
                    .help(confirmBeforeBuild ? "Show a summary of your choices, then start the build" : "Start the build now")
                } else {
                    Button("Continue") { goNext() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canContinue)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var reviewStepContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if canStart {
                HStack(spacing: 12) {
                    Image(systemName: "hammer.circle.fill")
                        .font(.system(size: 30 * appFontScale))
                        .foregroundStyle(appAccent)
                        .symbolEffect(.pulse, options: .repeating, isActive: canStart)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to build")
                            .appFont(.headline, weight: .bold)
                        Text("Your project and options are set — start the build whenever you are ready.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .controlSize(.large)
                        .disabled(busy || runningTests || materializingProjectFile)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    }
                    Button { requestBuild() } label: {
                        Label("Build Now", systemImage: "hammer.fill")
                            .font(.system(size: 14 * appFontScale, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Color.accentColor)
                    .shadow(color: appAccent.opacity(0.45), radius: 8, y: 2)
                    .help(confirmBeforeBuild ? "Show a summary of your choices, then start the build" : "Start the build now")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appAccent.opacity(0.32), lineWidth: 1.2))
            }
            outputInstallContent
            VStack(alignment: .leading, spacing: 7) {
                Text("YOUR CHOICES")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.tertiary)
                summaryFact("Project", projectSummary)
                if experiencePolicy.isAdvanced {
                    summaryFact("Build", buildSummary)
                    if target != .simulator {
                        summaryFact("Signing", signingSummary)
                    }
                }
                summaryFact("Output", outputSummary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func summaryFact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .appFont(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var buildFailureAssessment: BuildFailureAssessment {
        BuildFailureClassifier.assess(log: log, failureSummary: buildFailureSummary, parsedErrorCount: buildErrors.count)
    }

    private var hasFixableBuildFailure: Bool {
        guard failure else { return false }
        let assessment = buildFailureAssessment
        guard assessment.isFixableWithAI else { return false }
        return !buildErrors.isEmpty || !buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var fixWithAIBadge: String {
        if !buildErrors.isEmpty { return "\(buildErrors.count)" }
        return "Log"
    }

    private var completionNextText: String {
        if lastBuild?.appStoreIPA != nil {
            return "What next? Upload the IPA to TestFlight for App Store Connect, submit it for review there when ready, change the app with AI, share the update on GitHub, or read the full log below."
        }
        if lastBuild?.hasSimulatorApp == true {
            return "What next? Capture a Simulator screenshot (or send it straight to Edit with AI to refine the visual design), open the app data container, reset the app for a clean run, simulate a push or deep link, or run Verify UI to check the rendered screens against the last AI plan — all in the Build Log header."
        }
        return "What next? Change the app with AI, share the update on GitHub, open the output in Finder, or read the full log below."
    }

    private var simulatorQuickActionButtons: some View {
        Group {
            if let info = lastBuild, info.hasSimulatorApp, !busy {
                Button { captureSimulatorScreenshot() } label: { Label("Screenshot", systemImage: "camera") }
                    .controlSize(.small)
                    .disabled(simulatorActionBusy)
                    .help("Capture a clean PNG screenshot of the running Simulator app into this build's output folder and reveal it in Finder (xcrun simctl io <udid> screenshot)")
                    .accessibilityLabel("Capture Simulator Screenshot")
                if experiencePolicy.showsBuilderEditWithScreenshot {
                    Button { sendSimulatorScreenshotToEditWithAI() } label: {
                        Label("Edit with AI from Screenshot…", systemImage: "pencil.and.sparkles")
                    }
                    .controlSize(.small)
                    .disabled(simulatorActionBusy || materializingProjectFile)
                    .help("Capture a fresh Simulator screenshot and open it as the Reference Image in Edit with AI, focused on the AI change request. Reuses the last captured screenshot if the simulator was just shut down.")
                    .accessibilityLabel("Edit with AI from Screenshot")
                }
                if experiencePolicy.showsBuilderAppData {
                    Button { openSimulatorAppData() } label: { Label("App Data", systemImage: "folder.badge.gearshape") }
                        .controlSize(.small)
                        .disabled(simulatorActionBusy || verifyingUI)
                        .help("Reveal this app's sandbox data container in Finder to inspect SwiftData stores, UserDefaults and cached files (xcrun simctl get_app_container)")
                        .accessibilityLabel("Open Simulator App Data Container")
                }
                Button { resetSimulatorApp() } label: { Label("Reset App", systemImage: "arrow.counterclockwise") }
                    .controlSize(.small)
                    .disabled(simulatorActionBusy || verifyingUI)
                    .help("Uninstall and reinstall a clean copy of the built app, then launch it — resets SwiftData/UserDefaults/onboarding and permission prompts (xcrun simctl uninstall/install/launch).")
                    .accessibilityLabel("Reset Simulator App")
                Button { showingSimulatorEventSheet = true } label: { Label("Simulate Event…", systemImage: "bell.badge") }
                    .controlSize(.small)
                    .disabled(simulatorActionBusy || verifyingUI)
                    .help("Send a test push notification or open a deep link / Universal Link in the Simulator for this app.")
                    .accessibilityLabel("Simulate Simulator Event")
                if experiencePolicy.showsBuilderVerifyUI {
                    Button { verifySimulatorUI() } label: { Label(verifyingUI ? "Verifying UI…" : "Verify UI", systemImage: "checkmark.rectangle.stack") }
                        .controlSize(.small)
                        .disabled(simulatorActionBusy || fixingWithAI || materializingProjectFile)
                        .help("Launch the app, take a local screenshot for OCR (never uploaded), check recent crash logs, and ask the AI verifier to check the compact numbered text snapshot against the project's last <plan>.")
                        .accessibilityLabel("Verify Simulator UI")
                    if verifyingUI {
                        Button("Stop") { stopSimulatorUIVerification() }
                            .controlSize(.small)
                            .tint(.red)
                            .help("Cancel AI Simulator UI verification.")
                            .accessibilityLabel("Stop Verify UI")
                    }
                }
            }
        }
    }

    private var logView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("Build Log", systemImage: "terminal").appFont(.headline)
                Text(logSummary)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                simulatorQuickActionButtons
                if let project, experiencePolicy.showsBuilderHistory {
                    Button {
                        openBuildHistory(for: project)
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    .controlSize(.small)
                    .help("Show recent builds for this project from settings.sqlite3, compare with the previous build, reuse settings or rerun.")
                    .accessibilityLabel("Build History")
                }
                if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                    Button { runTestsOnSimulator() } label: {
                        Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                    }
                    .controlSize(.small)
                    .disabled(busy || runningTests || materializingProjectFile)
                    .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    .accessibilityLabel("Run Unit Tests")
                }
                if !busy {
                    if hasFixableBuildFailure, !fixingWithAI, fixAppliedSummary == nil {
                        if !fixAgentChoices.isEmpty {
                            Picker("Model for this fix prompt", selection: fixChoiceBinding) {
                                ForEach(fixAgentChoices.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) { choice in
                                    Text(choice.displayName).tag(choice.id)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 300)
                            .help("Choose which saved provider/model or enabled External Agent Fix with AI uses for this prompt. No automatic routing or fallback.")
                        }
                        Button { fixWithAI() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "wrench.and.screwdriver.fill")
                                Text("Fix with AI")
                                Text(fixWithAIBadge)
                                    .font(.system(size: 10 * appFontScale, weight: .heavy, design: .rounded))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.white.opacity(0.22), in: Capsule())
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.90, green: 0.47, blue: 0.16))
                        .controlSize(.small)
                        .keyboardShortcut("f", modifiers: [.command, .option])
                        .help(buildErrors.isEmpty ? "Send the build failure and log excerpt plus the project's Swift files to the AI agent to diagnose and repair the failure (backed up and revertible)." : "Send the exact compiler errors and the affected Swift files to the AI agent, validate the corrected files and apply them (backed up and revertible).")
                        .accessibilityLabel(buildErrors.isEmpty ? "Fix with AI, build failed — inspect the build log" : "Fix with AI, \(buildErrors.count) compiler error\(buildErrors.count == 1 ? "" : "s")")
                        Toggle("Rebuild after fix", isOn: Binding(get: { autoRebuildAfterFix }, set: { value in
                                autoRebuildAfterFix = value
                                SettingsDatabase.set(value, forKey: "build.autoRebuildAfterFix")
                            }))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help("Automatically start a new build right after the AI fix has been applied.")
                    }
                    if fixingWithAI {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("Fixing with AI…")
                                .appFont(.caption, weight: .semibold)
                                .foregroundStyle(.orange)
                            Button("Stop") { stopFixWithAI() }
                                .controlSize(.small)
                                .tint(.red)
                                .help("Cancel the running AI fix request")
                                .accessibilityLabel("Stop Fix with AI")
                        }
                        .help("The AI agent is repairing the compiler errors and streaming its progress in the console below.")
                        HStack(spacing: 6) {
                            Image(systemName: "arrowshape.turn.up.right.fill").foregroundStyle(.orange).font(.system(size: 11))
                            TextField("Steer Fix with AI while it works…", text: $fixSteeringDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12 * appFontScale))
                                .onSubmit { enqueueFixSteering() }
                            Button("Queue") { enqueueFixSteering() }
                                .controlSize(.small)
                                .disabled(fixSteeringDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if fixSteeringQueue.pendingCount > 0 {
                                Text("\(fixSteeringQueue.pendingCount) queued").appFont(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .help("Follow-up steering is injected at the next agent tool/model step in workspace-tool runs.")
                    }
                    Button("Change setup") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            wizardStep = .review
                            showingWizard = true
                        }
                    }
                    .controlSize(.small)
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(fixingWithAI)
                    .help("Go back to the last setup step to change choices and build again")
                }
                Button { saveLog() } label: { Label("Save Build Log…", systemImage: "square.and.arrow.down") }
                    .controlSize(.small)
                    .disabled(!canSaveLog)
                    .help("Save the current build log as a redacted .log file (includes project, scheme, status and failure details).")
            }
            if let outputFolder = result, !failure, !busy {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Build complete — your app is ready")
                                .appFont(.headline, weight: .semibold)
                            Text(status)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                    }
                    Text(completionNextText)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if let project {
                            if lastBuild?.appStoreIPA != nil {
                                Button { AppWindows.showAdaptProject(url: project) } label: {
                                    Label("Test Changes with Edit with AI…", systemImage: "pencil.and.sparkles")
                                }
                                .buttonStyle(.bordered)
                                .tint(appAccent)
                                .controlSize(.small)
                                .disabled(materializingProjectFile)
                                .help("Open this app in Edit with AI to change features or the icon, then build again")
                            } else {
                                Button { AppWindows.showAdaptProject(url: project) } label: {
                                    Label("Test Changes with Edit with AI…", systemImage: "pencil.and.sparkles")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.accentColor)
                                .controlSize(.small)
                                .disabled(materializingProjectFile)
                                .help("Open this app in Edit with AI to change features or the icon, then build again")
                            }
                            if lastBuild?.hasSimulatorApp == true {
                                Button { sendSimulatorScreenshotToEditWithAI() } label: {
                                    Label("Edit with AI from Screenshot…", systemImage: "pencil.and.sparkles")
                                }
                                .controlSize(.small)
                                .disabled(materializingProjectFile || simulatorActionBusy)
                                .help("Capture a fresh Simulator screenshot and open it as the Reference Image in Edit with AI, focused on the AI change request. Reuses the last captured screenshot if the simulator was just shut down.")
                            }
                            if projectHasTests {
                                Button { runTestsOnSimulator() } label: {
                                    Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                                }
                                .controlSize(.small)
                                .disabled(materializingProjectFile || runningTests || busy)
                                .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator and stream the output to the Build Log.")
                            }
                            Button { openPublishSheet(for: project) } label: {
                                pushButtonLabel(badgeFontSize: 9)
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(materializingProjectFile)
                            .help(pushButtonHelp)
                        }
                        Button { NSWorkspace.shared.open(outputFolder) } label: {
                            Label("Reveal App / IPA in Finder", systemImage: "folder")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Open the timestamped output folder containing the app, archive or IPA in Finder")
                        Button { withAnimation(.easeInOut(duration: 0.16)) { showingWizard = false } } label: {
                            Label("View Build Log", systemImage: "terminal")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Keep the build log open for this build")
                    }
                    if runDerivedDataBytes > 0 {
                        Divider().opacity(0.4)
                        HStack(spacing: 8) {
                            Image(systemName: "internaldrive")
                                .foregroundStyle(.secondary)
                            Text("Run DerivedData: \(AgentVerificationCache.format(bytes: runDerivedDataBytes))")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Button("Clear Run DerivedData") {
                                let derived = outputFolder.appendingPathComponent("DerivedData", isDirectory: true)
                                let freed = AgentVerificationCache.clearEntry(at: derived)
                                runDerivedDataBytes = AgentVerificationCache.directorySizeBytes(at: derived)
                                if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                                log += "Cleared run DerivedData (\(AgentVerificationCache.format(bytes: freed)) freed).\n"
                                status = "Cleared run DerivedData (\(AgentVerificationCache.format(bytes: freed)) freed)"
                            }
                            .controlSize(.small)
                            .help("Delete this run's DerivedData folder (the installed app and archive/IPA stay in the run folder)")
                        }
                    }
                    if let info = lastBuild, info.appStoreIPA != nil {
                        Divider().opacity(0.4)
                        HStack(spacing: 8) {
                            if uploadingToTestFlight {
                                ProgressView().controlSize(.small)
                                Text("Uploading to App Store Connect for TestFlight…")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(appAccent)
                            } else if let message = testFlightUploadMessage {
                                Label(message, systemImage: "checkmark.seal.fill")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(.green)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if let error = testFlightUploadError {
                                Label("TestFlight upload failed: \(error)", systemImage: "exclamationmark.triangle.fill")
                                    .appFont(.caption)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            if !uploadingToTestFlight, testFlightUploadMessage == nil {
                                if ascConfigured {
                                    Button { uploadLastBuildToTestFlight() } label: {
                                        Label("Upload to TestFlight…", systemImage: "arrow.up.circle.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.accentColor)
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Upload this exported IPA to App Store Connect with your saved API key, then check TestFlight after Apple processes it")
                                } else {
                                    Button { AppWindows.showSettings(tab: .publish) } label: {
                                        Label("Set Up App Store Connect Key…", systemImage: "key.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.accentColor)
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Save your App Store Connect API key once in Settings › Publish, then upload this IPA to TestFlight")
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
            }
            if projectHasTests && !runningTests,
               let summary = testSummary {
                let passed = summary.total > 0 && summary.allPassed
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                            .foregroundStyle(passed ? Color.green : Color.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.summaryText)
                                .appFont(.headline, weight: .semibold)
                                .foregroundStyle(passed ? Color.green : Color.red)
                            if summary.total == 0 {
                                Text("No Swift Testing / XCTest results were parsed from the xcodebuild transcript. Open the Build Log for compiler or destination errors.")
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if !passed, !summary.failures.isEmpty {
                                Text(summary.failures.prefix(4).map { $0.name }.joined(separator: ", "))
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 8)
                        if !passed, project != nil {
                            Button { fixFailingTestsWithAI() } label: {
                                Label("Fix Failing Tests with AI…", systemImage: "wrench.and.screwdriver.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                            .help("Open Edit with AI prefilled with the failing test diagnostics and the project's source and test files so the agent can fix the tests or app code while preserving behaviour.")
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((passed ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder((passed ? Color.green : Color.red).opacity(0.25)))
            }
            if let report = uiVerificationReport {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: report.passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                            .foregroundStyle(report.passed ? Color.green : Color.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.passed ? "AI Simulator UI verification passed" : "AI Simulator UI verification found issues")
                                .appFont(.headline, weight: .semibold)
                                .foregroundStyle(report.passed ? Color.green : Color.red)
                            Text(report.summary)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 8)
                        Button("Copy Report") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SecretRedactor.redactAppText(report.logText), forType: .string)
                        }
                        .controlSize(.small)
                        .help("Copy the UI verification summary, issues and numbered snapshot.")
                        Button("Dismiss") { uiVerificationReport = nil }
                            .controlSize(.small)
                    }
                    if !report.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(report.issues.prefix(8).enumerated()), id: \.offset) { _, issue in
                                Text("• \(issue)")
                                    .appFont(.caption)
                                    .foregroundStyle(.primary.opacity(0.86))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if let comparison = uiBaselineComparison {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                "Visual comparison with baseline: \(String(format: "%.1f%%", comparison.differenceRatio * 100)) changed (threshold \(String(format: "%.0f%%", comparison.threshold * 100)))",
                                systemImage: comparison.isRegression ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                            )
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(comparison.isRegression ? Color.orange : Color.green)
                            Text("Baseline saved \(comparison.savedAt.formatted(date: .abbreviated, time: .shortened)). \(comparison.isRegression ? "Review the screenshot for an unintended visual regression." : "The rendered screen is within the expected visual change range.")")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 6) {
                                Button("Update Baseline") { saveUIBaseline() }
                                    .controlSize(.small)
                                    .disabled(currentUISnapshotSignature == nil)
                                Button("Clear Baseline") { clearUIBaseline() }
                                    .controlSize(.small)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } else if currentUISnapshotSignature != nil {
                        HStack(spacing: 6) {
                            Text("No UI baseline saved for this project yet.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                            Button("Save as Baseline") { saveUIBaseline() }
                                .controlSize(.small)
                                .help("Store this screenshot's 64x64 layout signature so future Verify UI runs can flag visual regressions")
                        }
                    }
                    DisclosureGroup("Compact UI snapshot sent to the AI (\(report.snapshotText.components(separatedBy: .newlines).count) lines)") {
                        Text(report.snapshotText)
                            .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .appFont(.caption)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((report.passed ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder((report.passed ? Color.green : Color.red).opacity(0.25)))
            }
            if let error = uiVerificationError {
                Label("AI Simulator UI verification failed: \(error)", systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let summary = fixAppliedSummary, !busy {
                HStack(spacing: 10) {
                    Label("AI fix applied — \(summary)", systemImage: "checkmark.seal.fill")
                        .appFont(.callout, weight: .semibold)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !fixDiffs.isEmpty {
                        Button("View Diff") { showFixDiff = true }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Show the line-by-line code diff made by Fix with AI")
                    }
                    Button("Rebuild Now") { startBuild() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(!canStart)
                        .help("Build the project again with the AI-corrected files")
                    Button { verifyFixWithTerminal() } label: {
                        Label("Verify with Terminal", systemImage: "checkmark.shield")
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(busy || fixingWithAI || !AgentTerminalSettings.isEnabled || fixChangedSwiftPaths.isEmpty)
                    .help(AgentTerminalSettings.isEnabled
                          ? "Run swiftc -parse on the changed Swift files, then an approved xcodebuild iOS Simulator build check through the Agent Terminal. Syntax or compiler errors are sent back to the AI for one correction turn."
                          : "Agent Terminal is off — enable it in Settings → Terminal to verify changed Swift files with swiftc -parse.")
                    Button("Revert AI Fix") { revertAIFix() }
                        .controlSize(.small)
                        .help("Restore the Swift files from the backup taken before the AI fix and remove any files it created")
                }
                .padding(10)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            }
            if let fixError {
                Label(fixError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.callout, weight: .medium)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            let fixConsoleProminent = fixingWithAI || verifyingUI || !fixOutput.isEmpty
            if fixConsoleProminent {
                AgentLiveConsoleView(
                    lines: fixOutput,
                    busy: fixingWithAI || verifyingUI,
                    activity: fixActivity,
                    startedAt: fixStartedAt,
                    busyTitle: "Live agent output",
                    idleTitle: "AI fix output",
                    expanded: true,
                    context: fixContext
                )
            }
            if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: fixingWithAI)
            }
            if log.isEmpty {
                ContentUnavailableView("No build output yet", systemImage: "text.alignleft", description: Text("Commands, progress and errors appear here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if fixConsoleProminent {
                    HStack(spacing: 6) {
                        Label("Build log — compact while Fix with AI is shown", systemImage: "terminal")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    LogView(text: SecretRedactor.redactAppText(log), fontScale: logFontScale, followTail: busy)
                        .frame(maxWidth: .infinity)
                        .frame(height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .opacity(0.82)
                } else {
                    LogView(text: SecretRedactor.redactAppText(log), fontScale: logFontScale, followTail: busy)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            refreshFixAgentChoices(preferProjectPrompt: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiProfilesChanged)) { _ in
            refreshFixAgentChoices()
        }
        .onReceive(NotificationCenter.default.publisher(for: ExternalAgentStore.changedNotification)) { _ in
            refreshFixAgentChoices()
        }
    }

    private var logSummary: String {
        var parts = [projectSummary, buildSummary]
        if target != .simulator { parts.append(signingSummary) }
        if install && allowsInstall { parts.append("Install: \(selectedDeviceLabel)") }
        return parts.joined(separator: " · ")
    }

    private var fixAgentChoices: [PromptAgentChoice] {
        PromptAgentCatalog.choices(from: fixProfiles, externalAgents: fixExternalAgents)
    }

    private var fixChoiceSelection: String {
        if let id = fixExternalAgentID { return "agent:" + id }
        if let id = fixProfileID { return "profile:" + id.uuidString }
        return ""
    }

    private var fixChoiceBinding: Binding<String> {
        Binding(get: { fixChoiceSelection }, set: { tag in
            if tag.hasPrefix("agent:") {
                fixExternalAgentID = String(tag.dropFirst("agent:".count))
            } else if tag.hasPrefix("profile:") {
                fixExternalAgentID = nil
                if let id = UUID(uuidString: String(tag.dropFirst("profile:".count))) {
                    fixProfileID = id
                    if let profile = fixProfiles.first(where: { $0.id == id }), profile.isFreeTierWithoutToken {
                        warnFreeTierHasNoToken(profile)
                    }
                }
            }
        })
    }

    private func selectedFixExternalAgent() -> ExternalAgent? {
        guard let id = fixExternalAgentID else { return nil }
        return fixExternalAgents.first(where: { $0.id == id && $0.enabled })
    }

    private func refreshFixAgentChoices(preferProjectPrompt: Bool = false) {
        let stored = AISettingsStore.load()
        let loadedProfiles = AIProfileStore.loadOrSeed(from: stored)
        fixProfiles = loadedProfiles
        fixExternalAgents = ExternalAgentStore.enabledAgents()
        if preferProjectPrompt,
           let preference = projectPromptModelPreference(),
           let choice = PromptAgentCatalog.defaultChoice(for: preference, profiles: loadedProfiles, externalAgents: fixExternalAgents) {
            switch choice {
            case .external(let agent):
                fixExternalAgentID = agent.id
                fixProfileID = nil
            case .profile(let profile):
                fixExternalAgentID = nil
                fixProfileID = profile.id
            }
            return
        }
        if let id = fixExternalAgentID, !fixExternalAgents.contains(where: { $0.id == id }) {
            fixExternalAgentID = nil
        }
        if fixExternalAgentID == nil {
            if let id = fixProfileID, !loadedProfiles.contains(where: { $0.id == id }) {
                fixProfileID = loadedProfiles.first?.id
            }
            if fixProfileID == nil {
                let activeKey = AIProfile(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.trimmedBaseURL, model: stored.trimmedModel).key
                fixProfileID = (loadedProfiles.first(where: { $0.key == activeKey }) ?? loadedProfiles.first)?.id
            }
        }
    }

    /// The provider/model recorded for this project's most recent prompt.
    /// Reads the project's `.iosproject` draft first (creation and Edit with AI
    /// update it), then falls back to the newest Agent Memory entry for the app
    /// so Fix with AI reuses the exact model that wrote the prompt code.
    private func projectPromptModelPreference() -> PromptModelPreference? {
        guard let project else { return nil }
        let ext = project.pathExtension.lowercased()
        let folder: URL
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            folder = project.deletingLastPathComponent()
        } else {
            folder = project
        }
        let projectName = project.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        var draftCandidates: [(URL, Date)] = []
        for dir in [folder, folder.deletingLastPathComponent()] {
            let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
            for entry in entries where entry.pathExtension.lowercased() == ProjectDraft.fileExtension {
                let date = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                draftCandidates.append((entry, date))
            }
        }
        var drafts: [(ProjectDraft, Date)] = []
        for (url, date) in draftCandidates {
            if let draft = try? ProjectDraft.decode(contentsOf: url) {
                let matchesName = draft.name.caseInsensitiveCompare(projectName) == .orderedSame
                let destinationFolder = URL(fileURLWithPath: draft.destinationPath, isDirectory: true)
                    .appendingPathComponent(draft.name, isDirectory: true).standardizedFileURL
                let matchesFolder = destinationFolder.path == folder.standardizedFileURL.path
                if matchesName || matchesFolder {
                    drafts.append((draft, date))
                }
            }
        }
        if let (draft, _) = drafts.sorted(by: { $0.1 > $1.1 }).first {
            if let agent = draft.externalAgent {
                return PromptModelPreference(externalAgentID: agent.id, provider: "External Agent · \(agent.name)", baseURL: "", model: agent.modelOverride ?? "")
            }
            if let provider = draft.aiProvider, !provider.isEmpty {
                return PromptModelPreference(provider: provider, baseURL: draft.aiBaseURL ?? "", model: draft.aiModel ?? "")
            }
            if let adaptation = draft.adaptations?.last, let provider = adaptation.provider, !provider.isEmpty {
                return PromptModelPreference(provider: provider, baseURL: "", model: adaptation.model ?? "")
            }
        }
        if let entry = AgentMemoryStore().load().first(where: { $0.appName.caseInsensitiveCompare(projectName) == .orderedSame }) {
            return PromptModelPreference(provider: entry.provider, baseURL: "", model: entry.model)
        }
        return nil
    }

    private func appendFixOutput(_ raw: String) {
        let start = fixStartedAt ?? Date()
        let elapsed = String(format: "%5.1fs", max(0, Date().timeIntervalSince(start)))
        for part in raw.components(separatedBy: .newlines) {
            let line = SecretRedactor.redactAppText(part.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !line.isEmpty else { continue }
            fixOutput.append("\(elapsed)  \(line)")
        }
        if fixOutput.count > 600 { fixOutput.removeFirst(fixOutput.count - 600) }
    }

    private func fixWithAI() {
        let failureExcerpt = buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let project, !buildErrors.isEmpty || !failureExcerpt.isEmpty, !busy, !fixingWithAI else { return }
        let assessment = buildFailureAssessment
        guard assessment.isFixableWithAI else {
            let alert = NSAlert()
            alert.messageText = "No Swift fix needed"
            alert.informativeText = assessment.userMessage
            alert.addButton(withTitle: "OK")
            alert.runModal()
            status = assessment.userMessage
            appendFixOutput(assessment.userMessage)
            return
        }
        let stored = AISettingsStore.load()
        let loadedProfiles = AIProfileStore.loadOrSeed(from: stored)
        fixProfiles = loadedProfiles
        fixExternalAgents = ExternalAgentStore.enabledAgents()
        let activeKey = AIProfile(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.trimmedBaseURL, model: stored.trimmedModel).key
        let chosenExternal = selectedFixExternalAgent()
        let chosen = chosenExternal == nil ? (loadedProfiles.first(where: { $0.id == fixProfileID }) ?? loadedProfiles.first(where: { $0.key == activeKey }) ?? loadedProfiles.first) : nil
        if chosenExternal == nil, let chosen, fixProfileID == nil { fixProfileID = chosen.id }
        let settings: AISettings
        let key: String
        if let chosen {
            settings = chosen.settings
            key = chosen.token
        } else {
            settings = stored
            key = AITokenStore.token(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.baseURL)
        }
        if let external = chosenExternal {
            if let issue = external.validationError {
                let alert = NSAlert()
                alert.messageText = "External agent not configured"
                alert.informativeText = issue + "\n\nOpen Settings → External Agents to configure it, or pick another provider in the Fix with AI picker."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }
        } else if let issue = settings.validationError(token: key) {
            let alert = NSAlert()
            alert.messageText = "AI provider not configured"
            alert.informativeText = "\(issue)\n\nOpen AI Settings… to choose a coding provider, model and save your API key, or enable an External Agent in Settings → External Agents, then return and press Fix with AI."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        let providerLabel = chosenExternal.map { "External Agent · \($0.trimmedName)" } ?? settings.provider.rawValue
        let modelLabel = chosenExternal.map { $0.trimmedModelOverride.isEmpty ? "default" : $0.trimmedModelOverride } ?? settings.trimmedModel
        let matchesLastPrompt = projectPromptModelPreference().map { preference -> Bool in
            if let external = chosenExternal {
                return preference.externalAgentID == external.id || preference.provider == "External Agent · \(external.trimmedName)"
            }
            return preference.provider == settings.provider.rawValue && preference.model.caseInsensitiveCompare(settings.trimmedModel) == .orderedSame
        } ?? false
        fixContext = "\(providerLabel) · \(modelLabel) · \(project.lastPathComponent)"
        let errors = buildErrors
        let isCompilerFailure = !errors.isEmpty
        fixingWithAI = true
        fixError = nil
        fixAppliedSummary = nil
        fixChangedSwiftPaths = []
        fixDiffs = []
        fixOutput = []
        terminalTranscript.reset()
        fixStartedAt = Date()
        fixActivity = "Reading the project sources and build failure…"
        status = isCompilerFailure ? "Fixing \(errors.count) compiler error\(errors.count == 1 ? "" : "s") with AI…" : "Fixing the build failure with AI…"
        appendFixOutput(isCompilerFailure ? "Fix with AI — \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s") detected in \(project.lastPathComponent)." : "Fix with AI — xcodebuild failed without parsed Swift compiler diagnostics for \(project.lastPathComponent); sending the build log excerpt for diagnosis.")
        for error in errors {
            appendFixOutput("  • \(error.locationLabel): \(error.message)")
        }
        if !isCompilerFailure {
            appendFixOutput("Build failure excerpt:\n\(failureExcerpt)")
        }
        appendFixOutput("Provider: \(providerLabel) · model: \(modelLabel)" + (matchesLastPrompt ? " — same model as the last prompt for this project." : ""))
        let fixSessionID = BackgroundSessionCenter.shared.begin(kind: .aiFix, title: "Fix with AI · \(project.deletingPathExtension().lastPathComponent)", projectName: project.deletingPathExtension().lastPathComponent, projectFolder: project.deletingLastPathComponent().standardizedFileURL.path)
        fixTask = Task {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter.load(from: project, log: { line in Task { @MainActor in appendFixOutput(line) } })
                }.value
                let adaptContext = ProjectAdaptContext(
                    appName: loaded.name,
                    bundleID: loaded.bundleID,
                    minimum: loaded.minimum,
                    devices: loaded.devices.rawValue,
                    files: loaded.swiftFiles,
                    projectFolder: loaded.folder
                )
                terminalTranscript.bind(to: loaded.folder)
                let request = NewProjectRequest(
                    name: loaded.name,
                    organization: loaded.organization,
                    minimum: loaded.minimum,
                    version: loaded.version,
                    devices: loaded.devices,
                    destination: loaded.folder.deletingLastPathComponent()
                )
                let repaired = try await CodingAgent.repairBuildErrors(
                    request: request,
                    adaptContext: adaptContext,
                    errors: errors,
                    buildFailureExcerpt: isCompilerFailure ? "" : failureExcerpt,
                    settings: settings,
                    token: key,
                    skills: nil,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    tierSwitchPrompt: { prompt in
                        await requestTierSwitch(prompt)
                    },
                    externalAgent: chosenExternal,
                    workspaceRoot: loaded.folder,
                    toolApproval: { request in
                        AgentToolApprovalPrompt.request(request)
                    },
                    terminalTranscript: terminalTranscript,
                    steering: fixSteeringQueue,
                    onOutput: { line in
                        appendFixOutput(line)
                    }
                )
                try Task.checkCancellation()
                fixActivity = "Validating and applying \(repaired.count) corrected Swift file\(repaired.count == 1 ? "" : "s")…"
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter(project: loaded, log: { line in Task { @MainActor in appendFixOutput(line) } })
                        .apply(files: repaired, appIconPNG: nil, versionBump: .minor, commitMessage: "Fix with AI", checkpointPrompt: isCompilerFailure ? "Fix with AI — \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s") in \(loaded.name)" : "Fix with AI — build failure in \(loaded.name)", checkpointResponse: repaired.map(\.path).joined(separator: "\n"), checkpointProfile: "\(providerLabel) · \(modelLabel)")
                }.value
                AgentMemoryStore().add(
                    appName: loaded.name,
                    prompt: "Fix build failure: " + (errors.isEmpty ? String(failureExcerpt.prefix(400)) : errors.prefix(6).map { "\($0.locationLabel): \($0.message)" }.joined(separator: " | ")),
                    files: repaired,
                    provider: providerLabel,
                    model: modelLabel
                )
                if let synced = try? ProjectFileStore.syncProject(folder: loaded.folder) {
                    appendFixOutput("Project database updated: \(synced.project.fileCount) files in settings.sqlite3 (\(synced.inserted) new, \(synced.updated) updated, \(synced.deleted) deleted).")
                }
                fixingWithAI = false
                fixTask = nil
                fixActivity = nil
                fixStartedAt = nil
                fixChangedSwiftPaths = result.changedFiles.filter { $0.lowercased().hasSuffix(".swift") }
                appendFixOutput("AI fix applied: \(result.summary). Existing features and architecture were kept.")
                if let backup = result.backupFolder { appendFixOutput("Revert backup: \(backup.path)") }
                fixAppliedSummary = result.summary
                fixDiffs = result.diffs
                refreshLocalGitState()
                status = "AI fix applied — \(result.summary)" + (result.version != result.previousVersion ? " · version \(result.version)" : "") + ". Ready to rebuild."
                BackgroundSessionCenter.shared.finish(id: fixSessionID, status: .completed, summary: "AI fix applied — \(result.summary)", outputTail: fixOutput.joined(separator: "\n"))
                AgentLessonStore.captureFix(projectFolder: loaded.folder, projectName: loaded.name, errors: errors, changedFiles: result.changedFiles, profileName: "\(providerLabel) · \(modelLabel)", summary: result.summary, failureExcerpt: isCompilerFailure ? "" : failureExcerpt)
                if chosenExternal == nil {
                    let distillSettings = settings
                    let distillToken = key
                    let distillFolder = loaded.folder
                    let distillName = loaded.name
                    let distillPrompt = isCompilerFailure ? "Fix with AI — \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s") in \(loaded.name)" : "Fix with AI — build failure in \(loaded.name)"
                    let distillFiles = repaired
                    let distillOutcome = "AI fix applied: \(result.summary); version \(result.version); files: \(result.changedFiles.prefix(20).joined(separator: ", "))"
                    let distillProfile = "\(providerLabel) · \(modelLabel)"
                    Task {
                        _ = await AgentLessonDistiller.distill(
                            projectFolder: distillFolder,
                            projectName: distillName,
                            prompt: distillPrompt,
                            changedFiles: distillFiles.map(\.path),
                            fileSamples: distillFiles,
                            outcome: distillOutcome,
                            settings: distillSettings,
                            token: distillToken,
                            profileName: distillProfile
                        )
                    }
                }
                refreshBackupState()
                if autoRebuildAfterFix {
                    appendFixOutput("Rebuild after fix is on — starting a new build…")
                    startBuild()
                }
            } catch {
                fixingWithAI = false
                fixTask = nil
                fixActivity = nil
                fixStartedAt = nil
                if error is CancellationError || Task.isCancelled || AgentClient.isCancellationError(error) {
                    fixError = "Stopped by user."
                    status = "AI fix stopped by user."
                    appendFixOutput("Stopped by user — no further models tried; corrected files were not applied.")
                    BackgroundSessionCenter.shared.finish(id: fixSessionID, status: .cancelled, summary: "Stopped by user.", outputTail: fixOutput.joined(separator: "\n"))
                    return
                }
                fixError = error.localizedDescription
                status = "AI fix failed — \(error.localizedDescription)"
                appendFixOutput("Fix failed: \(error.localizedDescription)")
                BackgroundSessionCenter.shared.finish(id: fixSessionID, status: .failed, summary: error.localizedDescription, outputTail: fixOutput.joined(separator: "\n"))
            }
        }
    }

    private func enqueueFixSteering() {
        let message = fixSteeringDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        fixSteeringQueue.enqueue(message)
        fixSteeringDraft = ""
        appendFixOutput("Steering update queued (\(fixSteeringQueue.pendingCount) pending) — injected at the next agent step when workspace tools are active.")
    }

    private func stopFixWithAI() {
        guard fixingWithAI || fixTask != nil else { return }
        status = "Stopping Fix with AI — cancelling the in-flight request…"
        fixActivity = "Stopping — waiting for the in-flight request to cancel…"
        appendFixOutput("Stop requested — cancelling the in-flight AI fix request and stopping the request…")
        fixTask?.cancel()
        fixTask = nil
        fixingWithAI = false
        fixStartedAt = nil
        fixError = "Stopped by user."
        status = "AI fix stopped by user."
    }

    private enum TerminalVerifyMode {
        case fixResult
        case project
    }

    /// Verifies the Swift files changed by Fix with AI through the Agent
    /// Terminal: swiftc -parse first, then an approved quiet xcodebuild build
    /// for the selected scheme on iOS Simulator. Diagnostics are sent back to
    /// the coding agent for one correction turn and verified again.
    private func verifyFixWithTerminal() {
        runTerminalVerification(mode: .fixResult)
    }

    /// Verifies every Swift file in the loaded project from the header or the
    /// project-ready card, so Create/Open projects can be checked before a
    /// build or a failed Fix with AI.
    private func verifyProjectWithTerminal() {
        runTerminalVerification(mode: .project)
    }

    private func runTerminalVerification(mode: TerminalVerifyMode) {
        guard let project, !busy, !fixingWithAI, AgentTerminalSettings.isEnabled else { return }
        let folder = project.deletingLastPathComponent().standardizedFileURL
        let initialTargets = mode == .fixResult ? fixChangedSwiftPaths : []
        if mode == .fixResult && initialTargets.isEmpty {
            fixError = "There are no changed Swift files to verify yet. Run Fix with AI first."
            return
        }
        let verificationScheme = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = AISettingsStore.load()
        let loadedProfiles = AIProfileStore.loadOrSeed(from: stored)
        fixProfiles = loadedProfiles
        let enabledExternalAgents = ExternalAgentStore.enabledAgents()
        fixExternalAgents = enabledExternalAgents
        let activeKey = AIProfile(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.trimmedBaseURL, model: stored.trimmedModel).key
        let chosenExternal = fixExternalAgentID.flatMap { id in enabledExternalAgents.first(where: { $0.id == id && $0.enabled }) }
        let chosen = chosenExternal == nil ? (loadedProfiles.first(where: { $0.id == fixProfileID }) ?? loadedProfiles.first(where: { $0.key == activeKey }) ?? loadedProfiles.first) : nil
        let settings: AISettings
        let key: String
        if let chosen {
            settings = chosen.settings
            key = chosen.token
        } else {
            settings = stored
            key = AITokenStore.token(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.baseURL)
        }
        let providerLabel = chosenExternal.map { "External Agent · \($0.trimmedName)" } ?? settings.provider.rawValue
        let modelLabel = chosenExternal.map { $0.trimmedModelOverride.isEmpty ? "default" : $0.trimmedModelOverride } ?? settings.trimmedModel
        fixingWithAI = true
        fixError = nil
        fixActivity = mode == .fixResult ? "Verifying changed Swift files with Terminal…" : "Verifying project Swift files with Terminal…"
        fixStartedAt = Date()
        terminalTranscript.bind(to: folder)
        if mode == .fixResult {
            appendFixOutput("Verify with Terminal — swiftc -parse syntax check, then full iOS Simulator build check on \(initialTargets.count) changed Swift file\(initialTargets.count == 1 ? "" : "s") in \(folder.path).")
        } else {
            appendFixOutput("Verify with Terminal — swiftc -parse syntax check, then full iOS Simulator build check for the loaded project in \(folder.path).")
        }
        var prepareTargets: (@MainActor () async throws -> [String])? = nil
        if mode == .project {
            prepareTargets = {
                let loaded = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter.load(from: project)
                }.value
                return loaded.swiftFiles.map(\.path)
            }
        }
        let config = AgentVerificationWorkflow.Configuration(
            folder: folder,
            originURL: project,
            scheme: verificationScheme.isEmpty ? nil : verificationScheme,
            initialTargets: initialTargets,
            prepareTargets: prepareTargets,
            emptyTargetsMessage: "No Swift files were found in \(folder.path) to verify.",
            transcript: terminalTranscript,
            onOutput: { appendFixOutput($0) },
            onActivity: { fixActivity = $0 },
            repairTargetLabel: "\(providerLabel) · \(modelLabel)",
            repairUnavailableMessage: { failure in
                let configIssue = chosenExternal?.validationError ?? (chosenExternal == nil ? settings.validationError(token: key) : nil)
                guard let issue = configIssue else { return nil }
                return "Verification found \(failure.stage == .build ? "compiler" : "syntax") errors, but the AI provider cannot repair them: \(issue)"
            },
            repairFiles: { current, adaptContext, failure in
                let request = NewProjectRequest(
                    name: current.name,
                    organization: current.organization,
                    minimum: current.minimum,
                    version: current.version,
                    devices: current.devices,
                    destination: current.folder.deletingLastPathComponent(),
                    includeTests: current.hasTestTarget
                )
                if failure.stage == .build {
                    let excerpt = failure.diagnostics.isEmpty ? BuildCompilerError.failureExcerpt(failure.output) : ""
                    return try await CodingAgent.repairBuildErrors(
                        request: request,
                        adaptContext: adaptContext,
                        errors: failure.diagnostics,
                        buildFailureExcerpt: excerpt,
                        settings: settings,
                        token: key,
                        skills: nil,
                        memoryNotes: AgentMemoryStore.notes,
                        projectMemory: AgentMemoryStore().load(),
                        tierSwitchPrompt: { prompt in
                            await requestTierSwitch(prompt)
                        },
                        externalAgent: chosenExternal,
                        workspaceRoot: current.folder,
                        toolApproval: { request in AgentToolApprovalPrompt.request(request) },
                        terminalTranscript: terminalTranscript,
                        steering: fixSteeringQueue,
                        onOutput: { line in appendFixOutput(line) }
                    )
                }
                return try await CodingAgent.repairVerificationErrors(
                    request: request,
                    adaptContext: adaptContext,
                    verificationOutput: failure.failureText,
                    settings: settings,
                    token: key,
                    skills: nil,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    tierSwitchPrompt: { prompt in
                        await requestTierSwitch(prompt)
                    },
                    externalAgent: chosenExternal,
                    workspaceRoot: current.folder,
                    toolApproval: { request in AgentToolApprovalPrompt.request(request) },
                    terminalTranscript: terminalTranscript,
                    onOutput: { line in appendFixOutput(line) }
                )
            },
            onRepairApplied: { current, applied, _ in
                fixDiffs = applied.diffs
                fixAppliedSummary = applied.summary
                fixChangedSwiftPaths = applied.changedFiles.filter { $0.lowercased().hasSuffix(".swift") }
                refreshBackupState()
                refreshLocalGitState()
                if let synced = try? ProjectFileStore.syncProject(folder: current.folder) {
                    appendFixOutput("Project database updated: \(synced.project.fileCount) files in settings.sqlite3 (\(synced.inserted) new, \(synced.updated) updated, \(synced.deleted) deleted).")
                }
            },
            approval: { request in AgentToolApprovalPrompt.request(request) }
        )
        fixTask = Task {
            do {
                let completion = try await AgentVerificationWorkflow.run(config)
                fixingWithAI = false
                fixTask = nil
                fixActivity = nil
                fixStartedAt = nil
                if completion.isSuccess {
                    fixError = nil
                    status = completion.message
                } else {
                    fixError = completion.message
                    if !completion.statusMessage.isEmpty {
                        status = completion.statusMessage
                    }
                }
            } catch {
                fixingWithAI = false
                fixTask = nil
                fixActivity = nil
                fixStartedAt = nil
                if error is CancellationError || Task.isCancelled || AgentClient.isCancellationError(error) {
                    fixError = "Stopped by user."
                    status = "Verification stopped by user."
                    appendFixOutput("Verify with Terminal stopped by user.")
                } else {
                    fixError = "Verify with Terminal failed: \(error.localizedDescription)"
                    status = "Verify with Terminal failed — \(error.localizedDescription)"
                    appendFixOutput("Verify with Terminal failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func revertAIFix() {
        guard let project, !busy, !fixingWithAI else { return }
        let folder = project.deletingLastPathComponent().standardizedFileURL
        fixError = nil
        appendFixOutput("Reverting the last AI fix…")
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result {
                try ProjectAdapter.revertLastEdit(forProjectFolder: folder, log: { text in DispatchQueue.main.async { appendFixOutput(text) } })
            }
            DispatchQueue.main.async {
                switch outcome {
                case .success(let result):
                    fixAppliedSummary = nil
                    status = "Reverted AI fix — restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s")" + (result.removedFiles.isEmpty ? "" : " and removed \(result.removedFiles.count) new file\(result.removedFiles.count == 1 ? "" : "s")") + ". You can Fix with AI again."
                    appendFixOutput("Reverted AI fix — restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s") and removed \(result.removedFiles.count) new file\(result.removedFiles.count == 1 ? "" : "s").")
                    refreshBackupState()
                case .failure(let error):
                    fixError = "Revert failed: \(error.localizedDescription)"
                    appendFixOutput("Revert failed: \(error.localizedDescription)")
                    refreshBackupState()
                }
            }
        }
    }

    @MainActor private func requestTierSwitch(_ prompt: TierSwitchPrompt) async -> AIProfile? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = prompt.title
        alert.informativeText = "\(prompt.failedLabel)\n\(prompt.reason)\n\n\(prompt.message)"
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 26), pullsDown: false)
        for option in prompt.options {
            popup.addItem(withTitle: TierSwitchPolicy.tierLabel(for: option))
        }
        alert.accessoryView = popup
        alert.addButton(withTitle: prompt.confirmTitle)
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, !prompt.options.isEmpty else {
            appendFixOutput("\(prompt.title) — tier switch cancelled.")
            return nil
        }
        let index = max(0, min(popup.indexOfSelectedItem, prompt.options.count - 1))
        let chosen = prompt.options[index]
        appendFixOutput("Free tier switch — using \(TierSwitchPolicy.tierLabel(for: chosen)) for the rest of this fix.")
        return chosen
    }

    private func warnFreeTierHasNoToken(_ profile: AIProfile) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "No tokens saved for \(profile.provider.rawValue)"
        alert.informativeText = "You selected a free-tier model, but no API token is saved for \(profile.provider.rawValue). Add its API key in AI Settings (or All Providers & API Keys) and press Save. Fix with AI cannot run until a token is available."
        alert.addButton(withTitle: "Open AI Settings")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            AppWindows.showSettings(tab: .ai)
        }
    }

    private func refreshBackupState() {
        guard let project else {
            revertibleBackup = nil
            return
        }
        let folder = project.deletingLastPathComponent().standardizedFileURL
        revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: folder)?.manifest
    }

    private func revertLastAIEdit() {
        guard let project, !busy, !materializingProjectFile else { return }
        let folder = project.deletingLastPathComponent().standardizedFileURL
        failure = false
        status = "Reverting last AI edit…"
        if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result {
                try ProjectAdapter.revertLastEdit(forProjectFolder: folder, log: { text in DispatchQueue.main.async { log += text + "\n" } })
            }
            DispatchQueue.main.async {
                switch outcome {
                case .success(let result):
                    status = "Reverted last AI edit — restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s")" + (result.removedFiles.isEmpty ? "" : " and removed \(result.removedFiles.count) new file\(result.removedFiles.count == 1 ? "" : "s")")
                    refreshBackupState()
                    loadSchemes(project)
                case .failure(let error):
                    setError(error.localizedDescription)
                    refreshBackupState()
                }
            }
        }
    }

    private func checkForUpdates() {
        Task {
            if let info = try? await UpdateChecker.latestRelease(), info.isNewerThanCurrent {
                availableUpdate = info
            }
        }
    }

    private func projectFolderURL(_ projectURL: URL) -> URL {
        let ext = projectURL.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            return projectURL.deletingLastPathComponent()
        }
        return projectURL
    }

    private func refreshLocalGitState() {
        guard let project else {
            localGitAvailable = false
            gitPushStatus = .empty
            return
        }
        let folder = projectFolderURL(project)
        localGitAvailable = LocalGitHistory.hasGitRepository(folder)
        gitPushStatus = LocalGitHistory.pushStatus(for: folder)
    }

    private var pushButtonHelp: String {
        let base = "Publish this project folder to a new or existing GitHub repository using your stored GitHub Personal Access Token (never stored in git remotes or logs)."
        guard gitPushStatus.hasRepository else { return base + " Push can initialize Git for you." }
        if gitPushStatus.needsPush { return gitPushStatus.tooltip + " " + base }
        return base + " " + gitPushStatus.tooltip
    }

    private func pushButtonLabel(badgeFontSize: CGFloat = 9.5) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.to.line.circle")
            Text("Push to GitHub…")
            if let badge = gitPushStatus.badgeText {
                Text(badge)
                    .font(.system(size: badgeFontSize, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(red: 180 / 255.0, green: 83 / 255.0, blue: 9 / 255.0), in: Capsule())
                    .fixedSize()
            }
        }
    }

    private func initializeLocalGitRepository() {
        guard let project, !initializingGit else { return }
        let folder = projectFolderURL(project)
        initializingGit = true
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                _ = try? GitHubPublisher.ensureGitignore(in: folder)
                if LocalGitHistory.initializeAndCommit(folder: folder, message: "Initial commit from iOS Build Assistant") {
                    return "Initialized local Git repository (branch main) and committed the current project files."
                }
                if LocalGitHistory.hasGitRepository(folder) {
                    return "Local Git repository already exists."
                }
                return "Could not initialize a local Git repository (git is unavailable or there are no files to commit)."
            }.value
            initializingGit = false
            localGitAvailable = LocalGitHistory.hasGitRepository(folder)
            log += "\n" + message + "\n"
            status = message
        }
    }

    private func bumpBuildNumber() {
        bumpProjectVersion(nil)
    }

    private func bumpProjectVersion(_ bump: ProjectVersionBump?) {
        guard let project, !bumpingVersion, !busy else { return }
        let folder = projectFolderURL(project)
        let xcodeProject: URL? = project.pathExtension.lowercased() == "xcodeproj" ? project : nil
        bumpingVersion = true
        versionMessage = nil
        versionError = nil
        struct VersionBumpOutcome: Sendable {
            let update: ProjectVersionUpdate
            let log: String
        }
        Task {
            let outcome: Result<VersionBumpOutcome, Error> = await Task.detached(priority: .userInitiated) { () -> Result<VersionBumpOutcome, Error> in
                var bumpLog = ""
                do {
                    let update: ProjectVersionUpdate
                    if let bump {
                        update = try ProjectCreator.bumpMarketingVersion(in: folder, xcodeProject: xcodeProject, bump: bump, log: { bumpLog += $0 })
                    } else {
                        update = try ProjectCreator.bumpBuildNumber(in: folder, xcodeProject: xcodeProject, log: { bumpLog += $0 })
                    }
                    _ = try? ProjectFileStore.syncProject(folder: folder)
                    return .success(VersionBumpOutcome(update: update, log: bumpLog))
                } catch {
                    return .failure(error)
                }
            }.value
            bumpingVersion = false
            switch outcome {
            case .success(let outcome):
                let update = outcome.update
                let output = outcome.log
                projectVersion = update.updated
                versionMessage = "\(update.updated.display) — ready to archive."
                status = "Version updated: \(update.updated.display)"
                if !output.isEmpty {
                    if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                    log += output
                }
            case .failure(let error):
                versionError = error.localizedDescription
                status = "Could not update version: \(error.localizedDescription)"
            }
        }
    }

    private func openPublishSheet(for projectURL: URL) {
        let folder: URL
        let ext = projectURL.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            folder = projectURL.deletingLastPathComponent()
        } else {
            folder = projectURL
        }
        let info = GitHubPublisher.projectInfo(in: folder)
        let description = GitHubPublisher.suggestedDescription(in: folder)
        publishTarget = GitHubPublishTarget(
            folder: folder,
            appName: info.appName,
            initialDescription: description.isEmpty ? nil : description,
            linkedRepo: GitHubPublisher.linkedRepository(forFolder: folder)
        )
    }

    private func goBack() {
        guard wizardIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            wizardStep = wizardSteps[wizardIndex - 1]
        }
    }

    private func goNext() {
        guard canContinue, wizardIndex + 1 < wizardSteps.count else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            wizardStep = wizardSteps[wizardIndex + 1]
        }
    }

    private var projectContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let folder = result, !failure, !busy {
                VStack(alignment: .leading, spacing: 8) {
                    Label(status, systemImage: "checkmark.seal.fill")
                        .appFont(.callout, weight: .semibold)
                        .foregroundStyle(.green)
                        .help("The build finished successfully. Start another app or adapt this one, view the log, or open the output folder.")
                    HStack(spacing: 8) {
                        Button { AppWindows.showNewProject() } label: {
                            Label("New iOS App", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .help("Open New Project in Create mode to start a new iOS app")
                        if let project {
                            Button { AppWindows.showAdaptProject(url: project) } label: {
                                Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                            }
                            .controlSize(.small)
                            .help("Open this app in Edit with AI to add features or change its icon without starting over")
                            Button { openPublishSheet(for: project) } label: {
                                pushButtonLabel(badgeFontSize: 9)
                            }
                            .controlSize(.small)
                            .help(pushButtonHelp)
                        }
                        Button("Show Output") { NSWorkspace.shared.open(folder) }
                            .controlSize(.small)
                            .help("Open the timestamped build output folder in Finder")
                        Button("View Build Log") {
                            withAnimation(.easeInOut(duration: 0.16)) { showingWizard = false }
                        }
                        .controlSize(.small)
                        .help("Show the full Build Log for this build")
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            }
            HStack {
                Button("Open Project…") { openProject() }
                    .help("Open an .iosproject project file, an .xcodeproj or an .xcworkspace. A project file without an Xcode project creates one so you can continue building.")
                    .disabled(materializingProjectFile)
                Button("Import Folder…") { scanFolder() }
                    .disabled(materializingProjectFile)
            }
            if materializingProjectFile {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Opening project file…") }
            }
            if let project {
                Text(project.path)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(project.path)
                HStack(spacing: 8) {
                    Button { AppWindows.showAdaptProject(url: project) } label: {
                        Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                    }
                    .controlSize(.small)
                    .disabled(materializingProjectFile || busy)
                    .help("Edit this project with AI — add features like a Leaderboard, fix or change code, or replace the app icon without recreating the app. Files are backed up first.")
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy || runningTests)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator and stream the output to the Build Log.")
                    }
                    Button { openPublishSheet(for: project) } label: {
                        pushButtonLabel(badgeFontSize: 9)
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(materializingProjectFile || busy)
                    .help(pushButtonHelp)
                    if experiencePolicy.showsBuilderInitializeGit && !localGitAvailable && !initializingGit {
                        Button { initializeLocalGitRepository() } label: {
                            Label("Initialize Git Repository", systemImage: "arrow.triangle.branch")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(materializingProjectFile || busy)
                        .help("This project is not a local Git repository yet. Create one (git init -b main), add the standard .gitignore entries and commit the current project files locally — no remote or credentials are added.")
                    }
                    if initializingGit {
                        HStack(spacing: 5) { ProgressView().controlSize(.small); Text("Initializing Git…").appFont(.caption2).foregroundStyle(.secondary) }
                    }
                    if revertibleBackup != nil {
                        Button { revertLastAIEdit() } label: {
                            Label("Revert Last AI Edit", systemImage: "arrow.uturn.backward.circle")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy)
                        .help("Restore the files changed by the last Edit with AI from its backup and remove files created by that edit, then refresh the Xcode project.")
                    }
                    if experiencePolicy.showsBuilderTimeline {
                        Button {
                            timelinePresentation = AgentTimelinePresentation(folder: projectFolderURL(project))
                        } label: {
                            Label("Timeline…", systemImage: "clock.arrow.circlepath")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy)
                        .help("Open the checkpoint timeline: preview diffs, restore to an earlier checkpoint (code, .iosproject and transcript) or fork a prompt")
                    }
                }
                if loadingSchemes {
                    HStack { ProgressView().controlSize(.small); Text("Reading schemes…") }
                } else if experiencePolicy.showsSchemePicker {
                    HStack {
                        Picker("Scheme", selection: $scheme) {
                            if schemes.isEmpty { Text("No schemes").tag("") }
                            ForEach(schemes, id: \.self) { Text($0).tag($0) }
                        }
                        Button { loadSchemes(project) } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Reload schemes").help("Reload schemes")
                    }
                } else {
                    Text("Using the app scheme automatically: \(scheme.isEmpty ? "detecting…" : scheme)")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Open an .xcodeproj, .xcworkspace or .iosproject file.")
                    .appFont(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var buildSettingsContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            if experiencePolicy.showsBuilderConfigurationField {
                row("Configuration") {
                    HStack {
                        TextField("Release", text: $configuration).accessibilityLabel("Configuration")
                        Menu { Button("Release") { configuration = "Release" }; Button("Debug") { configuration = "Debug" } } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Common configurations")
                    }
                }
                Text("Use Release for a finished app; Debug only when you need extra compiler diagnostics.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Easy setup chooses the right configuration automatically: Debug for Simulator and Release for iPhone/iPad.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderFastDebugToggle && target == .simulator && configuration.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "debug" {
                Toggle("Fast Simulator Debug build (skip archive)", isOn: Binding(
                    get: { fastSimulatorDebugBuild },
                    set: { value in
                        fastSimulatorDebugBuild = value
                        SettingsDatabase.set(value, forKey: "build.fastSimulatorDebug")
                    }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Run xcodebuild build directly into a per-run DerivedData folder and install the .app with simctl, skipping .xcarchive/export packaging. Faster for Simulator Debug iteration; turn off to produce a normal .xcarchive.")
                Text("Fast Debug runs xcodebuild build directly into this run's DerivedData folder and installs the .app with simctl — no archive/export packaging. Turn it off when you need an .xcarchive for inspection.")
                    .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderVersionControls {
            Divider().opacity(0.4)
            Text("VERSION & BUILD NUMBER — FOR TESTFLIGHT / APP STORE")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            row("Version") {
                HStack(spacing: 8) {
                    if let projectVersion {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(projectVersion.marketingVersion) (build \(projectVersion.buildNumber))")
                                .fontWeight(.semibold)
                                .accessibilityLabel("App version \(projectVersion.marketingVersion), build \(projectVersion.buildNumber)")
                            Text("MARKETING_VERSION · CURRENT_PROJECT_VERSION")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if loadingSchemes {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Reading version…").appFont(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text("Version not detected").appFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button { bumpBuildNumber() } label: {
                        Label("Bump Build (+1)", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(project == nil || projectVersion == nil || bumpingVersion || busy)
                    .help("Increment CURRENT_PROJECT_VERSION (for example 1 → 2), update project.yml and regenerate the Xcode project before archiving or uploading to TestFlight.")
                    .accessibilityLabel("Bump Build (+1)")
                    Menu {
                        Button("Bump Patch Version (+0.0.1)") { bumpProjectVersion(.patch) }
                        Button("Bump Minor Version (+0.1.0)") { bumpProjectVersion(.minor) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(project == nil || projectVersion == nil || bumpingVersion || busy)
                    .help("More version bumps: patch (0.1.0 → 0.1.1) or minor (0.1.0 → 0.2.0).")
                    .accessibilityLabel("More version options")
                }
            }
            if bumpingVersion {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Updating version and Xcode project…").appFont(.caption).foregroundStyle(.secondary) }
            } else if let versionError {
                Text(versionError)
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let versionMessage {
                Text(versionMessage)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Increment the build number before each TestFlight or App Store upload, or bump the patch/minor version for a release. The change is written to project.yml and the Xcode project is regenerated before archiving.")
                .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider().opacity(0.4)
            Text("DESTINATION — WHERE WILL THE APP RUN?")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            Picker("Destination", selection: $target) {
                Text("iPhone & iPhone Duo").tag(Destination.phone)
                Text("iPad").tag(Destination.pad)
                Text("iPhone & iPad").tag(Destination.universal)
                Text("Simulator").tag(Destination.simulator)
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            .help("iPhone & iPhone Duo builds for all iPhones including iPhone Duo; iPhone & iPad uses the generic iOS destination and lists paired iPhones and iPads for installation; Simulator builds for the Simulator SDK and skips signing.")
            if experiencePolicy.showsBuilderDestinationDetails {
                destinationExplanation
            } else {
                Text("Simulator runs on this Mac without signing. iPhone/iPad installs on a connected device.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderMinimumField {
                Divider().opacity(0.4)
                row("Minimum iOS") { TextField("18.0", text: $minimum).accessibilityLabel("Minimum iOS version") }
                Text("The oldest iOS version the app runs on. Keep 18.0 unless you need to support older iPhones or iPads.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var destinationExplanation: some View {
        if target == .simulator {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).appFont(.caption)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Simulator — no signing or Apple Developer account needed")
                        .appFont(.caption, weight: .semibold)
                    Text("Runs on this Mac so you can test the app right away. The Signing step is skipped automatically.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            .help("Simulator builds for the Simulator SDK, skip code signing entirely and need no Apple Developer account.")
        } else {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "info.circle").foregroundStyle(appAccent).appFont(.caption)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(target.rawValue) — installs on a real device")
                        .appFont(.caption, weight: .semibold)
                    Text("You will pick your Apple team or profiles in the next step. Choose Simulator instead to test immediately on this Mac without an Apple Developer account.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Switch to Simulator") { target = .simulator }
                        .controlSize(.small)
                        .help("Build for the Simulator SDK — no signing or Apple Developer account needed")
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
        }
    }

    private var signingExportContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Signing", selection: $signing) {
                Text("Automatic").tag(Signing.automatic)
                Text("Manual").tag(Signing.manual)
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            if team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).appFont(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Choose an Apple team to sign on a real device")
                            .appFont(.caption, weight: .semibold)
                        Text(xcodeTeams.isEmpty ? "No Xcode team was found yet. Open Xcode › Settings › Accounts and sign in, then reload. You can also type a Team ID below." : "Pick the team that owns this app's bundle ID. Simulator builds do not need a team.")
                            .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button("Choose Xcode Team…") {
                        if let chosen = xcodeTeams.first(where: { $0.isLastSelected }) ?? xcodeTeams.first {
                            team = chosen.id
                        } else {
                            loadXcodeSigning()
                        }
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(loadingXcodeSigning)
                    .help(xcodeTeams.isEmpty ? "Reload teams from Xcode settings. If none appear, sign in under Xcode › Settings › Accounts." : "Use the Xcode default or last-selected team for signing")
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
            }
            row("Team ID") {
                HStack(spacing: 6) {
                    TextField("Use project team if blank", text: $team).accessibilityLabel("Team ID")
                    if !xcodeTeams.isEmpty { teamMenu }
                }
            }
            xcodeSigningNote
            if target != .simulator {
                Divider().opacity(0.5)
                Toggle("Extra signing — keep iCloud & other entitlements", isOn: $extraSigning)
                Text(extraSigning
                     ? "Extra signing is on: entitlement-backed capabilities (iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains) stay in the entitlements. If the provisioning profile lacks one (for example an iCloud container), the build stops with guidance instead of silently removing it. Enable the capability for the App ID in Xcode › Signing & Capabilities or the Apple Developer portal once, then rebuild."
                     : "Extra signing is off: if the provisioning profile lacks an entitlement such as an iCloud container, the builder removes the conflicting key (with a backup under SigningBackups/), retries the archive and the app builds without that capability.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if extraSigning, let project {
                    Button("Open in Xcode to set up capabilities…") { NSWorkspace.shared.open(project) }
                        .controlSize(.small)
                        .help("Opens this Xcode project so iCloud container / App ID capabilities can be enabled with Xcode’s Signing & Capabilities UI.")
                }
            }
            if signing == .manual {
                profileRow("Archive", url: $profile)
                profileRow("Export", url: $exportProfile)
                Text("Choose an installed or external .mobileprovision file; expired profiles are marked.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Export method", selection: $export) { ForEach(Export.allCases) { Text($0.rawValue).tag($0) } }
            Text(exportSummary)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .help(exportExplanation)
        }
    }

    private var outputInstallContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(output?.path ?? defaultOutput?.path ?? "build/ next to your project")
                    .appFont(.caption).lineLimit(1).truncationMode(.middle).help(output?.path ?? defaultOutput?.path ?? "Default output folder")
                Spacer(minLength: 4)
                if experiencePolicy.showsBuilderOutputCustomization {
                    Button("Change…") { output = folderPanel(message: "Choose where to save build runs") ?? output }
                        .controlSize(.small)
                    if output != nil { Button("Reset") { output = nil }.controlSize(.small) }
                }
            }
            if target == .simulator && projectHasTests && experiencePolicy.showsBuilderRunTestsAfterBuild {
                Toggle("Run unit tests after building", isOn: Binding(get: { runTestsAfterBuild }, set: { value in
                    runTestsAfterBuild = value
                    SettingsDatabase.set(value, forKey: "build.runTestsAfterBuild")
                }))
                .toggleStyle(.checkbox)
                .disabled(busy || runningTests)
                .help("After a successful Simulator build, run the project's Swift Testing / XCTest unit tests with xcodebuild test on a Simulator and stream the output into the Build Log.")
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
            } else if target != .simulator && export == .appStore {
                VStack(alignment: .leading, spacing: 7) {
                    Text("App Store Connect exports produce an .ipa for TestFlight / the App Store and cannot be installed directly.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if ascConfigured {
                        Toggle("Upload to TestFlight after export", isOn: $uploadAfterExport)
                            .disabled(busy)
                            .help("After the App Store Connect IPA is exported, upload it to App Store Connect with your saved API key. The Build Log shows live altool progress.")
                        if uploadAfterExport {
                            Text("After the IPA is exported it is uploaded straight to App Store Connect. Processing usually takes a few minutes before the build appears in TestFlight.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "paperplane.circle.fill").foregroundStyle(appAccent).appFont(.callout)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Publish to TestFlight without leaving the app")
                                    .appFont(.caption, weight: .semibold)
                                Text("Add your App Store Connect API key once, then come back here to turn on Upload to TestFlight after export or upload a finished IPA from the Build Log.")
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Set Up App Store Connect Key…") { AppWindows.showSettings(tab: .publish) }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("Open Settings › Publish to save your App Store Connect API key in the protected SQLite tokens table")
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
                    }
                }
            }
        }
    }

    private var reviewText: String {
        var lines = [project?.lastPathComponent ?? "", "Scheme: \(scheme) • \(configuration)", "Destination: \(target.title) • iOS \(minimum)+"]
        if let projectVersion { lines.append(projectVersion.display) }
        if target != .simulator { lines += ["Signing: \(signing.rawValue) • Export: \(export.rawValue)"] }
        if install, let selected = devices.first(where: { $0.id == device }) { lines += ["Install on: \(selected.label)"] }
        if target != .simulator, export == .appStore, uploadAfterExport, ascConfigured { lines += ["TestFlight: upload after export"] }
        return lines.joined(separator: "\n")
    }

    private var projectFolderForFramework: URL? {
        project?.deletingLastPathComponent()
    }

    private func refreshFrameworkPreflight() {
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

    private func installFrameworkRemedy(_ remedy: FrameworkRequirement.Remedy) {
        switch remedy {
        case .installManagedNode, .installManagedRust:
            frameworkInstallLog = []
            frameworkInstallProgress = FrameworkInstallProgress(
                fraction: 0,
                phase: "Starting the install…",
                frameworkID: remedy == .installManagedRust ? FrameworkSupport.tauriID : FrameworkSupport.capacitorID
            )
            FrameworkRequirements.runInstall(remedy, onOutput: { line in
                frameworkInstallLog.append(line)
                if frameworkInstallLog.count > 12 { frameworkInstallLog.removeFirst(frameworkInstallLog.count - 12) }
            }, onProgress: { progress in
                frameworkInstallProgress = progress
            }, completion: { success in
                if success {
                    frameworkInstallLog.append(remedy == .installManagedRust ? "Private Rust toolchain ready." : "Node.js private runtime ready.")
                }
                frameworkInstallProgress = nil
                FrameworkRequirements.invalidateRequirementCache()
                refreshFrameworkPreflight()
                checkSetup()
            })
        case .openURL(let string):
            if let url = URL(string: string) { NSWorkspace.shared.open(url) }
        }
    }

    @ViewBuilder private var frameworkPreflightPanel: some View {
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
                if let progress = frameworkInstallProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(progress.frameworkID == FrameworkSupport.tauriID
                                 ? "Installing the private Rust toolchain (Tauri v2)"
                                 : "Installing the private Node.js runtime (Capacitor 9)")
                                .appFont(.caption2, weight: .semibold)
                            Spacer(minLength: 4)
                            Text(progress.percentText)
                                .appFont(.caption2, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: progress.clampedFraction, total: 1)
                            .progressViewStyle(.linear)
                        Text(progress.phase)
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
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

    private func remedyHelpText(_ remedy: FrameworkRequirement.Remedy) -> String {
        switch remedy {
        case .installManagedNode: return "Downloads Node.js 24+ into ~/Library/Application Support/iOS Build Assistant/Frameworks/node with live output and SHA-256 verification. No admin rights; easy to remove."
        case .installManagedRust: return "Downloads a private Rust toolchain (Rust, Cargo, the iOS targets and tauri-cli) into ~/Library/Application Support/iOS Build Assistant/Frameworks/rust with live output. No admin rights; transactional install; easy to remove."
        case .openURL(let url): return "Opens \(url)."
        }
    }

    private var setupPanel: some View {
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
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(setupBusy).appFont(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if let progress = setupInstallProgress {
                            Text(progress.percentText)
                                .appFont(.caption, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let progress = setupInstallProgress {
                        ProgressView(value: progress.clampedFraction, total: 1)
                            .progressViewStyle(.linear)
                        Text(progress.phase)
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        case .installGitHubCLI(let brewPath):
            installGitHubCLI(brewPath)
        case .installNode:
            setupBusy = "Installing private Node.js 24+ runtime in your Library folder…"
            setupInstallProgress = FrameworkInstallProgress(
                fraction: 0, phase: "Starting the install…", frameworkID: FrameworkSupport.capacitorID
            )
            FrameworkRequirements.runInstall(.installManagedNode, onOutput: { line in
                log += line + "\n"
            }, onProgress: { progress in
                setupInstallProgress = progress
            }, completion: { success in
                setupBusy = nil
                setupInstallProgress = nil
                if success { checkSetup() } else { setupError = "Node.js runtime install failed. See the Build Log output." }
            })
        case .openNodeDownload:
            openExternal("https://nodejs.org/en/download")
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

    private func installGitHubCLI(_ brewPath: String) {
        runSetupTask(label: "Installing GitHub CLI with Homebrew…", executable: brewPath, arguments: ["install", "gh"]) { result in
            log += "\n$ brew install gh\n" + result.output + "\n"
            if result.succeeded {
                checkSetup()
            } else {
                setupError = "GitHub CLI install failed: " + lastLine(result.output)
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
        HStack(spacing: 10) { Text(label).frame(width: 104, alignment: .leading).lineLimit(1); content() }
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
        showingProjectPicker = true
    }

    /// Explicit one-time import of an existing project from disk into SQLite,
    /// then opening it from the database.
    private func importProjectFromDisk() {
        let panel = NSOpenPanel()
        panel.message = "Import an existing project folder, .xcodeproj, .xcworkspace or .iosproject into settings.sqlite3"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { importProject(url) }
    }

    private func importProject(_ url: URL) {
        importingProject = true
        failure = false
        status = "Importing \(url.lastPathComponent) into the database…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ProjectFileStore.importProject(from: url) }
            DispatchQueue.main.async {
                importingProject = false
                switch result {
                case .success(let sync):
                    log += "Imported \(sync.project.name): \(sync.inserted) new, \(sync.updated) updated, \(sync.unchanged) unchanged files into settings.sqlite3 (project \(sync.project.id)).\n"
                    openStoredProject(id: sync.project.id)
                case .failure(let error):
                    setError(error.localizedDescription)
                }
            }
        }
    }

    /// Resolves a project URL/folder to its database row (importing once when
    /// it is a newly created or external project) and loads it from SQLite.
    private func openProjectURL(_ url: URL) {
        if recentlyCreatedProject != url { recentlyCreatedProject = nil }
        let ext = url.pathExtension.lowercased()
        let folder: URL
        if ext == "xcodeproj" || ext == "xcworkspace" {
            folder = url.deletingLastPathComponent()
        } else if ext == ProjectDraft.fileExtension {
            folder = url.deletingLastPathComponent()
        } else {
            folder = url
        }
        if let stored = ProjectFileStore.project(folder: folder) {
            openStoredProject(id: stored.id)
        } else {
            importProject(url)
        }
    }

    /// Loads a project from the SQLite project library: files are read from
    /// settings.sqlite3 and materialized into the working folder, then schemes
    /// are read from the restored Xcode project.
    private func openStoredProject(id: String) {
        materializingProjectFile = true
        failure = false
        status = "Loading project from database…"
        DispatchQueue.global(qos: .userInitiated).async {
            let opened = Result { try ProjectFileStore.materialize(projectID: id, log: { text in DispatchQueue.main.async { if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }; log += text } }) }
            DispatchQueue.main.async {
                materializingProjectFile = false
                switch opened {
                case .success(let details):
                    let note = details.messages.joined(separator: "\n")
                    if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                    log += note + "\n"
                    guard let xcode = details.xcodeProject else {
                        setError("The project \(details.project.name) has no .xcodeproj in the database. Use Repair or Edit with AI / XcodeGen to regenerate it.")
                        return
                    }
                    status = "Loaded \(details.project.name) from database — reading schemes…"
                    refreshRecentProjects()
                    loadSchemes(xcode)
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
        guard let directory = folderPanel(message: "Import a project folder into the database") else { return }
        importProject(directory)
    }

    private func loadSchemes(_ url: URL) {
        project = url; schemes = []; scheme = ""; loadingSchemes = true
        terminalTranscript.bind(to: url.deletingLastPathComponent().standardizedFileURL)
        projectVersion = nil; versionMessage = nil; versionError = nil
        status = "Reading schemes…"; failure = false
        let root = url.deletingLastPathComponent()
        loadProjectSigningSettings(root: root)
        DispatchQueue.global(qos: .userInitiated).async {
            var repairLog = ""
            let repaired = (try? ProjectCreator.repairAppIconSetup(in: root, log: { repairLog += $0 })) ?? false
            if repaired {
                _ = try? ProjectCreator.regenerateXcodeProject(in: root, log: { repairLog += $0 })
                _ = try? ProjectFileStore.syncProject(folder: root)
            }
            let versionInfo = ProjectVersionResolver.read(in: root, xcodeProject: url)
            let hasTests = UnitTestSupport.hasTestTarget(in: root)
            let details = Result { try tools().schemes(url) }
            DispatchQueue.main.async {
                guard project == url else { return }
                loadingSchemes = false
                projectVersion = versionInfo
                projectHasTests = hasTests
                if !repairLog.isEmpty { log += "\n" + repairLog + (repairLog.hasSuffix("\n") ? "" : "\n") }
                switch details {
                case .success(let list):
                    schemes = list
                    scheme = SchemeResolver.preferredScheme(from: list, project: url)
                    if list.isEmpty { setError("No schemes found. Make sure the scheme is shared.") } else {
                        setIdleStatus()
                        if wizardStep == .project { wizardStep = .settings }
                        showingWizard = true
                    }
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }

    /// Reads the extra-signing choice and team saved by New Project in project.yml.
    private func loadProjectSigningSettings(root: URL) {
        guard let yml = try? String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8) else {
            extraSigning = false
            return
        }
        extraSigning = yml.range(of: #"(?m)^\s*IOSBA_EXTRA_SIGNING:\s*YES\s*$"#, options: .regularExpression) != nil
        if team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let regex = try? NSRegularExpression(pattern: #"(?m)^\s*DEVELOPMENT_TEAM:\s*"?([A-Z0-9]{10})"?\s*$"#),
           let match = regex.firstMatch(in: yml, range: NSRange(yml.startIndex..., in: yml)),
           let range = Range(match.range(at: 1), in: yml) {
            team = String(yml[range])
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

    private func captureSimulatorScreenshot() {
        guard let info = lastBuild, let udid = info.simulatorUDID, !simulatorActionBusy else { return }
        simulatorActionBusy = true
        let folder = info.folder
        status = "Capturing Simulator screenshot…"
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.screenshot(udid: udid, outputFolder: folder) }
            DispatchQueue.main.async {
                simulatorActionBusy = false
                switch outcome {
                case .success(let url):
                    lastSimulatorScreenshotURL = url
                    log += "\nSimulator screenshot saved: \(url.path)\n"
                    status = "Screenshot saved to the build folder"
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let error):
                    log += "\nSimulator screenshot failed: \(error.localizedDescription)\n"
                    status = "Screenshot failed: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Captures a fresh Simulator screenshot and opens Edit with AI for the
    /// loaded project with that PNG attached as the Reference Image on the
    /// Change step. Falls back to the most recent screenshot if the simulator
    /// was stopped since the build.
    private func sendSimulatorScreenshotToEditWithAI() {
        guard let project else {
            status = "Load a project first to edit it from a screenshot"
            return
        }
        guard let info = lastBuild, info.hasSimulatorApp, let udid = info.simulatorUDID, !simulatorActionBusy else { return }
        simulatorActionBusy = true
        status = "Capturing Simulator screenshot for Edit with AI…"
        let folder = info.folder
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.captureScreenshotFile(udid: udid, outputDirectory: folder) }
            DispatchQueue.main.async {
                simulatorActionBusy = false
                switch outcome {
                case .success(let url):
                    lastSimulatorScreenshotURL = url
                    log += "\nSimulator screenshot for Edit with AI: \(url.path)\n"
                    status = "Opening Edit with AI with the Simulator screenshot…"
                    AppWindows.showAdaptProject(url: project, referenceImageURL: url, focusPrompt: true)
                case .failure(let error):
                    let fallback = lastSimulatorScreenshotURL ?? newestSimulatorScreenshot(in: folder)
                    if let fallback, FileManager.default.fileExists(atPath: fallback.path) {
                        log += "\nFresh Simulator screenshot failed (\(error.localizedDescription)); reusing the last captured screenshot: \(fallback.path)\n"
                        status = "Simulator unavailable — reusing the last screenshot in Edit with AI"
                        AppWindows.showAdaptProject(url: project, referenceImageURL: fallback, focusPrompt: true)
                    } else {
                        log += "\nCould not capture a screenshot for Edit with AI: \(error.localizedDescription)\n"
                        status = "Screenshot failed: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func newestSimulatorScreenshot(in folder: URL) -> URL? {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "png" && $0.lastPathComponent.hasPrefix("Screenshot-") }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return l > r
            }
            .first
    }

    private func openSimulatorAppData() {
        guard let info = lastBuild, let udid = info.simulatorUDID, let bundle = info.bundleID, !simulatorActionBusy else { return }
        simulatorActionBusy = true
        status = "Locating the app data container…"
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.dataContainerURL(udid: udid, bundleID: bundle) }
            DispatchQueue.main.async {
                simulatorActionBusy = false
                switch outcome {
                case .success(let url):
                    log += "\nApp data container: \(url.path)\n"
                    status = "Opened the app data container in Finder"
                    NSWorkspace.shared.open(url)
                case .failure(let error):
                    log += "\nApp data container failed: \(error.localizedDescription)\n"
                    status = "App Data failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func resetSimulatorApp() {
        guard let info = lastBuild, let udid = info.simulatorUDID, let bundle = info.bundleID, !simulatorActionBusy, !verifyingUI else { return }
        simulatorActionBusy = true
        uiVerificationReport = nil
        uiVerificationError = nil
        status = "Resetting the Simulator app to a clean install…"
        let folder = info.folder
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.resetApp(udid: udid, bundleID: bundle, buildFolder: folder) }
            DispatchQueue.main.async {
                simulatorActionBusy = false
                switch outcome {
                case .success(let message):
                    lastSimulatorScreenshotURL = nil
                    log += "\n\(message)\n"
                    status = "Reset \(bundle) — reinstalled clean and launched"
                case .failure(let error):
                    log += "\nReset app failed: \(error.localizedDescription)\n"
                    status = "Reset App failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func verifySimulatorUI() {
        guard let info = lastBuild, info.hasSimulatorApp, let udid = info.simulatorUDID, let bundle = info.bundleID,
              !verifyingUI, !simulatorActionBusy, !busy, !fixingWithAI, !materializingProjectFile else { return }
        let stored = AISettingsStore.load()
        let loadedProfiles = AIProfileStore.loadOrSeed(from: stored)
        fixProfiles = loadedProfiles
        let enabledExternalAgents = ExternalAgentStore.enabledAgents()
        fixExternalAgents = enabledExternalAgents
        let activeKey = AIProfile(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.trimmedBaseURL, model: stored.trimmedModel).key
        let chosenExternal = fixExternalAgentID.flatMap { id in enabledExternalAgents.first(where: { $0.id == id && $0.enabled }) }
        let chosen = chosenExternal == nil ? (loadedProfiles.first(where: { $0.id == fixProfileID }) ?? loadedProfiles.first(where: { $0.key == activeKey }) ?? loadedProfiles.first) : nil
        let settings: AISettings
        let key: String
        if let chosen {
            settings = chosen.settings
            key = chosen.token
        } else {
            settings = stored
            key = AITokenStore.token(provider: stored.provider, baseURL: stored.trimmedBaseURL.isEmpty ? stored.provider.defaultBaseURL : stored.baseURL)
        }
        let configIssue = chosenExternal?.validationError ?? (chosenExternal == nil ? settings.validationError(token: key) : nil)
        if let issue = configIssue {
            uiVerificationError = "The AI provider cannot run UI verification: \(issue)"
            status = "Verify UI needs a configured AI provider"
            log += "\nAI Simulator UI verification not started: \(issue)\n"
            return
        }
        verifyingUI = true
        simulatorActionBusy = true
        uiVerificationReport = nil
        uiVerificationError = nil
        uiBaselineComparison = nil
        currentUISnapshotSignature = nil
        currentUISnapshotText = nil
        fixOutput = []
        fixActivity = "Capturing a compact Simulator UI snapshot…"
        fixStartedAt = Date()
        status = "Capturing Simulator UI snapshot for AI verification…"
        let folder = info.folder
        let projectRoot = info.projectRoot
        let appName = info.appName
        appendFixOutput("Verify UI — launching \(appName) (\(bundle)) and capturing a compact numbered text snapshot (screenshot stays local; OCR runs on this Mac)…")
        log += "\n\n=== AI Simulator UI Verification ===\n"
        uiVerificationTask = Task {
            do {
                let snapshot = try await Task.detached(priority: .userInitiated) {
                    try SimulatorUIVerification.captureSnapshot(udid: udid, bundleID: bundle, appName: appName, outputFolder: folder)
                }.value
                try Task.checkCancellation()
                lastSimulatorScreenshotURL = snapshot.screenshotURL
                if let shot = snapshot.screenshotURL, let signature = SimulatorUIVisualComparison.signature(for: shot) {
                    currentUISnapshotSignature = signature
                    currentUISnapshotText = snapshot.text
                    if let baseline = SimulatorUIBaselineStore.load(folder: projectRoot) {
                        let comparison = SimulatorUIBaselineStore.compare(signature: signature, baseline: baseline)
                        uiBaselineComparison = comparison
                        let baselineLine = "UI baseline comparison: \(String(format: "%.1f%%", comparison.differenceRatio * 100)) visual difference vs baseline saved \(comparison.savedAt.formatted(date: .abbreviated, time: .shortened))\(comparison.isRegression ? " — possible visual regression" : "")."
                        log += baselineLine + "\n"
                        appendFixOutput(baselineLine)
                    } else {
                        uiBaselineComparison = nil
                        let baselineLine = "No UI baseline saved for this project yet — use Save as Baseline after this report to compare future Verify UI runs."
                        log += baselineLine + "\n"
                        appendFixOutput(baselineLine)
                    }
                }
                status = "Asking AI to verify the Simulator UI snapshot…"
                fixActivity = "Asking AI to verify the Simulator UI snapshot…"
                log += "Captured compact UI snapshot: \(snapshot.elementCount) text element\(snapshot.elementCount == 1 ? "" : "s")\(snapshot.hasCrashReport ? " · crash report detected" : ""). Local screenshot: \(snapshot.screenshotURL?.path ?? "none")\n"
                appendFixOutput("Captured \(snapshot.elementCount) visible text elements\(snapshot.hasCrashReport ? " and a recent crash report" : ""). Asking the AI verifier to compare them with the project's last plan…")
                let report = try await CodingAgent.verifySimulatorUI(
                    appName: appName,
                    projectFolder: projectRoot,
                    snapshot: snapshot,
                    settings: settings,
                    token: key,
                    skills: nil,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    externalAgent: chosenExternal,
                    onOutput: { line in appendFixOutput(line) }
                )
                try Task.checkCancellation()
                verifyingUI = false
                simulatorActionBusy = false
                uiVerificationTask = nil
                fixActivity = nil
                uiVerificationReport = report
                uiVerificationError = nil
                status = report.passed ? "AI Simulator UI verification passed" : "AI Simulator UI verification found issues"
                log += "\n" + report.logText + "\n"
                appendFixOutput("AI UI verification \(report.passed ? "PASSED" : "FAILED"): \(report.summary)")
            } catch {
                verifyingUI = false
                simulatorActionBusy = false
                uiVerificationTask = nil
                fixActivity = nil
                if error is CancellationError || Task.isCancelled || AgentClient.isCancellationError(error) {
                    status = "AI Simulator UI verification stopped by user"
                    appendFixOutput("Verify UI stopped by user.")
                    log += "\nVerify UI stopped by user.\n"
                } else {
                    uiVerificationError = error.localizedDescription
                    status = "Verify UI failed: \(error.localizedDescription)"
                    appendFixOutput("Verify UI failed: \(error.localizedDescription)")
                    log += "\nVerify UI failed: \(error.localizedDescription)\n"
                }
            }
        }
    }

    private func stopSimulatorUIVerification() {
        uiVerificationTask?.cancel()
        uiVerificationTask = nil
        verifyingUI = false
        simulatorActionBusy = false
        fixActivity = nil
        status = "AI Simulator UI verification stopped"
        appendFixOutput("Verify UI stopped by user.")
        log += "\nVerify UI stopped by user.\n"
    }

    private func uploadLastBuildToTestFlight() {
        guard let info = lastBuild, let ipa = info.appStoreIPA ?? info.ipaURL, !uploadingToTestFlight else { return }
        guard info.target != .simulator, info.export == .appStore else { return }
        let credentials = AppStoreConnectTokenStore.load()
        if let problem = credentials.validationError {
            testFlightUploadError = problem
            status = "TestFlight upload needs a valid App Store Connect API key"
            log += "\nTestFlight upload not started: \(problem)\n"
            return
        }
        uploadingToTestFlight = true
        testFlightUploadMessage = nil
        testFlightUploadError = nil
        status = "Uploading to TestFlight…"
        let uploader = tools()
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try uploader.uploadToTestFlight(ipa: ipa, credentials: credentials) }
            DispatchQueue.main.async {
                uploadingToTestFlight = false
                switch outcome {
                case .success:
                    testFlightUploadMessage = "Uploaded to App Store Connect — check TestFlight in a few minutes."
                    status = "Build completed and uploaded to TestFlight"
                case .failure(let error):
                    testFlightUploadError = error.localizedDescription
                    status = "Build completed, but the TestFlight upload failed"
                    log += "\nTestFlight upload failed: \(error.localizedDescription)\n"
                }
            }
        }
    }

    private nonisolated func tools() -> BuildTools {
        BuildTools(log: { text in DispatchQueue.main.async { log += text } }, stage: { name in DispatchQueue.main.async { status = name } })
    }

    private func requestBuild() {
        if confirmBeforeBuild { confirm = true } else { startBuild() }
    }

    /// Runs the project's unit tests on an iOS Simulator with xcodebuild test
    /// and streams every line into the Build Log. Uses the selected Simulator
    /// when building for Simulator, otherwise the first booted/available one.
    private func runTestsOnSimulator() {
        guard let project, !busy, !runningTests else { return }
        let schemeName = scheme
        let preferredUDID = target == .simulator ? device : ""
        runningTests = true
        testSummary = nil
        failure = false
        showingWizard = false
        log += "\n\n=== Unit Tests ===\n"
        status = "Preparing unit tests…"
        DispatchQueue.global(qos: .userInitiated).async {
            var udid = preferredUDID
            if udid.isEmpty {
                let simulators = (try? DeviceManager.loadSimulators()) ?? []
                udid = simulators.first(where: \.isBooted)?.udid ?? simulators.first?.udid ?? ""
            }
            if udid.isEmpty {
                DispatchQueue.main.async {
                    runningTests = false
                    status = "No iOS Simulator is available for unit tests"
                    log += "Cannot run unit tests: no available iOS Simulator was found. Install an iOS Simulator runtime in Xcode › Settings › Components.\n"
                }
                return
            }
            let outcome = Result { try tools().runTests(project: project, scheme: schemeName, simulatorUDID: udid) }
            DispatchQueue.main.async {
                runningTests = false
                switch outcome {
                case .success(let summary):
                    testSummary = summary
                    status = "Unit tests: \(summary.summaryText)"
                case .failure(let error):
                    testSummary = UnitTestRunSummary(total: 0, passed: 0, failed: 0, failures: [])
                    status = "Unit tests failed: \(error.localizedDescription)"
                    log += "\nUnit tests error: \(error.localizedDescription)\n"
                }
            }
        }
    }

    /// Opens Edit with AI prefilled with the failing-test diagnostics so the
    /// agent can repair the test or app code with source + test files loaded.
    private func fixFailingTestsWithAI() {
        guard let project, let summary = testSummary, summary.total == 0 || !summary.allPassed else { return }
        let yml = (try? String(contentsOf: project.deletingLastPathComponent().appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? project.deletingLastPathComponent().lastPathComponent
        let testsFolder = UnitTestSupport.testTargetName(for: appName)
        let excerpt = UnitTestSupport.failureExcerpt(from: log)
        let failedNames = summary.failures.isEmpty ? "" : "\nFailing tests: " + summary.failures.map(\.name).joined(separator: ", ")
        let prompt = """
        Fix the failing unit tests in this app (\(summary.summaryText)).\(failedNames)
        Use the test failure diagnostics below together with the project's source and test files to find the root cause. Decide for each failure whether the test expectation or the app code is wrong, then update only the files that need to change so every unit test passes. Preserve all existing app features and behaviour.
        Keep Swift Testing conventions in \(testsFolder)/: import Testing, @testable import \(appName), @Suite, @Test, #expect(...), @MainActor for @MainActor stores, and never use XCTest or @main. Keep the tests deterministic (no network or real timers).

        Test failure diagnostics from xcodebuild test:
        \(excerpt.isEmpty ? "(see the Build Log; no parsed failure excerpt)" : excerpt)
        """
        AppWindows.showAdaptProject(url: project, initialPrompt: prompt, focusPrompt: true)
    }

    private func openBuildHistory(for project: URL) {
        let folder = project.deletingLastPathComponent()
        buildHistory = BuildHistoryStore.load(folder: folder)
        showingBuildHistory = true
    }

    private func applyBuildHistory(_ entry: BuildHistoryEntry) {
        if schemes.contains(entry.scheme) { scheme = entry.scheme }
        if !entry.configuration.isEmpty { configuration = entry.configuration }
        if !entry.minimum.isEmpty { minimum = entry.minimum }
        if let restored = Destination(rawValue: entry.target) { target = restored }
        if let restoredExport = Export(rawValue: entry.exportMethod) { export = restoredExport }
        status = "Restored build settings from \(entry.date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func saveUIBaseline() {
        guard let info = lastBuild, let signature = currentUISnapshotSignature else { return }
        let baseline = SimulatorUIBaseline(
            savedAt: Date(),
            signature: signature,
            snapshotText: currentUISnapshotText ?? ""
        )
        if SimulatorUIBaselineStore.save(baseline, folder: info.projectRoot) {
            uiBaselineComparison = SimulatorUIBaselineComparison(savedAt: baseline.savedAt, differenceRatio: 0, isRegression: false, threshold: SimulatorUIBaselineStore.visualRegressionThreshold)
            appendFixOutput("Saved UI baseline for \(info.appName).")
            log += "\nSaved UI baseline for \(info.appName) (64x64 layout signature stored locally).\n"
        }
    }

    private func clearUIBaseline() {
        guard let info = lastBuild else { return }
        SimulatorUIBaselineStore.clear(folder: info.projectRoot)
        uiBaselineComparison = nil
        appendFixOutput("Cleared UI baseline for \(info.appName).")
        log += "\nCleared UI baseline for \(info.appName).\n"
    }

    private func startBuild() {
        guard canStart, let project, let output = output ?? defaultOutput else { return }
        showingWizard = false
        let effectiveConfiguration = experiencePolicy.isEasy
            ? (target == .simulator ? "Debug" : "Release")
            : configuration.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveExport: Export = experiencePolicy.isEasy ? .development : export
        let effectiveSigning: Signing = experiencePolicy.isEasy ? .automatic : signing
        var buildRequest = BuildRequest(project: project, scheme: scheme, configuration: effectiveConfiguration, minimum: minimum.trimmingCharacters(in: .whitespacesAndNewlines), target: target, signing: effectiveSigning, team: target == .simulator ? "" : team.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile, exportProfile: exportProfile, export: effectiveExport, installID: allowsInstall && install ? device : nil, output: output)
        buildRequest.extraSigning = experiencePolicy.isAdvanced && target != .simulator && extraSigning
        if experiencePolicy.isAdvanced {
            let advanced = BuildAdvancedSettingsStore.load()
            buildRequest.cleanBeforeBuild = advanced.cleanBeforeBuild
            buildRequest.quietXcodebuild = advanced.quietXcodebuild
            buildRequest.jobs = advanced.jobs
            buildRequest.keepResultBundle = advanced.keepResultBundle
            buildRequest.fastSimulatorBuild = target == .simulator && effectiveConfiguration.lowercased() == "debug" && fastSimulatorDebugBuild
        } else {
            buildRequest.fastSimulatorBuild = false
        }
        if let folder = projectFolderForFramework {
            let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
            let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
            let stored = ProjectFileStore.project(folder: folder)
            let frameworkID = stored?.frameworkPluginID ?? FrameworkSupport.detectFramework(in: folder, appName: appName)
            if let frameworkID {
                buildRequest.frameworkPluginID = frameworkID
                let report = FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: minimum.trimmingCharacters(in: .whitespacesAndNewlines))
                frameworkReportID = frameworkID
                frameworkReport = report
                if !report.ready {
                    status = "Build blocked — framework requirements are missing"
                    log += "\n=== Framework pre-flight ===\n\(report.summaryText)\nInstall the missing tools from the Framework panel above or Settings → Frameworks, then build again.\n"
                    return
                }
            }
        }
        let request = buildRequest
        let buildStartedAt = Date()
        busy = true; failure = false; result = nil; log = ""; status = "Checking build tools and Swift source files…"
        lastBuild = nil; lastSimulatorScreenshotURL = nil; uploadingToTestFlight = false; testFlightUploadMessage = nil; testFlightUploadError = nil; testSummary = nil; uiVerificationReport = nil; uiVerificationError = nil; verifyingUI = false
        buildErrors = []; buildFailureExcerpt = ""; buildFailureSummary = ""; fixOutput = []; fixAppliedSummary = nil; fixError = nil; fixingWithAI = false; fixActivity = nil; fixStartedAt = nil; fixContext = nil
        runDerivedDataBytes = 0
        let buildRoot = request.project.deletingLastPathComponent().standardizedFileURL
        let buildAppName = request.project.deletingPathExtension().lastPathComponent
        let buildSessionID = BackgroundSessionCenter.shared.begin(kind: .build, title: "Build \(buildAppName) · \(request.configuration)", projectName: buildAppName, projectFolder: buildRoot.path)
        var swiftPruneResult = SwiftSourcePruner.PruneResult(removed: [], backupFolder: nil, keptCount: 0)
        if FileManager.default.fileExists(atPath: buildRoot.appendingPathComponent("project.yml").path),
           SetupChecker.xcodegenVersion() != nil {
            let sourceRoot = ProjectAdapter.findSourceRoot(in: buildRoot, appName: buildAppName) ?? buildRoot.appendingPathComponent(buildAppName, isDirectory: true)
            var pruneMessages = ""
            swiftPruneResult = SwiftSourcePruner.pruneUnusedSwiftFiles(sourceRoot: sourceRoot, projectRoot: buildRoot, appName: buildAppName, log: { line in pruneMessages += line })
            if !pruneMessages.isEmpty {
                log += "\n=== Swift source check ===\n" + pruneMessages
            }
        }
        let prunedUnusedFiles = swiftPruneResult.removed
        DispatchQueue.global(qos: .userInitiated).async {
            if !prunedUnusedFiles.isEmpty {
                _ = try? ProjectCreator.regenerateXcodeProject(in: buildRoot, log: { line in DispatchQueue.main.async { log += line + "\n" } })
                _ = try? ProjectFileStore.syncProject(folder: buildRoot)
            }
            let details = Result { try tools().build(request) }
            DispatchQueue.main.async {
                busy = false
                switch details {
                case .success(let folder):
                    result = folder
                    let derived = folder.appendingPathComponent("DerivedData", isDirectory: true)
                    runDerivedDataBytes = AgentVerificationCache.directorySizeBytes(at: derived)
                    buildFailureExcerpt = ""
                    buildFailureSummary = ""
                    let ipa = SimulatorQuickActions.ipaURL(inBuildFolder: folder)
                    let simulatorUDID = request.target == .simulator ? request.installID : nil
                    let simulatorBundle = simulatorUDID != nil ? SimulatorQuickActions.installedBundleIdentifier(inBuildFolder: folder) : nil
                    let projectRoot = request.project.deletingLastPathComponent().standardizedFileURL
                    let appName = request.project.deletingPathExtension().lastPathComponent
                    lastBuild = LastBuildInfo(
                        folder: folder,
                        target: request.target,
                        export: request.export,
                        simulatorUDID: simulatorUDID,
                        bundleID: simulatorBundle,
                        ipaURL: ipa,
                        appStoreIPA: request.export == .appStore && request.target != .simulator ? ipa : nil,
                        projectRoot: projectRoot,
                        appName: appName
                    )
                    status = request.installID == nil ? "Build completed" : "Build completed and installed"
                    BackgroundSessionCenter.shared.finish(id: buildSessionID, status: .completed, summary: status, outputTail: SecretRedactor.redactAppText(log))
                    AgentLessonStore.captureBuild(projectFolder: buildRoot, projectName: buildAppName, scheme: request.scheme, configuration: request.configuration, target: request.target.rawValue, success: true)
                    _ = BuildHistoryStore.add(BuildHistoryEntry(
                        scheme: request.scheme,
                        configuration: request.configuration,
                        target: request.target.rawValue,
                        exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                        minimum: request.minimum,
                        success: true,
                        durationSeconds: Date().timeIntervalSince(buildStartedAt),
                        outputFolder: folder.path,
                        logExcerpt: SecretRedactor.redactAppText(log)
                    ), folder: projectRoot)
                    if autoOpenOutput { NSWorkspace.shared.open(folder) }
                    if request.target != .simulator, request.export == .appStore, uploadAfterExport, ascConfigured, ipa != nil {
                        uploadLastBuildToTestFlight()
                    }
                    if runTestsAfterBuild, request.target == .simulator, projectHasTests {
                        runTestsOnSimulator()
                    }
                    // After a successful build (and install when requested), return to
                    // the main wizard step so the user can start a new iOS app or
                    // adapt this one. Failures keep the Build Log visible for review.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        guard !busy, !failure, !runningTests, result == folder, !showingWizard else { return }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            wizardStep = .project
                            showingWizard = true
                        }
                    }
                case .failure(let error):
                    _ = BuildHistoryStore.add(BuildHistoryEntry(
                        scheme: request.scheme,
                        configuration: request.configuration,
                        target: request.target.rawValue,
                        exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                        minimum: request.minimum,
                        success: false,
                        durationSeconds: Date().timeIntervalSince(buildStartedAt),
                        outputFolder: "",
                        logExcerpt: SecretRedactor.redactAppText(log)
                    ), folder: request.project.deletingLastPathComponent())
                    let parsed = BuildCompilerError.parse(log, projectDirectory: project.deletingLastPathComponent())
                    buildErrors = parsed
                    fixAppliedSummary = nil
                    let assessment = BuildFailureClassifier.assess(log: log, failureSummary: error.localizedDescription, parsedErrorCount: parsed.count)
                    let excerpt = parsed.isEmpty && assessment.isFixableWithAI ? BuildCompilerError.failureExcerpt(log) : ""
                    buildFailureExcerpt = excerpt
                    buildFailureSummary = error.localizedDescription
                    setError(error.localizedDescription)
                    if !parsed.isEmpty {
                        status = assessment.userMessage
                    } else if !assessment.isFixableWithAI {
                        status = assessment.userMessage
                        log += "\n\(assessment.userMessage)\n"
                    } else if !excerpt.isEmpty {
                        status = assessment.userMessage
                    } else {
                        status = "Build failed — \(error.localizedDescription). Use Fix with AI."
                    }
                    let sessionFailureSummary = assessment.isFixableWithAI
                        ? (buildFailureSummary.isEmpty ? status : buildFailureSummary)
                        : assessment.userMessage
                    BackgroundSessionCenter.shared.finish(id: buildSessionID, status: .failed, summary: sessionFailureSummary, outputTail: SecretRedactor.redactAppText(log))
                    AgentLessonStore.captureBuild(projectFolder: buildRoot, projectName: buildAppName, scheme: request.scheme, configuration: request.configuration, target: request.target.rawValue, success: false, errorSummary: sessionFailureSummary, errorCount: parsed.count)
                }
            }
        }
    }

    private func setError(_ message: String) { failure = true; status = message; log += "\nError: \(message)\n" }

    private var canSaveLog: Bool {
        !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || failure || !buildFailureSummary.isEmpty || !status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func buildLogTextForSaving() -> String {
        let formatter = ISO8601DateFormatter()
        let projectName = project?.deletingPathExtension().lastPathComponent ?? "no project"
        var parts: [String] = [
            "iOS Build Assistant — Build Log",
            "Project: \(projectName)\(project.map { " (\($0.path))" } ?? "")",
            "Scheme: \(scheme.isEmpty ? "—" : scheme)",
            "Status: \(status.isEmpty ? "—" : status)",
            "Generated: \(formatter.string(from: Date()))",
            ""
        ]
        let trimmedLog = log.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLog.isEmpty {
            parts.append(log)
        }
        if trimmedLog.isEmpty || (failure && !buildFailureSummary.isEmpty && !log.contains(buildFailureSummary)) {
            if !buildFailureSummary.isEmpty { parts.append("\nFailure: \(buildFailureSummary)") }
            if !buildErrors.isEmpty {
                parts.append("\nCompiler errors:")
                parts.append(contentsOf: buildErrors.map { "\($0.locationLabel): \($0.message)" })
            }
            if trimmedLog.isEmpty && !status.isEmpty { parts.append("\nStatus: \(status)") }
        }
        return SecretRedactor.redactAppText(parts.joined(separator: "\n"))
    }

    private func saveLog() {
        let panel = NSSavePanel()
        panel.title = "Save Build Log"
        panel.prompt = "Save"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let base = project?.deletingPathExtension().lastPathComponent ?? "build"
        panel.nameFieldStringValue = "\(base)-build-\(formatter.string(from: Date())).log"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try buildLogTextForSaving().write(to: url, atomically: true, encoding: .utf8)
                status = "Build log saved: \(url.path)"
            } catch {
                setError("Could not save build log: \(error.localizedDescription)")
            }
        }
    }
}

private struct LogView: NSViewRepresentable {
    let text: String
    let fontScale: CGFloat
    /// While a build is running the log follows the tail unconditionally so
    /// every new line stays at the end of the window.
    var followTail: Bool = false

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
        let follow = followTail || field.string.isEmpty || view.documentVisibleRect.maxY >= field.bounds.maxY - 30
        field.string = text
        if follow {
            if let container = field.textContainer {
                field.layoutManager?.ensureLayout(for: container)
            }
            field.scrollToEndOfDocument(nil)
            if followTail {
                DispatchQueue.main.async {
                    guard field.string == text else { return }
                    field.scrollToEndOfDocument(nil)
                }
            }
        }
    }
}
