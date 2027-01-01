import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension NewProjectView {
    var request: NewProjectRequest {
        NewProjectRequest(name: name, organization: organization, minimum: minimum, version: initialVersion, devices: devices, destination: destination, extraSigning: effectiveExtraSigningEnabled, teamID: effectiveExtraSigningEnabled ? extraSigningTeam : "", includeTests: includeTests && !selectedFrameworkIsWeb, frameworkPluginID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs).sorted(), iphoneDuo: effectiveIPhoneDuo)
    }

    /// iPhone Duo foldable support applies to Capacitor projects only.
    var effectiveIPhoneDuo: Bool {
        effectiveFrameworkID == FrameworkSupport.capacitorID && iphoneDuoEnabled
    }

    var xcodegenReady: Bool { xcodegenVersion != nil }

    var canCreate: Bool {
        !busy && !xcodegenBusy && !iconGenerating && !checkingTools && xcodegenReady && issue == nil &&
        (!usingAI || (aiReady && effectivePrompt.count >= 6))
    }

    var adaptCanApply: Bool {
        guard adaptedProject != nil, !busy, !iconGenerating, iconIssue == nil else { return false }
        if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests {
            return approvedIconPNG != nil || hasPendingPermissionChanges || hasPendingCapabilityChanges
        }
        return effectivePrompt.count >= 4 && aiReady
    }

    var stepTitles: [String] {
        adaptMode ? ["Project", "Change", "Icon", "Apply"] : ["App", "AI", "Target", "Review"]
    }

    var currentStepIndex: Int { adaptMode ? adaptStep.rawValue : createStep.rawValue }

    var isLastStep: Bool { currentStepIndex >= stepTitles.count - 1 }

    var createFieldsValid: Bool {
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

    var canContinueCreateStep: Bool {
        switch createStep {
        case .app: return createFieldsValid
        case .ai: return !usingAI || (effectivePrompt.count >= 6 && aiReady)
        case .target: return createFieldsValid
        case .review: return canCreate
        }
    }

    var canContinueAdaptStep: Bool {
        switch adaptStep {
        case .project: return adaptedProject != nil && !adaptLoading
        case .change:
            if trimmedPrompt.isEmpty && referenceImage == nil && !includeTests { return true }
            return effectivePrompt.count >= 4 && aiReady
        case .icon: return true
        case .apply: return adaptCanApply
        }
    }

    var canContinueCurrentStep: Bool {
        adaptMode ? canContinueAdaptStep : canContinueCreateStep
    }

    func goNextStep() {
        guard canContinueCurrentStep else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            if adaptMode, let next = AdaptStep(rawValue: adaptStep.rawValue + 1) { adaptStep = next }
            else if !adaptMode, let next = CreateStep(rawValue: createStep.rawValue + 1) { createStep = next }
        }
    }

    func goBackStep() {
        guard currentStepIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            if adaptMode, let prev = AdaptStep(rawValue: adaptStep.rawValue - 1) { adaptStep = prev }
            else if !adaptMode, let prev = CreateStep(rawValue: createStep.rawValue - 1) { createStep = prev }
        }
    }

    var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    var previewName: String {
        if adaptMode, let adaptedProject { return adaptedProject.name }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "MyApp" : trimmed
    }

    var previewOrganization: String {
        let trimmed = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "com.example" : trimmed
    }

    var previewMinimum: String {
        let trimmed = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "18.0" : trimmed
    }

    var previewVersion: String {
        let trimmed = initialVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? NewProjectRequest.defaultVersion : trimmed
    }

    var previewBundleID: String { "\(previewOrganization).\(previewName)" }

    var organizationLooksValid: Bool {
        let trimmed = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.contains(".") && !trimmed.contains(" ") &&
            trimmed.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil
    }

    var previewFolder: URL { destination.appendingPathComponent(previewName, isDirectory: true) }

    var folderExists: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && FileManager.default.fileExists(atPath: previewFolder.path)
    }

    /// Existing folder that holds real files (not just a saved .iosproject draft
    /// or app-managed bookkeeping) — e.g. leftovers from a failed Create with AI.
    /// The footer offers an explicit Clean Folder confirmation so the project can
    /// be recreated there for every framework without silently overwriting files.
    var folderHasOtherFiles: Bool {
        guard !adaptMode, folderExists else { return false }
        let meaningful = NewProjectRequest.meaningfulContents(of: previewFolder)
        let draftOnly = meaningful.allSatisfy { $0.lowercased().hasSuffix(".iosproject") }
        return !draftOnly
    }

    func removeExistingTargetFolder() {
        try? FileManager.default.removeItem(at: previewFolder)
        errorMessage = nil
    }

    var fileTree: String {
        previewSummary.fileTree
    }

    var pageContent: some View {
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
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64((0.6) * 1_000_000_000))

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

    var header: some View {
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
                Text(adaptMode ? "Refine the loaded app with prompts — keep existing features or change the icon." : previewSummary.headerSubtitle).foregroundStyle(.secondary)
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
                    Image(systemName: previewSummary.iconName)
                }
                Text(usingAI ? (busy ? "AI agent working" : "AI agent") : previewSummary.starterBadge)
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

    var stepBar: some View {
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

    var footer: some View {
        HStack(spacing: 10) {
            footerStatus
            if !adaptMode && usingAI && !aiReady && !busy && selectedExternalAgent == nil {
                Button("Set up AI Key…") { AppWindows.showSettings(tab: .ai) }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Open AI Settings to add a provider, model and API key before running Create with AI")
            }
            if !adaptMode && folderHasOtherFiles && !busy {
                Button("Clean Folder…") { confirmCleanExistingFolder = true }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Remove the existing \(previewName) folder and its contents (for example files left behind by a failed Create) so the new project can be created there")
                    .alert("Remove existing \(previewName) folder?", isPresented: $confirmCleanExistingFolder) {
                        Button("Cancel", role: .cancel) {}
                        Button("Remove Folder", role: .destructive) { removeExistingTargetFolder() }
                    } message: {
                        Text("This removes \(previewFolder.path) and everything inside it — including files left behind by an unfinished Create — so the project can be created there. This cannot be undone.")
                    }
            }
            Spacer(minLength: 10)
            if busy {
                if let gate = modelSwitchGate, gate.isPaused {
                    Button {
                        showingModelPause = true
                    } label: {
                        Label("Choose Model…", systemImage: "play.fill")
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Open the model picker to continue the paused task with another saved provider/model, or resume with the current one")
                    Button("Resume Current") { resumeModelSwitch(with: nil) }
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Continue the paused task with the current model without opening the picker")
                } else if modelSwitchGate != nil {
                    Button("Pause") { pauseForModelSwitch() }
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Pause the running AI task at its next model step so you can choose another model, then continue the same task with it. In-flight requests finish first; Stop cancels immediately.")
                }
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
                    .help(previewSummary.createButtonHelp)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    var footerStatus: some View {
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

    var footerState: (icon: String, color: Color, title: String, detail: String?) {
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

    func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    func previewFact(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11 * appFontScale, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 15)
            Text(text).appFont(.callout).foregroundStyle(.primary.opacity(0.82)).lineLimit(1)
        }
    }

    func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

}
