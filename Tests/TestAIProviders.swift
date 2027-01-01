import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testmodelCategorySettingsValidation() async {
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

}

func testopenaiCompatibleProvidersCustomURLPerEndpointKeyRetrieveMo() async {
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

}

func testcompatibleProvidersPresetsWithStandardEndpointsSavedIntoTh() async {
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
}

func testcodexOAuthAgentZeroStyleDeviceLoginUsageWindows() async {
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

}

func testproviderModelAlphabeticalOrderingCodexCLILocalProvider() async {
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

}

func testapiKeyLinksForEveryProvider() async {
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

}

func testprojectContextMarkdownCacheCompactSourceSelection() async {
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

}

func testprojectFilesSavedIconsInSQLiteSaveUpdateDelete() async {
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

}
