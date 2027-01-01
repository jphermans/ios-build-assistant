import Foundation
import AppKit

/// Runs the bundled Agent Zero bridge for external agents that use the
/// `agent_zero_bridge` transport (Settings → External Agents).
///
/// Agent Zero does not speak OpenAI chat-completions; the small Python bridge
/// bundled at `App/Resources/agent_zero_bridge.py` translates. This controller
/// starts one bridge process per Agent Zero agent profile, each on its own
/// local port starting at 50001, checks it with `GET /health` (the health
/// answer carries the bridge signature and upstream URL), and stops every
/// instance when the app quits. The app talks to the bridge on loopback only;
/// the bridge talks to Agent Zero (LAN or remote VPS) itself.
///
/// Tests inject `healthSession` (URLSession with `MockURLProtocol`) and
/// `processStarter`; `IOSBA_DISABLE_AGENT_ZERO_BRIDGE=1` disables auto-start.
enum AgentZeroBridge {
    static let basePort = 50001
    static let maxInstances = 24
    static let bridgeSignature = "agent-zero-bridge"

    struct UpstreamInfo: Codable {
        let version: String?
        let tag: String?
    }

    struct BridgeHealth: Codable {
        let ok: Bool?
        let bridge: String?
        let upstream: String?
        let upstreamOk: Bool?
        let apiKeySet: Bool?
        let upstreamInfo: UpstreamInfo?

        private enum CodingKeys: String, CodingKey {
            case ok, bridge, upstream
            case upstreamOk = "upstream_ok"
            case apiKeySet = "api_key_set"
            case upstreamInfo = "upstream_info"
        }

        var isOurBridge: Bool { bridge == bridgeSignature }
        var upstreamVersion: String? { upstreamInfo?.version ?? upstreamInfo?.tag }
    }

    /// Injectable for tests (same pattern as LocalModelServer).
    nonisolated(unsafe) static var healthSession: URLSession = AgentZeroBridge.makeHealthSession()
    nonisolated(unsafe) static var processStarter: ((_ port: Int, _ serverURL: String, _ apiKey: String) -> Bool)?

    static var autoStartDisabled: Bool {
        ProcessInfo.processInfo.environment["IOSBA_DISABLE_AGENT_ZERO_BRIDGE"] != nil
    }

    private static let lock = NSLock()
    private static var processes: [Int: Process] = [:]
    private static var portByAgentID: [String: Int] = [:]
    private static var logTail: [Int: [String]] = [:]
    private static var quitObserverInstalled = false

    // MARK: - URLs

    static func chatCompletionsURL(port: Int) -> URL {
        URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!
    }

    static func healthURL(port: Int) -> URL {
        URL(string: "http://127.0.0.1:\(port)/health")!
    }

    // MARK: - Health probing

