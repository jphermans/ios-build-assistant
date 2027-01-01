import Foundation

struct AgentFile: Codable, Equatable {
    let path: String
    let contents: String

    enum CodingKeys: String, CodingKey {
        case path, contents, content
    }

    init(path: String, contents: String) {
        self.path = path
        self.contents = contents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        if let value = try container.decodeIfPresent(String.self, forKey: .contents) {
            contents = value
        } else {
            contents = try container.decode(String.self, forKey: .content)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(contents, forKey: .contents)
    }
}

/// Files and optional Swift Package Manager declarations returned by one agent
/// turn. Packages come from validated `===PACKAGE: ...===` lines.
struct AgentGenerationResult {
    let files: [AgentFile]
    let packages: [SwiftPackageDependency]
    /// Optional `<plan>…</plan>` checklist from the model, remembered for
    /// optional Simulator UI verification.
    let plan: [String]?
}

/// Metadata and existing sources passed to the coding agent for an in-place edit.
struct ProjectAdaptContext {
    let appName: String
    let bundleID: String
    let minimum: String
    let devices: String
    let files: [AgentFile]
    /// Project folder where `.iosbuildassistant/project-context.md` is cached.
    var projectFolder: URL? = nil
    /// Files changed by earlier adaptations (prioritized for full contents).
    var recentFiles: [String] = []
    /// Framework plugin for web-framework projects (nil = native SwiftUI).
    var frameworkPluginID: String? = nil
    /// Native device plugins selected for this framework project.
    var selectedDevicePluginIDs: [String] = []
    /// iPhone Duo foldable support through @erkamyaman/capacitor-foldable.
    var iphoneDuo: Bool = false

    func withProjectFolder(_ folder: URL) -> ProjectAdaptContext {
        var copy = self
        copy.projectFolder = folder.standardizedFileURL
        return copy
    }

    func withRecentFiles(_ paths: [String]) -> ProjectAdaptContext {
        var copy = self
        copy.recentFiles = paths
        return copy
    }

    /// Existing sources embedded in the user message, bounded to keep requests reliable.
    func existingSourcesText(maxChars: Int = 160_000) -> String {
        var blocks: [String] = []
        var used = 0
        for file in files {
            let block = "===FILE: \(file.path)===\n\(file.contents)\n===END FILE==="
            if used + block.count > maxChars { break }
            blocks.append(block)
            used += block.count
        }
        return blocks.joined(separator: "\n\n")
    }

    var includedFilePaths: [String] { files.map(\.path) }
}

/// Compiler diagnostics sent to the model for a "Fix with AI" repair turn.
struct ProjectRepairContext {
    let diagnostics: String
    let errorCount: Int
    let referencedFileCount: Int

    init(diagnostics: String, errorCount: Int, referencedFileCount: Int = 1) {
        self.diagnostics = diagnostics
        self.errorCount = errorCount
        self.referencedFileCount = referencedFileCount
    }
}

/// User-configurable workspace tool budget (Settings → Automation). Stored in
/// SQLite as a plain string so it uses the existing settings table.
enum AgentWorkspaceToolSettings {
    static let maxRoundsKey = "agent.workspaceToolMaxRounds.v1"
    static let defaultMaxRounds = 32
    static let minimumMaxRounds = 4
    static let maximumMaxRounds = 200

    static func clamped(_ value: Int) -> Int {
        min(max(value, minimumMaxRounds), maximumMaxRounds)
    }

    static var maxRounds: Int {
        get {
            let raw = SettingsDatabase.string(forKey: maxRoundsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return clamped(Int(raw) ?? defaultMaxRounds)
        }
        set {
            SettingsDatabase.set(String(clamped(newValue)), forKey: maxRoundsKey)
        }
    }
}

enum CodingAgent {
    static let maxFiles = 16
    static let maxTotalBytes = 200_000

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if Task.isCancelled { return true }
        return AgentClient.isCancellationError(error)
    }

    final class CompletionRaceBox: @unchecked Sendable {
        let lock = NSLock()
        var finished = false

        /// Atomically claims the single resume slot. Synchronous so it is safe
        /// to call from async tasks without NSLock unavailable-from-async warnings.
        func tryReserve() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            finished = true
            return true
        }
    }

    /// Starts the request as an unstructured task and races it against an
    /// optional timeout. Returns whether the timeout fired first; the request
    /// task keeps running if the timeout wins so the caller can offer a tier
    /// switch or continue waiting for it.
    static func startRequest(_ client: AgentClient, messages: [AgentMessage], settings: AISettings, token: String, timeout: TimeInterval?) async -> (task: Task<String, Error>, timedOut: Bool) {
        let task = Task { try await client.complete(messages: messages, settings: settings, token: token) }
        guard let timeout, timeout > 0 else { return (task, false) }
        let box = CompletionRaceBox()
        let timedOut = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            Task {
                _ = await task.result
                if box.tryReserve() { continuation.resume(returning: false) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if box.tryReserve() { continuation.resume(returning: true) }
            }
        }
        return (task, timedOut)
    }

    /// Pause/model-switch checkpoint used between model requests: waits while
    /// the user paused the run (Stop still cancels through task cancellation),
    /// then adopts the chosen provider/model for the next request.
    static func applyModelSwitch(_ gate: AgentModelSwitchGate?, settings: inout AISettings, token: inout String, onOutput: (@MainActor (String) -> Void)?) async throws {
        guard let gate else { return }
        try await gate.waitWhilePaused()
        if let selection = gate.takeSelection() {
            settings = selection.settings
            token = selection.token
            await onOutput?("Model switched to \(selection.label) — continuing the task with the new choice.")
        }
    }

    static func startWorkspaceRequest(
        client: AgentClient,
        messages: [AgentMessage],
        settings: AISettings,
        token: String,
        runtime: AgentToolRuntime,
        timeout: TimeInterval?,
        steering: AgentSteeringQueue? = nil,
        modelSwitch: AgentModelSwitchGate? = nil,
        onOutput: (@MainActor (String) -> Void)?
    ) async -> (task: Task<String, Error>, timedOut: Bool) {
        let task = Task {
            try await runWorkspaceToolLoop(
                client: client,
                messages: messages,
                settings: settings,
                token: token,
                runtime: runtime,
                steering: steering,
                modelSwitch: modelSwitch,
                onOutput: onOutput
            )
        }
        guard let timeout, timeout > 0 else { return (task, false) }
        let box = CompletionRaceBox()
        let timedOut = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            Task {
                _ = await task.result
                if box.tryReserve() { continuation.resume(returning: false) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if box.tryReserve() { continuation.resume(returning: true) }
            }
        }
        return (task, timedOut)
    }

