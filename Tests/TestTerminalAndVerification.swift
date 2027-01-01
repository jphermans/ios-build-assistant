import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testprojectDeleteOptionalFolderDeletionSafetyGuards() async {
    // MARK: Project delete — optional folder deletion + safety guards
    do {
        let parent = fm.temporaryDirectory.appendingPathComponent("iosba-delete-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: parent) }

        let keepFolder = parent.appendingPathComponent("KeepMe", isDirectory: true)
        try fm.createDirectory(at: keepFolder, withIntermediateDirectories: true)
        try "name: KeepMe\n".write(to: keepFolder.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        let keepSaved = try ProjectFileStore.saveProject(folder: keepFolder, name: "KeepMe", bundleID: "com.example.keepme", version: "1.0")
        let keepResult = ProjectFileStore.deleteProject(id: keepSaved.project.id, deletingFolder: false)
        check(keepResult.databaseRemoved && !keepResult.folderRemoved && fm.fileExists(atPath: keepFolder.path), "deleting a project with database-only option removes rows and keeps the working folder")
        check(ProjectFileStore.project(id: keepSaved.project.id) == nil, "database-only project deletion removes the projects row")

        let deleteFolder = parent.appendingPathComponent("DeleteMe", isDirectory: true)
        try fm.createDirectory(at: deleteFolder, withIntermediateDirectories: true)
        try "name: DeleteMe\n".write(to: deleteFolder.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        let deleteSaved = try ProjectFileStore.saveProject(folder: deleteFolder, name: "DeleteMe", bundleID: "com.example.deleteme", version: "1.0")
        let deleteResult = ProjectFileStore.deleteProject(id: deleteSaved.project.id, deletingFolder: true)
        check(deleteResult.databaseRemoved && deleteResult.folderRemoved && !fm.fileExists(atPath: deleteFolder.path), "deleting a project with folder option removes both the database rows and the working folder")
        check(deleteResult.errorMessage == nil, "successful project+folder deletion reports no error")

        let safetyID = "iosba-safety-\(UUID().uuidString.lowercased())"
        let downloads = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true).standardizedFileURL
        _ = SettingsDatabase.upsertProject(id: safetyID, name: "SafetyTest", bundleID: "com.example.safety", version: "1.0", folderPath: downloads.path)
        let safetyResult = ProjectFileStore.deleteProject(id: safetyID, deletingFolder: true)
        check(safetyResult.databaseRemoved && !safetyResult.folderRemoved && fm.fileExists(atPath: downloads.path), "protected common folders like Downloads are never deleted even when folder deletion is requested")
        check((safetyResult.errorMessage ?? "").lowercased().contains("kept for safety"), "unsafe folder deletion reports the safety guard and removes only the database row")

        let parentFolder = parent.appendingPathComponent("ParentProject", isDirectory: true)
        let childFolder = parentFolder.appendingPathComponent("ChildProject", isDirectory: true)
        try fm.createDirectory(at: childFolder, withIntermediateDirectories: true)
        let parentID = "iosba-parent-\(UUID().uuidString.lowercased())"
        let childID = "iosba-child-\(UUID().uuidString.lowercased())"
        _ = SettingsDatabase.upsertProject(id: parentID, name: "Parent", bundleID: "com.example.parent", version: "1.0", folderPath: parentFolder.path)
        _ = SettingsDatabase.upsertProject(id: childID, name: "Child", bundleID: "com.example.child", version: "1.0", folderPath: childFolder.path)
        let nestedResult = ProjectFileStore.deleteProject(id: parentID, deletingFolder: true)
        check(nestedResult.databaseRemoved && !nestedResult.folderRemoved && fm.fileExists(atPath: childFolder.path), "a project folder containing another stored project is kept for safety")
        _ = ProjectFileStore.deleteProject(id: childID)
    } catch {
        check(false, "project delete fixture error: \(error)")
    }

}

func testverifyWithTerminalFullXcodebuildBuildCheckStage() async {
    // MARK: Verify with Terminal — full xcodebuild build check stage
    do {
        defer {
            AgentTerminalSettings.clearAlwaysAllowedCommands()
            SettingsDatabase.remove(forKey: AgentTerminalSettings.enabledKey)
        }
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-verify-build-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Demo.xcodeproj"), withIntermediateDirectories: true)
        try "import Foundation\nfunc broken( {\n".write(to: root.appendingPathComponent("App/Broken.swift"), atomically: true, encoding: .utf8)
        defer {
            AgentTerminalSettings.untrust(folder: root)
            try? fm.removeItem(at: root)
        }
        let missingRoot = fm.temporaryDirectory.appendingPathComponent("iosba-verify-empty-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: missingRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: missingRoot) }

        let command = AgentTerminalVerification.buildCommand(folder: root, scheme: nil)
        check(command != nil && command?.containerKind == "-project" && command?.containerName == "Demo.xcodeproj" && command?.scheme == "Demo", "build check finds the top-level Xcode project and uses its name as the default scheme")
        check(command?.command.contains("xcodebuild -project Demo.xcodeproj -scheme Demo") == true && command?.command.contains("-destination 'generic/platform=iOS Simulator'") == true && command?.command.contains("-derivedDataPath") == true && command?.command.contains("VerifyDerivedData") == true && command?.command.contains("CODE_SIGNING_ALLOWED=NO") == true, "build check builds the quiet iOS Simulator xcodebuild command without signing and with an isolated DerivedData cache")
        check(AgentTerminalVerification.derivedDataPath(for: root).path.contains("VerifyDerivedData") && AgentTerminalVerification.derivedDataPath(for: root) == AgentTerminalVerification.derivedDataPath(for: root), "verification DerivedData path is a stable per-project cache location")
        let noSnapshot = AgentTerminalSession(rootURL: root, captureSnapshots: false)
        noSnapshot.close()
        check(!noSnapshot.captureSnapshots && AgentTerminalSession(rootURL: root).captureSnapshots, "verification sessions can opt out of workspace snapshots while normal agent sessions keep them")
        let explicit = AgentTerminalVerification.buildCommand(folder: root, scheme: "MyScheme")
        check(explicit?.scheme == "MyScheme" && explicit?.command.contains("-scheme MyScheme") == true, "build check honors the selected Builder scheme when provided")
        check(AgentTerminalVerification.buildCommand(folder: missingRoot) == nil, "build check returns no command when the project folder has no .xcodeproj or .xcworkspace")

        let failedText = "Terminal output (xcodebuild):\nExit code: 65\n\(root.path)/App/Broken.swift:2:13: error: expected declaration\n** BUILD FAILED **"
        let failed = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: failedText, isError: true)
        check(!failed.isSuccess && failed.stage == .build && failed.errorCount == 1 && failed.diagnostics.first?.relativePath == "App/Broken.swift" && failed.diagnostics.first?.line == 2 && failed.summary.contains("compiler error"), "build check parses xcodebuild Swift compiler diagnostics for the AI correction turn")
        let passed = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "Terminal output (xcodebuild):\nExit code: 0\n(no output)", isError: false)
        check(passed.isSuccess && passed.stage == .build && passed.summary.contains("Build verification passed"), "build check recognizes a clean xcodebuild result")
        let denied = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "The user denied terminal command: xcodebuild", isError: true, terminalFailure: .approvalNotGranted)
        check(denied.isSuccess && denied.skipped && denied.summary.lowercased().contains("skipped"), "structured approval denial keeps the syntax result and reports the build stage as skipped")
        let freeTextDenied = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "Terminal output (xcodebuild):\nExit code: 65\nPermission denied while running a build phase\n", isError: true)
        check(!freeTextDenied.isSuccess && !freeTextDenied.skipped, "a real build failure mentioning 'denied' in its output is not mistaken for an approval denial")
        let schemeMissing = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Missing", rawText: "Terminal output (xcodebuild):\nExit code: 65\nxcodebuild: error: The project does not contain a scheme named \"Missing\".\n", isError: true)
        check(!schemeMissing.isSuccess && !schemeMissing.skipped && schemeMissing.failureKind == .infrastructure && schemeMissing.summary.contains("scheme was not found") && schemeMissing.summary.contains("No code changes were sent to the AI"), "scheme-not-found is classified as infrastructure and never sent to the AI for code repair")
        let destinationMissing = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "Terminal output (xcodebuild):\nExit code: 70\nxcodebuild: error: Unable to find a destination matching the provided destination specifier\n", isError: true)
        check(destinationMissing.failureKind == .infrastructure && destinationMissing.summary.contains("destination is available"), "destination-unavailable build setup failures are classified as infrastructure")
        let timedOutBuild = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "Terminal output (xcodebuild):\nTimed out after 300s — the terminal session was restarted.\n", isError: true, terminalFailure: .timedOut)
        check(timedOutBuild.failureKind == .infrastructure && !timedOutBuild.skipped && timedOutBuild.summary.contains("timed out"), "structured xcodebuild timeout is an infrastructure failure, not an AI code repair request")
        let noXcode = AgentTerminalVerification.parseBuildResult(command: "xcodebuild", folder: root, scheme: "Demo", rawText: "xcode-select: error: tool 'xcodebuild' requires Xcode\n", isError: true)
        check(noXcode.failureKind == .infrastructure && noXcode.summary.contains("Xcode or xcodebuild is not available"), "missing Xcode selection is classified as infrastructure")

        let skippedNoProject = await AgentTerminalVerification.runBuildCheck(folder: missingRoot)
        check(skippedNoProject.isSuccess && skippedNoProject.skipped && skippedNoProject.summary.lowercased().contains("no .xcodeproj"), "running a build check without an Xcode project skips gracefully")
        let resolvedCommand = await AgentTerminalVerification.resolvedBuildCommand(folder: root, scheme: nil)
        check(resolvedCommand?.scheme == "Demo" && resolvedCommand?.containerName == "Demo.xcodeproj", "resolved build command falls back cleanly when a dummy project has no listable schemes")

        // Untrusted project: denial blocks terminal use and the build check is skipped cleanly.
        AgentTerminalSettings.untrust(folder: root)
        AgentTerminalSettings.setEnabled(true)
        let denyRecorder = ApprovalRecorder([.deny, .deny])
        let deniedSession = AgentTerminalSession(rootURL: root, approval: { request in denyRecorder.next(request) })
        let deniedTool = await deniedSession.execute(AgentToolCall(id: "p5-deny", name: "terminal", arguments: "{\"command\":\"echo should-not-run\"}"))
        deniedSession.close()
        check(deniedTool.isError && deniedTool.terminalFailure == .trustNotGranted && denyRecorder.requests.first?.alwaysAllowTitle == "Trust This Folder", "an untrusted project returns a structured folder-trust denial instead of only output text")
        let deniedRun = await AgentTerminalVerification.runBuildCheck(folder: root, scheme: "Demo", approval: { request in denyRecorder.next(request) }, onOutput: { _ in })
        check(deniedRun.isSuccess && deniedRun.skipped && denyRecorder.count == 2 && denyRecorder.requests.last?.alwaysAllowTitle == "Trust This Folder", "build check in an untrusted project asks folder trust and reports skipped when denied without running Xcode")
        AgentTerminalSettings.trust(folder: root)

        // Large edit batching: every changed file is covered, not just the first 24.
        let manyRoot = fm.temporaryDirectory.appendingPathComponent("iosba-verify-many-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: manyRoot.appendingPathComponent("App"), withIntermediateDirectories: true)
        defer {
            AgentTerminalTranscriptHistory.clear(folder: manyRoot)
            AgentTerminalSettings.untrust(folder: manyRoot)
            try? fm.removeItem(at: manyRoot)
        }
        var manyPaths: [String] = []
        for index in 0..<26 {
            let path = "App/File\(index).swift"
            try "import Foundation\nlet value\(index) = \(index)\n".write(to: manyRoot.appendingPathComponent(path), atomically: true, encoding: .utf8)
            manyPaths.append(path)
        }
        let listed = AgentTerminalVerification.relativeSwiftFiles(manyPaths, in: manyRoot)
        let batches = AgentTerminalVerification.syntaxBatches(listed)
        check(listed.count == 26 && batches.count == 2 && batches[0].count == 24 && batches[1].count == 2, "more than 24 Swift files are split into batches instead of silently truncated")
        AgentTerminalSettings.trust(folder: manyRoot)
        let (manyResult, manyEventOK) = await Task { @MainActor in
            let transcript = AgentTerminalTranscript()
            transcript.bind(to: manyRoot)
            let result = await AgentTerminalVerification.run(folder: manyRoot, files: manyPaths, transcript: transcript)
            let finished = transcript.events.filter { $0.kind == .commandFinished }.count
            return (result, finished == 2)
        }.value
        check(manyResult.isSuccess && manyResult.files.count == 26 && manyResult.summary.contains("26 Swift files") && manyEventOK, "syntax verification checks all 26 files in two batches and records both in the transcript")
    } catch {
        check(false, "build check fixture error: \(error)")
    }

}

