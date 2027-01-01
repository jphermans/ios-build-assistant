import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testunittestsupportOptionalSwiftTestingTargetSimulatorRunner() async {
    // MARK: UnitTestSupport (optional Swift Testing target + simulator runner)
    do {
        let baseYML = """
        name: Demo
        options:
          deploymentTarget:
            iOS: "18.0"
        targets:
          Demo:
            type: application
            platform: iOS
            sources:
              - Demo
            settings:
              base:
                PRODUCT_BUNDLE_IDENTIFIER: com.example.Demo
                MARKETING_VERSION: 0.1.0
                TARGETED_DEVICE_FAMILY: "1,2"
            scheme: {}
        """
        let withTests = UnitTestSupport.addingTestTarget(toProjectYML: baseYML, appName: "Demo", bundleID: "com.example.Demo", version: "0.1.0", devicesFamily: "1,2")
        check(UnitTestSupport.hasUnitTestTarget(inProjectYML: withTests), "project.yml generation with includeTests adds a bundle.unit-test target")
        check(withTests.contains("  DemoTests:") && withTests.contains("- target: Demo"), "unit-test target depends on the main app target")
        check(withTests.range(of: #"scheme:\s*\n\s*testTargets:\s*\n\s*- DemoTests"#, options: .regularExpression) != nil, "app scheme test action references the DemoTests target")
        check(withTests.contains("PRODUCT_BUNDLE_IDENTIFIER: com.example.Demo.tests") && withTests.contains("PRODUCT_NAME: DemoTests"), "unit-test target settings carry a test bundle identifier and product name")
        check(UnitTestSupport.addingTestTarget(toProjectYML: withTests, appName: "Demo", bundleID: "com.example.Demo", version: "0.1.0", devicesFamily: "1,2") == withTests, "adding the unit-test target is idempotent")
        check(!UnitTestSupport.hasUnitTestTarget(inProjectYML: baseYML), "plain starter project.yml has no unit-test target by default")
        check(UnitTestSupport.appSchemeBlock(includeTests: false, testTargetName: "DemoTests").contains("scheme: {}"), "plain starter app scheme stays compact when tests are off")
        check(UnitTestSupport.appSchemeBlock(includeTests: true, testTargetName: "DemoTests").contains("- DemoTests"), "scheme block lists the unit-test target when tests are on")
        let starter = UnitTestSupport.starterTestFile(appName: "Demo")
        check(starter.contains("import Testing") && starter.contains("@testable import Demo") && starter.contains("@Suite") && starter.contains("@Test") && starter.contains("#expect("), "starter test file uses Swift Testing with @testable import")
        check(starter.range(of: #"@main\b"#, options: .regularExpression) == nil, "starter test file has no @main entry point")

        check(UnitTestSupport.testPathValidationError("DemoTests/ModelTests.swift", appName: "Demo") == nil, "test path validation allows DemoTests/*.swift")
        check(UnitTestSupport.testPathValidationError("DemoTests/Stores/StoreTests.swift", appName: "Demo") == nil, "test path validation allows a subfolder inside DemoTests/")
        for bad in ["DemoTests/../App/ContentView.swift", "DemoTests/../../evil.swift", "/DemoTests/ModelTests.swift", "OtherTests/ModelTests.swift", "Demo/ModelTests.swift", "DemoTests/ModelTests.txt", "DemoTests\\ModelTests.swift"] {
            check(UnitTestSupport.testPathValidationError(bad, appName: "Demo") != nil, "test path validation rejects unsafe/outside test path: \(bad)")
        }
        check(UnitTestSupport.testSourceValidationError("@Test func t() { #expect(true) }", path: "DemoTests/T.swift") == nil, "test source validation accepts Swift Testing code")
        check(UnitTestSupport.testSourceValidationError("@main struct Evil {}\n@Test func t() {}", path: "DemoTests/T.swift") != nil, "test source validation rejects @main inside test files")
        let projectURL = URL(fileURLWithPath: "/tmp/Demo.xcodeproj")
        let args = UnitTestSupport.testCommandArguments(project: projectURL, scheme: "Demo", simulatorUDID: "SIM-UDID")
        check(args.contains("test") && args.contains("-project") && args.contains("/tmp/Demo.xcodeproj") && args.contains("-scheme") && args.contains("Demo") && args.contains("CODE_SIGNING_ALLOWED=NO"), "xcodebuild test arguments include project, scheme and signing flag")
        check(args.contains("platform=iOS Simulator,id=SIM-UDID"), "xcodebuild test arguments target the chosen iOS Simulator UDID")

        let swiftTestingMix = """
        ◇ Test run started.
        ◇ Test add() started.
        ✔ Test add() passed after 0.001 seconds.
        ✘ Test subtract() failed after 0.002 seconds with 1 issue.
        ✘ Test run with 2 tests in 1 suite failed after 0.010 seconds with 1 issue.
        """
        let mixed = UnitTestSupport.parseTestResults(from: swiftTestingMix)
        check(mixed.total == 2 && mixed.passed == 1 && mixed.failed == 1 && mixed.failures.first?.name.contains("subtract") == true, "Swift Testing parser counts ✔ passed and ✘ failed tests without double-counting run summaries")
        check(mixed.summaryText == "1 of 2 tests failed" && !mixed.allPassed, "Swift Testing parser reports mixed failure summary")
        let allPass = UnitTestSupport.parseTestResults(from: "◇ Test run started.\n✔ Test a() passed after 0.001 seconds.\n✔ Test b() passed after 0.002 seconds.\n✔ Test run with 2 tests in 1 suite passed after 0.010 seconds.\n")
        check(allPass.total == 2 && allPass.passed == 2 && allPass.failed == 0 && allPass.allPassed && allPass.summaryText == "All 2 tests passed", "Swift Testing parser reports all tests passed")
        let xctest = "Test Case '-[DemoTests.ModelTests testAdd]' passed (0.001 seconds).\nTest Case '-[DemoTests.ModelTests testAndStore]' failed (0.002 seconds).\nExecuted 2 tests, with 1 failure (0 unexpected) in 0.003 (0.003) seconds\n"
        let classic = UnitTestSupport.parseTestResults(from: xctest)
        check(classic.total == 2 && classic.passed == 1 && classic.failed == 1 && !classic.allPassed, "XCTest Test Case parser counts passed and failed tests")
        let onlySummary = UnitTestSupport.parseTestResults(from: "✔ Test run with 3 tests in 2 suites passed after 0.010 seconds.\n")
        check(onlySummary.total == 3 && onlySummary.passed == 3 && onlySummary.failed == 0, "Swift Testing run summary is used when individual test lines are absent")
        let excerpt = UnitTestSupport.failureExcerpt(from: swiftTestingMix)
        check(!excerpt.isEmpty && excerpt.contains("subtract"), "test failure excerpt includes failing test names for Fix Failing Tests with AI")
        check(UnitTestSupport.parseTestResults(from: "no tests here").summaryText == "No tests ran", "empty xcodebuild test output reports no tests ran")

        let testsRoot = fm.temporaryDirectory.appendingPathComponent("iosba-unit-tests-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: testsRoot.appendingPathComponent("UnitDemoTests"), withIntermediateDirectories: true)
        try? starter.write(to: testsRoot.appendingPathComponent("UnitDemoTests/UnitDemoTests.swift"), atomically: true, encoding: .utf8)
        try? withTests.write(to: testsRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        check(UnitTestSupport.hasTestTarget(in: testsRoot), "test target detection finds the bundle.unit-test target / Swift test files")
        try? fm.removeItem(at: testsRoot)
    }

}

func testphase1WorkspaceToolsSafeFileFolderAccessWithApprovalBackup() async {
    // MARK: Phase 1 workspace tools (safe file/folder access with approval + backups)
    do {
        let ws = fm.temporaryDirectory.appendingPathComponent("iosba-workspace-tools-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: ws.appendingPathComponent("Docs"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: ws) }
        try "hello world\nsecond line\n".write(to: ws.appendingPathComponent("Docs/notes.txt"), atomically: true, encoding: .utf8)
        try "delete me\n".write(to: ws.appendingPathComponent("Docs/delete-me.txt"), atomically: true, encoding: .utf8)
        try "move me\n".write(to: ws.appendingPathComponent("Docs/move-me.txt"), atomically: true, encoding: .utf8)

        let readSession = AgentWorkspaceSession(rootURL: ws)
        let listed = await readSession.execute(AgentToolCall(id: "1", name: "list_directory", arguments: "{\"path\":\".\"}"))
        check(!listed.isError && listed.text.contains("Docs/"), "workspace list_directory lists folders inside the workspace root")
        let readResult = await readSession.execute(AgentToolCall(id: "2", name: "read_file", arguments: "{\"path\":\"Docs/notes.txt\"}"))
        check(!readResult.isError && readResult.text.contains("hello world") && readResult.text.contains("1|hello world"), "workspace read_file returns line-numbered UTF-8 content")
        let searchResult = await readSession.execute(AgentToolCall(id: "3", name: "search_files", arguments: "{\"query\":\"second line\"}"))
        check(!searchResult.isError && searchResult.text.contains("Docs/notes.txt:2:"), "workspace search_files finds text with relative path and line number")

        let traversal = await readSession.execute(AgentToolCall(id: "4", name: "read_file", arguments: "{\"path\":\"../outside.txt\"}"))
        check(traversal.isError, "workspace tools reject ../ path traversal")
        let outsideDir = fm.temporaryDirectory.appendingPathComponent("iosba-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outsideDir) }
        try "outside secret".write(to: outsideDir.appendingPathComponent("secret.txt"), atomically: true, encoding: .utf8)
        let absoluteOutside = await readSession.execute(AgentToolCall(id: "5", name: "read_file", arguments: "{\"path\":\"\(outsideDir.path)/secret.txt\"}"))
        check(absoluteOutside.isError, "workspace tools reject absolute paths outside the workspace")
        let link = ws.appendingPathComponent("escape")
        try? fm.createSymbolicLink(at: link, withDestinationURL: outsideDir)
        let symlinkEscape = await readSession.execute(AgentToolCall(id: "6", name: "read_file", arguments: "{\"path\":\"escape/secret.txt\"}"))
        check(symlinkEscape.isError, "workspace tools reject symlink escapes outside the workspace")
        let protectedRead = await readSession.execute(AgentToolCall(id: "7", name: "read_file", arguments: "{\"path\":\"settings.sqlite3\"}"))
        check(protectedRead.isError && protectedRead.text.lowercased().contains("blocked"), "workspace tools block settings.sqlite3 credential storage")

        let deniedWrite = await readSession.execute(AgentToolCall(id: "8", name: "write_file", arguments: "{\"path\":\"AgentDocs/new.txt\",\"content\":\"new\"}"))
        check(deniedWrite.isError && !fm.fileExists(atPath: ws.appendingPathComponent("AgentDocs/new.txt").path), "workspace write_file is denied when no approval is provided")
        let createdFolder = await readSession.execute(AgentToolCall(id: "9", name: "create_folder", arguments: "{\"path\":\"AgentDocs\"}"))
        check(createdFolder.isError && !fm.fileExists(atPath: ws.appendingPathComponent("AgentDocs").path), "workspace create_folder requires approval")

        let allowSession = AgentWorkspaceSession(rootURL: ws, approval: { _ in .allowOnce })
        let folderCreated = await allowSession.execute(AgentToolCall(id: "10", name: "create_folder", arguments: "{\"path\":\"AgentDocs\"}"))
        check(!folderCreated.isError && fm.fileExists(atPath: ws.appendingPathComponent("AgentDocs").path), "workspace create_folder creates an approved folder")
        let createdFile = await allowSession.execute(AgentToolCall(id: "11", name: "write_file", arguments: "{\"path\":\"AgentDocs/new.txt\",\"content\":\"new file\\n\"}"))
        check(!createdFile.isError && (try? String(contentsOf: ws.appendingPathComponent("AgentDocs/new.txt"), encoding: .utf8)) == "new file\n", "workspace write_file creates an approved file")
        try? await Task.sleep(nanoseconds: 20_000_000)
        let overwriteSession = AgentWorkspaceSession(rootURL: ws, approval: { _ in .allowOnce })
        let overwritten = await overwriteSession.execute(AgentToolCall(id: "12", name: "write_file", arguments: "{\"path\":\"Docs/notes.txt\",\"content\":\"changed\\n\"}"))
        check(!overwritten.isError && (try? String(contentsOf: ws.appendingPathComponent("Docs/notes.txt"), encoding: .utf8)) == "changed\n", "workspace write_file overwrites an existing approved file")
        if let backup = ProjectBackupStore.latestBackup(forProjectFolder: overwriteSession.rootURL) {
            check(backup.manifest.overwrittenFiles.contains("Docs/notes.txt") && backup.manifest.summary == "AI workspace tools", "workspace tool changes create a ProjectBackupStore snapshot with manifest")
            let reverted = try ProjectBackupStore.revertLatest(projectFolder: overwriteSession.rootURL)
            check(reverted.restoredFiles.contains("Docs/notes.txt") && (try? String(contentsOf: ws.appendingPathComponent("Docs/notes.txt"), encoding: .utf8)) == "hello world\nsecond line\n", "revert restores a file overwritten by workspace tools")
        } else {
            check(false, "workspace overwrite should create a backup manifest")
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        let createRevertSession = AgentWorkspaceSession(rootURL: ws, approval: { _ in .allowOnce })
        let newCreated = await createRevertSession.execute(AgentToolCall(id: "13", name: "write_file", arguments: "{\"path\":\"AgentDocs/revert-me.txt\",\"content\":\"temporary\\n\"}"))
        check(!newCreated.isError && fm.fileExists(atPath: ws.appendingPathComponent("AgentDocs/revert-me.txt").path), "workspace write_file creates new files")
        if let _ = ProjectBackupStore.latestBackup(forProjectFolder: createRevertSession.rootURL) {
            _ = try ProjectBackupStore.revertLatest(projectFolder: createRevertSession.rootURL)
            check(!fm.fileExists(atPath: ws.appendingPathComponent("AgentDocs/revert-me.txt").path), "revert removes files created by workspace tools")
        } else {
            check(false, "workspace new file should create a backup manifest")
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        let deleteSession = AgentWorkspaceSession(rootURL: ws, approval: { _ in .allowOnce })
        let deleted = await deleteSession.execute(AgentToolCall(id: "14", name: "delete_path", arguments: "{\"path\":\"Docs/delete-me.txt\"}"))
        check(!deleted.isError && !fm.fileExists(atPath: ws.appendingPathComponent("Docs/delete-me.txt").path), "workspace delete_path deletes an approved file")
        if ProjectBackupStore.latestBackup(forProjectFolder: deleteSession.rootURL) != nil {
            _ = try ProjectBackupStore.revertLatest(projectFolder: deleteSession.rootURL)
            check((try? String(contentsOf: ws.appendingPathComponent("Docs/delete-me.txt"), encoding: .utf8)) == "delete me\n", "revert restores a file deleted by workspace tools")
        } else {
            check(false, "workspace delete should create a backup manifest")
        }
        try? await Task.sleep(nanoseconds: 20_000_000)
        let moveSession = AgentWorkspaceSession(rootURL: ws, approval: { _ in .allowOnce })
        let moved = await moveSession.execute(AgentToolCall(id: "15", name: "move_path", arguments: "{\"path\":\"Docs/move-me.txt\",\"destination\":\"Docs/moved.txt\"}"))
        check(!moved.isError && !fm.fileExists(atPath: ws.appendingPathComponent("Docs/move-me.txt").path) && fm.fileExists(atPath: ws.appendingPathComponent("Docs/moved.txt").path), "workspace move_path moves an approved file")
        if ProjectBackupStore.latestBackup(forProjectFolder: moveSession.rootURL) != nil {
            _ = try ProjectBackupStore.revertLatest(projectFolder: moveSession.rootURL)
            check(fm.fileExists(atPath: ws.appendingPathComponent("Docs/move-me.txt").path) && !fm.fileExists(atPath: ws.appendingPathComponent("Docs/moved.txt").path), "revert restores a moved file and removes its destination")
        } else {
            check(false, "workspace move should create a backup manifest")
        }
        let alwaysWS = fm.temporaryDirectory.appendingPathComponent("iosba-workspace-always-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: alwaysWS, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: alwaysWS) }
        let alwaysSession = AgentWorkspaceSession(rootURL: alwaysWS, approval: { _ in .allowAlwaysInProject })
        let firstAlways = await alwaysSession.execute(AgentToolCall(id: "16", name: "write_file", arguments: "{\"path\":\"a.txt\",\"content\":\"a\"}"))
        check(!firstAlways.isError && fm.fileExists(atPath: alwaysWS.appendingPathComponent("a.txt").path), "allowAlwaysInProject allows the first write")
        let secondAlwaysResult = await AgentWorkspaceSession(rootURL: alwaysWS).execute(AgentToolCall(id: "17", name: "write_file", arguments: "{\"path\":\"b.txt\",\"content\":\"b\"}"))
        check(!secondAlwaysResult.isError && fm.fileExists(atPath: alwaysWS.appendingPathComponent("b.txt").path), "always-allow persists per workspace in the settings database")
    } catch {
        check(false, "workspace tools test fixture error: \(error)")
    }

}

func testproviderToolCallingAdapters() async {
    // MARK: Provider tool-calling adapters
    do {
        let ws = fm.temporaryDirectory.appendingPathComponent("iosba-tools-adapters-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: ws, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: ws) }
        try "hello\n".write(to: ws.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let specs = AgentWorkspaceSession(rootURL: ws).toolSpecs()
        check(specs.map(\.name).contains("read_file") && specs.map(\.name).contains("write_file") && specs.map(\.name).contains("search_files"), "workspace session exposes Phase 1 file/folder tool specs")

        let openAICapture = ToolMockRequestCapture()
        MockURLProtocol.handler = { request in
            let body = (try? JSONSerialization.jsonObject(with: mockRequestBody(request))) as? [String: Any] ?? [:]
            openAICapture.requests.append(body)
            let json: [String: Any] = [
                "choices": [[
                    "message": [
                        "role": "assistant",
                        "content": NSNull(),
                        "tool_calls": [[
                            "id": "call_1",
                            "type": "function",
                            "function": ["name": "read_file", "arguments": "{\"path\":\"notes.txt\"}"],
                        ]],
                    ],
                ]],
            ]
            let data = try! JSONSerialization.data(withJSONObject: json)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        do {
            let result = try await AgentClient(session: mockSession()).completeWithTools(
                messages: [AgentMessage(role: .system, content: "system"), AgentMessage(role: .user, content: "read notes")],
                settings: AISettings(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o-mini"),
                token: "synthetic-" + "openai-key",
                tools: specs
            )
            check(result.toolCalls.count == 1 && result.toolCalls.first?.id == "call_1" && result.toolCalls.first?.name == "read_file" && result.toolCalls.first?.arguments.contains("notes.txt") == true, "OpenAI-compatible completeWithTools parses tool_calls")
            let requestBody = openAICapture.requests.last ?? [:]
            check((requestBody["tools"] as? [[String: Any]])?.isEmpty == false && requestBody["tool_choice"] as? String == "auto", "OpenAI-compatible tool request includes tools schema and tool_choice auto")
        } catch {
            check(false, "OpenAI tool adapter mock failed: \(error.localizedDescription)")
        }
        MockURLProtocol.handler = nil

        MockURLProtocol.handler = { request in
            let json: [String: Any] = [
                "content": [
                    ["type": "text", "text": "Checking files."],
                    ["type": "tool_use", "id": "toolu_1", "name": "list_directory", "input": ["path": "."]],
                ],
            ]
            let data = try! JSONSerialization.data(withJSONObject: json)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        do {
            let result = try await AgentClient(session: mockSession()).completeWithTools(
                messages: [AgentMessage(role: .system, content: "system"), AgentMessage(role: .user, content: "list")],
                settings: AISettings(provider: .anthropic, baseURL: AIProviderKind.anthropic.defaultBaseURL, model: "claude-sonnet-4-20250514"),
                token: "synthetic-" + "anthropic-key",
                tools: specs
            )
            check(result.text == "Checking files." && result.toolCalls.count == 1 && result.toolCalls.first?.name == "list_directory" && result.toolCalls.first?.arguments.contains("\".\"") == true, "Anthropic completeWithTools parses tool_use blocks")
        } catch {
            check(false, "Anthropic tool adapter mock failed: \(error.localizedDescription)")
        }
        MockURLProtocol.handler = nil

        let googleCapture = ToolMockRequestCapture()
        MockURLProtocol.handler = { request in
            let body = (try? JSONSerialization.jsonObject(with: mockRequestBody(request))) as? [String: Any] ?? [:]
            googleCapture.requests.append(body)
            let json: [String: Any] = [
                "candidates": [[
                    "content": [
                        "parts": [
                            ["text": "Searching."],
                            ["functionCall": ["name": "search_files", "args": ["query": "hello"]]],
                        ],
                    ],
                ]],
            ]
            let data = try! JSONSerialization.data(withJSONObject: json)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        do {
            let result = try await AgentClient(session: mockSession()).completeWithTools(
                messages: [AgentMessage(role: .system, content: "system"), AgentMessage(role: .user, content: "search")],
                settings: AISettings(provider: .google, baseURL: AIProviderKind.google.defaultBaseURL, model: "gemini-2.0-flash"),
                token: "synthetic-" + "google-key",
                tools: specs
            )
            check(result.text == "Searching." && result.toolCalls.count == 1 && result.toolCalls.first?.name == "search_files" && result.toolCalls.first?.arguments.contains("hello") == true, "Google completeWithTools parses functionCall parts")
            let raw = try? JSONSerialization.data(withJSONObject: googleCapture.requests.last ?? [:])
            let text = raw.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            check(text.contains("functionDeclarations") && !text.contains("additionalProperties"), "Google tool declarations are present and strip unsupported additionalProperties")
        } catch {
            check(false, "Google tool adapter mock failed: \(error.localizedDescription)")
        }
        MockURLProtocol.handler = nil

        let serialized = AgentClient.openAIMessages([
            AgentMessage(role: .assistant, content: "", toolCalls: [AgentToolCall(id: "call_1", name: "read_file", arguments: "{\"path\":\"notes.txt\"}")]),
            AgentMessage(role: .tool, content: "tool result", toolCallID: "call_1", toolName: "read_file"),
        ])
        check(serialized.count == 2 && serialized[0]["role"] as? String == "assistant" && (serialized[0]["tool_calls"] as? [[String: Any]])?.isEmpty == false && serialized[1]["role"] as? String == "tool" && serialized[1]["tool_call_id"] as? String == "call_1", "OpenAI message serialization supports assistant tool_calls and role tool results")
    } catch {
        check(false, "tool adapter fixture error: \(error)")
    }

}

func testphase2OptInMCPAgentTools() async {
    // MARK: Phase 2 opt-in MCP agent tools
    do {
        let originalServers = MCPStore.load()
        let originalMaster = MCPStore.useDuringGeneration
        defer {
            MCPStore.save(originalServers)
            MCPStore.setUseDuringGeneration(originalMaster)
        }
        MCPStore.setUseDuringGeneration(true)
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-mcp-agent-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let wsRoot = fm.temporaryDirectory.appendingPathComponent("iosba-mcp-agent-ws-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: wsRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: wsRoot) }

        let readTool = MCPToolInfo(
            name: "read_file",
            description: "Read a text file from the allowed directory",
            inputSchema: [
                "type": "object",
                "properties": ["path": ["type": "string"]],
                "required": ["path"],
                "additionalProperties": false,
                "$schema": "http://json-schema.org/draft-07/schema#",
            ]
        )
        let writeTool = MCPToolInfo(
            name: "write_file",
            description: "Write text to a file",
            inputSchema: [
                "type": "object",
                "properties": ["path": ["type": "string"], "content": ["type": "string"]],
                "required": ["path", "content"],
            ]
        )
        let shellTool = MCPToolInfo(
            name: "run_command",
            description: "Execute a shell command in the workspace",
            inputSchema: ["type": "object", "properties": ["command": ["type": "string"]]]
        )
        let server = MCPServerConfig(id: "agent-mcp-test", name: "Agent Mock MCP", url: "https://example.test/mcp", enabled: true, builtIn: false, allowAgentTools: true)
        let contextOnly = MCPServerConfig(id: "agent-mcp-context-only", name: "Context Only", url: "https://example.test/mcp2", enabled: true, builtIn: false)
        let disabledOptIn = MCPServerConfig(id: "agent-mcp-disabled", name: "Disabled Opt-in", url: "https://example.test/mcp3", enabled: false, builtIn: false, allowAgentTools: true)
        MCPStore.save([server, contextOnly, disabledOptIn])

        let eligible = MCPAgentToolSession.eligibleServers()
        check(eligible.count == 1 && eligible.first?.id == server.id, "only enabled MCP servers with Allow agent to call tools opt-in are eligible for agent tools")
        let legacyServer = try JSONDecoder().decode(MCPServerConfig.self, from: Data("{\"id\":\"legacy-mcp\",\"name\":\"Legacy\",\"enabled\":true,\"builtIn\":false}".utf8))
        check(legacyServer.allowAgentTools == false, "legacy MCP server configuration defaults allowAgentTools to false (context-only)")
        let roundTripped = try JSONDecoder().decode(MCPServerConfig.self, from: try JSONEncoder().encode(server))
        check(roundTripped.allowAgentTools == true, "allowAgentTools persists through MCP server configuration encoding")
        MCPStore.setUseDuringGeneration(false)
        check(MCPAgentToolSession.eligibleServers().isEmpty, "master MCP switch off keeps agent MCP tools disabled")
        MCPStore.setUseDuringGeneration(true)

        check(!MCPAgentToolSession.isMutatingTool(readTool), "read_file MCP tool is classified read-only")
        check(MCPAgentToolSession.isMutatingTool(writeTool) && MCPAgentToolSession.isMutatingTool(shellTool), "write_file and run_command MCP tools are classified mutating and require approval")

        let workspaceSession = AgentWorkspaceSession(rootURL: wsRoot)
        let workspaceOnlyRuntime = AgentToolRuntime(workspace: workspaceSession, mcp: nil)
        check(workspaceOnlyRuntime.hasTools && workspaceOnlyRuntime.toolSpecs.count >= 10 && workspaceOnlyRuntime.promptSection().contains("WORKSPACE TOOLS") && Set(workspaceOnlyRuntime.toolSpecs.map(\.name)).isSuperset(of: ["edit_file", "apply_patch", "glob_files"]), "AgentToolRuntime combines workspace tools and keeps Phase 1 prompt section")
        workspaceOnlyRuntime.close()

        let factory = FakeMCPConnectionFactory(tools: [readTool, writeTool, shellTool])
        let denyRecorder = ApprovalRecorder([.deny])
        let session = MCPAgentToolSession(
            projectFolder: root,
            approval: { request in denyRecorder.next(request) },
            servers: [server],
            connectionFactory: { server in factory.connection(for: server) }
        )
        let specs = await session.prepare()
        check(specs.count == 3 && specs.allSatisfy { $0.name.hasPrefix("mcp_") }, "opted-in MCP server tools are exposed with mcp_ namespaced names")
        let readSpec = specs.first { $0.name.hasSuffix("_read_file") }!
        let writeSpec = specs.first { $0.name.hasSuffix("_write_file") }!
        check(session.hasTool(named: readSpec.name) && session.hasTool(named: writeSpec.name), "MCP agent session routes namespaced specs back to server tools")
        check((readSpec.parameters["properties"] as? [String: Any]) != nil && readSpec.parameters["additionalProperties"] == nil && readSpec.parameters["$schema"] == nil, "MCP tool schemas are cleaned for provider compatibility")
        let firstConnection = factory.last!
        let readResult = await session.execute(AgentToolCall(id: "m1", name: readSpec.name, arguments: "{\"path\":\"Docs/notes.txt\"}"))
        check(!readResult.isError && readResult.text.contains("mock read_file result") && denyRecorder.count == 0 && firstConnection.calls.count == 1 && firstConnection.calls.first?.name == "read_file", "read-only MCP tools execute automatically without approval")
        let deniedWrite = await session.execute(AgentToolCall(id: "m2", name: writeSpec.name, arguments: "{\"path\":\"Docs/notes.txt\",\"content\":\"new\"}"))
        check(deniedWrite.isError && deniedWrite.text.lowercased().contains("denied") && denyRecorder.count == 1 && firstConnection.calls.count == 1, "denying a mutating MCP tool call blocks tools/call and returns an error result")
        check(denyRecorder.requests.first?.alwaysAllowTitle == "Always Allow This Server in This Project", "MCP approval prompt offers always-allow per server for this project")
        check(denyRecorder.requests.first?.details.contains("mutating or shell-like") == true && denyRecorder.requests.first?.details.contains("Docs/notes.txt") == true, "MCP approval prompt describes the mutating tool and arguments")
        session.close()
        check(firstConnection.closed, "closing the MCP agent session closes the server connection immediately")
        let closedResult = await session.execute(AgentToolCall(id: "m3", name: readSpec.name, arguments: "{\"path\":\"Docs/notes.txt\"}"))
        check(closedResult.isError, "closed MCP agent session rejects further tool calls")

        let allowRecorder = ApprovalRecorder([.allowOnce])
        let allowFactory = FakeMCPConnectionFactory(tools: [readTool, writeTool, shellTool])
        let allowSession = MCPAgentToolSession(
            projectFolder: root,
            approval: { request in allowRecorder.next(request) },
            servers: [server],
            connectionFactory: { server in allowFactory.connection(for: server) }
        )
        _ = await allowSession.prepare()
        let allowedWrite = await allowSession.execute(AgentToolCall(id: "m4", name: writeSpec.name, arguments: "{\"path\":\"Docs/notes.txt\",\"content\":\"new\"}"))
        check(!allowedWrite.isError && allowedWrite.text.contains("mock write_file result") && allowRecorder.count == 1 && allowFactory.last?.calls.last?.name == "write_file", "Allow Once executes an approved mutating MCP tool")
        allowSession.close()

        let alwaysRecorder = ApprovalRecorder([.allowAlwaysInProject])
        let alwaysFactory = FakeMCPConnectionFactory(tools: [readTool, writeTool, shellTool])
        let alwaysSession = MCPAgentToolSession(
            projectFolder: root,
            approval: { request in alwaysRecorder.next(request) },
            servers: [server],
            connectionFactory: { server in alwaysFactory.connection(for: server) }
        )
        _ = await alwaysSession.prepare()
        let alwaysFirst = await alwaysSession.execute(AgentToolCall(id: "m5", name: writeSpec.name, arguments: "{\"path\":\"Docs/notes.txt\",\"content\":\"new\"}"))
        check(!alwaysFirst.isError && alwaysRecorder.count == 1, "Always Allow This Server in This Project approves the first mutating MCP call")
        alwaysSession.close()
        let laterFactory = FakeMCPConnectionFactory(tools: [readTool, writeTool, shellTool])
        let laterSession = MCPAgentToolSession(
            projectFolder: root,
            servers: [server],
            connectionFactory: { server in laterFactory.connection(for: server) }
        )
        _ = await laterSession.prepare()
        let laterWrite = await laterSession.execute(AgentToolCall(id: "m6", name: writeSpec.name, arguments: "{\"path\":\"Docs/notes.txt\",\"content\":\"again\"}"))
        check(!laterWrite.isError && laterFactory.last?.calls.last?.name == "write_file", "always-allow for an MCP server persists per project in SQLite")
        laterSession.close()
    } catch {
        check(false, "Phase 2 MCP agent tool fixture error: \(error)")
    }

}

func testphase3OptionalPersistentAgentTerminal() async {
    // MARK: Phase 3 optional persistent agent terminal
    do {
        defer { AgentTerminalSettings.clearAlwaysAllowedCommands() }
        SettingsDatabase.remove(forKey: AgentTerminalSettings.enabledKey)
        check(!AgentTerminalSettings.isEnabled, "agent terminal is off by default")
        AgentTerminalSettings.setEnabled(true)
        check(AgentTerminalSettings.isEnabled, "agent terminal enable toggle persists in SQLite")
        AgentTerminalSettings.setEnabled(false)

        check(AgentTerminalPolicy.isSafeReadOnlyCommand("pwd") && AgentTerminalPolicy.isSafeReadOnlyCommand("ls -la") && AgentTerminalPolicy.isSafeReadOnlyCommand("git status") && AgentTerminalPolicy.isSafeReadOnlyCommand("swift --version"), "terminal policy auto-allows safe read-only commands")
        check(!AgentTerminalPolicy.isSafeReadOnlyCommand("rm -rf build") && !AgentTerminalPolicy.isSafeReadOnlyCommand("echo hi > file") && !AgentTerminalPolicy.isSafeReadOnlyCommand("pwd; ls") && !AgentTerminalPolicy.isSafeReadOnlyCommand("git push") && !AgentTerminalPolicy.isSafeReadOnlyCommand("cd ..") && !AgentTerminalPolicy.isSafeReadOnlyCommand("swift build"), "terminal policy requires approval for mutating/shell-meta commands")

        let root = fm.temporaryDirectory.appendingPathComponent("iosba-terminal-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try "hello terminal\n".write(to: root.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        AgentTerminalSettings.untrust(folder: root)
        check(!AgentTerminalSettings.isTrusted(folder: root), "folder starts untrusted for the agent terminal")
        AgentTerminalSettings.trust(folder: root)
        check(AgentTerminalSettings.isTrusted(folder: root), "Trust Folder persists in SQLite")
        AgentTerminalSettings.untrust(folder: root)
        check(!AgentTerminalSettings.isTrusted(folder: root), "Remove trusted folder clears trust")
        AgentTerminalSettings.allowCommand("touch allowed.txt", folder: root)
        check(AgentTerminalSettings.isCommandAlwaysAllowed("touch allowed.txt", folder: root), "always-allow command persists per folder")
        AgentTerminalSettings.clearAlwaysAllowedCommands()
        check(!AgentTerminalSettings.isCommandAlwaysAllowed("touch allowed.txt", folder: root), "clear always-allowed commands removes saved commands")

        let approvalFile = root.appendingPathComponent(AgentTerminalSettings.projectApprovalRelativePath)
        check(!fm.fileExists(atPath: approvalFile.path), "new project folder has no terminal approval file yet")
        let recorder = ApprovalRecorder([.allowAlwaysInProject])
        let session = AgentTerminalSession(rootURL: root, approval: { request in recorder.next(request) })
        defer { session.close() }
        let specs = session.toolSpecs()
        check(specs.map(\.name) == ["terminal", "terminal_control"], "terminal session exposes terminal and terminal_control tools")
        check(specs.first?.parameters["properties"] != nil && AgentTerminalSession.promptSection().contains("AGENT TERMINAL"), "terminal tool has a schema and prompt section")

        let pwd = await session.execute(AgentToolCall(id: "p1", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(!pwd.isError && pwd.text.contains(root.path) && recorder.count == 1 && recorder.requests.first?.alwaysAllowTitle == "Trust This Folder", "first terminal command in a new project asks Trust This Folder; safe pwd runs automatically after trust")
        check(AgentTerminalSettings.isTrusted(folder: root), "Trust This Folder persists the folder")
        check(fm.fileExists(atPath: approvalFile.path) && AgentTerminalSettings.isProjectTerminalApproved(folder: root) && AgentTerminalSettings.projectApprovals(folder: root)?.terminalApproved == true, "project terminal approval is saved to .iosbuildassistant/terminal-approvals.json inside the project")
        let savedApproval = AgentTerminalSettings.projectApprovals(folder: root)
        check(savedApproval?.project == AgentTerminalSettings.canonicalFolder(root).path && savedApproval?.approvedAt != nil, "project approval file records the project folder and approval date")
        // Even if settings.sqlite3 trusted-folder state is cleared, the project file keeps this project approved.
        if let rawTrusted = SettingsDatabase.string(forKey: AgentTerminalSettings.trustedFoldersKey),
           let trustedData = rawTrusted.data(using: .utf8),
           let trustedPaths = try? JSONDecoder().decode([String].self, from: trustedData) {
            let remaining = trustedPaths.filter { $0 != AgentTerminalSettings.canonicalFolder(root).path }
            if let encoded = try? JSONEncoder().encode(remaining), let json = String(data: encoded, encoding: .utf8) {
                _ = SettingsDatabase.set(json, forKey: AgentTerminalSettings.trustedFoldersKey)
            }
        }
        check(AgentTerminalSettings.isTrusted(folder: root), "project approval file is read back as trusted even when the SQLite trusted list no longer has the folder")

        let cd = await session.execute(AgentToolCall(id: "p2", name: "terminal", arguments: "{\"command\":\"cd Sub\"}"))
        check(!cd.isError && recorder.count == 1, "once a project is approved, other terminal commands run without asking again")
        let pwd2 = await session.execute(AgentToolCall(id: "p3", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(!pwd2.isError && pwd2.text.contains(root.appendingPathComponent("Sub").path) && recorder.count == 1, "foreground commands share a persistent bash session (cd persists) and approved projects run without further prompts")
        let cat = await session.execute(AgentToolCall(id: "p4", name: "terminal", arguments: "{\"command\":\"cat ../notes.txt\"}"))
        check(!cat.isError && cat.text.contains("hello terminal") && recorder.count == 1, "safe read-only cat reads workspace files without approval")

        let touchResult = await session.execute(AgentToolCall(id: "p5", name: "terminal", arguments: "{\"command\":\"touch allowed-after-approval.txt\"}"))
        check(!touchResult.isError && fm.fileExists(atPath: root.appendingPathComponent("Sub/allowed-after-approval.txt").path) && recorder.count == 1, "mutating commands run in an approved project without another approval sheet")
        let echoResult = await session.execute(AgentToolCall(id: "p6", name: "terminal", arguments: "{\"command\":\"echo persisted\"}"))
        check(!echoResult.isError && echoResult.text.contains("persisted") && recorder.count == 1, "approved projects do not re-ask for additional commands")
        session.close()
        let afterCloseResult = await session.execute(AgentToolCall(id: "p7", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(afterCloseResult.isError, "closed terminal session rejects further commands")

        let alwaysSession = AgentTerminalSession(rootURL: root)
        defer { alwaysSession.close() }
        let alwaysAgain = await alwaysSession.execute(AgentToolCall(id: "p8", name: "terminal", arguments: "{\"command\":\"echo persisted\"}"))
        check(!alwaysAgain.isError && alwaysAgain.text.contains("persisted"), "project approval file is read on a later run with no approval recorder and no prompts")
        let otherProject = fm.temporaryDirectory.appendingPathComponent("iosba-terminal-new-project-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: otherProject, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: otherProject) }
        check(!AgentTerminalSettings.isTrusted(folder: otherProject) && AgentTerminalSettings.projectApprovals(folder: otherProject) == nil, "a new project folder starts with fresh terminal approvals")
        AgentTerminalSettings.untrust(folder: root)
        check(!fm.fileExists(atPath: approvalFile.path) && !AgentTerminalSettings.isTrusted(folder: root), "untrusting the folder removes its project approval file")

        let timeoutRecorder = ApprovalRecorder([.allowOnce])
        let timeoutSession = AgentTerminalSession(rootURL: root, approval: { request in timeoutRecorder.next(request) })
        defer { timeoutSession.close() }
        let started = Date()
        let timedOut = await timeoutSession.execute(AgentToolCall(id: "p10", name: "terminal", arguments: "{\"command\":\"sleep 3\",\"timeout\":1}"))
        let elapsed = Date().timeIntervalSince(started)
        check(timedOut.isError && timedOut.text.contains("Timed out") && elapsed < 2.6, "foreground command timeout kills the shell process group and reports timeout")
        let pwdAfterTimeout = await timeoutSession.execute(AgentToolCall(id: "p11", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(!pwdAfterTimeout.isError && pwdAfterTimeout.text.contains(root.path), "terminal restarts a clean shell after a timeout")
        timeoutSession.close()

        let bgRecorder = ApprovalRecorder([.allowOnce])
        let bgSession = AgentTerminalSession(rootURL: root, approval: { request in bgRecorder.next(request) })
        defer { bgSession.close() }
        let startedBG = await bgSession.execute(AgentToolCall(id: "p12", name: "terminal", arguments: "{\"command\":\"sleep 5\",\"background\":true}"))
        check(!startedBG.isError && startedBG.text.contains("Started background session bg-1") && bgRecorder.count == 1, "background terminal command starts a detached session after approval")
        let listed = await bgSession.execute(AgentToolCall(id: "p13", name: "terminal_control", arguments: "{\"action\":\"list\"}"))
        check(!listed.isError && listed.text.contains("bg-1") && listed.text.contains("running=true"), "terminal_control list reports background session state")
        let pidMatch = startedBG.text.range(of: #"pid (\d+)"#, options: .regularExpression).flatMap { Int(startedBG.text[$0].dropFirst(4)) }
        check(pidMatch != nil, "background start result includes the process id")
        let stopped = await bgSession.execute(AgentToolCall(id: "p14", name: "terminal_control", arguments: "{\"action\":\"stop\",\"id\":\"bg-1\"}"))
        check(!stopped.isError && stopped.text.contains("Stopped background session bg-1"), "terminal_control stop terminates a background session")
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let pid = pidMatch {
            check(kill(pid_t(pid), 0) != 0, "stopped background process group is gone")
        }
        let outAfterStop = await bgSession.execute(AgentToolCall(id: "p15", name: "terminal_control", arguments: "{\"action\":\"output\",\"id\":\"bg-1\"}"))
        check(!outAfterStop.isError && outAfterStop.text.contains("running=false"), "terminal_control output reports a stopped background session")

        let cleanupRecorder = ApprovalRecorder([.allowOnce])
        let cleanupSession = AgentTerminalSession(rootURL: root, approval: { request in cleanupRecorder.next(request) })
        let startedCleanup = await cleanupSession.execute(AgentToolCall(id: "p16", name: "terminal", arguments: "{\"command\":\"sleep 10\",\"background\":true}"))
        let cleanupPid = startedCleanup.text.range(of: #"pid (\d+)"#, options: .regularExpression).flatMap { Int(startedCleanup.text[$0].dropFirst(4)) }
        cleanupSession.close()
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let pid = cleanupPid {
            check(kill(pid_t(pid), 0) != 0, "closing the terminal session kills background process groups")
        } else {
            check(false, "cleanup background session should report pid")
        }

        let runtime = AgentToolRuntime(workspace: nil, mcp: nil, terminal: alwaysSession)
        check(runtime.toolSpecs.contains { $0.name == "terminal" } && runtime.promptSection().contains("AGENT TERMINAL"), "AgentToolRuntime includes terminal tools and prompt section")
        runtime.close()
    } catch {
        check(false, "Phase 3 agent terminal fixture error: \(error)")
    }

}

func testphase4TerminalTranscriptNativeCodexToolsAndTerminalBackup() async {
    // MARK: Phase 4 terminal transcript, native Codex tools and terminal backup
    do {
        defer { AgentTerminalSettings.clearAlwaysAllowedCommands() }
        AgentTerminalSettings.clearAlwaysAllowedCommands()
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-phase4-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            AgentTerminalSettings.untrust(folder: root)
            try? fm.removeItem(at: root)
        }
        AgentTerminalSettings.trust(folder: root)
        try "original\n".write(to: root.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let sharedRecorder = AgentBackupRecorder(rootURL: root)
        let workspace = AgentWorkspaceSession(rootURL: root, approval: { _ in .allowOnce }, backupRecorder: sharedRecorder)
        let workspaceWrite = await workspace.execute(AgentToolCall(id: "w1", name: "write_file", arguments: "{\"path\":\"workspace.txt\",\"content\":\"from workspace\"}"))
        check(!workspaceWrite.isError && fm.fileExists(atPath: root.appendingPathComponent("workspace.txt").path), "workspace tool writes a file using the shared backup recorder")

        let approvals = ApprovalRecorder([.allowOnce, .allowOnce])
        var events: [AgentTerminalEvent] = []
        let terminal = AgentTerminalSession(
            rootURL: root,
            approval: { request in approvals.next(request) },
            backupRecorder: sharedRecorder,
            onEvent: { event in events.append(event) }
        )
        defer { terminal.close() }
        await terminal.emitSessionStarted()
        check(events.contains { $0.kind == .session && $0.folder == root.path }, "terminal transcript records a session started event with the folder")
        let overwrite = await terminal.execute(AgentToolCall(id: "t1", name: "terminal", arguments: "{\"command\":\"echo updated > notes.txt\"}"))
        check(!overwrite.isError && approvals.count == 0, "mutating terminal command runs without re-asking in a project with saved approval")
        let touch = await terminal.execute(AgentToolCall(id: "t2", name: "terminal", arguments: "{\"command\":\"touch made.txt\"}"))
        check(!touch.isError && approvals.count == 0, "a second mutating terminal command also runs without another approval in the same project")
        check(!events.contains { $0.kind == .commandApprovalRequired }, "approved project transcript has no further command approval waits")
        check(events.contains { $0.kind == .commandStarted && ($0.command ?? "").contains("notes.txt") }, "terminal transcript records command start")
        check(events.contains { $0.kind == .commandFinished && $0.exitCode == 0 && ($0.output ?? "").isEmpty == false }, "terminal transcript records command output and exit code")
        check(events.contains { $0.kind == .filesChanged && ($0.detail ?? "").contains("notes.txt") }, "terminal transcript records backed-up terminal file changes")

        let manifest = ProjectBackupStore.latestBackup(forProjectFolder: root)?.manifest
        check(manifest?.overwrittenFiles.contains("notes.txt") == true && manifest?.overwrittenFiles.contains("workspace.txt") == false, "terminal snapshot backs up overwritten originals into the shared terminal/workspace manifest")
        check(manifest?.createdFiles.contains("made.txt") == true && manifest?.createdFiles.contains("workspace.txt") == true, "terminal snapshot records created files and merges with workspace tool manifest in the same backup")
        terminal.close()
        let revert = try ProjectBackupStore.revertLatest(projectFolder: root)
        let notesAfter = (try? String(contentsOf: root.appendingPathComponent("notes.txt"), encoding: .utf8)) ?? ""
        check(notesAfter == "original\n" && revert.restoredFiles.contains("notes.txt"), "Revert Last AI Edit restores a file overwritten by a terminal command")
        check(!fm.fileExists(atPath: root.appendingPathComponent("made.txt").path) && revert.removedFiles.contains("made.txt"), "Revert Last AI Edit removes a file created by a terminal command")
        check(!fm.fileExists(atPath: root.appendingPathComponent("workspace.txt").path) && revert.removedFiles.contains("workspace.txt"), "shared terminal/workspace revert also removes workspace-tool created files")

        // Transcript model helpers (MainActor)
        await MainActor.run {
            let transcript = AgentTerminalTranscript()
            transcript.append(AgentTerminalEvent(kind: .trustRequired, title: "Waiting", folder: "/tmp/x"))
            check(transcript.hasUnresolvedTrustPrompt, "transcript reports an unresolved folder-trust wait")
            transcript.append(AgentTerminalEvent(kind: .trustResolved, title: "Trusted", folder: "/tmp/x"))
            check(!transcript.hasUnresolvedTrustPrompt, "transcript clears the folder-trust wait after resolution")
            transcript.append(AgentTerminalEvent(kind: .backgroundStarted, title: "Started", command: "sleep 5", sessionID: "bg-1"))
            check(transcript.activeBackgroundIDs == ["bg-1"], "transcript exposes active background session ids for Stop buttons")
            transcript.append(AgentTerminalEvent(kind: .backgroundStopped, title: "Stopped", sessionID: "bg-1"))
            check(transcript.activeBackgroundIDs.isEmpty, "transcript removes background id after stop event")
        }

        // Folder trust transcript events and denial
        let untrustedRoot = fm.temporaryDirectory.appendingPathComponent("iosba-phase4-untrusted-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: untrustedRoot, withIntermediateDirectories: true)
        defer {
            AgentTerminalSettings.untrust(folder: untrustedRoot)
            try? fm.removeItem(at: untrustedRoot)
        }
        AgentTerminalSettings.untrust(folder: untrustedRoot)
        var trustEvents: [AgentTerminalEvent] = []
        let trustApprovals = ApprovalRecorder([.deny, .allowAlwaysInProject])
        let trustSession = AgentTerminalSession(rootURL: untrustedRoot, approval: { request in trustApprovals.next(request) }, onEvent: { event in trustEvents.append(event) })
        defer { trustSession.close() }
        let denied = await trustSession.execute(AgentToolCall(id: "u1", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(denied.isError && denied.text.lowercased().contains("denied"), "denying folder trust blocks terminal commands")
        check(trustEvents.contains { $0.kind == .trustRequired && $0.folder == untrustedRoot.path }, "transcript shows the waiting-for-folder-trust card")
        check(trustEvents.contains { $0.kind == .trustResolved && $0.isError }, "transcript records denied folder trust as an error")
        let trustedAgain = await trustSession.execute(AgentToolCall(id: "u2", name: "terminal", arguments: "{\"command\":\"pwd\"}"))
        check(!trustedAgain.isError && AgentTerminalSettings.isTrusted(folder: untrustedRoot), "Trust This Folder approval persists and lets the next safe command run")
        check(trustEvents.contains { $0.kind == .commandFinished && $0.exitCode == 0 }, "transcript records successful safe command after folder trust")
        trustSession.close()
        AgentTerminalSettings.untrust(folder: untrustedRoot)

        // Codex OAuth native tools body + SSE function-call parsing
        let nativeSpec = AgentToolSpec(name: "terminal", description: "Run command", parameters: ["type": "object", "properties": ["command": ["type": "string"]], "required": ["command"]])
        let nativeMessages = [
            AgentMessage(role: .system, content: "SYS"),
            AgentMessage(role: .user, content: "run pwd"),
            AgentMessage(role: .assistant, content: "", toolCalls: [AgentToolCall(id: "call_1", name: "terminal", arguments: "{\"command\":\"pwd\"}")]),
            AgentMessage(role: .tool, content: "Terminal output", toolCallID: "call_1", toolName: "terminal"),
        ]
        let nativeBody = CodexOAuth.codexRequestBody(messages: nativeMessages, modelName: "gpt-6.3-astra", requestID: "iosba-native", installation: "install", tools: [nativeSpec])
        let toolDefs = nativeBody["tools"] as? [[String: Any]] ?? []
        check(toolDefs.count == 1 && toolDefs.first?["type"] as? String == "function" && toolDefs.first?["name"] as? String == "terminal", "Codex OAuth native request body includes Responses API function tool definitions")
        check(nativeBody["tool_choice"] as? String == "auto" && nativeBody["parallel_tool_calls"] as? Bool == true, "Codex OAuth native request enables auto and parallel tool calls")
        let nativeInput = nativeBody["input"] as? [[String: Any]] ?? []
        check(nativeInput.contains { $0["type"] as? String == "function_call" && $0["call_id"] as? String == "call_1" && $0["name"] as? String == "terminal" && $0["arguments"] as? String == "{\"command\":\"pwd\"}" }, "Codex OAuth native body encodes assistant function_call items")
        check(nativeInput.contains { $0["type"] as? String == "function_call_output" && $0["call_id"] as? String == "call_1" && $0["output"] as? String == "Terminal output" }, "Codex OAuth native body encodes tool results as function_call_output")
        let plainBody = CodexOAuth.codexRequestBody(messages: [AgentMessage(role: .system, content: "SYS"), AgentMessage(role: .user, content: "Hi")], modelName: "gpt-6.3-astra", requestID: "iosba-plain", installation: "install")
        check(plainBody["tools"] == nil, "Codex OAuth request without tools keeps the original body shape")

        let fcAdded = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.output_item.added\",\"item\":{\"id\":\"fc_1\",\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"terminal\",\"arguments\":\"\"}}", fallbackType: "response.output_item.added")
        check(fcAdded?.itemID == "fc_1" && fcAdded?.callID == "call_1" && fcAdded?.functionName == "terminal", "Codex SSE parser captures a function_call output item")
        let fcDelta = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.function_call_arguments.delta\",\"item_id\":\"fc_1\",\"delta\":\"{\\\"command\\\":\"}", fallbackType: "response.function_call_arguments.delta")
        check(fcDelta?.itemID == "fc_1" && fcDelta?.argumentsDelta == "{\"command\":", "Codex SSE parser captures function_call_arguments.delta")
        let fcDone = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.output_item.done\",\"item\":{\"id\":\"fc_1\",\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"terminal\",\"arguments\":\"{\\\"command\\\":\\\"pwd\\\"}\"}}", fallbackType: "response.output_item.done")
        check(fcDone?.functionCall?.id == "call_1" && fcDone?.functionCall?.name == "terminal" && fcDone?.functionCall?.arguments == "{\"command\":\"pwd\"}", "Codex SSE parser captures a completed function_call item")
        let fcCompleted = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"terminal\",\"arguments\":\"{\\\"command\\\":\\\"pwd\\\"}\"}]}}", fallbackType: "response.completed")
        check(fcCompleted?.functionCalls.count == 1 && fcCompleted?.functionCalls.first?.id == "call_1" && fcCompleted?.functionCalls.first?.arguments == "{\"command\":\"pwd\"}", "Codex SSE parser captures function_calls from response.completed")
        let fcTextAndCall = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"Hello\"}]},{\"type\":\"function_call\",\"call_id\":\"call_2\",\"name\":\"terminal\",\"arguments\":\"{\\\"command\\\":\\\"ls\\\"}\"}]}}", fallbackType: "response.completed")
        check(fcTextAndCall?.completedText == "Hello" && fcTextAndCall?.functionCalls.count == 1, "Codex SSE parser preserves both text and function calls in response.completed")
    } catch {
        check(false, "Phase 4 terminal/backup/Codex fixture error: \(error)")
    }

}

func testphase5AllowedCommandManagerVerifyWithTerminalBackgroundTra() async {
    // MARK: Phase 5 allowed-command manager, verify with terminal, background transcript and history
    do {
        defer {
            AgentTerminalSettings.clearAlwaysAllowedCommands()
            SettingsDatabase.remove(forKey: AgentTerminalSettings.enabledKey)
            AgentTerminalSettings.clearAlwaysAllowedCommands()
        }
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-phase5-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root.appendingPathComponent("App"), withIntermediateDirectories: true)
        defer {
            AgentTerminalTranscriptHistory.clear(folder: root)
            AgentTerminalSettings.untrust(folder: root)
            try? fm.removeItem(at: root)
        }
        AgentTerminalSettings.trust(folder: root)
        AgentTerminalSettings.allowCommand("echo one", folder: root)
        AgentTerminalSettings.allowCommand("touch made", folder: root)
        let groupsBefore = AgentTerminalSettings.allowedCommandGroups()
        check(groupsBefore.contains { $0.folder == root.path && $0.commands.contains("echo one") && $0.commands.contains("touch made") }, "always-allowed command manager lists saved commands grouped by trusted folder")
        AgentTerminalSettings.removeAllowedCommand("echo one", folder: root)
        let groupsAfterRemove = AgentTerminalSettings.allowedCommandGroups()
        check(groupsAfterRemove.contains { $0.folder == root.path && $0.commands == ["touch made"] } && !AgentTerminalSettings.isCommandAlwaysAllowed("echo one", folder: root), "removing one always-allowed command keeps the folder's other commands")
        AgentTerminalSettings.clearAllowedCommands(for: root)
        check(AgentTerminalSettings.allowedCommands(for: root).isEmpty && !AgentTerminalSettings.allowedCommandGroups().contains { $0.folder == root.path }, "removing all commands for one folder clears its saved approvals")
        AgentTerminalSettings.allowCommand("ls -la", folder: root)
        AgentTerminalSettings.clearAlwaysAllowedCommands()
        check(AgentTerminalSettings.allowedCommands(for: root).isEmpty, "clear all always-allowed commands removes every folder's approvals")

        check(AgentTerminalPolicy.isSafeReadOnlyCommand("swiftc -parse App/ContentView.swift Views/Detail.swift"), "swiftc -parse with relative workspace paths is a safe read-only command")
        check(!AgentTerminalPolicy.isSafeReadOnlyCommand("swiftc -parse /etc/passwd") && !AgentTerminalPolicy.isSafeReadOnlyCommand("swiftc -parse ../Outside.swift") && !AgentTerminalPolicy.isSafeReadOnlyCommand("swiftc -parse -v App/ContentView.swift") && !AgentTerminalPolicy.isSafeReadOnlyCommand("swiftc build"), "swiftc policy rejects absolute paths, traversal, flags and non-parse subcommands")

        let validPath = "App/ContentView.swift"
        let brokenPath = "App/Broken.swift"
        try "import Foundation\nlet value = 1\n".write(to: root.appendingPathComponent(validPath), atomically: true, encoding: .utf8)
        try "import Foundation\nfunc broken( {\n".write(to: root.appendingPathComponent(brokenPath), atomically: true, encoding: .utf8)
        try "not swift\n".write(to: root.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let filtered = AgentTerminalVerification.relativeSwiftFiles(["App/ContentView.swift", "App/Broken.swift", "notes.txt", "../escape.swift", "/tmp/absolute.swift", "./App/ContentView.swift"], in: root)
        check(filtered == ["App/ContentView.swift", "App/Broken.swift"], "verification targets keep only existing relative Swift files inside the project")
        let command = AgentTerminalVerification.command(for: filtered)
        check(command == "swiftc -parse App/ContentView.swift App/Broken.swift", "verification builds a swiftc -parse command for changed Swift files")
        let parsedSuccess = AgentTerminalVerification.parseResult(command: command ?? "", files: filtered, rawText: "Terminal output (swiftc -parse App/ContentView.swift):\nExit code: 0\n(no output)", isError: false)
        check(parsedSuccess.isSuccess && parsedSuccess.errorCount == 0, "verification parser recognizes a clean swiftc -parse result")
        let parsedFailure = AgentTerminalVerification.parseResult(command: command ?? "", files: filtered, rawText: "Terminal output (x):\nExit code: 1\nApp/Broken.swift:2:13: error: expected declaration\n", isError: true)
        check(!parsedFailure.isSuccess && parsedFailure.errorCount == 1 && parsedFailure.failureText.contains("Broken.swift"), "verification parser reports syntax diagnostics for the correction turn")
        // Nested source-root projects (StorySpark/App/... beside StorySpark.xcodeproj):
        // AgentFile/changed paths are relative to the app source folder, not the project folder.
        let nestedRoot = fm.temporaryDirectory.appendingPathComponent("iosba-verify-nested-\(UUID().uuidString)", isDirectory: true)
        let nestedSwift = nestedRoot.appendingPathComponent("StorySpark/App/ContentView.swift")
        try fm.createDirectory(at: nestedSwift.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hi\") } }\n".write(to: nestedSwift, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: nestedRoot) }
        let nestedResolved = AgentTerminalVerification.relativeSwiftFiles(["App/ContentView.swift"], in: nestedRoot)
        check(nestedResolved == ["StorySpark/App/ContentView.swift"], "verification resolves source-root-relative Swift paths in nested app folders")
        check(AgentTerminalVerification.command(for: nestedResolved) == "swiftc -parse StorySpark/App/ContentView.swift", "nested source-root verification command runs from the project folder")
        check(AgentTerminalVerification.relativeSwiftFiles(["StorySpark/App/ContentView.swift"], in: nestedRoot) == ["StorySpark/App/ContentView.swift"], "already project-relative nested Swift paths stay unchanged")
        check(AgentTerminalVerification.relativeSwiftFiles(["App/Missing.swift"], in: nestedRoot).isEmpty, "nested source lookup does not invent missing Swift files")

        AgentTerminalSettings.setEnabled(true)
        let (validResult, brokenResult, validEventOK, brokenEventOK) = await Task { @MainActor in
            let transcript = AgentTerminalTranscript()
            transcript.bind(to: root)
            let valid = await AgentTerminalVerification.run(folder: root, files: [validPath], transcript: transcript)
            let validOK = transcript.events.contains { $0.kind == .commandFinished && $0.exitCode == 0 }
            let broken = await AgentTerminalVerification.run(folder: root, files: [brokenPath], transcript: transcript)
            let brokenOK = transcript.events.contains { $0.kind == .commandFinished && ($0.exitCode ?? 0) != 0 }
            return (valid, broken, validOK, brokenOK)
        }.value
        check(validResult.isSuccess && validResult.files == [validPath] && validEventOK, "Verify with Terminal runs swiftc -parse through the terminal engine and records the clean result in the transcript")
        check(!brokenResult.isSuccess && brokenResult.errorCount > 0 && brokenEventOK, "Verify with Terminal returns syntax errors from swiftc -parse for the AI correction turn")

        await MainActor.run {
            AgentTerminalTranscriptHistory.flush()
            let saved = AgentTerminalTranscriptHistory.load(folder: root)
            check(!saved.isEmpty && saved.contains { $0.kind == .commandFinished }, "terminal transcript history saves the latest run per project in SQLite")
            let restored = AgentTerminalTranscript()
            restored.bind(to: root)
            check(restored.hasSavedHistory, "binding a project exposes its saved terminal transcript")
            restored.restoreLastTranscript()
            check(restored.events.count == saved.count && restored.plainText.contains("Terminal transcript"), "restoring the last transcript loads the saved events for copy/export")
            restored.append(AgentTerminalEvent(kind: .info, title: "Queued save before clear", folder: root.path))
            restored.clearTranscript()
            check(restored.events.isEmpty && AgentTerminalTranscriptHistory.load(folder: root).isEmpty, "clearing the transcript removes saved history for that project and waits for queued saves")
        }

        await MainActor.run {
            let backgroundTranscript = AgentTerminalTranscript()
            var stoppedIDs: [String] = []
            backgroundTranscript.setStopHandler { stoppedIDs.append($0) }
            backgroundTranscript.setBackgroundStatusHandler { id in
                AgentTerminalBackgroundStatus(id: id, command: "sleep 5", output: "working", running: true)
            }
            backgroundTranscript.append(AgentTerminalEvent(kind: .backgroundStarted, title: "Started background session bg-1", command: "sleep 5", sessionID: "bg-1"))
            backgroundTranscript.refreshBackgroundStatuses()
            check(backgroundTranscript.activeBackgroundIDs == ["bg-1"] && backgroundTranscript.backgroundStatuses["bg-1"]?.output == "working" && backgroundTranscript.backgroundStatuses["bg-1"]?.running == true, "transcript refreshes live background output and running state")
            backgroundTranscript.stopAllBackground()
            check(stoppedIDs == ["bg-1"], "transcript Stop All requests every active background session to stop")
            backgroundTranscript.append(AgentTerminalEvent(kind: .backgroundStopped, title: "Stopped background session bg-1", sessionID: "bg-1"))
            check(backgroundTranscript.activeBackgroundIDs.isEmpty, "transcript clears background running state after the stop event")
            backgroundTranscript.clearStopHandler()
            backgroundTranscript.clearBackgroundStatusHandler()
        }

        let statusSession = AgentTerminalSession(rootURL: root, approval: { _ in .allowOnce })
        defer { statusSession.close() }
        let bgStarted = await statusSession.execute(AgentToolCall(id: "p5-bg", name: "terminal", arguments: "{\"command\":\"echo live-output; sleep 5\",\"background\":true}"))
        check(!bgStarted.isError && bgStarted.text.contains("bg-1"), "background terminal session starts for live status test")
        try? await Task.sleep(nanoseconds: 300_000_000)
        let status = statusSession.backgroundStatus(id: "bg-1")
        check(status?.running == true && (status?.output ?? "").contains("live-output"), "terminal session exposes live background output and running state to the transcript")
        statusSession.close()
    } catch {
        check(false, "Phase 5 agent terminal fixture error: \(error)")
    }

}
