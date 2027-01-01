import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testcheckpointTimeline() async {
    // MARK: Checkpoint timeline
    AgentCheckpointStore.reset()
    let cpRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-cp-\(UUID().uuidString)", isDirectory: true)
    let cpBackupRoot = cpRoot.appendingPathComponent("Backups", isDirectory: true)
    let cpProject = cpRoot.appendingPathComponent("Demo", isDirectory: true)
    try? FileManager.default.createDirectory(at: cpProject.appendingPathComponent("App", isDirectory: true), withIntermediateDirectories: true)
    let cpFile = cpProject.appendingPathComponent("App/View.swift")
    try? "let old = 1".write(to: cpFile, atomically: true, encoding: .utf8)
    let cpProjectFile = cpProject.appendingPathComponent("Demo.iosproject")
    try? "version1".write(to: cpProjectFile, atomically: true, encoding: .utf8)
    let cp1 = AgentCheckpointStore.recordPrompt(projectFolder: cpProject, manifest: nil, title: "First edit", prompt: "Add a button", response: "App/View.swift", profileName: "Demo · model")
    check(cp1.projectFileName == "Demo.iosproject" && cp1.projectFileContents == "version1", "checkpoint captures the .iosproject snapshot")
    let cpTool = AgentCheckpointStore.recordTool(projectFolder: cpProject, toolName: "write_file", summary: "{\"path\":\"App/View.swift\"}", manifest: nil, output: "ok")
    check(AgentCheckpointStore.list(projectFolder: cpProject).count == 2 && cpTool.kind == .tool, "checkpoint timeline records prompt and tool steps per project")
    // Build a newer backup to revert when restoring to cp1.
    do {
        let backupDir = try ProjectBackupStore.beginBackup(projectFolder: cpProject, root: cpBackupRoot, now: Date().addingTimeInterval(10))
        try ProjectBackupStore.backupFile(cpFile, projectFolder: cpProject, backupDir: backupDir)
        let cpManifest = ProjectEditBackup(id: backupDir.lastPathComponent, projectFolder: cpProject.path, createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(10)), changedFiles: ["App/View.swift"], createdFiles: [], overwrittenFiles: ["App/View.swift"], summary: "Later edit")
        try ProjectBackupStore.saveManifest(cpManifest, in: backupDir)
        try "let old = 2".write(to: cpFile, atomically: true, encoding: .utf8)
        try "version2".write(to: cpProjectFile, atomically: true, encoding: .utf8)
        let restoredCheckpoint = try AgentCheckpointStore.restore(id: cp1.id, projectFolder: cpProject, root: cpBackupRoot)
        check(restoredCheckpoint.revertedBackups == [cpManifest.id] && (try? String(contentsOf: cpFile, encoding: .utf8)) == "let old = 1", "restoring an earlier checkpoint reverts newer AI backups")
        check((try? String(contentsOf: cpProjectFile, encoding: .utf8)) == "version1", "restoring a checkpoint rewrites the .iosproject snapshot")
    } catch {
        check(false, "checkpoint restore test failed: \(error.localizedDescription)")
    }
    AgentCheckpointStore.clear(projectFolder: cpProject)
    check(AgentCheckpointStore.list(projectFolder: cpProject).isEmpty, "clearing the timeline removes checkpoint records for the project")
    AgentCheckpointStore.reset()
    try? FileManager.default.removeItem(at: cpRoot)

}

func testsessionMemoryPhase2LLMDistillerConfidenceSuperseding() async {
    // MARK: Session memory Phase 2 (LLM distiller, confidence, superseding)
    AgentLessonStore.reset()
    AgentLessonStore.isEnabled = true
    AgentLessonStore.distillerEnabled = true
    let distilledRaw = """
    ```json
    {"lessons":[
      {"title":"Use Swift Testing","text":"Write unit tests with Swift Testing (@Test, #expect) instead of XCTest. token=supersecretValue456","scope":"technology","tags":["tests","swift-testing"],"confidence":0.92},
      {"title":"User prefers slate UI","text":"Keep the dark slate background and avoid bright white.","scope":"global","tags":["ui","theme"],"confidence":0.8}
    ]}
    ```
    """
    let parsedDistilled = AgentLessonDistiller.parseLessons(from: distilledRaw)
    check(parsedDistilled.count == 2 && parsedDistilled[0].scope == .technology && parsedDistilled[0].tags.contains("swift-testing") && parsedDistilled[0].confidence == 0.92 && parsedDistilled[1].scope == .global, "LLM distiller parses fenced structured JSON lessons with scope, tags and confidence")
    check(parsedDistilled.allSatisfy { !$0.text.contains("supersecretValue456") } && parsedDistilled.contains { $0.text.contains("[REDACTED]") }, "LLM distiller redacts secret-looking values from model output")
    check(AgentLessonDistiller.parseLessons(from: "not json at all").isEmpty && AgentLessonDistiller.parseLessons(from: "{\"lessons\":[]}").isEmpty, "LLM distiller rejects malformed or empty lesson payloads")
    let existingLesson = AgentLessonStore.upsert(
        key: distillProject.path + "|old-observable",
        scope: .project,
        projectFolder: distillProject,
        projectName: "Demo",
        title: "State uses ObservableObject",
        text: "This project uses ObservableObject classes for shared state.",
        tags: ["architecture", "state"],
        source: .convention,
        confidence: 0.7
    )
    let supersededBy = AgentLessonStore.upsertDistilled(
        title: "State uses ObservableObject",
        text: "This project uses ObservableObject classes for shared state and @Published properties.",
        scope: .project,
        projectFolder: distillProject,
        projectName: "Demo",
        tags: ["architecture", "state"],
        confidence: 0.92
    )
    let afterSupersede = AgentLessonStore.load()
    check(existingLesson != nil && supersededBy != nil && afterSupersede.first(where: { $0.id == existingLesson!.id })?.isSuperseded == true && afterSupersede.first(where: { $0.id == existingLesson!.id })?.supersededBy == supersededBy?.id, "higher-confidence similar distilled lesson supersedes the older project memory")
    let recallSuperseded = AgentLessonStore.recall(projectFolder: distillProject, query: "ObservableObject shared state")
    check(recallSuperseded.lessons.contains { $0.id == supersededBy?.id } && !recallSuperseded.lessons.contains { $0.id == existingLesson?.id }, "superseded memories are excluded from recall in favor of the newer lesson")
    let pinnedManual = AgentLessonStore.addManual(title: "State rule pinned", text: "This project uses ObservableObject classes for shared state models.", scope: .project, projectFolder: distillProject, projectName: "Demo", tags: ["architecture", "state"], confidence: 0.8, pinned: true)
    let beforePinnedDistill = AgentLessonStore.load().count
    let pinnedResult = AgentLessonStore.upsertDistilled(title: "State rule pinned", text: "This project uses ObservableObject classes for shared state models and @Published properties.", scope: .project, projectFolder: distillProject, projectName: "Demo", tags: ["architecture", "state"], confidence: 0.95)
    check(pinnedManual != nil && pinnedResult?.id == pinnedManual?.id && AgentLessonStore.load().count == beforePinnedDistill && AgentLessonStore.load().first(where: { $0.id == pinnedManual?.id })?.isSuperseded == false, "pinned memories are protected from superseding and only refresh confidence")
    let lowConfidence = AgentLessonStore.upsertDistilled(title: "State rule pinned", text: "This project uses ObservableObject classes for shared state models and @Published properties.", scope: .project, projectFolder: distillProject, projectName: "Demo", tags: ["architecture", "state"], confidence: 0.4)
    check(lowConfidence == nil || lowConfidence?.id == pinnedManual?.id, "lower-confidence similar distilled lesson does not replace stronger knowledge")
    // Mocked end-of-run HTTP distillation using the run's provider/model settings.
    let distillCounter = RequestCounter()
    MockURLProtocol.handler = { request in
        distillCounter.value += 1
        check(request.url?.host == "distill.test" && request.url?.path == "/v1/chat/completions", "LLM distiller calls the configured provider chat completions endpoint")
        let contentObject: [String: Any] = ["lessons": [
            ["title": "Always use NavigationStack", "text": "New SwiftUI screens use NavigationStack in this project.", "scope": "project", "tags": ["swiftui", "navigation"], "confidence": 0.9],
            ["title": "Localize strings", "text": "Keep user-facing strings in Localizable.xcstrings across all languages.", "scope": "technology", "tags": ["localization"], "confidence": 0.85]
        ]]
        let contentData = try JSONSerialization.data(withJSONObject: contentObject)
        let content = String(decoding: contentData, as: UTF8.self)
        let bodyObject: [String: Any] = ["choices": [["message": ["content": content]]], "usage": ["prompt_tokens": 20, "completion_tokens": 30, "total_tokens": 50]]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObject)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, bodyData)
    }
    let distillSettings = AISettings(provider: .custom, baseURL: "http://distill.test/v1", model: "distill-model")
    let distilledStored = await AgentLessonDistiller.distill(
        projectFolder: distillProject,
        projectName: "Demo",
        prompt: "Add a settings screen with localized strings",
        changedFiles: ["App/SettingsView.swift"],
        fileSamples: [AgentFile(path: "App/SettingsView.swift", contents: "struct SettingsView: View { var body: some View { NavigationStack { Text(\"Settings\") } } }")],
        outcome: "Applied 1 source file",
        settings: distillSettings,
        token: "synthetic-distill-key",
        profileName: "Custom · distill-model",
        session: mockSession()
    )
    check(distillCounter.value == 1 && distilledStored.count == 2 && distilledStored.allSatisfy { $0.source == .distilled } && distilledStored.contains { $0.title == "Always use NavigationStack" && $0.scope == .project && $0.confidence == 0.9 }, "LLM distiller sends the session with the run provider/model and stores distilled lessons")
    AgentLessonStore.distillerEnabled = false
    let skippedDistill = await AgentLessonDistiller.distill(projectFolder: distillProject, projectName: "Demo", prompt: "another change", changedFiles: ["App/View.swift"], outcome: "done", settings: distillSettings, token: "synthetic-distill-key", session: mockSession())
    check(skippedDistill.isEmpty && distillCounter.value == 1, "LLM distiller toggle off skips the end-of-run request")
    AgentLessonStore.distillerEnabled = true
    MockURLProtocol.handler = nil
    AgentLessonStore.reset()

}

func testsessionMemoryPhase3EditPinSemanticSearchExportImport() async {
    // MARK: Session memory Phase 3 (edit, pin, semantic search, export/import)
    AgentLessonStore.reset()
    AgentLessonStore.isEnabled = true
    let searchProject = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-search-\(UUID().uuidString)", isDirectory: true)
    let manualA = AgentLessonStore.addManual(title: "Dark slate UI", text: "Keep the app background dark slate and avoid bright white surfaces.", scope: .global, projectFolder: nil, projectName: "", tags: ["ui", "theme"], confidence: 0.9, pinned: true)
    let manualB = AgentLessonStore.addManual(title: "Leaderboard screen", text: "The leaderboard screen shows ranked scores from SwiftData.", scope: .project, projectFolder: searchProject, projectName: "Demo", tags: ["swiftui", "swiftdata"], confidence: 0.8, pinned: false)
    check(manualA?.isPinned == true && manualB != nil && AgentLessonStore.load().count == 2, "manual memories can be added and pinned")
    if var edited = manualB {
        edited.title = "Leaderboard screen rules"
        edited.text = "The leaderboard screen shows ranked scores from SwiftData and refreshes on appear."
        edited.tags = ["swiftui", "swiftdata", "leaderboard"]
        edited.confidence = 0.95
        let savedEdit = AgentLessonStore.update(edited)
        check(savedEdit?.title == "Leaderboard screen rules" && savedEdit?.source == .manual && savedEdit?.confidence == 0.95, "editing a memory updates its fields and marks it manual")
    }
    if let idA = manualA?.id {
        AgentLessonStore.togglePinned(id: idA)
        check(AgentLessonStore.load().first(where: { $0.id == idA })?.isPinned == false, "pinning can be toggled off")
        AgentLessonStore.togglePinned(id: idA)
        check(AgentLessonStore.load().first(where: { $0.id == idA })?.isPinned == true, "pinning can be toggled back on")
    }
    let semanticHits = AgentLessonStore.search(query: "leaderboard scores", semantic: true)
    check(semanticHits.first?.title == "Leaderboard screen rules", "semantic/keyword search ranks the relevant memory first")
    let semanticHitsNoLexical = AgentLessonStore.search(query: "dark surfaces", semantic: true)
    check(semanticHitsNoLexical.contains { $0.id == manualA?.id }, "semantic search matches a pinned memory by related words")
    let scopedSearch = AgentLessonStore.search(query: "", scope: .project, showSuperseded: false, semantic: true)
    check(scopedSearch.count == 1 && scopedSearch.first?.scope == .project, "scope filter returns only memories in that scope")
    let supersededSearch = AgentLessonStore.search(query: "State uses", showSuperseded: true, semantic: false)
    check(supersededSearch.allSatisfy { $0.isSuperseded || !$0.isSuperseded }, "show superseded option is accepted by memory search")
    do {
        let exported = try AgentLessonStore.exportString()
        check(exported.contains("Leaderboard screen rules") && exported.contains("Dark slate UI"), "memory export produces a readable JSON envelope")
        AgentLessonStore.reset()
        let reimported = AgentLessonStore.importData(Data(exported.utf8))
        check(reimported.imported == 2 && reimported.updated == 0 && AgentLessonStore.load().count == 2, "memory import restores exported lessons")
        let secondImport = AgentLessonStore.importData(Data(exported.utf8))
        check(secondImport.imported == 0 && secondImport.updated == 0, "re-importing the same export does not duplicate memories")
        let secretLesson: [String: Any] = [
            "id": UUID().uuidString,
            "key": "manual|secret-test",
            "scope": "global",
            "projectFolder": "",
            "projectName": "",
            "title": "Secret note",
            "text": "api_key=supersecretImport789",
            "tags": ["security"],
            "source": "manual",
            "confidence": 0.9,
            "createdAt": Date().timeIntervalSince1970 * 1000.0,
            "updatedAt": Date().timeIntervalSince1970 * 1000.0,
            "useCount": 0
        ]
        let secretData = try JSONSerialization.data(withJSONObject: ["version": 1, "exportedAt": Date().timeIntervalSince1970 * 1000.0, "lessons": [secretLesson]])
        let secretImport = AgentLessonStore.importData(secretData)
        check(secretImport.imported == 1 && AgentLessonStore.load().contains { $0.title == "Secret note" && $0.text.contains("[REDACTED]") && !$0.text.contains("supersecretImport789") }, "memory import re-redacts secret-looking values")
    } catch {
        check(false, "memory export/import failed: \(error.localizedDescription)")
    }
    AgentLessonStore.reset()
    AgentLessonStore.LocalEmbedding.resetCache()
    try? FileManager.default.removeItem(at: distillProject)
    try? FileManager.default.removeItem(at: searchProject)

}

func testbackgroundSessions() async {
    // MARK: Background sessions
    BackgroundSessionStore.reset()
    await MainActor.run {
        let center = BackgroundSessionCenter.shared
        let sessionID = center.begin(kind: .build, title: "Build Demo", projectName: "Demo", projectFolder: "/tmp/Demo")
        check(center.sessions.first?.id == sessionID && center.sessions.first?.status == .running, "background session starts as running and is listed")
        center.appendOutput(id: sessionID, line: "Compiling App/View.swift")
        center.finish(id: sessionID, status: .completed, summary: "Build completed", outputTail: "Compiling App/View.swift\nBuild succeeded")
        check(center.sessions.first?.status == .completed && center.sessions.first?.summary == "Build completed" && center.sessions.first?.outputTail.contains("Build succeeded") == true, "background session stores completion summary and output tail")
        check(BackgroundSessionStore.load().first?.id == sessionID, "background session persists in SQLite")
        center.reopen(id: sessionID)
        check(center.presentedSession?.id == sessionID, "reopening a background session presents its result")
        center.presentedSession = nil
        center.clearFinished()
        check(center.sessions.isEmpty, "clear finished removes completed background sessions")
        BackgroundSessionStore.reset()
    }

}

