import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension NewProjectView {
    var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// True when the selected API/transport can forward the image binary.
    var referenceImageTransportWarning: String? {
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

    var referenceImageSummaryText: String {
        guard let referenceImage else { return "None" }
        var text = referenceImage.summary
        if referenceAnalysisSummary != nil { text += " · with reference app analysis" }
        return text
    }

    var trimmedIconDescription: String { iconDescription.trimmingCharacters(in: .whitespacesAndNewlines) }

    var developerIdentityAvailable: Bool {
        !developerIdentityName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || developerIdentityHasLogo
    }

    var developerIdentity: DeveloperIdentity? {
        guard useDeveloperIdentityInAbout, developerIdentityAvailable else { return nil }
        let identity = DeveloperIdentity(name: developerIdentityName, logoPNG: DeveloperIdentityStore().loadLogoPNG())
        return identity.isAvailable ? identity : nil
    }

    /// Every created app keeps the saved developer identity: exact canonical
    /// name ("JPHsystems") and the saved logo asset when available.
    var aboutIdentityInstruction: String? {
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
    var adaptUnitTestDefaultPrompt: String {
        "Generate or update focused Swift Testing unit tests for this app's models and @Observable stores without changing the app's behaviour."
    }

    /// Slash command at the start of the prompt, if it matches an enabled command.
    var activeSlashExpansion: AgentSlashExpansion {
        let folder = adaptedProject?.folder
        let commands = ProjectSlashCommandStore.merged(sqliteCommands: slashCommands, projectFolder: folder)
        return AgentSlashCommandStore.expand(trimmedPrompt, commands: commands)
    }

    /// The app idea / reference fallback without the developer identity text.
    var generationBasePrompt: String {
        let expanded = activeSlashExpansion.expandedPrompt
        let base = ReferenceImageAttachment.resolvedPrompt(expanded, referenceImage: referenceImage, adapting: adaptMode)
        if adaptMode, base.isEmpty, includeTests { return adaptUnitTestDefaultPrompt }
        return base
    }

    func insertSlashCommand(_ command: AgentSlashCommand) {
        prompt = "/\(command.name) " + (prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : prompt)
        focusedField = .prompt
    }

    /// Shows the plan approval gate when enabled; returns true when the user
    /// approves writing the generated files.
    func approvePlanIfNeeded(_ result: AgentGenerationResult, projectName: String, adapting: Bool) async -> Bool {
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
    func activeInstructionsPanel(_ project: AdaptableProject) -> some View {
        let instructions = ProjectInstructionStore.load(folder: project.folder)
        let sourceChars = project.swiftFiles.reduce(0) { $0 + $1.contents.count }
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 5) {
                if instructions.files.isEmpty {
                    Text("No AGENTS.md, CLAUDE.md, .cursorrules or .github/copilot-instructions.md files were found in \(project.folder.lastPathComponent). The agent uses the built-in \(currentFramework?.badgeTitle ?? "SwiftUI") baseline and your global skills.")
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

    func enqueueSteeringMessage() {
        let message = steeringDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        steeringQueue.enqueue(message)
        steeringDraft = ""
        appendAgentOutput("Steering update queued (\(steeringQueue.pendingCount) pending) — injected at the next agent step when workspace tools are active.")
    }

    /// App idea plus the attached reference image fallback and the automatic
    /// About-screen instruction for every created app.
    var generationPrompt: String {
        var base = generationBasePrompt
        if let about = aboutIdentityInstruction {
            base = base.isEmpty ? about : base + "\n\n" + about
        }
        return base
    }

    var usingAI: Bool { !trimmedPrompt.isEmpty || referenceImage != nil || (adaptMode && includeTests) }

    var selectedExternalAgent: ExternalAgent? {
        guard let id = selectedExternalAgentID else { return nil }
        return externalAgents.first(where: { $0.id == id && $0.enabled })
    }

    var promptAgentChoices: [PromptAgentChoice] {
        PromptAgentCatalog.choices(from: profiles, externalAgents: externalAgents)
    }

    var aiReady: Bool {
        if let agent = selectedExternalAgent { return agent.validationError == nil }
        return aiSettings.validationError(token: aiKey) == nil
    }

    var promptChoiceSelection: String {
        if let id = selectedExternalAgentID { return "agent:" + id }
        if let id = selectedProfileID { return "profile:" + id.uuidString }
        return ""
    }

    var profileSelectionBinding: Binding<String> {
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

    func applyPromptProfile(_ profile: AIProfile) {
        selectedExternalAgentID = nil
        aiSettings = profile.settings
        aiKey = profile.token
        selectedProfileID = profile.id
    }

    func applyPromptExternalAgent(_ agent: ExternalAgent) {
        selectedExternalAgentID = agent.id
    }

    /// Re-selects the provider/model (or External Agent) a project was created
    /// or last edited with, so continuing the project keeps using that model.
    func restorePromptModel(_ preference: PromptModelPreference) {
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

    var effectivePrompt: String {
        let withoutSkills = SkillsStore().promptByStrippingInvocations(from: generationPrompt, skills: allSkills)
        return MCPStore.strippingMentions(from: withoutSkills)
    }

    var activeSkills: [AgentSkill] {
        let provider: AIProviderKind? = selectedExternalAgent == nil ? aiSettings.provider : nil
        let modelID: String? = selectedExternalAgent.map { $0.trimmedModelOverride } ?? aiSettings.trimmedModel
        return SkillsStore().activeSkills(forPrompt: trimmedPrompt, from: allSkills, provider: provider, modelID: modelID, projectOverrides: projectAgentOverrides)
    }

    var promptIssue: String? {
        guard usingAI, effectivePrompt.count < 6 else { return nil }
        return "Describe the app a bit more (after any /skill-name) so the agent knows what to build."
    }

    var iconIssue: String? {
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

    var approvedIconPNG: Data? {
        guard generateIcon, iconChoice == .accepted, let iconPreviewPNG, AppIconGenerator.isUsableIconPNG(iconPreviewPNG) else { return nil }
        return iconPreviewPNG
    }

    var issue: String? { request.validationError() ?? iconIssue ?? promptIssue }

    var activeSkillCount: Int { activeSkills.count }

    var effectiveMCPEnabled: Bool { projectAgentOverrides.effectiveMCPEnabled(global: MCPStore.useDuringGeneration) }

    var effectiveMCPServers: [MCPServerConfig] { projectAgentOverrides.applying(to: MCPStore.load()) }

    var enabledMCPServerCount: Int { effectiveMCPServers.filter { $0.enabled && $0.hasEndpoint }.count }

    var projectOverridesFolder: URL? { adaptMode ? adaptedProject?.folder : nil }

    func starterChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .fixedSize(horizontal: true, vertical: false)
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .help("Fill the prompt with the \(title) starter idea — you can edit it before creating")
    }

    func applyStarterPrompt(_ starterPrompt: String, icon: String) {
        prompt = starterPrompt
        if iconDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            iconDescription = icon
        }
        promptFileError = nil
        promptFileNotice = nil
        focusedField = .prompt
    }

    var aiPanel: some View {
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
                        if FrameworkSupport.isGodot(effectiveFrameworkID), !trimmedPrompt.lowercased().contains("@mcp:godot") {
                            Button { insertMention("@mcp:godot") } label: {
                                Label("Add @mcp:godot", systemImage: "gamecontroller.fill")
                            }
                            .controlSize(.small)
                            .disabled(busy)
                            .help("Godot 4 project detected — mention the built-in Godot MCP server (@mcp:godot) in this prompt to suggest enabling it for this run. Enable it in Settings → MCP first (opt-in, off by default).")
                        }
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
                                        Label(FrameworkSupport.isGodot(effectiveFrameworkID) && server.isGodot ? "Suggested · \(server.name) (@mcp:\(server.id))" : "\(server.name) (@mcp:\(server.id))", systemImage: server.enabled ? (server.isStdio ? "terminal" : "network") : (server.isStdio ? "terminal.fill" : "network.slash"))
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
                             : "\(previewSummary.promptPlaceholder) Mention /skill-id (or @skill-id) to apply a skill, or @mcp:server-id to use an MCP server.")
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
                              : previewSummary.promptPlaceholder)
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
                            if FrameworkSupport.isGodot(effectiveFrameworkID) {
                                starterChip("Godot game", icon: "gamecontroller.fill") { loadGodotExample() }
                            } else {
                                starterChip("HelloWorld", icon: "wand.and.stars") { loadHelloWorldExample() }
                                starterChip("Habit Tracker", icon: "checklist") {
                                    applyStarterPrompt(
                                        FrameworkPreviewSummary.adaptedStarterPrompt("A friendly habit tracker with daily check-ins, streaks, weekly progress, reminders and a calm modern SwiftUI design. Include realistic sample habits, an add-habit sheet and clear empty states.", frameworkID: effectiveFrameworkID),
                                        icon: "A clean rounded app icon with a bright checkmark and a subtle calendar grid, soft mint gradient, no text"
                                    )
                                }
                                starterChip("Photo Journal", icon: "photo.on.rectangle") {
                                    applyStarterPrompt(
                                        FrameworkPreviewSummary.adaptedStarterPrompt("A photo journal app that saves memories as photo cards with captions, dates, places, mood tags and search, using a warm modern SwiftUI design. Include realistic sample entries and a detail view.", frameworkID: effectiveFrameworkID),
                                        icon: "A warm textured camera lens with a small journal bookmark, soft sunset gradient, no text"
                                    )
                                }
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

    var referenceImageSection: some View {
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

    func choosePromptFile() {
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

    func loadPromptFile(from url: URL) {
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

    func chooseReferenceImage() {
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

    func loadReferenceImage(from url: URL) {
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

    func loadReferenceImage(data: Data, name: String) {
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

    func handleReferenceProviders(_ providers: [NSItemProvider]) {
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

    func removeReferenceImage() {
        referenceImage = nil
        referenceImageError = nil
        referenceDropTargeted = false
        appendAgentOutput("Reference image removed.")
        errorMessage = nil
    }

    func insertMention(_ token: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        prompt = trimmed.isEmpty ? token + " " : trimmed + " " + token + " "
        errorMessage = nil
        focusedField = .prompt
    }

    var draftMCPServers: [ProjectDraft.MCPServerSnapshot] {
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

    var activeMCPSummary: String {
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

    var activeSkillSummary: String {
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

    var promptProfilePickerRow: some View {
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
                let disabledAgentCount = externalAgents.filter { !$0.enabled }.count
                if promptAgentChoices.compactMap(\.externalAgent).isEmpty && disabledAgentCount > 0 {
                    Text(disabledAgentCount == 1
                         ? "1 external agent is disabled — enable it in Settings → AI → External Agents and it appears here."
                         : "\(disabledAgentCount) external agents are disabled — enable them in Settings → AI → External Agents and they appear here.")
                        .appFont(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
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

    @MainActor func requestTierSwitch(_ prompt: TierSwitchPrompt) async -> AIProfile? {
        await withCheckedContinuation { continuation in
            tierSwitchContinuation = continuation
            tierSwitchPrompt = prompt
            tierSwitchSelection = prompt.options.first?.id
            showingTierSwitch = true
        }
    }

    func resolveTierSwitch(_ profile: AIProfile?) {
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

    var aiTitle: String {
        if let agent = selectedExternalAgent {
            return "External Agent · \(agent.trimmedName)" + (agent.trimmedModelOverride.isEmpty ? "" : " · \(agent.trimmedModelOverride)")
        }
        if aiReady { return "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" }
        return "AI provider not ready"
    }

    var aiDetail: String {
        if let agent = selectedExternalAgent {
            return "\(agent.transport.displayName) · \(agent.endpointSummary) · selected explicitly for this prompt — no routing or fallback."
        }
        if let issue = aiSettings.validationError(token: aiKey) {
            return issue + " Open AI Settings to choose a provider, model and key."
        }
        if usingAI && adaptMode {
            return FrameworkPreviewSummary(frameworkID: adaptMode ? adaptedProject?.frameworkPluginID : effectiveFrameworkID, appName: previewName, usingAI: true).adaptAIWriterNote
        }
        if usingAI {
            return previewSummary.aiDetail
        }
        return adaptMode ? "Describe a change to update the loaded app, or leave empty to only replace its icon below. Tokens stay in a protected file." : "Enter an idea to generate a multi-file app, or leave empty for the starter. Tokens stay in a protected file."
    }

    var appWorking: Bool {
        busy || adaptLoading || xcodegenBusy || iconGenerating || inspectingReference
    }

    func agentIsErrorLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("error") || lower.contains("failed") || lower.contains("rejected") || lower.contains("could not") || lower.contains("stopped:") || lower.contains("rolled back")
    }

    func agentIsWarningLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("warning") || lower.contains("warn:") || lower.contains("skipped") || lower.contains("retry") || lower.contains("retrying") || lower.contains("timed out") || lower.contains("timeout") || lower.contains("fallback")
    }

    func agentIsStoppedLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("stopped:") || lower.contains("cancelled") || lower.contains("canceled") || lower.contains("stopped by user")
    }

    func agentIsSuccessLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("validated") || lower.contains("syntax check passed") || lower.contains("done:") || lower.contains("project file updated") || lower.contains("applied")
    }

    var agentOutputErrorCount: Int { agentOutput.filter { agentIsErrorLine($0) }.count }

    var agentOutputWarningCount: Int { agentOutput.filter { agentIsWarningLine($0) && !agentIsErrorLine($0) }.count }

    var agentOutputStopped: Bool { agentOutput.contains { agentIsStoppedLine($0) } }

    var agentOutputStatusText: String {
        if busy { return activity ?? "Agent is working…" }
        if agentOutput.isEmpty { return "Waiting for agent output" }
        if agentOutputStopped { return "Stopped" }
        if let last = agentOutput.last, agentIsErrorLine(last), !agentIsSuccessLine(last) { return "Finished with issues" }
        return "Finished"
    }

    var agentOutputStatusColor: Color {
        if busy { return Color(red: 0.46, green: 0.86, blue: 0.98) }
        if agentOutputStopped { return Color.white.opacity(0.45) }
        if agentOutputErrorCount > 0 { return Color(red: 1.0, green: 0.66, blue: 0.36) }
        return Color(red: 0.46, green: 0.95, blue: 0.68)
    }

    var agentOutputDurationLabel: String? {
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

    var agentContextLabel: String? {
        if let external = selectedExternalAgent {
            return "External Agent · \(external.trimmedName)"
        }
        let provider = aiSettings.provider.rawValue
        guard !provider.isEmpty else { return nil }
        let model = aiSettings.trimmedModel
        return model.isEmpty ? provider : "\(provider) · \(model)"
    }

    func agentMetricBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9 * appFontScale, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.24)))
            .fixedSize()
    }

    func toggleAgentOutputSize() {
        withAnimation(.easeInOut(duration: 0.18)) {
            if agentOutputExpanded {
                agentOutputEnlarged.toggle()
            } else {
                agentOutputExpanded = true
                agentOutputEnlarged = false
            }
        }
    }

    func agentOutputPlainText() -> String {
        SecretRedactor.redactAppText(agentOutput.joined(separator: "\n"))
    }

    func copyAgentOutput() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(agentOutputPlainText(), forType: .string)
    }

    func saveAgentOutput() {
        let panel = NSSavePanel()
        panel.title = "Save Live Agent Output"
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Agent-Output-\(stamp).txt"
        panel.allowedContentTypes = [UTType(filenameExtension: "txt") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? agentOutputPlainText().write(to: url, atomically: true, encoding: .utf8)
    }

    var agentOutputPanel: some View {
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
                    if busy, let gate = modelSwitchGate, gate.isPaused {
                        Text("PAUSED")
                            .font(.system(size: 8.5 * appFontScale, weight: .heavy, design: .monospaced))
                            .foregroundStyle(Color(red: 1.0, green: 0.76, blue: 0.30))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(red: 1.0, green: 0.76, blue: 0.30).opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color(red: 1.0, green: 0.76, blue: 0.30).opacity(0.28)))
                            .help("The task is paused between model steps — choose a model in the pause sheet or press Resume")
                    } else if busy {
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
                    if busy, !activeRunModelLabel.isEmpty {
                        Text(activeRunModelLabel)
                            .font(.system(size: 9.5 * appFontScale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(red: 0.62, green: 0.80, blue: 0.98).opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help("The provider/model this run is calling with right now\(modelSwitchGate != nil ? ". Pause → Choose Model… switches it for the rest of the task" : "").")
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
                    if busy, let gate = modelSwitchGate {
                        if gate.isPaused {
                            Button { resumeModelSwitch(with: nil) } label: {
                                Label("Resume", systemImage: "play.fill")
                                    .appFont(.caption2, weight: .semibold)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(Color(red: 1.0, green: 0.76, blue: 0.30))
                            .help("Continue the paused task with the current model")
                            .accessibilityLabel("Resume AI agent")
                        } else {
                            Button { pauseForModelSwitch() } label: {
                                Label("Pause", systemImage: "pause.fill")
                                    .appFont(.caption2, weight: .semibold)
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(Color(red: 0.95, green: 0.80, blue: 0.35))
                            .help("Pause the task at the next model step and choose another model to continue with")
                            .accessibilityLabel("Pause AI agent")
                        }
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
                        Task { @MainActor in proxy.scrollTo("agentBottom", anchor: .bottom) }
                    }
                    .onChange(of: agentOutput) { _, _ in
                        guard !agentOutput.isEmpty else { return }
                        withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("agentBottom", anchor: .bottom) }
                    }
                    .onChange(of: busy) { _, working in
                        let _ = working
                        Task { @MainActor in

                            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("agentBottom", anchor: .bottom) }
                        }
                    }
                    .onChange(of: agentOutputEnlarged) { _, _ in
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: UInt64((0.22) * 1_000_000_000))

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

    func agentLineColor(_ line: String) -> Color {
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

    func loadHelloWorldExample() {
        name = "HelloWorld"
        organization = AppIdentityStore.loadOrganizationIdentifier()
        minimum = "18.0"
        initialVersion = NewProjectRequest.defaultVersion
        devices = .universal
        prompt = FrameworkPreviewSummary.adaptedStarterPrompt(Self.examplePrompt, frameworkID: effectiveFrameworkID)
        iconDescription = Self.exampleIconDescription
        generateIcon = true
        clearIconPreview()
        errorMessage = nil
    }

    /// Fills the New Project form with the Godot 4 example game (OrbTap): a
    /// small tap-the-orbs game in GDScript 2.0 that the Godot 4 framework can
    /// export and build. Matches Examples/OrbTap in the repository.
    func loadGodotExample() {
        name = GodotExample.name
        organization = AppIdentityStore.loadOrganizationIdentifier()
        minimum = "15.0"
        initialVersion = NewProjectRequest.defaultVersion
        devices = .phone
        prompt = GodotExample.prompt
        iconDescription = GodotExample.iconDescription
        generateIcon = true
        clearIconPreview()
        errorMessage = nil
    }

    func seedDemoAgentLog() {
        guard agentOutput.isEmpty else { return }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = "PulseNotes" }
        agentOutputExpanded = true
        agentOutputEnlarged = false
        agentStartedAt = Date().addingTimeInterval(-38)
        busy = true
        activity = "Streaming app files from the AI provider…"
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

    func appendAgentOutput(_ raw: String) {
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

    func isStopError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        return AgentClient.isCancellationError(error)
    }

    func stopAgent() {
        guard busy || agentTask != nil else { return }
        appendAgentOutput("Stop requested — cancelling the in-flight request and stopping model retries/failover…")
        agentTask?.cancel()
        agentTask = nil
        if tierSwitchContinuation != nil {
            resolveTierSwitch(nil)
        }
        handleAgentStopped(adapt: adaptMode)
    }

    func handleAgentStopped(adapt: Bool) {
        agentTask = nil
        busy = false
        activity = nil
        agentStartedAt = nil
        clearModelSwitchGate()
        if adapt {
            adaptError = "Stopped by user."
        } else {
            removeCreatedTargetFolderIfEmpty()
            errorMessage = "Stopped by user."
        }
        appendAgentOutput("Stopped by user — no further models will be tried.")
    }

    /// Clears the pause gate after a run ends (success, failure or stop) so
    /// nothing stays suspended and the Pause button disappears.
    func clearModelSwitchGate() {
        modelSwitchGate?.resume()
        modelSwitchGate = nil
        showingModelPause = false
        activeRunModelLabel = ""
    }

    /// Pauses the running AI task at its next model step (an in-flight request
    /// finishes first) and shows the model picker, so another provider/model
    /// can be chosen — for example when the current one ran out of quota, is
    /// slow or produces poor output — and the SAME task continues with it.
    func pauseForModelSwitch() {
        guard busy, let gate = modelSwitchGate, !gate.isPaused else { return }
        gate.pause()
        modelPauseProfiles = AIProfileStore.load()
        modelPauseSelection = nil
        modelPauseCurrentLabel = "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)"
        appendAgentOutput("Paused at the next model step — choose another model to continue with it, or resume with the current one (\(modelPauseCurrentLabel)).")
        showingModelPause = true
    }

    /// Resumes a paused task, optionally continuing with the chosen
    /// provider/model from the pause sheet.
    func resumeModelSwitch(with profile: AIProfile?) {
        guard let gate = modelSwitchGate, gate.isPaused else {
            showingModelPause = false
            return
        }
        showingModelPause = false
        if let profile {
            gate.resume(with: AgentModelSwitchSelection(
                settings: profile.settings,
                token: profile.token,
                label: "\(profile.provider.rawValue) · \(profile.model)"
            ))
            // Reflect the switch in the app itself: the live model chip, the
            // per-prompt picker and the next prompt all use the new model.
            aiSettings = profile.settings
            aiKey = profile.token
            selectedExternalAgentID = nil
            selectedProfileID = profile.id
            activeRunModelLabel = "\(profile.provider.rawValue) · \(profile.model)"
            appendAgentOutput("Resuming the task with \(profile.provider.rawValue) · \(profile.model) — the conversation so far is kept.")
        } else {
            gate.resume()
            appendAgentOutput("Resuming the task with the current model (\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel))…")
        }
    }
}
