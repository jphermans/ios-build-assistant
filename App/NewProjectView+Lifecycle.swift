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

    func installXcodeGen(_ brew: String) {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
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

    func clearIconPreview(invalidated: Bool = false) {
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

    func uploadIconImage() {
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

    func processUploadedIcon(from url: URL) {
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

    func generateIconPreview(variation: Int? = nil) {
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
                let generated = try await AppIconGenerator.generate(description: description, appName: appName, seedOverride: seed, generator: iconGeneratorChoice, onProgress: { line in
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

    func acceptIconPreview() {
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

    func useSavedIcon(_ saved: SavedIcon) {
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

    func deleteSavedIcon(_ saved: SavedIcon) {
        do {
            try SavedIconStore().delete(id: saved.id)
            refreshSavedIcons()
            appendAgentOutput("Saved app icon for \(saved.appName) deleted.")
        } catch {
            errorMessage = "Could not delete the saved app icon: \(error.localizedDescription)"
        }
    }

    func keepCurrentIcon() {
        iconChoice = .keepCurrent
        iconPreviewInvalidated = false
        errorMessage = nil
        appendAgentOutput("App icon: kept current (no custom icon) — the bundled default app icon will be used (AppIcon-1024.png).")
    }

    var projectFileType: UTType {
        UTType(filenameExtension: ProjectDraft.fileExtension) ?? .json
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

    func chooseAdaptProject() {
        showingAdaptPicker = true
    }

    func loadAdaptProjectFromDatabase(id: String) {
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

    func importAdaptProjectFromDisk() {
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

    func autosaveDraftForCurrentChange() {
        guard autosaveReady, !adaptMode else { return }
        scheduleAutosave(currentDraft)
    }

    func handlePermissionsChanged(_ value: Set<AppPermission>) {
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

    func handleCapabilitiesChanged(_ value: Set<AppleCapability>) {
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

    func adaptDraftIncludingSelectedPermissions() -> ProjectDraft? {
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

    func persistPermissionsToAdaptProject() {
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

    func syncAdaptedProjectToDatabase(folder: URL) {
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

    func loadAdaptProject(url: URL, focusPromptOnLoad: Bool = false, initialPrompt: String? = nil) {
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

    func refreshDeclaredPermissions(for folder: URL) {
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

    func applyPermissionsOnly(for adapted: AdaptableProject) {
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

    func adaptProject() {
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
        // Pause/model-switch support: only for provider-based runs — an
        // External Agent run keeps its agent/transport for the whole task.
        let modelSwitchController: AgentModelSwitchGate? = selectedAgent == nil ? AgentModelSwitchGate() : nil
        modelSwitchGate = modelSwitchController
        activeRunModelLabel = selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)"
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
                    modelSwitch: modelSwitchController,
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
                    clearModelSwitchGate()
                    removeCreatedTargetFolderIfEmpty()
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
                let packages = FrameworkSupport.isFrameworkProject(runContext.frameworkPluginID) ? [] : SwiftPackageDependency.merged(selectedPackages + agentResult.packages)
                try Task.checkCancellation()
                let reviewedFiles: [AgentFile]
                if AgentChangeReview.isEnabled, !files.isEmpty {
                    if let chosen = AgentChangeReview.prompt(files: files, root: adapted.sourceRoot, title: "Review the AI changes before applying") {
                        reviewedFiles = chosen
                    } else {
                        agentTask = nil
                        busy = false
                        activity = nil
                        agentStartedAt = nil
                        clearModelSwitchGate()
                        appendAgentOutput("Review cancelled — nothing was written.")
                        BackgroundSessionCenter.shared.finish(id: editSessionID, status: .cancelled, summary: "Cancelled at change review.", outputTail: agentOutput.joined(separator: "\n"))
                        return
                    }
                } else {
                    reviewedFiles = files
                }
                if case .warning(let spent) = AgentUsageStore.budgetStatus() {
                    appendAgentOutput(String(format: "Budget warning: $%.4f spent of $%.2f this run.", spent, AgentUsageStore.budgetUSD))
                }
                activity = "Applying \(reviewedFiles.count) file change\(reviewedFiles.count == 1 ? "" : "s") to \(adapted.name)…"
                let checkpointProfile = selectedAgent.map { "External Agent · \($0.trimmedName)" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)"
                let checkpointPrompt = idea
                let checkpointResponse = reviewedFiles.map(\.path).joined(separator: "\n")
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
                if adaptFrameworkID == FrameworkSupport.godotID {
                    if FrameworkSupport.updateGodotProjectFiles(in: adapted.folder, appName: adapted.name, devicePluginIDs: adaptDevicePlugins) {
                        appendAgentOutput("Godot export preset updated for device plugins: \(adaptDevicePlugins.isEmpty ? "none" : adaptDevicePlugins.joined(separator: ", ")).")
                    }
                }
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter(project: adapted, log: { line in Task { @MainActor in appendAgentOutput(line) } })
                        .apply(files: reviewedFiles, appIconPNG: iconPNG, versionBump: versionBump, permissions: adaptPermissions, capabilities: adaptCapabilities, packages: packages, includeTests: shouldIncludeTests, commitMessage: LocalGitHistory.editPromptSummary(idea), checkpointPrompt: checkpointPrompt, checkpointResponse: checkpointResponse, checkpointProfile: checkpointProfile)
                }.value
                ProjectQuickVerify.verifyAndLog(root: adapted.sourceRoot, changed: result.changedFiles, frameworkID: adapted.frameworkPluginID) { line in
                    appendAgentOutput(line)
                }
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
                clearModelSwitchGate()
                adaptError = error.localizedDescription
                appendAgentOutput("Stopped: \(error.localizedDescription)")
                BackgroundSessionCenter.shared.finish(id: editSessionID, status: .failed, summary: error.localizedDescription, outputTail: agentOutput.joined(separator: "\n"))
            }
        }
    }

    func finishAdapt(_ result: AdaptApplyResult, project: AdaptableProject, iconOnly: Bool, appliedPrompt: String, appliedIconPNG: Data?, appliedIconDescription: String, appliedIconVariation: Int, provider: String, model: String) {
        lastDiffs = result.diffs
        adaptHasGit = LocalGitHistory.hasGitRepository(project.folder)
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        clearModelSwitchGate()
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
    func verifyAdaptWithTerminal() {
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

    func revertAdaptLastEdit() {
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

    func initializeAdaptGit(_ project: AdaptableProject) {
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

    func openPublishSheet(for project: AdaptableProject) {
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

    func openAdaptedInBuilder(_ project: AdaptableProject) {
        guard let url = project.xcodeProject else { return }
        NotificationCenter.default.post(name: .openCreatedProject, object: url)
        AppWindows.closeWindow("newProject")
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
