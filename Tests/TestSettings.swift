import Foundation
import AppKit
import CryptoKit
import Darwin
import CoreGraphics
import ImageIO

// Moved from quota_tests.swift — same checks, split for maintainability.

func testsettingsSQLiteDatabase() async {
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

}

func testtokensSQLiteTokensTableLegacyFileMigrationCleanup() async {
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

}

func testsavedProviderModelProfilesExplicitPerPromptChoiceNoRouting() async {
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

}

func testfreeTierTokenCheckAlertCondition() async {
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

}

func testpersistentModelCacheSQLiteSettingsDBLegacyFileCleanup() async {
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

}

func testpromptPermissionsInfoPlistUsageDescriptions() async {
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

}

func testsourceAPIPermissionScannerSDKKeyCoverage() async {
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

}

func testtierSwitchPolicyQuotaExhaustionDropdownOptions() async {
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

}

func testskillsInSQLiteMigrationCRUD() async {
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

}
