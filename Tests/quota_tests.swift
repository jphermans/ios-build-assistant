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
let appSupportFolder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("iOS Build Assistant", isDirectory: true)
/// Baseline Application Support contents for the external-agents leak check.
let appSupportBefore = Set((appSupportFolder.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) }) ?? [])

/// Shared fixture: temporary folder for project-scoped lesson-store tests.
let distillProject = FileManager.default.temporaryDirectory.appendingPathComponent("iosba-distill-\(UUID().uuidString)", isDirectory: true)

/// Shared fixture: a solid-colour opaque 1024×1024 PNG for icon tests.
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

func runTests() async {

    await testsettingsSQLiteDatabase()
    await testtokensSQLiteTokensTableLegacyFileMigrationCleanup()
    await testsavedProviderModelProfilesExplicitPerPromptChoiceNoRouting()
    await testfreeTierTokenCheckAlertCondition()
    await testpersistentModelCacheSQLiteSettingsDBLegacyFileCleanup()
    await testpromptPermissionsInfoPlistUsageDescriptions()
    await testsourceAPIPermissionScannerSDKKeyCoverage()
    await testtierSwitchPolicyQuotaExhaustionDropdownOptions()
    await testskillsInSQLiteMigrationCRUD()
    await testmodelCategorySettingsValidation()
    await testopenaiCompatibleProvidersCustomURLPerEndpointKeyRetrieveMo()
    await testcompatibleProvidersPresetsWithStandardEndpointsSavedIntoTh()
    await testcodexOAuthAgentZeroStyleDeviceLoginUsageWindows()
    await testproviderModelAlphabeticalOrderingCodexCLILocalProvider()
    await testapiKeyLinksForEveryProvider()
    await testprojectContextMarkdownCacheCompactSourceSelection()
    await testprojectFilesSavedIconsInSQLiteSaveUpdateDelete()
    await testexternalAgentsExternalAgentsSQLiteTableAgentIdTokensRunner()
    await testagentZeroAppManagedBridgeTransportMultipleInstances()
    await testappleCapabilitiesServicesIssue13()
    await testbuiltInGitHubMCPServerSeedingTokenIsolationMentionsContext()
    await testlocalStdioMCPServersTransportPersistenceJSONRPCHandshakeMe()
    await testversionReaderBumpHelpersIssue18()
    await testdevicesSimulatorsDeviceManager()
    await testunittestsupportOptionalSwiftTestingTargetSimulatorRunner()
    await testphase1WorkspaceToolsSafeFileFolderAccessWithApprovalBackup()
    await testproviderToolCallingAdapters()
    await testphase2OptInMCPAgentTools()
    await testphase3OptionalPersistentAgentTerminal()
    await testphase4TerminalTranscriptNativeCodexToolsAndTerminalBackup()
    await testphase5AllowedCommandManagerVerifyWithTerminalBackgroundTra()
    await testprojectDeleteOptionalFolderDeletionSafetyGuards()
    await testverifyWithTerminalFullXcodebuildBuildCheckStage()
    await testsharedAgentVerificationWorkflowOrchestration()
    await testsavedTranscriptRetentionAndClearAll()
    await testsimulatorQuickActionsEventsPlanStoreAndAIUIVerification()
    await testsecretRedactionVerificationSettingsCacheSimulatorPresetsAn()
    await testbuildHistoryUIBaselineProjectLibraryPTYAutoFixAttemptsAndL()
    await testperProjectMCPAndAgentSkillsActivation()
    await testdeveloperStyleAutomaticSyntaxRepairAndPromptModelReuse()
    await testlottieUploadSPMLottiePackage()
    await testmenuBarAgentIconActivityGating()
    await testmenuBarAgentIconCustomArtwork()
    await testswiftSourcePruning()
    await testappCategoriesDropdownPersistence()
    await testautomationPlanApprovalHooksSlashCommandsUsageInstructions()
    await testcleanup()
    await testpermissionRulesAutoMode()
    await testfallbackModelProviderChain()
    await testcheckpointTimeline()
    await testsessionMemoryPhase2LLMDistillerConfidenceSuperseding()
    await testsessionMemoryPhase3EditPinSemanticSearchExportImport()
    await testbackgroundSessions()
    await testsessionMemoryPhase1DeterministicCaptureRecall()
    await test10BatchSteeringSubagentsPresetsDoctorMCPPromptsPDFHelpPlan()
    await testpulledRepositoryAppIconLoading102()
    await testpulledRepoEditsProjectYmlStructurePreservation103()
    await testappSchemeSelectionArchiveDiagnosticsAndBuildLogClassificat()
    await testsimulatorPushOpenURLBootAppInstallRecovery105()
    await testbackupSync120()
    await testbackupRetentionAndDeletionCleanup143()
    await testframeworkPlugins130()
    await testeasyAdvancedExperiencePolicyAdvancedBuildSettings110()
    await test190AgentToolboxTestsOpencodeInspiredP0P1P2()
    await testtrustedFoldersPruneMissingFolders19X()
    await testfoldableSettingsCardsSettingsFold()
    await test1100ImprovementsReviewVerifyCopiesPortabilityUsageKanbanAu()
    await testexistingFolderValidationCreateWithAIPreparesTheFolderForTh()
    await testkanbanVerificationBuildCommandRunsInsideTheProjectFolder()
    await testkanbanModelDropdownOptions()
    await testgodot4FrameworkPluginBuiltInGodotMCPFeatGodot4FrameworkMcp()
    await testpauseModelSwitchAgentModelSwitchGate()
}

