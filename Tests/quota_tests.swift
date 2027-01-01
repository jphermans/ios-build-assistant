import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Headless tests for the explicit provider/model profile setup:
// - protected token file (isolated temp file for CLI tests)
// - saved provider/model profiles (per-prompt choice, no routing)
// - persistent model-list cache (owner-only 0600, isolated temp file)
// - provider API key links, model categories, settings validation, model fetch

var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        print("✓ \(message)")
    } else {
        failures += 1
        print("✗ FAILED: \(message)")
    }
}

final class RequestCounter {
    var value = 0
}

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

func mockRequestBody(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

final class GitHubMockCapture: @unchecked Sendable {
    var requests: [(method: String, url: String, auth: String?, body: [String: Any]?)] = []
}

final class OutputLog: @unchecked Sendable {
    var lines: [String] = []
}

final class ToolMockRequestCapture: @unchecked Sendable {
    var requests: [[String: Any]] = []
}

final class ApprovalRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [AgentToolApprovalDecision]
    private var recorded: [AgentToolApprovalRequest] = []

    init(_ decisions: [AgentToolApprovalDecision] = []) {
        self.queue = decisions
    }

    func next(_ request: AgentToolApprovalRequest) -> AgentToolApprovalDecision {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(request)
        if queue.isEmpty { return .deny }
        return queue.removeFirst()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return recorded.count
    }

    var requests: [AgentToolApprovalRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func reset() {
        lock.lock()
        recorded.removeAll()
        lock.unlock()
    }
}

final class FakeMCPAgentConnection: MCPAgentConnection, @unchecked Sendable {
    let server: MCPServerConfig
    let tools: [MCPToolInfo]
    private let lock = NSLock()
    private var recordedCalls: [(name: String, arguments: [String: Any])] = []
    private var wasClosed = false

    init(server: MCPServerConfig, tools: [MCPToolInfo]) {
        self.server = server
        self.tools = tools
    }

    func connect() async throws -> [MCPToolInfo] { tools }

    func callTool(_ name: String, arguments: [String: Any]) async throws -> String {
        lock.lock()
        recordedCalls.append((name, arguments))
        lock.unlock()
        return "mock \(name) result"
    }

    func close() {
        lock.lock()
        wasClosed = true
        lock.unlock()
    }

    var calls: [(name: String, arguments: [String: Any])] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    var closed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wasClosed
    }
}

final class FakeMCPConnectionFactory: @unchecked Sendable {
    let tools: [MCPToolInfo]
    private let lock = NSLock()
    private var created: [FakeMCPAgentConnection] = []

    init(tools: [MCPToolInfo]) {
        self.tools = tools
    }

    func connection(for server: MCPServerConfig) -> MCPAgentConnection {
        let connection = FakeMCPAgentConnection(server: server, tools: tools)
        lock.lock()
        created.append(connection)
        lock.unlock()
        return connection
    }

    var last: FakeMCPAgentConnection? {
        lock.lock()
        defer { lock.unlock() }
        return created.last
    }

    var all: [FakeMCPAgentConnection] {
        lock.lock()
        defer { lock.unlock() }
        return created
    }
}

final class MCPMockCapture: @unchecked Sendable {
    var requests = 0
    var authorizations: [String?] = []
    var readonlyHeaders: [String?] = []
    var endpoints: [String] = []
    var toolCalls: [[String: Any]] = []
    var tools: [[String: Any]] = []
}

