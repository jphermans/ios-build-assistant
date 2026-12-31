import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension BuilderView {
    var simulatorQuickActionButtons: some View {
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

    var logSummary: String {
        var parts = [projectSummary, buildSummary]
        if target != .simulator { parts.append(signingSummary) }
        if install && allowsInstall { parts.append("Install: \(selectedDeviceLabel)") }
        return parts.joined(separator: " · ")
    }

    var fixAgentChoices: [PromptAgentChoice] {
        PromptAgentCatalog.choices(from: fixProfiles, externalAgents: fixExternalAgents)
    }

    var fixChoiceSelection: String {
        if let id = fixExternalAgentID { return "agent:" + id }
        if let id = fixProfileID { return "profile:" + id.uuidString }
        return ""
    }

    var fixChoiceBinding: Binding<String> {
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

    func selectedFixExternalAgent() -> ExternalAgent? {
        guard let id = fixExternalAgentID else { return nil }
        return fixExternalAgents.first(where: { $0.id == id && $0.enabled })
    }

    func refreshFixAgentChoices(preferProjectPrompt: Bool = false) {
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
    func projectPromptModelPreference() -> PromptModelPreference? {
        guard let project else { return nil }
        let ext = project.pathExtension.lowercased()
        let folder: URL
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            folder = project.deletingLastPathComponent()
        } else {
            folder = project
        }
        let projectName = project.deletingPathExtension().lastPathComponent
        if let stored = ProjectPromptModelStore.load(folder: folder) {
            return stored
        }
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

    func appendFixOutput(_ raw: String) {
        let start = fixStartedAt ?? Date()
        let elapsed = String(format: "%5.1fs", max(0, Date().timeIntervalSince(start)))
        for part in raw.components(separatedBy: .newlines) {
            let line = SecretRedactor.redactAppText(part.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !line.isEmpty else { continue }
            fixOutput.append("\(elapsed)  \(line)")
        }
        if fixOutput.count > 600 { fixOutput.removeFirst(fixOutput.count - 600) }
    }

    func fixWithAI() {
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
        // Pause/model-switch support: only for provider-based fixes — an
        // External Agent run keeps its agent/transport for the whole task.
        let fixModelSwitchController: AgentModelSwitchGate? = chosenExternal == nil ? AgentModelSwitchGate() : nil
        fixModelSwitchGate = fixModelSwitchController
        activeFixModelLabel = chosenExternal != nil ? providerLabel : "\(providerLabel) · \(modelLabel)"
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
                    modelSwitch: fixModelSwitchController,
                    onOutput: { line in
                        appendFixOutput(line)
                    }
                )
                try Task.checkCancellation()
                let acceptedFixFiles: [AgentFile]
                if let chosen = AgentChangeReview.prompt(files: repaired, root: loaded.sourceRoot, title: "Review the AI fix before applying") {
                    acceptedFixFiles = chosen
                } else {
                    fixingWithAI = false
                    fixTask = nil
                    fixActivity = nil
                    fixStartedAt = nil
                    clearFixModelSwitchGate()
                    status = "Fix cancelled — no changes were applied."
                    appendFixOutput("Review cancelled — no changes were written.")
                    BackgroundSessionCenter.shared.finish(id: fixSessionID, status: .cancelled, summary: "Cancelled at change review.", outputTail: fixOutput.joined(separator: "\n"))
                    return
                }
                if case .warning(let spent) = AgentUsageStore.budgetStatus() {
                    appendFixOutput(String(format: "Budget warning: $%.4f spent of $%.2f this run.", spent, AgentUsageStore.budgetUSD))
                }
                fixActivity = "Validating and applying \(acceptedFixFiles.count) corrected Swift file\(acceptedFixFiles.count == 1 ? "" : "s")…"
                let result = try await Task.detached(priority: .userInitiated) {
                    try ProjectAdapter(project: loaded, log: { line in Task { @MainActor in appendFixOutput(line) } })
                        .apply(files: acceptedFixFiles, appIconPNG: nil, versionBump: .minor, commitMessage: "Fix with AI", checkpointPrompt: isCompilerFailure ? "Fix with AI — \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s") in \(loaded.name)" : "Fix with AI — build failure in \(loaded.name)", checkpointResponse: acceptedFixFiles.map(\.path).joined(separator: "\n"), checkpointProfile: "\(providerLabel) · \(modelLabel)")
                }.value
                AgentMemoryStore().add(
                    appName: loaded.name,
                    prompt: "Fix build failure: " + (errors.isEmpty ? String(failureExcerpt.prefix(400)) : errors.prefix(6).map { "\($0.locationLabel): \($0.message)" }.joined(separator: " | ")),
                    files: acceptedFixFiles,
                    provider: providerLabel,
                    model: modelLabel
                )
                if let synced = try? ProjectFileStore.syncProject(folder: loaded.folder) {
                    appendFixOutput("Project database updated: \(synced.project.fileCount) files in settings.sqlite3 (\(synced.inserted) new, \(synced.updated) updated, \(synced.deleted) deleted).")
                }
                ProjectQuickVerify.verifyAndLog(root: loaded.sourceRoot, changed: result.changedFiles, frameworkID: loaded.frameworkPluginID) { line in
                    appendFixOutput(line)
                }
                fixingWithAI = false
                fixTask = nil
                fixActivity = nil
                fixStartedAt = nil
                clearFixModelSwitchGate()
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
                clearFixModelSwitchGate()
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

    func enqueueFixSteering() {
        let message = fixSteeringDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        fixSteeringQueue.enqueue(message)
        fixSteeringDraft = ""
        appendFixOutput("Steering update queued (\(fixSteeringQueue.pendingCount) pending) — injected at the next agent step when workspace tools are active.")
    }

    func stopFixWithAI() {
        guard fixingWithAI || fixTask != nil else { return }
        status = "Stopping Fix with AI — cancelling the in-flight request…"
        fixActivity = "Stopping — waiting for the in-flight request to cancel…"
        appendFixOutput("Stop requested — cancelling the in-flight AI fix request and stopping the request…")
        fixTask?.cancel()
        fixTask = nil
        fixingWithAI = false
        fixStartedAt = nil
        clearFixModelSwitchGate()
        fixError = "Stopped by user."
        status = "AI fix stopped by user."
    }

    /// Clears the pause gate after a Fix with AI run ends (success, failure or
    /// stop) so nothing stays suspended and the Pause button disappears.
    func clearFixModelSwitchGate() {
        fixModelSwitchGate?.resume()
        fixModelSwitchGate = nil
        showingFixModelPause = false
        activeFixModelLabel = ""
    }

    /// Pauses the running Fix with AI task at its next model step and shows
    /// the model picker, so another provider/model can be chosen and the SAME
    /// fix continues with it.
    func pauseFixModelSwitch() {
        guard fixingWithAI, let gate = fixModelSwitchGate, !gate.isPaused else { return }
        gate.pause()
        fixModelPauseProfiles = AIProfileStore.load()
        fixModelPauseSelection = nil
        fixModelPauseCurrentLabel = fixContext ?? "current model"
        appendFixOutput("Paused at the next model step — choose another model to continue with it, or resume with the current one.")
        showingFixModelPause = true
    }

    /// Resumes a paused Fix with AI task, optionally continuing with the
    /// chosen provider/model from the pause sheet.
    func resumeFixModelSwitch(with profile: AIProfile?) {
        guard let gate = fixModelSwitchGate, gate.isPaused else {
            showingFixModelPause = false
            return
        }
        showingFixModelPause = false
        if let profile {
            gate.resume(with: AgentModelSwitchSelection(
                settings: profile.settings,
                token: profile.token,
                label: "\(profile.provider.rawValue) · \(profile.model)"
            ))
            activeFixModelLabel = "\(profile.provider.rawValue) · \(profile.model)"
            appendFixOutput("Resuming the fix with \(profile.provider.rawValue) · \(profile.model) — the conversation so far is kept.")
        } else {
            gate.resume()
            appendFixOutput("Resuming the fix with the current model…")
        }
    }

    /// Verifies the Swift files changed by Fix with AI through the Agent
    /// Terminal: swiftc -parse first, then an approved quiet xcodebuild build
    /// for the selected scheme on iOS Simulator. Diagnostics are sent back to
    /// the coding agent for one correction turn and verified again.
    func verifyFixWithTerminal() {
        runTerminalVerification(mode: .fixResult)
    }

    /// Verifies every Swift file in the loaded project from the header or the
    /// project-ready card, so Create/Open projects can be checked before a
    /// build or a failed Fix with AI.
    func verifyProjectWithTerminal() {
        runTerminalVerification(mode: .project)
    }

    func runTerminalVerification(mode: TerminalVerifyMode) {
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

    func revertAIFix() {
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

    @MainActor func requestTierSwitch(_ prompt: TierSwitchPrompt) async -> AIProfile? {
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

    func warnFreeTierHasNoToken(_ profile: AIProfile) {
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

    func refreshBackupState() {
        guard let project else {
            revertibleBackup = nil
            return
        }
        let folder = project.deletingLastPathComponent().standardizedFileURL
        revertibleBackup = ProjectBackupStore.latestBackup(forProjectFolder: folder)?.manifest
    }

    func revertLastAIEdit() {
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

    func captureSimulatorScreenshot() {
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
    func sendSimulatorScreenshotToEditWithAI() {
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

    func newestSimulatorScreenshot(in folder: URL) -> URL? {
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

    func openSimulatorAppData() {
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

    func resetSimulatorApp() {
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

    func verifySimulatorUI() {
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

    func stopSimulatorUIVerification() {
        uiVerificationTask?.cancel()
        uiVerificationTask = nil
        verifyingUI = false
        simulatorActionBusy = false
        fixActivity = nil
        status = "AI Simulator UI verification stopped"
        appendFixOutput("Verify UI stopped by user.")
        log += "\nVerify UI stopped by user.\n"
    }
}