    static func awaitRequest(_ task: Task<String, Error>) async throws -> String {
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static let emptyStopNudge = "You ended this turn without any text or tool call. Continue the task now, or explain in one sentence why you are stopping (and include the required ===FILE blocks if the work is complete)."

    /// Injects background subagent findings as `<background-result>` messages.
    static func appendBackgroundResults(runtime: AgentToolRuntime, conversation: inout [AgentMessage], onOutput: (@MainActor (String) -> Void)?) async {
        let ready = runtime.drainBackgroundResults()
        guard !ready.isEmpty else { return }
        await onOutput?("Background subagent finished — \(ready.count) result\(ready.count == 1 ? "" : "s") delivered to the agent.")
        for entry in ready {
            conversation.append(AgentMessage(role: .user, content: entry))
        }
    }

    /// Compacts older turns when the estimated prompt nears the context window
    /// (15% free buffer, at least 16k tokens) and reports the context meter.
    static func compactIfNeeded(conversation: inout [AgentMessage], settings: AISettings, force: Bool = false, onOutput: (@MainActor (String) -> Void)?) async {
        let window = AgentUsageStore.contextWindow(provider: settings.provider.rawValue, model: settings.trimmedModel)
        guard window > 0 else { return }
        let percent = AgentContextCompactor.usagePercent(messages: conversation, contextWindow: window)
        let shouldCompact = force || AgentContextCompactor.shouldCompact(messages: conversation, contextWindow: window)
        guard shouldCompact else {
            if percent >= 50 { await onOutput?("Context: \(percent)% of \(window) tokens (estimated).") }
            return
        }
        let result = AgentContextCompactor.compact(messages: conversation, contextWindow: window)
        guard result.compacted else { return }
        conversation = result.messages
        let after = AgentContextCompactor.usagePercent(messages: conversation, contextWindow: window)
        await onOutput?("Context compacted: \(result.removedCount) earlier message\(result.removedCount == 1 ? "" : "s") summarized (\(percent)% → \(after)% of \(window) tokens).")
    }

    /// Builds the extra user message carrying tool attachments (images read by
    /// read_file) so every provider receives them as multimodal image input.
    static func attachmentMessage(for call: AgentToolCall, result: AgentWorkspaceToolResult) -> AgentMessage? {
        guard !result.attachments.isEmpty else { return nil }
        return AgentMessage(role: .user, content: "Multimodal attachment from tool `\(call.name)`: \(result.text)", images: result.attachments)
    }

    static func runWorkspaceToolLoop(
        client: AgentClient,
        messages: [AgentMessage],
        settings: AISettings,
        token: String,
        runtime: AgentToolRuntime,
        steering: AgentSteeringQueue? = nil,
        modelSwitch: AgentModelSwitchGate? = nil,
        onOutput: (@MainActor (String) -> Void)?
    ) async throws -> String {
        var settings = settings
        var token = token
        let tools = runtime.toolSpecs
        var conversation = messages
        var useTextProtocol = false
        var emptyStopRetried = false
        let maxRounds = AgentWorkspaceToolSettings.maxRounds
        for round in 0..<maxRounds {
            try Task.checkCancellation()
            // Pause/model-switch checkpoint: adopted before this round's model
            // request so a switched model serves the next step of this loop.
            try await applyModelSwitch(modelSwitch, settings: &settings, token: &token, onOutput: onOutput)
            if let steering, let update = steering.dequeue() {
                conversation.append(AgentMessage(role: .user, content: "User steering update (follow this now): " + update))
                await onOutput?("Steering update queued for the next step: \(update.prefix(180))")
            }
            await appendBackgroundResults(runtime: runtime, conversation: &conversation, onOutput: onOutput)
            await compactIfNeeded(conversation: &conversation, settings: settings, onOutput: onOutput)
            if round > 0 {
                await onOutput?("Workspace tools: asking the agent for the next step (round \(round + 1))…")
            }
            let completion: AgentToolCompletion
            if useTextProtocol {
                let textMessages = textToolMessages(conversation, tools: tools)
                let text = try await client.complete(messages: textMessages, settings: settings, token: token)
                completion = AgentToolCompletion(text: text, toolCalls: parseTextToolCalls(text))
            } else {
                do {
                    completion = try await client.completeWithTools(messages: conversation, settings: settings, token: token, tools: tools)
                } catch {
                    if isToolsUnsupported(error) {
                        await onOutput?("Workspace tools: provider does not support native tool calling — switching to the text tool protocol.")
                        useTextProtocol = true
                        continue
                    }
                    throw error
                }
            }
            var calls = completion.toolCalls
            if calls.isEmpty, completion.text.contains("<tool_call>") {
                calls = parseTextToolCalls(completion.text)
            }
            if calls.isEmpty {
                if completion.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !emptyStopRetried {
                        emptyStopRetried = true
                        await onOutput?("The model ended its turn with an empty response — asking it to continue once.")
                        conversation.append(AgentMessage(role: .user, content: emptyStopNudge))
                        continue
                    }
                }
                return completion.text
            }
            emptyStopRetried = false
            let labels = calls.map { "\($0.name)\(summarizeToolArguments($0.arguments))" }.joined(separator: ", ")
            await onOutput?("Workspace tools: agent requested \(calls.count) call\(calls.count == 1 ? "" : "s"): \(labels)")
            if useTextProtocol {
                conversation.append(AgentMessage(role: .assistant, content: completion.text))
                var resultLines: [String] = []
                var attachments: [AgentMessage] = []
                for (index, call) in calls.enumerated() {
                    let result = await executeToolCall(call, runtime: runtime, onOutput: onOutput)
                    resultLines.append("[\(index + 1)] \(call.name): \(result.forModel)")
                    if let message = attachmentMessage(for: call, result: result) { attachments.append(message) }
                }
                conversation.append(AgentMessage(
                    role: .user,
                    content: "Workspace tool results:\n\n\(resultLines.joined(separator: "\n\n"))\n\nContinue. When you are finished, return the final answer with the required ===FILE blocks and no <tool_call> blocks."
                ))
                conversation.append(contentsOf: attachments)
            } else {
                conversation.append(AgentMessage(role: .assistant, content: completion.text, toolCalls: calls))
                var attachments: [AgentMessage] = []
                for call in calls {
                    let result = await executeToolCall(call, runtime: runtime, onOutput: onOutput)
                    conversation.append(AgentMessage(role: .tool, content: result.forModel, toolCallID: call.id, toolName: call.name))
                    if let message = attachmentMessage(for: call, result: result) { attachments.append(message) }
                }
                conversation.append(contentsOf: attachments)
            }
        }
        throw AgentError.invalidResponse("The agent used \(maxRounds) workspace tool rounds without returning a final answer. Ask it to continue or split a very large request into smaller parts.")
    }

    static func runCodexWorkspaceToolLoop(
        messages: [AgentMessage],
        settings: AISettings,
        token: String,
        runtime: AgentToolRuntime,
        steering: AgentSteeringQueue? = nil,
        modelSwitch: AgentModelSwitchGate? = nil,
        onOutput: (@MainActor (String) -> Void)?
    ) async throws -> String {
        var settings = settings
        var token = token
        let tools = runtime.toolSpecs
        var conversation = messages
        var emptyStopRetried = false
        let maxRounds = AgentWorkspaceToolSettings.maxRounds
        let usingOAuth = CodexOAuth.isConnected()
        var useTextProtocol = !usingOAuth
        for round in 0..<maxRounds {
            try Task.checkCancellation()
            // Pause/model-switch checkpoint: adopted before this round's model
            // request so a switched model serves the next step of this loop.
            try await applyModelSwitch(modelSwitch, settings: &settings, token: &token, onOutput: onOutput)
            if let steering, let update = steering.dequeue() {
                conversation.append(AgentMessage(role: .user, content: "User steering update (follow this now): " + update))
                await onOutput?("Steering update queued for the next step: \(update.prefix(180))")
            }
            await appendBackgroundResults(runtime: runtime, conversation: &conversation, onOutput: onOutput)
            await compactIfNeeded(conversation: &conversation, settings: settings, onOutput: onOutput)
            if round > 0 {
                await onOutput?("Workspace tools: asking Codex for the next step (round \(round + 1))…")
            }
            let completion: AgentToolCompletion
            let native: Bool
            if !useTextProtocol {
                do {
                    if round == 0 {
                        await onOutput?("Codex OAuth workspace tools: using native Responses API tool calling…")
                    }
                    completion = try await CodexOAuth.completeWithTools(
                        messages: conversation,
                        model: settings.trimmedModel,
                        tools: tools,
                        onOutput: onOutput
                    )
                    native = true
                } catch {
                    if Task.isCancelled || error is CancellationError { throw CancellationError() }
                    if isCodexNativeToolsUnsupported(error) {
                        await onOutput?("Codex OAuth native tool calling is unavailable for this request — falling back to the text tool protocol.")
                        useTextProtocol = true
                        continue
                    }
                    throw error
                }
            } else {
                let textMessages = textToolMessages(conversation, tools: tools)
                let text: String
                if usingOAuth {
                    text = try await CodexOAuth.complete(messages: textMessages, model: settings.trimmedModel, onOutput: onOutput)
                } else {
                    if round == 0 {
                        let normalizedCodexModel = CodexOAuth.generationModelID(settings.trimmedModel)
                        let modelLabel = normalizedCodexModel.isEmpty ? "Codex default" : normalizedCodexModel
                        await onOutput?("Using Codex CLI (local) — codex exec --sandbox read-only in a temporary folder; workspace tools execute in the app with approval; model: \(modelLabel)…")
                    }
                    let transcript = textMessages.map { message in
                        "[\(message.role.rawValue.uppercased())]\n\(message.content)"
                    }.joined(separator: "\n\n")
                    text = try await CodexCLI.complete(
                        prompt: transcript,
                        model: settings.trimmedModel,
                        apiKey: token,
                        onLine: { line in
                            guard let onOutput else { return }
                            Task { @MainActor in onOutput("codex: \(line)") }
                        }
                    )
                }
                completion = AgentToolCompletion(text: text, toolCalls: parseTextToolCalls(text))
                native = false
            }
            var calls = completion.toolCalls
            if calls.isEmpty, completion.text.contains("<tool_call>") {
                calls = parseTextToolCalls(completion.text)
            }
            if calls.isEmpty {
                if completion.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !emptyStopRetried {
                    emptyStopRetried = true
                    await onOutput?("The model ended its turn with an empty response — asking it to continue once.")
                    conversation.append(AgentMessage(role: .user, content: emptyStopNudge))
                    continue
                }
                return completion.text
            }
            emptyStopRetried = false
            let labels = calls.map { "\($0.name)\(summarizeToolArguments($0.arguments))" }.joined(separator: ", ")
            await onOutput?("Workspace tools: agent requested \(calls.count) call\(calls.count == 1 ? "" : "s"): \(labels)")
            if native {
                conversation.append(AgentMessage(role: .assistant, content: completion.text, toolCalls: calls))
                var attachments: [AgentMessage] = []
                for call in calls {
                    let result = await executeToolCall(call, runtime: runtime, onOutput: onOutput)
                    conversation.append(AgentMessage(role: .tool, content: result.forModel, toolCallID: call.id, toolName: call.name))
                    if let message = attachmentMessage(for: call, result: result) { attachments.append(message) }
                }
                conversation.append(contentsOf: attachments)
            } else {
                conversation.append(AgentMessage(role: .assistant, content: completion.text))
                var resultLines: [String] = []
                var attachments: [AgentMessage] = []
                for (index, call) in calls.enumerated() {
                    let result = await executeToolCall(call, runtime: runtime, onOutput: onOutput)
                    resultLines.append("[\(index + 1)] \(call.name): \(result.forModel)")
                    if let message = attachmentMessage(for: call, result: result) { attachments.append(message) }
                }
                conversation.append(AgentMessage(
                    role: .user,
                    content: "Workspace tool results:\n\n\(resultLines.joined(separator: "\n\n"))\n\nContinue. When you are finished, return the final answer with the required ===FILE blocks and no <tool_call> blocks."
                ))
                conversation.append(contentsOf: attachments)
            }
        }
        throw AgentError.invalidResponse("The agent used \(maxRounds) workspace tool rounds without returning a final answer. Ask it to continue or split a very large request into smaller parts.")
    }