func testsharedAgentVerificationWorkflowOrchestration() async {
    // MARK: Shared AgentVerificationWorkflow orchestration
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-workflow-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        try "import Foundation\nlet value = 1\n".write(to: root.appendingPathComponent("App/ContentView.swift"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: root) }
        let sourceFile = AgentFile(path: "App/ContentView.swift", contents: "import Foundation\nlet value = 1\n")
        let project = AdaptableProject(
            originURL: root,
            folder: root,
            xcodeProject: nil,
            sourceRoot: root,
            name: "WorkflowDemo",
            organization: "com.example",
            minimum: "18.0",
            version: "1.0.0",
            devices: .phone,
            bundleID: "com.example.WorkflowDemo",
            swiftFiles: [sourceFile],
            hasTestTarget: false,
            iconURL: nil,
            projectFileURL: root.appendingPathComponent("WorkflowDemo.iosproject")
        )
        let syntaxOK = AgentVerificationResult(command: "swiftc -parse", files: ["App/ContentView.swift"], output: "swiftc -parse succeeded", isSuccess: true, errorCount: 0, stage: .syntax)
        let syntaxBad = AgentVerificationResult(command: "swiftc -parse", files: ["App/ContentView.swift"], output: "App/ContentView.swift:1:1: error: broken", isSuccess: false, errorCount: 1, stage: .syntax, failureKind: .syntax)
        let buildOK = AgentVerificationResult(command: "xcodebuild build", files: [], output: "Exit code: 0", isSuccess: true, errorCount: 0, stage: .build, diagnostics: [], scheme: "WorkflowDemo")
        let buildInfrastructure = AgentVerificationResult(command: "xcodebuild build", files: [], output: "xcodebuild: error: The project does not contain a scheme named \"Missing\".\nExit code: 65", isSuccess: false, errorCount: 0, stage: .build, failureKind: .infrastructure, infrastructureReason: "the selected Xcode scheme was not found")
        let appliedResult = AdaptApplyResult(changedFiles: ["App/ContentView.swift"], backupFolder: root.appendingPathComponent("backup"), iconReplaced: false, xcodegenRan: true, version: "1.0.1", previousVersion: "1.0.0", versionBump: .patch)

        let workflowResults = try await Task { @MainActor in
            var outputs: [String] = []
            var activities: [String] = []
            var repairCalls = 0
            var applyCalls = 0
            var repairApplied = 0
            var successConfig = AgentVerificationWorkflow.Configuration(
                folder: root, originURL: root, scheme: "WorkflowDemo", initialTargets: ["App/ContentView.swift"], emptyTargetsMessage: "empty", transcript: nil,
                onOutput: { outputs.append($0) }, onActivity: { activities.append($0) }, repairTargetLabel: nil,
                repairUnavailableMessage: { _ in nil },
                repairFiles: { _, _, _ in repairCalls += 1; return [sourceFile] },
                onRepairApplied: { _, _, _ in repairApplied += 1 },
                approval: nil,
                verifySyntax: { _, _ in syntaxOK }, verifyBuild: { _, _ in buildOK },
                loadProject: { _ in project }, applyFiles: { _, _ in appliedResult }, reloadProject: { _ in project }
            )
            let success = try await AgentVerificationWorkflow.run(successConfig)
            let successRepairCalls = repairCalls
            let successOutputs = outputs
            let successActivities = activities

            outputs = []; activities = []
            var infraRepairCalls = 0
            let infraConfig = AgentVerificationWorkflow.Configuration(
                folder: root, originURL: root, scheme: "WorkflowDemo", initialTargets: ["App/ContentView.swift"], emptyTargetsMessage: "empty", transcript: nil,
                onOutput: { outputs.append($0) }, onActivity: { activities.append($0) }, repairTargetLabel: nil,
                repairUnavailableMessage: { _ in nil },
                repairFiles: { _, _, _ in infraRepairCalls += 1; return [sourceFile] },
                onRepairApplied: { _, _, _ in },
                approval: nil,
                verifySyntax: { _, _ in syntaxOK }, verifyBuild: { _, _ in buildInfrastructure },
                loadProject: { _ in project }, applyFiles: { _, _ in appliedResult }, reloadProject: { _ in project }
            )
            let infra = try await AgentVerificationWorkflow.run(infraConfig)
            let infraCalls = infraRepairCalls

            outputs = []; activities = []
            var repairSyntaxCalls = 0
            var repairBuildCalls = 0
            var repairRunCalls = 0
            var repairApplyCalls = 0
            var repairedAppliedCount = 0
            var lastRepairDestination = ""
            var syntaxSequence = [syntaxBad, syntaxOK]
            let repairConfig = AgentVerificationWorkflow.Configuration(
                folder: root, originURL: root, scheme: "WorkflowDemo", initialTargets: ["App/ContentView.swift"], emptyTargetsMessage: "empty", transcript: nil,
                onOutput: { outputs.append($0) }, onActivity: { activities.append($0) }, repairTargetLabel: "Test Provider · test-model",
                repairUnavailableMessage: { _ in nil },
                repairFiles: { _, _, _ in repairRunCalls += 1; return [sourceFile] },
                onRepairApplied: { _, _, _ in repairApplied += 1; repairedAppliedCount += 1 },
                approval: nil,
                verifySyntax: { _, _ in repairSyntaxCalls += 1; return syntaxSequence.removeFirst() },
                verifyBuild: { _, _ in repairBuildCalls += 1; return buildOK },
                loadProject: { _ in project }, applyFiles: { _, _ in repairApplyCalls += 1; return appliedResult }, reloadProject: { _ in project }
            )
            let repaired = try await AgentVerificationWorkflow.run(repairConfig)
            lastRepairDestination = outputs.first(where: { $0.contains("diagnostics — sending") }) ?? ""
            let repairedOutputs = outputs
            let repairedActivities = activities

            outputs = []; activities = []
            var noAIRunCalls = 0
            var noAISyntax = [syntaxBad]
            let noAIConfig = AgentVerificationWorkflow.Configuration(
                folder: root, originURL: root, scheme: "WorkflowDemo", initialTargets: ["App/ContentView.swift"], emptyTargetsMessage: "empty", transcript: nil,
                onOutput: { outputs.append($0) }, onActivity: { activities.append($0) }, repairTargetLabel: nil,
                repairUnavailableMessage: { failure in "Verification found \(failure.stage == .build ? "compiler" : "syntax") errors, but no AI provider is configured for a correction turn." },
                repairFiles: { _, _, _ in noAIRunCalls += 1; return [sourceFile] },
                onRepairApplied: { _, _, _ in },
                approval: nil,
                verifySyntax: { _, _ in noAISyntax.removeFirst() }, verifyBuild: { _, _ in buildOK },
                loadProject: { _ in project }, applyFiles: { _, _ in appliedResult }, reloadProject: { _ in project }
            )
            let noAI = try await AgentVerificationWorkflow.run(noAIConfig)

            outputs = []; activities = []
            var finalRepairCalls = 0
            var finalApplyCalls = 0
            var finalSyntaxCalls = 0
            let finalConfig = AgentVerificationWorkflow.Configuration(
                folder: root, originURL: root, scheme: "WorkflowDemo", initialTargets: ["App/ContentView.swift"], emptyTargetsMessage: "empty", transcript: nil,
                onOutput: { outputs.append($0) }, onActivity: { activities.append($0) }, repairTargetLabel: nil,
                repairUnavailableMessage: { _ in nil },
                repairFiles: { _, _, _ in finalRepairCalls += 1; return [sourceFile] },
                onRepairApplied: { _, _, _ in },
                approval: nil,
                verifySyntax: { _, _ in finalSyntaxCalls += 1; return syntaxBad }, verifyBuild: { _, _ in buildOK },
                loadProject: { _ in project }, applyFiles: { _, _ in finalApplyCalls += 1; return appliedResult }, reloadProject: { _ in project }
            )
            let finalFailure = try await AgentVerificationWorkflow.run(finalConfig)

            return (
                success, successRepairCalls, successOutputs, successActivities,
                infra, infraCalls,
                repaired, repairSyntaxCalls, repairBuildCalls, repairRunCalls, repairApplyCalls, repairedAppliedCount, repairedOutputs, repairedActivities, lastRepairDestination,
                noAI, noAIRunCalls,
                finalFailure, finalRepairCalls, finalApplyCalls, finalSyntaxCalls,
                repairCalls, repairApplied
            )
        }.value

        check(workflowResults.0.isSuccess && workflowResults.0.message.contains("Syntax verification passed") && workflowResults.0.message.contains("Build verification passed") && workflowResults.1 == 0, "shared workflow reports syntax and build success without calling repair")
        check(workflowResults.2.contains { $0.contains("Syntax check passed — starting the full build check") } && workflowResults.3.contains { $0.contains("Running full build check with xcodebuild…") }, "shared workflow logs stage output and activity updates for both screens")
        check(!workflowResults.4.isSuccess && workflowResults.5 == 0 && workflowResults.4.message.contains("scheme was not found") && workflowResults.4.statusMessage == "Verification could not run — the selected Xcode scheme was not found.", "shared workflow stops on infrastructure failures without AI repair and returns a setup status")
        check(workflowResults.6.isSuccess && workflowResults.7 == 2 && workflowResults.8 == 1 && workflowResults.9 == 1 && workflowResults.10 == 1 && workflowResults.11 == 1, "shared workflow runs syntax failure → one repair → apply → re-verify success")
        check(workflowResults.14.contains("sending them to Test Provider · test-model"), "shared workflow uses the Builder provider label for repair output while New Project can keep the generic label")
        check(workflowResults.12.contains { $0.contains("AI verification correction applied") } && workflowResults.12.contains { $0.contains("Backup before verification correction") } && workflowResults.13.contains("Re-verifying corrected Swift files with Terminal…"), "shared workflow logs repair apply/backup and re-verify activity")
        check(!workflowResults.15.isSuccess && workflowResults.16 == 0 && workflowResults.15.message.contains("no AI provider is configured") && workflowResults.15.statusMessage.contains("configure an AI provider"), "shared workflow returns the provider-configuration failure without calling repair")
        check(!workflowResults.17.isSuccess && workflowResults.18 == 1 && workflowResults.19 == 1 && workflowResults.20 == 2 && workflowResults.17.message.contains("after one AI correction turn") && workflowResults.17.statusMessage == "Verification still reports syntax errors.", "shared workflow performs at most one repair turn and reports a final syntax failure")
    } catch {
        check(false, "shared verification workflow test fixture error: \(error)")
    }

}

