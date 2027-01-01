import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension NewProjectView {
    /// Cleans up after a cancelled or failed create: removes the folder the app
    /// created for the Agent Terminal entirely (even when the agent already
    /// wrote framework/web files into it, for every framework), or removes only
    /// files added during the attempt when the folder already existed with a
    /// draft/bookkeeping. Keeps a failed Godot/WebView/Capacitor/Tauri create
    /// retryable instead of refusing "folder already exists and contains other
    /// files".
    func removeCreatedTargetFolderIfEmpty() {
        let folder = request.folder
        if createdTargetFolder {
            createdTargetFolder = false
            originalTargetFolderEntries = nil
            NewProjectRequest.cleanupFailedCreate(at: folder, existedBefore: false, originalEntries: nil)
            return
        }
        if let original = originalTargetFolderEntries {
            originalTargetFolderEntries = nil
            NewProjectRequest.cleanupFailedCreate(at: folder, existedBefore: true, originalEntries: original)
        }
    }

    func chooseReferenceApp() {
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

    func inspectReferenceApp(url: URL) {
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

    func clearReferenceAnalysis() {
        referenceAnalysisContext = nil
        referenceAnalysisSummary = nil
        referenceInspectionError = nil
        inspectingReference = false
        appendAgentOutput("Reference app analysis cleared.")
    }

    func chooseDestination() {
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

    func refreshTools() {
        checkingTools = true
        Task.detached(priority: .userInitiated) {

            let current = SetupChecker.xcodegenVersion()
            let brew = SetupChecker.homebrewExecutable()
            Task { @MainActor in

                xcodegenVersion = current
                brewPath = brew
                checkingTools = false
            }
        }
    }

    func installXcodeGen(_ brew: String) {
        xcodegenBusy = true
        errorMessage = nil
        Task.detached(priority: .userInitiated) {

            let result = SetupChecker.runCommand(brew, ["install", "xcodegen"])
            Task { @MainActor in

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

    func refreshAI() {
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

    func refreshSkills() {
        allSkills = SkillsStore().load()
    }

    func refreshSavedIcons() {
        savedIcons = SavedIconStore().load()
    }

    func cleanProjectForFreshStart() {
        agentTask?.cancel()
        agentTask = nil
        autosaveTask?.cancel()
        autosaveReady = false
        ProjectDataCleaner.cleanProjectData { line in appendAgentOutput(line) }
        resetProjectFieldsAfterClean()
        refreshSavedIcons()
        autosaveStatus = "Clean · auto-save on"
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((0.15) * 1_000_000_000))

            DraftAutosaveStore().clear()
            autosaveReady = true
        }
    }

    /// Resets all transient New Project fields after a clean (does not touch
    /// App, AI, saved provider/model choices, developer identity, Skills or MCP settings).
    func resetProjectFieldsAfterClean() {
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

    func restoreAutosavedDraftIfAny() {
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

    func scheduleAutosave(_ draft: ProjectDraft) {
        guard autosaveReady else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            writeAutosave(draft)
        }
    }

    func saveAutosaveNow() {
        autosaveTask?.cancel()
        writeAutosave(currentDraft)
    }

    func writeAutosave(_ draft: ProjectDraft) {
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

    func refreshDeveloperIdentity() {
        let store = DeveloperIdentityStore()
        developerIdentityName = store.loadName()
        developerIdentityHasLogo = store.loadLogoPNG() != nil
        useDeveloperIdentityInAbout = developerIdentityAvailable && store.loadIncludeInAbout()
    }

    var currentDraft: ProjectDraft {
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

    func saveProjectDraft() {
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

    func loadProjectDraft() {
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

    func applyDraft(_ draft: ProjectDraft) {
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

    func restoreDraftEnvironment(_ draft: ProjectDraft) {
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

    func autosaveDraftForCurrentChange() {
        guard autosaveReady, !adaptMode else { return }
        scheduleAutosave(currentDraft)
    }

    func createProject() {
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
        let webSelection = FrameworkSupport.isFrameworkProject(effectiveFrameworkID)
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
        // Pause/model-switch support: only for provider-based runs — an
        // External Agent run keeps its agent/transport for the whole task.
        let modelSwitchController: AgentModelSwitchGate? = selectedAgent == nil ? AgentModelSwitchGate() : nil
        modelSwitchGate = modelSwitchController
        activeRunModelLabel = selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)"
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
        let fm = FileManager.default
        if fm.fileExists(atPath: targetFolder.path) {
            originalTargetFolderEntries = (try? fm.contentsOfDirectory(atPath: targetFolder.path)) ?? []
            createdTargetFolder = false
        } else {
            try? fm.createDirectory(at: targetFolder, withIntermediateDirectories: true)
            createdTargetFolder = true
            originalTargetFolderEntries = nil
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
                    modelSwitch: modelSwitchController,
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
                    clearModelSwitchGate()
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
                    // The app prepared this folder itself before the agent ran
                    // (Agent Terminal, transcript, approvals), and the agent may
                    // have written framework files into it directly — godot/,
                    // export_presets.cfg, www/ and so on. Reuse it instead of
                    // failing with "a folder named … already exists and
                    // contains other files": pre-validation at the start of
                    // Create with AI already rejected folders with real user
                    // files, so anything here is ours or the agent's.
                    try ProjectCreator().create(request, generatedFiles: files, appIconPNG: iconPNG, allowExistingFolder: true, permissions: permissions, capabilities: capabilities, packages: packages, lottieFiles: initialLottieFiles, developerIdentity: identity, frameworkPluginID: frameworkForCreation, devicePluginIDs: devicesForCreation, iphoneDuo: iphoneDuoForCreation)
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

    func finish(_ outcome: Result<CreatedProject, Error>) {
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        clearModelSwitchGate()
        switch outcome {
        case .success(let created):
            autosaveTask?.cancel()
            autosaveReady = false
            createdTargetFolder = false
            originalTargetFolderEntries = nil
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