    static func isCodexNativeToolsUnsupported(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        if text.contains("flagged") || text.contains("usage policy") { return false }
        return text.contains("tool") || text.contains("function") || text.contains("unknown parameter") || text.contains("unsupported parameter") || text.contains("invalid parameter")
    }

    static func executeToolCall(
        _ call: AgentToolCall,
        runtime: AgentToolRuntime,
        onOutput: (@MainActor (String) -> Void)?
    ) async -> AgentWorkspaceToolResult {
        try? Task.checkCancellation()
        let started = Date()
        let result = await runtime.execute(call)
        let elapsed = Date().timeIntervalSince(started)
        let status = result.isError ? "failed" : "ok"
        await onOutput?(String(format: "Workspace tool %@%@ — %@ in %.2fs", call.name, summarizeToolArguments(call.arguments), status, elapsed))
        let flattened = result.text.replacingOccurrences(of: "\n", with: " ")
        let preview = String(flattened.prefix(240))
        await onOutput?("  → \(preview)\(flattened.count > 240 ? "…" : "")")
        return result
    }

    static func generate(
        request: NewProjectRequest,
        prompt: String,
        settings: AISettings,
        token: String,
        skills: [AgentSkill]? = nil,
        session: URLSession? = nil,
        referenceAnalysisContext: String? = nil,
        memoryNotes: String = "",
        projectMemory: [AgentMemoryEntry] = [],
        adaptContext: ProjectAdaptContext? = nil,
        repairContext: ProjectRepairContext? = nil,
        tierSwitchPrompt: (@MainActor (TierSwitchPrompt) async -> AIProfile?)? = nil,
        selectedPermissions: [AppPermission] = [],
        selectedCapabilities: [AppleCapability] = [],
        selectedPackages: [SwiftPackageDependency] = [],
        lottieFiles: [LottieAnimationUpload] = [],
        includeTests: Bool = false,
        frameworkPluginID: String? = nil,
        selectedDevicePluginIDs: [String] = [],
        iphoneDuo: Bool = false,
        developerIdentityName: String = "",
        developerIdentityHasLogo: Bool = false,
        referenceImage: ReferenceImageAttachment? = nil,
        externalAgent: ExternalAgent? = nil,
        workspaceRoot: URL? = nil,
        terminalFolder: URL? = nil,
        toolApproval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        terminalTranscript: AgentTerminalTranscript? = nil,
        projectAgentOverrides: ProjectAgentOverrides? = nil,
        steering: AgentSteeringQueue? = nil,
        modelSwitch: AgentModelSwitchGate? = nil,
        allowsQuestions: Bool = true,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> AgentGenerationResult {
        AgentUsageStore.beginBudgetWindow()
        ScreenAwake.begin(reason: "iOS Build Assistant is creating or editing an iOS app")
        defer { ScreenAwake.end() }
        let trimmedPrompt = ReferenceImageAttachment.resolvedPrompt(prompt, referenceImage: referenceImage, adapting: adaptContext != nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let projectFolder = adaptContext?.projectFolder ?? workspaceRoot
        let estimatedInputChars = trimmedPrompt.count + (adaptContext?.files.reduce(0) { $0 + $1.contents.count } ?? 0)
        if estimatedInputChars > 180_000 {
            await onOutput?("Context warning: the prompt plus project sources is about \(estimatedInputChars.formatted()) characters; the model may truncate older context. Focus the request, exclude unrelated files, or use workspace tools to inspect files on demand.")
        }
        AgentUsageStore.setActiveProject(request.name)
        defer { AgentUsageStore.clearActiveProject() }
        let loadProjectInstructions = adaptContext != nil && ProjectInstructionStore.isEnabled
        let projectInstructions = loadProjectInstructions ? ProjectInstructionStore.load(folder: projectFolder) : ProjectInstructions(files: [], totalChars: 0, truncated: false)
        let effectiveProjectOverrides = projectAgentOverrides ?? projectFolder.map { ProjectAgentOverridesStore.load(folder: $0) }
        let skillsStore = SkillsStore()
        let allSkills = skillsStore.load()
        let skillProvider: AIProviderKind? = externalAgent == nil ? settings.provider : nil
        let skillModelID = externalAgent.map { $0.trimmedModelOverride } ?? settings.trimmedModel
        let requestedSkills = SkillsStore.applyingProjectOverrides(
            skills ?? skillsStore.activeSkills(forPrompt: trimmedPrompt, from: allSkills, projectOverrides: effectiveProjectOverrides),
            overrides: effectiveProjectOverrides
        )
        let activeSkills = SkillsStore.filterSkillsForModel(requestedSkills, provider: skillProvider, modelID: skillModelID)
        let activeSkillIDs = Set(activeSkills.map(\.id))
        let skippedDeepSeekSkills = requestedSkills.filter { SkillsStore.isDeepSeekOnlySkill(id: $0.id) && !activeSkillIDs.contains($0.id) }
        let skillStrippedPrompt = skillsStore.promptByStrippingInvocations(from: trimmedPrompt, skills: skills ?? allSkills)
        let effectivePrompt = MCPStore.strippingMentions(from: skillStrippedPrompt)
        let selectedPermissionList = AppPermission.allCases.filter { selectedPermissions.contains($0) }
        let minimumPrompt = adaptContext == nil ? 6 : 4
        try Task.checkCancellation()
        guard effectivePrompt.count >= minimumPrompt else {
            throw AgentError.invalidPrompt(adaptContext == nil
                ? "Describe the app you want in a sentence or two (or add a description after any /skill-name or @mcp:server-id)."
                : "Describe the change you want in a few words (or add a description after any /skill-name or @mcp:server-id).")
        }
        let appName = adaptContext?.appName ?? request.name
        let frameworkID = adaptContext?.frameworkPluginID ?? frameworkPluginID
        let devicePluginIDs = FrameworkSupport.normalizedDevicePluginIDs(
            adaptContext?.frameworkPluginID != nil ? (adaptContext?.selectedDevicePluginIDs ?? []) : selectedDevicePluginIDs,
            frameworkID: frameworkID
        )
        let iphoneDuoEnabled = frameworkID == FrameworkSupport.capacitorID && (adaptContext?.frameworkPluginID != nil ? (adaptContext?.iphoneDuo ?? false) : iphoneDuo)
        let webFramework = frameworkID.map(FrameworkSupport.isFrameworkProject) ?? false
        let developerIdentityName = developerIdentityName.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedCapabilityList = AppleCapability.effective(selected: Set(selectedCapabilities), permissions: selectedPermissionList)
        let selectedPackageList = SwiftPackageDependency.merged(selectedPackages)
        let effectivePromptWithPermissions: String
        if webFramework, let frameworkID {
            // SwiftUI permission/capability sections instruct AVFoundation/PhotosUI
            // Swift code and confuse web framework apps; use a web-specific reminder.
            effectivePromptWithPermissions = effectivePrompt + FrameworkSupport.webUserPromptReminder(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs)
        } else {
            effectivePromptWithPermissions = effectivePrompt
                + AppPermission.promptSection(for: selectedPermissionList)
                + AppleCapability.promptSection(for: selectedCapabilityList, appName: appName)
        }
        if loadProjectInstructions {
            if projectInstructions.isEmpty {
                await onOutput?("Project instructions: no AGENTS.md, CLAUDE.md or .cursorrules found for this project.")
            } else {
                await onOutput?("Project instructions loaded: \(projectInstructions.fileList.joined(separator: ", ")) (\(projectInstructions.totalChars) chars).")
                if projectInstructions.truncated {
                    await onOutput?("Warning: project instruction files were truncated to \(ProjectInstructionStore.maxTotalChars) total characters / \(ProjectInstructionStore.maxFileChars) per file.")
                }
            }
        }
        if let externalAgent {
            await onOutput?("Provider: External Agent · \(externalAgent.trimmedName) · \(externalAgent.transport.displayName) · model: \(externalAgent.trimmedModelOverride.isEmpty ? "default" : externalAgent.trimmedModelOverride)")
            await onOutput?("Endpoint: \(externalAgent.endpointSummary)")
        } else {
            await onOutput?("Provider: \(settings.provider.rawValue) · model: \(settings.trimmedModel)")
            await onOutput?("Endpoint: \(settings.trimmedBaseURL)")
        }
        await onOutput?("Display sleep is blocked while the AI works (screen stays awake).")
        if let repair = repairContext, adaptContext != nil {
            if repair.errorCount > 0 {
                await onOutput?("Task: fix \(repair.errorCount) Swift compiler error\(repair.errorCount == 1 ? "" : "s") in \(appName) — requesting only corrected complete Swift files…")
                await onOutput?("Compiler diagnostics sent to the agent:\n\(repair.diagnostics)")
            } else {
                await onOutput?("Task: fix the xcodebuild build failure in \(appName) — no Swift compiler diagnostics were parsed; requesting only corrected complete Swift files…")
                await onOutput?("Build failure excerpt sent to the agent:\n\(repair.diagnostics)")
            }
        } else if adaptContext != nil {
            await onOutput?("Task: adapt existing app \(appName) — requesting only the Swift files that change…")
            await onOutput?("Change request: \(effectivePrompt.count) characters — preserving the existing app concept and features.")
            if includeTests {
                await onOutput?("Unit tests: Swift Testing generation enabled — the agent will generate/update 1–3 focused files in \(UnitTestSupport.testTargetName(for: appName))/ and validate them with swiftc -parse.")
            }
        } else {
            if let frameworkID, let plugin = FrameworkCatalog.plugin(id: frameworkID) {
                let frameworkLayout = FrameworkSupport.isGodot(frameworkID) ? "Godot 4 project in godot/ (GDScript 2.0, scenes, export preset)" : "thin Swift bridge + HTML/CSS/JS in \(FrameworkSupport.webRoot(for: frameworkID))/"
                await onOutput?("Prompt: \(effectivePrompt.count) characters — requesting a \(plugin.name) app (\(frameworkLayout))…")
                await onOutput?("Framework plugin: \(plugin.name) · device plugins: \(devicePluginIDs.isEmpty ? "none" : devicePluginIDs.joined(separator: ", "))")
            } else {
                await onOutput?("Prompt: \(effectivePrompt.count) characters — requesting a multi-file SwiftUI app…")
            }
            if includeTests {
                await onOutput?("Unit tests: Swift Testing generation enabled — the agent will also return 1–3 focused files in \(UnitTestSupport.testTargetName(for: appName))/ and validate them with swiftc -parse.")
            }
        }
        if !selectedPermissionList.isEmpty {
            await onOutput?("Selected permissions added to the prompt: \(selectedPermissionList.map(\.displayName).joined(separator: ", "))")
        }
        if !selectedCapabilityList.isEmpty {
            await onOutput?("Selected capabilities added to the prompt: \(selectedCapabilityList.map(\.displayName).joined(separator: ", "))")
        }
        if !selectedPackageList.isEmpty {
            await onOutput?("Selected SPM packages added to the prompt: \(selectedPackageList.map(\.packageLabel).joined(separator: "; "))")
        }
        if !lottieFiles.isEmpty {
            await onOutput?("Uploaded Lottie animations bundled in Resources/Lottie and added to the prompt: \(lottieFiles.map(\.resourcePath).joined(separator: ", "))")
        }
        if adaptContext == nil, !developerIdentityName.isEmpty || developerIdentityHasLogo {
            await onOutput?("Developer identity included in every created app: \(developerIdentityName.isEmpty ? "logo only" : "\"\(developerIdentityName)\"") \(developerIdentityHasLogo ? "· bundled DeveloperLogo asset" : "· no logo asset").")
        }
        if !activeSkills.isEmpty {
            await onOutput?("Skills: \(activeSkills.map { "\($0.name) (/\($0.id))" }.joined(separator: ", "))")
        }
        if !skippedDeepSeekSkills.isEmpty {
            await onOutput?("DeepSeek-only skills skipped for non-DeepSeek model (\(skillModelID.isEmpty ? "default model" : skillModelID)): \(skippedDeepSeekSkills.map { "\($0.name) (/\($0.id))" }.joined(separator: ", "))")
        }
        if let overrides = effectiveProjectOverrides, !overrides.isEmpty {
            let disabledSkills = allSkills.filter { overrides.skills[$0.id] == false }.map { "\($0.name) (/\($0.id))" }
            if !disabledSkills.isEmpty {
                await onOutput?("Project settings disable skills: \(disabledSkills.joined(separator: ", ")).")
            }
            let disabledServers = MCPStore.load().filter { overrides.mcpServers[$0.id] == false }.map(\.name)
            if !disabledServers.isEmpty {
                await onOutput?("Project settings disable MCP servers: \(disabledServers.joined(separator: ", ")).")
            }
            if let mcpOverride = overrides.mcpEnabled {
                await onOutput?("Project MCP master switch: \(mcpOverride ? "On" : "Off").")
            }
        }
        let mcpContext = await MCPContextProvider.gather(
            prompt: skillStrippedPrompt,
            requestName: appName,
            onOutput: onOutput,
            session: session,
            folder: projectFolder,
            projectOverrides: effectiveProjectOverrides
        )
        let client = AgentClient(session: session, onFallback: { line in
            Task { @MainActor in onOutput?(line) }
        })
        let referenceText = (referenceAnalysisContext ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var referenceSection = ""
        if !referenceText.isEmpty {
            if let frameworkID, FrameworkSupport.isGodot(frameworkID) {
                referenceSection = "\n\n=== REFERENCE BINARY ANALYSIS — FUNCTIONAL REFERENCE ONLY ===\nUse the analyzed reference architecture, screens, data models and API structure as a functional reference to build a clean, original Godot 4 app in godot/ (GDScript 2.0 + scenes) for your \(FrameworkCatalog.plugin(id: frameworkID)?.name ?? frameworkID) project. Do not copy protected assets, branding, credentials or literal source code from the reference; write fresh Godot scenes and GDScript that fit the requested app.\n\(referenceText)"
            } else if let frameworkID, FrameworkSupport.isWebFramework(frameworkID) {
                referenceSection = "\n\n=== REFERENCE BINARY ANALYSIS — FUNCTIONAL REFERENCE ONLY ===\nUse the analyzed reference architecture, screens, data models and API structure as a functional reference to build a clean, original web app in \(FrameworkSupport.webRoot(for: frameworkID))/ for your \(FrameworkCatalog.plugin(id: frameworkID)?.name ?? frameworkID) project. Do not copy protected assets, branding, credentials or literal source code from the reference; write fresh HTML/CSS/JS code that fits the requested app.\n\(referenceText)"
            } else {
                referenceSection = "\n\n=== REFERENCE BINARY ANALYSIS — FUNCTIONAL REFERENCE ONLY ===\nUse the analyzed reference architecture, screens, data models and API structure as a functional reference to build a clean, original iOS 18 SwiftUI app using @Observable, NavigationStack and iPhone Duo adaptive layout. Do not copy protected assets, branding, credentials or literal source code from the reference; write fresh code that fits the requested app.\n\(referenceText)"
            }
            await onOutput?("Reference app analysis: \(referenceText.count) characters included in the prompt as architectural reference context.")
        }
        var systemMessage: AgentMessage
        var userMessage: AgentMessage
        var adaptCompact = false
        var adaptDigest = ""
        var adaptSelected: [ProjectContextFile] = []
        var adaptOmitted: [String] = []
        var adaptContextFiles: [ProjectContextFile] = []
        var adaptAppName = appName
        var adaptSourceText = ""
        if let adaptContext {
            var system = adaptSystemPrompt(for: request, context: adaptContext, mcpContext: mcpContext, skills: externalAgent == nil ? [] : activeSkills, memoryNotes: memoryNotes, projectMemory: projectMemory, repair: repairContext, userPrompt: effectivePrompt, selectedPermissions: selectedPermissions, selectedCapabilities: selectedCapabilities, includeTests: includeTests)
            system += projectInstructions.promptSection()
            if !webFramework {
                system += SwiftPackageDependency.promptSection(selected: selectedPackageList)
                system += LottieAnimationUpload.promptSection(selected: lottieFiles)
            }
            if !referenceSection.isEmpty { system += referenceSection }
            systemMessage = AgentMessage(role: .system, content: system)
            adaptAppName = adaptContext.appName
            adaptContextFiles = adaptContext.files.map { ProjectContextFile(path: $0.path, contents: $0.contents) }
            let totalChars = adaptContext.files.reduce(0) { $0 + $1.contents.count }
            let isRepair = repairContext != nil
            let contextExisted = ProjectContextCache.hasContextFile(folder: adaptContext.projectFolder)
            let useCompact = !isRepair && adaptContext.projectFolder != nil && contextExisted && totalChars > ProjectContextCache.defaultFullSourceBudget
            if isRepair {
                adaptSourceText = adaptContext.existingSourcesText()
                await onOutput?("Existing sources sent to the agent: \(adaptContext.includedFilePaths.count) Swift files (\(adaptSourceText.count) characters).")
            } else if useCompact {
                adaptCompact = true
                adaptDigest = ProjectContextCache.context(folder: adaptContext.projectFolder, projectName: adaptContext.appName, bundleID: adaptContext.bundleID, files: adaptContextFiles, frameworkPluginID: frameworkID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuoEnabled)
                let selection = ProjectContextCache.selectSources(prompt: effectivePrompt, files: adaptContextFiles, recentPaths: adaptContext.recentFiles)
                adaptSelected = selection.selected
                adaptOmitted = selection.omitted
                let selectedText = ProjectContextCache.sourcesText(selection.selected)
                let omittedList = selection.omitted.joined(separator: ", ")
                adaptSourceText = "Project context digest (from \(ProjectContextCache.relativePath)):\n\(adaptDigest)\n\nFull contents of \(selection.selected.count) of \(adaptContextFiles.count) existing Swift files:\n\(selectedText)\n\nOmitted existing files (full contents not included; request with NEED_FILES if needed): \(omittedList)"
                let savedPath = adaptContext.projectFolder.map { ProjectContextCache.contextURL(folder: $0).path } ?? ProjectContextCache.relativePath
                await onOutput?("Existing sources sent to the agent: \(selection.selected.count) of \(adaptContextFiles.count) Swift files (\(adaptSourceText.count) chars vs \(totalChars) total) — compact context from \(savedPath); \(selection.omitted.count) omitted (NEED_FILES enabled).")
            } else {
                adaptSourceText = adaptContext.existingSourcesText()
                _ = ProjectContextCache.writeContext(folder: adaptContext.projectFolder, projectName: adaptContext.appName, bundleID: adaptContext.bundleID, files: adaptContextFiles, frameworkPluginID: frameworkID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuoEnabled)
                await onOutput?("Existing sources sent to the agent: \(adaptContext.includedFilePaths.count) Swift files (\(adaptSourceText.count) characters).")
                if let folder = adaptContext.projectFolder {
                    let saved = ProjectContextCache.contextURL(folder: folder).path
                    if totalChars > ProjectContextCache.defaultFullSourceBudget {
                        await onOutput?("Saved project context Markdown: \(saved) — the next run will reuse it as a compact context instead of resending all \(totalChars) characters.")
                    }
                }
            }
            if let repair = repairContext {
                if repair.errorCount > 0 {
                    userMessage = AgentMessage(role: .user, content: "Existing app source files (relative to the app source root):\n\(adaptSourceText)\n\nFix the following Swift compiler errors in the existing \(adaptContext.appName) app. Return only the corrected complete Swift files for the files that must change.\n\nCompiler errors from xcodebuild:\n\(repair.diagnostics)\n\n\(AppPermission.promptSection(for: selectedPermissionList))\(AppleCapability.promptSection(for: selectedCapabilityList, appName: appName))")
                } else {
                    userMessage = AgentMessage(role: .user, content: "Existing app source files (relative to the app source root):\n\(adaptSourceText)\n\nDiagnose and fix the xcodebuild build failure in the existing \(adaptContext.appName) app. No Swift compiler diagnostics with file and line were parsed, so use the build log excerpt below together with the sources to find the cause. Return only the corrected complete Swift files for the files that must change.\n\nBuild failure from xcodebuild:\n\(repair.diagnostics)\n\n\(AppPermission.promptSection(for: selectedPermissionList))\(AppleCapability.promptSection(for: selectedCapabilityList, appName: appName))")
                }
            } else {
                userMessage = AgentMessage(role: .user, content: "Existing app source files (relative to the app source root):\n\(adaptSourceText)\n\nChange request for the existing \(adaptContext.appName) app:\n\(effectivePromptWithPermissions)")
            }
        } else {
            var system = systemPrompt(for: request, mcpContext: mcpContext, skills: externalAgent == nil ? [] : activeSkills, memoryNotes: memoryNotes, projectMemory: projectMemory, userPrompt: effectivePrompt, selectedPermissions: selectedPermissions, selectedCapabilities: selectedCapabilities, developerIdentityName: developerIdentityName, developerIdentityHasLogo: developerIdentityHasLogo, includeTests: includeTests, frameworkPluginID: frameworkID, devicePluginIDs: devicePluginIDs, iphoneDuo: iphoneDuoEnabled)
            if !webFramework {
                system += SwiftPackageDependency.promptSection(selected: selectedPackageList)
                system += LottieAnimationUpload.promptSection(selected: lottieFiles)
            }
            if !referenceSection.isEmpty { system += referenceSection }
            systemMessage = AgentMessage(role: .system, content: system)
            userMessage = AgentMessage(role: .user, content: "App idea:\n\(effectivePromptWithPermissions)")
        }
        if let referenceImage {
            let attached = ReferenceImageAttachment.attachedMessages(
                system: systemMessage.content,
                user: userMessage.content,
                referenceImage: referenceImage,
                adapting: adaptContext != nil
            )
            systemMessage = AgentMessage(role: .system, content: attached.system)
            userMessage = AgentMessage(role: .user, content: attached.user, images: attached.images)
        }
        let lessonQuery = [effectivePrompt, appName, repairContext?.diagnostics ?? ""].joined(separator: " ")
        let recalledMemory = AgentLessonStore.recall(projectFolder: projectFolder, query: lessonQuery, filePaths: adaptContext?.includedFilePaths ?? [])
        if !recalledMemory.lessons.isEmpty {
            await onOutput?(recalledMemory.logLine)
            systemMessage = AgentMessage(role: .system, content: systemMessage.content + "\n\n" + recalledMemory.promptSection)
        }
        if webFramework, let frameworkID {
            systemMessage = AgentMessage(role: .system, content: systemMessage.content + FrameworkSupport.webSystemOverride(frameworkID: frameworkID, devicePluginIDs: devicePluginIDs, appName: appName))
        }
        await onOutput?("Using your selected provider and model: \(settings.provider.rawValue) · \(settings.trimmedModel) — no automatic routing or fallback.")
        if let referenceImage {
            let target = externalAgent.map { "\($0.trimmedName) (\($0.transport.displayName))" } ?? "\(settings.provider.rawValue) · \(settings.trimmedModel)"
            await onOutput?("Reference image attached: \(referenceImage.summary) — sent to \(target) as multimodal image input (dimensions and format only; base64 data is never logged).")
            if let externalAgent {
                await onOutput?("Note: External Agent ‘\(externalAgent.trimmedName)’ receives only the text prompt; the image binary is not forwarded. Use a vision-capable API provider/model to send the screenshot.")
            } else if settings.provider == .codex {
                await onOutput?("Note: Codex CLI (local) is text-only in this app; the reference image is not forwarded. Choose a vision-capable API model in AI Settings to analyse the screenshot.")
            } else if !ModelCatalog.supportsVision(provider: settings.provider, modelID: settings.trimmedModel) {
                await onOutput?("Warning: the selected model (\(settings.trimmedModel)) may not support image input according to its family name. If the request fails or ignores the image, switch to a vision-capable model (for example GPT-4o/4.1/5, Claude, Gemini or a vision-tagged model) in AI Settings.")
            }
        }

        var workspaceSession: AgentWorkspaceSession?
        var sharedBackupRecorder: AgentBackupRecorder?
        let workspaceEligible = externalAgent == nil
        if let root = workspaceRoot {
            if workspaceEligible, AgentWorkspaceSession.isValidWorkspace(root) {
                let recorder = AgentBackupRecorder(rootURL: root, onOutput: onOutput)
                sharedBackupRecorder = recorder
                let session = AgentWorkspaceSession(rootURL: root, approval: toolApproval, onOutput: onOutput, backupRecorder: recorder)
                workspaceSession = session
                await onOutput?("Workspace tools enabled for \(session.rootURL.path) — list/read/search files and create/write/move/delete with approval; changes are backed up.")
            } else if workspaceEligible {
                await onOutput?("Workspace tools skipped: the workspace folder does not exist (\(root.path)).")
            } else {
                await onOutput?("Workspace tools skipped: external agents use their own tools.")
            }
        }
        var mcpAgentSession: MCPAgentToolSession?
        if externalAgent == nil, !MCPAgentToolSession.eligibleServers(projectFolder: projectFolder, overrides: effectiveProjectOverrides).isEmpty {
            let mcpFolder = projectFolder
            let session = MCPAgentToolSession(projectFolder: mcpFolder, approval: toolApproval, onOutput: onOutput, overrides: effectiveProjectOverrides)
            _ = await session.prepare()
            if session.hasTools {
                mcpAgentSession = session
            } else {
                session.close()
            }
        }
        var terminalSession: AgentTerminalSession?
        if externalAgent == nil, AgentTerminalSettings.isEnabled {
            // The Agent Terminal always runs in the folder of the project
            // being worked on. A new project passes its target folder
            // explicitly; Edit/Fix pass the existing project. Only a run with
            // no project context at all may fall back to the first trusted
            // folder — never an unrelated project.
            var terminalFolderCandidate: URL?
            if let requested = terminalFolder {
                terminalFolderCandidate = requested
            } else if let root = workspaceRoot {
                terminalFolderCandidate = root
            } else if let folder = adaptContext?.projectFolder {
                terminalFolderCandidate = folder
            } else if let trusted = AgentTerminalSettings.firstTrustedFolder() {
                terminalFolderCandidate = trusted
            }
            // A transcript that is bound to another folder would show the
            // wrong project — bind it to the intended folder right away.
            if let candidate = terminalFolderCandidate, let transcript = terminalTranscript {
                await transcript.bind(to: candidate)
            }
            var folder: URL?
            if let candidate = terminalFolderCandidate {
                if AgentWorkspaceSession.isValidWorkspace(candidate) {
                    folder = candidate
                } else {
                    let isNewProject = workspaceRoot == nil && adaptContext == nil && terminalFolder != nil
                    await onOutput?(isNewProject
                        ? "Agent terminal skipped: the project folder \(candidate.path) does not exist yet, so the terminal starts on the first Edit with AI after the project is created."
                        : "Agent terminal skipped: the project folder does not exist (\(candidate.path)).")
                }
            }
            if let folder {
                let canonicalFolder = AgentTerminalSettings.canonicalFolder(folder)
                let recorder: AgentBackupRecorder
                if let existing = sharedBackupRecorder, existing.rootURL.path == canonicalFolder.path {
                    recorder = existing
                } else {
                    let created = AgentBackupRecorder(rootURL: canonicalFolder, onOutput: onOutput)
                    sharedBackupRecorder = created
                    recorder = created
                }
                let transcript = terminalTranscript
                let session = AgentTerminalSession(
                    rootURL: folder,
                    approval: toolApproval,
                    onOutput: onOutput,
                    backupRecorder: recorder,
                    onEvent: { event in transcript?.append(event) }
                )
                terminalSession = session
                if let transcript {
                    await transcript.bind(to: folder)
                    await transcript.setStopHandler { [weak session] id in session?.stopBackground(id: id) }
                    await transcript.setBackgroundStatusHandler { [weak session] id in session?.backgroundStatus(id: id) }
                }
                await session.emitSessionStarted()
                let trusted = AgentTerminalSettings.isTrusted(folder: folder)
                await onOutput?("Agent terminal enabled for \(folder.path) — \(trusted ? "folder trusted" : "folder is not trusted yet; first command asks to trust this folder"); safe read-only commands run automatically, everything else asks first.")
            } else if terminalFolderCandidate == nil {
                await onOutput?("Agent terminal skipped: enable it and trust a folder in Settings → Terminal (or use Edit/Fix on an existing project folder).")
            }
        }
        var toolRuntime: AgentToolRuntime?
        if externalAgent == nil {
            let subagentRunner = AgentSubagentTool.makeRunner(projectName: request.name, adaptContext: adaptContext, workspaceRoot: workspaceSession?.rootURL ?? adaptContext?.projectFolder, settings: settings, token: token, session: session, onOutput: onOutput)
            let runtime = AgentToolRuntime(workspace: workspaceSession, mcp: mcpAgentSession, terminal: terminalSession, subagentRunner: subagentRunner, hookProjectFolder: projectFolder, hookProjectName: request.name, hooks: AgentHooksStore.load(), skills: activeSkills, allowsQuestions: allowsQuestions, onOutput: onOutput)
            if runtime.hasTools {
                toolRuntime = runtime
                systemMessage = AgentMessage(role: .system, content: systemMessage.content + runtime.promptSection())
                if !AgentSkillTool.availableSkills(activeSkills).isEmpty {
                    await onOutput?("Agent Skills on demand: \(AgentSkillTool.availableSkills(activeSkills).count) skill\(AgentSkillTool.availableSkills(activeSkills).count == 1 ? "" : "s") available — the model loads one with the skill tool when it applies.")
                }
            } else {
                runtime.close()
            }
        }
        defer {
            toolRuntime?.close()
            if let transcript = terminalTranscript {
                Task { @MainActor in
                    transcript.clearStopHandler()
                    transcript.clearBackgroundStatusHandler()
                }
            }
        }
        var messages = [systemMessage, userMessage]
        var lastFailure = ""
        var activeSettings = settings
        var activeToken = token
        var attemptedTiers: Set<String> = [TierSwitchPolicy.profile(for: settings).key]
        var needFileRounds = 0
        var slowFreeTierPrompted = false
        let maxAttempts = 3
        for turn in 0..<maxAttempts {
            try Task.checkCancellation()
            // Pause/model-switch checkpoint between whole attempts.
            try await applyModelSwitch(modelSwitch, settings: &activeSettings, token: &activeToken, onOutput: onOutput)
            if turn > 0 {
                let retryLabel = externalAgent.map { "\($0.trimmedName) (\($0.transport.displayName))" } ?? "\(activeSettings.provider.rawValue) · \(activeSettings.trimmedModel)"
                await onOutput?("Retrying with a correction prompt (attempt \(turn + 1) of \(maxAttempts)) using \(retryLabel)…")
            }
            let started = Date()
            var rawResult: String?
            while rawResult == nil {
                try Task.checkCancellation()
                // Pause/model-switch checkpoint before every (re)request,
                // including retries after failures and tier switches.
                try await applyModelSwitch(modelSwitch, settings: &activeSettings, token: &activeToken, onOutput: onOutput)
                do {
                    let activeBefore = TierSwitchPolicy.profile(for: activeSettings)
                    let slowEligible = externalAgent == nil && adaptContext != nil && activeBefore.isFreeTierModel && !slowFreeTierPrompted
                    if let externalAgent {
                        rawResult = try await ExternalAgentRunner.complete(
                            agent: externalAgent,
                            prompt: userMessage.content,
                            systemPrompt: systemMessage.content,
                            workingDirectory: adaptContext?.projectFolder,
                            onOutput: onOutput
                        )
                    } else if let toolRuntime {
                        if activeSettings.provider == .codex {
                            rawResult = try await runCodexWorkspaceToolLoop(
                                messages: messages,
                                settings: activeSettings,
                                token: activeToken,
                                runtime: toolRuntime,
                                steering: steering,
                                modelSwitch: modelSwitch,
                                onOutput: onOutput
                            )
                        } else if slowEligible {
                            let delay = TierSwitchPolicy.slowFreeTierDelay
                            let startedRequest = await startWorkspaceRequest(
                                client: client,
                                messages: messages,
                                settings: activeSettings,
                                token: activeToken,
                                runtime: toolRuntime,
                                timeout: delay,
                                steering: steering,
                                modelSwitch: modelSwitch,
                                onOutput: onOutput
                            )
                            if startedRequest.timedOut {
                                slowFreeTierPrompted = true
                                let delayLabel = TierSwitchPolicy.slowFreeTierDelayLabel(delay)
                                let paidOptions = TierSwitchPolicy.paidSwitchOptions(current: activeSettings, attempted: attemptedTiers)
                                if let tierSwitchPrompt, !paidOptions.isEmpty {
                                    await onOutput?("Free tier \(activeBefore.displayName) is still working after \(delayLabel) — asking whether to switch to a paid tier to go faster…")
                                    let prompt = TierSwitchPrompt(
                                        failedLabel: activeBefore.displayName,
                                        reason: "The free-tier request has been running for \(delayLabel) without finishing. A paid tier is usually much faster.",
                                        options: paidOptions,
                                        kind: .slowFreeTier
                                    )
                                    if let chosen = await tierSwitchPrompt(prompt) {
                                        startedRequest.task.cancel()
                                        attemptedTiers.insert(activeBefore.key)
                                        activeSettings = chosen.settings
                                        activeToken = chosen.token
                                        attemptedTiers.insert(chosen.key)
                                        await onOutput?("Switching from \(activeBefore.displayName) to \(TierSwitchPolicy.tierLabel(for: chosen)) to go faster…")
                                        continue
                                    } else {
                                        await onOutput?("Keeping the free-tier request running — continuing to wait.")
                                    }
                                } else if paidOptions.isEmpty {
                                    await onOutput?("Free tier \(activeBefore.displayName) has been running for \(delayLabel), but no valid paid tier with a saved API token is set up to switch to.")
                                }
                            }
                            if Task.isCancelled {
                                startedRequest.task.cancel()
                                throw CancellationError()
                            }
                            rawResult = try await awaitRequest(startedRequest.task)
                        } else {
                            rawResult = try await runWorkspaceToolLoop(
                                client: client,
                                messages: messages,
                                settings: activeSettings,
                                token: activeToken,
                                runtime: toolRuntime,
                                steering: steering,
                                modelSwitch: modelSwitch,
                                onOutput: onOutput
                            )
                        }
                    } else if activeSettings.provider == .codex {
                        let transcript = messages.map { message in
                            "[\(message.role.rawValue.uppercased())]\n\(message.content)"
                        }.joined(separator: "\n\n")
                        if CodexOAuth.isConnected() {
                            rawResult = try await CodexOAuth.complete(messages: messages, model: activeSettings.trimmedModel, onOutput: onOutput)
                        } else {
                            let normalizedCodexModel = CodexOAuth.generationModelID(activeSettings.trimmedModel)
                            await onOutput?("Using Codex CLI (local) — codex exec --sandbox read-only in a temporary folder; model: \(normalizedCodexModel.isEmpty ? "Codex default" : normalizedCodexModel)…")
                            rawResult = try await CodexCLI.complete(
                                prompt: transcript,
                                model: activeSettings.trimmedModel,
                                apiKey: activeToken,
                                onLine: { line in
                                    guard let onOutput else { return }
                                    Task { @MainActor in onOutput("codex: \(line)") }
                                }
                            )
                        }
                    } else if slowEligible {
                        let delay = TierSwitchPolicy.slowFreeTierDelay
                        let startedRequest = await startRequest(client, messages: messages, settings: activeSettings, token: activeToken, timeout: delay)
                        if startedRequest.timedOut {
                            slowFreeTierPrompted = true
                            let delayLabel = TierSwitchPolicy.slowFreeTierDelayLabel(delay)
                            let paidOptions = TierSwitchPolicy.paidSwitchOptions(current: activeSettings, attempted: attemptedTiers)
                            if let tierSwitchPrompt, !paidOptions.isEmpty {
                                await onOutput?("Free tier \(activeBefore.displayName) is still working after \(delayLabel) — asking whether to switch to a paid tier to go faster…")
                                let prompt = TierSwitchPrompt(
                                    failedLabel: activeBefore.displayName,
                                    reason: "The free-tier request has been running for \(delayLabel) without finishing. A paid tier is usually much faster.",
                                    options: paidOptions,
                                    kind: .slowFreeTier
                                )
                                if let chosen = await tierSwitchPrompt(prompt) {
                                    startedRequest.task.cancel()
                                    attemptedTiers.insert(activeBefore.key)
                                    activeSettings = chosen.settings
                                    activeToken = chosen.token
                                    attemptedTiers.insert(chosen.key)
                                    await onOutput?("Switching from \(activeBefore.displayName) to \(TierSwitchPolicy.tierLabel(for: chosen)) to go faster…")
                                    continue
                                } else {
                                    await onOutput?("Keeping the free-tier request running — continuing to wait.")
                                }
                            } else if paidOptions.isEmpty {
                                await onOutput?("Free tier \(activeBefore.displayName) has been running for \(delayLabel), but no valid paid tier with a saved API token is set up to switch to.")
                            }
                        }
                        if Task.isCancelled {
                            startedRequest.task.cancel()
                            throw CancellationError()
                        }
                        rawResult = try await awaitRequest(startedRequest.task)
                    } else {
                        rawResult = try await client.complete(messages: messages, settings: activeSettings, token: activeToken)
                    }
                } catch {
                    if isCancellation(error) {
                        await onOutput?("Stopped by user — cancelling the in-flight request.")
                        throw CancellationError()
                    }
                    let activeProfile = TierSwitchPolicy.profile(for: activeSettings)
                    if externalAgent == nil, activeProfile.isFreeTierModel, TierSwitchPolicy.isTokenExhaustion(error) {
                        let options = TierSwitchPolicy.switchOptions(current: activeSettings, attempted: attemptedTiers)
                        if let tierSwitchPrompt, !options.isEmpty {
                            await onOutput?("Free tier \(activeProfile.displayName) ran out of tokens — asking which tier to switch to…")
                            let prompt = TierSwitchPrompt(failedLabel: activeProfile.displayName, reason: error.localizedDescription, options: options)
                            if let chosen = await tierSwitchPrompt(prompt) {
                                attemptedTiers.insert(activeProfile.key)
                                activeSettings = chosen.settings
                                activeToken = chosen.token
                                attemptedTiers.insert(chosen.key)
                                await onOutput?("Switching from \(activeProfile.displayName) to \(TierSwitchPolicy.tierLabel(for: chosen))…")
                                continue
                            } else {
                                await onOutput?("Tier switch cancelled — stopping without using another tier.")
                            }
                        } else if options.isEmpty {
                            await onOutput?("Free tier \(activeProfile.displayName) ran out of tokens and no other valid tier with a saved token is available.")
                        }
                    }
                    lastFailure = error.localizedDescription
                    await onOutput?("Request failed: \(lastFailure)")
                    throw error
                }
            }
            guard let raw = rawResult else { throw AgentError.invalidResponse(lastFailure.isEmpty ? "The model returned no response." : lastFailure) }
            if adaptCompact, let requested = ProjectContextCache.requestedPaths(from: raw) {
                let matched = requested.compactMap { req -> ProjectContextFile? in
                    adaptContextFiles.first(where: { $0.path.caseInsensitiveCompare(req) == .orderedSame || $0.path.lowercased().hasSuffix("/" + req.lowercased()) })
                }.filter { adaptOmitted.contains($0.path) }
                let uniqueMatched = matched.reduce(into: [ProjectContextFile]()) { acc, file in
                    if !acc.contains(where: { $0.path == file.path }) { acc.append(file) }
                }
                if !uniqueMatched.isEmpty, needFileRounds < 3 {
                    needFileRounds += 1
                    adaptSelected.append(contentsOf: uniqueMatched)
                    let addedPaths = Set(uniqueMatched.map(\.path))
                    adaptOmitted.removeAll { addedPaths.contains($0) }
                    let selectedText = ProjectContextCache.sourcesText(adaptSelected)
                    let omittedList = adaptOmitted.joined(separator: ", ")
                    adaptSourceText = "Project context digest (from \(ProjectContextCache.relativePath)):\n\(adaptDigest)\n\nFull contents of \(adaptSelected.count) of \(adaptContextFiles.count) existing Swift files:\n\(selectedText)\n\nOmitted existing files (full contents not included; request with NEED_FILES if needed): \(omittedList)"
                    let rebuiltUserContent = "Existing app source files (relative to the app source root):\n\(adaptSourceText)\n\nChange request for the existing \(adaptAppName) app:\n\(effectivePromptWithPermissions)"
                    if let referenceImage {
                        userMessage = AgentMessage(
                            role: .user,
                            content: rebuiltUserContent + ReferenceImageAttachment.adaptUserPromptNote,
                            images: [ReferenceImageAttachment.agentImage(from: referenceImage)]
                        )
                    } else {
                        userMessage = AgentMessage(role: .user, content: rebuiltUserContent)
                    }
                    messages = [systemMessage, userMessage]
                    await onOutput?("Agent requested \(uniqueMatched.count) additional Swift file\(uniqueMatched.count == 1 ? "" : "s"): \(uniqueMatched.map(\.path).joined(separator: ", ")) — including them and retrying.")
                    rawResult = nil
                    continue
                }
            }
            try Task.checkCancellation()
            let elapsed = Date().timeIntervalSince(started)
            let sizeKB = Double(raw.utf8.count) / 1024.0
            await onOutput?(String(format: "Model responded — %.1f KB in %.1fs. Parsing and validating files…", sizeKB, elapsed))
            if let plan = extractPlan(from: raw) {
                await onOutput?("Agent plan:")
                for item in plan.prefix(10) {
                    await onOutput?("  • \(item)")
                }
            } else {
                await onOutput?("Agent plan: no <plan> block returned — using the generated files directly.")
            }
            do {
                var files: [AgentFile]
                if adaptContext != nil {
                    files = try parseAdaptFiles(raw, appName: appName, frameworkPluginID: frameworkID)
                } else {
                    files = try parseFiles(raw, appName: appName, frameworkPluginID: frameworkID)
                }
                let autoRepair = autoRepairSwiftFiles(files)
                files = autoRepair.files
                if !autoRepair.repairs.isEmpty {
                    await onOutput?("Developer auto-fix: repaired Swift syntax formatting before parsing — " + autoRepair.repairs.joined(separator: "; ") + ".")
                }
                if FrameworkSupport.isGodot(frameworkID) {
                    if let godotIssue = await Task.detached(priority: .utility, operation: {
                        GodotToolchain.syntaxIssue(projectFolder: projectFolder, appName: appName, files: files)
                    }).value {
                        await onOutput?("Godot syntax check failed: \(godotIssue)")
                        throw AgentError.invalidResponse("Godot syntax check failed: \(godotIssue)")
                    }
                    await onOutput?("Validation passed for \(files.count) Godot 4 files (GDScript 2.0, scenes, resources).\(GodotToolchain.binaryPath() == nil ? " Godot binary not found — headless syntax check skipped." : " Headless Godot check passed.")")
                } else if let syntaxIssue = await swiftSyntaxIssue(for: files) {
                    await onOutput?("Swift syntax check failed: \(syntaxIssue)")
                    throw AgentError.invalidResponse("Swift syntax check failed: \(syntaxIssue)")
                }
                let swiftFileCount = files.filter { $0.path.lowercased().hasSuffix(".swift") }.count
                if FrameworkSupport.isGodot(frameworkID) {
                    // logged above
                } else if FrameworkSupport.isWebFramework(frameworkID) {
                    await onOutput?("Validation passed for \(files.count) framework files (\(swiftFileCount) Swift bridge file\(swiftFileCount == 1 ? "" : "s"), \(files.count - swiftFileCount) web file\(files.count - swiftFileCount == 1 ? "" : "s")).")
                } else {
                    await onOutput?("Swift syntax check passed for \(files.count) files.")
                }
                await onOutput?(adaptContext == nil ? (FrameworkSupport.isFrameworkProject(frameworkID) ? "Validated \(files.count) framework files:" : "Validated \(files.count) Swift files using the scaffold folders:") : "Validated \(files.count) file change\(files.count == 1 ? "" : "s"):")
                for file in files {
                    let lines = file.contents.split(separator: "\n", omittingEmptySubsequences: false).count
                    await onOutput?("  • \(file.path) — \(lines) lines")
                }
                let packageDeclarations = SwiftPackageDependency.parseDeclarations(in: raw)
                for invalid in packageDeclarations.invalid {
                    await onOutput?("SPM package declaration ignored: \(invalid)")
                }
                let packages = SwiftPackageDependency.merged(packageDeclarations.packages)
                if !packages.isEmpty {
                    await onOutput?("SPM dependencies requested by the AI: \(packages.map(\.packageLabel).joined(separator: "; "))")
                }
                let stopResults = await AgentHookRunner.runHooks(event: .stop, projectFolder: projectFolder, projectName: request.name, hooks: AgentHooksStore.load())
                for hookResult in stopResults {
                    if hookResult.timedOut {
                        await onOutput?("Stop hook “\(hookResult.hookName)” timed out after \(Int(hookResult.durationSeconds))s.")
                    } else if hookResult.exitCode == 2 {
                        await onOutput?("Stop hook “\(hookResult.hookName)” flagged an issue: \(hookResult.message)")
                    } else if hookResult.exitCode != 0 {
                        await onOutput?("Stop hook “\(hookResult.hookName)” warning (exit \(hookResult.exitCode)): \(hookResult.message)")
                    } else if !hookResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        await onOutput?("Stop hook “\(hookResult.hookName)”: \(hookResult.message)")
                    }
                }
                return AgentGenerationResult(files: files, packages: packages, plan: extractPlan(from: raw))
            } catch {
                lastFailure = error.localizedDescription
                await onOutput?("Response rejected: \(lastFailure)")
                await onOutput?("Response preview: \(responsePreview(raw))")
                if turn < maxAttempts - 1 {
                    let failedFiles = (try? (adaptContext != nil ? parseAdaptFiles(raw, appName: appName, frameworkPluginID: frameworkID) : parseFiles(raw, appName: appName, frameworkPluginID: frameworkID))) ?? []
                    await onOutput?("Acting as developer: sending the diagnostic and affected source context back to the agent for repair (repair round \(turn + 1) of \(maxAttempts - 1)).")
                    messages.append(AgentMessage(role: .assistant, content: String(raw.prefix(60_000))))
                    messages.append(AgentMessage(role: .user, content: correctionPrompt(failure: lastFailure, appName: appName, adapting: adaptContext != nil, failedFiles: failedFiles, frameworkPluginID: frameworkID, devicePluginIDs: devicePluginIDs)))
                    continue
                }
                throw error
            }
        }
        throw AgentError.invalidResponse(lastFailure.isEmpty ? "The model returned no usable files." : lastFailure)
    }
    /// Dedicated "Fix with AI" repair turn: sends the exact compiler
    /// diagnostics (file, line, message) and the project's Swift sources to the
    /// selected provider/model. Returns only corrected complete Swift files.
    /// Optional "Verify UI in Simulator" step: evaluates a compact numbered
    /// text snapshot (local Vision OCR of the Simulator screen plus recent
    /// crash-log detection — the screenshot itself is never uploaded) against
    /// the project's stored `<plan>` checklist and returns a small report.
    static func verifySimulatorUI(
        appName: String,
        projectFolder: URL,
        snapshot: SimulatorUISnapshot,
        settings: AISettings,
        token: String,
        skills: [AgentSkill]? = nil,
        memoryNotes: String = "",
        projectMemory: [AgentMemoryEntry] = [],
        externalAgent: ExternalAgent? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> SimulatorUIVerificationReport {
        try Task.checkCancellation()
        let plan = AgentPlanStore.load(folder: projectFolder)
        let planText: String
        if plan.isEmpty {
            planText = "(No stored <plan> was found for this project. Verify that the visible screen shows real app UI for \(appName), not an empty/loading/error/placeholder state.)"
        } else {
            planText = plan.map { "- \($0)" }.joined(separator: "\n")
        }
        let system = """
        You are a meticulous iOS UI QA verifier. You receive a compact numbered snapshot of visible text/controls recognized on a running iOS Simulator screen, plus any detected crash report. The screenshot is not attached: judge only what is evidenced by the snapshot and crash report. Do not invent issues that are not supported by the snapshot.
        """
        let user = """
        App: \(appName)
        Bundle identifier: \(snapshot.bundleID)

        Expected core screens/features from the last AI plan (<plan>):
        \(planText)

        \(snapshot.text)

        Verification rules:
        - FAIL if a crash report is present, the snapshot is effectively blank or only shows a loading/error/placeholder state, placeholder/debug text is visible, or a core screen/control clearly required by the plan is missing.
        - PASS only when the visible screen looks like a real, coherent app screen consistent with the plan and no crash/error/empty-state problem is evident.
        - Do not request code changes or extra screenshots; report concise, actionable findings only.

        Reply in exactly this format:
        VERDICT: PASS or FAIL
        SUMMARY: one concise sentence
        ISSUES:
        - concrete issue (or "none" when PASS)
        """
        let raw: String
        if let externalAgent {
            raw = try await ExternalAgentRunner.complete(
                agent: externalAgent,
                prompt: user,
                systemPrompt: system,
                workingDirectory: projectFolder,
                onOutput: onOutput
            )
        } else {
            let client = AgentClient(onFallback: { line in
                Task { @MainActor in onOutput?(line) }
            })
            let messages = [
                AgentMessage(role: .system, content: system),
                AgentMessage(role: .user, content: user)
            ]
            raw = try await client.complete(messages: messages, settings: settings, token: token, maxOutputTokens: 700)
        }
        try Task.checkCancellation()
        await onOutput?("UI verification model responded — \(raw.count) characters. Building the report…")
        return SimulatorUIVerification.parseReport(raw, snapshotText: snapshot.text, screenshotURL: snapshot.screenshotURL)
    }

    static func repairBuildErrors(
        request: NewProjectRequest,
        adaptContext: ProjectAdaptContext,
        errors: [BuildCompilerError],
        buildFailureExcerpt: String = "",
        settings: AISettings,
        token: String,
        skills: [AgentSkill]? = nil,
        session: URLSession? = nil,
        referenceAnalysisContext: String? = nil,
        memoryNotes: String = "",
        projectMemory: [AgentMemoryEntry] = [],
        tierSwitchPrompt: (@MainActor (TierSwitchPrompt) async -> AIProfile?)? = nil,
        externalAgent: ExternalAgent? = nil,
        workspaceRoot: URL? = nil,
        toolApproval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        terminalTranscript: AgentTerminalTranscript? = nil,
        steering: AgentSteeringQueue? = nil,
        modelSwitch: AgentModelSwitchGate? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> [AgentFile] {
        AgentUsageStore.beginBudgetWindow()
        let excerpt = buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !errors.isEmpty || !excerpt.isEmpty else {
            throw AgentError.invalidPrompt("There are no Swift compiler errors or build failure log to repair.")
        }
        let sourcePaths = adaptContext.includedFilePaths
        func sourcePath(for relative: String) -> String {
            if sourcePaths.contains(relative) { return relative }
            for candidate in sourcePaths where relative.hasSuffix("/" + candidate) { return candidate }
            return relative
        }
        let isCompilerFailure = !errors.isEmpty
        let diagnostics: String
        if isCompilerFailure {
            let lines = errors.map { error in
                let path = sourcePath(for: error.relativePath)
                return "- \(path):\(error.line)\(error.column.map { ":\($0)" } ?? ""): error: \(error.message)"
            }.joined(separator: "\n")
            diagnostics = lines
        } else {
            let clipped = excerpt.count > 5000 ? String(excerpt.suffix(5000)) : excerpt
            diagnostics = "No Swift compiler diagnostics were parsed. Build log excerpt from xcodebuild:\n\(clipped)"
        }
        let uniqueReferenced = Set(errors.map { sourcePath(for: $0.relativePath) })
        let repair = ProjectRepairContext(diagnostics: diagnostics, errorCount: errors.count, referencedFileCount: max(1, uniqueReferenced.count))
        let instruction = isCompilerFailure
            ? "Fix the \(errors.count) Swift compiler error\(errors.count == 1 ? "" : "s") reported by xcodebuild and return only the corrected complete Swift files."
            : "Diagnose the xcodebuild build failure from the build log excerpt and the project's Swift sources, then return only the corrected complete Swift files that must change."
        let result = try await generate(
            request: request,
            prompt: instruction,
            settings: settings,
            token: token,
            skills: skills,
            session: session,
            referenceAnalysisContext: referenceAnalysisContext,
            memoryNotes: memoryNotes,
            projectMemory: projectMemory,
            adaptContext: adaptContext,
            repairContext: repair,
            tierSwitchPrompt: tierSwitchPrompt,
            externalAgent: externalAgent,
            workspaceRoot: workspaceRoot,
            toolApproval: toolApproval,
            terminalTranscript: terminalTranscript,
            steering: steering,
            modelSwitch: modelSwitch,
            onOutput: onOutput
        )
        return result.files
    }

    /// Phase 5: correction turn after "Verify with Terminal" reports syntax
    /// errors. Sends the parse diagnostics and existing sources to the same
    /// provider/model so the agent can repair only the files that need to
    /// change, without the user starting a new prompt. Returns corrected files
    /// for ProjectAdapter.apply; the caller re-runs verification afterwards.
    static func repairVerificationErrors(
        request: NewProjectRequest,
        adaptContext: ProjectAdaptContext,
        verificationOutput: String,
        settings: AISettings,
        token: String,
        skills: [AgentSkill]? = nil,
        session: URLSession? = nil,
        memoryNotes: String = "",
        projectMemory: [AgentMemoryEntry] = [],
        tierSwitchPrompt: (@MainActor (TierSwitchPrompt) async -> AIProfile?)? = nil,
        externalAgent: ExternalAgent? = nil,
        workspaceRoot: URL? = nil,
        toolApproval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
        terminalTranscript: AgentTerminalTranscript? = nil,
        onOutput: (@MainActor (String) -> Void)? = nil
    ) async throws -> [AgentFile] {
        let trimmed = verificationOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgentError.invalidPrompt("Verification did not produce diagnostics to repair.")
        }
        let clipped = trimmed.count > 6_000 ? String(trimmed.suffix(6_000)) : trimmed
        let prompt = """
        The read-only terminal verification command `swiftc -parse` reported Swift syntax errors in the existing \(adaptContext.appName) app. Fix every reported error with the smallest coherent change and return only the complete corrected Swift files that must change. Preserve all existing features and UI; do not change the app's architecture, bundle ID or @main entry point.

        Verification command and output from the terminal:
        \(clipped)

        After applying your correction the app will rerun `swiftc -parse` on the changed files.
        """
        let result = try await generate(
            request: request,
            prompt: prompt,
            settings: settings,
            token: token,
            skills: skills,
            session: session,
            memoryNotes: memoryNotes,
            projectMemory: projectMemory,
            adaptContext: adaptContext,
            tierSwitchPrompt: tierSwitchPrompt,
            externalAgent: externalAgent,
            workspaceRoot: workspaceRoot,
            toolApproval: toolApproval,
            terminalTranscript: terminalTranscript,
            onOutput: onOutput
        )
        return result.files
    }

}
