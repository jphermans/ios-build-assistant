import Foundation

/// A saved provider + model choice the user can pick explicitly for each prompt.
/// No routing happens anywhere: the agent always uses exactly the profile the
/// user selected for that prompt.
struct AIProfile: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var provider: AIProviderKind
    var baseURL: String
    var model: String
    var savedAt: Date = Date()
    /// true/false when the model list said FREE or PAID at save time; nil for
    /// older profiles or typed model IDs (a small heuristic is used then).
    var isFree: Bool? = nil

    static func normalizedBase(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    var normalizedBaseURL: String {
        let base = Self.normalizedBase(baseURL)
        let fallback = provider.defaultBaseURL
        return base.isEmpty || (provider != .custom && base == fallback) ? fallback : (base.isEmpty ? fallback : base)
    }

    var key: String {
        "\(provider.rawValue)|\(AIProfile.normalizedBase(baseURL.isEmpty ? provider.defaultBaseURL : baseURL))|\(model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    var displayName: String {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .custom,
           let custom = OpenAICompatibleProviderStore.match(baseURL: normalizedBaseURL),
           !custom.trimmedName.isEmpty {
            return modelName.isEmpty ? custom.trimmedName : "\(custom.trimmedName) · \(modelName)"
        }
        return modelName.isEmpty ? provider.rawValue : "\(provider.rawValue) · \(modelName)"
    }

    var baseURLDisplay: String {
        if provider == .codex { return "Local Codex CLI" }
        let base = normalizedBaseURL
        return base == provider.defaultBaseURL ? "Default endpoint" : base
    }

    /// True when the endpoint host is this machine (localhost, 127.x, ::1,
    /// 0.0.0.0) — a local model server such as Ollama or LM Studio. The AI
    /// settings show a "localhost" tag after the model name for these.
    static func isLocalhostBase(_ value: String) -> Bool {
        var candidate = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty { return false }
        if !candidate.contains("://") { candidate = "http://\(candidate)" }
        guard let url = URL(string: candidate), let host = url.host?.lowercased() else { return false }
        return host == "localhost" || host == "::1" || host == "0.0.0.0" || host.hasPrefix("127.")
    }

    var isLocalhostBaseURL: Bool { Self.isLocalhostBase(normalizedBaseURL) }

    /// Whether this choice is a free-tier model. Uses the saved model-list
    /// FREE flag first, then obvious free markers (":free", "-free", "auto:free"
    /// and providers whose catalog is free like NVIDIA NIM / Zhipu Flash).
    var isFreeTierModel: Bool {
        if provider == .codex { return false }
        if let isFree { return isFree }
        let lower = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasSuffix(":free") || lower.contains(":free:") || lower.hasSuffix("-free") || lower == "auto:free" { return true }
        switch provider {
        case .nvidia:
            return true
        case .zhipuAI:
            return lower.contains("flash") || lower.contains("free")
        case .siliconFlow:
            return lower.contains("free")
        default:
            return false
        }
    }

    /// A free-tier selection that still needs an API token but has none saved.
    var isFreeTierWithoutToken: Bool {
        isFreeTierModel && provider.requiresKey && !hasKey
    }

    var hasKey: Bool {
        if !provider.requiresKey { return true }
        return !token.isEmpty
    }

    var keySource: String {
        if provider == .codex {
            let stored = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return stored.isEmpty ? "Codex CLI login" : "Optional key saved · ends in \(String(stored.suffix(4)))"
        }
        if provider == .custom {
            let stored = token
            return stored.isEmpty ? "No key (optional)" : "Key saved · ends in \(String(stored.suffix(4)))"
        }
        if !provider.requiresKey { return "Keyless" }
        if let stored = AITokenStore.read(account: provider.rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !stored.isEmpty {
            let suffix = String(stored.suffix(4))
            return "Key saved · ends in \(suffix)"
        }
        return "No key saved"
    }

    var settings: AISettings {
        AISettings(provider: provider, baseURL: normalizedBaseURL, model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var token: String {
        AITokenStore.token(provider: provider, baseURL: normalizedBaseURL)
    }

    func validationError() -> String? {
        settings.validationError(token: token)
    }
}

/// Persistent ordered list of provider/model choices (SQLite settings table key
/// `ai.profiles.v1`, no secrets inside: keys stay in AITokenStore / tokens table).
enum AIProfileStore {
    static let storageKey = "ai.profiles.v1"

    static func load() -> [AIProfile] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let profiles = try? JSONDecoder().decode([AIProfile].self, from: data) else { return [] }
        return profiles
    }

    static func save(_ profiles: [AIProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }

    /// Adds a provider/model combination, updating the endpoint/model of an
    /// existing entry with the same key instead of duplicating it.
    @discardableResult
    static func upsert(provider: AIProviderKind, baseURL: String, model: String, isFree: Bool? = nil) -> [AIProfile] {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty || provider == .codex else { return load() }
        let base = AIProfile.normalizedBase(baseURL.isEmpty ? provider.defaultBaseURL : baseURL)
        var profiles = load()
        var candidate = AIProfile(provider: provider, baseURL: base, model: modelName)
        candidate.isFree = isFree
        if let index = profiles.firstIndex(where: { $0.key == candidate.key }) {
            profiles[index].savedAt = Date()
            if let isFree { profiles[index].isFree = isFree }
        } else {
            profiles.append(candidate)
        }
        save(profiles)
        return profiles
    }

    @discardableResult
    static func upsert(settings: AISettings, isFree: Bool? = nil) -> [AIProfile] {
        upsert(provider: settings.provider, baseURL: settings.trimmedBaseURL, model: settings.trimmedModel, isFree: isFree)
    }

    static func remove(id: UUID) -> [AIProfile] {
        var profiles = load()
        profiles.removeAll { $0.id == id }
        save(profiles)
        return profiles
    }

    /// Returns saved profiles, seeding the list from the currently active AI
    /// Settings when the list is empty (first run after upgrading).
    static func loadOrSeed(from settings: AISettings = AISettingsStore.load()) -> [AIProfile] {
        var profiles = load()
        if profiles.isEmpty, !settings.trimmedModel.isEmpty || settings.provider == .codex {
            let base = settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL
            profiles.append(AIProfile(provider: settings.provider, baseURL: base, model: settings.trimmedModel))
            save(profiles)
        }
        return profiles
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }
}

extension Notification.Name {
    static let aiProfilesChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiProfilesChanged")
}

/// One entry in the "Provider & model for this prompt" picker: either a saved
/// provider/model profile or an enabled External Agent connection. The user's
/// explicit selection is used verbatim; there is no routing or automatic failover.
enum PromptAgentChoice: Identifiable, Equatable {
    case profile(AIProfile)
    case external(ExternalAgent)

    var id: String {
        switch self {
        case .profile(let profile): return "profile:" + profile.id.uuidString
        case .external(let agent): return "agent:" + agent.id
        }
    }

    var displayName: String {
        switch self {
        case .profile(let profile):
            return profile.displayName + (profile.isFreeTierModel ? " · FREE" : "") + (profile.hasKey ? "" : " · no token")
        case .external(let agent):
            let modelName = agent.trimmedModelOverride
            let modelSuffix = modelName.isEmpty ? "" : " · \(modelName)"
            return "External · \(agent.trimmedName) (\(agent.transport.shortLabel))\(modelSuffix)"
        }
    }

    var profile: AIProfile? {
        if case .profile(let profile) = self { return profile }
        return nil
    }

    var externalAgent: ExternalAgent? {
        if case .external(let agent) = self { return agent }
        return nil
    }

    var validationError: String? {
        switch self {
        case .profile(let profile): return profile.validationError()
        case .external(let agent): return agent.validationError
        }
    }

    var hasKey: Bool {
        switch self {
        case .profile(let profile): return profile.hasKey
        case .external: return true
        }
    }

    var isFreeTierModel: Bool {
        switch self {
        case .profile(let profile): return profile.isFreeTierModel
        case .external: return false
        }
    }
}

/// The provider/model recorded for a project's most recent prompt (creation,
/// Edit with AI, or Fix with AI). Used to preselect the same model for the next
/// prompt and for Fix with AI, so a project keeps using the model the user chose
/// for it instead of silently switching to another global default.
struct PromptModelPreference: Equatable, Codable {
    var externalAgentID: String?
    var provider: String
    var baseURL: String
    var model: String

    init(externalAgentID: String? = nil, provider: String = "", baseURL: String = "", model: String = "") {
        self.externalAgentID = externalAgentID
        self.provider = provider
        self.baseURL = baseURL
        self.model = model
    }

    var isEmpty: Bool {
        externalAgentID == nil && provider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Remembers the provider/model (or External Agent) a project was created or
/// last edited with, keyed by the canonical project folder, so continuing the
/// project reuses the exact model that was chosen for it instead of silently
/// falling back to whatever AI Settings currently says.
enum ProjectPromptModelStore {
    static let keyPrefix = "project.promptModel."

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func load(folder: URL) -> PromptModelPreference? {
        guard let raw = SettingsDatabase.string(forKey: key(for: folder)),
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(PromptModelPreference.self, from: data),
              !decoded.isEmpty else { return nil }
        return decoded
    }

    static func save(_ preference: PromptModelPreference?, folder: URL) {
        guard let preference, !preference.isEmpty else {
            SettingsDatabase.remove(forKey: key(for: folder))
            return
        }
        guard let data = try? JSONEncoder().encode(preference),
              let json = String(data: data, encoding: .utf8) else { return }
        SettingsDatabase.set(json, forKey: key(for: folder))
    }

    /// Preference for the model in use right now: an External Agent wins over
    /// a provider/model, mirroring how the prompt picker routes the run.
    static func current(settings: AISettings, externalAgent: ExternalAgent?) -> PromptModelPreference {
        if let agent = externalAgent {
            return PromptModelPreference(
                externalAgentID: agent.id,
                provider: "External Agent · \(agent.trimmedName)",
                baseURL: "",
                model: agent.trimmedModelOverride
            )
        }
        return PromptModelPreference(provider: settings.provider.rawValue, baseURL: settings.baseURL, model: settings.model)
    }
}

/// Builds the combined prompt picker list: saved provider/model profiles plus
/// enabled External Agents from the external_agents SQLite table.
enum PromptAgentCatalog {
    static func choices(from profiles: [AIProfile]? = nil, externalAgents: [ExternalAgent]? = nil) -> [PromptAgentChoice] {
        let savedProfiles = profiles ?? AIProfileStore.loadOrSeed()
        let agents = externalAgents ?? ExternalAgentStore.enabledAgents()
        return savedProfiles.map { .profile($0) } + agents.map { .external($0) }
    }

    static func choice(forTag tag: String, choices: [PromptAgentChoice]) -> PromptAgentChoice? {
        choices.first { $0.id == tag }
    }

    /// Resolves the choice matching a project's last prompt model. Prefers an
    /// enabled External Agent by id or recorded display name, then an exact
    /// saved profile key, then a provider + model match (case-insensitive) so
    /// older drafts/projects still map to the saved profile.
    static func defaultChoice(for preference: PromptModelPreference?, profiles: [AIProfile], externalAgents: [ExternalAgent]) -> PromptAgentChoice? {
        guard let preference, !preference.isEmpty else { return nil }
        if let id = preference.externalAgentID, let agent = externalAgents.first(where: { $0.id == id && $0.enabled }) {
            return .external(agent)
        }
        let providerLabel = preference.provider.trimmingCharacters(in: .whitespacesAndNewlines)
        if providerLabel.hasPrefix("External Agent · ") {
            let name = String(providerLabel.dropFirst("External Agent · ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let agent = externalAgents.first(where: { $0.trimmedName.caseInsensitiveCompare(name) == .orderedSame && $0.enabled }) {
                return .external(agent)
            }
        }
        guard let provider = AIProviderKind(rawValue: providerLabel) else { return nil }
        let model = preference.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = preference.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = AIProfile(provider: provider, baseURL: base.isEmpty ? provider.defaultBaseURL : base, model: model)
        if let exact = profiles.first(where: { $0.key == candidate.key }) {
            return .profile(exact)
        }
        if !model.isEmpty,
           let loose = profiles.first(where: { $0.provider == provider && $0.model.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(model) == .orderedSame }) {
            return .profile(loose)
        }
        return nil
    }
}

/// Runs a command and returns its exit status (-1 when it could not launch).
/// Injectable for tests.
typealias LocalServerCommandRunner = ([String]) async -> Int32

/// Reachability of local model servers (Ollama, LM Studio): any HTTP response
/// means the server is running; a transport error means it is not. AI Settings
/// probes this whenever a localhost endpoint is selected so a stopped server
/// is reported immediately instead of surfacing as a request error later.
/// The app can also start and stop the known servers on demand: LM Studio
/// through its `lms` CLI and Ollama through the Ollama app (or `ollama serve`).
enum LocalModelServer {
    /// Recommended model size and context for this Mac's memory (quantized q4
    /// models; macOS, Xcode and the app itself keep a share of the RAM).
    struct MemoryAdvice: Equatable {
        let totalGB: Int
        /// Largest quantized model (B parameters) that runs comfortably.
        let comfortableModelB: Int
        /// Largest that still fits when the Mac is otherwise idle.
        let tightModelB: Int
        /// Suggested context window (Ollama `num_ctx`, LM Studio context length).
        let recommendedContext: Int
    }

    /// How to start and stop a known local model server.
    struct ServerCommands: Equatable {
        let label: String
        let start: [String]
        let stop: [String]
    }

    /// Environment flag the test suite sets to keep automatic server starts
    /// out of mocked request paths (AIProvider / ModelCatalog).
    static var autoStartGloballyDisabled: Bool {
        ProcessInfo.processInfo.environment["IOSBA_DISABLE_LOCAL_SERVER_AUTOSTART"] == "1"
    }

    /// Start/stop commands for the server behind a base URL, when it is a
    /// known one: LM Studio on its standard local port (the `lms` CLI) and
    /// Ollama on its standard local port (the Ollama app, else the binary).
    /// Other endpoints return nil — nothing to start or stop automatically.
    static func commands(forBaseURL base: String,
                         lmStudioCLIPath: String? = nil,
                         ollamaAppExists: Bool? = nil,
                         ollamaBinaryPath: String? = nil) -> ServerCommands? {
        guard let preset = CompatibleProviderPreset.matching(baseURL: base) else { return nil }
        switch preset {
        case .lmStudio:
            let lms = lmStudioCLIPath ?? defaultLMStudioCLI() ?? "lms"
            return ServerCommands(label: "LM Studio", start: [lms, "server", "start"], stop: [lms, "server", "stop"])
        case .ollama:
            let appExists = ollamaAppExists ?? FileManager.default.fileExists(atPath: "/Applications/Ollama.app")
            if appExists {
                return ServerCommands(label: "Ollama",
                                      start: ["open", "-a", "Ollama"],
                                      stop: ["osascript", "-e", "quit app \"Ollama\""])
            }
            let ollama = ollamaBinaryPath ?? defaultOllamaBinary() ?? "ollama"
            return ServerCommands(label: "Ollama",
                                  start: ["/bin/bash", "-lc", "nohup \(ollama) serve >/dev/null 2>&1 &"],
                                  stop: ["pkill", "-x", "ollama"])
        }
    }

    /// The LM Studio CLI that ships with LM Studio, when installed.
    static func defaultLMStudioCLI() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.lmstudio/bin/lms", "/usr/local/bin/lms", "/opt/homebrew/bin/lms"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// A standalone `ollama` binary, when installed without the app.
    static func defaultOllamaBinary() -> String? {
        let candidates = ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama", "\(FileManager.default.homeDirectoryForCurrentUser.path)/bin/ollama"]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Default runner: runs the command with Process and returns its exit
    /// status without blocking the cooperative thread pool.
    static let defaultRunner: LocalServerCommandRunner = { argv in
        await runCommand(argv)
    }

    static func runCommand(_ argv: [String]) async -> Int32 {
        guard let command = argv.first, !command.isEmpty else { return -1 }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = Array(argv.dropFirst())
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        while process.isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return process.terminationStatus
    }

    /// Makes sure the server behind a localhost base URL is running, starting
    /// it when it is a known stopped server (LM Studio / Ollama standard
    /// endpoints) and waiting up to `waitSeconds` for it to answer. Returns
    /// true when the server is (or now is) running; non-local or unknown
    /// endpoints always return true — there is nothing to start.
    @discardableResult
    static func ensureRunning(baseURL: String,
                              session: URLSession? = nil,
                              runner: @escaping LocalServerCommandRunner = defaultRunner,
                              waitSeconds: Double = 20) async -> Bool {
        var candidate = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty { return true }
        if !candidate.contains("://") { candidate = "http://\(candidate)" }
        guard AIProfile.isLocalhostBase(candidate),
              let commands = commands(forBaseURL: candidate) else { return true }
        if await isRunning(baseURL: candidate, session: session) { return true }
        guard await runner(commands.start) == 0 else { return false }
        let deadline = Date().addingTimeInterval(waitSeconds)
        while Date() < deadline {
            if await isRunning(baseURL: candidate, session: session) { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// Stops the server behind a localhost base URL (LM Studio / Ollama
    /// standard endpoints) to free its memory when local models are not
    /// needed. Returns true when the stop command succeeded.
    @discardableResult
    static func stop(baseURL: String, runner: @escaping LocalServerCommandRunner = defaultRunner) async -> Bool {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let commands = commands(forBaseURL: trimmed) else { return false }
        return await runner(commands.stop) == 0
    }

    /// q4-quantized weights need roughly 0.6 GB per B parameters plus context
    /// memory; leaving room for macOS/Xcode gives these tiers.
    static func memoryAdvice(totalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> MemoryAdvice {
        let gb = max(1, Int((Double(totalBytes) / 1_073_741_824).rounded()))
        switch gb {
        case ..<8: return MemoryAdvice(totalGB: gb, comfortableModelB: 2, tightModelB: 4, recommendedContext: 2048)
        case 8..<12: return MemoryAdvice(totalGB: gb, comfortableModelB: 4, tightModelB: 7, recommendedContext: 4096)
        case 12..<16: return MemoryAdvice(totalGB: gb, comfortableModelB: 7, tightModelB: 12, recommendedContext: 4096)
        case 16..<24: return MemoryAdvice(totalGB: gb, comfortableModelB: 8, tightModelB: 14, recommendedContext: 8192)
        case 24..<32: return MemoryAdvice(totalGB: gb, comfortableModelB: 12, tightModelB: 22, recommendedContext: 8192)
        case 32..<48: return MemoryAdvice(totalGB: gb, comfortableModelB: 14, tightModelB: 32, recommendedContext: 8192)
        case 48..<64: return MemoryAdvice(totalGB: gb, comfortableModelB: 32, tightModelB: 70, recommendedContext: 16384)
        case 64..<96: return MemoryAdvice(totalGB: gb, comfortableModelB: 70, tightModelB: 120, recommendedContext: 16384)
        default: return MemoryAdvice(totalGB: gb, comfortableModelB: 120, tightModelB: 235, recommendedContext: 32768)
        }
    }

    /// Probes the base URL with a short GET. A server that answers with any
    /// HTTP status (even 404) counts as running; connection refused/timeout
    /// counts as not running. `session` is injectable for tests.
    static func isRunning(baseURL: String, timeout: TimeInterval = 3, session: URLSession? = nil) async -> Bool {
        var candidate = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty { return false }
        if !candidate.contains("://") { candidate = "http://\(candidate)" }
        guard let url = URL(string: candidate) else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        do {
            let (_, response) = try await (session ?? .shared).data(for: request)
            return (response as? HTTPURLResponse) != nil
        } catch {
            return false
        }
    }
}
