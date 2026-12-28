import Foundation

/// Result of one Kanban card run (AI edit + apply + optional verification).
struct KanbanRunOutcome: Equatable {
    var backupTimestamp: String?
    var changedFiles: [String]
    var summary: String

    init(backupTimestamp: String? = nil, changedFiles: [String] = [], summary: String = "Applied") {
        self.backupTimestamp = backupTimestamp
        self.changedFiles = changedFiles
        self.summary = summary
    }
}

/// Errors surfaced by the queue runner. `failedAfterChanges` carries the
/// ProjectBackupStore snapshot of the applied edit so the card keeps its
/// Revert button even though the verification build failed.
enum KanbanRunError: LocalizedError, Equatable {
    case cancelled
    case failed(String)
    case failedAfterChanges(String, backupTimestamp: String?)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Stopped by the user."
        case .failed(let message):
            return message
        case .failedAfterChanges(let message, _):
            return message
        }
    }

    var backupTimestamp: String? {
        if case .failedAfterChanges(_, let timestamp) = self { return timestamp }
        return nil
    }

    var isCancellation: Bool {
        if case .cancelled = self { return true }
        return false
    }
}

/// Resolved provider/model/token for a queue run: the project's remembered
/// provider & model (ProjectPromptModelStore → saved AIProfile or External
/// Agent) with the global AI Settings as fallback. Never routes or falls back
/// to a different model silently.
struct KanbanAgentResolution {
    let settings: AISettings
    let token: String
    let externalAgent: ExternalAgent?
    let profileName: String
    let providerLabel: String
    let modelLabel: String

    var validationError: String? {
        if let externalAgent { return externalAgent.validationError }
        return settings.validationError(token: token)
    }
}

/// Autonomous sequential queue runner for the per-project Kanban board
/// (Advanced mode only). Processes the `Ready for AI` cards one by one:
/// AI edit → ProjectAdapter apply (backed up by ProjectBackupStore) → optional
/// Simulator Debug verification build. Any failure halts the queue and moves
/// the active card back to `Ready for AI` with the error attached. Stop Queue
/// cancels the active AI request and terminates xcodebuild, returning the
/// active card to `Ready for AI` unchanged.
@MainActor final class KanbanQueueRunner: ObservableObject {
    static let verifyBuildKey = "kanban.verifyBuildAfterEachTask.v1"

    let store: KanbanStore
    let projectFolder: URL

    @Published private(set) var isRunningQueue = false
    @Published private(set) var currentTaskId: String?
    @Published private(set) var currentTaskTitle: String?
    @Published private(set) var completedCount = 0
    @Published private(set) var totalQueueCount = 0
    @Published private(set) var logLines: [String] = []
    @Published var isLogExpanded = false
    @Published private(set) var lastQueueMessage: String?
    @Published private(set) var activePhase: String?
    @Published private(set) var verifyBuildAfterEachTask: Bool

    /// Test seam: replaces the real AI/apply/build pipeline. Production code
    /// leaves this nil and runs `executeWithAI`.
    var executor: ((KanbanTask, @escaping @MainActor (String) -> Void) async throws -> KanbanRunOutcome)?

    private var queueTask: Task<Void, Never>?
    private var buildCancellation: BuildCancellation?
    private var stopRequested = false
    private var holdsScreenAwake: Bool
    private var screenAwakeHeld = false

    init(store: KanbanStore, projectFolder: URL, holdScreenAwake: Bool = true) {
        self.store = store
        self.projectFolder = projectFolder
        self.holdsScreenAwake = holdScreenAwake
        let stored = SettingsDatabase.string(forKey: Self.verifyBuildKey)
        if stored == "0" {
            verifyBuildAfterEachTask = false
        } else if stored == "1" {
            verifyBuildAfterEachTask = true
        } else {
            verifyBuildAfterEachTask = SettingsDatabase.bool(forKey: Self.verifyBuildKey, default: true)
        }
    }

    func setVerifyBuildAfterEachTask(_ enabled: Bool) {
        verifyBuildAfterEachTask = enabled
        SettingsDatabase.set(enabled ? "1" : "0", forKey: Self.verifyBuildKey)
    }

    // MARK: - Public control

    /// Runs every `Ready for AI` card in board order (sortOrder, then creation).
    func runQueue() {
        guard !isRunningQueue else { return }
        let ready = store.readyTasksInOrder
        guard !ready.isEmpty else {
            lastQueueMessage = "No cards are Ready for AI — move cards there first."
            return
        }
        totalQueueCount = ready.count
        completedCount = 0
        lastQueueMessage = nil
        launch(tasks: ready, isQueue: true)
    }

