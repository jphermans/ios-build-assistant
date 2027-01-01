import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let openCreatedProject = Notification.Name("io.jphsystems.IOSBuildAssistant.openCreatedProject")
}

@MainActor struct NewProjectView: View {
    @Environment(\.colorScheme) var appearance

    @Environment(\.appTheme) var appTheme

    @Environment(\.appAccent) var appAccent

    @Environment(\.logFontScale) var logFontScale

    @Environment(\.appFontScale) var appFontScale

    @Environment(\.appExperienceMode) var experienceMode

    var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }

    @FocusState var focusedField: Field?

    @State var name = ""

    @State var organization = AppIdentityStore.loadOrganizationIdentifier()

    @State var minimum = "18.0"

    @State var initialVersion = NewProjectRequest.defaultVersion

    @State var devices = ProjectDeviceSupport.universal

    @State var destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer", isDirectory: true)

    @State var busy = false

    @State var errorMessage: String?

    @State var checkingTools = true

    @State var xcodegenVersion: String?

    @State var xcodegenBusy = false

    @State var brewPath: String?

    @State var prompt = ""

    @State var slashCommands: [AgentSlashCommand] = AgentSlashCommandStore.load()

    @State var reviewPlanBeforeWriting = SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true)

    @State var planOnlyMode = AgentPlanPolicy.planOnly

    @State var planOnlyStopped = false

    @State var editedPlanOverride: [String]?

    @State var steeringQueue = AgentSteeringQueue()

    @State var steeringDraft = ""

    @State var modelSwitchGate: AgentModelSwitchGate?

    @State var showingModelPause = false

    @State var modelPauseSelection: UUID?

    @State var modelPauseProfiles: [AIProfile] = []

    @State var modelPauseCurrentLabel = ""

    /// The provider/model (or External Agent) the current run is calling with
    /// right now — updated when a paused task switches to another model, shown
    /// as a chip in the live agent output header.
    @State var activeRunModelLabel = ""

    @State var lottiePreviewFile: LottieAnimationUpload?

    @State var promptFileError: String?

    @State var promptFileNotice: String?

    @State var keepPromptAfterApply = SettingsDatabase.bool(forKey: "adapt.keepPromptAfterApply", default: false)

    @State var aiSettings = AISettingsStore.load()

    @State var aiKey = ""

    @State var profiles: [AIProfile] = []

    @State var selectedProfileID: UUID?

    @State var externalAgents: [ExternalAgent] = []

    @State var selectedExternalAgentID: String?

    @State var showFreeTokenAlert = false

    @State var freeTokenAlertProfileName = ""

    @State var tierSwitchPrompt: TierSwitchPrompt?

    @State var tierSwitchSelection: UUID?

    @State var showingTierSwitch = false

    @State var tierSwitchContinuation: CheckedContinuation<AIProfile?, Never>?

    @State var activity: String?

    @State var agentOutput: [String] = []

    @StateObject var terminalTranscript = AgentTerminalTranscript()

    @State var agentOutputExpanded = false

    @State var agentOutputEnlarged = false

    @State var agentStartedAt: Date?

    @State var iconDescription = ""

    @State var generateIcon = false

    /// Which free image service creates the icon (Auto uses Nano Banana when
    /// a free Google AI Studio key is saved, else keyless Pollinations).
    @AppStorage("iconGeneratorChoice") var iconGeneratorChoice: IconGeneratorChoice = .auto

    @State var includeTests = false

    @State var iconPreviewPNG: Data?

    @State var iconPreviewImage: NSImage?

    @State var iconPreviewAppName = ""

    @State var iconPreviewDescription = ""

    @State var iconPreviewVariation = 0

    @State var iconChoice: IconChoice = .pending

    @State var iconSource: ProjectDraft.IconSource = .generator

    @State var iconUploading = false

    @State var iconPreviewInvalidated = false

    @State var iconGenerating = false

    @State var iconPreviewError: String?

    @State var savedIcons: [SavedIcon] = []

    @State var showingSavedIcons = false
    @State var confirmCleanExistingFolder = false

    @State var autosaveReady = false

    /// True when the Create flow created the empty project folder itself so
    /// the Agent Terminal can run inside it before ProjectCreator writes files.
    @State var createdTargetFolder = false
    /// Immediate entries of an already-existing target folder captured before
    /// Create with AI runs, so a failed/cancelled create removes only files the
    /// app/agent wrote during that attempt and keeps drafts/bookkeeping.
    @State var originalTargetFolderEntries: [String]? = nil

    @State var autosaveStatus = "Auto-save on"

    @State var autosaveTask: Task<Void, Never>?

    @State var allSkills: [AgentSkill] = []

    @State var projectAgentOverrides = ProjectAgentOverrides()

    @State var showingProjectAgentAccess = false

    @State var adaptMode = false

    @State var adaptedProject: AdaptableProject?

    @State var adaptLoading = false

    @State var showingAdaptPicker = false

    @State var selectedPermissions: Set<AppPermission> = []

    @State var selectedCapabilities: Set<AppleCapability> = []

    @State var selectedAppCategories: Set<String> = []

    @State var capabilitiesExpanded = false

    @State var identityDetailsExpanded = false

    @State var selectedPackages: [SwiftPackageDependency] = []

    @State var frameworkPluginID: String?

    @State var selectedDevicePluginIDs: Set<String> = []

    @State var iphoneDuoEnabled = false

    @State var frameworkAutoPermissions: Set<AppPermission> = []

    @State var frameworkInstallLog: [String] = []

    @State var frameworkInstalling = false

    @State var frameworkCheckRevision = 0

    @State var frameworkRequirementReport = FrameworkRequirementReport(frameworkID: nil, items: [])

    @State var frameworkRequirementLoading = false

    @State var packagesExpanded = false

    @State var customPackageURL = ""

    @State var customPackageVersion = ""

    @State var customPackageProduct = ""

    @State var packageError: String?

    @State var lottieFiles: [LottieAnimationUpload] = []

    @State var lottieError: String?

    @State var extraSigningEnabled = false

    @State var extraSigningTeam = ""

    @State var xcodeTeams: [XcodeTeam] = []

    @State var permissionsLoaded = false

    @State var permissionPersistTask: Task<Void, Never>?

    @State var projectDeclaredPermissionKeys: Set<String> = []

    @State var adaptError: String?

    @State var adaptSuccess: String?

    @State var adaptResultChanged: [String] = []

    @State var adaptChangedSwiftPaths: [String] = []

    @State var adaptBaseDraft: ProjectDraft?

    @State var adaptDeclaredCapabilities: Set<AppleCapability> = []

    @State var adaptations: [ProjectDraft.AdaptationSnapshot] = []

    @State var revertibleBackup: ProjectEditBackup?

    @State var confirmCleanProject = false

    @State var agentTask: Task<Void, Never>?

    @State var referenceAnalysisContext: String?

    @State var referenceAnalysisSummary: String?

    @State var referenceInspectionError: String?

    @State var inspectingReference = false

    @State var referenceImage: ReferenceImageAttachment?

    @State var referenceImageError: String?

    @State var referenceImageLoading = false

    @State var referenceDropTargeted = false

    @State var useDeveloperIdentityInAbout = false

    @State var developerIdentityName = ""

    @State var developerIdentityHasLogo = false

    @State var createStep: CreateStep = .app

    @State var adaptStep: AdaptStep = .project

    @State var githubRepository: String?

    @State var publishTarget: GitHubPublishTarget?

    @State var lastDiffs: [CodeDiffFile] = []

    @State var showDiffSheet = false

    @State var timelinePresentation: AgentTimelinePresentation?

    @State var adaptHasGit = true

    @State var initializingAdaptGit = false

    enum CreateStep: Int, CaseIterable { case app, ai, target, review }

    enum AdaptStep: Int, CaseIterable { case project, change, icon, apply }

    static let examplePrompt = "A cheerful Hello World app with a colorful gradient, a waving hand symbol and a friendly greeting that cycles through languages."

    static let exampleIconDescription = "A joyful glossy sky-blue sun with a friendly waving hand and tiny sparkles, soft gradient, bold centered symbol"

    enum Field: Hashable {
        case name, organization, minimum, version, prompt, iconDescription
    }

    enum IconChoice {
        case pending
        case accepted
        case keepCurrent
    }

    var body: some View {
        pageContent
            .task(id: frameworkRequirementCheckID) {
                await refreshFrameworkRequirements()
            }
            .onChange(of: iconDescription) {
                errorMessage = nil
                // Accepted icons are saved for later use and stay selected when
                // the description or app name changes; press Preview icon or
                // Regenerate only when a fresh icon is actually wanted.
            }
            .onChange(of: generateIcon) { _, isOn in
                errorMessage = nil
                if !isOn { clearIconPreview() }
            }
            .sheet(isPresented: $showingSavedIcons) {
                savedIconsSheet
            }
            .sheet(isPresented: $showingModelPause) {
                AgentModelSwitchSheet(
                    currentLabel: modelPauseCurrentLabel,
                    profiles: modelPauseProfiles,
                    selection: $modelPauseSelection,
                    onResume: { profile in
                        resumeModelSwitch(with: profile)
                    },
                    onStop: {
                        showingModelPause = false
                        stopAgent()
                    }
                )
            }
            .onChange(of: showingModelPause) { _, showing in
                // Closing the pause sheet without a choice (Esc or clicking
                // outside) never leaves the task suspended invisibly: resume
                // with the current model.
                if !showing, modelSwitchGate?.isPaused == true {
                    resumeModelSwitch(with: nil)
                }
            }
            .sheet(item: $publishTarget) { target in
                GitHubPublishSheet(target: target) { repo in
                    githubRepository = repo.fullName
                    appendAgentOutput("Pushed to GitHub: \(repo.fullName) — \(repo.htmlURL)")
                }
            }
            .sheet(isPresented: $showDiffSheet) {
                CodeDiffSheet(diffs: lastDiffs)
            }
            .sheet(item: $timelinePresentation) { target in
                AgentTimelineSheet(projectFolder: target.folder, onRestored: { checkpoint in
                    appendAgentOutput("Restored timeline checkpoint “\(checkpoint.title)” — code, .iosproject and transcript restored.")
                    if let adapted = adaptedProject {
                        revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: adapted.folder)?.manifest
                    } else {
                        revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: target.folder)?.manifest
                    }
                }, onFork: { checkpoint in
                    let text = checkpoint.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    prompt = text
                    appendAgentOutput("Forked from checkpoint “\(checkpoint.title)” — prompt placed back in the editor for a new attempt.")
                })
            }
            .sheet(item: $lottiePreviewFile) { file in
                LottiePreviewSheet(file: file)
            }
            .sheet(isPresented: $showingProjectAgentAccess) {
                ProjectAgentAccessSheet(
                    projectName: adaptMode ? (adaptedProject?.name ?? previewName) : previewName,
                    folder: projectOverridesFolder,
                    overrides: $projectAgentOverrides
                )
            }
    }
}