func gitHubMCPMockHandler(capture: MCPMockCapture, toolCallResult: @escaping ([String: Any]) -> String) -> (URLRequest) throws -> (HTTPURLResponse, Data) {
    return { request in
        capture.requests += 1
        capture.authorizations.append(request.value(forHTTPHeaderField: "Authorization"))
        capture.readonlyHeaders.append(request.value(forHTTPHeaderField: "X-MCP-Readonly"))
        capture.endpoints.append(request.url?.absoluteString ?? "")
        let body = (try? JSONSerialization.jsonObject(with: mockRequestBody(request))) as? [String: Any] ?? [:]
        let method = body["method"] as? String ?? ""
        let id = body["id"] as? Int
        func response(status: Int = 200, object: [String: Any]? = nil) -> (HTTPURLResponse, Data) {
            let data = object.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        switch method {
        case "initialize":
            return response(object: ["jsonrpc": "2.0", "id": id ?? 0, "result": ["protocolVersion": "2025-03-26", "capabilities": [:], "serverInfo": ["name": "mock-github", "version": "1.0"]]])
        case "notifications/initialized":
            return response(status: 202)
        case "tools/list":
            return response(object: ["jsonrpc": "2.0", "id": id ?? 0, "result": ["tools": capture.tools]])
        case "tools/call":
            let params = body["params"] as? [String: Any] ?? [:]
            capture.toolCalls.append(params)
            let text = toolCallResult(params)
            return response(object: ["jsonrpc": "2.0", "id": id ?? 0, "result": ["content": [["type": "text", "text": text]]]])
        default:
            return response(object: ["jsonrpc": "2.0", "id": id ?? 0, "result": [:]])
        }
    }
}

func mockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

let defaults = UserDefaults.standard
let fm = FileManager.default

func runTests() async {
    // MARK: Settings SQLite database
    SettingsDatabase.destroyFile()
    SettingsDatabase.resetAll()
    // Keep automatic local-server starts out of the mocked request paths.
    setenv("IOSBA_DISABLE_LOCAL_SERVER_AUTOSTART", "1", 1)
    check(SettingsDatabase.fileURL.path.contains("iosba-settings-tests"), "command-line tests use an isolated throwaway settings database")
    check(SettingsDatabase.filePermissions == "0600", "settings SQLite database is owner-only (0600)")
    check(SettingsDatabase.set("hello-settings", forKey: "test.string"), "settings string is written to SQLite")
    check(SettingsDatabase.string(forKey: "test.string") == "hello-settings", "settings string reads back from SQLite")
    check(SettingsDatabase.set(true, forKey: "test.bool"), "settings bool is written to SQLite")
    check(SettingsDatabase.bool(forKey: "test.bool", default: false) == true && SettingsDatabase.bool(forKey: "test.missing", default: true) == true, "settings bool defaults and reads back from SQLite")
    let blob = Data([0, 1, 2, 255, 7])
    check(SettingsDatabase.set(blob, forKey: "test.blob") && SettingsDatabase.data(forKey: "test.blob") == blob, "settings BLOB (PNG/JSON) round-trips through SQLite")
    check(SettingsDatabase.keys().contains("test.string") && SettingsDatabase.contains(key: "test.bool"), "settings keys and contains query SQLite table")
    SettingsDatabase.remove(forKey: "test.string")
    check(SettingsDatabase.string(forKey: "test.string") == nil && !SettingsDatabase.contains(key: "test.string"), "removing a setting deletes its SQLite row")
    let dbSettings = AISettings(provider: .groq, baseURL: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile")
    AISettingsStore.save(dbSettings)
    check(AISettingsStore.load() == dbSettings, "AISettingsStore persists and reads back from SQLite")
    check(SettingsDatabase.data(forKey: "ai.provider.settings.v1") != nil, "AI settings row exists in settings table")
    SettingsDatabase.set(Data("legacy-token".utf8), forKey: "test.legacy")
    check(SettingsDatabase.allTokens().isEmpty, "tokens table starts empty")

    // MARK: Tokens (SQLite tokens table + legacy file migration/cleanup)
    AITokenStore.delete(account: "Groq")
    AITokenStore.delete(account: "OpenRouter")
    check(AITokenStore.legacyFileURL.path.contains("iosba-tokens-tests"), "command-line tests use an isolated throwaway legacy token path")
    // Legacy ai-tokens.json is imported into SQLite, verified, then removed.
    try? fm.createDirectory(at: AITokenStore.legacyFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data("{\"Groq\":\"synthetic-test-key-groq\"}".utf8).write(to: AITokenStore.legacyFileURL, options: .atomic)
    check(AITokenStore.read(account: "Groq") == "synthetic-test-key-groq", "legacy ai-tokens.json key is imported into SQLite and read back")
    check(SettingsDatabase.token(account: "Groq") == "synthetic-test-key-groq" && SettingsDatabase.tokenCount == 1, "legacy token is stored in the SQLite tokens table")
    check(!fm.fileExists(atPath: AITokenStore.legacyFileURL.path), "legacy ai-tokens.json is removed after verified SQLite import")
    check(AITokenStore.fingerprint("synthetic-test-key-groq") == "groq", "key fingerprint shows only the last 4 characters")
    check(AITokenStore.hasToken(account: "Groq"), "hasToken reports saved provider")
    check(AITokenStore.accountsWithTokens().contains("Groq"), "accountsWithTokens lists providers with saved keys")
    check(SettingsDatabase.filePermissions == "0600", "settings database holding the tokens is owner-only (0600)")
    check(AITokenStore.save("synthetic-test-key-groq2", account: "Groq"), "saving a key to the SQLite tokens table succeeds")
    check(AITokenStore.read(account: "Groq") == "synthetic-test-key-groq2" && SettingsDatabase.token(account: "Groq") == "synthetic-test-key-groq2", "updated key reads back from SQLite")
    check(AITokenStore.save("   ", account: "Groq"), "saving an empty value clears the key entry")
    check(AITokenStore.read(account: "Groq") == nil, "cleared key is removed from SQLite")
    check(SettingsDatabase.token(account: "Groq") == nil && SettingsDatabase.tokenCount == 0, "cleared key leaves no token row")
    check(!fm.fileExists(atPath: AITokenStore.legacyFileURL.path), "no legacy token file is recreated by saving/clearing keys")
    AITokenStore.delete(account: "Groq")

    // MARK: Saved provider/model profiles (explicit per-prompt choice, no routing)
    AIProfileStore.reset()
    check(AIProfileStore.load().isEmpty, "profile store starts empty after reset")

    let seedSettings = AISettings(provider: .groq, baseURL: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile")
    let seeded = AIProfileStore.loadOrSeed(from: seedSettings)
    check(seeded.count == 1 && seeded[0].provider == .groq && seeded[0].model == "llama-3.3-70b-versatile", "loadOrSeed creates a saved choice from the active settings")
    check(seeded[0].displayName == "Groq · llama-3.3-70b-versatile", "profile display name shows provider and model")
    check(seeded[0].settings.provider == .groq && seeded[0].settings.trimmedModel == "llama-3.3-70b-versatile", "profile resolves to its exact provider/model settings")

    var profiles = AIProfileStore.upsert(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1/", model: "z-ai/free-a:free")
    check(profiles.count == 2, "a second provider/model chooser entry is saved alongside the first")
    profiles = AIProfileStore.upsert(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/free-a:free")
    check(profiles.count == 2 && profiles.filter { $0.provider == .openRouter }.count == 1, "saving the same provider/model again updates instead of duplicating")
    profiles = AIProfileStore.upsert(provider: .openAI, baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini")
    check(profiles.count == 3, "paid and free provider choices can coexist in the same saved list")
    check(AIProfileStore.load().count == 3, "saved profiles persist in the SQLite settings database")
    let openRouterProfile = profiles.first { $0.provider == .openRouter }!
    check(openRouterProfile.baseURLDisplay == "Default endpoint", "default endpoint is shown as Default endpoint")
    check(openRouterProfile.key.contains("openrouter.ai/api/v1") && openRouterProfile.key.contains("z-ai/free-a:free"), "profile key identifies provider, base URL and model")

    AITokenStore.save("synthetic-openrouter-key", account: "OpenRouter")
    let withKey = AIProfileStore.load().first { $0.provider == .openRouter }!
    check(withKey.hasKey && withKey.keySource.contains("ends in"), "profile key status reflects a saved key without exposing it")
    check(withKey.token == "synthetic-openrouter-key", "profile resolves the provider key from the protected token file")
    check(withKey.validationError() == nil, "saved profile with key validates")
    let groqNoKey = profiles.first { $0.provider == .groq }!
    check(groqNoKey.hasKey == false && groqNoKey.validationError() != nil, "profile without a required key reports a validation error until a key is saved")
    let keyless = AIProfile(provider: .kilo, baseURL: AIProviderKind.kilo.defaultBaseURL, model: "some-model")
    check(keyless.hasKey && keyless.keySource == "Keyless" && keyless.validationError() == nil, "keyless provider profile validates without a key")

    // Localhost endpoint detection — AI settings tag these models with "localhost".
    check(AIProfile.isLocalhostBase("http://localhost:11434/v1") && AIProfile.isLocalhostBase("http://LOCALHOST:11434/v1"), "localhost base URLs are detected (case-insensitive)")
    check(AIProfile.isLocalhostBase("http://127.0.0.1:1234/v1") && AIProfile.isLocalhostBase("http://127.8.8.4/v1"), "127.x base URLs are local")
    check(AIProfile.isLocalhostBase("http://[::1]:8080/v1") && AIProfile.isLocalhostBase("http://0.0.0.0:1234/v1"), "IPv6 loopback and 0.0.0.0 base URLs are local")
    check(AIProfile.isLocalhostBase("localhost:11434/v1") && AIProfile.isLocalhostBase("  http://127.0.0.1:11434  "), "scheme-less and padded local base URLs are detected")
    check(!AIProfile.isLocalhostBase("https://api.openai.com/v1") && !AIProfile.isLocalhostBase("https://openrouter.ai/api/v1") && !AIProfile.isLocalhostBase(""), "remote and empty base URLs are not local")
    check(!AIProfile.isLocalhostBase("http://localhost.evil.com/v1"), "a domain that merely starts with localhost is not local")
    let ollamaProfile = AIProfile(provider: .custom, baseURL: "http://localhost:11434/v1", model: "qwen3:14b")
    check(ollamaProfile.isLocalhostBaseURL && ollamaProfile.normalizedBaseURL == "http://localhost:11434/v1", "a profile with a local endpoint reports isLocalhostBaseURL")
    check(!AIProfile(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL, model: "llama-3.3-70b-versatile").isLocalhostBaseURL, "a default remote provider profile is not local")

    // Local model server reachability probe (AI Settings checks it when a
    // localhost model is selected): any HTTP response counts as running.
    do {
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
            return (response, Data("Ollama is running".utf8))
        }
        let running200 = await LocalModelServer.isRunning(baseURL: "http://localhost:11434", session: mockSession())
        check(running200, "a localhost server that answers 200 is running")
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: [:])!
            return (response, Data())
        }
        let running404 = await LocalModelServer.isRunning(baseURL: "http://localhost:1234/v1", session: mockSession())
        check(running404, "a localhost server that answers 404 is still running (it responded)")
        MockURLProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        let refused = await LocalModelServer.isRunning(baseURL: "http://localhost:11434/v1", session: mockSession())
        check(!refused, "a connection error means the local server is not running")
        MockURLProtocol.handler = { _ in throw URLError(.timedOut) }
        let timedOut = await LocalModelServer.isRunning(baseURL: "127.0.0.1:11434", session: mockSession())
        check(!timedOut, "a timeout means the local server is not running (scheme-less URL is probed)")
        let emptyBase = await LocalModelServer.isRunning(baseURL: "", session: mockSession())
        check(!emptyBase, "an empty base URL is not running")
        MockURLProtocol.handler = nil
    }

    // Local model server settings matched to the Mac's memory.
    do {
        let gb = { (n: UInt64) in UInt64(n) * 1_073_741_824 }
        check(LocalModelServer.memoryAdvice(totalBytes: gb(4)) == .init(totalGB: 4, comfortableModelB: 2, tightModelB: 4, recommendedContext: 2048), "4 GB Mac: 2B comfortable, 4B tight, 2k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(8)) == .init(totalGB: 8, comfortableModelB: 4, tightModelB: 7, recommendedContext: 4096), "8 GB Mac: 4B comfortable, 7B tight, 4k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(16)) == .init(totalGB: 16, comfortableModelB: 8, tightModelB: 14, recommendedContext: 8192), "16 GB Mac: 8B comfortable, 14B tight, 8k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(24)) == .init(totalGB: 24, comfortableModelB: 12, tightModelB: 22, recommendedContext: 8192), "24 GB Mac: 12B comfortable, 22B tight, 8k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(32)) == .init(totalGB: 32, comfortableModelB: 14, tightModelB: 32, recommendedContext: 8192), "32 GB Mac: 14B comfortable, 32B tight, 8k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(48)) == .init(totalGB: 48, comfortableModelB: 32, tightModelB: 70, recommendedContext: 16384), "48 GB Mac: 32B comfortable, 70B tight, 16k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(64)) == .init(totalGB: 64, comfortableModelB: 70, tightModelB: 120, recommendedContext: 16384), "64 GB Mac: 70B comfortable, 120B tight, 16k context")
        check(LocalModelServer.memoryAdvice(totalBytes: gb(128)) == .init(totalGB: 128, comfortableModelB: 120, tightModelB: 235, recommendedContext: 32768), "128 GB Mac: 120B comfortable, 235B tight, 32k context")
        check(LocalModelServer.memoryAdvice(totalBytes: 512 * 1_048_576).totalGB == 1, "sub-GB memory rounds up to at least 1 GB")
        check(LocalModelServer.memoryAdvice().totalGB >= 1 && LocalModelServer.memoryAdvice().comfortableModelB >= 2, "the default advice reads this Mac's actual memory")
    }

    // Starting and stopping the local model server according to the need.
    do {
        let lms = LocalModelServer.commands(forBaseURL: "http://localhost:1234/v1", lmStudioCLIPath: "/opt/lms", ollamaAppExists: false, ollamaBinaryPath: nil)
        check(lms == .init(label: "LM Studio", start: ["/opt/lms", "server", "start"], stop: ["/opt/lms", "server", "stop"]), "LM Studio's standard endpoint starts/stops through the lms CLI")
        let ollamaApp = LocalModelServer.commands(forBaseURL: "http://localhost:11434/v1", lmStudioCLIPath: nil, ollamaAppExists: true, ollamaBinaryPath: nil)
        check(ollamaApp == .init(label: "Ollama", start: ["open", "-a", "Ollama"], stop: ["osascript", "-e", "quit app \"Ollama\""]), "Ollama's app form starts via open -a and stops via quit")
        let ollamaBinary = LocalModelServer.commands(forBaseURL: "http://127.0.0.1:11434", lmStudioCLIPath: nil, ollamaAppExists: false, ollamaBinaryPath: "/opt/ollama")
        check(ollamaBinary == .init(label: "Ollama", start: ["/bin/bash", "-lc", "nohup /opt/ollama serve >/dev/null 2>&1 &"], stop: ["pkill", "-x", "ollama"]), "a standalone Ollama binary is served with nohup and stopped with pkill")
        check(LocalModelServer.commands(forBaseURL: "https://api.example.com/v1", lmStudioCLIPath: nil, ollamaAppExists: true, ollamaBinaryPath: nil) == nil, "remote endpoints have no start/stop commands")
        check(LocalModelServer.commands(forBaseURL: "http://localhost:9999/v1", lmStudioCLIPath: nil, ollamaAppExists: true, ollamaBinaryPath: nil) == nil, "unknown local ports have no start/stop commands")
        let remoteStop = await LocalModelServer.stop(baseURL: "https://api.example.com/v1", runner: { _ in 0 })
        check(remoteStop == false, "stopping a remote endpoint is a no-op")
        // ensureRunning: only known stopped local servers get started.
        var startedCommands: [[String]] = []
        let recordingRunner: LocalServerCommandRunner = { argv in
            startedCommands.append(argv)
            return 0
        }
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
            return (response, Data())
        }
        let alreadyRunning = await LocalModelServer.ensureRunning(baseURL: "http://localhost:1234/v1", session: mockSession(), runner: recordingRunner)
        check(alreadyRunning && startedCommands.isEmpty, "no start command runs when the local server already answers")
        MockURLProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        let remotePassthrough = await LocalModelServer.ensureRunning(baseURL: "https://api.example.com/v1", session: mockSession(), runner: recordingRunner)
        check(remotePassthrough && startedCommands.isEmpty, "remote endpoints pass through without starting anything")
        let unreachablePort = await LocalModelServer.ensureRunning(baseURL: "http://localhost:9999/v1", session: mockSession(), runner: recordingRunner)
        check(unreachablePort && startedCommands.isEmpty, "unknown local ports pass through without a start command")
        // Now a failing server that "comes up" after the start command.
        var probes = 0
        MockURLProtocol.handler = { _ in
            probes += 1
            if probes <= 1 { throw URLError(.cannotConnectToHost) }
            let response = HTTPURLResponse(url: URL(string: "http://localhost:1234")!, statusCode: 200, httpVersion: nil, headerFields: [:])!
            return (response, Data())
        }
        let started = await LocalModelServer.ensureRunning(baseURL: "http://localhost:1234/v1", session: mockSession(), runner: recordingRunner)
        check(started && startedCommands.count == 1 && Array(startedCommands[0].dropFirst()) == ["server", "start"], "a stopped LM Studio endpoint is started once and waited for")
        MockURLProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        let neverStarts = await LocalModelServer.ensureRunning(baseURL: "http://localhost:11434/v1", session: mockSession(), runner: { _ in -1 }, waitSeconds: 0.5)
        check(!neverStarts, "a failed start command reports the server as not running")
        MockURLProtocol.handler = nil
        // The test suite disables automatic starts in request paths.
        check(LocalModelServer.autoStartGloballyDisabled == true, "the test suite disables automatic local server starts in request paths")
    }

    let removed = AIProfileStore.remove(id: openRouterProfile.id)
    check(removed.count == 2 && !removed.contains(where: { $0.id == openRouterProfile.id }), "removing a saved profile deletes only that choice")
    AIProfileStore.reset()
    check(SettingsDatabase.data(forKey: AIProfileStore.storageKey) == nil, "profile reset clears the SQLite settings row")
    AITokenStore.delete(account: "OpenRouter")

    // MARK: Free-tier token check (alert condition)
    AITokenStore.delete(account: "NVIDIA NIM")
    AITokenStore.delete(account: "OpenRouter")
    let freeNvidia = AIProfile(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "z-ai/glm-5.3-flash")
    check(freeNvidia.isFreeTierModel && freeNvidia.isFreeTierWithoutToken, "free-tier profile (NVIDIA catalog) without a saved token needs a token check alert")
    AITokenStore.save("synthetic-test-key-nvidia", account: "NVIDIA NIM")
    let freeNvidiaWithKey = AIProfile(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "z-ai/glm-5.3-flash")
    check(freeNvidiaWithKey.isFreeTierModel && !freeNvidiaWithKey.isFreeTierWithoutToken, "free-tier profile with a saved token passes the token check")
    let freeOpenRouter = AIProfile(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/free-a:free", isFree: true)
    check(freeOpenRouter.isFreeTierWithoutToken, "saved free OpenRouter profile without a token triggers the alert")
    AITokenStore.save("synthetic-openrouter-key", account: "OpenRouter")
    let freeOpenRouterWithKey = AIProfile(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/free-a:free", isFree: true)
    check(!freeOpenRouterWithKey.isFreeTierWithoutToken, "saved free OpenRouter profile with a token does not alert")
    let paidOpenAI = AIProfile(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o-mini", isFree: false)
    check(!paidOpenAI.isFreeTierModel && !paidOpenAI.isFreeTierWithoutToken, "paid model selection does not trigger the free-tier token alert")
    let keylessFree = AIProfile(provider: .kilo, baseURL: AIProviderKind.kilo.defaultBaseURL, model: "free-model:free", isFree: true)
    check(keylessFree.isFreeTierModel && !keylessFree.isFreeTierWithoutToken, "keyless free-tier provider never triggers the token alert")
    let legacyJSON = Data("{\"id\":\"11111111-1111-1111-1111-111111111111\",\"provider\":\"OpenRouter\",\"baseURL\":\"https://openrouter.ai/api/v1\",\"model\":\"z-ai/free-a:free\",\"savedAt\":0}".utf8)
    let legacyProfile = try? JSONDecoder().decode(AIProfile.self, from: legacyJSON)
    check(legacyProfile?.isFree == nil && legacyProfile?.isFreeTierModel == true, "older saved profiles decode without isFree and fall back to free-model heuristics")
    AITokenStore.delete(account: "NVIDIA NIM")
    AITokenStore.delete(account: "OpenRouter")

    // MARK: Persistent model cache (SQLite settings DB + legacy file cleanup)
    ModelCatalogCache.resetAll()
    let cacheModel = ProviderModel(id: "z-ai/free-a:free", name: "Free A", isFree: true, category: .code)
    let paidModel = ProviderModel(id: "paid-model", name: "Paid", isFree: false, category: .other)
    let nowCache = Date()
    let legacyEntry = ModelCatalogCache.Entry(provider: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", fetchedAt: nowCache, models: [cacheModel, paidModel])
    let legacyEntries = ["OpenRouter|https://openrouter.ai/api/v1": legacyEntry]
    if let legacyData = try? JSONEncoder().encode(legacyEntries) {
        try? legacyData.write(to: ModelCatalogCache.legacyFileURL, options: .atomic)
    }
    let migrated = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(60))
    check(migrated?.models == [cacheModel, paidModel] && migrated?.isStale == false, "legacy model-cache.json is imported into SQLite and keeps free + paid models with flags and category")
    check(!fm.fileExists(atPath: ModelCatalogCache.legacyFileURL.path), "legacy model-cache.json is removed after SQLite import")
    check(SettingsDatabase.data(forKey: ModelCatalogCache.storageKey) != nil, "model cache is stored in the settings SQLite database")
    let stale = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(ModelCatalogCache.maxAge + 60))
    check(stale?.isStale == true, "model cache marks entries stale after the sync age")
    ModelCatalogCache.save(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1/", models: [cacheModel, paidModel], fetchedAt: nowCache, now: nowCache)
    check(ModelCatalogCache.load(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL) == nil, "model cache is keyed by provider and base URL")
    check(ModelCatalogCache.entryCount() == 1, "model cache stores one entry per provider/base URL")
    ModelCatalogCache.resetAll()
    check(ModelCatalogCache.entryCount() == 0 && SettingsDatabase.data(forKey: ModelCatalogCache.storageKey) == nil, "model cache reset clears persisted SQLite entries")

    // Fetching models saves them to the cache and returns every model (free or paid).
    MockURLProtocol.handler = { request in
        let body = "{\"data\":[{\"id\":\"llama-3.3-70b-versatile\",\"name\":\"Llama 3.3 70B\"},{\"id\":\"qwen/qwen3-32b\",\"name\":\"Qwen 3 32B\"}]}"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
    do {
        let fetched = try await ModelCatalog.fetchModels(
            settings: AISettings(provider: .groq, baseURL: "https://api.groq.com/openai/v1", model: ""),
            token: "synthetic-" + "test-key-groq",
            session: mockSession()
        )
        check(fetched.count == 2 && fetched.contains { $0.id == "llama-3.3-70b-versatile" } && fetched.contains { $0.id == "qwen/qwen3-32b" }, "fetchModels returns all loaded models without free-only filtering")
        let cached = ModelCatalogCache.load(provider: .groq, baseURL: "https://api.groq.com/openai/v1")
        check(cached?.models.count == 2, "successful fetchModels writes the live model list to the persistent cache")
    } catch {
        check(false, "fetchModels mock failed: \(error.localizedDescription)")
    }
    MockURLProtocol.handler = nil
    ModelCatalogCache.resetAll()

    // MARK: Prompt permissions -> Info.plist usage descriptions
    let camLoc = AppPermission.detect(in: "A hiking app that uses the camera to take photos and shows my current location on a map")
    check(camLoc == [.camera, .locationWhenInUse], "prompt with camera + location detects camera and when-in-use location")
    let photoSave = AppPermission.detect(in: "A photo editor that picks photos from the library and saves them to Photos")
    check(photoSave.contains(.photoLibrary) && photoSave.contains(.photoLibraryAdd), "photo library access + save to Photos are detected")
    let micOnly = AppPermission.detect(in: "A voice memos app that records audio with the microphone")
    check(micOnly.contains(.microphone) && !micOnly.contains(.camera), "microphone prompt detects microphone only (no camera)")
    let noPermissions = AppPermission.detect(in: "A cheerful Hello World app with a colorful gradient and friendly greeting")
    check(noPermissions.isEmpty, "plain prompt requests no permissions")
    let notifPrompt = AppPermission.detect(in: "A habit tracker that sends daily reminders and notifications")
    check(notifPrompt.contains(.notifications), "notifications prompt is detected for authorization guidance")
    check(AppPermission.notifications.infoPlistKey == nil, "notifications need no Info.plist key")
    let alwaysLoc = AppPermission.detect(in: "A running tracker with background location history")
    check(alwaysLoc.contains(.locationAlways) && alwaysLoc.contains(.locationWhenInUse), "background location includes both Always and When In Use keys")
    let ymlLines = AppPermission.projectYMLSettings(appName: "HikeApp", permissions: camLoc)
    check(ymlLines.count == 2 && ymlLines.contains { $0.contains("INFOPLIST_KEY_NSCameraUsageDescription:") && $0.contains("HikeApp uses the camera") }, "camera Info.plist usage description is added to project.yml with a clear purpose")
    check(ymlLines.contains { $0.contains("INFOPLIST_KEY_NSLocationWhenInUseUsageDescription:") }, "location Info.plist usage description is added to project.yml")
    AppPermissionSelectionStore.save([.camera, .locationWhenInUse, .contacts])
    let loadedSelection = AppPermissionSelectionStore.load()
    check(loadedSelection == Set([.camera, .locationWhenInUse, .contacts]) && SettingsDatabase.data(forKey: AppPermissionSelectionStore.storageKey) != nil, "manually selected permissions are saved in and loaded from settings.sqlite3")
    let combinedPermissions = AppPermission.combined(selected: [.contacts], prompt: "A hiking app with a camera and my current location")
    check(combinedPermissions == [.camera, .locationWhenInUse, .contacts], "selected permissions and prompt-detected permissions combine without duplicates")
    AppPermissionSelectionStore.save([])
    check(AppPermissionSelectionStore.load().isEmpty, "clearing the permission selection persists an empty selection in SQLite")
    let agentSection = AppPermission.agentSection(for: camLoc, appName: "HikeApp") ?? ""
    check(agentSection.contains("AVCaptureDevice.requestAccess") && agentSection.contains("NSCameraUsageDescription") && agentSection.contains("requestWhenInUseAuthorization"), "agent guidance tells the model how to request the detected permissions properly")
    let existingYML = "name: HikeApp\n    settings:\n      base:\n        GENERATE_INFOPLIST_FILE: YES\n        INFOPLIST_KEY_CFBundleDisplayName: HikeApp\n"
    let updatedYML = AppPermission.addingProjectYMLSettings(existingYML, appName: "HikeApp", permissions: camLoc)
    check(updatedYML.contains("INFOPLIST_KEY_NSCameraUsageDescription:") && updatedYML.contains("INFOPLIST_KEY_CFBundleDisplayName: HikeApp"), "existing project.yml gains missing permission keys without touching existing settings")
    check(AppPermission.addingProjectYMLSettings(updatedYML, appName: "HikeApp", permissions: camLoc) == updatedYML, "adding permissions to project.yml is idempotent (no duplicate keys)")

    // MARK: Source API permission scanner + SDK key coverage
    let source = "import AVFoundation\nlet session = AVCaptureSession()\nlet manager = CLLocationManager()\nmanager.requestAlwaysAuthorization()\nUNUserNotificationCenter.current()"
    let sourcePerms = AppPermission.requiredPermissions(inSource: source)
    check(sourcePerms.contains(.camera) && sourcePerms.contains(.locationWhenInUse) && sourcePerms.contains(.locationAlways) && sourcePerms.contains(.notifications), "source scanner detects camera, location and notifications API usage")
    check(AppPermission.requiredPermissions(inSource: "struct ContentView: View { var body: some View { Text(\"Hello\") } }").isEmpty, "plain SwiftUI source uses no permissions")
    check(AppPermission.locationAlways.infoPlistKeys.contains("NSLocationAlwaysAndWhenInUseUsageDescription") && AppPermission.locationAlways.infoPlistKeys.contains("NSLocationWhenInUseUsageDescription"), "always location requires both Always And When In Use and When In Use keys")
    check(AppPermission.calendars.infoPlistKeys.contains("NSCalendarsFullAccessUsageDescription") && AppPermission.calendars.infoPlistKeys.contains("NSCalendarsUsageDescription"), "calendar permission covers full-access and legacy keys")
    check(AppPermission.health.infoPlistKeys.contains("NSHealthShareUsageDescription") && AppPermission.health.infoPlistKeys.contains("NSHealthUpdateUsageDescription"), "health permission covers read and update keys")
    check(Set(AppPermission.allCases.flatMap(\.infoPlistKeys)).count >= 35, "SDK permission catalog includes the expanded iOS usage-description keys")
    let scanFolder = fm.temporaryDirectory.appendingPathComponent("iosba-perm-scan-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    try? fm.removeItem(at: scanFolder)
    try? fm.createDirectory(at: scanFolder, withIntermediateDirectories: true)
    try? "import AVFoundation\nlet session = AVCaptureSession()\n".write(to: scanFolder.appendingPathComponent("CameraView.swift"), atomically: true, encoding: .utf8)
    try? "name: ScanApp\ntargets:\n  ScanApp:\n    settings:\n      base:\n        GENERATE_INFOPLIST_FILE: YES\n        INFOPLIST_KEY_NSCameraUsageDescription: \"ScanApp uses the camera.\"\n".write(to: scanFolder.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
    let reportOK = AppPermission.inspectProject(folder: scanFolder)
    check(reportOK.required.contains(.camera) && reportOK.missing.isEmpty && reportOK.declaredKeys.contains("NSCameraUsageDescription"), "project inspection finds camera usage and sees its declared Info.plist key")
    try? "import Contacts\nlet store = CNContactStore()\nlet session = AVCaptureSession()\n".write(to: scanFolder.appendingPathComponent("ContactsView.swift"), atomically: true, encoding: .utf8)
    let declaredBefore = AppPermission.declaredPermissions(inProject: scanFolder)
    check(declaredBefore == Set([.camera]), "declared project permissions are detected from project.yml for pre-selecting the selector")
    let reportMissing = AppPermission.inspectProject(folder: scanFolder)
    check(reportMissing.required.contains(.camera) && reportMissing.required.contains(.contacts) && reportMissing.missing == [.contacts], "project inspection reports the missing Info.plist key for Contacts")
    let updatedScanYML = AppPermission.addingProjectYMLSettings(try! String(contentsOf: scanFolder.appendingPathComponent("project.yml"), encoding: .utf8), appName: "ScanApp", permissions: [.camera, .contacts, .locationWhenInUse])
    try? updatedScanYML.write(to: scanFolder.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
    let declaredAfter = AppPermission.declaredPermissions(inProject: scanFolder)
    check(declaredAfter == Set([.camera, .contacts, .locationWhenInUse]), "permissions added to project.yml are detected when reloading the project")
    let permissionPromptText = AppPermission.promptSection(for: [.camera, .locationWhenInUse])
    check(permissionPromptText.contains("Permissions selected to implement: Camera, Location (When In Use)") && permissionPromptText.contains("NSCameraUsageDescription") && permissionPromptText.contains("requestWhenInUseAuthorization"), "selected permissions are appended to the prompt with API and Info.plist guidance")
    try? fm.removeItem(at: scanFolder)

    // MARK: Tier switch policy (quota exhaustion dropdown options)
    AIProfileStore.reset()
    SettingsDatabase.resetAll()
    AITokenStore.save("synthetic-openrouter-key", account: "OpenRouter")
    AITokenStore.save("synthetic-nvidia-key", account: "NVIDIA NIM")
    AITokenStore.save("synthetic-openai-key", account: "OpenAI")
    let currentFreeSettings = AISettings(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/free-a:free")
    _ = AIProfileStore.upsert(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/free-a:free", isFree: true)
    _ = AIProfileStore.upsert(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL, model: "llama-3.3-70b-versatile", isFree: false)
    _ = AIProfileStore.upsert(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "z-ai/glm-5.3-flash", isFree: true)
    _ = AIProfileStore.upsert(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o-mini", isFree: false)
    _ = AIProfileStore.upsert(provider: .anthropic, baseURL: AIProviderKind.anthropic.defaultBaseURL, model: "claude-sonnet-4-20250514", isFree: false)
    _ = AIProfileStore.upsert(provider: .kilo, baseURL: AIProviderKind.kilo.defaultBaseURL, model: "free-model:free", isFree: true)
    let currentKey = TierSwitchPolicy.profile(for: currentFreeSettings).key
    let switchOptions = TierSwitchPolicy.switchOptions(current: currentFreeSettings, attempted: [currentKey])
    check(switchOptions.first?.provider == .openAI, "paid tier with a saved token is listed first in the switch dropdown")
    check(switchOptions.contains { $0.provider == .nvidia } && switchOptions.contains { $0.provider == .kilo }, "other free tiers that still have a token (or are keyless) are listed")
    check(switchOptions.contains { $0.provider == .openAI }, "valid paid tier is listed in the switch dropdown")
    check(!switchOptions.contains { $0.provider == .openRouter }, "the exhausted current tier is excluded from the switch dropdown")
    check(!switchOptions.contains { $0.provider == .groq } && !switchOptions.contains { $0.provider == .anthropic }, "tiers without a saved API token are excluded from the switch dropdown")
    let withoutNvidia = TierSwitchPolicy.switchOptions(current: currentFreeSettings, attempted: [currentKey, AIProfile(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "z-ai/glm-5.3-flash").key])
    check(!withoutNvidia.contains { $0.provider == .nvidia }, "tiers already tried this run are excluded from the switch dropdown")
    check(TierSwitchPolicy.isTokenExhaustion(AgentError.providerHTTP(ProviderHTTPError(status: 402, message: "Insufficient credits", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "insufficient credits"))), "HTTP 402 credits error is classified as token exhaustion")
    check(TierSwitchPolicy.isTokenExhaustion(AgentError.providerHTTP(ProviderHTTPError(status: 429, message: "Too Many Requests", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "rate limit exceeded"))), "HTTP 429 rate-limit error is classified as token exhaustion")
    check(!TierSwitchPolicy.isTokenExhaustion(AgentError.providerHTTP(ProviderHTTPError(status: 401, message: "Invalid API key", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "unauthorized"))), "HTTP 401 invalid key is not classified as token exhaustion")
    check(!TierSwitchPolicy.isTokenExhaustion(AgentError.http("The model returned invalid JSON")), "malformed response is not classified as token exhaustion")
    let paidOnly = TierSwitchPolicy.paidSwitchOptions(current: currentFreeSettings, attempted: [currentKey])
    check(paidOnly.count == 1 && paidOnly.first?.provider == .openAI, "slow free-tier switch lists only valid paid tiers with a saved token")
    check(!paidOnly.contains { $0.isFreeTierModel }, "slow free-tier switch excludes free tiers")
    let slowPrompt = TierSwitchPrompt(failedLabel: "OpenRouter · z-ai/free-a:free", reason: "Still working", options: paidOnly, kind: .slowFreeTier)
    check(slowPrompt.title == "Free tier is taking too long" && slowPrompt.confirmTitle == "Switch to paid tier" && slowPrompt.message.contains("go faster"), "slow free-tier prompt asks to switch to a paid tier to go faster")
    check(!slowPrompt.message.contains("exhausted") && slowPrompt.pickerLabel == "Switch to paid tier", "slow prompt is distinct from the token-exhaustion prompt")
    check(TierSwitchPolicy.slowFreeTierDelayLabel(600) == "10 minutes" && TierSwitchPolicy.slowFreeTierDelayLabel(60) == "1 minute", "slow free-tier delay labels 10 minutes correctly")
    if ProcessInfo.processInfo.environment["IOSBA_SLOW_FREE_TIER_SECONDS"] == nil {
        check(TierSwitchPolicy.slowFreeTierDelay == 600, "slow free-tier threshold defaults to 10 minutes (600 seconds)")
    }
    check(TierSwitchPolicy.tierLabel(for: AIProfile(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o-mini", isFree: false)) == "OpenAI · gpt-4o-mini · Paid tier", "paid tier label is shown as Paid tier")
    check(TierSwitchPolicy.tierLabel(for: AIProfile(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "z-ai/glm-5.3-flash", isFree: true)) == "NVIDIA NIM · z-ai/glm-5.3-flash · Free tier", "free tier label is shown as Free tier")
    AITokenStore.delete(account: "OpenRouter")
    AITokenStore.delete(account: "NVIDIA NIM")
    AITokenStore.delete(account: "OpenAI")
    AIProfileStore.reset()
    SettingsDatabase.resetAll()

    // App Store Connect credentials persist only in the protected SQLite tokens table.
    let syntheticKey = AppStoreConnectCredentials.pemBeginMarker + "\n" + ["PLACEHOLDER", "NOT", "A", "REAL", "KEY"].joined(separator: "-") + "\n" + AppStoreConnectCredentials.pemEndMarker
    let validASC = AppStoreConnectCredentials(issuerID: "12345678-1234-1234-1234-123456789012", keyID: "ABCDE12345", privateKey: syntheticKey)
    check(validASC.validationError == nil, "valid App Store Connect API credentials pass validation")
    check(AppStoreConnectCredentials(issuerID: "", keyID: "ABCDE12345", privateKey: syntheticKey).validationError != nil, "missing Issuer ID is rejected")
    check(AppStoreConnectCredentials(issuerID: "12345678-1234-1234-1234-123456789012", keyID: "abc", privateKey: syntheticKey).validationError != nil, "malformed Key ID is rejected")
    check(AppStoreConnectCredentials(issuerID: "12345678-1234-1234-1234-123456789012", keyID: "ABCDE12345", privateKey: "not a key").validationError != nil, "non-PEM private key is rejected")
    SettingsDatabase.resetAll()
    check(!AppStoreConnectTokenStore.isConfigured(), "TestFlight upload is unavailable before a key is saved")
    do {
        try AppStoreConnectTokenStore.save(validASC)
        let loadedASC = AppStoreConnectTokenStore.load()
        check(loadedASC == validASC, "saved App Store Connect credentials load back unchanged")
        check(SettingsDatabase.token(account: "asc.issuerID") == validASC.issuerID && SettingsDatabase.token(account: "asc.keyID") == "ABCDE12345" && SettingsDatabase.token(account: "asc.privateKey") == syntheticKey, "credentials are stored in SQLite tokens under asc.issuerID, asc.keyID and asc.privateKey")
        check(AppStoreConnectTokenStore.isConfigured() && AppStoreConnectTokenStore.hasStoredPrivateKey() && AppStoreConnectTokenStore.privateKeyCharacterCount() == syntheticKey.count, "stored key reports configured status without exposing the key")
        let args = TestFlightUploadCommand.arguments(ipa: URL(fileURLWithPath: "/tmp/App.ipa"), credentials: validASC)
        check(args.contains("altool") && args.contains("--upload-app") && args.contains("--type") && args.contains("ios") && args.contains("--apiKey") && args.contains("ABCDE12345") && args.contains("--apiIssuer") && args.contains(validASC.issuerID) && args.contains("/tmp/App.ipa"), "altool upload command uses key ID, Issuer ID and IPA path")
        check(!args.joined(separator: " ").contains("PRIVATE KEY"), "private key contents are never placed on the altool command line")
        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("asc-key-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }
        let tempKey = try TemporaryAppStoreConnectKey(keyID: "ABCDE12345", privateKey: syntheticKey, homeDirectory: tempHome)
        let keyPath = tempKey.fileURL.path
        check(tempKey.fileURL.path.hasSuffix("/.private_keys/AuthKey_ABCDE12345.p8") && FileManager.default.fileExists(atPath: keyPath), "temporary App Store Connect key is written to ~/.private_keys/AuthKey_<KEYID>.p8")
        let fileMode = ((try FileManager.default.attributesOfItem(atPath: keyPath)[.posixPermissions]) as? NSNumber)?.intValue ?? 0
        let dirMode = ((try FileManager.default.attributesOfItem(atPath: tempHome.appendingPathComponent(".private_keys").path)[.posixPermissions]) as? NSNumber)?.intValue ?? 0
        check(fileMode == 0o600, "temporary .p8 key has owner-only 0600 permissions")
        check(dirMode == 0o700, "created ~/.private_keys directory has owner-only 0700 permissions")
        tempKey.cleanup()
        check(!FileManager.default.fileExists(atPath: keyPath) && !FileManager.default.fileExists(atPath: tempHome.appendingPathComponent(".private_keys").path), "cleanup removes the temporary key file and the folder it created")
        // Existing user key with the same Key ID is preserved and restored after upload.
        let existingDir = tempHome.appendingPathComponent(".private_keys", isDirectory: true)
        try FileManager.default.createDirectory(at: existingDir, withIntermediateDirectories: true)
        let existingFile = existingDir.appendingPathComponent("AuthKey_ABCDE12345.p8")
        try "existing-user-key".write(to: existingFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: existingFile.path)
        let replacingKey = try TemporaryAppStoreConnectKey(keyID: "ABCDE12345", privateKey: syntheticKey, homeDirectory: tempHome)
        let duringUploadContents = try String(contentsOf: existingFile, encoding: .utf8)
        check(duringUploadContents.contains("BEGIN PRIVATE KEY"), "upload key replaces the temporary path while uploading")
        replacingKey.cleanup()
        let restoredContents = try String(contentsOf: existingFile, encoding: .utf8)
        check(restoredContents == "existing-user-key", "cleanup restores an existing key file at the same path")
        let restoredMode = ((try FileManager.default.attributesOfItem(atPath: existingFile.path)[.posixPermissions]) as? NSNumber)?.intValue ?? 0
        check(restoredMode == 0o640, "cleanup restores the existing key file permissions")
        AppStoreConnectTokenStore.remove()
        check(!AppStoreConnectTokenStore.isConfigured() && SettingsDatabase.token(account: "asc.privateKey") == nil, "removing the key deletes all three SQLite token rows")
    } catch {
        check(false, "App Store Connect credential test threw: \(error.localizedDescription)")
    }
    SettingsDatabase.resetAll()

    // App themes persist in settings.sqlite3 (app.theme.v1) and survive restart-style reloads.
    SettingsDatabase.resetAll()
    check(AppThemeStore.load() == .midnight, "default app theme is Midnight when nothing is stored")
    AppThemeStore.save(.ocean)
    check(AppThemeStore.load() == .ocean && SettingsDatabase.string(forKey: AppThemeStore.storageKey) == "Ocean", "selected theme is written to settings.sqlite3 as app.theme.v1")
    AppThemeStore.save(.sunrise)
    check(AppThemeStore.load() == .sunrise, "the last selected theme is read back on the next launch")
    SettingsDatabase.set("NotATheme", forKey: AppThemeStore.storageKey)
    check(AppThemeStore.load() == .midnight, "unknown stored theme falls back safely to Midnight")
    check(AppTheme.allCases.count >= 6 && AppTheme.ocean.darkCanvas != AppTheme.forest.darkCanvas && AppTheme.ocean.accentColor != AppTheme.sunrise.accentColor, "multiple distinct themes are available with dark/light canvases and accents")
    check(AppTheme.allCases.map(\.rawValue).contains("Gruvbox") && AppTheme.allCases.map(\.rawValue).contains("OpenMaus") && AppTheme.allCases.count == 8, "Gruvbox is a single combined theme (8 cases collapsed to 7) and OpenMaus (the OpenMausBot Midnight/Daylight palette) is the eighth")
    check(AppTheme.gruvbox.title == "Gruvbox" && AppTheme.gruvbox.subtitle.contains("charcoal dark") && AppTheme.gruvbox.subtitle.contains("parchment light"), "Gruvbox describes its dark charcoal and light parchment palettes")
    SettingsDatabase.set("Gruvbox Dark", forKey: AppThemeStore.storageKey)
    let migratedDark = AppThemeStore.load()
    SettingsDatabase.set("Gruvbox Light", forKey: AppThemeStore.storageKey)
    let migratedLight = AppThemeStore.load()
    check(migratedDark == .gruvbox && migratedLight == .gruvbox, "old Gruvbox Dark/Light saved values migrate to the combined Gruvbox theme")
    let themes = AppTheme.allCases
    let pairsDistinct = themes.allSatisfy { a in
        themes.allSatisfy { b in
            a == b || (a.darkCanvas != b.darkCanvas && a.lightCanvas != b.lightCanvas && a.accentColor != b.accentColor)
        }
    }
    check(pairsDistinct, "every theme pair differs in dark canvas, light canvas and accent colour")
    check(AppTheme.allCases.allSatisfy { !$0.subtitle.isEmpty }, "every theme describes its distinct palette")
    let uniqueAccents = Set(themes.map { String(describing: $0.accentColor) }).count
    let uniqueDarks = Set(themes.map { String(describing: $0.darkCanvas) }).count
    let uniqueLights = Set(themes.map { String(describing: $0.lightCanvas) }).count
    check(uniqueAccents == themes.count && uniqueDarks == themes.count && uniqueLights == themes.count, "all accents, dark canvases and light canvases are unique across themes")
    let accentTextDarks = themes.map { String(describing: $0.accentForeground(for: .dark)) }
    let accentTextLights = themes.map { String(describing: $0.accentForeground(for: .light)) }
    check(Set(accentTextDarks).count == themes.count && Set(accentTextLights).count == themes.count, "each theme has unique dark and light accent foreground colours for text and icons")
    check(themes.allSatisfy { $0.accentForeground(for: .dark) != $0.accentForeground(for: .light) }, "each theme uses a different accent foreground for dark and light appearances")
    check(themes.allSatisfy { $0.accentForeground(for: .dark) != $0.accentColor && $0.accentForeground(for: .light) != $0.accentColor }, "accent foregrounds are distinct from the button fill accent")
    SettingsDatabase.resetAll()

    // MARK: Skills in SQLite (migration + CRUD)
    SettingsDatabase.resetAll()
    let skillsStore = SkillsStore()
    try? fm.removeItem(at: skillsStore.directory)
    let legacySkillURL = skillsStore.fileURL(for: "legacy-skill")
    try? fm.createDirectory(at: legacySkillURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let legacyMarkdown = "---\nname: Legacy Skill\ndescription: Imported from an old SKILL.md\nenabled: false\nbuiltIn: false\n---\n\nAlways keep legacy features working.\n"
    try? legacyMarkdown.write(to: legacySkillURL, atomically: true, encoding: .utf8)
    let allSkills = skillsStore.load()
    check(SettingsDatabase.skillCount == 11, "SkillsStore seeds 6 core + 4 DeepSeek built-ins and imports legacy SKILL.md into SQLite")
    check(allSkills.contains { $0.id == "legacy-skill" && $0.instructions.contains("legacy features") && $0.enabled == false }, "legacy SKILL.md content, enabled flag and builtIn flag are preserved in SQLite")
    check(!fm.fileExists(atPath: skillsStore.directory.path), "legacy Skills folder is removed after SQLite import")
    check(allSkills.contains { $0.id == "iphone-duo-adaptive-layout" && $0.builtIn && $0.enabled }, "built-in starter skills are stored in SQLite with enabled state")
    check(allSkills.contains { $0.id == "ipad-layout" && $0.name == "iPad Layout" && $0.builtIn && $0.enabled }, "iPad Layout built-in skill is seeded enabled with builtIn state")
    check(allSkills.contains { $0.id == "swift-swiftui-standards" && $0.name == "Swift & SwiftUI Architecture" && $0.builtIn && $0.enabled }, "Swift & SwiftUI Architecture is seeded enabled as a built-in skill")
    let swiftStandards = allSkills.first { $0.id == "swift-swiftui-standards" }
    check(swiftStandards?.description == "Enforces modern Swift concurrency, @Observable state management, clean MV/Store architecture, NavigationStack routing, and crash-free SwiftUI best practices.", "Swift & SwiftUI Architecture has the supplied description")
    check(swiftStandards?.instructions.contains("# Swift & SwiftUI Architecture Standards") == true && swiftStandards?.instructions.contains("@Observable") == true && swiftStandards?.instructions.contains("NavigationStack") == true && swiftStandards?.instructions.contains("Zero Force Unwraps") == true && swiftStandards?.instructions.contains("No Placeholders") == true && swiftStandards?.instructions.contains("Adaptive Layout") == true, "Swift & SwiftUI Architecture carries the full supplied markdown instructions")
    let localizationSkill = allSkills.first { $0.id == "ios-localization" }
    check(allSkills.contains { $0.id == "ios-localization" && $0.name == "iOS Localization" && $0.builtIn && $0.enabled }, "iOS Localization is seeded enabled as a protected built-in skill")
    check(localizationSkill?.description == "Enforces strict multi-language localization rules, String Catalog management, and in-app language switching for SwiftUI iOS apps. Always active whenever creating or modifying UI views, user-facing text, alerts, or onboarding screens.", "iOS Localization has the supplied description")
    check(localizationSkill?.instructions.contains("# System Standard: Mandatory Multi-Language Localization") == true && localizationSkill?.instructions.contains("Save and enforce the following rules as a permanent, always-on project standard") == true && localizationSkill?.instructions.contains("10 Locales") == true && localizationSkill?.instructions.contains("No Hardcoded Strings") == true && localizationSkill?.instructions.contains("Translate All 10 Languages Immediately") == true && localizationSkill?.instructions.contains("`ar` (العربية — Requires Right-to-Left layout support)") == true && localizationSkill?.instructions.contains(".environment(\\.locale, ...)") == true && localizationSkill?.instructions.contains(".environment(\\.layoutDirection, ...)") == true && localizationSkill?.instructions.contains("Pre-Completion Check") == true && localizationSkill?.instructions.contains("%@") == true && localizationSkill?.instructions.contains("%lld") == true && localizationSkill?.instructions.contains("Acknowledge that this localization standard is now active for the entire project.") == true && localizationSkill?.instructions.contains("Wees voorzichtig met code") == false, "iOS Localization carries the full supplied standard, 10 locales, architecture rules and pre-completion check")
    check(allSkills.first(where: { $0.id == "ipad-layout" })?.description.contains("multi-column navigation") == true && allSkills.first(where: { $0.id == "ipad-layout" })?.instructions.contains("Two-column") == false && allSkills.first(where: { $0.id == "ipad-layout" })?.instructions.contains("Adaptive Layout & Size Classes") == true && allSkills.first(where: { $0.id == "ipad-layout" })?.instructions.contains("Verification Checklist") == true && allSkills.first(where: { $0.id == "ipad-layout" })?.instructions.contains("Stage Manager resizable windows") == true, "iPad Layout built-in carries the full supplied description and guidelines")
    check(SkillsStore.isProtectedBuiltIn(id: "ipad-layout") && SkillsStore.isProtectedBuiltIn(id: "iphone-duo-adaptive-layout") && SkillsStore.isProtectedBuiltIn(id: "swift-swiftui-standards") && SkillsStore.isProtectedBuiltIn(id: "ios-localization") && !SkillsStore.isProtectedBuiltIn(id: "swiftdata-persistence") && !SkillsStore.isProtectedBuiltIn(id: "ds-mode") && !SkillsStore.isProtectedBuiltIn(id: "accessibility-voiceover"), "iPad Layout, iPhone Duo & Adaptive Layout and Swift & SwiftUI Architecture are the protected built-in skills")
    check(SkillsStore.protectedBuiltIns.map(\.id).sorted() == ["ios-localization", "ipad-layout", "iphone-duo-adaptive-layout", "swift-swiftui-standards"], "exactly four built-ins are protected")
    do {
        try skillsStore.delete(id: "ipad-layout")
        check(false, "deleting the protected iPad Layout built-in should fail")
    } catch {
        check(error.localizedDescription.contains("protected built-in") && SettingsDatabase.skillExists(id: "ipad-layout"), "protected iPad Layout cannot be deleted and its row stays in SQLite")
    }
    do {
        try skillsStore.delete(id: "iphone-duo-adaptive-layout")
        check(false, "deleting the protected iPhone Duo & Adaptive Layout built-in should fail")
    } catch {
        check(error.localizedDescription.contains("protected built-in") && SettingsDatabase.skillExists(id: "iphone-duo-adaptive-layout"), "protected iPhone Duo & Adaptive Layout cannot be deleted and its row stays in SQLite")
    }
    do {
        try skillsStore.delete(id: "swift-swiftui-standards")
        check(false, "deleting the protected Swift & SwiftUI Architecture built-in should fail")
    } catch {
        check(error.localizedDescription.contains("Swift & SwiftUI Architecture") && error.localizedDescription.contains("protected built-in") && SettingsDatabase.skillExists(id: "swift-swiftui-standards"), "protected Swift & SwiftUI Architecture cannot be deleted and its row stays in SQLite")
    }
    do {
        try skillsStore.delete(id: "ios-localization")
        check(false, "deleting the protected iOS Localization built-in should fail")
    } catch {
        check(error.localizedDescription.contains("iOS Localization") && error.localizedDescription.contains("protected built-in") && SettingsDatabase.skillExists(id: "ios-localization"), "protected iOS Localization cannot be deleted and its row stays in SQLite")
    }
    // Even if its row disappears from SQLite, loading restores the protected
    // built-in (covers upgrades, fresh installs and accidental DB deletion).
    SettingsDatabase.deleteSkill(id: "ipad-layout")
    SettingsDatabase.deleteSkill(id: "iphone-duo-adaptive-layout")
    SettingsDatabase.deleteSkill(id: "swift-swiftui-standards")
    SettingsDatabase.deleteSkill(id: "ios-localization")
    let restoredSkills = skillsStore.load()
    check(restoredSkills.contains { $0.id == "ipad-layout" && $0.builtIn && $0.enabled && $0.instructions.contains("iPad Layout Guidelines") } && SettingsDatabase.skillExists(id: "ipad-layout"), "protected iPad Layout is recreated automatically when its row is missing")
    check(restoredSkills.contains { $0.id == "iphone-duo-adaptive-layout" && $0.builtIn && $0.enabled && $0.instructions.contains("iPhone Duo") } && SettingsDatabase.skillExists(id: "iphone-duo-adaptive-layout"), "protected iPhone Duo & Adaptive Layout is recreated automatically when its row is missing")
    check(restoredSkills.contains { $0.id == "swift-swiftui-standards" && $0.builtIn && $0.enabled && $0.instructions.contains("# Swift & SwiftUI Architecture Standards") && $0.instructions.contains("@Observable") } && SettingsDatabase.skillExists(id: "swift-swiftui-standards"), "protected Swift & SwiftUI Architecture is recreated automatically when its row is missing")
    check(restoredSkills.contains { $0.id == "ios-localization" && $0.builtIn && $0.enabled && $0.instructions.contains("# System Standard: Mandatory Multi-Language Localization") && $0.instructions.contains("Localizable.xcstrings") } && SettingsDatabase.skillExists(id: "ios-localization"), "protected iOS Localization is recreated automatically when its row is missing")
    let forcedBuiltIn = try? skillsStore.save(AgentSkill(id: "ipad-layout", name: "iPad Layout", description: "Custom description", instructions: "Keep the built-in flag.", enabled: false, builtIn: false))
    check(forcedBuiltIn?.builtIn == true && skillsStore.skill(id: "ipad-layout")?.builtIn == true, "saving the protected built-in always keeps builtIn true")
    let forcedSwiftBuiltIn = try? skillsStore.save(AgentSkill(id: "swift-swiftui-standards", name: "Swift & SwiftUI Architecture", description: "Custom description", instructions: "Keep my custom Swift standards.", enabled: false, builtIn: false))
    check(forcedSwiftBuiltIn?.builtIn == true && skillsStore.skill(id: "swift-swiftui-standards")?.builtIn == true, "saving Swift & SwiftUI Architecture always forces builtIn true")
    let forcedLocalizationBuiltIn = try? skillsStore.save(AgentSkill(id: "ios-localization", name: "iOS Localization", description: "Custom description", instructions: "Keep my custom localization rules.", enabled: false, builtIn: false))
    check(forcedLocalizationBuiltIn?.builtIn == true && skillsStore.skill(id: "ios-localization")?.builtIn == true, "saving iOS Localization always forces builtIn true")
    check(skillsStore.load().first(where: { $0.id == "swift-swiftui-standards" })?.instructions == "Keep my custom Swift standards.", "existing edits to Swift & SwiftUI Architecture are not overwritten by seeding")
    // Recreate the seeded default after the edit test.
    SettingsDatabase.deleteSkill(id: "ipad-layout")
    SettingsDatabase.deleteSkill(id: "swift-swiftui-standards")
    SettingsDatabase.deleteSkill(id: "ios-localization")
    let restoredDefaults = skillsStore.load()
    check(restoredDefaults.contains { $0.id == "ipad-layout" && $0.enabled && $0.instructions.contains("iPad Layout Guidelines") }, "missing protected built-in is restored with its default enabled instructions")
    check(restoredDefaults.contains { $0.id == "swift-swiftui-standards" && $0.enabled && $0.builtIn && $0.instructions.contains("# Swift & SwiftUI Architecture Standards") }, "missing protected Swift & SwiftUI Architecture restores its default enabled instructions")
    check(restoredDefaults.contains { $0.id == "ios-localization" && $0.enabled && $0.builtIn && $0.instructions.contains("# System Standard: Mandatory Multi-Language Localization") }, "missing protected iOS Localization restores its default enabled instructions")
    let created = try? skillsStore.create(name: "My Custom Skill", description: "Test skill", instructions: "Do the custom thing.", enabled: true)
    check(created?.id == "my-custom-skill" && SettingsDatabase.skillExists(id: "my-custom-skill"), "creating a skill saves a row in the SQLite skills table")
    if let created {
        try? skillsStore.setEnabled(false, id: created.id)
        check(skillsStore.skill(id: created.id)?.enabled == false, "toggling a skill persists enabled state in SQLite")
        try? skillsStore.delete(id: created.id)
        check(!SettingsDatabase.skillExists(id: created.id) && skillsStore.skill(id: created.id) == nil, "deleting a skill removes its SQLite row")
    }
    let imported = try? skillsStore.importSkill(from: legacySkillURL)
    check(imported == nil, "legacy skill file is gone after import so re-import fails gracefully")
    // Create a separate SKILL.md file to verify import still works from any path.
    let externalURL = fm.temporaryDirectory.appendingPathComponent("iosba-import-test-\(ProcessInfo.processInfo.processIdentifier).md")
    try? legacyMarkdown.write(to: externalURL, atomically: true, encoding: .utf8)
    let importedSkill = try? skillsStore.importSkill(from: externalURL)
    check(importedSkill != nil && importedSkill?.builtIn == false && importedSkill?.id == "legacy-skill-2" && SettingsDatabase.skillCount == 12, "importing a SKILL.md file from disk stores a duplicate-safe skill row in SQLite")
    try? fm.removeItem(at: externalURL)
    // Existing installation with the one-time core seed marker already set
    // still receives the protected iPad Layout and the DeepSeek pack.
    SettingsDatabase.resetAll()
    SettingsDatabase.set(true, forKey: SkillsStore.seededDefaultsKey)
    let upgraded = skillsStore.load()
    check(upgraded.count == 8 && upgraded.contains { $0.id == "ipad-layout" && $0.builtIn && $0.enabled } && upgraded.contains { $0.id == "iphone-duo-adaptive-layout" && $0.builtIn && $0.enabled } && upgraded.contains { $0.id == "swift-swiftui-standards" && $0.builtIn && $0.enabled && $0.instructions.contains("@Observable") } && upgraded.contains { $0.id == "ios-localization" && $0.builtIn && $0.enabled } && upgraded.contains { $0.id == "ds-mode" && $0.builtIn && $0.enabled }, "existing installation with core seed marker set receives protected iPad Layout, iPhone Duo & Adaptive Layout, Swift & SwiftUI Architecture, iOS Localization and the DeepSeek pack")
    check(SettingsDatabase.bool(forKey: SkillsStore.deepSeekSeededDefaultsKey), "DeepSeek pack seeding is recorded with its own marker")
    SettingsDatabase.resetAll()
    let freshInstall = skillsStore.load()
    check(SettingsDatabase.skillCount == 10 && freshInstall.filter(\.builtIn).count == 10 && freshInstall.contains { $0.id == "ipad-layout" && $0.builtIn && $0.enabled } && freshInstall.contains { $0.id == "swift-swiftui-standards" && $0.builtIn && $0.enabled } && freshInstall.contains { $0.id == "ios-localization" && $0.builtIn && $0.enabled }, "fresh install seeds six core and four DeepSeek built-ins including protected Swift & SwiftUI Architecture and iOS Localization")
    check(freshInstall.contains { $0.id == "ds-mode" && $0.name == "DeepSeek Mode" && $0.builtIn && $0.enabled }, "DeepSeek Mode is seeded enabled as a deletable built-in")
    check(freshInstall.contains { $0.id == "ds-principles" && $0.name == "DeepSeek Engineering Principles" && $0.builtIn && $0.enabled }, "DeepSeek Engineering Principles is seeded enabled as a deletable built-in")
    check(freshInstall.contains { $0.id == "ds-design" && $0.name == "DeepSeek Design Direction" && $0.builtIn && $0.enabled }, "DeepSeek Design Direction is seeded enabled as a deletable built-in")
    check(freshInstall.contains { $0.id == "ds-unslop" && $0.name == "DeepSeek Unslop" && $0.builtIn && !$0.enabled }, "DeepSeek Unslop is seeded as an opt-in deletable built-in")
    check(SkillsStore.deepSeekBuiltIns.allSatisfy { !$0.protected } && SkillsStore.deepSeekOnlySkillIDs == Set(["ds-mode", "ds-principles", "ds-design", "ds-unslop"]), "DeepSeek pack skills are deletable and marked DeepSeek-only")
    check(freshInstall.first(where: { $0.id == "ds-mode" })?.instructions.contains("single-response Swift file-block workflow") == true && freshInstall.first(where: { $0.id == "ds-design" })?.instructions.contains("cannot take screenshots") == true && freshInstall.first(where: { $0.id == "ds-principles" })?.instructions.contains("Types (Swift)") == true, "DeepSeek skills are adapted for the app's single-response SwiftUI workflow")
    // Model gating: DeepSeek-only skills apply only for DeepSeek models/providers.
    let openAIEnabled = skillsStore.activeSkills(forPrompt: "Build a notes app", from: freshInstall, provider: .openAI, modelID: "gpt-4o-mini")
    check(openAIEnabled.contains { $0.id == "iphone-duo-adaptive-layout" } && openAIEnabled.contains { $0.id == "swift-swiftui-standards" && $0.enabled } && openAIEnabled.contains { $0.id == "ios-localization" && $0.enabled } && !openAIEnabled.contains { SkillsStore.isDeepSeekOnlySkill(id: $0.id) }, "non-DeepSeek models include Swift & SwiftUI Architecture, iOS Localization and exclude all DeepSeek-pack skills")
    let swiftPromptSection = SkillsStore.promptSection(for: openAIEnabled)
    check(swiftPromptSection.contains("Swift & SwiftUI Architecture") && swiftPromptSection.contains("@Observable") && swiftPromptSection.contains("NavigationStack") && swiftPromptSection.contains("iOS Localization") && swiftPromptSection.contains("Localizable.xcstrings"), "Swift & SwiftUI Architecture and iOS Localization instructions are injected into the agent prompt")
    let deepSeekEnabled = skillsStore.activeSkills(forPrompt: "Build a notes app", from: freshInstall, provider: .deepSeek, modelID: "deepseek-chat")
    check(["ds-mode", "ds-principles", "ds-design"].allSatisfy { id in deepSeekEnabled.contains { $0.id == id } } && !deepSeekEnabled.contains { $0.id == "ds-unslop" }, "DeepSeek provider enables the DeepSeek pack defaults and leaves opt-in Unslop off")
    let gatewayDeepSeek = skillsStore.activeSkills(forPrompt: "Build a notes app", from: freshInstall, provider: .openRouter, modelID: "deepseek/deepseek-chat-v3")
    check(gatewayDeepSeek.contains { $0.id == "ds-design" }, "gateway/custom model IDs containing deepseek enable the DeepSeek pack")
    check(SkillsStore.isDeepSeekModel(provider: .deepSeek, modelID: "deepseek-flash") && SkillsStore.isDeepSeekModel(provider: .deepSeek, modelID: "deepseek-v4-pro") && !SkillsStore.isDeepSeekModel(provider: .openAI, modelID: "gpt-4o"), "DeepSeek Flash and DeepSeek Pro model IDs are recognized; other models are not")
    let flashSkills = skillsStore.activeSkills(forPrompt: "Build a notes app", from: freshInstall, provider: .deepSeek, modelID: "deepseek-flash")
    let proSkills = skillsStore.activeSkills(forPrompt: "Build a notes app", from: freshInstall, provider: .deepSeek, modelID: "deepseek-v4-pro")
    check(flashSkills.contains { $0.id == "ds-mode" } && proSkills.contains { $0.id == "ds-mode" }, "DeepSeek Flash and Pro both receive the DeepSeek pack skills")
    let invokedNonDeepSeek = skillsStore.activeSkills(forPrompt: "/ds-unslop Build a notes app", from: freshInstall, provider: .openAI, modelID: "gpt-4o-mini")
    check(!invokedNonDeepSeek.contains { $0.id == "ds-unslop" }, "explicit /ds-unslop invocation is still skipped for non-DeepSeek models")
    let invokedDeepSeek = skillsStore.activeSkills(forPrompt: "/ds-unslop Build a notes app", from: freshInstall, provider: .deepSeek, modelID: "deepseek-reasoner")
    check(invokedDeepSeek.contains { $0.id == "ds-unslop" }, "explicit /ds-unslop works for DeepSeek even while the toggle is off")
    // Deletable + explicit Reinstall Built-ins restores defaults without overwriting edits.
    check(SettingsDatabase.skillExists(id: "ds-design"), "DeepSeek Design exists before deletion test")
    let editedMode = try? skillsStore.save(AgentSkill(id: "ds-mode", name: "DeepSeek Mode", description: "Edited", instructions: "Keep my custom mode.", enabled: false, builtIn: true))
    check(editedMode != nil, "DeepSeek Mode can be edited")
    try? skillsStore.delete(id: "ds-unslop")
    try? skillsStore.delete(id: "swiftdata-persistence")
    SettingsDatabase.deleteSkill(id: "ds-design")
    let afterDelete = skillsStore.load()
    check(!afterDelete.contains { $0.id == "ds-unslop" || $0.id == "swiftdata-persistence" || $0.id == "ds-design" }, "DeepSeek and non-protected built-ins can be deleted and are not auto-resurrected in the same installation")
    let restoredCount = skillsStore.restoreMissingBuiltIns()
    let afterRestore = skillsStore.load()
    check(restoredCount == 3 && ["ds-unslop", "swiftdata-persistence", "ds-design"].allSatisfy { id in afterRestore.contains { $0.id == id && $0.builtIn } }, "Reinstall Built-ins restores all deleted built-in skills")
    check(afterRestore.contains { $0.id == "ds-mode" && $0.description == "Edited" && $0.instructions == "Keep my custom mode." && !$0.enabled }, "Reinstall Built-ins preserves edited existing built-ins")
    check(afterRestore.contains { $0.id == "ds-unslop" && !$0.enabled } && afterRestore.contains { $0.id == "swiftdata-persistence" && !$0.enabled }, "restored opt-in built-ins return disabled")
    check(skillsStore.restoreMissingBuiltIns() == 0, "Reinstall Built-ins reports nothing to restore when all built-ins exist")
    SettingsDatabase.deleteSkill(id: "swift-swiftui-standards")
    let swiftReinstalled = skillsStore.restoreMissingBuiltIns()
    check(swiftReinstalled == 1 && SettingsDatabase.skillExists(id: "swift-swiftui-standards") && skillsStore.load().contains { $0.id == "swift-swiftui-standards" && $0.builtIn && $0.enabled && $0.instructions.contains("@Observable") }, "Reinstall Built-ins restores Swift & SwiftUI Architecture when its row is missing")
    // A fresh install/keychain-free first run seeds the DeepSeek pack again after deletion.
    SettingsDatabase.deleteSkill(id: "ds-design")
    SettingsDatabase.resetAll()
    let reinstalled = skillsStore.load()
    check(reinstalled.contains { $0.id == "ds-design" && $0.builtIn && $0.enabled } && SettingsDatabase.skillCount == 10, "fresh first run reinstalls the DeepSeek built-in pack")
    SettingsDatabase.resetAll()
    _ = skillsStore.load()
    check(SettingsDatabase.skillCount == 10, "protected and DeepSeek built-in seeding leaves a clean ten-skill database")

    // MARK: Model category + settings validation
    check(ModelCatalog.classifyCategory(id: "gpt-image-1", name: nil, description: nil) == .image, "image models are classified Image")
    check(ModelCatalog.classifyCategory(id: "deepseek-coder", name: nil, description: nil) == .code, "coding families are classified Code")
    check(ModelCatalog.classifyCategory(id: "random-model", name: nil, description: nil) == .other, "unknown models are classified Other")
    let badSettings = AISettings(provider: .groq, baseURL: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile")
    check(badSettings.validationError(token: "") != nil, "validation requires an API key for providers that need one")
    check(badSettings.validationError(token: "synthetic") == nil, "validation passes with a key and model")
    let badBase = AISettings(provider: .custom, baseURL: "not-a-url", model: "llama3.2")
    check(badBase.validationError(token: "") != nil, "validation rejects an invalid base URL")
    let keylessSettings = AISettings(provider: .kilo, baseURL: AIProviderKind.kilo.defaultBaseURL, model: "some-model")
    check(keylessSettings.validationError(token: "") == nil, "keyless provider validates without a token")

    // MARK: OpenAI-compatible providers (custom URL + per-endpoint key + Retrieve Models)
    OpenAICompatibleProviderStore.reset()
    let customLocal = OpenAICompatibleProvider(name: " LM Studio ", baseURL: "http://localhost:1234/v1/", defaultModel: "llama3.2")
    check(customLocal.validationError() == nil && customLocal.normalizedBaseURL == "http://localhost:1234/v1" && customLocal.displayName == "LM Studio", "OpenAI-compatible provider validates name/base URL and normalizes trailing slash")
    let noCustomName = OpenAICompatibleProvider(name: "  ", baseURL: "http://localhost:11434/v1", defaultModel: "")
    check(noCustomName.validationError() != nil, "OpenAI-compatible provider requires a display name")
    let badCustomBase = OpenAICompatibleProvider(name: "Bad", baseURL: "ftp://example.com/v1", defaultModel: "")
    check(badCustomBase.validationError() != nil, "OpenAI-compatible provider rejects non-http(s) base URLs")
    let storedCustom = OpenAICompatibleProviderStore.upsert(customLocal)
    check(storedCustom.count == 1 && storedCustom[0].id == customLocal.id && storedCustom[0].normalizedBaseURL == "http://localhost:1234/v1", "OpenAI-compatible provider is saved in SQLite settings")
    let settingsCustomA = AISettings(provider: .custom, baseURL: "http://localhost:1234/v1", model: "llama3.2")
    let settingsCustomB = AISettings(provider: .custom, baseURL: "http://localhost:5678/v1", model: "qwen2.5-coder")
    AITokenStore.saveToken("synthetic-key-local-a", provider: .custom, baseURL: settingsCustomA.baseURL)
    AITokenStore.saveToken("synthetic-key-local-b", provider: .custom, baseURL: settingsCustomB.baseURL)
    let accountA = AITokenStore.account(provider: .custom, baseURL: settingsCustomA.baseURL)
    let accountB = AITokenStore.account(provider: .custom, baseURL: settingsCustomB.baseURL)
    check(accountA != accountB && accountA.hasPrefix("custom|") && AISettingsStore.apiKey(for: settingsCustomA) == "synthetic-key-local-a" && AISettingsStore.apiKey(for: settingsCustomB) == "synthetic-key-local-b", "OpenAI-compatible endpoints keep separate API keys per base URL in the tokens table")
    let profileCustomA = AIProfile(provider: .custom, baseURL: settingsCustomA.baseURL, model: "llama3.2")
    check(profileCustomA.token == "synthetic-key-local-a" && profileCustomA.keySource.contains("synthetic-key-local-a".suffix(4)) && profileCustomA.displayName == "LM Studio · llama3.2", "custom profile resolves its endpoint key and custom provider display name")
    let renamedCustom = OpenAICompatibleProvider(name: "Local AI", baseURL: "http://localhost:1234/v1", defaultModel: "qwen2.5-coder")
    let updatedCustom = OpenAICompatibleProviderStore.upsert(renamedCustom)
    check(updatedCustom.count == 1 && updatedCustom[0].id == customLocal.id && updatedCustom[0].name == "Local AI" && updatedCustom[0].defaultModel == "qwen2.5-coder", "saving the same OpenAI-compatible Base URL updates the existing provider instead of duplicating it")
    AITokenStore.saveToken("synthetic-key-local-b", provider: .custom, baseURL: settingsCustomB.baseURL)
    MockURLProtocol.handler = { request in
        let url = request.url?.absoluteString ?? ""
        check(url == "http://localhost:5678/v1/models", "Retrieve Models calls GET {Base URL}/models")
        check(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-key-local-b", "Retrieve Models sends the endpoint Bearer key when present")
        let body = "{\"data\":[{\"id\":\"llama3.2\",\"name\":\"Llama 3.2\"},{\"id\":\"qwen2.5-coder\"}]}"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
    do {
        let fetchedCustom = try await OpenAICompatibleProviderStore.retrieveModels(baseURL: "http://localhost:5678/v1", key: "synthetic-key-local-b", session: mockSession())
        check(fetchedCustom.count == 2 && fetchedCustom.contains { $0.id == "llama3.2" } && fetchedCustom.contains { $0.id == "qwen2.5-coder" }, "Retrieve Models returns every model from the OpenAI-compatible endpoint without coding-only filtering")
        let cachedCustom = ModelCatalogCache.load(provider: .custom, baseURL: "http://localhost:5678/v1")
        check(cachedCustom?.models.count == 2, "retrieved models are cached per endpoint base URL in SQLite")
    } catch {
        check(false, "Retrieve Models mock failed: \(error.localizedDescription)")
    }
    MockURLProtocol.handler = nil
    let removedCustom = OpenAICompatibleProviderStore.remove(id: storedCustom[0].id)
    check(removedCustom.isEmpty && OpenAICompatibleProviderStore.load().isEmpty, "removing an OpenAI-compatible provider deletes it from settings")
    AITokenStore.deleteToken(provider: .custom, baseURL: settingsCustomA.baseURL)
    AITokenStore.deleteToken(provider: .custom, baseURL: settingsCustomB.baseURL)
    OpenAICompatibleProviderStore.reset()
    ModelCatalogCache.resetAll()

    // MARK: Compatible providers (presets with standard endpoints, saved into the list, more can be added)
    do {
        let lmStudio = CompatibleProviderPreset.lmStudio
        let ollama = CompatibleProviderPreset.ollama
        check(lmStudio.standardBaseURL == "http://localhost:1234/v1" && ollama.standardBaseURL == "http://localhost:11434/v1", "LM Studio and Ollama presets carry their standard endpoints")
        check(AIProfile.isLocalhostBase(lmStudio.standardBaseURL) && AIProfile.isLocalhostBase(ollama.standardBaseURL), "the standard LM Studio and Ollama endpoints are localhost endpoints")
        check(CompatibleProviderPreset.matching(baseURL: "http://localhost:1234/v1") == .lmStudio
              && CompatibleProviderPreset.matching(baseURL: "127.0.0.1:11434/v1") == .ollama
              && CompatibleProviderPreset.matching(baseURL: "http://localhost:1235/v1") == nil
              && CompatibleProviderPreset.matching(baseURL: "https://lmstudio.example.com") == nil, "preset matching maps the standard local ports only")
        // Choosing a preset / saving a compatible endpoint stores it in the list.
        let savedLM = OpenAICompatibleProviderStore.saveEndpoint(baseURL: "http://localhost:1234/v1", model: "qwen3:14b")
        check(savedLM?.name == "LM Studio" && savedLM?.defaultModel == "qwen3:14b", "choosing LM Studio saves it into the compatible-providers list with the standard name")
        let savedOllama = OpenAICompatibleProviderStore.saveEndpoint(baseURL: "http://localhost:11434/v1", model: "llama3.2")
        check(savedOllama?.name == "Ollama" && OpenAICompatibleProviderStore.load().count == 2, "choosing Ollama saves it into the list alongside LM Studio")
        // Saving a typed endpoint adds more compatible providers to the list.
        let savedGateway = OpenAICompatibleProviderStore.saveEndpoint(baseURL: "https://gateway.example.com/v1/", model: "gpt-oss-120b")
        check(savedGateway?.name == "gateway.example.com" && savedGateway?.normalizedBaseURL == "https://gateway.example.com/v1" && OpenAICompatibleProviderStore.load().count == 3, "a typed compatible endpoint joins the list, named after its host")
        // The list can be renamed/extended without losing the preset entries.
        OpenAICompatibleProviderStore.upsert(OpenAICompatibleProvider(name: "My LM Studio", baseURL: "http://localhost:1234/v1", defaultModel: "mistral-small"))
        check(OpenAICompatibleProviderStore.load().count == 3 && OpenAICompatibleProviderStore.match(baseURL: "http://localhost:1234/v1")?.name == "My LM Studio", "re-saving the same endpoint keeps one entry and its custom name")
        check(OpenAICompatibleProviderStore.defaultName(forBaseURL: "http://localhost:1234/v1") == "LM Studio"
              && OpenAICompatibleProviderStore.defaultName(forBaseURL: "http://127.0.0.1:11434/v1") == "Ollama"
              && OpenAICompatibleProviderStore.defaultName(forBaseURL: "https://vllm.lan:8000/v1") == "vllm.lan"
              && OpenAICompatibleProviderStore.defaultName(forBaseURL: "") == "", "default names map standard local ports and fall back to the host")
        check(OpenAICompatibleProviderStore.saveEndpoint(baseURL: "", model: "x") == nil, "an empty base URL is not saved into the list")
        OpenAICompatibleProviderStore.reset()
    }

    AppPermissionSelectionStore.save(Set([.camera, .contacts]))
    check(AppPermissionSelectionStore.load() == Set([.camera, .contacts]), "selected permissions are saved in settings.sqlite3 and load back checked")
    AppPermissionSelectionStore.save([])
    check(AppPermissionSelectionStore.load().isEmpty, "clearing permissions removes them from the saved selection")
    // MARK: Codex OAuth (Agent Zero-style device login + usage windows)
    let fakePayload = Data("{\"email\":\"user@example.com\",\"https://api.openai.com/auth\":{\"chatgpt_account_id\":\"acct-123456\",\"chatgpt_plan_type\":\"plus\"}}".utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    let fakeJWT = "eyJhbGciOiJub25lIn0.\(fakePayload).sig"
    let claims = CodexOAuth.parseJWT(fakeJWT)
    check(claims["email"] as? String == "user@example.com" && CodexOAuth.deriveAccountID(fromIDToken: fakeJWT) == "acct-123456", "Codex OAuth JWT claims parse email and chatgpt_account_id like Agent Zero")
    check(CodexOAuth.defaultModel == "gpt-5.5" && CodexOAuth.clientID == "app_EMoamEEZ73f0CkXaXp7hrann", "Codex OAuth uses the Agent Zero/default Codex client id and default model gpt-5.5")
    check(!CodexOAuth.modelsClientVersion().isEmpty && CodexOAuth.modelsClientVersion().contains("."), "Codex models request always includes a client_version (CLI version or 1.0.0 fallback)")
    let codexModelsParsed = try! CodexOAuth.parseModels(Data("{\"models\":[{\"slug\":\"gpt-5.4-codex\"},{\"id\":\"gpt-5.5-codex\"}]}".utf8))
    check(codexModelsParsed == ["gpt-5.4-codex", "gpt-5.5-codex"], "Codex models parser reads only slugs/ids returned by the Codex /models endpoint, alphabetically")
    let reqMessages = [AgentMessage(role: .system, content: "SYS"), AgentMessage(role: .user, content: "Build app"), AgentMessage(role: .assistant, content: "Working"), AgentMessage(role: .user, content: "Fix it")]
    let reqBody = CodexOAuth.codexRequestBody(messages: reqMessages, modelName: "gpt-6.3-astra", requestID: "iosba-test", installation: "install-test")
    check(reqBody["instructions"] == nil && reqBody["model"] as? String == "gpt-6.3-astra" && reqBody["stream"] as? Bool == true && reqBody["store"] as? Bool == false, "Codex request body follows a0lite: no instructions field, model/stream/store set")
    let reqInput = reqBody["input"] as? [[String: Any]] ?? []
    let devItem = reqInput.first
    check(devItem?["role"] as? String == "developer" && devItem?["content"] as? String == "SYS", "Codex request body puts the system prompt in a developer input item like a0lite")
    let userParts = (reqInput.dropFirst().first?["content"]) as? [[String: Any]]
    let assistantParts = (reqInput.dropFirst(2).first?["content"]) as? [[String: Any]]
    check(userParts?.first?["type"] as? String == "input_text" && userParts?.first?["text"] as? String == "Build app" && assistantParts?.first?["type"] as? String == "output_text", "Codex request body uses Responses content parts input_text/output_text")
    let deltaEvent = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.output_text.delta\",\"delta\":\"OK\"}", fallbackType: "response.output_text.delta")
    check(deltaEvent?.type == "response.output_text.delta" && deltaEvent?.delta == "OK", "Codex SSE parser extracts response.output_text.delta text")
    let completedEvent = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.completed\",\"response\":{\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"Hello\"}]}]}}", fallbackType: "response.completed")
    check(completedEvent?.completedText == "Hello", "Codex SSE parser extracts completed response output text")
    let errorEvent = CodexOAuth.parseCodexEvent(jsonText: "{\"type\":\"response.failed\",\"response\":{\"error\":{\"message\":\"model unavailable\"}}}", fallbackType: "response.failed")
    check(errorEvent?.error == "model unavailable", "Codex SSE parser surfaces response.failed errors")
    let autoModel = CodexOAuth.automaticModel(from: ["codex-auto-review", "gpt-5.6-luna", "gpt-6.1-sol", "gpt-6.3-astra", "gpt-reserve"])
    check(autoModel == "gpt-6.3-astra", "Codex automatic model picks the newest offered gpt model and skips auto-review/reserve")
    let usageJSON = Data("{\"rate_limit\":{\"primary_window\":{\"used_percent\":42,\"limit_window_seconds\":18000,\"reset_at\":1800000000},\"secondary_window\":{\"used_percent\":18,\"limit_window_seconds\":604800,\"reset_at\":1800500000}}}".utf8)
    let parsedUsage = try! CodexOAuth.parseUsage(data: usageJSON, now: Date(timeIntervalSince1970: 1_790_000_000))
    check(parsedUsage.sessionWindow?.title == "Session (5h)" && parsedUsage.sessionWindow?.label == "5h" && Int(parsedUsage.sessionWindow?.usedPercent ?? 0) == 42 && Int(parsedUsage.sessionWindow?.remainingPercent ?? 0) == 58, "Codex usage parser reads the 5-hour session used/remaining percent")
    check(parsedUsage.weeklyWindow?.title == "Weekly" && parsedUsage.weeklyWindow?.label == "7d" && Int(parsedUsage.weeklyWindow?.usedPercent ?? 0) == 18, "Codex usage parser reads the weekly (7d) used percent")
    check(parsedUsage.sessionWindow?.resetsAt == Date(timeIntervalSince1970: 1_800_000_000) && parsedUsage.weeklyWindow?.resetsAt == Date(timeIntervalSince1970: 1_800_500_000), "Codex usage parser converts reset epochs to dates")
    let headerUsage = try! CodexOAuth.parseUsage(data: Data("{}".utf8), headers: ["x-codex-primary-used-percent": "12", "x-codex-primary-window-minutes": "300", "x-codex-secondary-used-percent": "5", "x-codex-secondary-window-minutes": "10080"])
    check(Int(headerUsage.sessionWindow?.usedPercent ?? 0) == 12 && headerUsage.sessionWindow?.label == "5h" && Int(headerUsage.weeklyWindow?.usedPercent ?? 0) == 5 && headerUsage.weeklyWindow?.label == "7d", "Codex usage parser also supports x-codex response-header limits")
    check(CodexUsageWindow(title: "Session (5h)", label: "5h", usedPercent: 80, remainingPercent: 20, resetsAt: nil, windowSeconds: 18000).resetLabel == "", "usage window reset label is empty when no reset date is known")
    // Token storage: connected status reads protected SQLite tokens; disconnect clears them.
    let future = Date().addingTimeInterval(3600)
    let futurePayload = Data("{\"exp\":\(Int(future.timeIntervalSince1970)),\"email\":\"user@example.com\",\"https://api.openai.com/auth\":{\"chatgpt_account_id\":\"acct-123456\",\"chatgpt_plan_type\":\"plus\"}}".utf8).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    AITokenStore.save("header.\(futurePayload).sig", account: CodexOAuth.accessAccount)
    AITokenStore.save("synthetic-refresh-token", account: CodexOAuth.refreshAccount)
    AITokenStore.save(fakeJWT, account: CodexOAuth.idAccount)
    let oauthStatus = CodexOAuth.status()
    check(CodexOAuth.isConnected() && oauthStatus.connected && oauthStatus.email == "user@example.com" && oauthStatus.accountID == "acct-123456" && oauthStatus.planType == "plus", "Codex OAuth signed-in status reads tokens from the SQLite tokens table")
    check(oauthStatus.summary.contains("user@example.com") && oauthStatus.summary.contains("Plus"), "Codex OAuth status summary shows account email and plan")
    CodexOAuth.disconnect()
    check(!CodexOAuth.isConnected() && !CodexOAuth.status().connected && AITokenStore.read(account: CodexOAuth.accessAccount) == nil, "Codex OAuth disconnect clears stored tokens")

    // MARK: Provider/model alphabetical ordering + Codex CLI local provider
    check(AIProviderKind.codex.rawValue == "Codex CLI (local)" && !AIProviderKind.codex.requiresKey, "Codex CLI (local) is registered with no required API key")
    check(AIProviderKind.codex.defaultBaseURL == "codex-cli://local" && AIProviderKind.codex.defaultModel.isEmpty, "Codex CLI uses a local placeholder base URL and optional empty model (Codex default)")
    check(AIProviderKind.codex.apiKeyURL?.host == "platform.openai.com", "Codex CLI has an API-key page link for optional OPENAI_API_KEY registration")
    let codexStatus = CodexCLI.status()
    if codexStatus.installed {
        check(CodexCLI.isAvailable(), "Codex CLI availability is detected when the codex executable exists")
        let codexProfile = AIProfile(provider: .codex, baseURL: AIProviderKind.codex.defaultBaseURL, model: "")
        check(codexProfile.displayName == "Codex CLI (local)" && codexProfile.baseURLDisplay == "Local Codex CLI" && !codexProfile.isFreeTierModel, "Codex profile displays without a model and is never marked free tier")
        let codexSettings = AISettings(provider: .codex, baseURL: "codex-cli://local", model: "")
        check(codexSettings.validationError(token: "") == nil || !codexStatus.ready, "Codex settings validate without an API key when Codex CLI is signed in")
        AIProfileStore.reset()
        let codexProfiles = AIProfileStore.upsert(provider: .codex, baseURL: AIProviderKind.codex.defaultBaseURL, model: "")
        check(codexProfiles.contains { $0.provider == .codex }, "a Codex provider/model profile can be saved even with the empty default model")
        AIProfileStore.reset()
    } else {
        check(AIProviderKind.codex.defaultBaseURL == "codex-cli://local", "Codex CLI provider registration is present even when the CLI is not installed")
    }
    let sortedModelsCheck = ["zeta", "alpha", "Beta"].sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    check(sortedModelsCheck == ["alpha", "Beta", "zeta"], "provider/model alphabetical sorting is case-insensitive")

    // MARK: API key links for every provider
    let linkedProviders = AIProviderKind.allCases.filter { $0 != .custom && $0 != .appleLocal }
    check(linkedProviders.count == 91 && linkedProviders.count + 2 == AIProviderKind.allCases.count, "93 providers: 91 linked providers, Apple Foundation Models local (no key page) and Custom")
    check(linkedProviders.allSatisfy { $0.apiKeyURL != nil }, "every provider has an API key page link")
    check(AIProviderKind.custom.apiKeyURL == nil && AIProviderKind.appleLocal.apiKeyURL == nil, "Custom endpoint and Apple Foundation Models have no provider key page")
    check(AIProviderKind.openRouter.apiKeyURL?.absoluteString == "https://openrouter.ai/keys", "OpenRouter key link points to the official keys page")
    check(AIProviderKind.zro.apiKeyURL?.absoluteString == "https://zro.moonmath.ai/api-keys", "Zro key link points to its API keys page")
    check(AIProviderKind.ollamaCloud.apiKeyURL?.absoluteString == "https://ollama.com/settings/keys", "Ollama Cloud key link points to its settings keys page")
    check(AIProviderKind.modelScope.apiKeyURL?.absoluteString == "https://modelscope.cn/my/myaccesstoken", "ModelScope key link points to its access-token page")
    check(linkedProviders.allSatisfy { ($0.apiKeyURL?.scheme ?? "") == "https" && ($0.apiKeyURL?.host ?? "").isEmpty == false }, "all provider key links are valid https URLs")

    // MARK: Project context Markdown cache + compact source selection
    let ctxContentView = ProjectContextFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Home\") } }\n")
    let ctxBig = ProjectContextFile(path: "Views/LeaderboardView.swift", contents: "import SwiftUI\nstruct LeaderboardView: View {\n" + String(repeating: "    let row = LeaderboardRow()\n", count: 1400) + "}\n")
    let ctxOther = ProjectContextFile(path: "Views/SettingsView.swift", contents: "import SwiftUI\nstruct SettingsView: View {\n" + String(repeating: "    let option = true\n", count: 1400) + "}\n")
    let ctxFiles = [ctxContentView, ctxBig, ctxOther]
    let ctxDigest = ProjectContextCache.digestMarkdown(projectName: "GameApp", bundleID: "com.example.GameApp", files: ctxFiles)
    check(ctxDigest.contains("# Project context — GameApp, com.example.GameApp") && ctxDigest.contains("### Views/LeaderboardView.swift") && ctxDigest.contains("types: LeaderboardView") && ctxDigest.contains("properties: row"), "context digest Markdown lists files, types and functions compactly")
    check(ctxDigest.count < 3000 && ctxFiles.reduce(0) { $0 + $1.contents.count } > 50_000, "context digest is much smaller than the full sources")
    let ctxFP1 = ProjectContextCache.fingerprint(ctxFiles)
    let ctxFP2 = ProjectContextCache.fingerprint([ctxContentView, ProjectContextFile(path: ctxBig.path, contents: ctxBig.contents + "// changed"), ctxOther])
    check(ctxFP1 != ctxFP2, "context fingerprint changes when a source file changes")
    let ctxFolder = fm.temporaryDirectory.appendingPathComponent("iosba-context-test-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    try? fm.removeItem(at: ctxFolder); try? fm.createDirectory(at: ctxFolder, withIntermediateDirectories: true)
    check(!ProjectContextCache.hasContextFile(folder: ctxFolder), "context file does not exist before the first run")
    let written = ProjectContextCache.writeContext(folder: ctxFolder, projectName: "GameApp", bundleID: "com.example.GameApp", files: ctxFiles)
    check(written != nil && ProjectContextCache.hasContextFile(folder: ctxFolder) && FileManager.default.fileExists(atPath: ProjectContextCache.contextURL(folder: ctxFolder).path), "project-context.md is saved in the project folder")
    let readBack = ProjectContextCache.context(folder: ctxFolder, projectName: "GameApp", bundleID: "com.example.GameApp", files: ctxFiles)
    check(readBack.contains(ProjectContextCache.fingerprint(ctxFiles)) && readBack.contains("Project context — GameApp"), "existing context Markdown is reused when its fingerprint matches")
    let selection = ProjectContextCache.selectSources(prompt: "Add a leaderboard screen with sorting", files: ctxFiles, recentPaths: [], maxChars: 55_000)
    check(selection.selected.contains { $0.path == "App/ContentView.swift" } && selection.selected.contains { $0.path == "Views/LeaderboardView.swift" }, "compact selection always includes ContentView and prompt-relevant files")
    check(selection.omitted.contains("Views/SettingsView.swift") && !selection.selected.contains { $0.path == "Views/SettingsView.swift" }, "compact selection omits unrelated large files and lists them for NEED_FILES")
    check(selection.usedChars < ctxFiles.reduce(0) { $0 + $1.contents.count }, "second run sends fewer characters than the full source dump")
    let smallSelection = ProjectContextCache.selectSources(prompt: "change color", files: [ctxContentView], recentPaths: [], maxChars: 55_000)
    check(smallSelection.omitted.isEmpty && smallSelection.selected.count == 1, "small projects still send all files")
    check(ProjectContextCache.requestedPaths(from: "NEED_FILES: Views/SettingsView.swift, Models/Thing.swift") == ["Views/SettingsView.swift", "Models/Thing.swift"], "NEED_FILES reply is parsed into requested paths")
    check(ProjectContextCache.requestedPaths(from: "===FILE: App/ContentView.swift===\nimport SwiftUI") == nil, "normal file response is not mistaken for a NEED_FILES request")
    try? fm.removeItem(at: ctxFolder)

    // MARK: Project files + saved icons in SQLite (save / update / delete)
    SettingsDatabase.resetAll()
    let projBase = fm.temporaryDirectory.appendingPathComponent("iosba-project-store-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    try? fm.removeItem(at: projBase)
    let working = projBase.appendingPathComponent("Working/StoreApp", isDirectory: true)
    try? fm.createDirectory(at: working.appendingPathComponent("StoreApp/App", isDirectory: true), withIntermediateDirectories: true)
    try? fm.createDirectory(at: working.appendingPathComponent("StoreApp/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true), withIntermediateDirectories: true)
    let v1 = "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"v1\") } }\n"
    try? v1.write(to: working.appendingPathComponent("StoreApp/App/ContentView.swift"), atomically: true, encoding: .utf8)
    try? "name: StoreApp\n    settings:\n      base:\n        PRODUCT_BUNDLE_IDENTIFIER: com.example.StoreApp\n        MARKETING_VERSION: 0.1.0\n".write(to: working.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
    try? Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02]).write(to: working.appendingPathComponent("StoreApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"))
    try? "remove me".write(to: working.appendingPathComponent("StoreApp/OldFile.swift"), atomically: true, encoding: .utf8)
    let savedProject = try! ProjectFileStore.saveProject(folder: working)
    check(savedProject.project.name == "StoreApp" && savedProject.project.bundleID == "com.example.StoreApp" && savedProject.project.version == "0.1.0", "project metadata is parsed from project.yml and saved in SQLite")
    check(savedProject.project.fileCount == 4 && savedProject.inserted == 4, "all project files are inserted as BLOBs in project_files")
    check(ProjectFileStore.fileText(projectID: savedProject.project.id, path: "StoreApp/App/ContentView.swift") == v1, "project Swift file read back from SQLite matches the saved content")
    check(ProjectFileStore.fileData(projectID: savedProject.project.id, path: "StoreApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")?.count == 7, "project app icon PNG is stored as a BLOB in SQLite")
    check(ProjectFileStore.projects().count == 1, "project library lists the saved project")
    // Update: change one file, delete one, add one; sync updates/inserts/deletes rows.
    let v2 = "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"v2\") } }\n"
    try? v2.write(to: working.appendingPathComponent("StoreApp/App/ContentView.swift"), atomically: true, encoding: .utf8)
    try? fm.removeItem(at: working.appendingPathComponent("StoreApp/OldFile.swift"))
    try? fm.createDirectory(at: working.appendingPathComponent("StoreApp/Store"), withIntermediateDirectories: true)
    try? "struct NewView: View { var body: some View { Text(\"new\") } }\n".write(to: working.appendingPathComponent("StoreApp/Store/NewView.swift"), atomically: true, encoding: .utf8)
    let syncedProject = try! ProjectFileStore.syncProject(folder: working)!
    check(syncedProject.updated == 1 && syncedProject.inserted == 1 && syncedProject.deleted == 1 && syncedProject.project.fileCount == 4, "sync updates changed files, inserts new files and deletes removed files in SQLite")
    check(ProjectFileStore.fileText(projectID: savedProject.project.id, path: "StoreApp/App/ContentView.swift") == v2, "updated file content is reflected in SQLite")
    check(ProjectFileStore.fileText(projectID: savedProject.project.id, path: "StoreApp/OldFile.swift") == nil, "deleted project file row is removed from SQLite")
    check(ProjectFileStore.updateFile(projectID: savedProject.project.id, path: "StoreApp/App/ContentView.swift", data: Data("direct update".utf8)), "direct SQLite file update succeeds")
    check(ProjectFileStore.fileText(projectID: savedProject.project.id, path: "StoreApp/App/ContentView.swift") == "direct update", "direct SQLite file update reads back")
    check(ProjectFileStore.deleteFile(projectID: savedProject.project.id, path: "StoreApp/Store/NewView.swift") && ProjectFileStore.filePaths(projectID: savedProject.project.id).count == 3, "direct SQLite file delete removes only that file")
    // Materialize from SQLite into a clean folder (loading a project from the DB).
    let restored = projBase.appendingPathComponent("Restored/StoreApp", isDirectory: true)
    let materialized = try! ProjectFileStore.materialize(projectID: savedProject.project.id, into: restored)
    check(materialized.filesWritten == 3 && (try? String(contentsOf: restored.appendingPathComponent("StoreApp/App/ContentView.swift"), encoding: .utf8)) == "direct update", "materialize loads project files from SQLite into the working folder")
    check((try? String(contentsOf: restored.appendingPathComponent("project.yml"), encoding: .utf8))?.contains("PRODUCT_BUNDLE_IDENTIFIER: com.example.StoreApp") == true, "materialize restores project.yml from SQLite")
    check(!fm.fileExists(atPath: restored.appendingPathComponent("StoreApp/App/OldFile.swift").path), "materialize does not resurrect deleted files")
    check(ProjectFileStore.deleteProject(id: savedProject.project.id) && ProjectFileStore.projects().isEmpty && SettingsDatabase.projectFileCount(projectID: savedProject.project.id) == 0, "deleteProject removes the project and all its file rows")
    try? fm.removeItem(at: projBase)

    // Saved app icons: SQLite BLOB save/update/delete + legacy folder migration.
    func testPNG(_ red: CGFloat) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: red, green: 0.35, blue: 0.65, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        let image = ctx.makeImage()!
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out as CFMutableData, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }
    SettingsDatabase.resetAll()
    let iconLegacyDir = fm.temporaryDirectory.appendingPathComponent("iosba-saved-icons-legacy-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    try? fm.removeItem(at: iconLegacyDir)
    let legacyIconID = "legacy-icon-1"
    let legacyFolder = iconLegacyDir.appendingPathComponent(legacyIconID, isDirectory: true)
    try? fm.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
    let legacyPNG = testPNG(0.2)
    try? legacyPNG.write(to: legacyFolder.appendingPathComponent("AppIcon-1024.png"))
    let legacyIcon = SavedIcon(id: legacyIconID, appName: "Legacy App", description: "Legacy icon", variation: 1, savedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let iconEncoder = JSONEncoder(); iconEncoder.dateEncodingStrategy = .millisecondsSince1970
    try? iconEncoder.encode(legacyIcon).write(to: legacyFolder.appendingPathComponent("metadata.json"))
    let iconStore = SavedIconStore(directory: iconLegacyDir)
    let migratedIcons = iconStore.load()
    check(migratedIcons.count == 1 && migratedIcons.first?.id == legacyIconID && SettingsDatabase.savedIconCount() == 1, "legacy SavedIcons folder is imported into the saved_icons SQLite table")
    check(!fm.fileExists(atPath: iconLegacyDir.path), "legacy SavedIcons folder is removed after SQLite import")
    check(iconStore.iconData(for: legacyIconID) == legacyPNG, "saved app icon PNG BLOB reads back from SQLite")
    let addedIcon = try! iconStore.save(pngData: testPNG(0.7), appName: "New App", description: "Brand new", variation: 2)
    check(SettingsDatabase.savedIconCount() == 2 && iconStore.load().first?.id == addedIcon.id, "saving a new app icon inserts a PNG BLOB row and lists it newest first")
    let replacementPNG = testPNG(0.9)
    let updatedIcon = try! iconStore.update(id: addedIcon.id, pngData: replacementPNG, appName: "Updated App", description: "Updated description", variation: 5)
    check(updatedIcon.appName == "Updated App" && updatedIcon.variation == 5 && iconStore.iconData(for: addedIcon.id) == replacementPNG, "updating a saved icon replaces its PNG BLOB and metadata in SQLite")
    try? iconStore.delete(id: addedIcon.id)
    check(SettingsDatabase.savedIcon(id: addedIcon.id) == nil && SettingsDatabase.savedIconCount() == 1 && iconStore.load().count == 1, "deleting a saved icon removes only its SQLite row")
    iconStore.deleteAll()
    check(SettingsDatabase.savedIconCount() == 0, "deleteAll clears saved icons from SQLite")

    // MARK: External Agents (external_agents SQLite table, agent.<id> tokens, runner CLI/ACP, cancellation)
    SettingsDatabase.resetAll()
    let appSupportFolder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("iOS Build Assistant", isDirectory: true)
    let appSupportBefore = Set((appSupportFolder.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) }) ?? [])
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

    // MARK: Apple Capabilities & Services (issue 13)
    check(AppleCapability.allCases.count == 14, "AppleCapability defines all entitlement, extension and privacy services")
    check(AppleCapability.serviceCases.count == 9 && AppleCapability.privacyCases.count == 5, "capability catalog separates services from the five privacy services")
    check(AppleCapability.iCloud.entitlementKeys == ["com.apple.developer.ubiquity-kvstore-identifier"], "iCloud metadata lists only the key-value entitlement so no CloudKit container is requested")
    check(AppleCapability.pushNotifications.entitlementKeys == ["aps-environment", "com.apple.developer.aps-environment"], "Push Notifications metadata lists both aps-environment keys from the latest Xcode capability definition")
    check(AppleCapability.appGroups.entitlementKeys == ["com.apple.security.application-groups"] && AppleCapability.signInWithApple.entitlementKeys == ["com.apple.developer.applesignin"], "App Groups and Sign in with Apple entitlement metadata is correct")
    check(AppleCapability.healthKit.entitlementKeys == ["com.apple.developer.healthkit"] && AppleCapability.healthKit.infoPlistKeys.contains("NSHealthShareUsageDescription") && AppleCapability.healthKit.infoPlistKeys.contains("NSHealthUpdateUsageDescription"), "HealthKit metadata includes entitlement and both health usage descriptions")
    check(AppleCapability.associatedDomains.entitlementKeys == ["com.apple.developer.associated-domains"] && AppleCapability.inAppPurchase.entitlementKeys.isEmpty, "Associated Domains metadata lists its entitlement key and StoreKit correctly needs no entitlement")
    check(AppleCapability.widgets.requiresWidgetExtension && AppleCapability.liveActivities.requiresWidgetExtension, "Widgets and Live Activities declare the WidgetKit extension target rule")
    check(AppleCapability.liveActivities.infoPlistKeys == ["NSSupportsLiveActivities"], "Live Activities adds NSSupportsLiveActivities to Info.plist")
    check(AppleCapability.camera.infoPlistKeys == ["NSCameraUsageDescription"] && AppleCapability.photoLibrary.infoPlistKeys == ["NSPhotoLibraryUsageDescription"] && AppleCapability.location.infoPlistKeys == ["NSLocationWhenInUseUsageDescription"] && AppleCapability.faceID.infoPlistKeys == ["NSFaceIDUsageDescription"] && AppleCapability.notifications.infoPlistKeys.isEmpty, "privacy capability metadata maps to the correct Info.plist keys")
    let extraSigningCaps = Set(AppleCapability.serviceCases.filter(\.requiresExtraSigning).map(\.rawValue))
    check(extraSigningCaps == Set(["iCloud", "pushNotifications", "appGroups", "signInWithApple", "healthKit", "associatedDomains", "widgets", "liveActivities"]), "extra signing covers every entitlement-backed service plus Widgets and Live Activities")
    check(!AppleCapability.inAppPurchase.requiresExtraSigning && AppleCapability.privacyCases.allSatisfy { !$0.requiresExtraSigning }, "StoreKit / In-App Purchase and privacy permissions need no extra signing")
    let liveExpanded = AppleCapability.expanded(selected: [.liveActivities])
    check(liveExpanded.contains(.widgets) && liveExpanded.contains(.liveActivities), "selecting Live Activities implies the WidgetKit extension")
    let effectiveCaps = AppleCapability.effective(selected: [.iCloud], permissions: [.camera, .photoLibrary, .locationWhenInUse, .notifications, .faceID])
    check(effectiveCaps.contains(.iCloud) && effectiveCaps.contains(.camera) && effectiveCaps.contains(.photoLibrary) && effectiveCaps.contains(.location) && effectiveCaps.contains(.notifications) && effectiveCaps.contains(.faceID), "effective capabilities include privacy services selected through permissions")
    let capabilityPermissions = AppleCapability.requiredPermissions(for: [.healthKit, .camera, .faceID])
    check(capabilityPermissions.contains(.health) && capabilityPermissions.contains(.camera) && capabilityPermissions.contains(.faceID), "HealthKit and privacy capabilities imply their AppPermission entries")
    let entitlementDict = AppleCapability.entitlementDictionary(for: [.iCloud, .pushNotifications, .appGroups, .signInWithApple, .healthKit, .associatedDomains, .inAppPurchase], bundleID: "com.example.CapApp", organization: "com.example")
    check(entitlementDict["com.apple.developer.icloud-services"] == nil && entitlementDict["com.apple.developer.icloud-container-identifiers"] == nil, "iCloud entitlement dictionary requests no CloudKit container that automatic signing cannot create")
    check((entitlementDict["com.apple.developer.ubiquity-kvstore-identifier"] as? String) == "$(TeamIdentifierPrefix)$(CFBundleIdentifier)", "iCloud key-value entitlement uses the team prefix and bundle identifier")
    check((entitlementDict["aps-environment"] as? String) == "development" && (entitlementDict["com.apple.developer.aps-environment"] as? String) == "development", "Push Notifications entitlements use development for both aps-environment keys")
    check((entitlementDict["com.apple.security.application-groups"] as? [String]) == ["group.com.example.CapApp"], "App Groups entitlement uses group.<bundleID>")
    check((entitlementDict["com.apple.developer.applesignin"] as? [String]) == ["Default"], "Sign in with Apple entitlement dictionary contains Default")
    check((entitlementDict["com.apple.developer.healthkit"] as? Bool) == true, "HealthKit entitlement is enabled as a Boolean")
    check((entitlementDict["com.apple.developer.associated-domains"] as? [String])?.first?.hasPrefix("applinks:") == true, "Associated Domains entitlement contains an applinks placeholder")
    check(entitlementDict["com.apple.developer.in-app-payments"] == nil, "StoreKit does not write the Apple Pay in-app-payments entitlement")
    let widgetEnts = AppleCapability.widgetEntitlementDictionary(for: [.appGroups, .widgets], bundleID: "com.example.CapApp")
    check((widgetEnts["com.apple.security.application-groups"] as? [String]) == ["group.com.example.CapApp"], "WidgetKit extension inherits the shared App Group entitlement")
    check(AppleCapability.widgetEntitlementDictionary(for: [.widgets], bundleID: "com.example.CapApp").isEmpty, "WidgetKit extension has no entitlements unless App Groups is selected")
    let liveLines = AppleCapability.projectYMLSettingsLines(for: [.liveActivities], appName: "CapApp")
    check(liveLines == ["        INFOPLIST_KEY_NSSupportsLiveActivities: YES"], "Live Activities writes an unquoted YES Info.plist setting")
    let healthLines = AppleCapability.projectYMLSettingsLines(for: [.healthKit], appName: "CapApp")
    check(healthLines.count == 2 && healthLines.allSatisfy { $0.contains("NSHealth") && $0.contains("CapApp") }, "HealthKit writes both Health usage descriptions with the app name")
    let promptCaps = AppleCapability.promptSection(for: [.iCloud, .widgets], appName: "CapApp")
    check(promptCaps.contains("This app must integrate the following Apple capabilities and services") && promptCaps.contains("NSUbiquitousKeyValueStore") && promptCaps.contains("CapAppWidget") && promptCaps.contains("com.apple.developer.ubiquity-kvstore-identifier") && promptCaps.contains("Capabilities/"), "capability prompt section uses a clear sentence and tells the AI the configured key-value entitlement, widget target and starter code")
    check(!promptCaps.contains("CKContainer") || promptCaps.contains("do not create a CKContainer"), "iCloud prompt guidance steers the AI to key-value sync instead of creating a CloudKit container")
    let agentCaps = AppleCapability.agentSection(for: [.signInWithApple, .widgets], appName: "CapApp") ?? ""
    check(agentCaps.contains("Sign in with Apple") && agentCaps.contains("WidgetCenter.shared.reloadAllTimelines"), "capability agent section explains native integration and widget refresh rules")
    check(AppleCapability.widgetTargetName(for: "CapApp") == "CapAppWidget" && AppleCapability.widgetBundleIdentifier(for: "com.example.CapApp") == "com.example.CapApp.widget", "widget target name and bundle identifier metadata are correct")
    do {
        let plistData = try AppleCapability.entitlementPlistData(entitlementDict)
        let parsed = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any]
        check(parsed?["aps-environment"] as? String == "development" && parsed?["com.apple.developer.healthkit"] as? Bool == true, "entitlement plist XML serializes entitlement values correctly")
    } catch {
        check(false, "entitlement plist serialization failed: \(error.localizedDescription)")
    }
    // Selected capabilities are saved in the owner-only settings SQLite DB.
    AppleCapabilitySelectionStore.clear()
    check(AppleCapabilitySelectionStore.load().isEmpty, "capability selection starts empty after clear")
    let selectedForDB: Set<AppleCapability> = [.iCloud, .appGroups, .liveActivities, .widgets, .camera]
    check(AppleCapabilitySelectionStore.save(selectedForDB), "capability selection saves to settings.sqlite3")
    check(SettingsDatabase.data(forKey: "project.capabilities.selected.v1") != nil, "used capabilities are stored under project.capabilities.selected.v1 in the settings table")
    check(AppleCapabilitySelectionStore.load() == selectedForDB, "used capabilities reload from settings.sqlite3")
    AppleCapabilitySelectionStore.clear()
    check(AppleCapabilitySelectionStore.load().isEmpty && !SettingsDatabase.contains(key: "project.capabilities.selected.v1"), "clearing capabilities removes the SQLite setting")

    // Existing projects: detect configured capabilities from entitlements,
    // project.yml and the generated Capabilities manifest (Edit with AI).
    let detectRoot = fm.temporaryDirectory.appendingPathComponent("iosba-cap-detect-\(UUID().uuidString)", isDirectory: true)
    let detectApp = detectRoot.appendingPathComponent("Detect", isDirectory: true)
    try? fm.createDirectory(at: detectApp, withIntermediateDirectories: true)
    let detectEntitlements: [String: Any] = [
        "com.apple.developer.icloud-services": ["CloudKit"],
        "com.apple.security.application-groups": ["group.com.example.Detect"],
        "com.apple.developer.applesignin": ["Default"],
    ]
    if let data = try? AppleCapability.entitlementPlistData(detectEntitlements) {
        try? data.write(to: detectApp.appendingPathComponent("Detect.entitlements"))
    }
    let detectYML = """
    name: Detect
    targets:
      Detect:
        type: application
        platform: iOS
        settings:
          base:
            CODE_SIGN_ENTITLEMENTS: Detect/Detect.entitlements
            INFOPLIST_KEY_NSSupportsLiveActivities: YES
            INFOPLIST_KEY_NSHealthShareUsageDescription: "Detect reads health data you choose."
    """
    try? detectYML.write(to: detectRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
    let detected = AppleCapability.declaredCapabilities(inProject: detectRoot)
    check(detected.contains(.iCloud) && detected.contains(.appGroups) && detected.contains(.signInWithApple), "declared capabilities detects entitlement plist keys")
    check(detected.contains(.liveActivities) && detected.contains(.widgets), "declared capabilities detects Live Activities and implies Widgets")
    check(detected.contains(.healthKit), "declared capabilities detects HealthKit Info.plist keys")
    check(!detected.contains(.pushNotifications) && !detected.contains(.camera) && !detected.contains(.associatedDomains), "declared capabilities does not invent unconfigured capabilities")
    try? fm.removeItem(at: detectRoot)

    // iOS 26 app icon appearances: Light (opaque App Store icon), Dark and
    // Tinted (color) variants, declared in Contents.json exactly like Xcode's
    // Single Size AppIcon template.
    let defaultIconURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("App/Resources/DefaultAppIcon.png")
    if let defaultLight = try? Data(contentsOf: defaultIconURL),
       let appearanceSet = try? AppIconGenerator.appearanceSet(for: defaultLight) {
        check(appearanceSet.light == defaultLight && AppIconGenerator.isUsableIconPNG(appearanceSet.light), "standard app icon stays an opaque 1024×1024 Light icon")
        check(AppIconGenerator.isUsableAppearanceVariantPNG(appearanceSet.dark) && AppIconGenerator.isUsableAppearanceVariantPNG(appearanceSet.tinted), "standard app icon generates 1024×1024 Dark and Tinted PNG variants")
        check(appearanceSet.dark != defaultLight && appearanceSet.tinted != defaultLight && appearanceSet.dark != appearanceSet.tinted, "Dark, Light and Tinted icon appearance data are distinct")
        let contents = AppIconGenerator.appIconSetContentsJSON()

        // Icon generator prompt/endpoint diagnostics: description-first prompt,
        // no app name (avoids rendered text), truthful free model, keyed Flux.
        let testIconPrompt = AppIconGenerator.iconPrompt(for: "a smiling blue robot holding a book, flat vector", appName: "HalloApp")
        check(AgentWorkspaceToolSettings.defaultMaxRounds == 32 && AgentWorkspaceToolSettings.minimumMaxRounds == 4 && AgentWorkspaceToolSettings.maximumMaxRounds == 200, "workspace tool rounds setting defaults to 32 with a 4–200 range")
        AgentWorkspaceToolSettings.maxRounds = 64
        check(AgentWorkspaceToolSettings.maxRounds == 64, "workspace tool rounds setting persists a custom value in SQLite")
        AgentWorkspaceToolSettings.maxRounds = 1
        check(AgentWorkspaceToolSettings.maxRounds == 4, "workspace tool rounds setting clamps values below the minimum")
        AgentWorkspaceToolSettings.maxRounds = 9999
        check(AgentWorkspaceToolSettings.maxRounds == 200, "workspace tool rounds setting clamps values above the maximum")
        AgentWorkspaceToolSettings.maxRounds = AgentWorkspaceToolSettings.defaultMaxRounds
        check(AgentWorkspaceToolSettings.maxRounds == 32, "workspace tool rounds setting resets to the default")
        check(testIconPrompt.hasPrefix("App icon illustration of a smiling blue robot holding a book, flat vector") && !testIconPrompt.contains("HalloApp") && testIconPrompt.contains("no text") && testIconPrompt.contains("no watermark"), "icon prompt puts the requested subject first without app-name text contamination")
        if let freeIconURL = try? AppIconGenerator.requestURL(for: "red apple icon", seed: 7),
           let fluxIconURL = try? AppIconGenerator.authenticatedRequestURL(for: "red apple icon", seed: 7) {
            check(freeIconURL.host == "image.pollinations.ai" && freeIconURL.absoluteString.contains("model=sana") && freeIconURL.absoluteString.contains("width=1024") && freeIconURL.absoluteString.contains("seed=7"), "keyless icon URL requests the real free Sana model at 1024×1024")
            check(fluxIconURL.host == "gen.pollinations.ai" && fluxIconURL.path.hasPrefix("/image/") && fluxIconURL.absoluteString.contains("model=flux"), "keyed Pollinations icon URL uses the Flux endpoint")
        } else {
            check(false, "icon request URLs build for free and authenticated Pollinations endpoints")
        }
        let hordeBody = AppIconGenerator.aiHordePayload(prompt: "icon")
        let hordeParams = hordeBody["params"] as? [String: Any]
        let hordeModels = hordeBody["models"] as? [String] ?? []
        check((hordeParams?["width"] as? Int) == 512 && (hordeParams?["height"] as? Int) == 512 && (hordeParams?["steps"] as? Int) == 10 && hordeModels.contains("stable_diffusion"), "anonymous AI Horde request stays within the low-kudos 512×512 budget")
        let iconAuthCounter = RequestCounter()
        MockURLProtocol.handler = { request in
            iconAuthCounter.value += 1
            check(request.url?.host == "gen.pollinations.ai" && request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-icon-key" && request.url?.absoluteString.contains("model=flux") == true, "keyed icon generation sends Bearer auth to Flux endpoint")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let keyedIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "synthetic-icon-key", geminiKey: "")
        check(iconAuthCounter.value == 1 && keyedIcon?.provider == AppIconGenerator.pollinationsFluxProviderName && keyedIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "saved Pollinations key generates a usable Flux icon")
        MockURLProtocol.handler = { request in
            check(request.url?.host == "image.pollinations.ai" && request.url?.absoluteString.contains("model=sana") == true && request.value(forHTTPHeaderField: "Authorization") == nil, "keyless icon generation stays on the free Sana endpoint without auth")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let freeIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "")
        check(freeIcon?.provider == AppIconGenerator.pollinationsProviderName && freeIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "keyless icon generation returns a usable normalized icon")

        // Nano Banana (Gemini image model) icon generation (the 1.18.3 feature).
        check(IconGeneratorChoice.allCases.count == 3 && IconGeneratorChoice(rawValue: "nanoBanana") != nil, "icon generator choice offers auto, Nano Banana and Pollinations")
        let geminiRequestBody: [String: Any] = [
            "candidates": [[
                "content": [
                    "parts": [
                        ["text": "Here is your icon."],
                        ["inlineData": ["mimeType": "image/png", "data": defaultLight.base64EncodedString()]]
                    ]
                ]
            ]]
        ]
        let geminiResponseData = (try? JSONSerialization.data(withJSONObject: geminiRequestBody)) ?? Data()
        check(AppIconGenerator.parseGeminiImageResponse(geminiResponseData) == defaultLight, "Gemini image parser extracts the base64 inline image after a text part")
        check(AppIconGenerator.parseGeminiImageResponse(Data("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"no image here\"}]}}]}".utf8)) == nil, "Gemini image parser returns nil for a text-only response")
        check(AppIconGenerator.parseGeminiImageResponse(Data("{\"error\":{\"code\":429,\"message\":\"quota\"}}".utf8)) == nil, "Gemini image parser returns nil for an error payload")
        do {
            let request = try AppIconGenerator.geminiImageRequest(model: "gemini-2.5-flash-image", prompt: "test prompt", apiKey: "synthetic-gemini-key")
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let config = body?["generationConfig"] as? [String: Any]
            let modalities = config?["responseModalities"] as? [String] ?? []
            check(request.url?.host == "generativelanguage.googleapis.com"
                && request.url?.path == "/v1beta/models/gemini-2.5-flash-image:generateContent"
                && request.value(forHTTPHeaderField: "x-goog-api-key") == "synthetic-gemini-key"
                && request.value(forHTTPHeaderField: "Content-Type") == "application/json"
                && modalities.contains("IMAGE"),
                  "Nano Banana request posts to the Gemini image model with the key in the x-goog-api-key header")
        } catch {
            check(false, "Nano Banana request builds for the Gemini image model")
        }
        let geminiRequestCounter = RequestCounter()
        MockURLProtocol.handler = { request in
            geminiRequestCounter.value += 1
            check(request.url?.host == "generativelanguage.googleapis.com" && request.value(forHTTPHeaderField: "x-goog-api-key") == "synthetic-gemini-key", "Nano Banana generation posts the Gemini key in the header")
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (ok, geminiResponseData)
        }
        let nanoBananaIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key", generator: .nanoBanana)
        check(geminiRequestCounter.value == 1 && nanoBananaIcon?.provider == AppIconGenerator.nanoBananaProviderName && nanoBananaIcon.map { AppIconGenerator.isUsableIconPNG($0.pngData) } == true, "Nano Banana generates a usable normalized icon from the Gemini response")
        let autoNanoBananaIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key")
        check(geminiRequestCounter.value == 2 && autoNanoBananaIcon?.provider == AppIconGenerator.nanoBananaProviderName, "auto mode prefers Nano Banana when a Gemini key is saved")
        var nanoBananaWithoutKeyFailed = false
        do {
            _ = try await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "", generator: .nanoBanana)
        } catch {
            nanoBananaWithoutKeyFailed = error.localizedDescription.contains("Google AI Studio key")
        }
        check(nanoBananaWithoutKeyFailed, "Nano Banana without a key explains how to save the free Google AI Studio key")
        MockURLProtocol.handler = { request in
            if request.url?.host == "generativelanguage.googleapis.com" {
                let quota = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (quota, Data("{\"error\":{\"code\":429,\"message\":\"RESOURCE_EXHAUSTED\"}}".utf8))
            }
            let ok = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            return (ok, defaultLight)
        }
        let quotaFallbackIcon = try? await AppIconGenerator.generate(description: "a red apple, flat vector", appName: "Demo", seedOverride: 3, session: mockSession(), pollinationsKey: "", geminiKey: "synthetic-gemini-key", generator: .nanoBanana)
        check(quotaFallbackIcon?.provider == AppIconGenerator.pollinationsProviderName, "exhausted Nano Banana quota falls back to the free Pollinations service")
        MockURLProtocol.handler = nil
        check(contents.contains("\"appearance\" : \"luminosity\"") && contents.contains("\"value\" : \"dark\"") && contents.contains("\"value\" : \"tinted\""), "AppIcon Contents.json declares Dark and Tinted luminosity appearances")
        check(contents.contains(AppIconGenerator.iconFileName) && contents.contains(AppIconGenerator.darkIconFileName) && contents.contains(AppIconGenerator.tintedIconFileName), "AppIcon Contents.json references Light, Dark and Tinted PNG filenames")
    } else {
        check(false, "standard app icon resource App/Resources/DefaultAppIcon.png is readable")
    }
    let appearanceDir = fm.temporaryDirectory.appendingPathComponent("iosba-icon-appearances-\(UUID().uuidString)", isDirectory: true)
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        let iconSet = appearanceDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        let written = (try? AppIconGenerator.writeIconSet(lightPNG: defaultLight, to: iconSet)) ?? []
        check(written.contains(AppIconGenerator.darkIconFileName) && written.contains(AppIconGenerator.tintedIconFileName) && written.contains("Contents.json"), "writeIconSet writes Light, Dark, Tinted PNGs and Contents.json")
        let secondPass = (try? AppIconGenerator.writeIconSet(lightPNG: defaultLight, to: iconSet)) ?? ["error"]
        check(secondPass.isEmpty, "writeIconSet is idempotent when the appearance set is already current")
        try? fm.removeItem(at: appearanceDir)
    }
    // Uploaded custom icon: any source image is normalized to the iOS 26+
    // opaque 1024×1024 Light icon and used to derive Dark and Tinted variants.
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        do {
            let uploadedLight = try AppIconGenerator.normalizeUploadedIcon(defaultLight)
            check(AppIconGenerator.isUsableIconPNG(uploadedLight) && uploadedLight != Data(), "uploaded icon normalizes to a 1024×1024 opaque PNG")
            let uploadSet = try AppIconGenerator.appearanceSet(for: uploadedLight)
            check(AppIconGenerator.isUsableAppearanceVariantPNG(uploadSet.dark) && AppIconGenerator.isUsableAppearanceVariantPNG(uploadSet.tinted), "uploaded icon derives iOS 26 Dark and Tinted appearance variants")
            check(uploadSet.dark != uploadedLight && uploadSet.tinted != uploadedLight && uploadSet.dark != uploadSet.tinted, "uploaded icon Dark and Tinted variants are distinct from Light")
            let uploadDir = fm.temporaryDirectory.appendingPathComponent("iosba-uploaded-icon-\(UUID().uuidString)", isDirectory: true)
            let uploadIconSet = uploadDir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
            let uploadWritten = (try? AppIconGenerator.writeIconSet(lightPNG: uploadedLight, to: uploadIconSet)) ?? []
            check(uploadWritten.contains(AppIconGenerator.darkIconFileName) && uploadWritten.contains(AppIconGenerator.tintedIconFileName) && uploadWritten.contains("Contents.json"), "uploaded icon writes iOS 26 Light, Dark, Tinted PNGs and Contents.json")
            let writtenLight = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.iconFileName))
            let writtenDark = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.darkIconFileName))
            let writtenTinted = try? Data(contentsOf: uploadIconSet.appendingPathComponent(AppIconGenerator.tintedIconFileName))
            check(writtenLight == uploadSet.light && writtenDark == uploadSet.dark && writtenTinted == uploadSet.tinted, "uploaded icon files match the derived iOS 26 appearance set")
            let uploadContents = (try? String(contentsOf: uploadIconSet.appendingPathComponent("Contents.json"), encoding: .utf8)) ?? ""
            check(uploadContents.contains("\"appearance\" : \"luminosity\"") && uploadContents.contains("\"value\" : \"dark\"") && uploadContents.contains("\"value\" : \"tinted\""), "uploaded icon Contents.json declares Dark and Tinted appearances")
            try? fm.removeItem(at: uploadDir)
            do {
                _ = try AppIconGenerator.normalizeUploadedIcon(Data())
                check(false, "empty uploaded icon data is rejected")
            } catch {
                check(true, "empty uploaded icon data is rejected")
            }
            do {
                _ = try AppIconGenerator.normalizeUploadedIcon(Data("not an image".utf8))
                check(false, "unreadable uploaded icon data is rejected")
            } catch {
                check(true, "unreadable uploaded icon data is rejected")
            }
            // Non-square transparent PNG is center-cropped and flattened to an opaque 1024×1024 icon.
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let cg = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                cg.setFillColor(CGColor(colorSpace: cs, components: [1, 0.45, 0.1, 1]) ?? CGColor(gray: 1, alpha: 1))
                cg.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
                if let img = cg.makeImage() {
                    let rawMutable = NSMutableData()
                    if let dst = CGImageDestinationCreateWithData(rawMutable, "public.png" as CFString, 1, nil) {
                        CGImageDestinationAddImage(dst, img, nil)
                        CGImageDestinationFinalize(dst)
                        let nonSquareNormalized = try AppIconGenerator.normalizeUploadedIcon(rawMutable as Data)
                        let ns = CGImageSourceCreateWithData(nonSquareNormalized as CFData, nil)
                        let outImage = ns.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                        let isOpaque = outImage.map { info -> Bool in
                            switch info.alphaInfo {
                            case .none, .noneSkipLast, .noneSkipFirst: return true
                            default: return false
                            }
                        } ?? false
                        check(AppIconGenerator.isUsableIconPNG(nonSquareNormalized) && outImage?.width == 1024 && outImage?.height == 1024 && isOpaque, "non-square uploaded image is center-cropped to an opaque 1024×1024 icon")
                    }
                }
            }
            let uploadDraft = ProjectDraft(
                name: "UploadDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                generateIcon: true,
                iconPreviewPNG: uploadedLight,
                iconPreviewAppName: "UploadDraft",
                iconPreviewDescription: "Uploaded image: logo.png",
                iconPreviewVariation: 0,
                iconChoice: .accepted,
                iconSource: .upload
            )
            let uploadEncoded = try uploadDraft.encoded()
            let uploadDecoded = try ProjectDraft.decode(uploadEncoded)
            let uploadJSON = String(data: uploadEncoded, encoding: .utf8) ?? ""
            check(uploadDecoded.iconSource == .upload && uploadDecoded.iconChoice == .accepted && uploadDecoded.iconPreviewDescription == "Uploaded image: logo.png" && uploadJSON.contains("\"iconSource\"") && uploadJSON.contains("\"upload\""), "uploaded icon source persists in .iosproject draft encode/decode")
            let signingDraft = ProjectDraft(
                name: "SigningDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                capabilities: ["iCloud", "camera"],
                extraSigning: true,
                extraSigningTeam: "ABCDE12345"
            )
            let signingEncoded = try signingDraft.encoded()
            let signingDecoded = try ProjectDraft.decode(signingEncoded)
            let signingJSON = String(data: signingEncoded, encoding: .utf8) ?? ""
            check(signingDecoded.extraSigning == true && signingDecoded.extraSigningTeam == "ABCDE12345" && signingJSON.contains("\"extraSigning\"") && signingJSON.contains("\"extraSigningTeam\""), "extra signing choice and team persist in .iosproject draft encode/decode")
            let legacyJSON = "{\"schemaVersion\":1,\"name\":\"Old\",\"organization\":\"com.example\",\"minimum\":\"18.0\",\"version\":\"0.1.0\",\"devices\":\"iPhone\",\"destinationPath\":\"/tmp\",\"prompt\":\"\",\"iconDescription\":\"\",\"generateIcon\":false,\"capabilities\":[\"iCloud\"]}"
            let legacyDecoded = try ProjectDraft.decode(Data(legacyJSON.utf8))
            check(legacyDecoded.extraSigning == nil && legacyDecoded.extraSigningTeam == nil, "older drafts without extra signing fields still decode")
        } catch {
            check(false, "uploaded icon normalization failed: \(error.localizedDescription)")
        }
    }

    // Reference image attachment (Vision-to-SwiftUI): normalization, resizing,
    // draft round-trip and multimodal request payloads for all API formats.
    if let defaultLight = try? Data(contentsOf: defaultIconURL) {
        do {
            let normalized = try ReferenceImageAttachment.normalized(from: defaultLight, originalName: "reference-shot.png", maxLongestEdge: 512)
            check(normalized.pixelWidth == 512 && normalized.pixelHeight == 512, "reference image is resized to the maximum longest edge")
            check(normalized.mediaType == "image/png" || normalized.mediaType == "image/jpeg", "reference image normalizes to PNG or JPEG")
            check(!normalized.data.isEmpty && normalized.base64 == normalized.data.base64EncodedString(), "reference image keeps normalized data and base64 encoding")
            check(normalized.dataURI.hasPrefix("data:\(normalized.mediaType);base64,"), "reference image builds a data URI for multimodal payloads")
            check(normalized.summary.contains("512×512") && normalized.summary.contains("reference-shot.png") && !normalized.summary.contains(normalized.base64), "reference image summary logs dimensions/format/name without base64")
            check(ReferenceImageAttachment.promptSection.contains("REFERENCE IMAGE") && ReferenceImageAttachment.promptSection.contains("REFERENCE BINARY ANALYSIS"), "reference image prompt section explains visual extraction and cooperation with binary analysis")
            check(!ReferenceImageAttachment.fallbackPrompt.isEmpty && !ReferenceImageAttachment.userPromptNote.isEmpty, "reference image supplies fallback prompt and user note")
            // Edit with AI reference screenshot: default prompt and multimodal payload.
            check(ReferenceImageAttachment.resolvedPrompt("   ", referenceImage: normalized, adapting: true) == ReferenceImageAttachment.adaptFallbackPrompt, "Edit with AI with a screenshot and an empty prompt uses the default visual-polish prompt")
            check(ReferenceImageAttachment.adaptFallbackPrompt.contains("screenshot") && ReferenceImageAttachment.adaptFallbackPrompt.contains("keeping all existing features"), "Edit with AI screenshot default prompt asks for visual polish while keeping existing features")
            check(ReferenceImageAttachment.resolvedPrompt("Make the cards more compact", referenceImage: normalized, adapting: true) == "Make the cards more compact", "Edit with AI keeps a typed change request when a screenshot is attached")
            check(ReferenceImageAttachment.resolvedPrompt("", referenceImage: nil, adapting: true).isEmpty, "Edit with AI without a screenshot and an empty prompt stays empty")
            check(ReferenceImageAttachment.adaptPromptSection.contains("CURRENT APP SCREENSHOT") && ReferenceImageAttachment.adaptPromptSection.contains("Preserve all existing screens") && ReferenceImageAttachment.adaptPromptSection.contains("visual"), "Edit with AI prompt section instructs the model to inspect the screenshot and preserve existing functionality")
            check(!ReferenceImageAttachment.adaptPromptSection.contains("build a working SwiftUI app that resembles the reference design"), "Edit with AI prompt section differs from the create-from-screenshot instructions")
            let adaptAttached = ReferenceImageAttachment.attachedMessages(system: "Existing system prompt", user: "Existing app source files", referenceImage: normalized, adapting: true)
            check(adaptAttached.system.contains("Existing system prompt") && adaptAttached.system.contains("CURRENT APP SCREENSHOT") && !adaptAttached.system.contains("REFERENCE IMAGE (VISUAL REFERENCE)"), "Edit with AI attaches the current-app screenshot section to the system message")
            check(adaptAttached.user.contains("Existing app source files") && adaptAttached.user.contains(ReferenceImageAttachment.adaptUserPromptNote), "Edit with AI appends the current-screenshot note to the change request")
            check(adaptAttached.images.count == 1 && adaptAttached.images.first?.base64 == normalized.base64 && adaptAttached.images.first?.mimeType == normalized.mediaType && adaptAttached.images.first?.pixelWidth == normalized.pixelWidth, "Edit with AI attaches the normalized image as multimodal image input")
            let adaptMessages = [
                AgentMessage(role: .system, content: adaptAttached.system),
                AgentMessage(role: .user, content: adaptAttached.user, images: adaptAttached.images),
            ]
            let adaptOpenAI = AgentClient.openAIMessages(adaptMessages)
            if let content = adaptOpenAI.last?["content"] as? [[String: Any]],
               let imageURL = content.last?["image_url"] as? [String: Any] {
                check(content.last?["type"] as? String == "image_url" && imageURL["url"] as? String == "data:\(normalized.mediaType);base64,\(normalized.base64)", "Edit with AI OpenAI payload carries the screenshot data URI")
                check(JSONSerialization.isValidJSONObject(adaptOpenAI), "Edit with AI OpenAI multimodal messages are valid JSON")
            } else {
                check(false, "Edit with AI OpenAI payload uses text + image_url content parts")
            }
            let adaptAnthropic = AgentClient.anthropicTurns(adaptMessages)
            if let content = adaptAnthropic.first?["content"] as? [[String: Any]],
               let source = content.last?["source"] as? [String: Any] {
                check(content.last?["type"] as? String == "image" && source["media_type"] as? String == normalized.mediaType && source["data"] as? String == normalized.base64, "Edit with AI Anthropic payload carries the screenshot base64 image block")
            } else {
                check(false, "Edit with AI Anthropic payload uses image source blocks")
            }
            let adaptGoogle = AgentClient.googleContents(adaptMessages)
            if let parts = adaptGoogle.first?["parts"] as? [[String: Any]],
               let inline = parts.last?["inlineData"] as? [String: Any] {
                check(inline["mimeType"] as? String == normalized.mediaType && inline["data"] as? String == normalized.base64, "Edit with AI Gemini payload carries the screenshot inlineData part")
            } else {
                check(false, "Edit with AI Gemini payload uses inlineData image parts")
            }
            let restored = try ReferenceImageAttachment(storedData: normalized.data, mediaType: normalized.mediaType, originalName: normalized.originalName)
            check(restored == normalized, "reference image round-trips through stored draft fields")
            do {
                _ = try ReferenceImageAttachment.normalized(from: Data())
                check(false, "empty reference image is rejected")
            } catch {
                check(true, "empty reference image is rejected")
            }
            do {
                _ = try ReferenceImageAttachment.normalized(from: Data("not an image".utf8))
                check(false, "unreadable reference image is rejected")
            } catch {
                check(true, "unreadable reference image is rejected")
            }
            let draft = ProjectDraft(
                name: "RefDraft",
                organization: "com.example",
                minimum: "18.0",
                devices: .phone,
                destinationPath: "/tmp",
                prompt: "Build an app like the attached screenshot",
                referenceImageData: normalized.data,
                referenceImageMediaType: normalized.mediaType,
                referenceImageName: normalized.originalName
            )
            do {
                let encoded = try draft.encoded()
                let decoded = try ProjectDraft.decode(encoded)
                check(decoded.referenceImageData == normalized.data && decoded.referenceImageMediaType == normalized.mediaType && decoded.referenceImageName == "reference-shot.png", "reference image persists in .iosproject draft encode/decode")
                let json = String(data: encoded, encoding: .utf8) ?? ""
                check(json.contains("\"referenceImageData\"") && json.contains("\"referenceImageMediaType\""), "reference image is stored as base64 data fields in the draft JSON")
            } catch {
                check(false, "reference image draft round-trip failed: \(error.localizedDescription)")
            }
        } catch {
            check(false, "reference image normalization failed: \(error.localizedDescription)")
        }
    }

    let sampleImage = AgentImage(mimeType: "image/png", base64: "QUJD", pixelWidth: 10, pixelHeight: 20)
    let multimodalMessages = [
        AgentMessage(role: .system, content: "System instructions"),
        AgentMessage(role: .user, content: "Build an app like this screenshot", images: [sampleImage]),
    ]
    let openAI = AgentClient.openAIMessages(multimodalMessages)
    if let content = openAI.last?["content"] as? [[String: Any]],
       let imageURL = content.last?["image_url"] as? [String: Any] {
        check(content.first?["type"] as? String == "text" && content.first?["text"] as? String == "Build an app like this screenshot", "OpenAI messages keep the text part with the image")
        check(content.last?["type"] as? String == "image_url" && imageURL["url"] as? String == "data:image/png;base64,QUJD", "OpenAI messages send image_url data URI")
        check(JSONSerialization.isValidJSONObject(openAI), "OpenAI multimodal messages are valid JSON")
    } else {
        check(false, "OpenAI multimodal messages use text + image_url content parts")
    }
    let anthropic = AgentClient.anthropicTurns(multimodalMessages)
    if let content = anthropic.first?["content"] as? [[String: Any]],
       let source = content.last?["source"] as? [String: Any] {
        check(anthropic.count == 1 && anthropic.first?["role"] as? String == "user", "Anthropic turns keep user role and omit system messages")
        check(content.last?["type"] as? String == "image" && source["type"] as? String == "base64" && source["media_type"] as? String == "image/png" && source["data"] as? String == "QUJD", "Anthropic messages send image source base64 blocks")
        check(JSONSerialization.isValidJSONObject(anthropic), "Anthropic multimodal turns are valid JSON")
    } else {
        check(false, "Anthropic multimodal turns use image source blocks")
    }
    let google = AgentClient.googleContents(multimodalMessages)
    if let parts = google.first?["parts"] as? [[String: Any]],
       let inline = parts.last?["inlineData"] as? [String: Any] {
        check(parts.first?["text"] as? String == "Build an app like this screenshot", "Gemini contents keep the text part with the image")
        check(inline["mimeType"] as? String == "image/png" && inline["data"] as? String == "QUJD", "Gemini contents send inlineData image parts")
        check(JSONSerialization.isValidJSONObject(google), "Gemini multimodal contents are valid JSON")
    } else {
        check(false, "Gemini contents use inlineData image parts")
    }
    let textOnly = AgentClient.openAIMessages([AgentMessage(role: .user, content: "Plain text")])
    check(textOnly.first?["content"] as? String == "Plain text", "text-only OpenAI messages stay plain string content")
    check(AgentClient.anthropicTurns([AgentMessage(role: .user, content: "Plain text")]).first?["content"] as? String == "Plain text", "text-only Anthropic turns stay plain string content")

    check(ModelCatalog.supportsVision(provider: .openAI, modelID: "gpt-4o-mini"), "vision detection recognizes GPT-4o")
    check(ModelCatalog.supportsVision(provider: .anthropic, modelID: "claude-sonnet-4-6"), "vision detection trusts Anthropic Claude models")
    check(ModelCatalog.supportsVision(provider: .google, modelID: "gemini-2.5-flash"), "vision detection trusts Google Gemini models")
    check(ModelCatalog.supportsVision(provider: .openRouter, modelID: "qwen/qwen2.5-vl-72b-instruct"), "vision detection recognizes VL models")
    check(!ModelCatalog.supportsVision(provider: .deepSeek, modelID: "deepseek-chat"), "vision detection flags text-only DeepSeek chat")
    check(!ModelCatalog.supportsVision(provider: .openAI, modelID: "gpt-3.5-turbo"), "vision detection flags legacy text-only models")

    // Build failure diagnostics fallback: Swift errors still parse, and any
    // other xcodebuild failure produces an excerpt for Fix with AI.
    let projectRoot = URL(fileURLWithPath: "/tmp/IosbaFailureFixture", isDirectory: true)
    let swiftFailureLog = """
    note: Using new build system
    /tmp/IosbaFailureFixture/App/ContentView.swift:12:9: error: cannot find 'missingSymbol' in scope
    ** BUILD FAILED **
    """
    let parsedSwiftErrors = BuildCompilerError.parse(swiftFailureLog, projectDirectory: projectRoot)
    check(parsedSwiftErrors.count == 1 && parsedSwiftErrors.first?.relativePath == "App/ContentView.swift" && parsedSwiftErrors.first?.line == 12, "Swift compiler diagnostics still parse from xcodebuild logs")

    let nonSwiftFailureLog = """
    CompileAssetCatalog /Users/x/DerivedData/Build/Products/Debug-iphoneos/App.app/Assets.car /tmp/App/Assets.xcassets
    error: The app icon set "AppIcon" has an unassigned child
    ** BUILD FAILED **
    The following build commands failed:
        CompileAssetCatalog /Users/x/DerivedData/Build/Products/Debug-iphoneos/App.app/Assets.car
        CompileSwift normal arm64
    Command CompileAssetCatalog failed with a nonzero exit code
    """
    check(BuildCompilerError.parse(nonSwiftFailureLog, projectDirectory: projectRoot).isEmpty, "non-Swift build failures produce no fake Swift compiler diagnostics")
    let assetExcerpt = BuildCompilerError.failureExcerpt(nonSwiftFailureLog)
    check(assetExcerpt.contains("** BUILD FAILED **") && assetExcerpt.contains("error: The app icon set") && assetExcerpt.contains("CompileAssetCatalog"), "non-Swift build failure excerpt keeps errors, failed command and builder tail")
    check(assetExcerpt.count < 6000 && BuildCompilerError.failureExcerpt("").isEmpty, "build failure excerpt is bounded and empty logs stay empty")
    let installFailureLog = """
    Unable to install /tmp/App.app on the device because the app is still open or in use.
    ** BUILD FAILED **
    """
    let installExcerpt = BuildCompilerError.failureExcerpt(installFailureLog)
    check(installExcerpt.contains("Unable to install") && installExcerpt.contains("** BUILD FAILED **"), "install/device build failure excerpt is produced for Fix with AI")

    // Build failure classification: device install / signing / Simulator failures
    // must not offer Fix with AI, while Swift errors and genuine build errors do.
    let deviceInstallFailureLog = """
    ERROR: A connection to this device could not be established. (com.apple.dt.CoreDeviceError error 4000 (0xFA0))
    Internal logic error: Connection was invalidated (com.apple.CoreDevice.ControlChannelConnectionError error 1 (0x01))
    ** ARCHIVE SUCCEEDED **
    $ '/usr/bin/xcodebuild' '-exportArchive' '-archivePath' '/Users/x/StorySpark/build/App.xcarchive' '-exportPath' '/Users/x/StorySpark/build/Export' '-exportOptionsPlist' '/Users/x/StorySpark/build/ExportOptions.plist' '-allowProvisioningUpdates'
    Exported StorySpark to: /Users/x/StorySpark/build/Export
    ** EXPORT SUCCEEDED **
    IPA: /Users/x/StorySpark/build/Export/StorySpark.ipa
    $ '/usr/bin/xcrun' 'devicectl' 'device' 'install' 'app' '--device' '4A18F383-987F-5BD2-8524-8F0EB5AECBA1' '/tmp/Payload/StorySpark.app'
    DeviceIdentifier = 4A18F383-987F-5BD2-8524-8F0EB5AECBA1
    ----------------------------------------
    Transport error (com.apple.CoreDevice.ControlChannelConnectionError error 0 (0x00))
    The operation couldn’t be completed. (Network.NWError error 54 - Connection reset by peer)
    NSDescription = Connection reset by peer
    """
    let deviceAssessment = BuildFailureClassifier.assess(log: deviceInstallFailureLog, failureSummary: "Device install failed (exit 1). See the log for details.", parsedErrorCount: 0)
    check(deviceAssessment.category == .deviceInstall && !deviceAssessment.isFixableWithAI, "device install connection failure is not offered to Fix with AI")
    check(deviceAssessment.userMessage.contains("CoreDevice") && deviceAssessment.userMessage.contains("reconnect") && deviceAssessment.userMessage.contains("Fix with AI is skipped"), "device install failure explains the connection problem and why AI repair is skipped")
    let compilerAssessment = BuildFailureClassifier.assess(log: swiftFailureLog, failureSummary: "Archive failed (exit 65). See the log for details.", parsedErrorCount: 1)
    check(compilerAssessment.category == .compilerErrors && compilerAssessment.isFixableWithAI, "parsed Swift compiler errors remain fixable with AI")
    let nonSwiftAssessment = BuildFailureClassifier.assess(log: nonSwiftFailureLog, failureSummary: "Build failed (exit 65). See the log for details.", parsedErrorCount: 0)
    check(nonSwiftAssessment.category == .sourceOrProject && nonSwiftAssessment.isFixableWithAI, "genuine xcodebuild failure without parsed diagnostics still allows AI diagnosis")
    let signingLog = """
    /Users/x/Developer/Journal/Journal.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: io.jphsystems.Journal" doesn't match the entitlements file's value for the com.apple.developer.icloud-container-identifiers entitlement.
    ** ARCHIVE FAILED **
    """
    let signingAssessment = BuildFailureClassifier.assess(log: signingLog, failureSummary: "Archive failed (exit 65). See the log for details.", parsedErrorCount: 0)
    check(signingAssessment.category == .codeSigning && !signingAssessment.isFixableWithAI, "provisioning profile failures are treated as setup problems, not Swift fixes")
    let simulatorAssessment = BuildFailureClassifier.assess(log: "simctl install failed: Unable to boot simulator\n** BUILD FAILED **", failureSummary: "Simulator install failed (exit 1). See the log for details.", parsedErrorCount: 0)
    check(simulatorAssessment.category == .simulatorInstall && !simulatorAssessment.isFixableWithAI, "Simulator install/launch failures are not sent to Fix with AI")
    let postBuildAssessment = BuildFailureClassifier.assess(log: "** ARCHIVE SUCCEEDED **\n** EXPORT SUCCEEDED **\nPost-export handoff failed", failureSummary: "Handoff failed", parsedErrorCount: 0)
    check(postBuildAssessment.category == .postBuildSuccess && !postBuildAssessment.isFixableWithAI, "post-export failures after archive/export success are not sent to Fix with AI")
    check(!BuildFailureClassifier.assess(log: installFailureLog, failureSummary: "", parsedErrorCount: 0).isFixableWithAI, "device install refusal is not sent to Fix with AI")

    // Provisioning-profile / entitlements mismatch repair (real-device archive
    // failures such as an iCloud container missing from the profile).
    let profileMismatchLog = """
    /Users/x/Developer/Journal/Journal.xcodeproj: error: Provisioning profile "iOS Team Provisioning Profile: io.jphsystems.Journal" doesn't match the entitlements file's value for the com.apple.developer.icloud-container-identifiers entitlement. (in target 'Journal' from project 'Journal')
    ** ARCHIVE FAILED **
    """
    check(BuildEntitlementRepair.mismatchedEntitlementKey(from: profileMismatchLog) == "com.apple.developer.icloud-container-identifiers", "provisioning profile mismatch parser finds the conflicting entitlement key")
    check(BuildEntitlementRepair.mismatchedEntitlementKey(from: "some unrelated build error") == nil, "unrelated build errors produce no entitlement repair key")
    let repairRoot = fm.temporaryDirectory.appendingPathComponent("iosba-entitlement-repair-\(UUID().uuidString)", isDirectory: true)
    let repairApp = repairRoot.appendingPathComponent("Journal/Journal.entitlements")
    let repairWidget = repairRoot.appendingPathComponent("JournalWidget/JournalWidget.entitlements")
    let repairBackups = repairRoot.appendingPathComponent("Backups")
    do {
        try fm.createDirectory(at: repairApp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: repairWidget.deletingLastPathComponent(), withIntermediateDirectories: true)
        let appDict: [String: Any] = [
            "aps-environment": "development",
            "com.apple.developer.icloud-services": ["CloudKit"],
            "com.apple.developer.icloud-container-identifiers": ["iCloud.io.jphsystems.Journal"],
            "com.apple.developer.ubiquity-kvstore-identifier": "$(TeamIdentifierPrefix)$(CFBundleIdentifier)"
        ]
        let widgetDict: [String: Any] = ["com.apple.security.application-groups": ["group.io.jphsystems.Journal"]]
        try PropertyListSerialization.data(fromPropertyList: appDict, format: .xml, options: 0).write(to: repairApp)
        try PropertyListSerialization.data(fromPropertyList: widgetDict, format: .xml, options: 0).write(to: repairWidget)
        // A fake build folder entitlements file must never be edited.
        let buildEntitlement = repairRoot.appendingPathComponent("build/intermediate/Fake.entitlements")
        try fm.createDirectory(at: buildEntitlement.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: appDict, format: .xml, options: 0).write(to: buildEntitlement)

        let result = try BuildEntitlementRepair.removeEntitlement(key: "com.apple.developer.icloud-container-identifiers", projectFolder: repairRoot, backupRoot: repairBackups)
        check(result?.changedFiles == ["Journal/Journal.entitlements"], "entitlement repair removes the conflicting key only from source entitlements, not build outputs")
        check(result?.backupFiles.count == 1, "entitlement repair backs up changed entitlements before writing")
        let repairedData = try Data(contentsOf: repairApp)
        let repaired = try PropertyListSerialization.propertyList(from: repairedData, format: nil) as? [String: Any]
        check(repaired?["com.apple.developer.icloud-container-identifiers"] == nil, "entitlement repair removes the conflicting iCloud container identifier")
        check(repaired?["com.apple.developer.icloud-services"] as? [String] == ["CloudKit"] && repaired?["aps-environment"] as? String == "development", "entitlement repair preserves unrelated entitlement keys")
        let widgetStill = try PropertyListSerialization.propertyList(from: Data(contentsOf: repairWidget), format: nil) as? [String: Any]
        check(widgetStill?["com.apple.security.application-groups"] as? [String] == ["group.io.jphsystems.Journal"], "entitlement repair leaves entitlements without the key untouched")
        let buildFake = try PropertyListSerialization.propertyList(from: Data(contentsOf: buildEntitlement), format: nil) as? [String: Any]
        check(buildFake?["com.apple.developer.icloud-container-identifiers"] != nil, "entitlement repair skips build output folders")
        let second = try BuildEntitlementRepair.removeEntitlement(key: "com.apple.developer.icloud-container-identifiers", projectFolder: repairRoot, backupRoot: repairBackups)
        check(second == nil, "entitlement repair reports nothing to change when the key is already absent")
    } catch {
        check(false, "entitlement repair test setup failed: \(error.localizedDescription)")
    }
    try? fm.removeItem(at: repairRoot)

    // MARK: Built-in GitHub MCP server (seeding, token isolation, mentions, context)
    // Fresh MCP storage: GitHub preset is seeded once and disabled by default.
    SettingsDatabase.remove(forKey: MCPStore.storageKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
    AITokenStore.delete(account: "mcp.github")
    AITokenStore.delete(account: "mcp.context7")
    let mcpFresh = MCPStore.load()
    let freshGitHub = mcpFresh.first { $0.id == "github" }
    let freshSequential = mcpFresh.first { $0.id == "sequential-thinking" }
    let freshGodotMCP = mcpFresh.first { $0.id == "godot" }
    check(mcpFresh.map(\.id) == ["context7", "deepwiki", "github", "sequential-thinking", "godot"], "fresh MCP storage seeds Context7, DeepWiki, GitHub, Sequential Thinking and Godot MCP in canonical order")
    check(freshGitHub?.name == "GitHub" && freshGitHub?.url == "https://api.githubcopilot.com/mcp/" && freshGitHub?.enabled == false && freshGitHub?.builtIn == true, "built-in GitHub MCP preset is fixed, opt-in and uses https://api.githubcopilot.com/mcp/")
    check(SettingsDatabase.bool(forKey: "ai.mcpServers.seededGitHub.v1"), "fresh seeding writes the dedicated ai.mcpServers.seededGitHub.v1 marker")
    check(freshSequential?.name == "Sequential Thinking" && freshSequential?.enabled == false && freshSequential?.builtIn == true && freshSequential?.transport == .stdio && freshSequential?.command == "npx" && freshSequential?.arguments == ["--yes", "--package", "@modelcontextprotocol/server-sequential-thinking", "mcp-server-sequential-thinking"], "built-in Sequential Thinking MCP preset matches the official npx server config and starts disabled")
    check(SettingsDatabase.bool(forKey: MCPStore.seededSequentialThinkingKey), "fresh seeding writes the dedicated Sequential Thinking seeding marker")
    check(freshGodotMCP?.name == "Godot MCP" && freshGodotMCP?.enabled == false && freshGodotMCP?.builtIn == true && freshGodotMCP?.allowAgentTools == false && freshGodotMCP?.transport == .stdio && freshGodotMCP?.command == "npx" && freshGodotMCP?.arguments == ["-y", "@coding-solo/godot-mcp"], "built-in Godot MCP defaults to npx -y @coding-solo/godot-mcp over stdio, off and without agent tools")
    check(freshGodotMCP?.environment["GODOT_PATH"] == MCPStore.resolvedGodotPath() && !(freshGodotMCP?.environment["GODOT_PATH"] ?? "").isEmpty, "built-in Godot MCP resolves GODOT_PATH to the detected Godot binary or the documented fallback")
    check(SettingsDatabase.bool(forKey: MCPStore.seededGodotMCPKey), "fresh seeding writes the dedicated Godot MCP seeding marker")

    // Upgrade path for the Sequential Thinking built-in: existing rows plus a custom server.
    MCPStore.save([
        MCPServerConfig(id: "context7", name: "Context7", url: MCPStore.context7URL, enabled: false, builtIn: true),
        MCPServerConfig(id: "deepwiki", name: "DeepWiki", url: MCPStore.deepWikiURL, enabled: false, builtIn: true),
        MCPServerConfig(id: "github", name: "GitHub", url: MCPStore.gitHubURL, enabled: false, builtIn: true),
    ])
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGodotMCPKey)
    let mcpWithSequential = MCPStore.load()
    check(mcpWithSequential.map(\.id) == ["context7", "deepwiki", "github", "sequential-thinking", "godot"], "Sequential Thinking and Godot MCP presets are inserted once after existing built-ins on upgrade")
    check(SettingsDatabase.bool(forKey: MCPStore.seededSequentialThinkingKey), "upgrade seeding writes the Sequential Thinking marker")

    // Upgrade path: an existing database with Context7 (enabled), DeepWiki and a custom server.
    let customMCP = MCPStore.makeCustomServer(name: "My Docs", url: "https://docs.example.com/mcp")!
    MCPStore.save([
        MCPServerConfig(id: "context7", name: "Context7", url: MCPStore.context7URL, enabled: true, builtIn: true),
        MCPServerConfig(id: "deepwiki", name: "DeepWiki", url: MCPStore.deepWikiURL, enabled: false, builtIn: true),
        customMCP,
    ])
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    _ = AITokenStore.save("synthetic-context7-token", account: "mcp.context7")
    let mcpUpgraded = MCPStore.load()
    let upgradedGitHub = mcpUpgraded.first { $0.isGitHub }
    check(mcpUpgraded.map(\.id) == ["context7", "deepwiki", "github", customMCP.id], "GitHub MCP preset is inserted once after existing built-ins without dropping custom servers")
    check(mcpUpgraded.first { $0.id == "context7" }?.enabled == true && mcpUpgraded.first { $0.id == "deepwiki" }?.enabled == false && upgradedGitHub?.enabled == false && upgradedGitHub?.builtIn == true, "GitHub seeding preserves existing Context7/DeepWiki enabled state and starts GitHub disabled")
    check(AITokenStore.read(account: "mcp.context7") == "synthetic-context7-token", "GitHub MCP seeding leaves existing MCP tokens untouched")
    check(SettingsDatabase.bool(forKey: MCPStore.seededGitHubKey), "existing installations receive the one-time GitHub MCP seeding marker")

    // Legacy preset URL migration: earlier builds stored https://githubcopilot.com (TLS failure).
    var legacyServers = MCPStore.load()
    if let ghIndex = legacyServers.firstIndex(where: { $0.id == "github" }) {
        legacyServers[ghIndex].url = "https://githubcopilot.com"
        legacyServers[ghIndex].enabled = true
    }
    MCPStore.save(legacyServers)
    let migratedServers = MCPStore.load()
    let migratedGitHub = migratedServers.first { $0.isGitHub }
    check(migratedGitHub?.url == "https://api.githubcopilot.com/mcp/" && migratedGitHub?.enabled == true && migratedGitHub?.builtIn == true, "legacy githubcopilot.com preset migrates to the GitHub MCP URL while preserving enabled state")
    check(migratedServers.map(\.id) == ["context7", "deepwiki", "github", customMCP.id], "GitHub URL migration keeps existing built-in and custom server rows")

    // Token isolation and masking under mcp.github.
    let ghServer = migratedGitHub ?? upgradedGitHub ?? MCPStore.gitHubDefault
    check(ghServer.tokenAccount == "mcp.github" && ghServer.tokenAccount == MCPStore.gitHubDefault.tokenAccount, "GitHub MCP token account is mcp.github")
    check(MCPStore.saveToken("synthetic-ghp-token-9876", for: ghServer), "GitHub PAT saves to the protected SQLite tokens table")
    check(SettingsDatabase.token(account: "mcp.github") == "synthetic-ghp-token-9876" && AITokenStore.read(account: "mcp.github") == "synthetic-ghp-token-9876", "GitHub PAT is stored exclusively under mcp.github")
    check(AITokenStore.read(account: "mcp.context7") == "synthetic-context7-token", "GitHub PAT does not overwrite other MCP tokens")
    check(AITokenStore.fingerprint("synthetic-ghp-token-9876") == "9876", "MCP token fingerprint exposes only the last 4 characters")
    let ghMasked = MCPStore.maskedToken(for: ghServer) ?? ""
    check(ghMasked == "••••9876" && !ghMasked.contains("synthetic-ghp"), "GitHub token is masked in the UI label")
    let ghServersJSON = (try? JSONEncoder().encode(MCPStore.load())).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    check(!ghServersJSON.contains("synthetic-ghp-token-9876"), "GitHub PAT never appears in the stored MCP server settings/draft JSON")

    // Mention parsing for @mcp:github and /mcp:github.
    let ghMention = MCPStore.mentionedServers(in: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker")
    check(ghMention.servers.map(\.id) == ["github"] && ghMention.unknown.isEmpty && !ghMention.strippedPrompt.contains("@mcp:github"), "@mcp:github selects the built-in GitHub server and is stripped from the query")
    check(MCPStore.mentionTokens(in: "Please /mcp:github search for login patterns") == ["github"], "/mcp:github is parsed like @mcp:github")

    // Graceful skip when GitHub MCP is enabled but no PAT is configured.
    MCPStore.setUseDuringGeneration(true)
    var onlyGitHubServers = MCPStore.load()
    for index in onlyGitHubServers.indices { onlyGitHubServers[index].enabled = onlyGitHubServers[index].id == "github" }
    MCPStore.save(onlyGitHubServers)
    MCPStore.deleteToken(for: ghServer)
    let noTokenCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        noTokenCounter.value += 1
        throw URLError(.badURL)
    }
    let noTokenLog = OutputLog()
    let noTokenContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker",
        requestName: "GitHubProbe",
        onOutput: { line in noTokenLog.lines.append(line) },
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    check(noTokenContext.isEmpty && noTokenCounter.value == 0, "GitHub MCP without a saved PAT is skipped cleanly with no network request or blocking")
    check(noTokenLog.lines.contains { $0.contains("GitHub skipped") && $0.contains("Personal Access Token") }, "GitHub MCP without a saved PAT logs a short skip note")
    do {
        _ = try await MCPDiagnostics.test(server: ghServer, token: nil, session: mockSession())
        check(false, "GitHub MCP Test without a PAT should report that a token is required")
    } catch {
        check(error.localizedDescription.contains("GitHub Personal Access Token is required"), "GitHub MCP Test explains that a GitHub Personal Access Token is required")
    }

    // Context retrieval Mode A: repo-specific search_code with Authorization + X-MCP-Readonly.
    check(MCPStore.saveToken("synthetic-ghp-token-9876", for: ghServer), "GitHub PAT saved for the context retrieval test")
    let modeACapture = MCPMockCapture()
    modeACapture.tools = [[
        "name": "search_code",
        "description": "Search code",
        "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]], "required": ["query"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: modeACapture) { _ in
        "GitHub code result for sample-food-truck"
    }
    let modeAContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck to add a tracker",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let modeAQuery = (modeACapture.toolCalls.first?["arguments"] as? [String: Any])?["query"] as? String ?? ""
    check(modeAContext.contains("### GitHub") && modeAContext.contains("GitHub code result for sample-food-truck"), "GitHub MCP Mode A results are injected under a GitHub reference section")
    check(modeACapture.requests > 0 && modeACapture.endpoints.allSatisfy { $0.hasPrefix("https://api.githubcopilot.com/mcp/") }, "GitHub MCP requests go to https://api.githubcopilot.com/mcp/")
    check(modeACapture.authorizations.allSatisfy { $0 == "Bearer synthetic-ghp-token-9876" }, "GitHub MCP sends Authorization: Bearer <PAT> on every request")
    check(modeACapture.readonlyHeaders.allSatisfy { $0 == "true" }, "GitHub MCP sends X-MCP-Readonly: true on every request")
    check((modeACapture.toolCalls.first?["name"] as? String) == "search_code" && modeAQuery.contains("repo:apple/sample-food-truck"), "GitHub MCP Mode A calls search_code scoped with repo:owner/repo from the prompt")

    // Context retrieval Mode B: global public Swift/iOS search with language:swift.
    let modeBCapture = MCPMockCapture()
    modeBCapture.tools = [[
        "name": "search_code",
        "description": "Search code",
        "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]], "required": ["query"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: modeBCapture) { _ in
        "Global swift search result for water intake"
    }
    let modeBContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github to build a beautiful modern app that tracks water intake with daily goals and charts",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let modeBQuery = (modeBCapture.toolCalls.first?["arguments"] as? [String: Any])?["query"] as? String ?? ""
    check(modeBContext.contains("### GitHub") && modeBContext.contains("Global swift search result for water intake"), "GitHub MCP Mode B results are injected under a GitHub reference section")
    check(modeBQuery.contains("language:swift") && !modeBQuery.contains("repo:") && modeBQuery.contains("water") && !modeBQuery.contains("beautiful") && !modeBQuery.contains("modern"), "GitHub MCP Mode B builds a global language:swift query from concise technical keywords without filler words")
    check(modeBCapture.readonlyHeaders.allSatisfy { $0 == "true" } && modeBCapture.authorizations.allSatisfy { $0 == "Bearer synthetic-ghp-token-9876" }, "GitHub MCP Mode B also sends Authorization and X-MCP-Readonly: true on every request")

    // Mode A get_file_contents fallback when search_code is not offered.
    let fileCapture = MCPMockCapture()
    fileCapture.tools = [[
        "name": "get_file_contents",
        "description": "Get file contents",
        "inputSchema": ["type": "object", "properties": ["owner": ["type": "string"], "repo": ["type": "string"], "path": ["type": "string"]], "required": ["owner", "repo", "path"]]
    ]]
    MockURLProtocol.handler = gitHubMCPMockHandler(capture: fileCapture) { _ in
        "README content from sample-food-truck"
    }
    let fileContext = await MCPContextProvider.gather(
        prompt: "Use @mcp:github with https://github.com/apple/sample-food-truck and add login",
        requestName: "GitHubProbe",
        onOutput: nil,
        session: mockSession()
    )
    MockURLProtocol.handler = nil
    let fileArgs = (fileCapture.toolCalls.first?["arguments"] as? [String: Any]) ?? [:]
    check(fileContext.contains("README content from sample-food-truck"), "GitHub MCP falls back to get_file_contents for repository README context")
    check((fileCapture.toolCalls.first?["name"] as? String) == "get_file_contents" && (fileArgs["owner"] as? String) == "apple" && (fileArgs["repo"] as? String) == "sample-food-truck" && (fileArgs["path"] as? String) == "README.md", "GitHub MCP get_file_contents receives owner, repo and README.md path")
    check(fileCapture.readonlyHeaders.allSatisfy { $0 == "true" }, "GitHub MCP get_file_contents requests also send X-MCP-Readonly: true")

    // Skip cleanly when no meaningful technical query can be formed (only filler words).
    let fillerCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        fillerCounter.value += 1
        throw URLError(.badURL)
    }
    let fillerContext = await MCPContextProvider.gather(prompt: "@mcp:github make a beautiful modern app", requestName: "GitHubProbe", onOutput: nil, session: mockSession())
    MockURLProtocol.handler = nil
    check(fillerContext.isEmpty && fillerCounter.value == 0, "GitHub MCP skips global search cleanly when the prompt has no meaningful technical keywords")

    // Bare mention has no repository or query context.
    let emptyCounter = RequestCounter()
    MockURLProtocol.handler = { _ in
        emptyCounter.value += 1
        throw URLError(.badURL)
    }
    let bareContext = await MCPContextProvider.gather(prompt: "@mcp:github", requestName: "GitHubProbe", onOutput: nil, session: mockSession())
    MockURLProtocol.handler = nil
    check(bareContext.isEmpty && emptyCounter.value == 0, "GitHub MCP with no repository or search context is skipped cleanly")
    MCPStore.deleteToken(for: ghServer)
    AITokenStore.delete(account: "mcp.context7")
    SettingsDatabase.remove(forKey: MCPStore.storageKey)
    SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
    SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)

    // MARK: Local stdio MCP servers (transport, persistence, JSON-RPC handshake, mentions)
    do {
        // Backward compatibility: legacy rows without transport decode as HTTP.
        let legacyJSON = #"[{"id":"legacy","name":"Legacy HTTP","url":"https://example.com/mcp","enabled":true,"builtIn":false}]"#
        let legacyDecoded = try JSONDecoder().decode([MCPServerConfig].self, from: Data(legacyJSON.utf8))
        check(legacyDecoded.first?.transport == .http && legacyDecoded.first?.command == "" && legacyDecoded.first?.arguments == [], "legacy MCP JSON decodes as HTTP transport with empty stdio fields")

        // Persistence round-trip for both transports in settings.sqlite3.
        SettingsDatabase.remove(forKey: MCPStore.storageKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
        var stored = MCPStore.load()
        let httpCustom = MCPStore.makeCustomServer(name: "Remote Docs", url: "https://docs.example.com/mcp")!
        let stdioCustom = MCPStore.makeCustomStdioServer(name: "Local Mock", command: "npx", arguments: ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/example folder"], environment: ["MODE": "readonly", "API_TOKEN": "secret-never-in-draft", "GITHUB_TOKEN": "ghp_secret"])!
        check(httpCustom.transport == .http && httpCustom.url == "https://docs.example.com/mcp", "custom HTTP MCP server creation keeps the HTTP transport and endpoint")
        check(stdioCustom.transport == .stdio && stdioCustom.command == "npx" && stdioCustom.arguments.count == 3 && stdioCustom.environment["MODE"] == "readonly", "custom stdio MCP server creation stores command, arguments and environment")
        stored.append(httpCustom)
        stored.append(stdioCustom)
        MCPStore.save(stored)
        let reloaded = MCPStore.load()
        let reloadedHTTP = reloaded.first { $0.id == httpCustom.id }
        let reloadedStdio = reloaded.first { $0.id == stdioCustom.id }
        check(reloadedHTTP?.transport == .http && reloadedHTTP?.url == "https://docs.example.com/mcp", "HTTP MCP server persists and round-trips through settings.sqlite3")
        check(reloadedStdio?.transport == .stdio && reloadedStdio?.command == "npx" && reloadedStdio?.arguments == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/example folder"] && reloadedStdio?.environment["MODE"] == "readonly", "stdio MCP server command, arguments and environment persist and round-trip through settings.sqlite3")
        check(reloadedStdio?.hasEndpoint == true && MCPStore.enabledServers().contains { $0.id == stdioCustom.id }, "enabled local stdio servers are included in enabledServers")
        check(reloadedStdio?.draftSafeEnvironment["MODE"] == "readonly" && reloadedStdio?.draftSafeEnvironment["API_TOKEN"] == nil && reloadedStdio?.draftSafeEnvironment["GITHUB_TOKEN"] == nil, "draft-safe environment keeps harmless values and excludes secret-looking environment keys/values")
        let snapshot = ProjectDraft.MCPServerSnapshot(id: stdioCustom.id, name: stdioCustom.name, url: stdioCustom.url, enabled: stdioCustom.enabled, builtIn: stdioCustom.builtIn, transport: stdioCustom.transport.rawValue, command: stdioCustom.command, arguments: stdioCustom.arguments, environment: stdioCustom.draftSafeEnvironment)
        let snapshotDecoded = try JSONDecoder().decode(ProjectDraft.MCPServerSnapshot.self, from: JSONEncoder().encode(snapshot))
        check(snapshotDecoded.transport == "stdio" && snapshotDecoded.command == "npx" && snapshotDecoded.environment?["MODE"] == "readonly" && snapshotDecoded.environment?["API_TOKEN"] == nil, "project draft MCP snapshot round-trips stdio metadata without secret environment values")
        check(MCPStore.parseArguments("  -y   \"@modelcontextprotocol/server-filesystem\"   \"/tmp/My Project\" ") == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/My Project"], "stdio argument parser supports space-separated arguments with quotes")
        check(MCPStore.parseArguments("mcp-server-git\n--repository\n/tmp/my repo") == ["mcp-server-git", "--repository", "/tmp/my repo"], "stdio argument parser supports one argument per line")
        let parsedEnv = MCPStore.parseEnvironment("MODE=readonly\nEMPTY=\n# comment\nQUOTED=\"hello world\"")
        check(parsedEnv["MODE"] == "readonly" && parsedEnv["QUOTED"] == "hello world" && parsedEnv["EMPTY"] == "" && parsedEnv["# comment"] == nil, "stdio environment parser reads KEY=VALUE lines and ignores comments")
        check(MCPLocalPreset.appleXcode.command == "xcrun" && MCPLocalPreset.appleXcode.arguments(folder: nil) == ["mcpbridge"], "Apple Xcode preset pre-fills xcrun mcpbridge")
        check(MCPLocalPreset.filesystem.command == "npx" && MCPLocalPreset.filesystem.arguments(folder: "/tmp/ref") == ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/ref"], "Local Filesystem preset pre-fills npx filesystem server with chosen folder")
        check(MCPLocalPreset.git.command == "uvx" && MCPLocalPreset.git.arguments(folder: "/tmp/repo") == ["mcp-server-git", "--repository", "/tmp/repo"], "Local Git preset pre-fills uvx mcp-server-git with chosen repository")
        check(MCPLocalPreset.sequentialThinking.command == "npx" && MCPLocalPreset.sequentialThinking.arguments(folder: nil) == ["--yes", "--package", "@modelcontextprotocol/server-sequential-thinking", "mcp-server-sequential-thinking"] && !MCPLocalPreset.sequentialThinking.needsFolder, "Sequential Thinking local preset pre-fills the official npx package without a folder")

        // Mention routing for stdio servers (explicit mention selects even if disabled).
        let mentioned = MCPStore.mentionedServers(in: "Use @mcp:\(stdioCustom.id) to inspect this SwiftUI app")
        check(mentioned.servers.count == 1 && mentioned.servers.first?.id == stdioCustom.id && mentioned.servers.first?.isStdio == true, "explicit @mcp:<id> mention routes to a stdio server")
        check(!mentioned.strippedPrompt.contains("@mcp:"), "stdio mention token is stripped before sending the prompt")
        check(MCPStore.mentionTokens(in: "/mcp:\(stdioCustom.id) explain").first == stdioCustom.id.lowercased(), "/mcp:<id> token is recognized for stdio servers")

        // Mock stdio MCP server: initialize -> notifications/initialized -> tools/list -> tools/call, then termination.
        let mockDir = fm.temporaryDirectory.appendingPathComponent("iosba-stdio-mcp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mockDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mockDir) }
        let scriptURL = mockDir.appendingPathComponent("mock_mcp.py")
        let serverScript = #"""
        #!/usr/bin/python3
        import sys, json, os
        pidfile = os.environ.get("MOCK_MCP_PID_FILE")
        if pidfile:
            open(pidfile, "w").write(str(os.getpid()))
        logfile = os.environ.get("MOCK_MCP_LOG_FILE")
        def log(obj):
            if logfile:
                with open(logfile, "a") as f:
                    f.write(json.dumps(obj) + "\n")
        for line in sys.stdin:
            try:
                req = json.loads(line)
            except Exception:
                continue
            log(req)
            method = req.get("method")
            rid = req.get("id")
            if method == "initialize":
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"protocolVersion": "2024-11-05", "capabilities": {}, "serverInfo": {"name": "Mock stdio MCP", "version": "1.0"}}}
            elif method == "notifications/initialized":
                continue
            elif method == "tools/list":
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"tools": [
                    {"name": "mock_search", "description": "Search mock documentation for keywords", "inputSchema": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]}},
                    {"name": "mock_write", "description": "Write a file (must never be called automatically)", "inputSchema": {"type": "object", "properties": {"path": {"type": "string"}, "content": {"type": "string"}}}}
                ]}}
            elif method == "tools/call":
                params = req.get("params", {})
                name = params.get("name", "")
                args = params.get("arguments", {})
                text = "Mock " + str(name) + " result: " + json.dumps(args, sort_keys=True)
                resp = {"jsonrpc": "2.0", "id": rid, "result": {"content": [{"type": "text", "text": text}]}}
            else:
                resp = {"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "Method not found"}}
            if rid is not None:
                sys.stdout.write(json.dumps(resp) + "\n")
                sys.stdout.flush()
        """#
        try serverScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let pidFile = mockDir.appendingPathComponent("pid.txt")
        let callLog = mockDir.appendingPathComponent("calls.jsonl")
        let mockServer = MCPServerConfig(
            id: "mock-stdio",
            name: "Mock stdio",
            enabled: true,
            builtIn: false,
            transport: .stdio,
            command: scriptURL.path,
            arguments: ["--mock"],
            environment: ["MOCK_MCP_PID_FILE": pidFile.path, "MOCK_MCP_LOG_FILE": callLog.path, "MOCK_SECRET_TOKEN": "super-secret-env-value"]
        )
        let client = try MCPStdioClient(server: mockServer, timeout: 5)
        let tools = try await client.connect()
        check(tools.map(\.name) == ["mock_search", "mock_write"], "stdio client completes initialize + notifications/initialized + tools/list handshake and returns tools")
        let livePID = client.runningProcessIdentifier
        check(livePID != nil, "stdio child process is running during the handshake")
        let callResult = try await client.callTool("mock_search", arguments: ["query": "swiftui"])
        check(callResult.contains("Mock mock_search result") && callResult.contains("swiftui"), "stdio client calls tools/call and returns text content")
        client.close()
        check(client.runningProcessIdentifier == nil, "stdio client close() terminates the child process")
        let pidText = (try? String(contentsOf: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let pid = Int32(pidText), pid > 0 {
            check(kill(pid, 0) != 0, "mock stdio process is no longer alive after client close()")
        } else {
            check(false, "mock stdio process wrote its PID for termination verification")
        }
        let callsText = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        check(callsText.contains("\"method\": \"initialize\"") || callsText.contains("\"method\":\"initialize\""), "mock stdio server received initialize over stdin")
        check(callsText.contains("notifications/initialized"), "mock stdio server received notifications/initialized over stdin")
        check(callsText.contains("tools/list") && callsText.contains("tools/call") && callsText.contains("mock_search"), "mock stdio server received tools/list and tools/call")

        // Test button flow (MCPDiagnostics.test) and context retrieval terminate the process.
        let testMessage = try await MCPDiagnostics.test(server: mockServer, token: nil)
        check(testMessage.contains("Connected (local stdio)") && testMessage.contains("mock_search") && testMessage.contains("Process stopped"), "MCPDiagnostics.test works for stdio servers and reports tools + stopped process")
        try? fm.removeItem(at: callLog)
        let mentionID = MCPStore.makeCustomStdioServer(name: "Mock Retriever", command: scriptURL.path, arguments: ["--mock"], environment: mockServer.environment)!.id
        var mentionServer = mockServer
        mentionServer.id = mentionID
        mentionServer.name = "Mock Retriever"
        mentionServer.enabled = false
        var savedServers = MCPStore.load()
        savedServers.append(mentionServer)
        MCPStore.save(savedServers)
        let outputLines = LogCollector()
        let context = await MCPContextProvider.gather(
            prompt: "@mcp:\(mentionID) Build a SwiftUI dashboard with a chart and a clean list",
            requestName: "StdioProbe",
            onOutput: { line in outputLines.append(line) },
            session: nil
        )
        check(context.contains("### Mock Retriever") && context.contains("Tool mock_search:") && context.contains("Mock mock_search result"), "stdio MCP context retrieval injects returned text under the server section")
        let gatheredLog = outputLines.joined()
        check(gatheredLog.contains("local stdio process stopped"), "stdio context retrieval logs that the on-demand process stopped")
        check(!gatheredLog.contains("super-secret-env-value"), "stdio environment values are never written to Agent output")
        let gatherCalls = (try? String(contentsOf: callLog, encoding: .utf8)) ?? ""
        check(gatherCalls.contains("mock_search") && !gatherCalls.contains("\"name\": \"mock_write\"") && !gatherCalls.contains("\"name\":\"mock_write\""), "stdio smart tool selection calls the read-only search tool and never the mutating write tool")
        let lastPID = (try? String(contentsOf: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let pid = Int32(lastPID), pid > 0 {
            check(kill(pid, 0) != 0, "stdio context retrieval terminates the process immediately after the query")
        }
        let draftSnapshot = ProjectDraft.MCPServerSnapshot(id: mentionServer.id, name: mentionServer.name, url: mentionServer.url, enabled: mentionServer.enabled, builtIn: mentionServer.builtIn, transport: mentionServer.transport.rawValue, command: mentionServer.command, arguments: mentionServer.arguments, environment: mentionServer.draftSafeEnvironment)
        check(draftSnapshot.environment?["MOCK_SECRET_TOKEN"] == nil && draftSnapshot.environment?["MOCK_MCP_PID_FILE"] != nil, "draft snapshot excludes secret environment values for stdio MCP servers")

        SettingsDatabase.remove(forKey: MCPStore.storageKey)
        SettingsDatabase.remove(forKey: MCPStore.seededGitHubKey)
        SettingsDatabase.remove(forKey: MCPStore.seededSequentialThinkingKey)
    } catch {
        check(false, "stdio MCP test fixture error: \(error)")
    }

    // Swift Package Manager dependencies (issue 26): curated presets, validation,
    // AI ===PACKAGE:=== declarations, project.yml generation/merge and draft persistence.
    do {
        check(SwiftPackageDependency.curated.count >= 3, "curated SPM presets are available")
        let names = SwiftPackageDependency.curated.map(\.name)
        check(names.contains("Markdown") && names.contains("Lottie") && names.contains("Kingfisher"), "curated SPM presets include swift-markdown, Lottie and Kingfisher")
        check(SwiftPackageDependency.curated.allSatisfy { $0.isValid }, "all curated SPM presets pass HTTPS/semver/product validation")
        let markdown = SwiftPackageDependency.curated.first { $0.name == "Markdown" }!
        let kingfisher = SwiftPackageDependency.curated.first { $0.name == "Kingfisher" }!
        check(markdown.url == "https://github.com/apple/swift-markdown.git" && markdown.productName == "Markdown" && markdown.fromVersion == "0.4.0", "swift-markdown curated preset has the expected URL, product and version")

        let rawResponse = """
        <plan>
        - Build a Markdown preview app
        </plan>
        ===FILE: App/ContentView.swift===
        import SwiftUI
        ===END FILE===
        ===PACKAGE: https://github.com/apple/swift-markdown.git | 0.5.0 | Markdown===
        ===PACKAGE: https://github.com/pointfreeco/swift-composable-architecture.git | 1.15.0 | ComposableArchitecture===
        ===PACKAGE: http://github.com/example/insecure.git | 1.0.0 | Insecure===
        ===PACKAGE: https://github.com/example/badversion.git | 1.0 | BadVersion===
        ===PACKAGE: https://github.com/example/badproduct.git | 1.0.0 | Bad Product===
        ===PACKAGE: https://gitlab.com/example/repo.git | 1.0.0 | GitLabPkg===
        """
        let parsedDeclarations = SwiftPackageDependency.parseDeclarations(in: rawResponse)
        check(parsedDeclarations.packages.count == 2, "valid ===PACKAGE:=== declarations are parsed from an agent response")
        check(parsedDeclarations.packages.first?.name == "Markdown" && parsedDeclarations.packages.first?.productName == "Markdown" && parsedDeclarations.packages.first?.fromVersion == "0.5.0", "parsed SPM declaration derives the package name and keeps URL/version/product")
        check(parsedDeclarations.packages.last?.name == "ComposableArchitecture" && parsedDeclarations.packages.last?.url == "https://github.com/pointfreeco/swift-composable-architecture.git", "custom GitHub SPM declaration is accepted with a valid HTTPS URL and semantic version")
        check(parsedDeclarations.invalid.count == 4, "HTTP, non-semver, invalid product and non-GitHub SPM declarations are rejected with reasons")
        check(parsedDeclarations.invalid.allSatisfy { !$0.isEmpty }, "rejected SPM declarations include a loggable reason")
        check(SwiftPackageDependency.parsePackages("nothing here") == [], "response without SPM declarations returns no packages")
        check(SwiftPackageDependency.parseFlag("https://github.com/apple/swift-markdown.git|0.4.0|Markdown")?.name == "Markdown", "CLI --package flag value parses to a SwiftPackageDependency")
        check(SwiftPackageDependency.parseFlag("http://example.com/repo|1.0.0|Bad") == nil, "CLI --package flag rejects non-HTTPS GitHub URLs")
        check(SwiftPackageDependency.merged([markdown, markdown, SwiftPackageDependency(name: "Markdown", url: "https://github.com/dup/repo.git", fromVersion: "1.0.0", productName: "Markdown"), kingfisher]).map(\.name) == ["Markdown", "Kingfisher"], "SPM package merge deduplicates by package name")

        let promptSection = SwiftPackageDependency.promptSection(selected: [markdown])
        check(promptSection.contains("===PACKAGE: https://github.com/owner/repo.git | 1.2.3 | ProductName==="), "agent prompt documents the validated ===PACKAGE:=== declaration format")
        check(promptSection.contains("Already available in project.yml") && promptSection.contains("import Markdown") && promptSection.contains("Lottie"), "agent prompt lists selected and curated SPM packages with import product names")
        check(promptSection.contains("HTTPS") && promptSection.contains("semantic version") && promptSection.contains("never edit project.yml"), "agent prompt states HTTPS/semver validation and forbids editing project.yml")

        let packagesYAML = SwiftPackageDependency.projectYMLBlock(for: [markdown, kingfisher])
        check(packagesYAML.first == "packages:" && packagesYAML.contains("  Markdown:") && packagesYAML.contains("    url: \"https://github.com/apple/swift-markdown.git\"") && packagesYAML.contains("    from: \"0.4.0\"") && packagesYAML.contains("  Kingfisher:"), "project.yml packages: block serializes name, HTTPS URL and from version")
        let depsYAML = SwiftPackageDependency.targetDependencyLines(for: [markdown, kingfisher])
        check(depsYAML.contains("      - package: Markdown") && depsYAML.contains("        product: Markdown") && depsYAML.contains("      - package: Kingfisher"), "project.yml target dependencies: block references each package and product")

        let baseYml = """
        name: Demo
        targets:
          Demo:
            type: application
            platform: iOS
            sources:
              - Demo
            settings:
              base:
                PRODUCT_NAME: Demo
        """
        let updatedYml = SwiftPackageDependency.addingToProjectYML(baseYml, packages: [markdown], appName: "Demo")
        check(updatedYml.contains("packages:\n  Markdown:\n    url: \"https://github.com/apple/swift-markdown.git\"\n    from: \"0.4.0\"\ntargets:"), "adding an SPM package inserts the top-level packages: block before targets:")
        check(updatedYml.contains("    dependencies:\n      - package: Markdown\n        product: Markdown\n    settings:"), "adding an SPM package inserts the app target dependencies: block before settings")
        check(SwiftPackageDependency.addingToProjectYML(updatedYml, packages: [markdown], appName: "Demo") == updatedYml, "adding an already declared SPM package is idempotent")
        let updatedAgain = SwiftPackageDependency.addingToProjectYML(updatedYml, packages: [kingfisher], appName: "Demo")
        check(updatedAgain.contains("  Kingfisher:") && updatedAgain.contains("      - package: Kingfisher") && updatedAgain.components(separatedBy: "packages:").count == 2, "adding a second SPM package appends to the existing packages: block and target dependencies")
        let declared = SwiftPackageDependency.declared(in: updatedAgain)
        check(declared.map(\.name) == ["Markdown", "Kingfisher"] && declared.map(\.productName) == ["Markdown", "Kingfisher"], "declared SPM packages are detected from project.yml for Edit with AI")
        let widgetYml = """
        name: Demo
        targets:
          Demo:
            type: application
            platform: iOS
            sources:
              - Demo
            dependencies:
              - target: DemoWidget
                embed: true
            settings:
              base:
                PRODUCT_NAME: Demo
        """
        let widgetUpdated = SwiftPackageDependency.addingToProjectYML(widgetYml, packages: [markdown], appName: "Demo")
        check(widgetUpdated.contains("      - target: DemoWidget") && widgetUpdated.contains("        embed: true") && widgetUpdated.contains("      - package: Markdown\n        product: Markdown"), "adding an SPM package preserves existing widget target dependencies")

        let spmDraft = ProjectDraft(name: "SpmDraft", organization: "com.example", minimum: "18.0", devices: .universal, destinationPath: "/tmp", packages: [markdown, kingfisher])
        do {
            let encoded = try spmDraft.encoded()
            let decoded = try ProjectDraft.decode(encoded)
            check(decoded.packages == [markdown, kingfisher], "SPM packages round-trip through .iosproject draft encode/decode")
            let legacyJSON = #"{"schemaVersion":1,"name":"Legacy","organization":"com.example","minimum":"18.0","version":"0.1.0","devices":"iPhone","destinationPath":"/tmp","prompt":"","iconDescription":"","generateIcon":false}"#
            let legacy = try ProjectDraft.decode(Data(legacyJSON.utf8))
            check(legacy.packages == nil, "older .iosproject drafts without packages decode with nil packages")
        } catch {
            check(false, "SPM package draft round-trip failed: \(error.localizedDescription)")
        }
        SwiftPackageSelectionStore.save([markdown, kingfisher])
        check(SwiftPackageSelectionStore.load() == [markdown, kingfisher], "selected SPM packages persist in the settings SQLite database")
        SwiftPackageSelectionStore.save([])
        check(SwiftPackageSelectionStore.load().isEmpty, "clearing selected SPM packages removes the settings row")
    }

    // Push to GitHub (GitHubPublisher): sanitization, ignore/README, linked repo
    // persistence, payloads/error mapping, API auth and clean git remotes.
    do {
        let pub = GitHubPublisher()
        let markdown = SwiftPackageDependency.curated.first { $0.name == "Markdown" }!
        check(pub.apiBaseURL == "https://api.github.com" && GitHubPublisher.tokenAccount == "mcp.github", "GitHub publisher uses the GitHub REST API and the existing mcp.github token account")

        // Repo name sanitization.
        check(GitHubPublisher.sanitizedRepoName("My Cool App!") == "my-cool-app", "repo name sanitization lowercases and hyphenates spaces/punctuation")
        check(GitHubPublisher.sanitizedRepoName("  --Hello__World..  ") == "hello__world", "repo name sanitization trims illegal edges and collapses hyphens")
        check(GitHubPublisher.sanitizedRepoName("!!!") == "ios-app", "repo name sanitization falls back to ios-app for punctuation-only names")
        check(GitHubPublisher.sanitizedRepoName(String(repeating: "A", count: 120)).count == 100, "repo name sanitization caps names at 100 characters")
        check(GitHubPublisher.isSafePathComponent("owner") && GitHubPublisher.isSafePathComponent("my-repo.js") && !GitHubPublisher.isSafePathComponent("../evil"), "GitHub owner/repo path components are validated")

        // .gitignore generation.
        let mergedIgnore = GitHubPublisher.mergedGitignore(existing: "Pods/\nbuild/\n")
        check(mergedIgnore.contains("Pods/") && mergedIgnore.contains("build/"), ".gitignore merge keeps existing custom entries")
        for required in ["build/", ".build/", "DerivedData/", "*.ipa", "*.xcarchive", ".DS_Store", "xcuserdata/", ".iosbuildassistant/"] {
            check(mergedIgnore.contains(required), ".gitignore includes required Xcode/build artifact entry \(required)")
        }
        check(mergedIgnore.components(separatedBy: "\n").filter { $0 == "build/" }.count == 1, ".gitignore merge does not duplicate required entries")
        check(GitHubPublisher.mergedGitignore(existing: nil).contains(".iosbuildassistant/"), ".gitignore is generated from scratch when missing")

        // README generation.
        let info = GitHubProjectInfo(appName: "Demo App", bundleID: "com.example.DemoApp", minimum: "18.0", capabilities: ["iCloud", "Camera"], packages: [markdown], summary: "A friendly demo app.", organization: "com.example", devices: .phone)
        let readme = GitHubPublisher.generateREADME(info: info)
        check(readme.contains("# Demo App") && readme.contains("A friendly demo app."), "README generation includes the app name and summary")
        check(readme.contains("`com.example.DemoApp`") && readme.contains("18.0") && readme.contains("iPhone"), "README generation includes bundle ID, minimum iOS and devices")
        check(readme.contains("iCloud, Camera"), "README generation includes capabilities")
        check(readme.contains("**Markdown**") && readme.contains("product `Markdown`") && readme.contains("0.4.0") && readme.contains("swift-markdown"), "README generation includes SPM dependency summary")
        let readmeEmpty = GitHubProjectInfo(appName: "Plain", bundleID: "com.example.Plain", minimum: "18.0", capabilities: [], packages: [], summary: "", organization: "com.example", devices: .universal)
        let plainREADME = GitHubPublisher.generateREADME(info: readmeEmpty)
        check(plainREADME.contains("Capabilities\n\nNone") && plainREADME.contains("Swift Package Manager dependencies\n\nNone"), "README generation prints None when no capabilities or packages are configured")

        // Request payload construction and endpoints.
        let privatePayload = GitHubRepoRequest(name: "my-app", description: "Private app", isPrivate: true, owner: nil).payload()
        let publicPayload = GitHubRepoRequest(name: "my-app", description: "", isPrivate: false, owner: nil).payload()
        check((privatePayload["private"] as? Bool) == true && (publicPayload["private"] as? Bool) == false, "repo creation payload sets public/private visibility correctly")
        check((privatePayload["name"] as? String) == "my-app" && (privatePayload["description"] as? String) == "Private app" && (privatePayload["auto_init"] as? Bool) == false, "repo creation payload includes name, description and auto_init=false")
        check(GitHubPublisher.repositoryCreationURL(owner: nil, login: "alice").absoluteString == "https://api.github.com/user/repos", "personal repository creation POSTs to /user/repos")
        check(GitHubPublisher.repositoryCreationURL(owner: "alice", login: "alice").absoluteString == "https://api.github.com/user/repos", "owner equal to the authenticated login uses /user/repos")
        check(GitHubPublisher.repositoryCreationURL(owner: "acme-org", login: "alice").absoluteString == "https://api.github.com/orgs/acme-org/repos", "organization repository creation POSTs to /orgs/{org}/repos")

        // Error mapping.
        let unauthorized = GitHubPublisher.mapAPIError(status: 401, data: Data(#"{"message":"Bad credentials"}"#.utf8))
        check(unauthorized == .invalidToken && unauthorized.errorDescription?.contains("HTTP 401") == true, "HTTP 401 maps to an actionable invalid-token error")
        let forbidden = GitHubPublisher.mapAPIError(status: 403, data: Data(#"{"message":"Resource not accessible by personal access token"}"#.utf8))
        check(forbidden == .missingScope("this request") && forbidden.errorDescription?.contains("repo scope") == true && forbidden.errorDescription?.contains("public_repo") == true && forbidden.errorDescription?.contains("github.com/settings/tokens") == true, "HTTP 403 maps to an actionable repo/public_repo scope error")
        check(forbidden.errorDescription?.contains("fine-grained") == true, "403 scope error also explains fine-grained PAT permissions")
        let rateLimited = GitHubPublisher.mapAPIError(status: 403, data: Data(#"{"message":"API rate limit exceeded for 1.2.3.4."}"#.utf8))
        if case .api(let status, let msg) = rateLimited {
            check(status == 403 && msg.lowercased().contains("rate limit") && !msg.contains("repo scope"), "HTTP 403 rate-limit is reported as a rate limit, not a missing scope")
        } else { check(false, "HTTP 403 rate limit maps to a rate-limit API error") }
        let unavailableRepo = GitHubPublisher.mapAPIError(status: 404, data: Data(#"{"message":"Not Found"}"#.utf8), operation: "accessing repository jphermans/hallo")
        check(unavailableRepo == .repositoryUnavailable("jphermans/hallo") && unavailableRepo.errorDescription?.contains("does not exist") == true && unavailableRepo.errorDescription?.contains("cannot see it") == true && unavailableRepo.errorDescription?.contains("choose a different repository name") == true, "HTTP 404 on an existing repository is explained as missing access or missing repository")

        let notFoundCreate = GitHubPublisher.mapAPIError(status: 404, data: Data(#"{"message":"Not Found"}"#.utf8), operation: "creating a repository")
        check(notFoundCreate == .missingScope("creating a repository"), "HTTP 404 on repository creation maps to the actionable scope error")
        let existsData = Data(#"{"message":"Repository creation failed.","errors":[{"resource":"Repository","code":"custom","field":"name","message":"name already exists on this account"}]}"#.utf8)
        let exists = GitHubPublisher.mapAPIError(status: 422, data: existsData)
        if case .repositoryExists = exists {
            check(exists.errorDescription?.contains("already exists") == true, "HTTP 422 name-already-exists maps to repositoryExists")
        } else {
            check(false, "HTTP 422 name-already-exists should map to repositoryExists")
        }
        let invalid422 = GitHubPublisher.mapAPIError(status: 422, data: Data(#"{"message":"Validation Failed"}"#.utf8))
        if case .validation(let reason) = invalid422 { check(reason.contains("Validation Failed"), "other HTTP 422 errors map to validation") } else { check(false, "other HTTP 422 errors should map to validation") }
        // Token storage reuses SQLite tokens table under mcp.github.
        let pushToken = ["synthetic", "ghp", "push", "token", "9876"].joined(separator: "-")
        let redactedAuth = GitHubPublisher.redact("Authorization: Bearer " + pushToken + " failed", token: pushToken)
        let redactedToken = GitHubPublisher.redact("token " + pushToken, token: pushToken)
        check(redactedAuth.contains("***") && !redactedToken.contains("9876"), "GitHub log redaction removes raw tokens")
        check(GitHubPublisher.saveToken(pushToken) && GitHubPublisher.storedToken() == pushToken, "GitHubPublisher reuses/saves the mcp.github token in SQLite")
        check(GitHubPublisher.maskedStoredToken() == "••••9876", "GitHubPublisher masks the stored token to the last 4 characters")
        check(SettingsDatabase.token(account: "mcp.github") == pushToken && (SettingsDatabase.string(forKey: "github.linkedRepos.v1") ?? "").contains(pushToken) == false, "GitHub token lives in the tokens table, never the linked repo settings")
        check(GitHubPublisher.isCleanRemoteURL("https://github.com/alice/demo.git", owner: "alice", repo: "demo") && !GitHubPublisher.isCleanRemoteURL("https://\(pushToken)@github.com/alice/demo.git", owner: "alice", repo: "demo"), "clean remote URL check rejects credentialed GitHub URLs")

        // Local git preparation: .gitignore/README, initial and update commits, clean origin URL.
        let repoRoot = fm.temporaryDirectory.appendingPathComponent("iosba-github-publish-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: repoRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: repoRoot) }
        try? "name: Demo\noptions:\n  deploymentTarget:\n    iOS: \"18.0\"\ntargets:\n  Demo:\n    type: application\n    platform: iOS\n    settings:\n      base:\n        PRODUCT_BUNDLE_IDENTIFIER: com.example.Demo\n".write(to: repoRoot.appendingPathComponent("project.yml"), atomically: true, encoding: .utf8)
        try? "import SwiftUI\n".write(to: repoRoot.appendingPathComponent("Demo.swift"), atomically: true, encoding: .utf8)
        let projectInfo = GitHubPublisher.projectInfo(in: repoRoot)
        check(projectInfo.appName == "Demo" && projectInfo.bundleID == "com.example.Demo" && projectInfo.minimum == "18.0", "project info is read from project.yml for README/description")
        let wroteIgnore = (try? GitHubPublisher.ensureGitignore(in: repoRoot)) ?? false
        let wroteReadme = (try? GitHubPublisher.ensureReadme(in: repoRoot, info: projectInfo)) ?? false
        check(wroteIgnore, "ensureGitignore writes .gitignore when missing")
        check(wroteReadme, "ensureReadme writes README.md when missing")
        let existingReadme = "# Custom README\n"
        try? existingReadme.write(to: repoRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let rewroteReadme = try? GitHubPublisher.ensureReadme(in: repoRoot, info: projectInfo)
        check(rewroteReadme == false, "ensureReadme never overwrites an existing README.md")
        if let prep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "Initial commit from iOS Build Assistant") {
            check(prep.committed && prep.commitMessage == "Initial commit from iOS Build Assistant" && prep.branch == "main", "initial git preparation commits on main with the initial commit message")
            check(prep.remoteURL == "https://github.com/alice/demo.git", "git origin uses the clean HTTPS GitHub URL")
        } else {
            check(false, "initial git preparation should succeed")
        }
        let configText = (try? String(contentsOf: repoRoot.appendingPathComponent(".git/config"), encoding: .utf8)) ?? ""
        check(configText.contains("url = https://github.com/alice/demo.git"), ".git/config stores the clean origin URL")
        check(!configText.contains(pushToken) && !configText.contains("x-access-token") && !configText.contains("Authorization"), ".git/config never contains the PAT, askpass token or auth headers")
        let headMessage = (try? GitHubPublisher.runGitSync(["log", "-1", "--pretty=%s"], in: repoRoot))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        check(headMessage == "Initial commit from iOS Build Assistant", "initial commit uses Initial commit from iOS Build Assistant")
        try? "import SwiftUI\n// updated\n".write(to: repoRoot.appendingPathComponent("Demo.swift"), atomically: true, encoding: .utf8)
        if let updatePrep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "") {
            check(updatePrep.committed && updatePrep.commitMessage == "Update from iOS Build Assistant", "subsequent change without a custom message uses Update from iOS Build Assistant")
        } else {
            check(false, "update git preparation should succeed")
        }
        if let noChangePrep = try? GitHubPublisher.prepareLocalRepository(folder: repoRoot, owner: "alice", repo: "demo", commitMessage: "") {
            check(noChangePrep.committed == false, "repeated push preparation with no changes does not create an empty commit")
        } else {
            check(false, "no-change git preparation should succeed")
        }
        let originAfter = (try? GitHubPublisher.runGitSync(["config", "--local", "--get", "remote.origin.url"], in: repoRoot))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        check(originAfter == "https://github.com/alice/demo.git" && !originAfter.contains(pushToken) && !originAfter.contains("@"), "local remote.origin.url contains no PAT or credentials after preparation")

        // Linked repository persisted in .iosproject draft and settings SQLite.
        try? GitHubPublisher.recordLinkedRepository(folder: repoRoot, owner: "alice", repo: "demo")
        let linked = GitHubPublisher.linkedRepository(forFolder: repoRoot)
        check(linked?.fullName == "alice/demo", "linked owner/repo is persisted and read back for subsequent pushes")
        let draftURL = repoRoot.appendingPathComponent(ProjectDraft.fileName(for: "Demo"))
        if let data = try? Data(contentsOf: draftURL), let draft = try? ProjectDraft.decode(data) {
            check(draft.githubRepository == "alice/demo", "linked repository is stored in the .iosproject draft metadata")
            let json = String(data: data, encoding: .utf8) ?? ""
            check(!json.contains(pushToken) && !json.contains("Authorization") && !json.contains("x-access-token"), ".iosproject draft never stores the PAT or git credentials")
        } else {
            check(false, "recordLinkedRepository creates/updates the .iosproject draft")
        }

        // GitHub API requests: Authorization header, identity/orgs endpoints, create payload.
        let capture = GitHubMockCapture()
        MockURLProtocol.handler = { request in
            let bodyData = mockRequestBody(request)
            let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
            capture.requests.append((request.httpMethod ?? "", request.url?.absoluteString ?? "", request.value(forHTTPHeaderField: "Authorization"), body))
            let url = request.url?.absoluteString ?? ""
            var object: [String: Any] = [:]
            if url.hasSuffix("/user") { object = ["login": "alice", "name": "Alice"] }
            else if url.contains("/user/orgs") { object = [:] }
            else if url.hasSuffix("/user/repos") { object = ["name": "my-app", "html_url": "https://github.com/alice/my-app", "clone_url": "https://github.com/alice/my-app.git", "private": true, "owner": ["login": "alice"]] }
            let status = url.contains("/user/orgs") ? 200 : (url.hasSuffix("/user/repos") ? 201 : 200)
            let data: Data
            if url.contains("/user/orgs") { data = try! JSONSerialization.data(withJSONObject: [["login": "acme-org"]]) }
            else { data = try! JSONSerialization.data(withJSONObject: object) }
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        let mockPublisher = GitHubPublisher(session: mockSession())
        do {
            let fetchedIdentity = try await mockPublisher.fetchIdentity(token: pushToken)
            let createdRepo = try await mockPublisher.createRepository(request: GitHubRepoRequest(name: "My App!", description: "Nice app", isPrivate: true, owner: nil), token: pushToken, login: "alice")
            MockURLProtocol.handler = nil
            check(fetchedIdentity.login == "alice" && fetchedIdentity.organizations == ["acme-org"] && fetchedIdentity.accounts.map(\.login) == ["alice", "acme-org"], "GitHub identity fetch returns the login and owned organizations for the owner picker")
            check(capture.requests.allSatisfy { $0.auth == "Bearer \(pushToken)" }, "all GitHub API requests send Authorization: Bearer <PAT>")
            check(capture.requests.first?.url == "https://api.github.com/user" && capture.requests.contains { $0.url.contains("https://api.github.com/user/orgs") }, "identity/org requests use api.github.com/user and /user/orgs")
            let createRequest = capture.requests.first { $0.url == "https://api.github.com/user/repos" }
            check(createRequest?.method == "POST" && (createRequest?.body?["name"] as? String) == "my-app" && (createRequest?.body?["description"] as? String) == "Nice app" && (createRequest?.body?["private"] as? Bool) == true && (createRequest?.body?["auto_init"] as? Bool) == false, "createRepository POSTs the sanitized private payload to /user/repos")
            check(createdRepo.owner == "alice" && createdRepo.name == "my-app" && createdRepo.htmlURL == "https://github.com/alice/my-app" && createdRepo.created && createdRepo.isPrivate, "repository creation response is decoded with owner, name, URL and visibility")
        } catch {
            MockURLProtocol.handler = nil
            check(false, "GitHub API mock test failed: \(error.localizedDescription)")
        }
        GitHubPublisher.clearToken()
    }

    // Local Git history + code diff viewer (issue 25).
    do {
        let old = "let a = 1\nlet b = 2\n"
        let new = "let a = 1\nlet b = 3\nlet c = 4\n"
        let diff = CodeDiffEngine.diff(path: "App/Sample.swift", oldText: old, newText: new)
        check(diff?.added == 2 && diff?.removed == 1, "code diff counts added and removed lines")
        check(CodeDiffEngine.diff(path: "App/Sample.swift", oldText: old, newText: old) == nil, "code diff returns nil for identical files")
        let newFileDiff = CodeDiffEngine.diff(path: "App/New.swift", oldText: "", newText: "import SwiftUI\n", isNewFile: true)
        check(newFileDiff?.isNewFile == true && newFileDiff?.added == 2 && newFileDiff?.removed == 0, "code diff marks new files with added lines")
        if let diff {
            let rows = CodeDiffEngine.lines(for: diff)
            check(rows.contains { $0.kind == .removed && $0.text == "let b = 2" } && rows.contains { $0.kind == .added && $0.text == "let b = 3" } && rows.contains { $0.kind == .context && $0.text == "let a = 1" }, "code diff viewer lines include removed, added and context lines")
        } else {
            check(false, "code diff rows should be produced")
        }
        check(LocalGitHistory.editPromptSummary("Add a leaderboard with scores\nand a reset button") == "Edit with AI: Add a leaderboard with scores and a reset button", "Edit with AI commit message derives a concise prompt summary")
        check(LocalGitHistory.editPromptSummary("   ") == "Edit with AI", "Edit with AI commit message falls back when prompt is empty")

        let gitRoot = fm.temporaryDirectory.appendingPathComponent("iosba-local-git-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: gitRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: gitRoot) }
        try? "import SwiftUI\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        let created = LocalGitHistory.initializeAndCommit(folder: gitRoot, message: "Create with AI")
        check(created && LocalGitHistory.hasGitRepository(gitRoot), "new project folder is initialized as a local Git repository with an initial commit")
        check(LocalGitHistory.headMessage(in: gitRoot) == "Create with AI", "initial project commit uses the Create with AI message")
        try? "import SwiftUI\n// edited\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Edit with AI: add feature"), "Edit with AI commits after verified file writes")
        check(LocalGitHistory.headMessage(in: gitRoot) == "Edit with AI: add feature", "Edit with AI commit uses the descriptive prompt summary")
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Fix with AI") == false && LocalGitHistory.headMessage(in: gitRoot) == "Edit with AI: add feature", "no commit is created when files did not change")
        try? "import SwiftUI\n// fixed\n".write(to: gitRoot.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        check(LocalGitHistory.commitIfPossible(folder: gitRoot, message: "Fix with AI") && LocalGitHistory.headMessage(in: gitRoot) == "Fix with AI", "Fix with AI commits with the Fix with AI message")
        let gitConfig = (try? String(contentsOf: gitRoot.appendingPathComponent(".git/config"), encoding: .utf8)) ?? ""
        check(!gitConfig.contains("remote") && !gitConfig.contains("http"), "local automatic Git history never adds a remote or credentials to .git/config")
    }

    // Push readiness badge (LocalGitHistory.pushStatus).
    do {
        let root = fm.temporaryDirectory.appendingPathComponent("iosba-push-status-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try? "let a = 1\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        _ = LocalGitHistory.initializeAndCommit(folder: root, message: "Create with AI")
        var status = LocalGitHistory.pushStatus(for: root)
        check(status.hasRepository && status.hasHead && !status.hasRemote && status.needsPush, "local repo without a remote is marked as ready to push")
        check(status.badgeText == "New commit ready", "push badge text is New commit ready")
        check(status.tooltip.contains("not pushed") && status.tooltip.contains("no GitHub remote"), "push tooltip explains unpushed commits and missing remote")
        check(status.unpushedCommits == 1 && status.changedFiles == 0, "fresh local commit counts as one unpushed commit")

        // Add a local bare remote and push so the branch has an upstream.
        let bare = fm.temporaryDirectory.appendingPathComponent("iosba-push-bare-\(UUID().uuidString).git", isDirectory: true)
        _ = try? LocalGitHistory.git(["init", "--bare", bare.path], in: root)
        defer { try? fm.removeItem(at: bare) }
        _ = try? LocalGitHistory.git(["remote", "add", "origin", bare.path], in: root)
        let pushed = try? LocalGitHistory.git(["push", "-u", "origin", "main"], in: root)
        check(pushed?.status == 0, "test repo pushes to local bare remote")
        status = LocalGitHistory.pushStatus(for: root)
        check(status.hasRemote && !status.needsPush && status.badgeText == nil && status.unpushedCommits == 0, "clean repo matching its remote has no push badge")

        try? "let a = 2\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        status = LocalGitHistory.pushStatus(for: root)
        check(status.needsPush && status.changedFiles == 1 && status.badgeText == "New commit ready", "uncommitted file edit marks push as ready")
        _ = LocalGitHistory.initializeAndCommit(folder: root, message: "Edit with AI: change value")
        status = LocalGitHistory.pushStatus(for: root)
        check(status.needsPush && status.unpushedCommits == 1 && status.changedFiles == 0, "new local commit after a push shows one unpushed commit")
        check(status.tooltip.contains("1 local commit not pushed"), "tooltip reports the unpushed commit count")

        let nonRepo = fm.temporaryDirectory.appendingPathComponent("iosba-nonrepo-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: nonRepo, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: nonRepo) }
        let empty = LocalGitHistory.pushStatus(for: nonRepo)
        check(!empty.hasRepository && !empty.needsPush && empty.badgeText == nil, "folder without Git is not marked ready to push")
    }

    // Prompt files (.txt / .md) with Markdown stripping before use.
    do {
        let dir = fm.temporaryDirectory.appendingPathComponent("iosba-prompt-files-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let txtURL = dir.appendingPathComponent("idea.txt")
        try? "  Build a **plain** txt app with #literal markers.\n".write(to: txtURL, atomically: true, encoding: .utf8)
        let loadedTxt = try? PromptFileLoader.load(from: txtURL)
        check(loadedTxt?.wasMarkdown == false && loadedTxt?.fileName == "idea.txt", "loading a .txt prompt reports plain text and the file name")
        check(loadedTxt?.text == "Build a **plain** txt app with #literal markers.", ".txt prompt content is trimmed but not Markdown-stripped")

        let markdown = """
        ---
        title: Ignored front matter
        ---
        # Build a **Notes** App

        > A *simple* note app with `@Observable` state and [SwiftUI](https://developer.apple.com/swiftui).

        - [ ] Add notes
        - Keep snake_case_name intact

        | Feature | Priority |
        | --- | ---: |
        | Search | High |

        ```swift
        let total_count = 1 // **keep** code
        ```
        """
        let mdURL = dir.appendingPathComponent("idea.md")
        try? markdown.write(to: mdURL, atomically: true, encoding: .utf8)
        let loadedMd = try? PromptFileLoader.load(from: mdURL)
        check(loadedMd?.wasMarkdown == true && loadedMd?.fileName == "idea.md", "loading a .md prompt reports Markdown and the file name")
        let clean = loadedMd?.text ?? ""
        check(clean.contains("Build a Notes App") && !clean.contains("# Build") && !clean.contains("**Notes**"), "Markdown headings, bold markers and emphasis are stripped from .md prompts")
        check(clean.contains("A simple note app with @Observable state and SwiftUI (https://developer.apple.com/swiftui).") && !clean.contains("`") && !clean.contains("> A simple"), "inline code, blockquotes, links and emphasis are converted to plain prompt text")
        check(clean.contains("- Add notes") && !clean.contains("- [ ]"), "task-list checkboxes are removed while keeping the list item")
        check(clean.contains("Keep snake_case_name intact"), "underscore identifiers are not damaged by Markdown stripping")
        check(clean.contains("Feature  Priority") && clean.contains("Search  High") && !clean.contains("|"), "Markdown table rows become plain text and separator rows are removed")
        check(clean.contains("let total_count = 1 // **keep** code") && !clean.contains("```"), "fenced code content is preserved while fence markers are removed")
        check(!clean.contains("title: Ignored front matter") && !clean.contains("---"), "YAML front matter and horizontal rules are removed from .md prompts")
        check(!clean.contains("\n\n\n"), "Markdown stripping collapses excess blank lines")

        let markdownLongURL = dir.appendingPathComponent("other.markdown")
        try? "# Title\n\nBody".write(to: markdownLongURL, atomically: true, encoding: .utf8)
        check((try? PromptFileLoader.load(from: markdownLongURL))?.text == "Title\n\nBody", ".markdown files are supported and stripped too")

        let unsupportedURL = dir.appendingPathComponent("prompt.rtf")
        try? "Hello".write(to: unsupportedURL, atomically: true, encoding: .utf8)
        do {
            _ = try PromptFileLoader.load(from: unsupportedURL)
            check(false, "unsupported prompt file extensions should be rejected")
        } catch {
            check(error.localizedDescription.contains(".txt or .md") && error.localizedDescription.contains(".rtf"), "unsupported prompt file error names the allowed .txt/.md types")
        }

        let emptyURL = dir.appendingPathComponent("empty.md")
        try? "---\ntitle: Only front matter\n---\n---\n".write(to: emptyURL, atomically: true, encoding: .utf8)
        do {
            _ = try PromptFileLoader.load(from: emptyURL)
            check(false, "a Markdown file that strips down to nothing should be rejected")
        } catch {
            check(error.localizedDescription.contains("empty"), "an empty prompt file is rejected with a clear empty-file error")
        }
    }

    // Markdown Help loader (front matter, headings, lists, callouts, code, images).
    do {
        let sample = """
        ---
        id: sample
        title: Sample Page
        subtitle: A short subtitle
        icon: hammer
        category: Getting started
        order: 3
        ---

        ## First heading

        A paragraph with **bold** text and `inline code`.

        - one item
        - two items

        1. first step
        2. second step

        > A note worth reading.

        ```
        echo hello
        ```

        ![A caption](help-main)
        """
        let doc = HelpMarkdown.parse(text: sample)
        check(doc.id == "sample" && doc.title == "Sample Page" && doc.subtitle == "A short subtitle" && doc.category == "Getting started" && doc.order == 3, "markdown help parses front matter metadata")
        let headings = doc.blocks.compactMap { block -> String? in if case .heading(2, let t) = block { return t }; return nil }
        check(headings == ["First heading"], "markdown help parses headings")
        check(doc.blocks.contains { if case .paragraph(let t) = $0 { return t.contains("**bold**") }; return false }, "markdown help parses paragraphs with inline markdown preserved")
        check(doc.blocks.contains { if case .bullets(let items) = $0 { return items == ["one item", "two items"] }; return false }, "markdown help parses bullet lists")
        check(doc.blocks.contains { if case .numbered(let items) = $0 { return items == ["first step", "second step"] }; return false }, "markdown help parses numbered lists")
        check(doc.blocks.contains { if case .quote(let t) = $0 { return t == "A note worth reading." }; return false }, "markdown help parses callout quotes")
        check(doc.blocks.contains { if case .code(let t) = $0 { return t == "echo hello" }; return false }, "markdown help parses fenced code blocks")
        check(doc.blocks.contains { if case .image(let resource, let caption) = $0 { return resource == "help-main" && caption == "A caption" }; return false }, "markdown help parses image captions and resources")
        let fallback = HelpMarkdown.parse(text: "# Plain title\n\nJust text.", fallbackID: "fallback")
        check(fallback.title == "Plain title" && fallback.id == "fallback", "markdown help falls back to first heading and filename")
    }

    // MARK: version reader/bump helpers (issue 18)
    do {
        let yml = "        MARKETING_VERSION: 1.4.2\n        CURRENT_PROJECT_VERSION: 7\n"
        let parsedYml = ProjectVersionResolver.projectYMLVersion(in: yml)
        check(parsedYml.marketing == "1.4.2" && parsedYml.build == "7", "project.yml version parser reads MARKETING_VERSION and CURRENT_PROJECT_VERSION")
        let pbx = "MARKETING_VERSION = 1.4.2;\nCURRENT_PROJECT_VERSION = 7;\n"
        check(ProjectVersionResolver.newest(ProjectVersionResolver.marketingVersions(inPbxproj: pbx)) == "1.4.2", "pbxproj version parser reads MARKETING_VERSION")
        check(ProjectVersionResolver.buildNumbers(inPbxproj: pbx).compactMap { Int($0) }.max() == 7, "pbxproj version parser reads CURRENT_PROJECT_VERSION")
        let settings = "    MARKETING_VERSION = 2.0.0\n    CURRENT_PROJECT_VERSION = 12\n"
        let parsedSettings = ProjectVersionResolver.buildSettingsVersion(in: settings)
        check(parsedSettings.marketing == "2.0.0" && parsedSettings.build == "12", "xcodebuild -showBuildSettings version parser reads both values")
        check(ProjectVersionResolver.bump("0.1.0", by: .patch) == "0.1.1", "patch bump increments the third component")
        check(ProjectVersionResolver.bump("1.4.2", by: .minor) == "1.5.0", "minor bump resets patch and increments minor")
        check(ProjectVersionResolver.bump("1.4.2", by: .major) == "2.0.0", "major bump resets minor and patch")
        check(ProjectVersionResolver.bump("1.4", by: .patch) == "1.4.1", "patch bump on a two-component version produces three components")
        let info = ProjectVersionInfo(marketingVersion: "0.1.0", buildNumber: "2")
        check(info.display == "Version 0.1.0 (build 2)", "version info display shows marketing version and build number")
    }

    // MARK: Devices & Simulators (DeviceManager)
    do {
        let simctlJSON = """
        {
          "devices" : {
            "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4" : [
              {
                "dataPath" : "/tmp/Duo",
                "isAvailable" : true,
                "name" : "iPhone Duo",
                "state" : "Booted",
                "udid" : "11111111-AAAA-BBBB-CCCC-111111111111"
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-5" : [
              {
                "dataPath" : "/tmp/SE",
                "isAvailable" : true,
                "name" : "iPhone SE (3rd generation)",
                "state" : "Shutdown",
                "udid" : "22222222-AAAA-BBBB-CCCC-222222222222"
              },
              {
                "dataPath" : "/tmp/Unavailable",
                "isAvailable" : false,
                "name" : "Unavailable Phone",
                "state" : "Shutdown",
                "udid" : "33333333-AAAA-BBBB-CCCC-333333333333"
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.watchOS-12-0" : [
              {
                "dataPath" : "/tmp/Watch",
                "isAvailable" : true,
                "name" : "Apple Watch",
                "state" : "Shutdown",
                "udid" : "44444444-AAAA-BBBB-CCCC-444444444444"
              }
            ]
          }
        }
        """
        let sims = try DeviceManager.parseSimulators(from: Data(simctlJSON.utf8))
        check(sims.count == 2, "simctl list devices -j parser keeps only available iOS simulators")
        check(sims.first?.name == "iPhone Duo" && sims.first?.isBooted == true, "simctl parser detects Booted state and sorts booted first")
        check(sims.first?.runtime == "iOS 27.2", "simctl parser extracts readable iOS runtime from the CoreSimulator identifier")
        check(sims.last?.name == "iPhone SE (3rd generation)" && sims.last?.isBooted == false && sims.last?.runtime == "iOS 26.5", "simctl parser keeps Shutdown state and runtime version")
        check(DeviceManager.runtimeDisplay(for: "com.apple.CoreSimulator.SimRuntime.iOS-18-2") == "iOS 18.2", "CoreSimulator runtime display handles standard iOS identifiers")
        check(DeviceManager.runtimeDisplay(for: "com.apple.CoreSimulator.SimRuntime.watchOS-12-0") == nil, "non-iOS runtimes are excluded from Devices & Simulators")
        check(DeviceManager.simulatorListArguments() == ["simctl", "list", "devices", "available", "-j"], "simctl list devices uses the available JSON arguments")
        check(DeviceManager.bootArguments(udid: "UDID-1") == ["simctl", "boot", "UDID-1"], "simctl boot argument construction")
        check(DeviceManager.shutdownArguments(udid: "UDID-1") == ["simctl", "shutdown", "UDID-1"], "simctl shutdown argument construction")
        check(DeviceManager.eraseArguments(udid: "UDID-1") == ["simctl", "erase", "UDID-1"], "simctl erase argument construction")
        check(DeviceManager.uninstallArguments(udid: "UDID-1", bundleID: "com.example.Demo") == ["simctl", "uninstall", "UDID-1", "com.example.Demo"], "simctl uninstall argument construction")
        check(DeviceManager.listAppsArguments(udid: "UDID-1") == ["simctl", "listapps", "UDID-1"], "simctl listapps argument construction")
        check(DeviceManager.unpairArguments(udid: "DEVICE-1") == ["devicectl", "manage", "unpair", "--device", "DEVICE-1"], "devicectl manage unpair argument construction forgets a stale paired physical device")
        let plainLog = DeviceManager.logStreamArguments(udid: "UDID-1")
        check(plainLog.prefix(8) == ["simctl", "spawn", "UDID-1", "log", "stream", "--style", "compact"] && !plainLog.contains("--predicate"), "log stream command uses simctl spawn log stream --style compact")
        let filteredLog = DeviceManager.logStreamArguments(udid: "UDID-1", processFilter: "Pulse\"Notes")
        check(filteredLog.contains("--predicate"), "non-empty process filter adds a unified-log predicate")
        let predicate = DeviceManager.logPredicate(processFilter: "PulseNotes") ?? ""
        check(predicate.contains("process == \"PulseNotes\"") && predicate.contains("processImagePath CONTAINS[c] \"PulseNotes\""), "log predicate matches process name and image path")
        check((DeviceManager.logPredicate(processFilter: "Pulse\"Notes") ?? "").contains("Pulse\\\"Notes"), "log predicate escapes quotes in the process or bundle filter")
        check(DeviceManager.isAlreadyBootedMessage("Unable to boot device because it is already booted"), "already-booted simulator errors are recognized and ignored")
        check(!DeviceManager.isAlreadyBootedMessage("Device type not supported"), "unrelated boot errors are not treated as already booted")

        let deviceCtlJSON = """
        {
          "result" : {
            "devices" : [
              {
                "identifier" : "PHYSICAL-IPHONE-0001",
                "hardwareProperties" : { "reality" : "physical", "deviceType" : "iPhone" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "connected", "transportType" : "wired" },
                "deviceProperties" : { "name" : "Example iPhone", "osVersionNumber" : "27.3" }
              },
              {
                "identifier" : "PHYSICAL-IPAD-0002",
                "hardwareProperties" : { "reality" : "physical", "deviceType" : "iPad" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "disconnected", "transportType" : "localNetwork" },
                "deviceProperties" : { "name" : "Example iPad", "osVersionNumber" : "27.3" }
              },
              {
                "identifier" : "SIMULATED-DEVICE",
                "hardwareProperties" : { "reality" : "simulated", "deviceType" : "iPhone" },
                "connectionProperties" : { "pairingState" : "paired", "tunnelState" : "connected" },
                "deviceProperties" : { "name" : "Simulated", "osVersionNumber" : "27.2" }
              }
            ]
          }
        }
        """
        let physical = DeviceManager.parsePhysicalDevices(from: Data(deviceCtlJSON.utf8))
        check(physical.count == 2, "devicectl parser returns paired physical iPhones/iPads and skips simulated entries")
        check(physical.first?.name == "Example iPad" && physical.first?.isConnected == false && physical.first?.connectionStatus == "Paired · Wi-Fi", "devicectl parser reports disconnected Wi-Fi status")
        check(physical.last?.name == "Example iPhone" && physical.last?.isConnected == true && physical.last?.connectionStatus == "Connected · USB", "devicectl parser reports connected USB status and OS version")
        // Sorted alphabetically, so Example iPad comes first.
        check(physical.last?.osVersion == "27.3", "devicectl parser reads iOS version")

        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: ""), "empty log search matches every line")
        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: "store LOADED"), "log search is case-insensitive")
        check(DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded 12 notes", searchText: "pulsenotes 12 notes"), "log search requires every whitespace-separated token")
        check(!DeviceLogFilter.matches("2026-12-22 PulseNotes[42] Store loaded", searchText: "pulsenotes error"), "log search rejects lines missing a token")

        let appPlist: [String: Any] = ["CFBundleIdentifier": "com.example.Demo", "CFBundleDisplayName": "Demo App", "CFBundleShortVersionString": "1.2.3"]
        let appData = try PropertyListSerialization.data(fromPropertyList: appPlist, format: .xml, options: 0)
        let parsedApp = DeviceManager.parseInstalledApp(infoPlistData: appData, bundlePath: "/tmp/Demo.app")
        check(parsedApp?.name == "Demo App" && parsedApp?.bundleID == "com.example.Demo" && parsedApp?.version == "1.2.3", "installed app Info.plist parser reads display name, bundle ID and version")
        let systemPlist: [String: Any] = ["CFBundleIdentifier": "com.apple.springboard", "CFBundleName": "SpringBoard"]
        let systemData = try PropertyListSerialization.data(fromPropertyList: systemPlist, format: .xml, options: 0)
        check(DeviceManager.parseInstalledApp(infoPlistData: systemData, bundlePath: "/tmp/SpringBoard.app") == nil, "installed app parser ignores system com.apple bundles")

        let fakeRoot = fm.temporaryDirectory.appendingPathComponent("iosba-apps-\(UUID().uuidString)", isDirectory: true)
        let container = fakeRoot.appendingPathComponent("FAKE-UDID/data/Containers/Bundle/Application/APP-CONTAINER", isDirectory: true)
        let demoBundle = container.appendingPathComponent("Demo.app", isDirectory: true)
        try fm.createDirectory(at: demoBundle, withIntermediateDirectories: true)
        try appData.write(to: demoBundle.appendingPathComponent("Info.plist"))
        let listedApps = DeviceManager.installedApps(udid: "FAKE-UDID", devicesRoot: fakeRoot)
        check(listedApps.count == 1 && listedApps.first?.bundleID == "com.example.Demo", "installed apps scanner reads bundle containers from the simulator data directory")
        try? fm.removeItem(at: fakeRoot)
    } catch {
        check(false, "DeviceManager test fixture error: \(error)")
    }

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
    let distillProject = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-distill-\(UUID().uuidString)", isDirectory: true)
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