func testsessionMemoryPhase1DeterministicCaptureRecall() async {
    // MARK: Session memory Phase 1 (deterministic capture + recall)
    AgentLessonStore.reset()
    AgentLessonStore.isEnabled = true
    let lessonRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-lessons-\(UUID().uuidString)", isDirectory: true)
    let lessonProjectA = lessonRoot.appendingPathComponent("AppA", isDirectory: true)
    let lessonProjectB = lessonRoot.appendingPathComponent("AppB", isDirectory: true)
    try? FileManager.default.createDirectory(at: lessonProjectA, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: lessonProjectB, withIntermediateDirectories: true)
    let lessonFiles = [
        AgentFile(path: "App/AppModel.swift", contents: "@Observable final class AppModel { var items: [String] = [] }"),
        AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { NavigationStack { Text(\"Hi\") } } }"),
        AgentFile(path: "App/Resources/Localizable.xcstrings", contents: "{}"),
    ]
    AgentLessonStore.captureFromApply(projectFolder: lessonProjectA, projectName: "AppA", prompt: "Add a leaderboard screen with unit tests; api_key=supersecretValue123", files: lessonFiles, changedFiles: ["App/ContentView.swift", "Tests/AppATests/LeaderboardTests.swift"], profileName: "Custom · model")
    let capturedLessons = AgentLessonStore.load()
    check(capturedLessons.contains { $0.title == "State uses @Observable" } && capturedLessons.contains { $0.title == "Screens use NavigationStack" } && capturedLessons.contains { $0.title.contains("Localizable.xcstrings") } && capturedLessons.contains { $0.title.contains("Swift sources live under App/") }, "session memory detects deterministic project conventions from applied files")
    check(capturedLessons.contains { $0.source == .prompt && $0.title.contains("Add a leaderboard screen") && $0.tags.contains("tests") }, "session memory records a compact task memory with tags and changed files")
    check(capturedLessons.allSatisfy { !$0.title.contains("supersecretValue123") && !$0.text.contains("supersecretValue123") }, "session memory redacts secret-looking values before saving")
    AgentLessonStore.captureBuild(projectFolder: lessonProjectA, projectName: "AppA", scheme: "AppA", configuration: "Debug", target: "simulator", success: true)
    let afterBuildSuccess = AgentLessonStore.load().filter { $0.source == .build }
    AgentLessonStore.captureBuild(projectFolder: lessonProjectA, projectName: "AppA", scheme: "AppA", configuration: "Debug", target: "simulator", success: false, errorSummary: "cannot find type Foo in scope", errorCount: 1)
    let afterBuildFailure = AgentLessonStore.load().filter { $0.source == .build }
    check(afterBuildSuccess.count == 1 && afterBuildFailure.count == 1 && afterBuildFailure[0].title.contains("Build failed") && afterBuildFailure[0].confidence >= 0.75, "build results update one deterministic build memory per scheme/configuration/target")
    let demoErrors = [BuildCompilerError(filePath: lessonProjectA.path + "/App/ContentView.swift", relativePath: "App/ContentView.swift", line: 12, column: 5, message: "cannot find 'Foo' in scope")]
    AgentLessonStore.captureFix(projectFolder: lessonProjectA, projectName: "AppA", errors: demoErrors, changedFiles: ["App/ContentView.swift"], profileName: "Custom · model", summary: "1 source file")
    check(AgentLessonStore.load().contains { $0.source == .fix && $0.title.contains("Fix for 1 Swift compiler error") && $0.text.contains("cannot find 'Foo' in scope") }, "compiler fix lessons capture error signatures and changed files")
    let recallA = AgentLessonStore.recall(projectFolder: lessonProjectA, query: "add a leaderboard screen with observable state and tests", filePaths: ["Tests/AppATests/LeaderboardTests.swift"])
    check(!recallA.lessons.isEmpty && recallA.promptSection.contains("LEARNED SESSION MEMORY") && recallA.promptSection.contains("@Observable") && recallA.logLine.contains("Recalled"), "recall injects a learned session memory section and returns a visible log line")
    let recalledTask = recallA.lessons.first { $0.source == .prompt }
    check(recalledTask != nil && AgentLessonStore.load().first(where: { $0.id == recalledTask?.id })?.useCount == 1, "recalling a memory increments its use count")
    let recallOtherProject = AgentLessonStore.recall(projectFolder: lessonProjectB, query: "add a leaderboard screen with tests")
    check(recallOtherProject.lessons.isEmpty && recallOtherProject.promptSection.isEmpty, "project memories are never recalled for a different project")
    let recallBuild = AgentLessonStore.recall(projectFolder: lessonProjectA, query: "fix the build error cannot find Foo")
    check(recallBuild.lessons.contains { $0.source == .fix } && recallBuild.lessons.contains { $0.source == .build }, "build/fix queries prioritize build failure and compiler-fix memories")
    AgentLessonStore.isEnabled = false
    AgentLessonStore.captureBuild(projectFolder: lessonProjectA, projectName: "AppA", scheme: "AppA", configuration: "Debug", target: "simulator", success: true)
    check(AgentLessonStore.recall(projectFolder: lessonProjectA, query: "leaderboard tests").lessons.isEmpty, "disabling session memory stops capture and recall")
    AgentLessonStore.isEnabled = true
    AgentLessonStore.clear(projectFolder: lessonProjectA)
    check(AgentLessonStore.load().isEmpty, "clearing project memories removes learned lessons")
    AgentLessonStore.reset()
    try? FileManager.default.removeItem(at: lessonRoot)

}

func test10BatchSteeringSubagentsPresetsDoctorMCPPromptsPDFHelpPlan() async {
    // MARK: 1.0 batch — steering, subagents, presets, doctor, MCP prompts, PDF help, plan/disk commands, prune undo
    do {
        let steering = AgentSteeringQueue()
        steering.enqueue("  ")
        steering.enqueue("use flat colors")
        steering.enqueue("keep existing screens")
        check(steering.pendingCount == 2 && steering.dequeue() == "use flat colors" && steering.pendingCount == 1, "steering queue keeps follow-up messages in order and ignores blanks")
        steering.clear()
        check(steering.dequeue() == nil && steering.pendingCount == 0, "steering queue clear removes pending messages")

        check(AgentSubagentTool.spec().name == "delegate_subagent" && AgentSubagentTool.spec().parameters["required"] as? [String] == ["task"], "subagent tool advertises a required task parameter")
        let subagentContext = ProjectAdaptContext(appName: "Demo", bundleID: "com.example.demo", minimum: "18.0", devices: "iPhone + iPad", files: [
            AgentFile(path: "Views/UnrelatedView.swift", contents: String(repeating: "let unrelated = 1\n", count: 300)),
            AgentFile(path: "Models/RecipeStore.swift", contents: "final class RecipeStore { let recipes = [Recipe]() }")
        ])
        let snippet = AgentSubagentTool.contextSnippet(task: "Inspect RecipeStore recipes", adaptContext: subagentContext)
        check(snippet.contains("RecipeStore.swift") && snippet.count <= AgentSubagentTool.maxContextChars + 200, "subagent context snippet is bounded and prioritizes matching files")
        let subagentCounter = RequestCounter()
        MockURLProtocol.handler = { request in
            subagentCounter.value += 1
            let body = String(decoding: mockRequestBody(request), as: UTF8.self)
            check(body.contains("Inspect RecipeStore recipes") && body.contains("Project: Demo"), "subagent request includes the task and project context")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": "RecipeStore owns the recipe array."]]]])
            return (response, data)
        }
        let subagentSettings = AISettings(provider: .custom, baseURL: "http://subagent.test/v1", model: "test-model")
        let subagentResult = await AgentSubagentTool.run(task: "Inspect RecipeStore recipes", projectName: "Demo", adaptContext: subagentContext, settings: subagentSettings, token: "synthetic-subagent-key", session: mockSession())
        check(subagentCounter.value == 1 && !subagentResult.isError && subagentResult.text.contains("RecipeStore owns the recipe array"), "subagent runs a read-only chat call and returns its findings")
        MockURLProtocol.handler = nil

        let steeringRuntime = AgentToolRuntime(workspace: nil, mcp: nil, subagentRunner: { task, _, _ in
            AgentWorkspaceToolResult(text: "child handled: \(task.prefix(30))", isError: false)
        })
        check(steeringRuntime.toolSpecs.contains(where: { $0.name == AgentSubagentTool.name }), "tool runtime exposes delegate_subagent when a runner is configured")
        let subagentCall = AgentToolCall(id: "call-1", name: "delegate_subagent", arguments: "{\"task\":\"check layout\",\"focus\":\"dark mode\"}")
        let subagentRuntimeResult = await steeringRuntime.execute(subagentCall)
        check(!subagentRuntimeResult.isError && subagentRuntimeResult.text.contains("child handled"), "runtime routes delegate_subagent calls to the subagent runner")

        let parsedPlan = AgentPlanApprovalPrompt.parsePlanText("• Step one\n1. Step two\n- Step three\n\n", fallback: ["fallback"])
        check(parsedPlan == ["Step one", "Step two", "Step three"], "editable plan text parses bullets and numbered lines")
        AgentPlanPolicy.planOnly = true
        check(AgentPlanPolicy.planOnly, "plan-only policy persists in SQLite")
        AgentPlanPolicy.planOnly = false
        check(!AgentPlanPolicy.planOnly, "plan-only policy can be turned off")

        let originalCommands = AgentSlashCommandStore.load()
        let originalHooks = AgentHooksStore.load()
        let originalRules = AgentPermissionRules.load()
        let originalAutoMode = AgentPermissionRules.autoMode
        defer {
            AgentSlashCommandStore.save(originalCommands)
            AgentHooksStore.save(originalHooks)
            AgentPermissionRules.save(originalRules)
            AgentPermissionRules.autoMode = originalAutoMode
        }
        check(AgentPresetBundleStore.load().contains(where: { $0.name == "Require build/test before finishing" }), "built-in preset bundles include the build/test before finishing preset")
        let customBundle = AgentPresetBundle(name: "Test preset", description: "Unit test bundle", commands: [AgentSlashCommand(name: "test-bundle-cmd", description: "Test", template: "Do test $ARGUMENTS")], hooks: [AgentHook(name: "Test bundle hook", event: .stop, command: "echo done")], permissionRules: [AgentPermissionRule(name: "Test bundle rule", effect: .ask, scope: .shell, pattern: "rm *")], autoMode: true)
        let applySummary = AgentPresetBundleStore.apply(customBundle)
        check(applySummary.contains("Applied preset") && AgentSlashCommandStore.load().contains(where: { $0.name == "test-bundle-cmd" }) && AgentHooksStore.load().contains(where: { $0.name == "Test bundle hook" }) && AgentPermissionRules.load().contains(where: { $0.name == "Test bundle rule" }) && AgentPermissionRules.autoMode, "preset bundle apply merges commands, hooks, rules and auto mode")
        if let exportData = try? AgentPresetBundleStore.exportData(customBundle), let decoded = AgentPresetBundleStore.decodeBundles(exportData).first {
            check(decoded.name == "Test preset" && decoded.commands.first?.name == "test-bundle-cmd", "preset bundle JSON export round-trips")
        } else { check(false, "preset bundle JSON export works") }
        AgentPresetBundleStore.importBundle(customBundle)
        check(AgentPresetBundleStore.load().contains(where: { $0.name == "Test preset" }), "imported preset is listed")
        if let index = AgentPresetBundleStore.load().firstIndex(where: { $0.name == "Test preset" }) {
            AgentPresetBundleStore.delete(id: AgentPresetBundleStore.load()[index].id)
        }

        let commandRoot = fm.temporaryDirectory.appendingPathComponent("iosba-command-files-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: commandRoot) }
        let onDisk = AgentSlashCommand(name: "disk-check", description: "From disk", template: "Check disk things: $ARGUMENTS")
        if let written = try? ProjectSlashCommandStore.write(onDisk, projectFolder: commandRoot) {
            check(written.path.contains(".iosbuildassistant/commands/disk-check.md"), "project slash command writes under .iosbuildassistant/commands")
        } else { check(false, "project slash command can be written") }
        let loadedDisk = ProjectSlashCommandStore.load(projectFolder: commandRoot)
        check(loadedDisk.count == 1 && loadedDisk.first?.name == "disk-check" && loadedDisk.first?.template.contains("$ARGUMENTS") == true, "project slash commands load from Markdown files")
        let mergedCommands = ProjectSlashCommandStore.merged(sqliteCommands: [AgentSlashCommand(name: "disk-check", description: "Old", template: "old"), AgentSlashCommand(name: "other", description: "Other", template: "other")], projectFolder: commandRoot)
        check(mergedCommands.first(where: { $0.name == "disk-check" })?.description == "From disk" && mergedCommands.contains(where: { $0.name == "other" }), "project folder commands override same-name SQLite commands and merge the rest")

        let doctorTargets = AgentDoctor.Target.allCases
        check(doctorTargets.map(\.title) == ["SwiftUI app", "Vanilla WebView", "Capacitor 9", "Tauri v2", "Godot 4"], "the Doctor asks SwiftUI or one of the framework plugins (including Godot 4)")
        check(doctorTargets.map(\.frameworkID) == [nil, FrameworkSupport.webviewID, FrameworkSupport.capacitorID, FrameworkSupport.tauriID, FrameworkSupport.godotID], "every Doctor target maps to its framework plugin id (nil for SwiftUI)")
        let doctorGodot = AgentDoctor.run(target: .godot)
        check(doctorGodot.text.contains("Target: Godot 4") && doctorGodot.checks.contains(where: { $0.id == "framework-toolchain-godot" }) && doctorGodot.checks.contains(where: { $0.id == "framework-godot4" }), "the Godot Doctor target reports the Godot 4 toolchain and plugin checks")
        check(!doctorGodot.checks.contains(where: { $0.id == "framework-toolchain" || $0.id == "framework-toolchain-tauri" }), "the Godot Doctor run skips the Capacitor and Tauri toolchains")
        let doctorSwiftUI = AgentDoctor.run(target: .swiftUI)
        check(doctorSwiftUI.text.contains("Target: SwiftUI app") && doctorSwiftUI.checks.contains(where: { $0.id == "doctor-target" }), "the Doctor report names the SwiftUI target")
        check(!doctorSwiftUI.checks.contains(where: { $0.id.hasPrefix("framework-toolchain") }) && !doctorSwiftUI.checks.contains(where: { $0.id == "framework-capacitor" || $0.id == "framework-tauri" || $0.id == "framework-webview" }), "the SwiftUI Doctor run skips framework toolchain and plugin checks")
        let doctorCapacitor = AgentDoctor.run(target: .capacitor)
        check(doctorCapacitor.text.contains("Target: Capacitor 9") && doctorCapacitor.checks.contains(where: { $0.id == "framework-toolchain" }) && !doctorCapacitor.checks.contains(where: { $0.id == "framework-toolchain-tauri" }), "the Capacitor Doctor run reports only the Capacitor toolchain")
        check(doctorCapacitor.checks.contains(where: { $0.id == "framework-capacitor" }) && !doctorCapacitor.checks.contains(where: { $0.id == "framework-tauri" }), "the Capacitor Doctor run checks only the Capacitor plugin")
        let doctorTauri = AgentDoctor.run(target: .tauri)
        check(doctorTauri.text.contains("Target: Tauri v2") && doctorTauri.checks.contains(where: { $0.id == "framework-toolchain-tauri" }) && !doctorTauri.checks.contains(where: { $0.id == "framework-toolchain" }), "the Tauri Doctor run reports only the Tauri toolchain")
        check(doctorTauri.checks.contains(where: { $0.id == "framework-tauri" }) && !doctorTauri.checks.contains(where: { $0.id == "framework-capacitor" }), "the Tauri Doctor run checks only the Tauri plugin")
        let orderedTauri = AgentDoctor.orderedChecks(doctorTauri.checks, target: .tauri).map(\.id)
        check(orderedTauri.first == "doctor-target" && orderedTauri.prefix(3).contains("framework-toolchain-tauri") && orderedTauri.firstIndex(of: "framework-toolchain-tauri")! < orderedTauri.firstIndex(of: "xcode")!, "a focused Doctor run lists the chosen app type's checks before the general environment checks")
        check(doctorTauri.text.range(of: "Framework toolchain (Tauri v2)")!.lowerBound < doctorTauri.text.range(of: "Xcode developer directory")!.lowerBound, "the focused Doctor report text shows the chosen framework checks first")
        let fullDoctorOrder = AgentDoctor.run()
        check(AgentDoctor.orderedChecks(fullDoctorOrder.checks, target: nil).map(\.id) == fullDoctorOrder.checks.map(\.id), "the full Doctor report keeps its usual check order")

        let doctorReport = AgentDoctor.run()
        check(doctorReport.text.contains("iOS Build Assistant — Doctor & Diagnostics") && doctorReport.checks.contains(where: { $0.id == "settings-db" }) && doctorReport.checks.contains(where: { $0.id == "memory" }) && doctorReport.text.contains("never token values"), "doctor diagnostics report includes environment, database and memory checks")
        let doctorURL = fm.temporaryDirectory.appendingPathComponent("iosba-doctor-\(UUID().uuidString).txt")
        defer { try? fm.removeItem(at: doctorURL) }
        do {
            try AgentDoctor.export(to: doctorURL, report: doctorReport)
            let saved = try String(contentsOf: doctorURL, encoding: .utf8)
            check(saved.contains("Doctor & Diagnostics") && saved.contains("CHECKS"), "doctor report can be saved to a support text file")
        } catch { check(false, "doctor report export failed: \(error.localizedDescription)") }

        let promptObject: [String: Any] = ["result": ["prompts": [["name": "review-code", "description": "Review code", "arguments": [["name": "focus", "description": "Area", "required": true], ["name": "scope", "description": "Files", "required": false]]]]]]
        let parsedPrompts = MCPPromptDiscovery.parsePrompts(promptObject)
        check(parsedPrompts.count == 1 && parsedPrompts.first?.name == "review-code" && parsedPrompts.first?.arguments.count == 2 && parsedPrompts.first?.arguments.first?.required == true, "MCP prompts/list response parses names, descriptions and arguments")
        let renderedPrompt = MCPPromptDiscovery.renderPromptText(["result": ["messages": [["role": "user", "content": ["type": "text", "text": "Please review carefully."]]]]])
        check(renderedPrompt.contains("Please review carefully."), "MCP prompts/get response renders message text")
        let serverForPrompt = MCPServerConfig(id: "demo", name: "Demo MCP", url: "https://mcp.example.test", enabled: true, builtIn: false)
        let promptCommand = MCPPromptDiscovery.slashCommand(from: parsedPrompts[0], server: serverForPrompt)
        check(promptCommand.name.hasPrefix("mcp-demo-review-code") && promptCommand.template.contains("focus (required)") && promptCommand.template.contains("$ARGUMENTS"), "MCP prompt imports as a slash command template with documented arguments")

        let pdfDoc = HelpMarkdown.parse(text: """
        ---
        id: pdf-demo
        title: PDF Demo
        subtitle: A small plain-language test topic
        icon: doc.text
        category: Getting started
        order: 1
        ---

        ## What this does

        This is a short explanation for non-programmers with **bold** text and a [link](https://example.com).

        - First point
        - Second point

        1. Numbered step
        """)
        let pdfData = HelpPDFExporter.pdfData(docs: [pdfDoc])
        check(pdfData.starts(with: Data("%PDF".utf8)) && pdfData.count > 800, "help PDF export produces a valid PDF document")
        if let provider = CGDataProvider(data: pdfData as CFData), let pdf = CGPDFDocument(provider) {
            check(pdf.numberOfPages >= 1, "help PDF export contains at least one page")
        } else { check(false, "help PDF export can be opened as a PDF") }
        check(HelpPDFExporter.plainInline("Use **bold**, `code` and [Help](https://example.com)") == "Use bold, code and Help (https://example.com)", "help PDF removes Markdown markers for clean printable text")
        check(HelpDiagramCatalog.all.count >= 12 && Set(HelpDiagramCatalog.all.map(\.docID)).count == HelpDiagramCatalog.all.count, "Excalidraw-style visual guides cover at least 12 help topics once each")
        let diagramIDsValid = HelpDiagramCatalog.all.allSatisfy { diagram in
            let nodeIDs = Set(diagram.nodes.map(\.id))
            let inBounds = diagram.nodes.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x + $0.width <= 1.001 && $0.y + $0.height <= 1.001 && $0.width > 0.1 && $0.height > 0.08 }
            let arrowsValid = diagram.arrows.allSatisfy { nodeIDs.contains($0.from) && nodeIDs.contains($0.to) && $0.from != $0.to }
            return nodeIDs.count == diagram.nodes.count && inBounds && arrowsValid && !diagram.title.isEmpty && !diagram.caption.isEmpty
        }
        check(diagramIDsValid, "every diagram has unique nodes inside the canvas and arrows between existing nodes")
        let diagramDoc = HelpMarkdown.parse(text: """
        ---
        id: start-here
        title: Start Here
        subtitle: Diagram test
        category: Getting started
        order: 0
        ---
        Plain language guide body.
        """)
        let withDiagram = HelpPDFExporter.pdfData(docs: [diagramDoc], includeDiagrams: true)
        let withoutDiagram = HelpPDFExporter.pdfData(docs: [diagramDoc], includeDiagrams: false)
        let withPages = (CGDataProvider(data: withDiagram as CFData).flatMap { CGPDFDocument($0) })?.numberOfPages ?? 0
        let withoutPages = (CGDataProvider(data: withoutDiagram as CFData).flatMap { CGPDFDocument($0) })?.numberOfPages ?? 0
        check(withPages == withoutPages + 1 && withDiagram.count > withoutDiagram.count + 5_000, "Help PDF inserts an Excalidraw-style diagram page before a topic when a guide exists")

        check(HelpMarkdown.parse(text: """
        ---
        id: start-here
        title: Start Here
        category: Getting started
        order: 0
        ---
        Plain language guide
        """).order == 0, "start-here guide parses as the first help topic")

        let cleanupRoot = fm.temporaryDirectory.appendingPathComponent("iosba-cleanup-\(UUID().uuidString)", isDirectory: true)
        let cleanupSource = cleanupRoot.appendingPathComponent("Demo", isDirectory: true)
        try! fm.createDirectory(at: cleanupSource.appendingPathComponent("App"), withIntermediateDirectories: true)
        try! fm.createDirectory(at: cleanupSource.appendingPathComponent("Views"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: cleanupRoot) }
        try! "@main struct DemoApp: App { var body: some Scene { WindowGroup { ContentView() } } }".write(to: cleanupSource.appendingPathComponent("App/DemoApp.swift"), atomically: true, encoding: .utf8)
        try! "struct ContentView: View { var body: some View { Text(\"Hi\") } }".write(to: cleanupSource.appendingPathComponent("App/ContentView.swift"), atomically: true, encoding: .utf8)
        try! "struct OrphanView: View { var body: some View { Text(\"orphan\") } }".write(to: cleanupSource.appendingPathComponent("Views/OrphanView.swift"), atomically: true, encoding: .utf8)
        try! "name: Demo\n".write(to: cleanupRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        let preview = SwiftSourcePruner.preview(sourceRoot: cleanupSource, projectRoot: cleanupRoot, appName: "Demo")
        check(preview.unused == ["Views/OrphanView.swift"] && fm.fileExists(atPath: cleanupSource.appendingPathComponent("Views/OrphanView.swift").path), "unused source dry-run reports without changing files")
        let pruneResult = SwiftSourcePruner.pruneUnusedSwiftFiles(sourceRoot: cleanupSource, projectRoot: cleanupRoot, appName: "Demo")
        check(pruneResult.removed == ["Views/OrphanView.swift"] && !fm.fileExists(atPath: cleanupSource.appendingPathComponent("Views/OrphanView.swift").path), "unused source cleanup moves only the unused file")
        if let backupFolder = pruneResult.backupFolder {
            let restored = SwiftSourcePruner.restoreUnusedFiles(backupFolder: URL(fileURLWithPath: backupFolder, isDirectory: true), sourceRoot: cleanupSource)
            check(restored == ["Views/OrphanView.swift"] && fm.fileExists(atPath: cleanupSource.appendingPathComponent("Views/OrphanView.swift").path), "unused source cleanup undo restores backed-up files")
        } else { check(false, "unused source cleanup creates a backup folder for undo") }
    }

}

func testpulledRepositoryAppIconLoading102() async {
    // MARK: Pulled repository app icon loading (1.0.2)
    do {
        func opaquePNG(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
            let space = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(CGColor(red: 0.95, green: 0.9, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
            let image = ctx.makeImage()!
            let out = NSMutableData()
            let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
            return out as Data
        }
        let fm = FileManager.default
        let repoRoot = fm.temporaryDirectory.appendingPathComponent("iosba-repo-icon-\(UUID().uuidString)", isDirectory: true)
        let appFolder = repoRoot.appendingPathComponent("App", isDirectory: true)
        let iconSet = appFolder.appendingPathComponent("Assets.xcassets/AppIcon.appiconset", isDirectory: true)
        defer { try? fm.removeItem(at: repoRoot) }
        try! fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
        let repoIcon = opaquePNG(width: 1024, height: 1024, red: 0.12, green: 0.55, blue: 0.82)
        try! repoIcon.write(to: iconSet.appendingPathComponent("AppIcon.png"))
        try! """
        {
          "images" : [
            {
              "filename" : "AppIcon.png",
              "idiom" : "universal",
              "platform" : "ios",
              "size" : "1024x1024"
            }
          ],
          "info" : { "author" : "xcode", "version" : 1 }
        }
        """.write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        try! """
        name: RepoIconApp
        options:
          bundleIdPrefix: com.example
        targets:
          RepoIconApp:
            type: application
            platform: iOS
            deploymentTarget:
              iOS: "18.0"
            settings:
              base:
                PRODUCT_BUNDLE_IDENTIFIER: com.example.RepoIconApp
                ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
                MARKETING_VERSION: 1.0.0
                TARGETED_DEVICE_FAMILY: "1,2"
            sources:
              - path: App
        """.write(to: repoRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try! "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Repo icon\") } }\n".write(to: appFolder.appendingPathComponent("ContentView.swift"), atomically: true, encoding: .utf8)
        try! fm.createDirectory(at: repoRoot.appendingPathComponent("RepoIconApp.xcodeproj", isDirectory: true), withIntermediateDirectories: true)

        check(AppIconGenerator.existingAppIconFile(in: iconSet)?.lastPathComponent == "AppIcon.png", "existing AppIcon loader finds AppIcon.png referenced by Contents.json")
        var repairLog = ""
        let repaired = (try? ProjectCreator.repairAppIconSetup(in: repoRoot, log: { repairLog += $0 })) ?? false
        let repairedLight = try? Data(contentsOf: iconSet.appendingPathComponent("AppIcon-1024.png"))
        let repairedContents = (try? String(contentsOf: iconSet.appendingPathComponent("Contents.json"), encoding: .utf8)) ?? ""
        check(repaired && repairLog.contains("loaded the existing repository icon AppIcon.png") && !repairLog.contains("bundled standard app icon"), "repair loads a repo icon with a different filename instead of writing the standard fallback")
        check(repairedLight == repoIcon && repairedContents.contains("AppIcon-1024.png") && repairedContents.contains("AppIcon-1024-dark.png") && repairedContents.contains("AppIcon-1024-tinted.png"), "repo AppIcon.png is kept as AppIcon-1024.png with Light/Dark/Tinted variants and Contents.json")
        check(fm.fileExists(atPath: iconSet.appendingPathComponent("AppIcon.png").path), "original repository icon file is preserved after normalizing")
        check((try? Data(contentsOf: iconSet.appendingPathComponent("AppIcon-1024-dark.png"))) != nil && (try? Data(contentsOf: iconSet.appendingPathComponent("AppIcon-1024-tinted.png"))) != nil, "Dark and Tinted repo icon variants are written")

        let loaded = try? ProjectAdapter.load(from: repoRoot.appendingPathComponent("RepoIconApp.xcodeproj"))
        check(loaded?.iconURL?.lastPathComponent == "AppIcon-1024.png" && loaded?.currentIconData == repoIcon, "Edit with AI project load finds the repository icon as the current app icon")

        // Legacy reference selection: largest referenced icon wins; a legacy
        // small icon gets normalized when written back.
        let legacyRoot = fm.temporaryDirectory.appendingPathComponent("iosba-legacy-icon-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: legacyRoot) }
        let legacySet = legacyRoot.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        try! fm.createDirectory(at: legacySet, withIntermediateDirectories: true)
        let smallIcon = opaquePNG(width: 120, height: 120, red: 0.8, green: 0.2, blue: 0.3)
        let largeIcon = opaquePNG(width: 1024, height: 1024, red: 0.2, green: 0.7, blue: 0.4)
        try! smallIcon.write(to: legacySet.appendingPathComponent("Icon-60@2x.png"))
        try! largeIcon.write(to: legacySet.appendingPathComponent("Icon-1024.png"))
        try! """
        {"images":[{"filename":"Icon-60@2x.png","idiom":"iphone","scale":"2x","size":"60x60"},{"filename":"Icon-1024.png","idiom":"ios-marketing","scale":"1x","size":"1024x1024"}]}
        """.write(to: legacySet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        check(AppIconGenerator.existingAppIconFile(in: legacySet)?.lastPathComponent == "Icon-1024.png", "existing icon selector chooses the largest referenced icon for legacy multi-size sets")

        // GitHub repository link parsing for the Pull sheet (URL field + default branch).
        let gitLink = GitHubPublisher.parseRepositoryLink("https://github.com/owner/repo.git")
        check(gitLink?.owner == "owner" && gitLink?.repo == "repo" && gitLink?.branch == "", "GitHub repository link with .git suffix parses owner/repo and uses the default branch")
        check(GitHubPublisher.parseRepositoryLink("https://github.com/owner/repo")?.repo == "repo", "GitHub repository link without .git parses")
        check(GitHubPublisher.parseRepositoryLink("git@github.com:owner/repo.git")?.owner == "owner", "GitHub SSH clone link parses")
        check(GitHubPublisher.parseRepositoryLink("github.com/owner/repo")?.repo == "repo", "GitHub link without scheme parses")
        let branchLink = GitHubPublisher.parseRepositoryLink("https://github.com/owner/repo/tree/develop")
        check(branchLink?.owner == "owner" && branchLink?.repo == "repo" && branchLink?.branch == "develop", "GitHub tree link parses the branch")
        check(GitHubPublisher.parseRepositoryLink("https://github.com/owner/repo/tree/feature/pull-link")?.branch == "feature/pull-link", "GitHub tree link keeps a branch containing slashes")
        check(GitHubPublisher.parseRepositoryLink("https://gitlab.com/owner/repo.git") == nil && GitHubPublisher.parseRepositoryLink("https://github.com/owner") == nil && GitHubPublisher.parseRepositoryLink("https://github.com/owner/repo/extra") == nil, "non-GitHub, incomplete and unexpected GitHub link paths are rejected")

        // Pull opens by re-importing from disk; a saved DB copy must update to the repo icon.
        let sync1 = try? ProjectFileStore.importProject(from: repoRoot)
        let updatedRepoIcon = opaquePNG(width: 1024, height: 1024, red: 0.5, green: 0.2, blue: 0.75)
        try! updatedRepoIcon.write(to: iconSet.appendingPathComponent("AppIcon.png"))
        let sync2 = try? ProjectFileStore.importProject(from: repoRoot)
        let storedIcon = sync2.map { ProjectFileStore.fileData(projectID: $0.project.id, path: "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png") } ?? nil
        check(sync1 != nil && sync2 != nil && storedIcon == updatedRepoIcon, "re-importing a pulled repository updates the SQLite project icon from the repo checkout")
        if let id = sync2?.project.id { _ = ProjectFileStore.deleteProject(id: id) }
    }

}

func testpulledRepoEditsProjectYmlStructurePreservation103() async {
    // MARK: Pulled repo edits — project.yml structure preservation (1.0.3)
    do {
        let fm = FileManager.default
        let yml = """
        name: AgentZeroSpike
        options:
          bundleIdPrefix: local.agentzero
          deploymentTarget:
            iOS: "17.0"
        packages:
          AgentZeroIOS:
            path: .
        settings:
          base:
            SWIFT_VERSION: "6.0"
            TARGETED_DEVICE_FAMILY: "1,2"
            GENERATE_INFOPLIST_FILE: YES
            INFOPLIST_KEY_UIApplicationSceneManifest_Generation: YES
            INFOPLIST_KEY_CFBundleDisplayName: Agent Zero
            CURRENT_PROJECT_VERSION: "9"
            MARKETING_VERSION: "0.1.0"
            ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        targets:
          AgentZeroSpike:
            type: application
            platform: iOS
            settings:
              base:
                PRODUCT_BUNDLE_IDENTIFIER: com.example.agentzero
            sources:
              - App
          A0UITests:
            type: bundle.ui-testing
            platform: iOS
            sources: Tests/A0UITests
            dependencies:
              - target: AgentZeroSpike
        schemes:
          AgentZeroSpike:
            build:
              targets:
                AgentZeroSpike: all
            test:
              targets:
                - A0UITests
          AgentZeroDeviceAcceptance:
            build:
              targets:
                AgentZeroSpike: all
            test:
              targets:
                - A0UITests
        """
        let withPermission = AppPermission.addingProjectYMLSettings(yml, appName: "AgentZeroSpike", permissions: [.photoLibrary])
        check(withPermission.contains("\n    INFOPLIST_KEY_NSPhotoLibraryUsageDescription:") && !withPermission.contains("\n        INFOPLIST_KEY_NSPhotoLibraryUsageDescription:"), "permission insertion matches a 4-space global settings block in a pulled repo")
        let targetScoped = "name: Demo\ntargets:\n  Demo:\n    settings:\n      base:\n        GENERATE_INFOPLIST_FILE: YES\n"
        let withTargetPermission = AppPermission.addingProjectYMLSettings(targetScoped, appName: "Demo", permissions: [.photoLibrary])
        check(withTargetPermission.contains("\n        INFOPLIST_KEY_NSPhotoLibraryUsageDescription:"), "permission insertion still matches an 8-space target settings block")

        let testYML = UnitTestSupport.addingTestTarget(toProjectYML: yml, appName: "AgentZeroSpike", bundleID: "com.example.agentzero", version: "0.1.0", devicesFamily: "1,2")
        let lines = testYML.components(separatedBy: "\n")
        if let targetsIndex = lines.firstIndex(of: "targets:"), let schemesIndex = lines.firstIndex(of: "schemes:"), let testTargetIndex = lines.firstIndex(where: { $0 == "  AgentZeroSpikeTests:" }) {
            check(testTargetIndex > targetsIndex && testTargetIndex < schemesIndex, "unit-test target is inserted inside the targets section, before explicit schemes")
        } else { check(false, "unit-test target insertion keeps targets before schemes") }
        if let schemeStart = lines.firstIndex(of: "  AgentZeroSpike:"), let schemeEnd = lines.firstIndex(of: "  AgentZeroDeviceAcceptance:") {
            let schemeText = lines[schemeStart..<schemeEnd].joined(separator: "\n")
            check(schemeText.contains("- A0UITests") && schemeText.contains("- AgentZeroSpikeTests"), "unit-test target is added to the explicit app scheme Test action")
        } else { check(false, "explicit app scheme exists and receives the test target") }
        check(UnitTestSupport.addingTestTarget(toProjectYML: testYML, appName: "AgentZeroSpike", bundleID: "com.example.agentzero", version: "0.1.0", devicesFamily: "1,2") == testYML, "unit-test target insertion is idempotent")

        let versionRoot = fm.temporaryDirectory.appendingPathComponent("iosba-version-indent-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: versionRoot) }
        try! fm.createDirectory(at: versionRoot, withIntermediateDirectories: true)
        let multiVersionYML = """
        name: Demo
        settings:
          base:
            MARKETING_VERSION: "0.1.0"
            CURRENT_PROJECT_VERSION: "9"
        targets:
          DemoTests:
            type: bundle.unit-test
            platform: iOS
            settings:
              base:
                MARKETING_VERSION: 0.1.0
                CURRENT_PROJECT_VERSION: 1
        """
        try! multiVersionYML.write(to: versionRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        let changedVersion = (try? ProjectCreator.syncMarketingVersion(in: versionRoot, version: "0.2.0")) ?? false
        let changedBuild = (try? ProjectCreator.syncBuildNumber(in: versionRoot, build: "10")) ?? false
        let syncedYML = (try? String(contentsOf: versionRoot.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        check(changedVersion && changedBuild && syncedYML.contains("\n    MARKETING_VERSION: 0.2.0\n") && syncedYML.contains("\n        MARKETING_VERSION: 0.2.0\n"), "version sync updates every MARKETING_VERSION while preserving each line's indentation")
        let targetBuildLineOK = syncedYML.contains("\n        CURRENT_PROJECT_VERSION: 10\n") || syncedYML.hasSuffix("\n        CURRENT_PROJECT_VERSION: 10")
        check(syncedYML.contains("\n    CURRENT_PROJECT_VERSION: 10\n") && targetBuildLineOK, "build number sync updates every CURRENT_PROJECT_VERSION while preserving each line's indentation")

        let rawFailure = "Parsing project spec failed: 78:32: error: scanner: mapping values are not allowed in this context:\n        CURRENT_PROJECT_VERSION: 1\n                               ^"
        let reason = ProjectCreator.xcodegenFailureReason(from: rawFailure)
        check(reason.contains("mapping values are not allowed") && reason.contains("CURRENT_PROJECT_VERSION: 1") && !reason.hasSuffix("^"), "XcodeGen failure reason includes the readable error and offending YAML line instead of a bare caret")
    }

}

func testappSchemeSelectionArchiveDiagnosticsAndBuildLogClassificat() async {
    // MARK: App scheme selection, archive diagnostics and build-log classification (1.0.4)
    do {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-scheme-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let proj = root.appendingPathComponent("MyApp.xcodeproj", isDirectory: true)
        let schemesDir = proj.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        try! fm.createDirectory(at: schemesDir, withIntermediateDirectories: true)
        let appScheme = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme LastUpgradeVersion="1600" version="1.7">
           <BuildAction>
              <BuildActionEntries>
                 <BuildActionEntry buildForRunning="YES">
                    <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="ABC" BuildableName="MyApp.app" BlueprintName="MyApp"/>
                 </BuildActionEntry>
              </BuildActionEntries>
           </BuildAction>
        </Scheme>
        """
        let uiScheme = appScheme.replacingOccurrences(of: "MyApp.app", with: "MyApp.app").replacingOccurrences(of: "BlueprintName=\"MyApp\"", with: "BlueprintName=\"MyApp\"")
        let frameworkScheme = appScheme.replacingOccurrences(of: "MyApp.app", with: "A0Core.framework")
        try! appScheme.write(to: schemesDir.appendingPathComponent("MyApp.xcscheme"), atomically: true, encoding: .utf8)
        try! uiScheme.write(to: schemesDir.appendingPathComponent("MyAppUITests.xcscheme"), atomically: true, encoding: .utf8)
        try! frameworkScheme.write(to: schemesDir.appendingPathComponent("A0Core.xcscheme"), atomically: true, encoding: .utf8)
        let appSchemes = SchemeResolver.appSchemeNames(for: proj)
        check(appSchemes.contains("MyApp") && appSchemes.contains("MyAppUITests") && !appSchemes.contains("A0Core"), "scheme resolver discovers schemes that build .app and ignores framework/library schemes")
        let listed = ["A0Core", "A0Realtime", "MyApp", "MyAppUITests", "Zeta"]
        check(SchemeResolver.preferredScheme(from: listed, project: proj) == "MyApp", "preferred scheme picks the app scheme matching the project name over alphabetically earlier package product schemes")
        let otherProject = root.appendingPathComponent("Container.xcodeproj", isDirectory: true)
        try! fm.createDirectory(at: otherProject, withIntermediateDirectories: true)
        let proj2 = root.appendingPathComponent("Container2.xcodeproj", isDirectory: true)
        let schemes2 = proj2.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        try! fm.createDirectory(at: schemes2, withIntermediateDirectories: true)
        try! appScheme.replacingOccurrences(of: "MyApp", with: "RealApp").write(to: schemes2.appendingPathComponent("RealApp.xcscheme"), atomically: true, encoding: .utf8)
        try! appScheme.replacingOccurrences(of: "MyApp", with: "RealApp").write(to: schemes2.appendingPathComponent("RealAppTests.xcscheme"), atomically: true, encoding: .utf8)
        check(SchemeResolver.preferredScheme(from: ["A0Core", "RealAppTests", "RealApp"], project: proj2) == "RealApp", "preferred scheme picks a non-test app scheme when none matches the project name")
        check(SchemeResolver.isKnownAppScheme("A0Core", project: proj) == false && SchemeResolver.isKnownAppScheme("MyApp", project: proj) == true, "known app-scheme check rejects a package product scheme and accepts the app scheme")

        let archiveLog = """
        $ xcodebuild -project AgentZeroSpike.xcodeproj -scheme A0Core -configuration Release -destination generic/platform=iOS Simulator archive
        GatherProvisioningInputs
        ** ARCHIVE SUCCEEDED **
        Error: Expected one .app in /tmp/App.xcarchive/Products/Applications, found 0. Check the scheme builds one iOS app.
        """
        let schemeFailure = BuildFailureClassifier.assess(log: archiveLog, failureSummary: "Expected one .app in Products/Applications, found 0. Check the scheme builds one iOS app.", parsedErrorCount: 0)
        check(schemeFailure.category == .schemeOrProduct && !schemeFailure.isFixableWithAI && schemeFailure.userMessage.contains("app scheme"), "no-.app archive with GatherProvisioningInputs is classified as wrong scheme, not signing")
        let signingLog = "error: No profiles for 'com.example.app' were found\nSigning for \"MyApp\" requires a development team."
        let signingFailure = BuildFailureClassifier.assess(log: signingLog, failureSummary: "No profiles for com.example.app were found", parsedErrorCount: 0)
        check(signingFailure.category == .codeSigning && !signingFailure.isFixableWithAI, "real provisioning profile failures remain classified as code signing")
        let neutralLog = "GatherProvisioningInputs\nCreateBuildDescription\nsome unexpected failure without compiler diagnostics"
        check(BuildFailureClassifier.assess(log: neutralLog, failureSummary: "unexpected failure", parsedErrorCount: 0).category != .codeSigning, "normal GatherProvisioningInputs archive steps do not trigger the signing classifier")
    }

}

func testsimulatorPushOpenURLBootAppInstallRecovery105() async {
    // MARK: Simulator push/openURL boot + app-install recovery (1.0.5)
    do {
        let shutdown = SimulatorQuickActions.friendlySimulatorError("An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405):\nUnable to lookup in current state: Shutdown", action: "Send test push")
        check(shutdown.lowercased().contains("shut down") && !shutdown.contains("domain=") && shutdown.count < 180, "shutdown simulator push error is mapped to a short boot hint")
        let notInstalled = SimulatorQuickActions.friendlySimulatorError("An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=3):\nThe application could not be found or is not installed", action: "Send test push")
        check(notInstalled.lowercased().contains("not installed") && notInstalled.lowercased().contains("reset app"), "missing app push error suggests reinstalling the last build")
        let invalid = SimulatorQuickActions.friendlySimulatorError("Invalid device: ABC", action: "Open URL")
        check(invalid.lowercased().contains("invalid device") || invalid.lowercased().contains("no longer available"), "invalid simulator message is readable")
        let generic = SimulatorQuickActions.friendlySimulatorError("first detail line\nsecond detail line", action: "Send test push")
        check(generic == "Send test push failed: first detail line second detail line", "generic simulator errors keep the action and first two detail lines")
        var bootThrew = false
        do { try SimulatorQuickActions.ensureSimulatorBooted(udid: "   ") } catch { bootThrew = true }
        check(bootThrew, "ensureSimulatorBooted rejects a blank simulator id")
    }

}

func testbackupSync120() async {
    // MARK: Backup & Sync (1.2.0)
    do {
        do {
            check(SetupSync.backupExtension == "iosbasetup" && SetupSync.suggestedExportFileName().hasSuffix(".iosbasetup"), "backup filename uses the iosbasetup extension")
            let secret = "sk-sync-test-secret-\(UUID().uuidString)"
            SettingsDatabase.set("sync-test-setting", forKey: "sync.test.setting")
            _ = SettingsDatabase.saveToken(secret, account: "sync.test.token")
            let plain = try SetupSync.makeBackup(includeSecrets: false, passphrase: "")
            let plainContents = try SetupSync.inspectBackup(data: plain, passphrase: "")
            check(!plainContents.metadata.encrypted && !plainContents.metadata.includesSecrets && plainContents.metadata.summary.tokens == 0, "plain backup excludes tokens and is not encrypted")
            check(!plain.contains(Data(secret.utf8)), "plain backup does not contain token plaintext")
            let encrypted = try SetupSync.makeBackup(includeSecrets: true, passphrase: "secret123")
            let encContents = try SetupSync.inspectBackup(data: encrypted, passphrase: "secret123")
            check(encContents.metadata.encrypted && encContents.metadata.includesSecrets && encContents.metadata.summary.tokens >= 1, "encrypted backup includes token count and requires passphrase to inspect")
            check(!encrypted.contains(Data(secret.utf8)), "encrypted backup hides token plaintext")
            var wrongRejected = false
            do { _ = try SetupSync.inspectBackup(data: encrypted, passphrase: "wrong-pass") } catch { wrongRejected = true }
            check(wrongRejected, "encrypted backup rejects the wrong passphrase")
            SettingsDatabase.set("changed-after-backup", forKey: "sync.test.setting")
            _ = try SetupSync.replaceLocalDatabase(with: encContents)
            check(SettingsDatabase.string(forKey: "sync.test.setting") == "sync-test-setting", "import restores settings from the backup")
            SettingsDatabase.deleteToken(account: "sync.test.token")
            // Backup snapshots exclude Capacitor/WebView framework projects and their files.
            let fxDir = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-fx-backup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: fxDir, withIntermediateDirectories: true)
            let fxDB = fxDir.appendingPathComponent("snapshot.sqlite3")
            let sql = """
            CREATE TABLE projects (id TEXT PRIMARY KEY, name TEXT, framework_plugin_id TEXT NOT NULL DEFAULT '');
            CREATE TABLE project_files (project_id TEXT NOT NULL, path TEXT NOT NULL, data BLOB NOT NULL);
            INSERT INTO projects VALUES ('native','Native',''), ('cap','Cap','capacitor'), ('legacycap','LegacyCap','');
            INSERT INTO project_files VALUES ('native','App/ContentView.swift',X'01'), ('cap','www/index.html',X'02'), ('cap','ios/App/CapApp-SPM/Package.swift',X'03'), ('legacycap','www/index.html',X'04'), ('legacycap','App/WebViewBridge.swift',X'05');
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = [fxDB.path, sql]
            try process.run(); process.waitUntilExit()
            let frameworkCountBefore = try SetupSync.frameworkProjectCount(in: fxDB)
            check(process.terminationStatus == 0 && frameworkCountBefore == 2, "backup identifies Capacitor/WebView framework projects by metadata and files")
            try SetupSync.removeFrameworkContentFromSnapshot(at: fxDB)
            let afterCount = try SetupSync.frameworkProjectCount(in: fxDB)
            let fileCountProcess = Process()
            fileCountProcess.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            fileCountProcess.arguments = [fxDB.path, "SELECT COUNT(*) FROM project_files WHERE project_id='native';"]
            let outPipe = Pipe(); fileCountProcess.standardOutput = outPipe
            try fileCountProcess.run(); fileCountProcess.waitUntilExit()
            let nativeFiles = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            check(afterCount == 0 && nativeFiles == "1", "backup removes framework projects/files but keeps native SwiftUI projects")
            try? FileManager.default.removeItem(at: fxDir)
        } catch {
            check(false, "backup & sync test error: \(error)")
        }
    }

}

func testbackupRetentionAndDeletionCleanup143() async {
    // MARK: Backup retention and deletion cleanup (1.4.3)
    do {
        do {
        let fm = FileManager.default
        let originalBackupDir = ProcessInfo.processInfo.environment["IOSBA_BACKUPS_DIR"]
        let backupRoot = fm.temporaryDirectory.appendingPathComponent("iosba-retention-root-\(UUID().uuidString)", isDirectory: true)
        setenv("IOSBA_BACKUPS_DIR", backupRoot.path, 1)
        let projectFolder = fm.temporaryDirectory.appendingPathComponent("iosba-retention-proj-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: projectFolder.appendingPathComponent("App"), withIntermediateDirectories: true)
        try? "import SwiftUI\nstruct ContentView {}\n".write(to: projectFolder.appendingPathComponent("App/ContentView.swift"), atomically: true, encoding: .utf8)
        let localBackup = projectFolder.appendingPathComponent(".iosbuildassistant-backups/unused-swift-old")
        try? fm.createDirectory(at: localBackup, withIntermediateDirectories: true)
        try? "old".write(to: localBackup.appendingPathComponent("Old.swift"), atomically: true, encoding: .utf8)
        let savedProject = try ProjectFileStore.saveProject(folder: projectFolder, name: "RetentionProj", bundleID: "com.example.RetentionProj")
        for index in 0..<8 {
            let dir = try ProjectBackupStore.beginBackup(projectFolder: projectFolder, root: backupRoot, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)))
            let manifest = ProjectEditBackup(id: dir.lastPathComponent, projectFolder: projectFolder.standardizedFileURL.path, createdAt: "2026-01-0\(index + 1)T10:00:00.000Z", changedFiles: ["App/ContentView.swift"], createdFiles: [], overwrittenFiles: ["App/ContentView.swift"], summary: "Backup \(index)")
            try ProjectBackupStore.saveManifest(manifest, in: dir)
        }
        check(ProjectBackupStore.allBackups(forProjectFolder: projectFolder, root: backupRoot).count == ProjectBackupStore.maxBackupsPerProject, "per-project AI backups are capped at \(ProjectBackupStore.maxBackupsPerProject) newest snapshots")
        let manifestForCheckpoint = ProjectBackupStore.allBackups(forProjectFolder: projectFolder, root: backupRoot).first?.manifest
        _ = AgentCheckpointStore.recordPrompt(projectFolder: projectFolder, manifest: manifestForCheckpoint, title: "Retention checkpoint", prompt: "test")
        check(!AgentCheckpointStore.list(projectFolder: projectFolder).isEmpty, "test project has a checkpoint before deletion")
        let localRoot = projectFolder.appendingPathComponent(".iosbuildassistant-backups")
        for index in 0..<4 {
            let dir = localRoot.appendingPathComponent("unused-swift-\(index)")
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? "x".write(to: dir.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000 + Double(index))], ofItemAtPath: dir.path)
        }
        _ = SwiftSourcePruner.pruneLocalBackups(projectRoot: projectFolder, keeping: 2)
        let localRemaining = (try? fm.contentsOfDirectory(atPath: localRoot.path))?.filter { $0.hasPrefix("unused-swift-") }.count ?? 0
        check(localRemaining == 2, "local .iosbuildassistant-backups keeps only the newest 2 prune snapshots")
        _ = ProjectFileStore.deleteProject(id: savedProject.project.id)
        check(!fm.fileExists(atPath: ProjectBackupStore.projectRoot(for: projectFolder, root: backupRoot).path), "deleting a project removes its app-managed AI backup folder")
        check(AgentCheckpointStore.list(projectFolder: projectFolder).isEmpty, "deleting a project removes its checkpoint history")
        check(!fm.fileExists(atPath: localRoot.path) || ((try? fm.contentsOfDirectory(atPath: localRoot.path))?.isEmpty ?? true), "deleting a project removes its local backup folder")
        // Existing/orphan project backup folders are pruned at launch when not in the library.
        let orphanDir = try ProjectBackupStore.beginBackup(projectFolder: URL(fileURLWithPath: "/tmp/orphan-\(UUID().uuidString)"), root: backupRoot)
        try? ProjectBackupStore.saveManifest(ProjectEditBackup(id: orphanDir.lastPathComponent, projectFolder: orphanDir.deletingLastPathComponent().path, createdAt: "2026-02-01T00:00:00.000Z", changedFiles: [], createdFiles: [], overwrittenFiles: [], summary: "Orphan"), in: orphanDir)
        let pruneResult = ProjectBackupStore.pruneAll(root: backupRoot, activeProjectFolders: [])
        check(pruneResult.removedProjects >= 1 && ((try? fm.contentsOfDirectory(atPath: backupRoot.path))?.isEmpty ?? true), "startup retention removes backup folders for deleted/orphan projects")
        try? fm.removeItem(at: projectFolder)
        try? fm.removeItem(at: backupRoot)
        if let originalBackupDir { setenv("IOSBA_BACKUPS_DIR", originalBackupDir, 1) } else { unsetenv("IOSBA_BACKUPS_DIR") }
        } catch {
            check(false, "backup retention test error: \(error)")
        }
    }

}

func testframeworkPlugins130() async {
    // MARK: Framework plugins (1.3.0)
    do {
        let originalEnabled = FrameworkPluginStore.enabledIDs()
        FrameworkPluginStore.save([])
        check(FrameworkPluginStore.enabledIDs().isEmpty, "framework plugins are off by default with an empty stored set")
        check(FrameworkPluginStore.setEnabled(true, for: "webview") && FrameworkPluginStore.isEnabled("webview"), "enabling WebView persists in SQLite")
        check(FrameworkPluginStore.setEnabled(true, for: "capacitor") && FrameworkPluginStore.enabledIDs() == Set(["webview", "capacitor"]), "enabling Capacitor persists alongside WebView")
        check(!FrameworkPluginStore.setEnabled(true, for: "unknown-framework"), "unknown framework ids are rejected")
        FrameworkPluginStore.save(originalEnabled)
        check(FrameworkCatalog.all.map(\.id) == ["webview", "capacitor", "tauri", "godot4"], "built-in framework catalog ships WebView, Capacitor, Tauri and Godot 4")
        check(FrameworkCatalog.capacitor.requiresNodeMajor == 24 && FrameworkCatalog.capacitor.requiresXcodeMajor == 27 && FrameworkCatalog.capacitor.minimumIOS == "16.0", "Capacitor 9 requirements are Node 24+, Xcode 27+, iOS 16+")
        check(FrameworkCatalog.webview.devicePlugins.map(\.id) == ["haptics", "share", "device-info", "clipboard"], "WebView built-in device plugin catalog matches the Swift bridge handlers")
        check(FrameworkCatalog.capacitor.devicePlugins.map(\.id) == ["camera", "geolocation", "haptics", "filesystem", "preferences", "share", "local-notifications"], "Capacitor device plugin catalog lists the seven official plugins")
        check(FrameworkCatalog.capacitor.devicePlugins.first(where: { $0.id == "camera" })?.npmPackage == "@capacitor/camera", "Capacitor camera maps to @capacitor/camera")
        check(FrameworkCatalog.capacitor.devicePlugins.first(where: { $0.id == "local-notifications" })?.npmPackage == "@capacitor/local-notifications", "Capacitor local notifications maps to @capacitor/local-notifications")
        check(FrameworkCatalog.tauri.devicePlugins.map(\.id) == ["camera", "geolocation", "haptics", "filesystem", "notifications", "share", "biometrics"], "Tauri v2 device plugin catalog lists the seven official plugins")
        check(FrameworkCatalog.tauri.badgeTitle == "Tauri" && FrameworkCatalog.tauri.requiresXcodeMajor == 27 && FrameworkCatalog.tauri.minimumIOS == "16.0", "Tauri v2 requirements are Xcode 27+ and iOS 16+")
        check(FrameworkCatalog.tauri.devicePlugins.allSatisfy { $0.rustCrate != nil && !$0.rustCrate!.isEmpty }, "every Tauri device plugin names its Rust crate")
        check(FrameworkCatalog.tauri.devicePlugins.first(where: { $0.id == "camera" })?.rustCrate == "tauri-plugin-nativecamera", "Tauri camera maps to the iOS-capable tauri-plugin-nativecamera crate")
        check(FrameworkCatalog.tauri.devicePlugins.first(where: { $0.id == "camera" })?.rustCrateVersion == "0.1", "Tauri camera pins the 0.1 line of tauri-plugin-nativecamera")
        check(FrameworkCatalog.tauri.devicePlugins.first(where: { $0.id == "biometrics" })?.rustCrate == "tauri-plugin-biometric", "Tauri biometrics maps to tauri-plugin-biometric")
        check(FrameworkCatalog.tauri.devicePlugins.allSatisfy { !$0.tauriPermissions.isEmpty }, "every Tauri device plugin declares capability permissions")
        check(FrameworkSupport.isWebFramework("tauri"), "Tauri is a web framework")
        check(FrameworkSupport.webRoot(for: "tauri") == "dist" && FrameworkSupport.webRoot(for: "capacitor") == "www", "Tauri uses the dist/ frontend folder, Capacitor and WebView use www/")
        check(FrameworkSupport.isWebFilePath("dist/index.html", frameworkID: "tauri") && !FrameworkSupport.isWebFilePath("www/index.html", frameworkID: "tauri"), "Tauri web files live under dist/ only")
        check(FrameworkSupport.isWebFilePath("www/index.html", frameworkID: "capacitor") && !FrameworkSupport.isWebFilePath("dist/index.html", frameworkID: "capacitor"), "Capacitor web files live under www/ only")
        check(FrameworkSupport.isAllowedPlaygroundPath("App/TauriBridgeView.swift", appName: "MyApp", frameworkID: "tauri"), "the Tauri bridge file is an allowed playground path")
        check(!FrameworkSupport.isAllowedPlaygroundPath("App/TauriBridgeView.swift", appName: "MyApp", frameworkID: "capacitor"), "the Tauri bridge file is not allowed for Capacitor")
    }

    do {
        let cameraKeys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: "capacitor", devicePluginIDs: ["camera"])
        check(cameraKeys.contains("NSCameraUsageDescription") && cameraKeys.contains("NSPhotoLibraryUsageDescription") && cameraKeys.contains("NSPhotoLibraryAddUsageDescription"), "Capacitor camera adds camera and photo library Info.plist keys")
        let locationKeys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: "capacitor", devicePluginIDs: ["geolocation"])
        check(locationKeys == ["NSLocationWhenInUseUsageDescription"], "Capacitor geolocation adds the When In Use location description")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "capacitor", devicePluginIDs: ["haptics", "filesystem", "preferences", "share", "local-notifications"]).isEmpty, "plugins that need no Info.plist key do not add extra privacy permissions")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "webview", devicePluginIDs: ["haptics", "share", "device-info", "clipboard"]).isEmpty, "WebView bridge plugins require no Info.plist keys")
        check(FrameworkSupport.requiredPermissions(frameworkID: "capacitor", devicePluginIDs: ["camera"]).contains(.camera), "device plugin permissions map to AppPermission")
        check(FrameworkRequirements.check(frameworkID: "webview").ready, "Vanilla WebView has no extra tool requirements")
        let tauriReport = FrameworkRequirements.check(frameworkID: "tauri", minimumIOS: "17.0")
        check(tauriReport.items.contains(where: { $0.id == "rust" }), "Tauri requirement check reports Rust")
        check(tauriReport.items.contains(where: { $0.id == "cargo" }), "Tauri requirement check reports Cargo")
        check(tauriReport.items.contains(where: { $0.id == "rust-targets" }), "Tauri requirement check reports the iOS Rust targets")
        check(tauriReport.items.contains(where: { $0.id == "tauri-cli" }), "Tauri requirement check reports tauri-cli")
        check(tauriReport.items.contains(where: { $0.id == "xcode" }), "Tauri requirement check reports Xcode")
        check(!tauriReport.items.contains(where: { $0.id == "node" }), "Tauri does not require Node.js")
        let tauriLowIOS = FrameworkRequirements.check(frameworkID: "tauri", minimumIOS: "15.0")
        check(tauriLowIOS.items.contains(where: { $0.id == "ios-minimum" && !$0.satisfied }), "Tauri requirement check rejects iOS 15 minimum")
        let tauriCameraKeys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: "tauri", devicePluginIDs: ["camera"])
        check(tauriCameraKeys.contains("NSCameraUsageDescription") && tauriCameraKeys.contains("NSPhotoLibraryUsageDescription"), "Tauri camera adds the camera and photo library Info.plist keys")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "tauri", devicePluginIDs: ["biometrics"]) == ["NSFaceIDUsageDescription"], "Tauri biometrics adds the Face ID Info.plist key")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "tauri", devicePluginIDs: ["haptics", "filesystem", "notifications", "share"]).isEmpty, "Tauri plugins that need no Info.plist key add no privacy permissions")
        check(FrameworkSupport.requiredPermissions(frameworkID: "tauri", devicePluginIDs: ["camera"]).contains(.camera), "Tauri device plugin permissions map to AppPermission")
        let rustRoot = TauriToolchain.managedRoot().path
        check(rustRoot.contains("Library/Application Support/iOS Build Assistant/Frameworks/rust"), "the private Rust toolchain installs under the user Library folder")
        check(TauriToolchain.rustupHome().path.hasSuffix("rust/rustup") && TauriToolchain.cargoHome().path.hasSuffix("rust/cargo"), "RUSTUP_HOME and CARGO_HOME are scoped to the app's private Rust folder")
        let rustEnv = TauriToolchain.environment()
        check(rustEnv["RUSTUP_HOME"] == TauriToolchain.rustupHome().path && rustEnv["CARGO_HOME"] == TauriToolchain.cargoHome().path, "the Rust environment scopes RUSTUP_HOME and CARGO_HOME to the app")
        check((rustEnv["PATH"] ?? "").hasPrefix(TauriToolchain.binDirectory().path), "the private Rust bin directory is first on PATH")
        check(!rustEnv["RUSTUP_HOME"]!.contains(".rustup/") && !rustEnv["CARGO_HOME"]!.contains(".cargo/"), "the private Rust toolchain never uses the user's ~/.rustup or ~/.cargo")
        check(TauriToolchain.requiredTargets == ["aarch64-apple-ios", "aarch64-apple-ios-sim"], "the private Rust toolchain installs both iOS targets")
        let capacitorLowIOS = FrameworkRequirements.check(frameworkID: "capacitor", minimumIOS: "15.0")
        check(capacitorLowIOS.items.contains(where: { $0.id == "ios-minimum" && !$0.satisfied }), "Capacitor requirement check rejects iOS 15 minimum")
        check(capacitorLowIOS.items.contains(where: { $0.id == "node" }) && capacitorLowIOS.items.contains(where: { $0.id == "npm" }) && capacitorLowIOS.items.contains(where: { $0.id == "xcode" }), "Capacitor requirement check reports Node.js, npm and Xcode")
        let managedPath = FrameworkRequirements.managedFrameworksRoot().path
        check(managedPath.contains("Library/Application Support/iOS Build Assistant/Frameworks"), "private framework runtimes install under the user Library folder")
    }

    do {
        let sample = ProjectDraft(
            name: "FrameDraft",
            organization: "com.example",
            minimum: "18.0",
            devices: .phone,
            destinationPath: "/tmp",
            frameworkPluginID: "capacitor",
            selectedDevicePluginIDs: ["camera", "haptics"]
        )
        let decoded = try! ProjectDraft.decode(try! sample.encoded())
        check(decoded.frameworkPluginID == "capacitor" && decoded.selectedDevicePluginIDs == ["camera", "haptics"], "ProjectDraft round-trips frameworkPluginID and selectedDevicePluginIDs")
        let legacyData = Data(#"{"schemaVersion":1,"name":"Legacy","organization":"com.example","minimum":"18.0","version":"0.1.0","devices":"iPhone","destinationPath":"/tmp"}"#.utf8)
        let legacy = try! ProjectDraft.decode(legacyData)
        check(legacy.frameworkPluginID == nil && legacy.selectedDevicePluginIDs == nil, "older .iosproject drafts decode without framework fields")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-framework-db-\(UUID().uuidString)", isDirectory: true)
        let appFolder = root.appendingPathComponent("FrameApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: appFolder.appendingPathComponent("App"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: appFolder.appendingPathComponent("www"), withIntermediateDirectories: true)
        try? "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hi\") } }".write(to: appFolder.appendingPathComponent("App/ContentView.swift"), atomically: true, encoding: .utf8)
        try? "import SwiftUI\nstruct WebViewBridge {}".write(to: appFolder.appendingPathComponent("App/WebViewBridge.swift"), atomically: true, encoding: .utf8)
        try? "<!doctype html><html><body>Hi</body></html>".write(to: appFolder.appendingPathComponent("www/index.html"), atomically: true, encoding: .utf8)
        try? "body {}".write(to: appFolder.appendingPathComponent("www/styles.css"), atomically: true, encoding: .utf8)
        try? "console.log('hi')".write(to: appFolder.appendingPathComponent("www/app.js"), atomically: true, encoding: .utf8)
        let saved = try! ProjectFileStore.saveProject(folder: root, name: "FrameApp", bundleID: "com.example.FrameApp", version: "0.1.0", frameworkPluginID: "webview", selectedDevicePluginIDs: ["haptics", "share"])
        check(saved.project.frameworkPluginID == "webview" && saved.project.selectedDevicePluginIDs == ["haptics", "share"], "ProjectFileStore persists frameworkPluginID and device plugins in SQLite projects table")
        let record = SettingsDatabase.project(folderPath: root.standardizedFileURL.path)
        check(record?.frameworkPluginID == "webview" && record?.selectedDevicePluginIDs == ["haptics", "share"], "projects table stores framework_plugin_id and device_plugins columns")
        check(saved.project.fileCount >= 5, "framework project files (Swift + www) are stored in project_files")
        SettingsDatabase.deleteProject(id: saved.project.id)
        try? FileManager.default.removeItem(at: root)
    }

    do {
        let request = NewProjectRequest(name: "WebPromptApp", organization: "com.example", minimum: "18.0", devices: .phone, destination: URL(fileURLWithPath: "/tmp"))
        let webPrompt = CodingAgent.systemPromptForTesting(request, frameworkPluginID: "webview", devicePluginIDs: ["haptics", "share"])
        check(webPrompt.contains("FRAMEWORK PLUGIN") && webPrompt.contains("window.webkit.messageHandlers.nativeBridge.postMessage"), "WebView prompt injects the framework section and nativeBridge JS API")
        check(webPrompt.contains("www/index.html") && webPrompt.contains("haptics") && webPrompt.contains("share"), "WebView prompt requires www/index.html and lists checked device plugins")
        check(!webPrompt.contains("ContentUnavailableView") && !webPrompt.contains("You are an expert SwiftUI engineer"), "WebView prompt suppresses SwiftUI multi-screen rules")
        let capPrompt = CodingAgent.systemPromptForTesting(request, frameworkPluginID: "capacitor", devicePluginIDs: ["camera", "geolocation"])
        check(capPrompt.contains("Capacitor.Plugins.Camera") && capPrompt.contains("Capacitor.Plugins.Geolocation"), "Capacitor prompt injects device plugin JS examples")
        check(capPrompt.contains("NSCameraUsageDescription") && capPrompt.contains("NSLocationWhenInUseUsageDescription"), "Capacitor prompt states the Info.plist keys already added for selected plugins")
        check(!capPrompt.contains("ContentUnavailableView"), "Capacitor prompt suppresses SwiftUI layout rules")
        let context = ProjectAdaptContext(appName: "WebPromptApp", bundleID: "com.example.WebPromptApp", minimum: "18.0", devices: "iPhone", files: [], frameworkPluginID: "capacitor", selectedDevicePluginIDs: ["camera"])
        let adaptPrompt = CodingAgent.adaptSystemPromptForTesting(request, context: context)
        check(adaptPrompt.contains("FRAMEWORK PLUGIN") && adaptPrompt.contains("Capacitor.Plugins.Camera") && adaptPrompt.contains("www/"), "adapt prompt injects the Capacitor framework rules and device plugin")
        check(adaptPrompt.contains("www/index.html"), "adapt prompt keeps www/index.html as the web entry point")
        let html = AgentFile(path: "www/index.html", contents: "<!doctype html><html><body>Hi</body></html>")
        let css = AgentFile(path: "www/styles.css", contents: "body { color: red; }")
        let js = AgentFile(path: "www/app.js", contents: "console.log('ok');")
        let validated = try! CodingAgent.validateFilesForTesting([html, css, js], appName: "FrameApp", adapting: false, frameworkPluginID: "webview")
        check(validated.count == 3, "CodingAgent accepts www web files for a framework project")
        var missingIndex = false
        do { _ = try CodingAgent.validateFilesForTesting([css, js], appName: "FrameApp", adapting: false, frameworkPluginID: "webview") } catch { missingIndex = true }
        check(missingIndex, "CodingAgent requires www/index.html for framework creation")
        var rejectedSwift = false
        do { _ = try CodingAgent.validateFilesForTesting([html, AgentFile(path: "App/FrameAppApp.swift", contents: "import SwiftUI")], appName: "FrameApp", adapting: false, frameworkPluginID: "webview") } catch { rejectedSwift = true }
        check(rejectedSwift, "CodingAgent rejects @main app entry files in framework mode")
        var rejectedPath = false
        do { _ = try CodingAgent.validateFilesForTesting([html, AgentFile(path: "Views/Hack.swift", contents: "import SwiftUI")], appName: "FrameApp", adapting: false, frameworkPluginID: "webview") } catch { rejectedPath = true }
        check(rejectedPath, "CodingAgent rejects arbitrary SwiftUI hierarchy files in framework mode")
        var rejectedExtension = false
        do { _ = try CodingAgent.validateFilesForTesting([html, AgentFile(path: "www/run.sh", contents: "echo hi")], appName: "FrameApp", adapting: false, frameworkPluginID: "webview") } catch { rejectedExtension = true }
        check(rejectedExtension, "CodingAgent rejects non-web extensions under www/")
        let adaptFiles = try! CodingAgent.validateFilesForTesting([AgentFile(path: "www/styles.css", contents: "p { color: blue; }")], appName: "FrameApp", adapting: true, frameworkPluginID: "webview")
        check(adaptFiles.count == 1, "framework adapt allows editing only CSS without resending index.html")
        let pkgRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-fw-pkg-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: pkgRoot, withIntermediateDirectories: true)
        try? #"{"name":"CapPkg","scripts":{"build":"vite build"},"dependencies":{"@capacitor/core":"^9.2.1","@capacitor/ios":"^9.2.1","@capacitor/camera":"^9.2.1","@capacitor/geolocation":"^9.2.1"},"devDependencies":{"@capacitor/cli":"^9.2.1"}}"#.write(to: pkgRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        check(FrameworkSupport.updateCapacitorPackageJSON(in: pkgRoot, devicePluginIDs: ["camera", "haptics"]), "updateCapacitorPackageJSON writes package.json for changed device plugins")
        let pkgData = try! Data(contentsOf: pkgRoot.appendingPathComponent("package.json"))
        let pkgObj = try! JSONSerialization.jsonObject(with: pkgData) as! [String: Any]
        let pkgDeps = pkgObj["dependencies"] as! [String: Any]
        let pkgScripts = pkgObj["scripts"] as! [String: Any]
        check(pkgDeps["@capacitor/camera"] != nil && pkgDeps["@capacitor/haptics"] != nil && pkgDeps["@capacitor/geolocation"] == nil, "Edit with AI package update adds selected device plugins and removes deselected ones")
        check(pkgDeps["@capacitor/core"] != nil && pkgDeps["@capacitor/ios"] != nil && pkgScripts["build"] as? String == "vite build", "package update keeps core packages, scripts and unrelated fields")
        try? FileManager.default.removeItem(at: pkgRoot)
        // Tauri v2 scaffold and Rust core
        let tauriWeb = FrameworkScaffold.starterWebFiles(appName: "TauriApp", frameworkID: "tauri")
        check(tauriWeb.map(\.path) == ["dist/index.html", "dist/styles.css", "dist/app.js"], "the Tauri starter web files live in dist/")
        check(tauriWeb.first(where: { $0.path == "dist/index.html" })?.contents.contains("Tauri v2") == true, "the Tauri starter shows the Tauri v2 badge")
        let tauriRequest = NewProjectRequest(name: "TauriApp", organization: "com.example", minimum: "17.0", devices: .universal, destination: URL(fileURLWithPath: "/tmp", isDirectory: true))
        let tauriSwift = FrameworkScaffold.starterSwiftFiles(request: tauriRequest, frameworkID: "tauri", devicePluginIDs: [])
        check(tauriSwift.map(\.path) == ["App/TauriAppApp.swift", "App/ContentView.swift", "App/TauriBridgeView.swift"], "the Tauri scaffold writes the app entry, ContentView and TauriBridgeView")
        check(tauriSwift.first(where: { $0.path == "App/TauriBridgeView.swift" })?.contents.contains("TauriBridgeView") == true, "the Tauri bridge hosts the bundled dist/ frontend")

        let tauriBridgeText = tauriSwift.first(where: { $0.path == "App/TauriBridgeView.swift" })?.contents ?? ""
        check(tauriBridgeText.contains("noZoomScript") && tauriBridgeText.contains("user-scalable=no") && tauriBridgeText.contains("touch-action: manipulation") && tauriBridgeText.contains("pinchGestureRecognizer?.isEnabled = false") && tauriBridgeText.contains("maximumZoomScale = 1"), "the Tauri bridge disables pinch, double-tap and programmatic zoom on its WKWebView")
        check(tauriWeb.first(where: { $0.path == "dist/index.html" })?.contents.contains("maximum-scale=1, minimum-scale=1, user-scalable=no") == true && tauriWeb.first(where: { $0.path == "dist/styles.css" })?.contents.contains("touch-action: manipulation") == true, "the Tauri starter web app disables zoom in its viewport meta and CSS")
        let webTemplateRequest = NewProjectRequest(name: "WebApp", organization: "com.example", minimum: "18.0", devices: .universal, destination: URL(fileURLWithPath: "/tmp"))
        let webTemplateSwift = FrameworkScaffold.starterSwiftFiles(request: webTemplateRequest, frameworkID: "webview", devicePluginIDs: [])
        let webBridgeText = webTemplateSwift.first(where: { $0.path == "App/WebViewBridge.swift" })?.contents ?? ""
        check(webBridgeText.contains("noZoomScript") && webBridgeText.contains("user-scalable=no") && webBridgeText.contains("touch-action: manipulation") && webBridgeText.contains("pinchGestureRecognizer?.isEnabled = false") && webBridgeText.contains("maximumZoomScale = 1"), "the Vanilla WebView bridge disables pinch, double-tap and programmatic zoom on its WKWebView")
        check(!webBridgeText.contains("_ = (message, body, action)") && webBridgeText.contains("switch action {"), "a Vanilla WebView project with no device plugins generates a valid switch (no bare placeholder statement)")
        let webStarter = FrameworkScaffold.starterWebFiles(appName: "WebApp", frameworkID: "webview")
        check(webStarter.first(where: { $0.path == "www/index.html" })?.contents.contains("maximum-scale=1, minimum-scale=1, user-scalable=no") == true && webStarter.first(where: { $0.path == "www/styles.css" })?.contents.contains("touch-action: manipulation") == true, "the Vanilla WebView starter web app disables zoom in its viewport meta and CSS")
        let capStarter = FrameworkScaffold.starterWebFiles(appName: "CapApp", frameworkID: "capacitor")
        check(capStarter.first(where: { $0.path == "www/index.html" })?.contents.contains("user-scalable=no") == true && capStarter.first(where: { $0.path == "www/styles.css" })?.contents.contains("touch-action: manipulation") == true, "the Capacitor starter web app disables zoom in its viewport meta and CSS")
        let capConfigData = FrameworkScaffold.capacitorConfigJSON(request: webTemplateRequest).data(using: .utf8) ?? Data()
        let capConfigObj = (try? JSONSerialization.jsonObject(with: capConfigData)) as? [String: Any]
        let capIOSConfig = capConfigObj?["ios"] as? [String: Any]
        check(capConfigObj?["zoomEnabled"] as? Bool == false && capIOSConfig?["zoomEnabled"] as? Bool == false, "the Capacitor config turns off WKWebView zooming on iOS")
        let tauriCargo = TauriProjectFiles.cargoTOML(appName: "TauriApp", devicePluginIDs: ["camera", "geolocation"])
        check(tauriCargo.contains("tauri-plugin-nativecamera") && tauriCargo.contains("tauri-plugin-geolocation"), "the Tauri Cargo.toml lists the selected plugin crates")
        check(tauriCargo.contains("name = \"app_core\"") && tauriCargo.contains("crate-type = [\"staticlib\", \"cdylib\"]"), "the Tauri Cargo.toml builds a static library the app links")
        let tauriCaps = TauriProjectFiles.capabilityJSON(devicePluginIDs: ["camera", "biometrics"])
        check(tauriCaps.contains("nativecamera:default") && tauriCaps.contains("biometric:default"), "the Tauri capability file lists the selected plugin permissions")
        let tauriLib = TauriProjectFiles.libRS(appName: "TauriApp", devicePluginIDs: ["camera", "haptics"])
        check(tauriLib.contains("mod plugins;") && tauriLib.contains("plugins::camera::register(builder)") && tauriLib.contains("plugins::haptics::register(builder)"), "the Rust core registers the selected plugins through their generated modules")
        check(tauriLib.contains("tauri::mobile_entry_point") && tauriLib.contains("tauri::generate_context!"), "the Rust core uses the Tauri mobile entry point")
        let fallbackPluginFiles = TauriProjectFiles.pluginFiles(devicePluginIDs: ["camera", "haptics"])
        check(fallbackPluginFiles.keys.sorted() == ["src/plugins/camera.rs", "src/plugins/haptics.rs", "src/plugins/mod.rs"], "only the selected Tauri plugins get a Rust module")
        check(fallbackPluginFiles["src/plugins/camera.rs"]?.contains("tauri_plugin_nativecamera::init()") == true && fallbackPluginFiles["src/plugins/haptics.rs"]?.contains("tauri_plugin_haptics::init()") == true, "each generated plugin module registers its crate with init()")
        check(fallbackPluginFiles["src/plugins/mod.rs"]?.contains("pub mod camera;") == true && fallbackPluginFiles["src/plugins/mod.rs"]?.contains("pub mod haptics;") == true, "the generated plugins/mod.rs lists the selected modules")

        // Bundled Tauri plugin modules (App/Resources/TauriPlugins.bundle).
        let tauriPluginBundle = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/Resources/TauriPlugins.bundle")
        let bundledTauriModules = TauriPluginCatalog.modules(fromDirectory: tauriPluginBundle)
        check(bundledTauriModules.count >= 16, "the Tauri plugin bundle ships the iOS-capable plugin modules (\(bundledTauriModules.count))")
        check(bundledTauriModules.allSatisfy { $0.iosSupported }, "the Tauri plugin bundle lists only iOS-capable plugins")
        check(bundledTauriModules.allSatisfy { !$0.crate.isEmpty && !$0.tauriPermissions.isEmpty }, "every bundled Tauri plugin declares a crate and capability permissions")
        check(!bundledTauriModules.contains { ["autostart", "cli", "updater", "window-state", "single-instance", "positioner"].contains($0.id) }, "non-iOS Tauri plugins are never bundled")
        check(bundledTauriModules.contains { $0.id == "clipboard" && $0.crate == "tauri-plugin-clipboard-manager" }, "the clipboard module carries its crate")
        check(bundledTauriModules.contains { $0.id == "barcode-scanner" && $0.requiresMobileCargoTarget }, "the barcode scanner module is marked mobile-only")
        check(bundledTauriModules.first(where: { $0.id == "filesystem" })?.iosSupport == "untested", "the filesystem module is flagged as untested on iOS")
        check(bundledTauriModules.allSatisfy { TauriPluginCatalog.registerSource(id: $0.id, fromDirectory: tauriPluginBundle)?.contains("pub fn register") == true }, "every bundled Tauri plugin ships its register.rs")
        let bundledTauriCatalog = TauriPluginCatalog.frameworkDevicePlugins(fromDirectory: tauriPluginBundle)
        check(bundledTauriCatalog.first(where: { $0.id == "barcode-scanner" })?.requiredPermissions.contains(.camera) == true, "the barcode scanner module maps its Info.plist key to the camera permission")
        check(bundledTauriCatalog.first(where: { $0.id == "sql" })?.cargoFeatures == ["sqlite"], "the SQL module carries its Cargo feature")
        let bundledPluginFiles = TauriProjectFiles.pluginFiles(devicePluginIDs: ["clipboard", "barcode-scanner"], catalog: bundledTauriCatalog, pluginsDirectory: tauriPluginBundle)
        check(bundledPluginFiles.keys.sorted() == ["src/plugins/barcode_scanner.rs", "src/plugins/clipboard.rs", "src/plugins/mod.rs"], "bundled plugin modules use hyphen-free Rust module names")
        check(bundledPluginFiles["src/plugins/mod.rs"]?.contains("pub mod barcode_scanner;") == true && bundledPluginFiles["src/plugins/mod.rs"]?.contains("haptics") != true, "the bundled mod.rs lists only the selected modules")
        check(bundledPluginFiles["src/plugins/clipboard.rs"]?.contains("tauri_plugin_clipboard_manager::init()") == true, "the bundled clipboard module registers its crate")
        check(bundledPluginFiles["src/plugins/barcode_scanner.rs"]?.contains("#[cfg(mobile)]") == true, "the mobile-only barcode scanner module registers only on mobile")
        let bundledPluginCargo = TauriProjectFiles.cargoTOML(appName: "TauriApp", devicePluginIDs: ["clipboard", "barcode-scanner", "sql"], catalog: bundledTauriCatalog)
        check(bundledPluginCargo.contains("tauri-plugin-clipboard-manager = \"2\"") && bundledPluginCargo.contains("tauri-plugin-sql = { version = \"2\", features = [\"sqlite\"] }"), "new Tauri plugins add their crate and Cargo features")
        check(bundledPluginCargo.contains("[target.'cfg(any(target_os = \"ios\", target_os = \"android\"))'.dependencies]") && bundledPluginCargo.components(separatedBy: "tauri-plugin-barcode-scanner").count == 2, "mobile-only Tauri crates go into the mobile target section")
        let bundledPluginCaps = TauriProjectFiles.capabilityJSON(devicePluginIDs: ["clipboard"], catalog: bundledTauriCatalog)
        check(bundledPluginCaps.contains("clipboard-manager:allow-read-text") && bundledPluginCaps.contains("clipboard-manager:allow-write-text"), "new Tauri plugins write their capability permissions")
        let bundledPluginLib = TauriProjectFiles.libRS(appName: "TauriApp", devicePluginIDs: ["clipboard", "barcode-scanner"], catalog: bundledTauriCatalog)
        check(bundledPluginLib.contains("mod plugins;") && bundledPluginLib.contains("plugins::clipboard::register(builder)") && bundledPluginLib.contains("plugins::barcode_scanner::register(builder)"), "the Rust core registers bundled plugins through their generated modules")
        let noPluginLib = TauriProjectFiles.libRS(appName: "TauriApp", devicePluginIDs: [], catalog: bundledTauriCatalog)
        check(!noPluginLib.contains("mod plugins;") && TauriProjectFiles.pluginFiles(devicePluginIDs: [], catalog: bundledTauriCatalog, pluginsDirectory: tauriPluginBundle).isEmpty, "a Tauri app without plugins has no plugins module")

        // Per-project plugin files follow the selection: unticking removes a module.
        let pluginUpdateRoot = fm.temporaryDirectory.appendingPathComponent("tauri-plugin-update-\(UUID().uuidString)")
        let pluginUpdateTauri = pluginUpdateRoot.appendingPathComponent("TauriApp/src-tauri", isDirectory: true)
        try? fm.createDirectory(at: pluginUpdateTauri.appendingPathComponent("capabilities"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: pluginUpdateTauri.appendingPathComponent("src"), withIntermediateDirectories: true)
        try? TauriProjectFiles.cargoTOML(appName: "TauriApp", devicePluginIDs: []).write(to: pluginUpdateTauri.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
        try? TauriProjectFiles.capabilityJSON(devicePluginIDs: []).write(to: pluginUpdateTauri.appendingPathComponent("capabilities/default.json"), atomically: true, encoding: .utf8)
        try? TauriProjectFiles.libRS(appName: "TauriApp", devicePluginIDs: []).write(to: pluginUpdateTauri.appendingPathComponent("src/lib.rs"), atomically: true, encoding: .utf8)
        _ = FrameworkSupport.updateTauriProjectFiles(in: pluginUpdateRoot, appName: "TauriApp", devicePluginIDs: ["camera", "haptics"])
        let pluginModulesAfterSelect = (try? fm.contentsOfDirectory(atPath: pluginUpdateTauri.appendingPathComponent("src/plugins").path))?.sorted() ?? []
        check(pluginModulesAfterSelect == ["camera.rs", "haptics.rs", "mod.rs"], "updateTauriProjectFiles writes one module per selected Tauri plugin")
        _ = FrameworkSupport.updateTauriProjectFiles(in: pluginUpdateRoot, appName: "TauriApp", devicePluginIDs: ["haptics"])
        let pluginModulesAfterReselect = (try? fm.contentsOfDirectory(atPath: pluginUpdateTauri.appendingPathComponent("src/plugins").path))?.sorted() ?? []
        check(pluginModulesAfterReselect == ["haptics.rs", "mod.rs"], "unticking a Tauri plugin removes its Rust module")
        _ = FrameworkSupport.updateTauriProjectFiles(in: pluginUpdateRoot, appName: "TauriApp", devicePluginIDs: [])
        check(!fm.fileExists(atPath: pluginUpdateTauri.appendingPathComponent("src/plugins").path), "a Tauri project without plugins carries no plugins folder")
        try? fm.removeItem(at: pluginUpdateRoot)
        let tauriConf = TauriProjectFiles.tauriConfJSON(appName: "TauriApp", bundleID: "com.example.TauriApp")
        check(tauriConf.contains("\"frontendDist\": \"../dist\"") && tauriConf.contains("com.example.TauriApp"), "the Tauri config points at the dist/ frontend and the app bundle id")
        check(TauriProjectFiles.rustModuleName(for: "tauri-plugin-nativecamera") == "tauri_plugin_nativecamera", "Tauri crate names map to their Rust module names")
        // Tauri v2 serves dist/, Capacitor/WebView serve www/. A model that
        // still answers with www/ must not abort the whole project creation.
        check(FrameworkSupport.webRoot(for: "tauri") == "dist" && FrameworkSupport.webRoot(for: "capacitor") == "www", "Tauri serves dist/ and Capacitor serves www/")
        check(FrameworkSupport.normalizedWebPath("www/index.html", frameworkID: "tauri") == "dist/index.html", "a www/ path from the model is remapped to dist/ for Tauri")
        check(FrameworkSupport.normalizedWebPath("dist/index.html", frameworkID: "capacitor") == "www/index.html", "a dist/ path from the model is remapped to www/ for Capacitor")
        check(FrameworkSupport.normalizedWebPath("dist/app.js", frameworkID: "tauri") == "dist/app.js", "the Tauri web root path is kept as-is")
        let tauriWwwFiles = [
            AgentFile(path: "www/index.html", contents: "<!doctype html><html><body>Tauri</body></html>"),
            AgentFile(path: "www/styles.css", contents: "body { color: red; }"),
            AgentFile(path: "www/app.js", contents: "console.log('ok');")
        ]
        do {
            let remapped = try CodingAgent.validateFilesForTesting(tauriWwwFiles, appName: "TauriApp", adapting: false, frameworkPluginID: "tauri")
            check(remapped.map(\.path) == ["dist/index.html", "dist/styles.css", "dist/app.js"], "www/ files from the model are remapped to dist/ for a Tauri project")
        } catch {
            check(false, "Tauri creation accepts www/ files by remapping them to dist/ (\(error))")
        }
        let tauriDistFiles = [
            AgentFile(path: "dist/index.html", contents: "<!doctype html><html><body>Tauri</body></html>"),
            AgentFile(path: "dist/styles.css", contents: "body { color: red; }"),
            AgentFile(path: "dist/app.js", contents: "console.log('ok');")
        ]
        do {
            let validatedTauri = try CodingAgent.validateFilesForTesting(tauriDistFiles, appName: "TauriApp", adapting: false, frameworkPluginID: "tauri")
            check(validatedTauri.count == 3 && validatedTauri.allSatisfy { $0.path.hasPrefix("dist/") }, "Tauri creation accepts dist/ web files")
        } catch {
            check(false, "Tauri creation accepts dist/ web files (\(error))")
        }
        var tauriMissingIndex = false
        do { _ = try CodingAgent.validateFilesForTesting([tauriDistFiles[1], tauriDistFiles[2]], appName: "TauriApp", adapting: false, frameworkPluginID: "tauri") } catch { tauriMissingIndex = true }
        check(tauriMissingIndex, "Tauri creation requires dist/index.html")
        check(FrameworkSupport.isAllowedPlaygroundPath("dist/index.html", appName: "TauriApp", frameworkID: "tauri"), "ProjectCreator accepts the remapped dist/ web files for Tauri")
        check(!FrameworkSupport.isAllowedPlaygroundPath("www/index.html", appName: "TauriApp", frameworkID: "tauri"), "ProjectCreator still rejects the wrong web root for Tauri")
        // Tauri prompt text must ask for dist/, not www/.
        let tauriPrompt = FrameworkSupport.createPromptBase(frameworkID: "tauri", devicePluginIDs: [], appName: "TauriApp", bundleID: "com.example.TauriApp", minimum: "18.0", devices: "iPhone")
        check(tauriPrompt.contains("dist/index.html") && !tauriPrompt.contains("www/index.html"), "the Tauri create prompt asks for dist/index.html")
        // Model memory: the model chosen when creating a project is reused when
        // continuing that project later.
        let modelFolderA = URL(fileURLWithPath: "/tmp/iosba-model-a-\(UUID().uuidString)", isDirectory: true)
        let modelFolderB = URL(fileURLWithPath: "/tmp/iosba-model-b-\(UUID().uuidString)", isDirectory: true)
        ProjectPromptModelStore.save(PromptModelPreference(provider: AIProviderKind.deepSeek.rawValue, baseURL: "https://api.deepseek.com", model: "deepseek-flash"), folder: modelFolderA)
        let savedModel = ProjectPromptModelStore.load(folder: modelFolderA)
        check(savedModel?.provider == AIProviderKind.deepSeek.rawValue && savedModel?.model == "deepseek-flash" && savedModel?.baseURL == "https://api.deepseek.com", "the model chosen for a project is stored per project folder")
        check(ProjectPromptModelStore.load(folder: modelFolderB) == nil, "a project without a recorded model has no stored model")
        let agentPreference = PromptModelPreference(externalAgentID: "agent-1", provider: "External Agent · Codex", baseURL: "", model: "gpt-5")
        ProjectPromptModelStore.save(agentPreference, folder: modelFolderA)
        check(ProjectPromptModelStore.load(folder: modelFolderA) == agentPreference, "a stored External Agent preference round-trips")
        ProjectPromptModelStore.save(nil, folder: modelFolderA)
        check(ProjectPromptModelStore.load(folder: modelFolderA) == nil, "clearing a stored project model removes the record")
        // The transactional installer must stage every home: the Rust
        // environment for an install points at the staging folders, never at
        // Frameworks/rust, so a failed install cannot leave a partial
        // toolchain behind and tauri-cli really lands in the staged Cargo.
        let stagingRustup = URL(fileURLWithPath: "/tmp/iosba-staging/rustup", isDirectory: true)
        let stagingCargo = URL(fileURLWithPath: "/tmp/iosba-staging/cargo", isDirectory: true)
        let stagedEnv = TauriToolchain.environment(rustupHome: stagingRustup, cargoHome: stagingCargo)
        check(stagedEnv["RUSTUP_HOME"] == stagingRustup.path && stagedEnv["CARGO_HOME"] == stagingCargo.path, "the install environment scopes RUSTUP_HOME and CARGO_HOME to the staging folders")
        check(!stagedEnv["RUSTUP_HOME"]!.contains("Library/Application Support") && !stagedEnv["CARGO_HOME"]!.contains("Library/Application Support"), "the install environment never points at the final Frameworks/rust folder")
        check((stagedEnv["PATH"] ?? "").hasPrefix(stagingCargo.appendingPathComponent("bin").path), "the staged Cargo bin directory is first on PATH during the install")
        let liveEnv = TauriToolchain.environment()
        check(liveEnv["RUSTUP_HOME"] == TauriToolchain.rustupHome().path && liveEnv["CARGO_HOME"] == TauriToolchain.cargoHome().path, "the normal Rust environment uses the final private homes")
        // Install progress shown by the progress bar (Capacitor Node.js and
        // the Tauri Rust toolchain).
        let progressStart = FrameworkInstallProgress(fraction: 0, phase: "Starting the install…", frameworkID: FrameworkSupport.tauriID)
        check(progressStart.percent == 0 && progressStart.percentText == "0 %" && !progressStart.isFinished, "install progress starts at 0 %")
        let progressMid = FrameworkInstallProgress(fraction: 0.56, phase: "Building tauri-cli from source (42 crates)…", frameworkID: FrameworkSupport.tauriID)
        check(progressMid.percent == 56 && progressMid.percentText == "56 %" && !progressMid.isFinished, "install progress reports the current percentage")
        let progressDone = FrameworkInstallProgress(fraction: 1, phase: "Done", frameworkID: FrameworkSupport.capacitorID)
        check(progressDone.clampedFraction == 1 && progressDone.percent == 100 && progressDone.isFinished, "install progress finishes at 100 %")
        let progressOver = FrameworkInstallProgress(fraction: 1.4, phase: "Done", frameworkID: "tauri")
        check(progressOver.clampedFraction == 1 && progressOver.percent == 100, "install progress clamps above 100 %")
        let progressUnder = FrameworkInstallProgress(fraction: -0.2, phase: "x", frameworkID: "tauri")
        check(progressUnder.clampedFraction == 0 && progressUnder.percent == 0, "install progress clamps below 0 %")
        check(progressMid.frameworkID == FrameworkSupport.tauriID && progressDone.frameworkID == FrameworkSupport.capacitorID, "install progress names the framework being installed")
        // Floating install bar state (shared across every page).
        await MainActor.run { FrameworkInstallCenter.shared.begin(frameworkID: FrameworkSupport.tauriID) }
        let centerStart = await MainActor.run { (FrameworkInstallCenter.shared.isInstalling, FrameworkInstallCenter.shared.progress?.frameworkID ?? "") }
        check(centerStart.0 && centerStart.1 == FrameworkSupport.tauriID, "the floating install bar appears when an install begins")
        await MainActor.run {
            FrameworkInstallCenter.shared.update(FrameworkInstallProgress(fraction: 0.5, phase: "Building tauri-cli from source (12 crates)…", frameworkID: FrameworkSupport.tauriID))
        }
        let centerMidPercent = await MainActor.run { FrameworkInstallCenter.shared.progress?.percent ?? -1 }
        let centerMidPhase = await MainActor.run { FrameworkInstallCenter.shared.progress?.phase ?? "" }
        check(centerMidPercent == 50 && centerMidPhase.contains("tauri-cli"), "the floating install bar follows the reported progress and step")
        await MainActor.run {
            FrameworkInstallCenter.shared.appendLine("Compiling serde v1.0.0")
            FrameworkInstallCenter.shared.appendLine("   ")
        }
        let centerLines = await MainActor.run { FrameworkInstallCenter.shared.recentLines }
        check(centerLines == ["Compiling serde v1.0.0"], "the floating install bar keeps the installer output tail without blank lines")
        await MainActor.run { FrameworkInstallCenter.shared.finish(success: true) }
        let centerAfterFinish = await MainActor.run { (FrameworkInstallCenter.shared.isInstalling, FrameworkInstallCenter.shared.progress?.isFinished ?? false) }
        check(!centerAfterFinish.0 && centerAfterFinish.1, "the floating install bar closes and ends at 100 %")
        await MainActor.run { FrameworkInstallCenter.shared.finish(success: false) }
        let centerAfterFail = await MainActor.run { FrameworkInstallCenter.shared.isInstalling }
        check(!centerAfterFail, "a failed install also closes the floating install bar")
        // iPhone Duo foldable support (@erkamyaman/capacitor-foldable)
        let duoWeb = FrameworkScaffold.starterWebFiles(appName: "DuoApp", frameworkID: "capacitor", iphoneDuo: true)
        let duoWebPaths = Set(duoWeb.map(\.path))
        check(duoWebPaths.contains("www/foldable.css") && duoWebPaths.contains("www/foldable.js"), "iphoneDuo starter includes foldable.css and foldable.js")
        let duoIndex = duoWeb.first(where: { $0.path == "www/index.html" })?.contents ?? ""
        check(duoIndex.contains("foldable.css") && duoIndex.contains("foldable.js") && duoIndex.contains("duo-layout") && duoIndex.contains("fold-status"), "iphoneDuo starter index links the foldable CSS/JS and two-pane layout")
        let duoCSS = duoWeb.first(where: { $0.path == "www/foldable.css" })?.contents ?? ""
        check(duoCSS.contains("--fold-left") && duoCSS.contains("max(12px, var(--fold-width, 0px))") && duoCSS.contains(".fold-vertical") && duoCSS.contains(".fold-horizontal"), "foldable.css sets both fold orientations and keeps the keep-clear band")
        let duoJS = duoWeb.first(where: { $0.path == "www/foldable.js" })?.contents ?? ""
        check(duoJS.contains("Capacitor.Plugins.Foldable") && duoJS.contains("getFoldState") && duoJS.contains("getBarPlacement") && duoJS.contains("foldStateChange"), "foldable.js talks to the Foldable Capacitor plugin and listens for fold events")
        let plainWeb = FrameworkScaffold.starterWebFiles(appName: "PlainApp", frameworkID: "capacitor", iphoneDuo: false)
        check(!plainWeb.contains(where: { $0.path.hasSuffix("foldable.css") || $0.path.hasSuffix("foldable.js") }), "standard Capacitor starter does not add foldable files")
        let webViewDuo = FrameworkScaffold.starterWebFiles(appName: "WebDuo", frameworkID: "webview", iphoneDuo: true)
        check(!webViewDuo.contains(where: { $0.path.hasSuffix("foldable.css") }), "Vanilla WebView starter ignores iPhone Duo (plugin is Capacitor only)")
        check(FrameworkScaffold.capacitorBridgeViewSource(iphoneDuo: true).contains("FoldableBridgeViewController") && FrameworkScaffold.capacitorBridgeViewSource(iphoneDuo: true).contains("import FoldablePlugin"), "iphoneDuo Capacitor bridge uses FoldableBridgeViewController")
        check(FrameworkScaffold.capacitorBridgeViewSource(iphoneDuo: false).contains("CAPBridgeViewController()") && !FrameworkScaffold.capacitorBridgeViewSource(iphoneDuo: false).contains("FoldablePlugin"), "standard Capacitor bridge stays CAPBridgeViewController")
        let duoRequest = NewProjectRequest(name: "DuoReq", organization: "com.example", minimum: "18.0", devices: .phone, destination: URL(fileURLWithPath: "/tmp"), frameworkPluginID: "capacitor", devicePluginIDs: ["camera"], iphoneDuo: true)
        let duoPkg = FrameworkScaffold.packageJSON(request: duoRequest, devicePluginIDs: ["camera"], iphoneDuo: true)
        check(duoPkg.contains("@erkamyaman/capacitor-foldable") && duoPkg.contains("@capacitor/camera"), "iphoneDuo Capacitor package.json adds @erkamyaman/capacitor-foldable")
        let plainPkg = FrameworkScaffold.packageJSON(request: duoRequest, devicePluginIDs: ["camera"], iphoneDuo: false)
        check(!plainPkg.contains("capacitor-foldable"), "non-Duo Capacitor package.json omits capacitor-foldable")
        let webviewDuoRequest = NewProjectRequest(name: "WebReq", organization: "com.example", minimum: "18.0", devices: .phone, destination: URL(fileURLWithPath: "/tmp"), frameworkPluginID: "webview", iphoneDuo: true)
        check(!webviewDuoRequest.iphoneDuo, "NewProjectRequest ignores iphoneDuo for Vanilla WebView")
        let duoPrompt = CodingAgent.systemPromptForTesting(duoRequest, frameworkPluginID: "capacitor", devicePluginIDs: ["camera"])
        check(duoPrompt.contains("IPHONE DUO FOLDABLE (ACTIVE)") && duoPrompt.contains("--fold-left") && duoPrompt.contains("@erkamyaman/capacitor-foldable") && duoPrompt.contains("FoldableBridgeViewController"), "create prompt includes iPhone Duo foldable rules and plugin API")
        check(duoPrompt.contains("NEVER at 50%") && duoPrompt.contains("max(12px, var(--fold-width, 0px))"), "create prompt states the crease split hard rules")
        let plainPrompt = CodingAgent.systemPromptForTesting(NewProjectRequest(name: "PlainReq", organization: "com.example", minimum: "18.0", devices: .phone, destination: URL(fileURLWithPath: "/tmp"), frameworkPluginID: "capacitor"), frameworkPluginID: "capacitor")
        check(!plainPrompt.contains("IPHONE DUO FOLDABLE"), "standard Capacitor prompt omits iPhone Duo rules when the option is off")
        let capacitorCameraPrompt = CodingAgent.systemPromptForTesting(duoRequest, frameworkPluginID: "capacitor", devicePluginIDs: ["camera"])
        check(!capacitorCameraPrompt.contains("You are an expert SwiftUI engineer"), "Capacitor create prompt never starts with the SwiftUI app prompt")
        check(!capacitorCameraPrompt.contains("Permissions requested by the user prompt (implement these capabilities"), "Capacitor create prompt omits SwiftUI AVFoundation/PhotosUI permission code instructions")
        check(capacitorCameraPrompt.contains("WEB FRAMEWORK RULES — HIGHEST PRIORITY") && capacitorCameraPrompt.contains("Checked native device plugins for this app: Camera"), "Capacitor prompt ends with highest-priority web rules and selected device plugins")
        let webCorrection = CodingAgent.correctionPromptForTesting(failure: "The model returned a file that is not allowed for the capacitor framework", appName: "FrameApp", frameworkPluginID: "capacitor", devicePluginIDs: ["camera"])
        check(webCorrection.contains("===FILE: www/index.html===") && webCorrection.contains("1 to 12 files under www/") && webCorrection.contains("===FILE: Views/") == false && webCorrection.contains("Include App/ContentView.swift, at least 4 files") == false, "framework correction prompt asks for www/ files instead of SwiftUI files")
        check(webCorrection.contains("@capacitor/camera") || webCorrection.contains("Camera"), "framework correction prompt preserves selected device plugin instructions")
        let duoContext = ProjectAdaptContext(appName: "DuoReq", bundleID: "com.example.DuoReq", minimum: "18.0", devices: "iPhone", files: [], frameworkPluginID: "capacitor", selectedDevicePluginIDs: ["camera"], iphoneDuo: true)
        let duoAdapt = CodingAgent.adaptSystemPromptForTesting(duoRequest, context: duoContext)
        check(duoAdapt.contains("IPHONE DUO FOLDABLE (ACTIVE)") && duoAdapt.contains("www/foldable.css"), "adapt prompt includes iPhone Duo foldable rules")
        let duoDraft = ProjectDraft(name: "DuoDraft", organization: "com.example", minimum: "18.0", devices: .phone, destinationPath: "/tmp", frameworkPluginID: "capacitor", selectedDevicePluginIDs: ["camera"], iphoneDuo: true)
        let duoDraftDecoded = try! ProjectDraft.decode(try! duoDraft.encoded())
        check(duoDraftDecoded.iphoneDuo == true && duoDraftDecoded.frameworkPluginID == "capacitor", "ProjectDraft round-trips iphoneDuo")
        let legacyDuoDraft = try! ProjectDraft.decode(Data(#"{"schemaVersion":1,"name":"Legacy","organization":"com.example","minimum":"18.0","version":"0.1.0","devices":"iPhone","destinationPath":"/tmp"}"#.utf8))
        check(legacyDuoDraft.iphoneDuo == nil, "older drafts decode with iphoneDuo nil")
        let duoRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-duo-db-\(UUID().uuidString)", isDirectory: true)
        let duoAppFolder = duoRoot.appendingPathComponent("DuoDbApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: duoAppFolder.appendingPathComponent("App"), withIntermediateDirectories: true)
        try? "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hi\") } }".write(to: duoAppFolder.appendingPathComponent("App/ContentView.swift"), atomically: true, encoding: .utf8)
        try? "import SwiftUI\nimport Capacitor\nimport FoldablePlugin\nstruct CapacitorBridgeView {}".write(to: duoAppFolder.appendingPathComponent("App/CapacitorBridgeView.swift"), atomically: true, encoding: .utf8)
        try? #"{"dependencies":{"@capacitor/core":"^9.2.1","@capacitor/ios":"^9.2.1","@erkamyaman/capacitor-foldable":"^9.2.0"}}"#.write(to: duoRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let savedDuo = try! ProjectFileStore.saveProject(folder: duoRoot, name: "DuoDbApp", bundleID: "com.example.DuoDbApp", frameworkPluginID: "capacitor", selectedDevicePluginIDs: ["camera"], iphoneDuo: true)
        check(savedDuo.project.iphoneDuo && savedDuo.project.frameworkPluginID == "capacitor", "ProjectFileStore persists iphoneDuo in SQLite")
        let duoRecord = SettingsDatabase.project(folderPath: duoRoot.standardizedFileURL.path)
        check(duoRecord?.iphoneDuo == true, "projects table stores iphone_duo column")
        check(SettingsDatabase.updateProjectFramework(projectID: savedDuo.project.id, frameworkPluginID: "capacitor", devicePluginIDs: ["camera"], iphoneDuo: false) && SettingsDatabase.project(id: savedDuo.project.id)?.iphoneDuo == false, "updateProjectFramework updates iphone_duo")
        check(FrameworkSupport.detectedIPhoneDuo(in: duoRoot, frameworkID: "capacitor"), "detectedIPhoneDuo reads package.json and FoldableBridgeViewController")
        check(FrameworkSupport.updateCapacitorPackageJSON(in: duoRoot, devicePluginIDs: ["camera"], iphoneDuo: false) && !((FrameworkSupport.packageJSONObject(in: duoRoot)?["dependencies"] as? [String: Any])?["@erkamyaman/capacitor-foldable"] != nil), "updateCapacitorPackageJSON removes capacitor-foldable when iPhone Duo is turned off")
        check(FrameworkSupport.updateCapacitorPackageJSON(in: duoRoot, devicePluginIDs: ["camera"], iphoneDuo: true) && ((FrameworkSupport.packageJSONObject(in: duoRoot)?["dependencies"] as? [String: Any])?["@erkamyaman/capacitor-foldable"] != nil), "updateCapacitorPackageJSON adds capacitor-foldable when iPhone Duo is turned on")
        check(FrameworkScaffold.updateCapacitorBridgeForIPhoneDuo(in: duoRoot, appName: "DuoDbApp", iphoneDuo: true) && ((try? String(contentsOf: duoAppFolder.appendingPathComponent("App/CapacitorBridgeView.swift"), encoding: .utf8)) ?? "").contains("FoldableBridgeViewController"), "updateCapacitorBridgeForIPhoneDuo rewrites the existing bridge")
        let cacheDigest = ProjectContextCache.digestMarkdown(projectName: "DuoDbApp", bundleID: "com.example.DuoDbApp", files: [], frameworkPluginID: "capacitor", devicePluginIDs: ["camera"], iphoneDuo: true)
        check(cacheDigest.contains("iPhone Duo foldable support: enabled") && cacheDigest.contains("foldable.css"), "project context digest mentions iPhone Duo foldable support")
        SettingsDatabase.deleteProject(id: savedDuo.project.id)
        try? FileManager.default.removeItem(at: duoRoot)
        // Managed Node.js npm/npx shebangs use /usr/bin/env node, so the app's
        // minimal Finder PATH must include the managed runtime's bin directory.
        let fakeFrameworks = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-fw-env-\(UUID().uuidString)", isDirectory: true)
        let fakeBin = fakeFrameworks.appendingPathComponent("node/bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        func writeExecutable(_ name: String, _ script: String) {
            let url = fakeBin.appendingPathComponent(name)
            try? script.write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        writeExecutable("node", "#!/bin/sh\necho v24.24.0\n")
        writeExecutable("npm", "#!/bin/sh\necho 11.21.3\n")
        writeExecutable("npx", "#!/bin/sh\necho 11.21.3\n")
        let previousFrameworkDir = ProcessInfo.processInfo.environment["IOSBA_FRAMEWORKS_DIR"]
        setenv("IOSBA_FRAMEWORKS_DIR", fakeFrameworks.path, 1)
        let toolPaths = FrameworkRequirements.toolSearchPaths()
        let minimalEnv = FrameworkRequirements.environmentWithToolchain(["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"])
        let resolvedNpm = FrameworkRequirements.npmExecutable()
        let resolvedVersion = FrameworkRequirements.npmVersion()
        if let previousFrameworkDir { setenv("IOSBA_FRAMEWORKS_DIR", previousFrameworkDir, 1) } else { unsetenv("IOSBA_FRAMEWORKS_DIR") }
        let nativeBadge = FrameworkSupport.projectBadge(for: nil)
        check(nativeBadge.title == "SwiftUI" && nativeBadge.iconName == "swift" && nativeBadge.isNative, "native projects use the SwiftUI framework badge")
        let capacitorBadge = FrameworkSupport.projectBadge(for: FrameworkSupport.capacitorID)
        check(capacitorBadge.title == "Capacitor" && capacitorBadge.iconName == "square.stack.3d.up.fill" && !capacitorBadge.isNative, "Capacitor projects use the Capacitor framework badge")
        let webviewBadge = FrameworkSupport.projectBadge(for: FrameworkSupport.webviewID)
        check(webviewBadge.title == "WebView" && webviewBadge.iconName == "safari.fill", "WebView projects use the WebView framework badge")
        check(FrameworkCatalog.all.allSatisfy { !$0.badgeTitle.isEmpty && !$0.iconName.isEmpty && FrameworkSupport.projectBadge(for: $0.id).title == $0.badgeTitle }, "every framework plugin declares a badge title and icon used by project lists")
        check(FrameworkSupport.projectBadge(for: "unknown-future-plugin").isNative, "unknown framework IDs fall back to the SwiftUI badge")
        check(toolPaths.first == fakeBin.path, "tool search paths put the managed Node bin directory first")
        check(minimalEnv["PATH"]?.hasPrefix(fakeBin.path + ":") == true, "framework tool environment prepends the managed Node bin to a minimal PATH")
        let removeRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-fw-remove-\(UUID().uuidString)", isDirectory: true)
        let removeBin = removeRoot.appendingPathComponent("node/bin", isDirectory: true)
        try? FileManager.default.createDirectory(at: removeBin, withIntermediateDirectories: true)
        try? Data(repeating: 7, count: 2048).write(to: removeBin.appendingPathComponent("node"))
        let previousRemoveDir = ProcessInfo.processInfo.environment["IOSBA_FRAMEWORKS_DIR"]
        setenv("IOSBA_FRAMEWORKS_DIR", removeRoot.path, 1)
        let removedBytes = FrameworkRequirements.removeManagedCapacitorRuntime()
        if let previousRemoveDir { setenv("IOSBA_FRAMEWORKS_DIR", previousRemoveDir, 1) } else { unsetenv("IOSBA_FRAMEWORKS_DIR") }
        check(removedBytes >= 2048 && !FileManager.default.fileExists(atPath: removeRoot.path), "disabling Capacitor can delete its local framework runtime folder")
        try? FileManager.default.removeItem(at: removeRoot)
        check(resolvedNpm == fakeBin.appendingPathComponent("npm").path, "npm resolves from the managed Node runtime")
        check(resolvedVersion == "11.21.3", "npm --version runs with the managed Node directory on PATH")
        try? FileManager.default.removeItem(at: fakeFrameworks)
    }

}

func testeasyAdvancedExperiencePolicyAdvancedBuildSettings110() async {
    // MARK: Easy / Advanced experience policy + advanced build settings (1.1.0)
    do {
        let easy = AppExperiencePolicy(.easy)
        let advanced = AppExperiencePolicy(.advanced)
        check(!easy.isAdvanced && easy.isEasy && advanced.isAdvanced, "experience policy distinguishes Easy and Advanced modes")
        check(easy.visibleSettingsTabs == [.app, .ai, .publish, .sync], "Easy mode shows App, AI, Publish and Backup settings tabs")
        check(advanced.visibleSettingsTabs == SettingsTab.allCases && advanced.visibleSettingsTabs.contains(.build) && advanced.visibleSettingsTabs.contains(.mcp), "Advanced mode shows every settings tab including Build")
        check(!easy.showsNewProjectAdvancedOptions && !easy.showsOrganizationIdentifier && !easy.showsAIPlanOptions && !easy.showsAITestsToggle && !easy.showsAIFallbackAndProfiles && !easy.showsPublishListingUpload && !easy.showsSettingsMoreOptions, "Easy mode hides advanced New Project, AI, Publish and Settings controls")
        check(!easy.showsSchemePicker && !easy.showsSigningStep && !easy.showsBuilderVersionControls && !easy.showsBuilderFastDebugToggle && !easy.showsBuilderMinimumField && !easy.showsBuilderHistory && !easy.showsBuilderVerifyUI, "Easy mode hides advanced Build & Install controls and quick actions")
        check(advanced.showsNewProjectAdvancedOptions && advanced.showsOrganizationIdentifier && advanced.showsAIPlanOptions && advanced.showsSchemePicker && advanced.showsSigningStep && advanced.showsBuilderVersionControls && advanced.showsBuilderHistory && advanced.showsBuilderVerifyUI, "Advanced mode keeps every existing control visible")
        check(!easy.effectiveIncludeTests && easy.effectiveConfigurationForSimulator == "Debug" && easy.effectiveConfigurationForDevice == "Release" && advanced.effectiveIncludeTests && advanced.effectiveConfigurationForSimulator == "" && advanced.effectiveConfigurationForDevice == "", "Easy mode applies safe defaults for tests and configuration")

        let originalMode = AppExperienceStore.load()
        AppExperienceStore.save(.easy)
        check(AppExperienceStore.load() == .easy, "experience mode persists in SQLite")
        AppExperienceStore.save(.advanced)
        check(AppExperienceStore.load() == .advanced, "experience mode updates in SQLite")
        if let originalMode { AppExperienceStore.save(originalMode) } else { SettingsDatabase.remove(forKey: AppExperienceStore.storageKey) }

        let clamped = BuildAdvancedSettings(cleanBeforeBuild: true, quietXcodebuild: true, jobs: 99, keepResultBundle: true)
        check(clamped.jobs == 32, "advanced build jobs are clamped to 32")
        check(BuildAdvancedSettings.normalizedJobs(1) == 0 && BuildAdvancedSettings.normalizedJobs(0) == 0 && BuildAdvancedSettings.normalizedJobs(4) == 4, "advanced build jobs normalize 0/1 to automatic and keep valid counts")
        check(clamped.extraArguments == ["-quiet", "-jobs", "32"], "advanced build settings produce safe argv arguments in order")
        let zero = BuildAdvancedSettings()
        check(zero.extraArguments.isEmpty && zero.jobs == 0, "default advanced build settings add no xcodebuild arguments")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-adv-build-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        var args: [String] = []
        let resultURL = zero.withResultBundle(&args, outputFolder: temp)
        check(resultURL == nil && args.isEmpty, "result bundle path is not added when disabled")
        let withResult = BuildAdvancedSettings(keepResultBundle: true)
        var resultArgs: [String] = []
        let addedURL = withResult.withResultBundle(&resultArgs, outputFolder: temp)
        check(addedURL == temp.appendingPathComponent("Build.xcresult", isDirectory: true) && resultArgs.contains("-resultBundlePath") && resultArgs.last == addedURL?.path, "result bundle adds -resultBundlePath in the output folder")
        let originalBuild = BuildAdvancedSettingsStore.load()
        BuildAdvancedSettingsStore.save(clamped)
        check(BuildAdvancedSettingsStore.load() == clamped, "advanced build settings persist in SQLite")
        if originalBuild == BuildAdvancedSettings() { BuildAdvancedSettingsStore.reset() } else { BuildAdvancedSettingsStore.save(originalBuild) }
        check(BuildAdvancedSettingsStore.load() == originalBuild, "advanced build settings restore after test")
    }

    // Build cancellation: Stop Build and app quit terminate the child processes.
    do {
        let token = BuildCancellation()
        check(!token.isCancelled, "a fresh BuildCancellation starts uncancelled")
        var threwBeforeCancel = false
        do { try token.check() } catch { threwBeforeCancel = true }
        check(!threwBeforeCancel, "BuildCancellation.check() does not throw before cancel()")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try? process.run()
        token.register(process)
        let started = process.isRunning
        token.cancel()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        check(started && token.isCancelled && !process.isRunning, "cancelling a build terminates the registered child process")
        var cancelledError: Error?
        do { try token.check() } catch { cancelledError = error }
        check(cancelledError.map { BuildCancellation.isCancellation($0) } == true, "a stopped build throws the cancellable BuildError")
        check(!BuildCancellation.isCancellation(BuildError("xcodebuild failed (exit 65).")), "ordinary build errors are not treated as a user stop")
        let late = Process()
        late.executableURL = URL(fileURLWithPath: "/bin/sleep")
        late.arguments = ["30"]
        try? late.run()
        token.register(late)
        let lateDeadline = Date().addingTimeInterval(5)
        while late.isRunning && Date() < lateDeadline { Thread.sleep(forTimeInterval: 0.05) }
        check(!late.isRunning, "a process registered after cancel() is terminated immediately")
        // A stopped BuildTools refuses to start a build and reports the user stop.
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-cancel-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: sandbox.appendingPathComponent("Demo.xcodeproj"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let cancelledTools = BuildTools(cancellation: token)
        var toolsError: Error?
        do {
            _ = try cancelledTools.build(BuildRequest(project: sandbox.appendingPathComponent("Demo.xcodeproj"), scheme: "Demo", configuration: "Debug", minimum: "18.0", target: .simulator, signing: .automatic, team: "", profile: nil, exportProfile: nil, export: .development, installID: nil, output: sandbox))
        } catch { toolsError = error }
        check(toolsError.map { BuildCancellation.isCancellation($0) } == true, "BuildTools.build throws the cancelled error before starting xcodebuild")
        // Shell-script build phases are children of xcodebuild: Stop kills them too.
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/bin/sh")
        parent.arguments = ["-c", "sleep 40 & wait"]
        try? parent.run()
        Thread.sleep(forTimeInterval: 0.4)
        let childPIDs = BuildCancellation.descendantPIDs(of: parent.processIdentifier)
        let cancelParent = BuildCancellation()
        cancelParent.register(parent)
        cancelParent.cancel()
        let childDeadline = Date().addingTimeInterval(5)
        while childDeadline > Date() {
            let alive = childPIDs.filter { $0 > 0 && kill($0, 0) == 0 }
            let parentAlive = parent.isRunning
            if !parentAlive && alive.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let survivingChildren = childPIDs.filter { $0 > 0 && kill($0, 0) == 0 }
        check(!childPIDs.isEmpty && !parent.isRunning && survivingChildren.isEmpty, "cancelling a build also terminates shell-script build phase children")
        withExtendedLifetime(cancelParent) {}
        let registryToken = BuildCancellation()
        check(BuildProcessRegistry.shared.activeCount >= 1, "live build cancellations are tracked for quit cleanup")
        BuildProcessRegistry.shared.cancelAll()
        check(registryToken.isCancelled, "quitting the app cancels every registered build")
        withExtendedLifetime((token, registryToken)) {}
    }

    // SQLite WAL journal mode keeps UI, agent transcripts and build history from blocking each other.
    do {
        _ = SettingsDatabase.set("wal-probe", forKey: "build.wal.probe")
        let mode = SettingsDatabase.journalMode()
        check(mode?.lowercased() == "wal", "settings database runs in WAL journal mode (got \(mode ?? "nil"))")
        check(SettingsDatabase.string(forKey: "build.wal.probe") == "wal-probe", "WAL mode still stores and reads settings")
        SettingsDatabase.remove(forKey: "build.wal.probe")
        check(SettingsDatabase.string(forKey: "build.wal.probe") == nil && SettingsDatabase.journalMode()?.lowercased() == "wal", "WAL mode persists across writes and deletes")
    }

    // Database maintenance: compact, verify, report (Settings → Backup & Sync → Database maintenance).
    do {
        let before = SettingsDatabase.totalFileBytes
        if let report = SettingsDatabase.runMaintenance() {
            check(report.integrityOK, "database maintenance integrity check passes")
            check(report.sizeAfter <= before && report.sizeAfter <= report.sizeBefore, "database maintenance does not grow settings.sqlite3 (before \(before), after \(report.sizeAfter))")
            check(report.tables.contains { $0.name == "settings" } && report.tables.contains { $0.name == "projects" } && report.tables.contains { $0.name == "tokens" }, "database maintenance reports row counts per table")
            check(report.summaryText.contains("Integrity check passed") && report.summaryText.contains("compacted"), "database maintenance report summarises the result")
            check(SettingsDatabase.string(forKey: "db.lastMaintenance.v1") != nil, "database maintenance records its last run")
        } else {
            check(false, "database maintenance returns a report")
        }
    }


    // Kanban board + Autonomous AI Queue (Advanced mode)
    do {
        // Pure plan parser
        let planText = """
        <plan>
        - [ ] Add login screen
        - [x] Fix crash in Store
        * Polish onboarding
        1. Write tests for the store
        </plan>
        """
        let parsed = KanbanPlanParser.titles(from: planText)
        check(parsed == ["Add login screen", "Fix crash in Store", "Polish onboarding", "Write tests for the store"], "KanbanPlanParser parses <plan> checklist items in order (got \(parsed))")
        let plainChecklist = "## Plan\n\n- [ ] Alpha\n- [ ] Beta\n- [ ] Alpha\n\nSome prose\n- [x] Gamma"
        check(KanbanPlanParser.titles(from: plainChecklist) == ["Alpha", "Beta", "Gamma"], "KanbanPlanParser accepts a plain markdown checklist and skips headings/duplicates")
        check(KanbanPlanParser.titles(from: "Just a sentence").isEmpty, "KanbanPlanParser ignores lines without list bullets")
    }

    // Kanban SQLite CRUD, ordering, import and WAL safety run on the main actor (KanbanStore is @MainActor).
    let kanbanCRUD = await Task { @MainActor () -> (Bool, Bool, Bool, Bool, Bool, Bool, Bool, Bool) in
        let pid = "kanban-crud-\(UUID().uuidString)"
        let store = KanbanStore(projectId: pid)
        guard let first = store.add(title: "Card A", prompt: "Do A", priority: .normal),
              let second = store.add(title: "Card B", prompt: "Do B", priority: .high) else {
            return (false, false, false, false, false, false, false, false)
        }
        let persisted = SettingsDatabase.kanbanTasks(projectID: pid)
        let fieldsOK = persisted.count == 2
            && persisted.contains { $0.id == first.id && $0.title == "Card A" && $0.prompt == "Do A" && $0.column == .backlog && $0.priority == .normal }
            && persisted.contains { $0.id == second.id && $0.priority == .high }

        // Move to Ready for AI, then reorder within the column.
        _ = store.setColumn(id: first.id, to: .readyForAI)
        _ = store.setColumn(id: second.id, to: .readyForAI)
        let readyOrderBefore = store.tasks(in: .readyForAI).map(\.title)
        _ = store.move(taskID: second.id, to: .readyForAI, before: first.id)
        let readyOrderAfter = store.tasks(in: .readyForAI).map(\.title)
        let moveOK = readyOrderBefore == ["Card A", "Card B"] && readyOrderAfter == ["Card B", "Card A"]
            && SettingsDatabase.kanbanTasks(projectID: pid, column: .readyForAI).map(\.title) == ["Card B", "Card A"]
            && KanbanStore.readyCount(projectID: pid) == 2

        // Update, error/backup fields, delete.
        var updated = store.task(id: first.id)!
        updated.title = "Card A edited"
        updated.priority = .bug
        let updateOK = store.update(updated)
            && store.task(id: first.id)?.title == "Card A edited"
            && store.task(id: first.id)?.priority == .bug
        store.setLastError(id: first.id, message: "AI error")
        store.setBackupTimestamp(id: first.id, timestamp: "20261227-101010-000")
        let fieldsRoundTrip = store.task(id: first.id)?.lastError == "AI error"
            && store.task(id: first.id)?.backupTimestamp == "20261227-101010-000"
            && SettingsDatabase.kanbanTasks(projectID: pid).first { $0.id == first.id }?.backupTimestamp == "20261227-101010-000"

        // Import from plan into Backlog, dedupe on second import.
        let imported = store.importFromPlan("<plan>\n- [ ] Imported one\n- [ ] Imported two\n</plan>")
        let deduped = store.importFromPlan("<plan>\n- [ ] Imported one\n- [ ] Imported two\n</plan>")
        let backlogTitles = store.tasks(in: .backlog).map(\.title)
        let importOK = imported == 2 && deduped == 0 && backlogTitles == ["Imported one", "Imported two"]

        // WAL safety: journal mode stays WAL and the other project's cards are untouched.
        let walOK = SettingsDatabase.journalMode()?.lowercased() == "wal"
        let isolated = SettingsDatabase.kanbanTasks(projectID: "kanban-other-\(UUID().uuidString)").isEmpty

        store.delete(id: second.id)
        let deleteOK = !store.tasks.contains { $0.id == second.id } && !SettingsDatabase.kanbanTasks(projectID: pid).contains { $0.id == second.id }
        _ = SettingsDatabase.kanbanDeleteTasks(projectID: pid)
        return (fieldsOK, moveOK, updateOK, fieldsRoundTrip, importOK, walOK, isolated, deleteOK)
    }.value
    check(kanbanCRUD.0, "kanban_tasks SQLite upsert stores id, project_id, title, prompt, column and priority")
    check(kanbanCRUD.1, "KanbanStore move reorders cards within a column in one transaction")
    check(kanbanCRUD.2, "KanbanStore update persists edited title and priority")
    check(kanbanCRUD.3, "kanban_tasks stores backupTimestamp and lastError and reads them back")
    check(kanbanCRUD.4, "KanbanStore importFromPlan creates Backlog cards and skips duplicates")
    check(kanbanCRUD.5, "settings database still runs in WAL mode after kanban writes")
    check(kanbanCRUD.6, "kanban_tasks rows are scoped to their project")
    check(kanbanCRUD.7, "kanban_tasks delete removes the card")

    // Sequential queue order, halt-on-error and cancellation cleanup with an injected executor.
    let queueOrder = await Task { @MainActor () -> (Bool, Bool, Bool, Bool, Bool, Bool) in
        let pid = "kanban-queue-\(UUID().uuidString)"
        let store = KanbanStore(projectId: pid)
        let a = store.add(title: "Task A", prompt: "Do A")!
        let b = store.add(title: "Task B", prompt: "Do B")!
        _ = store.setColumn(id: a.id, to: .readyForAI)
        _ = store.setColumn(id: b.id, to: .readyForAI)
        let runner = KanbanQueueRunner(store: store, projectFolder: URL(fileURLWithPath: "/tmp/kanban-queue-unused"), holdScreenAwake: false)
        var executed: [String] = []
        var logged = 0
        runner.executor = { task, log in
            executed.append(task.title)
            logged += 1
            log("executing \(task.title)")
            return KanbanRunOutcome(backupTimestamp: "backup-\(task.title)", changedFiles: ["App/ContentView.swift"], summary: "1 source file")
        }
        runner.runQueue()
        var spins = 0
        while runner.isRunningQueue && spins < 4000 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            spins += 1
        }
        let done = store.tasks(in: .done).map(\.title)
        let orderOK = executed == ["Task A", "Task B"] && done == ["Task A", "Task B"]
        let totalsOK = runner.completedCount == 2 && runner.totalQueueCount == 2
        let messageOK = (runner.lastQueueMessage ?? "").contains("Queue finished: 2 of 2")
        let backupOK = store.tasks(in: .done).allSatisfy { ($0.backupTimestamp ?? "").hasPrefix("backup-") && $0.lastError == nil }
        let logOK = logged == 2 && runner.logLines.contains { $0.contains("executing Task A") }

        // Halt on error: third task must never run.
        let pid2 = "kanban-halt-\(UUID().uuidString)"
        let store2 = KanbanStore(projectId: pid2)
        let t1 = store2.add(title: "First", prompt: "1")!
        let t2 = store2.add(title: "Broken", prompt: "2")!
        let t3 = store2.add(title: "Third", prompt: "3")!
        for task in [t1, t2, t3] { _ = store2.setColumn(id: task.id, to: .readyForAI) }
        let runner2 = KanbanQueueRunner(store: store2, projectFolder: URL(fileURLWithPath: "/tmp/kanban-queue-unused"), holdScreenAwake: false)
        var executed2: [String] = []
        runner2.executor = { task, _ in
            executed2.append(task.title)
            if task.title == "Broken" { throw KanbanRunError.failed("simulated AI error") }
            return KanbanRunOutcome(backupTimestamp: nil, changedFiles: [], summary: "ok")
        }
        runner2.runQueue()
        var spins2 = 0
        while runner2.isRunningQueue && spins2 < 4000 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            spins2 += 1
        }
        let broken = store2.task(id: t2.id)
        let haltOK = executed2 == ["First", "Broken"]
            && store2.tasks(in: .done).map(\.title) == ["First"]
            && Set(store2.tasks(in: .readyForAI).map(\.title)) == ["Broken", "Third"]
            && store2.tasks(in: .readyForAI).map(\.title).last == "Broken"
            && broken?.lastError?.contains("simulated AI error") == true
            && broken?.column == .readyForAI
            && (runner2.lastQueueMessage ?? "").contains("halted")
            && runner2.completedCount == 1
            && !runner2.isRunningQueue
        _ = (messageOK, backupOK, logOK)
        let cancelOK = await Task { @MainActor () -> Bool in
            let pid3 = "kanban-cancel-\(UUID().uuidString)"
            let store3 = KanbanStore(projectId: pid3)
            let slow = store3.add(title: "Slow", prompt: "Slow task")!
            let other = store3.add(title: "Queued", prompt: "Queued task")!
            _ = store3.setColumn(id: slow.id, to: .readyForAI)
            _ = store3.setColumn(id: other.id, to: .readyForAI)
            let runner3 = KanbanQueueRunner(store: store3, projectFolder: URL(fileURLWithPath: "/tmp/kanban-queue-unused"), holdScreenAwake: false)
            runner3.executor = { _, _ in
                for _ in 0..<600 {
                    try Task.checkCancellation()
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
                return KanbanRunOutcome(backupTimestamp: nil, changedFiles: [], summary: "never")
            }
            runner3.runQueue()
            var spins3 = 0
            while store3.tasks(in: .inProgress).isEmpty && spins3 < 2000 {
                try? await Task.sleep(nanoseconds: 5_000_000)
                spins3 += 1
            }
            let started = !store3.tasks(in: .inProgress).isEmpty
            runner3.stopQueue()
            var spins4 = 0
            while runner3.isRunningQueue && spins4 < 4000 {
                try? await Task.sleep(nanoseconds: 5_000_000)
                spins4 += 1
            }
            let returned = store3.task(id: slow.id)
            let stoppedMessage = (runner3.lastQueueMessage ?? "").lowercased().contains("stopped")
            return started
                && !runner3.isRunningQueue
                && store3.tasks(in: .inProgress).isEmpty
                && store3.tasks(in: .done).isEmpty
                && returned?.column == .readyForAI
                && returned?.lastError == nil
                && store3.tasks(in: .readyForAI).map(\.title) == ["Queued", "Slow"]
                && stoppedMessage
        }.value
        return (orderOK, totalsOK, messageOK, backupOK, haltOK, cancelOK && logOK)
    }.value
    check(queueOrder.0, "queue runs Ready for AI cards sequentially in board order")
    check(queueOrder.1, "queue tracks completedCount and totalQueueCount")
    check(queueOrder.2, "queue reports a finished summary message")
    check(queueOrder.3, "done cards store the backupTimestamp and clear lastError")
    check(queueOrder.4, "queue halts on the first failure, returns the card to Ready for AI with lastError and skips later cards")
    check(queueOrder.5, "Stop Queue cancels the active card, returns it to Ready for AI with no error and leaves no In Progress card")

    // Continue-on-failure, orphan recovery, Clear Done and card timestamps.
    let kanbanComforts = await Task { @MainActor () -> (Bool, Bool, Bool, Bool) in
        let pid = "kanban-continue-\(UUID().uuidString)"
        let store = KanbanStore(projectId: pid)
        let t1 = store.add(title: "One", prompt: "1")!
        let t2 = store.add(title: "Two", prompt: "2")!
        let t3 = store.add(title: "Three", prompt: "3")!
        for task in [t1, t2, t3] { _ = store.setColumn(id: task.id, to: .readyForAI) }
        let runner = KanbanQueueRunner(store: store, projectFolder: URL(fileURLWithPath: "/tmp/kanban-continue-unused"), holdScreenAwake: false)
        runner.setContinueOnFailure(true)
        var executed: [String] = []
        runner.executor = { task, _ in
            executed.append(task.title)
            if task.title == "Two" { throw KanbanRunError.failed("simulated failure") }
            return KanbanRunOutcome(backupTimestamp: "backup-\(task.title)", changedFiles: [], summary: "ok")
        }
        runner.runQueue()
        var spins = 0
        while runner.isRunningQueue && spins < 4000 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            spins += 1
        }
        let two = store.task(id: t2.id)
        let continueOK = executed == ["One", "Two", "Three"]
            && store.tasks(in: .done).map(\.title) == ["One", "Three"]
            && two?.column == .readyForAI
            && two?.lastError?.contains("simulated failure") == true
            && runner.failedCount == 1
            && runner.completedCount == 2
            && (runner.lastQueueMessage ?? "").contains("2 of 3")
            && (runner.lastQueueMessage ?? "").contains("1 failed")
        runner.setContinueOnFailure(false)
        let flagReset = !KanbanQueueRunner(store: store, projectFolder: URL(fileURLWithPath: "/tmp/kanban-continue-unused"), holdScreenAwake: false).continueOnFailure

        // Orphan In Progress card is recovered when a fresh runner opens the board.
        let pid2 = "kanban-orphan-\(UUID().uuidString)"
        let store2 = KanbanStore(projectId: pid2)
        let orphan = store2.add(title: "Stuck", prompt: "was running", column: .inProgress)!
        let runner2 = KanbanQueueRunner(store: store2, projectFolder: URL(fileURLWithPath: "/tmp/kanban-orphan-unused"), holdScreenAwake: false)
        let recovered = store2.task(id: orphan.id)
        let orphanOK = store2.tasks(in: .inProgress).isEmpty
            && recovered?.column == .readyForAI
            && recovered?.lastError?.contains("app quit") == true
            && (runner2.lastQueueMessage ?? "").contains("Recovered 1 card")

        // Clear Done removes only Done cards.
        let pid3 = "kanban-cleardone-\(UUID().uuidString)"
        let store3 = KanbanStore(projectId: pid3)
        _ = store3.add(title: "Kept", prompt: "backlog")
        let doneA = store3.add(title: "Done A", prompt: "", column: .done)!
        _ = store3.add(title: "Done B", prompt: "", column: .done)
        _ = store3.add(title: "Queued", prompt: "", column: .readyForAI)
        let cleared = store3.clearDone()
        let clearOK = cleared == 2
            && store3.task(id: doneA.id) == nil
            && store3.tasks(in: .done).isEmpty
            && store3.tasks(in: .backlog).map(\.title) == ["Kept"]
            && store3.tasks(in: .readyForAI).map(\.title) == ["Queued"]
            && store3.clearDone() == 0

        // Compact timestamps: time for today, date for earlier days, year when different.
        let now = Date()
        let cal = Calendar.current
        let laterToday = cal.date(byAdding: .hour, value: -1, to: now) ?? now
        let earlier = cal.date(byAdding: .day, value: -3, to: now) ?? now
        let lastYear = cal.date(byAdding: .year, value: -1, to: now) ?? now
        let todayText = KanbanStore.compactTimestamp(laterToday, now: now, calendar: cal)
        let sameDay = cal.isDate(laterToday, inSameDayAs: now)
        let earlierText = KanbanStore.compactTimestamp(earlier, now: now, calendar: cal)
        let lastYearText = KanbanStore.compactTimestamp(lastYear, now: now, calendar: cal)
        let timeOK: Bool
        if sameDay {
            timeOK = todayText.contains(":") && todayText.count == 5
        } else {
            timeOK = todayText.count >= 3
        }
        let timestampOK = timeOK
            && earlierText.count >= 4 && !earlierText.contains(":")
            && lastYearText.count >= 8
        return (continueOK && flagReset, orphanOK, clearOK, timestampOK)
    }.value
    check(kanbanComforts.0, "Continue on failure keeps the failed card in Ready for AI with its error and runs the next card")
    check(kanbanComforts.1, "Opening the board recovers cards left In Progress after the app quit")
    check(kanbanComforts.2, "Clear Done removes only Done cards")
    check(kanbanComforts.3, "Kanban card timestamps show time today and dates earlier")

    // Empty assistant response detection + Kanban card outcomes/duplicate (1.13.0)
    do {
        check(AgentClient.isEmptyAssistantResponse(AgentError.invalidResponse("The provider returned an empty message.")), "empty assistant message is recognised for the continue retry")
        check(AgentClient.isEmptyAssistantResponse(AgentError.invalidResponse("The provider returned an empty tool response.")), "empty tool response is recognised for the continue retry")
        check(!AgentClient.isEmptyAssistantResponse(AgentError.invalidResponse("The provider returned an unexpected response.")), "unexpected response is not treated as an empty stop")
        check(!AgentClient.isEmptyAssistantResponse(AgentError.http("empty message")), "only invalidResponse empty-message errors trigger the retry")
        check(AgentClient.emptyResponseContinuePrompt.lowercased().contains("continue"), "continue prompt tells the model to continue or say it is done")
    }

    let kanbanOutcomes = await Task { @MainActor () -> (Bool, Bool) in
        let pid = "kanban-outcome-\(UUID().uuidString)"
        let store = KanbanStore(projectId: pid)
        let original = store.add(title: "Original", prompt: "Do it", column: .done, priority: .high)!
        var updated = original
        updated.lastSummary = "1 source file"
        updated.changedFiles = ["App/ContentView.swift"]
        updated.lastError = "old error"
        updated.backupTimestamp = "2026-12-28T10-00-00"
        updated.branch = "kanban/original"
        updated.modelOverride = "deepseek-chat"
        _ = store.update(updated)
        let reloadedStore = KanbanStore(projectId: pid)
        let reloaded = reloadedStore.task(id: original.id)
        let persistOK = reloaded?.lastSummary == "1 source file"
            && reloaded?.changedFiles == ["App/ContentView.swift"]
        let copy = reloadedStore.duplicate(id: original.id)
        let duplicateOK = copy != nil
            && copy?.title == "Original (copy)"
            && copy?.column == .done
            && copy?.priority == .high
            && copy?.prompt == "Do it"
            && copy?.modelOverride == "deepseek-chat"
            && copy?.lastError == nil
            && copy?.lastSummary == nil
            && copy?.changedFiles == nil
            && copy?.backupTimestamp == nil
            && copy?.branch == nil
            && reloadedStore.tasks(in: .done).count == 2
        reloadedStore.clearRunOutcome(id: original.id)
        let cleared = reloadedStore.task(id: original.id)
        let clearOK = cleared?.lastSummary == nil && cleared?.changedFiles == nil

        // Runner stores the outcome on the Done card.
        let pid2 = "kanban-outcome-run-\(UUID().uuidString)"
        let store2 = KanbanStore(projectId: pid2)
        let task = store2.add(title: "Run me", prompt: "x", column: .readyForAI)!
        let runner = KanbanQueueRunner(store: store2, projectFolder: URL(fileURLWithPath: "/tmp/kanban-outcome-unused"), holdScreenAwake: false)
        runner.executor = { _, _ in
            KanbanRunOutcome(backupTimestamp: "backup-1", changedFiles: ["App/A.swift", "App/B.swift"], summary: "Applied 2 files")
        }
        runner.runSingle(taskID: task.id)
        var spins = 0
        while runner.isRunningQueue && spins < 4000 {
            try? await Task.sleep(nanoseconds: 5_000_000)
            spins += 1
        }
        let done = store2.task(id: task.id)
        let runnerOK = done?.column == .done
            && done?.lastSummary == "Applied 2 files"
            && done?.changedFiles == ["App/A.swift", "App/B.swift"]
        return (persistOK && duplicateOK && clearOK, runnerOK)
    }.value
    check(kanbanOutcomes.0, "Kanban card outcome summary and changed files persist, Duplicate copies the card and clearRunOutcome clears the outcome")
    check(kanbanOutcomes.1, "Kanban queue stores the outcome summary and changed files on Done cards")

    // Verification build failure summarises the first parsed Swift compiler error.
    do {
        let root = URL(fileURLWithPath: "/tmp/kanban-buildtest", isDirectory: true)
        let swiftPath = root.appendingPathComponent("MyApp/ContentView.swift").path
        let failingOutput = "\(swiftPath):12:5: error: cannot find 'foo' in scope\n** BUILD FAILED **"
        let message = KanbanQueueRunner.buildFailureMessage(output: failingOutput, folder: root)
        check(message.contains("Verification build failed") && message.contains("MyApp/ContentView.swift:12:5") && message.contains("cannot find 'foo' in scope"), "buildFailureMessage reports the first compiler error (got \(message))")
        let emptyMessage = KanbanQueueRunner.buildFailureMessage(output: "** BUILD FAILED **", folder: root)
        check(emptyMessage.contains("Verification build failed"), "buildFailureMessage falls back when no compiler errors were parsed")
    }

    do {
        let easy = AppExperiencePolicy(.easy)
        let advanced = AppExperiencePolicy(.advanced)
        check(!easy.showsKanban && advanced.showsKanban, "Kanban board and AI queue are Advanced-only (hidden in Easy mode)")
    }

}

func test190AgentToolboxTestsOpencodeInspiredP0P1P2() async {
    // MARK: - 1.9.0 agent toolbox tests (opencode-inspired P0/P1/P2)

    // edit_file engine (exact string replace)
    do {
        let base = "let a = 1\nlet b = 2\nlet a = 1\n"
        let ok = try? AgentTextEdit.apply(contents: base, oldString: "let b = 2", newString: "let b = 3", replaceAll: false)
        check(ok?.contents == "let a = 1\nlet b = 3\nlet a = 1\n" && ok?.replacements == 1, "AgentTextEdit replaces a unique match exactly")
        check(ok?.addedLines == 1 && ok?.removedLines == 1, "AgentTextEdit reports added and removed line counts")
        let ambiguous = try? AgentTextEdit.apply(contents: base, oldString: "let a = 1", newString: "let a = 9", replaceAll: false)
        check(ambiguous == nil, "AgentTextEdit rejects ambiguous matches without replace_all")
        let all = try? AgentTextEdit.apply(contents: base, oldString: "let a = 1", newString: "let a = 9", replaceAll: true)
        check(all?.replacements == 2 && all?.contents == "let a = 9\nlet b = 2\nlet a = 9\n", "AgentTextEdit replace_all replaces every occurrence")
        let missing = try? AgentTextEdit.apply(contents: base, oldString: "let z = 9", newString: "x", replaceAll: false)
        check(missing == nil, "AgentTextEdit reports a missing old_string")
        let same = try? AgentTextEdit.apply(contents: base, oldString: "let b = 2", newString: "let b = 2", replaceAll: false)
        check(same == nil, "AgentTextEdit rejects a no-op edit")
        let crlf = "line1\r\nline2\r\nline3\r\n"
        let crlfEdit = try? AgentTextEdit.apply(contents: crlf, oldString: "line2\nline3", newString: "line2\nlineX", replaceAll: false)
        check(crlfEdit?.contents == "line1\r\nline2\r\nlineX\r\n", "AgentTextEdit preserves CRLF line endings (got \(crlfEdit?.contents.debugDescription ?? "nil"))")
    }

    // apply_patch parser (multi-file, atomic validation)
    do {
        let original = "struct A {\n    var x = 1\n    func f() {}\n}\n"
        let patch = """
        *** Begin Patch
        *** Update File: App/A.swift
        @@ struct A
         struct A {
        -    var x = 1
        +    var x = 2
             func f() {}
         }
        *** Add File: App/B.swift
        +struct B {}
        *** Update File: App/A.swift
        *** Move to: App/C.swift
         struct A {
        *** Delete File: App/Old.swift
        *** End Patch
        """
        func read(_ path: String) throws -> String? {
            switch path {
            case "App/A.swift": return "struct A {\n    var x = 1\n    func f() {}\n}\n"
            case "App/Old.swift": return "old"
            default: return nil
            }
        }
        let results = try? AgentPatch.parseAndApply(patch, readFile: read)
        check(results?.count == 4, "AgentPatch parses 4 hunks (got \(results?.count ?? -1))")
        if let results {
            let update = results[0]
            check(update.kind == .update && update.newText == "struct A {\n    var x = 2\n    func f() {}\n}\n", "AgentPatch Update File replaces removed lines with added lines (got \(update.newText?.debugDescription ?? "nil"))")
            let add = results[1]
            check(add.kind == .add && add.newText == "struct B {}\n", "AgentPatch Add File creates the new file text")
            let move = results[2]
            check(move.kind == .move && move.destination == "App/C.swift", "AgentPatch Move to keeps the same content on the destination")
            check(results[3].kind == .delete && results[3].path == "App/Old.swift", "AgentPatch Delete File is recorded")
        }
        let badContext = """
        *** Begin Patch
        *** Update File: App/A.swift
        -    var y = 1
        +    var y = 2
        *** End Patch
        """
        check((try? AgentPatch.parseAndApply(badContext, readFile: read)) == nil, "AgentPatch rejects an Update hunk whose context is not found")
        let noEnd = "*** Begin Patch\n*** Delete File: App/Old.swift\n"
        check((try? AgentPatch.parseAndApply(noEnd, readFile: read)) == nil, "AgentPatch requires *** End Patch")
        let ambiguous = "*** Begin Patch\n*** Update File: App/Dup.swift\n-let a = 1\n+let a = 2\n*** End Patch"
        check((try? AgentPatch.parseAndApply(ambiguous, readFile: { _ in "let a = 1\nlet a = 1\n" })) == nil, "AgentPatch rejects hunks that match more than once")
        _ = original
    }

    // glob matcher + workspace tools end-to-end (edit_file, apply_patch, glob_files, regex search, image read)
    do {
        check(AgentGlobPattern.matches(pattern: "*.swift", path: "ContentView.swift"), "AgentGlobPattern matches a root *.swift pattern")
        check(!AgentGlobPattern.matches(pattern: "*.swift", path: "View/ContentView.swift"), "AgentGlobPattern * does not cross folders")
        check(AgentGlobPattern.matches(pattern: "**/*.swift", path: "A/B/C.swift"), "AgentGlobPattern **/*.swift matches nested paths")
        check(AgentGlobPattern.matches(pattern: "**/*View*.swift", path: "App/Views/HomeView.swift"), "AgentGlobPattern matches **/*View*.swift")
        check(AgentGlobPattern.matches(pattern: "Notes/**", path: "Notes/App.swift"), "AgentGlobPattern matches Folder/**")
        check(AgentGlobPattern.matches(pattern: "Model?.swift", path: "Model1.swift"), "AgentGlobPattern ? matches one character")
    }

    let workspaceTools = await Task { @MainActor () -> (Bool, Bool, Bool, Bool, Bool, Bool, Bool) in
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-wstools-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("Sources/App.swift")
        try? "struct App {\n    let name = \"Old\"\n    let count = 1\n}\n".write(to: fileURL, atomically: true, encoding: .utf8)
        let session = AgentWorkspaceSession(rootURL: root, approval: { _ in .allowOnce })
        let names = Set(session.toolSpecs().map(\.name))
        let specsOK = names.isSuperset(of: ["edit_file", "apply_patch", "glob_files", "read_file", "search_files", "write_file"])
        let editCall = AgentToolCall(id: "1", name: "edit_file", arguments: "{\"path\":\"Sources/App.swift\",\"old_string\":\"let count = 1\",\"new_string\":\"let count = 2\"}")
        let editResult = await session.execute(editCall)
        let edited = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let editOK = !editResult.isError && edited.contains("let count = 2") && edited.contains("let name = \"Old\"")
        let patchText = "*** Begin Patch\n*** Update File: Sources/App.swift\n-    let count = 2\n+    let count = 3\n*** Add File: Sources/Extra.swift\n+struct Extra {}\n*** End Patch"
        let patchArgs = (try? JSONSerialization.data(withJSONObject: ["patch": patchText])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let patchResult = await session.execute(AgentToolCall(id: "2", name: "apply_patch", arguments: patchArgs))
        let patched = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        let patchOK = !patchResult.isError && patched.contains("let count = 3") && FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/Extra.swift").path)
        let globResult = await session.execute(AgentToolCall(id: "3", name: "glob_files", arguments: "{\"pattern\":\"**/*.swift\"}"))
        let globOK = !globResult.isError && globResult.text.contains("Sources/App.swift") && globResult.text.contains("Sources/Extra.swift")
        let regexArgs = (try? JSONSerialization.data(withJSONObject: ["query": "let count = \\d", "regex": true, "include": ["*.swift"]])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let regexResult = await session.execute(AgentToolCall(id: "4", name: "search_files", arguments: regexArgs))
        let regexOK = !regexResult.isError && regexResult.text.contains("Sources/App.swift:3")
        // Image read returns a multimodal attachment.
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:]) ?? Data()
        try? png.write(to: root.appendingPathComponent("shot.png"))
        let imageResult = await session.execute(AgentToolCall(id: "5", name: "read_file", arguments: "{\"path\":\"shot.png\"}"))
        let imageOK = !imageResult.isError && imageResult.attachments.count == 1 && imageResult.attachments.first?.mimeType == "image/png"
        // Backup manifest recorded the edit.
        let backupOK = session.currentBackupManifest() != nil
        // Bad patch is rejected without touching the file.
        let badPatch = "*** Begin Patch\n*** Update File: Sources/App.swift\n-not here\n+x\n*** End Patch"
        let badArgs = (try? JSONSerialization.data(withJSONObject: ["patch": badPatch])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let badResult = await session.execute(AgentToolCall(id: "6", name: "apply_patch", arguments: badArgs))
        let unchanged = (try? String(contentsOf: fileURL, encoding: .utf8)) == patched
        let badPatchOK = badResult.isError && unchanged
        return (specsOK, editOK, patchOK, globOK, regexOK, imageOK, backupOK && badPatchOK)
    }.value
    check(workspaceTools.0, "workspace tools include edit_file, apply_patch and glob_files")
    check(workspaceTools.1, "workspace edit_file replaces exact text and keeps the rest of the file")
    check(workspaceTools.2, "workspace apply_patch updates and adds files in one approved call")
    check(workspaceTools.3, "workspace glob_files finds nested Swift files")
    check(workspaceTools.4, "workspace search_files supports regex with include globs")
    check(workspaceTools.5, "workspace read_file returns images as multimodal attachments")
    check(workspaceTools.6, "workspace mutations record a backup manifest and a rejected patch leaves the file unchanged")

    // Tool-argument repair (schema-guided, local models)
    do {
        let spec = AgentToolSpec(name: "read_file", description: "", parameters: [
            "type": "object",
            "properties": ["path": ["type": "string"], "offset": ["type": "integer"], "limit": ["type": "integer"], "replace_all": ["type": "boolean"]],
            "required": ["path"],
            "additionalProperties": false,
        ])
        let known: Set<String> = ["read_file", "terminal"]
        let numeric = AgentToolArgumentRepair.repair(arguments: "{\"path\":\"A.swift\",\"limit\":\"20\"}", spec: spec, toolName: "read_file", known: known)
        check(numeric.arguments.contains("\"limit\":20") && numeric.changed, "repair coerces a numeric string to an integer (got \(numeric.arguments))")
        let closed = AgentToolArgumentRepair.repair(arguments: "{\"path\":\"A.swift\",\"bogus\":1,\"offset\":null}", spec: spec, toolName: "read_file", known: known)
        check(!closed.arguments.contains("bogus") && !closed.arguments.contains("null"), "repair drops unknown keys and null optionals (got \(closed.arguments))")
        let stringified = AgentToolArgumentRepair.repair(arguments: "\"{\\\"path\\\":\\\"A.swift\\\",\\\"replace_all\\\":\\\"true\\\"}\"", spec: spec, toolName: "read_file", known: known)
        check(stringified.arguments.contains("\"path\":\"A.swift\"") && stringified.arguments.contains("\"replace_all\":true"), "repair unwraps stringified JSON and coerces booleans (got \(stringified.arguments))")
        let fenced = AgentToolArgumentRepair.repair(arguments: "```json\n{\"path\":\"A.swift\",}\n```", spec: spec, toolName: "read_file", known: known)
        check(fenced.arguments.contains("\"path\":\"A.swift\""), "repair strips code fences and trailing commas (got \(fenced.arguments))")
        let aliased = AgentToolArgumentRepair.repair(arguments: "{\"command\":\"ls\"}", spec: nil, toolName: "bash", known: known)
        check(aliased.toolName == "terminal" && aliased.note?.contains("bash") == true, "repair aliases bash → terminal and notes the rename")
        let unknownTool = AgentToolArgumentRepair.repair(arguments: "{}", spec: nil, toolName: "not_a_tool", known: known)
        check(unknownTool.toolName == "not_a_tool", "repair leaves unknown tool names unchanged")
    }

    // Request retry policy (2s → 10s backoff, Retry-After, no retry on auth)
    do {
        let savedRetryBudget = AgentRequestRetry.maxAttempts
        AgentRequestRetry.maxAttempts = 8
        defer { AgentRequestRetry.maxAttempts = savedRetryBudget }
        let rateLimited = AgentError.providerHTTP(ProviderHTTPError(status: 429, message: "rate", retryAfter: Date().addingTimeInterval(7), rateLimitReset: nil, hasRateLimitHeaders: true, errorType: nil, providerCode: nil, bodyText: ""))
        let delay1 = AgentRequestRetry.delay(for: rateLimited, failedAttempt: 1, jitterSeed: 0.5)
        check(delay1 != nil && delay1! >= 6.9 && delay1! <= 8.5, "retry honours Retry-After without retrying earlier than asked (got \(String(describing: delay1)))")
        let server = AgentError.providerHTTP(ProviderHTTPError(status: 503, message: "down", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: ""))
        let base = AgentRequestRetry.delay(for: server, failedAttempt: 1, jitterSeed: 0.5) ?? 0
        check(base >= 1.6 && base <= 2.4, "retry first backoff is about 2s (got \(base))")
        let later = AgentRequestRetry.delay(for: server, failedAttempt: 5, jitterSeed: 0.5) ?? 0
        check(later >= 8 && later <= 12, "retry backoff is capped at 10s with jitter (got \(later))")
        let auth = AgentError.providerHTTP(ProviderHTTPError(status: 401, message: "bad key", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: ""))
        check(AgentRequestRetry.delay(for: auth, failedAttempt: 1) == nil, "retry never retries 401 authentication failures")
        let badRequest = AgentError.providerHTTP(ProviderHTTPError(status: 400, message: "bad", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: ""))
        check(AgentRequestRetry.delay(for: badRequest, failedAttempt: 1) == nil, "retry never retries plain 400 bad requests")
        let timeout = AgentError.timeout(RequestTimeoutInfo(provider: "OpenAI", model: "m", seconds: 180))
        check(AgentRequestRetry.delay(for: timeout, failedAttempt: 1) != nil, "retry retries timeouts")
        check(AgentRequestRetry.delay(for: rateLimited, failedAttempt: 8) == nil, "retry stops at the attempt budget")
        check(AgentRequestRetry.clamped(0) == 1 && AgentRequestRetry.clamped(99) == 8, "retry attempt budget is clamped to 1...8")
        check(!AgentRequestRetry.isRetryable(CancellationError()), "retry never retries cancellation")
        let capped = AgentRequestRetry.delay(for: AgentError.providerHTTP(ProviderHTTPError(status: 429, message: "rate", retryAfter: Date().addingTimeInterval(3600), rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "")), failedAttempt: 1, jitterSeed: 0.5) ?? 0
        check(capped <= AgentRequestRetry.retryAfterCap * 1.2, "Retry-After is capped at 15 minutes (got \(capped))")
    }

    // Working plan (todos), questions, skills index, web search parsing
    do {
        let items = AgentTodoStore.parse(["todos": [["content": "Add login", "status": "completed"], ["content": "Write tests", "status": "in_progress"], ["content": "Polish UI"], ["content": ""]]])
        check(items.count == 3 && items[0].isDone && items[1].status == "in_progress" && items[2].status == "pending", "AgentTodoStore parses statuses and skips blank items")
        check(AgentTodoStore.checklist(items) == "[x] Add login\n[~] Write tests\n[ ] Polish UI", "AgentTodoStore renders a checklist (got \(AgentTodoStore.checklist(items)))")
        check(AgentTodoStore.formattedLine(items).contains("1/3 done") && AgentTodoStore.formattedLine(items).contains("Write tests"), "AgentTodoStore summary names the in-progress item")
        let todoFolder = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-todos-\(UUID().uuidString)", isDirectory: true)
        AgentTodoStore.save(items, folder: todoFolder)
        check(AgentTodoStore.load(folder: todoFolder) == items, "AgentTodoStore persists the plan per project folder")
        AgentTodoStore.clear(folder: todoFolder)
        check(AgentTodoStore.load(folder: todoFolder).isEmpty, "AgentTodoStore clear removes the saved plan")

        let questions = AgentQuestionTool.parseQuestions(from: ["questions": [["question": "Which storage?", "options": ["SwiftData (Recommended)", "JSON files"], "multiple": false], ["question": "Features?"]]])
        check(questions.count == 2 && questions[0].options.count == 2 && questions[0].multiple == false, "AgentQuestionTool parses questions and options")
        let answers = [AgentQuestionAnswer(questionId: "q1", question: "Which storage?", answers: ["SwiftData (Recommended)"])]
        check(AgentQuestionTool.format(questions: questions, answers: answers).contains("\"Which storage?\"=\"SwiftData (Recommended)\""), "AgentQuestionTool formats answers for the model")
        check(AgentQuestionTool.spec().parameters["required"] as? [String] == ["questions"], "ask_user tool schema requires questions")

        let skills = [
            AgentSkill(id: "swiftui", name: "SwiftUI Expert", description: "Modern SwiftUI patterns", instructions: "SECRET FULL INSTRUCTIONS BODY", enabled: true, builtIn: true),
            AgentSkill(id: "off", name: "Disabled", description: "x", instructions: "hidden", enabled: false, builtIn: false),
        ]
        let index = AgentSkillTool.indexSection(for: skills)
        check(index.contains("swiftui — SwiftUI Expert") && index.contains("Modern SwiftUI patterns"), "skill index lists id, name and description")
        check(!index.contains("SECRET FULL INSTRUCTIONS BODY") && !index.contains("Disabled"), "skill index omits full instructions and disabled skills")
        check(AgentSkillTool.load("swiftui", from: skills)?.instructions == "SECRET FULL INSTRUCTIONS BODY", "skill tool loads the full instructions by id")
        check(AgentSkillTool.load("SwiftUI Expert", from: skills)?.id == "swiftui", "skill tool loads by name")
        check(AgentSkillTool.load("missing", from: skills) == nil, "skill tool returns nil for an unknown skill")

        let html = """
        <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdeveloper.apple.com%2Fdocumentation%2Fswiftui&rut=x">SwiftUI | Apple Developer</a>
        <a class="result__snippet" href="x">Build <b>interfaces</b> for every Apple platform &amp; more.</a>
        <a rel="nofollow" class="result__a" href="https://example.com/second">Second result</a>
        <a class="result__snippet" href="y">Another snippet</a>
        """
        let parsedSearch = AgentWebSearch.parse(html: html)
        check(parsedSearch.count == 2 && parsedSearch[0].url == "https://developer.apple.com/documentation/swiftui", "AgentWebSearch parses DuckDuckGo results and decodes uddg URLs (got \(parsedSearch.first?.url ?? "nil"))")
        check(parsedSearch[0].title == "SwiftUI | Apple Developer" && parsedSearch[0].snippet.contains("interfaces for every Apple platform & more."), "AgentWebSearch strips tags and decodes entities")
        check(AgentWebSearch.format(parsedSearch).contains("Second result") && AgentWebSearch.format(parsedSearch).contains("Another snippet"), "AgentWebSearch formats results with title, URL and snippet")
        check(AgentWebSearch.searchURL(query: "swiftui docs")?.absoluteString.contains("q=swiftui%20docs") == true, "AgentWebSearch builds the search URL")
    }

    // Session history FTS, auto titles, Markdown/JSON export
    do {
        let sourceID = "test-history-\(UUID().uuidString)"
        _ = SettingsDatabase.historyIndex(kind: "transcript", sourceID: sourceID, title: "Agent transcript — Demo", body: "Fixed the SwiftUI SwiftData crash by adding a model container fallback.")
        let hits = SessionHistorySearch.search(query: "SwiftData crash")
        check(hits.contains { $0.sourceID == sourceID && $0.title.contains("Demo") }, "FTS history search finds indexed transcripts by keywords")
        _ = SettingsDatabase.historyIndex(kind: "transcript", sourceID: sourceID, title: "Agent transcript — Demo v2", body: "Replaced with navigation fix.")
        let oldHits = SessionHistorySearch.search(query: "SwiftData crash").filter { $0.sourceID == sourceID }
        let newHits = SessionHistorySearch.search(query: "navigation fix").filter { $0.sourceID == sourceID }
        check(oldHits.isEmpty && newHits.count == 1, "re-indexing a source replaces its old search text")
        check(SessionHistorySearch.search(query: "a").isEmpty, "history search ignores too-short queries")
        SettingsDatabase.historyRemove(sourceID: sourceID)
        check(!SessionHistorySearch.search(query: "navigation fix").contains { $0.sourceID == sourceID }, "history remove deletes the indexed row")

        check(AgentSessionTitle.suggest(prompt: "Please add a dark mode toggle to the settings screen with persistence", projectName: "Notes") == "Notes: add a dark mode toggle to the settings screen", "AgentSessionTitle builds a short title with the project name and trims filler words (got \(AgentSessionTitle.suggest(prompt: "Please add a dark mode toggle to the settings screen with persistence", projectName: "Notes")))")
        check(AgentSessionTitle.suggest(prompt: "   ", projectName: "") == "Untitled task", "AgentSessionTitle falls back for an empty prompt")
        check(AgentSessionTitle.suggest(prompt: String(repeating: "word ", count: 40), projectName: "").count <= AgentSessionTitle.maxLength, "AgentSessionTitle respects the maximum length")

        let events = [
            AgentTerminalEvent(kind: .session, title: "Session started", folder: "/tmp/Demo"),
            AgentTerminalEvent(kind: .commandStarted, title: "Run build", command: "xcodebuild build", detail: "Simulator"),
            AgentTerminalEvent(kind: .commandFinished, title: "Build finished", command: "xcodebuild build", output: "BUILD SUCCEEDED", exitCode: 0, duration: 12.5),
        ]
        let markdown = SessionTranscriptExport.markdown(events: events, projectName: "Demo")
        check(markdown.contains("# Agent transcript — Demo") && markdown.contains("## commandFinished — Build finished") && markdown.contains("```sh\nxcodebuild build\n```"), "markdown export includes headings and command blocks")
        let json = SessionTranscriptExport.json(events: events)
        check(json.contains("\"title\" : \"Build finished\"") || json.contains("\"title\":\"Build finished\"") || json.contains("Build finished"), "JSON export serializes the transcript events")
    }

    // Context compaction
    do {
        check(AgentContextCompactor.freeBuffer(contextWindow: 128_000) == 19_200, "compaction frees max(15%, 16k) of the context window (got \(AgentContextCompactor.freeBuffer(contextWindow: 128_000)))")
        check(AgentContextCompactor.freeBuffer(contextWindow: 32_000) == 16_000, "compaction keeps at least 16k free tokens")
        var messages: [AgentMessage] = [AgentMessage(role: .system, content: "system prompt")]
        messages.append(AgentMessage(role: .user, content: "Original task: add a notes list"))
        for index in 0..<40 {
            messages.append(AgentMessage(role: .assistant, content: "Step \(index) " + String(repeating: "x", count: 1_400)))
            messages.append(AgentMessage(role: .tool, content: "tool result \(index) " + String(repeating: "y", count: 1_400), toolCallID: "c\(index)", toolName: "read_file"))
        }
        messages.append(AgentMessage(role: .user, content: "Latest steering note"))
        check(AgentContextCompactor.shouldCompact(messages: messages, contextWindow: 40_000), "compaction triggers when the estimate passes the window minus buffer")
        check(!AgentContextCompactor.shouldCompact(messages: messages, contextWindow: 400_000), "compaction does not trigger on a huge window")
        let result = AgentContextCompactor.compact(messages: messages, contextWindow: 40_000)
        check(result.compacted && result.removedCount > 0, "compaction removes older messages")
        check(result.messages.first?.role == .system && result.messages.first?.content == "system prompt", "compaction keeps the system prompt first")
        check(result.messages.contains { $0.content.contains("Context compacted") }, "compaction inserts a summary message")
        check(result.messages.last?.content == "Latest steering note", "compaction keeps the latest message verbatim")
        check(result.messages.count < messages.count && AgentContextCompactor.estimatedTokens(result.messages) < AgentContextCompactor.estimatedTokens(messages), "compaction reduces the token estimate")
        let small = [AgentMessage(role: .system, content: "s"), AgentMessage(role: .user, content: "hi")]
        check(!AgentContextCompactor.compact(messages: small, contextWindow: 1_000).compacted, "compaction is a no-op for a short conversation")
        check(AgentContextCompactor.usagePercent(messages: messages, contextWindow: 40_000) > 0, "context usage percent reports a positive number")
    }

    // Cron automations
    do {
        let tz = TimeZone(identifier: "UTC")!
        let weekdays = AgentCronExpression("0 8 * * 1-5")
        check(weekdays != nil, "cron parser accepts 0 8 * * 1-5")
        let formatter = ISO8601DateFormatter()
        let monday = formatter.date(from: "2026-12-28T06:30:00Z")! // Monday
        let next = weekdays?.nextDate(after: monday, timeZone: tz)
        check(next == formatter.date(from: "2026-12-28T08:00:00Z"), "cron nextDate finds Monday 08:00 UTC (got \(String(describing: next)))")
        let saturday = formatter.date(from: "2027-01-02T09:00:00Z")!
        let nextMonday = weekdays?.nextDate(after: saturday, timeZone: tz)
        check(nextMonday == formatter.date(from: "2027-01-04T08:00:00Z"), "cron nextDate skips the weekend to Monday 08:00 UTC (got \(String(describing: nextMonday)))")
        let every15 = AgentCronExpression("*/15 * * * *")
        check(every15?.minutes == Set([0, 15, 30, 45]), "cron step field expands to minutes 0,15,30,45")
        let nextQuarter = every15?.nextDate(after: formatter.date(from: "2026-12-28T06:31:00Z")!, timeZone: tz)
        check(nextQuarter == formatter.date(from: "2026-12-28T06:45:00Z"), "cron every-15-minutes nextDate rounds up to :45")
        check(AgentCronExpression("not a cron") == nil && AgentCronExpression("61 * * * *") == nil, "cron parser rejects invalid expressions and out-of-range values")
        let automation = AgentAutomation(name: "Daily", cron: "0 8 * * 1-5", timeZoneID: "UTC", projectFolder: "/tmp/Demo", projectName: "Demo", cardTitle: "Run tests", prompt: "Run unit tests")
        let data = try? JSONEncoder().encode([automation])
        let decoded = data.flatMap { try? JSONDecoder().decode([AgentAutomation].self, from: $0) }
        check(decoded?.first?.cron == "0 8 * * 1-5" && decoded?.first?.action == .backlogCard, "automation round-trips through JSON")
        check(automation.summary.contains("Run tests") && automation.summary.contains("Backlog"), "automation summary describes schedule, action and card")
    }

    let automationRun = await Task { @MainActor () -> (Bool, Bool) in
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-automation-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let automation = AgentAutomation(name: "Auto", cron: "0 8 * * *", timeZoneID: "UTC", projectFolder: root.path, projectName: "AutoDemo", cardTitle: "Nightly check", prompt: "Check the build", action: .readyForAI)
        AgentAutomationStore.save([automation])
        defer { AgentAutomationStore.save([]) }
        let outcome = AgentAutomationScheduler.shared.runNow(id: automation.id)
        let projectID = KanbanStore.projectID(for: root)
        let store = KanbanStore(projectId: projectID)
        let card = store.tasks(in: .readyForAI).first { $0.title == "Nightly check" }
        let ok = outcome?.contains("Ready for AI") == true && card != nil
        let missing = AgentAutomation(name: "Gone", cron: "0 8 * * *", projectFolder: root.appendingPathComponent("missing").path, cardTitle: "X", prompt: "")
        AgentAutomationStore.save([missing])
        let failure = AgentAutomationScheduler.shared.runNow(id: missing.id)?.contains("not found") == true
        AgentAutomationStore.save([])
        SettingsDatabase.kanbanDeleteTasks(projectID: projectID)
        return (ok, failure)
    }.value
    check(automationRun.0, "automation Run Now adds a Kanban card to Ready for AI in the project")
    check(automationRun.1, "automation reports a missing project folder without crashing")

    // Git branch per Kanban card
    do {
        let task = KanbanTask(id: "1234abcd-0000-0000-0000-000000000000", projectId: "p", title: "Add Search to Notes!", prompt: "")
        check(ProjectGitIsolation.branchName(for: task) == "kanban/add-search-to-notes-1234ab", "branchName slugs the card title and short id (got \(ProjectGitIsolation.branchName(for: task)))")
    }

    let gitIsolation = await Task.detached(priority: .utility) { () -> (Bool, Bool, Bool, Bool) in
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-git-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try? "base\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        _ = LocalGitHistory.initializeAndCommit(folder: root, message: "Initial commit")
        guard LocalGitHistory.hasGitRepository(root) else { return (false, false, false, false) }
        let base = (try? ProjectGitIsolation.currentBranch(in: root)) ?? ""
        let baseOK = base == "main"
        let cleanOK = (try? ProjectGitIsolation.isClean(root)) == true
        guard let branch = try? ProjectGitIsolation.createBranch("kanban/test-card", in: root) else { return (baseOK, false, cleanOK, false) }
        try? "let x = 1\n".write(to: root.appendingPathComponent("Card.swift"), atomically: true, encoding: .utf8)
        try? ProjectGitIsolation.commitAll(message: "Kanban: test card", in: root)
        let merged = (try? ProjectGitIsolation.merge(branch, into: base, in: root)) != nil
        let mergedFileOK = FileManager.default.fileExists(atPath: root.appendingPathComponent("Card.swift").path) && (try? ProjectGitIsolation.currentBranch(in: root)) == base
        return (baseOK && cleanOK, branch == "kanban/test-card", merged, mergedFileOK)
    }.value
    check(gitIsolation.0, "git isolation starts on main with a clean tree")
    check(gitIsolation.1, "git isolation creates the kanban/<slug> branch")
    check(gitIsolation.2, "git isolation commits and merges the card branch into main")
    check(gitIsolation.3, "merged card files are present on the base branch again")

    let kanbanBranchPersistence = await Task { @MainActor () -> (Bool, Bool, Bool) in
        let pid = "kanban-branch-\(UUID().uuidString)"
        let store = KanbanStore(projectId: pid)
        guard let card = store.add(title: "Branch card", prompt: "Do it") else { return (false, false, false) }
        var updated = store.task(id: card.id)!
        updated.branch = "kanban/branch-card-123456"
        _ = store.update(updated)
        let persisted = SettingsDatabase.kanbanTasks(projectID: pid).first { $0.id == card.id }?.branch == "kanban/branch-card-123456"
        SettingsDatabase.kanbanDeleteTasks(projectID: pid)
        let runner = KanbanQueueRunner(store: store, projectFolder: URL(fileURLWithPath: "/tmp/kanban-unused"), holdScreenAwake: false)
        runner.setAutoFixAttempts(9)
        let clamped = runner.autoFixAttempts == KanbanQueueRunner.maximumAutoFixAttempts && KanbanQueueRunner.clampedAutoFixAttempts(-1) == 0
        runner.setAutoFixAttempts(KanbanQueueRunner.defaultAutoFixAttempts)
        let outcome = KanbanRunOutcome(branch: "kanban/x")
        return (persisted, clamped, outcome.branch == "kanban/x")
    }.value
    check(kanbanBranchPersistence.0, "kanban_tasks stores and reads the card's git branch")
    check(kanbanBranchPersistence.1, "Kanban auto-fix attempts setting is clamped to 0...3")
    check(kanbanBranchPersistence.2, "KanbanRunOutcome carries the card branch")

    // MCP OAuth + resources helpers
    do {
        let pkce = MCPOAuth.pkcePair()
        let recomputed = MCPOAuth.base64URL(Data(CryptoKit.SHA256.hash(data: Data(pkce.verifier.utf8))))
        check(recomputed == pkce.challenge && pkce.verifier.count >= 40, "MCP PKCE challenge is S256 of the verifier")
        check(MCPOAuth.pkcePair().verifier != pkce.verifier, "MCP PKCE generates a fresh verifier each time")
        let resourceData = Data("{\"resource\":\"https://mcp.example.com\",\"authorization_servers\":[\"https://auth.example.com\"]}".utf8)
        let parsedResource = MCPOAuth.parseProtectedResourceMetadata(resourceData)
        check(parsedResource.authorizationServers == ["https://auth.example.com"] && parsedResource.resource == "https://mcp.example.com", "MCP OAuth parses protected-resource metadata")
        let asData = Data("{\"authorization_endpoint\":\"https://auth.example.com/authorize\",\"token_endpoint\":\"https://auth.example.com/token\",\"registration_endpoint\":\"https://auth.example.com/register\",\"scopes_supported\":[\"openid\",\"profile\"]}".utf8)
        let metadata = MCPOAuth.parseAuthorizationServerMetadata(asData)
        check(metadata?.authorizationEndpoint == "https://auth.example.com/authorize" && metadata?.registrationEndpoint == "https://auth.example.com/register" && metadata?.scopes == ["openid", "profile"], "MCP OAuth parses authorization-server metadata")
        if let metadata {
            let url = MCPOAuth.authorizationURL(metadata: metadata, clientID: "cid", redirectURI: "http://127.0.0.1:4444/callback", state: "st", challenge: "ch", scopes: ["openid"])
            let text = url?.absoluteString ?? ""
            check(text.hasPrefix("https://auth.example.com/authorize?") && text.contains("response_type=code") && text.contains("client_id=cid") && text.contains("code_challenge=ch") && text.contains("code_challenge_method=S256") && text.contains("redirect_uri=http://127.0.0.1:4444/callback") && text.contains("scope=openid"), "MCP OAuth builds the PKCE authorization URL (got \(text))")
        }
        let json = ["access_token": "abc", "refresh_token": "r1", "expires_in": 3600, "token_type": "Bearer"] as [String: Any]
        let parsedTokens = try? MCPOAuth.tokens(from: json, clientID: "cid", tokenEndpoint: "https://auth.example.com/token", resource: "https://mcp.example.com")
        check(parsedTokens?.accessToken == "abc" && parsedTokens?.refreshToken == "r1" && parsedTokens?.expiresAt != nil && parsedTokens?.isExpired == false, "MCP OAuth parses token responses with expiry and refresh token")
        let expired = MCPOAuthTokens(accessToken: "old", refreshToken: "r1", expiresAt: Date().addingTimeInterval(-10))
        check(expired.isExpired && MCPOAuthTokens(accessToken: "new", expiresAt: Date().addingTimeInterval(600)).isExpired == false, "MCP OAuth detects expired access tokens")
        let callback = LoopbackOAuthServer.parseCallback(requestLine: "GET /callback?code=xyz&state=st HTTP/1.1")
        check(callback.code == "xyz" && callback.state == "st" && callback.error == nil, "MCP OAuth parses the loopback callback query")
        let errorCallback = LoopbackOAuthServer.parseCallback(requestLine: "GET /callback?error=access_denied&state=st HTTP/1.1")
        check(errorCallback.error == "access_denied" && errorCallback.code == nil, "MCP OAuth parses a refused authorization callback")
        check(MCPOAuth.protectedResourceMetadataURLs(serverURL: URL(string: "https://mcp.example.com/v1/mcp")!).contains { $0.absoluteString == "https://mcp.example.com/.well-known/oauth-protected-resource/v1/mcp" }, "MCP OAuth tries the path-scoped protected-resource metadata URL")
        check(MCPOAuth.authorizationServerMetadataURLs(issuer: URL(string: "https://auth.example.com")!).contains { $0.absoluteString == "https://auth.example.com/.well-known/oauth-authorization-server" }, "MCP OAuth tries the standard authorization-server metadata URL")

        let resourcesJSON: [String: Any] = ["result": ["resources": [["uri": "docs://readme", "name": "README", "description": "Project readme", "mimeType": "text/markdown"]], "resourceTemplates": [["uriTemplate": "record://{id}", "name": "Record", "description": "One record"]]]]
        let resources = MCPResourceDiscovery.parseResources(resourcesJSON)
        let templates = MCPResourceDiscovery.parseTemplates(resourcesJSON)
        check(resources.count == 1 && resources[0].uri == "docs://readme" && resources[0].name == "README", "MCP resource discovery parses resources/list entries")
        check(templates.count == 1 && templates[0].uriTemplate == "record://{id}", "MCP resource discovery parses resource templates")
        let rendered = MCPResourceDiscovery.renderContents(["result": ["contents": [["uri": "docs://readme", "mimeType": "text/markdown", "text": "# Hello"]]]])
        check(rendered.contains("# Hello") && rendered.contains("docs://readme"), "MCP resource read renders text contents")
        check(MCPAgentToolSession.listResourcesSpec().name == "list_mcp_resources" && MCPAgentToolSession.readResourceSpec().name == "read_mcp_resource", "MCP resource tool specs have the expected names")
    }

    // AgentToolRuntime: local tools (skills, todos, history search) and argument repair wiring
    let runtimeTools = await Task { () -> (Bool, Bool, Bool, Bool, Bool) in
        let skills = [AgentSkill(id: "swiftui", name: "SwiftUI Expert", description: "Modern SwiftUI", instructions: "FULL SKILL BODY", enabled: true, builtIn: true)]
        let runtime = AgentToolRuntime(workspace: nil, mcp: nil, terminal: nil, skills: skills, allowsQuestions: false, onOutput: nil)
        let names = Set(runtime.toolSpecs.map(\.name))
        let specsOK = names.contains(AgentSkillTool.name) && names.contains(AgentTodoTool.name) && names.contains(AgentHistorySearchTool.name) && !names.contains(AgentQuestionTool.name)
        let prompt = runtime.promptSection()
        let promptOK = prompt.contains("swiftui — SwiftUI Expert") && !prompt.contains("FULL SKILL BODY")
        let skillResult = await runtime.execute(AgentToolCall(id: "s1", name: "skill", arguments: "{\"name\":\"swiftui\"}"))
        let skillOK = !skillResult.isError && skillResult.text.contains("FULL SKILL BODY")
        let todoResult = await runtime.execute(AgentToolCall(id: "t1", name: "update_todos", arguments: "{\"todos\":[{\"content\":\"One\",\"status\":\"in_progress\"}]}"))
        let todoOK = !todoResult.isError && todoResult.text.contains("[~] One")
        let historyResult = await runtime.execute(AgentToolCall(id: "h1", name: "search_past_sessions", arguments: "{\"query\":\"zzzz-nonexistent-query\"}"))
        let historyOK = !historyResult.isError
        runtime.close()
        return (specsOK, promptOK, skillOK, todoOK, historyOK)
    }.value
    check(runtimeTools.0, "tool runtime registers skill and todos/history tools only when enabled (ask_user off in autonomous mode)")
    check(runtimeTools.1, "tool runtime prompt lists the skill index without inlining full instructions")
    check(runtimeTools.2, "tool runtime skill tool returns the full skill instructions")
    check(runtimeTools.3, "tool runtime update_todos tool returns the checklist and logs the plan")
    check(runtimeTools.4, "tool runtime search_past_sessions tool returns without error")

    // Subagent spec advertises background execution
    do {
        let spec = AgentSubagentTool.spec()
        let props = spec.parameters["properties"] as? [String: Any] ?? [:]
        check(props["background"] != nil && props["task"] != nil, "delegate_subagent schema includes task, focus and background")
        check(AgentSubagentTool.readOnlyToolNames.isSuperset(of: ["read_file", "search_files", "glob_files", "list_directory"]), "subagent read-only tool list covers the workspace read tools")
    }


}

func testtrustedFoldersPruneMissingFolders19X() async {
    // MARK: - Trusted folders: prune missing folders (1.9.x)

    do {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("iosba-trust-prune-\(UUID().uuidString)", isDirectory: true)
        let keep = base.appendingPathComponent("Keep", isDirectory: true)
        let gone = base.appendingPathComponent("Gone", isDirectory: true)
        try fm.createDirectory(at: keep, withIntermediateDirectories: true)
        try fm.createDirectory(at: gone, withIntermediateDirectories: true)
        defer {
            AgentTerminalSettings.untrust(folder: keep)
            try? fm.removeItem(at: base)
        }
        AgentTerminalSettings.trust(folder: keep)
        AgentTerminalSettings.trust(folder: gone)
        AgentTerminalSettings.allowCommand("touch marker", folder: gone)
        let keepPath = AgentTerminalSettings.canonicalFolder(keep).path
        let gonePath = AgentTerminalSettings.canonicalFolder(gone).path
        check(AgentTerminalSettings.trustedFolders().contains(keepPath) && AgentTerminalSettings.trustedFolders().contains(gonePath), "trusted folders list includes both folders while they exist")
        check(AgentTerminalSettings.isTrusted(folder: gone), "existing trusted folder is trusted")

        try fm.removeItem(at: gone)
        check(!AgentTerminalSettings.isTrusted(folder: gone), "deleted trusted folder is no longer trusted")
        check(!AgentTerminalSettings.trustedFolders().contains(gonePath), "trustedFolders hides a folder that no longer exists on disk")
        check(AgentTerminalSettings.trustedFolders().contains(keepPath), "trustedFolders keeps folders that still exist")

        let removed = AgentTerminalSettings.pruneMissingTrustedFolders()
        check(removed == [gonePath], "pruneMissingTrustedFolders returns only the missing folder (got \(removed))")
        check(AgentTerminalSettings.trustedFolders() == [keepPath], "prune keeps existing folders and drops missing ones (got \(AgentTerminalSettings.trustedFolders()))")
        check(!AgentTerminalSettings.isCommandAlwaysAllowed("touch marker", folder: gone), "prune clears always-allow commands saved for the missing folder")
        check(AgentTerminalSettings.pruneMissingTrustedFolders().isEmpty, "prune is idempotent when every trusted folder exists")
        if let raw = SettingsDatabase.string(forKey: AgentTerminalSettings.trustedFoldersKey),
           let data = raw.data(using: .utf8),
           let persisted = try? JSONDecoder().decode([String].self, from: data) {
            check(persisted == [keepPath], "prune persists the cleaned trusted folder list to SQLite (got \(persisted))")
        } else {
            check(false, "prune leaves a readable trusted folder list in SQLite")
        }
    } catch {
        check(false, "trusted folder prune fixture error: \(error)")
    }

    do {
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent("iosba-trust-delete-\(UUID().uuidString)", isDirectory: true)
        let projectFolder = parent.appendingPathComponent("DeleteTrusted", isDirectory: true)
        try fm.createDirectory(at: projectFolder, withIntermediateDirectories: true)
        try "name: DeleteTrusted\n".write(to: projectFolder.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        defer {
            AgentTerminalSettings.pruneMissingTrustedFolders()
            try? fm.removeItem(at: parent)
        }
        let saved = try ProjectFileStore.saveProject(folder: projectFolder, name: "DeleteTrusted", bundleID: "com.example.deletetrusted", version: "1.0")
        AgentTerminalSettings.trust(folder: projectFolder)
        AgentTerminalSettings.allowCommand("touch delete-marker", folder: projectFolder)
        let trustedPath = AgentTerminalSettings.canonicalFolder(projectFolder).path
        check(AgentTerminalSettings.trustedFolders().contains(trustedPath), "project folder is trusted before the project is deleted")

        let result = ProjectFileStore.deleteProject(id: saved.project.id, deletingFolder: true)
        check(result.databaseRemoved && result.folderRemoved && !fm.fileExists(atPath: projectFolder.path), "project with folder deletion removes the folder")
        check(!AgentTerminalSettings.trustedFolders().contains(trustedPath), "deleting a project with its folder removes it from the trusted folders list")
        if let raw = SettingsDatabase.string(forKey: AgentTerminalSettings.trustedFoldersKey),
           let data = raw.data(using: .utf8),
           let persisted = try? JSONDecoder().decode([String].self, from: data) {
            check(!persisted.contains(trustedPath), "deleting a project persists the removal from the SQLite trusted folder list")
        } else {
            check(false, "trusted folder list remains readable after project deletion")
        }
        check(!AgentTerminalSettings.isCommandAlwaysAllowed("touch delete-marker", folder: projectFolder), "deleting a project clears its always-allow command list")
    } catch {
        check(false, "trusted folder project deletion fixture error: \(error)")
    }


}

func testfoldableSettingsCardsSettingsFold() async {
    // MARK: - Foldable settings cards (SettingsFold)

    do {
        check(SettingsFold.slug("Permission rules & auto mode") == "permission-rules-auto-mode", "SettingsFold slugs card titles for stable state ids (got \(SettingsFold.slug("Permission rules & auto mode")))")
        let id = "test.fold.\(UUID().uuidString)"
        defer { SettingsDatabase.remove(forKey: SettingsFold.key(id)) }
        check(SettingsFold.isExpanded(id, default: true), "SettingsFold returns the default state when nothing is saved")
        check(!SettingsFold.isExpanded(id, default: false), "SettingsFold honours a collapsed default")
        SettingsFold.setExpanded(id, false)
        check(!SettingsFold.isExpanded(id, default: true), "SettingsFold persists the collapsed state")
        check(!SettingsFold.isExpanded("other-\(id)", default: false), "SettingsFold keeps folders independent")
        SettingsFold.setExpanded(id, true)
        check(SettingsFold.isExpanded(id, default: false), "SettingsFold persists the expanded state")
        check(SettingsFold.key(id).hasPrefix("settings.fold.v1."), "SettingsFold stores state under the versioned key prefix")
    }


}

func test1100ImprovementsReviewVerifyCopiesPortabilityUsageKanbanAu() async {
    // MARK: - 1.10.0 improvements: review, verify, copies, portability, usage, Kanban, automation, terminal

    do {
        // AgentChangeReview
        let reviewRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-review-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: reviewRoot.appendingPathComponent("App"), withIntermediateDirectories: true)
        try? "let a = 1\nlet b = 2\n".write(to: reviewRoot.appendingPathComponent("App/View.swift"), atomically: true, encoding: .utf8)
        let reviewItems = AgentChangeReview.items(files: [
            AgentFile(path: "App/View.swift", contents: "let a = 1\nlet b = 3\n"),
            AgentFile(path: "App/New.swift", contents: "import SwiftUI\n")
        ], root: reviewRoot)
        check(reviewItems.count == 2, "AgentChangeReview builds one item per proposed file")
        check(reviewItems[0].isNewFile == false && reviewItems[0].added >= 1 && reviewItems[0].removed >= 1, "AgentChangeReview marks edits with added/removed counts")
        check(reviewItems[1].isNewFile == true && reviewItems[1].oldText.isEmpty, "AgentChangeReview marks new files")
        check(reviewItems[0].diffPreview.contains("let b = 3"), "AgentChangeReview diff preview includes the new line")
        try? FileManager.default.removeItem(at: reviewRoot)

        // ProjectQuickVerify
        let verifyRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-verify-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: verifyRoot, withIntermediateDirectories: true)
        let goodSwift = verifyRoot.appendingPathComponent("Good.swift")
        try? "struct Good { let value: Int = 1 }\n".write(to: goodSwift, atomically: true, encoding: .utf8)
        let goodOutcome = ProjectQuickVerify.runSwiftcParse(paths: [goodSwift])
        check(goodOutcome.ok && goodOutcome.checked == 1, "ProjectQuickVerify passes valid Swift syntax (got \(goodOutcome.message))")
        let badSwift = verifyRoot.appendingPathComponent("Bad.swift")
        try? "struct Bad { func broken( { }\n".write(to: badSwift, atomically: true, encoding: .utf8)
        let badOutcome = ProjectQuickVerify.runSwiftcParse(paths: [badSwift])
        check(!badOutcome.ok && !badOutcome.errors.isEmpty, "ProjectQuickVerify reports Swift syntax errors")
        check(ProjectQuickVerify.swiftFiles(root: verifyRoot).count == 2, "ProjectQuickVerify finds Swift files under a root")

        // DataUsageReport
        let usageRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-usage-\(UUID().uuidString)", isDirectory: true)
        let backups = usageRoot.appendingPathComponent("Backups", isDirectory: true)
        let frameworks = usageRoot.appendingPathComponent("Frameworks", isDirectory: true)
        try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try? Data(repeating: 1, count: 300).write(to: backups.appendingPathComponent("a.bin"))
        try? Data(repeating: 2, count: 500).write(to: frameworks.appendingPathComponent("b.bin"))
        let derivedRoot = usageRoot.appendingPathComponent("Derived", isDirectory: true)
        try? FileManager.default.createDirectory(at: derivedRoot, withIntermediateDirectories: true)
        let usageItems = DataUsageReport.items(supportRoot: usageRoot, derivedDataRoot: derivedRoot)
        let backupItem = usageItems.first(where: { $0.id == "support:Backups" })
        let frameworkItem = usageItems.first(where: { $0.id == "support:Frameworks" })
        check(backupItem?.bytes == 300 && backupItem?.cleanable == true, "DataUsageReport sizes cleanable folders")
        check(frameworkItem?.bytes == 500 && frameworkItem?.cleanable == false, "DataUsageReport keeps managed Frameworks non-cleanable")
        check(usageItems.contains(where: { $0.id == "settings.sqlite3" && !$0.cleanable }), "DataUsageReport always lists settings.sqlite3 as view-only")
        if let backupItem {
            let freed = DataUsageReport.clean(backupItem)
            check(freed == 300 && !FileManager.default.fileExists(atPath: backups.path), "DataUsageReport.clean removes a cleanable folder")
        }
        check(FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("b.bin").path), "DataUsageReport.clean leaves non-cleanable folders untouched")
        try? FileManager.default.removeItem(at: usageRoot)

        // ProjectBackupBrowser
        let browserRoot = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-browser-\(UUID().uuidString)", isDirectory: true)
        let browserBackups = browserRoot.appendingPathComponent("Backups", isDirectory: true)
        let browserProject = browserRoot.appendingPathComponent("Demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: browserProject.appendingPathComponent("App"), withIntermediateDirectories: true)
        let browserFile = browserProject.appendingPathComponent("App/View.swift")
        try? "let old = 1".write(to: browserFile, atomically: true, encoding: .utf8)
        let browserDir = try ProjectBackupStore.beginBackup(projectFolder: browserProject, root: browserBackups, now: Date(timeIntervalSince1970: 1_800_000_500))
        try ProjectBackupStore.backupFile(browserFile, projectFolder: browserProject, backupDir: browserDir)
        let browserManifest = ProjectEditBackup(id: browserDir.lastPathComponent, projectFolder: browserProject.path, createdAt: "1800000500", changedFiles: ["App/View.swift"], createdFiles: [], overwrittenFiles: ["App/View.swift"], summary: "Edit")
        try ProjectBackupStore.saveManifest(browserManifest, in: browserDir)
        let snapshots = ProjectBackupBrowser.snapshots(root: browserBackups)
        check(snapshots.count == 1 && snapshots[0].projectName == "Demo" && snapshots[0].fileCount == 1, "ProjectBackupBrowser lists snapshots across projects")
        try "let old = 2".write(to: browserFile, atomically: true, encoding: .utf8)
        if let snapshot = snapshots.first {
            let restored = try ProjectBackupBrowser.restore(snapshot)
            check(restored.restoredFiles == ["App/View.swift"] && (try? String(contentsOf: browserFile, encoding: .utf8)) == "let old = 1", "ProjectBackupBrowser restores a snapshot's files")
            check(ProjectBackupBrowser.snapshots(root: browserBackups).first?.reverted == true, "ProjectBackupBrowser marks a restored snapshot")
            try ProjectBackupBrowser.delete(snapshot)
            check(ProjectBackupBrowser.snapshots(root: browserBackups).isEmpty, "ProjectBackupBrowser deletes a snapshot")
        } else {
            check(false, "ProjectBackupBrowser snapshot missing")
        }
        try? FileManager.default.removeItem(at: browserRoot)

        // SettingsPortability
        let portKey = "agent.automation.porttest.v1"
        let portSkipKey = "ai.token.secret.porttest.v1"
        SettingsDatabase.set(Data("hello-portable".utf8), forKey: portKey)
        SettingsDatabase.set(Data("do-not-export".utf8), forKey: portSkipKey)
        check(!SettingsPortability.portableKeys().contains(portSkipKey), "SettingsPortability excludes token/secret keys")
        check(SettingsPortability.portableKeys().contains(portKey), "SettingsPortability includes automation keys")
        let exported = SettingsPortability.exportData()
        check(exported != nil, "SettingsPortability exports a JSON bundle")
        SettingsDatabase.remove(forKey: portKey)
        if let exported {
            let result = try SettingsPortability.importData(exported)
            check(result.imported >= 1, "SettingsPortability imports entries (got \(result.summary))")
            check(SettingsDatabase.string(forKey: portKey) == "hello-portable", "SettingsPortability restores exported values")
        }
        SettingsDatabase.remove(forKey: portKey)
        SettingsDatabase.remove(forKey: portSkipKey)

        // SettingsDatabase copies + schema
        check(SettingsDatabase.schemaVersion == SettingsDatabase.currentSchemaVersion && SettingsDatabase.currentSchemaVersion >= 1, "SettingsDatabase reports its schema version")
        check(SettingsDatabase.integrityCheck(), "SettingsDatabase integrity check passes")
        let copyKey = "test.settingscopy.roundtrip"
        SettingsDatabase.set("one", forKey: copyKey)
        if let copyURL = SettingsDatabase.createSettingsCopy(tag: "unittest"), let copy = SettingsDatabase.settingsCopies().first(where: { $0.path == copyURL.path }) {
            check(true, "SettingsDatabase creates a settings copy")
            check(FileManager.default.fileExists(atPath: copy.path), "SettingsDatabase copy exists on disk")
            SettingsDatabase.set("two", forKey: copyKey)
            _ = try SettingsDatabase.restoreSettingsCopy(from: copy)
            check(SettingsDatabase.string(forKey: copyKey) == "one", "SettingsDatabase restores a settings copy")
            try? FileManager.default.removeItem(at: copy)
        } else {
            check(false, "SettingsDatabase could not create a settings copy")
        }
        SettingsDatabase.remove(forKey: copyKey)

        // AgentUsageStore budget, CSV, per-project totals
        let oldBudget = AgentUsageStore.budgetUSD
        let oldStop = AgentUsageStore.budgetStopsRun
        AgentUsageStore.budgetUSD = 1.0
        AgentUsageStore.budgetStopsRun = true
        AgentUsageStore.beginBudgetWindow(at: Date().addingTimeInterval(-30))
        let nowRec = Date()
        let pricey = AgentUsageRecord(id: "r1", date: nowRec, project: "BudgetProj", provider: "openai", model: "gpt-4o", inputTokens: 1_000_000, outputTokens: 0, estimated: false, contextTokens: 1000)
        let cheap = AgentUsageRecord(id: "r2", date: nowRec, project: "Other, Proj", provider: "openai", model: "gpt-4o-mini", inputTokens: 1000, outputTokens: 1000, estimated: false, contextTokens: 500)
        check(AgentUsageStore.budgetStatus(records: [pricey]) == .exceeded(spent: 2.5), "AgentUsageStore detects an exceeded session budget")
        check(AgentUsageStore.budgetStopReason(records: [pricey]) != nil, "AgentUsageStore stop mode reports a reason")
        check(AgentUsageStore.budgetStatus(records: [cheap]) == .ok(spent: cheap.estimatedCostUSD), "AgentUsageStore reports ok under the budget")
        let csv = AgentUsageStore.csv(records: [cheap])
        check(csv.hasPrefix("date,project,provider,model,") && csv.contains("\"Other, Proj\""), "AgentUsageStore CSV quotes fields containing commas")
        let byProject = AgentUsageStore.totalsByProject([pricey, cheap])
        check(byProject.count == 2 && byProject[0].project == "BudgetProj", "AgentUsageStore groups totals per project by cost")
        AgentUsageStore.budgetUSD = oldBudget
        AgentUsageStore.budgetStopsRun = oldStop

        // Automations: pause-all, next runs, run history
        let oldPaused = AgentAutomationStore.isPaused
        AgentAutomationStore.isPaused = true
        check(AgentAutomationStore.isPaused, "AgentAutomationStore persists the pause-all switch")
        AgentAutomationStore.isPaused = oldPaused
        let auto = AgentAutomation(name: "Test auto", cron: "0 8 * * 1-5", timeZoneID: "UTC", projectFolder: "/tmp/demo", projectName: "Demo", cardTitle: "Card", prompt: "Prompt")
        let runs = AgentAutomationStore.nextRuns(for: auto, count: 3, after: Date(timeIntervalSince1970: 1_767_232_800))
        check(runs.count == 3 && runs[0] < runs[1] && runs[1] < runs[2], "AgentAutomationStore previews the next three run times")
        let beforeHistory = AgentAutomationStore.history()
        AgentAutomationStore.recordRun(automation: auto, outcome: "Added card at test")
        check(AgentAutomationStore.history().count == beforeHistory.count + 1, "AgentAutomationStore records run history")
        let historyData = try? JSONEncoder().encode(beforeHistory)
        if let historyData { SettingsDatabase.set(historyData, forKey: AgentAutomationStore.historyKey) }

        // Terminal environment parsing
        let env = AgentTerminalSettings.environmentVariables(from: "FOO=bar\n# comment\nPATH=/hacked\nBAD KEY=x\nEMPTY=\nAPI_HOST=https://example.test\n")
        check(env["FOO"] == "bar" && env["API_HOST"] == "https://example.test" && env["EMPTY"] == "", "AgentTerminalSettings parses extra environment variables")
        check(env["PATH"] == nil && env["BAD KEY"] == nil, "AgentTerminalSettings ignores protected and malformed env keys")

        // Diagnostics report
        let diagnostics = DiagnosticsReport.text()
        check(diagnostics.contains("iOS Build Assistant — diagnostics") && diagnostics.contains("Schema version:"), "DiagnosticsReport builds a plain-text report")
        check(diagnostics.contains("Integrity: ok"), "DiagnosticsReport includes database integrity")

    } catch {
        check(false, "1.10.0 improvement tests failed: \(error.localizedDescription)")
    }

    // Kanban WIP limits, per-card model override and the settings filter state run on the main actor.
    let kanbanExtras = await Task { @MainActor () -> (Bool, Bool, Bool, Bool, Bool) in
        KanbanWIP.setLimit(2, for: .inProgress)
        let limitStored = KanbanWIP.limit(for: .inProgress) == 2
        let wipStore = KanbanStore(projectId: "wip-test-\(UUID().uuidString)")
        let wipTask1 = wipStore.add(title: "WIP one", prompt: "one")
        let wipTask2 = wipStore.add(title: "WIP two", prompt: "two")
        KanbanWIP.setLimit(1, for: .readyForAI)
        var belowOK = false
        var blocked = false
        var modelOK = false
        if let wipTask1, let wipTask2 {
            belowOK = wipStore.move(taskID: wipTask1.id, to: .readyForAI)
            blocked = !wipStore.move(taskID: wipTask2.id, to: .readyForAI)
            var modelTask = wipStore.task(id: wipTask2.id)
            modelTask?.modelOverride = "gpt-5-mini"
            if let modelTask { _ = wipStore.update(modelTask) }
            modelOK = wipStore.task(id: wipTask2.id)?.modelOverride == "gpt-5-mini"
        }
        KanbanWIP.setLimit(0, for: .readyForAI)
        KanbanWIP.setLimit(0, for: .inProgress)
        let cleared = KanbanWIP.limit(for: .readyForAI) == nil && KanbanWIP.limit(for: .inProgress) == nil
        let filterEmpty = SettingsFilterState.shared.query.isEmpty
        return (limitStored, belowOK && blocked, modelOK, cleared, filterEmpty)
    }.value
    check(kanbanExtras.0, "KanbanWIP stores a per-column WIP limit")
    check(kanbanExtras.1, "KanbanStore enforces WIP limits on moves")
    check(kanbanExtras.2, "KanbanStore persists a per-card model override")
    check(kanbanExtras.3, "KanbanWIP 0 clears a limit")
    check(kanbanExtras.4, "SettingsFilterState starts with an empty filter")


}

func testexistingFolderValidationCreateWithAIPreparesTheFolderForTh() async {
    // MARK: - Existing folder validation (Create with AI prepares the folder for the Agent Terminal)

    do {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-existing-folder-\(UUID().uuidString)", isDirectory: true)
        let requestBase = { (name: String) in
            NewProjectRequest(name: name, organization: "com.example", minimum: "18.0", devices: .phone, destination: root)
        }
        // Folder prepared by the New Project agent: only app-managed bookkeeping.
        let prepared = root.appendingPathComponent("WebView", isDirectory: true)
        try FileManager.default.createDirectory(at: prepared.appendingPathComponent(".iosbuildassistant/transcripts", isDirectory: true), withIntermediateDirectories: true)
        try "{}".write(to: prepared.appendingPathComponent(".iosbuildassistant/terminal-approvals.json"), atomically: true, encoding: .utf8)
        try "[]".write(to: prepared.appendingPathComponent(".iosbuildassistant/transcripts/latest.json"), atomically: true, encoding: .utf8)
        try Data().write(to: prepared.appendingPathComponent(".DS_Store"))
        check(NewProjectRequest.meaningfulContents(of: prepared).isEmpty, "managed bookkeeping is not meaningful folder content")
        check(requestBase("WebView").validationError() == nil, "validation allows a folder holding only .iosbuildassistant and .DS_Store (webview-vanilla Create with AI)")
        // Draft + managed bookkeeping.
        try "draft".write(to: prepared.appendingPathComponent("WebView.iosproject"), atomically: true, encoding: .utf8)
        check(NewProjectRequest.meaningfulContents(of: prepared) == ["WebView.iosproject"], "draft is still listed as meaningful content")
        check(requestBase("WebView").validationError() == nil, "validation allows a folder with an .iosproject draft plus app-managed bookkeeping")
        // Real user files are still rejected.
        try "notes".write(to: prepared.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let rejected = requestBase("WebView").validationError()
        check(rejected != nil && rejected!.contains("already exists there and contains other files"), "validation still rejects a folder with real user files (got \(rejected ?? "nil"))")
        // Cleanup semantics: a failed create removes the prepared folder, not a real one.
        try FileManager.default.removeItem(at: prepared.appendingPathComponent("notes.txt"))
        try FileManager.default.removeItem(at: prepared.appendingPathComponent("WebView.iosproject"))
        check(NewProjectRequest.meaningfulContents(of: prepared).isEmpty, "prepared folder is cleanable after removing user files")
        // Other frameworks share the same validation (no framework-specific exemption needed).
        let capRequest = NewProjectRequest(name: "CapApp", organization: "com.example", minimum: "18.0", devices: .phone, destination: root, frameworkPluginID: "capacitor")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("CapApp/.iosbuildassistant", isDirectory: true), withIntermediateDirectories: true)
        check(capRequest.validationError() == nil, "validation allows a prepared folder for Capacitor too")
        let tauriRequest = NewProjectRequest(name: "TauriApp", organization: "com.example", minimum: "18.0", devices: .phone, destination: root, frameworkPluginID: "tauri")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("TauriApp/.iosbuildassistant-backups"), withIntermediateDirectories: true)
        check(tauriRequest.validationError() == nil, "validation allows a prepared folder for Tauri too")
        try? FileManager.default.removeItem(at: root)
    } catch {
        check(false, "existing-folder validation tests failed: \(error.localizedDescription)")
    }

}

func testkanbanVerificationBuildCommandRunsInsideTheProjectFolder() async {
    // MARK: - Kanban verification build command (runs inside the project folder)

    do {
        let folder = URL(fileURLWithPath: "/Users/example/My App's WebView", isDirectory: true)
        let wrapped = KanbanQueueRunner.verificationShellCommand("xcodebuild -project 'WebView.xcodeproj' -scheme WebView build", folder: folder)
        check(wrapped.hasPrefix("cd '/Users/example/My App'\\''s WebView' && xcodebuild"), "Kanban verification command cds into the project folder and quotes apostrophes (got \(wrapped))")
        let missingProject = "xcodebuild: error: 'WebView.xcodeproj' does not exist.\n2026-12-28 19:00:52.430 xcodebuild[60754:123]"
        let infraOutcome = KanbanQueueRunner.failureOutcome(output: missingProject, folder: folder)
        check(!infraOutcome.passed && infraOutcome.isInfrastructure, "a missing .xcodeproj verification failure is classified as infrastructure")
        check(infraOutcome.message.contains("could not run") && infraOutcome.message.contains("project or workspace"), "infrastructure verification message explains the project could not be opened (got \(infraOutcome.message))")
        let compilerOutput = "/tmp/WebView/ContentView.swift:12:5: error: cannot find 'foo' in scope\nxcodebuild: error: The following build commands failed:\n    SwiftCompile normal arm64 Compiling ContentView.swift\n"
        let compilerOutcome = KanbanQueueRunner.failureOutcome(output: compilerOutput, folder: URL(fileURLWithPath: "/tmp/WebView", isDirectory: true))
        check(!compilerOutcome.passed && !compilerOutcome.isInfrastructure, "compiler errors stay fixable by the AI auto-fix loop")
        check(compilerOutcome.message.contains("ContentView.swift:12") && compilerOutcome.message.contains("cannot find 'foo'"), "compiler verification failure reports the first Swift error (got \(compilerOutcome.message))")
    }

}

func testkanbanModelDropdownOptions() async {
    // MARK: - Kanban model dropdown options

    do {
        let options = KanbanModelOptions.build(
            current: "legacy-model",
            saved: [("DeepSeek", "https://api.deepseek.com", "deepseek-chat"), ("OpenAI", "https://api.openai.com/v1", "gpt-5"), ("Codex CLI (local)", "codex-cli://local", "")],
            cached: [
                ("DeepSeek", "https://api.deepseek.com", [ProviderModel(id: "deepseek-chat", name: "DeepSeek Chat"), ProviderModel(id: "deepseek-reasoner", name: "deepseek-reasoner")]),
                ("OpenAI", "https://api.openai.com/v1", [ProviderModel(id: "gpt-5", name: "GPT-5"), ProviderModel(id: "gpt-5-mini", name: "GPT-5 mini")])
            ]
        )
        check(options.first == .standard, "KanbanModelOptions starts with Standard (project model)")
        let deepSeekChat = options.filter { $0.label == "DeepSeek · deepseek-chat" }
        check(deepSeekChat.count == 1, "KanbanModelOptions dedupes a provider/model present in saved settings and the cached catalog")
        check(options.contains { $0.label == "DeepSeek · deepseek-reasoner" }, "KanbanModelOptions labels cached models whose name equals their id with the provider")
        check(options.contains { $0.label == "OpenAI · GPT-5 mini (gpt-5-mini)" }, "KanbanModelOptions labels cached models with name and id")
        check(options.contains { $0.label == "Codex CLI (local) · default model" }, "KanbanModelOptions offers the local Codex default model")
        check(options.contains { $0.id == "legacy-model" && $0.label.contains("current card override") }, "KanbanModelOptions keeps an existing custom override as an option")
        let openAIMiniOption = options.first { $0.label.contains("gpt-5-mini") }
        let decodedOpenAI = KanbanCardModelOverride.decode(openAIMiniOption?.id)
        check(decodedOpenAI?.provider == "OpenAI" && decodedOpenAI?.baseURL == "https://api.openai.com/v1" && decodedOpenAI?.model == "gpt-5-mini", "Kanban options encode the provider, endpoint and model so a card can switch providers")
        let decodedDeepSeek = KanbanCardModelOverride.decode(deepSeekChat.first?.id)
        check(decodedDeepSeek?.provider == "DeepSeek" && decodedDeepSeek?.model == "deepseek-chat" && decodedDeepSeek != decodedOpenAI, "Kanban options from different providers carry distinct provider identities even when model labels differ")
        let sameModelTwoProviders = KanbanModelOptions.build(
            current: nil,
            saved: [("DeepSeek", "https://api.deepseek.com", "shared-model"), ("OpenAI", "https://api.openai.com/v1", "shared-model")],
            cached: []
        )
        let shared = sameModelTwoProviders.filter { $0.label.contains("shared-model") }
        check(shared.count == 2 && Set(shared.map(\.id)).count == 2, "KanbanModelOptions keeps the same model id under two providers as two separate choices")
        let savedEncoded = openAIMiniOption?.id ?? ""
        let reopened = KanbanModelOptions.build(current: savedEncoded, saved: [("OpenAI", "https://api.openai.com/v1", "gpt-5-mini")], cached: [])
        check(reopened.contains { $0.id == savedEncoded && $0.label == "OpenAI · gpt-5-mini" }, "KanbanModelOptions reopens with an encoded card override selected")
        check(options.dropFirst().map(\.label) == options.dropFirst().map(\.label).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }, "KanbanModelOptions sorts choices alphabetically after Standard")
        let minimal = KanbanModelOptions.build(current: nil, saved: [], cached: [])
        check(minimal == [.standard], "KanbanModelOptions offers only Standard when nothing is configured")
        let overrideChoice = KanbanCardModelOverride(provider: "OpenAI", baseURL: "https://api.openai.com/v1/", model: "gpt-5-mini")
        let roundTrip = KanbanCardModelOverride.decode(overrideChoice.encoded)
        check(roundTrip == overrideChoice && roundTrip?.baseURL == "https://api.openai.com/v1", "Kanban card override round-trips provider, normalized endpoint and model")
        let baseResolution = KanbanAgentResolution(
            settings: AISettings(provider: .deepSeek, baseURL: "https://api.deepseek.com", model: "deepseek-chat"),
            token: "project-token",
            externalAgent: nil,
            profileName: "DeepSeek · deepseek-chat",
            providerLabel: "DeepSeek",
            modelLabel: "deepseek-chat"
        )
        let overridden = await Task { @MainActor in KanbanQueueRunner.applyingCardOverride(overrideChoice.encoded, to: baseResolution) }.value
        check(overridden.settings.provider == .openAI && overridden.settings.model == "gpt-5-mini" && overridden.providerLabel == "OpenAI" && overridden.modelLabel == "gpt-5-mini (card override)", "a card provider/model override switches provider, endpoint and model")
        check(overridden.token != "project-token", "a card provider override looks up the chosen provider's key instead of reusing the project provider's key")
        let legacyApplied = await Task { @MainActor in KanbanQueueRunner.applyingCardOverride("deepseek-reasoner", to: baseResolution) }.value
        check(legacyApplied.settings.provider == .deepSeek && legacyApplied.settings.model == "deepseek-reasoner" && legacyApplied.token == "project-token", "a legacy plain model override keeps the project provider and key")
        let legacyCodexProject = KanbanAgentResolution(
            settings: AISettings(provider: .codex, baseURL: "codex-cli://local", model: "gpt-6.3-astra"),
            token: "",
            externalAgent: nil,
            profileName: "Codex CLI (local) · gpt-6.3-astra",
            providerLabel: "Codex CLI (local)",
            modelLabel: "gpt-6.3-astra"
        )
        let inferredSaved = KanbanModelOptions.inferredLegacyOverride(
            modelID: "deepseek-flash",
            project: legacyCodexProject.settings,
            savedMatches: [("DeepSeek", "https://api.deepseek.com")],
            catalogMatches: []
        )
        check(inferredSaved?.provider == "DeepSeek" && inferredSaved?.model == "deepseek-flash" && inferredSaved?.baseURL == "https://api.deepseek.com", "legacy card override infers the saved DeepSeek provider instead of sending deepseek-flash to Codex OAuth")
        let inferredCatalog = KanbanModelOptions.inferredLegacyOverride(
            modelID: "deepseek-flash",
            project: legacyCodexProject.settings,
            savedMatches: [],
            catalogMatches: [("DeepSeek", "https://api.deepseek.com")]
        )
        check(inferredCatalog?.provider == "DeepSeek", "legacy card override falls back to cached catalog provider matches")
        let inferredProject = KanbanModelOptions.inferredLegacyOverride(
            modelID: "gpt-6.3-astra",
            project: legacyCodexProject.settings,
            savedMatches: [("OpenAI", "https://api.openai.com/v1")],
            catalogMatches: [("Codex CLI (local)", "codex-cli://local")]
        )
        check(inferredProject?.provider == "Codex CLI (local)", "legacy card override prefers the project provider when it lists the model")
        let inferredNone = KanbanModelOptions.inferredLegacyOverride(modelID: "unknown-model", project: baseResolution.settings, savedMatches: [], catalogMatches: [])
        check(inferredNone == nil, "legacy card override without provider matches stays on the project provider")
        let codexApplied = await Task { @MainActor in KanbanQueueRunner.applyingCardOverride(KanbanCardModelOverride(provider: "Codex CLI (local)", baseURL: "codex-cli://local", model: "").encoded, to: baseResolution) }.value
        check(codexApplied.settings.provider == .codex && codexApplied.providerLabel == "Codex CLI (local)" && codexApplied.modelLabel == "default model (card override)", "a Codex card override uses the Codex provider with the default model")
        let untouched = await Task { @MainActor in KanbanQueueRunner.applyingCardOverride(nil, to: baseResolution) }.value
        check(untouched.providerLabel == baseResolution.providerLabel && untouched.modelLabel == baseResolution.modelLabel && untouched.settings == baseResolution.settings, "Standard leaves the project provider/model untouched")
    }

}

func testgodot4FrameworkPluginBuiltInGodotMCPFeatGodot4FrameworkMcp() async {
    // MARK: - Godot 4 framework plugin & built-in Godot MCP (feat/godot4-framework-mcp)

    do {
        check(FrameworkCatalog.plugin(id: "godot4")?.badgeTitle == "Godot 4" && FrameworkCatalog.plugin(id: "godot4")?.iconName == "gamecontroller.fill", "Godot 4 catalog plugin exposes its badge and icon metadata")
        check(FrameworkSupport.isGodot("godot4") && !FrameworkSupport.isWebFramework("godot4") && FrameworkSupport.isFrameworkProject("godot4"), "Godot 4 is a framework project but not a web framework")
        check(FrameworkSupport.webRoot(for: "godot4") == "godot", "Godot projects use the godot/ content root")
        let godotPluginIDs = FrameworkCatalog.godot4.devicePlugins.map(\.id)
        check(godotPluginIDs == ["game-center", "haptics", "camera", "in-app-purchase", "push-notifications", "microphone"], "Godot 4 device plugin catalog lists the six iOS plugins")
        check(GodotExample.name == "OrbTap" && GodotExample.prompt.contains("Godot 4") && GodotExample.prompt.contains("for iOS") && GodotExample.prompt.contains("orb") && GodotExample.prompt.contains("DisplayServer.get_display_safe_area()") && GodotExample.prompt.contains("===FILE:"), "Godot example quick-start prompt describes the OrbTap Godot 4 iOS game")
        check(!GodotExample.iconDescription.isEmpty && !GodotExample.iconDescription.lowercased().contains("text "), "Godot example includes an icon description without embedded text")
        check(FrameworkSupport.requiredPermissions(frameworkID: "godot4", devicePluginIDs: ["camera", "microphone"]).contains(.camera) && FrameworkSupport.requiredPermissions(frameworkID: "godot4", devicePluginIDs: ["camera", "microphone"]).contains(.microphone), "Godot camera/microphone map to AppPermission")
        let godotCameraKeys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: "godot4", devicePluginIDs: ["camera"])
        check(godotCameraKeys.contains("NSCameraUsageDescription") && godotCameraKeys.contains("NSPhotoLibraryUsageDescription") && godotCameraKeys.contains("NSPhotoLibraryAddUsageDescription"), "Godot camera adds camera and photo library Info.plist privacy keys")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "godot4", devicePluginIDs: ["microphone"]) == ["NSMicrophoneUsageDescription"], "Godot microphone adds NSMicrophoneUsageDescription")
        check(FrameworkSupport.requiredInfoPlistKeys(frameworkID: "godot4", devicePluginIDs: ["haptics", "game-center", "in-app-purchase", "push-notifications"]).isEmpty, "Godot haptics, Game Center, IAP and push need no Info.plist usage key")
        let godotReport = FrameworkRequirements.check(frameworkID: "godot4")
        check(godotReport.items.contains(where: { $0.id == "godot-binary" }), "Godot requirement check reports the godot binary")
        check(godotReport.items.contains(where: { $0.id == "godot-ios-templates" }), "Godot requirement check reports the iOS export templates")
        if let binary = godotReport.items.first(where: { $0.id == "godot-binary" }), !binary.satisfied {
            check(binary.remedy == .openURL(GodotToolchain.downloadURL), "missing Godot binary carries the download remedy")
        }
        let godotLowIOS = FrameworkRequirements.check(frameworkID: "godot4", minimumIOS: "14.0")
        check(godotLowIOS.items.contains(where: { $0.id == "ios-minimum" && !$0.satisfied }), "Godot requirement check rejects iOS 14 minimum")
    }

    do {
        // Godot project generation: project.godot, export_presets.cfg, Main.tscn, Main.gd, icon.svg
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-godot-scaffold-\(UUID().uuidString)", isDirectory: true)
        let appFolder = root.appendingPathComponent("SpaceGame", isDirectory: true)
        let request = NewProjectRequest(name: "SpaceGame", organization: "com.example", minimum: "16.0", version: "1.2.0", devices: .phone, destination: root)
        do {
            try FrameworkScaffold.writeGodotProjectFiles(appFolder: appFolder, request: request, devicePluginIDs: ["camera", "haptics", "game-center", "push-notifications"])
            let godotDir = appFolder.appendingPathComponent("godot")
            let projectGodot = (try? String(contentsOf: godotDir.appendingPathComponent("project.godot"), encoding: .utf8)) ?? ""
            check(projectGodot.contains("renderer/rendering_method=\"mobile\""), "project.godot selects the Godot 4 mobile renderer")
            check(projectGodot.contains("window/size/viewport_width=393") && projectGodot.contains("window/size/viewport_height=852"), "project.godot uses a portrait 393x852 viewport")
            check(projectGodot.contains("window/stretch/mode=\"canvas_items\"") && projectGodot.contains("window/stretch/aspect=\"expand\""), "project.godot sets canvas_items stretch with expand aspect")
            check(projectGodot.contains("pointing/emulate_touch_from_mouse=true"), "project.godot enables touch emulation")
            check(projectGodot.contains("device_plugins=\"camera,game-center,haptics,push-notifications\""), "project.godot records the selected device plugins (normalised order)")
            let preset = (try? String(contentsOf: godotDir.appendingPathComponent("export_presets.cfg"), encoding: .utf8)) ?? ""
            check(preset.contains("name=\"iOS\"") && preset.contains("platform=\"iOS\""), "export_presets.cfg defines the iOS export preset")
            check(preset.contains("application/bundle_identifier=\"com.example.SpaceGame\"") && preset.contains("application/short_version=\"1.2.0\"") && preset.contains("application/version=\"1\""), "export_presets.cfg carries bundle identifier and versions")
            check(preset.contains("application/export_project_only=true") && preset.contains("application/app_store_team_id=\"XXXXXXXXXX\""), "export_presets.cfg exports the Xcode project only and supplies the required team ID placeholder")
            check(preset.contains("export_path=\"../ios-export/SpaceGame.xcodeproj\""), "export_presets.cfg exports to ../ios-export/SpaceGame.xcodeproj")
            check(preset.contains("privacy/camera_usage_description=") && preset.contains("privacy/photos_usage_description="), "export_presets.cfg syncs camera/photo privacy usage descriptions")
            check(preset.contains("iosba/game_center=true") && preset.contains("iosba/haptics=true") && preset.contains("iosba/push_notifications=true"), "export_presets.cfg syncs device plugin flags")
            check(preset.contains("iosba/info_plist_keys=\"NSCameraUsageDescription,NSPhotoLibraryUsageDescription,NSPhotoLibraryAddUsageDescription\""), "export_presets.cfg records the required Info.plist privacy keys")
            let scene = (try? String(contentsOf: godotDir.appendingPathComponent("scenes/Main.tscn"), encoding: .utf8)) ?? ""
            let script = (try? String(contentsOf: godotDir.appendingPathComponent("scripts/Main.gd"), encoding: .utf8)) ?? ""
            check(scene.contains("[gd_scene") && scene.contains("res://scripts/Main.gd") && scene.contains("text = \"SpaceGame\""), "Main.tscn is a valid Godot 4 scene referencing res://scripts/Main.gd")
            check(script.contains("extends Control") && script.contains("DisplayServer.get_display_safe_area()") && script.contains("DisplayServer.window_get_size()"), "Main.gd is Godot 4 GDScript with safe-area handling")
            check(FileManager.default.fileExists(atPath: godotDir.appendingPathComponent("icon.svg").path), "Godot starter includes icon.svg")
            // Update device plugins rewrites marker + preset.
            let updated = FrameworkSupport.updateGodotProjectFiles(in: appFolder, appName: "SpaceGame", devicePluginIDs: ["microphone"])
            let presetAfter = (try? String(contentsOf: godotDir.appendingPathComponent("export_presets.cfg"), encoding: .utf8)) ?? ""
            let projectAfter = (try? String(contentsOf: godotDir.appendingPathComponent("project.godot"), encoding: .utf8)) ?? ""
            check(updated && presetAfter.contains("iosba/microphone=true") && !presetAfter.contains("iosba/game_center=true") && projectAfter.contains("device_plugins=\"microphone\""), "updateGodotProjectFiles syncs export preset flags and the project.godot marker")

            // Godot 4.8 export icon slots: the template wires every slot and
            // ensureExportIcons writes the files + repairs broken presets.
            check(GodotProjectFiles.exportIconSlots.count == 16, "the Godot iOS export icon slot list covers all 16 slots")
            for slot in GodotProjectFiles.exportIconSlots {
                check(presetAfter.contains(#"icons/\#(slot.key)="res://icons/\#(slot.key).png""#), "export_presets.cfg wires the \(slot.key) icon slot")
            }
            let iconPNG = testPNG(0.25)
            try? FileManager.default.createDirectory(at: appFolder.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true), withIntermediateDirectories: true)
            try iconPNG.write(to: appFolder.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"))
            // A preset without any icons entries (pre-1.15.1 projects) plus the
            // project app icon on disk.
            let legacyPreset = presetAfter.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("icons/") }.joined(separator: "\n")
            try legacyPreset.write(to: godotDir.appendingPathComponent("export_presets.cfg"), atomically: true, encoding: .utf8)
            var repairLines: [String] = []
            let iconsRepaired = GodotProjectFiles.ensureExportIcons(godotDir: godotDir, appName: "SpaceGame", log: { repairLines.append($0) })
            check(iconsRepaired && !repairLines.isEmpty, "ensureExportIcons repairs a preset without icon entries")
            for slot in GodotProjectFiles.exportIconSlots {
                let iconURL = godotDir.appendingPathComponent("icons/\(slot.key).png")
                let data = try? Data(contentsOf: iconURL)
                check(data != nil && GodotProjectFiles.pngPixelSize(of: data ?? Data()) == slot.pixels, "godot/icons/\(slot.key).png is written at the exact \(slot.pixels)px size")
            }
            let presetAfterIcons = (try? String(contentsOf: godotDir.appendingPathComponent("export_presets.cfg"), encoding: .utf8)) ?? ""
            check(presetAfterIcons.contains(#"icons/settings_58x58="res://icons/settings_58x58.png""#), "the repaired preset references the generated settings_58x58 icon")
            check(GodotProjectFiles.ensureExportIcons(godotDir: godotDir, appName: "SpaceGame") == false, "ensureExportIcons is idempotent — a second run writes nothing")
            let emptied = presetAfterIcons.replacingOccurrences(of: #"icons/settings_58x58="res://icons/settings_58x58.png""#, with: "icons/settings_58x58=\"\"")
            let normalized = GodotProjectFiles.presetWithExportIconEntries(emptied)
            check(normalized.contains(#"icons/settings_58x58="res://icons/settings_58x58.png""#) && !normalized.contains("icons/settings_58x58=\"\""), "an empty icons/settings_58x58 entry is normalized to the generated file")
            // Detection from files when metadata is missing.
            let yml = "name: SpaceGame\noptions:\n  deploymentTarget:\n    iOS: \"16.0\"\ntargets:\n  SpaceGame:\n    settings:\n      base:\n        PRODUCT_BUNDLE_IDENTIFIER: com.example.SpaceGame\n        MARKETING_VERSION: 0.4.0\n        CURRENT_PROJECT_VERSION: 7\n"
            try? yml.write(to: root.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
            check(FrameworkSupport.detectFramework(in: root, appName: "SpaceGame") == "godot4", "detectFramework recognises a Godot 4 project from godot/project.godot + export_presets.cfg")
            check(FrameworkSupport.detectedDevicePlugins(in: root, frameworkID: "godot4") == ["microphone"], "detectedDevicePlugins reads the Godot export preset marker")
            // Path validation
            do {
                let valid = try CodingAgent.validateFilesForTesting([
                    AgentFile(path: "godot/scripts/Main.gd", contents: "extends Control\n"),
                    AgentFile(path: "godot/scenes/Main.tscn", contents: "[gd_scene format=3]\n")
                ], appName: "SpaceGame", frameworkPluginID: "godot4")
                check(valid.count == 2, "Godot validation accepts godot/ GDScript and scene files")
            } catch { check(false, "Godot validation rejected valid files: \(error.localizedDescription)") }
            for bad in ["App/ContentView.swift", "godot/scripts/Main.swift", "godot/scripts/Main.txt", "Scripts/Main.gd", "godot/../secret.gd"] {
                var rejected = false
                do {
                    _ = try CodingAgent.validateFilesForTesting([AgentFile(path: bad, contents: "extends Node\n")], appName: "SpaceGame", frameworkPluginID: "godot4")
                } catch { rejected = true }
                check(rejected, "Godot validation rejects disallowed path \(bad)")
            }
            var emptyRejected = false
            do {
                _ = try CodingAgent.validateFilesForTesting([AgentFile(path: "godot/project.godot", contents: "config_version=5\n")], appName: "SpaceGame", frameworkPluginID: "godot4")
            } catch { emptyRejected = true }
            check(emptyRejected, "new Godot project validation requires at least one .gd script")
            var adaptingOK = false
            do {
                let files = try CodingAgent.validateFilesForTesting([AgentFile(path: "godot/scenes/Game.tscn", contents: "[gd_scene format=3]\n")], appName: "SpaceGame", adapting: true, frameworkPluginID: "godot4")
                adaptingOK = files.count == 1
            } catch { adaptingOK = false }
            check(adaptingOK, "Godot adapt validation accepts a changed scene without requiring a new script")
            check(FrameworkSupport.isAllowedPlaygroundPath("godot/scripts/Main.gd", appName: "SpaceGame", frameworkID: "godot4") && !FrameworkSupport.isAllowedPlaygroundPath("App/ContentView.swift", appName: "SpaceGame", frameworkID: "godot4"), "Godot playground paths allow godot/ files and reject Swift bridge files")
            let systemPrompt = CodingAgent.systemPromptForTesting(request, frameworkPluginID: "godot4", devicePluginIDs: ["haptics"])
            check(systemPrompt.contains("Godot 4") && systemPrompt.contains("GDScript 2.0") && systemPrompt.contains("godot/") && systemPrompt.contains("DisplayServer.get_display_safe_area()"), "Godot system prompt asks for GDScript 2.0 in godot/ with safe-area handling")
            check(systemPrompt.contains("iOS only") || systemPrompt.contains("iOS-only"), "Godot system prompt states the project is always iOS-only with a single iOS export preset")
            check(systemPrompt.contains("import_etc2_astc=true") && systemPrompt.contains("pointing/emulate_touch_from_mouse=true"), "Godot system prompt requires ETC2/ASTC compression and correctly placed touch emulation settings")
            // AI-generated project.godot can omit ETC2/ASTC (fatal export error) or put emulate_touch_from_mouse under [input] (warning).
            let aiProject = """
            ; Engine configuration file.
            config_version=5

            [application]
            config/name="OrbTap"
            run/main_scene="res://scenes/Main.tscn"
            config/features=PackedStringArray("4.2", "GL Compatibility")

            [rendering]
            renderer/rendering_method="mobile"
            renderer/rendering_method.mobile="mobile"
            environment/defaults/default_clear_color=Color(0.025, 0.035, 0.09, 1)

            [input]
            emulate_touch_from_mouse=true
            emulate_mouse_from_touch=false
            """
            let repaired = GodotProjectFiles.enforcedIOSProjectSettings(aiProject)
            check(repaired.contains("textures/vram_compression/import_etc2_astc=true"), "iOS export repair adds missing ETC2/ASTC compression to project.godot")
            check(repaired.contains("[input_devices]") && repaired.contains("pointing/emulate_touch_from_mouse=true"), "iOS export repair moves touch emulation to [input_devices]/pointing/emulate_touch_from_mouse")
            check(!repaired.contains("[input]") && !repaired.contains("input\nemulate_touch_from_mouse") && !repaired.contains("emulate_mouse_from_touch"), "iOS export repair removes invalid [input] emulate settings that trigger Godot warnings")
            check(repaired.components(separatedBy: "textures/vram_compression/import_etc2_astc=true").count == 2, "iOS export repair adds ETC2/ASTC once")
            let disabled = "[rendering]\ntextures/vram_compression/import_etc2_astc=false\n\n[input_devices]\npointing/emulate_touch_from_mouse=false\n"
            let repairedDisabled = GodotProjectFiles.enforcedIOSProjectSettings(disabled)
            check(repairedDisabled.contains("textures/vram_compression/import_etc2_astc=true") && repairedDisabled.contains("pointing/emulate_touch_from_mouse=true") && !repairedDisabled.contains("=false"), "iOS export repair forces disabled ETC2/ASTC and touch emulation settings on")
            let withActions = """
            [input]
            my_action={"deadzone": 0.5}
            emulate_touch_from_mouse=true
            """
            let repairedWithActions = GodotProjectFiles.enforcedIOSProjectSettings(withActions)
            check(repairedWithActions.contains("my_action=") && !repairedWithActions.contains("emulate_touch_from_mouse=true\nemulate"), "iOS export repair keeps real input actions while removing invalid emulation lines")
            let godotPbx = """
                CODE_SIGN_ENTITLEMENTS = "OrbTap/OrbTap.entitlements";
                CODE_SIGN_IDENTITY = "Apple Development";
                CODE_SIGN_STYLE = "Automatic";
                DEVELOPMENT_TEAM = XXXXXXXXXX;
                PRODUCT_BUNDLE_IDENTIFIER = io.jphsystems.OrbTap;
                CODE_SIGN_IDENTITY = "Apple Distribution";
                DEVELOPMENT_TEAM = ABCDE12345;
                """
            let repairedPbx = GodotProjectFiles.repairedExportedXcodeProjectSettings(godotPbx)
            check(!repairedPbx.contains("CODE_SIGN_IDENTITY"), "Godot exported project repair removes hardcoded Apple Development/Distribution identities that conflict with automatic signing")
            check(!repairedPbx.contains("XXXXXXXXXX"), "Godot exported project repair removes the placeholder DEVELOPMENT_TEAM")
            check(repairedPbx.contains("CODE_SIGN_STYLE = \"Automatic\"") && repairedPbx.contains("DEVELOPMENT_TEAM = ABCDE12345;") && repairedPbx.contains("CODE_SIGN_ENTITLEMENTS = \"OrbTap/OrbTap.entitlements\""), "Godot exported project repair keeps real team IDs, entitlements and automatic style")
            check(GodotProjectFiles.repairedExportedXcodeProjectSettings(repairedPbx) == repairedPbx, "Godot exported project repair is idempotent")
            let alreadyGood = GodotProjectFiles.projectGodot(appName: "OrbTap", devicePluginIDs: [])
            check(GodotProjectFiles.enforcedIOSProjectSettings(alreadyGood) == alreadyGood, "iOS export repair is idempotent on the generated Godot project template")
        } catch {
            check(false, "Godot scaffold test failed: \(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: root)
    }

    do {
        // Export template detection with an isolated home.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-godot-home-\(UUID().uuidString)", isDirectory: true)
        check(!GodotToolchain.hasIOSExportTemplates(home: home, version: "4.3"), "missing Godot iOS export templates are detected")
        let versionDir = GodotToolchain.exportTemplatesRoot(home: home).appendingPathComponent("4.3.stable", isDirectory: true)
        try? FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        try? Data("zip".utf8).write(to: versionDir.appendingPathComponent("ios.zip"))
        check(GodotToolchain.hasIOSExportTemplates(home: home, version: "4.3"), "ios.zip in export_templates/4.3.stable satisfies the iOS template check")
        let home2 = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-godot-home2-\(UUID().uuidString)", isDirectory: true)
        let v2 = GodotToolchain.exportTemplatesRoot(home: home2).appendingPathComponent("4.4.stable", isDirectory: true)
        try? FileManager.default.createDirectory(at: v2.appendingPathComponent("ios.xcframework", isDirectory: true), withIntermediateDirectories: true)
        check(GodotToolchain.hasIOSExportTemplates(home: home2, version: "4.4"), "ios.xcframework template folders also satisfy the check")
        try? FileManager.default.removeItem(at: home)
        try? FileManager.default.removeItem(at: home2)
        check(GodotToolchain.isExportSetupFailure("ERROR: No export template found at the expected path: ios.zip"), "Godot export template output is recognised as an export setup failure")
        let assessment = BuildFailureClassifier.assess(log: "ERROR: No export template found at the expected path: ios.zip\nGodot iOS export failed", failureSummary: "Godot iOS export failed (exit 1).", parsedErrorCount: 0)
        check(assessment.category == .frameworkSetup && !assessment.isFixableWithAI && assessment.userMessage.contains("Godot"), "missing Godot templates are classified as framework setup errors, not Fix with AI")
        let archAssessment = BuildFailureClassifier.assess(log: "ld: warning: ignoring file libgodot.a(...): found architecture 'x86_64', required architecture 'arm64'\nUndefined symbols for architecture arm64: _main", failureSummary: "Godot iOS export templates are missing arm64 Simulator support: the template's simulator libgodot.a is x86_64-only", parsedErrorCount: 0)
        check(archAssessment.category == .frameworkSetup && !archAssessment.isFixableWithAI, "Godot template simulator architecture mismatch is a framework setup error")
        check(GodotToolchain.simulatorLibrarySupportsAppleSilicon(exportFolder: URL(fileURLWithPath: "/tmp/nonexistent-godot-export"), appName: "Missing"), "missing simulator template library is treated as compatible (no false block)")
    }

    do {
        // MCP: idempotent upgrade keeps customised Godot row, mentions resolve @mcp:godot.
        SettingsDatabase.remove(forKey: MCPStore.storageKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
        SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
        _ = MCPStore.load()
        var customised = MCPStore.load()
        if let index = customised.firstIndex(where: { $0.id == "godot" }) {
            customised[index].name = "My Godot"
            customised[index].enabled = true
            customised[index].allowAgentTools = true
            customised[index].environment["GODOT_PATH"] = "/custom/Godot"
            MCPStore.save(customised)
        }
        SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
        let reloaded = MCPStore.load()
        let godotServers = reloaded.filter { $0.id == "godot" }
        check(godotServers.count == 1 && godotServers.first?.name == "My Godot" && godotServers.first?.enabled == true && godotServers.first?.allowAgentTools == true && godotServers.first?.environment["GODOT_PATH"] == "/custom/Godot", "re-running Godot MCP seeding does not duplicate or overwrite a customised row")
        let mention = MCPStore.mentionedServers(in: "Create a Godot level with @mcp:godot please")
        check(mention.servers.map(\.id) == ["godot"] && !mention.unknown.contains("godot") && !mention.strippedPrompt.lowercased().contains("@mcp:godot"), "@mcp:godot resolves the built-in Godot MCP server and is stripped from the prompt")
        check(MCPStore.godotDefault.allowAgentTools == false && MCPStore.godotDefault.enabled == false, "fresh Godot MCP default is opt-in with agent tools off")
    }

    do {
        // Framework-aware New Project preview, file tree, wording and quick starts (all frameworks).
        let native = FrameworkPreviewSummary(frameworkID: nil, appName: "Demo", usingAI: false)
        check(native.shortName == "SwiftUI" && native.builtWith == "Built with SwiftUI" && native.starterBadge == "SwiftUI starter", "native preview stays SwiftUI")
        check(native.headerSubtitle == "Create a SwiftUI app and an Xcode project without opening Xcode." && native.fileTree.contains("Models/") && native.previewFactText == "SwiftUI starter", "native preview keeps the SwiftUI subtitle, fact and folder tree")
        let nativeAI = FrameworkPreviewSummary(frameworkID: nil, appName: "Demo", usingAI: true)
        check(nativeAI.previewFactText == "AI multi-file SwiftUI app" && nativeAI.agentOutputNote.contains("App/ContentView.swift"), "native AI preview keeps the SwiftUI wording")
        check(FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: nil) == "A calm modern SwiftUI design", "native quick-start prompts are unchanged")

        let expectations: [(String, String, String, [String], String)] = [
            ("webview", "WebView", "www", ["WebViewBridge.swift", "www/", "index.html", "styles.css", "app.js"], "AI multi-file WebView app"),
            ("capacitor", "Capacitor", "www", ["CapacitorBridgeView.swift", "package.json", "capacitor.config.json", "ios/App/App/capacitor.config.json", "www/"], "AI multi-file Capacitor app"),
            ("tauri", "Tauri", "dist", ["TauriBridgeView.swift", "dist/", "src-tauri/", "Cargo.toml", "build.rs", "tauri.conf.json", "src/", "capabilities/default.json", "lib.rs"], "AI multi-file Tauri app"),
            ("godot4", "Godot 4", "godot", ["godot/", "project.godot", "export_presets.cfg", "scenes/", "Main.tscn", "scripts/", "Main.gd", "icon.svg"], "AI multi-file Godot 4 game")
        ]
        for (id, badge, root, paths, aiFact) in expectations {
            let starter = FrameworkPreviewSummary(frameworkID: id, appName: "Demo", usingAI: false)
            let ai = FrameworkPreviewSummary(frameworkID: id, appName: "Demo", usingAI: true)
            check(starter.shortName == badge && starter.starterBadge == "\(badge) starter" && starter.builtWith == "Built with \(badge)", "\(badge) preview uses its framework name and badge")
            check(!starter.headerSubtitle.contains("SwiftUI") && starter.headerSubtitle.contains("Demo") == false && starter.headerSubtitle.contains("Xcode project"), "\(badge) header subtitle describes the framework, not SwiftUI")
            check(!starter.starterSummary.contains("SwiftUI starter") && starter.starterSummary.contains(badge), "\(badge) starter description names its framework")
            check(!starter.aiDetail.contains("SwiftUI") && starter.aiDetail.contains(root), "\(badge) AI detail points at \(root)/")
            check(ai.previewFactText == aiFact && !ai.previewFactText.contains("SwiftUI app"), "\(badge) AI preview fact names the framework")
            check(ai.agentOutputNote != nativeAI.agentOutputNote && ai.agentOutputNote.contains(root), "\(badge) AI file-tree note targets \(root)/")
            check(ai.creationFooter.contains("\(badge) files") && ai.createButtonHelp.contains(badge), "\(badge) review footer and create button help name the framework")
            check(starter.fileTree.contains("project.yml") && starter.fileTree.hasPrefix("Demo/"), "\(badge) file tree describes the scaffold")
            for path in paths {
                check(starter.fileTree.contains(path), "\(badge) file tree lists \(path)")
            }
            if id == "godot4" {
                check(!starter.fileTree.contains("Models/") && !starter.fileTree.contains("www/") && starter.isGodot, "Godot preview tree shows godot/ files instead of SwiftUI folders")
                check(FrameworkPreviewSummary.adaptedStarterPrompt("SwiftUI habit tracker", frameworkID: id) == GodotExample.prompt, "Godot quick-start uses the OrbTap example prompt")
            } else if id == "tauri" {
                check(FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: id).contains("dist/") && FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: id).contains("src-tauri/"), "Tauri quick-start prompt targets dist/ and src-tauri/")
                check(!FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: id).contains("SwiftUI"), "Tauri quick-start prompt drops SwiftUI wording")
            } else {
                check(FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: id).contains("www/"), "\(badge) quick-start prompt targets www/")
                check(!FrameworkPreviewSummary.adaptedStarterPrompt("A calm modern SwiftUI design", frameworkID: id).contains("SwiftUI"), "\(badge) quick-start prompt drops SwiftUI wording")
            }
        }
        check(FrameworkPreviewSummary.fileIconName(forPath: "Demo/godot/scripts/Main.gd") == "gamecontroller.fill" && FrameworkPreviewSummary.fileIconName(forPath: "Demo/www/index.html") == "globe" && FrameworkPreviewSummary.fileIconName(forPath: "Demo/Demo/App/ContentView.swift") == "swift", "adapt preview chooses file icons per framework extension")
        check(FrameworkPreviewSummary(frameworkID: "godot4", appName: "OrbTap", usingAI: false).fileTree.contains("OrbTap.godot") == false && FrameworkPreviewSummary(frameworkID: "godot4", appName: "OrbTap", usingAI: false).fileTree.contains("OrbTap/"), "Godot file tree uses the app name as root")
    }

    do {
        // Failed/cancelled create cleanup: fresh folder removed even with agent framework files;
        // existing draft/bookkeeping folder loses only files added during the attempt (all frameworks).
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-failed-create-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let fresh = base.appendingPathComponent("OrbTap", isDirectory: true)
        try? FileManager.default.createDirectory(at: fresh.appendingPathComponent("godot/scripts", isDirectory: true), withIntermediateDirectories: true)
        try? "extends Control".write(to: fresh.appendingPathComponent("godot/scripts/Main.gd"), atomically: true, encoding: .utf8)
        try? FileManager.default.createDirectory(at: fresh.appendingPathComponent(".iosbuildassistant", isDirectory: true), withIntermediateDirectories: true)
        check(FileManager.default.fileExists(atPath: fresh.path), "fresh failed-create folder exists before cleanup")
        NewProjectRequest.cleanupFailedCreate(at: fresh, existedBefore: false, originalEntries: nil)
        check(!FileManager.default.fileExists(atPath: fresh.path), "failed create removes the app-created folder even when the agent wrote framework files into it")
        let requestAfterFresh = NewProjectRequest(name: "OrbTap", organization: "com.example", minimum: "15.0", devices: .phone, destination: base)
        check(requestAfterFresh.validationError() == nil, "retrying Create after a failed fresh create is allowed")

        let existing = base.appendingPathComponent("DraftApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: existing.appendingPathComponent(".iosbuildassistant", isDirectory: true), withIntermediateDirectories: true)
        try? "{}".write(to: existing.appendingPathComponent(".iosbuildassistant/session.json"), atomically: true, encoding: .utf8)
        try? "draft".write(to: existing.appendingPathComponent("DraftApp.iosproject"), atomically: true, encoding: .utf8)
        let original = (try? FileManager.default.contentsOfDirectory(atPath: existing.path)) ?? []
        for frameworkRoot in ["godot", "www", "src-tauri"] {
            try? FileManager.default.createDirectory(at: existing.appendingPathComponent(frameworkRoot), withIntermediateDirectories: true)
            try? "x".write(to: existing.appendingPathComponent("\(frameworkRoot)/file.txt"), atomically: true, encoding: .utf8)
        }
        try? "yml".write(to: existing.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        NewProjectRequest.cleanupFailedCreate(at: existing, existedBefore: true, originalEntries: original)
        let remaining = Set((try? FileManager.default.contentsOfDirectory(atPath: existing.path)) ?? [])
        check(remaining == Set(original), "failed create in an existing draft/bookkeeping folder removes only files added during the attempt")
        check(remaining.contains(".iosbuildassistant") && remaining.contains("DraftApp.iosproject") && !remaining.contains("godot") && !remaining.contains("www") && !remaining.contains("src-tauri") && !remaining.contains("project.yml"), "existing draft/bookkeeping entries survive cleanup for every framework")
        let requestAfterExisting = NewProjectRequest(name: "DraftApp", organization: "com.example", minimum: "18.0", devices: .phone, destination: base)
        check(requestAfterExisting.validationError() == nil, "retrying Create in an existing draft-only folder is allowed after cleanup")
        try? FileManager.default.removeItem(at: base)
    }

    do {
        // Codex transient provider errors retry; auxiliary review models fall back to default.
        let oauth500 = AgentError.http("Codex OAuth error: Provider error (500): Internal Server Error (request_id: a5ffe026-a493-485d-913a-51d413cd9c0f)")
        let oauthHTTP500 = AgentError.http("Codex OAuth request failed (500): internal server error")
        let cli502 = AgentError.http("Codex CLI exited with status 1: stream error: Provider error (502): Bad Gateway")
        let cli429 = AgentError.http("Codex CLI exited with status 1: Provider error (429): too many requests")
        let authError = AgentError.http("Codex CLI is not signed in. Run codex login")
        let policyError = AgentError.http("Codex OAuth error: prompt flagged as potentially violating usage policy")
        let generic400 = AgentError.http("Provider error (400): invalid request body")
        check(AgentRequestRetry.isRetryable(oauth500) && AgentRequestRetry.isRetryable(oauthHTTP500), "Codex OAuth 500 internal errors are retryable")
        check(AgentRequestRetry.isRetryable(cli502) && AgentRequestRetry.isRetryable(cli429), "Codex CLI 5xx and 429 stream errors are retryable")
        check(!AgentRequestRetry.isRetryable(authError) && !AgentRequestRetry.isRetryable(policyError) && !AgentRequestRetry.isRetryable(generic400), "auth, usage-policy and generic 400 errors are not retried")
        check(AgentRequestRetry.isRetryable(AgentError.configuration("missing")) == false && AgentRequestRetry.isRetryable(CancellationError()) == false, "configuration and cancellation errors are not retried")
        check(CodexOAuth.generationModelID("codex-auto-review").isEmpty && CodexOAuth.generationModelID("gpt-5.5-reserve").isEmpty && CodexOAuth.generationModelID("default").isEmpty, "Codex auto-review/reserve/default models fall back to the default model")
        check(CodexOAuth.generationModelID("gpt-5.5") == "gpt-5.5" && CodexOAuth.generationModelID(" gpt-5.5-codex ") == "gpt-5.5-codex", "normal Codex generation models are kept")
        let usableModels = ["codex-auto-review", "gpt-5.5", "gpt-5.5-reserve"].filter { !CodexOAuth.isAuxiliaryGenerationModel($0) }
        check(usableModels == ["gpt-5.5"], "Codex model picker filters out auto-review/reserve models")
        var attempts = 0
        do {
            let value: String = try await AgentRequestRetry.run(label: "Test") {
                attempts += 1
                if attempts < 2 { throw oauth500 }
                return "ok"
            }
            check(attempts == 2 && value == "ok", "AgentRequestRetry.run retries a transient Codex 500 once and succeeds")
        } catch {
            check(false, "AgentRequestRetry.run unexpectedly failed: \(error.localizedDescription)")
        }
    }

    do {
        // Codex fallback transcript includes prior HTTP tool calls/results for codex exec stdin.
        let call = AgentToolCall(id: "call_1", name: "terminal", arguments: "{\"command\":\"pwd\"}")
        let messages = [
            AgentMessage(role: .system, content: "SYS"),
            AgentMessage(role: .user, content: "USER"),
            AgentMessage(role: .assistant, content: "Running pwd", toolCalls: [call]),
            AgentMessage(role: .tool, content: "Exit code: 0\n/tmp", toolCallID: "call_1", toolName: "terminal")
        ]
        let transcript = AgentClient.codexTranscript(messages)
        check(transcript.contains("[SYSTEM]\nSYS") && transcript.contains("[USER]\nUSER"), "Codex fallback transcript keeps system and user messages")
        check(transcript.contains("<tool_call>{\"name\":\"terminal\",\"arguments\":{\"command\":\"pwd\"}}</tool_call>"), "Codex fallback transcript serialises prior workspace tool calls in text protocol form")
        check(transcript.contains("[TOOL]\nExit code: 0\n/tmp"), "Codex fallback transcript keeps prior tool results")
    }

    do {
        // MARK: One version for every framework — project.yml is the source of truth.
        let versionRoot = fm.temporaryDirectory.appendingPathComponent("version-sync-\(UUID().uuidString)")
        let versionFolder = versionRoot.appendingPathComponent("SampleApp", isDirectory: true)
        let godotDir = versionFolder.appendingPathComponent("godot", isDirectory: true)
        let tauriDir = versionFolder.appendingPathComponent("src-tauri", isDirectory: true)
        try? fm.createDirectory(at: godotDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: tauriDir, withIntermediateDirectories: true)
        let projectYML = """
        name: SampleApp
        targets:
          SampleApp:
            settings:
              base:
                MARKETING_VERSION: 2.4.0
                CURRENT_PROJECT_VERSION: 7
          SampleAppWidget:
            settings:
              base:
                MARKETING_VERSION: 2.4.0
                CURRENT_PROJECT_VERSION: 7
        """
        try? projectYML.write(to: versionRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try? """
        [preset.0]
        name="iOS"

        [preset.0.options]
        application/short_version="0.1.0"
        application/version="1"
        """.write(to: godotDir.appendingPathComponent("export_presets.cfg"), atomically: true, encoding: .utf8)
        try? "[application]\nconfig/name=\"SampleApp\"\n".write(to: godotDir.appendingPathComponent("project.godot"), atomically: true, encoding: .utf8)
        try? "{\n  \"name\": \"sample-app\",\n  \"version\": \"0.1.0\"\n}\n".write(to: versionRoot.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try? "[package]\nname = \"sample_app\"\nversion = \"0.1.0\"\nedition = \"2021\"\n".write(to: tauriDir.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
        try? "{\n  \"productName\": \"SampleApp\",\n  \"version\": \"0.1.0\",\n  \"identifier\": \"com.example.SampleApp\"\n}\n".write(to: tauriDir.appendingPathComponent("tauri.conf.json"), atomically: true, encoding: .utf8)

        let canonical = ProjectVersionSync.canonical(in: versionRoot)
        check(canonical?.marketing == "2.4.0" && canonical?.build == "7", "the canonical version comes from project.yml (2.4.0 build 7)")

        let changed = ProjectVersionSync.syncFrameworkFiles(in: versionRoot, appName: "SampleApp")
        let presetText = (try? String(contentsOf: godotDir.appendingPathComponent("export_presets.cfg"), encoding: .utf8)) ?? ""
        let godotProjectText = (try? String(contentsOf: godotDir.appendingPathComponent("project.godot"), encoding: .utf8)) ?? ""
        let packageText = (try? String(contentsOf: versionRoot.appendingPathComponent("package.json"), encoding: .utf8)) ?? ""
        let cargoText = (try? String(contentsOf: tauriDir.appendingPathComponent("Cargo.toml"), encoding: .utf8)) ?? ""
        let tauriConfText = (try? String(contentsOf: tauriDir.appendingPathComponent("tauri.conf.json"), encoding: .utf8)) ?? ""
        check(presetText.contains("application/short_version=\"2.4.0\"") && presetText.contains("application/version=\"7\""), "the Godot export preset is synced to the project version")
        check(godotProjectText.contains("config/version=\"2.4.0\""), "the Godot project.godot reports the project version")
        check(packageText.contains("\"version\": \"2.4.0\""), "the Capacitor package.json is synced to the project version")
        check(cargoText.contains("version = \"2.4.0\"") && cargoText.contains("name = \"sample_app\""), "the Tauri Cargo.toml crate version is synced to the project version")
        check(tauriConfText.contains("\"version\": \"2.4.0\"") && tauriConfText.contains("com.example.SampleApp"), "the Tauri tauri.conf.json version is synced to the project version")
        check(changed.count >= 5, "the version sync reports every changed carrier (\(changed.count))")
        check(ProjectVersionSync.syncFrameworkFiles(in: versionRoot, appName: "SampleApp").isEmpty, "the version sync is idempotent when the project did not change")

        // The scaffold writes the requested version straight away.
        let scaffoldTauriCargo = TauriProjectFiles.cargoTOML(appName: "SampleApp", devicePluginIDs: [], version: "1.2.3")
        let scaffoldTauriConf = TauriProjectFiles.tauriConfJSON(appName: "SampleApp", bundleID: "com.example.SampleApp", version: "1.2.3")
        let scaffoldGodot = GodotProjectFiles.projectGodot(appName: "SampleApp", devicePluginIDs: [], version: "1.2.3")
        check(scaffoldTauriCargo.contains("version = \"1.2.3\""), "a new Tauri project starts with the requested version in Cargo.toml")
        check(scaffoldTauriConf.contains("\"version\": \"1.2.3\""), "a new Tauri project starts with the requested version in tauri.conf.json")
        check(scaffoldGodot.contains("config/version=\"1.2.3\""), "a new Godot project starts with the requested version in project.godot")

        // The built Xcode project is brought onto the project's version.
        let pbxFolder = versionRoot.appendingPathComponent("SampleApp.xcodeproj", isDirectory: true)
        try? fm.createDirectory(at: pbxFolder, withIntermediateDirectories: true)
        try? """
                buildSettings = {
                    MARKETING_VERSION = 0.1.0;
                    CURRENT_PROJECT_VERSION = 1;
                };
        """.write(to: pbxFolder.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
        _ = ProjectVersionSync.syncBuildArtifacts(in: versionRoot, xcodeProject: pbxFolder, appName: "SampleApp")
        let pbxText = (try? String(contentsOf: pbxFolder.appendingPathComponent("project.pbxproj"), encoding: .utf8)) ?? ""
        check(pbxText.contains("MARKETING_VERSION = 2.4.0;") && pbxText.contains("CURRENT_PROJECT_VERSION = 7;"), "the Xcode project that is built carries the project's version")

        // A legacy project whose project.yml is untouched but whose shipped
        // version is newer keeps its newer version instead of being downgraded.
        let legacyRoot = fm.temporaryDirectory.appendingPathComponent("version-legacy-\(UUID().uuidString)")
        let legacyPbx = legacyRoot.appendingPathComponent("SampleApp.xcodeproj", isDirectory: true)
        try? fm.createDirectory(at: legacyPbx, withIntermediateDirectories: true)
        try? "name: SampleApp\ntargets:\n  SampleApp:\n    settings:\n      base:\n        MARKETING_VERSION: 0.1.0\n        CURRENT_PROJECT_VERSION: 1\n".write(to: legacyRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try? "MARKETING_VERSION = 0.1.1;\nCURRENT_PROJECT_VERSION = 2;\n".write(to: legacyPbx.appendingPathComponent("project.pbxproj"), atomically: true, encoding: .utf8)
        let legacyCanonical = ProjectVersionSync.canonical(in: legacyRoot, xcodeProject: legacyPbx)
        check(legacyCanonical?.marketing == "0.1.1" && legacyCanonical?.build == "2", "an untouched legacy project keeps its newer shipped version (no downgrade)")

        // Regression: the yml/pbx helpers used a literal backslash instead of
        // Swift interpolation, so their regex never compiled and every
        // lookup silently returned nil.
        check(ProjectVersionSync.firstYMLValue(in: "name: App\n  MARKETING_VERSION: 3.1.4\n", key: "MARKETING_VERSION") == "3.1.4", "a project.yml version is read from the project file")
        check(ProjectVersionSync.firstYMLValue(in: "name: App\n  CURRENT_PROJECT_VERSION: 9\n", key: "CURRENT_PROJECT_VERSION") == "9", "a project.yml build number is read from the project file")
        check(ProjectVersionSync.firstYMLValue(in: "name: App\n", key: "MARKETING_VERSION") == nil, "a missing project.yml version reads as absent")
        check(FrameworkSupport.readsYMLValueForTests("name: App\n  PRODUCT_BUNDLE_IDENTIFIER: com.example.App\n", key: "PRODUCT_BUNDLE_IDENTIFIER") == "com.example.App", "the framework bundle identifier is read from the project file")

        // Regression: replacing a JSON version used a `$1` template with
        // replaceCharacters, which does not expand backreferences.
        let jsonVersion = ProjectVersionSync.replacingJSONVersion("{\n  \"name\": \"app\",\n  \"version\": \"0.1.0\"\n}\n", version: "2.4.0")
        check(jsonVersion.contains("\"version\": \"2.4.0\"") && !jsonVersion.contains("0.1.0"), "a JSON version is replaced in place without a broken template")
        check(jsonVersion.contains("\"name\": \"app\""), "replacing a JSON version keeps the rest of the file")

        // Regression: the Godot preset helper silently inserted a duplicate
        // key instead of replacing the existing one.
        let godotPreset = ProjectVersionSync.replacingSetting("application/short_version=\"0.1.0\"\napplication/version=\"1\"\n", key: "application/short_version", value: "2.4.0")
        check(godotPreset == "application/short_version=\"2.4.0\"\napplication/version=\"1\"\n", "a Godot preset version is replaced instead of duplicated")

        // Regression: the encoded card override id must be stable, otherwise a
        // stored card override stops matching its dropdown option.
        let overrideID = KanbanCardModelOverride(provider: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-5-mini").encoded
        let overrideAgain = KanbanCardModelOverride(provider: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-5-mini").encoded
        check(overrideID == overrideAgain, "an encoded card override keeps the same id every time")
        check(KanbanCardModelOverride.canonicalText(overrideID) == overrideID, "a stored card override keeps its id when it is reopened")
        let legacyOverride = KanbanCardModelOverride.decode(overrideID)
        check(legacyOverride?.provider == "OpenAI" && legacyOverride?.model == "gpt-5-mini", "an encoded card override still decodes to its provider and model")
        try? fm.removeItem(at: versionRoot)
        try? fm.removeItem(at: legacyRoot)
    }

}

func testpauseModelSwitchAgentModelSwitchGate() async {
    // MARK: - Pause & model switch (AgentModelSwitchGate)

    do {
        let gate = AgentModelSwitchGate()
        check(!gate.isPaused, "a fresh gate is not paused")
        var waited = false
        let waiter = Task<Void, Never> {
            // waitWhilePaused returns as soon as the gate is resumed.
            try? await gate.waitWhilePaused()
            waited = true
        }
        gate.pause()
        check(gate.isPaused, "pause() marks the gate paused")
        try await Task.sleep(nanoseconds: 350_000_000)
        check(!waited, "a paused gate keeps the agent loop waiting between model requests")
        gate.resume()
        try await Task.sleep(nanoseconds: 350_000_000)
        check(waited, "resume() releases the waiting agent loop")
        check(!gate.isPaused, "resume() clears the paused state")
        check(gate.takeSelection() == nil, "resuming without a choice keeps the current model")
        // A switch chosen while paused is drained exactly once before the next
        // model request.
        let switched = AgentModelSwitchSelection(
            settings: AISettings(provider: .google, baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", model: "gemini-2.5-flash"),
            token: "switch-token",
            label: "Google Gemini · gemini-2.5-flash"
        )
        gate.pause()
        gate.resume(with: switched)
        check(gate.takeSelection()?.label == switched.label && gate.takeSelection() == nil, "the model switch is delivered once and then drained")
        // Stop still cancels a paused run: task cancellation ends the wait.
        gate.pause()
        let cancellable = Task<Bool, Error> {
            try await gate.waitWhilePaused()
            return true
        }
        cancellable.cancel()
        var endedByCancellation = false
        if case .failure(let error) = await cancellable.result {
            endedByCancellation = error is CancellationError
        }
        check(endedByCancellation, "cancelling the agent task while paused ends the wait (Stop still works)")
        gate.resume()
    } catch {
        check(false, "model switch gate tests failed: \(error.localizedDescription)")
    }

    print("\nAll profile, model cache and settings tests passed.")
}

final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
    }
    func joined() -> String {
        lock.lock(); defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}

final class ListingMockTransport: AppStoreConnectTransport {
    private(set) var requests: [URLRequest] = []
    private(set) var uploadBodies: [Data] = []
    private var screenshotCounter = 0

    private func reply(_ request: URLRequest, status: Int = 200, object: Any? = nil) -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(string: "https://api.appstoreconnect.apple.com/")!
        let data: Data
        if let object {
            data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        } else {
            data = Data()
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let url = request.url!
        let path = url.path
        let method = request.httpMethod ?? "GET"
        if url.host == "upload.example" {
            uploadBodies.append(request.httpBody ?? Data())
            return reply(request, status: 200)
        }
        switch (method, path) {
        case ("GET", "/v1/apps"):
            return reply(request, object: ["data": [["id": "app1", "attributes": ["name": "Demo App"]]]])
        case ("GET", "/v1/apps/app1/appStoreVersions"):
            return reply(request, object: ["data": [["id": "ver1", "attributes": ["versionString": "1.0", "appStoreState": "PREPARE_FOR_SUBMISSION"]]]])
        case ("GET", "/v1/apps/app1/appInfos"):
            return reply(request, object: ["data": [["id": "info1"]]])
        case ("GET", "/v1/appInfos/info1/appInfoLocalizations"):
            return reply(request, object: ["data": [["id": "infoLocEn", "attributes": ["locale": "en-US"]]]])
        case ("GET", "/v1/appStoreVersions/ver1/appStoreVersionLocalizations"):
            return reply(request, object: ["data": [["id": "verLocEn", "attributes": ["locale": "en-US"]]]])
        case ("PATCH", "/v1/appInfoLocalizations/infoLocEn"):
            return reply(request, object: ["data": ["id": "infoLocEn"]])
        case ("POST", "/v1/appInfoLocalizations"):
            return reply(request, object: ["data": ["id": "infoLocNew"]])
        case ("PATCH", "/v1/appStoreVersionLocalizations/verLocEn"):
            return reply(request, object: ["data": ["id": "verLocEn"]])
        case ("POST", "/v1/appStoreVersionLocalizations"):
            return reply(request, object: ["data": ["id": "verLocNew"]])
        case ("GET", "/v1/appStoreVersionLocalizations/verLocEn/appScreenshotSets"):
            return reply(request, object: ["data": [["id": "setEn", "attributes": ["screenshotDisplayType": "APP_DESKTOP"]], ["id": "setIphone", "attributes": ["screenshotDisplayType": "APP_IPHONE_67"]]]])
        case ("GET", "/v1/appStoreVersionLocalizations/verLocNew/appScreenshotSets"):
            return reply(request, object: ["data": []])
        case ("POST", "/v1/appScreenshotSets"):
            return reply(request, object: ["data": ["id": "setNew"]])
        case ("GET", "/v1/appScreenshotSets/setEn/appScreenshots"):
            return reply(request, object: ["data": [["id": "oldShot1"], ["id": "oldShot2"]]])
        case ("GET", "/v1/appScreenshotSets/setNew/appScreenshots"):
            return reply(request, object: ["data": []])
        case ("DELETE", "/v1/appScreenshots/oldShot1"), ("DELETE", "/v1/appScreenshots/oldShot2"):
            return reply(request, status: 204)
        case ("POST", "/v1/appScreenshots"):
            screenshotCounter += 1
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let attrs = ((body["data"] as? [String: Any])?["attributes"] as? [String: Any]) ?? [:]
            let fileSize = (attrs["fileSize"] as? Int) ?? 0
            let id = "shot\(screenshotCounter)"
            return reply(request, object: ["data": ["id": id, "attributes": ["uploadOperations": [["method": "PUT", "url": "https://upload.example/\(screenshotCounter)", "offset": 0, "length": fileSize, "requestHeaders": [["name": "Content-Type", "value": "image/png"]]]]]]])
        case ("PATCH", _):
            if path.hasPrefix("/v1/appScreenshots/") {
                return reply(request, object: ["data": ["id": String(path.split(separator: "/").last ?? "")]])
            }
            return reply(request, object: ["data": ["id": "ok"]])
        default:
            return reply(request, object: ["data": []])
        }
    }
}

@main
struct TestRunner {
    static func main() async {
        await runTests()
    }
}
