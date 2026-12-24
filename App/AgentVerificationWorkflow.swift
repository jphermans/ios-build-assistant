import Foundation

/// Shared edit/fix verification loop used by New Project → Edit with AI and
/// Build & Install → Fix with AI. Runs `swiftc -parse`, then an approved
/// `xcodebuild build` check, sends Swift syntax/compiler diagnostics back to
/// the coding agent for one correction turn, applies the correction with a
/// backup and re-verifies both stages. Build setup/infrastructure failures are
/// returned without asking the AI to edit source files.
@MainActor
enum AgentVerificationWorkflow {
    struct Configuration {
        let folder: URL
        let originURL: URL
        let scheme: String?
        var initialTargets: [String]
        var prepareTargets: (@MainActor () async throws -> [String])? = nil
        let emptyTargetsMessage: String
        let transcript: AgentTerminalTranscript?
        let onOutput: @MainActor (String) -> Void
        let onActivity: @MainActor (String) -> Void
        let repairTargetLabel: String?
        let repairUnavailableMessage: @MainActor (AgentVerificationResult) -> String?
        let repairFiles: @MainActor (AdaptableProject, ProjectAdaptContext, AgentVerificationResult) async throws -> [AgentFile]
        let onRepairApplied: @MainActor (AdaptableProject, AdaptApplyResult, AdaptableProject?) -> Void
        let approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)?
        var verifySyntax: (@MainActor (URL, [String]) async -> AgentVerificationResult)? = nil
        var verifyBuild: (@MainActor (URL, String?) async -> AgentVerificationResult)? = nil
        var loadProject: (@MainActor (URL) async throws -> AdaptableProject)? = nil
        var applyFiles: (@MainActor (AdaptableProject, [AgentFile]) async throws -> AdaptApplyResult)? = nil
        var reloadProject: (@MainActor (URL) async throws -> AdaptableProject)? = nil