func testsavedTranscriptRetentionAndClearAll() async {
    // MARK: Saved transcript retention and Clear All
    do {
        let base = fm.temporaryDirectory.appendingPathComponent("iosba-retention-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        defer {
            AgentTerminalTranscriptHistory.clearAll()
            try? fm.removeItem(at: base)
        }
        for index in 0..<(AgentTerminalTranscriptHistory.maxSavedFolders + 4) {
            let folder = base.appendingPathComponent("Project\(index)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            AgentTerminalTranscriptHistory.save([AgentTerminalEvent(kind: .info, title: "Run \(index)", folder: folder.path)], folder: folder)
        }
        check(AgentTerminalTranscriptHistory.savedCount() == AgentTerminalTranscriptHistory.maxSavedFolders, "saved transcript retention keeps only the 20 most recent project transcripts")
        let future = Date().addingTimeInterval(AgentTerminalTranscriptHistory.retentionInterval + 120)
        AgentTerminalTranscriptHistory.enforceRetention(keepingKey: nil, now: future)
        check(AgentTerminalTranscriptHistory.savedCount() == 0, "saved transcript retention prunes transcripts older than 30 days")
        let freshFolder = base.appendingPathComponent("Fresh", isDirectory: true)
        try fm.createDirectory(at: freshFolder, withIntermediateDirectories: true)
        AgentTerminalTranscriptHistory.save([AgentTerminalEvent(kind: .info, title: "Fresh run", folder: freshFolder.path)], folder: freshFolder)
        AgentTerminalTranscriptHistory.clearAll()
        check(AgentTerminalTranscriptHistory.savedCount() == 0, "Clear All Saved Transcripts removes every project transcript")
    } catch {
        check(false, "saved transcript retention test fixture error: \(error)")
    }

}

func testsimulatorQuickActionsEventsPlanStoreAndAIUIVerification() async {
    // MARK: Simulator quick actions, events, plan store and AI UI verification
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-simevents-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        defer {
            AgentPlanStore.clear(folder: root)
            try? fm.removeItem(at: root)
        }
        try """
        name: EventDemo
        options:
          bundleIdPrefix: com.example
        targets:
          EventDemo:
            type: application
            platform: iOS
            info:
              properties:
                CFBundleURLSchemes:
                  - eventdemo
        """.write(to: root.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>com.apple.developer.associated-domains</key>
          <array>
            <string>applinks:example.com</string>
            <string>webcredentials:example.com</string>
            <string>applinks:www.example.com</string>
          </array>
        </dict>
        </plist>
        """.write(to: root.appendingPathComponent("EventDemo.entitlements"), atomically: true, encoding: .utf8)

        check(SimulatorQuickActions.associatedDomains(inProjectFolder: root) == ["example.com", "www.example.com"], "associated domains are detected from entitlements for Simulator event suggestions")
        check(SimulatorQuickActions.customURLSchemes(inProjectFolder: root) == ["eventdemo"], "custom URL schemes are detected from project.yml for deep-link suggestions")
        check(SimulatorQuickActions.suggestedEventURL(projectFolder: root, bundleID: "com.example.EventDemo") == "eventdemo://", "suggested event URL prefers a custom scheme, then associated domain, then app name")

        let payload = try SimulatorQuickActions.pushPayload(title: "Hi", body: "Welcome", badge: 3, customJSON: "{\"route\":\"home\",\"unread\":2}")
        let aps = payload["aps"] as? [String: Any]
        let alert = aps?["alert"] as? [String: Any]
        check(alert?["title"] as? String == "Hi" && alert?["body"] as? String == "Welcome" && aps?["badge"] as? Int == 3 && aps?["sound"] as? String == "default" && payload["route"] as? String == "home" && payload["unread"] as? Int == 2, "push payload merges title/body/badge with custom top-level JSON fields")
        var rejectedEmpty = false
        do { _ = try SimulatorQuickActions.pushPayload(title: " ", body: "") } catch { rejectedEmpty = true }
        check(rejectedEmpty, "push payload requires a title or body")
        var rejectedAPS = false
        do { _ = try SimulatorQuickActions.pushPayload(title: "Hi", body: "Body", customJSON: "{\"aps\":{}}") } catch { rejectedAPS = true }
        check(rejectedAPS, "push payload refuses a custom aps object")
        var rejectedJSON = false
        do { _ = try SimulatorQuickActions.pushPayload(title: "Hi", body: "Body", customJSON: "[1,2]") } catch { rejectedJSON = true }
        check(rejectedJSON, "push payload rejects non-object custom JSON")
        let validDeepLink = try SimulatorQuickActions.validateEventURL("myapp://home?tab=1")
        let validUniversalLink = try SimulatorQuickActions.validateEventURL("https://example.com/path")
        check(validDeepLink == "myapp://home?tab=1" && validUniversalLink == "https://example.com/path", "Simulator event URL validation accepts deep links and Universal Links")
        var rejectedURL = false
        do { _ = try SimulatorQuickActions.validateEventURL("not a url") } catch { rejectedURL = true }
        check(rejectedURL, "Simulator event URL validation rejects malformed URLs")
        var rejectedNoScheme = false
        do { _ = try SimulatorQuickActions.validateEventURL("example.com/path") } catch { rejectedNoScheme = true }
        check(rejectedNoScheme, "Simulator event URL validation requires a URL scheme")

        AgentPlanStore.save(["Home screen with greeting", "Counter button with taps"], folder: root)
        check(AgentPlanStore.load(folder: root) == ["Home screen with greeting", "Counter button with taps"], "AI plan store persists the latest <plan> per project in SQLite")
        AgentPlanStore.clear(folder: root)
        check(AgentPlanStore.load(folder: root).isEmpty, "AI plan store can be cleared")

        let passReport = SimulatorUIVerification.parseReport("VERDICT: PASS\nSUMMARY: Home screen and counter are visible.\nISSUES:\n- none", snapshotText: "snapshot", screenshotURL: nil)
        check(passReport.passed && passReport.summary.contains("Home screen") && passReport.issues.isEmpty, "UI verification report parser recognizes PASS and omits the none issue")
        let failReport = SimulatorUIVerification.parseReport("VERDICT: FAIL\nSUMMARY: Blank screen.\nISSUES:\n- No controls visible\n- Crash report detected", snapshotText: "snapshot", screenshotURL: nil)
        check(!failReport.passed && failReport.summary == "Blank screen." && failReport.issues == ["No controls visible", "Crash report detected"], "UI verification report parser extracts FAIL summary and issue bullets")
        let rawReport = SimulatorUIVerification.parseReport("Unexpected response without a verdict", snapshotText: "snapshot", screenshotURL: nil)
        check(!rawReport.passed && !rawReport.issues.isEmpty, "unparseable UI verification responses default to a conservative failure with details")

        let numbered = SimulatorUIVerification.numbered(elements: [
            .init(text: "Bottom", x: 0.2, y: 0.1, confidence: 0.9),
            .init(text: "Top Left", x: 0.1, y: 0.9, confidence: 0.9),
            .init(text: "Top Right", x: 0.7, y: 0.9, confidence: 0.9)
        ])
        check(numbered.count == 3 && numbered[0].contains("Top Left") && numbered[1].contains("Top Right") && numbered[2].contains("Bottom"), "UI snapshot numbers visible elements in reading order")

        let screenshot = URL(fileURLWithPath: "docs/screenshots/main.png")
        if fm.fileExists(atPath: screenshot.path) {
            let recognized = try SimulatorUIVerification.recognizeText(in: screenshot)
            let text = recognized.map(\.text).joined(separator: " ")
            check(!recognized.isEmpty && text.localizedCaseInsensitiveContains("Build"), "Vision OCR extracts visible text from a Simulator-like screenshot for the compact UI snapshot")
        }

        // Fake built .app bundle lookup used by Reset App.
        let runFolder = root.appendingPathComponent("out/Build-test", isDirectory: true)
        let appURL = runFolder.appendingPathComponent("EventDemo.app", isDirectory: true)
        try fm.createDirectory(at: appURL, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.example.EventDemo", "CFBundleExecutable": "EventDemo"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: appURL.appendingPathComponent("Info.plist"))
        check(SimulatorQuickActions.appBundleURL(inBuildFolder: runFolder, bundleID: "com.example.EventDemo")?.standardizedFileURL == appURL.standardizedFileURL, "Reset App locates the built .app bundle matching the installed bundle ID")
        check(SimulatorQuickActions.appBundleURL(inBuildFolder: runFolder, bundleID: "com.example.Other") == nil, "Reset App does not select an unrelated app bundle")
    } catch {
        check(false, "simulator event/UI verification test fixture error: \(error)")
    }

}

func testsecretRedactionVerificationSettingsCacheSimulatorPresetsAn() async {
    // MARK: Secret redaction, verification settings/cache, simulator presets and App Store listing upload

    // 1. Secret redaction
    do {
        let pemHeader = AppStoreConnectCredentials.pemBeginMarker
        let pemFooter = AppStoreConnectCredentials.pemEndMarker
        let placeholderKeyBody = ["PLACEHOLDER", "KEY", "BODY", "ONLY"].joined(separator: "-")
        let pem = pemHeader + "\n" + placeholderKeyBody + "\n" + pemFooter
        let bearerValue = ["super", "secret", "token", "12345"].joined(separator: "-")
        let openAIValue = ["sk", "proj", "abcdefghijklmnopqrstuvwxyz123456"].joined(separator: "-")
        let passwordValue = "hunter" + "2"
        let githubValue = "ghp_" + String(repeating: "a", count: 36)
        let jwtValue = ["eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiIxMjM0NTY3ODkwIn0", "abcdefghijklmnop"].joined(separator: ".")
        let knownSecret = ["known", "secret", "value"].joined(separator: "-")
        let raw = """
        Authorization: Bearer \(bearerValue)
        OPENAI_API_KEY=\(openAIValue)
        password = "\(passwordValue)"
        github \(githubValue)
        url https://user:pass@example.com/path
        jwt \(jwtValue)
        \(knownSecret)
        \(pem)
        """
        let redacted = SecretRedactor.redact(raw, extraSecrets: [knownSecret])
        check(!redacted.contains(bearerValue) && redacted.contains("Authorization: Bearer [REDACTED]"), "secret redactor scrubs Bearer authorization tokens while keeping the header")
        check(!redacted.contains(openAIValue) && redacted.contains("[REDACTED]"), "secret redactor scrubs OpenAI-style API keys")
        check(!redacted.contains(passwordValue) && redacted.contains("password = \"[REDACTED]\""), "secret redactor scrubs quoted password/key assignments")
        check(!redacted.contains(githubValue), "secret redactor scrubs GitHub tokens")
        check(!redacted.contains("pass@example.com") && redacted.contains("https://user:[REDACTED]@example.com/path"), "secret redactor scrubs credentials embedded in URLs")
        check(!redacted.contains("eyJhbGciOiJIUzI1NiJ9") && !redacted.contains(placeholderKeyBody) && !redacted.contains(pemHeader), "secret redactor scrubs JWTs and PEM private key blocks")
        check(!redacted.contains(knownSecret), "secret redactor scrubs caller-supplied known token values")
        let eventBearer = ["event", "secret", "token"].joined(separator: "-")
        let eventAPIKey = ["event", "api", "key", "value"].joined(separator: "-")
        let eventToken = ["sk", "ant", "abcdefghijklmnopqrstuvwxyz123456"].joined(separator: "-")
        let event = AgentTerminalEvent(kind: .commandFinished, title: "curl", command: "curl -H 'Authorization: Bearer \(eventBearer)'", detail: "api_key=\(eventAPIKey)", output: "token \(eventToken)")
        let safeEvent = SecretRedactor.redact(event)
        check(!safeEvent.command!.contains(eventBearer) && !safeEvent.detail!.contains(eventAPIKey) && !safeEvent.output!.contains(eventToken), "secret redactor redacts all transcript event text fields")
        check(safeEvent.id == event.id && safeEvent.kind == event.kind && safeEvent.exitCode == event.exitCode, "secret redactor preserves transcript event identity and metadata")
    } catch {
        check(false, "secret redaction test error: \(error)")
    }

    // 4. Verification settings and cache management
    do {
        AgentVerificationSettings.reset()
        check(AgentVerificationSettings.isSyntaxEnabled() && AgentVerificationSettings.isBuildEnabled() && AgentVerificationSettings.buildTimeout() == 300, "verification settings default to both stages on with a 300 second build timeout")
        AgentVerificationSettings.setSyntaxEnabled(false)
        AgentVerificationSettings.setBuildEnabled(false)
        AgentVerificationSettings.setBuildTimeout(15)
        check(!AgentVerificationSettings.isSyntaxEnabled() && !AgentVerificationSettings.isBuildEnabled(), "verification stage toggles persist in SQLite")
        check(AgentVerificationSettings.buildTimeout() == 60, "verification build timeout clamps values below the 60 second minimum")
        AgentVerificationSettings.setBuildTimeout(99999)
        check(AgentVerificationSettings.buildTimeout() == 1200, "verification build timeout clamps values above the 1200 second maximum")
        AgentVerificationSettings.setBuildTimeout(600)
        check(AgentVerificationSettings.buildTimeout() == 600, "verification build timeout persists a valid value")
        AgentVerificationSettings.reset()
        check(AgentVerificationSettings.isSyntaxEnabled() && AgentVerificationSettings.isBuildEnabled() && AgentVerificationSettings.buildTimeout() == 300, "verification settings reset restores defaults")

        let cacheRoot = fm.temporaryDirectory.appendingPathComponent("iosba-verify-cache-\(UUID().uuidString)", isDirectory: true)
        let entryA = cacheRoot.appendingPathComponent("project-a", isDirectory: true)
        let entryB = cacheRoot.appendingPathComponent("project-b", isDirectory: true)
        try fm.createDirectory(at: entryA, withIntermediateDirectories: true)
        try fm.createDirectory(at: entryB, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 2_000).write(to: entryA.appendingPathComponent("cache.bin"))
        try Data(repeating: 0x42, count: 4_000).write(to: entryB.appendingPathComponent("cache.bin"))
        defer { try? fm.removeItem(at: cacheRoot) }
        let entries = AgentVerificationCache.entries(root: cacheRoot)
        let total = AgentVerificationCache.totalSizeBytes(root: cacheRoot)
        check(entries.count == 2 && total >= 6_000 && AgentVerificationCache.directorySizeBytes(at: entryB) >= 4_000, "verification cache reports per-project entries and directory sizes")
        let clearedA = AgentVerificationCache.clearEntry(at: entryA)
        check(clearedA >= 2_000 && !fm.fileExists(atPath: entryA.path), "verification cache clears one project entry and reports freed bytes")
        check(AgentVerificationCache.clearAll(root: cacheRoot) >= 4_000 && !fm.fileExists(atPath: cacheRoot.path), "verification cache Clear All removes the whole VerifyDerivedData root")

        let verifyRoot = fm.temporaryDirectory.appendingPathComponent("iosba-verify-off-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: verifyRoot, withIntermediateDirectories: true)
        try "struct Demo {}".write(to: verifyRoot.appendingPathComponent("Demo.swift"), atomically: true, encoding: .utf8)
        defer {
            AgentVerificationSettings.reset()
            try? fm.removeItem(at: verifyRoot)
        }
        AgentVerificationSettings.setSyntaxEnabled(false)
        let skippedSyntax = await AgentTerminalVerification.run(folder: verifyRoot, files: ["Demo.swift"])
        check(skippedSyntax.isSuccess && skippedSyntax.skipped && skippedSyntax.output.contains("turned off"), "syntax verification stage can be disabled and reports a skipped success")
        AgentVerificationSettings.setBuildEnabled(false)
        let skippedBuild = await AgentTerminalVerification.runBuildCheck(folder: verifyRoot)
        check(skippedBuild.isSuccess && skippedBuild.skipped && skippedBuild.output.contains("turned off"), "full build verification stage can be disabled and reports a skipped success")
        AgentVerificationSettings.reset()
    } catch {
        check(false, "verification settings/cache test error: \(error)")
    }

    // 5. Saved Simulator event presets and recent history
    do {
        let storeRoot = fm.temporaryDirectory.appendingPathComponent("iosba-sim-presets-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: storeRoot, withIntermediateDirectories: true)
        let otherRoot = fm.temporaryDirectory.appendingPathComponent("iosba-sim-presets-other-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: otherRoot, withIntermediateDirectories: true)
        defer {
            SimulatorEventStore.clearAll(folder: storeRoot)
            SimulatorEventStore.clearAll(folder: otherRoot)
            try? fm.removeItem(at: storeRoot)
            try? fm.removeItem(at: otherRoot)
        }
        let welcome = SimulatorEventPreset(name: "Welcome push", kind: .push, pushTitle: "Welcome", pushBody: "Tap to open home", badge: 2, customJSON: "{\"route\":\"home\"}")
        let profile = SimulatorEventPreset(name: "Profile link", kind: .link, url: "demoapp://profile?id=42")
        var presets = SimulatorEventStore.addPreset(welcome, folder: storeRoot)
        presets = SimulatorEventStore.addPreset(profile, folder: storeRoot)
        check(presets.map(\.name) == ["Profile link", "Welcome push"], "Simulator presets save newest first per project")
        check(SimulatorEventStore.loadPresets(folder: storeRoot) == presets, "Simulator presets round-trip through settings.sqlite3")
        check(SimulatorEventStore.loadPresets(folder: otherRoot).isEmpty, "Simulator presets are isolated per project folder")
        for index in 0..<25 {
            _ = SimulatorEventStore.addPreset(SimulatorEventPreset(name: "Preset \(index)", kind: .link, url: "demo://\(index)"), folder: storeRoot)
        }
        let capped = SimulatorEventStore.loadPresets(folder: storeRoot)
        check(capped.count == SimulatorEventStore.maxPresets, "Simulator presets are capped at the maximum per project")
        let afterDelete = SimulatorEventStore.deletePreset(id: profile.id, folder: storeRoot)
        check(!afterDelete.contains(where: { $0.id == profile.id }), "a Simulator preset can be deleted")
        for index in 0..<15 {
            _ = SimulatorEventStore.recordHistory(SimulatorEventHistoryEntry(kind: .push, summary: "event-\(index)", success: true), folder: storeRoot)
        }
        let history = SimulatorEventStore.loadHistory(folder: storeRoot)
        check(history.count == SimulatorEventStore.maxHistory && history.first?.summary == "event-14", "Simulator event history is newest-first and capped at the maximum")
        _ = SimulatorEventStore.recordHistory(SimulatorEventHistoryEntry(kind: .link, summary: "Authorization: Bearer " + ["history", "secret", "token"].joined(separator: "-"), success: false), folder: storeRoot)
        let safeHistory = SimulatorEventStore.loadHistory(folder: storeRoot)
        check(!safeHistory.first!.summary.contains(["history", "secret", "token"].joined(separator: "-")) && safeHistory.first!.summary.contains("[REDACTED]"), "Simulator event history redacts secrets before display/load")
        SimulatorEventStore.clearHistory(folder: storeRoot)
        check(SimulatorEventStore.loadHistory(folder: storeRoot).isEmpty, "Simulator event history can be cleared")
    } catch {
        check(false, "Simulator event preset/history test error: \(error)")
    }

    // 2. App Store listing package validation, JWT signing and upload requests
    do {
        let packageURL = URL(fileURLWithPath: "docs/app-store", isDirectory: true)
        if fm.fileExists(atPath: packageURL.appendingPathComponent("metadata.json").path) {
            let package = try AppStoreListingPackage.load(from: packageURL)
            check(package.validationIssues.isEmpty, "App Store listing package in docs/app-store passes metadata and asset validation")
            check(package.bundleID == "io.jphsystems.IOSBuildAssistant" && package.locales.count == 2 && package.screenshotFiles.count == 6, "App Store listing package loads bundle ID, locales and screenshot list")

            let badLocale = AppStoreListingLocale(
                name: String(repeating: "x", count: 31),
                subtitle: String(repeating: "y", count: 31),
                promotionalText: String(repeating: "p", count: 171),
                keywords: "has space",
                description: "A description",
                whatsNew: "Notes"
            )
            let badPackage = AppStoreListingPackage(
                rootURL: packageURL,
                bundleID: "",
                primaryLanguage: "fr-FR",
                appStoreIcon: package.appStoreIcon,
                locales: ["en-US": badLocale],
                screenshotFiles: package.screenshotFiles,
                screenshotSize: package.screenshotSize
            )
            let issues = badPackage.validationIssues
            check(issues.contains(where: { $0.contains("bundle_id") }) && issues.contains(where: { $0.contains("name is 31 chars") }) && issues.contains(where: { $0.contains("subtitle is 31 chars") }) && issues.contains(where: { $0.contains("promotional text is 171 chars") }) && issues.contains(where: { $0.contains("keywords contain spaces") }) && issues.contains(where: { $0.contains("Primary language") }), "App Store listing validation enforces Apple character limits, keyword spaces and primary locale")

            let signingKey = P256.Signing.PrivateKey()
            let credentials = AppStoreConnectCredentials(
                issuerID: "12345678-1234-1234-1234-123456789012",
                keyID: "ABCDE12345",
                privateKey: signingKey.pemRepresentation
            )
            let issuedAt = Date(timeIntervalSince1970: 1_700_000_000)
            let jwt = try AppStoreConnectJWT.make(credentials: credentials, now: issuedAt)
            let parts = jwt.split(separator: ".").map(String.init)
            func decodeSegment(_ segment: String) -> Data {
                var base64 = segment.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                while base64.count % 4 != 0 { base64 += "=" }
                return Data(base64Encoded: base64) ?? Data()
            }
            let header = try JSONSerialization.jsonObject(with: decodeSegment(parts[0])) as? [String: Any] ?? [:]
            let payload = try JSONSerialization.jsonObject(with: decodeSegment(parts[1])) as? [String: Any] ?? [:]
            let signature = try P256.Signing.ECDSASignature(rawRepresentation: decodeSegment(parts[2]))
            let signatureValid = signingKey.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8))
            check(parts.count == 3 && header["alg"] as? String == "ES256" && header["kid"] as? String == "ABCDE12345" && header["typ"] as? String == "JWT", "App Store Connect JWT has the ES256 header with the key ID")
            check(payload["iss"] as? String == credentials.issuerID && payload["aud"] as? String == "appstoreconnect-v1" && (payload["exp"] as? Int ?? 0) - (payload["iat"] as? Int ?? 0) == 1200 && payload["iat"] as? Int == 1_700_000_000, "App Store Connect JWT payload has issuer, audience and a 20 minute lifetime")
            check(signatureValid, "App Store Connect JWT signature verifies with the matching P-256 public key")

            let transport = ListingMockTransport()
            let uploader = AppStoreListingUploader(credentials: credentials, transport: transport)
            let summary = try await uploader.upload(package: package)
            check(summary.appID == "app1" && summary.appName == "Demo App" && summary.versionID == "ver1" && summary.versionString == "1.0" && summary.versionState == "PREPARE_FOR_SUBMISSION", "App Store listing uploader finds the app and editable version")
            check(summary.localesUpdated == ["en-US"] && summary.localesCreated == ["nl-NL"], "App Store listing uploader updates existing locales and creates missing locales")
            check(summary.screenshotsDeleted == 2 && summary.screenshotsUploaded == 12, "App Store listing uploader replaces existing screenshots and uploads all screenshots for each locale")
            check(transport.uploadBodies.count == 12 && transport.uploadBodies.allSatisfy { !$0.isEmpty }, "App Store listing uploader transfers screenshot data to the upload URLs")
            let authorizationHeaders = transport.requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }
            check(!authorizationHeaders.isEmpty && authorizationHeaders.allSatisfy { $0.hasPrefix("Bearer ") }, "App Store listing API requests carry the Bearer JWT")
            let patchInfo = transport.requests.first { $0.httpMethod == "PATCH" && $0.url?.path == "/v1/appInfoLocalizations/infoLocEn" }
            let patchBody = patchInfo?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let patchAttrs = ((patchBody["data"] as? [String: Any])?["attributes"] as? [String: Any]) ?? [:]
            check(patchAttrs["name"] as? String == "iOS Build Assistant" && patchAttrs["subtitle"] as? String == "Build iOS apps without Xcode", "App Store listing uploader PATCHes existing app info name and subtitle")
            let createVersion = transport.requests.first { $0.httpMethod == "POST" && $0.url?.path == "/v1/appStoreVersionLocalizations" }
            let createBody = createVersion?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let createAttrs = ((createBody["data"] as? [String: Any])?["attributes"] as? [String: Any]) ?? [:]
            check(createAttrs["locale"] as? String == "nl-NL" && (createAttrs["description"] as? String)?.isEmpty == false && (createAttrs["keywords"] as? String)?.isEmpty == false, "App Store listing uploader POSTs new version localizations with copy fields")
            let commitShots = transport.requests.filter { $0.httpMethod == "PATCH" && ($0.url?.path.hasPrefix("/v1/appScreenshots/") == true) }
            check(commitShots.count == 12, "App Store listing uploader commits every uploaded screenshot")
            let firstCommit = commitShots.first?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let commitAttrs = ((firstCommit["data"] as? [String: Any])?["attributes"] as? [String: Any]) ?? [:]
            let expectedMD5 = Insecure.MD5.hash(data: try Data(contentsOf: package.screenshotURLs()[0])).map { String(format: "%02x", $0) }.joined()
            check(commitAttrs["uploaded"] as? Bool == true && commitAttrs["sourceFileChecksum"] as? String == expectedMD5, "App Store listing uploader commits screenshots with uploaded=true and the MD5 checksum")
            let uploadRequests = transport.requests.filter { $0.url?.host == "upload.example" }
            check(uploadRequests.count == 12 && uploadRequests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil }, "screenshot upload operations do not leak the App Store Connect Bearer token")
        } else {
            check(false, "docs/app-store package is missing for App Store listing tests")
        }
    } catch {
        check(false, "App Store listing uploader test error: \(error)")
    }

}

func testbuildHistoryUIBaselineProjectLibraryPTYAutoFixAttemptsAndL() async {
    // MARK: Build history, UI baseline, project library, PTY, auto-fix attempts and local Foundation Models

    // Build history store
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-build-history-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            BuildHistoryStore.clear(folder: root)
            try? fm.removeItem(at: root)
        }
        let first = BuildHistoryEntry(scheme: "Demo", configuration: "Debug", target: Destination.simulator.rawValue, exportMethod: "Simulator", minimum: "18.0", success: true, durationSeconds: 12.5, outputFolder: root.path, logExcerpt: "Build succeeded Authorization: Bearer " + ["history", "build", "secret"].joined(separator: "-"))
        _ = BuildHistoryStore.add(first, folder: root)
        let second = BuildHistoryEntry(scheme: "Demo", configuration: "Release", target: Destination.simulator.rawValue, exportMethod: "Simulator", minimum: "18.0", success: false, durationSeconds: 20.0, outputFolder: "", logExcerpt: "error: failed")
        _ = BuildHistoryStore.add(second, folder: root)
        let loaded = BuildHistoryStore.load(folder: root)
        check(loaded.count == 2 && loaded.first?.configuration == "Release" && loaded.last?.configuration == "Debug", "build history stores newest builds first per project")
        check(!loaded.last!.logExcerpt.contains(["history", "build", "secret"].joined(separator: "-")) && loaded.last!.logExcerpt.contains("[REDACTED]"), "build history redacts secrets in stored log excerpts")
        check(loaded.last!.durationLabel == "12.5s" && loaded.first!.configurationLabel.contains("Release"), "build history formats duration and configuration labels")
        for index in 0..<35 {
            _ = BuildHistoryStore.add(BuildHistoryEntry(scheme: "Demo", configuration: "Debug", target: "Simulator", exportMethod: "Simulator", minimum: "18.0", success: true, durationSeconds: Double(index), outputFolder: "", logExcerpt: "run \(index)"), folder: root)
        }
        check(BuildHistoryStore.load(folder: root).count == BuildHistoryStore.maxEntries, "build history is capped at the maximum entries per project")
        check(BuildHistoryStore.latest(folder: root)?.logExcerpt == "run 34", "build history latest returns the newest entry")
        BuildHistoryStore.clear(folder: root)
        check(BuildHistoryStore.load(folder: root).isEmpty, "build history can be cleared")
    } catch {
        check(false, "build history test error: \(error)")
    }

    // Simulator UI baseline comparison
    do {
        let mainImage = URL(fileURLWithPath: "docs/screenshots/main.png")
        let themesImage = URL(fileURLWithPath: "docs/screenshots/themes.png")
        if fm.fileExists(atPath: mainImage.path) && fm.fileExists(atPath: themesImage.path) {
            let sigAOptional = SimulatorUIVisualComparison.signature(for: mainImage)
            let sigA2Optional = SimulatorUIVisualComparison.signature(for: mainImage)
            let sigBOptional = SimulatorUIVisualComparison.signature(for: themesImage)
            check(sigAOptional != nil && sigA2Optional != nil && sigBOptional != nil, "UI visual signatures can be computed from PNG screenshots")
            let sigA = sigAOptional ?? Data()
            let sigA2 = sigA2Optional ?? Data()
            let sigB = sigBOptional ?? Data()
            check(sigA.count == SimulatorUIVisualComparison.signatureWidth * SimulatorUIVisualComparison.signatureHeight * 4 && sigA == sigA2, "UI visual signature is a deterministic 64x64 RGBA fingerprint")
            check(SimulatorUIVisualComparison.differenceRatio(sigA, sigA) == 0, "identical UI signatures have zero visual difference")
            let diff = SimulatorUIVisualComparison.differenceRatio(sigA, sigB)
            check(diff > 0.02, "different screenshots produce a positive visual difference ratio (\(diff))")
            let baseline = SimulatorUIBaseline(savedAt: Date(timeIntervalSince1970: 1_700_000_000), signature: sigA, snapshotText: "Home snapshot")
            let regressed = SimulatorUIBaselineStore.compare(signature: sigB, baseline: baseline, threshold: 0.03)
            check(regressed.isRegression && regressed.differenceRatio == diff && regressed.threshold == 0.03, "UI baseline comparison flags screens exceeding the visual regression threshold")
            let unchanged = SimulatorUIBaselineStore.compare(signature: sigA, baseline: baseline)
            check(!unchanged.isRegression && unchanged.differenceRatio == 0, "UI baseline comparison passes unchanged screens")
            let root = fm.temporaryDirectory.appendingPathComponent("iosba-ui-baseline-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer {
                SimulatorUIBaselineStore.clear(folder: root)
                try? fm.removeItem(at: root)
            }
            check(SimulatorUIBaselineStore.save(baseline, folder: root) && SimulatorUIBaselineStore.load(folder: root)?.snapshotText == "Home snapshot", "UI baseline persists per project in settings.sqlite3")
            SimulatorUIBaselineStore.clear(folder: root)
            check(SimulatorUIBaselineStore.load(folder: root) == nil, "UI baseline can be cleared")
        } else {
            check(false, "screenshots missing for UI baseline test")
        }
    } catch {
        check(false, "UI baseline test error: \(error)")
    }

    // Project library metadata, filtering and duplicate
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-library-\(UUID().uuidString)", isDirectory: true)
        let alpha = root.appendingPathComponent("Alpha", isDirectory: true)
        let beta = root.appendingPathComponent("Beta", isDirectory: true)
        try fm.createDirectory(at: alpha, withIntermediateDirectories: true)
        try fm.createDirectory(at: beta, withIntermediateDirectories: true)
        defer {
            for path in [alpha.path, beta.path, alpha.appendingPathComponent("Alpha Copy").path] {
                if let project = ProjectFileStore.project(folderPath: path) {
                    _ = ProjectFileStore.deleteProject(id: project.id, deletingFolder: false)
                    ProjectLibraryStore.removeMetadata(folderPath: path)
                }
            }
            if let metaData = SettingsDatabase.data(forKey: ProjectLibraryStore.storageKey) { _ = metaData }
            SettingsDatabase.remove(forKey: ProjectLibraryStore.storageKey)
            try? fm.removeItem(at: root)
        }
        try "import SwiftUI\nstruct AlphaApp {}\n".write(to: alpha.appendingPathComponent("AlphaApp.swift"), atomically: true, encoding: .utf8)
        try "name: Alpha\ntargets:\n  Alpha:\n    type: application\n    platform: iOS\n".write(to: alpha.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try "import SwiftUI\nstruct BetaApp {}\n".write(to: beta.appendingPathComponent("BetaApp.swift"), atomically: true, encoding: .utf8)
        let savedAlpha = try ProjectFileStore.saveProject(folder: alpha, name: "Alpha App", bundleID: "com.example.alpha", version: "1.0")
        let savedBeta = try ProjectFileStore.saveProject(folder: beta, name: "Beta Game", bundleID: "com.example.beta", version: "2.0")
        ProjectLibraryStore.setTags(["client", "game"], folderPath: savedAlpha.project.folderPath)
        ProjectLibraryStore.setPinned(true, folderPath: savedBeta.project.folderPath)
        ProjectLibraryStore.setArchived(true, folderPath: savedAlpha.project.folderPath)
        ProjectLibraryStore.markOpened(folderPath: savedBeta.project.folderPath, at: Date(timeIntervalSince1970: 1_800_000_000))
        let projects = ProjectFileStore.projects()
        check(ProjectLibraryStore.metadata(for: savedAlpha.project).tags == ["client", "game"] && ProjectLibraryStore.metadata(for: savedBeta.project).pinned, "project library stores tags and pinning per project")
        let active = ProjectLibraryStore.filtered(projects, search: "", showArchived: false)
        check(active.contains(where: { $0.id == savedBeta.project.id }) && !active.contains(where: { $0.id == savedAlpha.project.id }), "project library hides archived projects unless requested")
        check(ProjectLibraryStore.filtered(projects, search: "", showArchived: true).contains(where: { $0.id == savedAlpha.project.id }), "project library shows archived projects when requested")
        check(ProjectLibraryStore.filtered(projects, search: "client", showArchived: true).map(\.id) == [savedAlpha.project.id], "project library search matches tags")
        check(ProjectLibraryStore.filtered(projects, search: "alpha", showArchived: true).map(\.id) == [savedAlpha.project.id], "project library search matches project names")
        check(ProjectLibraryStore.filtered(projects, search: "", showArchived: true, tags: ["client"]).map(\.id) == [savedAlpha.project.id], "project library filters by tag")
        let sorted = ProjectLibraryStore.filtered(projects, search: "", showArchived: true)
        check(sorted.first?.id == savedBeta.project.id, "pinned projects sort before unpinned projects")
        check(ProjectLibraryStore.allTags(projects).contains("client") && ProjectLibraryStore.allTags(projects).contains("game"), "project library lists all tags")
        let duplicate = try ProjectLibraryStore.duplicateProject(savedAlpha.project)
        check(duplicate.project.id != savedAlpha.project.id && duplicate.project.name.contains("Alpha App Copy") && fm.fileExists(atPath: duplicate.project.folderURL.appendingPathComponent("AlphaApp.swift").path), "project library duplicates a project from SQLite into a new folder")
        check(ProjectLibraryStore.metadata(for: duplicate.project).tags.contains("copy") && !ProjectLibraryStore.metadata(for: duplicate.project).archived, "duplicated project receives copied tags and starts unarchived/unpinned")
        _ = ProjectFileStore.deleteProject(id: duplicate.project.id, deletingFolder: false)
        ProjectLibraryStore.removeMetadata(folderPath: duplicate.project.folderPath)
    } catch {
        check(false, "project library test error: \(error)")
    }

    // Interactive PTY session smoke test
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-pty-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let collector = LogCollector()
        let pty = try AgentTerminalPTYSession(folder: root) { chunk in collector.append(chunk) }
        defer { pty.stop() }
        check(pty.isRunning, "interactive PTY session starts a shell process")
        try await Task.sleep(nanoseconds: 300_000_000)
        check(pty.write("printf 'pty-shell-ready\\n'"), "interactive PTY accepts command input")
        var sawOutput = false
        for _ in 0..<30 {
            if collector.joined().contains("pty-shell-ready") { sawOutput = true; break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        check(sawOutput, "interactive PTY streams shell output over the pseudo-terminal")
        collector.append("Authorization: Bearer " + ["pty", "secret", "token"].joined(separator: "-"))
        check(!SecretRedactor.redactAppText(collector.joined()).contains(["pty", "secret", "token"].joined(separator: "-")), "PTY output is secret-redacted before display")
        pty.stop()
        check(!pty.isRunning, "interactive PTY stop terminates the shell session")
    } catch {
        check(false, "interactive PTY test error: \(error)")
    }

    // Configurable AI repair attempts and local Foundation Models provider
    do {
        AgentVerificationSettings.reset()
        check(AgentVerificationSettings.maxRepairAttempts() == 1, "AI repair attempts default to one correction turn")
        AgentVerificationSettings.setMaxRepairAttempts(2)
        check(AgentVerificationSettings.maxRepairAttempts() == 2, "AI repair attempts persist a value between 1 and 3")
        AgentVerificationSettings.setMaxRepairAttempts(99)
        check(AgentVerificationSettings.maxRepairAttempts() == 3, "AI repair attempts clamp above 3")
        AgentVerificationSettings.setMaxRepairAttempts(-4)
        check(AgentVerificationSettings.maxRepairAttempts() == 1, "AI repair attempts clamp below 1")
        AgentVerificationSettings.reset()
        check(AgentVerificationSettings.maxRepairAttempts() == 1, "resetting verification settings restores one AI repair attempt")
        check(AIProviderKind.appleLocal.apiFormat == .foundationModels && !AIProviderKind.appleLocal.requiresKey && AIProviderKind.appleLocal.defaultModel == "system", "Apple Foundation Models is a keyless local provider with the system model")
        let localSettings = AISettings(provider: .appleLocal, baseURL: "", model: "system")
        check(localSettings.validationError(token: "") == nil, "Apple Foundation Models settings validate without a base URL or API key")
        check(!AppleFoundationModelsProvider.statusDescription.isEmpty, "Apple Foundation Models reports an availability status")
    }

}

func testperProjectMCPAndAgentSkillsActivation() async {
    // MARK: Per-project MCP and Agent Skills activation
    do {
        let base = fm.temporaryDirectory.appendingPathComponent("iosba-project-overrides-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        let folderA = base.appendingPathComponent("Alpha", isDirectory: true)
        let folderB = base.appendingPathComponent("Beta", isDirectory: true)
        try? fm.createDirectory(at: folderA, withIntermediateDirectories: true)
        try? fm.createDirectory(at: folderB, withIntermediateDirectories: true)
        let originalUse = MCPStore.useDuringGeneration
        let originalServers = MCPStore.load()
        defer {
            ProjectAgentOverridesStore.clear(folder: folderA)
            ProjectAgentOverridesStore.clear(folder: folderB)
            try? fm.removeItem(at: base)
            MCPStore.setUseDuringGeneration(originalUse)
            MCPStore.save(originalServers)
        }
        let globalServers = [
            MCPServerConfig(id: "global-on", name: "Global On", url: "https://example.com/on", enabled: true, builtIn: false),
            MCPServerConfig(id: "global-off", name: "Global Off", url: "https://example.com/off", enabled: false, builtIn: false, allowAgentTools: true),
            MCPServerConfig(id: "tool-on", name: "Tool On", url: "https://example.com/tool", enabled: true, builtIn: false, allowAgentTools: true)
        ]
        MCPStore.setUseDuringGeneration(true)
        MCPStore.save(globalServers)
        let overrides = ProjectAgentOverrides(
            mcpEnabled: true,
            mcpServers: ["global-on": false, "global-off": true],
            skills: ["s-on": false, "s-off": true]
        )
        ProjectAgentOverridesStore.save(overrides, folder: folderA)
        check(ProjectAgentOverridesStore.load(folder: folderA) == overrides, "project MCP and skill overrides round-trip in SQLite")
        check(ProjectAgentOverridesStore.load(folder: folderB).isEmpty, "unconfigured project has no MCP or skill overrides")
        check(MCPStore.effectiveUseDuringGeneration(folder: folderA) == true && MCPStore.useDuringGeneration == true, "project master switch overrides the global MCP switch without changing it")
        let effectiveA = overrides.applying(to: globalServers)
        check(effectiveA.first(where: { $0.id == "global-on" })?.enabled == false && effectiveA.first(where: { $0.id == "global-off" })?.enabled == true, "per-project MCP overrides activate globally disabled servers and deactivate globally enabled servers")
        check(MCPStore.load().first(where: { $0.id == "global-on" })?.enabled == true && MCPStore.load().first(where: { $0.id == "global-off" })?.enabled == false, "per-project switches never mutate global MCP server settings")
        let enabledA = MCPStore.effectiveEnabledServers(overrides: overrides, from: globalServers)
        let enabledB = MCPStore.effectiveEnabledServers(folder: folderB, from: globalServers)
        check(enabledA.map(\.id).sorted() == ["global-off", "tool-on"], "project A uses its effective enabled MCP servers")
        check(enabledB.map(\.id).sorted() == ["global-on", "tool-on"], "project B follows the unmodified global MCP servers")
        let eligibleA = MCPAgentToolSession.eligibleServers(projectFolder: folderA)
        let eligibleB = MCPAgentToolSession.eligibleServers(projectFolder: folderB)
        check(eligibleA.map(\.id).sorted() == ["global-off", "tool-on"], "per-project activation includes a globally disabled MCP tool server when enabled for the project")
        check(eligibleB.map(\.id) == ["tool-on"], "per-project activation excludes a globally disabled MCP tool server for other projects")
        var masterOff = overrides
        masterOff.mcpEnabled = false
        ProjectAgentOverridesStore.save(masterOff, folder: folderA)
        check(MCPStore.effectiveUseDuringGeneration(folder: folderA) == false && MCPAgentToolSession.eligibleServers(projectFolder: folderA).isEmpty, "per-project MCP master off disables all project MCP use")
        ProjectAgentOverridesStore.clear(folder: folderA)
        check(ProjectAgentOverridesStore.load(folder: folderA).isEmpty && MCPStore.effectiveUseDuringGeneration(folder: folderA) == true, "clearing project overrides falls back to global MCP settings")
        // Restore overrides for skill checks.
        ProjectAgentOverridesStore.save(overrides, folder: folderA)
        let skills = [
            AgentSkill(id: "s-on", name: "S On", description: "enabled globally", instructions: "a", enabled: true, builtIn: false),
            AgentSkill(id: "s-off", name: "S Off", description: "disabled globally", instructions: "b", enabled: false, builtIn: false),
            AgentSkill(id: "s-neutral", name: "S Neutral", description: "disabled globally no override", instructions: "c", enabled: false, builtIn: false)
        ]
        let skillStore = SkillsStore()
        let projectActive = skillStore.activeSkills(forPrompt: "please update the screen /s-on", from: skills, projectOverrides: overrides)
        check(projectActive.map(\.id) == ["s-off"], "per-project skill overrides activate globally disabled skills and deactivate globally enabled skills, overriding mentions")
        let globalActive = skillStore.activeSkills(forPrompt: "please update the screen /s-neutral", from: skills)
        check(globalActive.map(\.id).sorted() == ["s-neutral", "s-on"], "without project overrides, global enabled skills and explicit mentions keep existing behavior")
        let appliedSkills = overrides.applying(toSkills: skills)
        check(appliedSkills.first(where: { $0.id == "s-on" })?.enabled == false && appliedSkills.first(where: { $0.id == "s-off" })?.enabled == true && appliedSkills.first(where: { $0.id == "s-neutral" })?.enabled == false, "per-project overrides apply only to explicitly overridden skills")
        let filteredExplicit = SkillsStore.applyingProjectOverrides(skills, overrides: overrides)
        check(filteredExplicit.map(\.id) == ["s-off", "s-neutral"], "explicit skill lists drop skills turned off for the project")
        let draft = ProjectDraft(name: "OverrideDraft", organization: "com.example", minimum: "18.0", devices: .universal, destinationPath: base.path, projectAgentOverrides: overrides)
        let decoded = try? ProjectDraft.decode(draft.encoded())
        check(decoded?.projectAgentOverrides == overrides, "project drafts preserve per-project MCP and skill overrides")
        ProjectAgentOverridesStore.copy(from: folderA, to: folderB)
        check(ProjectAgentOverridesStore.load(folder: folderB) == overrides, "duplicating a project copies its MCP and skill overrides")
    }

}

func testdeveloperStyleAutomaticSyntaxRepairAndPromptModelReuse() async {
    // MARK: Developer-style automatic syntax repair and prompt-model reuse
    do {
        let closingIndent = String(repeating: " ", count: 8)
        let underIndented = String(repeating: " ", count: 6) + "second line"
        let brokenSource = [
            "struct SampleView: View {",
            "    var body: some View {",
            "        Text(\"\"\"",
            "        first line",
            underIndented,
            "        \"\"\")",
            "    }",
            "}",
            ""
        ].joined(separator: "\n")
        let originalIssue = await CodingAgent.swiftSyntaxIssue(for: [AgentFile(path: "Views/SampleView.swift", contents: brokenSource)])
        check(originalIssue != nil, "under-indented multiline string literal fails swiftc -parse before developer auto-fix")
        let repaired = CodingAgent.autoRepairSwiftFiles([AgentFile(path: "Views/SampleView.swift", contents: brokenSource)])
        check(!repaired.repairs.isEmpty && repaired.files[0].contents.contains(closingIndent + underIndented), "developer auto-fix indents the multiline string line to the closing delimiter level")
        let repairedIssue = await CodingAgent.swiftSyntaxIssue(for: repaired.files)
        check(repairedIssue == nil, "developer auto-fix makes the generated Swift file pass swiftc -parse")
        if let repairedIssue { print("auto-repair still failed: \(repairedIssue)") }
    }

    do {
        let deepSeekProfile = AIProfile(provider: .deepSeek, baseURL: AIProviderKind.deepSeek.defaultBaseURL, model: "deepseek-flash")
        let preference = PromptModelPreference(provider: AIProviderKind.deepSeek.rawValue, baseURL: "", model: "deepseek-flash")
        let matched = PromptAgentCatalog.defaultChoice(for: preference, profiles: [deepSeekProfile], externalAgents: [])
        check(matched?.profile?.id == deepSeekProfile.id, "Fix with AI resolves the project's last prompt provider and model as its default choice")
        let otherProfile = AIProfile(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-5")
        let mismatch = PromptAgentCatalog.defaultChoice(for: PromptModelPreference(provider: AIProviderKind.openAI.rawValue, baseURL: "", model: "different-model"), profiles: [deepSeekProfile, otherProfile], externalAgents: [])
        check(mismatch == nil, "prompt-model matching does not pick an unrelated model when the saved profile is missing")
        if let customAgent = ExternalAgentStore.makeCustom(name: "Prompt Agent", transport: .cliSubprocess, executableOrURL: "/tmp/mock-cli", arguments: [], modelOverride: "agent-model", workingDirMode: .isolatedTemp, enabled: true) {
            let agentPreference = PromptModelPreference(externalAgentID: customAgent.id, provider: "", baseURL: "", model: "agent-model")
            let agentChoice = PromptAgentCatalog.defaultChoice(for: agentPreference, profiles: [deepSeekProfile], externalAgents: [customAgent])
            check(agentChoice?.externalAgent?.id == customAgent.id, "Fix with AI resolves an External Agent used for the project's last prompt")
            let namePreference = PromptModelPreference(provider: "External Agent · Prompt Agent", baseURL: "", model: "agent-model")
            let nameChoice = PromptAgentCatalog.defaultChoice(for: namePreference, profiles: [deepSeekProfile], externalAgents: [customAgent])
            check(nameChoice?.externalAgent?.id == customAgent.id, "Fix with AI resolves an External Agent from its recorded display name")
        }
    }

}
