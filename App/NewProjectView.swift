import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    static let openCreatedProject = Notification.Name("io.jphsystems.IOSBuildAssistant.openCreatedProject")
}

@MainActor struct NewProjectView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appExperienceMode) private var experienceMode

    private var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }
    @FocusState private var focusedField: Field?
    @State private var name = ""
    @State private var organization = AppIdentityStore.loadOrganizationIdentifier()
    @State private var minimum = "18.0"
    @State private var initialVersion = NewProjectRequest.defaultVersion
    @State private var devices = ProjectDeviceSupport.universal
    @State private var destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer", isDirectory: true)
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var checkingTools = true
    @State private var xcodegenVersion: String?
    @State private var xcodegenBusy = false
    @State private var brewPath: String?
    @State private var prompt = ""
    @State private var slashCommands: [AgentSlashCommand] = AgentSlashCommandStore.load()
    @State private var reviewPlanBeforeWriting = SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true)
    @State private var planOnlyMode = AgentPlanPolicy.planOnly
    @State private var planOnlyStopped = false
    @State private var editedPlanOverride: [String]?
    @State private var steeringQueue = AgentSteeringQueue()
    @State private var steeringDraft = ""
    @State private var lottiePreviewFile: LottieAnimationUpload?
    @State private var promptFileError: String?
    @State private var promptFileNotice: String?
    @State private var keepPromptAfterApply = SettingsDatabase.bool(forKey: "adapt.keepPromptAfterApply", default: false)
    @State private var aiSettings = AISettingsStore.load()
    @State private var aiKey = ""
    @State private var profiles: [AIProfile] = []
    @State private var selectedProfileID: UUID?
    @State private var externalAgents: [ExternalAgent] = []
    @State private var selectedExternalAgentID: String?
    @State private var showFreeTokenAlert = false
    @State private var freeTokenAlertProfileName = ""
    @State private var tierSwitchPrompt: TierSwitchPrompt?
    @State private var tierSwitchSelection: UUID?
    @State private var showingTierSwitch = false
    @State private var tierSwitchContinuation: CheckedContinuation<AIProfile?, Never>?
    @State private var activity: String?
    @State private var agentOutput: [String] = []
    @StateObject private var terminalTranscript = AgentTerminalTranscript()
    @State private var agentOutputExpanded = false
    @State private var agentOutputEnlarged = false
    @State private var agentStartedAt: Date?
    @State private var iconDescription = ""
    @State private var generateIcon = false
    @State private var includeTests = false
    @State private var iconPreviewPNG: Data?
    @State private var iconPreviewImage: NSImage?
    @State private var iconPreviewAppName = ""
    @State private var iconPreviewDescription = ""
    @State private var iconPreviewVariation = 0
    @State private var iconChoice: IconChoice = .pending
    @State private var iconSource: ProjectDraft.IconSource = .generator
    @State private var iconUploading = false
    @State private var iconPreviewInvalidated = false
    @State private var iconGenerating = false
    @State private var iconPreviewError: String?
    @State private var savedIcons: [SavedIcon] = []
    @State private var showingSavedIcons = false
    @State private var autosaveReady = false
    /// True when the Create flow created the empty project folder itself so
    /// the Agent Terminal can run inside it before ProjectCreator writes files.
    @State private var createdTargetFolder = false
    @State private var autosaveStatus = "Auto-save on"
    @State private var autosaveTask: Task<Void, Never>?
    @State private var allSkills: [AgentSkill] = []
    @State private var projectAgentOverrides = ProjectAgentOverrides()
    @State private var showingProjectAgentAccess = false
    @State private var adaptMode = false
    @State private var adaptedProject: AdaptableProject?
    @State private var adaptLoading = false
    @State private var showingAdaptPicker = false
    @State private var selectedPermissions: Set<AppPermission> = []
    @State private var selectedCapabilities: Set<AppleCapability> = []
    @State private var selectedAppCategories: Set<String> = []
    @State private var capabilitiesExpanded = false
    @State private var identityDetailsExpanded = false
    @State private var selectedPackages: [SwiftPackageDependency] = []
    @State private var frameworkPluginID: String?
    @State private var selectedDevicePluginIDs: Set<String> = []
    @State private var iphoneDuoEnabled = false
    @State private var frameworkAutoPermissions: Set<AppPermission> = []
    @State private var frameworkInstallLog: [String] = []
    @State private var frameworkInstalling = false
    @State private var frameworkCheckRevision = 0
    @State private var frameworkRequirementReport = FrameworkRequirementReport(frameworkID: nil, items: [])
    @State private var frameworkRequirementLoading = false
    @State private var packagesExpanded = false
    @State private var customPackageURL = ""
    @State private var customPackageVersion = ""
    @State private var customPackageProduct = ""
    @State private var packageError: String?
    @State private var lottieFiles: [LottieAnimationUpload] = []
    @State private var lottieError: String?
    @State private var extraSigningEnabled = false
    @State private var extraSigningTeam = ""
    @State private var xcodeTeams: [XcodeTeam] = []
    @State private var permissionsLoaded = false
    @State private var permissionPersistTask: Task<Void, Never>?
    @State private var projectDeclaredPermissionKeys: Set<String> = []
    @State private var adaptError: String?
    @State private var adaptSuccess: String?
    @State private var adaptResultChanged: [String] = []
    @State private var adaptChangedSwiftPaths: [String] = []
    @State private var adaptBaseDraft: ProjectDraft?
    @State private var adaptDeclaredCapabilities: Set<AppleCapability> = []
    @State private var adaptations: [ProjectDraft.AdaptationSnapshot] = []
    @State private var revertibleBackup: ProjectEditBackup?
    @State private var confirmCleanProject = false
    @State private var agentTask: Task<Void, Never>?
    @State private var referenceAnalysisContext: String?
    @State private var referenceAnalysisSummary: String?
    @State private var referenceInspectionError: String?
    @State private var inspectingReference = false
    @State private var referenceImage: ReferenceImageAttachment?
    @State private var referenceImageError: String?
    @State private var referenceImageLoading = false
    @State private var referenceDropTargeted = false
    @State private var useDeveloperIdentityInAbout = false
    @State private var developerIdentityName = ""
    @State private var developerIdentityHasLogo = false
    @State private var createStep: CreateStep = .app
    @State private var adaptStep: AdaptStep = .project
    @State private var githubRepository: String?
    @State private var publishTarget: GitHubPublishTarget?
    @State private var lastDiffs: [CodeDiffFile] = []
    @State private var showDiffSheet = false
    @State private var timelinePresentation: AgentTimelinePresentation?
    @State private var adaptHasGit = true
    @State private var initializingAdaptGit = false

    private enum CreateStep: Int, CaseIterable { case app, ai, target, review }
    private enum AdaptStep: Int, CaseIterable { case project, change, icon, apply }

    private static let examplePrompt = "A cheerful Hello World app with a colorful gradient, a waving hand symbol and a friendly greeting that cycles through languages."
    private static let exampleIconDescription = "A joyful glossy sky-blue sun with a friendly waving hand and tiny sparkles, soft gradient, bold centered symbol"

    private enum Field: Hashable {
        case name, organization, minimum, version, prompt, iconDescription
    }

    private enum IconChoice {
        case pending
        case accepted
        case keepCurrent
    }

    private var request: NewProjectRequest {
        NewProjectRequest(name: name, organization: organization, minimum: minimum, version: initialVersion, devices: devices, destination: destination, extraSigning: effectiveExtraSigningEnabled, teamID: effectiveExtraSigningEnabled ? extraSigningTeam : "", includeTests: includeTests && !selectedFrameworkIsWeb, frameworkPluginID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs).sorted(), iphoneDuo: effectiveIPhoneDuo)
    }

    /// iPhone Duo foldable support applies to Capacitor projects only.
    private var effectiveIPhoneDuo: Bool {
        effectiveFrameworkID == FrameworkSupport.capacitorID && iphoneDuoEnabled
    }

    private var enabledFrameworkPlugins: [FrameworkPlugin] {
        FrameworkPluginStore.enabledPlugins()
    }

    /// Framework used for this creation/adaptation. Easy mode never creates
    /// framework projects; loaded framework projects preserve their framework.
    private var effectiveFrameworkID: String? {
        if adaptMode {
            // Edit with AI keeps an existing project's framework; converting a
            // native SwiftUI project into a web shell is done by creating a
            // new framework project instead.
            return adaptedProject?.frameworkPluginID
        }
        return experiencePolicy.isAdvanced ? frameworkPluginID : nil
    }

    private var currentFramework: FrameworkPlugin? {
        FrameworkCatalog.plugin(id: effectiveFrameworkID)
    }

    private var currentDevicePlugins: [FrameworkDevicePlugin] {
        currentFramework?.devicePlugins ?? []
    }

    private var frameworkRequirementCheckID: String {
        "\(effectiveFrameworkID ?? "native")|\(previewMinimum)|\(frameworkCheckRevision)"
    }

    /// True while a framework plugin is selected (web projects hide SwiftUI-only options).
    private var selectedFrameworkIsWeb: Bool {
        effectiveFrameworkID.map(FrameworkSupport.isWebFramework) ?? false
    }

    private var frameworkReportIsCurrent: Bool {
        frameworkRequirementReport.frameworkID == effectiveFrameworkID && !frameworkRequirementLoading
    }

    private var frameworkReportReady: Bool {
        frameworkReportIsCurrent && frameworkRequirementReport.ready
    }

    private var frameworkNeedsSelectionFromSettings: Bool {
        effectiveFrameworkID != nil && !enabledFrameworkPlugins.contains(where: { $0.id == effectiveFrameworkID })
    }

    private var selectedAppCategoryList: [String] {
        AppCategory.normalized(Array(selectedAppCategories))
    }

    private var appCategorySummary: String {
        let selected = selectedAppCategoryList
        return selected.isEmpty ? "No categories selected" : selected.joined(separator: ", ")
    }

    private func toggleAppCategory(_ category: AppCategory) {
        if selectedAppCategories.contains(category.rawValue) {
            selectedAppCategories.remove(category.rawValue)
        } else {
            selectedAppCategories.insert(category.rawValue)
        }
        persistAppCategories()
    }

    private func clearAppCategories() {
        selectedAppCategories.removeAll()
        persistAppCategories()
    }

    /// Saves category selection to the existing project row/file (Edit with AI)
    /// or the stored project at the destination, in addition to the autosaved draft.
    private func persistAppCategories() {
        let categories = selectedAppCategoryList
        if adaptMode, let project = adaptedProject {
            if var draft = try? ProjectDraft.decode(contentsOf: project.projectFileURL) {
                draft.appCategories = categories
                try? draft.encoded().write(to: project.projectFileURL, options: .atomic)
                adaptBaseDraft = draft
            } else if var draft = adaptBaseDraft {
                draft.appCategories = categories
                adaptBaseDraft = draft
            }
            if let stored = ProjectFileStore.project(folder: project.folder) {
                SettingsDatabase.updateProjectCategories(projectID: stored.id, categories: categories)
            }
        } else if let stored = ProjectFileStore.project(folder: request.folder) {
            SettingsDatabase.updateProjectCategories(projectID: stored.id, categories: categories)
        }
    }

    /// Selected capabilities that need extra Apple Developer signing
    /// (entitlement-backed capabilities such as iCloud, Push Notifications, …).
    private var extraSigningCapabilities: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    private var effectiveExtraSigningEnabled: Bool {
        extraSigningEnabled && !extraSigningCapabilities.isEmpty
    }

    /// Capabilities that would need extra signing if selected, even when the
    /// switch is currently off (used for the Review step explanation).
    private var extraSigningCapabilitiesForReview: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var autoDetectedPermissions: [AppPermission] { AppPermission.detect(in: trimmedPrompt) }
    private var effectivePermissions: [AppPermission] {
        // Web framework projects (Vanilla WebView, Capacitor 9, Tauri v2) get
        // their native permissions only from the per-project device plugin
        // checklist. SwiftUI prompt keyword detection and the hidden SwiftUI
        // permission picker must never add a capability the user did not pick.
        if FrameworkSupport.isWebFramework(effectiveFrameworkID) {
            return FrameworkSupport.requiredPermissions(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
        }
        let base = AppPermission.combined(selected: selectedPermissions, prompt: trimmedPrompt)
        return AppPermission.allCases.filter { base.contains($0) }
    }
    private var effectiveCapabilities: [AppleCapability] {
        // Framework projects use the device plugin checklist instead of Apple
        // capabilities; nothing from the hidden SwiftUI picker applies.
        if FrameworkSupport.isWebFramework(effectiveFrameworkID) { return [] }
        return AppleCapability.effective(selected: selectedCapabilities, permissions: effectivePermissions)
    }
    private var capabilitySummary: String {
        let names = effectiveCapabilities.map(\.shortName)
        return names.isEmpty ? "None — standard app only" : names.joined(separator: ", ")
    }
    private var pendingPermissionKeys: [AppPermission] {
        effectivePermissions.filter { permission in
            permission.infoPlistKeys.contains { !projectDeclaredPermissionKeys.contains($0) }
        }
    }
    private var pendingCapabilities: [AppleCapability] {
        effectiveCapabilities.filter { !adaptDeclaredCapabilities.contains($0) }
    }
    private var hasPendingCapabilityChanges: Bool { adaptMode && adaptedProject != nil && !pendingCapabilities.isEmpty }
    private var hasPendingPermissionChanges: Bool { adaptMode && adaptedProject != nil && !pendingPermissionKeys.isEmpty }
    /// True when the selected API/transport can forward the image binary.
    private var referenceImageTransportWarning: String? {
        guard referenceImage != nil else { return nil }
        if let agent = selectedExternalAgent {
            return "External Agent “\(agent.trimmedName)” receives only the text prompt; the image is not forwarded. Use a vision-capable API provider/model for the screenshot."
        }
        if aiSettings.provider == .codex {
            return "Codex CLI (local) is text-only in this app; the image is not forwarded. Choose a vision-capable API model in AI Settings."
        }
        if !aiReady { return aiSettings.validationError(token: aiKey) ?? "Configure a vision-capable AI provider in Settings." }
        if !ModelCatalog.supportsVision(provider: aiSettings.provider, modelID: aiSettings.trimmedModel) {
            return "The selected model (\(aiSettings.trimmedModel)) may not accept image input. Choose a vision-capable model (GPT-4o/4.1/5, Claude, Gemini, …) in AI Settings for the best screenshot understanding."
        }
        return nil
    }
    private var referenceImageSummaryText: String {
        guard let referenceImage else { return "None" }
        var text = referenceImage.summary
        if referenceAnalysisSummary != nil { text += " · with reference app analysis" }
        return text
    }
    private var trimmedIconDescription: String { iconDescription.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var developerIdentityAvailable: Bool {
        !developerIdentityName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || developerIdentityHasLogo
    }
    private var developerIdentity: DeveloperIdentity? {
        guard useDeveloperIdentityInAbout, developerIdentityAvailable else { return nil }
        let identity = DeveloperIdentity(name: developerIdentityName, logoPNG: DeveloperIdentityStore().loadLogoPNG())
        return identity.isAvailable ? identity : nil
    }
    /// Every created app keeps the saved developer identity: exact canonical
    /// name ("JPHsystems") and the saved logo asset when available.
    private var aboutIdentityInstruction: String? {
        guard useDeveloperIdentityInAbout, developerIdentityAvailable, !adaptMode else { return nil }
        let name = DeveloperIdentityStore.canonicalName(developerIdentityName)
        var parts: [String] = []
        parts.append("Include an About screen with a developer credit that uses exactly \"\(name)\" — do not add spaces or change capitalization.")
        if developerIdentityHasLogo {
            parts.append("Use the bundled developer logo image named \"DeveloperLogo\" in that About screen (or present the bundled DeveloperAboutView, which already displays the exact name and logo).")
        } else {
            parts.append("Present the bundled DeveloperAboutView in that About screen (it already shows the exact developer name).")
        }
        parts.append("Do not credit any other developer and do not omit the About screen.")
        return parts.joined(separator: " ")
    }
    /// Default change request used only when unit-test generation is enabled in
    /// Edit with AI and the user left the prompt empty.
    private var adaptUnitTestDefaultPrompt: String {
        "Generate or update focused Swift Testing unit tests for this app's models and @Observable stores without changing the app's behaviour."
    }
    /// Slash command at the start of the prompt, if it matches an enabled command.
    private var activeSlashExpansion: AgentSlashExpansion {
        let folder = adaptedProject?.folder
        let commands = ProjectSlashCommandStore.merged(sqliteCommands: slashCommands, projectFolder: folder)
        return AgentSlashCommandStore.expand(trimmedPrompt, commands: commands)
    }

    /// The app idea / reference fallback without the developer identity text.
    private var generationBasePrompt: String {
        let expanded = activeSlashExpansion.expandedPrompt
        let base = ReferenceImageAttachment.resolvedPrompt(expanded, referenceImage: referenceImage, adapting: adaptMode)
        if adaptMode, base.isEmpty, includeTests { return adaptUnitTestDefaultPrompt }
        return base
    }

    private func insertSlashCommand(_ command: AgentSlashCommand) {
        prompt = "/\(command.name) " + (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : prompt)
        focusedField = .prompt
    }

    /// Shows the plan approval gate when enabled; returns true when the user
    /// approves writing the generated files.
    private func approvePlanIfNeeded(_ result: AgentGenerationResult, projectName: String, adapting: Bool) async -> Bool {
        planOnlyStopped = false
        editedPlanOverride = nil
        let originalPlan = result.plan ?? []
        func formatPlan(_ plan: [String]) -> String {
            plan.isEmpty ? "(no <plan> block was returned)" : plan.map { "• \($0)" }.joined(separator: "\n")
        }
        if AgentPlanPolicy.planOnly || planOnlyMode {
            appendAgentOutput("Plan only — nothing was written. Ask for the same prompt again after turning Plan only off to apply it.\nPlan:\n" + formatPlan(originalPlan) + "\nFiles the agent prepared (\(result.files.count)): " + result.files.map(\.path).joined(separator: ", "))
            planOnlyStopped = true
            return false
        }
        guard reviewPlanBeforeWriting else { return true }
        let request = AgentPlanApprovalRequest(projectName: projectName, adapting: adapting, plan: originalPlan, files: result.files.map(\.path))
        let decision = await MainActor.run { AgentPlanApprovalPrompt.request(request) }
        switch decision {
        case .approve(let editedPlan):
            if editedPlan != originalPlan { editedPlanOverride = editedPlan }
            appendAgentOutput("Plan approved — writing/applying \(result.files.count) file\(result.files.count == 1 ? "" : "s")." + (editedPlan != originalPlan ? " Edited plan saved for verification:\(editedPlan.count) step(s)." : ""))
            return true
        case .planOnly(let editedPlan):
            if editedPlan != originalPlan { editedPlanOverride = editedPlan }
            appendAgentOutput("Plan only — nothing was written. You can edit the plan and re-run the prompt later.\nPlan:\n" + formatPlan(editedPlan))
            planOnlyStopped = true
            return false
        case .cancel:
            appendAgentOutput("Plan cancelled — nothing was written. Adjust your prompt and try again.")
            return false
        }
    }

    @ViewBuilder
    private func activeInstructionsPanel(_ project: AdaptableProject) -> some View {
        let instructions = ProjectInstructionStore.load(folder: project.folder)
        let sourceChars = project.swiftFiles.reduce(0) { $0 + $1.contents.count }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 5) {
                if instructions.files.isEmpty {
                    Text("No AGENTS.md, CLAUDE.md, .cursorrules or .github/copilot-instructions.md files were found in \(project.folder.lastPathComponent). The agent uses the built-in SwiftUI baseline and your global skills.")
                        .appFont(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(instructions.files, id: \.relativePath) { file in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "doc.text.fill").foregroundStyle(appAccent).font(.system(size: 11))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(file.relativePath).appFont(.caption2, weight: .semibold)
                                Text("\(file.contents.count.formatted()) characters\(file.truncated ? " (truncated to \(ProjectInstructionStore.maxFileChars) max)" : "")")
                                    .appFont(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("Total instructions: \(instructions.totalChars.formatted()) of \(ProjectInstructionStore.maxTotalChars.formatted()) characters\(instructions.truncated ? " (truncated)" : ""). Project sources sent as context: \(project.swiftFiles.count) files · about \(sourceChars.formatted()) characters. If the total is very large the app logs a context warning and may truncate older context.")
                        .appFont(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 4)
        } label: {
            Label("Active instructions & context — \(instructions.files.count) instruction file\(instructions.files.count == 1 ? "" : "s"), \(project.swiftFiles.count) Swift files", systemImage: "doc.text.magnifyingglass")
                .appFont(.caption, weight: .semibold)
        }
        .padding(8)
        .background(appAccent.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func enqueueSteeringMessage() {
        let message = steeringDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        steeringQueue.enqueue(message)
        steeringDraft = ""
        appendAgentOutput("Steering update queued (\(steeringQueue.pendingCount) pending) — injected at the next agent step when workspace tools are active.")
    }
    /// App idea plus the attached reference image fallback and the automatic
    /// About-screen instruction for every created app.
    private var generationPrompt: String {
        var base = generationBasePrompt
        if let about = aboutIdentityInstruction {
            base = base.isEmpty ? about : base + "\n\n" + about
        }
        return base
    }
    private var usingAI: Bool { !trimmedPrompt.isEmpty || referenceImage != nil || (adaptMode && includeTests) }
    private var selectedExternalAgent: ExternalAgent? {
        guard let id = selectedExternalAgentID else { return nil }
        return externalAgents.first(where: { $0.id == id && $0.enabled })
    }
    private var promptAgentChoices: [PromptAgentChoice] {
        PromptAgentCatalog.choices(from: profiles, externalAgents: externalAgents)
    }
    private var aiReady: Bool {
        if let agent = selectedExternalAgent { return agent.validationError == nil }
        return aiSettings.validationError(token: aiKey) == nil
    }

    private var promptChoiceSelection: String {
        if let id = selectedExternalAgentID { return "agent:" + id }
        if let id = selectedProfileID { return "profile:" + id.uuidString }
        return ""
    }

    private var profileSelectionBinding: Binding<String> {
        Binding(get: { promptChoiceSelection }, set: { tag in
            if tag.hasPrefix("agent:") {
                let id = String(tag.dropFirst("agent:".count))
                selectedExternalAgentID = id
                if let agent = externalAgents.first(where: { $0.id == id && $0.enabled }) {
                    applyPromptExternalAgent(agent)
                }
            } else if tag.hasPrefix("profile:") {
                selectedExternalAgentID = nil
                let raw = String(tag.dropFirst("profile:".count))
                if let id = UUID(uuidString: raw), let profile = profiles.first(where: { $0.id == id }) {
                    selectedProfileID = id
                    applyPromptProfile(profile)
                    if profile.isFreeTierWithoutToken {
                        freeTokenAlertProfileName = profile.provider.rawValue
                        showFreeTokenAlert = true
                    }
                }
            }
        })
    }

    private func applyPromptProfile(_ profile: AIProfile) {
        selectedExternalAgentID = nil
        aiSettings = profile.settings
        aiKey = profile.token
        selectedProfileID = profile.id
    }

    private func applyPromptExternalAgent(_ agent: ExternalAgent) {
        selectedExternalAgentID = agent.id
    }

    /// Re-selects the provider/model (or External Agent) a project was created
    /// or last edited with, so continuing the project keeps using that model.
    private func restorePromptModel(_ preference: PromptModelPreference) {
        if let agentID = preference.externalAgentID,
           let agent = externalAgents.first(where: { $0.id == agentID && $0.enabled }) {
            selectedExternalAgentID = agent.id
            selectedProfileID = nil
            refreshAI()
            return
        }
        let providerRaw = preference.provider.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let provider = AIProviderKind(rawValue: providerRaw) else { return }
        let base = preference.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = preference.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let restoredBase = base.isEmpty ? provider.defaultBaseURL : base
        let restoredModel = model.isEmpty ? provider.defaultModel : model
        let restoredProfiles = AIProfileStore.upsert(provider: provider, baseURL: restoredBase, model: restoredModel)
        profiles = restoredProfiles
        let restoredKey = AIProfile(provider: provider, baseURL: restoredBase, model: restoredModel).key
        if let match = restoredProfiles.first(where: { $0.key == restoredKey }) {
            applyPromptProfile(match)
        }
        refreshAI()
    }
    private var effectivePrompt: String {
        let withoutSkills = SkillsStore().promptByStrippingInvocations(from: generationPrompt, skills: allSkills)
        return MCPStore.strippingMentions(from: withoutSkills)
    }
    private var activeSkills: [AgentSkill] {
        let provider: AIProviderKind? = selectedExternalAgent == nil ? aiSettings.provider : nil
        let modelID: String? = selectedExternalAgent.map { $0.trimmedModelOverride } ?? aiSettings.trimmedModel
        return SkillsStore().activeSkills(forPrompt: trimmedPrompt, from: allSkills, provider: provider, modelID: modelID, projectOverrides: projectAgentOverrides)
    }
    private var promptIssue: String? {
        guard usingAI, effectivePrompt.count < 6 else { return nil }
        return "Describe the app a bit more (after any /skill-name) so the agent knows what to build."
    }
    private var iconIssue: String? {
        guard generateIcon else { return nil }
        if iconUploading { return "Converting the uploaded icon image — wait for it to finish." }
        if iconSource != .upload && trimmedIconDescription.count < 3 { return "Describe the app icon or turn off the free icon generator." }
        if iconGenerating { return "Generating the icon preview — choose Use icon, Regenerate or Keep current when it finishes." }
        guard iconPreviewImage != nil, iconPreviewPNG != nil else {
            if iconPreviewInvalidated {
                return "The previous app icon preview is no longer valid. Press Preview icon and choose Use icon or Keep current before creating the project."
            }
            return "Press Preview icon and choose Use icon or Keep current before creating the project."
        }
        if iconChoice == .pending {
            return "Confirm the generated icon: choose Use icon, Regenerate or Keep current."
        }
        return nil
    }
    private var approvedIconPNG: Data? {
        guard generateIcon, iconChoice == .accepted, let iconPreviewPNG, AppIconGenerator.isUsableIconPNG(iconPreviewPNG) else { return nil }
        return iconPreviewPNG
    }
    private var issue: String? { request.validationError() ?? iconIssue ?? promptIssue }
    private var xcodegenReady: Bool { xcodegenVersion != nil }
    private var canCreate: Bool {
        !busy && !xcodegenBusy && !iconGenerating && !checkingTools && xcodegenReady && issue == nil &&
        (!usingAI || (aiReady && effectivePrompt.count >= 6))
    }

    private var adaptCanApply: Bool {
        guard adaptedProject != nil, !busy, !iconGenerating, iconIssue == nil else { return false }
        if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests {
            return approvedIconPNG != nil || hasPendingPermissionChanges || hasPendingCapabilityChanges
        }
        return effectivePrompt.count >= 4 && aiReady
    }

    private var stepTitles: [String] {
        adaptMode ? ["Project", "Change", "Icon", "Apply"] : ["App", "AI", "Target", "Review"]
    }

    private var currentStepIndex: Int { adaptMode ? adaptStep.rawValue : createStep.rawValue }
    private var isLastStep: Bool { currentStepIndex >= stepTitles.count - 1 }

    private var createFieldsValid: Bool {
        let probe = NewProjectRequest(
            name: name,
            organization: organization,
            minimum: minimum,
            version: initialVersion,
            devices: devices,
            destination: URL(fileURLWithPath: "/ios-build-assistant-field-validation", isDirectory: true)
        )
        return probe.validationError() == nil
    }

    private var canContinueCreateStep: Bool {
        switch createStep {
        case .app: return createFieldsValid
        case .ai: return !usingAI || (effectivePrompt.count >= 6 && aiReady)
        case .target: return createFieldsValid
        case .review: return canCreate
        }
    }

    private var canContinueAdaptStep: Bool {
        switch adaptStep {
        case .project: return adaptedProject != nil && !adaptLoading
        case .change:
            if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests { return true }
            return effectivePrompt.count >= 4 && aiReady
        case .icon: return true
        case .apply: return adaptCanApply
        }
    }

    private var canContinueCurrentStep: Bool {
        adaptMode ? canContinueAdaptStep : canContinueCreateStep
    }

    private func goNextStep() {
        guard canContinueCurrentStep else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            if adaptMode, let next = AdaptStep(rawValue: adaptStep.rawValue + 1) { adaptStep = next }
            else if !adaptMode, let next = CreateStep(rawValue: createStep.rawValue + 1) { createStep = next }
        }
    }

    private func goBackStep() {
        guard currentStepIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            if adaptMode, let prev = AdaptStep(rawValue: adaptStep.rawValue - 1) { adaptStep = prev }
            else if !adaptMode, let prev = CreateStep(rawValue: createStep.rawValue - 1) { createStep = prev }
        }
    }

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var previewName: String {
        if adaptMode, let adaptedProject { return adaptedProject.name }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "MyApp" : trimmed
    }

    private var previewOrganization: String {
        let trimmed = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "com.example" : trimmed
    }

    private var previewMinimum: String {
        let trimmed = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "18.0" : trimmed
    }

    private var previewVersion: String {
        let trimmed = initialVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? NewProjectRequest.defaultVersion : trimmed
    }

    private var previewBundleID: String { "\(previewOrganization).\(previewName)" }
    private var organizationLooksValid: Bool {
        let trimmed = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.contains(".") && !trimmed.contains(" ") &&
            trimmed.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil
    }
    private var activeSkillCount: Int { activeSkills.count }
    private var effectiveMCPEnabled: Bool { projectAgentOverrides.effectiveMCPEnabled(global: MCPStore.useDuringGeneration) }
    private var effectiveMCPServers: [MCPServerConfig] { projectAgentOverrides.applying(to: MCPStore.load()) }
    private var enabledMCPServerCount: Int { effectiveMCPServers.filter { $0.enabled && $0.hasEndpoint }.count }
    private var projectOverridesFolder: URL? { adaptMode ? adaptedProject?.folder : nil }
    private var previewFolder: URL { destination.appendingPathComponent(previewName, isDirectory: true) }
    private var folderExists: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && FileManager.default.fileExists(atPath: previewFolder.path)
    }

    private var fileTree: String {
        """
        \(previewName)/
        ├── project.yml
        ├── .gitignore
        └── \(previewName)/
            ├── App/
            │   ├── \(previewName)App.swift
            │   └── ContentView.swift
            ├── Models/
            ├── Views/
            ├── Components/
            ├── Store/
            └── Resources/
                └── Assets.xcassets/
        """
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

    private var pageContent: some View {
        VStack(spacing: 0) {
            header
            Divider()
            stepBar
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if adaptMode {
                            switch adaptStep {
                            case .project:
                                adaptProjectPanel
                            case .change:
                                aiPanel
                                if experiencePolicy.showsNewProjectAdvancedOptions {
                                    advancedOptionsSection
                                } else {
                                    easyAdvancedNotice
                                }
                            case .icon: adaptIconPanel
                            case .apply: adaptReviewPanel
                            }
                        } else {
                            switch createStep {
                            case .app:
                                projectPanel
                            case .ai:
                                aiPanel
                                if experiencePolicy.showsNewProjectAdvancedOptions {
                                    advancedOptionsSection
                                } else {
                                    easyAdvancedNotice
                                }
                            case .target:
                                targetPanel
                                locationPanel
                            case .review: createReviewPanel
                            }
                        }
                    }.padding(16)
                }.frame(width: 450).disabled(busy || xcodegenBusy)
                Divider()
                ScrollView {
                    Group {
                        if adaptMode { adaptPreviewPanel } else { previewPanel }
                    }.padding(16)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
        .onChange(of: appWorking, initial: true) { _, working in
            AppWorkState.shared.setWorking(working, reason: "new-project")
        }
        .task {
            if experiencePolicy.isEasy { includeTests = false }
            if experiencePolicy.isAdvanced { identityDetailsExpanded = true }
            organization = AppIdentityStore.loadOrganizationIdentifier()
            slashCommands = AgentSlashCommandStore.load()
            selectedCapabilities = normalizedCapabilities(AppleCapabilitySelectionStore.load())
            selectedPermissions = AppPermissionSelectionStore.load()
            selectedPackages = SwiftPackageSelectionStore.load()
            permissionsLoaded = true
            refreshTools()
            refreshAI()
            refreshSkills()
            refreshSigningTeams()
            refreshSavedIcons()
            refreshDeveloperIdentity()
            if ProcessInfo.processInfo.environment["IOSBA_DEMO_PROJECT_ACCESS"] == "1" {
                name = "Demo App"
                createStep = .ai
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    showingProjectAgentAccess = true
                }
            }
            var focusPromptAfterAdaptLoad = false
            if let pending = AppRouter.shared.adaptProjectURL {
                let pendingReference = AppRouter.shared.adaptReferenceImageURL
                let pendingInitialPrompt = AppRouter.shared.adaptInitialPrompt
                focusPromptAfterAdaptLoad = AppRouter.shared.adaptFocusPrompt
                AppRouter.shared.adaptProjectURL = nil
                AppRouter.shared.adaptReferenceImageURL = nil
                AppRouter.shared.adaptInitialPrompt = nil
                AppRouter.shared.adaptFocusPrompt = false
                adaptMode = true
                adaptStep = .project
                if let pendingReference {
                    loadReferenceImage(from: pendingReference)
                }
                loadAdaptProject(url: pending, focusPromptOnLoad: focusPromptAfterAdaptLoad, initialPrompt: pendingInitialPrompt)
            } else {
                restoreAutosavedDraftIfAny()
                createStep = .app
            }
            if ProcessInfo.processInfo.environment["IOSBA_DEMO_AGENT_LOG"] == "1" { seedDemoAgentLog() }
            if !focusPromptAfterAdaptLoad { focusedField = .name }
        }
        .onChange(of: experienceMode) { _, newMode in
            if newMode == .easy {
                includeTests = false
                errorMessage = nil
                if !adaptMode {
                    frameworkPluginID = nil
                    selectedDevicePluginIDs = []
                    iphoneDuoEnabled = false
                    frameworkAutoPermissions = []
                }
            } else {
                identityDetailsExpanded = true
            }
        }
        .onChange(of: frameworkPluginID) { _, newValue in
            errorMessage = nil
            let valid = Set(FrameworkSupport.devicePlugins(for: newValue).map(\.id))
            selectedDevicePluginIDs = selectedDevicePluginIDs.intersection(valid)
            syncFrameworkPermissions()
        }
        .onChange(of: selectedDevicePluginIDs) { _, _ in
            errorMessage = nil
            syncFrameworkPermissions()
        }
        .onChange(of: iphoneDuoEnabled) { _, _ in
            errorMessage = nil
            if !adaptMode && autosaveReady { scheduleAutosave(currentDraft) }
            if adaptMode && adaptedProject != nil {
                permissionPersistTask?.cancel()
                permissionPersistTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    persistPermissionsToAdaptProject()
                }
            }
        }
        .onChange(of: includeTests) { _, isOn in
            if experiencePolicy.isEasy && isOn { includeTests = false }
        }
        .onChange(of: extraSigningEnabled) { _, isOn in
            errorMessage = nil
            if !isOn {
                selectedCapabilities = selectedCapabilities.filter { !$0.requiresExtraSigning }
            }
        }
        .onChange(of: adaptMode) { _, adapting in
            errorMessage = nil
            adaptError = nil
            adaptSuccess = nil
            if adapting {
                adaptStep = .project
                focusedField = .prompt
            } else {
                createStep = .app
                // Opening Edit with AI directly (or loading a project clears the
                // Create New fields) must not leave Create New without autosave
                // or its saved draft: restore the autosaved draft when needed.
                if !autosaveReady || adaptedProject != nil {
                    restoreAutosavedDraftIfAny()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            if autosaveReady && !adaptMode { saveAutosaveNow() }
        }
        .onDisappear {
            if autosaveReady && !adaptMode { saveAutosaveNow() }
            if adaptMode && adaptedProject != nil { persistPermissionsToAdaptProject() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiSettingsChanged)) { _ in
            refreshAI()
            errorMessage = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .skillsChanged)) { _ in
            refreshSkills()
        }
        .onReceive(NotificationCenter.default.publisher(for: ExternalAgentStore.changedNotification)) { _ in
            refreshAI()
        }
        .onChange(of: busy) { _, working in
            if working && usingAI {
                agentOutputExpanded = true
                agentOutputEnlarged = false
            }
        }
        .onChange(of: name) {
            errorMessage = nil
            // An accepted icon is saved for later use and is intentionally kept
            // when the app name changes. Regenerate or Preview icon generates a
            // fresh icon with the new name.
        }
        .onChange(of: organization) { _, newValue in
            errorMessage = nil
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if AppIdentityStore.isValidOrganization(trimmed) {
                AppIdentityStore.saveOrganizationIdentifier(trimmed)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .developerIdentityChanged)) { _ in
            refreshDeveloperIdentity()
        }
        .onChange(of: minimum) { errorMessage = nil }
        .onChange(of: initialVersion) { errorMessage = nil }
        .onChange(of: devices) { errorMessage = nil }
        .onChange(of: destination) { errorMessage = nil }
        .onChange(of: prompt) { errorMessage = nil }
        .onChange(of: selectedPermissions) { _, newValue in
            handlePermissionsChanged(newValue)
        }
        .onChange(of: currentDraft) { _, draft in
            guard !adaptMode else { return }
            scheduleAutosave(draft)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 74/255.0, green: 150/255.0, blue: 244/255.0), Color(red: 38/255.0, green: 104/255.0, blue: 204/255.0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "plus")
                    .font(.system(size: 23 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(adaptMode ? "Edit with AI" : "New iOS Project").appFont(.title2, weight: .bold).foregroundStyle(appAccent)
                Text(adaptMode ? "Refine the loaded app with prompts — keep existing features or change the icon." : "Create a SwiftUI app and an Xcode project without opening Xcode.").foregroundStyle(.secondary)
            }
            Spacer()
            Button { AppWindows.showStartScreen() } label: {
                Label("Start", systemImage: "house")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(busy || xcodegenBusy)
            .help("Close this page and return to the Start Here screen. Your draft is autosaved.")
            .accessibilityLabel("Start Screen")
            Picker("Mode", selection: $adaptMode) {
                Text("Create New").tag(false)
                Text("Edit with AI").tag(true)
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            .labelsHidden()
            .frame(width: 224)
            .controlSize(.small)
            .disabled(busy)
            .help("Create a new app, or adapt an existing project by adding features (for example a Leaderboard) or replacing its icon — the original app is preserved.")
            if !adaptMode {
                Text(autosaveStatus)
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help("Your New Project fields and icon preview are saved automatically in the settings SQLite database (settings table, project.autosave.v1) so you can continue later.")
                HStack(spacing: 8) {
                    Button { saveProjectDraft() } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                    .controlSize(.small)
                    .disabled(busy || xcodegenBusy)
                    .help("Save this New Project draft, fields and accepted icon preview as a .iosproject file")
                    Button { loadProjectDraft() } label: {
                        Label("Load", systemImage: "square.and.arrow.up")
                    }
                    .controlSize(.small)
                    .disabled(busy || xcodegenBusy)
                    .help("Load a .iosproject file saved by iOS Build Assistant into this New Project draft")
                    Button { confirmCleanProject = true } label: {
                        Label("Clean Project…", systemImage: "eraser")
                    }
                    .controlSize(.small)
                    .disabled(busy || xcodegenBusy || iconGenerating)
                    .help("Reset every New Project field and clear the autosave, saved app icons and AI edit backups to start completely fresh. App, AI, saved provider/model choices and developer settings are kept.")
                    .alert("Start a completely new project?", isPresented: $confirmCleanProject) {
                        Button("Cancel", role: .cancel) {}
                        Button("Clean Project", role: .destructive) {
                            cleanProjectForFreshStart()
                        }
                    } message: {
                        Text("Clears every New Project field, the prompt, the icon preview and selection, Agent output, the autosave, saved app icons and AI edit/fix backups. App Settings, AI Settings, tokens, saved provider/model choices, developer identity, Skills and MCP settings are kept.")
                    }
                }
            }
            HStack(spacing: 6) {
                if usingAI {
                    AgentIcon(active: busy, size: 12)
                } else {
                    Image(systemName: "swift")
                }
                Text(usingAI ? (busy ? "AI agent working" : "AI agent") : "SwiftUI starter")
            }
                .appFont(.caption, weight: .medium)
                .foregroundStyle(appAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(appAccent.opacity(busy && usingAI ? 0.18 : 0.12), in: Capsule())
                .animation(.easeInOut(duration: 0.25), value: busy)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private func starterChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .fixedSize(horizontal: true, vertical: false)
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .help("Fill the prompt with the \(title) starter idea — you can edit it before creating")
    }

    private func applyStarterPrompt(_ starterPrompt: String, icon: String) {
        prompt = starterPrompt
        if iconDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            iconDescription = icon
        }
        promptFileError = nil
        promptFileNotice = nil
        focusedField = .prompt
    }

    private var easyAdvancedNotice: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle.fill").foregroundStyle(appAccent).appFont(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text("Easy setup uses smart defaults")
                    .appFont(.caption, weight: .semibold)
                Text("Skills, MCP servers, capabilities, Swift Packages and unit-test generation are hidden. Your app still gets the standard icon, permissions based on your prompt and a working Xcode project. Switch to Advanced to customize everything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Switch to Advanced") {
                AppExperienceModel.shared.setMode(.advanced)
            }
            .controlSize(.small)
            .help("Show advanced New Project options: Skills, MCP, capabilities, Swift Packages, plan controls and unit tests")
        }
        .padding(10)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
    }

    private var advancedOptionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ADVANCED OPTIONS — OPTIONAL")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            Text("Everything works with the defaults. Open a drawer only when you need it.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], alignment: .leading, spacing: 6) {
                advancedSummaryPill(icon: "book.closed", title: "Skills", value: "\(activeSkillCount) active")
                advancedSummaryPill(icon: "network", title: "MCP Servers", value: "\(enabledMCPServerCount) enabled")
                if !selectedFrameworkIsWeb {
                    advancedSummaryPill(icon: "square.stack.3d.up", title: "Capabilities", value: "\(effectiveCapabilities.count) selected")
                    advancedSummaryPill(icon: "shippingbox", title: "Swift Packages", value: "\(selectedPackages.count) selected")
                }
                if !enabledFrameworkPlugins.isEmpty || effectiveFrameworkID != nil {
                    advancedSummaryPill(icon: "square.stack.3d.up.fill", title: "Framework", value: currentFramework?.tagline ?? "SwiftUI native")
                }
            }
            if !selectedFrameworkIsWeb { capabilitiesPanel }
            if !selectedFrameworkIsWeb { spmPackagesPanel }
            frameworksPanel
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.07)))
    }

    private func advancedSummaryPill(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10 * appFontScale, weight: .semibold))
                .foregroundStyle(appAccent)
            Text(title)
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Text(value)
                .appFont(.caption2)
                .foregroundStyle(.primary.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help("\(title): \(value). Open the matching drawer below to change it.")
    }

    private var projectPanel: some View {
        panel("App", icon: "app.dashed") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("App name")
                TextField("MyApp", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("App name")
                    .focused($focusedField, equals: .name)
                    .help("The app name — also the folder name and Xcode project name. Letters and numbers only, starting with a letter (e.g. HelloWorld).")
                Text("Letters and numbers, starting with a letter.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Image(systemName: "number")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.tertiary)
                    Text("Bundle ID").appFont(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(previewBundleID)
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .help("Bundle ID used by Xcode and Signing: organization identifier + app name. It is generated automatically from the organization identifier.")

                if experiencePolicy.showsOrganizationIdentifier {
                    DisclosureGroup(isExpanded: $identityDetailsExpanded) {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("Organization identifier")
                            TextField("com.example", text: $organization)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Organization identifier")
                                .focused($focusedField, equals: .organization)
                                .help("Reverse-DNS organization identifier (e.g. com.example). Combined with the app name it becomes the bundle ID.")
                            Text("Use your own reverse-DNS prefix, for example com.yourname. The Bundle ID above updates as you type.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 6)
                    } label: {
                        Label("Bundle ID & Identifier details", systemImage: "number.circle")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .help("Change the organization identifier used to build the Bundle ID. The default com.example works for Simulator testing.")
                    .onAppear { if !organizationLooksValid || experiencePolicy.isAdvanced { identityDetailsExpanded = true } }
                }

                if developerIdentityAvailable && !adaptMode {
                    developerIdentityCallout
                }

                Divider().opacity(0.6).padding(.vertical, 1)
                Toggle("Generate app icon with the image generator", isOn: $generateIcon)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Use Pollinations to create an iOS 26+ app icon from your description. Keyless uses the free Sana model (1 image per 45 s); a saved Pollinations API key in Settings → AI uses Flux for closer prompt adherence.")
                if generateIcon && iconSource == .upload {
                    Label("Using an uploaded app icon", systemImage: "photo.badge.plus")
                        .appFont(.callout, weight: .semibold)
                    Text("\(iconPreviewDescription.isEmpty ? "Uploaded image" : iconPreviewDescription) — automatically converted to a 1024×1024 opaque sRGB PNG (center-cropped, alpha removed with transparent pixels flattened to white) and accepted. iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png, derived) and Tinted (AppIcon-1024-tinted.png, grayscale mask) appearance variants plus Contents.json are written when the project is created.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload another image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading)
                        .help("Replace the uploaded icon with another PNG, JPEG, HEIC, WebP or TIFF image — it is converted to the iOS 26+ icon specification automatically")
                        if iconUploading { ProgressView().controlSize(.mini) }
                        Button("Use standard icon") { generateIcon = false }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading)
                            .help("Remove the uploaded icon and use the bundled standard app icon instead")
                    }
                } else {
                    if generateIcon {
                        fieldLabel("App icon description")
                        TextField("e.g. a warm orange calculator with a white percent sign, minimal, no text", text: $iconDescription, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(3...5)
                            .frame(minHeight: 60)
                            .accessibilityLabel("App icon description")
                            .focused($focusedField, equals: .iconDescription)
                            .help("Describe the app icon — a bold centered symbol, colours and mood, no text. The free generator turns this into a 1024×1024 icon; you can preview and approve it before anything is saved.")
                        Text("Image generator (Pollinations.ai). Keyless uses the free Sana model (1 image per 45 s); save a Pollinations API key in Settings → AI to generate with Flux for much closer prompt adherence. Produces a 1024×1024 opaque PNG. Preview first; nothing is saved until you choose Use icon. Without a custom icon the bundled default app icon is used.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button { generateIconPreview() } label: {
                                Label(iconGenerating ? "Generating preview…" : (iconPreviewImage == nil ? "Preview icon" : "Generate another preview"), systemImage: iconPreviewImage == nil ? "eye" : "arrow.triangle.2.circlepath")
                            }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading || trimmedIconDescription.count < 3)
                            .help("Generate an icon preview without saving it. Review it on light and dark backgrounds, then choose Use icon, Regenerate or Keep current.")
                            if iconGenerating { ProgressView().controlSize(.small) }
                        }
                        Divider().opacity(0.6).padding(.vertical, 2)
                    }
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload Icon Image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating)
                        .help("Choose a PNG, JPEG, HEIC, WebP or TIFF image for the app icon. It is center-cropped to 1024×1024, converted to an opaque sRGB PNG for iOS 26+ (transparent pixels become white), previewed on the right and accepted automatically; Dark and Tinted appearance variants are derived when the icon is written.")
                    }
                    Text("Or upload your own icon image (PNG, JPEG, HEIC, WebP, TIFF). It is resized and center-cropped to 1024×1024, converted to the iOS 26+ opaque sRGB spec and previewed on the right. The standard icon is used only when no custom AI or uploaded icon is selected.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var aiPanel: some View {
        panel(adaptMode ? "AI change request" : "AI builder", icon: adaptMode ? "wand.and.stars" : "sparkles") {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(adaptMode ? "What should change?" : "Low-token demo").appFont(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if !adaptMode {
                            Button { loadHelloWorldExample() } label: {
                                Label("HelloWorld example", systemImage: "wand.and.stars")
                            }
                            .controlSize(.small)
                            .disabled(busy)
                            .help("Fill the HelloWorld example app name, AI prompt, app icon description and icon generator setting — a small standard demo that works well with low-cost models")
                        }
                    }
                    HStack(spacing: 8) {
                        Button { choosePromptFile() } label: {
                            Label("Load Prompt…", systemImage: "doc.text")
                        }
                        .controlSize(.small)
                        .disabled(busy)
                        .help("Load a prompt from a .txt or Markdown (.md) file instead of typing it. Markdown formatting is removed before the prompt is used.")
                    if experiencePolicy.showsAISlashAndMentionMenus {
                    Menu {
                        Section("Skills for this run") {
                            if allSkills.isEmpty {
                                Button("No skills available") {}.disabled(true)
                            } else {
                                ForEach(allSkills) { skill in
                                    Button {
                                        insertMention("/\(skill.id)")
                                    } label: {
                                        Label("\(skill.name) (/\(skill.id))", systemImage: skill.enabled ? "checkmark.circle" : "circle")
                                    }
                                }
                            }
                        }
                        Section("MCP servers for this run") {
                            let servers = MCPStore.load()
                            if servers.isEmpty {
                                Button("No MCP servers configured") {}.disabled(true)
                            } else {
                                ForEach(servers) { server in
                                    Button {
                                        insertMention("@mcp:\(server.id)")
                                    } label: {
                                        Label("\(server.name) (@mcp:\(server.id))", systemImage: server.enabled ? (server.isStdio ? "terminal" : "network") : (server.isStdio ? "terminal.fill" : "network.slash"))
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("Mention…", systemImage: "at")
                    }
                    .controlSize(.small)
                    .disabled(busy)
                    .help("Insert a skill mention (/skill-id or @skill-id) or an MCP server mention (@mcp:server-id) into your prompt")
                    Menu {
                        let available = slashCommands.filter { $0.enabled }
                        if available.isEmpty {
                            Button("No slash commands enabled") {}.disabled(true)
                        } else {
                            ForEach(available) { command in
                                Button {
                                    insertSlashCommand(command)
                                } label: {
                                    Label("/\(command.name) — \(command.description.isEmpty ? "Custom command" : command.description)", systemImage: "terminal")
                                }
                            }
                        }
                    } label: {
                        Label("Commands…", systemImage: "terminal")
                    }
                    .controlSize(.small)
                    .disabled(busy)
                    .help("Insert a custom slash command at the start of the prompt. Use /command-name arguments; $ARGUMENTS in the template receives the rest. Manage commands in Settings → Automation.")
                    }
                        Spacer(minLength: 4)
                    }
                }
                ZStack(alignment: .topLeading) {
                    if prompt.isEmpty {
                        Text(adaptMode
                             ? "What do you want to add or change? e.g. Add a Leaderboard screen with local high scores, keeping the existing game unchanged. Mention /skill-id or @mcp:server-id if useful."
                             : "Describe the app you want, e.g. a Hello World app with a waving hand greeting. Mention /skill-id (or @skill-id) to apply a skill, or @mcp:server-id to use an MCP server.")
                            .appFont(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 9)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $prompt)
                        .appFont(.callout)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .accessibilityLabel(adaptMode ? "Change request prompt" : "App idea prompt")
                        .focused($focusedField, equals: .prompt)
                        .help(adaptMode
                              ? "Describe the feature to add or change. The existing app is sent to the agent so it adapts it in place instead of starting over."
                              : "Describe the app you want. The coding agent creates a multi-file SwiftUI app from this prompt; leave empty for a plain starter.")
                }
                .frame(height: 148)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.10)))

                if let command = activeSlashExpansion.command {
                    Label("Slash command /\(command.name) will expand before sending — \(command.description.isEmpty ? "custom template" : command.description) — \(activeSlashExpansion.expandedPrompt.count) characters.", systemImage: "terminal")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if experiencePolicy.showsAIPlanOptions {
                    Toggle(isOn: $reviewPlanBeforeWriting) {
                        Text("Review plan before writing files")
                            .appFont(.caption)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(busy)
                    .help("When enabled, the coding agent shows its plan and the files it wants to write and asks Approve or Cancel before anything is written. Configure default in Settings → Automation.")
                    .onChange(of: reviewPlanBeforeWriting) { _, newValue in
                        SettingsDatabase.set(newValue, forKey: "agent.planApproval.v1")
                    }
                    Toggle(isOn: $planOnlyMode) {
                        Text("Plan only — show the plan and don't write files")
                            .appFont(.caption)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(busy)
                    .help("When enabled, the agent returns its plan and prepared files but nothing is written until you turn Plan only off and run again. Useful to review large changes first.")
                    .onChange(of: planOnlyMode) { _, newValue in
                        AgentPlanPolicy.planOnly = newValue
                    }
                }
                if busy && experiencePolicy.showsAISteering {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrowshape.turn.up.right.fill").foregroundStyle(appAccent)
                            TextField("Steer the agent while it works…", text: $steeringDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12 * appFontScale))
                                .onSubmit { enqueueSteeringMessage() }
                            Button("Queue") { enqueueSteeringMessage() }
                                .controlSize(.small)
                                .disabled(steeringDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if steeringQueue.pendingCount > 0 {
                                Text("\(steeringQueue.pendingCount) queued").appFont(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Text("Follow-up messages are injected at the next agent tool/model step in workspace-tool runs. They never interrupt an in-flight network request.")
                            .appFont(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if adaptMode, let adapted = adaptedProject, experiencePolicy.showsActiveInstructions {
                    activeInstructionsPanel(adapted)
                }

                if let promptFileError {
                    Label(promptFileError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Prompt file error: \(promptFileError)")
                } else if let promptFileNotice {
                    Label(promptFileNotice, systemImage: "doc.text.fill")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(promptFileNotice)
                }

                if !adaptMode {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Quick start — click an idea, then edit the prompt:")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 5) {
                            starterChip("HelloWorld", icon: "wand.and.stars") { loadHelloWorldExample() }
                            starterChip("Habit Tracker", icon: "checklist") {
                                applyStarterPrompt(
                                    "A friendly habit tracker with daily check-ins, streaks, weekly progress, reminders and a calm modern SwiftUI design. Include realistic sample habits, an add-habit sheet and clear empty states.",
                                    icon: "A clean rounded app icon with a bright checkmark and a subtle calendar grid, soft mint gradient, no text"
                                )
                            }
                            starterChip("Photo Journal", icon: "photo.on.rectangle") {
                                applyStarterPrompt(
                                    "A photo journal app that saves memories as photo cards with captions, dates, places, mood tags and search, using a warm modern SwiftUI design. Include realistic sample entries and a detail view.",
                                    icon: "A warm textured camera lens with a small journal bookmark, soft sunset gradient, no text"
                                )
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .disabled(busy)
                }

                if adaptMode {
                    Toggle("Keep prompt after Apply Changes — allow the agent to run again without changing anything", isOn: Binding(get: { keepPromptAfterApply }, set: { value in
                        keepPromptAfterApply = value
                        SettingsDatabase.set(value, forKey: "adapt.keepPromptAfterApply")
                    }))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .disabled(busy)
                    .help("When on, Apply Changes keeps this change request in the prompt after the edit is applied, so the Apply Changes button stays ready and the agent can run the same request again immediately. When off (default), the prompt is cleared after applying and you must enter or change the request before the agent can work again.")
                }

                referenceImageSection
                if experiencePolicy.showsAITestsToggle && !selectedFrameworkIsWeb {
                    Toggle(adaptMode ? "Generate / update unit tests (Swift Testing)" : "Generate unit tests (Swift Testing)", isOn: $includeTests)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .disabled(busy)
                        .help(adaptMode
                              ? "Ask the coding agent to generate or update 1–3 focused Swift Testing files in <AppName>Tests/ testing models, @Observable stores, edge cases and data transformations, and wire the bundle.unit-test target into project.yml and the scheme Test action. With an empty change request, only unit tests are generated."
                              : "Include an <AppName>Tests Swift Testing unit-test target in the generated Xcode project and scheme. With an AI prompt the agent writes 1–3 focused test files for models and @Observable stores; a plain starter gets a starter test file. Swift Testing (import Testing, @Test, #expect), never XCTest.")
                }
                promptProfilePickerRow
                if experiencePolicy.isAdvanced && !selectedFrameworkIsWeb {
                    PermissionPickerView(selected: $selectedPermissions, autoDetected: autoDetectedPermissions)
                }
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: aiReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(aiReady ? Color.green : Color.orange)
                        .font(.system(size: 12 * appFontScale, weight: .semibold))
                        .frame(width: 15, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(aiTitle).appFont(.caption, weight: .semibold)
                        Text(aiDetail).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button(usingAI && !aiReady ? "Set up AI Key…" : "AI Settings…") { AppWindows.showSettings(tab: .ai) }
                        .controlSize(.small)
                        .help("Manage AI providers, models, API keys and saved provider/model choices")
                }

                if usingAI && !aiReady && selectedExternalAgent == nil {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "key.fill")
                            .foregroundStyle(.orange)
                            .font(.system(size: 12 * appFontScale, weight: .semibold))
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Add an AI key to run Create with AI")
                                .appFont(.caption, weight: .semibold)
                            Text(aiDetail)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button("Set up AI Key…") { AppWindows.showSettings(tab: .ai) }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Open AI Settings to choose a provider, model and API key. Tokens are stored only in the protected SQLite database.")
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.24)))
                }

                Divider().opacity(0.6).padding(.vertical, 1)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(appAccent)
                        Text(adaptMode ? "MCP & skills for this project" : "MCP & skills for this new project")
                            .appFont(.caption, weight: .semibold)
                        Spacer(minLength: 4)
                        Button {
                            showingProjectAgentAccess = true
                        } label: {
                            Label("Configure for This Project…", systemImage: "puzzlepiece.extension")
                        }
                        .controlSize(.small)
                        .help("Activate or deactivate each globally configured MCP server and Agent Skill for this project only — global Settings stay untouched.")
                    }
                    Text("Global defaults stay as configured in Settings → MCP and Skills. Override any server or skill for this project only.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
                HStack(spacing: 6) {
                    Image(systemName: "book.closed.fill")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Text(activeSkillSummary)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Manage Skills…") { AppWindows.showSettings(tab: .skills) }
                        .controlSize(.small)
                        .help("Open Agent Skills settings to add or enable reusable instructions for the AI agent")
                }
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "network")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Text(activeMCPSummary)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Manage MCP…") { AppWindows.showSettings(tab: .mcp) }
                        .controlSize(.small)
                }
                if !adaptMode {
                    Divider().opacity(0.6).padding(.vertical, 1)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.viewfinder")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(.secondary)
                            Text("Reference app (optional)").appFont(.caption, weight: .semibold)
                            Spacer(minLength: 4)
                            Button { chooseReferenceApp() } label: {
                                Label("Inspect Reference App (.app / .ipa)…", systemImage: "doc.viewfinder")
                            }
                            .controlSize(.small)
                            .disabled(busy || inspectingReference)
                            .help("Inspect an .ipa, .app bundle, .framework or Mach-O binary read-only: Info.plist, FairPlay check, linked libraries, symbols, endpoints and views are added to the AI prompt as architectural reference context.")
                        }
                        if inspectingReference {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Inspecting reference app — see Agent output…").appFont(.caption).foregroundStyle(.secondary)
                            }
                        } else if let summary = referenceAnalysisSummary {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).appFont(.caption)
                                Text(summary).appFont(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                Button("Clear") { clearReferenceAnalysis() }
                                    .controlSize(.small)
                                    .disabled(busy)
                                    .help("Remove the reference app analysis from the prompt")
                            }
                        } else {
                            Text("Optional: inspect an existing .ipa, .app, .framework or Mach-O binary. Only an unencrypted (simulator, ad-hoc or local) build can be inspected; the compact analysis (Info.plist, libraries, symbols, endpoints, views) is used as a functional reference — never to copy assets or code.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let referenceInspectionError {
                            Label(referenceInspectionError, systemImage: "exclamationmark.triangle.fill")
                                .appFont(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var referenceImageSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "photo.on.rectangle.angled")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.secondary)
                Text(adaptMode ? "Reference screenshot (optional)" : "Reference image (optional)")
                    .appFont(.caption, weight: .semibold)
                Spacer(minLength: 4)
                Button {
                    chooseReferenceImage()
                } label: {
                    Label(referenceImage == nil ? (adaptMode ? "Attach Screenshot…" : "Attach Reference Image…") : "Change Image…", systemImage: "photo.badge.plus")
                }
                .controlSize(.small)
                .disabled(busy || referenceImageLoading)
                .help(adaptMode
                      ? "Attach a screenshot of the running app (PNG, JPEG, HEIC or WebP). It is resized to max 1568 px and sent with your change request so the AI can improve the visual design. You can also drag & drop or press ⌘V."
                      : "Attach a screenshot, wireframe or UI mockup (PNG, JPEG, HEIC or WebP). It is resized to max 1568 px and sent to the vision-capable AI as visual reference. You can also drag & drop or press ⌘V.")
                if referenceImage != nil {
                    Button("Remove") { removeReferenceImage() }
                        .controlSize(.small)
                        .disabled(busy)
                        .help("Remove the reference image from the prompt")
                }
            }
            if referenceImageLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Preparing reference image…").appFont(.caption).foregroundStyle(.secondary)
                }
            } else if let image = referenceImage {
                HStack(alignment: .top, spacing: 10) {
                    if let nsImage = NSImage(data: image.data) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.14)))
                            .accessibilityLabel("Reference image preview")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(image.originalName ?? "Reference image")
                            .appFont(.caption, weight: .semibold)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(image.summary)
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let warning = referenceImageTransportWarning {
                            Label(warning, systemImage: "exclamationmark.triangle.fill")
                                .appFont(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(adaptMode
                                 ? "Sent to the AI with your change request to review the current app and apply visual or layout changes — drag & drop or ⌘V also works."
                                 : "Sent to the AI as visual reference with your prompt\(referenceAnalysisSummary == nil ? "" : " and the reference app analysis") — drag & drop or ⌘V also works.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text(adaptMode
                     ? "Drag & drop a screenshot of the current app here, or press ⌘V. PNG, JPEG, HEIC and WebP are supported; images are resized to max 1568 px before sending. Leave the change request empty to apply the default visual-polish prompt, or type exactly what to adjust (for example “Make the cards more compact and improve contrast in dark mode”)."
                     : "Drag & drop a screenshot or mockup here, or press ⌘V. PNG, JPEG, HEIC and WebP are supported; images are resized to max 1568 px before sending. Works together with Inspect Reference App below.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let referenceImageError {
                Label(referenceImageError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            referenceDropTargeted ? appAccent.opacity(0.10) : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    referenceDropTargeted ? appAccent : Color.primary.opacity(0.10),
                    style: StrokeStyle(lineWidth: referenceDropTargeted ? 2 : 1, dash: referenceDropTargeted ? [] : [4, 3])
                )
        )
        .onDrop(of: [UTType.fileURL.identifier, UTType.image.identifier], isTargeted: $referenceDropTargeted) { providers in
            handleReferenceProviders(providers)
            return true
        }
        .onPasteCommand(of: [UTType.image, UTType.fileURL]) { providers in
            handleReferenceProviders(providers)
        }
        .help(adaptMode
              ? "Reference screenshot for Edit with AI: attach, drag & drop or paste a screenshot of the running app so the AI can inspect it and apply your requested layout and visual changes while keeping existing features."
              : "Reference image for Vision-to-SwiftUI: attach, drag & drop or paste a screenshot so the AI can analyze its layout, palette, typography and components and generate a similar SwiftUI app. It can be combined with Inspect Reference App binary analysis.")
    }

    private func choosePromptFile() {
        let panel = NSOpenPanel()
        panel.title = adaptMode ? "Load Change Prompt" : "Load App Prompt"
        panel.message = "Choose a .txt or Markdown (.md) prompt file. Markdown formatting is removed before the prompt is used."
        panel.prompt = "Load Prompt"
        var types: [UTType] = [.plainText]
        for ext in ["md", "markdown"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            loadPromptFile(from: url)
        }
    }

    private func loadPromptFile(from url: URL) {
        do {
            let loaded = try PromptFileLoader.load(from: url)
            prompt = loaded.text
            promptFileError = nil
            promptFileNotice = loaded.wasMarkdown
                ? "Loaded \(loaded.fileName) — Markdown formatting removed."
                : "Loaded \(loaded.fileName)."
            focusedField = .prompt
        } catch {
            promptFileError = error.localizedDescription
            promptFileNotice = nil
        }
    }

    private func chooseReferenceImage() {
        let panel = NSOpenPanel()
        panel.title = adaptMode ? "Attach Current App Screenshot" : "Attach Reference Image"
        panel.message = adaptMode ? "Choose a screenshot of the running app (PNG, JPEG, HEIC or WebP)" : "Choose a screenshot, UI mockup or wireframe (PNG, JPEG, HEIC or WebP)"
        panel.prompt = "Attach"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            loadReferenceImage(from: url)
        }
    }

    private func loadReferenceImage(from url: URL) {
        referenceImageError = nil
        referenceImageLoading = true
        let name = url.lastPathComponent
        Task { @MainActor in
            do {
                let attachment = try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: url)
                    return try ReferenceImageAttachment.normalized(from: data, originalName: name)
                }.value
                referenceImage = attachment
                referenceImageLoading = false
                errorMessage = nil
                appendAgentOutput("Reference image attached: \(attachment.summary).")
            } catch {
                referenceImageLoading = false
                referenceImageError = error.localizedDescription
                appendAgentOutput("Reference image not attached: \(error.localizedDescription)")
            }
        }
    }

    private func loadReferenceImage(data: Data, name: String) {
        referenceImageError = nil
        referenceImageLoading = true
        Task { @MainActor in
            do {
                let attachment = try await Task.detached(priority: .userInitiated) {
                    try ReferenceImageAttachment.normalized(from: data, originalName: name)
                }.value
                referenceImage = attachment
                referenceImageLoading = false
                errorMessage = nil
                appendAgentOutput("Reference image attached: \(attachment.summary).")
            } catch {
                referenceImageLoading = false
                referenceImageError = error.localizedDescription
                appendAgentOutput("Reference image not attached: \(error.localizedDescription)")
            }
        }
    }

    private func handleReferenceProviders(_ providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    var url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let nsURL = item as? NSURL {
                        url = nsURL as URL
                    } else if let direct = item as? URL {
                        url = direct
                    } else if let path = item as? String {
                        url = URL(fileURLWithPath: path)
                    }
                    guard let url else { return }
                    Task { @MainActor in self.loadReferenceImage(from: url) }
                }
                return
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in self.loadReferenceImage(data: data, name: "Pasted image") }
                }
                return
            }
        }
        referenceImageError = "No supported image was found in the drop or pasteboard. Use PNG, JPEG, HEIC or WebP."
    }

    private func removeReferenceImage() {
        referenceImage = nil
        referenceImageError = nil
        referenceDropTargeted = false
        appendAgentOutput("Reference image removed.")
        errorMessage = nil
    }

    private func insertMention(_ token: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        prompt = trimmed.isEmpty ? token + " " : trimmed + " " + token + " "
        errorMessage = nil
        focusedField = .prompt
    }

    private var draftMCPServers: [ProjectDraft.MCPServerSnapshot] {
        var servers = MCPStore.enabledServers()
        for mentioned in MCPStore.mentionedServers(in: trimmedPrompt).servers where !servers.contains(where: { $0.id == mentioned.id }) {
            servers.append(mentioned)
        }
        return servers.map { server in
            let safeEnv = server.draftSafeEnvironment
            return ProjectDraft.MCPServerSnapshot(
                id: server.id,
                name: server.name,
                url: server.url,
                enabled: server.enabled,
                builtIn: server.builtIn,
                transport: server.transport.rawValue,
                command: server.isStdio ? server.command : nil,
                arguments: server.isStdio ? server.arguments : nil,
                environment: safeEnv.isEmpty ? nil : safeEnv
            )
        }
    }

    private var activeMCPSummary: String {
        if projectAgentOverrides.mcpEnabled == false {
            return "MCP use is off for this project — turn it on in Project MCP & Skills or reset to global."
        }
        let mentioned = MCPStore.mentionedServers(in: trimmedPrompt)
        let allowedMentions = mentioned.servers.filter { projectAgentOverrides.mcpServers[$0.id] != false }
        let blockedMentions = mentioned.servers.filter { projectAgentOverrides.mcpServers[$0.id] == false }
        var parts: [String] = []
        if !allowedMentions.isEmpty {
            parts.append("mentioned: " + allowedMentions.map(\.name).joined(separator: ", "))
        }
        if !blockedMentions.isEmpty {
            parts.append("off for this project: " + blockedMentions.map(\.name).joined(separator: ", "))
        }
        if !mentioned.unknown.isEmpty {
            parts.append("unknown mention: " + mentioned.unknown.map { "@mcp:\($0)" }.joined(separator: ", "))
        }
        if !parts.isEmpty {
            return "MCP servers used: " + parts.joined(separator: " · ") + "."
        }
        if !effectiveMCPEnabled {
            return "MCP use is off for this project — open Project MCP & Skills or mention @mcp:server-id."
        }
        let enabled = effectiveMCPServers.filter { $0.enabled && $0.hasEndpoint }
        if enabled.isEmpty {
            return "No MCP servers enabled for this project — open Project MCP & Skills or mention @mcp:server-id."
        }
        return "MCP servers: " + enabled.map(\.name).joined(separator: ", ") + " (mention @mcp:server-id to choose)."
    }

    private var activeSkillSummary: String {
        let active = activeSkills
        if active.isEmpty {
            return "No skills active for this project — open Project MCP & Skills or type /skill-id."
        }
        let invokedTokens = SkillsStore.invocationTokens(in: trimmedPrompt)
        let names = active.map { skill -> String in
            let isInvoked = invokedTokens.contains(where: { SkillsStore.matchesInvocation(skill, token: $0) })
            return isInvoked ? "\(skill.name) (invoked)" : skill.name
        }
        return "Active skills: " + names.joined(separator: ", ")
    }

    private var promptProfilePickerRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "cpu")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                Text("Provider & model for this prompt")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
            }
            if promptAgentChoices.isEmpty {
                Text("No saved choices — open AI Settings and Save one, or enable an External Agent in Settings → External Agents.")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("Provider & model for this prompt", selection: profileSelectionBinding) {
                    ForEach(promptAgentChoices.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) { choice in
                        Text(choice.displayName).tag(choice.id)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 460, alignment: .leading)
                .help("Choose which saved provider/model or enabled External Agent this prompt uses. Nothing is routed automatically.")
            }
        }
        .animation(.easeInOut(duration: 0.18), value: promptAgentChoices)
        .alert("No tokens saved for \(freeTokenAlertProfileName)", isPresented: $showFreeTokenAlert) {
            Button("Open AI Settings") { AppWindows.showSettings(tab: .ai) }
            Button("OK", role: .cancel) {}
        } message: {
            Text("You selected a free-tier provider/model, but no API token is saved for \(freeTokenAlertProfileName). Add its API key in AI Settings (or All Providers & API Keys) and press Save. This prompt cannot run until a token is available.")
        }
        .sheet(isPresented: $showingTierSwitch) {
            if let tierSwitchPrompt {
                TierSwitchSheet(prompt: tierSwitchPrompt, selection: $tierSwitchSelection, onCancel: {
                    resolveTierSwitch(nil)
                }, onConfirm: { profile in
                    resolveTierSwitch(profile)
                })
            }
        }
        .onChange(of: showingTierSwitch) { _, showing in
            if !showing, tierSwitchContinuation != nil {
                resolveTierSwitch(nil)
            }
        }
    }

    @MainActor private func requestTierSwitch(_ prompt: TierSwitchPrompt) async -> AIProfile? {
        await withCheckedContinuation { continuation in
            tierSwitchContinuation = continuation
            tierSwitchPrompt = prompt
            tierSwitchSelection = prompt.options.first?.id
            showingTierSwitch = true
        }
    }

    private func resolveTierSwitch(_ profile: AIProfile?) {
        guard let continuation = tierSwitchContinuation else {
            showingTierSwitch = false
            return
        }
        tierSwitchContinuation = nil
        showingTierSwitch = false
        tierSwitchPrompt = nil
        tierSwitchSelection = nil
        continuation.resume(returning: profile)
    }

    private var aiTitle: String {
        if let agent = selectedExternalAgent {
            return "External Agent · \(agent.trimmedName)" + (agent.trimmedModelOverride.isEmpty ? "" : " · \(agent.trimmedModelOverride)")
        }
        if aiReady { return "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" }
        return "AI provider not ready"
    }

    private var aiDetail: String {
        if let agent = selectedExternalAgent {
            return "\(agent.transport.displayName) · \(agent.endpointSummary) · selected explicitly for this prompt — no routing or fallback."
        }
        if let issue = aiSettings.validationError(token: aiKey) {
            return issue + " Open AI Settings to choose a provider, model and key."
        }
        if usingAI && adaptMode {
            return "Only the new or changed Swift files are returned and written; the existing app concept and features stay intact."
        }
        if usingAI {
            return "The agent will write App/ContentView plus separate Models, Views, Components and Store files using modern iOS 18 SwiftUI."
        }
        return adaptMode ? "Describe a change to update the loaded app, or leave empty to only replace its icon below. Tokens stay in a protected file." : "Enter an idea to generate a multi-file app, or leave empty for the starter. Tokens stay in a protected file."
    }


    private var deviceSupportExplanation: String {
        switch devices {
        case .phone: return "Runs on every iPhone, including the foldable iPhone Duo screen — one adaptive layout."
        case .pad: return "Designed for iPad, including Split View and Stage Manager windows."
        default: return "One universal app that looks native on both iPhone (including iPhone Duo) and iPad."
        }
    }

    private var targetPanel: some View {
        panel("Target", icon: "iphone.and.ipad") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Device support")
                Picker("Device support", selection: $devices) {
                    Text("iPhone & iPhone Duo").tag(ProjectDeviceSupport.phone)
                    Text("iPad").tag(ProjectDeviceSupport.pad)
                    Text("iPhone & iPad").tag(ProjectDeviceSupport.universal)
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .help("Device families the generated app supports: iPhone, iPad or both (universal). Sets TARGETED_DEVICE_FAMILY in the project.")
                Text(deviceSupportExplanation)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if experiencePolicy.showsNewProjectMinimumAndVersion {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Minimum iOS")
                        TextField("18.0", text: $minimum)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 108)
                            .accessibilityLabel("Minimum iOS version")
                            .focused($focusedField, equals: .minimum)
                            .help("Lowest iOS version the app supports — passed to Xcode as IPHONEOS_DEPLOYMENT_TARGET (default 18.0).")
                    }
                    Text("The oldest iOS version the app runs on. Keep 18.0 unless you need older devices — a lower number works on more iPhones and iPads.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 5)
                    Spacer(minLength: 0)
                }

                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Initial version")
                        TextField("0.1.0", text: $initialVersion)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 108)
                            .accessibilityLabel("Initial app version")
                            .focused($focusedField, equals: .version)
                            .help("Initial version written to project.yml as MARKETING_VERSION (e.g. 0.1.0, 0.5.0 or 1.0.0). The build number starts at 1.")
                    }
                    Menu("Presets") {
                        Button("0.1.0") { initialVersion = "0.1.0" }
                        Button("0.5.0") { initialVersion = "0.5.0" }
                        Button("1.0.0") { initialVersion = "1.0.0" }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .controlSize(.small)
                    .padding(.bottom, 5)
                    .help("Quick version presets — 0.1.0, 0.5.0 or 1.0.0")
                    Text("The app version number people see. The build number starts at 1; you can bump it in Build & Install just before archiving or uploading to TestFlight.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 5)
                    Spacer(minLength: 0)
                }
                }

                if experiencePolicy.showsAppCategories {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("App categories")
                    Menu {
                        ForEach(AppCategory.allCases) { category in
                            Button {
                                toggleAppCategory(category)
                            } label: {
                                Label(category.displayName, systemImage: selectedAppCategories.contains(category.rawValue) ? "checkmark" : "")
                            }
                        }
                        Divider()
                        Button("Clear Categories") { clearAppCategories() }
                            .disabled(selectedAppCategories.isEmpty)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "tag")
                                .foregroundStyle(.secondary)
                            Text(appCategorySummary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: 360, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Optional App Store categories for this app. Click to select or deselect categories; the selection (including none) is saved in settings.sqlite3 and the .iosproject draft.")
                    Text("Optional App Store categories. Select any that fit — or leave none; your selection is saved with the project in the database and the .iosproject draft.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
            }
        }
    }

    private func refreshFrameworkRequirements() async {
        let frameworkID = effectiveFrameworkID
        let minimum = previewMinimum
        frameworkRequirementLoading = true
        let report = await Task.detached(priority: .userInitiated) {
            FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: minimum)
        }.value
        guard !Task.isCancelled, effectiveFrameworkID == frameworkID, previewMinimum == minimum else { return }
        frameworkRequirementReport = report
        frameworkRequirementLoading = false
    }

    private func syncFrameworkPermissions() {
        let required = Set(FrameworkSupport.requiredPermissions(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs)))
        let removed = frameworkAutoPermissions.subtracting(required)
        if !removed.isEmpty { selectedPermissions.subtract(removed) }
        if !required.isEmpty { selectedPermissions.formUnion(required) }
        frameworkAutoPermissions = required
        if adaptMode, let adapted = adaptedProject, let stored = ProjectFileStore.project(folder: adapted.folder) {
            _ = SettingsDatabase.updateProjectFramework(projectID: stored.id, frameworkPluginID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs).sorted(), iphoneDuo: effectiveIPhoneDuo)
        }
    }

    private func writeFoldableWebFilesIfMissing(folder: URL, appName: String) {
        let fm = FileManager.default
        let wwwCandidates = [
            folder.appendingPathComponent("\(appName)/www", isDirectory: true),
            folder.appendingPathComponent("www", isDirectory: true)
        ]
        guard let www = wwwCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return }
        let files = FrameworkScaffold.starterWebFiles(appName: appName, frameworkID: FrameworkSupport.capacitorID, iphoneDuo: true)
            .filter { $0.path.hasSuffix("foldable.css") || $0.path.hasSuffix("foldable.js") }
        for file in files {
            let target = www.appendingPathComponent((file.path as NSString).lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? file.contents.write(to: target, atomically: true, encoding: .utf8)
            }
        }
    }

    private func frameworkInstallRemedy(_ remedy: FrameworkRequirement.Remedy) {
        frameworkInstalling = true
        frameworkInstallLog = []
        FrameworkRequirements.runInstall(remedy, onOutput: { line in
            frameworkInstallLog.append(line)
        }, completion: { success in
            frameworkInstalling = false
            if success { frameworkCheckRevision += 1 }
        })
    }

    @ViewBuilder
    private var frameworksPanel: some View {
        if experiencePolicy.isAdvanced && (!enabledFrameworkPlugins.isEmpty || effectiveFrameworkID != nil) {
            panel("Framework", icon: "square.stack.3d.up.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    if adaptMode, adaptedProject != nil {
                        if let plugin = currentFramework {
                            Label("Existing project uses \(plugin.name) — the framework cannot be changed for an existing project. Device plugins can be updated below.", systemImage: plugin.iconName)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label("Existing project uses SwiftUI (Native). Framework plugins can be chosen for new projects only; native projects stay SwiftUI.", systemImage: "swift")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Picker("Framework", selection: Binding(
                            get: { frameworkPluginID ?? "__native__" },
                            set: { newValue in
                                let picked = newValue == "__native__" ? nil : newValue
                                frameworkPluginID = picked
                                selectedDevicePluginIDs = []
                                frameworkAutoPermissions = []
                                frameworkInstallLog = []
                                if let picked, FrameworkSupport.isWebFramework(picked) {
                                    // SwiftUI-only options do not apply to web framework apps.
                                    selectedCapabilities = []
                                    selectedPackages = []
                                    includeTests = false
                                    lottieFiles = []
                                    lottieError = nil
                                }
                                syncFrameworkPermissions()
                            }
                        )) {
                            Text("SwiftUI (Native)").tag("__native__")
                            ForEach(enabledFrameworkPlugins) { plugin in
                                Text(plugin.name).tag(plugin.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 360, alignment: .leading)
                        .help("Choose SwiftUI (Native) or an enabled framework plugin from Settings → Frameworks (Advanced). Framework plugins are off by default.")
                    }

                    if let plugin = currentFramework {
                        Text(plugin.summary)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        // Requirement check for the chosen framework
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if frameworkRequirementLoading || frameworkRequirementReport.frameworkID != effectiveFrameworkID {
                                    ProgressView().controlSize(.mini)
                                    Text("Checking requirements…")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: frameworkReportReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(frameworkReportReady ? Color.green : Color.orange)
                                        .appFont(.caption)
                                    Text(frameworkReportReady ? "Requirements OK" : "Requirements not met")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(frameworkReportReady ? Color.green : Color.orange)
                                }
                                Spacer(minLength: 4)
                                Button("Recheck") { frameworkCheckRevision += 1 }
                                    .controlSize(.small)
                                    .help("Re-run the requirement checks for \(plugin.name).")
                                Button("Doctor…") { AppWindows.showSettings(tab: .tools) }
                                    .controlSize(.small)
                                    .help("Open Settings → Tools → Doctor & diagnostics")
                            }
                            if frameworkRequirementLoading || frameworkRequirementReport.frameworkID != effectiveFrameworkID {
                                Text("Running Node.js, npm and Xcode checks in the background — the window stays responsive.")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(frameworkRequirementReport.frameworkID == effectiveFrameworkID ? frameworkRequirementReport.items : []) { item in
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: item.satisfied ? "checkmark.circle" : "exclamationmark.circle")
                                        .foregroundStyle(item.satisfied ? Color.green : Color.orange)
                                        .appFont(.caption2)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(item.title): \(item.detail)")
                                            .appFont(.caption2)
                                        if let remedy = item.remedy, !item.satisfied {
                                            Text(remedyDetailText(remedy))
                                                .appFont(.caption2)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if let remedy = item.remedy, !item.satisfied {
                                        Button(remedy.buttonTitle) { frameworkInstallRemedy(remedy) }
                                            .controlSize(.small)
                                            .disabled(frameworkInstalling)
                                    }
                                }
                            }
                            if frameworkInstalling || !frameworkInstallLog.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("Install output").appFont(.caption2, weight: .semibold)
                                        Spacer()
                                        if frameworkInstalling { ProgressView().controlSize(.mini) }
                                        Button("Clear") { frameworkInstallLog = []; frameworkInstalling = false }
                                            .controlSize(.mini)
                                    }
                                    ForEach(Array(frameworkInstallLog.suffix(10).enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .appFont(.caption2, design: .monospaced)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                .padding(7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((frameworkReportReady ? Color.green : Color.orange).opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder((frameworkReportReady ? Color.green : Color.orange).opacity(0.20)))

                        if frameworkNeedsSelectionFromSettings && !adaptMode {
                            Label("This framework is not enabled in Settings → Frameworks. Enable it in Advanced settings or pick SwiftUI.", systemImage: "exclamationmark.triangle")
                                .appFont(.caption2)
                                .foregroundStyle(.orange)
                        }

                        if plugin.id == FrameworkSupport.capacitorID {
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(isOn: Binding(get: { iphoneDuoEnabled }, set: { iphoneDuoEnabled = $0 })) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("iPhone Duo foldable support").appFont(.caption, weight: .semibold)
                                        Text("@erkamyaman/capacitor-foldable 9 · FoldableBridgeViewController · foldable.css + foldable.js")
                                            .appFont(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .help("Adds the @erkamyaman/capacitor-foldable npm plugin, fold-aware native bridge and www/foldable.css + www/foldable.js. Build with Xcode 27.1+ for the full iPhone Duo display.")
                                Text("Adds the open-source @erkamyaman/capacitor-foldable plugin to package.json, replaces the thin native bridge with FoldableBridgeViewController, and ships www/foldable.css + www/foldable.js. The coding agent is told to use --fold-* variables and fold-state APIs for iPhone Duo (both orientations) while keeping a responsive flat layout for every iPhone. Requires iOS 27.1 for fold state; build with Xcode 27.1+ for the full display.")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.07)))
                        } else if plugin.isWebFramework {
                            Label("iPhone Duo foldable support uses @erkamyaman/capacitor-foldable — choose Capacitor 9 to enable it.", systemImage: "rectangle.split.2x1")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // Native Device Plugins picker (styled like PermissionPickerView)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text("Native Device Plugins").appFont(.caption, weight: .semibold)
                                Text(devicePluginSummary).appFont(.caption2).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                if !selectedDevicePluginIDs.isEmpty {
                                    Button("Clear") {
                                        selectedDevicePluginIDs = []
                                        syncFrameworkPermissions()
                                    }
                                    .controlSize(.small)
                                    .help("Clear the checked native device plugins")
                                }
                            }
                            Text(devicePluginHelpText)
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 5) {
                                ForEach(currentDevicePlugins) { device in
                                    Toggle(isOn: Binding(
                                        get: { selectedDevicePluginIDs.contains(device.id) },
                                        set: { on in
                                            if on { selectedDevicePluginIDs.insert(device.id) } else { selectedDevicePluginIDs.remove(device.id) }
                                            syncFrameworkPermissions()
                                        }
                                    )) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(device.name).appFont(.caption2, weight: .semibold)
                                            Text(devicePackageLabel(device))
                                                .appFont(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                    .help(device.summary + (device.requiredPermissions.isEmpty ? "" : " Adds Info.plist keys automatically: " + device.requiredPermissions.flatMap(\.infoPlistKeys).joined(separator: ", ")))
                                }
                            }
                            .padding(8)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            if !selectedDevicePluginIDs.isEmpty {
                                let keys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
                                Text(keys.isEmpty ? "Info.plist: no usage-description keys are required for the selected plugins (notifications ask permission at runtime)." : "Info.plist keys added automatically: \(keys.joined(separator: ", ")).")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(plugin.isWebFramework ? "The coding agent builds all UI in \(FrameworkSupport.webRoot(for: plugin.id))/ (index.html, styles.css, app.js) and uses only these native plugins. Checked plugins are saved per app in the project database and .iosproject draft." : "")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var devicePluginSummary: String {
        selectedDevicePluginIDs.isEmpty ? "None selected" : "\(selectedDevicePluginIDs.count) selected"
    }

    private var devicePluginHelpText: String {
        if currentFramework?.id == FrameworkSupport.webviewID {
            return "Check the lightweight Swift bridge handlers this app needs. WebViewBridge.swift implements only the checked handlers via window.webkit.messageHandlers.nativeBridge.postMessage({...})."
        }
        if currentFramework?.id == FrameworkSupport.tauriID {
            return "Check the official Tauri v2 plugins this app needs. Each checked plugin adds its Rust crate to src-tauri/Cargo.toml, its permissions to src-tauri/capabilities/default.json, and the required Info.plist privacy keys to the project — automatically."
        }
        return "Check the official @capacitor/* plugins this app needs. Their npm packages and SPM products are added to package.json/project.yml, synced by npx cap sync ios, and required Info.plist privacy keys are added automatically."
    }

    /// Short label under each device plugin: the npm package for Capacitor,
    /// the Rust crate for Tauri, or the built-in Swift handler for WebView.
    private func devicePackageLabel(_ device: FrameworkDevicePlugin) -> String {
        switch currentFramework?.id {
        case FrameworkSupport.tauriID:
            return device.rustCrate.map { "Rust · \($0)" } ?? "Built-in Rust handler"
        case FrameworkSupport.capacitorID:
            return device.npmPackage.map { "@capacitor · \($0)" } ?? "Built-in Swift handler"
        default:
            return device.npmPackage.map { $0 } ?? "Built-in Swift handler"
        }
    }

    private func remedyDetailText(_ remedy: FrameworkRequirement.Remedy) -> String {
        switch remedy {
        case .installManagedNode:
            return "Install a private Node.js 24+ runtime in ~/Library/Application Support/iOS Build Assistant/Frameworks/node (no admin, easy to remove)."
        case .installManagedRust:
            return "Install a private Rust toolchain (Rust, Cargo, the iOS targets and tauri-cli) in ~/Library/Application Support/iOS Build Assistant/Frameworks/rust (no admin, easy to remove)."
        case .openURL(let url):
            return url.hasPrefix("itmsapps") ? "Update or install Xcode from the App Store." : "Open \(url) for the official installer."
        }
    }

    private var spmPackagesPanel: some View {
        panel("Swift Packages (SPM)", icon: "shippingbox") {
            Text(selectedPackages.isEmpty ? "0 packages selected — add third-party Swift libraries only if you need them. SPM = Swift Package Manager." : "\(selectedPackages.count) package\(selectedPackages.count == 1 ? "" : "s") selected — added to project.yml and compiled into the app.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup(isExpanded: $packagesExpanded) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Add Swift Package Manager dependencies to project.yml (packages: and the app target dependencies:) before XcodeGen runs. Curated presets cover common Swift/iOS libraries; the AI agent can also request validated packages with ===PACKAGE: <https-github-url> | <version> | <product>=== declarations, logged in Agent output.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(SwiftPackageDependency.curated) { pkg in
                        Toggle(isOn: packageBinding(pkg)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(pkg.name) · \(pkg.productName) · from \(pkg.fromVersion)")
                                    .appFont(.caption, weight: .semibold)
                                Text(pkg.summary)
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .help("\(pkg.url) — written as package \(pkg.name) with product \(pkg.productName) from \(pkg.fromVersion)")
                    }
                    if lottiePackageSelected {
                        Divider().opacity(0.5)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles.rectangle.stack.fill")
                                    .foregroundStyle(appAccent)
                                Text("Lottie animations")
                                    .appFont(.caption, weight: .semibold)
                                Spacer(minLength: 4)
                                Text(lottieFiles.isEmpty ? "None uploaded" : "\(lottieFiles.count) uploaded")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("Upload .json Lottie animations or .lottie dotLottie archives. Files are bundled in Resources/Lottie, added to the AI prompt and displayed with the Lottie SPM package.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button { chooseLottieFiles() } label: {
                                    Label("Upload Lottie File…", systemImage: "square.and.arrow.up")
                                }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(busy || lottieFiles.count >= LottieAnimationUpload.maxFiles)
                                .help("Choose a Lottie .json or .lottie animation to bundle in Resources/Lottie and use with the Lottie SPM package")
                                Text("Max \(LottieAnimationUpload.maxFiles) files · up to \(ByteCountFormatter.string(fromByteCount: Int64(LottieAnimationUpload.maxFileBytes), countStyle: .file)) each")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(lottieFiles) { file in
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: file.isDotLottie ? "shippingbox.fill" : "curlybraces.square.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(appAccent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.originalFileName)
                                            .appFont(.caption2, weight: .semibold)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text("\(file.resourcePath) · \(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))")
                                            .appFont(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 4)
                                    Button {
                                        lottiePreviewFile = file
                                    } label: {
                                        Image(systemName: "eye")
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                    .help("Preview this Lottie animation before building")
                                    .accessibilityLabel("Preview Lottie animation \(file.originalFileName)")
                                    Button {
                                        removeLottieFile(file)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                    .disabled(busy)
                                    .help("Remove this uploaded Lottie animation from the project")
                                    .accessibilityLabel("Remove Lottie animation \(file.originalFileName)")
                                }
                                .padding(5)
                                .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            if let lottieError {
                                Label(lottieError, systemImage: "exclamationmark.triangle.fill")
                                    .appFont(.caption2)
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !customPackages.isEmpty {
                        Divider().opacity(0.5)
                        ForEach(customPackages) { pkg in
                            HStack(alignment: .top, spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(pkg.name) · \(pkg.productName) · from \(pkg.fromVersion)")
                                        .appFont(.caption, weight: .semibold)
                                    Text(pkg.url)
                                        .appFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                Button("Remove") { removePackage(pkg) }
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Remove this custom Swift package from the selected list")
                            }
                        }
                    }
                    Divider().opacity(0.5)
                    Text("Add a custom Swift package (HTTPS github.com URL, semantic version, Swift product name)")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("https://github.com/owner/repo.git", text: $customPackageURL)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Swift package URL")
                    HStack(spacing: 6) {
                        TextField("From version (e.g. 1.2.3)", text: $customPackageVersion)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityLabel("Swift package from version")
                        TextField("Product (e.g. Lottie)", text: $customPackageProduct)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityLabel("Swift package product name")
                    }
                    HStack(spacing: 8) {
                        Button("Add Package") { addCustomPackage() }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(customPackageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || customPackageVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || customPackageProduct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Text("AI can request packages too; each one is validated (HTTPS GitHub URL + semantic version) and logged.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let packageError {
                        Text(packageError)
                            .appFont(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !selectedPackages.isEmpty {
                        Text("Selected: \(selectedPackages.map { "\($0.name) (\($0.productName))" }.joined(separator: ", "))")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(.secondary)
                    Text("Choose Swift packages")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Text(selectedPackages.isEmpty ? "None selected" : "\(selectedPackages.count) selected")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .help("Select curated SPM packages or add a custom GitHub package. Packages are written to project.yml and made available to the AI prompt; the AI can also request packages with validated ===PACKAGE:=== declarations.")
        }
    }

    private var customPackages: [SwiftPackageDependency] {
        let curatedNames = Set(SwiftPackageDependency.curated.map { $0.name.lowercased() })
        return selectedPackages.filter { !curatedNames.contains($0.name.lowercased()) }
    }

    private var appWorking: Bool {
        busy || adaptLoading || xcodegenBusy || iconGenerating || inspectingReference
    }

    private var lottiePackageSelected: Bool {
        selectedPackages.contains { $0.name.lowercased() == "lottie" || $0.productName.caseInsensitiveCompare("Lottie") == .orderedSame }
    }

    private var activeLottieFiles: [LottieAnimationUpload] {
        lottiePackageSelected ? lottieFiles : []
    }

    private func persistSelectedPackages() {
        SwiftPackageSelectionStore.save(selectedPackages)
        if autosaveReady && !adaptMode { scheduleAutosave(currentDraft) }
    }

    private func packageBinding(_ pkg: SwiftPackageDependency) -> Binding<Bool> {
        Binding(
            get: { selectedPackages.contains { $0.name.lowercased() == pkg.name.lowercased() } },
            set: { isOn in
                if isOn {
                    selectedPackages = SwiftPackageDependency.merged(selectedPackages + [pkg])
                } else {
                    selectedPackages.removeAll { $0.name.lowercased() == pkg.name.lowercased() }
                }
                packageError = nil
                persistSelectedPackages()
            }
        )
    }

    private func addCustomPackage() {
        let candidate = SwiftPackageDependency(
            name: SwiftPackageDependency.sanitizedPackageName(from: customPackageProduct),
            url: customPackageURL.trimmingCharacters(in: .whitespacesAndNewlines),
            fromVersion: customPackageVersion.trimmingCharacters(in: .whitespacesAndNewlines),
            productName: customPackageProduct.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if let issue = candidate.validationError {
            packageError = issue
            return
        }
        selectedPackages = SwiftPackageDependency.merged(selectedPackages + [candidate])
        customPackageURL = ""
        customPackageVersion = ""
        customPackageProduct = ""
        packageError = nil
        persistSelectedPackages()
    }

    private func removePackage(_ pkg: SwiftPackageDependency) {
        selectedPackages.removeAll { $0.name.lowercased() == pkg.name.lowercased() }
        if pkg.name.lowercased() == "lottie" && !lottieFiles.isEmpty {
            lottieError = "Uploaded Lottie animations stay in this draft and are included again when the Lottie package is re-selected."
        }
        packageError = nil
        persistSelectedPackages()
    }

    private func chooseLottieFiles() {
        let panel = NSOpenPanel()
        panel.title = "Upload Lottie Animation"
        panel.message = "Choose a Lottie .json or .lottie file to bundle in Resources/Lottie"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.json]
        if let lottieType = UTType(filenameExtension: "lottie") { types.append(lottieType) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK else { return }
        var imported = 0
        for url in panel.urls {
            do {
                let item = try LottieAnimationUpload.make(from: url, existing: lottieFiles)
                lottieFiles.removeAll { $0.originalFileName.caseInsensitiveCompare(item.originalFileName) == .orderedSame }
                if adaptMode, let project = adaptedProject {
                    let resources = project.sourceRoot.appendingPathComponent("Resources", isDirectory: true)
                    let written = try item.write(to: resources)
                    appendAgentOutput("Lottie animation updated and copied into the project folder for the iOS app: \(written.path) (resource name \"\(item.resourceName)\").")
                }
                lottieFiles.append(item)
                imported += 1
                lottieError = nil
            } catch {
                lottieError = error.localizedDescription
                break
            }
        }
        if imported > 0 {
            lottieError = nil
            if adaptMode {
                persistPermissionsToAdaptProject()
                if let project = adaptedProject { syncAdaptedProjectToDatabase(folder: project.folder) }
            } else if autosaveReady {
                scheduleAutosave(currentDraft)
            }
        }
    }

    private func removeLottieFile(_ file: LottieAnimationUpload) {
        lottieFiles.removeAll { $0.id == file.id }
        lottieError = nil
        if adaptMode, let project = adaptedProject {
            let target = project.sourceRoot.appendingPathComponent("Resources/Lottie", isDirectory: true).appendingPathComponent(file.fileName)
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.removeItem(at: target)
                appendAgentOutput("Lottie animation removed from the project folder: \(target.path)")
                syncAdaptedProjectToDatabase(folder: project.folder)
            }
            persistPermissionsToAdaptProject()
        } else if autosaveReady && !adaptMode {
            scheduleAutosave(currentDraft)
        }
    }

    /// Loads existing Lottie animations from an opened project's
    /// Resources/Lottie folder, falling back to files saved in its `.iosproject`
    /// draft when the folder is not materialized yet.
    private func loadLottieFilesFromProject(_ project: AdaptableProject, fallback: [LottieAnimationUpload]?) -> [LottieAnimationUpload] {
        let folder = project.sourceRoot.appendingPathComponent("Resources/Lottie", isDirectory: true)
        let fm = FileManager.default
        let entries = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { ["json", "lottie"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var loaded: [LottieAnimationUpload] = []
        for url in entries {
            if let item = try? LottieAnimationUpload.make(from: url, existing: loaded) {
                loaded.append(item)
            }
        }
        if loaded.isEmpty, let fallback, !fallback.isEmpty {
            return fallback
        }
        return loaded
    }

    /// Copies uploaded/updated Lottie animations into the opened project's
    /// `<sourceRoot>/Resources/Lottie/` folder so the iOS app bundles the latest
    /// file immediately. The coding-agent prompt lists these resources and the
    /// Lottie usage instructions; the file is also linked on the next XcodeGen
    /// run when the project is regenerated.
    @discardableResult
    private func syncLottieFilesToProject(_ project: AdaptableProject, files: [LottieAnimationUpload], announce: Bool = true) -> [String] {
        guard !files.isEmpty else { return [] }
        let resources = project.sourceRoot.appendingPathComponent("Resources", isDirectory: true)
        var written: [String] = []
        for file in files {
            do {
                let url = try file.write(to: resources)
                written.append(file.resourcePath)
                if announce {
                    appendAgentOutput("Lottie animation copied into the project folder for the iOS app: \(url.path) (resource name \"\(file.resourceName)\").")
                }
            } catch {
                lottieError = error.localizedDescription
                appendAgentOutput("Warning: could not copy Lottie animation \(file.fileName) into the project: \(error.localizedDescription)")
            }
        }
        return written
    }

    private var capabilitiesPanel: some View {
        panel("Capabilities & Permissions", icon: "square.stack.3d.up") {
            DisclosureGroup(isExpanded: $capabilitiesExpanded) {
                capabilitiesDetailContent
            } label: {
                capabilitiesDisclosureLabel
            }
            .help("Toggle Apple entitlements, WidgetKit/Live Activities extensions and privacy permissions. Selected capabilities are saved in the project draft and passed to the coding agent.")
        }
    }

    private var capabilitiesDisclosureLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.secondary)
            Text("Capabilities, services & privacy permissions")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(effectiveCapabilities.isEmpty ? "0 selected" : "\(effectiveCapabilities.count) selected")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var capabilitiesDetailContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Enable optional Apple services. Entitlements are written to <AppName>.entitlements and referenced from project.yml; required Info.plist keys, a WidgetKit extension target and starter files are generated automatically.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if adaptMode {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "wand.and.stars")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Text(adaptBaseDraft == nil && adaptedProject == nil
                         ? "Open an existing project to see its current capabilities. Tick additional capabilities to add them when you apply changes."
                         : "Existing capabilities are detected from the project and shown ticked. Tick additional capabilities to add them to entitlements, project.yml, extensions and Capabilities/ code when you apply changes; existing capabilities and code are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(columns: capabilityGridColumns, alignment: .leading, spacing: 5) {
                ForEach(AppleCapability.serviceCases) { capability in
                    capabilityToggle(capability, isOn: capabilityBinding(capability))
                }
            }

            Divider().opacity(0.6)

            Text("Privacy permissions (Info.plist usage descriptions)")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: capabilityGridColumns, alignment: .leading, spacing: 5) {
                ForEach(AppleCapability.privacyCases) { capability in
                    capabilityToggle(capability, isOn: privacyCapabilityBinding(capability))
                }
            }

            if !adaptMode && !effectiveExtraSigningCapabilitiesForPanel.isEmpty {
                extraSigningPanel
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "checkmark.shield")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("Device-signed capabilities such as iCloud, Push Notifications, HealthKit, Associated Domains and Widgets require a matching Apple Developer Team ID and provisioning profile when signing for a real device. Simulator builds work without a team.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }

    private var effectiveExtraSigningCapabilitiesForPanel: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    private var extraSigningPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "signature")
                    .foregroundStyle(.secondary)
                Text("Extra signing needed")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Toggle("Add extra signing", isOn: $extraSigningEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Add extra signing for iCloud and other device capabilities")
            }
            Text(extraSigningCapabilities.map(\.shortName).joined(separator: ", "))
                .appFont(.caption2)
                .foregroundStyle(.secondary)
            Text("Extra signing covers iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets and Live Activities. In-App Purchase / StoreKit and privacy permissions need no extra signing.")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if extraSigningEnabled {
                Text("These capabilities are written to the entitlements file (or add a signed WidgetKit extension) and kept for real-device builds. Choose the Apple Developer Team used for signing. Xcode's command line cannot create an iCloud container or App ID capability, so enable the capability (and iCloud container) once for the App ID in Xcode › Signing & Capabilities or the Apple Developer portal; then device builds sign with it instead of removing it.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if xcodeTeams.isEmpty {
                    TextField("Team ID (optional, Xcode default if blank)", text: $extraSigningTeam)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Extra signing Team ID")
                } else {
                    Picker("Team", selection: $extraSigningTeam) {
                        Text("Xcode default team").tag("")
                        ForEach(xcodeTeams) { team in
                            Text(team.menuTitle).tag(team.id)
                        }
                    }
                    .accessibilityLabel("Extra signing Team")
                }
            } else {
                Text("Standard signing only — iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets and Live Activities are skipped and the app builds on a device without extra signing or extensions.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func refreshSigningTeams() {
        DispatchQueue.global(qos: .userInitiated).async {
            let info = XcodeSigningReader.scan()
            DispatchQueue.main.async {
                xcodeTeams = info.teams
                if extraSigningTeam.isEmpty, let defaultTeam = info.defaultTeamID {
                    extraSigningTeam = defaultTeam
                }
            }
        }
    }

    private var capabilityGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 188), spacing: 6, alignment: .leading)]
    }

    private func capabilityToggle(_ capability: AppleCapability, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(capability.shortName, systemImage: capability.symbolName)
                .appFont(.caption)
                .lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .help(capability.subtitle + capabilityHelpSuffix(capability))
    }

    private func capabilityHelpSuffix(_ capability: AppleCapability) -> String {
        var parts: [String] = []
        if !capability.entitlementKeys.isEmpty {
            parts.append("Entitlements: " + capability.entitlementKeys.joined(separator: ", "))
        }
        if !capability.infoPlistKeys.isEmpty {
            parts.append("Info.plist: " + capability.infoPlistKeys.joined(separator: ", "))
        }
        if capability.requiresWidgetExtension {
            parts.append("Adds a WidgetKit app-extension target")
        }
        if capability.requiresTeamSigning {
            parts.append("Requires extra signing for real-device builds (Apple Developer Team / App ID entitlement or signed extension)")
        }
        return parts.isEmpty ? "" : "\n" + parts.joined(separator: " · ")
    }

    private func normalizedCapabilities(_ value: Set<AppleCapability>) -> Set<AppleCapability> {
        var result = value
        if result.contains(.liveActivities) { result.insert(.widgets) }
        if !result.contains(.widgets) { result.remove(.liveActivities) }
        return result
    }

    private func capabilityBinding(_ capability: AppleCapability) -> Binding<Bool> {
        Binding(get: {
            if capability == .healthKit {
                return selectedCapabilities.contains(.healthKit) || selectedPermissions.contains(.health)
            }
            return selectedCapabilities.contains(capability)
        }, set: { isOn in
            var updated = selectedCapabilities
            if isOn {
                updated.insert(capability)
                if capability == .liveActivities { updated.insert(.widgets) }
                if capability == .healthKit { selectedPermissions.insert(.health) }
                if capability.requiresExtraSigning { extraSigningEnabled = true }
            } else {
                updated.remove(capability)
                if capability == .widgets { updated.remove(.liveActivities) }
                if capability == .healthKit { selectedPermissions.remove(.health) }
            }
            let normalized = normalizedCapabilities(updated)
            selectedCapabilities = normalized
            handleCapabilitiesChanged(normalized)
        })
    }

    private func privacyCapabilityBinding(_ capability: AppleCapability) -> Binding<Bool> {
        Binding(get: {
            guard let permission = capability.associatedPermission else { return false }
            if permission == .locationWhenInUse {
                return selectedPermissions.contains(.locationWhenInUse) || selectedPermissions.contains(.locationAlways)
            }
            return selectedPermissions.contains(permission)
        }, set: { isOn in
            guard let permission = capability.associatedPermission else { return }
            if isOn {
                selectedPermissions.insert(permission)
            } else {
                selectedPermissions.remove(permission)
            }
        })
    }

    private var locationPanel: some View {
        panel("Save Location", icon: "folder") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Where should the new app folder live? Pick a parent folder; the app name is added automatically.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.secondary)
                    Text(displayPath(destination))
                        .appFont(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(destination.path)
                    Spacer(minLength: 6)
                    Button("Choose…") { chooseDestination() }
                        .controlSize(.small)
                        .help("Choose the folder where the new app folder and Xcode project will be created")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Folder that will be created").appFont(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(folderExists ? "Already exists" : "New folder")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(folderExists ? Color.red : Color.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((folderExists ? Color.red : Color.green).opacity(0.12), in: Capsule())
                    }
                    Text(displayPath(previewFolder))
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(folderExists ? Color.red : Color.primary.opacity(0.82))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(previewFolder.path)
                    Text(folderExists ? "That folder already exists — choose another parent folder so nothing is overwritten." : "This folder does not exist yet. It will contain \(previewName).xcodeproj and the SwiftUI source files.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var stepBar: some View {
        HStack(spacing: 6) {
            ForEach(Array(stepTitles.enumerated()), id: \.offset) { index, title in
                let stepChip = HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(index == currentStepIndex ? Color.accentColor : (index < currentStepIndex ? appAccent.opacity(0.22) : Color.primary.opacity(0.08)))
                            .frame(width: 20, height: 20)
                        if index < currentStepIndex {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9 * appFontScale, weight: .bold))
                                .foregroundStyle(appAccent)
                        } else {
                            Text("\(index + 1)")
                                .font(.system(size: 10 * appFontScale, weight: .bold))
                                .foregroundStyle(index == currentStepIndex ? Color.white : Color.secondary)
                        }
                    }
                    Text(title)
                        .appFont(.caption, weight: index == currentStepIndex ? .semibold : .regular)
                        .foregroundStyle(index == currentStepIndex ? Color.primary : Color.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(index == currentStepIndex ? appAccent.opacity(0.10) : Color.clear, in: Capsule())
                if adaptMode {
                    Button {
                        if let next = AdaptStep(rawValue: index) { adaptStep = next }
                    } label: {
                        stepChip
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || (index > 0 && adaptedProject == nil))
                    .help("Go to step \(index + 1) of \(stepTitles.count): \(title)\(index == 2 ? " — change the app icon" : "")")
                } else {
                    stepChip
                        .help("Step \(index + 1) of \(stepTitles.count): \(title)")
                }
                if index < stepTitles.count - 1 {
                    Rectangle()
                        .fill((index < currentStepIndex ? appAccent : Color.primary).opacity(index < currentStepIndex ? 0.30 : 0.10))
                        .frame(height: 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.018))
        .accessibilityElement(children: adaptMode ? .contain : .ignore)
        .accessibilityLabel("Step \(currentStepIndex + 1) of \(stepTitles.count): \(stepTitles[min(currentStepIndex, stepTitles.count - 1)])")
    }

    private func reviewRow(_ label: String, _ value: String, help: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 118, alignment: .leading)
            Text(value)
                .appFont(.callout)
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .help(help ?? value)
    }

    private func reviewNextStep(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.system(size: 10 * appFontScale, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).appFont(.caption, weight: .semibold)
                Text(detail)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var createReviewPanel: some View {
        panel("Review & create", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHAT WILL HAPPEN NEXT")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                    reviewNextStep("1", usingAI ? "AI writes your app" : "Your starter app is written", usingAI ? "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) creates the SwiftUI files from your prompt. Files are validated before saving." : "A clean SwiftUI starter is created with App, Models, Views, Components, Store and Resources folders.")
                    reviewNextStep("2", "Xcode project is generated", "XcodeGen creates \(previewName).xcodeproj with a shared scheme in \(displayPath(previewFolder)).")
                    reviewNextStep("3", "Build & Install opens", "Choose Simulator to test on this Mac with no Apple account or signing, or a real iPhone/iPad to install on your device.")
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
                Divider().opacity(0.5)
                reviewRow("App", "\(previewName) · \(previewBundleID)", help: "App name and bundle ID that will be written into project.yml")
                reviewRow("Version", "Version \(previewVersion) (build 1) · iOS \(previewMinimum)+ · \(devices.rawValue)", help: "Initial version, minimum iOS deployment target and supported device families")
                reviewRow("Capabilities", capabilitySummary, help: "Apple capabilities, services and privacy permissions written to the entitlements file, Info.plist and extension targets: \(capabilitySummary)")
                if effectiveExtraSigningEnabled {
                    reviewRow("Extra signing", "On — \(extraSigningCapabilities.map(\.shortName).sorted().joined(separator: ", ")) · Team \(extraSigningTeam.isEmpty ? "Xcode default" : extraSigningTeam)", help: "Entitlement-backed capabilities are written to the App ID / provisioning profile side of signing and kept for real-device builds. Enable each capability (and an iCloud container when using iCloud) for the App ID in Xcode Signing & Capabilities or the Apple Developer portal before building for a device.")
                } else if !extraSigningCapabilitiesForReview.isEmpty {
                    reviewRow("Extra signing", "Off — standard signing; extra capabilities skipped: \(extraSigningCapabilitiesForReview.map(\.shortName).sorted().joined(separator: ", "))", help: "Extra signing is off, so capabilities that need an Apple Developer entitlement are skipped and the app builds on a device without them.")
                }
                if referenceImage != nil {
                    reviewRow("Reference", referenceImageSummaryText, help: "The attached reference image is sent to the AI as multimodal image input together with the prompt. It can be combined with the Inspect Reference App binary analysis.")
                }
                reviewRow("Location", previewFolder.path, help: previewFolder.path)
                reviewRow("App icon", approvedIconPNG != nil ? "Custom AI or uploaded icon accepted — Light, Dark & Tinted iOS 26 appearance variants written as AppIcon-1024*.png" : (generateIcon ? "Icon generator on — choose Use icon or Keep current on the previous step" : "Standard app icon — bundled DefaultAppIcon.png (Light, Dark & Tinted iOS 26 appearances written as AppIcon-1024*.png)"), help: "The app icon that will be written into the project, including iOS 26 Light, Dark and Tinted (color) appearance variants")
                reviewRow("AI", usingAI ? "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" : "SwiftUI starter (no AI prompt)", help: "How the app code will be created")
                if usingAI {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("App idea prompt").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                        Text(generationPrompt)
                            .appFont(.caption)
                            .foregroundStyle(.primary.opacity(0.80))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                Text("Press \(usingAI ? "Create with AI" : "Create Project") to create the folder, write the SwiftUI files and generate \(previewName).xcodeproj. Use Back to change anything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var adaptReviewPanel: some View {
        panel("Review & apply", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                if let adapted = adaptedProject {
                    reviewRow("Project", "\(adapted.name) · \(adapted.folder.path)", help: adapted.folder.path)
                    let settingsSummary: String = {
                        var parts: [String] = []
                        if hasPendingPermissionChanges { parts.append("permissions: \(pendingPermissionKeys.map(\.displayName).joined(separator: ", "))") }
                        if hasPendingCapabilityChanges { parts.append("capabilities: \(pendingCapabilities.map(\.displayName).joined(separator: ", "))") }
                        return parts.joined(separator: "; ")
                    }()
                    reviewRow("Change",
                              trimmedPrompt.isEmpty
                                ? (referenceImage != nil
                                    ? ReferenceImageAttachment.adaptFallbackPrompt
                                    : (includeTests
                                        ? adaptUnitTestDefaultPrompt
                                        : (approvedIconPNG != nil ? "Icon-only update (no source changes)" : (hasPendingPermissionChanges || hasPendingCapabilityChanges ? "Settings update: \(settingsSummary)" : "No change selected"))))
                                : trimmedPrompt,
                              help: trimmedPrompt.isEmpty && referenceImage == nil && !includeTests ? "Only the app icon, capabilities and/or missing Info.plist permissions will be updated." : trimmedPrompt)
                    if referenceImage != nil {
                        reviewRow("Reference", referenceImageSummaryText, help: "The attached screenshot is sent to the AI as multimodal image input together with the change request so it can inspect the current app and apply visual or layout changes while preserving existing features.")
                    }
                    if includeTests {
                        reviewRow("Unit tests", "Swift Testing — 1–3 focused files in \(UnitTestSupport.testTargetName(for: adapted.name))/; bundle.unit-test target + scheme Test action ensured", help: "The agent writes @Suite/@Test/#expect tests for models and @Observable stores. project.yml gets a <AppName>Tests unit-test target so xcodebuild test (Run Tests in Build & Install) works without opening Xcode.")
                    }
                    reviewRow("AI", trimmedPrompt.isEmpty && referenceImage == nil && !includeTests ? (approvedIconPNG != nil ? "Not needed for an icon-only update" : (hasPendingPermissionChanges || hasPendingCapabilityChanges ? "Not needed for a settings update" : "Not needed")) : "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)", help: "The provider and model that will apply the change")
                    reviewRow("New icon", approvedIconPNG != nil ? "Replace the app icon with iOS 26 Light, Dark and Tinted variants (AppIcon-1024*.png + Contents.json)" : "Keep the current app icon", help: "The icon that will be used after applying")
                    reviewRow("Project file", "Overwritten automatically: \(displayPath(adapted.projectFileURL))", help: "After Apply Changes this .iosproject file is overwritten automatically. The original prompt, all earlier adaptation prompts and the new settings are kept.")
                    reviewRow("Safety", "Only new or changed Swift files are written. Overwritten files and the old icon are backed up under .iosbuildassistant-backups/<timestamp>/; XcodeGen refreshes the project or the change is rolled back.", help: "Backup and rollback behaviour")
                    if let adaptSuccess {
                        Label(adaptSuccess, systemImage: "checkmark.seal.fill")
                            .appFont(.callout, weight: .semibold)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Press Apply Changes to update the app and overwrite its project file. Use Back to edit the change or the icon first.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Load a project first on the Project step.")
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var adaptProjectPanel: some View {
        panel("Existing project", icon: "folder.badge.gearshape") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if !adaptHasGit && !initializingAdaptGit, let adapted = adaptedProject {
                        Button { initializeAdaptGit(adapted) } label: {
                            Label("Initialize Git Repository", systemImage: "arrow.triangle.branch")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("This project is not a local Git repository yet. Initialize one locally (no remote or credentials) and commit the current files.")
                    }
                    Button("Open Project…") { chooseAdaptProject() }
                        .controlSize(.small)
                        .disabled(busy || adaptLoading)
                        .help("Open a project from the SQLite database (or import an existing project from disk once)")
                    if adaptedProject != nil {
                        Button {
                            adaptStep = .icon
                            focusedField = nil
                            errorMessage = nil
                            adaptError = nil
                        } label: {
                            Label("Change App Icon…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || adaptLoading)
                        .help("Open the App icon step directly to upload an image, generate a replacement icon or reuse a saved icon — no change prompt needed. Press Apply Changes on the icon step to write iOS 26 Light, Dark and Tinted variants.")
                    }
                    if adaptLoading {
                        ProgressView().controlSize(.small)
                        Text("Reading project…").appFont(.caption).foregroundStyle(.secondary)
                    }
                }
                if let adaptError {
                    Label(adaptError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let adapted = adaptedProject {
                    HStack(alignment: .center, spacing: 10) {
                        adaptCurrentIconView(size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(adapted.name).appFont(.callout, weight: .semibold)
                            Text(adapted.bundleID)
                                .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("\(adapted.swiftFiles.count) Swift files · iOS \(adapted.minimum)+ · \(adapted.devices.rawValue)")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Loaded project: \(adapted.folder.path). Existing Swift files are sent to the agent so it can adapt them in place.")
                    Text(adapted.folder.path)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(adapted.folder.path)
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text.fill").appFont(.caption2).foregroundStyle(.secondary)
                        Text("Project file: \(displayPath(adapted.projectFileURL))")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help("After Apply Changes this .iosproject file is overwritten automatically and the project files are updated in settings.sqlite3 — the original prompt, all earlier adaptation prompts and the new settings are kept.")
                    Text("The existing app concept, screens and features are kept. The agent returns only new or changed complete files; repeat edits reuse a compact .iosbuildassistant/project-context.md digest; overwritten files are backed up in Application Support/iOS Build Assistant/Backups first. The project file is updated automatically with the new prompts and settings.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if revertibleBackup != nil {
                            Button { revertAdaptLastEdit() } label: {
                                Label("Revert Last AI Edit", systemImage: "arrow.uturn.backward.circle")
                            }
                            .controlSize(.small)
                            .disabled(busy)
                            .help("Restore the files changed by the last Edit with AI from its backup, remove files created by that edit and refresh the Xcode project.")
                            if let backup = revertibleBackup {
                                Text("Last backup: \(backup.id)")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button { timelinePresentation = AgentTimelinePresentation(folder: adapted.folder) } label: {
                            Label("Timeline…", systemImage: "clock.arrow.circlepath")
                        }
                        .controlSize(.small)
                        .disabled(busy)
                        .help("Open the checkpoint timeline: preview diffs, restore to an earlier checkpoint (code, .iosproject and transcript) or fork a prompt")
                    }
                } else if !adaptLoading && adaptError == nil {
                    Text("Load an existing project, then describe what to add or change — for example “Add a Leaderboard screen” — or use Change App Icon… to generate or upload a replacement icon. Apps created here and Xcode projects with App/ContentView.swift are supported.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    
        .sheet(isPresented: $showingAdaptPicker) {
            ProjectPickerSheet(
                title: "Open Project from Database",
                subtitle: "Existing projects are loaded from settings.sqlite3, not from project files on disk",
                onOpen: { stored in
                    showingAdaptPicker = false
                    loadAdaptProjectFromDatabase(id: stored.id)
                },
                onImport: {
                    showingAdaptPicker = false
                    importAdaptProjectFromDisk()
                },
                onClose: { showingAdaptPicker = false }
            )
        }
}

    @ViewBuilder private func adaptCurrentIconView(size: CGFloat) -> some View {
        if let data = adaptedProject?.currentIconData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                .help("Current app icon of the loaded project — generate and accept a replacement below to change it")
        } else {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(.primary.opacity(0.08))
                .frame(width: size, height: size)
                .overlay(Image(systemName: "app.dashed").foregroundStyle(.secondary))
                .help("No AppIcon-1024.png found yet — you can generate a replacement icon below")
        }
    }

    private var adaptIconPanel: some View {
        panel("App icon", icon: "photo.on.rectangle.angled") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    adaptCurrentIconView(size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current icon").appFont(.callout, weight: .semibold)
                        Text("Stays unchanged unless you generate or upload and accept a replacement. You can also change only the icon without a change prompt: open this Icon step directly with Change App Icon… on the Project step or by clicking Icon in the step bar.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider().opacity(0.6)
                Toggle("Generate a replacement icon with the free image generator", isOn: $generateIcon)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Use Pollinations to create a new 1024×1024 app icon for this existing project. Keyless uses the free Sana model (1 image per 45 s); a saved Pollinations API key uses Flux for closer prompt adherence. Nothing changes until you accept the preview and press Apply Changes.")
                if generateIcon && iconSource == .upload {
                    Label("Using an uploaded replacement icon", systemImage: "photo.badge.plus")
                        .appFont(.callout, weight: .semibold)
                    Text("\(iconPreviewDescription.isEmpty ? "Uploaded image" : iconPreviewDescription) — converted to a 1024×1024 opaque sRGB PNG (center-cropped, transparent pixels flattened to white) and accepted. Preview it on the right, then press Apply Changes to replace the project's icon with iOS 26 Light, Dark and Tinted appearance variants (AppIcon-1024*.png) and an updated Contents.json.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload another image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading)
                        .help("Replace the uploaded icon with another PNG, JPEG, HEIC, WebP or TIFF image — it is converted to the iOS 26+ icon specification automatically")
                        if iconUploading { ProgressView().controlSize(.mini) }
                        Button("Keep current icon") { generateIcon = false }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading)
                    }
                } else {
                    if generateIcon {
                        fieldLabel("New app icon description")
                        TextField("e.g. a bold golden trophy on a deep purple background, minimal, no text", text: $iconDescription, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(3...5)
                            .frame(minHeight: 60)
                            .accessibilityLabel("New app icon description")
                            .focused($focusedField, equals: .iconDescription)
                            .help("Describe the replacement icon — symbol, colours and mood, without text. The free generator produces a 1024×1024 opaque PNG.")
                        Text("Free image generator (Pollinations.ai). Keyless uses the free Sana model with a 45-second limit; save a Pollinations API key in Settings → AI to generate with Flux for much closer prompt adherence. Preview it on the right, choose Use icon, then press Apply Changes to replace the project's AppIcon-1024.png.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button { generateIconPreview() } label: {
                                Label(iconGenerating ? "Generating preview…" : (iconPreviewImage == nil ? "Preview icon" : "Generate another preview"), systemImage: iconPreviewImage == nil ? "eye" : "arrow.triangle.2.circlepath")
                            }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading || trimmedIconDescription.count < 3)
                            .help("Generate a replacement icon preview without changing the project; accept it with Use icon on the right.")
                            if iconGenerating { ProgressView().controlSize(.small) }
                        }
                        Divider().opacity(0.6).padding(.vertical, 2)
                    }
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload Icon Image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading)
                        .help("Choose a PNG, JPEG, HEIC, WebP or TIFF image as a replacement icon. It is center-cropped to 1024×1024, converted to an opaque sRGB iOS 26+ PNG, previewed on the right and accepted automatically; press Apply Changes to write Light, Dark and Tinted appearance variants.")
                    }
                    Text("Or upload your own replacement image (PNG, JPEG, HEIC, WebP, TIFF). It is converted to the iOS 26+ 1024×1024 opaque icon spec and Dark and Tinted variants are derived when applied. Nothing changes until you press Apply Changes.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var adaptPreviewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Project preview", systemImage: "doc.text")
                .appFont(.headline)
            if let adapted = adaptedProject {
                if let adaptSuccess {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(adaptSuccess, systemImage: "checkmark.seal.fill")
                            .appFont(.callout, weight: .semibold)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                        if !adaptResultChanged.isEmpty {
                            Text("Changed: " + adaptResultChanged.joined(separator: ", "))
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Next: open the app in Build & Install and run it on Simulator (no Apple account needed) or a real device.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button { openAdaptedInBuilder(adapted) } label: {
                                Label("1. Build & Test in Build & Install", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(adapted.xcodeProject == nil)
                            .help("Close this page and load the adapted project in Build & Install so you can build it")
                            Button { verifyAdaptWithTerminal() } label: {
                                Label("Verify with Terminal", systemImage: "checkmark.shield")
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(busy || !AgentTerminalSettings.isEnabled || adaptChangedSwiftPaths.isEmpty)
                            .help(AgentTerminalSettings.isEnabled
                                  ? "Run swiftc -parse on the changed Swift files, then an approved xcodebuild iOS Simulator build check through the Agent Terminal. Syntax or compiler errors are sent back to the AI for one correction turn."
                                  : "Agent Terminal is off — enable it in Settings → Terminal to verify changed Swift files with swiftc -parse.")
                            if !lastDiffs.isEmpty {
                                Button { showDiffSheet = true } label: {
                                    Label("View Diff", systemImage: "plus.forwardslash.minus")
                                }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("Show the line-by-line code diff for this AI edit")
                            }
                            Button { openPublishSheet(for: adapted) } label: {
                                Label("Push to GitHub…", systemImage: "arrow.up.to.line.circle")
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Publish this adapted project folder to a new or existing GitHub repository")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
                }
                if generateIcon && iconPreviewImage != nil {
                    iconPreviewPanel
                }
                HStack(alignment: .top, spacing: 16) {
                    adaptCurrentIconView(size: 88)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(adapted.name).appFont(.title3, weight: .bold).lineLimit(1).minimumScaleFactor(0.7)
                        Text(adapted.bundleID)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Divider().padding(.vertical, 2)
                        previewFact(icon: "iphone", text: "iOS \(adapted.minimum)+")
                        previewFact(icon: "square.grid.2x2", text: adapted.devices.rawValue)
                        previewFact(icon: "shippingbox", text: "Version \(adapted.version)")
                        previewFact(icon: "swift", text: "\(adapted.swiftFiles.count) Swift files")
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !agentOutput.isEmpty { agentOutputPanel }
                if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                    AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: busy)
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("Source files in this project").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(adapted.swiftFiles.prefix(22), id: \.path) { file in
                            HStack(spacing: 6) {
                                Image(systemName: "swift")
                                    .appFont(.caption2)
                                    .foregroundStyle(.orange)
                                Text(file.path)
                                    .font(.system(size: 11 * logFontScale, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.82))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        if adapted.swiftFiles.count > 22 {
                            Text("+ \(adapted.swiftFiles.count - 22) more files")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("These files are sent as context to the AI agent. It returns only new or changed files; every overwritten file is backed up first and XcodeGen refreshes the project.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nothing loaded yet").appFont(.title3, weight: .semibold)
                    Text("Open an existing project on the left to see its icon, settings and source files here. Then ask the agent for a change — for example “Add a Leaderboard screen with local high scores” — or generate a replacement icon.")
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var standardAppIconImage: NSImage? {
        guard let data = AppIconGenerator.defaultAppIconPNG(bundle: Bundle.main), let image = NSImage(data: data) else { return nil }
        return image
    }

    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Project preview", systemImage: "doc.text")
                .appFont(.headline)

            iconPreviewPanel

            HStack(alignment: .top, spacing: 18) {
                miniPhone
                VStack(alignment: .leading, spacing: 9) {
                    Text(previewName)
                        .appFont(.title3, weight: .bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(previewBundleID)
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Divider().padding(.vertical, 2)
                    previewFact(icon: "iphone", text: "iOS \(previewMinimum)+")
                    previewFact(icon: "square.grid.2x2", text: devices.rawValue)
                    previewFact(icon: "paintbrush", text: usingAI ? "AI multi-file app" : "SwiftUI starter")
                    previewFact(icon: "shippingbox", text: "Version \(previewVersion) (1)")
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !agentOutput.isEmpty {
                agentOutputPanel
            }
            if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: busy)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Files to create").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                Text(fileTree)
                    .font(.system(size: 11 * logFontScale, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.82))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                if usingAI {
                    Label("The agent will replace App/ContentView.swift and write more Swift files into Models/, Views/, Components/ and Store/.", systemImage: "sparkles")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            generatorStatus

            Text("The shared scheme opens in Build & Install automatically. Full Xcode is still required to compile the app.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var iconPreviewPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("App icon preview", systemImage: "app.badge")
                    .appFont(.callout, weight: .semibold)
                Spacer(minLength: 6)
                if iconGenerating {
                    ProgressView().controlSize(.small)
                    Text(iconUploading ? "Processing image…" : "Generating…").appFont(.caption).foregroundStyle(.secondary)
                } else if !generateIcon {
                    Text("Standard")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                } else if iconPreviewImage != nil {
                    Text(iconPreviewBadge)
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(iconChoice == .accepted ? Color.green : (iconChoice == .keepCurrent ? Color.secondary : Color.orange))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((iconChoice == .accepted ? Color.green : (iconChoice == .keepCurrent ? Color.secondary : Color.orange)).opacity(0.12), in: Capsule())
                }
                Button { showingSavedIcons = true } label: {
                    Label("Saved icons", systemImage: "photo.stack")
                }
                .controlSize(.small)
                .disabled(busy || iconGenerating || iconUploading)
                .help("Choose an app icon you saved earlier with Use icon — no need to regenerate it")
            }
            if !generateIcon, let standardImage = standardAppIconImage {
                standardIconPreview(standardImage)
            } else if let image = iconPreviewImage {
                HStack(alignment: .center, spacing: 12) {
                    iconPreviewTile(image: image, dark: true)
                    iconPreviewTile(image: image, dark: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(iconPreviewStatusTitle)
                            .appFont(.callout, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(iconPreviewStatusDetail)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button("Use icon") { acceptIconPreview() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading || iconChoice == .accepted)
                        .help("Accept this icon and write AppIcon-1024.png into AppIcon.appiconset when the project is created")
                    if iconSource == .upload {
                        Button("Upload another…") { uploadIconImage() }
                            .controlSize(.small)
                    } else {
                        Button("Regenerate") { generateIconPreview(variation: iconPreviewVariation + 1) }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading || trimmedIconDescription.count < 3)
                            .help("Generate a new variation of the icon preview — nothing is saved until you accept")
                    }
                    Button("Keep current") { keepCurrentIcon() }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading || iconChoice == .keepCurrent)
                        .help("Do not use a custom icon; the bundled default app icon is written as AppIcon-1024.png")
                    Spacer(minLength: 0)
                }
                if let iconPreviewError {
                    Label(iconPreviewError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    if iconGenerating {
                        ProgressView().controlSize(.small).padding(.top, 2)
                    } else {
                        Image(systemName: iconPreviewError == nil ? "photo.on.rectangle.angled" : "exclamationmark.triangle.fill")
                            .foregroundStyle(iconPreviewError == nil ? Color.secondary : Color.orange)
                            .padding(.top, 2)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(iconGenerating ? "Generating a preview with the image generator…" : (iconPreviewError == nil ? "Preview before you apply" : "Preview failed"))
                            .appFont(.callout, weight: .medium)
                        Text(iconPreviewError ?? "Type an icon description and press Preview icon. The generated 1024×1024 opaque PNG is shown with the iOS squircle mask on dark and light backgrounds; it is not written to the project until you choose Use icon.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func standardIconPreview(_ image: NSImage) -> some View {
        HStack(alignment: .center, spacing: 12) {
            iconPreviewTile(image: image, dark: true)
            iconPreviewTile(image: image, dark: false)
            VStack(alignment: .leading, spacing: 4) {
                Text("Standard app icon")
                    .appFont(.callout, weight: .semibold)
                Text("No custom icon is generated or uploaded, so this bundled 1024×1024 standard icon is used — nothing is left blank. When the project is created it becomes AppIcon.appiconset with iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png, transparent background) and Tinted/color (AppIcon-1024-tinted.png, grayscale mask) appearances plus a Contents.json declaring all three, and project.yml sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. Turn on “Generate app icon with the image generator” above to create an AI icon, or press “Upload Icon Image…” to use your own image converted to the iOS 26+ icon specification.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func iconPreviewTile(image: NSImage, dark: Bool) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            Text(dark ? "Dark" : "Light")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(
            dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 242/255.0, green: 245/255.0, blue: 250/255.0),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.10)))
        .accessibilityLabel(dark ? "App icon preview on a dark background with rounded corners" : "App icon preview on a light background with rounded corners")
    }

    private var iconPreviewBadge: String {
        switch iconChoice {
        case .pending: return "Not saved yet"
        case .accepted: return "Accepted · saved"
        case .keepCurrent: return "No custom icon"
        }
    }

    private var iconPreviewStatusTitle: String {
        switch iconChoice {
        case .pending: return "Preview — not saved yet"
        case .accepted: return "Accepted & saved for later use"
        case .keepCurrent: return "Keeping current — no custom icon will be saved"
        }
    }

    private var iconPreviewStatusDetail: String {
        switch iconChoice {
        case .pending:
            return "Choose Use icon to apply this squircle-masked 1024×1024 opaque icon and save it to your icon library, Regenerate for a new variation, or Keep current to use the bundled default app icon."
        case .accepted:
            if iconSource == .upload {
                return "Uploaded image converted to a 1024×1024 opaque sRGB PNG and saved in your icon library. Written as iOS 26 Light (AppIcon-1024.png) plus derived Dark (AppIcon-1024-dark.png) and Tinted (AppIcon-1024-tinted.png) appearance variants with Contents.json when the project is created or applied."
            }
            return "Saved in your icon library and kept through other changes. Written as iOS 26 Light, Dark and Tinted appearance variants (AppIcon-1024.png, AppIcon-1024-dark.png, AppIcon-1024-tinted.png) when the project is created."
        case .keepCurrent:
            return "No custom icon: the bundled default app icon is written when the project is created. Preview or regenerate any time."
        }
    }

    private var savedIconsSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Saved app icons", systemImage: "photo.stack")
                    .appFont(.title3, weight: .bold)
                Spacer()
                Button("Close") { showingSavedIcons = false }
                    .controlSize(.small)
            }
            Text("Every icon you confirm with Use icon is stored here for later use. Pick one to apply it without regenerating; it is written as AppIcon-1024.png when the project is created.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if savedIcons.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text("No saved icons yet").appFont(.callout, weight: .semibold)
                    Text("Generate an icon, press Preview icon and choose Use icon. It will appear here so you can reuse it later without creating a new one.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 162), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(savedIcons) { saved in
                            savedIconCard(saved)
                        }
                    }
                    .padding(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .frame(width: 580, height: 430)
        .background(canvas)
    }

    private func savedIconCard(_ saved: SavedIcon) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image = savedIconImage(for: saved) {
                HStack {
                    Spacer(minLength: 0)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 86, height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Spacer(minLength: 0)
                }
            } else {
                HStack {
                    Spacer(minLength: 0)
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 26))
                        .foregroundStyle(.orange)
                        .frame(width: 86, height: 86)
                    Spacer(minLength: 0)
                }
            }
            Text(saved.appName).appFont(.callout, weight: .semibold).lineLimit(1)
            Text(saved.description)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(saved.savedAt.formatted(date: .abbreviated, time: .shortened))
                .appFont(.caption2)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button("Use") { useSavedIcon(saved) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.small)
                    .disabled(busy || iconGenerating)
                    .help("Apply this saved icon — no regeneration needed")
                Spacer(minLength: 0)
                Button { deleteSavedIcon(saved) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(busy || iconGenerating)
                .help("Delete this saved icon")
                .accessibilityLabel("Delete saved icon for \(saved.appName)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func savedIconImage(for saved: SavedIcon) -> NSImage? {
        guard let data = SavedIconStore().iconData(for: saved.id) else { return nil }
        return NSImage(data: data)
    }

    private func agentIsErrorLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("error") || lower.contains("failed") || lower.contains("rejected") || lower.contains("could not") || lower.contains("stopped:") || lower.contains("rolled back")
    }

    private func agentIsWarningLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("warning") || lower.contains("warn:") || lower.contains("skipped") || lower.contains("retry") || lower.contains("retrying") || lower.contains("timed out") || lower.contains("timeout") || lower.contains("fallback")
    }

    private func agentIsStoppedLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("stopped:") || lower.contains("cancelled") || lower.contains("canceled") || lower.contains("stopped by user")
    }

    private func agentIsSuccessLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("validated") || lower.contains("syntax check passed") || lower.contains("done:") || lower.contains("project file updated") || lower.contains("applied")
    }

    private var agentOutputErrorCount: Int { agentOutput.filter { agentIsErrorLine($0) }.count }
    private var agentOutputWarningCount: Int { agentOutput.filter { agentIsWarningLine($0) && !agentIsErrorLine($0) }.count }
    private var agentOutputStopped: Bool { agentOutput.contains { agentIsStoppedLine($0) } }

    private var agentOutputStatusText: String {
        if busy { return activity ?? "Agent is working…" }
        if agentOutput.isEmpty { return "Waiting for agent output" }
        if agentOutputStopped { return "Stopped" }
        if let last = agentOutput.last, agentIsErrorLine(last), !agentIsSuccessLine(last) { return "Finished with issues" }
        return "Finished"
    }

    private var agentOutputStatusColor: Color {
        if busy { return Color(red: 0.46, green: 0.86, blue: 0.98) }
        if agentOutputStopped { return Color.white.opacity(0.45) }
        if agentOutputErrorCount > 0 { return Color(red: 1.0, green: 0.66, blue: 0.36) }
        return Color(red: 0.46, green: 0.95, blue: 0.68)
    }

    private var agentOutputDurationLabel: String? {
        guard !busy else { return nil }
        for line in agentOutput.reversed() {
            let trimmed = line.drop(while: { $0 == " " })
            guard let token = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { continue }
            let value = String(token)
            if value.hasSuffix("s"), Double(value.dropLast()) != nil { return value }
            break
        }
        return nil
    }

    private var agentContextLabel: String? {
        if let external = selectedExternalAgent {
            return "External Agent · \(external.trimmedName)"
        }
        let provider = aiSettings.provider.rawValue
        guard !provider.isEmpty else { return nil }
        let model = aiSettings.trimmedModel
        return model.isEmpty ? provider : "\(provider) · \(model)"
    }

    private func agentMetricBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9 * appFontScale, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.24)))
            .fixedSize()
    }

    private func toggleAgentOutputSize() {
        withAnimation(.easeInOut(duration: 0.18)) {
            if agentOutputExpanded {
                agentOutputEnlarged.toggle()
            } else {
                agentOutputExpanded = true
                agentOutputEnlarged = false
            }
        }
    }

    private func agentOutputPlainText() -> String {
        SecretRedactor.redactAppText(agentOutput.joined(separator: "\n"))
    }

    private func copyAgentOutput() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(agentOutputPlainText(), forType: .string)
    }

    private func saveAgentOutput() {
        let panel = NSSavePanel()
        panel.title = "Save Live Agent Output"
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Agent-Output-\(stamp).txt"
        panel.allowedContentTypes = [UTType(filenameExtension: "txt") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? agentOutputPlainText().write(to: url, atomically: true, encoding: .utf8)
    }

    private var agentOutputPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            agentOutputExpanded.toggle()
                            if !agentOutputExpanded { agentOutputEnlarged = false }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9 * appFontScale, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .rotationEffect(.degrees(agentOutputExpanded ? 90 : 0))
                            AgentIcon(active: busy, size: 13, overrideColor: Color(red: 0.56, green: 0.80, blue: 1.0))
                            Text(busy ? "Live agent output" : "Agent output")
                                .appFont(.caption, weight: .semibold)
                                .foregroundStyle(Color.white.opacity(0.94))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(busy ? "Live agent output" : "Agent output")
                    .accessibilityHint(agentOutputExpanded ? "Collapse agent output" : "Expand agent output")
                    if busy {
                        TimelineView(.periodic(from: Date(), by: 0.85)) { timeline in
                            let on = Int(timeline.date.timeIntervalSinceReferenceDate / 0.85) % 2 == 0
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(red: 0.36, green: 0.95, blue: 0.60))
                                    .frame(width: 6, height: 6)
                                    .shadow(color: Color(red: 0.36, green: 0.95, blue: 0.60).opacity(on ? 0.9 : 0.15), radius: on ? 4 : 1)
                                    .opacity(on ? 1 : 0.45)
                                Text("LIVE")
                                    .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.42, green: 0.96, blue: 0.64))
                                    .tracking(0.8)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.28)))
                    } else if !agentOutput.isEmpty {
                        Text(agentOutputStopped ? "STOPPED" : (agentOutputErrorCount > 0 ? "ISSUES" : "DONE"))
                            .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                            .foregroundStyle(agentOutputStatusColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(agentOutputStatusColor.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(agentOutputStatusColor.opacity(0.26)))
                    }
                    Spacer(minLength: 4)
                    if busy, let started = agentStartedAt {
                        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                            let elapsed = Int(max(0, timeline.date.timeIntervalSince(started)))
                            Text(String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                                .font(.system(size: 10.5 * appFontScale, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98))
                                .help("Elapsed time since the agent started")
                        }
                    } else if let duration = agentOutputDurationLabel {
                        Text("took \(duration)")
                            .font(.system(size: 9.5 * appFontScale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98).opacity(0.85))
                            .help("Time from the start to the latest agent event")
                    }
                    if busy {
                        Button { stopAgent() } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .appFont(.caption2, weight: .semibold)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(Color(red: 1.0, green: 0.58, blue: 0.50))
                        .help("Stop the running AI request and cancel automatic model retries/failover")
                        .accessibilityLabel("Stop AI agent")
                    }
                    Text("\(agentOutput.count) event\(agentOutput.count == 1 ? "" : "s")")
                        .font(.system(size: 9.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.66))
                    Button { copyAgentOutput() } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(Color.white.opacity(agentOutput.isEmpty ? 0.28 : 0.72))
                        .disabled(agentOutput.isEmpty)
                        .help("Copy the full live agent output to the clipboard")
                        .accessibilityLabel("Copy live agent output")
                    Button { saveAgentOutput() } label: { Image(systemName: "square.and.arrow.down") }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(Color.white.opacity(agentOutput.isEmpty ? 0.28 : 0.72))
                        .disabled(agentOutput.isEmpty)
                        .help("Save the full live agent output to a text file for debugging")
                        .accessibilityLabel("Save live agent output")
                    Button { toggleAgentOutputSize() } label: {
                        Image(systemName: agentOutputEnlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10 * appFontScale, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(agentOutputEnlarged ? 0.88 : 0.50))
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help(agentOutputEnlarged ? "Normalize the live log (click the log again)" : "Enlarge the live log (click the log again to normalize)")
                    .accessibilityLabel(agentOutputEnlarged ? "Normalize live log" : "Enlarge live log")
                    if !busy {
                        Button {
                            agentOutput = []
                            agentOutputEnlarged = false
                        } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(Color.white.opacity(0.70))
                            .help("Clear agent output")
                            .accessibilityLabel("Clear agent output")
                    }
                }
                .padding(.horizontal, 11)
                .padding(.top, 7)
                .padding(.bottom, 5)
                if busy {
                    AgentWorkingStatusView(activity: activity, lines: agentOutput, startedAt: agentStartedAt)
                        .padding(.horizontal, 11)
                        .padding(.bottom, 6)
                }
                HStack(spacing: 7) {
                    if busy {
                        ProgressView().controlSize(.mini).tint(Color(red: 0.62, green: 0.80, blue: 0.98))
                    } else {
                        Circle().fill(agentOutputStatusColor).frame(width: 6, height: 6)
                    }
                    Text(agentOutputStatusText)
                        .appFont(.caption2, weight: .medium)
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(agentOutputStatusText)
                    if let context = agentContextLabel {
                        Text("· \(context)")
                            .appFont(.caption2)
                            .foregroundStyle(Color.white.opacity(0.70))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(context)
                    }
                    Spacer(minLength: 4)
                    if agentOutputErrorCount > 0 {
                        agentMetricBadge("\(agentOutputErrorCount) error\(agentOutputErrorCount == 1 ? "" : "s")", color: Color(red: 1.0, green: 0.62, blue: 0.40))
                    }
                    if agentOutputWarningCount > 0 {
                        agentMetricBadge("\(agentOutputWarningCount) warning\(agentOutputWarningCount == 1 ? "" : "s")", color: Color(red: 0.98, green: 0.82, blue: 0.40))
                    }
                    HStack(spacing: 3) {
                        Image(systemName: agentOutputEnlarged ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 8.5 * appFontScale, weight: .bold))
                        Text(agentOutputEnlarged ? "Click to normalize" : "Click to enlarge")
                            .font(.system(size: 8.5 * appFontScale, weight: .semibold))
                    }
                    .foregroundStyle(Color.white.opacity(agentOutputEnlarged ? 0.78 : 0.42))
                    .help(agentOutputEnlarged ? "Click the live log to restore its normal size" : "Click the live log to make it larger")
                }
                .padding(.horizontal, 11)
                .padding(.bottom, 7)
                .contentShape(Rectangle())
                .onTapGesture { toggleAgentOutputSize() }
                .help(agentOutputEnlarged ? "Click to restore the live log size" : "Click to enlarge the live log")
            }
            .background(Color.white.opacity(0.045))
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            if agentOutputExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2.5) {
                            if agentOutput.isEmpty && busy {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini).tint(Color(red: 0.62, green: 0.80, blue: 0.98))
                                    Text(activity ?? "Agent is starting…")
                                        .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.72))
                                }
                                .id(-1)
                            }
                            ForEach(Array(agentOutput.enumerated()), id: \.offset) { index, line in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Text(String(format: "%02d", index + 1))
                                        .font(.system(size: 9.5 * logFontScale, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.52))
                                        .frame(width: 18, alignment: .trailing)
                                    Text(line)
                                        .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                        .foregroundStyle(agentLineColor(line))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .id(index)
                            }
                            if busy {
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Text("›")
                                        .font(.system(size: 10.5 * logFontScale, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color(red: 0.46, green: 0.95, blue: 0.68))
                                        .frame(width: 18, alignment: .trailing)
                                    TimelineView(.periodic(from: Date(), by: 0.55)) { timeline in
                                        let on = Int(timeline.date.timeIntervalSinceReferenceDate / 0.55) % 2 == 0
                                        HStack(spacing: 5) {
                                            Text(activity ?? "Agent is working…")
                                                .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                                .foregroundStyle(Color(red: 0.66, green: 0.90, blue: 0.98).opacity(on ? 1 : 0.62))
                                            Text("▌")
                                                .font(.system(size: 10.5 * logFontScale, weight: .bold, design: .monospaced))
                                                .foregroundStyle(Color(red: 0.46, green: 0.95, blue: 0.68).opacity(on ? 1 : 0.15))
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .id(Int.max)
                            }
                            Color.clear.frame(height: 1).id("agentBottom")
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 9)
                    }
                    .frame(height: agentOutputEnlarged ? 480 : (busy ? 196 : 138))
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { toggleAgentOutputSize() })
                    .onAppear {
                        DispatchQueue.main.async { proxy.scrollTo("agentBottom", anchor: .bottom) }
                    }
                    .onChange(of: agentOutput) { _, _ in
                        guard !agentOutput.isEmpty else { return }
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("agentBottom", anchor: .bottom) }
                    }
                    .onChange(of: busy) { _, working in
                        let _ = working
                        DispatchQueue.main.async {
                            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("agentBottom", anchor: .bottom) }
                        }
                    }
                    .onChange(of: agentOutputEnlarged) { _, _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("agentBottom", anchor: .bottom) }
                        }
                    }
                }
            } else if let last = agentOutput.last {
                HStack(spacing: 7) {
                    Text(last)
                        .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                        .foregroundStyle(agentLineColor(last).opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    if busy { ProgressView().controlSize(.mini).tint(Color(red: 0.62, green: 0.80, blue: 0.98)) }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) { agentOutputExpanded = true }
                }
                .help("Click to expand the agent output")
            }
        }
        .background(Color(red: 10/255.0, green: 14/255.0, blue: 21/255.0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(agentOutputEnlarged ? Color(red: 0.46, green: 0.86, blue: 0.98).opacity(0.50) : (busy ? Color(red: 0.36, green: 0.95, blue: 0.60).opacity(0.32) : Color.white.opacity(0.09)), lineWidth: agentOutputEnlarged ? 1.5 : 1)
        )
        .shadow(color: Color.black.opacity(agentOutputEnlarged ? 0.35 : 0.22), radius: agentOutputEnlarged ? 18 : 10, y: agentOutputEnlarged ? 8 : 4)
        .animation(.easeInOut(duration: 0.18), value: agentOutputEnlarged)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live agent output console")
        .accessibilityAction(named: Text(agentOutputEnlarged ? "Normalize live log" : "Enlarge live log")) { toggleAgentOutputSize() }
    }

    private func agentLineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("stopped:") || lower.contains("rejected") || lower.contains("error") || lower.contains("failed") || lower.contains("could not") {
            return Color(red: 1.0, green: 0.55, blue: 0.44)
        }
        if lower.contains("warning") || lower.contains("warn:") || lower.contains("skipped") || lower.contains("retry") {
            return Color(red: 0.98, green: 0.82, blue: 0.40)
        }
        if lower.contains("validated") || lower.contains("syntax check passed") || lower.contains("done:") || lower.contains("project file updated") || lower.contains("applied") {
            return Color(red: 0.47, green: 0.93, blue: 0.64)
        }
        if lower.contains("mcp:") || lower.contains("deepwiki") || lower.contains("context7") {
            return Color(red: 0.50, green: 0.88, blue: 0.96)
        }
        if line.hasPrefix("  •") || lower.contains("agent plan") {
            return Color(red: 0.62, green: 0.84, blue: 1.0)
        }
        if lower.contains("provider:") || lower.contains("endpoint:") || lower.contains("prompt:") || lower.contains("task:") || lower.contains("request:") {
            return Color(red: 0.66, green: 0.73, blue: 0.84)
        }
        return Color(red: 0.90, green: 0.93, blue: 0.97)
    }
    private func loadHelloWorldExample() {
        name = "HelloWorld"
        organization = AppIdentityStore.loadOrganizationIdentifier()
        minimum = "18.0"
        initialVersion = NewProjectRequest.defaultVersion
        devices = .universal
        prompt = Self.examplePrompt
        iconDescription = Self.exampleIconDescription
        generateIcon = true
        clearIconPreview()
        errorMessage = nil
    }

    private func seedDemoAgentLog() {
        guard agentOutput.isEmpty else { return }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = "PulseNotes" }
        agentOutputExpanded = true
        agentOutputEnlarged = false
        agentStartedAt = Date().addingTimeInterval(-38)
        busy = true
        activity = "Streaming SwiftUI files from the AI provider…"
        agentOutput = [
            "  0.4s  Task analysis: createApp · complexity: medium",
            "  0.8s  Active skills: ios-localization · swift-swiftui-standards · iphone-duo-adaptive-layout",
            "  1.2s  Provider: DeepSeek · model: deepseek-flash · stream: true",
            "  2.0s  Prompt sent: 1,842 characters · 1 response expected",
            "  2.1s  Warning: the selected model does not advertise image input — continuing with text only.",
            "  4.6s  Received ===FILE: PulseNotes/App/ContentView.swift===",
            "  6.8s  Received ===FILE: PulseNotes/Views/HomeView.swift===",
            "  9.1s  Streaming response from the AI provider…"
        ]
    }

    private func appendAgentOutput(_ raw: String) {
        let start = agentStartedAt ?? Date()
        let elapsed = String(format: "%5.1fs", max(0, Date().timeIntervalSince(start)))
        for part in raw.components(separatedBy: .newlines) {
            let line = SecretRedactor.redactAppText(part.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !line.isEmpty else { continue }
            agentOutput.append("\(elapsed)  \(line)")
        }
        if agentOutput.count > 600 {
            agentOutput.removeFirst(agentOutput.count - 600)
        }
    }

    private var miniPhone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(appearance == .dark ? Color.black.opacity(0.35) : Color.white)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 1.5))
                .shadow(color: .black.opacity(appearance == .dark ? 0 : 0.10), radius: 9, x: 0, y: 4)
            VStack(spacing: 0) {
                Capsule()
                    .fill(.primary.opacity(0.22))
                    .frame(width: 32, height: 5)
                    .padding(.top, 10)
                Spacer(minLength: 0)
                VStack(spacing: 7) {
                    Image(systemName: "swift")
                        .font(.system(size: 32 * appFontScale, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(previewName)
                        .font(.system(size: 15 * appFontScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 8)
                    Text("Built with SwiftUI")
                        .font(.system(size: 10 * appFontScale))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 130, height: 220)
            .padding(.horizontal, 10)
        }
        .frame(width: 130, height: 220)
        .accessibilityHidden(true)
    }

    private var generatorStatus: some View {
        HStack(alignment: .top, spacing: 8) {
            if checkingTools || xcodegenBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: xcodegenReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(xcodegenReady ? Color.green : Color.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(xcodegenTitle).appFont(.callout, weight: .medium)
                Text(xcodegenDetail).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let brewPath, !xcodegenReady, !xcodegenBusy, !checkingTools {
                Button("Install") { installXcodeGen(brewPath) }
                    .controlSize(.small)
            }
            Button { refreshTools() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(checkingTools || xcodegenBusy || busy)
                .help("Recheck XcodeGen")
                .accessibilityLabel("Recheck XcodeGen")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var xcodegenTitle: String {
        if checkingTools { return "Checking XcodeGen…" }
        if xcodegenBusy { return "Installing XcodeGen…" }
        if let version = xcodegenVersion { return "XcodeGen \(version) ready" }
        return "XcodeGen is required"
    }

    private var xcodegenDetail: String {
        if checkingTools { return "The new project needs XcodeGen to create its .xcodeproj." }
        if xcodegenBusy { return "Running brew install xcodegen with Homebrew." }
        if xcodegenReady { return "Creates \(previewName).xcodeproj with a shared scheme." }
        if brewPath != nil { return "Install it with Homebrew to generate the Xcode project. It is not needed to build existing projects." }
        return "Install Homebrew and XcodeGen from the Environment panel, then recheck."
    }

    private var footer: some View {
        HStack(spacing: 10) {
            footerStatus
            if !adaptMode && usingAI && !aiReady && !busy && selectedExternalAgent == nil {
                Button("Set up AI Key…") { AppWindows.showSettings(tab: .ai) }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Open AI Settings to add a provider, model and API key before running Create with AI")
            }
            Spacer(minLength: 10)
            if busy {
                Button("Stop") { stopAgent() }
                    .keyboardShortcut(.cancelAction)
                    .tint(.red)
                    .help("Cancel the running AI request and stop automatic model retries/failover. Anything already written is kept; no partial AI edit is applied.")
                    .accessibilityLabel("Stop")
            } else {
                Button("Cancel") { AppWindows.closeWindow("newProject") }
                    .keyboardShortcut(.cancelAction)
            }
            if currentStepIndex > 0 {
                Button("Back") { goBackStep() }
                    .disabled(busy)
                    .help("Go back to the previous step")
            }
            if !isLastStep {
                Button("Continue") { goNextStep() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinueCurrentStep || busy)
                    .help("Go to step \(currentStepIndex + 2) of \(stepTitles.count): \(stepTitles[min(currentStepIndex + 1, stepTitles.count - 1)])")
            } else if adaptMode {
                Button(busy ? "Applying…" : "Apply Changes") { adaptProject() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!adaptCanApply)
                    .help("Apply the requested change (and any accepted replacement icon), back up overwritten files and automatically overwrite the project file with the new prompt and settings.")
            } else {
                Button(busy ? "Creating…" : (usingAI ? "Create with AI" : "Create Project")) { createProject() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
                    .help(usingAI ? "Ask the coding agent to create the app, validate the Swift files and generate the Xcode project" : "Create the SwiftUI starter and generate the Xcode project")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footerStatus: some View {
        let state = footerState
        return HStack(spacing: 9) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: state.icon)
                    .foregroundStyle(state.color)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title)
                    .appFont(.callout, weight: .medium)
                    .lineLimit(2)
                    .help(state.title)
                if let detail = state.detail {
                    Text(detail)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footerState: (icon: String, color: Color, title: String, detail: String?) {
        if adaptMode {
            if busy {
                return ("circle", .secondary, activity ?? "Applying changes…", "Follow progress in Agent output on the right.")
            }
            if let adaptError {
                return ("exclamationmark.triangle.fill", .orange, adaptError, nil)
            }
            if adaptLoading {
                return ("circle", .secondary, "Reading project…", "Scanning Swift sources and the current app icon.")
            }
            if let errorMessage {
                return ("exclamationmark.triangle.fill", .orange, errorMessage, nil)
            }
            guard let adapted = adaptedProject else {
                return ("circle", .secondary, "Open an existing project to adapt", "Choose an .iosproject, .xcodeproj or .xcworkspace file.")
            }
            if let issue = iconIssue {
                return ("circle", .secondary, issue, nil)
            }
            if let adaptSuccess {
                return ("checkmark.circle.fill", .green, adaptSuccess, "Existing features are kept; overwritten files were backed up.")
            }
            if adaptStep == .icon && trimmedPrompt.isEmpty && approvedIconPNG == nil && !hasPendingPermissionChanges && !hasPendingCapabilityChanges {
                return ("circle", .secondary, "Choose a replacement icon", "Turn on the generator and press Preview icon, or press Upload Icon Image…, then press Continue/Apply Changes. Press Back or Cancel to keep the current icon.")
            }
            if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests {
                if approvedIconPNG != nil {
                    return ("checkmark.circle.fill", .green, "Ready to replace the app icon", "Only AppIcon-1024.png will change; source files stay untouched.")
                }
                if hasPendingPermissionChanges || hasPendingCapabilityChanges {
                    var parts: [String] = []
                    if hasPendingPermissionChanges {
                        parts.append("permissions: \(pendingPermissionKeys.map(\.displayName).joined(separator: ", "))")
                    }
                    if hasPendingCapabilityChanges {
                        parts.append("capabilities: \(pendingCapabilities.map(\.displayName).joined(separator: ", "))")
                    }
                    return ("checkmark.circle.fill", .green, "Ready to update settings", "Adds or updates \(parts.joined(separator: "; ")). No AI prompt needed.")
                }
                return ("circle", .secondary, "Describe what to add or change", "For \(adapted.name): e.g. “Add a Leaderboard screen with local high scores.” Attach a screenshot to ask for visual changes, select missing permissions/capabilities in the AI panel, or click Change App Icon… on the Project step (or Icon in the step bar) to open the replacement icon panel.")
            }
            if effectivePrompt.count < 4 {
                return ("circle", .secondary, "Describe the change a bit more", "A few words are enough — for example “Make the cards more compact”.")
            }
            if !aiReady {
                return ("exclamationmark.triangle.fill", .orange, "AI provider not ready", aiSettings.validationError(token: aiKey) ?? "Open AI Settings to configure it.")
            }
            if trimmedPrompt.isEmpty && referenceImage == nil && includeTests {
                return ("checkmark.circle.fill", .green, "Ready to generate unit tests for \(adapted.name)", "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) writes 1–3 Swift Testing files in \(UnitTestSupport.testTargetName(for: adapted.name))/ and ensures the test target and scheme Test action.")
            }
            if referenceImage != nil && trimmedPrompt.isEmpty {
                return ("checkmark.circle.fill", .green, "Ready to edit \(adapted.name) from the screenshot", "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) uses the default visual-polish prompt and the attached screenshot; existing features are preserved.")
            }
            return ("checkmark.circle.fill", .green, "Ready to apply changes to \(adapted.name)", "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) updates only the files that change; originals are backed up first.")
        }
        if busy {
            let detail = usingAI ? "Writing multiple Swift files — follow progress in Agent output on the right." : "Writing files and generating \(previewName).xcodeproj."
            return ("circle", .secondary, activity ?? "Creating project…", detail)
        }
        if let errorMessage {
            return ("exclamationmark.triangle.fill", .orange, errorMessage, nil)
        }
        if checkingTools {
            return ("circle", .secondary, "Checking tools…", "Looking for XcodeGen.")
        }
        if xcodegenBusy {
            return ("circle", .secondary, "Installing XcodeGen…", "Running brew install xcodegen.")
        }
        if !xcodegenReady {
            return ("exclamationmark.triangle.fill", .orange, "XcodeGen is required", "Install it from the panel on the right, then try again.")
        }
        if let issue {
            return ("circle", .secondary, issue, nil)
        }
        if usingAI && effectivePrompt.count < 6 {
            return ("circle", .secondary, "Describe the app a bit more", referenceImage != nil ? "Add a few words about what to build from the reference image, or leave it empty to use the default screenshot instruction." : "Use at least a short sentence so the agent knows what to build.")
        }
        if usingAI && !aiReady {
            return ("exclamationmark.triangle.fill", .orange, "AI provider not ready", aiSettings.validationError(token: aiKey) ?? "Open AI Settings to configure it.")
        }
        if usingAI {
            return ("checkmark.circle.fill", .green, "Ready to create \(previewName) with AI", "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) writes the Swift files, then XcodeGen creates the project.")
        }
        return ("checkmark.circle.fill", .green, "Ready to create \(previewName).xcodeproj", "The new project opens in Build & Install when it is ready.")
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func previewFact(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11 * appFontScale, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 15)
            Text(text).appFont(.callout).foregroundStyle(.primary.opacity(0.82)).lineLimit(1)
        }
    }

    private func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private func isStopError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return AgentClient.isCancellationError(error)
    }

    private func stopAgent() {
        guard busy || agentTask != nil else { return }
        appendAgentOutput("Stop requested — cancelling the in-flight request and stopping model retries/failover…")
        agentTask?.cancel()
        agentTask = nil
        if tierSwitchContinuation != nil {
            resolveTierSwitch(nil)
        }
        handleAgentStopped(adapt: adaptMode)
    }

    private func handleAgentStopped(adapt: Bool) {
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        if adapt {
            adaptError = "Stopped by user."
        } else {
            removeCreatedTargetFolderIfEmpty()
            errorMessage = "Stopped by user."
        }
        appendAgentOutput("Stopped by user — no further models will be tried.")
    }

    /// Removes the empty project folder created for the Agent Terminal before
    /// the coding agent ran, so a cancelled or failed create leaves nothing.
    private func removeCreatedTargetFolderIfEmpty() {
        guard createdTargetFolder else { return }
        createdTargetFolder = false
        let folder = request.folder
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        if contents.filter({ $0 != ".DS_Store" }).isEmpty {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func chooseReferenceApp() {
        let panel = NSOpenPanel()
        panel.message = "Choose an .ipa, .app bundle, .framework or Mach-O binary to inspect read-only"
        panel.prompt = "Inspect"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            inspectReferenceApp(url: url)
        }
    }

    private func inspectReferenceApp(url: URL) {
        inspectingReference = true
        referenceInspectionError = nil
        appendAgentOutput("Inspecting reference app: \(url.lastPathComponent)…")
        Task {
            let inspector = BinaryInspector(log: { line in
                Task { @MainActor in appendAgentOutput(line) }
            })
            do {
                let report = try await inspector.inspect(url: url)
                await MainActor.run {
                    referenceAnalysisContext = report.formattedContext(maxCharacters: 7000)
                    referenceAnalysisSummary = "\(report.appName) · \(report.bundleID) · \(report.inputKind.rawValue)"
                    referenceInspectionError = nil
                    inspectingReference = false
                    appendAgentOutput("Reference ready: \(report.appName) (\(report.bundleID)) — \(report.linkedLibraries.count) linked libraries, \(report.exportedSymbols.count) symbols, \(report.urls.count) URLs, \(report.apiPaths.count) API paths. Context: \(referenceAnalysisContext?.count ?? 0) characters.")
                }
            } catch {
                await MainActor.run {
                    referenceInspectionError = error.localizedDescription
                    referenceAnalysisContext = nil
                    referenceAnalysisSummary = nil
                    inspectingReference = false
                    appendAgentOutput("Reference inspection stopped: \(error.localizedDescription)")
                }
            }
        }
    }

    private func clearReferenceAnalysis() {
        referenceAnalysisContext = nil
        referenceAnalysisSummary = nil
        referenceInspectionError = nil
        inspectingReference = false
        appendAgentOutput("Reference app analysis cleared.")
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.message = "Choose where to create the project folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if FileManager.default.fileExists(atPath: destination.path) { panel.directoryURL = destination }
        if panel.runModal() == .OK, let url = panel.url {
            destination = url.standardizedFileURL
        }
    }

    private func refreshTools() {
        checkingTools = true
        DispatchQueue.global(qos: .userInitiated).async {
            let current = SetupChecker.xcodegenVersion()
            let brew = SetupChecker.homebrewExecutable()
            DispatchQueue.main.async {
                xcodegenVersion = current
                brewPath = brew
                checkingTools = false
            }
        }
    }

    private func installXcodeGen(_ brew: String) {
        xcodegenBusy = true
        errorMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = SetupChecker.runCommand(brew, ["install", "xcodegen"])
            DispatchQueue.main.async {
                xcodegenBusy = false
                if result.succeeded {
                    refreshTools()
                } else {
                    let reason = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "see Homebrew output"
                    errorMessage = "XcodeGen install failed: \(reason)"
                }
            }
        }
    }

    private func refreshAI() {
        let settings = AISettingsStore.load()
        let loadedProfiles = AIProfileStore.loadOrSeed(from: settings)
        profiles = loadedProfiles
        externalAgents = ExternalAgentStore.enabledAgents()
        if let id = selectedExternalAgentID {
            if externalAgents.contains(where: { $0.id == id }) {
                return
            }
            selectedExternalAgentID = nil
        }
        if let id = selectedProfileID, let current = loadedProfiles.first(where: { $0.id == id }) {
            applyPromptProfile(current)
            return
        }
        let activeKey = AIProfile(provider: settings.provider, baseURL: settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL, model: settings.trimmedModel).key
        if let match = loadedProfiles.first(where: { $0.key == activeKey }) ?? loadedProfiles.first {
            applyPromptProfile(match)
        } else {
            aiSettings = settings
            aiKey = AITokenStore.token(provider: settings.provider, baseURL: settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.baseURL)
            selectedProfileID = nil
        }
    }

    private func refreshSkills() {
        allSkills = SkillsStore().load()
    }

    private func refreshSavedIcons() {
        savedIcons = SavedIconStore().load()
    }

    private func cleanProjectForFreshStart() {
        agentTask?.cancel()
        agentTask = nil
        autosaveTask?.cancel()
        autosaveReady = false
        ProjectDataCleaner.cleanProjectData { line in appendAgentOutput(line) }
        resetProjectFieldsAfterClean()
        refreshSavedIcons()
        autosaveStatus = "Clean · auto-save on"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            DraftAutosaveStore().clear()
            autosaveReady = true
        }
    }

    /// Resets all transient New Project fields after a clean (does not touch
    /// App, AI, saved provider/model choices, developer identity, Skills or MCP settings).
    private func resetProjectFieldsAfterClean() {
        name = ""
        organization = AppIdentityStore.loadOrganizationIdentifier()
        minimum = "18.0"
        initialVersion = NewProjectRequest.defaultVersion
        devices = ProjectDeviceSupport.universal
        destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer", isDirectory: true)
        selectedCapabilities = []
        capabilitiesExpanded = true
        extraSigningEnabled = false
        extraSigningTeam = ""
        AppleCapabilitySelectionStore.clear()
        prompt = ""
        promptFileError = nil
        promptFileNotice = nil
        iconDescription = ""
        generateIcon = false
        includeTests = false
        clearIconPreview()
        iconPreviewError = nil
        iconGenerating = false
        projectAgentOverrides = ProjectAgentOverrides()
        lottieFiles = []
        lottieError = nil
        useDeveloperIdentityInAbout = false
        refreshDeveloperIdentity()
        referenceAnalysisContext = nil
        referenceAnalysisSummary = nil
        referenceInspectionError = nil
        inspectingReference = false
        referenceImage = nil
        referenceImageError = nil
        referenceImageLoading = false
        referenceDropTargeted = false
        agentOutput = []
        activity = nil
        agentStartedAt = nil
        errorMessage = nil
        createStep = .app
        focusedField = .name
    }

    private func restoreAutosavedDraftIfAny() {
        guard !adaptMode else { return }
        guard let draft = DraftAutosaveStore().load() else {
            autosaveReady = true
            return
        }
        applyDraft(draft)
        autosaveReady = true
        autosaveStatus = "Draft restored · auto-save on"
        let loadedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : draft.name
        appendAgentOutput("Restored your autosaved New Project draft — \(loadedName) · version \(draft.version) · \(draft.devices.rawValue). Work is saved continuously so you can continue later.")
    }

    private func scheduleAutosave(_ draft: ProjectDraft) {
        guard autosaveReady else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            writeAutosave(draft)
        }
    }

    private func saveAutosaveNow() {
        autosaveTask?.cancel()
        writeAutosave(currentDraft)
    }

    private func writeAutosave(_ draft: ProjectDraft) {
        do {
            try DraftAutosaveStore().write(draft)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "HH:mm"
            autosaveStatus = "Auto-saved \(formatter.string(from: Date()))"
        } catch {
            autosaveStatus = "Auto-save failed"
        }
    }

    private func clearIconPreview(invalidated: Bool = false) {
        iconPreviewPNG = nil
        iconPreviewImage = nil
        iconPreviewAppName = ""
        iconPreviewDescription = ""
        iconPreviewVariation = 0
        iconChoice = .pending
        iconSource = .generator
        iconPreviewError = nil
        iconPreviewInvalidated = invalidated
    }

    private func uploadIconImage() {
        guard !busy, !iconGenerating, !iconUploading else { return }
        let panel = NSOpenPanel()
        panel.title = "Upload App Icon Image"
        panel.message = "Choose a PNG, JPEG, HEIC, WebP or TIFF image. It will be converted to a 1024×1024 opaque sRGB PNG for iOS 26+ (Light), with Dark and Tinted appearance variants derived automatically when the icon is written."
        panel.prompt = "Use Image"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        processUploadedIcon(from: url)
    }

    private func processUploadedIcon(from url: URL) {
        guard !busy, !iconGenerating, !iconUploading else { return }
        let appName = previewName
        let fileName = url.lastPathComponent
        iconUploading = true
        iconGenerating = true
        iconPreviewError = nil
        errorMessage = nil
        appendAgentOutput("App icon upload: processing \(fileName) to the iOS 26+ 1024×1024 opaque icon specification…")
        Task { @MainActor in
            defer {
                iconUploading = false
                iconGenerating = false
            }
            do {
                let png = try await Task.detached(priority: .userInitiated) {
                    let raw: Data
                    do {
                        raw = try Data(contentsOf: url)
                    } catch {
                        throw AppIconGeneratorError.invalidImage("the file could not be read")
                    }
                    return try AppIconGenerator.normalizeUploadedIcon(raw)
                }.value
                guard AppIconGenerator.isUsableIconPNG(png), let image = NSImage(data: png) else {
                    throw AppIconGeneratorError.processingFailed("the converted image could not be displayed")
                }
                let description = "Uploaded image: \(fileName)"
                generateIcon = true
                iconSource = .upload
                iconPreviewPNG = png
                iconPreviewImage = image
                iconPreviewAppName = appName
                iconPreviewDescription = description
                iconPreviewVariation = 0
                iconChoice = .accepted
                iconPreviewInvalidated = false
                iconPreviewError = nil
                var savedNote = ""
                if let saved = try? SavedIconStore().save(pngData: png, appName: appName, description: description, variation: 0) {
                    refreshSavedIcons()
                    savedNote = " Saved in your icon library (icon \(saved.id.prefix(8)))."
                }
                appendAgentOutput("App icon uploaded from \(fileName): center-cropped/resized to 1024×1024, alpha removed, sRGB opaque PNG — accepted automatically.\(savedNote) iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png) and Tinted (AppIcon-1024-tinted.png) appearance variants plus Contents.json will be written within AppIcon.appiconset.")
            } catch {
                iconPreviewError = "Could not use \(fileName): \(error.localizedDescription)"
                appendAgentOutput("App icon upload failed for \(fileName): \(error.localizedDescription)")
            }
        }
    }

    private func generateIconPreview(variation: Int? = nil) {
        guard !busy, !iconGenerating, !iconUploading, trimmedIconDescription.count >= 3 else { return }
        let description = trimmedIconDescription
        let appName = previewName
        let nextVariation = variation ?? (iconPreviewImage == nil ? 0 : iconPreviewVariation + 1)
        let seed = AppIconGenerator.seed(for: appName + "|" + description) &+ UInt64(nextVariation)
        iconSource = .generator
        iconGenerating = true
        iconPreviewError = nil
        iconPreviewInvalidated = false
        errorMessage = nil
        Task { @MainActor in
            defer { iconGenerating = false }
            do {
                let generated = try await AppIconGenerator.generate(description: description, appName: appName, seedOverride: seed, onProgress: { line in
                    Task { @MainActor in appendAgentOutput(line) }
                })
                guard let image = NSImage(data: generated.pngData) else {
                    throw AppIconGeneratorError.processingFailed("the preview image could not be displayed")
                }
                guard previewName == appName, trimmedIconDescription == description else { return }
                iconPreviewPNG = generated.pngData
                iconPreviewImage = image
                iconPreviewAppName = appName
                iconPreviewDescription = description
                iconPreviewVariation = nextVariation
                iconChoice = .pending
                iconPreviewInvalidated = false
                appendAgentOutput("App icon preview generated via \(generated.provider) — 1024×1024 opaque PNG (variation \(nextVariation + 1), not saved until you choose Use icon).")
                if generated.provider == AppIconGenerator.aiHordeProviderName {
                    appendAgentOutput("Free icon fallback: Pollinations was unavailable or rate-limited, so \(generated.provider) created the preview — still no AI tokens or provider keys used.")
                } else if generated.provider == AppIconGenerator.pollinationsFluxProviderName {
                    appendAgentOutput("App icon preview generated with \(generated.provider) — your saved Pollinations key is used for better prompt adherence.")
                }
            } catch {
                iconPreviewPNG = nil
                iconPreviewImage = nil
                iconChoice = .pending
                iconPreviewInvalidated = false
                iconPreviewError = error.localizedDescription
                appendAgentOutput("App icon preview stopped: \(error.localizedDescription)")
            }
        }
    }

    private func acceptIconPreview() {
        guard let png = iconPreviewPNG else { return }
        iconChoice = .accepted
        iconPreviewInvalidated = false
        iconPreviewError = nil
        errorMessage = nil
        do {
            let saved = try SavedIconStore().save(
                pngData: png,
                appName: iconPreviewAppName.isEmpty ? previewName : iconPreviewAppName,
                description: iconPreviewDescription.isEmpty ? trimmedIconDescription : iconPreviewDescription,
                variation: iconPreviewVariation
            )
            refreshSavedIcons()
            appendAgentOutput("App icon: accepted and saved for later use (icon \(saved.id.prefix(8))) — it stays selected when settings change; use Saved icons to reuse it, and AppIcon-1024.png will be written to AppIcon.appiconset when the project is created.")
        } catch {
            iconPreviewError = "This icon is accepted, but it could not be saved for later use: \(error.localizedDescription)"
            appendAgentOutput("App icon: accepted, but it could not be saved for later use: \(error.localizedDescription)")
        }
    }

    private func useSavedIcon(_ saved: SavedIcon) {
        guard let data = SavedIconStore().iconData(for: saved.id), let image = NSImage(data: data) else {
            errorMessage = "Could not read the saved app icon “\(saved.appName)” — it may have been deleted or damaged."
            return
        }
        iconPreviewPNG = data
        iconPreviewImage = image
        iconPreviewAppName = saved.appName
        iconPreviewDescription = saved.description
        iconPreviewVariation = max(0, saved.variation)
        iconChoice = .accepted
        iconSource = saved.description.hasPrefix("Uploaded image:") ? .upload : .generator
        iconPreviewInvalidated = false
        iconPreviewError = nil
        errorMessage = nil
        generateIcon = true
        showingSavedIcons = false
        appendAgentOutput("App icon: reused saved icon for \(saved.appName) — no regeneration needed; it will be written as AppIcon-1024.png when the project is created.")
    }

    private func deleteSavedIcon(_ saved: SavedIcon) {
        do {
            try SavedIconStore().delete(id: saved.id)
            refreshSavedIcons()
            appendAgentOutput("Saved app icon for \(saved.appName) deleted.")
        } catch {
            errorMessage = "Could not delete the saved app icon: \(error.localizedDescription)"
        }
    }

    private func keepCurrentIcon() {
        iconChoice = .keepCurrent
        iconPreviewInvalidated = false
        errorMessage = nil
        appendAgentOutput("App icon: kept current (no custom icon) — the bundled default app icon will be used (AppIcon-1024.png).")
    }

    private var developerIdentityCallout: some View {
        let displayName = developerIdentityName.isEmpty ? "your studio" : "\"\(developerIdentityName)\""
        let logoNote = developerIdentityHasLogo ? " and logo" : ""
        let included = useDeveloperIdentityInAbout
        let nameText = included
            ? "New apps include \(displayName)\(logoNote) on their About screen."
            : "New apps will not include a developer credit or logo."
        let hintText = developerIdentityHasLogo ? " Manage the name and logo in Settings → App." : " Add a logo in Settings → App if you want one."
        return VStack(alignment: .leading, spacing: 9) {
            Divider().opacity(0.6).padding(.vertical, 1)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: included ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.xmark")
                        .appFont(.caption)
                        .foregroundStyle(included ? appAccent : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        if experiencePolicy.isAdvanced {
                            Toggle("Include developer name and logo in the About screen", isOn: Binding(
                                get: { useDeveloperIdentityInAbout },
                                set: { newValue in
                                    useDeveloperIdentityInAbout = newValue
                                    DeveloperIdentityStore().saveIncludeInAbout(newValue)
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Turn on to credit your saved developer name and logo in this new app's About screen. Turn off to build an app without developer branding.")
                        } else {
                            Text(included ? "Developer identity included automatically" : "Developer identity is turned off in Settings")
                                .appFont(.caption, weight: .semibold)
                        }
                        Text(nameText + hintText)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
            .help("The saved developer name and logo from Settings → App can be included or omitted in new apps' About screen.")
        }
    }

    private var projectFileType: UTType {
        UTType(filenameExtension: ProjectDraft.fileExtension) ?? .json
    }

    private func refreshDeveloperIdentity() {
        let store = DeveloperIdentityStore()
        developerIdentityName = store.loadName()
        developerIdentityHasLogo = store.loadLogoPNG() != nil
        useDeveloperIdentityInAbout = developerIdentityAvailable && store.loadIncludeInAbout()
    }

    private var currentDraft: ProjectDraft {
        let hasPreview = generateIcon && iconPreviewImage != nil && iconPreviewPNG != nil
        let choice: ProjectDraft.IconChoice?
        if generateIcon {
            switch iconChoice {
            case .pending: choice = .pending
            case .accepted: choice = .accepted
            case .keepCurrent: choice = .keepCurrent
            }
        } else {
            choice = nil
        }
        let permissionValues: [String]? = selectedPermissions.isEmpty ? nil : selectedPermissions.map(\.rawValue).sorted()
        let capabilityValues: [String]? = selectedCapabilities.isEmpty ? nil : selectedCapabilities.map(\.rawValue).sorted()
        return ProjectDraft(
            name: name,
            organization: organization,
            minimum: minimum,
            version: initialVersion,
            devices: devices,
            destinationPath: destination.path,
            prompt: prompt,
            iconDescription: iconDescription,
            generateIcon: generateIcon,
            iconPreviewPNG: hasPreview ? iconPreviewPNG : nil,
            iconPreviewAppName: hasPreview ? iconPreviewAppName : nil,
            iconPreviewDescription: hasPreview ? iconPreviewDescription : nil,
            iconPreviewVariation: hasPreview ? iconPreviewVariation : nil,
            iconChoice: choice,
            iconSource: generateIcon ? iconSource : nil,
            usedSkills: activeSkills.map { ProjectDraft.SkillSnapshot(id: $0.id, name: $0.name, description: $0.description, instructions: $0.instructions, enabled: $0.enabled, builtIn: $0.builtIn) },
            usedMCPServers: draftMCPServers,
            useMCPServers: MCPStore.useDuringGeneration,
            aiProvider: aiSettings.provider.rawValue,
            aiBaseURL: aiSettings.baseURL,
            aiModel: aiSettings.model,
            externalAgent: selectedExternalAgent.map { ProjectDraft.ExternalAgentSnapshot(agent: $0) },
            developerName: DeveloperIdentityStore().loadName(),
            developerLogoPNG: DeveloperIdentityStore().loadLogoPNG() ?? Data(),
            useDeveloperIdentityInAbout: useDeveloperIdentityInAbout ? true : nil,
            selectedPermissions: permissionValues,
            capabilities: capabilityValues,
            appCategories: selectedAppCategoryList,
            extraSigning: effectiveExtraSigningEnabled ? true : (extraSigningCapabilitiesForReview.isEmpty ? nil : false),
            extraSigningTeam: extraSigningTeam.isEmpty ? nil : extraSigningTeam,
            referenceImageData: referenceImage?.data,
            referenceImageMediaType: referenceImage?.mediaType,
            referenceImageName: referenceImage?.originalName,
            adaptations: adaptations.isEmpty ? nil : adaptations,
            packages: selectedPackages.isEmpty ? nil : selectedPackages,
            lottieFiles: lottieFiles.isEmpty ? nil : lottieFiles,
            githubRepository: githubRepository,
            includeTests: includeTests ? true : nil,
            projectAgentOverrides: projectAgentOverrides.isEmpty ? nil : projectAgentOverrides,
            frameworkPluginID: effectiveFrameworkID,
            selectedDevicePluginIDs: selectedDevicePluginIDs.isEmpty ? nil : selectedDevicePluginIDs.sorted(),
            iphoneDuo: effectiveIPhoneDuo ? true : nil
        )
    }

    private func saveProjectDraft() {
        let panel = NSSavePanel()
        panel.title = "Save Project Draft"
        panel.message = "Save the New Project settings and app icon preview as a .iosproject file"
        panel.nameFieldStringValue = ProjectDraft.baseName(for: previewName)
        panel.allowedContentTypes = [projectFileType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != ProjectDraft.fileExtension {
            url = url.appendingPathExtension(ProjectDraft.fileExtension)
        }
        do {
            try currentDraft.encoded().write(to: url, options: .atomic)
            errorMessage = nil
            appendAgentOutput("Project draft saved to \(url.path).")
        } catch {
            errorMessage = "Could not save the project file: \(error.localizedDescription)"
        }
    }

    private func loadProjectDraft() {
        let panel = NSOpenPanel()
        panel.title = "Load Project Draft"
        panel.message = "Choose a .iosproject file saved by iOS Build Assistant"
        panel.allowedContentTypes = [projectFileType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let draft = try ProjectDraft.decode(contentsOf: url)
            applyDraft(draft)
            errorMessage = nil
            let loadedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : draft.name
            appendAgentOutput("Project draft loaded from \(url.path) — \(loadedName) · version \(draft.version) · \(draft.devices.rawValue).")
        } catch {
            errorMessage = "Could not load the project file: \(error.localizedDescription)"
        }
    }

    private func applyDraft(_ draft: ProjectDraft) {
        name = draft.name
        organization = draft.organization
        minimum = draft.minimum
        initialVersion = draft.version
        devices = draft.devices
        if !draft.destinationPath.isEmpty {
            destination = URL(fileURLWithPath: draft.destinationPath, isDirectory: true).standardizedFileURL
        }
        prompt = draft.prompt
        iconDescription = draft.iconDescription
        generateIcon = draft.generateIcon
        includeTests = draft.includeTests ?? false
        if let raw = draft.selectedPermissions {
            selectedPermissions = Set(raw.compactMap { AppPermission(rawValue: $0) })
            AppPermissionSelectionStore.save(selectedPermissions)
        }
        selectedAppCategories = Set(AppCategory.normalized(draft.appCategories ?? []))
        selectedPackages = SwiftPackageDependency.merged(draft.packages ?? [])
        SwiftPackageSelectionStore.save(selectedPackages)
        frameworkPluginID = draft.frameworkPluginID
        selectedDevicePluginIDs = Set(FrameworkSupport.normalizedDevicePluginIDs(draft.selectedDevicePluginIDs ?? [], frameworkID: draft.frameworkPluginID))
        iphoneDuoEnabled = draft.iphoneDuo ?? false
        frameworkAutoPermissions = []
        syncFrameworkPermissions()
        lottieFiles = draft.lottieFiles ?? []
        lottieError = nil
        githubRepository = draft.githubRepository
        let loadedCapabilities = normalizedCapabilities(Set((draft.capabilities ?? []).compactMap { AppleCapability(rawValue: $0) }))
        if let flag = draft.extraSigning {
            extraSigningEnabled = flag
        } else {
            extraSigningEnabled = loadedCapabilities.contains(where: \.requiresExtraSigning)
        }
        extraSigningTeam = draft.extraSigningTeam ?? ""
        selectedCapabilities = extraSigningEnabled ? loadedCapabilities : loadedCapabilities.filter { !$0.requiresExtraSigning }
        if permissionsLoaded { AppleCapabilitySelectionStore.save(selectedCapabilities) }
        if let imageData = draft.referenceImageData,
           let restored = try? ReferenceImageAttachment(storedData: imageData, mediaType: draft.referenceImageMediaType ?? "image/png", originalName: draft.referenceImageName) {
            referenceImage = restored
        } else {
            referenceImage = nil
        }
        referenceImageError = nil
        referenceImageLoading = false
        referenceDropTargeted = false
        if let snapshot = draft.externalAgent {
            let enabled = ExternalAgentStore.enabledAgents()
            externalAgents = enabled
            selectedExternalAgentID = enabled.first(where: { $0.id == snapshot.id })?.id
        } else {
            selectedExternalAgentID = nil
        }
        adaptations = draft.adaptations ?? []
        restoreDraftEnvironment(draft)
        clearIconPreview()
        iconSource = draft.iconSource ?? .generator
        errorMessage = nil
        guard generateIcon else { return }
        if let data = draft.iconPreviewPNG {
            if AppIconGenerator.isUsableIconPNG(data), let image = NSImage(data: data) {
                iconPreviewPNG = data
                iconPreviewImage = image
                iconPreviewAppName = previewName
                iconPreviewDescription = draft.iconPreviewDescription ?? trimmedIconDescription
                iconPreviewVariation = max(0, draft.iconPreviewVariation ?? 0)
                iconSource = draft.iconSource ?? .generator
                switch draft.iconChoice ?? .pending {
                case .pending: iconChoice = .pending
                case .accepted: iconChoice = .accepted
                case .keepCurrent: iconChoice = .keepCurrent
                }
                iconPreviewInvalidated = false
            } else {
                iconPreviewInvalidated = true
                appendAgentOutput("Saved app icon preview is not a usable 1024×1024 opaque PNG — press Preview icon and choose Use icon or Keep current.")
            }
        } else if draft.iconChoice == .accepted || draft.iconChoice == .keepCurrent {
            iconPreviewInvalidated = true
            appendAgentOutput("Saved project file did not include a usable app icon preview — press Preview icon and choose Use icon or Keep current.")
        }
    }

    private func restoreDraftEnvironment(_ draft: ProjectDraft) {
        projectAgentOverrides = draft.projectAgentOverrides ?? ProjectAgentOverrides()
        // Used Agent Skills: restore their definitions and enabled state so the
        // draft can be continued later even if the skill was edited or removed.
        if let skillSnapshots = draft.usedSkills {
            let store = SkillsStore()
            var changed = false
            for snapshot in skillSnapshots where SkillsStore.isValidID(snapshot.id) {
                let skill = AgentSkill(id: snapshot.id, name: snapshot.name, description: snapshot.description, instructions: snapshot.instructions, enabled: snapshot.enabled, builtIn: snapshot.builtIn)
                if (try? store.save(skill)) != nil { changed = true }
            }
            refreshSkills()
            if changed {
                NotificationCenter.default.post(name: .skillsChanged, object: nil)
                appendAgentOutput("Restored \(skillSnapshots.count) used Agent Skill\(skillSnapshots.count == 1 ? "" : "s") from the draft.")
            }
        }
        // Used MCP servers: restore the master switch and upsert the saved
        // server configuration (tokens stay in the protected token file).
        if let useMCP = draft.useMCPServers {
            MCPStore.setUseDuringGeneration(useMCP)
        }
        if let mcpSnapshots = draft.usedMCPServers {
            var servers = MCPStore.load()
            for snapshot in mcpSnapshots {
                let restoredTransport = snapshot.transport.flatMap { MCPTransport(rawValue: $0) } ?? .http
                var config = MCPServerConfig(
                    id: snapshot.id,
                    name: snapshot.name,
                    url: snapshot.url,
                    enabled: snapshot.enabled,
                    builtIn: snapshot.builtIn,
                    transport: restoredTransport,
                    command: snapshot.command ?? "",
                    arguments: snapshot.arguments ?? [],
                    environment: snapshot.environment ?? [:]
                )
                if let existing = servers.first(where: { $0.id == snapshot.id }) {
                    config.allowAgentTools = existing.allowAgentTools
                }
                if let index = servers.firstIndex(where: { $0.id == snapshot.id }) {
                    servers[index] = config
                } else {
                    servers.append(config)
                }
            }
            MCPStore.save(servers)
            if !mcpSnapshots.isEmpty {
                appendAgentOutput("Restored MCP server selection: \(mcpSnapshots.map(\.name).joined(separator: ", ")).")
            }
        }
        // Developer identity: snapshot in the draft. The logo is stored in
        // Application Support (never UserDefaults); the draft carries a PNG
        // snapshot so loading it restores both fields. Older drafts without
        // these fields leave the current identity untouched.
        if draft.developerName != nil || draft.developerLogoPNG != nil {
            let store = DeveloperIdentityStore()
            if store.restoreFromDraft(name: draft.developerName, logoPNG: draft.developerLogoPNG) {
                appendAgentOutput("Restored developer identity from the draft — logo stored in Application Support.")
            }
        }
        useDeveloperIdentityInAbout = draft.useDeveloperIdentityInAbout ?? false
        refreshDeveloperIdentity()
        // Prompt provider/model selection (never the API token): restore or seed
        // the saved choice without changing the global AI Settings default.
        if let providerRaw = draft.aiProvider, let provider = AIProviderKind(rawValue: providerRaw) {
            let restoredBase = draft.aiBaseURL ?? provider.defaultBaseURL
            let restoredModel = draft.aiModel ?? provider.defaultModel
            let restoredProfiles = AIProfileStore.upsert(provider: provider, baseURL: restoredBase, model: restoredModel)
            profiles = restoredProfiles
            let restoredKey = AIProfile(provider: provider, baseURL: restoredBase, model: restoredModel).key
            if let match = restoredProfiles.first(where: { $0.key == restoredKey }) {
                applyPromptProfile(match)
            }
            refreshAI()
        }
    }

    // MARK: - Adapt existing project

    private func chooseAdaptProject() {
        showingAdaptPicker = true
    }

    private func loadAdaptProjectFromDatabase(id: String) {
        adaptLoading = true
        adaptError = nil
        adaptSuccess = nil
        Task {
            do {
                let materialized = try await Task.detached(priority: .userInitiated) {
                    try ProjectFileStore.materialize(projectID: id, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                }.value
                adaptLoading = false
                let target = materialized.xcodeProject ?? materialized.folder
                loadAdaptProject(url: target)
            } catch {
                adaptLoading = false
                adaptError = error.localizedDescription
                appendAgentOutput("Could not load project from database: \(error.localizedDescription)")
            }
        }
    }

    private func importAdaptProjectFromDisk() {
        let panel = NSOpenPanel()
        panel.message = "Import an existing project folder, .xcodeproj, .xcworkspace or .iosproject into settings.sqlite3"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            adaptLoading = true
            adaptError = nil
            Task {
                do {
                    let sync = try await Task.detached(priority: .userInitiated) {
                        try ProjectFileStore.importProject(from: url, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                    }.value
                    appendAgentOutput("Imported \(sync.project.name) into settings.sqlite3: \(sync.inserted) new, \(sync.updated) updated, \(sync.unchanged) unchanged files.")
                    adaptLoading = false
                    loadAdaptProjectFromDatabase(id: sync.project.id)
                } catch {
                    adaptLoading = false
                    adaptError = error.localizedDescription
                }
            }
        }
    }

    private func autosaveDraftForCurrentChange() {
        guard autosaveReady, !adaptMode else { return }
        scheduleAutosave(currentDraft)
    }

    private func handlePermissionsChanged(_ value: Set<AppPermission>) {
        guard permissionsLoaded else { return }
        AppPermissionSelectionStore.save(value)
        if autosaveReady && !adaptMode {
            scheduleAutosave(currentDraft)
        }
        if adaptMode && adaptedProject != nil {
            // Remember manual ticks in the project's .iosproject draft and the
            // project_files table immediately (debounced), so loading the
            // project again restores the same checked permissions.
            permissionPersistTask?.cancel()
            permissionPersistTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                persistPermissionsToAdaptProject()
            }
        }
    }

    private func handleCapabilitiesChanged(_ value: Set<AppleCapability>) {
        guard permissionsLoaded else { return }
        if autosaveReady && !adaptMode {
            AppleCapabilitySelectionStore.save(value)
            scheduleAutosave(currentDraft)
        }
        if adaptMode && adaptedProject != nil {
            permissionPersistTask?.cancel()
            permissionPersistTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                persistPermissionsToAdaptProject()
            }
        }
    }

    private func adaptDraftIncludingSelectedPermissions() -> ProjectDraft? {
        guard let project = adaptedProject else { return nil }
        var draft: ProjectDraft
        if let existing = adaptBaseDraft {
            draft = existing
        } else if let onDisk = try? ProjectDraft.decode(contentsOf: project.projectFileURL) {
            draft = onDisk
        } else {
            draft = ProjectDraft(
                name: project.name,
                organization: project.organization,
                minimum: project.minimum,
                version: project.version,
                devices: project.devices,
                destinationPath: project.folder.deletingLastPathComponent().path
            )
        }
        draft.selectedPermissions = selectedPermissions.isEmpty ? nil : selectedPermissions.map(\.rawValue).sorted()
        draft.capabilities = selectedCapabilities.isEmpty ? nil : selectedCapabilities.map(\.rawValue).sorted()
        draft.frameworkPluginID = effectiveFrameworkID
        draft.selectedDevicePluginIDs = selectedDevicePluginIDs.isEmpty ? nil : selectedDevicePluginIDs.sorted()
        draft.iphoneDuo = effectiveIPhoneDuo ? true : nil
        draft.appCategories = selectedAppCategoryList
        draft.packages = selectedPackages.isEmpty ? nil : selectedPackages
        draft.lottieFiles = lottieFiles.isEmpty ? nil : lottieFiles
        if let githubRepository { draft.githubRepository = githubRepository }
        draft.externalAgent = selectedExternalAgent.map { ProjectDraft.ExternalAgentSnapshot(agent: $0) }
        return draft
    }

    private func persistPermissionsToAdaptProject() {
        guard adaptMode, let project = adaptedProject, let draft = adaptDraftIncludingSelectedPermissions() else { return }
        do {
            try draft.encoded().write(to: project.projectFileURL, options: .atomic)
            AgentCheckpointStore.updateLatestProjectFileSnapshot(projectFolder: project.folder)
            adaptBaseDraft = draft
            adaptations = draft.adaptations ?? []
            syncAdaptedProjectToDatabase(folder: project.folder)
            let permissionText = selectedPermissions.isEmpty ? "none selected" : selectedPermissions.map(\.displayName).sorted().joined(separator: ", ")
            let capabilityText = selectedCapabilities.isEmpty ? "none selected" : selectedCapabilities.map(\.shortName).sorted().joined(separator: ", ")
            appendAgentOutput("Settings saved in the project draft and database — permissions: \(permissionText); capabilities: \(capabilityText).")
        } catch {
            appendAgentOutput("Warning: could not save the settings in the project draft: \(error.localizedDescription)")
        }
    }

    private func syncAdaptedProjectToDatabase(folder: URL) {
        do {
            let syncedResult: ProjectSyncResult?
            if let frameworkID = effectiveFrameworkID {
                syncedResult = try ProjectFileStore.saveProject(folder: folder, frameworkPluginID: frameworkID, selectedDevicePluginIDs: Array(selectedDevicePluginIDs).sorted(), iphoneDuo: effectiveIPhoneDuo)
            } else {
                syncedResult = try ProjectFileStore.syncProject(folder: folder)
            }
            if let synced = syncedResult {
                appendAgentOutput("Project database updated: \(synced.project.fileCount) files in settings.sqlite3 (\(synced.inserted) new, \(synced.updated) updated, \(synced.deleted) deleted).")
            }
        } catch {
            appendAgentOutput("Warning: could not update the project in the database: \(error.localizedDescription)")
        }
    }

    private func loadAdaptProject(url: URL, focusPromptOnLoad: Bool = false, initialPrompt: String? = nil) {
        adaptLoading = true
        adaptError = nil
        adaptSuccess = nil
        errorMessage = nil
        adaptedProject = nil
        adaptResultChanged = []
        adaptChangedSwiftPaths = []
        lottieFiles = []
        lottieError = nil
        agentOutput = []
        prompt = ""
        generateIcon = false
        iconDescription = ""
        clearIconPreview()
        Task {
            do {
                var loaded = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter.load(from: url)
                }.value
                revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: loaded.folder)?.manifest
                adaptLoading = false
                let fileExists = FileManager.default.fileExists(atPath: loaded.projectFileURL.path)
                let baseDraft: ProjectDraft
                if fileExists, let existingDraft = try? ProjectDraft.decode(contentsOf: loaded.projectFileURL) {
                    // The live project is authoritative for its current version
                    // (for example 0.1.1 in the Xcode project / project.yml),
                    // even when an older .iosproject draft still says 0.1.0.
                    var syncedDraft = existingDraft
                    let recordedTasks = existingDraft.adaptations ?? []
                    if existingDraft.versionBumpedForTasks != true,
                       !recordedTasks.isEmpty,
                       loaded.version == NewProjectRequest.defaultVersion,
                       existingDraft.version == NewProjectRequest.defaultVersion {
                        // One-time migration for projects edited before automatic
                        // task version bumps: replay the recorded tasks (minor for
                        // small/localized edits, major for complex ones).
                        let migrated = try? await Task.detached(priority: .userInitiated) {
                            try ProjectAdapter.migrateLegacyTaskVersions(for: loaded, adaptations: recordedTasks, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                        }.value
                        if let migrated {
                            syncedDraft.version = migrated
                            syncedDraft.versionBumpedForTasks = true
                            try? syncedDraft.encoded().write(to: loaded.projectFileURL, options: .atomic)
                            let reloadValue = try? await Task.detached(priority: .userInitiated) {
                                try ProjectAdapter.load(from: url)
                            }.value
                            if let reloaded = reloadValue {
                                loaded = reloaded
                            }
                        } else {
                            syncedDraft.version = loaded.version
                        }
                    } else {
                        syncedDraft.version = loaded.version
                        if !recordedTasks.isEmpty, syncedDraft.versionBumpedForTasks != true {
                            syncedDraft.versionBumpedForTasks = true
                            try? syncedDraft.encoded().write(to: loaded.projectFileURL, options: .atomic)
                        }
                    }
                    baseDraft = syncedDraft
                } else {
                    baseDraft = ProjectDraft(
                        name: loaded.name,
                        organization: loaded.organization,
                        minimum: loaded.minimum,
                        version: loaded.version,
                        devices: loaded.devices,
                        destinationPath: loaded.folder.deletingLastPathComponent().path
                    )
                }
                adaptedProject = loaded
                frameworkPluginID = loaded.frameworkPluginID
                selectedDevicePluginIDs = Set(FrameworkSupport.normalizedDevicePluginIDs(loaded.selectedDevicePluginIDs, frameworkID: loaded.frameworkPluginID))
                iphoneDuoEnabled = loaded.frameworkPluginID == FrameworkSupport.capacitorID && loaded.iphoneDuo
                let loadedFrameworkPermissions = FrameworkSupport.requiredPermissions(frameworkID: loaded.frameworkPluginID, devicePluginIDs: Array(selectedDevicePluginIDs))
                frameworkAutoPermissions = Set(loadedFrameworkPermissions)
                let savedCategories = baseDraft.appCategories ?? ProjectFileStore.project(folder: loaded.folder)?.appCategories ?? []
                selectedAppCategories = Set(AppCategory.normalized(savedCategories))
                projectAgentOverrides = ProjectAgentOverridesStore.load(folder: loaded.folder)
                if projectAgentOverrides.isEmpty, let savedOverrides = baseDraft.projectAgentOverrides {
                    projectAgentOverrides = savedOverrides
                    ProjectAgentOverridesStore.save(savedOverrides, folder: loaded.folder)
                }
                terminalTranscript.bind(to: loaded.folder)
                if let preference = ProjectPromptModelStore.load(folder: loaded.folder) {
                    restorePromptModel(preference)
                    let modelText = preference.model.trimmingCharacters(in: .whitespacesAndNewlines)
                    appendAgentOutput("Continuing \(loaded.name) with the model it was created or last edited with: \(preference.provider)\(modelText.isEmpty ? "" : " · \(modelText)").")
                }
                includeTests = loaded.hasTestTarget
                if loaded.hasTestTarget {
                    appendAgentOutput("Unit tests detected: \(UnitTestSupport.testTargetName(for: loaded.name))/ — 'Generate / update unit tests' is on for this project.")
                }
                adaptations = baseDraft.adaptations ?? []
                let declaredSet = AppPermission.declaredPermissions(inProject: loaded.folder)
                projectDeclaredPermissionKeys = AppPermission.inspectProject(folder: loaded.folder).declaredKeys
                let savedDraftPermissions = Set((baseDraft.selectedPermissions ?? []).compactMap { AppPermission(rawValue: $0) })
                let restoredPermissions = declaredSet.union(savedDraftPermissions).union(loadedFrameworkPermissions)
                let declaredCapabilities = AppleCapability.declaredCapabilities(inProject: loaded.folder)
                let savedDraftCapabilities = Set((baseDraft.capabilities ?? []).compactMap { AppleCapability(rawValue: $0) })
                let restoredCapabilities = normalizedCapabilities(declaredCapabilities.union(savedDraftCapabilities))
                var mergedBaseDraft = baseDraft
                var draftChanged = false
                if mergedBaseDraft.frameworkPluginID != loaded.frameworkPluginID {
                    mergedBaseDraft.frameworkPluginID = loaded.frameworkPluginID
                    draftChanged = true
                }
                let loadedDeviceList = selectedDevicePluginIDs.isEmpty ? nil : selectedDevicePluginIDs.sorted()
                if mergedBaseDraft.selectedDevicePluginIDs != loadedDeviceList {
                    mergedBaseDraft.selectedDevicePluginIDs = loadedDeviceList
                    draftChanged = true
                }
                let loadedDuoValue = (loaded.frameworkPluginID == FrameworkSupport.capacitorID && loaded.iphoneDuo) ? true : nil
                if mergedBaseDraft.iphoneDuo != loadedDuoValue {
                    mergedBaseDraft.iphoneDuo = loadedDuoValue
                    draftChanged = true
                }
                if restoredPermissions != savedDraftPermissions {
                    mergedBaseDraft.selectedPermissions = restoredPermissions.isEmpty ? nil : restoredPermissions.map(\.rawValue).sorted()
                    draftChanged = true
                }
                if restoredCapabilities != savedDraftCapabilities {
                    mergedBaseDraft.capabilities = restoredCapabilities.isEmpty ? nil : restoredCapabilities.map(\.rawValue).sorted()
                    draftChanged = true
                }
                if draftChanged && fileExists {
                    try? mergedBaseDraft.encoded().write(to: loaded.projectFileURL, options: .atomic)
                }
                adaptBaseDraft = mergedBaseDraft
                selectedPermissions = restoredPermissions
                AppPermissionSelectionStore.save(restoredPermissions)
                adaptDeclaredCapabilities = declaredCapabilities
                adaptHasGit = LocalGitHistory.hasGitRepository(loaded.folder)
                selectedCapabilities = restoredCapabilities
                let projectYMLText = (try? String(contentsOf: loaded.folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
                let existingPackages = SwiftPackageDependency.declared(in: projectYMLText)
                selectedPackages = SwiftPackageDependency.merged(existingPackages + (baseDraft.packages ?? []))
                if !selectedPackages.isEmpty {
                    appendAgentOutput("Existing SPM packages detected: \(selectedPackages.map(\.packageLabel).joined(separator: "; ")).")
                }
                lottieFiles = loadLottieFilesFromProject(loaded, fallback: baseDraft.lottieFiles)
                if !lottieFiles.isEmpty {
                    appendAgentOutput("Existing Lottie animations detected in Resources/Lottie: \(lottieFiles.map(\.summary).joined(separator: ", ")).")
                }
                githubRepository = GitHubPublisher.linkedRepository(forFolder: loaded.folder)?.fullName ?? baseDraft.githubRepository
                if !declaredCapabilities.isEmpty {
                    appendAgentOutput("Existing capabilities detected: \(AppleCapability.expanded(selected: declaredCapabilities).map(\.displayName).joined(separator: ", ")). Tick additional capabilities below to add them when applying changes.")
                }
                let enabledAgents = ExternalAgentStore.enabledAgents()
                externalAgents = enabledAgents
                if let snapshot = mergedBaseDraft.externalAgent, let agent = enabledAgents.first(where: { $0.id == snapshot.id }) {
                    selectedExternalAgentID = agent.id
                } else {
                    selectedExternalAgentID = nil
                }
                appendAgentOutput("Loaded \(loaded.name) from the project database — \(loaded.swiftFiles.count) Swift files, \(loaded.iconURL == nil ? "no custom icon" : "custom app icon").")
                appendAgentOutput("Source folder: \(loaded.sourceRoot.path)")
                appendAgentOutput("Project file: \(loaded.projectFileURL.path) — \(fileExists ? "existing prompts and settings will be kept and overwritten automatically after each adaptation" : "will be created and saved automatically after each adaptation").")
                syncAdaptedProjectToDatabase(folder: loaded.folder)
                if let initialPrompt, !initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    prompt = initialPrompt
                    adaptStep = .change
                    focusedField = .prompt
                } else if focusPromptOnLoad {
                    adaptStep = .change
                    focusedField = .prompt
                }
            } catch {
                adaptLoading = false
                adaptError = error.localizedDescription
                appendAgentOutput("Could not load project: \(error.localizedDescription)")
            }
        }
    }

    private func refreshDeclaredPermissions(for folder: URL) {
        Task.detached(priority: .userInitiated) { [folder] in
            let declared = AppPermission.declaredPermissions(inProject: folder)
            let keys = AppPermission.inspectProject(folder: folder).declaredKeys
            await MainActor.run {
                self.projectDeclaredPermissionKeys = keys
                let merged = self.selectedPermissions.union(declared)
                self.selectedPermissions = merged
                AppPermissionSelectionStore.save(merged)
                if self.adaptBaseDraft != nil {
                    self.adaptBaseDraft?.selectedPermissions = merged.isEmpty ? nil : merged.map(\.rawValue).sorted()
                }
            }
        }
    }

    private func applyPermissionsOnly(for adapted: AdaptableProject) {
        if !activeLottieFiles.isEmpty {
            _ = syncLottieFilesToProject(adapted, files: activeLottieFiles)
        }
        let permissions = effectivePermissions
        let capabilities = Array(selectedCapabilities)
        guard !permissions.isEmpty || !capabilities.isEmpty else { return }
        errorMessage = nil
        adaptError = nil
        adaptSuccess = nil
        busy = true
        focusedField = nil
        agentOutput = []
        agentStartedAt = Date()
        let pendingCapabilityNames = pendingCapabilities.map(\.displayName)
        activity = "Updating capabilities & Info.plist settings for \(adapted.name)…"
        if !permissions.isEmpty {
            appendAgentOutput("Applying permissions without an AI prompt: \(permissions.map(\.displayName).joined(separator: ", "))")
        }
        if !pendingCapabilityNames.isEmpty {
            appendAgentOutput("Adding capabilities without an AI prompt: \(pendingCapabilityNames.joined(separator: ", "))")
        }
        let permissionSummary = permissions.map(\.displayName).joined(separator: ", ")
        let capabilitySummaryText = pendingCapabilityNames.isEmpty ? "" : pendingCapabilityNames.joined(separator: ", ")
        let appliedSummaryParts = [
            permissionSummary.isEmpty ? nil : "permissions: \(permissionSummary)",
            capabilitySummaryText.isEmpty ? nil : "capabilities: \(capabilitySummaryText)",
        ].compactMap { $0 }
        let appliedSummary = "Update settings — " + appliedSummaryParts.joined(separator: "; ")
        let packagesForSettingsApply = selectedPackages
        agentTask = Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter(project: adapted, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                        .apply(files: [], appIconPNG: nil, versionBump: nil, permissions: permissions, capabilities: capabilities, packages: packagesForSettingsApply, commitMessage: "Edit with AI: update capabilities & settings")
                }.value
                try Task.checkCancellation()
                refreshDeclaredPermissions(for: adapted.folder)
                adaptDeclaredCapabilities = AppleCapability.declaredCapabilities(inProject: adapted.folder)
                finishAdapt(result, project: adapted, iconOnly: false, appliedPrompt: appliedSummary, appliedIconPNG: nil, appliedIconDescription: "", appliedIconVariation: 0, provider: "Local", model: "Capabilities & Info.plist")
            } catch {
                if isStopError(error) || Task.isCancelled {
                    handleAgentStopped(adapt: true)
                    return
                }
                busy = false
                activity = nil
                agentStartedAt = nil
                adaptError = error.localizedDescription
                appendAgentOutput("Stopped: \(error.localizedDescription)")
            }
        }
    }

    private func adaptProject() {
        errorMessage = nil
        adaptError = nil
        adaptSuccess = nil
        guard let adapted = adaptedProject else {
            adaptError = "Open an existing project first."
            return
        }
        if let iconIssue {
            errorMessage = iconIssue
            return
        }
        let iconPNG = approvedIconPNG
        if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests {
            if iconPNG == nil {
                guard hasPendingPermissionChanges || hasPendingCapabilityChanges else {
                    errorMessage = "Describe the change you want, select missing permissions or capabilities, or turn on a replacement icon and choose Use icon."
                    return
                }
                applyPermissionsOnly(for: adapted)
                return
            }
            busy = true
            focusedField = nil
            agentOutput = []
            agentStartedAt = Date()
            activity = "Replacing the app icon of \(adapted.name)…"
            appendAgentOutput("Starting app icon replacement for \(adapted.name)…")
            if !activeLottieFiles.isEmpty {
                _ = syncLottieFilesToProject(adapted, files: activeLottieFiles)
            }
            let iconPermissions = effectivePermissions
            let iconCapabilities = Array(selectedCapabilities)
            let packagesForIconApply = selectedPackages
            agentTask = Task {
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        try ProjectAdapter(project: adapted, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                            .apply(files: [], appIconPNG: iconPNG, versionBump: .minor, permissions: iconPermissions, capabilities: iconCapabilities, packages: packagesForIconApply, commitMessage: "Edit with AI: replace app icon")
                    }.value
                    try Task.checkCancellation()
                    adaptDeclaredCapabilities = AppleCapability.declaredCapabilities(inProject: adapted.folder)
                    finishAdapt(result, project: adapted, iconOnly: true, appliedPrompt: "", appliedIconPNG: iconPNG, appliedIconDescription: iconPreviewDescription.isEmpty ? trimmedIconDescription : iconPreviewDescription, appliedIconVariation: iconPreviewVariation, provider: aiSettings.provider.rawValue, model: aiSettings.trimmedModel)
                } catch {
                    if isStopError(error) || Task.isCancelled {
                        handleAgentStopped(adapt: true)
                        return
                    }
                    busy = false
                    activity = nil
                    agentStartedAt = nil
                    adaptError = error.localizedDescription
                    appendAgentOutput("Stopped: \(error.localizedDescription)")
                }
            }
            return
        }
        let idea = generationBasePrompt
        guard idea.count >= 4 else {
            errorMessage = "Describe the change in a few words — for example “Add a Leaderboard” — or attach a screenshot."
            return
        }
        guard aiReady else {
            errorMessage = selectedExternalAgent?.validationError ?? aiSettings.validationError(token: aiKey) ?? "Configure an AI provider in Settings."
            return
        }
        let settings = aiSettings
        let key = aiKey
        let selectedAgent = selectedExternalAgent
        let active = activeSkills
        let adaptPermissions = effectivePermissions
        let adaptCapabilities = Array(selectedCapabilities)
        if !adaptPermissions.isEmpty {
            appendAgentOutput("Permissions selected/detected: \(adaptPermissions.map(\.displayName).joined(separator: ", "))")
        }
        if !adaptCapabilities.isEmpty {
            appendAgentOutput("Capabilities selected: \(AppleCapability.effective(selected: Set(adaptCapabilities), permissions: adaptPermissions).map(\.displayName).joined(separator: ", "))")
        }
        if hasPendingCapabilityChanges {
            appendAgentOutput("New capabilities will be added to the project: \(pendingCapabilities.map(\.displayName).joined(separator: ", ")).")
        }
        let request = NewProjectRequest(
            name: adapted.name,
            organization: adapted.organization,
            minimum: adapted.minimum,
            version: adapted.version,
            devices: adapted.devices,
            destination: adapted.folder.deletingLastPathComponent(),
            includeTests: includeTests
        )
        let taskClassification = ProjectAdapter.editRoutingClassification(prompt: idea, for: adapted)
        let versionBump: ProjectVersionBump = taskClassification.isSmall ? .minor : .major
        let projectedVersion = ProjectVersionResolver.bump(adapted.version, by: versionBump)
        busy = true
        focusedField = nil
        agentOutput = []
        terminalTranscript.reset()
        terminalTranscript.bind(to: adapted.folder)
        agentStartedAt = Date()
        appendAgentOutput("Starting adaptation of \(adapted.name)…")
        if let command = activeSlashExpansion.command {
            appendAgentOutput("Slash command /\(command.name) expanded\(activeSlashExpansion.arguments.isEmpty ? "" : " with arguments: \(activeSlashExpansion.arguments)") — prompt now \(idea.count) characters.")
        }
        appendAgentOutput("Request: \(idea)")
        if trimmedPrompt.isEmpty, referenceImage != nil {
            appendAgentOutput("Using the default visual-polish prompt for the attached screenshot (empty change request).")
        }
        if includeTests {
            appendAgentOutput("Unit tests: Swift Testing generation/update enabled — 1–3 focused files in \(UnitTestSupport.testTargetName(for: adapted.name))/ will be validated with swiftc -parse; project.yml target and scheme Test action ensured.")
        }
        appendAgentOutput("Task size: \(versionBump.label) — project version will update from \(adapted.version) to \(projectedVersion) when applied.")
        if iconPNG != nil {
            appendAgentOutput("A replacement app icon will be applied too.")
        } else {
            appendAgentOutput("The current app icon stays unchanged.")
        }
        if !activeLottieFiles.isEmpty {
            let copied = syncLottieFilesToProject(adapted, files: activeLottieFiles)
            if !copied.isEmpty {
                appendAgentOutput("Latest uploaded Lottie animation\(copied.count == 1 ? "" : "s") copied into the project folder before the agent runs: \(copied.joined(separator: ", ")). The prompt instructs the agent to use the latest file with the Lottie SPM package.")
            }
        }
        activity = selectedAgent.map { "Asking \($0.trimmedName) to adapt \(adapted.name)…" } ?? "Asking \(settings.provider.rawValue) to adapt \(adapted.name)…"
        let editSessionID = BackgroundSessionCenter.shared.begin(kind: .aiEdit, title: "Edit with AI · \(adapted.name)", projectName: adapted.name, projectFolder: adapted.folder.path)
        agentTask = Task {
            do {
                var runContext = adapted.adaptContext.withRecentFiles(adaptations.last?.files ?? [])
                runContext.frameworkPluginID = frameworkPluginID ?? adapted.frameworkPluginID
                runContext.selectedDevicePluginIDs = Array(selectedDevicePluginIDs)
                runContext.iphoneDuo = effectiveIPhoneDuo
                let agentResult = try await CodingAgent.generate(
                    request: request,
                    prompt: idea,
                    settings: settings,
                    token: key,
                    skills: active,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    adaptContext: runContext,
                    tierSwitchPrompt: { prompt in
                        await requestTierSwitch(prompt)
                    },
                    selectedPermissions: adaptPermissions,
                    selectedCapabilities: adaptCapabilities,
                    selectedPackages: selectedPackages,
                    lottieFiles: activeLottieFiles,
                    includeTests: includeTests,
                    referenceImage: referenceImage,
                    externalAgent: selectedAgent,
                    workspaceRoot: adapted.folder,
                    toolApproval: { request in
                        AgentToolApprovalPrompt.request(request)
                    },
                    terminalTranscript: terminalTranscript,
                    projectAgentOverrides: projectAgentOverrides,
                    steering: steeringQueue,
                    onOutput: { line in
                        appendAgentOutput(line)
                    }
                )
                let approved = await approvePlanIfNeeded(agentResult, projectName: adapted.name, adapting: true)
                guard approved else {
                    agentTask = nil
                    busy = false
                    activity = nil
                    agentStartedAt = nil
                    if planOnlyStopped {
                        BackgroundSessionCenter.shared.finish(id: editSessionID, status: .completed, summary: "Plan only — nothing written.", outputTail: agentOutput.joined(separator: "\n"))
                    } else {
                        BackgroundSessionCenter.shared.finish(id: editSessionID, status: .cancelled, summary: "Cancelled at plan approval.", outputTail: agentOutput.joined(separator: "\n"))
                    }
                    return
                }
                let files = agentResult.files
                let generatedTests = files.contains { UnitTestSupport.isTestFilePath($0.path, appName: adapted.name) }
                let shouldIncludeTests = includeTests || generatedTests
                if generatedTests && !includeTests { includeTests = true }
                let packages = FrameworkSupport.isWebFramework(runContext.frameworkPluginID) ? [] : SwiftPackageDependency.merged(selectedPackages + agentResult.packages)
                try Task.checkCancellation()
                activity = "Applying \(files.count) file change\(files.count == 1 ? "" : "s") to \(adapted.name)…"
                let checkpointProfile = selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)"
                let checkpointPrompt = idea
                let checkpointResponse = files.map(\.path).joined(separator: "\n")
                let adaptFrameworkID = runContext.frameworkPluginID
                let adaptDevicePlugins = runContext.selectedDevicePluginIDs
                let adaptIPhoneDuo = runContext.iphoneDuo
                if adaptFrameworkID == FrameworkSupport.capacitorID {
                    if FrameworkSupport.updateCapacitorPackageJSON(in: adapted.folder, devicePluginIDs: adaptDevicePlugins, iphoneDuo: adaptIPhoneDuo) {
                        appendAgentOutput("Capacitor package.json updated for device plugins: \(adaptDevicePlugins.isEmpty ? "core only" : adaptDevicePlugins.joined(separator: ", "))\(adaptIPhoneDuo ? " + iPhone Duo (@erkamyaman/capacitor-foldable)" : "")")
                    }
                    if FrameworkScaffold.updateCapacitorBridgeForIPhoneDuo(in: adapted.folder, appName: adapted.name, iphoneDuo: adaptIPhoneDuo) {
                        appendAgentOutput(adaptIPhoneDuo ? "Capacitor bridge uses FoldableBridgeViewController for iPhone Duo." : "Capacitor bridge restored to CAPBridgeViewController.")
                    }
                    if adaptIPhoneDuo {
                        writeFoldableWebFilesIfMissing(folder: adapted.folder, appName: adapted.name)
                    }
                }
                if adaptFrameworkID == FrameworkSupport.tauriID {
                    if FrameworkSupport.updateTauriProjectFiles(in: adapted.folder, appName: adapted.name, devicePluginIDs: adaptDevicePlugins) {
                        appendAgentOutput("Tauri Rust core updated for device plugins: \(adaptDevicePlugins.isEmpty ? "no native plugins" : adaptDevicePlugins.joined(separator: ", ")).")
                    }
                }
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter(project: adapted, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                        .apply(files: files, appIconPNG: iconPNG, versionBump: versionBump, permissions: adaptPermissions, capabilities: adaptCapabilities, packages: packages, includeTests: shouldIncludeTests, commitMessage: LocalGitHistory.editPromptSummary(idea), checkpointPrompt: checkpointPrompt, checkpointResponse: checkpointResponse, checkpointProfile: checkpointProfile)
                }.value
                let agentProvider = selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? settings.provider.rawValue
                let agentModel = selectedAgent?.trimmedModelOverride ?? settings.trimmedModel
                AgentMemoryStore().add(appName: adapted.name, prompt: idea, files: files, provider: agentProvider, model: agentModel)
                if let plan = editedPlanOverride ?? agentResult.plan { AgentPlanStore.save(plan, folder: adapted.folder) }
                finishAdapt(result, project: adapted, iconOnly: false, appliedPrompt: idea, appliedIconPNG: iconPNG, appliedIconDescription: iconPNG != nil ? (iconPreviewDescription.isEmpty ? trimmedIconDescription : iconPreviewDescription) : "", appliedIconVariation: iconPreviewVariation, provider: agentProvider, model: agentModel)
                BackgroundSessionCenter.shared.finish(id: editSessionID, status: .completed, summary: "Done: \(result.summary). Existing features were kept.", outputTail: agentOutput.joined(separator: "\n"))
                if selectedAgent == nil {
                    let distillSettings = settings
                    let distillToken = key
                    let distillFolder = adapted.folder
                    let distillName = adapted.name
                    let distillPrompt = idea
                    let distillFiles = files
                    let distillOutcome = "Applied edit: \(result.summary); version \(result.version); files: \(result.changedFiles.prefix(20).joined(separator: ", "))"
                    let distillProfile = "\(settings.provider.rawValue) · \(settings.trimmedModel)"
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
            } catch {
                if isStopError(error) || Task.isCancelled {
                    BackgroundSessionCenter.shared.finish(id: editSessionID, status: .cancelled, summary: "Stopped by user.", outputTail: agentOutput.joined(separator: "\n"))
                    handleAgentStopped(adapt: true)
                    return
                }
                busy = false
                activity = nil
                agentStartedAt = nil
                adaptError = error.localizedDescription
                appendAgentOutput("Stopped: \(error.localizedDescription)")
                BackgroundSessionCenter.shared.finish(id: editSessionID, status: .failed, summary: error.localizedDescription, outputTail: agentOutput.joined(separator: "\n"))
            }
        }
    }

    private func finishAdapt(_ result: AdaptApplyResult, project: AdaptableProject, iconOnly: Bool, appliedPrompt: String, appliedIconPNG: Data?, appliedIconDescription: String, appliedIconVariation: Int, provider: String, model: String) {
        lastDiffs = result.diffs
        adaptHasGit = LocalGitHistory.hasGitRepository(project.folder)
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        adaptResultChanged = result.changedFiles
        adaptChangedSwiftPaths = result.changedFiles.filter { $0.lowercased().hasSuffix(".swift") }
        if let backup = result.backupFolder {
            appendAgentOutput("Backup of overwritten files: \(backup.path)")
        }
        appendAgentOutput("Done: \(result.summary). Existing features were kept.")

        // Save the adapted state back to the project's .iosproject file,
        // overwriting it while keeping the original creation prompt, earlier
        // adaptation prompts and the new settings.
        let snapshot = ProjectDraft.AdaptationSnapshot(
            prompt: appliedPrompt,
            date: ISO8601DateFormatter().string(from: Date()),
            files: result.changedFiles.filter { $0 != "AppIcon-1024.png" },
            iconChanged: result.iconReplaced,
            iconDescription: appliedIconDescription.isEmpty ? nil : appliedIconDescription,
            provider: provider,
            model: model,
            summary: result.summary
        )
        var draft = adaptBaseDraft ?? ProjectDraft(
            name: project.name,
            organization: project.organization,
            minimum: project.minimum,
            version: project.version,
            devices: project.devices,
            destinationPath: project.folder.deletingLastPathComponent().path
        )
        draft.name = project.name
        draft.organization = project.organization
        draft.minimum = project.minimum
        draft.version = result.version
        draft.includeTests = includeTests ? true : (UnitTestSupport.hasTestTarget(in: project.folder, appName: project.name) ? true : nil)
        draft.versionBumpedForTasks = true
        draft.devices = project.devices
        draft.destinationPath = project.folder.deletingLastPathComponent().path
        draft.adaptations = (draft.adaptations ?? []) + [snapshot]
        draft.usedSkills = activeSkills.map { ProjectDraft.SkillSnapshot(id: $0.id, name: $0.name, description: $0.description, instructions: $0.instructions, enabled: $0.enabled, builtIn: $0.builtIn) }
        draft.usedMCPServers = draftMCPServers
        draft.useMCPServers = MCPStore.useDuringGeneration
        draft.projectAgentOverrides = projectAgentOverrides.isEmpty ? nil : projectAgentOverrides
        draft.aiProvider = aiSettings.provider.rawValue
        draft.aiBaseURL = aiSettings.baseURL
        draft.aiModel = aiSettings.model
        ProjectPromptModelStore.save(ProjectPromptModelStore.current(settings: aiSettings, externalAgent: selectedExternalAgent), folder: project.folder)
        draft.lottieFiles = lottieFiles.isEmpty ? nil : lottieFiles
        draft.developerName = DeveloperIdentityStore().loadName()
        draft.developerLogoPNG = DeveloperIdentityStore().loadLogoPNG() ?? Data()
        draft.selectedPermissions = selectedPermissions.isEmpty ? nil : selectedPermissions.map(\.rawValue).sorted()
        draft.capabilities = selectedCapabilities.isEmpty ? nil : selectedCapabilities.map(\.rawValue).sorted()
        draft.appCategories = selectedAppCategoryList
        draft.frameworkPluginID = effectiveFrameworkID
        draft.selectedDevicePluginIDs = selectedDevicePluginIDs.isEmpty ? nil : selectedDevicePluginIDs.sorted()
        draft.iphoneDuo = effectiveIPhoneDuo ? true : nil
        draft.externalAgent = selectedExternalAgent.map { ProjectDraft.ExternalAgentSnapshot(agent: $0) }
        if let appliedIconPNG, AppIconGenerator.isUsableIconPNG(appliedIconPNG) {
            draft.generateIcon = true
            if draft.iconDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.iconDescription = appliedIconDescription
            }
            draft.iconPreviewPNG = appliedIconPNG
            draft.iconPreviewAppName = project.name
            draft.iconPreviewDescription = appliedIconDescription
            draft.iconPreviewVariation = max(0, appliedIconVariation)
            draft.iconChoice = .accepted
            draft.iconSource = appliedIconDescription.hasPrefix("Uploaded image:") ? .upload : .generator
        } else if draft.iconPreviewPNG == nil, let currentIcon = project.currentIconData, AppIconGenerator.isUsableIconPNG(currentIcon) {
            draft.generateIcon = true
            draft.iconPreviewPNG = currentIcon
            draft.iconPreviewAppName = project.name
            draft.iconPreviewDescription = draft.iconDescription
            draft.iconPreviewVariation = 0
            draft.iconChoice = .accepted
            draft.iconSource = draft.iconDescription.hasPrefix("Uploaded image:") ? .upload : .generator
        }
        do {
            try draft.encoded().write(to: project.projectFileURL, options: .atomic)
            adaptBaseDraft = draft
            adaptations = draft.adaptations ?? []
            appendAgentOutput("Project file updated automatically: \(project.projectFileURL.path) — kept the original prompt and \(draft.adaptations?.count ?? 0) adaptation prompt\(draft.adaptations?.count == 1 ? "" : "s").")
            syncAdaptedProjectToDatabase(folder: project.folder)
            refreshDeclaredPermissions(for: project.folder)
            adaptDeclaredCapabilities = AppleCapability.declaredCapabilities(inProject: project.folder)
        } catch {
            adaptError = "Changes applied, but the project file could not be saved: \(error.localizedDescription)"
            appendAgentOutput("Project file save failed: \(error.localizedDescription)")
        }
        let versionNote = result.version != result.previousVersion ? " · version \(result.version)" : ""
        adaptSuccess = (iconOnly ? "App icon replaced — \(result.summary)." : "Changes applied — \(result.summary).") + versionNote
        NotificationCenter.default.post(name: .aiEditApplied, object: project.folder)
        Task {
            if let refreshed = try? await Task.detached(priority: .userInitiated, operation: {
                try ProjectAdapter.load(from: project.originURL)
            }).value {
                adaptedProject = refreshed
            }
            if let adapted = adaptedProject {
                revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: adapted.folder)?.manifest
            }
            clearIconPreview()
            generateIcon = false
            iconDescription = ""
            if !keepPromptAfterApply {
                prompt = ""
            }
        }
    }

    /// Runs the two-stage Verify with Terminal workflow over the Swift files
    /// changed by the last edit: swiftc -parse syntax check, then an approved
    /// quiet xcodebuild iOS Simulator build check. Diagnostics from either
    /// stage are sent back to the same coding agent for one correction turn,
    /// applied with a backup and re-verified without starting a new prompt.
    private func verifyAdaptWithTerminal() {
        guard let adapted = adaptedProject, !busy, AgentTerminalSettings.isEnabled else { return }
        let initialTargets = adaptChangedSwiftPaths.isEmpty ? adapted.swiftFiles.map(\.path) : adaptChangedSwiftPaths
        guard !initialTargets.isEmpty else {
            adaptError = "There are no changed Swift files to verify. Run Edit with AI first."
            return
        }
        busy = true
        adaptError = nil
        adaptSuccess = nil
        activity = "Verifying changed Swift files with Terminal…"
        agentStartedAt = Date()
        terminalTranscript.bind(to: adapted.folder)
        appendAgentOutput("Verify with Terminal — swiftc -parse syntax check, then full iOS Simulator build check on \(initialTargets.count) changed Swift file\(initialTargets.count == 1 ? "" : "s") in \(adapted.folder.path).")
        let config = AgentVerificationWorkflow.Configuration(
            folder: adapted.folder,
            originURL: adapted.originURL,
            scheme: nil,
            initialTargets: initialTargets,
            emptyTargetsMessage: "No Swift files were found in \(adapted.folder.path) to verify.",
            transcript: terminalTranscript,
            onOutput: { appendAgentOutput($0) },
            onActivity: { activity = $0 },
            repairTargetLabel: nil,
            repairUnavailableMessage: { failure in
                aiReady ? nil : "Verification found \(failure.stage == .build ? "compiler" : "syntax") errors, but no AI provider is configured for a correction turn. See the Agent Terminal transcript."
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
                        settings: aiSettings,
                        token: aiKey,
                        skills: activeSkills,
                        memoryNotes: AgentMemoryStore.notes,
                        projectMemory: AgentMemoryStore().load(),
                        tierSwitchPrompt: { prompt in
                            await requestTierSwitch(prompt)
                        },
                        externalAgent: selectedExternalAgent,
                        workspaceRoot: current.folder,
                        toolApproval: { request in AgentToolApprovalPrompt.request(request) },
                        terminalTranscript: terminalTranscript,
                        onOutput: { line in appendAgentOutput(line) }
                    )
                }
                return try await CodingAgent.repairVerificationErrors(
                    request: request,
                    adaptContext: adaptContext,
                    verificationOutput: failure.failureText,
                    settings: aiSettings,
                    token: aiKey,
                    skills: activeSkills,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    tierSwitchPrompt: { prompt in
                        await requestTierSwitch(prompt)
                    },
                    externalAgent: selectedExternalAgent,
                    workspaceRoot: current.folder,
                    toolApproval: { request in AgentToolApprovalPrompt.request(request) },
                    terminalTranscript: terminalTranscript,
                    onOutput: { line in appendAgentOutput(line) }
                )
            },
            onRepairApplied: { current, applied, refreshed in
                if let refreshed {
                    adaptedProject = refreshed
                }
                adaptResultChanged = applied.changedFiles
                adaptChangedSwiftPaths = applied.changedFiles.filter { $0.lowercased().hasSuffix(".swift") }
                revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: current.folder)?.manifest
                syncAdaptedProjectToDatabase(folder: current.folder)
            },
            approval: { request in AgentToolApprovalPrompt.request(request) }
        )
        Task {
            do {
                let completion = try await AgentVerificationWorkflow.run(config)
                busy = false
                activity = nil
                agentStartedAt = nil
                if completion.isSuccess {
                    adaptError = nil
                    adaptSuccess = completion.message
                } else {
                    adaptSuccess = nil
                    adaptError = completion.message
                }
            } catch {
                busy = false
                activity = nil
                agentStartedAt = nil
                if error is CancellationError || Task.isCancelled || AgentClient.isCancellationError(error) {
                    adaptError = "Verification stopped by user."
                    appendAgentOutput("Verify with Terminal stopped by user.")
                } else {
                    adaptError = "Verify with Terminal failed: \(error.localizedDescription)"
                    appendAgentOutput("Verify with Terminal failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func revertAdaptLastEdit() {
        guard let adapted = adaptedProject, !busy else { return }
        busy = true
        adaptError = nil
        adaptSuccess = nil
        activity = "Reverting the last AI edit…"
        agentStartedAt = Date()
        appendAgentOutput("Reverting the last AI edit for \(adapted.name)…")
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter.revertLastEdit(forProjectFolder: adapted.folder, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                }.value
                if let refreshed = try? await Task.detached(priority: .userInitiated, operation: { try ProjectAdapter.load(from: adapted.originURL) }).value {
                    adaptedProject = refreshed
                }
                revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: adapted.folder)?.manifest
                busy = false
                activity = nil
                agentStartedAt = nil
                adaptResultChanged = result.restoredFiles + result.removedFiles.map { "removed \($0)" }
                lastDiffs = []
                adaptSuccess = "Reverted last AI edit — restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s") and removed \(result.removedFiles.count) new file\(result.removedFiles.count == 1 ? "" : "s")."
                NotificationCenter.default.post(name: .aiEditApplied, object: adapted.folder)
                syncAdaptedProjectToDatabase(folder: adapted.folder)
            } catch {
                busy = false
                activity = nil
                agentStartedAt = nil
                adaptError = error.localizedDescription
                appendAgentOutput("Revert failed: \(error.localizedDescription)")
            }
        }
    }

    private func initializeAdaptGit(_ project: AdaptableProject) {
        guard !initializingAdaptGit else { return }
        let folder = project.folder
        initializingAdaptGit = true
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                _ = try? GitHubPublisher.ensureGitignore(in: folder)
                if LocalGitHistory.initializeAndCommit(folder: folder, message: "Initial commit from iOS Build Assistant") {
                    return "Initialized local Git repository (branch main) and committed the current project files."
                }
                return "Could not initialize a local Git repository (git is unavailable or there are no files to commit)."
            }.value
            initializingAdaptGit = false
            adaptHasGit = LocalGitHistory.hasGitRepository(folder)
            appendAgentOutput(message)
        }
    }

    private func openPublishSheet(for project: AdaptableProject) {
        let folder = project.folder
        let description = GitHubPublisher.suggestedDescription(in: folder)
        githubRepository = GitHubPublisher.linkedRepository(forFolder: folder)?.fullName ?? githubRepository
        publishTarget = GitHubPublishTarget(
            folder: folder,
            appName: project.name,
            initialDescription: description.isEmpty ? nil : description,
            linkedRepo: GitHubPublisher.linkedRepository(forFolder: folder)
        )
    }

    private func openAdaptedInBuilder(_ project: AdaptableProject) {
        guard let url = project.xcodeProject else { return }
        NotificationCenter.default.post(name: .openCreatedProject, object: url)
        AppWindows.closeWindow("newProject")
    }

    private func createProject() {
        errorMessage = nil
        let request = request
        if let issue = request.validationError() {
            errorMessage = issue
            return
        }
        if let iconIssue {
            errorMessage = iconIssue
            return
        }
        if let promptIssue {
            errorMessage = promptIssue
            return
        }
        if let frameworkID = effectiveFrameworkID {
            let report = FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: request.minimum)
            if !report.ready {
                errorMessage = "Framework requirements are not met: \(report.summaryText). Install the missing tools in the Framework section above or Settings → Frameworks, then try again."
                return
            }
            if !adaptMode && frameworkNeedsSelectionFromSettings {
                errorMessage = "This framework is not enabled in Settings → Frameworks (Advanced). Enable it or choose SwiftUI (Native)."
                return
            }
        }
        let iconPNG = approvedIconPNG
        let active = activeSkills
        let idea = generationPrompt
        let baseIdea = generationBasePrompt
        let identity = developerIdentity
        let permissions = effectivePermissions
        let webSelection = FrameworkSupport.isWebFramework(effectiveFrameworkID)
        let capabilities = webSelection ? [] : Array(selectedCapabilities)
        let initialPackages = webSelection ? [] : selectedPackages
        let initialLottieFiles = webSelection ? [] : activeLottieFiles
        let initialAppCategories = selectedAppCategoryList
        let frameworkForCreation = effectiveFrameworkID
        let devicesForCreation = Array(selectedDevicePluginIDs).sorted()
        let iphoneDuoForCreation = effectiveIPhoneDuo
        if baseIdea.isEmpty {
            busy = true
            activity = iconPNG != nil ? "Creating project with the accepted app icon…" : "Creating project…"
            focusedField = nil
            agentOutput = []
            agentStartedAt = Date()
            agentTask = Task {
                do {
                    if iconPNG != nil {
                        appendAgentOutput("Using the accepted app icon preview (AppIcon-1024.png).")
                    } else {
                        appendAgentOutput("No custom app icon selected — the bundled default app icon will be used.")
                    }
                    let created = try await Task.detached(priority: .userInitiated) {
                        try ProjectCreator(log: { message in Task { @MainActor in appendAgentOutput(message) } })
                            .create(request, appIconPNG: iconPNG, permissions: permissions, capabilities: capabilities, packages: initialPackages, lottieFiles: initialLottieFiles, developerIdentity: identity, frameworkPluginID: frameworkForCreation, devicePluginIDs: devicesForCreation, iphoneDuo: iphoneDuoForCreation)
                    }.value
                    if let synced = try? ProjectFileStore.saveProject(folder: created.folder, name: request.name, bundleID: request.bundleID, version: request.version, appCategories: initialAppCategories, frameworkPluginID: frameworkForCreation, selectedDevicePluginIDs: devicesForCreation, iphoneDuo: iphoneDuoForCreation) {
                        appendAgentOutput("Saved \(synced.project.fileCount) project files to settings.sqlite3 (project \(synced.project.id), \(synced.inserted) new, \(synced.unchanged) unchanged).")
                    } else {
                        appendAgentOutput("Warning: project created on disk but could not be saved to the database.")
                    }
                    ProjectAgentOverridesStore.save(projectAgentOverrides, folder: created.folder)
                    finish(.success(created))
                } catch {
                    if isStopError(error) || Task.isCancelled {
                        handleAgentStopped(adapt: false)
                        return
                    }
                    appendAgentOutput("Stopped: \(error.localizedDescription)")
                    finish(.failure(error))
                }
            }
            return
        }
        guard effectivePrompt.count >= 6 else {
            errorMessage = promptIssue ?? "Describe the app a bit more so the agent knows what to build."
            return
        }
        guard aiReady else {
            errorMessage = selectedExternalAgent?.validationError ?? aiSettings.validationError(token: aiKey) ?? "Configure an AI provider in Settings."
            return
        }
        let settings = aiSettings
        let key = aiKey
        let selectedAgent = selectedExternalAgent
        if let command = activeSlashExpansion.command {
            appendAgentOutput("Slash command /\(command.name) expanded\(activeSlashExpansion.arguments.isEmpty ? "" : " with arguments: \(activeSlashExpansion.arguments)") — prompt now \(idea.count) characters.")
        }
        busy = true
        agentOutput = []
        terminalTranscript.reset()
        // The Agent Terminal runs inside the new project folder, so create the
        // (empty) folder now and bind the transcript to it — otherwise the
        // terminal panel would keep showing the previously opened project.
        let targetFolder = request.folder
        if !FileManager.default.fileExists(atPath: targetFolder.path) {
            try? FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
            createdTargetFolder = true
        }
        terminalTranscript.bind(to: targetFolder)
        agentStartedAt = Date()
        appendAgentOutput("Starting coding agent for \(previewName)…")
        appendAgentOutput("Target folder: \(request.folder.path)")
        if iconPNG != nil {
            appendAgentOutput("Using the accepted app icon preview (AppIcon-1024.png).")
        } else {
            appendAgentOutput("No custom app icon selected — the bundled default app icon will be used.")
        }
        activity = "Preparing \(previewName)…"
        focusedField = nil
        let createSessionID = BackgroundSessionCenter.shared.begin(kind: .aiCreate, title: "Create with AI · \(previewName)", projectName: previewName, projectFolder: request.folder.path)
        agentTask = Task {
            do {
                activity = selectedAgent.map { "Asking \($0.trimmedName) to design your app…" } ?? "Asking \(settings.provider.rawValue) to design your app…"
                let agentResult = try await CodingAgent.generate(
                    request: request,
                    prompt: idea,
                    settings: settings,
                    token: key,
                    skills: active,
                    referenceAnalysisContext: referenceAnalysisContext,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    tierSwitchPrompt: { prompt in
                        await requestTierSwitch(prompt)
                    },
                    selectedPermissions: permissions,
                    selectedCapabilities: capabilities,
                    selectedPackages: initialPackages,
                    includeTests: includeTests && !webSelection,
                    frameworkPluginID: effectiveFrameworkID,
                    selectedDevicePluginIDs: Array(selectedDevicePluginIDs).sorted(),
                    iphoneDuo: effectiveIPhoneDuo,
                    developerIdentityName: identity?.name ?? "",
                    developerIdentityHasLogo: identity?.hasLogo ?? false,
                    referenceImage: referenceImage,
                    externalAgent: selectedAgent,
                    terminalFolder: targetFolder,
                    toolApproval: { request in
                        AgentToolApprovalPrompt.request(request)
                    },
                    terminalTranscript: terminalTranscript,
                    projectAgentOverrides: projectAgentOverrides,
                    steering: steeringQueue,
                    onOutput: { line in
                        appendAgentOutput(line)
                    }
                )
                let approved = await approvePlanIfNeeded(agentResult, projectName: request.name, adapting: false)
                guard approved else {
                    agentTask = nil
                    busy = false
                    activity = nil
                    agentStartedAt = nil
                    if planOnlyStopped {
                        BackgroundSessionCenter.shared.finish(id: createSessionID, status: .completed, summary: "Plan only — nothing written.", outputTail: agentOutput.joined(separator: "\n"))
                    } else {
                        BackgroundSessionCenter.shared.finish(id: createSessionID, status: .cancelled, summary: "Cancelled at plan approval.", outputTail: agentOutput.joined(separator: "\n"))
                    }
                    return
                }
                let files = agentResult.files
                if files.contains(where: { UnitTestSupport.isTestFilePath($0.path, appName: request.name) }), !includeTests {
                    includeTests = true
                }
                let packages = webSelection ? [] : SwiftPackageDependency.merged(initialPackages + agentResult.packages)
                try Task.checkCancellation()
                let fileKind = effectiveFrameworkID == nil ? "Swift files" : "framework files (thin Swift bridge + \(FrameworkSupport.webRoot(for: effectiveFrameworkID)))/"
                appendAgentOutput("Writing \(files.count) \(fileKind) into the scaffold folders…")
                activity = "Writing \(files.count) \(fileKind) and generating \(previewName).xcodeproj…"
                let created = try await Task.detached(priority: .userInitiated) {
                    try ProjectCreator().create(request, generatedFiles: files, appIconPNG: iconPNG, permissions: permissions, capabilities: capabilities, packages: packages, lottieFiles: initialLottieFiles, developerIdentity: identity, frameworkPluginID: frameworkForCreation, devicePluginIDs: devicesForCreation, iphoneDuo: iphoneDuoForCreation)
                }.value
                if let synced = try? ProjectFileStore.saveProject(folder: created.folder, name: request.name, bundleID: request.bundleID, version: request.version, appCategories: initialAppCategories, frameworkPluginID: frameworkForCreation, selectedDevicePluginIDs: devicesForCreation, iphoneDuo: iphoneDuoForCreation) {
                    appendAgentOutput("Saved \(synced.project.fileCount) project files to settings.sqlite3 (project \(synced.project.id), \(synced.inserted) new, \(synced.unchanged) unchanged).")
                } else {
                    appendAgentOutput("Warning: project created on disk but could not be saved to the database.")
                }
                ProjectAgentOverridesStore.save(projectAgentOverrides, folder: created.folder)
                // Remember the model that created the project so continuing it
                // later reuses the same provider/model (or External Agent).
                ProjectPromptModelStore.save(ProjectPromptModelStore.current(settings: settings, externalAgent: selectedAgent), folder: created.folder)
                AgentMemoryStore().add(appName: request.name, prompt: idea, files: files, provider: selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? settings.provider.rawValue, model: selectedAgent?.trimmedModelOverride ?? settings.trimmedModel)
                if let plan = editedPlanOverride ?? agentResult.plan { AgentPlanStore.save(plan, folder: created.folder) }
                appendAgentOutput("XcodeGen created \(created.project.lastPathComponent) · scheme \(created.scheme).")
                BackgroundSessionCenter.shared.finish(id: createSessionID, status: .completed, summary: "Created \(created.project.lastPathComponent) · scheme \(created.scheme).", outputTail: agentOutput.joined(separator: "\n"))
                AgentLessonStore.captureFromApply(projectFolder: created.folder, projectName: request.name, prompt: idea, files: files, changedFiles: files.map(\.path), profileName: selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)")
                if selectedAgent == nil {
                    let distillSettings = settings
                    let distillToken = key
                    let distillFolder = created.folder
                    let distillName = request.name
                    let distillPrompt = idea
                    let distillFiles = files
                    let distillOutcome = "Created \(created.project.lastPathComponent) · scheme \(created.scheme) · \(files.count) files"
                    let distillProfile = "\(settings.provider.rawValue) · \(settings.trimmedModel)"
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
                finish(.success(created))
            } catch {
                if isStopError(error) || Task.isCancelled {
                    BackgroundSessionCenter.shared.finish(id: createSessionID, status: .cancelled, summary: "Stopped by user.", outputTail: agentOutput.joined(separator: "\n"))
                    handleAgentStopped(adapt: false)
                    return
                }
                appendAgentOutput("Stopped: \(error.localizedDescription)")
                BackgroundSessionCenter.shared.finish(id: createSessionID, status: .failed, summary: error.localizedDescription, outputTail: agentOutput.joined(separator: "\n"))
                finish(.failure(error))
            }
        }
    }

    private func finish(_ outcome: Result<CreatedProject, Error>) {
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        switch outcome {
        case .success(let created):
            autosaveTask?.cancel()
            autosaveReady = false
            createdTargetFolder = false
            DraftAutosaveStore().clear()
            NotificationCenter.default.post(name: .openCreatedProject, object: created.project)
            AppWindows.closeWindow("newProject")
        case .failure(let error):
            // Remove the empty folder we created for the Agent Terminal so a
            // failed or cancelled create leaves nothing behind.
            removeCreatedTargetFolderIfEmpty()
            errorMessage = error.localizedDescription
        }
    }
}
