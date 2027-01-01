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

    var easyAdvancedNotice: some View {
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

    var advancedOptionsSection: some View {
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

    func advancedSummaryPill(icon: String, title: String, value: String) -> some View {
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

    var projectPanel: some View {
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
                    .help("Use a free image generator to create an iOS 26+ app icon from your description. Auto uses Nano Banana (Google's Gemini image model) when a free Google AI Studio key is saved in Settings → AI, otherwise keyless Pollinations; you can also pick the generator explicitly.")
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
                        Text("Free image generators. Nano Banana (Google's Gemini image model) follows icon descriptions much more closely and can use your free Google AI Studio key saved in Settings → AI (provider Google Gemini, no credit card). Pollinations works without any key (free Sana model, 1 image per 45 s; a saved Pollinations API key uses Flux). Both produce a 1024×1024 opaque PNG. Preview first; nothing is saved until you choose Use icon. Without a custom icon the bundled default app icon is used.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Picker("Icon generator", selection: $iconGeneratorChoice) {
                                ForEach(IconGeneratorChoice.allCases) { choice in
                                    Text(choice.displayName).tag(choice)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                            .frame(maxWidth: 190)
                            .help("Auto uses Nano Banana when a free Google AI Studio key is saved, else keyless Pollinations. Nano Banana requires the Google Gemini key from Settings → AI. Pollinations needs no key. If Nano Banana fails or its free quota is exhausted, the app automatically falls back to Pollinations.")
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

    func reviewRow(_ label: String, _ value: String, help: String? = nil) -> some View {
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

    func reviewNextStep(_ number: String, _ title: String, _ detail: String) -> some View {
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

    var createReviewPanel: some View {
        panel("Review & create", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHAT WILL HAPPEN NEXT")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                    reviewNextStep("1", usingAI ? "AI writes your app" : "Your starter app is written", previewSummary.reviewNextStepDetail(providerName: aiSettings.provider.rawValue, modelName: aiSettings.trimmedModel))
                    reviewNextStep("2", "Xcode project is generated", "XcodeGen creates \(previewName).xcodeproj with a shared scheme in \(displayPath(previewFolder)).")
                    reviewNextStep("3", "Build & Install opens", "Choose Simulator to test on this Mac with no Apple account or signing, or a real iPhone/iPad to install on your device.")
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
                Divider().opacity(0.5)
                reviewRow("App", "\(previewName) · \(previewBundleID)", help: "App name and bundle ID that will be written into project.yml")
                reviewRow("Framework", currentFramework.map { "\($0.name) (\($0.badgeTitle))" } ?? "SwiftUI (Native)", help: currentFramework?.summary ?? "Native SwiftUI iOS app")
                reviewRow("Version", "Version \(previewVersion) (build 1) · iOS \(previewMinimum)+ · \(devices.rawValue)", help: "Initial version, minimum iOS deployment target and supported device families")
                if let plugin = currentFramework {
                    let selectedNames = plugin.devicePlugins.filter { selectedDevicePluginIDs.contains($0.id) }.map(\.name)
                    reviewRow("Device plugins", selectedNames.isEmpty ? "None selected" : selectedNames.joined(separator: ", "), help: "Native device plugins checked for this framework app; their Info.plist keys and export flags are written automatically")
                    let keys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
                    if !keys.isEmpty {
                        reviewRow("Info.plist keys", keys.joined(separator: ", "), help: "Privacy usage descriptions added automatically for the checked device plugins")
                    }
                } else {
                    reviewRow("Capabilities", capabilitySummary, help: "Apple capabilities, services and privacy permissions written to the entitlements file, Info.plist and extension targets: \(capabilitySummary)")
                }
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
                reviewRow("AI", usingAI ? "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" : previewSummary.reviewAIValue, help: "How the app code will be created")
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
                Text(previewSummary.creationFooter)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var adaptReviewPanel: some View {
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
                    reviewRow("Safety", previewSummary.adaptSafetyNote, help: "Backup and rollback behaviour")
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

    var adaptProjectPanel: some View {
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

    @ViewBuilder func adaptCurrentIconView(size: CGFloat) -> some View {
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

    var adaptIconPanel: some View {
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
                    .help("Use a free image generator to create a new 1024×1024 app icon for this existing project. Auto uses Nano Banana (Google's Gemini image model) when a free Google AI Studio key is saved in Settings → AI, otherwise keyless Pollinations. Nothing changes until you accept the preview and press Apply Changes.")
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
                        Text("Free image generators. Nano Banana (Google's Gemini image model) follows icon descriptions much more closely and uses your free Google AI Studio key saved in Settings → AI (provider Google Gemini). Pollinations works without any key (free Sana model; a saved Pollinations API key uses Flux). Preview it on the right, choose Use icon, then press Apply Changes to replace the project's AppIcon-1024.png.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Picker("Icon generator", selection: $iconGeneratorChoice) {
                                ForEach(IconGeneratorChoice.allCases) { choice in
                                    Text(choice.displayName).tag(choice)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                            .frame(maxWidth: 190)
                            .help("Auto uses Nano Banana when a free Google AI Studio key is saved, else keyless Pollinations. Nano Banana requires the Google Gemini key from Settings → AI. Pollinations needs no key. If Nano Banana fails or its free quota is exhausted, the app automatically falls back to Pollinations.")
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

    var adaptPreviewPanel: some View {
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
                        previewFact(icon: previewSummary.iconName, text: previewSummary.adaptedFileCountLabel(adapted.swiftFiles.count))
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
                                Image(systemName: FrameworkPreviewSummary.fileIconName(forPath: file.path))
                                    .appFont(.caption2)
                                    .foregroundStyle((file.path as NSString).pathExtension.lowercased() == "swift" ? Color.orange : appAccent)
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

    var standardAppIconImage: NSImage? {
        guard let data = AppIconGenerator.defaultAppIconPNG(bundle: Bundle.main), let image = NSImage(data: data) else { return nil }
        return image
    }

    var previewPanel: some View {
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
                    previewFact(icon: previewSummary.iconName, text: previewSummary.previewFactText)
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
                if usingAI || effectiveFrameworkID != nil {
                    Label(usingAI ? previewSummary.agentOutputNote : previewSummary.starterSummary, systemImage: usingAI ? "sparkles" : previewSummary.iconName)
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

    var iconPreviewPanel: some View {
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

    func standardIconPreview(_ image: NSImage) -> some View {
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

    func iconPreviewTile(image: NSImage, dark: Bool) -> some View {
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

    var iconPreviewBadge: String {
        switch iconChoice {
        case .pending: return "Not saved yet"
        case .accepted: return "Accepted · saved"
        case .keepCurrent: return "No custom icon"
        }
    }

    var iconPreviewStatusTitle: String {
        switch iconChoice {
        case .pending: return "Preview — not saved yet"
        case .accepted: return "Accepted & saved for later use"
        case .keepCurrent: return "Keeping current — no custom icon will be saved"
        }
    }

    var iconPreviewStatusDetail: String {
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

    var savedIconsSheet: some View {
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

    func savedIconCard(_ saved: SavedIcon) -> some View {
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

    func savedIconImage(for saved: SavedIcon) -> NSImage? {
        guard let data = SavedIconStore().iconData(for: saved.id) else { return nil }
        return NSImage(data: data)
    }

    var miniPhone: some View {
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
                    Image(systemName: previewSummary.iconName)
                        .font(.system(size: 32 * appFontScale, weight: .semibold))
                        .foregroundStyle(effectiveFrameworkID == nil ? Color.orange : appAccent)
                    Text(previewName)
                        .font(.system(size: 15 * appFontScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 8)
                    Text(previewSummary.builtWith)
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

    var generatorStatus: some View {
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

    var xcodegenTitle: String {
        if checkingTools { return "Checking XcodeGen…" }
        if xcodegenBusy { return "Installing XcodeGen…" }
        if let version = xcodegenVersion { return "XcodeGen \(version) ready" }
        return "XcodeGen is required"
    }

    var xcodegenDetail: String {
        if checkingTools { return "The new project needs XcodeGen to create its .xcodeproj." }
        if xcodegenBusy { return "Running brew install xcodegen with Homebrew." }
        if xcodegenReady { return "Creates \(previewName).xcodeproj with a shared scheme." }
        if brewPath != nil { return "Install it with Homebrew to generate the Xcode project. It is not needed to build existing projects." }
        return "Install Homebrew and XcodeGen from the Environment panel, then recheck."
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

    var developerIdentityCallout: some View {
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
}
