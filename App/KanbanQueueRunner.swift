import Foundation

/// Result of one Kanban card run (AI edit + apply + optional verification).
struct KanbanRunOutcome: Equatable {
    var backupTimestamp: String?
    var changedFiles: [String]
    var summary: String
    /// Git branch created for this card when "Git branch per task" is on.
    var branch: String?

    init(backupTimestamp: String? = nil, changedFiles: [String] = [], summary: String = "Applied", branch: String? = nil) {
        self.backupTimestamp = backupTimestamp
        self.changedFiles = changedFiles
        self.summary = summary
        self.branch = branch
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
    static let autoFixAttemptsKey = "kanban.autoFixAttempts.v1"
    static let continueOnFailureKey = "kanban.continueAfterFailure.v1"
    static let defaultAutoFixAttempts = 1
    static let maximumAutoFixAttempts = 3

    static func clampedAutoFixAttempts(_ value: Int) -> Int {
        min(max(value, 0), maximumAutoFixAttempts)
    }

    let store: KanbanStore
    let projectFolder: URL

    @Published private(set) var isRunningQueue = false
    @Published private(set) var currentTaskId: String?
    @Published private(set) var currentTaskTitle: String?
    @Published private(set) var completedCount = 0
    @Published private(set) var totalQueueCount = 0
    /// Number of cards that failed during the current/last queue run.
    @Published private(set) var failedCount = 0
    @Published private(set) var logLines: [String] = []
    @Published var isLogExpanded = false
    @Published private(set) var lastQueueMessage: String?
    @Published private(set) var activePhase: String?
    @Published private(set) var verifyBuildAfterEachTask: Bool
    /// How many AI correction turns run when the verification build fails
    /// before the queue halts (0 = halt immediately, default 1, max 3).
    @Published private(set) var autoFixAttempts: Int
    /// When true a failing card is left in Ready for AI with its error badge
    /// and the queue continues with the next card instead of halting.
    @Published private(set) var continueOnFailure: Bool
    /// Opt-in git isolation: each card runs on its own branch (Done keeps the
    /// branch until Merge; a failure or Stop deletes it and returns to base).
    @Published private(set) var gitBranchPerTask: Bool
    private var activeGitBranch: String?
    private var activeGitBaseBranch: String?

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
        let storedAutoFix = SettingsDatabase.string(forKey: Self.autoFixAttemptsKey).flatMap { Int($0) } ?? Self.defaultAutoFixAttempts
        autoFixAttempts = Self.clampedAutoFixAttempts(storedAutoFix)
        continueOnFailure = SettingsDatabase.bool(forKey: Self.continueOnFailureKey, default: false)
        gitBranchPerTask = ProjectGitIsolation.isEnabled
        // A card that was running when the app last quit would otherwise stay
        // In Progress forever — put it back in Ready for AI with a note.
        let recovered = store.recoverOrphanedInProgress()
        if recovered > 0 {
            lastQueueMessage = "Recovered \(recovered) card\(recovered == 1 ? "" : "s") that \(recovered == 1 ? "was" : "were") In Progress when the app quit — moved back to Ready for AI."
        }
    }

    func setGitBranchPerTask(_ enabled: Bool) {
        gitBranchPerTask = enabled
        ProjectGitIsolation.isEnabled = enabled
    }

    func setVerifyBuildAfterEachTask(_ enabled: Bool) {
        verifyBuildAfterEachTask = enabled
        SettingsDatabase.set(enabled ? "1" : "0", forKey: Self.verifyBuildKey)
    }

    func setAutoFixAttempts(_ attempts: Int) {
        let clamped = Self.clampedAutoFixAttempts(attempts)
        autoFixAttempts = clamped
        SettingsDatabase.set(String(clamped), forKey: Self.autoFixAttemptsKey)
    }