    /// Runs a single card immediately (Run Now on a Backlog / Ready for AI card).
    func runSingle(taskID: String) {
        guard !isRunningQueue, let task = store.task(id: taskID) else { return }
        totalQueueCount = 1
        completedCount = 0
        lastQueueMessage = nil
        launch(tasks: [task], isQueue: false)
    }

    /// Stops the queue: cancels the active AI request and terminates xcodebuild
    /// (SIGTERM, then SIGKILL after one second). The active card returns to
    /// `Ready for AI` without a partial write and the queue halts.
    func stopQueue() {
        guard isRunningQueue else { return }
        stopRequested = true
        append("Stop requested — cancelling the active AI request / build…")
        activePhase = "Stopping…"
        buildCancellation?.cancel()
        queueTask?.cancel()
    }

    // MARK: - Queue loop

    private func launch(tasks: [KanbanTask], isQueue: Bool) {
        stopRequested = false
        isRunningQueue = true
        logLines = []
        activePhase = nil
        if holdsScreenAwake {
            ScreenAwake.begin(reason: "iOS Build Assistant is running the Kanban AI queue")
            screenAwakeHeld = true
        }
        queueTask = Task { [weak self] in
            await self?.runLoop(tasks: tasks, isQueue: isQueue)
        }
    }

    private func runLoop(tasks: [KanbanTask], isQueue: Bool) async {
        var completed = 0
        var halted = false
        var message: String?
        for (index, snapshot) in tasks.enumerated() {
            if Task.isCancelled || stopRequested {
                halted = true
                message = "Queue stopped by the user."
                break
            }
            guard let fresh = store.task(id: snapshot.id) else { continue }
            currentTaskId = fresh.id
            currentTaskTitle = fresh.title
            var running = fresh
            running.column = .inProgress
            running.lastError = nil
            running.sortOrder = (store.tasks(in: .inProgress).map(\.sortOrder).max() ?? -1) + 1
            running.updatedAt = Date()
            _ = SettingsDatabase.kanbanUpsertTask(running)
            store.reload()
            append(isQueue ? "Task \(index + 1) of \(tasks.count): \(fresh.title)" : "Running: \(fresh.title)")
            do {
                let outcome = try await perform(fresh)
                if Task.isCancelled || stopRequested || buildCancellation?.isCancelled == true {
                    throw KanbanRunError.cancelled
                }
                var done = fresh
                done.column = .done
                done.backupTimestamp = outcome.backupTimestamp ?? fresh.backupTimestamp
                done.lastError = nil
                done.sortOrder = (store.tasks(in: .done).map(\.sortOrder).max() ?? -1) + 1
                done.updatedAt = Date()
                _ = SettingsDatabase.kanbanUpsertTask(done)
                store.reload()
                completed += 1
                completedCount = completed
                append("Done: \(fresh.title) — \(outcome.summary)")
                NotificationCenter.default.post(name: .aiEditApplied, object: nil)
            } catch {
                let cancelled = Self.isCancellation(error) || Task.isCancelled || stopRequested
                var returned = fresh
                returned.column = .readyForAI
                returned.sortOrder = (store.tasks(in: .readyForAI).map(\.sortOrder).max() ?? -1) + 1
                returned.updatedAt = Date()
                if let timestamp = (error as? KanbanRunError)?.backupTimestamp {
                    returned.backupTimestamp = timestamp ?? fresh.backupTimestamp
                }
                if cancelled {
                    returned.lastError = nil
                    message = "Queue stopped — “\(fresh.title)” is back in Ready for AI."
                    append("Stopped: “\(fresh.title)” was returned to Ready for AI without further changes.")
                } else {
                    let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    returned.lastError = text
                    message = "Queue halted at “\(fresh.title)”: \(text)"
                    append("Failed: “\(fresh.title)” — \(text)")
                }
                _ = SettingsDatabase.kanbanUpsertTask(returned)
                store.reload()
                halted = true
                currentTaskId = nil
                currentTaskTitle = nil
                break
            }
            currentTaskId = nil
            currentTaskTitle = nil
        }
        if !halted {
            if isQueue {
                message = "Queue finished: \(completed) of \(tasks.count) task\(tasks.count == 1 ? "" : "s") done."
            } else {
                message = completed == 1
                    ? "Done: “\(tasks.first?.title ?? "task")”."
                    : "Nothing to do — the card was not found."
            }
        }
        finish(message: message)
    }

    private func finish(message: String?) {
        lastQueueMessage = message
        activePhase = nil
        currentTaskId = nil
        currentTaskTitle = nil
        isRunningQueue = false
        queueTask = nil
        buildCancellation = nil
        stopRequested = false
        if screenAwakeHeld {
            ScreenAwake.end()
            screenAwakeHeld = false
        }
        NotificationCenter.default.post(name: .kanbanTasksChanged, object: store.projectId)
    }

