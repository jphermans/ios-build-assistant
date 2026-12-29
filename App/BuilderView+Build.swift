import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension BuilderView {
    var buildFailureAssessment: BuildFailureAssessment {
        BuildFailureClassifier.assess(log: log, failureSummary: buildFailureSummary, parsedErrorCount: buildErrors.count)
    }

    var hasFixableBuildFailure: Bool {
        guard failure else { return false }
        let assessment = buildFailureAssessment
        guard assessment.isFixableWithAI else { return false }
        return !buildErrors.isEmpty || !buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var fixWithAIBadge: String {
        if !buildErrors.isEmpty { return "\(buildErrors.count)" }
        return "Log"
    }

    var completionNextText: String {
        if lastBuild?.appStoreIPA != nil {
            return "What next? Upload the IPA to TestFlight for App Store Connect, submit it for review there when ready, change the app with AI, share the update on GitHub, or read the full log below."
        }
        if lastBuild?.hasSimulatorApp == true {
            return "What next? Capture a Simulator screenshot (or send it straight to Edit with AI to refine the visual design), open the app data container, reset the app for a clean run, simulate a push or deep link, or run Verify UI to check the rendered screens against the last AI plan — all in the Build Log header."
        }
        return "What next? Change the app with AI, share the update on GitHub, open the output in Finder, or read the full log below."
    }

    func uploadLastBuildToTestFlight() {
        guard let info = lastBuild, let ipa = info.appStoreIPA ?? info.ipaURL, !uploadingToTestFlight else { return }
        guard info.target != .simulator, info.export == .appStore else { return }
        let credentials = AppStoreConnectTokenStore.load()
        if let problem = credentials.validationError {
            testFlightUploadError = problem
            status = "TestFlight upload needs a valid App Store Connect API key"
            log += "\nTestFlight upload not started: \(problem)\n"
            return
        }
        uploadingToTestFlight = true
        testFlightUploadMessage = nil
        testFlightUploadError = nil
        status = "Uploading to TestFlight…"
        let uploader = tools()
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try uploader.uploadToTestFlight(ipa: ipa, credentials: credentials) }
            DispatchQueue.main.async {
                uploadingToTestFlight = false
                switch outcome {
                case .success:
                    testFlightUploadMessage = "Uploaded to App Store Connect — check TestFlight in a few minutes."
                    status = "Build completed and uploaded to TestFlight"
                case .failure(let error):
                    testFlightUploadError = error.localizedDescription
                    status = "Build completed, but the TestFlight upload failed"
                    log += "\nTestFlight upload failed: \(error.localizedDescription)\n"
                }
            }
        }
    }

    nonisolated func tools(_ cancellation: BuildCancellation? = nil) -> BuildTools {
        var tools = BuildTools(log: { text in DispatchQueue.main.async { log += text } }, stage: { name in DispatchQueue.main.async { status = name } })
        tools.cancellation = cancellation
        return tools
    }

    /// Ready for AI count shown on the Builder header Kanban badge.
    func refreshKanbanReadyCount() {
        guard experiencePolicy.showsKanban, let folder = projectFolderForFramework else {
            kanbanReadyCount = 0
            return
        }
        kanbanReadyCount = KanbanStore.readyCount(projectID: KanbanStore.projectID(for: folder))
    }

    /// Add to Kanban (Advanced): turns a failed build into a high-priority bug
    /// card in Ready for AI, pre-populated with the parsed Swift compiler
    /// diagnostics (or the failure excerpt when no Swift errors were parsed).
    func addBuildFailureToKanban() {
        guard let project, experiencePolicy.showsKanban else { return }
        let folder = project.deletingLastPathComponent()
        let store = KanbanStore(projectId: KanbanStore.projectID(for: folder), load: false)
        let appName = project.deletingPathExtension().lastPathComponent
        let diagnostics: String
        if !buildErrors.isEmpty {
            diagnostics = buildErrors.prefix(20)
                .map { "- \($0.locationLabel): \($0.message)" }
                .joined(separator: "\n")
        } else if !buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            diagnostics = buildFailureExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            diagnostics = buildFailureSummary
        }
        let head: String
        if let first = buildErrors.first {
            head = "\(first.locationLabel): \(first.message)"
        } else if !buildFailureSummary.isEmpty {
            head = buildFailureSummary
        } else {
            head = "build failure"
        }
        let short = head.count > 84 ? String(head.prefix(84)) + "…" : head
        let prompt = """
        Fix the failing build of \(appName).

        Compiler / build diagnostics:
        \(diagnostics.isEmpty ? "(no diagnostics captured — inspect the build log)" : diagnostics)

        Find the root cause, fix only the files that need changing, keep every existing feature and make the Simulator Debug build pass.
        """
        if let task = store.add(title: "Fix build: \(short)", prompt: prompt, column: .readyForAI, priority: .bug) {
            kanbanReadyCount = KanbanStore.readyCount(projectID: store.projectId)
            status = "Added the build failure to the Kanban board — “\(task.title)” is Ready for AI"
        } else {
            status = "Could not add the build failure to the Kanban board"
        }
    }

    /// Returns from a stopped build to the build setup wizard so the user can
    /// change choices and start a new build.
    func returnFromStoppedBuild() {
        withAnimation(.easeInOut(duration: 0.16)) {
            wizardStep = .review
            showingWizard = true
        }
    }

    /// Stops a running build: terminates xcodebuild, cargo, npm and the other
    /// build tools so the pipeline unwinds with a "stopped by the user" result.
    func stopBuild() {
        guard let cancellation = buildCancellation, !cancellation.isCancelled else { return }
        status = "Stopping the build…"
        log += "\n=== Stop requested — terminating the running build tools ===\n"
        cancellation.cancel()
    }

    func requestBuild() {
        if confirmBeforeBuild { confirm = true } else { startBuild() }
    }

    /// Runs the project's unit tests on an iOS Simulator with xcodebuild test
    /// and streams every line into the Build Log. Uses the selected Simulator
    /// when building for Simulator, otherwise the first booted/available one.
    func runTestsOnSimulator() {
        guard let project, !busy, !runningTests else { return }
        let schemeName = scheme
        let preferredUDID = target == .simulator ? device : ""
        runningTests = true
        testSummary = nil
        failure = false
        showingWizard = false
        log += "\n\n=== Unit Tests ===\n"
        status = "Preparing unit tests…"
        DispatchQueue.global(qos: .userInitiated).async {
            var udid = preferredUDID
            if udid.isEmpty {
                let simulators = (try? DeviceManager.loadSimulators()) ?? []
                udid = simulators.first(where: \.isBooted)?.udid ?? simulators.first?.udid ?? ""
            }
            if udid.isEmpty {
                DispatchQueue.main.async {
                    runningTests = false
                    status = "No iOS Simulator is available for unit tests"
                    log += "Cannot run unit tests: no available iOS Simulator was found. Install an iOS Simulator runtime in Xcode › Settings › Components.\n"
                }
                return
            }
            let outcome = Result { try tools().runTests(project: project, scheme: schemeName, simulatorUDID: udid) }
            DispatchQueue.main.async {
                runningTests = false
                switch outcome {
                case .success(let summary):
                    testSummary = summary
                    status = "Unit tests: \(summary.summaryText)"
                case .failure(let error):
                    testSummary = UnitTestRunSummary(total: 0, passed: 0, failed: 0, failures: [])
                    status = "Unit tests failed: \(error.localizedDescription)"
                    log += "\nUnit tests error: \(error.localizedDescription)\n"
                }
            }
        }
    }

    /// Opens Edit with AI prefilled with the failing-test diagnostics so the
    /// agent can repair the test or app code with source + test files loaded.
    func fixFailingTestsWithAI() {
        guard let project, let summary = testSummary, summary.total == 0 || !summary.allPassed else { return }
        let yml = (try? String(contentsOf: project.deletingLastPathComponent().appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? project.deletingLastPathComponent().lastPathComponent
        let testsFolder = UnitTestSupport.testTargetName(for: appName)
        let excerpt = UnitTestSupport.failureExcerpt(from: log)
        let failedNames = summary.failures.isEmpty ? "" : "\nFailing tests: " + summary.failures.map(\.name).joined(separator: ", ")
        let prompt = """
        Fix the failing unit tests in this app (\(summary.summaryText)).\(failedNames)
        Use the test failure diagnostics below together with the project's source and test files to find the root cause. Decide for each failure whether the test expectation or the app code is wrong, then update only the files that need to change so every unit test passes. Preserve all existing app features and behaviour.
        Keep Swift Testing conventions in \(testsFolder)/: import Testing, @testable import \(appName), @Suite, @Test, #expect(...), @MainActor for @MainActor stores, and never use XCTest or @main. Keep the tests deterministic (no network or real timers).

        Test failure diagnostics from xcodebuild test:
        \(excerpt.isEmpty ? "(see the Build Log; no parsed failure excerpt)" : excerpt)
        """
        AppWindows.showAdaptProject(url: project, initialPrompt: prompt, focusPrompt: true)
    }

    func openBuildHistory(for project: URL) {
        let folder = project.deletingLastPathComponent()
        buildHistory = BuildHistoryStore.load(folder: folder)
        showingBuildHistory = true
    }

    func applyBuildHistory(_ entry: BuildHistoryEntry) {
        if schemes.contains(entry.scheme) { scheme = entry.scheme }
        if !entry.configuration.isEmpty { configuration = entry.configuration }
        if !entry.minimum.isEmpty { minimum = entry.minimum }
        if let restored = Destination(rawValue: entry.target) { target = restored }
        if let restoredExport = Export(rawValue: entry.exportMethod) { export = restoredExport }
        status = "Restored build settings from \(entry.date.formatted(date: .abbreviated, time: .shortened))"
    }

    func saveUIBaseline() {
        guard let info = lastBuild, let signature = currentUISnapshotSignature else { return }
        let baseline = SimulatorUIBaseline(
            savedAt: Date(),
            signature: signature,
            snapshotText: currentUISnapshotText ?? ""
        )
        if SimulatorUIBaselineStore.save(baseline, folder: info.projectRoot) {
            uiBaselineComparison = SimulatorUIBaselineComparison(savedAt: baseline.savedAt, differenceRatio: 0, isRegression: false, threshold: SimulatorUIBaselineStore.visualRegressionThreshold)
            appendFixOutput("Saved UI baseline for \(info.appName).")
            log += "\nSaved UI baseline for \(info.appName) (64x64 layout signature stored locally).\n"
        }
    }

    func clearUIBaseline() {
        guard let info = lastBuild else { return }
        SimulatorUIBaselineStore.clear(folder: info.projectRoot)
        uiBaselineComparison = nil
        appendFixOutput("Cleared UI baseline for \(info.appName).")
        log += "\nCleared UI baseline for \(info.appName).\n"
    }

    func startBuild() {
        guard canStart, let project, let output = output ?? defaultOutput else { return }
        showingWizard = false
        let effectiveConfiguration = experiencePolicy.isEasy
            ? (target == .simulator ? "Debug" : "Release")
            : configuration.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveExport: Export = experiencePolicy.isEasy ? .development : export
        let effectiveSigning: Signing = experiencePolicy.isEasy ? .automatic : signing
        var buildRequest = BuildRequest(project: project, scheme: scheme, configuration: effectiveConfiguration, minimum: minimum.trimmingCharacters(in: .whitespacesAndNewlines), target: target, signing: effectiveSigning, team: target == .simulator ? "" : team.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile, exportProfile: exportProfile, export: effectiveExport, installID: allowsInstall && install ? device : nil, output: output)
        buildRequest.extraSigning = experiencePolicy.isAdvanced && target != .simulator && extraSigning
        if experiencePolicy.isAdvanced {
            let advanced = BuildAdvancedSettingsStore.load()
            buildRequest.cleanBeforeBuild = advanced.cleanBeforeBuild
            buildRequest.quietXcodebuild = advanced.quietXcodebuild
            buildRequest.jobs = advanced.jobs
            buildRequest.keepResultBundle = advanced.keepResultBundle
            buildRequest.fastSimulatorBuild = target == .simulator && effectiveConfiguration.lowercased() == "debug" && fastSimulatorDebugBuild
        } else {
            buildRequest.fastSimulatorBuild = false
        }
        let request = buildRequest
        let buildStartedAt = Date()
        let cancellation = BuildCancellation()
        buildCancellation = cancellation
        busy = true; failure = false; result = nil; log = ""; status = "Checking framework requirements and build tools…"
        buildWasStopped = false
        lastBuild = nil; lastSimulatorScreenshotURL = nil; uploadingToTestFlight = false; testFlightUploadMessage = nil; testFlightUploadError = nil; testSummary = nil; uiVerificationReport = nil; uiVerificationError = nil; verifyingUI = false
        buildErrors = []; buildFailureExcerpt = ""; buildFailureSummary = ""; fixOutput = []; fixAppliedSummary = nil; fixError = nil; fixingWithAI = false; fixActivity = nil; fixStartedAt = nil; fixContext = nil
        runDerivedDataBytes = 0
        let buildRoot = request.project.deletingLastPathComponent().standardizedFileURL
        let buildAppName = request.project.deletingPathExtension().lastPathComponent
        let sessionID = BackgroundSessionCenter.shared.begin(kind: .build, title: "Build \(buildAppName) · \(request.configuration)", projectName: buildAppName, projectFolder: buildRoot.path)
        activeBuildSessionID = sessionID
        let frameworkFolder = projectFolderForFramework
        let minimumText = request.minimum
        DispatchQueue.global(qos: .userInitiated).async {
            var request = request
            var detectedFrameworkID: String?
            // The framework pre-flight and the Swift source check run in the
            // background so pressing Build never blocks the window.
            if let folder = frameworkFolder {
                let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
                let appName = UnitTestSupport.projectName(inProjectYML: yml) ?? folder.lastPathComponent
                let stored = ProjectFileStore.project(folder: folder)
                let frameworkID = stored?.frameworkPluginID ?? FrameworkSupport.detectFramework(in: folder, appName: appName)
                detectedFrameworkID = frameworkID
                if let frameworkID {
                    request.frameworkPluginID = frameworkID
                    let report = FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: minimumText)
                    DispatchQueue.main.async {
                        frameworkReportID = frameworkID
                        frameworkReport = report
                    }
                    if !report.ready {
                        let blockedLog = "\n=== Framework pre-flight ===\n\(report.summaryText)\nInstall the missing tools from the Framework panel above or Settings → Frameworks, then build again.\n"
                        DispatchQueue.main.async {
                            busy = false
                            buildCancellation = nil
                            activeBuildSessionID = nil
                            status = "Build blocked — framework requirements are missing"
                            log += blockedLog
                            _ = BuildHistoryStore.add(BuildHistoryEntry(
                                scheme: request.scheme,
                                configuration: request.configuration,
                                target: request.target.rawValue,
                                exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                                minimum: request.minimum,
                                success: false,
                                durationSeconds: Date().timeIntervalSince(buildStartedAt),
                                outputFolder: "",
                                logExcerpt: SecretRedactor.redactAppText("Framework pre-flight blocked the build.\n" + report.summaryText)
                            ), folder: buildRoot)
                            BackgroundSessionCenter.shared.finish(id: sessionID, status: .failed, summary: "Build blocked — framework requirements are missing", outputTail: SecretRedactor.redactAppText(report.summaryText))
                        }
                        return
                    }
                }
            }
            var prunedUnusedFiles: [String] = []
            if detectedFrameworkID != FrameworkSupport.godotID,
               FileManager.default.fileExists(atPath: buildRoot.appendingPathComponent("project.yml").path),
               SetupChecker.xcodegenVersion() != nil {
                let sourceRoot = ProjectAdapter.findSourceRoot(in: buildRoot, appName: buildAppName) ?? buildRoot.appendingPathComponent(buildAppName, isDirectory: true)
                var pruneMessages = ""
                let pruneResult = SwiftSourcePruner.pruneUnusedSwiftFiles(sourceRoot: sourceRoot, projectRoot: buildRoot, appName: buildAppName, log: { line in pruneMessages += line })
                prunedUnusedFiles = pruneResult.removed
                if !pruneMessages.isEmpty {
                    let message = "\n=== Swift source check ===\n" + pruneMessages
                    DispatchQueue.main.async { log += message }
                }
            }
            if !prunedUnusedFiles.isEmpty {
                _ = try? ProjectCreator.regenerateXcodeProject(in: buildRoot, log: { line in DispatchQueue.main.async { log += line + "\n" } })
                _ = try? ProjectFileStore.syncProject(folder: buildRoot)
            }
            let details = Result { try tools(cancellation).build(request) }
            DispatchQueue.main.async {
                busy = false
                buildCancellation = nil
                activeBuildSessionID = nil
                switch details {
                case .success(let folder):
                    result = folder
                    let derived = folder.appendingPathComponent("DerivedData", isDirectory: true)
                    runDerivedDataBytes = AgentVerificationCache.directorySizeBytes(at: derived)
                    buildFailureExcerpt = ""
                    buildFailureSummary = ""
                    let ipa = SimulatorQuickActions.ipaURL(inBuildFolder: folder)
                    let simulatorUDID = request.target == .simulator ? request.installID : nil
                    let simulatorBundle = simulatorUDID != nil ? SimulatorQuickActions.installedBundleIdentifier(inBuildFolder: folder) : nil
                    let projectRoot = request.project.deletingLastPathComponent().standardizedFileURL
                    let appName = request.project.deletingPathExtension().lastPathComponent
                    lastBuild = LastBuildInfo(
                        folder: folder,
                        target: request.target,
                        export: request.export,
                        simulatorUDID: simulatorUDID,
                        bundleID: simulatorBundle,
                        ipaURL: ipa,
                        appStoreIPA: request.export == .appStore && request.target != .simulator ? ipa : nil,
                        projectRoot: projectRoot,
                        appName: appName
                    )
                    status = request.installID == nil ? "Build completed" : "Build completed and installed"
                    BackgroundSessionCenter.shared.finish(id: sessionID, status: .completed, summary: status, outputTail: SecretRedactor.redactAppText(log))
                    AppNotifications.notify(title: "Build completed", body: "\(request.project.deletingPathExtension().lastPathComponent) · \(request.configuration) · \(request.target.rawValue)", identifier: "build-\(sessionID)")
                    AgentLessonStore.captureBuild(projectFolder: buildRoot, projectName: buildAppName, scheme: request.scheme, configuration: request.configuration, target: request.target.rawValue, success: true)
                    _ = BuildHistoryStore.add(BuildHistoryEntry(
                        scheme: request.scheme,
                        configuration: request.configuration,
                        target: request.target.rawValue,
                        exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                        minimum: request.minimum,
                        success: true,
                        durationSeconds: Date().timeIntervalSince(buildStartedAt),
                        outputFolder: folder.path,
                        logExcerpt: SecretRedactor.redactAppText(log)
                    ), folder: projectRoot)
                    if autoOpenOutput { NSWorkspace.shared.open(folder) }
                    if request.target != .simulator, request.export == .appStore, uploadAfterExport, ascConfigured, ipa != nil {
                        uploadLastBuildToTestFlight()
                    }
                    if runTestsAfterBuild, request.target == .simulator, projectHasTests {
                        runTestsOnSimulator()
                    }
                    // After a successful build (and install when requested), return to
                    // the main wizard step so the user can start a new iOS app or
                    // adapt this one. Failures keep the Build Log visible for review.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        guard !busy, !failure, !runningTests, result == folder, !showingWizard else { return }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            wizardStep = .project
                            showingWizard = true
                        }
                    }
                case .failure(let error):
                    if BuildCancellation.isCancellation(error) {
                        result = nil
                        failure = false
                        buildErrors = []
                        buildFailureExcerpt = ""
                        buildFailureSummary = ""
                        fixAppliedSummary = nil
                        status = "Build stopped"
                        buildWasStopped = true
                        log += "\n=== Build stopped by the user ===\n"
                        _ = BuildHistoryStore.add(BuildHistoryEntry(
                            scheme: request.scheme,
                            configuration: request.configuration,
                            target: request.target.rawValue,
                            exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                            minimum: request.minimum,
                            success: false,
                            durationSeconds: Date().timeIntervalSince(buildStartedAt),
                            outputFolder: "",
                            logExcerpt: "Build stopped by the user."
                        ), folder: buildRoot)
                        BackgroundSessionCenter.shared.finish(id: sessionID, status: .cancelled, summary: "Build stopped by the user.", outputTail: SecretRedactor.redactAppText(log))
                        return
                    }
                    _ = BuildHistoryStore.add(BuildHistoryEntry(
                        scheme: request.scheme,
                        configuration: request.configuration,
                        target: request.target.rawValue,
                        exportMethod: request.target == .simulator ? "Simulator" : request.export.rawValue,
                        minimum: request.minimum,
                        success: false,
                        durationSeconds: Date().timeIntervalSince(buildStartedAt),
                        outputFolder: "",
                        logExcerpt: SecretRedactor.redactAppText(log)
                    ), folder: request.project.deletingLastPathComponent())
                    let parsed = BuildCompilerError.parse(log, projectDirectory: project.deletingLastPathComponent())
                    buildErrors = parsed
                    fixAppliedSummary = nil
                    let assessment = BuildFailureClassifier.assess(log: log, failureSummary: error.localizedDescription, parsedErrorCount: parsed.count)
                    let excerpt = parsed.isEmpty && assessment.isFixableWithAI ? BuildCompilerError.failureExcerpt(log) : ""
                    buildFailureExcerpt = excerpt
                    buildFailureSummary = error.localizedDescription
                    setError(error.localizedDescription)
                    if !parsed.isEmpty {
                        status = assessment.userMessage
                    } else if !assessment.isFixableWithAI {
                        status = assessment.userMessage
                        log += "\n\(assessment.userMessage)\n"
                    } else if !excerpt.isEmpty {
                        status = assessment.userMessage
                    } else {
                        status = "Build failed — \(error.localizedDescription). Use Fix with AI."
                        AppNotifications.notify(title: "Build failed", body: "\(request.project.deletingPathExtension().lastPathComponent) — open iOS Build Assistant to use Fix with AI.", identifier: "build-\(sessionID)")
                    }
                    let sessionFailureSummary = assessment.isFixableWithAI
                        ? (buildFailureSummary.isEmpty ? status : buildFailureSummary)
                        : assessment.userMessage
                    BackgroundSessionCenter.shared.finish(id: sessionID, status: .failed, summary: sessionFailureSummary, outputTail: SecretRedactor.redactAppText(log))
                    AgentLessonStore.captureBuild(projectFolder: buildRoot, projectName: buildAppName, scheme: request.scheme, configuration: request.configuration, target: request.target.rawValue, success: false, errorSummary: sessionFailureSummary, errorCount: parsed.count)
                }
            }
        }
    }

    func setError(_ message: String) { failure = true; status = message; log += "\nError: \(message)\n" }

    var canSaveLog: Bool {
        !log.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || failure || !buildFailureSummary.isEmpty || !status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func buildLogTextForSaving() -> String {
        let formatter = ISO8601DateFormatter()
        let projectName = project?.deletingPathExtension().lastPathComponent ?? "no project"
        var parts: [String] = [
            "iOS Build Assistant — Build Log",
            "Project: \(projectName)\(project.map { " (\($0.path))" } ?? "")",
            "Scheme: \(scheme.isEmpty ? "—" : scheme)",
            "Status: \(status.isEmpty ? "—" : status)",
            "Generated: \(formatter.string(from: Date()))",
            ""
        ]
        let trimmedLog = log.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLog.isEmpty {
            parts.append(log)
        }
        if trimmedLog.isEmpty || (failure && !buildFailureSummary.isEmpty && !log.contains(buildFailureSummary)) {
            if !buildFailureSummary.isEmpty { parts.append("\nFailure: \(buildFailureSummary)") }
            if !buildErrors.isEmpty {
                parts.append("\nCompiler errors:")
                parts.append(contentsOf: buildErrors.map { "\($0.locationLabel): \($0.message)" })
            }
            if trimmedLog.isEmpty && !status.isEmpty { parts.append("\nStatus: \(status)") }
        }
        return SecretRedactor.redactAppText(parts.joined(separator: "\n"))
    }

    func saveLog() {
        let panel = NSSavePanel()
        panel.title = "Save Build Log"
        panel.prompt = "Save"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let base = project?.deletingPathExtension().lastPathComponent ?? "build"
        panel.nameFieldStringValue = "\(base)-build-\(formatter.string(from: Date())).log"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try buildLogTextForSaving().write(to: url, atomically: true, encoding: .utf8)
                status = "Build log saved: \(url.path)"
            } catch {
                setError("Could not save build log: \(error.localizedDescription)")
            }
        }
    }
}