    func setContinueOnFailure(_ enabled: Bool) {
        continueOnFailure = enabled
        SettingsDatabase.set(enabled ? "1" : "0", forKey: Self.continueOnFailureKey)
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
        failedCount = 0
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
            running.lastSummary = nil
            running.changedFiles = nil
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
                done.branch = outcome.branch ?? fresh.branch
                done.lastError = nil
                done.lastSummary = outcome.summary
                done.changedFiles = outcome.changedFiles.isEmpty ? nil : outcome.changedFiles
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
                cleanupActiveGitBranchAfterFailure()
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
                let hasMoreCards = index + 1 < tasks.count
                if !cancelled, continueOnFailure, isQueue, hasMoreCards {
                    failedCount += 1
                    halted = false
                    append("Continuing with the next card — “\(fresh.title)” stays in Ready for AI with its error.")
                    currentTaskId = nil
                    currentTaskTitle = nil
                    continue
                }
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
                let failedNote = failedCount > 0 ? ", \(failedCount) failed (left in Ready for AI with the error)" : ""
                message = "Queue finished: \(completed) of \(tasks.count) task\(tasks.count == 1 ? "" : "s") done\(failedNote)."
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
        let baseResolution = Self.resolveAgent(folder: folder)
        let resolution = Self.applyingCardOverride(task.modelOverride, to: baseResolution)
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

        var cardBranch: String?
        if gitBranchPerTask, ProjectGitIsolation.isGitRepo(folder) {
            do {
                let base = try ProjectGitIsolation.currentBranch(in: folder)
                let name = ProjectGitIsolation.branchName(for: task)
                _ = try ProjectGitIsolation.createBranch(name, in: folder)
                activeGitBranch = name
                activeGitBaseBranch = base
                cardBranch = name
                append("Git branch for this card: \(name) (from \(base)) — Done keeps the branch for Merge.")
            } catch {
                append("Git branch per task skipped: \(error.localizedDescription) — using ProjectBackupStore snapshots for Revert.")
            }
        }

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
            allowsQuestions: false,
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
            let verification = try await verifyBuildWithAutoFix(
                folder: projectFolder,
                initialLoaded: loaded,
                prompt: prompt,
                resolution: resolution,
                backupTimestamp: backupTimestamp
            )
            if !verification.passed {
                throw KanbanRunError.failedAfterChanges(verification.message, backupTimestamp: backupTimestamp)
            }
        }
        if let cardBranch {
            do {
                try ProjectGitIsolation.commitAll(message: "Kanban: \(task.title)", in: folder)
                append("Committed the card's changes on \(cardBranch).")
            } catch {
                append("Git commit on \(cardBranch) failed: \(error.localizedDescription)")
            }
            activeGitBranch = nil
            activeGitBaseBranch = nil
        }
        return KanbanRunOutcome(backupTimestamp: backupTimestamp, changedFiles: applyResult.changedFiles, summary: applyResult.summary, branch: cardBranch)
    }

    /// Removes a card's branch after a failed/stopped run and returns to the
    /// branch that was checked out before the card started.
    private func cleanupActiveGitBranchAfterFailure() {
        guard let branch = activeGitBranch else { return }
        let folder = projectFolder
        if let base = activeGitBaseBranch {
            try? ProjectGitIsolation.checkout(base, in: folder)
        }
        ProjectGitIsolation.deleteBranch(branch, in: folder)
        append("Removed branch \(branch) after the failed run and returned to \(activeGitBaseBranch ?? "the previous branch").")
        activeGitBranch = nil
        activeGitBaseBranch = nil
    }

    /// Merges a Done card's branch into the currently checked-out branch and
    /// clears the card's branch field. Returns an error message on failure.
    func mergeTaskBranch(_ task: KanbanTask) -> String? {
        guard let branch = task.branch, !branch.isEmpty else { return "This card has no branch to merge." }
        do {
            let target = try ProjectGitIsolation.currentBranch(in: projectFolder)
            guard target != branch else { return "Check out another branch before merging \(branch)." }
            _ = try ProjectGitIsolation.merge(branch, into: target, in: projectFolder, message: "Merge Kanban card: \(task.title)")
            if var updated = store.task(id: task.id) {
                updated.branch = nil
                store.update(updated)
            }
            append("Merged \(branch) into \(target).")
            return nil
        } catch {
            append("Merge failed: \(error.localizedDescription)")
            return error.localizedDescription
        }
    }

    struct VerificationResult {
        let passed: Bool
        let message: String
    }

    /// Runs the verification build, and when it fails asks the AI to repair the
    /// reported compiler errors up to `autoFixAttempts` times (applying each fix
    /// with its own ProjectBackupStore snapshot), re-verifying after each try.
    /// The card keeps the snapshot from before it ran so Revert restores the
    /// pre-card state.
    private func verifyBuildWithAutoFix(
        folder: URL,
        initialLoaded: AdaptableProject,
        prompt: String,
        resolution: KanbanAgentResolution,
        backupTimestamp: String?
    ) async throws -> VerificationResult {
        var loaded = initialLoaded
        var attempt = 0
        _ = backupTimestamp
        while true {
            activePhase = "Verifying the Simulator Debug build…"
            let outcome: VerificationOutcome
            do {
                outcome = try await verifyBuildOnce(folder: folder)
            } catch let error as KanbanRunError where error.isCancellation {
                throw KanbanRunError.cancelled
            } catch {
                if Self.isCancellation(error) { throw KanbanRunError.cancelled }
                return VerificationResult(passed: false, message: error.localizedDescription)
            }
            if outcome.passed {
                append("Verification build passed.")
                return VerificationResult(passed: true, message: "Verification build passed.")
            }
            if outcome.isInfrastructure {
                append(outcome.message)
                return VerificationResult(passed: false, message: outcome.message)
            }
            append("Verification build failed: \(outcome.message)")
            guard attempt < autoFixAttempts else {
                return VerificationResult(passed: false, message: outcome.message)
            }
            attempt += 1
            activePhase = "Auto-fix attempt \(attempt) of \(autoFixAttempts)…"
            append("Auto-fix attempt \(attempt) of \(autoFixAttempts): asking \(resolution.providerLabel) to fix the verification errors…")
            guard let xcode = ProjectFileStore.findXcodeProject(in: folder) else {
                return VerificationResult(passed: false, message: outcome.message)
            }
            let reloaded = try await Task.detached(priority: .userInitiated) { () -> AdaptableProject in
                try ProjectAdapter.load(from: xcode)
            }.value
            try Task.checkCancellation()
            loaded = reloaded
            let requestForFix = NewProjectRequest(
                name: reloaded.name,
                organization: reloaded.organization,
                minimum: reloaded.minimum,
                version: reloaded.version,
                devices: reloaded.devices,
                destination: reloaded.folder.deletingLastPathComponent(),
                includeTests: reloaded.hasTestTarget,
                frameworkPluginID: reloaded.frameworkPluginID,
                devicePluginIDs: reloaded.selectedDevicePluginIDs,
                iphoneDuo: reloaded.iphoneDuo
            )
            let errors = BuildCompilerError.parse(outcome.output, projectDirectory: reloaded.folder)
            let fixedFiles: [AgentFile]
            do {
                fixedFiles = try await CodingAgent.repairBuildErrors(
                    request: requestForFix,
                    adaptContext: reloaded.adaptContext,
                    errors: errors,
                    buildFailureExcerpt: outcome.output,
                    settings: resolution.settings,
                    token: resolution.token,
                    skills: nil,
                    memoryNotes: AgentMemoryStore.notes,
                    projectMemory: AgentMemoryStore().load(),
                    externalAgent: resolution.externalAgent,
                    workspaceRoot: reloaded.folder,
                    toolApproval: { _ in .allowOnce },
                    onOutput: { [weak self] line in self?.append(line) }
                )
            } catch {
                if Self.isCancellation(error) || Task.isCancelled { throw KanbanRunError.cancelled }
                append("Auto-fix attempt \(attempt) failed: \(error.localizedDescription)")
                return VerificationResult(passed: false, message: "\(outcome.message) — auto-fix attempt \(attempt) failed: \(error.localizedDescription)")
            }
            try Task.checkCancellation()
            guard !fixedFiles.isEmpty else {
                append("Auto-fix attempt \(attempt): the AI returned no corrected files.")
                return VerificationResult(passed: false, message: outcome.message)
            }
            let profileName = resolution.profileName
            let applyTarget = reloaded
            let fixApply = try await Task.detached(priority: .userInitiated) { () -> AdaptApplyResult in
                try ProjectAdapter(project: applyTarget, log: { _ in })
                    .apply(
                        files: fixedFiles,
                        versionBump: .patch,
                        packages: [],
                        includeTests: applyTarget.hasTestTarget,
                        commitMessage: "Kanban auto-fix: \(prompt.prefix(60))",
                        checkpointPrompt: prompt,
                        checkpointResponse: fixedFiles.map(\.path).joined(separator: "\n"),
                        checkpointProfile: profileName
                    )
            }.value
            if let fixBackup = fixApply.backupFolder {
                append("Auto-fix snapshot: \(fixBackup.path)")
            }
            append("Auto-fix attempt \(attempt) applied: \(fixApply.summary)")
            await Task.detached(priority: .utility) {
                _ = try? ProjectFileStore.syncProject(folder: folder)
            }.value
            await Task.detached(priority: .utility) {
                _ = try? ProjectFileStore.syncProject(folder: reloaded.folder)
            }.value
        }
    }

    struct VerificationOutcome {
        let passed: Bool
        let output: String
        let message: String
        /// True when xcodebuild did not actually build (missing project,
        /// bad scheme, no simulator destination…) — such failures must never be
        /// sent to the AI as source-code fixes.
        var isInfrastructure: Bool = false
    }

    /// Wraps the verification command with `cd <folder>` so relative
    /// `-project App.xcodeproj` arguments resolve inside the project folder even
    /// when the app itself was launched from Finder (cwd `/`).
    nonisolated static func verificationShellCommand(_ command: String, folder: URL) -> String {
        let path = folder.standardizedFileURL.path
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "cd \(quoted) && \(command)"
    }

    /// Classifies a failed xcodebuild run: infrastructure problems (for example
    /// a project that could not be opened) are reported clearly and skipped by
    /// the auto-fix loop; compiler errors keep the existing summary.
    nonisolated static func failureOutcome(output: String, folder: URL) -> VerificationOutcome {
        if let reason = AgentTerminalVerification.infrastructureReason(in: output) {
            return VerificationOutcome(
                passed: false,
                output: output,
                message: "Verification build could not run — \(reason). Check the project in Xcode or repair it from Build & Install, then run the card again.",
                isInfrastructure: true
            )
        }
        return VerificationOutcome(passed: false, output: output, message: buildFailureMessage(output: output, folder: folder))
    }

    /// Fast Simulator Debug build check via the shared Verify DerivedData
    /// cache (`xcodebuild … -destination 'generic/platform=iOS Simulator'
    /// -quiet build CODE_SIGNING_ALLOWED=NO`), cancellable with Stop Queue.
    /// Returns the outcome instead of throwing on build failure so the caller
    /// can run auto-fix attempts with the compiler output.
    private func verifyBuildOnce(folder: URL) async throws -> VerificationOutcome {
        guard let command = await AgentTerminalVerification.resolvedBuildCommand(folder: folder) else {
            return VerificationOutcome(passed: false, output: "", message: "Verification build failed: no .xcodeproj or .xcworkspace found in this project.")
        }
        let cancellation = BuildCancellation()
        buildCancellation = cancellation
        defer { buildCancellation = nil }
        append("$ \(command.command)  (in \(folder.path))")
        let shellCommand = Self.verificationShellCommand(command.command, folder: folder)
        let result = try await Task.detached(priority: .userInitiated) { () -> (status: Int32, output: String) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", shellCommand]
            // Belt and braces: run the shell inside the project folder as well.
            process.currentDirectoryURL = folder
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
            return Self.failureOutcome(output: result.output, folder: folder)
        }
        return VerificationOutcome(passed: true, output: result.output, message: "Verification build passed.")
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

    /// Applies a card's provider/model override to the project-remembered
    /// resolution. New encoded overrides switch provider, endpoint, model and
    /// key lookup (so another provider can be used for this card only); older
    /// plain model ids still override only the model on the project provider.
    static func applyingCardOverride(_ rawOverride: String?, to resolution: KanbanAgentResolution) -> KanbanAgentResolution {
        guard let raw = rawOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return resolution
        }
        if let choice = KanbanCardModelOverride.decode(raw), let settings = choice.settings, let kind = choice.kind {
            let token = AITokenStore.token(provider: kind, baseURL: choice.baseURL)
            let displayModel: String
            if kind == .codex {
                let normalized = CodexOAuth.generationModelID(settings.trimmedModel)
                displayModel = normalized.isEmpty ? "default model" : normalized
            } else {
                displayModel = settings.trimmedModel.isEmpty ? "default model" : settings.trimmedModel
            }
            return KanbanAgentResolution(
                settings: settings,
                token: token,
                externalAgent: nil,
                profileName: "\(kind.rawValue) · \(displayModel)",
                providerLabel: kind.rawValue,
                modelLabel: "\(displayModel) (card override)"
            )
        }
        // Legacy model-only override. Older cards stored only the model id even
        // though the picker grouped it under a provider; infer that provider
        // from saved settings/profiles/cached catalogs so a card that chose
        // "DeepSeek · deepseek-flash" on a Codex project runs on DeepSeek.
        guard resolution.externalAgent == nil else { return resolution }
        let global = AISettingsStore.load()
        let profiles = AIProfileStore.loadOrSeed(from: global)
        var savedMatches: [(provider: String, baseURL: String)] = []
        let globalBase = global.trimmedBaseURL.isEmpty ? global.provider.defaultBaseURL : global.trimmedBaseURL
        if global.trimmedModel.caseInsensitiveCompare(raw) == .orderedSame {
            savedMatches.append((global.provider.rawValue, globalBase))
        }
        for profile in profiles where profile.model.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(raw) == .orderedSame {
            savedMatches.append((profile.provider.rawValue, profile.baseURL))
        }
        var catalogMatches: [(provider: String, baseURL: String)] = []
        var seenKeys = Set<String>()
        let pairs: [(AIProviderKind, String)] = [(global.provider, globalBase)] + profiles.map { ($0.provider, $0.baseURL) }
        for (provider, base) in pairs {
            let normalizedBase = KanbanCardModelOverride.normalizedBaseURL(provider: provider.rawValue, baseURL: base)
            let cacheKey = "\(provider.rawValue)|\(normalizedBase)"
            guard seenKeys.insert(cacheKey).inserted else { continue }
            if let lookup = ModelCatalogCache.load(provider: provider, baseURL: normalizedBase),
               lookup.models.contains(where: { $0.id.caseInsensitiveCompare(raw) == .orderedSame || ($0.name ?? "").caseInsensitiveCompare(raw) == .orderedSame }) {
                catalogMatches.append((provider.rawValue, normalizedBase))
            }
        }
        if let inferred = KanbanModelOptions.inferredLegacyOverride(
            modelID: raw,
            project: resolution.settings,
            savedMatches: savedMatches,
            catalogMatches: catalogMatches
        ), let settings = inferred.settings, let kind = inferred.kind {
            let sameAsProject = kind == resolution.settings.provider &&
                KanbanCardModelOverride.normalizedBaseURL(provider: kind.rawValue, baseURL: inferred.baseURL) ==
                KanbanCardModelOverride.normalizedBaseURL(provider: resolution.settings.provider.rawValue, baseURL: resolution.settings.trimmedBaseURL)
            let token = sameAsProject ? resolution.token : AITokenStore.token(provider: kind, baseURL: inferred.baseURL)
            let displayModel: String
            if kind == .codex {
                let normalized = CodexOAuth.generationModelID(settings.trimmedModel)
                displayModel = normalized.isEmpty ? "default model" : normalized
            } else {
                displayModel = settings.trimmedModel.isEmpty ? "default model" : settings.trimmedModel
            }
            return KanbanAgentResolution(
                settings: settings,
                token: token,
                externalAgent: nil,
                profileName: "\(kind.rawValue) · \(displayModel)",
                providerLabel: kind.rawValue,
                modelLabel: "\(displayModel) (card override)"
            )
        }
        var settings = resolution.settings
        settings.model = raw
        let displayModel: String
        if settings.provider == .codex {
            let normalized = CodexOAuth.generationModelID(raw)
            displayModel = normalized.isEmpty ? "default model" : normalized
        } else {
            displayModel = raw
        }
        return KanbanAgentResolution(
            settings: settings,
            token: resolution.token,
            externalAgent: nil,
            profileName: "\(settings.provider.rawValue) · \(displayModel)",
            providerLabel: settings.provider.rawValue,
            modelLabel: "\(displayModel) (card override)"
        )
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