    private func perform(_ task: KanbanTask) async throws -> KanbanRunOutcome {
        if let executor {
            let log: @MainActor (String) -> Void = { [weak self] line in self?.append(line) }
            return try await executor(task, log)
        }
        return try await executeWithAI(task)
    }

    private func append(_ line: String) {
        let stamp = Self.timeFormatter.string(from: Date())
        for part in line.components(separatedBy: .newlines) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let redacted = SecretRedactor.redactAppText(trimmed)
            logLines.append("\(stamp)  \(redacted)")
        }
        if logLines.count > 600 {
            logLines.removeFirst(logLines.count - 600)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if BuildCancellation.isCancellation(error) { return true }
        if let runError = error as? KanbanRunError, runError.isCancellation { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        return false
    }

    // MARK: - Real pipeline (AI edit → apply → optional verification build)

    /// Builds the Sendable log callback used by the AI agent for the active
    /// card. Kept internal so the real pipeline stays testable.
    func executeWithAI(_ task: KanbanTask) async throws -> KanbanRunOutcome {
        let folder = AgentTerminalSettings.canonicalFolder(projectFolder)
        let resolution = Self.resolveAgent(folder: folder)
        if let problem = resolution.validationError {
            throw KanbanRunError.failed(problem)
        }
        activePhase = "Loading project…"
        guard let xcode = ProjectFileStore.findXcodeProject(in: folder) else {
            throw KanbanRunError.failed("This project has no .xcodeproj on disk. Build it once or repair the project, then run the card again.")
        }
        let loaded = try await Task.detached(priority: .userInitiated) { () -> AdaptableProject in
            try ProjectAdapter.load(from: xcode)
        }.value
        try Task.checkCancellation()

        var prompt = task.effectivePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.count < 4 { prompt = "Implement the task: \(task.title)" }
        let request = NewProjectRequest(
            name: loaded.name,
            organization: loaded.organization,
            minimum: loaded.minimum,
            version: loaded.version,
            devices: loaded.devices,
            destination: loaded.folder.deletingLastPathComponent(),
            includeTests: loaded.hasTestTarget,
            frameworkPluginID: loaded.frameworkPluginID,
            devicePluginIDs: loaded.selectedDevicePluginIDs,
            iphoneDuo: loaded.iphoneDuo
        )
        activePhase = "Asking \(resolution.providerLabel) to implement “\(task.title)”…"
        append("Provider: \(resolution.providerLabel) · model: \(resolution.modelLabel)")
        let agentResult = try await CodingAgent.generate(
            request: request,
            prompt: prompt,
            settings: resolution.settings,
            token: resolution.token,
            skills: nil,
            memoryNotes: AgentMemoryStore.notes,
            projectMemory: AgentMemoryStore().load(),
            adaptContext: loaded.adaptContext,
            includeTests: loaded.hasTestTarget,
            externalAgent: resolution.externalAgent,
            workspaceRoot: loaded.folder,
            toolApproval: { _ in .allowOnce },
            onOutput: { [weak self] line in self?.append(line) }
        )
        try Task.checkCancellation()
        let files = agentResult.files
        guard !files.isEmpty else {
            throw KanbanRunError.failed("The AI agent returned no file changes for this card.")
        }
        let classification = ProjectAdapter.editRoutingClassification(prompt: prompt, for: loaded)
        let versionBump: ProjectVersionBump = classification.isSmall ? .minor : .major
        let packages = FrameworkSupport.isWebFramework(loaded.frameworkPluginID)
            ? []
            : SwiftPackageDependency.merged(agentResult.packages)
        let checkpointResponse = files.map(\.path).joined(separator: "\n")
        let commitMessage = "Kanban: \(task.title)"
        let profileName = resolution.profileName
        activePhase = "Applying \(files.count) file change\(files.count == 1 ? "" : "s")…"
        let applyTarget = loaded
        let applyResult = try await Task.detached(priority: .userInitiated) { () -> AdaptApplyResult in
            try ProjectAdapter(project: applyTarget, log: { _ in })
                .apply(
                    files: files,
                    versionBump: versionBump,
                    packages: packages,
                    includeTests: applyTarget.hasTestTarget,
                    commitMessage: commitMessage,
                    checkpointPrompt: prompt,
                    checkpointResponse: checkpointResponse,
                    checkpointProfile: profileName
                )
        }.value
        try Task.checkCancellation()
        let backupTimestamp = applyResult.backupFolder?.lastPathComponent
        if let backupFolder = applyResult.backupFolder {
            append("Backup snapshot: \(backupFolder.path)")
        }
        let projectFolder = loaded.folder
        let appName = loaded.name
        await Task.detached(priority: .utility) {
            _ = try? ProjectFileStore.syncProject(folder: projectFolder)
        }.value
        _ = AgentMemoryStore().add(appName: appName, prompt: prompt, files: files, provider: resolution.providerLabel, model: resolution.modelLabel)
        if let plan = agentResult.plan { AgentPlanStore.save(plan, folder: projectFolder) }

        if verifyBuildAfterEachTask {
            activePhase = "Verifying the Simulator Debug build…"
            do {
                try await verifyBuild(folder: projectFolder)
            } catch let error as KanbanRunError {
                if error.isCancellation { throw KanbanRunError.cancelled }
                throw KanbanRunError.failedAfterChanges(error.errorDescription ?? "Verification build failed.", backupTimestamp: backupTimestamp)
            } catch {
                if Self.isCancellation(error) { throw KanbanRunError.cancelled }
                throw KanbanRunError.failedAfterChanges(error.localizedDescription, backupTimestamp: backupTimestamp)
            }
        }
        return KanbanRunOutcome(backupTimestamp: backupTimestamp, changedFiles: applyResult.changedFiles, summary: applyResult.summary)
    }

    /// Fast Simulator Debug build check via the shared Verify DerivedData
    /// cache (`xcodebuild … -destination 'generic/platform=iOS Simulator'
    /// -quiet build CODE_SIGNING_ALLOWED=NO`), cancellable with Stop Queue.
    private func verifyBuild(folder: URL) async throws {
        guard let command = await AgentTerminalVerification.resolvedBuildCommand(folder: folder) else {
            throw KanbanRunError.failed("Verification build failed: no .xcodeproj or .xcworkspace found in this project.")
        }
        let cancellation = BuildCancellation()
        buildCancellation = cancellation
        defer { buildCancellation = nil }
        append("$ \(command.command)")
        let result = try await Task.detached(priority: .userInitiated) { () -> (status: Int32, output: String) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command.command]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            var environment = ProcessInfo.processInfo.environment
            environment.removeValue(forKey: "SDKROOT")
            process.environment = environment
            try cancellation.check()
            try process.run()
            cancellation.register(process)
            defer { cancellation.unregister(process) }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try cancellation.check()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
        try Task.checkCancellation()
        if result.status != 0 {
            throw KanbanRunError.failed(Self.buildFailureMessage(output: result.output, folder: folder))
        }
        append("Verification build passed.")
    }

    /// Summarises a failed verification build: the first parsed Swift compiler
    /// error (plus a count of the rest), otherwise a short log excerpt.
    nonisolated static func buildFailureMessage(output: String, folder: URL) -> String {
        let errors = BuildCompilerError.parse(output, projectDirectory: folder)
        if let first = errors.first {
            let rest = errors.count - 1
            let suffix = rest > 0 ? " (+\(rest) more compiler error\(rest == 1 ? "" : "s"))" : ""
            return "Verification build failed: \(first.locationLabel): \(first.message)\(suffix)"
        }
        let excerpt = BuildCompilerError.failureExcerpt(output, maxLines: 6, maxChars: 500)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return excerpt.isEmpty
            ? "Verification build failed: xcodebuild exited with an error."
            : "Verification build failed: \(excerpt)"
    }

    /// Resolves the provider/model/token the project remembers (creation or
    /// last Edit with AI), falling back to the global AI Settings.
    static func resolveAgent(folder: URL) -> KanbanAgentResolution {
        let global = AISettingsStore.load()
        let profiles = AIProfileStore.loadOrSeed(from: global)
        let agents = ExternalAgentStore.enabledAgents()
        if let preference = ProjectPromptModelStore.load(folder: folder),
           let choice = PromptAgentCatalog.defaultChoice(for: preference, profiles: profiles, externalAgents: agents) {
            switch choice {
            case .profile(let profile):
                return KanbanAgentResolution(
                    settings: profile.settings,
                    token: profile.token,
                    externalAgent: nil,
                    profileName: "\(profile.provider.rawValue) · \(profile.model)",
                    providerLabel: profile.provider.rawValue,
                    modelLabel: profile.model
                )
            case .external(let agent):
                return KanbanAgentResolution(
                    settings: global,
                    token: "",
                    externalAgent: agent,
                    profileName: "External Agent · \(agent.trimmedName)",
                    providerLabel: "External Agent · \(agent.trimmedName)",
                    modelLabel: agent.trimmedModelOverride.isEmpty ? "default" : agent.trimmedModelOverride
                )
            }
        }
        return KanbanAgentResolution(
            settings: global,
            token: AISettingsStore.apiKey(for: global),
            externalAgent: nil,
            profileName: "\(global.provider.rawValue) · \(global.trimmedModel)",
            providerLabel: global.provider.rawValue,
            modelLabel: global.trimmedModel
        )
    }
}
