import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testexternalAgentsExternalAgentsSQLiteTableAgentIdTokensRunner() async {
    // MARK: External Agents (external_agents SQLite table, agent.<id> tokens, runner CLI/ACP, cancellation)
    SettingsDatabase.resetAll()
    ExternalAgentStore.seedBuiltInsIfNeeded()

    // SSE event parsing — including the Agent Zero bridge case where
    // URLSession.bytes.lines delivers no empty separator lines, so several
    // data: events arrive merged into one payload (the 1.18.1 fix).
    let sseRoleChunk = #"data: {"id":"chatcmpl-bridge-1","object":"chat.completion.chunk","created":1798781166,"model":"agent-zero","choices":[{"index":0,"delta":{"role":"assistant"},"finish_reason":null}]}"#
    let sseContentChunk = #"data: {"id":"chatcmpl-bridge-2","object":"chat.completion.chunk","created":1798781166,"model":"agent-zero","choices":[{"index":0,"delta":{"content":"NEED_FILES: Components/DesignTokens.swift, Components/EntryRow.swift"},"finish_reason":null}]}"#
    let sseFinishChunk = #"data: {"id":"chatcmpl-bridge-3","object":"chat.completion.chunk","created":1798781166,"model":"agent-zero","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}"#
    let sseDone = #"data: [DONE]"#
    let roleEventOnly = ExternalAgentRunner.parseSSEEvent(eventData: [String(sseRoleChunk.dropFirst(5))])
    check(roleEventOnly.delta.isEmpty && roleEventOnly.errors.isEmpty, "SSE role-only chunk yields no delta and no error")
    let contentEvent = ExternalAgentRunner.parseSSEEvent(eventData: [String(sseContentChunk.dropFirst(5))])
    check(contentEvent.delta == "NEED_FILES: Components/DesignTokens.swift, Components/EntryRow.swift", "SSE content chunk yields its delta text")
    let mergedBridgeWire = ExternalAgentRunner.parseSSEEvent(eventData: [
        String(sseRoleChunk.dropFirst(5)), String(sseContentChunk.dropFirst(5)), String(sseFinishChunk.dropFirst(5)), String(sseDone.dropFirst(5)),
    ])
    check(mergedBridgeWire.delta == "NEED_FILES: Components/DesignTokens.swift, Components/EntryRow.swift" && mergedBridgeWire.errors.isEmpty, "merged SSE events without blank separators (Agent Zero bridge wire) still yield every content delta")
    let sseErrorEvent = ExternalAgentRunner.parseSSEEvent(eventData: [#"{"error":{"message":"Agent Zero HTTP 503: connection failed","type":"bridge_error"}}"#])
    check(sseErrorEvent.delta.isEmpty && sseErrorEvent.errors == ["Agent Zero HTTP 503: connection failed"], "SSE error event surfaces its message")
    let sseDoneOnly = ExternalAgentRunner.parseSSEEvent(eventData: ["[DONE]"])
    check(sseDoneOnly.delta.isEmpty && sseDoneOnly.errors.isEmpty, "[DONE] payload yields nothing")

    // File-reference replies (Agent Zero §§include) are rejected with an
    // actionable paste-the-contents message (the 1.18.2 fix).
    var includeReferenceRejected = false
    do {
        _ = try CodingAgent.validateFilesForTesting([AgentFile(path: "Components/DesignTokens.swift", contents: "§§include(/a0/usr/workdir/documents/journal-polish/v2/Components/DesignTokens.swift)")], appName: "Journal", adapting: true)
    } catch { includeReferenceRejected = true }
    check(includeReferenceRejected, "file-reference replies (§§include) are rejected instead of being parsed as app sources")
    let adaptContract = CodingAgent.adaptSystemPromptForTesting(
        NewProjectRequest(name: "Journal", organization: "com.example", minimum: "18.0", devices: .phone, destination: URL(fileURLWithPath: "/tmp")),
        context: ProjectAdaptContext(appName: "Journal", bundleID: "com.example.Journal", minimum: "18.0", devices: "iPhone", files: [], frameworkPluginID: nil, selectedDevicePluginIDs: []))
    check(adaptContract.contains("Paste the complete Swift source INSIDE each ===FILE: block"), "adapt contract tells the agent to paste full file contents inside the blocks")

    let seededAgents = ExternalAgentStore.all()
    check(seededAgents.count == 5 && seededAgents.allSatisfy { $0.builtIn && !$0.enabled }, "the built-in external agent presets (including remote server/VPS and A0 Lite) are seeded into external_agents disabled")
    check(seededAgents.contains { $0.name == "Claude Code (CLI)" && $0.transport == .cliSubprocess && $0.executableOrURL == "claude" && $0.arguments == ["-p", "--output-format", "text"] }, "Claude Code built-in preset stores claude with -p --output-format text")
    check(seededAgents.contains { $0.name == "Agent Client Protocol (ACP)" && $0.transport == .acpStdio && $0.executableOrURL == "opencode" && $0.arguments == ["acp"] }, "ACP built-in preset stores opencode acp over acp_stdio")
    check(seededAgents.contains { $0.name == "Agent Zero (Local / VPS)" && $0.transport == .agentZeroBridge && $0.executableOrURL == "http://192.168.188.110:30080" && $0.arguments.isEmpty }, "Agent Zero built-in preset uses the app-managed bridge transport with the Agent Zero server URL")
    check(seededAgents.contains { $0.id == ExternalAgentStore.remotePresetID && $0.name == "Remote Agent (Server / VPS)" && $0.transport == .httpEndpoint && $0.executableOrURL.hasPrefix("https://") && !$0.enabled && $0.builtIn }, "Remote Agent (Server / VPS) built-in preset is seeded disabled with an https endpoint")
    check(seededAgents.contains { $0.id == ExternalAgentStore.a0LiteID && $0.name == "A0 Lite (Local / Remote)" && $0.transport == .acpStdio && $0.executableOrURL == "a0lite" && $0.arguments == ["acp"] }, "A0 Lite built-in preset stores a0lite acp over acp_stdio for local use")
    check(SettingsDatabase.bool(forKey: ExternalAgentStore.seededBuiltInsKey, default: false) && SettingsDatabase.bool(forKey: ExternalAgentStore.remoteSeededKey, default: false) && SettingsDatabase.bool(forKey: ExternalAgentStore.a0LiteSeededKey, default: false) && SettingsDatabase.externalAgentCount() == 5, "built-in, remote and A0 Lite preset seeding are recorded once in the settings table flags")
    check(ExternalAgentStore.normalizedHTTPEndpoint("https://vps.example.com") == "https://vps.example.com/v1/chat/completions", "remote base URL is normalized to /v1/chat/completions")
    check(ExternalAgentStore.normalizedHTTPEndpoint("https://vps.example.com:8443/v1/") == "https://vps.example.com:8443/v1/chat/completions", "remote /v1 base URL is normalized to /v1/chat/completions")
    check(ExternalAgentStore.normalizedHTTPEndpoint("https://vps.example.com/v1/chat/completions") == "https://vps.example.com/v1/chat/completions", "full remote chat completions URL is kept unchanged")
    ExternalAgentStore.seedBuiltInsIfNeeded()
    check(SettingsDatabase.externalAgentCount() == 5, "seeding again does not duplicate built-in, remote or A0 Lite external agents")

}

func testagentZeroAppManagedBridgeTransportMultipleInstances() async {
    // MARK: Agent Zero (app-managed bridge transport, multiple instances)
    check(ExternalAgentStore.normalizedAgentZeroServerURL("http://192.168.188.110:30080") == "http://192.168.188.110:30080", "a bare Agent Zero server URL is kept as scheme://host:port")
    check(ExternalAgentStore.normalizedAgentZeroServerURL("http://192.168.188.110:30080/v1/chat/completions") == "http://192.168.188.110:30080", "a pasted Agent Zero chat-completions URL is reduced to the server address")
    check(ExternalAgentStore.normalizedAgentZeroServerURL("https://a0.example.com/v1/") == "https://a0.example.com", "a remote VPS Agent Zero /v1 base is reduced to the server address")
    check(ExternalAgentStore.normalizedAgentZeroServerURL("not a url") == "not a url", "an unparseable Agent Zero URL is returned untouched for validation to reject")
    check(!ExternalAgentTransport.agentZeroBridge.usesArguments && ExternalAgentTransport.httpEndpoint.usesArguments && ExternalAgentTransport.cliSubprocess.usesArguments, "the Agent Zero transport hides the arguments editor, the others keep it")
    var a0Agent = ExternalAgentStore.makeCustom(name: "A0 Kitchen", transport: .agentZeroBridge, executableOrURL: "http://192.168.188.110:30081", arguments: [], modelOverride: "codex", workingDirMode: .isolatedTemp, enabled: true)!
    check(a0Agent.validationError == nil, "an Agent Zero agent with a LAN server URL validates")
    a0Agent.executableOrURL = "192.168.188.110"
    check(a0Agent.validationError != nil, "an Agent Zero URL without http(s) is rejected")
    a0Agent.executableOrURL = ""
    check(a0Agent.validationError?.contains("Agent Zero URL") == true, "an empty Agent Zero URL names the Agent Zero URL")

    // Migration: legacy http_endpoint Agent Zero profiles become app-managed bridges.
    SettingsDatabase.set(false, forKey: ExternalAgentStore.agentZeroTransportMigrationKey)
    let legacyA0 = ExternalAgentStore.makeCustom(name: "Agent Zero Upstairs", transport: .httpEndpoint, executableOrURL: "http://192.168.188.110:30082/v1/chat/completions", arguments: [], modelOverride: "codex", workingDirMode: .isolatedTemp, enabled: true)!
    _ = ExternalAgentStore.save(legacyA0)
    let legacyLoopback = ExternalAgentStore.makeCustom(name: "Old Hermes Loopback", transport: .httpEndpoint, executableOrURL: "http://127.0.0.1:50001/v1/chat/completions", arguments: [], modelOverride: nil, workingDirMode: .isolatedTemp, enabled: false)!
    _ = ExternalAgentStore.save(legacyLoopback)
    let legacyRemote = ExternalAgentStore.makeCustom(name: "Remote VPS worker", transport: .httpEndpoint, executableOrURL: "https://vps.example.com/v1/chat/completions", arguments: [], modelOverride: nil, workingDirMode: .isolatedTemp, enabled: false)!
    _ = ExternalAgentStore.save(legacyRemote)
    let migratedAgents = ExternalAgentStore.all()
    check(migratedAgents.first(where: { $0.id == legacyA0.id })?.transport == .agentZeroBridge && migratedAgents.first(where: { $0.id == legacyA0.id })?.executableOrURL == "http://192.168.188.110:30082", "a legacy Agent Zero http_endpoint profile migrates to the bridge transport with the server address")
    check(migratedAgents.first(where: { $0.id == legacyLoopback.id })?.transport == .agentZeroBridge && (migratedAgents.first(where: { $0.id == legacyLoopback.id })?.executableOrURL ?? "-") == "", "the old self-referencing loopback preset URL is cleared so the user is prompted for the Agent Zero address")
    check(migratedAgents.first(where: { $0.id == legacyRemote.id })?.transport == .httpEndpoint, "a remote VPS http_endpoint profile is not migrated to the Agent Zero transport")
    check(SettingsDatabase.bool(forKey: ExternalAgentStore.agentZeroTransportMigrationKey, default: false), "the Agent Zero transport migration is recorded once in the settings table")
    // remove the migration fixtures so later agent-count assertions stay exact
    _ = ExternalAgentStore.delete(id: legacyA0.id)
    _ = ExternalAgentStore.delete(id: legacyLoopback.id)
    _ = ExternalAgentStore.delete(id: legacyRemote.id)
    check(SettingsDatabase.externalAgentCount() == 5, "migration fixtures are removed again after the migration checks")

    // Bridge instance management: one process per Agent Zero instance, ports
    // allocated from 50001, reuse by upstream, foreign ports skipped.
    final class BridgeStateBox {
        var up: [Int: String] = [:]
        var foreign: Set<Int> = []
        var started: [(port: Int, serverURL: String)] = []
    }
    let bridgeState = BridgeStateBox()
    let savedBridgeSession = AgentZeroBridge.healthSession
    let savedBridgeStarter = AgentZeroBridge.processStarter
    AgentZeroBridge.healthSession = mockSession()
    MockURLProtocol.handler = { request in
        guard let url = request.url, url.path == "/health", let port = url.port else { throw URLError(.cannotConnectToHost) }
        if bridgeState.foreign.contains(port) {
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data("{\"ok\":true}".utf8))
        }
        guard let upstream = bridgeState.up[port] else { throw URLError(.cannotConnectToHost) }
        let payload = "{\"ok\":true,\"bridge\":\"agent-zero-bridge\",\"upstream\":\"\(upstream)\",\"upstream_ok\":true}"
        return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data(payload.utf8))
    }
    AgentZeroBridge.processStarter = { port, serverURL, _ in
        bridgeState.started.append((port, serverURL))
        bridgeState.up[port] = serverURL
        return true
    }
    let serverKitchen = "http://192.168.188.110:30080"
    let serverUpstairs = "http://192.168.188.111:30080"
    do {
        let urlA = try await AgentZeroBridge.ensureRunning(agentID: "a0-kitchen", serverURL: serverKitchen, apiKey: "key-a")
        check(urlA.absoluteString == "http://127.0.0.1:50001/v1/chat/completions" && bridgeState.started.count == 1 && bridgeState.started[0].port == 50001, "the first Agent Zero instance starts on port 50001")
        let urlB = try await AgentZeroBridge.ensureRunning(agentID: "a0-upstairs", serverURL: serverUpstairs, apiKey: "key-b")
        check(urlB.absoluteString == "http://127.0.0.1:50002/v1/chat/completions" && bridgeState.started.count == 2 && bridgeState.started[1].port == 50002 && bridgeState.started[1].serverURL == serverUpstairs, "a second Agent Zero instance gets its own bridge on the next port")
        let urlAKitchen2 = try await AgentZeroBridge.ensureRunning(agentID: "a0-kitchen-copy", serverURL: serverKitchen, apiKey: "key-a")
        check(urlAKitchen2.absoluteString == "http://127.0.0.1:50001/v1/chat/completions" && bridgeState.started.count == 2, "another agent pointing at the same Agent Zero server reuses the running bridge instance")
        let urlAagain = try await AgentZeroBridge.ensureRunning(agentID: "a0-kitchen", serverURL: serverKitchen, apiKey: "key-a")
        check(urlAagain == urlA && bridgeState.started.count == 2, "the same agent reuses its assigned healthy instance without restarting")
        bridgeState.foreign.insert(50003)
        let urlAchanged = try await AgentZeroBridge.ensureRunning(agentID: "a0-kitchen", serverURL: "http://192.168.188.112:30080", apiKey: "key-a")
        check(urlAchanged.absoluteString == "http://127.0.0.1:50004/v1/chat/completions" && bridgeState.started.last?.port == 50004, "a changed Agent Zero server starts a new instance and a foreign port is skipped")
    } catch {
        check(false, "Agent Zero bridge instance management failed: \(error.localizedDescription)")
    }
    setenv("IOSBA_DISABLE_AGENT_ZERO_BRIDGE", "1", 1)
    do {
        _ = try await AgentZeroBridge.ensureRunning(agentID: "a0-disabled", serverURL: "http://192.168.188.110:30099", apiKey: "")
        check(false, "the Agent Zero bridge kill switch should have thrown")
    } catch {
        check(true, "the Agent Zero bridge kill switch (IOSBA_DISABLE_AGENT_ZERO_BRIDGE) refuses to start instances")
    }
    unsetenv("IOSBA_DISABLE_AGENT_ZERO_BRIDGE")
    AgentZeroBridge.stopAll()
    check(AgentZeroBridge.runningInstanceCount == 0, "stopAll stops every managed Agent Zero bridge instance")
    AgentZeroBridge.processStarter = savedBridgeStarter
    AgentZeroBridge.healthSession = savedBridgeSession
    MockURLProtocol.handler = nil

    var customAgent = ExternalAgentStore.makeCustom(name: "CLI Test Agent", transport: .cliSubprocess, executableOrURL: "/tmp/mock-cli", arguments: ["--flag", "value"], modelOverride: "test-model", workingDirMode: .isolatedTemp, enabled: true)!
    check(ExternalAgentStore.save(customAgent) && SettingsDatabase.externalAgentCount() == 6, "external agent profile is inserted into the external_agents SQLite table")
    var loadedAgent = ExternalAgentStore.agent(id: customAgent.id)!
    check(loadedAgent.name == "CLI Test Agent" && loadedAgent.transport == .cliSubprocess && loadedAgent.arguments == ["--flag", "value"] && loadedAgent.modelOverride == "test-model" && loadedAgent.enabled, "external agent profile round-trips arguments, transport, model and enabled state from SQLite")
    loadedAgent.enabled = false
    check(ExternalAgentStore.save(loadedAgent) && ExternalAgentStore.agent(id: customAgent.id)?.enabled == false, "external agent toggle updates the SQLite row")
    let duplicatedAgent = ExternalAgentStore.duplicate(loadedAgent)
    check(duplicatedAgent.id != loadedAgent.id && duplicatedAgent.name == "CLI Test Agent Copy" && !duplicatedAgent.enabled && !duplicatedAgent.builtIn && SettingsDatabase.externalAgentCount() == 7, "duplicating an external agent creates a disabled custom copy row")
    check(ExternalAgentStore.delete(id: duplicatedAgent.id) && SettingsDatabase.externalAgentCount() == 6 && ExternalAgentStore.agent(id: duplicatedAgent.id) == nil, "deleting an external agent removes its external_agents row")
    check(ExternalAgentStore.delete(id: "../../etc/passwd"), "deleting a nonexistent external agent id is handled safely")

    // Tokens belong only to the tokens table under agent.<id>, never the profile row.
    check(ExternalAgentStore.saveToken("synthetic-agent-token-1234", for: loadedAgent), "external agent token is saved in the protected SQLite tokens table")
    check(SettingsDatabase.token(account: "agent.\(loadedAgent.id)") == "synthetic-agent-token-1234" && AITokenStore.read(account: "agent.\(loadedAgent.id)") == "synthetic-agent-token-1234", "agent.<id> token is isolated in the tokens table")
    let masked = ExternalAgentStore.maskedToken(for: loadedAgent) ?? ""
    check(masked == "•••• 1234" && !masked.contains("synthetic") && !ExternalAgentStore.tokenStatus(for: loadedAgent).contains("synthetic-agent-token"), "external agent token is masked to the last 4 characters")
    let row = SettingsDatabase.externalAgent(id: loadedAgent.id)!
    let rowText = [row.name, row.executableOrURL, row.argumentsJSON, row.modelOverride ?? "", row.transport, row.workingDirMode].joined(separator: "|")
    check(!rowText.contains("synthetic-agent-token-1234"), "external agent token never appears in the external_agents table row")

    // Enabled external agents appear in the per-prompt choice catalog; disabled ones do not.
    loadedAgent.enabled = true
    _ = ExternalAgentStore.save(loadedAgent)
    let agentChoices = PromptAgentCatalog.choices(from: [], externalAgents: ExternalAgentStore.enabledAgents())
    check(agentChoices.contains { $0.id == "agent:\(loadedAgent.id)" && $0.displayName.contains("External · CLI Test Agent") && $0.externalAgent?.modelOverride == "test-model" }, "enabled external agents are included in the prompt provider/model picker choices")
    loadedAgent.enabled = false
    _ = ExternalAgentStore.save(loadedAgent)
    let disabledChoices = PromptAgentCatalog.choices(from: [], externalAgents: ExternalAgentStore.enabledAgents())
    check(!disabledChoices.contains { $0.id == "agent:\(loadedAgent.id)" }, "disabled external agents are hidden from the prompt picker choices")
    loadedAgent.enabled = true
    _ = ExternalAgentStore.save(loadedAgent)

    // No extra config/auth files in Application Support from external agent profiles or tokens.
    let appSupportAfter = Set((appSupportFolder.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) }) ?? [])
    let extraSupportFiles = appSupportAfter.subtracting(appSupportBefore).filter { lower in
        let l = lower.lowercased()
        return l.contains("agent") || l.hasSuffix(".json") || l.hasSuffix(".plist") || l.hasSuffix(".toml")
    }
    check(extraSupportFiles.isEmpty, "external agent profiles and tokens create no JSON/plist/auth files in Application Support")

    // Mock CLI subprocess execution: stdin prompt, token env, model arg, live output.
    let mockDir = fm.temporaryDirectory.appendingPathComponent("iosba-external-agents-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    try? fm.createDirectory(at: mockDir, withIntermediateDirectories: true)
    let mockCLIPath = mockDir.appendingPathComponent("mock-cli.sh").path
    let mockCLIScript = """
    #!/bin/sh
    if [ "${1:-}" = "--version" ]; then echo "mock-cli 1.0"; exit 0; fi
    input=$(cat)
    case "$input" in *"MARKER_PROMPT"*) ;; *) echo "missing prompt" >&2; exit 5;; esac
    case "$input" in *"SYS_CONTRACT"*) ;; *) echo "missing system contract" >&2; exit 6;; esac
    case " $* " in *" --model test-model "*) ;; *) echo "missing model arg: $*" >&2; exit 7;; esac
    [ "${IOSBA_AGENT_TOKEN:-}" = "synthetic-agent-token-1234" ] || { echo "bad token env" >&2; exit 8; }
    [ "${IOSBA_AGENT_MODEL:-}" = "test-model" ] || { echo "bad model env" >&2; exit 9; }
    printf '===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text("Mock CLI") } }\n===END FILE===\n'
    """
    try? mockCLIScript.write(toFile: mockCLIPath, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockCLIPath)
    let cliAgent = ExternalAgent(id: "cli-mock", name: "Mock CLI", transport: .cliSubprocess, executableOrURL: mockCLIPath, arguments: ["-p"], modelOverride: "test-model", workingDirMode: .isolatedTemp, enabled: true, builtIn: false)
    check(ExternalAgentStore.save(cliAgent) && ExternalAgentStore.saveToken("synthetic-agent-token-1234", for: cliAgent), "mock CLI external agent and its token are saved in SQLite")
    do {
        let output = try await ExternalAgentRunner.complete(agent: cliAgent, prompt: "MARKER_PROMPT build an app", systemPrompt: "SYS_CONTRACT return ===FILE: blocks===", onOutput: nil)
        check(output.contains("===FILE: App/ContentView.swift===") && output.contains("Text(\"Mock CLI\")"), "mock CLI subprocess receives the combined prompt on stdin and returns its ===FILE response")
    } catch {
        check(false, "mock CLI subprocess execution failed: \(error.localizedDescription)")
    }
    do {
        let testMessage = try await ExternalAgentRunner.testConnection(agent: cliAgent)
        check(testMessage.contains("mock-cli.sh") && testMessage.contains("mock-cli 1.0"), "Test Connection reports the CLI executable and version")
    } catch {
        check(false, "Test Connection CLI failed: \(error.localizedDescription)")
    }

    // Mock ACP stdio agent: initialize -> session/new -> session/prompt + streamed update.
    let mockACPPath = mockDir.appendingPathComponent("mock-acp.py").path
    let mockACPScript = """
    #!/usr/bin/env python3
    import sys, json

    def send(obj):
        sys.stdout.write(json.dumps(obj) + chr(10))
        sys.stdout.flush()

    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except Exception:
            continue
        method = obj.get("method")
        ident = obj.get("id")
        if method == "initialize":
            send({"jsonrpc": "2.0", "id": ident, "result": {"protocolVersion": 1, "agentInfo": {"name": "MockACP", "version": "1.0"}}})
        elif method == "session/new":
            send({"jsonrpc": "2.0", "id": ident, "result": {"sessionId": "mock-session"}})
        elif method == "session/prompt":
            text = chr(10).join(["===FILE: App/ContentView.swift===", "import SwiftUI", "struct ContentView: View { var body: some View { Text('Mock ACP') } }", "===END FILE==="])
            send({"jsonrpc": "2.0", "method": "session/update", "params": {"update": {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": text}}}})
            send({"jsonrpc": "2.0", "id": ident, "result": {"stopReason": "end_turn"}})
    """
    try? mockACPScript.write(toFile: mockACPPath, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockACPPath)
    let acpAgent = ExternalAgent(id: "acp-mock", name: "Mock ACP", transport: .acpStdio, executableOrURL: mockACPPath, arguments: [], modelOverride: nil, workingDirMode: .isolatedTemp, enabled: true, builtIn: false)
    check(ExternalAgentStore.save(acpAgent), "mock ACP external agent is saved in SQLite")
    do {
        let acpOutput = try await ExternalAgentRunner.complete(agent: acpAgent, prompt: "Build via ACP", systemPrompt: "SYS", onOutput: nil)
        check(acpOutput.contains("===FILE: App/ContentView.swift===") && acpOutput.contains("Mock ACP"), "mock ACP stdio agent completes initialize, session/new and session/prompt and streams its file block")
        let acpTest = try await ExternalAgentRunner.testConnection(agent: acpAgent)
        check(acpTest.contains("ACP initialize OK") && acpTest.contains("MockACP"), "ACP Test Connection reports the initialized agent")
    } catch {
        check(false, "mock ACP execution failed: \(error.localizedDescription)")
    }

    // Task cancellation terminates the subprocess and throws CancellationError.
    let slowPath = mockDir.appendingPathComponent("slow-cli.sh").path
    let slowScript = "#!/bin/sh\ncat >/dev/null\nexec sleep 30\n"
    try? slowScript.write(toFile: slowPath, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slowPath)
    let slowAgent = ExternalAgent(id: "slow-mock", name: "Slow Mock", transport: .cliSubprocess, executableOrURL: slowPath, arguments: [], modelOverride: nil, workingDirMode: .isolatedTemp, enabled: true, builtIn: false)
    _ = ExternalAgentStore.save(slowAgent)
    let slowTask = Task { try await ExternalAgentRunner.complete(agent: slowAgent, prompt: "Start and wait", systemPrompt: nil, onOutput: nil) }
    try? await Task.sleep(nanoseconds: 200_000_000)
    slowTask.cancel()
    do {
        _ = try await slowTask.value
        check(false, "cancelling an external agent task stops the subprocess")
    } catch is CancellationError {
        check(true, "cancelling an external agent task stops the subprocess and throws CancellationError")
    } catch {
        check(Task.isCancelled || (error as? CancellationError) != nil, "cancelling an external agent task stops the subprocess and throws CancellationError")
    }
    try? fm.removeItem(at: mockDir)
    _ = ExternalAgentStore.delete(id: cliAgent.id)
    check(SettingsDatabase.token(account: "agent.\(cliAgent.id)") == nil, "deleting an external agent also removes its agent.<id> token from the tokens table")

}
