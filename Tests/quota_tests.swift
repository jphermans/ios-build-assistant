import Foundation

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

    // MARK: Protected token file (mirrored with SQLite tokens table)
    AITokenStore.delete(account: "Groq")
    AITokenStore.delete(account: "OpenRouter")
    check(AITokenStore.fileURL.path.contains("iosba-tokens-tests"), "command-line tests use an isolated throwaway token file")
    check(AITokenStore.save("synthetic-test-key-groq", account: "Groq"), "saving a key to the protected token file succeeds")
    check(AITokenStore.read(account: "Groq") == "synthetic-test-key-groq", "saved key reads back from the protected token file")
    check(AITokenStore.fingerprint("synthetic-test-key-groq") == "groq", "key fingerprint shows only the last 4 characters")
    check(AITokenStore.hasToken(account: "Groq"), "hasToken reports saved provider")
    check(AITokenStore.accountsWithTokens().contains("Groq"), "accountsWithTokens lists providers with saved keys")
    check(AITokenStore.filePermissions == "0600", "protected token file is owner-only (0600)")
    check(SettingsDatabase.token(account: "Groq") == "synthetic-test-key-groq", "provider key is stored in the SQLite tokens table")
    check(SettingsDatabase.tokenCount == 1, "SQLite tokens table holds the saved provider key")
    check(AITokenStore.save("   ", account: "Groq"), "saving an empty value clears the key entry")
    check(AITokenStore.read(account: "Groq") == nil, "cleared key is removed from the token file")
    check(SettingsDatabase.token(account: "Groq") == nil && SettingsDatabase.tokenCount == 0, "cleared key is removed from the SQLite tokens table")
    check(fm.fileExists(atPath: AITokenStore.fileURL.path), "protected token file is never deleted when keys are cleared")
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

    // MARK: Persistent model cache
    ModelCatalogCache.resetAll()
    let cacheModel = ProviderModel(id: "z-ai/free-a:free", name: "Free A", isFree: true, category: .code)
    let paidModel = ProviderModel(id: "paid-model", name: "Paid", isFree: false, category: .other)
    let nowCache = Date()
    ModelCatalogCache.save(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1/", models: [cacheModel, paidModel], fetchedAt: nowCache, now: nowCache)
    let cacheURL = ModelCatalogCache.fileURL
    let cachePerms = (try? fm.attributesOfItem(atPath: cacheURL.path)[.posixPermissions] as? NSNumber)?.intValue
    check(fm.fileExists(atPath: cacheURL.path) && cachePerms == 0o600, "model cache is persisted owner-only (0600)")
    check(cacheURL.path.contains("iosba-model-cache-tests"), "command-line tests use a throwaway model cache file")
    let fresh = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(60))
    check(fresh?.models == [cacheModel, paidModel] && fresh?.isStale == false, "model cache keeps all loaded models — free and paid — with flags and category")
    let stale = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(ModelCatalogCache.maxAge + 60))
    check(stale?.isStale == true, "model cache marks entries stale after the sync age")
    check(ModelCatalogCache.load(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL) == nil, "model cache is keyed by provider and base URL")
    check(ModelCatalogCache.entryCount() == 1, "model cache stores one entry per provider/base URL")
    ModelCatalogCache.resetAll()
    check(ModelCatalogCache.entryCount() == 0, "model cache reset clears persisted entries")

    // Fetching models saves them to the cache and returns every model (free or paid).
    MockURLProtocol.handler = { request in
        let body = "{\"data\":[{\"id\":\"llama-3.3-70b-versatile\",\"name\":\"Llama 3.3 70B\"},{\"id\":\"qwen/qwen3-32b\",\"name\":\"Qwen 3 32B\"}]}"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
    do {
        let fetched = try await ModelCatalog.fetchModels(
            settings: AISettings(provider: .groq, baseURL: "https://api.groq.com/openai/v1", model: ""),
            token: "synthetic-test-key-groq",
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

    // MARK: API key links for every provider
    let linkedProviders = AIProviderKind.allCases.filter { $0 != .custom }
    check(linkedProviders.count == 90 && linkedProviders.count + 1 == AIProviderKind.allCases.count, "91 providers: 90 linked providers plus Custom")
    check(linkedProviders.allSatisfy { $0.apiKeyURL != nil }, "every provider has an API key page link")
    check(AIProviderKind.custom.apiKeyURL == nil, "Custom endpoint has no provider key page")
    check(AIProviderKind.openRouter.apiKeyURL?.absoluteString == "https://openrouter.ai/keys", "OpenRouter key link points to the official keys page")
    check(AIProviderKind.zro.apiKeyURL?.absoluteString == "https://zro.moonmath.ai/api-keys", "Zro key link points to its API keys page")
    check(AIProviderKind.ollamaCloud.apiKeyURL?.absoluteString == "https://ollama.com/settings/keys", "Ollama Cloud key link points to its settings keys page")
    check(AIProviderKind.modelScope.apiKeyURL?.absoluteString == "https://modelscope.cn/my/myaccesstoken", "ModelScope key link points to its access-token page")
    check(linkedProviders.allSatisfy { ($0.apiKeyURL?.scheme ?? "") == "https" && ($0.apiKeyURL?.host ?? "").isEmpty == false }, "all provider key links are valid https URLs")

    // MARK: cleanup
    AIProfileStore.reset()
    ModelCatalogCache.resetAll()
    for raw in AIProviderKind.allCases.map(\.rawValue) { AITokenStore.delete(account: raw) }
    SettingsDatabase.resetAll()
    SettingsDatabase.destroyFile()

    if failures > 0 {
        print("\n\(failures) test(s) failed")
        exit(1)
    }
    print("\nAll profile, model cache and settings tests passed.")
}

@main
struct TestRunner {
    static func main() async {
        await runTests()
    }
}