        init(
            folder: URL,
            originURL: URL,
            scheme: String?,
            initialTargets: [String],
            prepareTargets: (@MainActor () async throws -> [String])? = nil,
            emptyTargetsMessage: String,
            transcript: AgentTerminalTranscript?,
            onOutput: @escaping @MainActor (String) -> Void,
            onActivity: @escaping @MainActor (String) -> Void,
            repairTargetLabel: String? = nil,
            repairUnavailableMessage: @escaping @MainActor (AgentVerificationResult) -> String?,
            repairFiles: @escaping @MainActor (AdaptableProject, ProjectAdaptContext, AgentVerificationResult) async throws -> [AgentFile],
            onRepairApplied: @escaping @MainActor (AdaptableProject, AdaptApplyResult, AdaptableProject?) -> Void,
            approval: (@MainActor (AgentToolApprovalRequest) async -> AgentToolApprovalDecision)? = nil,
            verifySyntax: (@MainActor (URL, [String]) async -> AgentVerificationResult)? = nil,
            verifyBuild: (@MainActor (URL, String?) async -> AgentVerificationResult)? = nil,
            loadProject: (@MainActor (URL) async throws -> AdaptableProject)? = nil,
            applyFiles: (@MainActor (AdaptableProject, [AgentFile]) async throws -> AdaptApplyResult)? = nil,
            reloadProject: (@MainActor (URL) async throws -> AdaptableProject)? = nil
        ) {
            self.folder = folder
            self.originURL = originURL
            self.scheme = scheme
            self.initialTargets = initialTargets
            self.prepareTargets = prepareTargets
            self.emptyTargetsMessage = emptyTargetsMessage
            self.transcript = transcript
            self.onOutput = onOutput
            self.onActivity = onActivity
            self.repairTargetLabel = repairTargetLabel
            self.repairUnavailableMessage = repairUnavailableMessage
            self.repairFiles = repairFiles
            self.onRepairApplied = onRepairApplied
            self.approval = approval
            self.verifySyntax = verifySyntax
            self.verifyBuild = verifyBuild
            self.loadProject = loadProject
            self.applyFiles = applyFiles
            self.reloadProject = reloadProject
        }
    }

    struct Completion {
        let isSuccess: Bool
        let message: String
        let statusMessage: String
    }

    static func run(_ config: Configuration) async throws -> Completion {
        var targets = config.initialTargets
        if let prepareTargets = config.prepareTargets {
            targets = try await prepareTargets()
        }
        guard !targets.isEmpty else {
            config.onOutput("Verify with Terminal — no Swift files found to verify.")
            return Completion(isSuccess: false, message: config.emptyTargetsMessage, statusMessage: "")
        }

        if config.verifySyntax == nil, config.verifyBuild == nil,
           !AgentVerificationSettings.isSyntaxEnabled(), !AgentVerificationSettings.isBuildEnabled() {
            let message = "Verify with Terminal is turned off — enable Syntax check or Full build check in Settings → Terminal."
            config.onOutput(message)
            return Completion(isSuccess: false, message: message, statusMessage: "Verification is turned off in Settings → Terminal.")
        }
        let verifySyntax: @MainActor (URL, [String]) async -> AgentVerificationResult = config.verifySyntax ?? { folder, files in
            await AgentTerminalVerification.run(
                folder: folder,
                files: files,
                transcript: config.transcript,
                approval: config.approval,
                onOutput: config.onOutput
            )
        }
        let verifyBuild: @MainActor (URL, String?) async -> AgentVerificationResult = config.verifyBuild ?? { folder, scheme in
            await AgentTerminalVerification.runBuildCheck(
                folder: folder,
                scheme: scheme,
                transcript: config.transcript,
                approval: config.approval,
                onOutput: config.onOutput
            )
        }
        let loadProject: @MainActor (URL) async throws -> AdaptableProject = config.loadProject ?? { url in
            try await Task.detached(priority: .userInitiated) {
                try ProjectAdapter.load(from: url)
            }.value
        }
        let reloadProject: @MainActor (URL) async throws -> AdaptableProject = config.reloadProject ?? loadProject
        let applyFiles: @MainActor (AdaptableProject, [AgentFile]) async throws -> AdaptApplyResult = config.applyFiles ?? { project, files in
            let output = config.onOutput
            return try await Task.detached(priority: .userInitiated) {
                try ProjectAdapter(project: project, log: { line in
                    Task { @MainActor in output(line) }
                }).apply(
                    files: files,
                    appIconPNG: nil,
                    versionBump: .patch,
                    commitMessage: "Verify with Terminal repair"
                )
            }.value
        }

        let maxRepairAttempts = AgentVerificationSettings.maxRepairAttempts()
        let attemptsWordPlural = maxRepairAttempts == 1 ? "one AI correction turn" : "\(maxRepairAttempts) AI correction turns"
        var correctionAttempt = 0
        while true {
            let syntax = await verifySyntax(config.folder, targets)
            try Task.checkCancellation()
            config.onOutput(syntax.summary)
            var failure: AgentVerificationResult?
            if syntax.isSuccess {
                if syntax.skipped {
                    config.onOutput(syntax.summary)
                } else {
                    config.onOutput("Syntax check passed — starting the full build check with xcodebuild (iOS Simulator, no signing)…")
                }
                config.onActivity("Running full build check with xcodebuild…")
                let build = await verifyBuild(config.folder, config.scheme)
                try Task.checkCancellation()
                config.onOutput(build.summary)
                if build.isSuccess {
                    let message = syntax.summary + " " + build.summary
                    return Completion(isSuccess: true, message: message, statusMessage: build.skipped ? "Verification finished — \(build.summary)" : message)
                }
                failure = build
            } else if syntax.errorCount > 0 {
                failure = syntax
            } else {
                config.onOutput(syntax.failureText)
                return Completion(
                    isSuccess: false,
                    message: syntax.summary,
                    statusMessage: "Verification failed — \(syntax.summary)"
                )
            }
            guard let failure else {
                return Completion(isSuccess: false, message: "Verification stopped.", statusMessage: "Verification stopped.")
            }
            if failure.failureKind == .infrastructure {
                config.onOutput(failure.failureText)
                return Completion(
                    isSuccess: false,
                    message: failure.summary,
                    statusMessage: "Verification could not run — \(failure.infrastructureReason ?? "build setup issue")."
                )
            }
            guard correctionAttempt < maxRepairAttempts else {
                if failure.stage == .build && failure.errorCount == 0 {
                    config.onOutput(failure.failureText)
                    let message = "Build verification still failed after \(attemptsWordPlural). See the Agent Terminal transcript."
                    return Completion(
                        isSuccess: false,
                        message: message,
                        statusMessage: "Verification still reports build errors."
                    )
                }
                let message = "\(failure.stage == .build ? "Build" : "Syntax") verification still found \(failure.errorCount) error\(failure.errorCount == 1 ? "" : "s") after \(attemptsWordPlural). See the Agent Terminal transcript."
                return Completion(
                    isSuccess: false,
                    message: message,
                    statusMessage: "Verification still reports \(failure.stage == .build ? "build" : "syntax") errors."
                )
            }
            if let unavailable = config.repairUnavailableMessage(failure) {
                return Completion(
                    isSuccess: false,
                    message: unavailable,
                    statusMessage: "Verification found errors — configure an AI provider to repair them."
                )
            }

            let current = try await loadProject(config.originURL)
            try Task.checkCancellation()
            let adaptContext = current.adaptContext
            let stageName = failure.stage == .build ? "build/compiler" : "syntax"
            config.onActivity("Asking the coding agent to correct verification \(stageName) errors…")
            let destination = config.repairTargetLabel.map { "to \($0)" } ?? "to the coding agent"
            let turnLabel = maxRepairAttempts == 1 ? "one correction turn" : "correction turn \(correctionAttempt + 1) of \(maxRepairAttempts)"
            config.onOutput("Verification found \(failure.stage == .build ? "compiler" : "syntax") diagnostics — sending them \(destination) for \(turnLabel)…")
            let repaired = try await config.repairFiles(current, adaptContext, failure)
            try Task.checkCancellation()
            config.onActivity("Applying corrected Swift files from verification…")
            let applied = try await applyFiles(current, repaired)
            config.onOutput("AI verification correction applied: \(applied.summary)")
            if let backup = applied.backupFolder {
                config.onOutput("Backup before verification correction: \(backup.path)")
            }
            let refreshed = try? await reloadProject(config.originURL)
            config.onRepairApplied(current, applied, refreshed)
            let changedSwift = applied.changedFiles.filter { $0.lowercased().hasSuffix(".swift") }
            targets = changedSwift.isEmpty ? repaired.map(\.path) : changedSwift
            correctionAttempt += 1
            config.onActivity("Re-verifying corrected Swift files with Terminal…")
        }
    }
}