    private static func makeHealthSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 1.5
        config.timeoutIntervalForResource = 2.5
        return URLSession(configuration: config)
    }

    private enum PortProbe {
        /// Nothing answered on this port — free to use.
        case free
        /// Our bridge answered, with its health payload.
        case bridge(BridgeHealth)
        /// Something else answered — skip this port.
        case foreign
    }

    private static func probe(_ port: Int) async -> PortProbe {
        var request = URLRequest(url: healthURL(port: port))
        request.timeoutInterval = 1.5
        do {
            let (data, _) = try await healthSession.data(for: request)
            guard let health = try? JSONDecoder().decode(BridgeHealth.self, from: data) else { return .foreign }
            return health.isOurBridge ? .bridge(health) : .foreign
        } catch {
            return .free
        }
    }

    /// Convenience for tests and diagnostics: current health of a port.
    static func health(port: Int) async -> BridgeHealth? {
        if case .bridge(let health) = await probe(port) { return health }
        return nil
    }

    // MARK: - Instance management

    /// Number of bridge processes currently managed (tests + status text).
    static var runningInstanceCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return processes.count
    }

    /// Ensures a bridge instance is running for this agent profile and returns
    /// its OpenAI-compatible chat-completions URL. Reuses a healthy instance
    /// already pointing at the same Agent Zero server (even from an earlier
    /// call), otherwise starts a fresh one on the next free port.
    static func ensureRunning(agentID: String, serverURL: String, apiKey: String, log: ((String) -> Void)? = nil) async throws -> URL {
        let upstream = ExternalAgentStore.normalizedAgentZeroServerURL(serverURL)

        // Already assigned to this agent and still healthy for this upstream?
        if let port = assignedPort(for: agentID) {
            if let health = await AgentZeroBridge.health(port: port), health.upstream == upstream {
                return chatCompletionsURL(port: port)
            }
        }

        // Look for a reusable healthy instance with the same upstream, or the
        // next free port. Foreign servers on a port are skipped.
        var candidate: Int?
        for port in basePort..<(basePort + maxInstances) {
            switch await probe(port) {
            case .bridge(let health) where health.upstream == upstream:
                assign(port: port, to: agentID)
                log?("agent zero bridge already running on port \(port)")
                return chatCompletionsURL(port: port)
            case .bridge, .foreign:
                continue
            case .free:
                candidate = port
                // keep scanning? No — first free port is fine.
                break
            }
            if candidate != nil { break }
        }

        guard let port = candidate else {
            throw AgentError.configuration("No free local port for an Agent Zero bridge (tried \(basePort)…\(basePort + maxInstances - 1)).")
        }
        if autoStartDisabled {
            throw AgentError.configuration("Agent Zero bridge auto-start is disabled (IOSBA_DISABLE_AGENT_ZERO_BRIDGE is set).")
        }

        log?("starting agent zero bridge on port \(port) → \(upstream)")
        try startProcess(port: port, serverURL: upstream, apiKey: apiKey)

        // Wait for the health endpoint to answer (the script starts fast).
        for _ in 0..<20 {
            if let health = await AgentZeroBridge.health(port: port), health.upstream == upstream {
                assign(port: port, to: agentID)
                return chatCompletionsURL(port: port)
            }
            if !isRunning(port: port) {
                throw AgentError.configuration("The Agent Zero bridge stopped immediately on port \(port).\(diagnostics(port: port))")
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        throw AgentError.configuration("The Agent Zero bridge did not answer on port \(port) within 8 seconds (python3 and the bundled bridge script are required).\(diagnostics(port: port))")
    }

    /// Stops every managed bridge instance (app quit).
    static func stopAll() {
        lock.lock()
        let running = processes
        processes.removeAll()
        portByAgentID.removeAll()
        logTail.removeAll()
        lock.unlock()
        for (_, process) in running {
            if process.isRunning { process.terminate() }
        }
    }

    /// Stops the instance serving one agent profile, if any.
    static func stop(agentID: String) {
        lock.lock()
        let port = portByAgentID.removeValue(forKey: agentID)
        let process = port.flatMap { processes.removeValue(forKey: $0) }
        if let port { logTail.removeValue(forKey: port) }
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }

    private static func assignedPort(for agentID: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return portByAgentID[agentID]
    }

    private static func assign(port: Int, to agentID: String) {
        lock.lock()
        defer { lock.unlock() }
        portByAgentID[agentID] = port
    }

    private static func isRunning(port: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return processes[port]?.isRunning ?? false
    }

    private static func diagnostics(port: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let lines = logTail[port], !lines.isEmpty else { return "" }
        return " Bridge output: " + lines.suffix(4).joined(separator: " | ")
    }

    // MARK: - Process launch

    private static func pythonCandidates() -> [String] {
        ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
    }

    private static func startProcess(port: Int, serverURL: String, apiKey: String) throws {
        if let starter = processStarter {
            guard starter(port, serverURL, apiKey) else {
                throw AgentError.configuration("Could not start the Agent Zero bridge on port \(port).")
            }
            lock.lock()
            defer { lock.unlock() }
            logTail[port] = ["(test starter)"]
            return
        }

        guard let script = Bundle.main.url(forResource: "agent_zero_bridge", withExtension: "py")?.path,
              FileManager.default.fileExists(atPath: script) else {
            throw AgentError.configuration("agent_zero_bridge.py is missing from the app bundle — reinstall iOS Build Assistant.")
        }
        guard let python = pythonCandidates().first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw AgentError.configuration("python3 was not found (install Xcode Command Line Tools: xcode-select --install).")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script]
        var environment = ProcessInfo.processInfo.environment
        environment["AGENT_ZERO_URL"] = serverURL
        environment["AGENT_ZERO_API_KEY"] = apiKey
        environment["BRIDGE_PORT"] = String(port)
        environment["BRIDGE_BIND"] = "127.0.0.1"
        environment["PYTHONUNBUFFERED"] = "1"
        process.environment = environment
        process.standardOutput = outputPipe(for: port)
        process.standardError = outputPipe(for: port)

        lock.lock()
        defer { lock.unlock() }
        logTail[port] = []
        processes[port] = process
        process.terminationHandler = { _ in
            lock.lock()
            processes.removeValue(forKey: port)
            lock.unlock()
        }
        installQuitObserver()
        do {
            try process.run()
            AppLog.agent.info("Agent Zero bridge started on port \(port, privacy: .public) for \(serverURL, privacy: .public)")
        } catch {
            processes.removeValue(forKey: port)
            AppLog.agent.error("Could not launch the Agent Zero bridge on port \(port, privacy: .public): \(error.localizedDescription, privacy: .public)")
            throw AgentError.configuration("Could not launch the Agent Zero bridge (python3): \(error.localizedDescription)")
        }
    }

    private static func outputPipe(for port: Int) -> Pipe {
        let pipe = Pipe()
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
                fileHandle.readabilityHandler = nil
                return
            }
            lock.lock()
            var lines = logTail[port] ?? []
            lines.append(contentsOf: text.split(separator: "\n").map(String.init))
            logTail[port] = Array(lines.suffix(12))
            lock.unlock()
        }
        return pipe
    }

    private static func installQuitObserver() {
        guard !quitObserverInstalled else { return }
        quitObserverInstalled = true
        // Delivered on the main queue; safe to register from any thread.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            stopAll()
        }
    }
}
