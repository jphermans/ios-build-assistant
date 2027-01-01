import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testlottieUploadSPMLottiePackage() async {
    // MARK: Lottie upload (SPM Lottie package)
    do {
        let lottieJSON = Data("{\"v\":\"5.7.4\",\"fr\":30,\"layers\":[]}".utf8)
        let uploaded = try! LottieAnimationUpload.make(data: lottieJSON, fileName: "Sparkle Banner.json")
        check(uploaded.fileName == "Sparkle Banner.json" && uploaded.resourcePath == "Resources/Lottie/Sparkle Banner.json" && !uploaded.isDotLottie, "Lottie JSON upload uses a sanitized resource name and Resources/Lottie path")
        let duplicate = try! LottieAnimationUpload.make(data: lottieJSON, fileName: "Other.json", existing: [uploaded])
        check(duplicate.resourceName == "Other", "different Lottie filenames keep their own resource names")
        let sameName = try! LottieAnimationUpload.make(data: lottieJSON, fileName: "Sparkle Banner.json", existing: [uploaded])
        check(sameName.resourceName == "Sparkle Banner", "updating an uploaded Lottie file replaces the same resource name")
        let dotLottie = try! LottieAnimationUpload.make(data: Data([0x50, 0x4B, 0x03, 0x04, 0x00]), fileName: "Party.lottie")
        check(dotLottie.isDotLottie && dotLottie.fileName == "Party.lottie", "dotLottie .lottie archives are accepted when they are ZIP files")
        check((try? LottieAnimationUpload.make(data: Data("not json".utf8), fileName: "Broken.json")) == nil, "invalid Lottie JSON uploads are rejected")
        check((try? LottieAnimationUpload.make(data: Data("{\"v\":\"5.7.4\"}".utf8), fileName: "MissingLayers.json")) == nil, "Lottie JSON without a layers array is rejected")
        check((try? LottieAnimationUpload.make(data: lottieJSON, fileName: "Picture.png")) == nil, "non-Lottie upload extensions are rejected")
        let prompt = LottieAnimationUpload.promptSection(selected: [uploaded, dotLottie])
        check(prompt.contains("Resources/Lottie/Sparkle Banner.json") && prompt.contains("LottieView(animation: LottieAnimation.named") && prompt.contains("DotLottieFile.named") && prompt.contains("latest version has been copied into the project folder"), "Lottie prompt section lists bundled resources and instructions to use/update them with the Lottie package")
        let tempResources = fm.temporaryDirectory.appendingPathComponent("iosba-lottie-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tempResources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempResources) }
        let written = try! uploaded.write(to: tempResources)
        check(fm.fileExists(atPath: written.path) && written.path.hasSuffix("/Lottie/Sparkle Banner.json"), "Lottie upload writes into Resources/Lottie for bundling in the iOS app")
        let updatedData = Data("{\"v\":\"5.9.0\",\"layers\":[{\"ty\":4}]}".utf8)
        let updated = try! LottieAnimationUpload.make(data: updatedData, fileName: "Sparkle Banner.json", existing: [uploaded])
        _ = try! updated.write(to: tempResources)
        check((try? Data(contentsOf: written)) == updatedData, "updating a Lottie file overwrites the copied file in the project Resources/Lottie folder")
        let lottieDraft = ProjectDraft(name: "LottieDraft", organization: "com.example", minimum: "18.0", devices: .universal, destinationPath: "/tmp", packages: SwiftPackageDependency.curated.filter { $0.name == "Lottie" }, lottieFiles: [uploaded])
        let lottieDecoded = try? ProjectDraft.decode(lottieDraft.encoded())
        check(lottieDecoded?.lottieFiles?.first?.fileName == "Sparkle Banner.json" && lottieDecoded?.lottieFiles?.first?.data == lottieJSON, "Lottie uploads round-trip in .iosproject drafts and autosave")
    }

}

func testmenuBarAgentIconActivityGating() async {
    // MARK: Menu bar Agent icon activity gating
    await MainActor.run {
        let work = AppWorkState.shared
        work.reset()
        check(!work.isWorking, "menu bar Agent icon starts idle and static when the app is just open")
        work.setWorking(true, reason: "test-build")
        check(work.isWorking, "building/an app work marks the menu bar Agent icon active")
        work.setWorking(true, reason: "test-agent")
        work.setWorking(false, reason: "test-build")
        check(work.isWorking, "menu bar Agent icon stays active while another work reason is still running")
        work.setWorking(false, reason: "test-agent")
        check(!work.isWorking, "menu bar Agent icon stops animating when all app work is finished")
        work.reset()
    }

}

func testmenuBarAgentIconCustomArtwork() async {
    // MARK: Menu bar Agent icon custom artwork
    await MainActor.run {
        let custom = FloatingAgentIconCustomization.shared
        custom.resetToDefault()
        check(!custom.hasCustomImage && custom.customImage == nil, "menu bar Agent icon starts with the default artwork")
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
           let sourceImage = NSImage(size: NSSize(width: 80, height: 40)) as NSImage? {
            sourceImage.lockFocus()
            NSColor.systemPurple.setFill()
            NSRect(x: 0, y: 0, width: 80, height: 40).fill()
            sourceImage.unlockFocus()
            if let tiff = rep.representation(using: .png, properties: [:]) { _ = tiff }
            let sourcePNG = NSBitmapImageRep(data: sourceImage.tiffRepresentation ?? Data())?.representation(using: .png, properties: [:]) ?? Data()
            do {
                try custom.replace(withImageData: sourcePNG)
                check(custom.hasCustomImage, "dropping/chosen image replaces the menu bar Agent icon artwork")
                if let stored = custom.customPNG, let storedImage = NSImage(data: stored), let normalizedRep = NSBitmapImageRep(data: stored) {
                    check(storedImage.size == NSSize(width: 256, height: 256) && normalizedRep.pixelsWide == 256 && normalizedRep.pixelsHigh == 256, "custom menu bar Agent icon is normalized to a 256x256 PNG")
                } else {
                    check(false, "custom menu bar Agent icon PNG decodes")
                }
                check(SettingsDatabase.data(forKey: FloatingAgentIconCustomization.customImageKey) == custom.customPNG, "custom menu bar Agent icon is persisted in SQLite settings")
                custom.resetToDefault()
                check(!custom.hasCustomImage && SettingsDatabase.data(forKey: FloatingAgentIconCustomization.customImageKey) == nil, "reset restores the default menu bar Agent icon and removes the stored image")
            } catch {
                check(false, "custom menu bar Agent icon error: \(error)")
            }
        } else {
            check(false, "could create test image for menu bar Agent icon")
        }
        check((try? custom.replace(withImageData: Data("definitely not an image".utf8))) == nil, "invalid dropped image data is rejected for the menu bar Agent icon")
    }

}

func testswiftSourcePruning() async {
    // MARK: Swift source pruning
    do {
        let files: [(path: String, contents: String)] = [
            ("App/PruneDemoApp.swift", "@main struct PruneDemoApp: App { var body: some Scene { WindowGroup { ContentView() } } }"),
            ("App/ContentView.swift", "struct ContentView: View { var body: some View { UsedScreen() } }"),
            ("Views/UsedScreen.swift", "struct UsedScreen: View { let model = SharedModel(); var body: some View { Text(model.title) } }"),
            ("Models/SharedModel.swift", "struct SharedModel { let title = \"Hello\" }"),
            ("Views/OldScreen.swift", "struct OldScreen: View { var body: some View { OnlyFromOldScreen() } }"),
            ("Views/OnlyFromOldScreen.swift", "struct OnlyFromOldScreen: View { var body: some View { Text(\"old\") } }"),
            ("Views/OrphanView.swift", "struct OrphanView: View { var body: some View { Text(\"orphan\") } }"),
            ("Views/Extensions.swift", "extension Color { static let brand = Color.blue }"),
            ("Views/ConfigNamedView.swift", "struct ConfigNamedView: View { var body: some View { Text(\"config\") } }")
        ]
        let analysis = SwiftSourcePruner.analyze(files: files, appName: "PruneDemo", configText: "ConfigNamedView")
        check(analysis.needed.contains("App/PruneDemoApp.swift") && analysis.needed.contains("App/ContentView.swift") && analysis.needed.contains("Views/UsedScreen.swift") && analysis.needed.contains("Models/SharedModel.swift"), "Swift source check keeps entry files and transitively referenced app files")
        check(analysis.needed.contains("Views/Extensions.swift") && analysis.needed.contains("Views/ConfigNamedView.swift"), "Swift source check keeps extension files and files referenced from project config")
        check(analysis.unused.contains("Views/OldScreen.swift") && analysis.unused.contains("Views/OnlyFromOldScreen.swift") && analysis.unused.contains("Views/OrphanView.swift"), "Swift source check flags unreferenced files and files only referenced by unreferenced files")
        check(!analysis.unused.contains("Models/SharedModel.swift") && !analysis.unused.contains("Views/UsedScreen.swift"), "Swift source check does not flag files reachable from ContentView")
        let pruneRoot = fm.temporaryDirectory.appendingPathComponent("iosba-prune-\(UUID().uuidString)", isDirectory: true)
        let pruneSource = pruneRoot.appendingPathComponent("PruneDemo", isDirectory: true)
        try! fm.createDirectory(at: pruneSource.appendingPathComponent("App"), withIntermediateDirectories: true)
        try! fm.createDirectory(at: pruneSource.appendingPathComponent("Views"), withIntermediateDirectories: true)
        try! fm.createDirectory(at: pruneSource.appendingPathComponent("Models"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: pruneRoot) }
        try! "name: PruneDemo\n# ConfigNamedView is referenced from project configuration\n".write(to: pruneRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        for file in files {
            let url = pruneSource.appendingPathComponent(file.path)
            try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! file.contents.write(to: url, atomically: true, encoding: .utf8)
        }
        var pruneLog = ""
        let result = SwiftSourcePruner.pruneUnusedSwiftFiles(sourceRoot: pruneSource, projectRoot: pruneRoot, appName: "PruneDemo", log: { pruneLog += $0 })
        check(result.removed.sorted() == ["Views/OldScreen.swift", "Views/OnlyFromOldScreen.swift", "Views/OrphanView.swift"], "build preflight removes only unused Swift files")
        check(!fm.fileExists(atPath: pruneSource.appendingPathComponent("Views/OldScreen.swift").path) && fm.fileExists(atPath: pruneSource.appendingPathComponent("Views/UsedScreen.swift").path), "build preflight deletes unused files from the source folder and keeps needed files")
        if let backup = result.backupFolder {
            check(fm.fileExists(atPath: backup + "/Views/OldScreen.swift") && fm.fileExists(atPath: backup + "/Views/OrphanView.swift"), "removed Swift files are backed up under .iosbuildassistant-backups")
        } else {
            check(false, "unused Swift prune should create a backup folder")
        }
        check(pruneLog.contains("removed unused file Views/OldScreen.swift") && pruneLog.contains("kept 6"), "prune log reports removed and kept Swift files")
    }

}

func testappCategoriesDropdownPersistence() async {
    // MARK: App categories dropdown persistence
    do {
        check(AppCategory.allCases.count >= 20 && AppCategory.allCases.contains(.utilities) && AppCategory.allCases.contains(.productivity), "App categories dropdown offers App Store categories")
        check(AppCategory.normalized(["Utilities", "Productivity", "Utilities", "Unknown Category"]) == ["Productivity", "Utilities"], "App categories normalize to known unique sorted values")
        let categoryRoot = fm.temporaryDirectory.appendingPathComponent("iosba-categories-\(UUID().uuidString)", isDirectory: true)
        let appFolder = categoryRoot.appendingPathComponent("CategoryDemo", isDirectory: true)
        try! fm.createDirectory(at: appFolder.appendingPathComponent("App"), withIntermediateDirectories: true)
        try! "struct CategoryDemoApp { }".write(to: appFolder.appendingPathComponent("App/CategoryDemoApp.swift"), atomically: true, encoding: .utf8)
        defer {
            if let id = SettingsDatabase.project(folderPath: categoryRoot.standardizedFileURL.path)?.id { _ = SettingsDatabase.deleteProject(id: id) }
            try? fm.removeItem(at: categoryRoot)
        }
        let savedProject = try? ProjectFileStore.saveProject(folder: categoryRoot, name: "CategoryDemo", bundleID: "com.example.CategoryDemo", version: "1.0", appCategories: ["Utilities", "Productivity", "Utilities", "Bogus"])
        check(savedProject != nil, "projects can be saved with selected app categories")
        let storedProject = SettingsDatabase.project(folderPath: categoryRoot.standardizedFileURL.path)
        check(storedProject?.appCategories == ["Productivity", "Utilities"], "selected app categories are saved in the SQLite projects table")
        check(ProjectFileStore.project(folder: categoryRoot)?.appCategories == ["Productivity", "Utilities"], "stored project exposes saved app categories")
        if let id = storedProject?.id {
            check(SettingsDatabase.updateProjectCategories(projectID: id, categories: ["Games"]), "app category selection updates the stored project")
            check(SettingsDatabase.project(id: id)?.appCategories == ["Games"], "updated app category selection is read back from SQLite")
            check(SettingsDatabase.updateProjectCategories(projectID: id, categories: []), "empty app category selection can be saved (none selected)")
            check(SettingsDatabase.project(id: id)?.appCategories.isEmpty == true, "none selected is persisted as an empty category list in SQLite")
            _ = SettingsDatabase.updateProjectCategories(projectID: id, categories: ["Education"])
            _ = try? ProjectFileStore.saveProject(folder: categoryRoot, name: "CategoryDemo", bundleID: "com.example.CategoryDemo", version: "1.0")
            check(SettingsDatabase.project(id: id)?.appCategories == ["Education"], "saving project files preserves the saved app category selection")
        }
        var categoryDraft = ProjectDraft(name: "CategoryDemo", organization: "com.example", minimum: "18.0", devices: .universal, destinationPath: categoryRoot.path)
        categoryDraft.appCategories = ["Productivity", "Utilities"]
        if let data = try? categoryDraft.encoded(), let decoded = try? ProjectDraft.decode(data) {
            check(decoded.appCategories == ["Productivity", "Utilities"], "app categories round-trip in the .iosproject draft")
            categoryDraft.appCategories = []
            if let emptyData = try? categoryDraft.encoded(), let decodedEmpty = try? ProjectDraft.decode(emptyData) {
                check(decodedEmpty.appCategories == [], "none selected app categories round-trip as an empty list in the .iosproject draft")
            } else {
                check(false, "empty app categories draft encodes/decodes")
            }
        } else {
            check(false, "app categories draft encodes/decodes")
        }
    }

}

func testautomationPlanApprovalHooksSlashCommandsUsageInstructions() async {
    // MARK: Automation — plan approval, hooks, slash commands, usage, instructions
    do {
        // Plan approval setting
        SettingsDatabase.remove(forKey: "agent.planApproval.v1")
        check(SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true), "plan approval defaults to on")
        SettingsDatabase.set(false, forKey: "agent.planApproval.v1")
        check(!SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true), "plan approval toggle persists off in SQLite")
        SettingsDatabase.set(true, forKey: "agent.planApproval.v1")

        // Hooks model and matching
        let hook = AgentHook(name: "test", event: .preToolUse, toolMatch: "write*,delete_path,terminal", command: "echo ok")
        check(hook.matches(toolName: "write_file") && hook.matches(toolName: "delete_path") && hook.matches(toolName: "terminal_control"), "hook matcher supports wildcard and comma-separated tool names")
        check(!hook.matches(toolName: "read_file"), "hook matcher ignores non-matching tools")
        let anyHook = AgentHook(name: "any", event: .postToolUse, toolMatch: "", command: "echo ok")
        check(anyHook.matches(toolName: "read_file") && anyHook.event == .postToolUse, "empty hook matcher matches every tool")
        check(AgentHooksStore.presets.count >= 4 && AgentHooksStore.presets.contains(where: { $0.name.contains("swift-format") }), "hook presets include Swift formatting and safety presets")
        check(AgentHooksStore.pathArgument(from: "{\"path\":\"App/ContentView.swift\"}") == "App/ContentView.swift" && AgentHooksStore.pathArgument(from: "{\"file_path\":\"Views/A.swift\"}") == "Views/A.swift", "hook path argument extracts workspace paths")
        let savedHooks = AgentHooksStore.load()
        AgentHooksStore.save([hook])
        check(AgentHooksStore.load() == [hook], "hooks are saved to and loaded from SQLite")
        AgentHooksStore.save(savedHooks)

        let hookOutcome = await AgentHookRunner.run(hook: AgentHook(name: "echo", event: .postToolUse, toolMatch: "write_file", command: "echo hook-ok; echo \"tool=$IOSBA_TOOL_NAME path=$IOSBA_TOOL_PATH\""), context: .init(event: .postToolUse, toolName: "write_file", toolArguments: "{\"path\":\"App/ContentView.swift\"}", projectFolder: nil, projectName: "HookDemo", toolResultText: "done"))
        check(hookOutcome.exitCode == 0 && !hookOutcome.timedOut && hookOutcome.stdout.contains("hook-ok") && hookOutcome.stdout.contains("tool=write_file") && hookOutcome.stdout.contains("path=App/ContentView.swift"), "PostToolUse hook runs shell command with tool environment variables")
        let blockOutcome = await AgentHookRunner.run(hook: AgentHook(name: "block", event: .preToolUse, toolMatch: "terminal", command: "echo blocked-by-hook >&2; exit 2"), context: .init(event: .preToolUse, toolName: "terminal", toolArguments: "{\"command\":\"rm -rf /\"}", projectFolder: nil, projectName: "HookDemo"))
        check(blockOutcome.blocked && blockOutcome.message.contains("blocked-by-hook"), "PreToolUse hook exit code 2 blocks a tool and returns stderr")
        let preHooks = await AgentHookRunner.runHooks(event: .preToolUse, toolName: "read_file", toolArguments: "{}", projectFolder: nil, projectName: "HookDemo", hooks: [AgentHook(name: "only-write", event: .preToolUse, toolMatch: "write_file", command: "exit 2", enabled: true)])
        check(preHooks.isEmpty, "hooks only run when event and tool matcher match")

        // Slash commands
        check(AgentSlashCommandStore.defaults.contains(where: { $0.name == "review" }) && AgentSlashCommandStore.defaults.contains(where: { $0.name == "tests" }), "built-in slash commands include /review and /tests")
        let reviewExpansion = AgentSlashCommandStore.expand("/review focus on dark mode", commands: AgentSlashCommandStore.defaults)
        check(reviewExpansion.command?.name == "review" && reviewExpansion.arguments == "focus on dark mode" && reviewExpansion.expandedPrompt.contains("focus on dark mode") && !reviewExpansion.expandedPrompt.hasPrefix("/review"), "slash command first token expands template and substitutes $ARGUMENTS")
        let plainExpansion = AgentSlashCommandStore.expand("Add a bar chart screen", commands: AgentSlashCommandStore.defaults)
        check(plainExpansion.command == nil && plainExpansion.expandedPrompt == "Add a bar chart screen", "normal prompts are unchanged by slash commands")
        let skillExpansion = AgentSlashCommandStore.expand("Keep existing screens and mention /swiftdata-persistence", commands: AgentSlashCommandStore.defaults)
        check(skillExpansion.command == nil && skillExpansion.expandedPrompt.contains("/swiftdata-persistence"), "mid-prompt skill mentions are not treated as slash commands")
        let customCommand = AgentSlashCommand(name: "ship", description: "Ship prompt", template: "Prepare the app for release. Focus: $ARGUMENTS")
        let customExpansion = AgentSlashCommandStore.expand("/ship screenshots", commands: [customCommand])
        check(customExpansion.command?.name == "ship" && customExpansion.expandedPrompt == "Prepare the app for release. Focus: screenshots", "custom slash commands expand with arguments")
        let appendExpansion = AgentSlashCommandStore.expand("/ship polish keywords", commands: [AgentSlashCommand(name: "ship", description: "", template: "Prepare release.")])
        check(appendExpansion.expandedPrompt.contains("Prepare release.") && appendExpansion.expandedPrompt.contains("polish keywords"), "slash command without $ARGUMENTS appends arguments")
        let savedCommands = AgentSlashCommandStore.load()
        AgentSlashCommandStore.save(AgentSlashCommandStore.defaults + [customCommand])
        check(AgentSlashCommandStore.load().contains(where: { $0.name == "ship" }), "custom slash commands are saved to and loaded from SQLite")
        AgentSlashCommandStore.save(savedCommands)
        check(AgentSlashCommandStore.normalizedName(" /My Command! ") == "my-command" && AgentSlashCommandStore.isValidName("my-command"), "slash command names normalize to lowercase hyphenated slugs")

        // Usage extraction, costs, context, per-project totals
        let openAIJSON = Data("{\"usage\":{\"prompt_tokens\":120,\"completion_tokens\":45,\"total_tokens\":165}}".utf8)
        let anthropicJSON = Data("{\"usage\":{\"input_tokens\":80,\"output_tokens\":25}}".utf8)
        let googleJSON = Data("{\"usageMetadata\":{\"promptTokenCount\":300,\"candidatesTokenCount\":70}}".utf8)
        check(AgentUsageStore.extractUsage(from: openAIJSON)?.input == 120 && AgentUsageStore.extractUsage(from: openAIJSON)?.output == 45, "OpenAI usage tokens are extracted from API responses")
        check(AgentUsageStore.extractUsage(from: anthropicJSON)?.input == 80 && AgentUsageStore.extractUsage(from: anthropicJSON)?.output == 25, "Anthropic usage tokens are extracted from API responses")
        check(AgentUsageStore.extractUsage(from: googleJSON)?.input == 300 && AgentUsageStore.extractUsage(from: googleJSON)?.output == 70, "Google usage tokens are extracted from API responses")
        check(AgentUsageStore.extractUsage(from: Data("{\"ok\":true}".utf8)) == nil, "missing usage returns nil rather than guessing")
        check(AgentUsageStore.contextWindow(provider: "Claude", model: "claude-sonnet-4") == 200_000 && AgentUsageStore.contextWindow(provider: "OpenAI", model: "gpt-4o") == 128_000 && AgentUsageStore.contextWindow(provider: "Google", model: "gemini-2.5-pro") == 1_000_000, "context window estimates cover Claude, OpenAI and Google models")
        check(AgentUsageStore.price(provider: "OpenAI", model: "gpt-4o") != nil && AgentUsageStore.price(provider: "OpenRouter", model: "some/model:free")?.input == 0, "usage cost estimator prices known models and free models")
        AgentUsageStore.reset()
        AgentUsageStore.setActiveProject("UsageDemo")
        AgentUsageStore.record(provider: "OpenAI", model: "gpt-4o", inputTokens: 1000, outputTokens: 500)
        AgentUsageStore.record(provider: "OpenAI", model: "gpt-4o", inputTokens: 2000, outputTokens: 1000)
        AgentUsageStore.clearActiveProject()
        AgentUsageStore.record(provider: "Claude", model: "claude-sonnet-4", inputTokens: 400, outputTokens: 100, project: "OtherApp")
        let usageRecords = AgentUsageStore.load()
        let usageTotals = AgentUsageStore.totals(usageRecords)
        check(usageRecords.count == 3 && usageTotals.inputTokens == 3400 && usageTotals.outputTokens == 1600 && usageTotals.totalTokens == 5000, "usage totals accumulate input and output tokens")
        check(usageRecords.contains(where: { $0.project == "UsageDemo" }) && usageRecords.contains(where: { $0.project == "OtherApp" }), "usage records keep the active project name")
        let demoUsage = SettingsDatabase.projectUsage(project: "UsageDemo")
        check(demoUsage?.requests == 2 && demoUsage?.inputTokens == 3000 && demoUsage?.outputTokens == 1500 && demoUsage?.totalTokens == 4500, "total tokens used per project are saved in the SQLite project_usage table")
        let demoUsageCost = demoUsage?.costUSD ?? 0
        check(demoUsageCost > 0, "per-project usage saves estimated cost in SQLite")
        let allProjectUsage = SettingsDatabase.allProjectUsage()
        check(allProjectUsage.count == 2 && allProjectUsage.first?.project == "UsageDemo", "project_usage returns totals per project ordered by total tokens")
        AgentUsageStore.record(provider: "OpenAI", model: "gpt-4o", inputTokens: 100, outputTokens: 50, project: "UsageDemo")
        check(SettingsDatabase.projectUsage(project: "UsageDemo")?.totalTokens == 4650, "new requests add to the saved per-project token total in SQLite")
        AgentUsageStore.reset()
        check(AgentUsageStore.load().isEmpty && SettingsDatabase.allProjectUsage().isEmpty, "reset clears usage records and saved per-project token totals")

        // Project instruction files
        let instructionRoot = fm.temporaryDirectory.appendingPathComponent("iosba-instructions-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: instructionRoot.appendingPathComponent("App/Features"), withIntermediateDirectories: true)
        try! fm.createDirectory(at: instructionRoot.appendingPathComponent(".build"), withIntermediateDirectories: true)
        try! "# Agents rules\nUse @Observable for stores and keep the About screen.".write(to: instructionRoot.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try! "Nested feature rule: keep offline first.".write(to: instructionRoot.appendingPathComponent("App/Features/CLAUDE.md"), atomically: true, encoding: .utf8)
        try! "Cursor rule: no third party SDKs.".write(to: instructionRoot.appendingPathComponent(".cursorrules"), atomically: true, encoding: .utf8)
        try! "IGNORED build instruction".write(to: instructionRoot.appendingPathComponent(".build/AGENTS.md"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: instructionRoot) }
        let loadedInstructions = ProjectInstructionStore.load(folder: instructionRoot)
        check(loadedInstructions.fileList.contains("AGENTS.md") && loadedInstructions.fileList.contains(".cursorrules") && loadedInstructions.fileList.contains("App/Features/CLAUDE.md"), "project instruction loader finds AGENTS.md, CLAUDE.md, nested and .cursorrules files")
        check(!loadedInstructions.fileList.contains(".build/AGENTS.md") && !loadedInstructions.promptSection().contains("IGNORED build instruction"), "project instruction loader skips build folders")
        check(loadedInstructions.promptSection().contains("Use @Observable for stores") && loadedInstructions.promptSection().contains("Nested feature rule"), "project instructions are injected into the prompt section")
        let hugeRoot = fm.temporaryDirectory.appendingPathComponent("iosba-hugeinstr-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: hugeRoot, withIntermediateDirectories: true)
        try! String(repeating: "A", count: 20_000).write(to: hugeRoot.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: hugeRoot) }
        let truncatedInstructions = ProjectInstructionStore.load(folder: hugeRoot)
        check(truncatedInstructions.truncated && truncatedInstructions.totalChars == ProjectInstructionStore.maxFileChars && truncatedInstructions.files.first?.truncated == true, "project instruction files are capped at 12,000 characters")
    }

}

func testcleanup() async {
    // MARK: cleanup
    AIProfileStore.reset()
    ModelCatalogCache.resetAll()
    for raw in AIProviderKind.allCases.map(\.rawValue) { AITokenStore.delete(account: raw) }
    try? fm.removeItem(at: SkillsStore().directory)
    SettingsDatabase.resetAll()
    SettingsDatabase.destroyFile()

    if failures > 0 {
        print("\n\(failures) test(s) failed")
        exit(1)
    }
}

func testpermissionRulesAutoMode() async {
    // MARK: Permission rules & auto mode
    AgentPermissionRules.reset()
    check(AgentPermissionRule.globMatch(pattern: "rm -rf*", text: "rm -rf /tmp/foo") && !AgentPermissionRule.globMatch(pattern: "rm -rf*", text: "rm -f foo"), "permission rule wildcard matching uses anchored glob semantics")
    let denyRm = AgentPermissionRule(name: "No rm", effect: .deny, scope: .shell, pattern: "rm -rf*")
    let allowStatus = AgentPermissionRule(name: "Git status", effect: .allow, scope: .shell, pattern: "git status*")
    let askPush = AgentPermissionRule(name: "Ask push", effect: .ask, scope: .shell, pattern: "git push*")
    AgentPermissionRules.save([denyRm, allowStatus, askPush])
    check(AgentPermissionRules.load().count == 3, "permission rules persist in SQLite settings")
    if case .deny(let name) = AgentPermissionRules.evaluate(scope: .shell, action: "rm -rf build", target: "rm -rf build") { check(name == "No rm", "deny permission rule blocks matching shell command") } else { check(false, "deny permission rule should block rm -rf") }
    if case .allow(let name) = AgentPermissionRules.evaluate(scope: .shell, action: "git status", target: "git status") { check(name == "Git status", "allow permission rule runs matching command without asking") } else { check(false, "allow permission rule should allow git status") }
    if case .ask(let name) = AgentPermissionRules.evaluate(scope: .shell, action: "git push origin main", target: "git push origin main") { check(name == "Ask push", "ask permission rule forces a prompt") } else { check(false, "ask permission rule should ask for git push") }
    check(AgentPermissionRules.evaluate(toolName: "write_file", arguments: ["path": "App/Thing.swift"]).isAllowed == false, "auto mode off leaves ordinary workspace writes in the normal approval flow")
    AgentPermissionRules.autoMode = true
    if case .allow(let name) = AgentPermissionRules.evaluate(scope: .writeEdit, action: "write_file", target: "App/Thing.swift") { check(name == nil, "auto mode allows ordinary in-project workspace writes without a rule") } else { check(false, "auto mode should auto-allow ordinary write_file") }
    if case .ask = AgentPermissionRules.evaluate(scope: .writeEdit, action: "delete_path", target: "App/Thing.swift") { check(true, "auto mode still asks for delete_path") } else { check(false, "auto mode should ask for delete_path") }
    if case .ask = AgentPermissionRules.evaluate(scope: .writeEdit, action: "write_file", target: ".env") { check(true, "auto mode still asks for secret .env paths") } else { check(false, "auto mode should ask for .env writes") }
    if case .ask = AgentPermissionRules.evaluate(scope: .shell, action: "xcodebuild archive", target: "xcodebuild archive") { check(true, "auto mode still asks for non-read-only shell commands when not allowed") } else { check(false, "auto mode should ask for risky shell commands") }
    if case .deny = AgentPermissionRules.evaluate(scope: .shell, action: "rm -rf build", target: "rm -rf build") { check(true, "explicit deny rule wins even in auto mode") } else { check(false, "explicit deny should win under auto mode") }
    check(AgentPermissionRules.evaluate(scope: .path, action: "read_file", target: "App/Thing.swift").isAllowed, "auto mode allows read-only path operations")
    if case .ask = AgentPermissionRules.evaluate(toolName: "mcp__github__delete_repo", arguments: ["repo": "demo"], isMCPTool: true) { check(true, "auto mode still asks for MCP tools unless a rule allows them") } else { check(false, "auto mode should not auto-allow MCP tools") }
    if case .deny = AgentPermissionRules.evaluate(scope: .web, action: "web_fetch", target: "https://example.com") { check(false, "no deny web rule exists") } else { check(true, "web scope evaluates through permission rules") }
    AgentPermissionRules.reset()

}

func testfallbackModelProviderChain() async {
    // MARK: Fallback model/provider chain
    AIFallbackChainStore.reset()
    AIProfileStore.reset()
    let fallbackPrimary = AIProfile(provider: .custom, baseURL: "http://primary.test/v1", model: "primary-model")
    let fallbackSecondary = AIProfile(provider: .custom, baseURL: "http://fallback.test/v1", model: "fallback-model")
    let fallbackThird = AIProfile(provider: .custom, baseURL: "http://third.test/v1", model: "third-model")
    let seededProfiles = [fallbackPrimary, fallbackSecondary, fallbackThird]
    if let data = try? JSONEncoder().encode(seededProfiles) { SettingsDatabase.set(data, forKey: AIProfileStore.storageKey) }
    AIFallbackChainStore.add(fallbackSecondary)
    AIFallbackChainStore.add(fallbackThird)
    AIFallbackChainStore.add(fallbackSecondary)
    check(AIFallbackChainStore.profiles().map(\.model) == ["fallback-model", "third-model"], "fallback chain preserves order and drops duplicates")
    AIFallbackChainStore.move(from: 1, to: 0)
    check(AIFallbackChainStore.profiles().map(\.model) == ["third-model", "fallback-model"], "fallback chain reorders saved profiles")
    AIFallbackChainStore.reset()
    let timeoutInfo = RequestTimeoutInfo(provider: "custom", model: "primary-model", seconds: 180)
    check(AIFallbackPolicy.isEligible(AgentError.timeout(timeoutInfo)), "fallback policy treats timeouts as eligible")
    let rateError = ProviderHTTPError(status: 429, message: "Rate limit", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: true, errorType: nil, providerCode: nil, bodyText: "rate limit")
    check(AIFallbackPolicy.isEligible(AgentError.providerHTTP(rateError)), "fallback policy treats rate limits and API errors as eligible")
    let contextError = ProviderHTTPError(status: 400, message: "context length exceeded", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "maximum context length")
    check(AIFallbackPolicy.isEligible(AgentError.providerHTTP(contextError)) && AIFallbackPolicy.reason(for: AgentError.providerHTTP(contextError)).contains("context overflow"), "fallback policy detects context overflow")
    check(!AIFallbackPolicy.isEligible(AgentError.invalidPrompt("too short")) && !AIFallbackPolicy.isEligible(CancellationError()), "fallback policy ignores invalid prompts and cancellation")
    AITokenStore.saveToken("synthetic-fallback-primary", provider: .custom, baseURL: "http://primary.test/v1")
    AITokenStore.saveToken("synthetic-fallback-second", provider: .custom, baseURL: "http://fallback.test/v1")
    AIFallbackChainStore.add(fallbackSecondary)
    final class FallbackLogBox: @unchecked Sendable { var lines: [String] = [] }
    let fallbackLogs = FallbackLogBox()
    let fallbackCounter = RequestCounter()
    MockURLProtocol.handler = { request in
        fallbackCounter.value += 1
        let host = request.url?.host ?? ""
        if host == "primary.test" {
            let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, Data("{\"error\":{\"message\":\"Rate limit exceeded\"}}".utf8))
        }
        let body = "{\"choices\":[{\"message\":{\"content\":\"fallback answer\"}}],\"usage\":{\"prompt_tokens\":10,\"completion_tokens\":5,\"total_tokens\":15}}"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
    do {
        let fallbackClient = AgentClient(session: mockSession(), onFallback: { line in fallbackLogs.lines.append(line) })
        let answer = try await fallbackClient.complete(messages: [AgentMessage(role: .user, content: "hello")], settings: fallbackPrimary.settings, token: fallbackPrimary.token)
        check(answer == "fallback answer", "AgentClient retries with the fallback profile after a primary 429 response")
        check(fallbackLogs.lines.contains { $0.contains("Fallback model: switching from") && $0.contains("fallback-model") && $0.contains("HTTP 429") }, "fallback switch writes a visible log line with provider and reason")
        _ = try await fallbackClient.complete(messages: [AgentMessage(role: .user, content: "again")], settings: fallbackPrimary.settings, token: fallbackPrimary.token)
        check(fallbackCounter.value == 3, "a client stays on the working fallback for the rest of the run instead of retrying the failed primary")
    } catch {
        check(false, "fallback mock failed: \(error.localizedDescription)")
    }
    MockURLProtocol.handler = nil
    AITokenStore.deleteToken(provider: .custom, baseURL: "http://primary.test/v1")
    AITokenStore.deleteToken(provider: .custom, baseURL: "http://fallback.test/v1")
    AIFallbackChainStore.reset()
    AIProfileStore.reset()
    AgentUsageStore.reset()

}
