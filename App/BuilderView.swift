import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor struct BuilderView: View {
    struct DemoDiffPayload: Identifiable {
        let id = UUID()
        let diffs: [CodeDiffFile]
    }

    /// Details of the most recent successful build used by the Build Log quick
    /// actions (Simulator screenshot / app data) and TestFlight upload.
    struct LastBuildInfo {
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

    @Environment(\.colorScheme) var appearance

    @Environment(\.appTheme) var appTheme

    @Environment(\.appAccent) var appAccent

    @Environment(\.confirmBeforeBuild) var confirmBeforeBuild

    @Environment(\.autoOpenOutput) var autoOpenOutput

    @Environment(\.logFontScale) var logFontScale

    @Environment(\.appFontScale) var appFontScale

    @Environment(\.appExperienceMode) var experienceMode

    @ObservedObject var experience = AppExperienceModel.shared

    @State var project: URL?

    @State var projectChoices: [URL] = []

    @State var chooseProject = false

    @State var showingProjectPicker = false

    @State var importingProject = false

    @State var schemes: [String] = []

    @State var scheme = ""

    @State var configuration = "Release"

    @State var minimum = "18.0"

    @State var projectVersion: ProjectVersionInfo?

    @State var bumpingVersion = false

    @State var versionMessage: String?

    @State var versionError: String?

    @State var target = Destination.phone

    @State var signing = Signing.automatic

    @State var team = ""

    @State var extraSigning = false

    @State var profile: URL?

    @State var exportProfile: URL?

    @State var xcodeTeams: [XcodeTeam] = []

    @State var installedProfiles: [XcodeSigningProfile] = []

    @State var loadingXcodeSigning = false

    @State var export = Export.development

    @State var uploadAfterExport = false

    @State var ascConfigured = AppStoreConnectTokenStore.isConfigured()

    @State var uploadingToTestFlight = false

    @State var testFlightUploadMessage: String?

    @State var testFlightUploadError: String?

    @State var simulatorActionBusy = false

    @State var lastSimulatorScreenshotURL: URL?

    @State var showingSimulatorEventSheet = false

    @State var verifyingUI = false

    @State var uiVerificationReport: SimulatorUIVerificationReport?

    @State var uiVerificationError: String?

    @State var uiVerificationTask: Task<Void, Never>?

    @State var fastSimulatorDebugBuild = SettingsDatabase.bool(forKey: "build.fastSimulatorDebug", default: true)

    @State var runDerivedDataBytes: Int64 = 0

    @State var buildHistory: [BuildHistoryEntry] = []

    @State var showingBuildHistory = false

    @State var uiBaselineComparison: SimulatorUIBaselineComparison?

    @State var currentUISnapshotSignature: Data?

    @State var currentUISnapshotText: String?

    @State var lastBuild: LastBuildInfo?

    @State var projectHasTests = false

    @State var runningTests = false

    @State var testSummary: UnitTestRunSummary?

    @State var runTestsAfterBuild = SettingsDatabase.bool(forKey: "build.runTestsAfterBuild", default: false)

    @State var install = false

    @State var devices: [TargetDevice] = []

    @State var device = ""

    @State var output: URL?

    @State var result: URL?

    @State var status = "Checking tools…"

    @State var failure = false

    @State var setup: SetupReport?

    @State var checkingSetup = true

    @State var setupBusy: String?

    @State var setupError: String?

    @State var setupExpanded = false

    @State var frameworkReport: FrameworkRequirementReport?

    @State var frameworkReportID: String?

    @State var frameworkInstallLog: [String] = []

    @State var busy = false

    @State var buildCancellation: BuildCancellation?

    @State var activeBuildSessionID: UUID?

    @State var buildWasStopped = false

    @State var kanbanReadyCount = 0

    @StateObject var terminalTranscript = AgentTerminalTranscript()

    @State var loadingSchemes = false

    @State var loadingDevices = false

    @State var materializingProjectFile = false

    @State var log = ""

    @State var confirm = false

    @State var showingWizard = true

    @State var wizardStep: WizardStep = .project

    @State var availableUpdate: AppUpdateInfo?

    @State var revertibleBackup: ProjectEditBackup?

    @State var buildErrors: [BuildCompilerError] = []

    @State var buildFailureExcerpt = ""

    @State var buildFailureSummary = ""

    @State var fixingWithAI = false

    @State var fixTask: Task<Void, Never>?

    @State var fixOutput: [String] = []

    @State var fixSteeringQueue = AgentSteeringQueue()

    @State var fixSteeringDraft = ""

    @State var fixModelSwitchGate: AgentModelSwitchGate?

    @State var showingFixModelPause = false

    @State var fixModelPauseSelection: UUID?

    @State var fixModelPauseProfiles: [AIProfile] = []

    @State var fixModelPauseCurrentLabel = ""

    /// The provider/model (or External Agent) the running Fix with AI is
    /// calling with right now — updated when a paused fix switches models.
    @State var activeFixModelLabel = ""

    @State var fixStartedAt: Date?

    @State var fixActivity: String?

    @State var fixContext: String?

    @State var fixAppliedSummary: String?

    @State var fixChangedSwiftPaths: [String] = []

    @State var fixError: String?

    @State var fixProfiles: [AIProfile] = []

    @State var fixProfileID: UUID?

    @State var fixExternalAgents: [ExternalAgent] = []

    @State var fixExternalAgentID: String?

    @State var autoRebuildAfterFix = SettingsDatabase.bool(forKey: "build.autoRebuildAfterFix", default: false)

    @State var publishTarget: GitHubPublishTarget?

    @State var showingPullSheet = false

    @State var fixDiffs: [CodeDiffFile] = []

    @State var timelinePresentation: AgentTimelinePresentation?

    @State var showFixDiff = false

    @State var demoDiffPayload: DemoDiffPayload?

    @State var localGitAvailable = false

    @State var initializingGit = false

    @State var gitPushStatus: GitPushStatus = .empty

    @State var recentProjects: [StoredProject] = []

    @State var recentlyCreatedProject: URL?

    @State var showingExperienceChooser = false

    var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }

    enum WizardStep: Int, CaseIterable, Hashable {
        case project = 0, settings, signing, review
    }

    var defaultOutput: URL? { project?.deletingLastPathComponent().appendingPathComponent("build") }

    var allowsInstall: Bool { target == .simulator || export != .appStore }

    var selectedDeviceLabel: String {
        if let selected = devices.first(where: { $0.id == device }) { return selected.label }
        return loadingDevices ? "Looking for devices…" : "Choose a device"
    }

    var projectSummary: String {
        guard let project else { return "Choose a project" }
        let name = project.deletingPathExtension().lastPathComponent
        return scheme.isEmpty ? name : "\(name) · \(scheme)"
    }

    var buildSummary: String {
        "\(configuration.trimmingCharacters(in: .whitespacesAndNewlines)) · \(target.rawValue) · iOS \(minimum.trimmingCharacters(in: .whitespacesAndNewlines))+"
    }

    var signingSummary: String {
        "\(signing.rawValue) · \(export.rawValue)"
    }

    var outputSummary: String {
        if allowsInstall && install { return "Install on \(selectedDeviceLabel)" }
        if allowsInstall { return output == nil ? "build/ next to project · Install off" : "\(output?.lastPathComponent ?? "build") · Install off" }
        return "Save build · App Store export"
    }

    var exportSummary: String {
        switch export {
        case .development: return "Test on your own registered devices."
        case .adHoc: return "Install on registered devices outside the App Store."
        case .appStore: return "IPA for TestFlight / App Store; cannot install directly."
        }
    }

    var exportExplanation: String {
        switch export {
        case .development:
            return "Development: Apple Development certificate + development profile limited to registered devices. For testing on your own devices. Automatic signing manages the profile; Manual uses your Archive profile."
        case .adHoc:
            return "Ad Hoc: Apple Distribution certificate + ad hoc profile listing each device UDID. Installs only on registered devices, outside the App Store."
        case .appStore:
            return "App Store Connect: Apple Distribution certificate + App Store profile with no device list. Produces an .ipa for TestFlight/App Store; cannot be installed directly here."
        }
    }

    var canStart: Bool {
        !busy && !verifyingUI && !materializingProjectFile && !checkingSetup && setupBusy == nil && setup?.requiredReady == true &&
        !loadingSchemes && project != nil && schemes.contains(scheme) &&
        !configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (!allowsInstall || !install || (!loadingDevices && !device.isEmpty))
    }

    var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    var appWorking: Bool {
        busy || materializingProjectFile || fixingWithAI || verifyingUI || loadingSchemes
    }

    @ViewBuilder var projectHeaderButtons: some View {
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
            if experiencePolicy.showsKanban {
                Button { AppWindows.showKanban(projectURL: project) } label: {
                    HStack(spacing: 5) {
                        Label("Kanban", systemImage: "rectangle.3.group")
                        if kanbanReadyCount > 0 {
                            Text("\(kanbanReadyCount)")
                                .font(.system(size: 10 * appFontScale, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(appAccent, in: Capsule())
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .disabled(busy || materializingProjectFile)
                .help(kanbanReadyCount > 0
                      ? "Open this project's Kanban board — \(kanbanReadyCount) card\(kanbanReadyCount == 1 ? "" : "s") Ready for AI (Advanced)."
                      : "Open this project's Kanban board: organize tasks, run single cards or the Autonomous AI Queue (Advanced).")
                .accessibilityLabel(kanbanReadyCount > 0 ? "Kanban board, \(kanbanReadyCount) ready for AI" : "Kanban board")
            }
        }
    }

    @ViewBuilder var utilityHeaderButtons: some View {
        Menu {
            Button { AppWindows.showSettings(tab: .app) } label: { Label("App Settings…", systemImage: "gearshape") }
            Button { AppWindows.showSettings(tab: .ai) } label: { Label("AI Settings…", systemImage: "sparkles") }
            if experiencePolicy.showsSettingsTab(.publish) {
                Button { AppWindows.showSettings(tab: .publish) } label: { Label("Publish Settings…", systemImage: "paperplane") }
            }
            Button { AppWindows.showSettings(tab: .sync) } label: { Label("Backup & Sync…", systemImage: "arrow.triangle.2.circlepath.icloud") }
            if experiencePolicy.isAdvanced {
                Button { AppWindows.showSettings(tab: .terminal) } label: { Label("Terminal Settings…", systemImage: "terminal") }
                Button { AppWindows.showSettings(tab: .frameworks) } label: { Label("Frameworks Settings…", systemImage: "square.stack.3d.up.fill") }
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
                if busy, buildCancellation != nil {
                    Button { stopBuild() } label: {
                        Label("Stop Build", systemImage: "stop.fill")
                    }
                    .controlSize(.small)
                    .tint(.red)
                    .disabled(buildCancellation?.isCancelled ?? true)
                    .keyboardShortcut(".", modifiers: [.command])
                    .help("Stop the running build and terminate xcodebuild, cargo, npm and the other build tools.")
                    .accessibilityLabel("Stop Build")
                }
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
                refreshKanbanReadyCount()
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
                refreshKanbanReadyCount()
            }
            .onReceive(NotificationCenter.default.publisher(for: .kanbanTasksChanged)) { _ in
                refreshKanbanReadyCount()
            }
            .onReceive(NotificationCenter.default.publisher(for: .paletteAction)) { notification in
                handlePaletteAction(notification.object as? String)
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
            .sheet(isPresented: $showingFixModelPause) {
                AgentModelSwitchSheet(
                    currentLabel: fixModelPauseCurrentLabel,
                    profiles: fixModelPauseProfiles,
                    selection: $fixModelPauseSelection,
                    onResume: { profile in
                        resumeFixModelSwitch(with: profile)
                    },
                    onStop: {
                        showingFixModelPause = false
                        stopFixWithAI()
                    }
                )
            }
            .onChange(of: showingFixModelPause) { _, showing in
                // Closing the pause sheet without a choice never leaves the
                // fix suspended invisibly: resume with the current model.
                if !showing, fixModelSwitchGate?.isPaused == true {
                    resumeFixModelSwitch(with: nil)
                }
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
                        Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64((0.15) * 1_000_000_000)); startBuild() }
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

    enum TerminalVerifyMode {
        case fixResult
        case project
    }
}

struct LogView: NSViewRepresentable {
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
                Task { @MainActor in

                    guard field.string == text else { return }
                    field.scrollToEndOfDocument(nil)
                }
            }
        }
    }
}
